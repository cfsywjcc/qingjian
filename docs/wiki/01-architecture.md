# 01 整体架构

## 分层

```
┌─────────────────────────────────────────────────────────────┐
│ 平台壳（各端只做壳）                                         │
│ macOS IMK │ Windows TSF/Server │ Linux Server+Fcitx/IBus     │
│ Android Kotlin+JNI │ HarmonyOS ArkTS+NAPI                   │
│ 独立程序：apps/settings、apps/clipboard、apps/cli            │
└───────────────┬─────────────────────────────────────────────┘
                │ 按键事件 / 帧（Frame） / 配置
┌───────────────▼─────────────────────────────────────────────┐
│ 共享适配层                                                   │
│ qingjian-platform（配置/协议/额外词库）                       │
│ qingjian-shell（移动端会话、帧 JSON、store 出口、候选条画笔） │
│ qingjian-render + bamboo-slip（候选窗/状态条/设置程序自绘）   │
└───────────────┬─────────────────────────────────────────────┘
                │
┌───────────────▼─────────────────────────────────────────────┐
│ Core（平台无关）                                             │
│ qingjian-core：拼音解析/纠错/候选/排序/整句/双拼/注音/九宫格  │
│ 英文模式/繁体/emoji/符号/手写/语音/滑行/算式                  │
│ qingjian-dictionary / translate / learning / predict / voice │
│ qingjian-lm / neural / asr / format / code                   │
└─────────────────────────────────────────────────────────────┘
```

## 核心约束（来自 docs/contributing.md）

1. **Core 与平台层严格解耦**：词库、拼音解析、候选生成、排序、学习、翻译、文本变换全部在 Core；平台层只把系统输入事件翻译成 Core 输入，把 Core 返回的帧画到窗口。
2. **一个候选词只显示一种辅助语言**：翻译是候选词的 annotation（可选、单条），不是多语言并列结构。
3. **输入优先于学习**：翻译查询不得阻塞候选生成。
4. **输入方案是配置项，不是模式**：双拼/注音等放 `[general]` 配置；中/英切换是布尔。
5. **显示面与设置程序自绘，菜单与安装器原生**：候选窗、状态条、设置程序画在 `bamboo-slip` 上；系统菜单/托盘/安装器用原生控件。
6. **移动端屏幕键盘与面板将来统一到 Rust**：目前 Android Kotlin 自绘、鸿蒙 ArkTS 自绘；共享规则（主题配色、键位尺寸等）尽量放 Rust 共享 crate，不为单平台另起一套 UI 框架。

## 一次按键的数据流（以移动端共享壳为例）

1. 壳把按键转成 Core 会话动作（`push` / `backspace` / `select` / `space` 等）。
2. `qingjian-core` 的 `Engine` 处理组字、候选、学习、联想，返回帧数据（提交文本、替换长度、预编辑、候选列表、译文等）。
3. 壳把帧翻译成系统输入法客户端调用（上屏 / 删字 / 更新拼音行 / 候选面板），同时把候选条交给 `qingjian-render` 画成位图或由平台组件渲染。
4. 学习数据、统计、剪贴板等落盘在用户目录；配置在平台配置存储（桌面 TOML / 移动端 preferences）。

## 数据与配置

- **词库**：TSV 或 `.qj`（mmap、零拷贝），见 `qingjian-format` / `qingjian-dictionary`。产品数据由 `tools/` 生成到 `data/generated/`。
- **用户数据**：词频、用户词、个人 n-gram、敲错表（`FrequencyLearner`）、输入日志（`InputLog`）、统计（`UsageStats`）、生词本（`VocabularyBook`）——由 `qingjian-learning` 落盘。
- **配置**：桌面端 TOML（`qingjian-platform::Config`）；Android/鸿蒙端 preferences（鸿蒙 `ImePrefs`，含共享沙箱 `dataGroupId` 与共享目录中转，见 [06-ohos.md](06-ohos.md)）。
- **剪贴板**：`qingjian-clipboard` SQLite 存储（预留同步字段）；`qingjian-clipboard-sync` 负责设备间配对/加密/合并。

## 渲染架构

- `qingjian-render`：把「帧数据 + 主题」变成场景树，画在 `bamboo-slip` 上；各平台贴位图。
- `bamboo-slip`：自绘 UI 引擎（场景树、布局、文字、动画、控件库、窗口宿主），不含青简业务概念。
- `bamboo-slip-i18n`：界面文案多语言，`locales/*.toml` 编译期嵌入，`tr()` 按进程界面语言查表。

详见 [design/architecture.md](../design/architecture.md)、[design/core-internals.md](../design/core-internals.md)、[design/rendering.md](../design/rendering.md)。
