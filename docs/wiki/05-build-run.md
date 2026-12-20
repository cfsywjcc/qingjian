# 05 构建与运行

## 通用命令（仓库根目录）

```bash
cargo build                                   # 整个 workspace
cargo test                                    # 全部测试；-p <crate> 单个，可加测试名过滤
cargo clippy --all-targets -- -D warnings
cargo fmt --all
cargo run -p qingjian-cli -- <拼音>...          # Core 主要验证方式；--replay / --eval-text 见 crate-notes
```

- 排序 / 整句 / 纠错的改动先跑 `apps/cli` 再合。
- Windows 本机若只做类型检查可用 `cargo check --target x86_64-pc-windows-gnu`；真编译与真机测试在 Windows 机器上做（部署见 `apps/windows/README.md`）。
- 提交前钩子：`git config core.hooksPath .githooks`；`.githooks/pre-commit`（禁装饰性分隔注释 + fmt + clippy）、`commit-msg`（Conventional Commits）、`pre-push`（全 workspace 测试）。

## 各平台运行/打包

| 平台 | 命令 / 方式 |
|---|---|
| macOS | `apps/macos/scripts/bundle.sh --install` 装到 `~/Library/Input Methods/`（IMK 不能 `cargo run` 验证）；`--pkg` 出分发包；端到端可用 `osascript` 往 TextEdit 发按键再读回 |
| Windows | `apps/windows/server` 为 Server 进程，`tsf` 为 TSF DLL；部署方式见 `apps/windows/README.md`；安装器 `apps/windows/installer`（Inno） |
| Linux | `apps/linux/server` 手动启动或装成 systemd 用户服务；Fcitx5 默认面板，另有 Fcitx4 适配与 IBus 前端；安装/卸载见 `apps/linux/scripts/`；容器打包见 `apps/linux/packaging/build.sh`、`apps/linux/appimage/build.sh`；细节见 `docs/notes/linux-fcitx5.md`、`linux-fcitx4.md`、`linux-packaging.md`、`linux-appimage.md` |
| Android | Gradle 构建时自动跑 `cargo ndk` 编 `libqingjian_android.so`；见 `apps/android/README.md` |
| 设置程序（桌面） | `apps/settings` 三平台共用，macOS 装在 `Qingjian.app/Contents/Applications/`，Windows/Linux 与 Server 同目录；`--png <目录>` 拷配置按脚本截图 |
| 青简剪贴板 | `apps/clipboard`（Windows/macOS 独立进程），macOS 版为输入法包里的 `QingjianClipboard.app`，由输入法按配置拉起 |

## 鸿蒙端（apps/ohos）

- 工程：DevEco Studio 工程，`entry` 单模块 + `core`（crate `qingjian-ohos`）。`build-profile.json5` 中 `compatibleSdkVersion = 15`、`targetSdkVersion = 26.0.0`（以当前文件为准）。
- Rust 内核：`entry/src/main/cpp/CMakeLists.txt` 调 cargo 编 `libqingjian_ohos.so`，`napi_init.cpp` 包成 `libentry.so`；ArkTS 通过 `import native from 'libentry.so'`（`Native.ets`）调用。
- 命令行构建：用 DevEco 的 hvigor（需设置 `DEVECO_SDK_HOME`，并可能需要出沙箱执行）；或直接用 DevEco Studio 打开 `apps/ohos` 运行到真机/模拟器。
- 布局校对：`pages/PanelPreview.ets` 是不接框架的面板预览页；真机截图在 `docs/design/prototype/screens/`。
- 注意：
  - 桌面候选窗的 `Image` 必须 `syncLoad(true)`。
  - 改 Rust 共享 crate 后要确保重编（清 `entry/.cxx/**/rust/` 或确认 CMake 重新 `cargo build`）。
  - 本地语音仅 `arm64-v8a` 带 ONNX Runtime；`x86_64` 模拟器本地 ASR 回退。
  - `data-group-id` 未批下来时共享沙箱相关功能静默降级（主应用与扩展各自本地存储，跨进程中转文件不可用）。

## CI 与发版

- CI 七个 job，全部 `--locked`：`core`（Linux 全量：fmt/文档/clippy/rustdoc/test/两个 Fcitx 壳/安装脚本 + Android rustls 路径 lint 与测试）、`release`（release profile clippy）、`shellcheck`、`macos`、`linux-22_04`、`android`（debug APK）、`windows`（Windows 五个 crate 含青简剪贴板 + `qingjian-platform` + 32 位 DLL）。
- 依赖门禁：`cargo deny check`（`core` job 合并门禁）+ 每周 `audit.yml` 漏洞检查；两处 RUSTSEC 豁免清单由 CI 校验一致。
- 发版：推 `<平台>-v<版本>` 标签触发 `release.yml`；门禁是版本号 = 标签且不带 `-dev`、标签在 main、产品数据按 `SHA256SUMS` 校验。流程见 [notes/release.md](../notes/release.md)。
- 版本号：`crates/*` 用 `version.workspace = true`；`apps/*` 各壳写死自己的 `version`；发版之间带 `-dev`。

## 文档同步

- 改了用户可感知行为（按键、菜单、设置程序、配置文件、数据文件）→ 同一提交更新 `docs/user/` 对应页（按键同时改 `keys.md`）。
- 改了 crate 实现要点（数据文件、常数、生成命令）→ 同步 `docs/notes/crate-notes.md`。
- 鸿蒙端布局/设置变更 → 同步 `docs/design/harmony-ui.md`；工程踩坑/框架记录 → `docs/notes/harmony.md`。
