//! 本地识别会出错的地方：模型文件对不上、ONNX Runtime 装不上、推理时运行库报错。

use thiserror::Error;

#[derive(Debug, Error)]
pub enum AsrError {
    /// 模型目录里缺文件、模型元数据不对或 ONNX 会话建不起来。
    #[error("model: {0}")]
    Model(String),

    /// ONNX Runtime 动态库找不到或加载失败。
    #[error("onnx runtime: {0}")]
    Runtime(String),

    /// 读模型 / 词表文件失败。
    #[error("io: {0}")]
    Io(#[from] std::io::Error),
}
