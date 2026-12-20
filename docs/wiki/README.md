# 青简 Code Wiki

本目录是面向开发者的代码仓库导览：整体架构、模块职责、关键类型与函数、依赖关系、构建运行方式，以及鸿蒙端的专题说明。内容以当前代码为准；更细的设计理由与工程记录仍以 [design/](../design/)、[plan/](../plan/)、[notes/](../notes/) 为准，本 Wiki 只做结构化汇总并给出交叉引用。

## 阅读顺序

| 文档 | 内容 |
|---|---|
| [01-architecture.md](01-architecture.md) | 分层架构、Core 与平台壳边界、一次按键的数据流、数据与配置格式 |
| [02-modules.md](02-modules.md) | 每个 crate / app / tool 的职责与入口 |
| [03-key-types-functions.md](03-key-types-functions.md) | 关键类型、trait、函数与调用关系 |
| [04-dependencies.md](04-dependencies.md) | workspace 内部依赖图、外部依赖与平台边界 |
| [05-build-run.md](05-build-run.md) | 常用命令、各平台构建/运行/测试方式、CI 与发版 |
| [06-ohos.md](06-ohos.md) | 鸿蒙端：主应用、输入法扩展、Rust NAPI 出口、共享目录中转协议与设置功能 |

## 一分钟速览

- **产品形态**：跨平台中文输入法「青简」。Core 平台无关；macOS（IMK）、Windows（TSF + Server）、Linux（Server + Fcitx5/Fcitx4/IBus）、Android（Kotlin 壳 + JNI）、HarmonyOS NEXT（ArkTS 壳 + NAPI）各自只做壳。
- **核心入口**：`qingjian-core` 的 `Engine` 是对外唯一门面；`qingjian-dictionary` 管词库，`qingjian-learning` 管用户学习数据，`qingjian-lm` / `qingjian-neural` 管整句与打分，`qingjian-render` + `bamboo-slip` 负责自绘显示面。
- **移动端**：Android 目前 Kotlin 自绘键盘；鸿蒙端 ArkTS 自绘键盘/面板，经 `qingjian-ohos`（`qingjian-shell` 的 C ABI 出口）调 Rust。共享 crate `qingjian-shell` 承担平台无关的会话、帧 JSON、store 数据与候选条画笔。
- **鸿蒙两端**：主应用 `EntryAbility`（设置/首页/生词本）与输入法扩展 `InputMethodExtensionAbility` 运行在两个沙箱；跨进程数据只通过共享目录（`ImeShare`）中转，扩展负责真正的引擎与数据操作，主应用只读写中转文件（详见 [06-ohos.md](06-ohos.md)）。
- **开发约定**：先读仓库根目录 [CLAUDE.md](../../CLAUDE.md) 与 [docs/contributing.md](../contributing.md)。
