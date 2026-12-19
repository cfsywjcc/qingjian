//! 一段录音的流式解码：fbank 帧 + 编码器状态 + 贪心转导解码（blank=0），
//! 与 `test_onnx.py` 的参考流程逐帧一致：编码器每截吃 `T` 帧、滑 `decode_chunk_len` 帧，收尾补 100 帧零。

use std::collections::VecDeque;
use std::sync::{Arc, Mutex};

use qingjian_core::TranscriptEvent;

use crate::FEATURE_DIM;
use crate::error::AsrError;
use crate::fbank::{Fbank, Frame};
use crate::model::LocalModel;
use crate::ort_sys::Value;

/// 收尾时补的零帧数（模型训练时的右侧上下文，见上游 test_onnx.py）。
const TAIL_PAD_FRAMES: usize = 100;
const ZERO_FRAME: Frame = [0.0f32; FEATURE_DIM];

/// 识别事件队列：推理线程写，壳 poll 读。
pub type Events = Arc<Mutex<VecDeque<TranscriptEvent>>>;

pub struct Segment {
    fbank: Fbank,
    states: Option<Vec<Value>>,
    decoder_out: Vec<f32>,
    /// 开头的 `context_size` 个 blank + 已吐出的词号。
    hyp: Vec<i64>,
    /// 已喂给编码器的帧下标（每截滑 `chunk_shift`）。
    processed: usize,
    last_text: String,
}

impl Segment {
    pub fn new(model: &LocalModel) -> Result<Self, AsrError> {
        let mut hyp = vec![0i64; model.context_size()];
        hyp.truncate(model.context_size());
        let decoder_out = model.run_decoder(&hyp)?;
        Ok(Self {
            fbank: Fbank::new(),
            states: None,
            decoder_out,
            hyp,
            processed: 0,
            last_text: String::new(),
        })
    }

    pub fn feed(
        &mut self,
        model: &LocalModel,
        samples: &[i16],
        events: &Events,
    ) -> Result<(), AsrError> {
        self.fbank.push_i16(samples);
        let total = self.fbank.num_frames();
        self.drain(model, total, events)
    }

    pub fn finish(&mut self, model: &LocalModel, events: &Events) -> Result<(), AsrError> {
        self.fbank.finish();
        let total = self.fbank.num_frames() + TAIL_PAD_FRAMES;
        self.drain(model, total, events)?;
        events
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .push_back(TranscriptEvent::Final(self.last_text.clone()));
        Ok(())
    }

    fn drain(
        &mut self,
        model: &LocalModel,
        total_frames: usize,
        events: &Events,
    ) -> Result<(), AsrError> {
        let chunk = model.chunk_size();
        let context = model.context_size();
        let vocab = model.vocab_size();
        let mut features = Vec::with_capacity(chunk * FEATURE_DIM);
        while self.processed + chunk < total_frames {
            features.clear();
            for frame in self.processed..self.processed + chunk {
                if frame < self.fbank.num_frames() {
                    features.extend_from_slice(self.fbank.frame(frame));
                } else {
                    features.extend_from_slice(&ZERO_FRAME);
                }
            }
            let out = model.run_encoder(&features, self.states.take())?;
            let dim = out.dim;
            let mut emitted = false;
            for k in 0..out.frames {
                let frame = &out.data[k * dim..(k + 1) * dim];
                let logits = model.run_joiner(frame, &self.decoder_out)?;
                if logits.len() != vocab {
                    return Err(AsrError::Model(format!(
                        "联合网络输出 {} 维，应为 {vocab}",
                        logits.len()
                    )));
                }
                let best = argmax(&logits);
                // 0 是 blank，其余（含 unk）都当一个词吐出来，与参考实现一致。
                if best != 0 {
                    self.hyp.push(best);
                    emitted = true;
                    let tail = &self.hyp[self.hyp.len() - context..];
                    self.decoder_out = model.run_decoder(tail)?;
                }
            }
            self.states = Some(out.states);
            self.processed += model.chunk_shift();
            if emitted {
                let text = model.tokens().decode(&self.hyp[context..]);
                if text != self.last_text {
                    self.last_text = text.clone();
                    events
                        .lock()
                        .unwrap_or_else(|poisoned| poisoned.into_inner())
                        .push_back(TranscriptEvent::Partial(text));
                }
            }
        }
        Ok(())
    }
}

/// 取最大值的下标（并列取最靠前的，与 numpy `argmax` 一致）。
fn argmax(values: &[f32]) -> i64 {
    let mut best = 0usize;
    let mut best_value = f32::NEG_INFINITY;
    for (index, &value) in values.iter().enumerate() {
        if value > best_value {
            best_value = value;
            best = index;
        }
    }
    best as i64
}
