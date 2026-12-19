//! [`LocalTranscriber`]：后台线程加载模型、独立推理线程跑 fbank + zipformer，壳的 `feed` / `finish` 立刻返回，
//! 结果经事件队列 `poll` 取。加载期间 `available()` 为假、`loading()` 为真；加载失败给出一条出错事件，不崩。

use std::collections::VecDeque;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU8, Ordering};
use std::sync::mpsc::{self, Receiver, Sender};
use std::sync::{Arc, Mutex};
use std::thread;

use qingjian_core::{Transcriber, TranscriptEvent};

use crate::error::AsrError;
use crate::model::LocalModel;
use crate::stream::{Events, Segment};

const STATE_LOADING: u8 = 0;
const STATE_READY: u8 = 1;
const STATE_FAILED: u8 = 2;

/// 本地识别的模型位置与推理设置。
#[derive(Clone)]
pub struct LocalConfig {
    /// 模型目录：里面要有 `encoder.int8.onnx` / `decoder.onnx` / `joiner.int8.onnx` / `tokens.txt`。
    pub model_dir: PathBuf,

    /// ONNX Runtime 动态库路径；缺省按 `QINGJIAN_ORT_LIB` / `ORT_DYLIB_PATH` / 已加载的 `libonnxruntime.so` 找。
    pub runtime_lib: Option<PathBuf>,

    /// 编码器线程数。
    pub threads: i16,
}

impl LocalConfig {
    pub fn new(model_dir: impl Into<PathBuf>) -> Self {
        Self {
            model_dir: model_dir.into(),
            runtime_lib: None,
            threads: 2,
        }
    }
}

enum Command {
    Start,
    Audio(Vec<i16>),
    Finish,
    Cancel,
    Shutdown,
}

pub struct LocalTranscriber {
    state: Arc<AtomicU8>,
    events: Events,
    commands: Sender<Command>,
}

impl LocalTranscriber {
    /// 立刻返回：模型在后台线程里加载，加载完开始消费已排队的命令。
    pub fn new(config: LocalConfig) -> Self {
        let (commands, receiver) = mpsc::channel();
        let state = Arc::new(AtomicU8::new(STATE_LOADING));
        let events: Events = Arc::new(Mutex::new(VecDeque::new()));
        let thread_state = Arc::clone(&state);
        let thread_events = Arc::clone(&events);
        let spawned = thread::Builder::new()
            .name("qingjian-asr".to_owned())
            .spawn(move || {
                load_and_run(config, receiver, thread_state, thread_events);
            });
        if let Err(error) = spawned {
            tracing::error!(%error, "failed to spawn local ASR thread");
            state.store(STATE_FAILED, Ordering::Relaxed);
            events
                .lock()
                .unwrap_or_else(|poisoned| poisoned.into_inner())
                .push_back(TranscriptEvent::Error(
                    "本地语音模型启动失败，请重试".to_owned(),
                ));
        }
        Self {
            state,
            events,
            commands,
        }
    }
}

fn load_and_run(
    config: LocalConfig,
    receiver: Receiver<Command>,
    state: Arc<AtomicU8>,
    events: Events,
) {
    let model = match LocalModel::load(
        &config.model_dir,
        config.runtime_lib.as_deref(),
        config.threads,
    ) {
        Ok(model) => model,
        Err(error) => {
            tracing::error!(%error, dir = %config.model_dir.display(), "local ASR model failed to load");
            state.store(STATE_FAILED, Ordering::Relaxed);
            events
                .lock()
                .unwrap_or_else(|poisoned| poisoned.into_inner())
                .push_back(TranscriptEvent::Error(friendly(&error)));
            return;
        }
    };
    state.store(STATE_READY, Ordering::Relaxed);
    tracing::info!(dir = %config.model_dir.display(), "local ASR model loaded");
    run_worker(model, receiver, events);
}

fn run_worker(model: LocalModel, receiver: Receiver<Command>, events: Events) {
    let mut current: Option<Segment> = None;
    while let Ok(command) = receiver.recv() {
        match command {
            Command::Start => match Segment::new(&model) {
                Ok(segment) => current = Some(segment),
                Err(error) => {
                    tracing::error!(%error, "local ASR failed to start a segment");
                    current = None;
                    push_error(&events, friendly(&error));
                }
            },
            Command::Audio(samples) => {
                if let Some(segment) = &mut current
                    && let Err(error) = segment.feed(&model, &samples, &events)
                {
                    tracing::error!(%error, "local ASR failed while decoding");
                    current = None;
                    push_error(&events, "本地语音识别出错了，请重试".to_owned());
                }
            }
            Command::Finish => {
                if let Some(mut segment) = current.take()
                    && let Err(error) = segment.finish(&model, &events)
                {
                    tracing::error!(%error, "local ASR failed while finishing");
                    push_error(&events, "本地语音识别出错了，请重试".to_owned());
                }
            }
            Command::Cancel => {
                current = None;
            }
            Command::Shutdown => break,
        }
    }
}

fn push_error(events: &Events, message: String) {
    events
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .push_back(TranscriptEvent::Error(message));
}

fn friendly(error: &AsrError) -> String {
    match error {
        AsrError::Model(_) => "本地语音模型文件不完整，请在设置里重新下载".to_owned(),
        AsrError::Runtime(_) => "本地语音识别运行库加载失败，请重试".to_owned(),
        AsrError::Io(_) => "读不到本地语音模型文件，请在设置里重新下载".to_owned(),
    }
}

impl Transcriber for LocalTranscriber {
    fn available(&self) -> bool {
        self.state.load(Ordering::Relaxed) == STATE_READY
    }

    fn loading(&self) -> bool {
        self.state.load(Ordering::Relaxed) == STATE_LOADING
    }

    fn start(&mut self, _sample_rate: u32) {
        self.clear_events();
        let _ = self.commands.send(Command::Start);
    }

    fn feed(&mut self, samples: &[i16]) {
        if !samples.is_empty() {
            let _ = self.commands.send(Command::Audio(samples.to_vec()));
        }
    }

    fn finish(&mut self) {
        let _ = self.commands.send(Command::Finish);
    }

    fn cancel(&mut self) {
        self.clear_events();
        let _ = self.commands.send(Command::Cancel);
    }

    fn poll(&mut self) -> Option<TranscriptEvent> {
        let mut queue = self
            .events
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        queue.pop_front()
    }
}

impl LocalTranscriber {
    fn clear_events(&self) {
        self.events
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .clear();
    }
}

impl Drop for LocalTranscriber {
    fn drop(&mut self) {
        let _ = self.commands.send(Command::Shutdown);
    }
}

/// 测试与命令行工具用：等到模型加载结束（成功或失败），超时返回 `false`。
#[doc(hidden)]
pub fn wait_loaded(transcriber: &LocalTranscriber, timeout: std::time::Duration) -> bool {
    let start = std::time::Instant::now();
    while start.elapsed() < timeout {
        if !transcriber.loading() {
            return true;
        }
        thread::sleep(std::time::Duration::from_millis(20));
    }
    false
}
