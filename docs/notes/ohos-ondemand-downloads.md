# 鸿蒙端随包 / 按需下载的数据：地址与校验

安装包瘦身（2026-12-12 方案）后，**五样按需下载**：通用扩展词库、英文释义表、中文释义表、语言模型、语音模型。
基础词库 `dict.qj`（引擎硬依赖，必须明文）、英文词表、成语与手写模型随包。
五样在壳里都是可选的：general 少些词、glossary-en 只服务青简翻译、glossary-zh 只影响「输入英文单词时显示中文释义」、
lm 缺失降级词频整句、asr 未接。下载地址与哈希全部 2026-12-12～13 实测可访问。

**下载源顺序约定**：优先自己的两个仓库（GitHub `cfsywjcc/qingjian`、Gitee `cgwlos/qingjian`），再回落到上游 `qingjian-team`。
所有资源下载的首先链接都不能是 Gitee（Gitee 仓库容易被封），所以自己的仓库也是 GitHub 在前、Gitee 在后；GitLab 镜像仓库
（`gitlab.com/qingjian-team/qingjian-dicts`、`qingjian-models`）目前 Releases 与 Package Registry 都是空的，暂不能作为下载源。
自己的仓库用 `tools/release/upload-own-releases.py` 上传本地缓存：脚本按下面的标签与附件名在 Release 页建同名发行版，并从上游取同一份
`manifest.json` 一起上传（Windows 设置端会校验它）；未上传或上传失败时仍会自动回落到上游地址。

> 上传需要令牌：`$env:GITHUB_TOKEN`（`cfsywjcc/qingjian`）、可选 `$env:GITEE_TOKEN`（`cgwlos/qingjian`，单附件上限 100MB，
> 语音模型约 128MB 会被跳过）。脚本不保存令牌；已有同大小附件会跳过，可重复运行。

## 一、通用扩展词库 general.qj（64.4 MB → qjz 21.6 MB）

来源词库仓库 `qingjian-team/qingjian-dicts`，Release 附件本身就是 gzip 压缩态 `.qjz`，
下载后 gzip 解成 `general.qj`（`.qjz` 格式见 `crates/qingjian-format/src/qjz/`，可直接 `qjz::unpack`）。

- 自己的 GitHub（主源）：<https://github.com/cfsywjcc/qingjian/releases/download/general-v1.0.1/general.qjz>
- 自己的 Gitee（备用）：<https://gitee.com/cgwlos/qingjian/releases/download/general-v1.0.1/general.qjz>
- 上游回落：GitHub <https://github.com/qingjian-team/qingjian-dicts/releases/download/general-v1.0.1/general.qjz> / Gitee <https://gitee.com/qingjian-team/qingjian-dicts/releases/download/general-v1.0.1/general.qjz>
- SHA-256（压缩态 `.qjz`）：`d42ec2a20193396aaa967b1f2e05e31dfbc5bac790465b6464b975f4e439672b`
- 本地缓存：`target/release-data/dicts/general-v1.0.1.qjz`（22,654,704 字节，哈希已核对）
- 标签 `general-v1.0.1` 来自 `tools/release/dicts.lock`；SHA 一致才解开，别跳过校验。
- 其余随包词库同规则：`<标签>/<id>.qjz`，见 `dicts.lock` 与 `tools/release/dicts-fetch.py`。

## 二、英文释义表 glossary-en.qj（14.8 MB → qjz 5.68 MB）

与通用词库同一个仓库、同一套规则：Release 附件就是 gzip 的 `.qjz`，解开为 `glossary-en.qj`，
落 `data_dir/glossary-en.qj`，内核 `packed_or_tsv(data_dir, "glossary-en")` 就能找到。

- 自己的 GitHub（主源）：<https://github.com/cfsywjcc/qingjian/releases/download/glossary-en-v1.0.0/glossary-en.qjz>
- 自己的 Gitee（备用）：<https://gitee.com/cgwlos/qingjian/releases/download/glossary-en-v1.0.0/glossary-en.qjz>
- 上游回落：GitHub <https://github.com/qingjian-team/qingjian-dicts/releases/download/glossary-en-v1.0.0/glossary-en.qjz> / Gitee <https://gitee.com/qingjian-team/qingjian-dicts/releases/download/glossary-en-v1.0.0/glossary-en.qjz>
- SHA-256（压缩态 `.qjz`）：`17f0b54d167736593373555686fa06a157e3af87d7b55b73e339a587cc70d80f`
- 本地缓存：`target/release-data/dicts/glossary-en-v1.0.0.qjz`（5,678,168 字节，哈希已核对）
- 标签 `glossary-en-v1.0.0` 来自 `tools/release/dicts.lock`。
- **为什么不随包**：它是包内单项第二大（5.68 MB 压缩态），且在 `assembly.rs` 里是完全可选的——
  缺失时 `if english_glossary.is_file()` 整段跳过，只少英文释义，中文输入完全不受影响。
- 另有既成的下载落点约定 `user_dir/glossaries/glossary-<lang>.qj`（`qingjian-translate::downloaded_glossary`，
  优先于随包表）；鸿蒙端当前走 `data_dir` 同构路径，两者不冲突。

## 三、中文释义表 glossary-zh.qj（2.9 MB → qjz 0.96 MB）

- 自己的 GitHub（主源）：<https://github.com/cfsywjcc/qingjian/releases/download/glossary-zh-v1.0.0/glossary-zh.qjz>
- 自己的 Gitee（备用）：<https://gitee.com/cgwlos/qingjian/releases/download/glossary-zh-v1.0.0/glossary-zh.qjz>
- 上游回落：GitHub <https://github.com/qingjian-team/qingjian-dicts/releases/download/glossary-zh-v1.0.0/glossary-zh.qjz> / Gitee <https://gitee.com/qingjian-team/qingjian-dicts/releases/download/glossary-zh-v1.0.0/glossary-zh.qjz>
- SHA-256（压缩态 `.qjz`）：`d609ecb78ab1694d0f693b17e1a3e9a2b2b358957d1e165208d3edbc376c3a45`
- 本地缓存：`target/release-data/dicts/glossary-zh-v1.0.0.qjz`（959,801 字节，哈希已核对）
- **谁在用**：`assemble()` 里 `with_english_translator` 装的就是这份（`glossary_path(..., Language::Chinese)`），
  作用是**输入英文单词时候选里显示中文意思**。缺失时 `if english_glossary.is_file()` 整段跳过，只少这层释义，
  打字、中文输入、候选都正常。因为它是可感知体验项，移出是用户明确要求，默认建议装回。

## 四、语言模型 lm.qj（42.7 MB → tar.gz 19 MB）

来源模型仓库 `qingjian-team/qingjian-models`，Release 附件按 manifest 分块（当前只有 1 块），
下载分块拼回 `lm-v1.0.0.tar.gz`，解包取里面的 `lm.qj`。

- 自己的 GitHub（主源）：<https://github.com/cfsywjcc/qingjian/releases/download/lm-v1.0.0/lm-v1.0.0.tar.gz.part1>
- 自己的 Gitee（备用）：<https://gitee.com/cgwlos/qingjian/releases/download/lm-v1.0.0/lm-v1.0.0.tar.gz.part1>
- 上游回落（同路径）：GitHub <https://github.com/qingjian-team/qingjian-models/releases/download/lm-v1.0.0/lm-v1.0.0.tar.gz.part1> / Gitee <https://gitee.com/qingjian-team/qingjian-models/releases/download/lm-v1.0.0/lm-v1.0.0.tar.gz.part1>
- SHA-256（拼回的 `.tar.gz`）：`34c7e5f95874726de7fa4e1808e140083266facf00fe1dc3c391427d4538ea7f`
- 本地缓存：`target/release-data/models/lm-v1.0.0.tar.gz`（19,257,224 字节，哈希已核对）
- 逻辑见 `tools/release/models-fetch.py`；`crates/qingjian-shell/src/assembly.rs` 在 `lm.qj` 缺失时
  自动降级到词频整句，所以不随包是安全的。

## 五、语音模型 sherpa-onnx ASR（约 128 MB 解包 / 133.9 MB 压缩包）

设计文档 `docs/design/harmony-local-asr.md` 已选定并给出校验值：流式 Zipformer Transducer、
中英双语、带标点、int8，两个延迟档共用多数文件但 `encoder.int8.onnx` 不同，不能混用。

- **原始发布仓库（备用下载节点）**：<https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models>（`asr-models` 标签，2026-12-21 核对过两个附件名与字节数均与本地一致；自己的仓库未上传或不可用时自动回落到这里）
- 160ms 自己的 GitHub（主源）：<https://github.com/cfsywjcc/qingjian/releases/download/asr-models/sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2>
  - 字节 `133,898,007`，SHA-256 `8a6fca056e1a342546edd78be4d50274e2c01898e7b8ae8fc336f6410319c399`
  - 备用节点（k2-fsa 原始发布）：<https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2>
- 480ms 自己的 GitHub（主源）：<https://github.com/cfsywjcc/qingjian/releases/download/asr-models/sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2>
  - 字节 `133,895,136`，SHA-256 `fa5f63d618e5a01526e275a358bb7772e403f84808a4769fba52cffd8160bf74`
  - 回落顺序：ModelScope（国内更快）<https://www.modelscope.cn/models/adaada88/sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-punct-int8/resolve/master/sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2> → 备用节点（k2-fsa 原始发布）<https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2>
  - 160ms 的 ModelScope 节点（`rqxjqr` 仓库，2026-12-21 核对可下载，字节数 133,898,007、SHA-256 与上游一致）：<https://www.modelscope.cn/models/rqxjqr/sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8/resolve/master/sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2>
  - 160ms 回落顺序：自己的仓库 → ModelScope 160ms → 备用节点（k2-fsa 原始发布仓库）。
- 许可 **Apache-2.0**：上游 X-ASR（`Gilgamesh-J/X-ASR`）与 sherpa-onnx（`k2-fsa/sherpa-onnx`）均为 Apache-2.0；在 ModelScope 发布时许可证选 Apache-2.0，并署名 X-ASR / k2-fsa。下载/安装/断点重试流程见 `docs/design/harmony-local-asr.md`「下载与安装流程」。
- **当前 HAP 里并没有语音模型**：2026-12-20 起移除了测试期的随包拷贝（`BundledAsr` 与 `scripts/stage-asr-model.py`），恢复为纯按需在线下载，不占包体积。

## 六、手写模型 ochwpro（3.3 MB）— 随包，不下载

`assets/handwriting/` 里是转换后的 FP16 权重，由上游 PyTorch checkpoint 转换而来；两份文件都随包，
开箱即用（`stage-data.py` 的 `HANDWRITING`）。上游没有可直接下载的成品，所以设置页不提供这一项。

- 训练代码仓库：<https://github.com/ximeiorg/ochwpro>
- 权重原始文件：<https://www.modelscope.cn/models/bikeand/ochwpro/resolve/master/ochwpro-final.pt>
- 字符表原始文件：<https://www.modelscope.cn/models/bikeand/ochwpro/resolve/master/char_index.json>
  - `assets/handwriting/char_index.json` SHA-256：`171cf2ac23731428ac9dd28f64be82dece5f66a0ca3d674ffb3b567b51532176`
- 分发用成品 `assets/handwriting/ochw_model_fp16.safetensors` SHA-256：
  `a920c11705aa70fd2a4afe45afbfcb3f500dec7904c3a93107ed137c6656024d`
- 转换脚本在仓库内 `tools/ochw-convert/convert.py`，命令：上面两个 curl 下载后
  `python tools/ochw-convert/convert.py ochwpro-final.pt char_index.json`。
- **注意**：上游未标许可，训练数据 CASIA-OLHWDB 的再分发条款发布前要确认（见 `assets/handwriting/README.md`
  与 `docs/design/harmony-handwriting.md`）。随包分发同样受这条约束。
- 上游 ModelScope 仓库只有 `.pt` / `.onnx` / `.mnn`，**没有**内核要的 `ochw_model_fp16.safetensors`，
  所以没有可一键下载的同款成品；成品只能由仓库里的 `tools/ochw-convert/convert.py` 生成后随包。

## 设置页接入（2026-12-12 实现）

入口：主应用设置主页「其他 → 资源下载」与键盘面板设置根列表「资源下载」，共用
`apps/ohos/entry/src/main/ets/settings/AssetDownloadSettings.ets`。每份资源：一键下载（主源失败自动换备源）、
流式下载进度（百分比 + 已收/总 MB）与取消、装好后删除、校验不过不覆盖；自定义链接走系统 PasteButton
授权后读剪贴板（**不用输入框**——输入法扩展没有输入焦点），左边有只读的链接显示区，页面显示要下载的文件名与 SHA-256。
下载链：`http.requestInStream` 落盘到 `filesDir/asset-download/` →
`Native.asset({op:'install',...})` → Rust `apps/ohos/core/src/assets.rs` 验 SHA-256 + 解压 + 落盘到 dataDir。
Rust 侧新增的 C ABI `qj_asset` 经 `napi_init.cpp` 包成 `asset()`；`kind: 'bundle'` 另作随包 `.qjz` 的首启解压用。
