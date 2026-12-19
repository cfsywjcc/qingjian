# 鸿蒙端接入 qingjian 内核的任务规划

2026-11-27 定向。目标：把 Rust 内核（`qingjian-core` 及其配套 crate）经 NAPI 接进 `apps/ohos` 的 HarmonyOS NEXT 壳，
功能对标安卓端（`apps/android`）。对标基准与取舍见 [notes/android.md](../notes/android.md)；
界面规格与 NAPI 出口契约见 [design/harmony-ui.md](../design/harmony-ui.md)「与 Rust 帧的对接」，帧 JSON（`Frame`）与
候选条元数据（`StripMeta`）沿用 Android 字段，不另起一套。

## 现状

- 壳 UI 已按原型落地：K1–K20（键盘各形态、符号 / 表情 / 剪贴板 / 常用语 / 功能 / 工具栏 / 高度面板）、设置应用 A1 首页 / A2 主页 / A7 生词本三个 tab；
  **M3–M6 已实现（2026-11-27）**：A3–A10 设置二级页（`ets/settings/` 共享组件，主应用与键盘面板两处可用）、五套输入方案、面板目录 / 剪贴板 / 常用语落盘、
  云联想 / 密钥（Asset Store Kit）/ 快捷翻译 / 语音输入；A11–A12（本地 ASR、手写）未做；桌面模式（D1–D3）未做。见 harmony-ui.md 的页面清单。
- 组字是 ArkTS 兜底：`entry/src/main/ets/inputmethod/model/ImeEngine.ets` 用内置演示词表撑起组词 / 候选 / preedit；
  `ImeSession` 的动作统一走它，UI 层经 `ImeState`（AppStorage）订阅。接 NAPI 只换 `ImeEngine` 的接口位置，UI 不用动。
- **2026-11-27 M0 已完成**：平台无关壳逻辑进 `crates/qingjian-shell`（拷贝自 `apps/android/core`，安卓不动）；`apps/ohos/core`（`qingjian-ohos`）出 C ABI、
  `napi_init.cpp` 包成 NAPI；aarch64 / x86_64 交叉编译过（rustls/ring 无补丁直过），hvigor 打包出 HAP；冒烟出口 `create` / `push` 已接
  （`InputMethodService.onCreate`，真机验证见下）。工程记录见 [notes/harmony.md](../notes/harmony.md)。
- 随包数据已产品化（2026-11-27）：`python apps/ohos/scripts/stage-data.py` 把 `data/generated/` 的产品 `.qj`（缺了退回 assets/sample 样例）
  拷进 `rawfile/data/` 并写 manifest.json，构建前跑一次；启动时 `DataBootstrap` 按 manifest 比对沙箱版本，变了才清空重解（上百 MB 不能每次重写）。
- 平台框架接口（Panel、InputClient）的补充记录也进 `docs/notes/harmony.md`（仿 notes/android.md）。

## 排期原则

1. 先打通数据链路（Frame JSON）再上 Rust 位图渲染：候选 / 上屏错了先能看出是内核还是渲染的问题。
2. 每个 M 结束都要真机能装能打字，不留「模拟器能跑」的中间态。
3. 出口契约对齐 Android：`apps/android/core` 的 `session/` / `store/` / `frame/` 能搬的搬，只换出口层（JNI → NAPI）。
4. 鸿蒙独有或安卓没有的（桌面模式、手写、本地 ASR）按 `docs/design/harmony-*.md` 的既定设计做，不在本文重复。

## M0 — Rust on OHOS 基建（2026-11-27 完成）

- [x] 新 crate `apps/ohos/core`（`qingjian-ohos`，workspace 成员）与共享 crate `crates/qingjian-shell`
  （`apps/android/core` 平台无关部分的拷贝；本分支不动安卓，安卓侧合入留到 feat/android，两边暂需人工同步），
  依赖约束同安卓：不引 `qingjian-platform`，`qingjian-predict` 按路径引、关缺省开 `rustls`。
- [x] 交叉编译打通：target `aarch64-unknown-linux-ohos`（真机）与 `x86_64-unknown-linux-ohos`（模拟器），用 DevEco SDK 的 OHOS NDK clang
  当 linker（`--target` / `--sysroot` 参数；target 封装是 sh 脚本 Windows 用不了）；工具链写进 `core/.cargo/config.toml`（CMake 生成）；
  rust-toolchain 1.96.0 → 1.97.1（镜像缺 1.96.0 的 gnu 包）。
- [x] 构建接进 hvigor：`CMakeLists.txt` 配置阶段生成 cargo config、构建阶段跑 `cargo build --release`（`CARGO_TARGET_DIR` 在 `.cxx/rust/`），
  产物以 IMPORTED 库链接进 entry，hvigor 连 `libqingjian_ohos.so` 一起打进 HAP。
- [x] NAPI 出口层：手写 `napi_init.cpp` 包 C ABI（不用 napi-ohos 框架，依赖面最小），出口 `create` / `destroy` / `push` / `backspace` /
  `select` / `space` / `commitRaw` / `clear` / `reset` / `version`；句柄 i64、出口拦 panic、失败 null → ArkTS undefined；类型声明在
  `cpp/types/libentry/Index.d.ts`。
- [x] 随包数据机制（M0 版）：`rawfile/data/` 放样例 TSV（assets/sample 拷贝），启动解到 `filesDir/data`；产品 `.qj` 打包机制已于 2026-11-27 补上（`apps/ohos/scripts/stage-data.py`，见现状）。
- [ ] 验收：真机装 HAP、切到青简输入法，hilog（tag `QingjianIme`）见 version / handle / push 帧 —— **等真机切输入法验证**（shell 的
  `ime activate` 不生效，要在系统设置或应用引导页切）。

## M1 — 引擎接入：替换 ImeEngine

2026-11-27 实现完成（含 M2 的候选条位图与配色），**真机验收未做**。

- [x] 第一批出口：`create` / `destroy` / `push` / `backspace` / `select` / `space` / `enter`（`commitRaw`）/ `escape`（`clear`）/ `cleared` / `moveCaret`，
  另加 `selectTranslation` / `forget` / `toggleSingleChars` / `setNineKey` / `setTraditional` / `hasOffer`（对应安卓 `jni/operations.rs` 与 Composer 的 offer 收起），
  返回 `Frame` JSON（`commit` / `preedit` / `candidates` / `replace` 等字段）。
- [x] ArkTS 接缝替换：`ImeEngine.suggest()` / `preedit()` 换成 NAPI 调用（类名与接口位置保留，兜底实现删掉——引擎没装好时字母原样上屏）；
  `ImeSession` 把 Frame 翻成 InputClient 调用：`commit` → `insertText`、`replace` → 删后插。**框架没有 setPreviewText**，preedit 只画在候选条里不上输入框（harmony-ui.md 已改）。
- [x] `ImeState` 接 Frame：候选列表、拼音行 / preedit 显示（纠错分段在渲染位图里；九宫格 `preedit_pinned` 进 StripMeta）、光标位置、提示 `notice`、
  算式 `expression`、单字 `single_chars`。
- [x] 生命周期：`onCreate` 解数据建句柄、`inputStart` 同步方案与外观、`inputStop` / 键盘收起复位并落盘（对照安卓「解数据和装配在后台线程，没装好之前字母原样上屏」——
  解包与装配仍在 onCreate 主线程，挪后台线程留待真机量了启动耗时再做）。
- [x] Engine 装配走 `qingjian-shell::assemble`（主词库 + 学习数据 + 使用统计 + 生词本 + 释义表 + 英文词表 + emoji + LM + 常用语），与安卓一致。
- [ ] 验收：真机 26 键全拼打字出真词库候选、上屏、学习落盘（`files/user/` 可见）；九宫格走 Core `nine_key` 出候选；
  退格撤销学习、崩溃不丢（panic 后缓冲区字母原样上屏）各验一次。

## M2 — 候选条与主题渲染

- [x] 候选条换 Rust 位图：`renderStrip` / `copyStrip` / `StripMeta`（宽高、命中区、拼音行位置、`preedit_edges`）→ ArkTS 建 PixelMap 贴图、
  按命中区转发点击（候选上屏、译文上屏、拼音行挪光标）。位图画不出来退回 ArkTS 按 Frame JSON 自画。**长按气泡（译词滑选 / 删除）还没做**——
  出口（`selectTranslation` / `forget`）已备好，缺 ArkTS 气泡交互；拼音行钉住（安卓拆两段画）也没做，整张位图一起滚。
- [x] 字体清单：`bamboo-slip` 新建 `fonts/ohos.rs`（仿 `fonts/android.rs`；ohos target 是 `target_env="ohos"`），HarmonyOS Sans 候选列 + emoji 字体候选；
  **文件名与 COLRv1 / sbix 是否可用要真机实测后收窄**。emoji 渲染器画不出时壳按 StripMeta 的 `emoji` 下标补绘（同安卓 #902）。
- [x] 主题与配色：`keyboardPalette` 出口 → `Palette` 写 AppStorage 的 PAL_* 键（`board` / `key` / `function_key` / `pressed` / `brand` / `on_brand` / `shadow` /
  `text` / `gloss` / `faint` / `fresh` / `cloud`），16 个组件的写死色板全部换掉（`ime_danger` 保留资源）；深浅色跟随系统（`resourceManager` 配置 +
  `onConfigurationUpdate`），主题 / 字号档先固定缺省（A5 外观页做了再接设置）。`themes` / `themePreview` 出口没接（A5 没做），候选字号 / 键面字号 / 震动档位随 A4 / A5 做。
- [x] 渲染器线程约束照安卓：thread_local、壳只在主线程调（ImeSession 动作都在主线程）；按（主题, 深浅）缓存配色，位图每帧重画（拷贝次数优化留 M7 性能验收）。
- [ ] 验收：候选条位图与安卓同主题截图对照无明显差异；切主题 / 深浅色即时生效；展开候选（K4）走 Core 布局不自己算（K4 还是 ArkTS 列表，走 Core `renderCandidates` 待做）。

## M3 — 输入方案与输入设置

2026-11-27 实现（见下方备注）；**真机验收未做**。

- [x] 输入方案五套对齐安卓：拼音 26 键 / 九宫格（含拼音列定音节、长按 `abc2ABC`、查询不走模糊音）/ 双拼（九套方案、`shuangpinKeycaps` 键印、`shuangpin_raw_preedit`、微软 `;` 在 Shift 位）/
  五笔 86（`wubi86.qj` 随包、混输）/ 注音大千；英文 26 键与日语罗马音（测试版）。键盘选择面板（K14）接 `Session::scheme`。
  ——方案切换经 `ImeSession.selectScheme` → `applyScheme`（`set_shuangpin` / `set_wubi` / `set_zhuyin` / `set_japanese` 各开各的，互斥先全关）；
  双拼键印经 `qj_shuangpin_keycaps` → `ShuangpinKeys.refresh()` → KeyCap 的双拼渲染（键上方翘舌声母、键下方韵母）。
  **微软 `;` 在 Shift 位等键位细节没做**（26 键还是标准键印，只加了声韵母标注）。
- [x] Core 输入能力逐项接：整句 / 简拼整句、拼写纠错、模糊音九条、快捷候选（`rq` / `sj` / `xq` / `v` 表达式 / `u` unicode，帧 `expression` 驱动 123 / 符号页不顶首选）、
  邮箱补全 `email_completions`、算式补全 `calculation_completions`（`replace` 删后上屏）、分次选词 `hold_selections`、英文模式与 `english_in_chinese`、繁体字形、双拼 / 九宫格 preedit 细节。
  ——这些能力内核侧本来就通（M1 起帧驱动），M3 补了出口与设置通路；`qj_complete` / `qj_expression_char` 出口已备，ArkTS 侧 123 / 符号页的补全挂接**未逐项验收**。
- [x] `InputOptions` 全量经 `Session::set_options`（字段名同 PC 配置，对照安卓 `options.rs`）：模糊音、纠错、全角标点、英文候选、学习、私密输入、繁体、附加词库、学习语言（换语言先 `flush_learning`）。
  ——`ImePrefs.optionsObject()` 拼 JSON、`ImeSession.applyOptions()` 交引擎；A3 输入页逐项改。私密输入 `qj_set_private` 出口备好，**输入框类型识别（EditorAttribute）还没接**。
- [x] 学习闭环：用户词 / 词频 / 个人 n-gram 落盘、删候选 `forget`、`note_displayed` 生词「看到」轮次、候选 `fresh` 橙标。
  ——`forget` / `note_displayed`（renderStrip 视口记账）M1/M2 已接；学习数据落共享沙箱（dataGroupIds 批下来时）或扩展沙箱。
- [ ] 手势对齐安卓键面规则：上滑角标 / 长按气泡 / Shift 三态 / 删除键上划清空 / 空格挪光标 / 滑行输入（Core `ShapeDecoder`，壳只判定记点画线；
  判定阈值以共享 crate 的常量为准，见下「共享前置」）。长按气泡与 Shift 三态已做；键上直接滑动挪光标 2026-11-28 已做（与安卓的空格挪光标不同，见 [design/harmony-ui.md](../design/harmony-ui.md)）；
  上滑角标 / 删除键上划清空 / 滑行输入**没做**，`qj_swipe` / `qj_decode_swipe` / `qj_pin` 出口已备好，缺 ArkTS 手势判定（挪到「共享前置」一起做）。
- 验收：九宫格 / 双拼 / 五笔 / 注音各打一段对照安卓行为；快捷候选与算式、邮箱补全、滑行真机各验一条。**未做**。

## M4 — 面板、剪贴板与常用语

2026-11-27 实现；**真机验收未做**。

- [x] 符号 / 表情目录换 `panelCatalog` 出口（Core 目录 + `common_items` 常用排序），删掉 `rawfile/panel/catalog.tsv` 手工副本；
  表情数据随包（真机 0.3.4 预览版面板为空的遗留）、删 `data/EmojiData.ets` 演示数据。
  ——`data/SymbolData.ets` 改为 Core 目录单一来源（符号 + 表情 + 颜文字），「常用」按 `panelCommon`（使用记录）排前；长按表情出五档肤色（`skinTones`）。
- [x] 剪贴板历史：`qingjian-learning::ClipboardHistory` 落盘（`clipboard.jsonl`），壳监听 `pasteboard`（`READ_PASTEBOARD` 拿不到就静默退化）+ 每次弹键盘读一次、
  时间戳去重；面板接 K9 / K10：条目卡、点开操作行、左滑删除、代码高亮（`code::highlight`）、拆词（`text_pieces`）。
  ——`ClipboardStore`（`qj_clipboard` 出口：list/add/remove/edit/clear）落盘；`pasteboard` 监听保持 M2 的「打开面板时读一次」+ syncEngine 读一次。
  **代码高亮（`codeView`）出口已接 ArkTS 封装，面板卡片还没画高亮**；左滑删除仍是长按菜单代替（K10 原型如此）。
- [x] 常用语 `PhraseBook`：分组、输入码挂 Core 自定义短语（≤ 32 字母）、K11 / K12 编辑框（浮动编辑条接管打字、`set_metered(false)`）。
  ——`PhraseStore`（`qj_phrases` 出口：list/add/update/remove/top）落盘，改动后 `reload_phrases` 重挂带输入码的短语（打输入码直出）；
  `set_metered` 出口备好，PhraseEditor 还没接（编辑时关统计）。
- [x] 定制工具栏 / 键盘高度 / 左手布局 / 功能面板就地开关：读写设置的通路（M5 的 store 之前先落 ArkTS preferences，M5 统一迁 Rust 侧配置）。
  ——落 `ImePrefs`（preferences），M5 起就是最终通路（Rust 侧 `set_options` 只管影响候选的项）。
- 验收：剪贴板复制 → 面板见 → 粘贴上屏；常用语打输入码直出；工具栏定制重启后保留。**未做**。

## M5 — 设置应用与数据

2026-11-27 实现；**真机验收未做**。设置住在两处：主应用（`pages/Index.ets` 三 tab + 二级页）与键盘面板（功能面板 / 输入方式的「设置」进 `SettingsPanel`，
同一套 `ets/settings/` 组件）；**只有导入文件、选通讯录这类受安全模式管控的任务只走主应用**，其余设置就地可用，两边改的都是 `ImePrefs`（preferences，
dataGroupIds 批下来后走共享沙箱、没批各自一份不报错）。

- [x] `store/*` 出口对齐安卓：`catalog` / `clipboard` / `phrases` / `code` / `dictionaries` / `learning` / `shuangpin` / `stats` / `vocabulary`。
- [x] 设置二级页按 harmony-ui.md 落地：A3 输入（方案 chip、模糊音、三个开关）、A4 键盘、A5 外观（主题网格，活预览用了简化的小键帽排）、A6 词库（领域词库开关、导入、通讯录开关）、
  A8 输入统计（`statsDetail` 与 PC / 安卓同源 `qingjian_learning::figures`）、A9 数据、A10 关于。
- [x] 词库导入：文件选择器选 TSV / Rime → `qingjian_dictionary::import` 转 `.qj` 进 `files/user/dicts/`；设置应用与输入法扩展不同沙箱，经 `dataGroupIds` 共享目录 + manifest 同步（harmony-ui.md 已定）。
  ——主应用 `DictSettings` 拷进共享沙箱 `incoming/`，扩展 `ImeDataSync.sync()`（onCreate）逐个调 `dictionaries` 出口导入并回写 manifest。
  **data-group-id 还没在 AGC 申请**（module.json5 已配 `qingjian_shared` 占位），没批下来时导入会提示不可用。
- [x] 通讯录（#876）：对应安卓 `ContactsSync`，鸿蒙侧 API（`contact` kit）与权限待调研，读不到时按安卓「读到零个不算读过」处理。
  ——用 `contacts.selectContacts`（用户手动选人，无需敏感权限），选完写共享沙箱 contacts.json，扩展 inputStart 读进引擎；批量读取鸿蒙不开放，这样绕开了。
- [x] 数据页：导出 zip（`store::learning::export_files` 清单）、清空学习数据（先落盘卸引擎再删再重装，`generation` 作废）、打包日志。
  ——导出当前是**拷贝文件到用户选的目录**（ArkTS 侧没有 zip 压缩 API，暂时不做压缩包）；清空走 `rebuildAfterClear()`（reset → clearLearning → 重装）。
- [x] 生词本页 A7 接真数据：`Native.vocabulary` 同款 `{language, filter, level, change}`、搜索、标认识 / 删除。
- 验收：导入一本 TSV 词库重启后候选生效；导出 zip 内容与安卓一致；清空学习数据后输入法还能继续打字。**未做**（且 zip 待做）。

## M6 — 云端与语音

2026-11-27 实现；**真机验收未做**。

- [x] 云联想与整句补全：`CloudPredictor`（rustls）、`PredictConfig`、云端词槽、防抖与限速、`setSurrounding` 上下文、云朵标色（`Palette.cloud`）；
  「只在 Wi-Fi 下使用」按鸿蒙 `connection` 的网络类型判断。
  ——设置页（NetworkSettings 的 CloudPage）填 base_url / model / 密钥，`ImeSession.applyCloudVoice()` 组 `CloudSettings` JSON 接引擎；
  `pollPrediction` 出口备好（ImeSession.pollPrediction），**候选条按键循环里还没挂轮询**（需要在每次 applyFrame 后调一次，真机验收时接）。
- [x] 密钥存储：鸿蒙等价物是 Asset Store Kit（安卓 Keystore 的对应），AES 加密落盘、明文只在调 NAPI 时临时进 JSON、不进日志；spike 后记进 notes/harmony.md。
  ——`SecretStore`（asset add/get/remove，`@kit.AssetStoreKit`）；api_key 只进 Asset Store，明面配置进 preferences。
- [x] 释义兜底 `CloudGlossFiller`：单独开关（手机上不随云联想开，同安卓）、`set_gloss_fill`、个人释义表落盘。
- [x] 快捷翻译条与翻译选中文字：条内流程对齐安卓（`request_translation` / 轮询 / 失败红字重试）；
  「翻译选中文字」在鸿蒙的系统文字选择菜单里有没有等价入口（`processText` 之类）**待调研**，没有就先不做、记进 harmony-ui.md 待办。
  ——TranslateBar（独立轻量句柄 `createTranslation`，译文轮询，失败红字重试，开着时 `set_metered(true)` 关统计）。
- [x] 语音输入：`qingjian-voice` 的 `VolcengineTranscriber`（引擎侧不用改），壳侧录音（`ohos.permission.MICROPHONE` + AudioCapturer 16 kHz）经 `voiceFeed` / `pollVoice`；
  入口（长按空格 / 工具栏话筒）、VoicePanel、未配置提示条（K19）接通。本地 ASR（sherpa-onnx）按 [design/harmony-local-asr.md](../design/harmony-local-asr.md) 单独立项，排在云端版通之后。
  ——`Recorder`（AudioCapturer 16 kHz S16LE 块转发）+ VoicePanel（波形占位一句话、撤回 / 录音钮 / 发送，partial 进框、final 直上屏）；
  工具栏与底部话筒都走 `openVoice()`（没配走 K19 提示条）。**长按空格触发没做**（工具栏与底部话筒有了）。
- 验收：配好密钥后云联想 / 释义兜底 / 快捷翻译真机可用；断网与未配置时全部静默降级不报错；语音说完上屏替换组句。**未做**。

### M6 收尾 — 语音输入补缺（2026-12-17 定向）

语音链路（Recorder → VoicePanel → voiceFeed/pollVoice → 火山流式）与工具栏 / 底部话筒入口已实现，剩入口补齐与真机验收：

- [x] 长按空格进语音（2026-12-17）：空格键长按 350ms（同长按气泡的 `LONG_PRESS_MS`）触发 `ImeSession.openVoice()`，
  到点只震不响（`KeyFeedback.hold`）、抬手不再上屏空格；滑走（挪光标）起判即取消。设计文档的「按住说话拖拽」完整交互未做——
  鸿蒙语音面板是点按进面板、点话筒开录的简化模型，长按空格与其余入口一致；真机手感（时长、组句中触发）待验。
- [ ] pollPrediction 轮询挂进按键循环：每次 `applyFrame` 后调一次 `ImeSession.pollPrediction`（出口已备）——云联想真机验收的前置。
- [ ] 真机验收（语音）：
  - 配好密钥：按住说完 partial 实时进面板、final 替换组句上屏，宿主应用光标位置正确；「撤回」停录不留脏数据、下轮录音干净重开；
  - 「发送」在录音未停时也能把已识别内容上屏；
  - 降级：未配密钥 / 断网 / 麦克风权限拒绝三态都只出 K19 提示条，不弹错误；
  - 连续两轮录音之间 AudioCapturer 释放干净（第二轮音量正常）。
- [ ] 真机截图：语音面板与翻译条补 prototype 图，替换 harmony-ui.md 待办里的 k19 / k20 缺图。

## M7 — 桌面模式与收尾

2026-12-17 定向。物理键盘按键链路对齐参考工程 inputMethod-ohos（`entry/src/main/ets/InputMethodExtensionAbility/model/KeyboardController.ets`）：
`KeyboardDelegate.on('keyEvent')` 收物理键 → 按映射消费或冒泡 → 走 `ImeSession` 现有动作组句出候选 → `insertText` 上屏；标点全角与修饰键映射参考其
`KeyToString.ets`。桌面候选窗与键位约定按 harmony-ui.md「桌面模式」（D1–D3 规格）；notepad-plus-plus（harmony_pc）当宿主实测应用。分三步，每步真机可验。

### M7.1 — 物理键盘按键链路

- [x] `PanelController.registerListeners()` 补 `delegate.on('keyEvent', ...)`（2026-12-17 代码完成，**待真机验**）：映射在
  `model/PhysicalKeys.ets`（纯逻辑 + 执行），回调存引用、unregisterListeners 里 off，同 inputStop 的做法。键 → 动作 / 冒泡对照表：
  - 消费：字母 A–Z（2017–2042，Shift / CapsLock 定大小写，explicit 上屏）→ 组句；数字 1–9 组字中选词（数字 1 → 下标 0）、0 与无组字上数字；
    标点（逗 2043 / 句点 2044 / GRAVE 2056–PLUS 2066，unicodeChar 带 Shift）→ `inputPunct` 全 / 半角；空格 2050 / 回车 2054 / 退格 2055；
    Esc 2070 有组字时收回组句（`reinput` → 引擎 escape）、无组字放行；Shift 2047/2048 按下到抬起之间没敲别的键 = 单击切中英（参考工程
    zh状态辅助 的做法）。UP 与消费的 DOWN 成对消费。
  - 冒泡：Ctrl/Alt/Win/Fn 组合（系统与应用快捷键）、方向键 2012–2016、翻页 2068/2069、Tab、小键盘 2103–2112、Delete 2071、功能键——
    高亮移动与翻页等 M7.2 候选窗浮层就绪后再接。
  - 没有输入会话（hasClient false）时全放行。
- [x] M7.2 前组句显示沿用软键盘 Panel 的候选条：物理键动作全走 `ImeSession` 现有链路，候选条位图照常刷，UI 零改动（2026-12-17，实现在设计里就是这条路）。
- [x] 实体键盘检测（2026-12-17 代码完成，**待真机验**）：`model/PhysicalDevice.ets`——`getDeviceIds` 逐个 `getKeyboardTypeSync`，
  认 `ALPHABETIC_KEYBOARD`；`inputDevice.on('change')` 只当「重新检测」的触发条件，连接与否以枚举结果为准；onCreate 先查一遍再挂监听
  （开机前已连接也能查到），结果写 `ImeState.PHYS_KB`，变化经 changeHook 通知 PanelController。
- [x] 软键盘隐藏策略（2026-12-17 代码完成，**待真机验**）：接上实体键盘 → `panel.hide()`（走 hide 回调，组字作废落盘）；
  拔掉 → 有输入会话才 `panel.show()` 回软键盘形态；`keyboardShow` 里桌面形态直接跳过不弹。面板窗口保留不销毁（M7.2 浮层或复用它，真机再定）。
- 验收：蓝牙 / USB 键盘在备忘录里拼音出候选、数字选词上屏、方向键移高亮、Esc 收组句、Shift 切中英；拔掉键盘回软键盘形态。

### M7.2 — 桌面候选窗浮层

2026-12-17 调研定稿（实现时按此执行）：

- **浮层机制**：SDK 注释明确「单个输入法只能建一个 SOFT_KEYBOARD 面板、面板不支持子窗」——桌面候选窗**复用同一个面板**：
  桌面形态 `changeFlag(FLAG_CANDIDATE)` + `resize(候选窗尺寸)` + `moveTo(光标处)`（moveTo 只在非 FLG_FIXED 下生效）；
  PanelFlag 实查（26.0.0 SDK）：FLG_FIXED=0、FLG_FLOATING=1、**FLAG_CANDIDATE=2（since 15）**——候选窗样式、
  显隐完全由输入法控制（不随系统自动显隐），参考工程建面板传的 2 就是它，比 FLG_FLOATING 更贴合，已采用。
  位置取 `KeyboardDelegate.on('cursorContextChange', (x, y, height))`（x = 光标顶部 x，y = 光标底部 y，px），光标下方放不下翻上方。
  回软键盘形态 changeFlag 回 FIXED 并 resize 回键盘高度。UI 不换页：`pages/Index.ets` 按 `ImeState.PHYS_KB` 分流，桌面分支只渲染
  候选窗组件（面板底透明）。浮层自己收起（组字与候选都空）时 hide 回调跳过一次 resetHook——组句上文不断，只有真收键盘
  （inputStop / 拔键盘）才作废组字落盘。
- **渲染**：qingjian-render 的 `Renderer::render(frame, Layout::Vertical | Horizontal, theme, scale)` 直接可用（RenderFrame 与
  候选条同一套：rows / highlighted / footer 页码 / previous_page / next_page / sentence；样例见 `src/sample.rs::nihao`，
  快照在 `tests/snapshots/macos`）。**在 StripPainter 上扩展**（不建第二个 Renderer、不重复加载字体，两种形态共用 `last` 位图）：
  `paint_desktop(vertical, highlighted, page, scale, dark)` 用同一份 `content.rows` 按页切片（`strip::desktop::desktop_frame`，
  page_size 9，页内重编号 1–9、footer 出页码、翻页旗标给边界、高亮折算成页内下标）；输出 `DesktopMeta`（width / height /
  background / hits 复用 `StripHit`，**candidate 已折算成整份列表的绝对下标**，壳直接 select）与 `copy_pixels` 共用。
  命中区点击 → `selectCandidate(hit.candidate)`；HitTarget::Page（翻页箭头）与 MenuItem/Panel 过滤掉，翻页全走键盘。
  像素拷贝同 `qj_copy_strip`（`qj_copy_candidates` 走同一个 `copy_pixels`）。整窗可见的候选与译文照常记生词本
  （note_displayed）。
- **出口**：`apps/ohos/core/src/out.rs` 加 `qj_render_candidates(handle, vertical, highlighted, page, scale, dark) -> *mut c_char`
  与 `qj_copy_candidates(handle, buf, len)`，照 `qj_render_strip` / `qj_copy_strip` 模板（out.rs L254–299）；napi_init.cpp 照
  RenderStrip/CopyStrip 胶水加 RenderCandidates/CopyCandidates 两行注册；Native.ets 加封装与 `NativeDesktopMeta` 类型。
- **按键扩展**（PhysicalKeys M7.2 部分，规则对齐 candidate-ui.md 桌面表）：↑/↓ 移高亮、到页边自动翻页、第一项再按 ↑ 不动；
  ←/→ 组字中是拼音光标（`ImeSession.moveCaret`，preedit_edges 已有）、无组字放行；PageUp/PageDown 翻页；数字键选**当前页**的
  第 n 个（页偏移 + n-1，ImeState.DESKTOP_PAGE）；空格在用户移过高亮后上屏高亮候选（`selectCandidate`），没移过走引擎 space()；
  Esc 已接。竖排缺省，横排出口留参（配置后开）。
- **状态**：ImeState 加 `DESKTOP_HIGHLIGHT`（-1 = 没移过）/ `DESKTOP_PAGE`；`applyFrame` 后桌面形态刷桌面位图（复用
  StripSnapshot 的一次重建模式，别位图与命中区分两次写）。
- [x] 内核出口 `renderCandidates` / `copyCandidates`（2026-12-17 代码完成，**待真机验**）：`qj_render_candidates /
  qj_copy_candidates` 落在 `apps/ohos/core/src/out.rs`（照 render_strip 模板，候选与译文全记生词本）；napi_init.cpp
  RenderCandidates/CopyCandidates、libentry 的 Index.d.ts 与 Native.ets 封装（`NativeDesktopMeta`）都齐了；布局走
  qingjian-render 桌面规格（`Layout::Vertical`，横排留参）。渲染切片在 `qingjian-shell/src/strip/desktop.rs`
  （`desktop_frame` + `total_pages`，纯函数有单测：页内重编号、页码旗标、高亮折算、页超界钳最后一页）。
- [x] 浮层窗（2026-12-17 代码完成，**待真机验**）：复用 SOFT_KEYBOARD 面板切 `FLAG_CANDIDATE`（PanelController 的
  enterDesktop / exitDesktop / syncDesktopSize / moveDesktop / hideDesktop）；光标位置接 `cursorContextChange`，
  下方放不下翻上方、右边收进屏幕；位图尺寸没变不重复 resize。浮层自己收起时 hide 回调跳过一次 resetHook
  （组句上文不断）；inputStop / 拔键盘是真收起，组字作废落盘。不抢焦点、不改变输入框高度待真机验；
  投影用预画九宫格阴影，不做三遍模糊（harmony-ui.md 性能约束）。
- [x] 竖排 / 深色三态（D1–D3）桌面缺省路（2026-12-17 代码完成，**待真机验**）：DesktopRenderer 出快照（位图 + 命中区 +
  底色一次写 `ImeState.DESKTOP`，同 StripSnapshot 模式），DesktopCandidates 点候选 / 点译文选词（绝对下标）；
  方向键移高亮（页边自动翻页、第一项再按 ↑ 不动、↓ 从没移过落当前页第一项）、PageUp/PageDown 翻页（高亮跟页走）、
  数字选当前页（这一格没候选就照常上数字）、空格移过高亮后上屏高亮候选、←/→ 组字中挪拼音光标（无组字放行）、
  Esc 已接（M7.1）。云联想行有结果才出（rows 自带）。横排出口留参（`vertical` 参数），配置后开。
- [x] 常驻状态栏（2026-12-18 代码完成，**待真机验**）：没按原先设想挂同一浮层——SDK 允许一个 SOFT_KEYBOARD +
      一个 STATUS_BAR 面板并存（参考工程 inputMethod-ohos 就是两个），于是用**独立 STATUS_BAR 面板**做常驻状态栏，
      桌面形态常驻屏幕、不随候选窗显隐。`PanelController.initStatusBar()` 建面板（flag=FLAG_CANDIDATE，自管显隐），
      `model/../pages/StatusBar.ets` 画中/英、方案短名、标点全半角、设置入口，整条 PanGesture 拖动、
      位置经 `ImePrefs.statusBarPos()` 落盘（夹紧在屏内，重启/重进恢复）；开关 `ImeState.STATUS_BAR`（A4 键盘页，
      缺省开）经 `ImeSession.setStatusBar` 立即显隐；显隐只在「桌面形态 + 有会话 + 开关开」三者都满足时为真，
      接点在 enterDesktop / exitDesktop / inputStop / 面板建成回调。main_pages.json 注册了新页。
- [x] 键盘相关 UI 全隐（2026-12-17 代码完成）：Index.ets 按 `ImeState.PHYS_KB` 分流，桌面分支只有
  DesktopCandidates，底透明，工具栏 / 各面板 / 底栏（含开源鸿蒙自画底栏）都不出现。
- 验收：候选窗与 macOS 快照同 Frame 同主题对照无差异；键盘与点击双通道都能选词。emoji 候选的彩色字形
  由壳按词文字矩形补画（见下方「桌面候选窗 emoji 补绘」）。

#### M7.2 三问题修复（2026-12-18 定向，代码完成，均待真机验）

- [x] **候选窗浮层显隐时机**：原 `enterDesktop()` 无条件 `panel.show()`，会话一建立、还没输入拼音就冒空浮层；
      `applyFrame()` 又在组字/候选空时 hide 掉、重新有组字时没有 show，导致消失后再输入出不来。改为显隐由内容统一驱动：
      `PanelController` 用 `desktopWanted` 做真源（show/hide 异步，不拿回调才翻的 panelShow 当判据），
      `ensureDesktopVisible()` 每帧去重调用、`applyDesktopVisibility()` 底层无条件对齐；`enterDesktop` 无条件按当前内容
      对齐一次（changeFlag 后可能残留软键盘显示态）；`ImeSession.applyFrame` 桌面分支改调 ensure，
      并加 `desktopRevealMuted` 压住 syncEngine 那批同步帧，避免会话起始被联想候选点亮。inputStop / exitDesktop 清 wanted。
- [x] **减号/等于号翻页**：`PhysicalKeys.ets` 原把 2056–2066 整段当标点消费，2057(MINUS)/2058(EQUALS) 落其中被当字符上屏；
      参考工程正是 2057 上一页、2058 下一页。在标点判断前拦截：桌面且 `hasDesktopList()` 时映射到 PAGE_UP/PAGE_DOWN
      （复用 flipPage），DOWN 记 heldKeys 让 UP 成对消费；非桌面/无候选列表仍按标点照常输出 `-` `=`。
- [x] **常驻状态栏**：见上一条（独立 STATUS_BAR 面板）。
- 验收（真机）：接键盘进输入框——未输入时浮层与状态栏状态正确（浮层不冒空窗、状态栏常驻）；敲拼音浮层出现、
      上屏/清空收起、再敲重现且组句上下文不丢；`-`/`=` 在多页候选间翻页、页码高亮同步、非组句时照常出标点；
      状态栏可拖、重启位置保持、开关即时生效、中英/标点/键盘按钮可用。

#### M7.2 真机反馈五问题修复（2026-12-18 晚，代码完成，均待真机验）

- [x] **状态栏拖动不跟手**：`moveStatusBar` 每帧写盘（flush + 广播设置变更）拖慢跟手。拆成 `dragStatusBar`（只 moveTo，
      不写盘）/ `commitStatusBarPos`（抬手落盘一次）；页面改用 `onTouch` 的 `displayX - touche.x` 绝对定位
      （对齐参考工程 statusBar.ets），不再用 PanGesture 累计位移。
- [x] **Shift+符号输不出**：部分键盘 Shift+符号时 `unicodeChar` 为 0，原代码输出 `'\0'`。加键码兜底表
      `PUNCT_BY_CODE`（2056–2066 + 逗号句号，各键含无 Shift / 有 Shift 两个字符），unicodeChar 为 0 时按码 + shiftKey 取字符，
      再交 `inputPunct`（中文态引擎转全角、英文态出英文符号）。
- [x] **CapsLock 输不出大写**：原字母键用 `code-A+97` 硬算小写 + `shiftKey||capsLock` 判大写，再传 `inputChar(text, true)`
      ——explicit 路径把大小写压回小写/当拼音。改为直接取 `unicodeChar` 判大小写（系统已按 Shift/CapsLock 给对），
      新增 `PhyAction.LETTER` + `ImeSession.inputPhysicalChar(ch, upper)`：大写字母直接上屏（中文态先收组句），
      小写才进引擎组拼音 / 英文词。
- [x] **状态栏标点切换无效**：原 `toggleFlagTo(ImeState.FULL_WIDTH,...)` 没落盘（FULL_WIDTH 不在 storedKey 映射）也没同步引擎。
      新增 `ImeSession.setFullWidthPunctuation(on)`（`ImePrefs.setFullWidthPunctuation` 写盘+刷键面 + `applyOptions` 同步引擎），
      状态栏与 A3 设置页共用；状态栏标点行的 `@StorageProp(FULL_WIDTH)` 即时反映。
- [x] **状态栏设置按钮改键盘按钮**：把 gearshape 换成 keyboard 图标，点击调 `PanelController.showSoftKeyboard()`——
      `exitDesktop` + `panel.show()` 切回软键盘，并用 `softKeyboardPinned` 屏蔽 keyboardShow / inputStart / 插键盘的桌面重入
      （物理键盘仍连着也会保持软键盘），拔键盘时清 pin；状态栏随离开桌面形态收起。
- 验收（真机）：状态栏按住即跟手、松手位置重启后保持；Shift+符号在中英两态分别出对应标点；CapsLock 锁定连出大写；
      状态栏标点切换即时改键面与上屏；状态栏键盘按钮切回软键盘且不被物理键盘抢回桌面。

#### M7.2 状态栏交互补缺（2026-12-18 夜，代码完成，待真机验）

- [x] **拼音按钮循环切方案**：状态栏方案短名按钮原 `openPicker()` 弹选择面板，改为点击在 `pinyin26 → shuangpin → wubi86`
      三者循环（`ImeSession.selectScheme`，持久化 + 同步引擎 + 切中英态）。
- [x] **键盘按钮进虚拟键盘失败**：根因 `showSoftKeyboard()` 只改面板 flag/尺寸，没改页面分流状态，`pages/Index.ets` 的
      `if (physKb)` 仍走 `DesktopCandidates()`（候选词条条）而非键盘。新增 `ImeState.SOFT_KB_FORCED`，Index 用
      `isDesktopView() = physKb && !softKbForced` 分流（含底栏与底色），forced 时画软键盘。
- [x] **软键盘一次性 + 关闭回状态栏**：~~状态栏在软键盘临时态保持常驻~~（已被第三轮改为「进虚拟键盘即收起」），
      键盘按钮 `showSoftKeyboard()`（forced+pin+exitDesktop+show）；**一次性**：inputStart / inputStop 都复位
      forced/pin，下次唤起输入法回到桌面形态 + 常驻状态栏；keyboardShow 在 pin 态只显示软键盘不重入桌面。

#### M7.2 真机反馈第二轮（2026-12-17，代码完成，待真机验）

- [x] **拼音每敲一个字母就上屏**：`ImeSession.inputPhysicalChar` 原来进函数就先 `select(0)` 收组句（本意只给大写字母另起一段），
      小写也被收——第二个字母起每次都把上一位的首选上屏。改为只在 `upper` 分支里收组句，小写照常接进组句。
- [x] **Shift+符号 / Shift+数字输不出**：`PhysicalKeys` 原来只有标点键的兜底表，数字键整段忽略 `shiftKey`（Shift+1 仍出 1）；
      标点键也是先信 `unicodeChar`。改为：数字键 Shift 走 `SHIFT_DIGIT_BY_CODE`（1→! … 0→)）交 `inputPunct`；
      标点键 Shift 按下时以 `PUNCT_BY_CODE` 上档为准（`unicodeChar` 为 0 或给下档都能出对）；Shift 下 `-`/`=` 不翻页。
- [x] **状态栏切软键盘后没有候选**：`ImeSession.applyFrame` 原来只看 `PHYS_KB` 就刷桌面浮层位图，`SOFT_KB_FORCED` 时
      候选条没有位图，看着像「打不出字」。新增 `desktopView() = physKb && !softKbForced` 决定刷桌面浮层还是候选条；
      `PhysicalKeys.desktop()` 同条件，软键盘临时态下方向键 / 翻页 / `-` `=` 放行给应用。
- 验收（真机）：接键盘在备忘录连续打 `nihao` 只在空格 / 选词时上屏；中英两态 Shift+数字与 Shift+标点各出对应字符；
      状态栏点键盘进软键盘后打字候选条正常、选词正常。

#### M7.2 真机反馈第三轮：状态栏显隐与虚拟键盘状态（2026-12-18，代码完成，待真机验）

- [x] **状态栏显隐规则**：只在「实体键盘连接 + 有输入会话 + 开关开 + 不在临时软键盘态」时显示。
  进虚拟键盘（`SOFT_KB_FORCED`）即收起，软键盘真收起（工具栏 ⌄ / 系统返回）清 forced 回桌面形态后重新显示，
  解绑输入框（inputStop）随会话一起消失。
- [x] **解绑输入框后状态栏有时不收**：`syncStatusBar` 原来拿 `statusPanelShow`（只有异步回调才翻）做去重，
  show 回调晚于 inputStop 时那次收起被跳过、随后状态翻回 true，状态栏就挂在无会话的屏幕上。新增
  `hideStatusBar()`：无条件 hide + 300 ms 后按 wanted 再补收一次，`inputStop` 与 `keyboardHide` 直接调它
  （对齐参考工程 `KeyboardController` 的 `onInputStop` / `keyboardHide` → `HidePage()` 同时收两个 panel；
  真机日志显示 SDK 对 candidate flag 的 `HideKeyboard` 是 `no need to hide`，系统不会替我们收）。
- [x] **状态栏点键盘要两次才进虚拟键盘**：`exitDesktop` 的 changeFlag / resize 未落定就 show 会被丢掉（改
  `revealSoftPanel` 等 resize 完成再 show，失败回退 forced/pin）；软键盘被系统返回 / ⌄ 收起时 forced 没清，
  再次进键盘还带着旧状态。面板 hide 回调里真收起时清 forced/pin 回桌面形态（状态栏随之重新显示）；
  过渡期（`softShowInFlight`）忽略捎带的过期 hide / keyboardHide。
- [x] **第一次拼音点「更多」展开列表空白**：`setMode` 原无条件 `syncNineKey`，会话复位后 `nineSynced` 未知时
  真的下发 `set_nine_key`，它把组中原样上屏、候选清空。改为只在键位形态之间（26 键 ⇄ 九宫格 ⇄ 数字九宫格）
  真换时才同步，面板形态不碰引擎；`resetHook` 里组句已空，补一次对齐。
- 验收（真机）：桌面形态接键盘，点状态栏键盘一次就进虚拟键盘且状态栏随即消失；工具栏 ⌄ / 系统返回退出虚拟键盘后
  状态栏重新出现（来回各试三轮）；进虚拟键盘后第一次打字点「更多」，展开列表与候选条一致；
  关输入框 / 切应用后状态栏立即消失；拔掉实体键盘时状态栏同时收起。

#### 桌面候选窗 emoji 补绘（2026-12-17，代码完成，待真机验）

- [x] **桌面浮层的 emoji 候选只有空白**：渲染器画不出 COLRv1 彩色 emoji，词的位置上是全角空格占位，
  桌面窗原来没接壳补绘的路。qingjian-render 的 `Rendered` 新增 `words`（各候选词文字的矩形与字号点，
  由 `Builder` 在绑定 `text` 的文字节点上记，排版后取 `rect_in`）；`DesktopMeta.emoji` 从下标改成
  `EmojiCell`（绝对下标、原文、矩形、字号），`emoji_cells` 按页内下标找到词文字矩形并加内容区偏移；
  `DesktopCandidates` 按矩形叠 `Text`（字号点是 vp、矩形 ÷ density 得 vp，`hitTestBehavior(None)` 不挡点击）。
- 验收（真机）：打 `kaixin` / `xiaolian` 这类带 emoji 的拼音，候选窗里的 emoji 是彩色字形、位置盖住全角空格、
  与候选字同高；深浅两套主题、竖排换页后位置仍对；点 emoji 候选照样上屏。

#### 切换输入法时的形态竞态（2026-12-17，代码完成，真机已验）

- [x] **软键盘与常驻状态栏一起出现、键盘里画着 PC 候选列表**：`inputStart` 早于 `createPanel`，
  `enterDesktop()` 因面板未建直接 return；面板又按 `FLAG_FIXED` 建，系统在 inputStart 时按软键盘几何
  （`[0 1439 3120 641]`）把它弹出来，之后热切 flag / resize 改不动窗口。照参考工程 inputMethod-ohos：
  2in1 / 已接实体键盘时**建窗就用 `FLAG_CANDIDATE`**、按候选窗缺省尺寸立起来；建好后补一次形态
  （有会话+实体键盘 → `enterDesktop`，否则 `exitDesktop` 回软键盘并 show）；`enterDesktop` 先 hide 再切
  flag/resize，面板 `on('show')` 按内容隐藏或按位图尺寸+光标位置重贴；没实体键盘时 `inputStart` /
  `keyboardShow` 补 `exitDesktop`。
- 验收（真机）：`aa force-stop` 后点输入框，输入法启动只有常驻状态栏、没有键盘；再打字出现光标处的候选窗
  （emoji 正常补画），状态栏一直在。

### M7.3 — 收尾

- [ ] 密码框与私密输入：EditorAttribute 识别（密码、网址、邮箱、非文本不过引擎，对应安卓 `EditorKind`）——`qj_set_private` 出口已备，缺 ArkTS 接线。
- [ ] 性能验收：逐键延迟对照安卓量级（Core 逐键 0.3–3 ms 预算下，NAPI 序列化与 PixelMap 拷贝是新增开销，超了先查 JSON 体积与拷贝次数）；
  候选条滚动 / 展开不卡顿；内存与启动量出数字记 notes/harmony.md。
- [ ] 日志与诊断：hilog + 文件日志、打包日志；崩溃后 `getHistoricalExitReasons` 等价物补记。
- [ ] 发版：HAP 签名、版本号与 CHANGELOG 对齐、发版渠道定下来（AppGallery / 安装包）。
- 验收：蓝牙键盘接上出桌面候选窗、软键盘不出现；断电重启数据无损；一份性能数字记录。

## M8 — 键盘命中与宽屏布局（2026-12-17 定向，代码完成，待真机验）

用户反馈三件事：键与键之间点按无效、平板宽屏上键盘被拉得过宽、需要可拖动的悬浮键盘。

- [x] **键缝死区**：键距（`Row` 的 `space`）、行间（`margin`）与行缩进都在键面之外，旧版没有接事件。
      改法不碰键面几何：`KeyCap` 新增 `hitL / hitR / hitT / hitB`，用 `responseRegion` 把热区外扩到键缝与两端缩进；
      行容器高度改成「键面高 + 行间」（键面仍贴顶），行间落进本行格子的框内，外扩区域始终在父容器里。
      26 键、注音、26 键符号键盘统一走新组件 `KeyboardBoard`（`data/KeyLayout.layoutRows` 出每行格子），
      九宫格与数字九宫格单独处理（格子加行高、底行贴底 + `hitT`、左右列 `hitB`）。视觉尺寸、圆角、底影一概不变。
- [x] **宽屏左右分离**：面板宽 ≥ `SPLIT_MIN_W`（600vp）时，26 键 / 注音 / 符号键盘每行按 `ceil(n/2)` 拆成左右两段贴屏幕两侧，
      中间留白；半区宽取「最大键宽 56vp」的自然宽度再夹进面板，中间留白不小于 12% 面板宽，避免宽屏上键面被拉成大板。
      底行的空格左右各一个（空格只落在一半时给另一半补一个同样的键）；固定宽的功能键（删除、回车、shift、符、中）按
      字母键与手机键宽的比例等比放大（`rowWidthsScaled`，最多 1.7 倍），宽屏上不显得比字母键小一截。
      右半区固定宽键排不满时贴右对齐。九宫格没有分离形态，改为整块限宽 480vp 居中，左右功能列与底行固定键按面板宽等比放大。
      悬浮键盘窗口本身已收窄，不参与分离。
- [x] **九宫格靠边**：宽屏上限宽 480vp 后不再居中，默认靠左（`ImeState.NINE_SIDE`，存盘 `nineSide`）；留白的一侧双击切到该侧
      （`ImeSession.setNineSide` 写盘并轻震），留白 ≥ 96vp 时在空白处显示「双击切到右边 / 左边」提示；数字九宫格同样。
- [x] **悬浮键盘**：`PanelController.setFloating` 把 SOFT_KEYBOARD 面板切 `FLAG_FLOATING`、按屏宽 86%（上限 560vp）重设尺寸、
      落到存盘位置；`moveFloatTo` / `commitFloatPos` 由 `FloatBar`（面板最上方 30vp 拖动条）驱动，拖动中只 moveTo、松手落盘。
      工具栏新增「悬浮」工具（`ALL_TOOLS` + 缺省工具栏末尾，老用户升级时也补上），开着时图标亮品牌色，再点一次回固定键盘；
      拖条右侧也有「还原」。悬浮态下键盘区高度扣掉拖条（`FLOAT_BAR_VP`），与面板加高同一个数。
- 验收（真机）：26 键 / 九宫格 / 数字 / 符号 / 注音五种形态逐键点在键缝里都能触发相邻键，视觉与改前一致；
  平板竖屏 / 横屏自动左右分开、双手拇指够得着、中间留白不压候选条；九宫格在平板上居中不拉伸；
  工具栏「悬浮」切出可拖动小窗、拖动跟手、重启回到上次位置、「还原」回底部固定键盘。

## 共享前置（roadmap Phase 5 的欠账，M1 前后找空档做）

harmony-ui.md 定了「键盘第一期 ArkUI 画，但键位表、尺寸、配色规则必须来自 Rust 共享 crate」；roadmap 也写明做第二个移动平台前要把
Kotlin 里写死的规则搬进 Rust。对标安卓的做法：

- [ ] 键位表与角标：`KeyboardLayout.kt` → 共享 crate 数据表（全键盘 / 九宫格 / 注音 / 日语 / 数字 / 符号页）。
- [ ] 尺寸与排版：`KeyboardMetrics.kt`（行高、按宽度分键、九宫格列宽）→ 共享函数按宽度出布局。
- [ ] 手势常量：滑行起判（`SwipeTrail.START_KEYS` 等价物）、上滑扇形（`FLICK_DP`）、Shift 双击间隔、面板左滑删除阈值 → 常量进共享 crate，安卓改读、鸿蒙直接读。
- [ ] 键盘配色从主题推导已由 `KeyboardColors` 覆盖（M2 接）；渲染器彩色 emoji 与只重画变化区域两项维持 roadmap 原计划，M2 实测时一并看。

安卓 Kotlin 改读共享 crate 的部分要在 `feat/android` 上验证不回退，避免为鸿蒙拆了一份、安卓留着旧的一份。

## 待定决策

- **候选条第一期画法**：M1 先用 Frame JSON 由 ArkTS 画候选（快速验数据链路），M2 换 Rust 位图；还是 M1 直接上位图（少一次返工，但数据链路与渲染一起调）。
  建议前者：候选内容错了能看出是内核问题，不用怀疑渲染。
- **NAPI 出口实现**：手写 `napi_init.cpp`（可控、无额外依赖）vs `napi-ohos` 框架（省样板代码，引入社区依赖）；M0 spike 后定。
- **翻译选中文字**的系统入口在鸿蒙是否存在（M6 调研）。
- **剪贴板设备间同步**（`qingjian-clipboard-sync`）：安卓与 Windows 共用，鸿蒙带不带、扫码配对怎么做，等 M4 剪贴板落盘后再议。
- **手写输入**（harmony-handwriting.md）与**本地 ASR**（harmony-local-asr.md）：设计已定，排在 M6 之后单独立项，不挤进对标安卓的排期。
