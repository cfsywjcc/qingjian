# 04 依赖关系

## Workspace 内部依赖（简化）

```
qingjian-format
   ▲
qingjian-dictionary ──┐
qingjian-translate ───┤
qingjian-learning ────┤
qingjian-lm ──────────┤
qingjian-neural ──────┤
qingjian-predict ─────┤
qingjian-voice ───────┤
qingjian-asr ─────────┤
qingjian-code ────────┤
                      ▼
               qingjian-core  ◄── qingjian-shell ──► apps/android/core
                      ▲                 │              apps/ohos/core (qingjian-ohos)
                      │                 └── 不引 qingjian-platform（native-tls 交叉编译问题）
qingjian-platform ────┴── apps/{macos,windows,linux,settings,clipboard,cli}
qingjian-render ──► bamboo-slip
apps/settings、apps/clipboard ──► bamboo-slip + qingjian-render
qingjian-clipboard ◄── qingjian-clipboard-sync
qingjian-update ◄── 平台壳/设置
```

要点：

- `qingjian-core` 依赖各数据/能力 crate，但不依赖任何平台 crate；平台壳依赖 Core 与 `qingjian-platform`（或移动端 `qingjian-shell`）。
- `qingjian-shell` 是 Android/鸿蒙共用的移动端平台无关层；它按路径依赖 `qingjian-predict` 并关闭默认特性、开启 `rustls`，不依赖 `qingjian-platform`。
- `qingjian-ohos`（`apps/ohos/core`）是 `qingjian-shell` 的 C ABI 薄出口，由 DevEco 的 CMake/NAPI 工程编译成 `libqingjian_ohos.so`；ArkTS 经 `libentry.so` 调用。
- `apps/windows/tsf` 不能带 Engine 依赖树，因此与 `apps/windows/server` 分成两个 package。
- `bamboo-slip` / `bamboo-slip-i18n` / `qingjian-render` 是双许可（GPL-3.0-or-later 或商业许可）。

## 外部依赖（根 `Cargo.toml` 统一版本）

| 领域 | 依赖 |
|---|---|
| 序列化/配置 | `serde`、`serde_json`、`toml`、`toml_edit`、`clap`、`jiff` |
| 错误/日志 | `thiserror`（不用 anyhow）、`tracing`、`tracing-subscriber`、`tracing-appender` |
| 数据容器/性能 | `memmap2`、`zerocopy`、`foldhash` |
| 简繁 | `ferrous-opencc`（只开 s2t） |
| 网络/云 | `async-openai`、`reqwest`、`rustls`、`webpki-roots`、`tokio`、`uuid` |
| 本地神经/语音 | `candle-core`、`candle-nn`、`libloading`（加载 ONNX Runtime）、`sha2`、`tar`、`bzip2` |
| 自绘 UI | `tiny-skia`、`cosmic-text`（团队 fork，带 opsz 补丁）、`zeno`、`taffy`、`winit`、`softbuffer`、`arboard`、`png` |
| 剪贴板/同步 | SQLite（`qingjian-clipboard`）、同步协议相关依赖（见该 crate） |
| 更新验签 | `ed25519-dalek`、`base64` |
| 平台专用 | macOS：`objc2*`、`objc2-input-method-kit`；Windows：`embed-manifest`、`windows-registry`；Linux IBus：`zbus` |
| 越南语 | `vi` |

## 鸿蒙端运行时依赖与边界

- ArkTS 侧系统 Kit：`@kit.IMEKit`（输入法框架）、`@kit.AbilityKit`、`@kit.ArkData`（preferences）、`@kit.CoreFileKit`（文件/选择器）、`@kit.BasicServicesKit`（pasteboard/commonEvent/deviceInfo）、`@kit.NetworkKit`、`@kit.ContactsKit`、`@kit.PerformanceAnalysisKit`（hilog）等。
- 原生侧：`libentry.so`（NAPI 桥）→ `libqingjian_ohos.so`（`qingjian-ohos`）；本地语音另加载 ONNX Runtime 动态库（仅 arm64-v8a，x86_64 模拟器回退）。
- 进程/沙箱边界：
  - 主应用（`EntryAbility`）与输入法扩展（`InputMethodExtensionAbility`）各自沙箱；扩展的 `dataDir` 解包在 `filesDir/data`，学习数据目录为共享目录 `group/user`（不可用时退回扩展 `filesDir/user`）。
  - 主应用与扩展之间只通过共享目录（`dataGroupId = qingjian`）传递文件：`incoming/`（词库导入）、`contacts.json`（通讯录）、`main-to-ime.json` / `ime-to-main.json`（设置、命令、状态快照）、`export/`（导出文件）、`state/`（跨进程状态小文件）。扩展负责执行引擎/数据操作；主应用只做文件中转与 UI。
- 构建依赖：DevEco Studio / hvigor、OHOS SDK、CMake 调用 `cargo build` 生成 `libqingjian_ohos.so`；改 Rust 共享 crate 后要确保重编（必要时清 `entry/.cxx/**/rust/`）。
