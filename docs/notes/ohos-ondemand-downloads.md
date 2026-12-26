# 鸿蒙端随包数据：resfile 直读与离线资源清单

**2026-12-26 起应用完全离线，随包数据全部改走 resfile**：词库、释义表、语言模型、语音模型等以成品
文件放 `entry/src/main/resources/resfile/data/`，系统安装 HAP 时自动解出、运行时经
`context.resourceDir` 只读直用——**没有解包、没有解压安装步骤**（原先的 rawfile → filesDir 解包
DataBootstrap、按需下载、qj_asset 安装全部下线）。`module.json5` 已注释掉
`ohos.permission.INTERNET`，设置页「资源下载」入口已移除（`AssetDownloadSettings.ets`、
`LocalModelSettings.ets`、`AssetSources.ets`、`AssetInstall.ets`、`DataBootstrap.ets`、
`ImeAssetInstall.ets` 已删除）。

## 一、随包清单（stage-data.py 生成）

打包脚本 `apps/ohos/scripts/stage-data.py` 把成品拷进 `resfile/data/`（压缩包缓存先在本机核对
SHA-256 再解开）：

| resfile/data/ | 内容 | 来源压缩包 | SHA-256 前 8 位 |
|---|---|---|---|
| dict.qj | 基础词库（引擎硬依赖） | data/generated | — |
| english.qj、dicts/idioms.qj、wubi86.qj | 英文词表、成语、五笔 | data/generated | — |
| dicts/general.qj | 通用扩展词库（约 64 MB） | general-v1.0.1.qjz | `d42ec2a2…` |
| glossary-en.qj | 英文释义表 | glossary-en-v1.0.0.qjz | `17f0b54d…` |
| glossary-zh.qj | 中文释义表 | glossary-zh-v1.0.0.qjz | `d609ecb7…` |
| lm.qj | 语言模型（约 43 MB） | lm-v1.0.0.tar.gz | `34c7e5f9…` |
| models/asr/480ms/（5 个运行文件） | 语音模型（仅 480ms 档） | sherpa-onnx … 480ms … .tar.bz2 | `fa5f63d6…` |
| handwriting/ | 手写模型 | assets/handwriting | — |
| emoji-*.tsv、levels-*.tsv | emoji 与词汇等级表 | assets/ | — |

语音模型只随包 **480ms（高准确率）** 一档，160ms 不再分发（`ImePrefs.voiceLocalTier()` 缺省 480ms）。
成品总量约 308 MB；`resfile/data` 整目录 gitignore，构建前跑 `python apps/ohos/scripts/stage-data.py` 生成。

## 二、运行时直读（无安装流程）

- 引擎装配：`InputMethodService.onCreate` 直接 `ImeEngine.start(`${context.resourceDir}/data`, userDir)`；
  词库 `.qj` 由内核 mmap，resfile 在安装后是真文件、应用可读。
- 语音模型：`models/asr/480ms` 目录绝对路径写进 `ImePrefs.voiceLocalDir()`，内核按 local_dir 加载；
  扩展启动时校验 encoder 存在，失效（升级后旧配置指错目录）就重指 resfile 并置就绪。
- 学习数据（可写）仍在共享沙箱 / `filesDir/user`，与只读的 resfile 分离；备份 / 恢复里的
  `resources` 范围只读备份，恢复时跳过（资源随包自动就位）。
- `qj_asset`（`apps/ohos/core/src/assets.rs`）仅剩 `status` 查询还在用（备份 / 生词本判断资源就位）；
  install / remove 已无调用方。

## 三、压缩包缓存来源（维护者打包前准备）

- 词库与语言模型：`tools/release/data-fetch.sh` 取到 `target/release-data/`。
- 语音模型 tar.bz2 放 `model/downloads/`（gitignore 已忽略 `/model`）：
  - 480ms：`sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2`，
    字节 `133,895,136`，SHA-256 `fa5f63d618e5a01526e275a358bb7772e403f84808a4769fba52cffd8160bf74`
    - 上游：<https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2>
    - ModelScope 镜像：<https://www.modelscope.cn/models/adaada88/sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-punct-int8/resolve/master/sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2>
  - 160ms（不再随包，仅备查）：字节 `133,898,007`，SHA-256 `8a6fca056e1a342546edd78be4d50274e2c01898e7b8ae8fc336f6410319c399`。
  - 许可 **Apache-2.0**（上游 X-ASR `Gilgamesh-J/X-ASR` 与 sherpa-onnx `k2-fsa/sherpa-onnx`），
    模型选型见 `docs/design/harmony-local-asr.md`。

## 四、历史方案（已下线）

- 2026-12-12 按需下载（一键下载 / 备源切换 / 流式进度 / 自定义链接）。
- 2026-12-26 上半场短暂启用的「压缩包进 rawfile、首启 DataBootstrap 本地解装」方案：resfile 直读
  免掉了首启十几秒解包等待与临时文件，两者都已下线，细节留档在 git 历史。
