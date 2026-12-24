# 04 依赖关系

## 1. Workspace 成员与内部依赖

所有外部依赖版本统一在根 `Cargo.toml` 的 `[workspace.dependencies]` 声明，子 crate 以 `xxx.workspace = true` 引用。内部依赖按各 crate 的 `Cargo.toml` 实际声明整理如下：

| crate / package | 依赖的内部 crate（不含 test/dev） | 备注 |
|---|---|---|
| `qingjian-core` | `qingjian-dictionary`、`qingjian-code`、`bamboo-slip-i18n` | 不依赖 translate / learning / predict 等实现 crate，通过 trait 注入 |
| `qingjian-dictionary` | `qingjian-format` | TSV / `.qj` 词库、码表、英文词表与音标 |
| `qingjian-format` | — | `.qj` 容器、`qjz` 压缩 |
| `qingjian-translate` | `qingjian-core`、`qingjian-format` | 实现 Core 的 `Translator` |
| `qingjian-learning` | `qingjian-core`、`qingjian-dictionary`、`qingjian-translate` | 实现 `Learner` 等；依赖翻译的 `LevelTable` 做词汇分级 |
| `qingjian-lm` | `qingjian-core`、`qingjian-format` | 实现整句 `LanguageModel` |
| `qingjian-neural` | `qingjian-core`、`qingjian-format` | 依赖 candle；feature 见下 |
| `qingjian-predict` | `qingjian-core` | 云联想/翻译/释义兜底；TLS 特性可切 |
| `qingjian-voice` | `qingjian-core` | 火山引擎流式识别，实现 `Transcriber` |
| `qingjian-asr` | `qingjian-core` | ONNX Runtime 动态加载的本地 ASR |
| `qingjian-code` | — | 代码识别与高亮 |
| `qingjian-platform` | `qingjian-core`、`qingjian-dictionary`、`qingjian-format`、`qingjian-predict`、`bamboo-slip-i18n` | 桌面配置、线协议、附加词库、音标 |
| `qingjian-render` | `bamboo-slip` | 候选窗/面板/状态条场景构建 |
| `bamboo-slip` | — | 通用自绘 UI 引擎；`resvg`、`cosmic-text`、`taffy`、`tiny-skia` |
| `bamboo-slip-i18n` | — | 文案目录 |
| `qingjian-update` | `qingjian-platform` | 更新索引、验签、版本比较 |
| `qingjian-shell` | `qingjian-core`、`qingjian-dictionary`、`qingjian-learning`、`qingjian-lm`、`qingjian-predict`（rustls）、`qingjian-render`、`qingjian-translate`、`qingjian-voice`、`qingjian-asr`、`qingjian-clipboard-sync`、`bamboo-slip-i18n` | 不依赖 `qingjian-platform` |
| `qingjian-clipboard` | `qingjian-clipboard-sync`、`qingjian-code` | 剪贴板存储与同步合并 |
| `qingjian-clipboard-sync` | — | 配对、加密通道、发现、合并 |
| `apps/macos`（`qingjian-macos`） | `qingjian-core`、`qingjian-dictionary`、`qingjian-learning`、`qingjian-platform`、`qingjian-predict`、`qingjian-render`、`qingjian-lm`、`qingjian-neural`（metal、zhiyi）、`qingjian-translate`、`qingjian-update` | IMK 壳 |
| `apps/windows/server`（`qingjian-windows-server`） | `qingjian-core`、`qingjian-dictionary`、`qingjian-learning`、`qingjian-lm`、`qingjian-neural`（zhiyi-onnx）、`qingjian-platform`、`qingjian-predict`、`qingjian-render`、`qingjian-translate`、`qingjian-update` | Server 进程（bin `qingjian-server`） |
| `apps/windows/tsf`（`qingjian-windows-tsf`） | `qingjian-core`、`qingjian-platform` | DLL 不依赖 Engine 依赖树；仅 dev 依赖 server 做协议测试 |
| `apps/windows/settings`（`qingjian-windows-settings`） | `qingjian-platform`、`qingjian-predict`、`qingjian-render`、`qingjian-learning`、`qingjian-core`、`qingjian-dictionary`、`qingjian-translate`、`qingjian-update` | 旧版设置（兜底） |
| `apps/linux/server`（`qingjian-linux-server`） | `qingjian-core`、`qingjian-dictionary`、`qingjian-learning`、`qingjian-lm`、`qingjian-neural`、`qingjian-platform`、`qingjian-translate`、`qingjian-predict` | Unix socket Server |
| `apps/linux/ibus`（`qingjian-linux-ibus`） | `qingjian-platform` | 前端不扛 Engine，只依赖线协议；dev 依赖 core 造数据 |
| `apps/android/core`（`qingjian-android`） | `qingjian-core`、`qingjian-dictionary`、`qingjian-learning`、`qingjian-lm`、`qingjian-predict`（rustls）、`qingjian-render`、`qingjian-translate`、`qingjian-voice`、`qingjian-clipboard-sync`、`bamboo-slip-i18n` | 独立拷贝 shell 的平台无关部分，不依赖 `qingjian-shell` |
| `apps/ohos/core`（`qingjian-ohos`） | `qingjian-core`、`qingjian-learning`、`qingjian-neural`（ochw）、`qingjian-shell`、`qingjian-format` | `qingjian-shell` 的 C ABI 出口 |
| `apps/settings`（`qingjian-settings`） | `bamboo-slip`（host）、`bamboo-slip-i18n`、`qingjian-render`、`qingjian-platform`、`qingjian-core`、`qingjian-predict`、`qingjian-update`、`qingjian-dictionary`、`qingjian-format`、`qingjian-learning`、`qingjian-translate`、`qingjian-clipboard` | 三平台共用设置程序 |
| `apps/clipboard`（`qingjian-clipboard-app`） | `bamboo-slip`（host）、`bamboo-slip-i18n`、`qingjian-clipboard`、`qingjian-clipboard-sync`、`qingjian-code` | 剪贴板独立进程 |
| `apps/cli`（`qingjian-cli`） | `qingjian-core`、`qingjian-dictionary`、`qingjian-learning`、`qingjian-platform`、`qingjian-predict`、`qingjian-lm`、`qingjian-neural`（zhiyi、zhiyi-onnx）、`qingjian-translate` | 验证/评测工具 |
| `tools/dict-convert` | `qingjian-core`、`qingjian-dictionary`、`qingjian-format`、`qingjian-lm`、`qingjian-neural`、`qingjian-translate` | 数据生成 |
| `tools/gloss-gen` | `qingjian-core` | 释义表生成 |
| `tools/release-sign` | `qingjian-update` | 发布签名 |

## 2. 依赖方向总图

```
                      ┌───────────────────────────┐
                      │       qingjian-format     │
                      └─────────────┬─────────────┘
                                    │
                      ┌─────────────▼─────────────┐
                      │    qingjian-dictionary    │◄──────────────┐
                      └─────────────┬─────────────┘               │
                                    │                             │
   qingjian-code ──►  qingjian-core ◄┴── qingjian-lm / neural      │
                          ▲  ▲  ▲                                │
        qingjian-translate─┘  │  └── qingjian-predict / voice / asr│
        qingjian-learning ────┘                                   │
                          ▲                                       │
        qingjian-platform─┘──► apps/{macos,windows/*,linux/server,settings,cli}
                          ▲
        qingjian-shell ───┘──► apps/ohos/core ──► libqingjian_ohos.so ──► ArkTS
              │
              └─(独立拷贝)──► apps/android/core ──► libqingjian_android.so ──► Kotlin
        qingjian-render ──► bamboo-slip；apps/{settings,clipboard} ──► bamboo-slip(+render)
        qingjian-clipboard ──► qingjian-clipboard-sync / qingjian-code
        qingjian-update ──► qingjian-platform
```

要点：

- `qingjian-core` 不依赖任何平台 crate；平台壳依赖 Core 与 `qingjian-platform`（桌面）或 `qingjian-shell`（鸿蒙）。
- `qingjian-shell` 按路径依赖 `qingjian-predict` 并关闭默认特性、开启 `rustls`（`default-features = false, features = ["rustls"]`），避免 `native-tls` 在移动端交叉编译失败；因此也不依赖桌面用的 `qingjian-platform`。
- `apps/ohos/core` 把 `qingjian-shell` 与 `qingjian-neural`（`ochw` 手写）一起编入 `libqingjian_ohos.so`；`entry/src/main/cpp/napi_init.cpp` 再包装成 `libentry.so`。
- `apps/android/core` 与 `qingjian-shell` 是两份实现，模块结构基本一致；合入共享 crate 的计划见 `docs/plan/roadmap.md` Phase 5。
- `apps/windows/tsf` 不能带 Engine 依赖树，因此与 `apps/windows/server` 分成两个 package；DLL 只持有协议类型与 TSF/COM 逻辑。
- `bamboo-slip`、`bamboo-slip-i18n`、`qingjian-render` 采用双许可：`GPL-3.0-or-later OR LicenseRef-Qingjian-Commercial`。仓库其余部分为 `GPL-3.0-or-later`。

## 3. 特性开关（features）

| crate | feature | 作用 |
|---|---|---|
| `qingjian-predict` | `default = ["native-tls"]` | 桌面走系统 TLS（Windows SChannel、macOS Security、Linux OpenSSL） |
| | `rustls` | 移动端（Android/鸿蒙）走 rustls（ring + webpki-roots），不链系统 TLS |
| `qingjian-neural` | `default = []` | 默认不带模型后端 |
| | `zhiyi` / `zhiyi-onnx` | 知意选词模型（candle 实现 / 经 ONNX Runtime `ort` 动态加载） |
| | `metal` / `accelerate` | Apple GPU / Accelerate BLAS（macOS） |
| | `ochw` | ochwpro 手写识别（鸿蒙手写面板） |
| `bamboo-slip` | `host` | 窗口宿主（winit + softbuffer + arboard），设置程序/剪贴板使用 |
| `apps/cli` | 依赖 `qingjian-neural` 的 `zhiyi`、`zhiyi-onnx` | 模型评测与调试 |

## 4. 外部依赖（根 `Cargo.toml`）

| 领域 | 依赖 |
|---|---|
| 序列化/配置 | `serde`、`serde_json`、`toml`、`toml_edit`、`clap`、`jiff`、`plist` |
| 错误/日志 | `thiserror`（错误统一用它，不用 anyhow）、`tracing`、`tracing-subscriber`、`tracing-appender` |
| 配置环境 | `dotenvy` |
| 数据容器/性能 | `memmap2`、`zerocopy`、`foldhash`、`sha2` |
| 简繁转换 | `ferrous-opencc`（只开 `s2t-conversion`，编译期嵌入字典） |
| 网络/云端 | `async-openai`（chat-completion/byot/middleware）、`reqwest`、`rustls`、`webpki-roots`、`tokio`、`uuid` |
| 本地神经推理 | `candle-core`、`candle-nn`、`libloading`（动态加载 ONNX Runtime）、`ort`（可选，仅 `qingjian-neural` 的 zhiyi-onnx） |
| 资源解包（鸿蒙按需下载） | `sha2`、`tar`、`bzip2`（`qjz` 的 gzip 由 `qingjian-format` 的 `flate2` 处理） |
| 自绘 UI | `tiny-skia`、`cosmic-text`（团队 fork，opsz 补丁，根 `Cargo.toml` 的 `[patch.crates-io]`）、`zeno`、`taffy`（flexbox/grid）、`winit`、`softbuffer`、`arboard`、`png`、`resvg`、`ttf-parser` |
| 剪贴板/同步 | SQLite（`qingjian-clipboard`）、`snow`（Noise 协议）、`spake2`（配对）、`mdns-sd`、`if-addrs` |
| 更新验签 | `ed25519-dalek`、`base64` |
| 越南语 | `vi` |
| 平台专用 | macOS：`objc2`、`objc2-foundation`、`objc2-app-kit`、`objc2-input-method-kit`、`objc2-core-text`、`objc2-core-foundation`、`objc2-core-graphics`；Windows：`windows` / `windows-core`、`windows-numerics`、`windows-registry`、`embed-manifest`、`winresource`；Linux IBus：`zbus`；Linux server：`libc` |

## 5. 鸿蒙端运行时依赖与边界

- **ArkTS 系统 Kit**：`@kit.IMEKit`（输入法框架）、`@kit.AbilityKit`、`@kit.ArkData`（preferences）、`@kit.CoreFileKit`（文件/选择器）、`@kit.BasicServicesKit`（pasteboard/commonEvent/deviceInfo）、`@kit.NetworkKit`、`@kit.ContactsKit`、`@kit.PerformanceAnalysisKit`（hilog）、`@kit.LocalizationKit`（资源）等。
- **原生侧**：`libentry.so`（NAPI 桥）→ `libqingjian_ohos.so`（`qingjian-ohos`，内含 `qingjian-shell`、`qingjian-core`、`qingjian-neural` 的 `ochw` 等）；本地语音另加载 ONNX Runtime 动态库（`qj_voice_*` / `qingjian-asr`，仅 arm64-v8a，x86_64 模拟器回退）。
- **进程/沙箱边界**：
  - 主应用（`EntryAbility`）与输入法扩展（`QingjianInputMethod` ExtensionAbility）是不同进程、不同沙箱；扩展的随包数据解包在 `filesDir/data`，学习数据优先放共享目录（`group/user`），不可用时退回扩展私有的 `filesDir/user`。
  - 两进程只通过共享目录（`dataGroupIds`，见 `ImeShare`）交换文件：`incoming/`、`main-to-ime.json`、`ime-to-main.json`、`export/`、`backup/`、`restore/`、`state/`；扩展负责执行引擎/数据操作，主应用只做 UI 与文件中转。
  - 跨进程通知：`commonEventManager` 发布/订阅 `qingjian.settings_changed`；另有 50ms 防抖的分发同步。
- **构建依赖**：DevEco Studio / hvigor、OHOS SDK、CMake 调 `cargo build` 生成 `libqingjian_ohos.so`（`nativeCompiler: BiSheng`）；改 Rust 共享 crate 后要确保重编（`entry/src/main/cpp/CMakeLists.txt` 的 cargo `DEPENDS` 只 GLOB `apps/ohos/core/src/*.rs`，不会自动感知 `crates/` 变化，需 touch `core/src` 或手动 `cargo build`）。
- **权限**（`module.json5`）：`ohos.permission.MICROPHONE`（语音输入）、`ohos.permission.INTERNET`、`ohos.permission.VIBRATE`；剪贴板读取走 `PasteButton` 安全控件临时授权，不声明 `READ_PASTEBOARD`。
- **设备类型**：`deviceTypes` 当前为 `default`、`tablet`、`2in1`（`phone` 在配置中注释掉，可按发布需要调整）。
