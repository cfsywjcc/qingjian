/**
 * 按需下载资源的清单：大文件的一键下载源、备用源、应下载的文件与校验值。
 * 基础词库、中文释义、英文词表、成语与手写模型随包；通用扩展词库、英文释义表、语言模型、语音模型
 * 都在这里按需下（前两者是 gzip 的 .qjz，装的时候由内核解开）。
 * 地址与 SHA-256 的出处见 docs/notes/ohos-ondemand-downloads.md（每次改这里同步那份文档）。
 * 下载源顺序约定：优先自己的仓库（cfsywjcc/qingjian、cgwlos/qingjian），再回落到上游 qingjian-team；
 * 首先链接必须是 GitHub（Gitee 仓库容易被封，不能放首先链接），Gitee 只作备用。
 * 自己的仓库用 tools/release/upload-own-releases.py 把缓存资源传到 Release 页（附件名与上游一致，manifest.json 一并上传）。
 * GitLab 镜像仓库（gitlab.com/qingjian-team/qingjian-dicts、qingjian-models）目前没有 Release / Package 附件，
 * 暂不能补充为备用下载链接；后续在 GitLab 发布同名附件后，把地址追加到对应 urls 末尾即可。
 * 自定义链接走「安全粘贴」按钮读剪贴板，不接受手输输入框——输入法扩展里没有输入焦点，输入框没法用。
 */

/** 一份可下载资源 */
export interface AssetSource {
  /** 传给内核的 kind：dict / lm / asr */
  kind: string;
  name: string;
  /** 一句话说明这份资源干什么、不下会怎样 */
  desc: string;
  /** 下载到本地后的原始文件名（写进说明，链接失效时用户能照着找） */
  file: string;
  /** 解压后的目标与体积描述 */
  installed: string;
  /** 一键下载的主源 / 备源（按顺序尝试：主源不通换备源；主源不得是 Gitee，Gitee 仓库容易被封，只能放最后备用） */
  urls: string[];
  /** 原始下载包的 SHA-256；自定义链接没有可信哈希时留空，内核跳过校验 */
  sha256: string;
  /** 原始包字节数，仅用于显示 */
  bytes: number;
  /** 语音模型的档位，只有 asr 用 */
  tiers?: string[];
}

/** 自己的两个仓库（优先）：GitHub 主源、Gitee 备用；资源上传见 tools/release/upload-own-releases.py */
const OWN_GH = 'https://github.com/cfsywjcc/qingjian/releases/download';
const OWN_GITEE = 'https://gitee.com/cgwlos/qingjian/releases/download';
/** 上游词库 / 模型仓库（自己的仓库没有的标签或自己的仓库不可用时回落） */
const UPSTREAM_DICTS_GH = 'https://github.com/qingjian-team/qingjian-dicts/releases/download';
const UPSTREAM_DICTS_GITEE = 'https://gitee.com/qingjian-team/qingjian-dicts/releases/download';
/** 语言模型的 tar.gz 分块：Release 附件名见 manifest.json；自己的仓库优先，再回落上游 */
const LM_BASE_OWN_GH = `${OWN_GH}/lm-v1.0.0`;
const LM_BASE_OWN_GITEE = `${OWN_GITEE}/lm-v1.0.0`;
const LM_BASE_GH = 'https://github.com/qingjian-team/qingjian-models/releases/download/lm-v1.0.0';
const LM_BASE_GITEE = 'https://gitee.com/qingjian-team/qingjian-models/releases/download/lm-v1.0.0';
const ASR_BASE_OWN = `${OWN_GH}/asr-models`;
/** 原始发布仓库（https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models），作为语音模型的备用下载节点 */
const ASR_BASE = 'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models';
/** 语音模型的 ModelScope 镜像（国内可直连）：480ms 用 adaada88 的仓库；160ms 用 rqxjqr 的仓库（已上传，大小与 SHA-256 与上游一致） */
const ASR_MODELSCOPE_480 = 'https://www.modelscope.cn/models/adaada88/sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-punct-int8/resolve/master';
const ASR_MODELSCOPE_160 = 'https://www.modelscope.cn/models/rqxjqr/sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8/resolve/master';

/** 界面清单：顺序即显示顺序。手写两个文件分别下载，各占一行。 */
export const ASSET_SOURCES: AssetSource[] = [
  {
    kind: 'dict',
    name: '通用扩展词库',
    desc: '更全的常用词，不装时基础词库照常出候选',
    file: 'general.qjz（gzip，解开为 general.qj）',
    installed: '约 64 MB',
    urls: [
      `${OWN_GH}/general-v1.0.1/general.qjz`,
      `${OWN_GITEE}/general-v1.0.1/general.qjz`,
      `${UPSTREAM_DICTS_GH}/general-v1.0.1/general.qjz`,
      `${UPSTREAM_DICTS_GITEE}/general-v1.0.1/general.qjz`
    ],
    sha256: 'd42ec2a20193396aaa967b1f2e05e31dfbc5bac790465b6464b975f4e439672b',
    bytes: 22654704
  },
  {
    kind: 'glossary',
    name: '英文释义表',
    desc: '青简翻译（中译英）用；不装只是该功能没有本地词表，输入与候选完全不受影响',
    file: 'glossary-en.qjz（gzip，解开为 glossary-en.qj）',
    installed: '约 14.8 MB',
    urls: [
      `${OWN_GH}/glossary-en-v1.0.0/glossary-en.qjz`,
      `${OWN_GITEE}/glossary-en-v1.0.0/glossary-en.qjz`,
      `${UPSTREAM_DICTS_GH}/glossary-en-v1.0.0/glossary-en.qjz`,
      `${UPSTREAM_DICTS_GITEE}/glossary-en-v1.0.0/glossary-en.qjz`
    ],
    sha256: '17f0b54d167736593373555686fa06a157e3af87d7b55b73e339a587cc70d80f',
    bytes: 5678168
  },
  {
    kind: 'glossary-zh',
    name: '中文释义表',
    desc: '输入英文单词时给中文意思；不装只是没有这层释义，打字与中文输入不受影响',
    file: 'glossary-zh.qjz（gzip，解开为 glossary-zh.qj）',
    installed: '约 2.9 MB',
    urls: [
      `${OWN_GH}/glossary-zh-v1.0.0/glossary-zh.qjz`,
      `${OWN_GITEE}/glossary-zh-v1.0.0/glossary-zh.qjz`,
      `${UPSTREAM_DICTS_GH}/glossary-zh-v1.0.0/glossary-zh.qjz`,
      `${UPSTREAM_DICTS_GITEE}/glossary-zh-v1.0.0/glossary-zh.qjz`
    ],
    sha256: 'd609ecb78ab1694d0f693b17e1a3e9a2b2b358957d1e165208d3edbc376c3a45',
    bytes: 959801
  },
  {
    kind: 'lm',
    name: '语言模型',
    desc: '整句更通顺，不装时自动降级到词频整句',
    file: 'lm-v1.0.0.tar.gz（分块 part1，解开取 lm.qj）',
    installed: '约 43 MB',
    urls: [
      `${LM_BASE_OWN_GH}/lm-v1.0.0.tar.gz.part1`,
      `${LM_BASE_OWN_GITEE}/lm-v1.0.0.tar.gz.part1`,
      `${LM_BASE_GH}/lm-v1.0.0.tar.gz.part1`,
      `${LM_BASE_GITEE}/lm-v1.0.0.tar.gz.part1`
    ],
    sha256: '34c7e5f95874726de7fa4e1808e140083266facf00fe1dc3c391427d4538ea7f',
    bytes: 19257224
  },
  {
    kind: 'asr',
    name: '本地语音模型',
    desc: '离线语音识别用的模型；下载后无需联网即可识别',
    file: 'sherpa-onnx-x-asr-<档位>-...-2026-06-05.tar.bz2（解开取 5 个运行文件）',
    installed: '约 172 MB',
    urls: [
      `${ASR_BASE}/sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2`
    ],
    sha256: '8a6fca056e1a342546edd78be4d50274e2c01898e7b8ae8fc336f6410319c399',
    bytes: 133898007,
    tiers: ['160ms', '480ms']
  }
];

/** 语音模型两个档位的下载地址与校验（切档时按 tier 取） */
export function asrFileName(tier: string): string {
  return tier === '480ms'
    ? 'sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2'
    : 'sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2';
}

/** 语音模型主下载地址：优先自己的 GitHub 仓库（tools/release/upload-own-releases.py 上传到 asr-models Release） */
export function asrUrl(tier: string): string {
  return `${ASR_BASE_OWN}/${asrFileName(tier)}`;
}

/** 语音模型下载源顺序：自己的仓库优先；再回落魔搭社区（国内快），最后 k2-fsa 原始发布仓库（备用节点） */
export function asrUrls(tier: string): string[] {
  const own = `${ASR_BASE_OWN}/${asrFileName(tier)}`;
  if (tier === '480ms') {
    return [own, `${ASR_MODELSCOPE_480}/${asrFileName(tier)}`, `${ASR_BASE}/${asrFileName(tier)}`];
  }
  return [own, `${ASR_MODELSCOPE_160}/${asrFileName(tier)}`, `${ASR_BASE}/${asrFileName(tier)}`];
}

export function asrSha(tier: string): string {
  return tier === '480ms'
    ? 'fa5f63d618e5a01526e275a358bb7772e403f84808a4769fba52cffd8160bf74'
    : '8a6fca056e1a342546edd78be4d50274e2c01898e7b8ae8fc336f6410319c399';
}
