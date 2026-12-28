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
| 权限/能力 | UI、文件选择、导出目标选择 | 键盘、候选、面板、引擎、随包资源本地解装、剪贴板监听（安全控件） |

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

### 3.2 随包数据（resfile 直读）

- `apps/ohos/scripts/stage-data.py` 把产品 `.qj`（或样例数据）拷入 `resources/resfile/data/`；扩展词库 /
  释义表 / 语言模型 / 语音模型（480ms）的压缩包先在本机核对 SHA-256 再解开成品一并放入（总约 308 MB，gitignore）。
- resfile 是安装包资源目录：**安装时系统自动解出、只读、无需任何解包**，运行时经
  `context.resourceDir` 拿绝对路径，词库 `.qj` 由内核直接 mmap（`DataBootstrap` 已删除）。

### 3.3 引擎装配与语音模型

- `InputMethodService.onCreate`：`ImeEngine.start(`${resourceDir}/data`, userDir)`，学习数据落共享沙箱 / `filesDir/user`。
- 语音模型 `models/asr/480ms`（resfile 只读）绝对路径写进 `ImePrefs.voiceLocalDir()`，内核按 local_dir 加载；
  扩展启动时校验 encoder 存在，失效就重指 resfile 并置就绪。
- Rust 出口 `qj_asset` 仅剩 `status` 查询在用（备份 / 生词本判断资源就位）；install / remove 已无调用方。
  清单、SHA-256 与压缩包缓存来源见 `docs/notes/ohos-ondemand-downloads.md`。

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
| `ImeSubtype` | 子类型定义（中/英/各方案）与 `switchCurrentInputMethodSubtype`；切前校验当前输入法、竞态记 `pendingSubtype`；`setSubtype` 收到 `undefined` 立刻补报（`bound` 标志，不信任 `getCurrentInputMethodSubtype()` 的回退值）；配置第一条必须是英文子类型（空子类型字段取第一条，否则场景板列表重建会混入上一个输入法的条目） |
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
- **语音**：`VoicePanel`、`Recorder`（PCM 采集）；识别方为本地离线（`qingjian-asr`，模型随包内置 480ms 档，`LocalVoiceState` 记录状态）；`qj_voice_*`/`qj_commit_voice` 上屏。
- **设置**：主应用与扩展共用 `settings/` 组件，按分组（状态卡、打字、学语言、剪贴板、其他）呈现；详情见 `docs/design/harmony-ui.md`。主应用设置只做展示与发请求（`ImeTransfer`），实际生效在扩展内。

## 8. 构建与验证

- 真机验证清单见 [`docs/plan/ohos-core.md`](../plan/ohos-core.md) 各节；布局规格见 [`docs/design/harmony-ui.md`](../design/harmony-ui.md)；框架踩坑见 [`docs/notes/harmony.md`](../notes/harmony.md)、手写见 [`harmony-handwriting.md`](../design/harmony-handwriting.md)、本地语音见 [`harmony-local-asr.md`](../design/harmony-local-asr.md)。
- 改 Rust 共享 crate 后需重编原生库：`touch apps/ohos/core/src/*.rs` 或手动 `cargo build`（CMake `DEPENDS` 只 GLOB `core/src/*.rs`），再跑 hvigor。
- 改动 ArkTS 后若 hvigor 误判 UP-TO-DATE，可 touch 改过的 `.ets` 强制重编。
- 共享沙箱需 AGC 的 data-group-id 配置；未批时页面提示不可用并降级。
- 当前状态：M0–M8 主要功能已实现（引擎、候选条位图、五套输入方案、面板目录/剪贴板/常用语、设置二级页/词库导入、云联想与语音、桌面模式、宽屏与键盘命中），真机验收项以 `ohos-core.md` 清单为准；部分项（如 `data-group-id` 授权的共享沙箱、手写真机验收）待确认。
