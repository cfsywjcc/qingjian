# 02 主要模块职责

## 1. Rust 共享 crate（`crates/`）

| crate | 职责 | 关键入口 / 目录 |
|---|---|---|
| `qingjian-core` | 输入法内核：`Engine` 对外唯一门面。拼音/双拼/注音/九宫格/五笔（形码与混输）解析、纠错、候选生成与排序、整句（bigram/三元/神经重排）、候选译词注解、英文模式/中英混输、繁体输出、emoji/颜文字/符号、快捷候选（日期时间、算式、问字、v/u 表达式）、邮箱补全、通讯录、拆词、代码识别、手写与语音结果上屏、滑行解码、越南语 Telex、日语罗马音 | `src/lib.rs`、`src/engine/mod.rs`；子目录 `engine/{query,commit,setup,prediction,rescoring,panel,handwrite,voice,...}`、`parser/`、`candidate/`、`ranking/`、`sentence/`、`correction/`、`fuzzy/`、`shuangpin/`、`zhuyin/`、`nine_key/`、`shortcut/`、`calculation/`、`email/`、`contacts/`、`chaizi/`、`root_chart/`、`punctuation/`、`spacing.rs`、`traditional/`、`vietnamese/`、`japanese/`、`swipe/`、`panel/`、`code_scheme.rs` |
| `qingjian-dictionary` | 词库加载与查询（TSV / `.qj` mmap）：`Dictionary`、`WordList`（英文词表/音标）、`CodeTable`（五笔等形码码表）、`AuxCodeTable`（辅码码表）、`import`（TSV / Rime `.dict.yaml` / `.qj` 导入） | `src/dictionary/`、`src/aux_code_table/`、`src/code_table.rs`、`src/import/`、`src/word_list/` |
| `qingjian-translate` | 释义表 `Glossary`（`.qj`）、词汇等级表 `LevelTable`、`LayeredTranslator`（随包只读 + 用户个人覆盖层 `personal_glossary.rs`） | `src/glossary/`、`src/level_table.rs`、`src/layered_translator.rs`、`src/personal_glossary.rs` |
| `qingjian-learning` | 用户侧落盘：`FrequencyLearner`（词频、用户词、个人 n-gram、个人英文词、敲错表、降权表）、`InputLog`（输入日志）、`UsageStats`（输入统计）、`VocabularyBook`（生词本/词汇记录）、`PanelUsage`（面板常用排序）、`ClipboardHistory`、`PhraseBook` | `src/frequency_learner/`、`src/input_log.rs`、`src/usage_stats/`、`src/vocabulary/`、`src/panel_usage.rs`、`src/clipboard/`、`src/phrase_book/`、`src/encounter_log/` |
| `qingjian-predict` | 云联想 `CloudPredictor`（OpenAI 兼容接口）：候选、整句补全、问字、翻译、释义兜底 `CloudGlossFiller`、连接测试、用量统计；`PredictConfig` 对应 `[predict]` | `src/cloud_predictor.rs`、`src/chat_client/`、`src/gloss/`、`src/prompt.rs`、`src/reply/`、`src/cache.rs`、`src/usage/` |
| `qingjian-voice` | 云端语音识别：实现 Core 的 `Transcriber`；`VolcengineTranscriber`（火山引擎豆包流式识别，WebSocket + rustls，后台线程） | `src/volcengine/{transcriber,stream,protocol,running,...}.rs`、`src/tls.rs` |
| `qingjian-asr` | 本地离线语音识别：基于 ONNX Runtime 动态加载（`libloading`），供鸿蒙本地 ASR 与移动端离线识别使用；含 fbank 特征、流式解码 | `src/{transcriber,stream,model,fbank,ort_api,tokens}.rs` |
| `qingjian-lm` | 整句转换语言模型：`BigramModel`；知意三元 `TrigramModel`；插值 `MixedModel` | `src/bigram_model.rs`、`src/trigram/`、`src/mixed_model.rs` |
| `qingjian-neural` | 本地神经模型推理（candle）：`hanzhang/` 含章字级 Transformer（`CharScorer` 重排、`P2c` 按拼音生成整句）；`zhiyi/` 知意选词模型（含 ONNX 路径）；`ochw/` ochwpro 手写识别（`ochw` feature） | `src/hanzhang/`、`src/zhiyi/`、`src/ochw/`、`src/device.rs` |
| `qingjian-format` | `.qj` 数据容器：mmap 读取、零拷贝视图、写入器、哈希索引、`qjz`（gzip 压缩/解包与魔数识别） | `src/file/`、`src/layout/`、`src/view/`、`src/hash.rs`、`src/qjz/` |
| `qingjian-platform` | 桌面平台共用：`Config`（TOML，分节见 07）、`dirs`（用户目录）、`extra_dictionaries`、`resources`、`pronunciations`、`candidate_menu`（独立输入法候选右键菜单共用逻辑）、`protocol`（Windows Server↔DLL，`protocol::linux` Server↔前端） | `src/config/`、`src/protocol/`、`src/dirs.rs`、`src/extra_dictionaries.rs`、`src/candidate_menu.rs` |
| `qingjian-render` | 候选窗、候选条、展开面板、状态条、翻译面板、符号面板等：帧数据 + 主题 → bamboo-slip 场景树；`icon/` 线稿图标 | `src/frame/`、`src/keyboard/`、`src/panel/`、`src/strip/`、`src/status_bar/`、`src/theme/`、`src/icon/`、`tests/snapshots/` |
| `bamboo-slip` | 通用自绘 UI 引擎：场景树、布局（taffy）、文字（cosmic-text）、栅格（tiny-skia）、动画、控件库、窗口宿主（`host` feature） | `src/{scene,layout,text,canvas,animation,widget,app,fonts}/`；`examples/` |
| `bamboo-slip-i18n` | 界面文案多语言：`locales/*.toml` 编译期嵌入，`tr()` 按界面语言查 | `src/{catalog,locale}.rs` |
| `qingjian-update` | 检查更新：拉取 `releases.json`、ed25519 验签、按平台与渠道挑选新版本（只提示不安装） | `src/checker/`、`src/index/`、`src/target.rs`、`src/version.rs` |
| `qingjian-code` | 代码识别 `looks_like_code` 与粗切高亮 `highlight`（剪贴板与输入法共用；Core 经 `qingjian_core::code` 重导出） | `src/{kind,highlight,span}.rs` |
| `qingjian-shell` | 移动端平台无关壳：`assemble` 装配 Engine、`Session`（按键→Engine→Frame）、`Frame` JSON、`store`（无句柄数据读写）、`StripPainter` 候选条位图、`appearance`（主题/键盘配色/预览）、`cloud`/`voice` 配置与测试、`options.rs` | `src/{assembly,session,frame,store,strip,appearance,cloud,voice,options}.rs` 与同名目录 |
| `qingjian-clipboard` | 青简剪贴板：剪贴板条目模型、SQLite 历史存储、采集格式、面板位置、设置与热键、类型过滤 | `src/{store,item,capture,edge,settings,kind}/` |
| `qingjian-clipboard-sync` | 剪贴板设备间同步：配对（SPAKE2）、加密通道（snow/Noise）、记录合并、mDNS 发现与扫描、在线服务状态机 | `src/{channel,discovery,peers,record,service,identity}.rs` |

> `crates/qingjian-render`、`bamboo-slip`、`bamboo-slip-i18n` 为双许可（GPL-3.0-or-later 或商业许可，见各目录 `LICENSE.md`）。

## 2. 应用与平台壳（`apps/`）

| 模块 | 职责 | 入口与关键目录 |
|---|---|---|
| `apps/settings` | 三平台共用设置程序，画在 bamboo-slip 上，读写桌面同一份 `config.toml`；`--png <目录>` 按脚本截图；按 `support/` 平台支持表决定设置项可见性 | `src/main.rs`、`src/settings/`（各页）、`src/jobs/`（与输入法/Server 的请求通道）、`src/support/`、`src/offscreen/` |
| `apps/clipboard` | 青简剪贴板独立进程（Windows/macOS）：监听复制、全局快捷键呼出卡片面板、粘贴回原窗口；macOS 为 `QingjianClipboard.app` | `src/main.rs`、`src/app/`、`src/view/`、`src/system/{windows,macos,neon}/`、`src/link/` |
| `apps/cli` | Core 验证工具：拼音查询、逐键计时（`--typing`）、输入日志回放、整句评测、常数扫描、词表/模型调试、交互 REPL | `src/{main,args,repl,display,replay,eval,tuning,rescoring,wordlist,zhiyi,...}.rs` |
| `apps/macos` | macOS 输入法壳（IMK）：应用/宿主/IMK 适配/候选窗/菜单栏/旧版偏好设置；`scripts/bundle.sh` 打包安装 | `src/{app,host,imk,candidates,menubar,preferences}/`、`scripts/bundle.sh`、`Info.plist` |
| `apps/windows` | `server`（Server 进程：Engine + IPC + 自绘候选窗与状态条 + 面板状态机）、`tsf`（TSF DLL：COM 链路 + 管道客户端，不依赖 Engine 树，仅 dev 依赖 server 做协议测试）、`settings`（旧版 WinUI 3 设置，兜底）、`installer`（Inno Setup） | `server/src/{main,dispatch,ui,ipc,...}.rs`、`tsf/src/`、`settings/`、`installer/`、`scripts/`、`README.md` |
| `apps/linux` | `server`（Engine + Unix socket，读 `protocol::linux` 请求）、`fcitx5`（C++ 插件）、`fcitx4`（Ubuntu 22.04 适配）、`ibus`（Rust，zbus/D-Bus 第二前端）、`scripts`（用户级安装/卸载）、`packaging`（容器打 deb/rpm）、`appimage`（AppImage 构建与多发行版容器测试） | `server/src/main.rs`、`ibus/src/`、`fcitx5/`、`scripts/`、`packaging/build.sh`、`appimage/build.sh` |
| `apps/android/core` | Rust crate `qingjian-android`（cdylib `libqingjian_android.so`）：Engine 装配、`Session`、帧 JSON、store、`StripPainter`、JNI 出口；目前是 `qingjian-shell` 的平台无关实现的一份独立拷贝，改动需两边同步 | `src/{assembly,session,frame,store,strip,jni,appearance,cloud,voice}/`、`src/lib.rs` |
| `apps/android/app` | Android 应用模块 `app.qingjian.inputmethod`（Kotlin）：`InputMethodService` 壳、自绘键盘、候选条与工具栏、各类面板、浮动编辑框、语音、快捷翻译、剪贴板监听、设置页与首页 | `src/main/kotlin/app/qingjian/inputmethod/{service,keyboard,candidates,popup,panel,theme,voice,translate,clipboard,settings,core}/` |
| `apps/ohos/core` | Rust crate `qingjian-ohos`（cdylib `libqingjian_ohos.so`）：`qingjian-shell` 的 C ABI 出口，按职责分 `out.rs`（会话）、`panels.rs`（面板/候选条/配色）、`store.rs`（设置数据）、`cloud.rs`（云端/语音）、`assets.rs`（资源包校验与安装） | `src/lib.rs`、`src/{out,panels,store,cloud,assets,log}.rs` |
| `apps/ohos/entry` | 鸿蒙 NEXT 应用（DevEco 单模块 `entry`）：主应用 `EntryAbility`（首页/生词本/设置）+ 输入法扩展 `QingjianInputMethod`（ArkTS 自绘键盘、候选条、面板、悬浮编辑框、桌面模式状态栏）+ CMake/NAPI 桥（`libentry.so`） | `src/main/ets/{entryability,inputmethod,pages,settings}/`、`src/main/cpp/{CMakeLists.txt,napi_init.cpp}`、`src/main/resources/` |

## 3. 鸿蒙 ArkTS 目录（`apps/ohos/entry/src/main/ets/`）

| 路径 | 职责 |
|---|---|
| `entryability/EntryAbility.ets` | 主应用生命周期：初始化 `ImeSession`/`ImePrefs`/`ImeShare`，加载 `pages/Index` |
| `pages/Index.ets` | 主应用三 Tab（首页 / 生词本 / 设置）与二级页导航；读取扩展写出的状态快照 |
| `pages/PanelPreview.ets` | 不接输入法框架的面板预览页，真机校对键盘/面板布局用 |
| `settings/` | 主应用与扩展共用设置页：`SettingsNav`、`SettingsUI`、`InputSettings`、`KeyboardSettings`、`AppearanceSettings`、`DictSettings`、`HandwritingSettings`、`DataPages`、`NetworkSettings`、`LocalModelSettings`、`AssetDownloadSettings`、`AssetSources`、`AssetInstall`、`LicensesPage`、`PrivacyPage`、`ClipboardSettings`、`ShortcutSettings`、`VocabView` |
| `inputmethod/InputMethodService.ets` | 输入法扩展入口（`InputMethodExtensionAbility`）：初始化 `ImeSession`、`ImePrefs`、`KeyFeedback`、`PanelController`、`DataBootstrap`、`ImeShare`，启动引擎并同步 |
| `inputmethod/model/` | 模型层（见下表） |
| `inputmethod/components/` | 键盘与 UI 组件：`QwertyKeyboard`、`NineKeyKeyboard`、`ZhuyinKeyboard`、`SymbolPadKeyboard`、`KeyboardBoard`、`KeyCap`、`CandidateBar`、`CandidateExpand`、`TopBar`、`ToolbarTune`、`OhosBottomBar`、`PanelHead`、`SymbolPanel`、`EmojiPanel`、`ClipboardPanel`、`PiecesPanel`、`KeyboardPicker`、`FunctionsPanel`、`VoicePanel`、`HandwritePanel`、`PhraseEditor`、`ResizeOverlay`、`FloatBar`、`NoticeBar`、`DesktopCandidates`、`SettingsPanel`、`Glyph` 等 |
| `inputmethod/pages/Index.ets` | 输入法界面单入口页：按 `ImeState.MODE` 与状态组合子组件（键盘、面板、候选条、悬浮编辑框、桌面状态栏等） |
| `inputmethod/pages/StatusBar.ets` | 桌面常驻悬浮状态栏（`STATUS_BAR` 面板）：中/En、方案短名、标点全半角、进入软键盘；整条可拖动并落盘位置 |
| `inputmethod/data/` | `KeyLayout.ets` 键位/尺寸计算、`SymbolData.ets` 符号/颜文字数据 |

`inputmethod/model/` 主要文件：

| 文件 | 职责 |
|---|---|
| `Native.ets` | `libentry.so` 的 NAPI 封装与类型声明（`NativeFrame`、`NativeStripMeta`、`NativePalette` 等） |
| `ImeEngine.ets` | 对 `Native` 的静态封装：start/stop/reload、按键动作、选项/方案、面板/剪贴板/常用语、store、云端/语音、手写 |
| `ImeSession.ets` | 输入会话统一入口：把按键动作转成 `ImeEngine` 调用 → 得到帧 → 写成 `InputConnection` 操作 + AppStorage 状态；设置变更广播与 `syncEngine()` 全量同步；悬浮编辑框的输入重定向 |
| `ImeState.ets` | AppStorage 键常量、模式/形态枚举与状态守卫（`setString/setNumber/...` 只在变化时写入） |
| `ImePrefs.ets` | preferences（`qj_prefs`，优先共享沙箱 `dataGroupId`，失败退回本沙箱）读写、默认值、与 AppStorage/引擎选项双向同步 |
| `PanelController.ets` | 输入法框架粘合：面板创建/尺寸/显示模式、屏幕尺寸与方向变化、软键盘与桌面状态栏切换、子类型回调、键盘高度计算（屏高 × 0.38 × scale，贴底封顶 70%） |
| `ImeSubtype.ets` | 输入法子类型（中/英、各方案）定义与切换、校验绑定 |
| `KeyFeedback.ets`、`KeyRepeat.ets` | 按键反馈（声音/震动/弹窗）与长按连发 |
| `ImeShare.ets` | 共享沙箱目录探测与路径（`stateDir`、`incomingDir`、`exportDir`、`backupDir`、`restoreDir`、`manifestPath`、`outboxPath`、`inboxPath`） |
| `ImeTransfer.ets` | 主应用 ↔ 扩展的中转协议实现：设置补丁、命令队列、状态快照、导出、备份/恢复 |
| `ImeDataSync.ets` | 扩展启动/同步时消费主应用请求、导入 `incoming/` 词库、回写快照 |
| `ImeBackup.ets`、`ImeAssetInstall.ets` | 备份/恢复（zip + SHA-256 校验）与按需资源下载安装 |
| `DataBootstrap.ets` | 随包数据解包到沙箱（manifest 比对，失败重试） |
| `PanelStores.ets` | `ClipboardStore`、`PhraseStore`（剪贴板历史与常用语落盘） |
| `FloatingEditorModel.ets` | 悬浮编辑框的纯逻辑模型（缓冲、光标、字段、成对符号、分组） |
| `StripRenderer.ets`、`DesktopRenderer.ets` | 候选条位图与桌面候选窗位图的渲染/显示封装 |
| `CandidateBubble.ets`、`ChoicePopup.ets`、`GridSource.ets` | 长按气泡、候选气泡、LazyForEach 数据源 |
| `Palette.ets`、`ShuangpinKeys.ets`、`DeviceKind.ets` | 键盘主题配色缓存、双拼键印、设备类型判定 |
| `PhysicalKeys.ets`、`PhysicalDevice.ets` | 实体键盘按键映射与设备判定（桌面模式） |
| `SettingsJson.ets`、`Json.ets` | 壳与内核/中转文件的 JSON 类型定义 |
| `Recorder.ets`、`LocalVoiceState.ets` | 录音（PCM）与本地语音模型状态 |

## 4. 工具（`tools/`）

| 工具 | 职责 |
|---|---|
| `tools/dict-convert` | 产品数据生成：词库（TSV → `.qj`）、语言模型、领域词拆分、英文词表/音标、emoji、码表打包等（子命令见 `crate-notes.md`） |
| `tools/gloss-gen` | 用 LLM 批量生成释义表与多音字标注 |
| `tools/corpus` | 语料预处理脚本（Python / uv） |
| `tools/release-sign` | 发版侧给 `releases.json` 生成 ed25519 分离签名，客户端 `qingjian-update` 用内置公钥验证 |
| `tools/ochw-convert` | 手写模型（ochwpro）（PyTorch → FP16 safetensors / 字表）转换脚本 |
| `tools/eval`、`tools/docs`、`tools/release` | 评测脚本、文档辅助、发版辅助 |

## 5. 数据源与文档（`assets/`、`docs/`）

- `assets/`：随包数据源与样例——`icon/`（各平台图标源）、`emoji/`、`levels/`（CEFR-J / Octanove / JLPT 等级表）、`handwriting/`（ochw 模型）、`stroke/`、`sample/`、`store/`（应用商店素材与生成脚本）。各目录 README 写明来源与许可。
- `docs/`：`design/` 设计与决定、`plan/` 路线与待办、`notes/` 工程记录、`user/` 用户文档（官网渲染）、`i18n/` README 多语言译本、`wiki/` 本 Code Wiki。
- 详细实现要点（数据文件、常数、生成命令、踩坑）见 [`docs/notes/crate-notes.md`](../notes/crate-notes.md)。
