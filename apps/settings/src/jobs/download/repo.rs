//! 从哪个仓库下：模型仓库还是词库仓库。两个仓库在 GitHub 与 Gitee 上各一份，附件一模一样；
//! GitHub 为主源，Gitee 只作最后备用（Gitee 仓库容易被封，不能当首先链接）。

/// 设了它就只从这个地址下（本机起个静态文件服务测下载用）：Release 附件是 `<地址>/<标签>/<文件>`，仓库里的文件是 `<地址>/<路径>`。
const MIRROR_ENV: &str = "QINGJIAN_DOWNLOAD_MIRROR";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Repo {
    Models,
    Dicts,
}

impl Repo {
    fn name(self) -> &'static str {
        match self {
            Self::Models => "qingjian-models",
            Self::Dicts => "qingjian-dicts",
        }
    }

    /// Release 附件的地址前缀，后面接 `/<标签>/<文件>`。优先自己的仓库（GitHub 主源、Gitee 备用），
    /// 再回落上游 qingjian-team；首先链接必须是 GitHub，Gitee 只作备用。
    /// 自己的仓库由 `tools/release/upload-own-releases.py` 上传（标签、附件名、manifest.json 与上游一致）；
    /// 几个地址同时取清单，先回来的先用，先回来的那边也排在分块下载前面。
    pub fn release_hosts(self) -> Vec<String> {
        if let Some(mirror) = mirror() {
            return vec![mirror];
        }
        let name = self.name();
        vec![
            "https://github.com/cfsywjcc/qingjian/releases/download".to_owned(),
            "https://gitee.com/cgwlos/qingjian/releases/download".to_owned(),
            format!("https://github.com/qingjian-team/{name}/releases/download"),
            format!("https://gitee.com/qingjian-team/{name}/releases/download"),
        ]
    }

    /// 仓库 main 分支里文件的地址前缀，后面接 `/<路径>`。
    pub fn raw_hosts(self) -> Vec<String> {
        if let Some(mirror) = mirror() {
            return vec![mirror];
        }
        let name = self.name();
        vec![
            format!("https://raw.githubusercontent.com/qingjian-team/{name}/main"),
            format!("https://gitee.com/qingjian-team/{name}/raw/main"),
        ]
    }
}

fn mirror() -> Option<String> {
    std::env::var(MIRROR_ENV)
        .ok()
        .map(|value| value.trim_end_matches('/').to_owned())
        .filter(|value| !value.is_empty())
}
