# 青简 Code Wiki

> 面向开发者的仓库结构化导览：整体架构、模块职责、关键类型与函数、依赖关系、构建运行、数据与配置，以及鸿蒙端专题。
> 内容以当前代码为准（生成日期：2026-12-24）；更细的设计理由、规划与工程记录仍以 [`docs/design/`](../design/)、[`docs/plan/`](../plan/)、[`docs/notes/`](../notes/) 为准，本 Wiki 只做汇总与交叉引用。

## 阅读顺序

| 文档 | 内容 |
|---|---|
| [01-architecture.md](01-architecture.md) | 分层架构、Core 与平台壳边界、各平台进程模型、一次按键的数据流、渲染与数据链路 |
| [02-modules.md](02-modules.md) | 每个 crate / app / tool 的职责、入口文件与关键目录；鸿蒙与安卓前端目录 |
| [03-key-types-functions.md](03-key-types-functions.md) | 关键类型、trait、函数签名与调用关系（Core / Shell / 平台 / 鸿蒙 NAPI / 渲染） |
| [04-dependencies.md](04-dependencies.md) | workspace 内部依赖表、外部依赖与特性开关、许可边界、平台依赖边界 |
| [05-build-run.md](05-build-run.md) | 常用命令、各平台构建/安装/运行、测试与 CI、发版流程 |
| [06-ohos.md](06-ohos.md) | 鸿蒙端：双进程沙箱、ArkTS 模型层、Rust C ABI 出口、共享目录中转协议、数据解包与按需下载 |
| [07-data-and-config.md](07-data-and-config.md) | 随包数据、`.qj`/`.qjz` 容器、`config.toml` 分节、用户数据文件、鸿蒙沙箱目录 |

## 一分钟速览

- **产品**：跨平台中文输入法「青简 Qingjian」——拼音/双拼/注音/九宫格/五笔等输入方案，整句、候选译词、学习统计、云联想、语音、手写、剪贴板与常用语。
- **一个内核，多个壳**：`crates/qingjian-core` 的 `Engine` 是唯一业务门面，平台无关；各平台壳只做「系统事件 → Core 输入」和「Core 帧 → 显示」。
- **Rust workspace**：19 个库 crate + 3 个工具 crate + 各平台 Rust 壳（`apps/macos`、`apps/windows/{server,tsf,settings}`、`apps/linux/{server,ibus}`、`apps/android/core`、`apps/ohos/core`、`apps/settings`、`apps/clipboard`、`apps/cli`）。非 Rust 前端：Android Kotlin（`apps/android/app`）、鸿蒙 ArkTS（`apps/ohos/entry`）、Linux Fcitx5 C++ 插件（`apps/linux/fcitx5`）。
- **移动端共享层**：`crates/qingjian-shell` 提供移动端平台无关的 Engine 装配、`Session`、帧 JSON、候选条位图绘制、store 读写与外观；Android `apps/android/core` 目前保留自己的一份实现（两边需人工同步），鸿蒙 `apps/ohos/core`（`qingjian-ohos`）直接依赖 `qingjian-shell` 并以 C ABI 导出。
- **自绘显示面**：`crates/bamboo-slip`（场景树/布局/文字/动画/窗口宿主）+ `crates/qingjian-render`（候选窗/状态条/面板的场景与主题）+ `crates/bamboo-slip-i18n`（界面文案多语言）；桌面设置程序 `apps/settings`、剪贴板 `apps/clipboard` 也画在 bamboo-slip 上。
- **开发约定**：先读仓库根目录 [`CLAUDE.md`](../../CLAUDE.md) 与 [`docs/contributing.md`](../contributing.md)。核心红线：Core 平台无关、一个候选只显示一种辅助语言、输入优先于学习、输入方案是配置项、显示面自绘而菜单/安装器原生。

## 快速定位

| 想找什么 | 去哪里 |
|---|---|
| 输入法核心门面 | `crates/qingjian-core/src/engine/mod.rs`（`Engine`） |
| 拼音解析/候选/排序/整句 | `crates/qingjian-core/src/{parser,candidate,ranking,sentence,correction,fuzzy,shuangpin,zhuyin,nine_key}/` |
| 移动端会话与帧 | `crates/qingjian-shell/src/{session/,frame/,strip/,store/}` |
| 桌面共用配置与协议 | `crates/qingjian-platform/src/{config/,protocol/,dirs.rs}` |
| 自绘渲染 | `crates/qingjian-render/src/`、`crates/bamboo-slip/src/` |
| 鸿蒙 Rust 出口 | `apps/ohos/core/src/{out,panels,store,cloud,assets}.rs` |
| 鸿蒙前端入口 | `apps/ohos/entry/src/main/ets/inputmethod/{InputMethodService.ets,pages/Index.ets,model/,components/}` |
| 鸿蒙主应用 | `apps/ohos/entry/src/main/ets/{entryability/,pages/Index.ets,settings/}` |
| 安卓 Rust 侧 | `apps/android/core/src/{lib.rs,session/,jni/,strip/,store/}` |
| 安卓 Kotlin 壳 | `apps/android/app/src/main/kotlin/app/qingjian/inputmethod/` |
| 桌面集成 | `apps/macos/`、`apps/windows/`、`apps/linux/` |
| 数据生成工具 | `tools/dict-convert`、`tools/gloss-gen`、`tools/corpus`、`tools/release-sign` |
| 产品数据源 | `assets/`（词库、emoji、笔画、等级表、手写模型、示例） |
| 应用商店素材 | `assets/store/`（`build_posters.py` 生成 15 张上架介绍图） |
