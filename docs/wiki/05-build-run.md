# 05 构建与运行

## 1. 通用命令（仓库根目录）

```bash
cargo build                                   # 整个 workspace
cargo test                                    # 全部测试；-p <crate> 单个，可加测试名过滤
cargo clippy --all-targets -- -D warnings
cargo fmt --all
cargo run -p qingjian-cli -- <拼音>...          # Core 主要验证方式；--typing / --replay / --eval-text 见 notes/crate-notes.md
cargo run -p qingjian-settings                  # 桌面设置程序（需图形环境）
```

- **输入法核心改动**（排序 / 整句 / 纠错）先跑 `apps/cli` 再合；性能改动用 release 构建跑 `--typing`，目标每键 10 ms 内。
- **Windows 本机只做类型检查**可用 `cargo check --target x86_64-pc-windows-gnu`；真编译与真机测试在 Windows 机器上做（部署见 `apps/windows/README.md`）。
- **提交前钩子**：`git config core.hooksPath .githooks` 启用一次。
  - `pre-commit`：禁装饰性分隔注释 + `cargo fmt` + `cargo clippy`（非 Apple 平台自动排除 `qingjian-macos`；碰了 macOS 壳/依赖时对 `aarch64-apple-darwin` 做 clippy 类型检查）。
  - `commit-msg`：Conventional Commits 格式校验。
  - `pre-push`：全 workspace 测试。
- 当前测试规模：`crates/` 与 `apps/` 下共约 2100+ 个 `#[test]`（随提交变化）。

## 2. 各平台构建与运行

| 平台 | 命令 / 方式 | 说明 |
|---|---|---|
| macOS | `apps/macos/scripts/bundle.sh --install` / `--pkg` | 装到 `~/Library/Input Methods/`（IMK 壳不能 `cargo run` 验证）；`--pkg` 出分发包；端到端可用 `osascript` 向 TextEdit 发按键读回文本。设置程序装在 `Qingjian.app/Contents/Applications/` |
| Windows | 见 `apps/windows/README.md`、`apps/windows/scripts/` | `apps/windows/server` 编出 `qingjian-server.exe`（Engine + IPC + 自绘候选窗/状态条），`apps/windows/tsf` 编出 `qingjian_tsf.dll`（TSF 文本服务）；`apps/windows/installer` 为 Inno Setup 安装器；`settings` 为旧版 WinUI 3 兜底设置。`QINGJIAN_UIACCESS=1` 仅由 `build.ps1 -Sign` 打开（未签名 exe 带 uiAccess 起不来，os error 740） |
| Linux | `apps/linux/server` + `fcitx5` / `fcitx4` / `ibus`；`apps/linux/scripts/` 安装卸载 | Server 手动启动或装成 systemd 用户服务；Fcitx5 为默认面板，Fcitx4 适配 Ubuntu 22.04，IBus 为第二前端。预编译包：`apps/linux/packaging/build.sh`（容器打 deb/rpm）、`apps/linux/appimage/build.sh`（AppImage）与 `test/test.sh` 多发行版实测；细节见 `docs/notes/linux-fcitx5.md`、`linux-fcitx4.md`、`linux-packaging.md`、`linux-appimage.md` |
| Android | `cd apps/android && ./gradlew installDebug`（并排安装加 `-PsideBySide`） | 需要 Android SDK（platform 36、NDK 29.0.13599879）、JDK 17+、Rust `aarch64-linux-android` 目标与 `cargo-ndk`；`preBuild` 自动跑 `cargoNdk`（编 `libqingjian_android.so`）与 `stageData`（有 `data/generated/dict.qj` 带产品数据，否则退回 `assets/sample/`）；`./gradlew assembleRelease` 出 release 包；`adb logcat -s qingjian` 看 Rust 日志；详见 `apps/android/README.md` |
| 设置程序（桌面） | `apps/settings` 三平台共用 | macOS 在 `Qingjian.app/Contents/Applications/`，Windows/Linux 与 Server 同目录；`--png <目录>` 拷一份配置按脚本截图（离屏渲染） |
| 青简剪贴板 | `apps/clipboard`（Windows/macOS 独立进程） | macOS 版为输入法包里的 `QingjianClipboard.app`，由输入法按配置拉起；`cargo run -p qingjian-clipboard-app --example render_tray_icon` 生成托盘图标 |
| 鸿蒙 | 见 §3 | DevEco Studio 或命令行 hvigor |

## 3. 鸿蒙端（`apps/ohos`）

### 3.1 工程配置

- DevEco Studio 工程，`entry` 单模块 + `core`（Rust crate `qingjian-ohos`）。
- `apps/ohos/build-profile.json5`：`runtimeOS: "HarmonyOS"`、`targetSdkVersion: "26.0.0"`、`compatibleSdkVersion: "5.1.0(18)"`、`nativeCompiler: "BiSheng"`（以当前文件为准）。
- `entry/src/main/module.json5`：主应用 `EntryAbility`、备份扩展 `EntryBackupAbility`、输入法扩展 `QingjianInputMethod`（`type: "inputMethod"`，`dataGroupIds` 声明共享沙箱）。

### 3.2 Rust 内核与原生桥

- `entry/src/main/cpp/CMakeLists.txt` 调 `cargo build` 编 `libqingjian_ohos.so`；`napi_init.cpp` 把 C ABI 包成 `libentry.so`；ArkTS 经 `import native from 'libentry.so'`（`model/Native.ets`）调用。
- **注意**：CMake 的 cargo custom command `DEPENDS` 只 GLOB `apps/ohos/core/src/*.rs`，改 `crates/` 下的共享依赖不会触发重编（`.so` 会陈旧）——需 `touch apps/ohos/core/src/*.rs` 或手动 `cargo build`。
- 随包数据由 `apps/ohos/scripts/stage-data.py` 拷入 `entry/src/main/resources/rawfile/data` 并写 `manifest.json`；`DataBootstrap.unpack` 首启比对解包到沙箱 `filesDir/data`（详见 [06-ohos.md](06-ohos.md)）。
- 本地语音 ONNX Runtime 由 `apps/ohos/scripts/fetch-ort.py` 准备，仅 `arm64-v8a`；`x86_64` 模拟器本地 ASR 回退。

### 3.3 命令行构建

- 用 DevEco 自带工具（示例路径 `D:\Program Files\Huawei\DevEco Studio\tools\node\node.exe`、`tools\hvigor\bin\hvigorw.bat`）：

```bash
# 在 apps/ohos 下（Git Bash 示例）
hvigorw assembleHap --mode module -p product=default
# 产物：entry/build/default/outputs/default/entry-default-signed.hap
```

- 构建后确认 `build_log.txt` 中 `BUILD SUCCESSFUL`；`wmic.exe` 被安全软件拦截只是探测系统语言的降级现象，不影响产物。
- 安装到真机：`hdc install -r <hap>`（**不要卸载**旧包，会触发输入法自动切换；覆盖安装即可）。
- 逻辑自检：`apps/ohos/tools/uitest/run.js`（需 Node 22+/24 的 `--experimental-strip-types` 或直接 `node`），覆盖 model 层纯逻辑；UI 改动用 `pages/PanelPreview.ets` 在真机校对布局。
- 真机验证清单见 `docs/plan/ohos-core.md` 各节；布局规格见 `docs/design/harmony-ui.md`。

### 3.4 其它注意事项

- 桌面候选窗的 `Image` 必须 `syncLoad(true)`。
- 布局尺寸严格单向流：UI 根容器 `onAreaChange` → `reportUiArea()` 写 `PANEL_W/H`；请求尺寸只做首帧/方向变更占位，`applyKeyboardScale()` 只 resize 不回写 UI 尺寸。
- `data-group-id` 未批下来时共享沙箱相关功能静默降级（主应用与扩展各自本地存储，跨进程中转不可用）。

## 4. 测试、CI 与发版

### 4.1 测试方式

```bash
cargo test -p qingjian-core           # Core 单测
cargo test -p qingjian-shell          # 移动端共享壳（含集成测试 tests/session.rs）
cargo test -p qingjian-neural --features ochw   # 含手写模型
cargo test -p qingjian-android        # Android Rust 侧
cargo test -p qingjian-dictionary -p qingjian-learning
cargo clippy --all-targets -- -D warnings
cargo deny check                      # 依赖许可证/重复版本/漏洞/来源门禁
```

### 4.2 CI（`.github/workflows/`）

7 个 job，全部 `--locked`：

| job | 内容 |
|---|---|
| `core` | Linux 全量：fmt / 文档 / clippy / rustdoc / test / 两个 Fcitx 壳 / 安装脚本；含 Android rustls TLS 路径的 lint 与测试；`cargo deny check` 合并门禁 |
| `release` | release profile 下 clippy |
| `shellcheck` | 安装/打包脚本 shell 检查 |
| `macos` | IMK 壳编译与测试 |
| `linux-22_04` | 最老受支持发行版构建 |
| `android` | debug APK 构建 |
| `windows` | Windows 五个 crate（含青简剪贴板）+ `qingjian-platform` + 32 位 DLL |

- 依赖门禁：`cargo deny check`（许可证 / 来源 / 重复版本 / RustSec / yanked）+ 每周 `audit.yml` 漏洞检查；两处 RUSTSEC 豁免清单由 CI 机械校验一致。

### 4.3 发版

- 版本号：`crates/*` 用 `version.workspace = true`（根 `Cargo.toml`）；`apps/*` 各壳写死自己的 `version`（Windows 读 `server/Cargo.toml`）。发版之间带 `-dev`（如 `0.3.6-dev`），打包脚本接 git 短哈希。
- 发版：推 `<平台>-v<版本>` 标签触发 `release.yml`；门禁是版本号 = 标签且不带 `-dev`、标签在 main 分支、产品数据按 `SHA256SUMS` 校验。标签后再改为下一个 `-dev`。
- 流程与 Secrets 见 [`docs/notes/release.md`](../notes/release.md)；CHANGELOG 手写维护。

## 5. 数据生成

```bash
cargo run -p qingjian-dict-convert -- --help      # 词库 / 语言模型 / 音标 / emoji / 码表打包
cargo run -p qingjian-gloss-gen -- --help         # 释义表生成
# tools/corpus：Python / uv 语料预处理脚本
# tools/ochw-convert/convert.py：手写模型转换（PyTorch → FP16 safetensors）
```

- 输出目录 `data/generated/`（gitignore）。各子命令、产物文件名与常数细节见 [`docs/notes/crate-notes.md`](../notes/crate-notes.md)。
- 鸿蒙随包数据：`python apps/ohos/scripts/stage-data.py`（拷入 rawfile 并写 manifest）；Android `stageData` Gradle 任务自动处理。

## 6. 应用商店素材

`assets/store/build_posters.py` 用本机 Edge（Chromium）无头模式按精确像素渲染，生成 15 张 PNG 到 `assets/store/{phone,tablet,pc}/`：

```bash
python assets/store/build_posters.py            # 生成全部 15 张 + 校验尺寸
python assets/store/build_posters.py --check    # 只校验已生成 PNG 的尺寸与大小
```

尺寸遵循华为应用市场《应用素材规范》：手机 1920×1080 / 1080×1920、平板 1920×1280 / 1280×1920、PC 1920×1080，PNG ≤ 5MB。

## 7. 文档同步约定

- 改了用户可感知行为（按键、菜单、设置程序、配置文件、数据文件）→ 同一提交更新 `docs/user/` 对应页（按键改动同时改 `keys.md`）。
- 改了 crate 实现要点（数据文件、常数、生成命令）→ 同步 `docs/notes/crate-notes.md`。
- 鸿蒙端布局/设置变更 → 同步 `docs/design/harmony-ui.md`；框架踩坑 → `docs/notes/harmony.md`；安卓 → `docs/notes/android.md`。
- 本 Wiki 与代码冲突时以代码为准，并更新相应页面。
