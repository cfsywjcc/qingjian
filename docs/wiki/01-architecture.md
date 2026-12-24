# 01 整体架构

## 1. 分层结构

青简采用「一个平台无关内核 + 多个薄壳」的分层。平台壳不承载排序、词库、翻译、文本变换逻辑；更换系统输入法框架（如 IMK 换成 TSF）不应改动 Core。

```
┌──────────────────────────────────────────────────────────────────────────┐
│ 平台壳 / 前端                                                             │
│  macOS: IMK (apps/macos)        Windows: TSF DLL + Server (apps/windows)  │
│  Linux: Server + Fcitx5/Fcitx4/IBus (apps/linux)                          │
│  Android: Kotlin InputMethodService + JNI (apps/android)                  │
│  HarmonyOS: ArkTS 输入法扩展 + 主应用 + NAPI (apps/ohos)                   │
├──────────────────────────────────────────────────────────────────────────┤
│ 平台共用 / 适配层                                                         │
│  qingjian-platform（桌面 Config / 线协议 / extra_dictionaries）           │
│  qingjian-shell（移动端会话 Session、帧 JSON、store、StripPainter、外观）  │
│  qingjian-render + bamboo-slip + bamboo-slip-i18n（自绘显示面与文案）       │
│  独立程序：apps/settings、apps/clipboard、apps/cli                          │
├──────────────────────────────────────────────────────────────────────────┤
│ Core（平台无关）                                                          │
│  qingjian-core：Engine；输入状态机、解析、纠错、候选、排序、整句、候选译词   │
│  qingjian-dictionary / qingjian-translate / qingjian-learning              │
│  qingjian-lm / qingjian-neural / qingjian-predict / qingjian-voice / asr   │
│  qingjian-format / qingjian-code / qingjian-update / qingjian-clipboard*   │
└──────────────────────────────────────────────────────────────────────────┘
```

## 2. 架构约束（不可违反）

来自 [`docs/contributing.md`](../contributing.md) 与 [`docs/design/architecture.md`](../design/architecture.md)：

| # | 约束 | 含义 |
|---|---|---|
| 1 | **Core 与平台层严格解耦** | 词库、拼音解析、候选生成、排序、学习、翻译、文本变换全部在 Core；平台层只翻译系统输入事件、把 Core 返回的帧画到窗口。平台层不允许出现排序逻辑、词库访问、翻译调用或文本变换。 |
| 2 | **一个候选只显示一种辅助语言** | 用户配置 Primary Language + 单个 Learning Language；翻译是候选的可选单条 annotation，不做 `Vec<Translation>` / `HashMap<Lang, String>` 式的多语言并列结构。 |
| 3 | **输入优先于学习** | 翻译/云联想不得阻塞候选生成；Query 先返回候选，译文与预测走异步旁路补充。 |
| 4 | **输入方案是配置项，不是模式** | 双拼、注音、九宫格、五笔等放在配置/选项里；中/英切换始终是布尔值。新方案不改变其他方案的按键行为。 |
| 5 | **显示面与设置程序自绘，菜单与安装器原生** | 候选窗、拼音行、状态条由渲染器出位图各平台贴图；设置程序 `apps/settings` 三平台共用；输入法菜单、系统托盘、安装器使用平台原生控件。 |
| 6 | **移动端键盘/面板向 Rust 收敛** | 当前 Android 用 Kotlin 自绘、鸿蒙用 ArkTS 自绘；能跨平台共享的规则（主题配色、键位与尺寸、候选条位图）放 Rust，不为单个平台另起一套 UI 框架。 |

## 3. 各平台进程模型

| 平台 | 进程 / 模块 | Engine 位置 | 通信与集成方式 |
|---|---|---|---|
| macOS | 输入法进程（IMK）+ 设置程序 + 剪贴板 | 输入法进程内 | `objc2-input-method-kit`（IMK 协议）；候选窗/状态条由 `qingjian-render` 出位图贴到 `NSPanel`；旧版 preferences 兜底，新版用 `apps/settings` |
| Windows | TSF DLL（加载进每个应用进程）+ `qingjian-server.exe` + 设置 + 剪贴板 | Server 进程内 | DLL 只做 COM/TSF 与管道客户端，经命名管道 + `qingjian-platform::protocol` 与 Server 通信；候选窗/状态条在 Server 进程自绘；Server 通过 `uiAccess` 嵌入 |
| Linux | `qingjian-linux-server` + Fcitx5 插件（C++）/ Fcitx4 / IBus 前端 + 设置 + 剪贴板 | Server 进程内 | Unix socket + `protocol::linux` 线协议；Fcitx5 使用框架面板或自绘；IBus 走 D-Bus（`zbus`） |
| Android | 单一输入法进程：Kotlin `QingjianInputMethodService` + `libqingjian_android.so` | 输入法进程内（JNI 持有句柄） | Kotlin 自绘键盘/面板；候选条贴 Rust `StripPainter` 生成的位图；设置与首页在 App Activity |
| HarmonyOS | 主应用 `EntryAbility`（UI/设置/首页/生词本）+ 输入法扩展 `QingjianInputMethod`（ExtensionAbility）+ `libentry.so` → `libqingjian_ohos.so` | 输入法扩展进程内（NAPI 句柄） | ArkTS 自绘键盘与面板；Rust 生成候选条/桌面候选窗位图；主应用与扩展通过共享沙箱目录中转文件与状态 |

## 4. 一次按键的数据流

### 桌面端（macOS / Windows / Linux）

```
系统按键 / 输入事件
  → 平台前端（IMK event / TSF key handler / Fcitx 插件）
  → protocol::KeyEvent（Windows/Linux 经 IPC；macOS 同进程直接调用）
  → Server / Host：构造 Engine 操作（push / backspace / select / space / commit_raw …）
  → Engine 返回 Query / 上屏结果（候选、preedit、上屏文本、学习与日志副作用）
  → 生成 Frame（含候选、译文 annotation、辅助状态）
  → qingjian-render 把 Frame + Theme 编排为场景树，bamboo-slip 栅格化为位图
  → 平台贴到候选窗/状态条；同时通过系统 API 提交文本、更新 preedit
```

### 移动端（Android / 鸿蒙）

```
软键盘 KeyCap / 物理键盘 / 手写笔迹 / 语音识别结果
  → 平台模型层（Android Composer / 鸿蒙 ImeSession）
  → Session / ImeEngine（Rust）：一次操作 → Frame（JSON）
  → 平台执行 Frame：commit / replace 上屏，读取 preedit、candidates、notice 等
  → 候选条：StripPainter 渲染位图像素 → 平台 Image 组件显示
     桌面形态：DesktopRenderer / 平台浮层显示桌面候选窗
  → 设置、统计、生词本等由 store 类无句柄函数读写用户目录
```

### Session 内部（移动端共享壳）

```
Session::push / backspace / select / space / commit_raw / complete / pin
   ├─ Engine::query()            同步候选、切分、预编辑
   ├─ Engine::annotate()         本地译文注解（候选译文）
   ├─ Engine::poll_prediction()  云联想 / 整句补全（异步，按请求序号丢弃旧结果）
   ├─ Engine::poll_rescoring()   本地神经模型重排（异步，后台线程）
   ├─ Engine::poll_glosses()     释义兜底补充
   └─ Session::frame()           组装 Frame → JSON 给平台壳
```

## 5. 渲染管线

- **`qingjian-render`**：输入 `Frame`（候选、拼音行、译文、状态）+ `Theme`（内置主题/自定义主题、深浅色、字号缩放）；输出 `bamboo-slip` 场景树。包含候选窗（横排/竖排/桌面形态）、候选条、展开面板、符号面板、状态条、翻译面板等。
- **`bamboo-slip`**：通用自绘 UI 引擎——场景树、taffy 布局（flex/grid）、cosmic-text 文字排版与字形（带团队 fork 的 opsz 光学字号补丁）、tiny-skia 栅格化、动画/过渡、控件库（`TextField`、`TextFlow`、`Grid` 等）与窗口宿主（`host` 特性：winit + softbuffer + arboard）。
- **`bamboo-slip-i18n`**：各 crate 的 `locales/*.toml` 在编译期嵌入，`tr("section.key")` 按进程界面语言查表，回退英文再回退中文。
- **移动端候选条**：`crates/qingjian-shell/src/strip/painter.rs`（`StripPainter`）把帧里的候选与拼音行画成 RGBA 位图 + 命中区域 `StripHit` + 元数据 `StripMeta`；Android 直接贴像素，鸿蒙用 NAPI 拷贝像素后以 `Image` 组件显示。
- **桌面候选窗**：`qingjian-render` 场景树栅格化为位图，各平台壳贴到各自窗口（macOS `NSPanel`、Windows 分层窗口、Linux 视前端而定）；鸿蒙桌面模式也通过 `desktop_frame` / 桌面渲染器浮出。

## 6. 数据与配置总览

| 类型 | 位置/格式 | 负责模块 |
|---|---|---|
| 随包词库/语言模型/释义表/emoji/等级表 | `assets/` 数据源 → 构建产物 `.qj` / `.qjz`（gzip），`data/generated/`（gitignore） | `tools/dict-convert`、`tools/gloss-gen`、`crates/qingjian-format` |
| 词库查询 | `Dictionary`：多级前缀二分，支持简拼、模糊音多写法、声调、补充词库标记 | `qingjian-dictionary` |
| 用户学习数据 | 用户目录：`user.tsv`、`user-words.tsv`、`user-english.tsv`、`user-ngram.tsv`、`user-typos.tsv`、`user-demoted.tsv`、`input-log.jsonl`、`usage-hourly.tsv`、`user-vocab.tsv`、`panel-usage.tsv` | `qingjian-learning` |
| 配置 | 桌面：`config.toml`（`Config`，[`07-data-and-config.md`](07-data-and-config.md)）；移动端：Android SharedPreferences / 鸿蒙 `ImePrefs`（preferences） | `qingjian-platform` / 各壳 |
| 剪贴板与常用语 | 桌面 SQLite（`qingjian-clipboard`）；移动端壳内 JSON 文件 | `qingjian-clipboard` / `qingjian-shell` / 鸿蒙 `PanelStores` |
| 云端配置 | 用户自填 OpenAI 兼容接口（`[predict]`）；语音识别配置；密钥落盘由壳管理 | `qingjian-predict`、`qingjian-voice`、`qingjian-asr` |
| 更新索引 | 官网 `releases.json` + ed25519 分离签名 | `qingjian-update`、`tools/release-sign` |

详见 [07-data-and-config.md](07-data-and-config.md)。

## 7. 相关文档

- 设计：[architecture.md](../design/architecture.md)、[core-internals.md](../design/core-internals.md)、[rendering.md](../design/rendering.md)、[candidate-ui.md](../design/candidate-ui.md)、[settings.md](../design/settings.md)
- 移动端：[notes/android.md](../notes/android.md)、[notes/harmony.md](../notes/harmony.md)、[design/harmony-ui.md](../design/harmony-ui.md)、[plan/ohos-core.md](../plan/ohos-core.md)
- 工程要点：[notes/crate-notes.md](../notes/crate-notes.md)
