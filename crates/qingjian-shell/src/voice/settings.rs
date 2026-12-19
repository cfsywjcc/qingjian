//! 壳交过来的语音识别配置（JSON，含解好的密钥），按它挑识别方：火山引擎云端或本地离线模型。

use std::path::{Path, PathBuf};

use qingjian_asr::{LocalConfig, LocalTranscriber};
use qingjian_core::{NoTranscriber, Transcriber};
use qingjian_voice::{VolcengineConfig, VolcengineTranscriber};
use serde::Deserialize;

/// 设置页「语音识别」里填的（Kotlin 解出密钥后整份交过来）。不派生 `Debug`，免得密钥被打进日志。
#[derive(Deserialize)]
pub struct VoiceSettings {
    /// 识别方式：`volcengine`（云端）/ `local`（本地离线模型）；别的值当没选。
    pub provider: String,

    #[serde(default)]
    pub api_key: String,

    /// 火山引擎的资源 ID（计费方式）。
    #[serde(default)]
    pub resource_id: String,

    /// 本地模型的档位：`160ms`（低延迟，缺省）/ `480ms`（高准确率）。
    #[serde(default)]
    pub local_tier: String,

    /// 本地模型目录的绝对路径（鸿蒙壳装好随包 / 下载的模型后直接给，主应用与输入法扩展沙箱不同）。
    /// 空串时退回 `<data_dir>/models/asr/<档位>/`。
    #[serde(default)]
    pub local_dir: String,

    /// ONNX Runtime 动态库路径；空串时由识别内核对进程已加载的库 / 环境变量里找。
    #[serde(default)]
    pub ort_lib: String,
}

impl VoiceSettings {
    pub fn volcengine(&self) -> Option<VolcengineConfig> {
        if self.provider != PROVIDER_VOLCENGINE {
            return None;
        }
        let resource = if self.resource_id.trim().is_empty() {
            VolcengineConfig::HOURLY
        } else {
            self.resource_id.as_str()
        };
        Some(VolcengineConfig::new(self.api_key.as_str(), resource))
    }

    /// 本地模型目录：`<data_dir>/models/asr/<档位>/`（与按需下载的安装位置一致）。
    pub fn local_model_dir(&self, data_dir: &Path) -> Option<PathBuf> {
        if self.provider != PROVIDER_LOCAL {
            return None;
        }
        let dir = self.local_dir.trim();
        if !dir.is_empty() {
            return Some(PathBuf::from(dir));
        }
        let tier = match self.local_tier.trim() {
            "480ms" => "480ms",
            _ => "160ms",
        };
        Some(data_dir.join("models").join("asr").join(tier))
    }

    /// 这份配置对应的识别方。本地模型目录缺文件时退回 `NoTranscriber`（入口提示去下载，不报错）。
    pub fn transcriber(&self, data_dir: &Path) -> Box<dyn Transcriber> {
        if self.provider == PROVIDER_LOCAL {
            if let Some(dir) = self.local_model_dir(data_dir)
                && dir.join("encoder.int8.onnx").is_file()
                && dir.join("tokens.txt").is_file()
            {
                let mut config = LocalConfig::new(dir);
                let ort_lib = self.ort_lib.trim();
                if !ort_lib.is_empty() {
                    config.runtime_lib = Some(PathBuf::from(ort_lib));
                }
                config.threads = 2;
                return Box::new(LocalTranscriber::new(config));
            }
            return Box::new(NoTranscriber);
        }
        match self.volcengine() {
            Some(config) => Box::new(VolcengineTranscriber::new(config)),
            None => Box::new(NoTranscriber),
        }
    }
}

const PROVIDER_VOLCENGINE: &str = "volcengine";
const PROVIDER_LOCAL: &str = "local";
