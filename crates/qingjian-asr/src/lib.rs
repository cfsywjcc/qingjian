//! 本地离线语音识别：sherpa-onnx 流式 zipformer2 转导模型（中英双语、带标点、int8），
//! 实现 Core 的 [`Transcriber`]，模型在用户下载后落盘到沙箱，推理不联网。
//! 特征提取、流式贪心解码与参考实现（上游 `test_onnx.py`）逐帧一致，设计见 `docs/design/harmony-local-asr.md`。

mod error;
mod fbank;
mod model;
mod ort_api;
mod ort_sys;
mod stream;
mod tokens;
mod transcriber;

pub use error::AsrError;
pub use model::LocalModel;
pub use transcriber::{LocalConfig, LocalTranscriber, wait_loaded};

/// fbank 特征维数（模型输入 80 维 log-mel）。
pub const FEATURE_DIM: usize = 80;
