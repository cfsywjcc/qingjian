# 06 鸿蒙端专题

## 1. 组成

```
apps/ohos/
├── build-profile.json5 / hvigorfile.ts       DevEco 工程配置（HarmonyOS，targetSdk 26.0.0）
├── core/                                     Rust crate qingjian-ohos（C ABI 出口）
│   └── src/{lib,out,panels,store,cloud,assets,log}.rs
└── entry/src/main/
    ├── module.json5                          主应用 EntryAbility + 输入法扩展 QingjianInputMethod
    ├── cpp/                                  CMakeLists.txt（cargo 编 .so）+ napi_init.cpp → libentry.so
    ├── ets/
    │   ├── entryability/EntryAbility.ets     主应用入口
    │   ├── pages/Index.ets                   主应用三 Tab（首页 / 生词本 / 设置）+ 二级页
    │   ├── pages/PanelPreview.ets            不接框架的面板预览页（真机校对布局）
    │   ├── inputmethod/
    │   │   ├── InputMethodService.ets        输入法扩展入口
    │   │   ├── model/                        引擎/会话/面板/设置/中转/存储模型（30+ 文件）
    │   │   ├── components/                   键盘、候选条、各面板、悬浮编辑框、状态栏等（28 个组件）
    │   │   ├── data/                         KeyLayout、SymbolData
    │   │   └── pages/{Index,StatusBar}.ets   输入法界面单入口 + 桌面常驻状态栏
    │   └── settings/                         主应用与扩展共用的设置页组件
    └── resources/                            字符串、颜色、图标、rawfile（随包数据/模型）
```

## 2. 两个进程 / 沙箱

| | 主应用 `EntryAbility` | 输入法扩展 `QingjianInputMethod`（`InputMethodExtensionAbility`） |
|---|---|---|
| 入口 | `entryability/EntryAbility.ets` | `inputmethod/InputMethodService.ets` |
| 页面 | `pages/Index.ets`（首页 / 生词本 / 设置） | `inputmethod/pages/Index.ets` + 键盘/面板/桌面状态栏 |
| 引擎 | 无（`ImeEngine.handle = 0`） | `ImeEngine.start(dataDir, userDir)`，原生 `libqingjian_ohos.so` 在扩展进程内 |
| Store 访问 | 不直接读写扩展数据；读 `ime-to-main.json` 快照、写 `main-to-ime.json` 请求 | 真正执行统计/生词本/词库/剪贴板/学习数据读写、导出/备份/恢复 |
| 共享资源 | `ImeShare` 探测共享目录；`ImePrefs` 优先用共享 `dataGroupId` 的 preferences | 同左 |
| 权限/能力 | UI、文件选择、导出目标选择、资源下载管理 | 键盘、候选、面板、引擎、模型安装、剪贴板监听（安全控件） |

共享沙箱由 `module.json5` 的 `dataGroupIds` 声明（当前列 `group.1516753898738609178` 与 `qingjian`，运行时按序探测被当前签名 profile 授权的一个）。未批下来或探测失败时，`ImeShare.groupDir()` 为空，相关功能静默降级（本地存储 + 提示不可用），输入法照常工作。

## 3. 初始化与数据解包

### 3.1 扩展启动顺序（`InputMethodService.ets`）

```
ImeSession.init → ImePrefs.init → KeyFeedback.init → PanelController.onCreate
  → DataBootstrap.unpack(resourceManager, filesDir)   // 随包数据解到 filesDir/data
  → ImeShare.init(context)                            // 异步探测共享目录
  → ImeEngine.start(dataDir, userDir)                 // qj_create，装配 Engine
  → ImeDataSync.sync(context)                         // 导入 incoming/、消费 main-to-ime.json
  → ImeSession.syncEngine()                           // 全量同步方案/外观/选项/云端/语音/子类型
```

### 3.2 `DataBootstrap`（随包数据）

- `apps/ohos/scripts/stage-data.py` 把产品 `.qj`（或样例数据）拷入 `rawfile/data/` 并写 `manifest.json`（文件名 → 字节数）。
- 首启：读取 rawfile manifest 与沙箱 `filesDir/data/manifest.json` 比对；一致且 `dict.qj` 存在则跳过（避免每次唤起重解上百 MB）。
- 不一致：只删除旧 manifest 列出的文件（**不碰**用户从设置页下载到同目录的按需资源），逐个解包；单个文件失败不拖垮整轮，只把成功的写入 manifest，失败的留待下次重试（`data/.boot-target` 记录已尝试过的清单，防止可选文件失败导致反复重拷）。
- 老包无 manifest 时按 `LEGACY_FILES`（`dict.tsv`、`english.tsv`）兜底。
- 返回数据目录；失败返回空串，内核装配失败时字母原样上屏。

### 3.3 按需资源（`assets.rs` + `ImeAssetInstall.ets`）

- Rust 出口：`qj_asset`（清单/状态/安装结果查询）、`qj_asset_install_async`（异步下载安装）、`qj_asset_install_poll`（轮询进度/结果）。
- 下载包落盘前逐份校验 SHA-256；`qjz`（gzip）、语言模型 `tar.gz`、语音模型 `tar.bz2` 由 Rust 解包（`qingjian-format` 的 `qjz`、`tar`、`bzip2`、`sha2`）。
- 可下载的大件包括通用扩展词库 `general.qj`、语言模型 `lm.qj`、部分释义表/语音模型等，用于缩小安装包体积；缺失 `lm.qj` 时整句降级、缺失 `general` 时仅少扩展词库。

## 4. Rust NAPI 出口

- `apps/ohos/core/src/{out,panels,store,cloud,assets}.rs` 导出 `extern "C"` 函数；`entry/src/main/cpp/napi_init.cpp` 转成 `libentry.so` 的 NAPI 方法；ArkTS `inputmethod/model/Native.ets` 封装并声明类型，`ImeEngine.ets` 再做静态业务封装。
- 新增 C ABI 出口需三处同步：`napi_init.cpp`、`cpp/types/libentry/Index.d.ts`、`Native.ets`（漏掉 `Index.d.ts` 会导致 ArkTS 编译失败）。
- 会话类出口用句柄（仅主线程）；store 类出口按目录读写、不需要句柄（主应用也能调用，但按约定主应用不直接读写扩展数据，只走共享目录中转）。
- 关键返回类型：`NativeFrame`、`NativeStripMeta`、`NativeDesktopMeta`、`NativePalette`、`NativeAssetStatus` 等，字段与 `qingjian-shell` / Android 帧一致。
- 关键出口分组见 [03-key-types-functions.md](03-key-types-functions.md) §7.1。

## 5. ArkTS 模型层要点

| 模块 | 要点 |
|---|---|
| `ImeSession` | 所有按键/动作入口（`push/backspace/select/space/enter/complete/pin/...`）；`applyFrame` 更新 AppStorage 并调 `InputConnection` 上屏/删字/更新组字；`syncEngine()` 跨进程同步方案、外观、选项、云端、语音、九键、子类型；订阅 `qingjian.settings_changed` 广播（50ms 防抖）；悬浮编辑框打开时把上屏重定向到编辑缓冲（`EDIT_OPEN` 与 `MODE` 正交） |
| `ImeState` | AppStorage 键常量与状态守卫（`setString/setNumber/setBool/setStringArray`，值没变不写，避免整页重建）；`SHIFT` 三态（`SHIFT_OFF/ONCE/LOCKED`）；`MODE`/`PREV_MODE`/`ZH_MODE`（中文键盘形态唯一真源）；`PANEL_W/H`、`PANEL_H`、`STRIP`、`DESKTOP*`、`EDIT_*`、`PAL_*` 等 |
| `ImePrefs` | preferences（`qj_prefs`，优先共享沙箱，失败退回本沙箱）；`zhMode`、学习语言、主题、字号、标点全半角、剪贴板条数、常用语/剪贴板数据、云/语音配置；`flush()` 落盘并触发跨进程广播 |
| `PanelController` | 输入法框架事件、面板内容加载（键盘页/面板页/桌面状态栏页）、面板高度与屏幕尺寸（严格单向流：`refreshDisplay()` → `resize` → `onAreaChange`/`reportUiArea()`；键盘高度 = 屏高 × 0.38 × scale + 固定条，贴底封顶 70%）；`OHOS_BAR`（开源鸿蒙适配底栏 34vp）；子类型回调 |
| `ImeSubtype` | 子类型定义（中/英/各方案）与 `switchCurrentInputMethodSubtype`；切前校验当前输入法、竞态记 `pendingSubtype`；`ensureBound()` 补绑 |
| `FloatingEditorModel` / `PanelStores` | 编辑框缓冲/光标/字段/分组纯逻辑；剪贴板历史与常用语存储（按条数截断） |
| `StripRenderer` / `DesktopRenderer` | 调 `qj_render_strip`/`qj_copy_strip` 与 `qj_render_candidates`/`qj_copy_candidates` 显示候选条与桌面候选窗；`Image` 必须 `syncLoad(true)` |
| `Palette` | 调 `qj_keyboard_palette(theme, dark)` 按主题 + 深浅色取键盘配色并写入 `PAL_*`；内核未就绪时用与 resources 一致的兜底值 |
| `DataBootstrap` / `ImeAssetInstall` / `ImeBackup` | 随包数据解包、按需资源安装、备份/恢复（zip + 逐文件 SHA-256，范围 `learning`/`dicts`/`resources`/`full`） |

## 6. 共享目录中转协议（核心约定）

> 规矩：**共享目录是文件中转站，不承担功能实现**——只负责传递数据（导入/导出数据、设置功能状态等），真正的引擎与数据操作在输入法扩展里执行。

### 6.1 目录与文件

共享目录来自 `ImeShare`（`getGroupDir` 探测写入探针后确认可读写）：

| 路径（`ImeShare` 常量） | 方向 | 内容 |
|---|---|---|
| `incoming/` | 主应用 → 扩展 | 待导入词库文件；扩展启动/同步时逐个导入并删除 |
| `manifest.json` | 扩展写 | 最近一次导入结果（`last_message`、`time`） |
| `main-to-ime.json`（`outboxPath`） | 主应用 → 扩展 | 设置补丁 `settings` 与命令队列 `commands`（带请求序号 `seq`） |
| `ime-to-main.json`（`inboxPath`） | 扩展 → 主应用 | 设置快照、引擎状态、统计/生词本/词库数据、剪贴板条数、导出结果、命令结果 |
| `export/`（`exportDir`） | 扩展写 | 导出文件；主应用只负责复制到用户选择的目标目录 |
| `backup/`（`backupDir`） | 扩展写 | 备份 zip（含 `manifest.json` 与逐文件 SHA-256） |
| `restore/`（`restoreDir`） | 主应用 → 扩展 | 待恢复文件（备份 zip 或旧版 `.tsv` / `.json`）；扩展校验/解压后恢复并删除源 |
| `state/`（`stateDir`） | 双向 | 跨进程状态小文件（如本地语音模型状态 `LocalVoiceState`） |

### 6.2 流程

1. 主应用设置页修改 → 更新本端 prefs 显示，并把变更写进 `main-to-ime.json`（`ImeTransfer.publishSettings()`），同时发 `commonEvent` `qingjian.settings_changed`。
2. 扩展在 `ImeDataSync.sync()`（onCreate）及收到广播 / `inputStart` 时消费 `main-to-ime.json`：把设置应用到 `ImePrefs`、执行命令（刷新、导出、清空学习数据、清空剪贴板、删除词库、生词本改词、词库导入、恢复等），把结果与快照写回 `ime-to-main.json`。
3. 主应用打开页面时读取 `ime-to-main.json` 刷新设置值/统计/生词本/词库/导出状态；`ImeShare.init` 是异步探测，页面等 `ImeShare.ready()` 后补读一次，并写 `refresh` 命令（扩展运行中会立即回写新快照；未运行则留队列等下次唤起输入法）。
4. 生词本查询/改动命令回写时带 `vocabKey`（`language|search|filter|level`），主应用据此判断快照里的 `vocabPage` 是否对应当前筛选；需要导出时写导出命令，扩展生成到 `export/` 后主应用再复制到用户目录。
5. 设置同步是幂等合并：`settings` 可只含变化键或完整快照；扩展应用远端设置时置 `ImePrefs.applyingRemote`，避免再次回写形成循环。
6. 共享目录不可用时：`ImeTransfer` 所有方法安全降级为空操作；主应用页面提示不可用，扩展照常使用本沙箱。

## 7. 输入法前端（`inputmethod/`）

- **页面结构**：`pages/Index.ets` 是唯一输入法页面根，按 `ImeState.MODE` 与状态组合：工具栏/候选条（`TopBar`、`CandidateBar`、`CandidateExpand`）、键盘（`QwertyKeyboard`、`NineKeyKeyboard`、`ZhuyinKeyboard`、`SymbolPadKeyboard`）、面板（`SymbolPanel`、`EmojiPanel`、`ClipboardPanel`、`PiecesPanel`、`KeyboardPicker`、`FunctionsPanel`、`VoicePanel`、`HandwritePanel`、`SettingsPanel`）、悬浮编辑框 `PhraseEditor`（`EDIT_OPEN` 时画在内容层之上）、桌面状态栏 `StatusBar.ets`（独立面板页，可拖动并落盘位置）、`ResizeOverlay`、`FloatBar`、`OhosBottomBar`。
- **键盘**：键位与尺寸由 `data/KeyLayout.ets` 按面板实测宽高计算；键宽按测得的 `PANEL_W/H` 算，不用 `layoutWeight`（会溢出）；候选条用 `StripRenderer` 位图；长按/上滑气泡由 `KeyCap`/`ChoicePopup` 提供；大写键三态；九键 5 列等宽、底行按份额分宽（空格 2、123 与中英 0.75、符/回车 1）；中文键盘形态由 `ZH_MODE` 持久化驱动。
- **悬浮编辑框**（剪贴板/常用语编辑）：对齐安卓 `FloatingEditor` 机制——`EDIT_OPEN` 布尔与 `MODE` 正交，编辑框是根容器最上层；输入码/分组字段直输；`ImeSession` 在上屏/退格/回车/光标/成对符号处重定向到编辑缓冲；面板高度叠加 `EDITOR_AREA_VP = 190`（对齐安卓 190dp，键盘高度不变）；使用系统 `TextArea/TextInput` 绑定 AppStorage 缓冲并用 controller 同步光标。
- **桌面模式**（2in1 / 接实体键盘）：`StatusBar.ets` 常驻悬浮状态栏（中/En、方案短名、`，。`/`,.`、键盘键），整条可拖动；实体键盘经 `PhysicalKeys` 映射；候选窗走 `DesktopRenderer`/`DesktopCandidates`（桌面竖排/横排、深色模式）。
- **手写**：`HandwritePanel` 抬笔即识别（ochwpro 模型随包，`qingjian-neural` `ochw` feature，Rust 侧 `qj_handwrite_*`），候选接入 `CandidateBar`；删除键优先删笔画，无笔画才退格并支持长按连删；字表过滤保留汉字 + ASCII 字母数字。
- **语音**：`VoicePanel`、`Recorder`（PCM 采集）；识别方为云端（`qingjian-voice`）或本地离线（`qingjian-asr`，模型按需下载，`LocalVoiceState` 记录状态）；`qj_voice_*`/`qj_commit_voice` 上屏。
- **设置**：主应用与扩展共用 `settings/` 组件，按分组（状态卡、打字、学语言、剪贴板、其他）呈现；详情见 `docs/design/harmony-ui.md`。主应用设置只做展示与发请求（`ImeTransfer`），实际生效在扩展内。

## 8. 构建与验证

- 真机验证清单见 [`docs/plan/ohos-core.md`](../plan/ohos-core.md) 各节；布局规格见 [`docs/design/harmony-ui.md`](../design/harmony-ui.md)；框架踩坑见 [`docs/notes/harmony.md`](../notes/harmony.md)、手写见 [`harmony-handwriting.md`](../design/harmony-handwriting.md)、本地语音见 [`harmony-local-asr.md`](../design/harmony-local-asr.md)。
- 改 Rust 共享 crate 后需重编原生库：`touch apps/ohos/core/src/*.rs` 或手动 `cargo build`（CMake `DEPENDS` 只 GLOB `core/src/*.rs`），再跑 hvigor。
- 改动 ArkTS 后若 hvigor 误判 UP-TO-DATE，可 touch 改过的 `.ets` 强制重编。
- 共享沙箱需 AGC 的 data-group-id 配置；未批时页面提示不可用并降级。
- 当前状态：M0–M8 主要功能已实现（引擎、候选条位图、五套输入方案、面板目录/剪贴板/常用语、设置二级页/词库导入、云联想与语音、桌面模式、宽屏与键盘命中），真机验收项以 `ohos-core.md` 清单为准；部分项（如 `data-group-id` 授权的共享沙箱、手写真机验收）待确认。
