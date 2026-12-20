# 02 主要模块职责

## Rust 共享 crate

| 模块 | 职责 | 入口 / 关键文件 |
|---|---|---|
| `crates/qingjian-core` | 输入法引擎本体：`Engine` 门面；拼音解析、纠错、候选、排序、整句、双拼、注音、九宫格、英文模式、繁体、emoji/符号、手写、语音/滑行/算式接入 | `src/lib.rs`、`src/engine/`、`src/engine/mod.rs`、`src/zhuyin/`、`src/nine_key/` |
| `crates/qingjian-dictionary` | 词库加载（TSV / `.qj` mmap），按音节位置二分查询 | `src/lib.rs` |
| `crates/qingjian-translate` | 释义表 `Glossary`、词汇等级表 `LevelTable` | `src/lib.rs` |
| `crates/qingjian-learning` | 用户侧落盘：`FrequencyLearner`、`InputLog`、`UsageStats`、`VocabularyBook`、`figures` 统计 | `src/lib.rs` 及各子模块 |
| `crates/qingjian-predict` | 云联想 `CloudPredictor`（OpenAI 兼容）、释义兜底 `CloudGlossFiller`、`PredictConfig` | `src/lib.rs` |
| `crates/qingjian-voice` | 云端语音识别，实现 Core 的 `Transcriber`；火山引擎豆包流式识别 | `src/lib.rs` |
| `crates/qingjian-asr` | 本地语音识别（sherpa-onnx / ONNX Runtime），鸿蒙端本地 ASR 使用 | `src/lib.rs` |
| `crates/qingjian-lm` | bigram `BigramModel`、知意 `TrigramModel`、插值 `MixedModel` | `src/lib.rs` |
| `crates/qingjian-neural` | 本地神经模型：`hanzhang/`（`CharScorer`、`P2c`）、`zhiyi/`（选词） | `src/lib.rs`、`src/hanzhang/`、`src/zhiyi/` |
| `crates/qingjian-format` | `.qj` 数据容器（mmap 读、零拷贝视图、写入器、哈希索引） | `src/lib.rs` |
| `crates/qingjian-platform` | 桌面共用：`Config`（TOML）、`extra_dictionaries`、`protocol`（Windows Server↔DLL、`protocol::linux` Server↔前端） | `src/lib.rs` |
| `crates/qingjian-render` | 候选窗与状态条：帧数据 + 主题 → 场景树，画在 bamboo-slip 上 | `src/lib.rs`、`tests/snapshots/` |
| `crates/bamboo-slip` | 自绘 UI 引擎：场景树、布局、文字、动画、位图、控件库、窗口宿主 | `src/lib.rs` |
| `crates/bamboo-slip-i18n` | 界面文案多语言（`locales/*.toml` + `tr`） | `src/lib.rs` |
| `crates/qingjian-update` | 检查更新：`releases.json`、ed25519 验签、按平台/渠道挑版本 | `src/lib.rs` |
| `crates/qingjian-code` | 代码识别与高亮切片，输入法与剪贴板共用 | `src/lib.rs` |
| `crates/qingjian-shell` | 移动端共用壳逻辑：Engine 装配、Session、帧 JSON、store 读写、候选条画笔、外观/云端配置 | `src/lib.rs`、`src/session.rs`、`src/frame.rs`、`src/store/` |
| `crates/qingjian-clipboard` | 剪贴板历史 SQLite 存储与面板位置，平台无关 | `src/lib.rs` |
| `crates/qingjian-clipboard-sync` | 剪贴板设备间同步：配对、加密通道、合并、发现/扫描 | `src/lib.rs` |

## 平台壳与独立程序

| 模块 | 职责 | 入口 / 说明 |
|---|---|---|
| `apps/settings` | 三平台共用设置程序，画在 bamboo-slip 上，读写同一份配置；`--png <目录>` 截图 | `src/main.rs`；页面按 `docs/design/settings.md` |
| `apps/clipboard` | 青简剪贴板（独立进程，Windows/macOS）：监听复制、快捷键呼出、粘贴回原窗口 | `src/main.rs`、`src/system/{windows,macos,neon}/` |
| `apps/cli` | Core 验证工具：查询、逐键计时、日志回放、整句评测、常数扫描 | `src/main.rs` |
| `apps/macos` | IMK 壳：`app / host / imk / candidates / menubar / preferences` | `scripts/bundle.sh --install` |
| `apps/windows` | `server`（Engine+IPC+自绘候选窗/状态条）、`tsf`（TSF DLL）、`settings`（旧版兜底）、`installer`（Inno） | `apps/windows/README.md` |
| `apps/linux` | `server`（Engine+Unix socket）、`fcitx5`/`fcitx4`、`ibus`、`scripts`、`packaging`、`appimage` | `apps/linux/` 各 README |
| `apps/android` | `core`（Rust crate：Engine 装配 + Session + JNI，编成 `libqingjian_android.so`）+ `app`（Kotlin `InputMethodService` 壳、自绘键盘/面板/设置页） | `apps/android/README.md` |
| `apps/ohos` | `entry`（DevEco 单模块：ArkTS 主应用 + 输入法扩展）+ `core`（crate `qingjian-ohos`：`qingjian-shell` 的 C ABI 出口，编成 `libqingjian_ohos.so`） | 见 [06-ohos.md](06-ohos.md) |

## 鸿蒙端 ArkTS 目录（`apps/ohos/entry/src/main/ets/`）

| 目录/文件 | 职责 |
|---|---|
| `entryability/EntryAbility.ets` | 主应用生命周期：初始化 `ImeSession`/`ImePrefs`/`ImeShare`，加载 `pages/Index` |
| `inputmethod/InputMethodService.ets` | 输入法扩展入口：`ImeSession.init`、`ImePrefs.init`、`KeyFeedback.init`、`PanelController.onCreate`、`DataBootstrap.unpack`、`ImeShare.init` → `ImeEngine.start` → `ImeDataSync.sync` → `ImeSession.syncEngine` |
| `inputmethod/model/` | `ImeEngine`（NAPI 封装）、`ImeSession`（按键动作与同步）、`PanelController`（框架粘合）、`ImePrefs`（设置落盘）、`ImeState`（状态键）、`ImeShare`（共享目录路径）、`ImeDataSync`（扩展侧导入/通讯录/中转）、`ImeTransfer`（主应用↔扩展文件中转协议）、`PanelStores`（剪贴板/常用语）、`SecretStore`、`Recorder`、`SettingsJson`、`Native` 等 |
| `inputmethod/components/` | 键盘、候选条、各类面板（符号/表情/剪贴板/常用语/输入方式/功能/语音/手写）、设置面板 `SettingsPanel`、桌面模式等 |
| `inputmethod/pages/Index.ets` | 单入口页按 `ImeState.MODE` 组合子组件（输入法界面） |
| `pages/Index.ets` | 主应用三 tab（首页/生词本/设置）+ 二级页导航 |
| `pages/PanelPreview.ets` | 不接框架的面板预览页，真机校对布局用 |
| `settings/` | 主应用与扩展共用的设置页组件：`SettingsNav`、`SettingsUI`、`InputSettings`、`KeyboardSettings`、`AppearanceSettings`、`DictSettings`、`DataPages`、`NetworkSettings`、`LocalModelSettings`、`AssetDownloadSettings`、`AssetSources`、`AssetInstall`、`HandwritingSettings`、`LicensesPage`、`VocabView`、`ClipboardSettings`（主应用新增） |

## 工具

| 模块 | 职责 |
|---|---|
| `tools/dict-convert` | 生成词库数据 |
| `tools/gloss-gen` | 生成释义表 |
| `tools/corpus` | 生成语言模型 / emoji / 英文词表等 |
| `tools/release-sign` | 发版侧签名工具（`releases.json` 的 ed25519 签名） |

更多实现要点见 [notes/crate-notes.md](../notes/crate-notes.md)。
