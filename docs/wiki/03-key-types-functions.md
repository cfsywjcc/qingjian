# 03 关键类型与函数

## `qingjian-core`

| 类型/函数 | 说明 |
|---|---|
| `Engine` | 对外唯一门面；持有词库、翻译、学习器、语言模型、会话状态等。平台层只与它交互 |
| `Translator` / `Learner`（`engine` 模块 trait） | 翻译与学习的抽象，由 `qingjian-translate` / `qingjian-learning` 实现 |
| `Engine` 的按键/会话方法 | 处理字母输入、退格、选候选、上屏、组字、模式切换（英文/繁体/九宫格/双拼/注音/五笔/日语等），返回候选与状态帧 |
| `nine_key` 模块 | 九宫格键位映射与候选逻辑 |
| `zhuyin` 模块 | 注音大千键位（`zhuyin::layout::map_key`）与输入 |
| `code` 重导出 | `qingjian_core::code` 暴露 `qingjian-code` 的代码识别/高亮能力 |
| `InputOptions` | 输入选项集合（模糊音、全角标点、纠错、学习语言、繁体字形、领域词库等），与 PC 配置和移动端 `InputOptionsJson` 字段一致 |

Core 内部结构、字段分组、一次按键数据流、异步旁路与缓存见 [design/core-internals.md](../design/core-internals.md)。

## `qingjian-shell`（移动端共享壳）

| 类型/函数 | 说明 |
|---|---|
| Engine 装配函数 | 按数据目录/用户目录创建 `Engine` 与词库、语言模型、学习器，供 Android JNI 与鸿蒙 NAPI 共用 |
| `Session` | 持有当前输入会话状态；接收按键动作并调用 `Engine`，产出 `Frame` |
| `Frame` / `FrameCandidate` / `FrameSense` | 帧 JSON：`commit`、`replace`、`preedit`、`preedit_cursor`、`candidates`、`notice`、`pinyin_choices`、`single_chars`、`handwriting_status` 等；字段与 Android 共用 |
| `StripMeta` / `StripHit` / `DesktopMeta` / `EmojiCell` | 候选条/桌面候选窗位图元数据：尺寸、背景色、命中区域、拼音行边界、emoji 占位 |
| `store` 模块 | 按目录读写的无句柄出口：设置选项清单、统计、生词本、词库列表/导入/删除、剪贴板、常用语、学习文件、清空学习数据、主题、双拼键帽等 |
| `cloud` / 语音出口 | 云端配置与翻译请求、语音识别启动/喂音/轮询 |

## `qingjian-ohos`（`apps/ohos/core`）

`qingjian-shell` 的 C ABI 出口，经 `entry/src/main/cpp/napi_init.cpp` 暴露给 ArkTS `Native.ets`（`libentry.so` 包着 `libqingjian_ohos.so`）。出口按职责分文件：

- `out.rs`：会话创建/销毁、按键动作、帧输出
- `panels.rs`：面板目录/常用语、剪贴板、候选条/桌面候选窗渲染、键盘配色
- `store.rs`：设置数据（统计、生词本、词库、学习文件、清空学习、主题、双拼等）
- `cloud.rs`：云端配置、翻译、语音

ArkTS 侧 `Native.ets` 把 C ABI 返回值转成接口类型；`.so` 未加载时各出口退回安全值。

## 鸿蒙 ArkTS 模型层

| 类型/函数 | 说明 |
|---|---|
| `ImeEngine` | `Native` 的静态封装：`start/stop/ready`、按键动作、`setOptions/applyScheme`、面板/剪贴板/常用语、store 数据（`usageStats`、`statsDetail`、`vocabulary`、`dictionariesAt`、`learningFiles`、`rebuildAfterClear`）、云端/语音 |
| `ImeSession` | 按键动作统一入口：调 `ImeEngine` 出帧 → 翻译成 `InputClient` 调用（上屏/删字）→ 写 AppStorage；`syncEngine()` 全量同步方案/外观/云端/语音；设置广播订阅与防抖 |
| `ImePrefs` | preferences（`qj_prefs`，优先 `dataGroupId: qingjian`，失败退回本沙箱）↔ AppStorage ↔ 引擎选项；类型化读写与默认值 |
| `ImeState` | AppStorage 键常量与状态初始化/复位 |
| `ImeShare` | 共享目录（`getGroupDir('qingjian')`）路径：`stateDir`、`incomingDir`、`manifestPath`、`contactsPath`、`outboxPath`、`inboxPath`、`exportDir` |
| `ImeTransfer` | 主应用↔输入法扩展的文件中转协议：设置补丁、命令队列、状态快照、导出文件；扩展侧消费请求并写快照，主应用侧只读写中转文件 |
| `ImeDataSync` | 扩展启动同步：导入 `incoming/` 词库、读 `contacts.json`、消费 `ImeTransfer` 请求、写状态快照/导出文件 |
| `PanelController` | 输入法框架事件（inputStart/inputStop 等）与面板形态粘合 |
| `PanelStores` | `ClipboardStore`、`PhraseStore`（落盘、按条数截断） |
| `SettingsJson` | 壳↔内核 JSON 类型（`InputOptionsJson`、`ClipReqJson`、`VocabularyRequestJson`、`DictRequestJson`、`CloudCfg`、`VoiceCfg`、`ContactJson`、`ManifestJson`、`Transfer*Json`） |
| `Native` | `libentry.so` 的 NAPI 封装与类型声明 |

## 桌面平台入口

| 模块 | 入口 |
|---|---|
| `apps/settings` | `main.rs` 启动 bamboo-slip 设置窗口，按 `support/` 表决定各平台设置项可见性 |
| `apps/clipboard` | `main.rs` 启动剪贴板守护进程，平台实现分 `system/windows`、`system/macos` |
| `apps/macos` | IMK 输入法控制器与候选窗/菜单栏；`bundle.sh` 打包 |
| `apps/windows` | `server` 主程序（Engine + IPC + 窗口）、`tsf` DLL（仅协议与输入事件）、`settings` 旧版 |
| `apps/linux` | `server`（Unix socket）+ 各输入法框架前端 |
| `apps/android` | `core/src/lib.rs` JNI 导出；`app` 的 Kotlin `InputMethodService`、键盘/面板/设置 Activity |
