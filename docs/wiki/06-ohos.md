# 06 鸿蒙端专题

## 组成

```
apps/ohos/
├── build-profile.json5 / hvigorfile.ts      DevEco 工程配置
├── core/                                     crate qingjian-ohos（C ABI 出口）
└── entry/src/main/
    ├── module.json5                          主应用 EntryAbility + 输入法扩展
    ├── cpp/                                  CMakeLists.txt + napi_init.cpp → libentry.so
    ├── ets/
    │   ├── entryability/EntryAbility.ets     主应用入口
    │   ├── pages/Index.ets                   主应用三 tab（首页/生词本/设置）
    │   ├── pages/PanelPreview.ets            面板预览
    │   ├── inputmethod/
    │   │   ├── InputMethodService.ets        输入法扩展入口
    │   │   ├── model/                        引擎/会话/面板/设置/中转/存储模型
    │   │   ├── components/                   键盘、候选条、各面板、设置面板
    │   │   └── pages/Index.ets               输入法界面单入口（按 ImeState.MODE 组合）
    │   └── settings/                         主应用与扩展共用的设置页组件
    └── resources/                            字符串、颜色、图标、rawfile（随包数据/模型）
```

## 两个进程 / 沙箱

| | 主应用 `EntryAbility` | 输入法扩展 `InputMethodExtensionAbility` |
|---|---|---|
| 入口 | `entryability/EntryAbility.ets` | `inputmethod/InputMethodService.ets` |
| 页面 | `pages/Index.ets`（首页/生词本/设置） | `inputmethod/pages/Index.ets` + 键盘/面板 |
| 引擎 | 无（`ImeEngine.handle = 0`） | `ImeEngine.start(dataDir, userDir)` |
| 职责 | UI、文件选择/导出目标选择、设置展示与请求 | 输入法会话、引擎装配、学习/统计/生词本/词库/剪贴板真实读写、模型安装 |

## Rust NAPI 出口

- `apps/ohos/core/src/{out,panels,store,cloud}.rs` 导出 C ABI；`entry/src/main/cpp/napi_init.cpp` 转成 `libentry.so` 的 NAPI 方法；ArkTS `inputmethod/model/Native.ets` 封装并声明类型。
- 会话类出口用句柄（仅主线程）；store 类出口按目录读写、不需要句柄（主应用也能调用，但按本仓库约定，主应用不直接读写扩展数据，只通过共享目录中转）。
- 关键返回类型：`NativeFrame`、`NativeStripMeta`、`NativeDesktopMeta`、`NativePalette` 等，字段与 Android `qingjian-shell` 一致。

## 共享目录中转协议（核心约定）

**规矩：共享目录是文件中转站，不承担功能实现。只负责传递数据（导入/导出输入法数据、设置输入法功能状态等）。**

- 共享目录来自 `context.getGroupDir('qingjian')`（`ImeShare.init` 异步探测；未批下来时 `groupDir()` 为空，相关功能提示不可用并降级）。
- 文件布局（均在共享目录下）：
  - `incoming/`：主应用写入待导入词库文件，扩展启动时逐个导入并删除。
  - `manifest.json`：扩展写入最近一次导入结果（`last_message`、`time`）。
  - `main-to-ime.json`（`ImeShare.outboxPath`）：主应用写给扩展的请求，包含设置补丁 `settings` 与命令队列 `commands`。
  - `ime-to-main.json`（`ImeShare.inboxPath`）：扩展写给主应用的状态快照与命令结果，包含设置快照、引擎状态、统计/生词本/词库数据、剪贴板条数、导出结果等。
  - `export/`（`ImeShare.exportDir`）：扩展执行导出命令时写入的导出文件；主应用只负责从该目录复制到用户选择的目录。
  - `backup/`（`ImeShare.backupDir`）：扩展生成的备份 zip（含 `manifest.json` 与逐文件 SHA-256，支持 `learning` / `dicts` / `resources` / `full` 四个范围）。
  - `restore/`（`ImeShare.restoreDir`）：主应用放入的待恢复文件（备份 zip 或旧版导出的 `.tsv` / `.json`），扩展校验/解压后恢复并删除源文件。
- 流程：
  1. 主应用设置页修改设置 → 更新本端 prefs 显示并 `ImeTransfer.publishSettings()` 把设置快照合并写进 `main-to-ime.json`；同时广播 `qingjian.settings_changed` 让运行中的扩展立即同步。
  2. 扩展在 `ImeDataSync.sync(context)`（onCreate）及收到设置广播/`inputStart` 时消费 `main-to-ime.json`：应用设置补丁到 `ImePrefs`、执行命令（导出、清空学习数据、清空剪贴板、删除词库、生词本改词等）、写回 `ime-to-main.json`。
  3. 主应用打开页面时读取 `ime-to-main.json` 刷新设置值/统计/生词本/词库/导出状态；共享目录探测（`ImeShare.init`）是异步的，页面等探测结束后补读一次，并写 `refresh` 命令（扩展运行中会立刻回写新快照，没运行就留在队列里等下次唤起输入法）。生词本查询 / 改动命令回写时带 `vocabKey`（language|search|filter|level），主应用据此判断快照里的 `vocabPage` 是否对应当前筛选；需要导出时写导出命令，扩展生成到 `export/` 后主应用再复制到用户目录。
- 设置同步是幂等合并：`settings` 里只放发生变化的键或完整快照均可，扩展按字段覆盖；扩展应用远端设置时置 `ImePrefs.applyingRemote`，避免再次回写形成循环。

## 设置功能对照（扩展已实现 → 主应用）

主应用设置页布局参考 Android `SettingsPage`：状态卡 + 分组（打字 / 学语言 / 剪贴板 / 其他）；鸿蒙壳已下线云端大模型与云端翻译，不再有「联网服务」分组，语音识别并入「打字」组（Rust 内核的云联想 / 翻译出口仍保留，仅壳不再接入）。设置项功能以输入法扩展已实现的能力为准：

| 分组 | 主应用入口 | 对应扩展/共享组件 |
|---|---|---|
| 状态卡 | 当前输入法检测、已启用/未启用、切换/去设置按钮 | 系统 `inputMethod` API；`InputMethodListDialog` / 系统输入法设置 |
| 打字 | 输入、键盘、外观、词库、手写、语音识别 | `InputSettings`、`KeyboardSettings`、`AppearanceSettings`、`DictSettings`、`HandwritingSettings`、`VoicePage`（`NetworkSettings`，仅本地离线模型） |
| 学语言 | 学习语言（单选弹窗） | `ImePrefs.learningLanguage`，与 `InputSettings` 同源 |
| 剪贴板 | 剪贴板（条数档位、清空历史） | `ImePrefs.clipboardLimit` + `ImeTransfer` 清空命令（扩展执行） |
| 其他 | 数据（导出/清空学习数据/详细日志/打包日志）、关于 | `DataSettingsPage` / `AboutSettingsPage`；数据操作经 `ImeTransfer` 请求扩展执行 |
| 首页 | 输入统计、生词本 | 主应用读取扩展写出的 `ime-to-main.json` 快照（扩展进程在时也经中转） |

扩展未实现、主应用暂不提供的安卓设置项：剪贴板记录开关/代码高亮、局域网同步、游戏键盘、滑行输入、上滑开关、空格挪光标等；「资源下载」因主应用与扩展的 `dataDir` 不同，仍在输入法面板设置里提供（扩展沙箱安装模型）。

## 构建与验证

- DevEco 构建/运行；或命令行 hvigor（需出沙箱/设置 `DEVECO_SDK_HOME`）。
- 真机验证清单见 `docs/plan/ohos-core.md` 各节；布局规格见 `docs/design/harmony-ui.md`。
- 共享沙箱需要 AGC 的 data-group-id 配置；未批时降级，设置页会提示「共享目录不可用，改动在输入法启动后同步」之类的状态。
- 改 Rust 共享 crate 后需重编原生库（清 `entry/.cxx/**/rust/` 或确认 CMake 重新 `cargo build`）。
