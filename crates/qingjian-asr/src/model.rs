//! 本地模型：加载 ONNX Runtime（按路径动态载入）并建编码器 / 解码器 / 联合三个会话，
//! 封装单步推理。模型是 sherpa-onnx 格式的流式 zipformer2：编码器每截吃 `T` 帧 fbank、
//! 滑 `decode_chunk_len` 帧，除输出外还有一批状态张量要原样回喂。

use std::path::{Path, PathBuf};

use crate::FEATURE_DIM;
use crate::error::AsrError;
use crate::ort_sys::{InputSpec, InputTensor, RUNTIME_NAME, Session, Value, load_runtime};
use crate::tokens::Tokens;

const ENCODER_FILE: &str = "encoder.int8.onnx";
const DECODER_FILE: &str = "decoder.onnx";
const JOINER_FILE: &str = "joiner.int8.onnx";
const TOKENS_FILE: &str = "tokens.txt";

/// 一截编码器的输出：`data` 是 `[frames, dim]` 的扁平浮点，`states` 回喂下一截。
pub struct EncoderOut {
    pub data: Vec<f32>,
    pub frames: usize,
    pub dim: usize,
    pub states: Vec<Value>,
}

/// 加载好的本地模型；会话内部带线程池，使用时串行调用。
pub struct LocalModel {
    encoder: Session,
    decoder: Session,
    joiner: Session,
    /// 编码器状态输入（`inputs[1..]`）的类型与形状；符号维按 1。
    state_specs: Vec<InputSpec>,

    chunk_size: usize,
    chunk_shift: usize,
    context_size: usize,
    vocab_size: usize,

    tokens: Tokens,
}

impl LocalModel {
    /// 从模型目录加载。`threads` 是编码器的线程数（1 最省电，2–4 更快）。
    pub fn load(
        model_dir: &Path,
        runtime_lib: Option<&Path>,
        threads: i16,
    ) -> Result<Self, AsrError> {
        let runtime_path = resolve_runtime(runtime_lib)?;
        load_runtime(&runtime_path)?;

        for name in [ENCODER_FILE, DECODER_FILE, JOINER_FILE, TOKENS_FILE] {
            let path = model_dir.join(name);
            if !path.is_file() {
                return Err(AsrError::Model(format!("缺少模型文件 {}", path.display())));
            }
        }
        let threads = threads.clamp(1, 8) as usize;
        let encoder = Session::load(&model_dir.join(ENCODER_FILE), threads, true)?;
        let decoder = Session::load(&model_dir.join(DECODER_FILE), 1, true)?;
        let joiner = Session::load(&model_dir.join(JOINER_FILE), 1, true)?;

        let chunk_size = meta_usize(&encoder, "T")?;
        let chunk_shift = meta_usize(&encoder, "decode_chunk_len")?;
        let context_size = meta_usize(&decoder, "context_size")?;
        let vocab_size = meta_usize(&decoder, "vocab_size")?;
        if chunk_size == 0 || chunk_shift == 0 || context_size == 0 || vocab_size == 0 {
            return Err(AsrError::Model(format!(
                "模型元数据不对：T={chunk_size} shift={chunk_shift} ctx={context_size} vocab={vocab_size}"
            )));
        }
        let state_specs: Vec<InputSpec> = encoder.inputs.iter().skip(1).cloned().collect();
        if state_specs.is_empty() {
            return Err(AsrError::Model(
                "编码器没有状态输入，不是流式模型".to_owned(),
            ));
        }
        let tokens = Tokens::load(&model_dir.join(TOKENS_FILE))?;
        if tokens.len() < vocab_size {
            return Err(AsrError::Model(format!(
                "词表只有 {} 项，模型要 {vocab_size} 项",
                tokens.len()
            )));
        }

        Ok(Self {
            encoder,
            decoder,
            joiner,
            state_specs,
            chunk_size,
            chunk_shift,
            context_size,
            vocab_size,
            tokens,
        })
    }

    pub fn chunk_size(&self) -> usize {
        self.chunk_size
    }

    pub fn chunk_shift(&self) -> usize {
        self.chunk_shift
    }

    pub fn context_size(&self) -> usize {
        self.context_size
    }

    pub fn vocab_size(&self) -> usize {
        self.vocab_size
    }

    pub fn tokens(&self) -> &Tokens {
        &self.tokens
    }

    /// 跑一截编码器。`features` 是 `[chunk_size, FEATURE_DIM]` 的扁平数据；
    /// `states` 为 `None` 表示第一截，按输入规格造全零状态。
    pub fn run_encoder(
        &self,
        features: &[f32],
        states: Option<Vec<Value>>,
    ) -> Result<EncoderOut, AsrError> {
        let expected = self.chunk_size * FEATURE_DIM;
        if features.len() != expected {
            return Err(AsrError::Model(format!(
                "编码器输入 {} 个浮点，应为 {expected}",
                features.len()
            )));
        }
        if let Some(states) = &states
            && states.len() != self.state_specs.len()
        {
            return Err(AsrError::Model(format!(
                "编码器状态 {} 个，应为 {}",
                states.len(),
                self.state_specs.len()
            )));
        }

        let input = self
            .encoder
            .tensor_f32(&[1, self.chunk_size, FEATURE_DIM], features.to_vec())?;
        let zero_states: Vec<InputTensor> = if states.is_none() {
            self.state_specs
                .iter()
                .map(|spec| self.encoder.zeros(spec.dtype, &spec.shape))
                .collect::<Result<_, _>>()?
        } else {
            Vec::new()
        };

        let mut inputs: Vec<&Value> = Vec::with_capacity(1 + self.state_specs.len());
        inputs.push(input.value());
        if let Some(states) = &states {
            for state in states {
                inputs.push(state);
            }
        } else {
            for zero in &zero_states {
                inputs.push(zero.value());
            }
        }
        let mut outputs = self.encoder.run(&inputs)?;
        drop(inputs);
        drop(zero_states);
        drop(input);
        // 上一截的状态可以放掉了。
        drop(states);

        if outputs.is_empty() {
            return Err(AsrError::Model("编码器没有输出".to_owned()));
        }
        let first = outputs.remove(0);
        let (shape, data) = first.extract_f32()?;
        drop(first);
        let frames = shape.get(1).copied().unwrap_or(0);
        let dim = shape.get(2).copied().unwrap_or(0);
        if frames == 0 || dim == 0 || data.len() != frames * dim {
            return Err(AsrError::Model(format!("编码器输出形状不对：{shape:?}")));
        }
        if outputs.len() != self.state_specs.len() {
            return Err(AsrError::Model(format!(
                "编码器返回 {} 个状态，应为 {}",
                outputs.len(),
                self.state_specs.len()
            )));
        }
        Ok(EncoderOut {
            data,
            frames,
            dim,
            states: outputs,
        })
    }

    /// 解码器：上下文词号（长度 `context_size`）→ 输出向量。
    pub fn run_decoder(&self, context: &[i64]) -> Result<Vec<f32>, AsrError> {
        let expected = self.context_size;
        if context.len() != expected {
            return Err(AsrError::Model(format!(
                "解码器上下文 {} 个，应为 {expected}",
                context.len()
            )));
        }
        let input = self.decoder.tensor_i64(&[1, expected], context.to_vec())?;
        let outputs = self.decoder.run(&[input.value()])?;
        let first = outputs
            .first()
            .ok_or_else(|| AsrError::Model("解码器没有输出".to_owned()))?;
        let (_, data) = first.extract_f32()?;
        Ok(data)
    }

    /// 联合网络：编码器一帧 + 解码器输出 → 词表打分（长度 `vocab_size`）。
    pub fn run_joiner(
        &self,
        encoder_frame: &[f32],
        decoder_out: &[f32],
    ) -> Result<Vec<f32>, AsrError> {
        let encoder = self
            .joiner
            .tensor_f32(&[1, encoder_frame.len()], encoder_frame.to_vec())?;
        let decoder = self
            .joiner
            .tensor_f32(&[1, decoder_out.len()], decoder_out.to_vec())?;
        let outputs = self.joiner.run(&[encoder.value(), decoder.value()])?;
        let first = outputs
            .first()
            .ok_or_else(|| AsrError::Model("联合网络没有输出".to_owned()))?;
        let (_, data) = first.extract_f32()?;
        Ok(data)
    }
}

fn meta_usize(session: &Session, key: &str) -> Result<usize, AsrError> {
    let value = session
        .metadata(key)?
        .ok_or_else(|| AsrError::Model(format!("模型元数据缺少 {key}")))?;
    value
        .trim()
        .parse::<usize>()
        .map_err(|_| AsrError::Model(format!("模型元数据 {key}={value} 不是数字")))
}

/// 找到 ONNX Runtime 动态库：显式传入 → `QINGJIAN_ORT_LIB` / `ORT_DYLIB_PATH` →
/// 本进程已映射的 `libonnxruntime.so`（鸿蒙系统解包 HAP libs）→ 程序目录 → SONAME。
fn resolve_runtime(explicit: Option<&Path>) -> Result<PathBuf, AsrError> {
    if let Some(path) = explicit.filter(|path| !path.as_os_str().is_empty()) {
        if path.is_file() {
            return Ok(path.to_path_buf());
        }
        return Err(AsrError::Runtime(format!(
            "指定的 ONNX Runtime 动态库不存在：{}",
            path.display()
        )));
    }
    for key in ["QINGJIAN_ORT_LIB", "ORT_DYLIB_PATH"] {
        if let Ok(value) = std::env::var(key) {
            let path = PathBuf::from(value);
            if !path.as_os_str().is_empty() && path.is_file() {
                return Ok(path);
            }
        }
    }
    if let Some(path) = loaded_runtime() {
        return Ok(path);
    }
    let name = RUNTIME_NAME;
    if let Ok(exe) = std::env::current_exe()
        && let Some(dir) = exe.parent()
    {
        let candidate = dir.join(name);
        if candidate.is_file() {
            return Ok(candidate);
        }
    }
    // 最后退回 SONAME：运行库随 HAP 链接进进程时按名字直接拿到已加载的那一份。
    // 鸿蒙容器（模拟器）里 /proc/self/maps 给的是宿主机路径，`is_file` 打不开，
    // 上面两条都落空，只有这一条走得通；真机上第一条就命中了。
    Ok(PathBuf::from(name))
}

/// 已经从本进程映射进来的 `libonnxruntime.so` 的路径（/proc/self/maps）。
fn loaded_runtime() -> Option<PathBuf> {
    #[cfg(unix)]
    {
        if let Ok(maps) = std::fs::read_to_string("/proc/self/maps") {
            for line in maps.lines() {
                let Some(index) = line.find('/') else {
                    continue;
                };
                let path = PathBuf::from(line[index..].trim());
                let matches = path
                    .file_name()
                    .and_then(|name| name.to_str())
                    .is_some_and(|name| name.starts_with("libonnxruntime.so"));
                if matches && path.is_file() {
                    return Some(path);
                }
            }
        }
    }
    None
}
