# 03 关键类型与函数

> 本页只列对外/跨模块的关键 API 与职责；字段级细节以源码文档注释为准。

## 1. `qingjian-core`（`crates/qingjian-core`）

### 1.1 `Engine`（`src/engine/mod.rs`）

平台无关的唯一门面，持有词库、翻译/学习/预测/语音等注入的实现、输入状态机与各类异步旁路。由壳按需注入依赖（`with_translator` / `with_learner` / `with_predictor` 等）并用 `new(dictionary)` 构造。

| 分组 | 代表方法 | 说明 |
|---|---|---|
| 构造与装配 | `Engine::new(dictionary: Dictionary)` | 创建引擎；其余组件通过 `with_*` / `set_*` 注入 |
| 输入与组字 | `set_input(&str)`、`push(char)`、`backspace(bool)`、`clear()`、`take_raw()` | 维护拼音缓冲区、光标、九宫格钉选、辅码状态；`Backspace` 枚举描述退格结果 |
| 查询 | `query() -> Result<Query, ParseError>` | 返回候选列表、切分、预编辑、耗时；不阻塞、不做译文查询 |
| 注解与预测 | `annotate(&mut CandidateList)`、`poll_prediction()`、`poll_rescoring()`、`poll_glosses()` | 本地译文/释义、云联想/整句补全、神经重排、释义兜底 |
| 上屏 | `commit(&Candidate)`、`commit_with(...)`、`commit_raw()`、`commit_translation(&Candidate, usize)`、`commit_handwrite(&str)`、`commit_follow_up(&str)` | 上屏同时写入学习器/日志/统计/历史链 |
| 方案与模式 | `set_shuangpin`、`set_shuangpin_layout`、`set_zhuyin_mode`、`set_nine_key`、`set_traditional`、`set_code_scheme`、`set_english_mode`、`set_full_width_punctuation`、`set_pair_punctuation`、`set_spelling_correction`、`set_show_tones` | 方案为配置项；英文模式为布尔 |
| 选项与数据 | `set_options`（壳侧聚合适配）、`set_extra_dictionaries`、`set_aux_codes`、`set_custom_phrases`、`set_contacts`、`set_surrounding`、`set_private`、`set_learning` | 附加词库、辅码、自定义短语、通讯录、上文、私密输入 |
| 面板 | `open_symbol_panel`、`open_translate_panel`、`push_panel_text`、`commit_to_panel`、`tick_panel_translation` | 符号/表情/翻译面板状态与提交 |
| 资源与持久化 | `flush_learning()`、`break_chain()`、`reset()` / `reset_session()`、`discard_input()` | 落盘学习数据、断链、隐私清理 |
| 会话切换 | `EngineSession`、`swap_session` | 同一引擎内交换输入状态（多上下文） |

### 1.2 核心数据类型

| 类型 | 文件 | 说明 |
|---|---|---|
| `Candidate` / `CandidateKind` | `src/candidate/mod.rs`、`kind.rs` | 候选词（文本、音节、词频、来源类别、译文 annotation、辅助码等） |
| `CandidateList` / `Translation` / `Sense` / `Language` / `PartOfSpeech` | `src/candidate/` | 候选集合与译文注解数据模型（「一个候选只显示一种辅助语言」） |
| `CandidateLayout` / `Grid` / `Cell` | `src/candidate/` | 分页排布与网格（本地候选 + 云端固定槽位，各壳共用） |
| `Query` | `src/engine/query/result.rs` | 一次查询结果：`segmentations`、`candidates`、`spellings`、`timings` 等；`Query::follow` 按高亮候选给出拼音行切分 |
| `Composition` | `src/composition.rs` | 拼音缓冲、光标、`single_chars` 单字模式、`typed_text` 等 |
| 候选排序相关 | `src/ranking/`、`src/candidate/diff.rs` | `rank`、`arrange`、`differs_from_lead`（次选与首选差异字） |
| 整句相关 | `src/sentence/` | `convert_paths`、`convert`、`text_pieces`、`LanguageModel`、`SentenceScorer`、`PhraseModel`、`Context`、`UserNgram` |
| 方案与键位 | `src/shuangpin/`、`src/zhuyin/`、`src/nine_key/`、`src/root_chart/` | 双拼 `Scheme`/`Layout` 九套 + 用户方案；大千注音解码与声调代价；九宫格数字串切形；五笔字根图 |
| 选项与模式键 | `src/engine/mode_keys.rs`、`ModeKeys` | 表达式/问字前缀键（`v`/`u`/`i`）等 |
| 快捷与补全 | `src/shortcut/`、`src/calculation/`、`src/email/`、`src/punctuation.rs` | 日期时间/算式/邮箱补全/成对符号与全半角 |
| 通讯录 | `src/contacts/`、`src/engine/contacts.rs` | `Contact`、`ContactBook`（名字词库、姓氏多音、上屏后电话邮箱） |
| 代码与拆词 | `src/code`（重导出 `qingjian_code`）、`sentence::text_pieces` | 剪贴板代码识别与拆词 |
| 手写与语音 | `src/handwriting/`、`src/voice/` | `HandwritingRecognizer`、`Stroke`、`StrokeCandidate`；`Transcriber`、`TranscriptEvent` |
| 滑行 | `src/swipe/` | `SwipeDecoder`、`ShapeDecoder`、`CornerDecoder`、`SwipeLexicon` |
| 越南语/日语 | `src/vietnamese/`、`src/japanese/` | `TelexComposer`、`suggest`/`complete`；`RomajiComposer` |
| 面板 | `src/panel/` | `SymbolPanel`、`PanelSection`、`PanelHistory`、`PanelUsage` 接口、`TranslationCache` |

### 1.3 对外 trait（`engine` 模块）

`Translator`、`Learner`、`InputLogger`、`UsageMeter`、`VocabularyTracker`、`Predictor`、`GlossFiller`、`PanelHistory`、`HandwritingRecognizer`、`Transcriber`、`LanguageModel`、`SentenceScorer`、`ChoiceModel`。每个 trait 都有 `No*` 空实现（如 `NoTranslator`、`NoLearner`、`NoPredictor`），Core 与 CLI 的单元测试无需真实数据即可运行。

## 2. `qingjian-dictionary` / `qingjian-format` / `qingjian-translate` / `qingjian-learning`

| 类型/函数 | 位置 | 说明 |
|---|---|---|
| `Dictionary` | `qingjian-dictionary/src/dictionary/` | 词库：`parse`（TSV）、`open`（`.qj` mmap）、`lookup_pattern`、`lookup_exact`、`lookup_pattern_alt` / `lookup_exact_alt`（模糊音多写法）、`set_secondary` |
| `WordList` | `qingjian-dictionary/src/word_list/` | 英文词表/音标：编码二分查询、`parse` / `parse_pronunciations` |
| `CodeTable` / `AuxCodeTable` | `code_table.rs`、`aux_code_table/` | 形码码表（五笔 `lookup` 前缀区间）；辅码码表 `AuxCodeLookup::code_with_prefix`、`WordRules`、`import_aux_code_table` |
| 导入 | `qingjian-dictionary/src/import/` | 青简 TSV / Rime `.dict.yaml` / `.qj` 转 `.qj` |
| `.qj` 容器 | `qingjian-format/src/{layout,view,file,hash,qjz}/` | `Header`、`SectionEntry`、`Kind`、`Metadata`、`Table`/`Text` 视图、`Writer`、`hash`、`qjz::compress/unpack` |
| `Glossary` / `LevelTable` | `qingjian-translate/src/` | 释义表与词汇等级表；`LayeredTranslator` 组合随包只读表与 `PersonalGlossary` |
| `FrequencyLearner` | `qingjian-learning/src/frequency_learner/` | 实现 `Learner`：词频/用户词/个人 n-gram/英文词/敲错表/降权表，衰减与落盘 |
| `InputLog` / `UsageStats` / `VocabularyBook` / `PanelUsage` | `qingjian-learning/src/` | 输入日志、小时统计、生词本、面板使用记录 |
| 持久化原语 | `qingjian-core/src/storage/` | `write_atomic`（临时文件 + fsync + 改名）、`read_text_lossy` |

## 3. `qingjian-predict` / `qingjian-voice` / `qingjian-asr` / `qingjian-lm` / `qingjian-neural`

| 类型/函数 | 位置 | 说明 |
|---|---|---|
| `CloudPredictor`、`PredictConfig`、`CloudGlossFiller` | `qingjian-predict/src/` | OpenAI 兼容接口的候选/整句/问字/翻译/释义兜底；缓存、用量小时统计、连接测试 |
| `VolcengineTranscriber`、`tls` | `qingjian-voice/src/` | 火山引擎豆包流式识别，WebSocket + rustls，后台线程 `Transcriber` 实现 |
| 本地 ASR（`Transcriber`） | `qingjian-asr/src/` | ONNX Runtime 动态加载的本地流式识别（fbank 特征、模型推理、token 解码） |
| `BigramModel`、`TrigramModel`、`MixedModel` | `qingjian-lm/src/` | 整句 `LanguageModel` 实现与插值 |
| `CharScorer`、`P2c`、`ChoiceModel`、`ochw` | `qingjian-neural/src/{hanzhang,zhiyi,ochw}/` | 字级 Transformer 重排/生成、知意选词（candle 或 ONNX）、手写识别（`ochw` feature） |

## 4. `qingjian-shell`（移动端共享壳，`crates/qingjian-shell`）

| 类型/函数 | 位置 | 说明 |
|---|---|---|
| `assemble(data_dir: &Path, user_dir: &Path) -> Result<Engine, ShellError>` | `src/assembly.rs` | 按数据目录装配词库、语言模型、学习器、翻译、整句模型等 |
| `assemble_translation(...)` | `src/assembly.rs` | 轻量翻译引擎装配（不挂学习/整句） |
| `Session` | `src/session/` | 持有 `Engine` 与上一帧候选；子模块按职责拆：`keys.rs`（`push/backspace/select/space/commit_raw/complete/pin/select_translation/forget/toggle_single_chars/clear`）、`scheme.rs`（`set_nine_key/set_zhuyin/set_shuangpin/set_wubi/set_traditional/set_japanese/set_english_mode`）、`options.rs`（`set_options/set_private/pair_punctuation/pair_backspace/punctuate`）、`prediction.rs`（`set_surrounding/poll_prediction`）、`cloud.rs`（翻译/释义兜底/计量）、`handwrite.rs`、`voice.rs`、`swipe.rs`、`contacts.rs`、`clipboard.rs`、`dictionaries.rs`、`display.rs`、`follow_up.rs` |
| `Frame` / `FrameCandidate` / `FrameSense` / `VoiceEvent` | `src/frame/` | 回给平台壳的一帧 JSON：`commit`、`replace`、`preedit`、`preedit_cursor`、`preedit_pinned`、`notice`、`pinyin_choices`、`candidates`、`expression`、`handwriting_status`、`single_chars` 等；`Frame::to_json()` |
| `InputOptions` | `src/options.rs` | 移动端设置选项集合（与 PC 配置字段对齐）；`fuzzy_rules()`、`learning_language()`、`traditional_variant()`、`mode_keys()` |
| `StripPainter`、`StripMeta`、`StripHit`、`DesktopMeta`、`EmojiCell` | `src/strip/` | 候选条/桌面候选窗位图：`show(frame)`、`paint(...)`、`paint_desktop(...)`、`copy_pixels(...)`、命中区域换算 |
| `store::*` | `src/store/` | 无句柄读写：`catalog`、`clipboard`、`phrases`、`code_view`、`dictionaries`、`learning`（`clear_learning`、`export_files`）、`setting_choices`、`shuangpin_choices/keycaps`、`stats`、`stats_detail`、`vocabulary` |
| `appearance::*` | `src/appearance/` | `themes()`、`theme(id, dark)`、`palette(id, dark)`（`KeyboardPalette`）、`preview(...)`、`text_sizes(...)` |
| `CloudSettings`、`test_connection`、`VoiceSettings`、`test_voice` | `src/cloud/`、`src/voice/` | 云联想/语音配置与测试连接 |
| `Handle` | `src/handle.rs` | 句柄包装（会话/画笔等），供 JNI/NAPI 出口持有 |

> Android `apps/android/core` 保留一份等价的独立实现（模块名一致，无 `qingjian-shell` 依赖）；鸿蒙 `apps/ohos/core` 直接依赖 `qingjian-shell`。

## 5. `qingjian-platform`（桌面共用）

| 类型/函数 | 位置 | 说明 |
|---|---|---|
| `Config` | `src/config/mod.rs` | `config.toml` 根：`general`、`shortcut`、`fuzzy`、`dictionaries`、`aux_code`、`apps`、`predict`、`status_bar`、`model`、`clipboard`、`update`、`code`、`custom_phrases`、`auto_phrase`（分节详见 07） |
| `UserDirs` | `src/dirs.rs` | 用户目录布局（配置、学习数据、`custom/dicts`、`downloads/dicts` 等） |
| `protocol::*` | `src/protocol/` | Windows 线协议：`KeyEvent`、`KeyOutcome`、`Frame`、`CaretEdit`、`IndicatorState`、`codec`、`Server`/`Client`；`protocol::linux`：`Request`、`Event`、`Display`、`Capabilities`、`Identity`、`SurroundingText`、`socket` |
| `candidate_menu` | `src/candidate_menu.rs` | 独立输入法候选右键菜单共用能力（提权/降权/取消降权/模型译词），`IndependentInputContext` |
| `extra_dictionaries` / `resources` / `pronunciations` | `src/` | 附加词库发现、资源路径、英文音标读取 |
| `UpdateConfig`、`UpdateChannel` | `src/config/update.rs` | 更新渠道配置 |

## 6. 渲染（`qingjian-render` + `bamboo-slip`）

| 类型/函数 | 位置 | 说明 |
|---|---|---|
| 场景构建入口（`render_*` 等） | `qingjian-render/src/lib.rs` 及各子模块 | 输入候选帧 + 主题，输出场景树；含 `frame/`、`keyboard/`、`panel/`、`strip/`、`status_bar/`、`icon/` |
| 主题模型 | `qingjian-render/src/theme/` | 内置主题、深浅色、从主题推导 `KeyboardPalette` |
| 场景树与渲染 API | `bamboo-slip/src/{scene,layout,text,canvas,animation,widget,app}/` | 节点/样式、taffy 布局、cosmic-text 排版、tiny-skia 画布、关键帧/过渡、控件库、事件循环与窗口宿主（`host` feature） |
| 字体加载 | `bamboo-slip/src/fonts/{directwrite,linux,android,...}.rs` | 按平台加载系统字体文件，不依赖 fontconfig |
| 文案国际化 | `bamboo-slip-i18n/src/` | `tr("section.key")`、`Locale`、`Catalog` |

## 7. 鸿蒙端关键类型（`apps/ohos/core` 与 ArkTS 模型）

### 7.1 Rust C ABI 出口（`apps/ohos/core/src/`）

| 文件 | 代表导出 |
|---|---|
| `out.rs` | 会话生命周期 `qj_create/qj_destroy/qj_reset/qj_version`；按键 `qj_push/qj_backspace/qj_select/qj_select_translation/qj_forget/qj_space/qj_commit_raw/qj_clear/qj_cleared/qj_move_caret/qj_pin/qj_complete/qj_toggle_single_chars`；方案 `qj_set_nine_key/qj_set_traditional/qj_set_appearance/qj_set_shuangpin/qj_set_zhuyin/qj_set_wubi/qj_set_japanese/qj_set_english_mode/qj_set_options/qj_set_private`；成对符号 `qj_punctuate/qj_pair_punctuation/qj_pair_backspace`；渲染 `qj_render_strip/qj_copy_strip/qj_render_candidates/qj_copy_candidates/qj_keyboard_palette`；联想/手写/滑行/联系人/算式 `qj_has_offer/qj_has_follow_ups/qj_handwrite_*/qj_swipe/qj_decode_swipe/qj_set_contacts/qj_may_end_calculation/qj_expression_char` |
| `panels.rs` | `qj_panel_catalog`、`qj_panel_common`、`qj_skin_tones`、`qj_record_panel_use`、`qj_clipboard`、`qj_phrases`、`qj_phrase_rules`、`qj_reload_phrases`、`qj_text_pieces`、`qj_code_view` |
| `store.rs` | `qj_usage_stats`、`qj_stats_detail`、`qj_vocabulary`、`qj_dictionaries`、`qj_learning_files`、`qj_clear_learning`、`qj_setting_choices`、`qj_shuangpin_choices`、`qj_shuangpin_keycaps`、`qj_themes` |
| `cloud.rs` | `qj_set_cloud`、`qj_set_gloss_fill`、`qj_translate`、`qj_poll_translation`、`qj_cancel_translation`、`qj_set_metered`、`qj_cloud_test`、`qj_set_surrounding`、`qj_poll_prediction`、`qj_create_translation`、`qj_commit_voice`、`qj_voice_*`、`qj_poll_voice`、`qj_set_voice`、`qj_voice_test` |
| `assets.rs` | `qj_asset`（资源清单/状态）、`qj_asset_install_async`、`qj_asset_install_poll`（按需下载与安装校验） |

### 7.2 ArkTS 模型（`apps/ohos/entry/src/main/ets/inputmethod/model/`）

| 类型/函数 | 说明 |
|---|---|
| `ImeEngine`（`ImeEngine.ets`） | 静态类封装全部 NAPI 调用：`start/stop/reload/suspend/resume/ready`，`push/backspace/select/space/enter/pin/complete/...`，`setOptions/applyScheme/setEnglishMode/...`，`panelCatalog/clipboard/phrases/textPieces`，`usageStats/statsDetail/vocabulary/dictionariesAt/...`，云端与语音接口；`.so` 未加载时返回 `null`/安全值 |
| `ImeSession`（`ImeSession.ets`） | 按键动作统一入口：调 `ImeEngine` 出帧 → `applyFrame` 写 AppStorage 并执行 `InputConnection`（`commitText`/`deleteBackward`/`setComposingText` 等）→ 处理 `EDIT_OPEN` 输入重定向、设置广播、跨进程 `syncEngine()`、九键/双拼/外观/语音同步 |
| `ImeState`（`ImeState.ets`） | 全部 AppStorage 键常量（`MODE`、`PREV_MODE`、`ZH_MODE`、`CODE`、`PREEDIT`、`CANDIDATE_KEY`、`CANDIDATE_FULL`、`HAS_CANDIDATES`、`CHINESE`、`SHIFT` 三态、`SCHEME`、`KB_SCALE`、`KB_FLOAT`、`PANEL_W/H`、`STRIP`、`DESKTOP*`、`EDIT_*`、`PAL_*` 等）与初始化/守卫方法 |
| `ImePrefs`（`ImePrefs.ets`） | preferences 读写：方案（`zhMode` 中文键盘形态唯一真源）、学习语言、外观/主题、剪贴板条数、标点全半角、键盘比例、常用语/剪贴板、云/语音配置等；`flush()` 触发跨进程广播钩子 |
| `PanelController`（`PanelController.ets`） | 框架事件（`onCreate/onInputStart/onInputStop/onConfigurationUpdate` 等）、面板尺寸计算 `panelHeightPx()`/`keyboardAreaVp()`、屏幕尺寸 `refreshDisplay()`、`reportUiArea()`、`setUiContent` 页面加载（键盘/面板/桌面状态栏）、子类型回调、桌面状态栏定位与拖动 |
| `ImeShare` / `ImeTransfer` / `ImeDataSync` / `ImeBackup` / `DataBootstrap` | 共享目录探测与路径、中转请求/快照、扩展消费请求与导入、备份恢复、随包数据解包 |
| `ImeSubtype`（`ImeSubtype.ets`） | 子类型列表与切换（第一条必须是英文）、收到未绑定子类型立刻补报、`ensureBound()` 兜底、`onSystemSubtype()` 过滤 |
| `StripRenderer` / `DesktopRenderer` | 调 `ImeEngine` 渲染候选条/桌面候选窗位图并管理显示资源 |
| `FloatingEditorModel` / `PanelStores` | 编辑框纯逻辑模型；剪贴板/常用语落盘 |
| `SettingsJson` / `Native` | 与 Rust 侧的 JSON 协议类型；`libentry.so` NAPI 方法与类型声明 |

## 8. 平台入口速查

| 平台 | 入口 |
|---|---|
| macOS | `apps/macos/src/main.rs` → `app/`（应用与 bundle）→ `imk/`（IMK 控制器）→ `host/`（Engine 宿主与设置）→ `candidates/`（候选窗）、`menubar/`（菜单栏）、`preferences/`（旧版设置） |
| Windows | `apps/windows/server/src/main.rs`（Server）、`apps/windows/tsf/src/lib.rs`（TSF DLL）、`apps/windows/settings/`（旧版设置） |
| Linux | `apps/linux/server/src/main.rs`（Unix socket Server）、`apps/linux/ibus/src/main.rs`（IBus 前端）、`apps/linux/fcitx5/`（C++ 插件） |
| Android | `apps/android/core/src/lib.rs`（JNI 导出）；Kotlin `QingjianInputMethodService`、`InputPanel`、`Composer`、`KeyboardView`、`CandidateBarView`、`Settings` 等 |
| 鸿蒙 | `apps/ohos/entry/src/main/ets/inputmethod/InputMethodService.ets`（扩展）、`entryability/EntryAbility.ets`（主应用）、`inputmethod/pages/Index.ets`（界面）、`pages/Index.ets`（应用主页面） |
