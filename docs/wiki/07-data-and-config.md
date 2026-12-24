# 07 数据与配置

## 1. 随包数据与生成物

| 数据 | 源 / 生成工具 | 运行时文件与格式 | 使用方 |
|---|---|---|---|
| 主词库 | `assets/` 词库源 + `tools/dict-convert` | `dict.qj`（`.qj` mmap；样例回退 `assets/sample/dict.tsv`） | `qingjian-dictionary` |
| 通用扩展词库 | 词库仓库 / 发行包 | `dicts/general.qj`（`GENERAL_DICTIONARY`，标记 `Match::secondary`） | 同上 |
| 领域词库 | `tools/dict-convert` 从 THUOCL 拆分 | `dicts/<领域>.qj`（法律、医学、地名、成语、诗词名句、IT、财经、饮食、动物、汽车、历史人物），默认仅开 `idioms` | 同上，配置 `[dictionaries] domains` |
| 语言模型 | `tools/dict-convert` / 模型训练仓库 | `lm.qj`（bigram）、知意 `zh.ngram`（三元，`TrigramModel`） | `qingjian-lm` |
| 神经模型 | 训练仓库（含章、知意、ochwpro） | safetensors / ONNX 权重；手写模型在 `assets/handwriting/`（`ochw_model_fp16.safetensors` + `char_index.json`） | `qingjian-neural` |
| 释义表 | `tools/gloss-gen` / 词库仓库 Release | `glossary-<lang>.qj`（en/ja/es/vi/de 等，按学习语言加载） | `qingjian-translate` |
| 词汇等级表 | `assets/levels/`（CEFR-J / Octanove / JLPT） | 编译/随包表 | `qingjian-translate::LevelTable` |
| 英文词表与音标 | `tools/dict-convert`（`english.tsv`、CMUdict → IPA） | `english.tsv`、`english-ipa.qj` | `WordList`、`qingjian_platform::pronunciations` |
| 五笔/形码码表 | 极点五笔等 + `dict-convert pack codetable` | `wubi86.qj`（`Kind::CodeTable`） | `CodeTable` |
| 越南语 | 词库仓库 `tools/vietnamese.py` | `vietnamese.qj`、`vietnamese-chinese.qj` | `WordList` / `Glossary` |
| emoji / 颜文字 / 符号 | `assets/emoji/` + CLDR + `tools/dict-convert` | `emoji.tsv`、`kaomoji.tsv`、`symbols.tsv`、`words.tsv`（编进 `qingjian-core` 或随包） | `qingjian-core::emoji`、面板目录 |
| 手写笔画 / 字形 | `assets/stroke/`、`assets/handwriting/` | 笔画表、字表 | `qingjian-core`、`qingjian-neural::ochw` |
| 示例数据 | `assets/sample/` | `dict.tsv`、`english.tsv` | 无产品数据时的开发/CI 回退 |

- 生成输出统一到 `data/generated/`（gitignore）；发版时产品数据按 `SHA256SUMS` 校验。
- 鸿蒙端把随包数据放入 `entry/src/main/resources/rawfile/data/`（`stage-data.py` + manifest），首启解到沙箱（见 06）。

## 2. `.qj` 容器与 `qjz`

`qingjian-format` 定义「内存布局即文件布局」的只读容器：

- **Header / SectionEntry / Kind / Metadata**（`src/layout/`）：文件头、分节表、节类型、元数据（名称、许可证、版本等，`qj` 的 `META` 被设置页展示）。
- **View**（`src/view/`）：`Table`（结构体数组零拷贝视图）、`Text`（字符串 arena 视图）。
- **Writer**（`src/file/`）：把连续数组直接写出；可选哈希索引 `src/hash.rs`（如辅码表「词 → 条目区间」）。
- **qjz**（`src/qjz/`）：gzip 压缩态容器（魔数识别、`compress` / `unpack`，`MAX_UNPACKED = 1<<30`）；词库仓库 Release 附件即 `.qjz`，鸿蒙按需下载与 `DataBootstrap` 解包使用。
- 常见 `Kind`：词库 `Dictionary`、语言模型、释义表、英文词表/音标、形码码表 `CodeTable`、辅码码表 `AuxCodeTable`、通用词库等。

细节（分节字段、旧格式兼容、音标与声调编码）见 `docs/notes/crate-notes.md` 的 `qingjian-format` / `qingjian-dictionary` 节。

## 3. 桌面配置 `config.toml`

所有桌面平台共享同一份 TOML 配置（`qingjian-platform::Config`，serde 缺省值来自各分节 `Default`），菜单、设置程序、手改文件三个入口都写同一份文件，壳热加载。分节：

| 分节 | 结构体 | 主要内容 |
|---|---|---|
| `[general]` | `GeneralConfig` | 学习语言、页大小/翻页键、外观主题与字号、简繁（`traditional_variant = off/taiwan/hongkong/standard`）、全角标点、成对符号、拼写纠错、显示声调、标点/空格/编码方案（`scheme`）、九宫格、注音、`auto_space`、`chinese_first`、`english_in_chinese`、`english_candidates` 相关、`show_english_pronunciation`、`aux_code_keep_empty` 等 |
| `[shortcut]` | `ShortcutConfig` | 模式键（表达式/问字前缀 v/u/i）、译词上屏修饰键、按词跳（`next_word`，缺省 Ctrl+V）、单字模式（`single_chars`，缺省 Ctrl+D）等快捷键 |
| `[fuzzy]` | `FuzzyRules` | 模糊音开关（z/zh、c/ch、s/sh、n/l、f/h、r/l、an/ang、en/eng、in/ing 等）与 `custom` 自定义规则、`custom_off` |
| `[dictionaries]` | `DictionariesConfig` | 领域词库开关 `domains`、禁用的附加词库 `disabled` |
| `[aux_code]` | `AuxCodeConfig` | 辅码码表开关、触发键、翻页键、保留空码段等 |
| `[apps]` | `AppsConfig` | 按应用改行为：英文模式给候选的应用白名单 `english_candidates_on` / 排除表等 |
| `[predict]` | `PredictConfig` | 云联想：提供方（OpenAI 兼容 base URL / model / API key 引用）、按应用、超时、用量统计等 |
| `[status_bar]` | `StatusBarConfig` | 桌面悬浮状态条显隐、位置等 |
| `[model]` | `LocalModelConfig` | 本地整句模型（含章等）开关与路径/档位 |
| `[clipboard]` | `ClipboardConfig` | 青简剪贴板（实验功能）相关设置 |
| `[update]` | `UpdateConfig` | 检查更新渠道（`UpdateChannel`）等 |
| `[code.<id>]` | `CodeRules` | 各形码方案的按键规则（码长、顶字、自动上屏等）；缺省用方案自带 `scheme.toml` |
| `[[custom_phrases]]` | `Vec<CustomPhrase>` | 自定义短语：输入码、文本、权重（1–999，缺省 10）、分组；支持时间变量 |
| `[auto_phrase]` | `AutoPhraseConfig` | 五笔连续组词开关与最大词长 |

- 配置路径与用户目录由 `qingjian_platform::dirs::UserDirs` 决定（各平台用户配置目录下）。
- 设置项平台差异通过 `apps/settings/src/support/` 的支持表登记（支持 / 不适用 / 待实现），页面按表显示。
- 隐私与统计：输入量与词汇统计只存本机；输入日志可关闭/清空，与统计分开保存；云联想默认关闭，开启后输入与附近文字直接发给用户自填的服务商（不经过青简服务器）。详见 `docs/user/help/privacy.md` 与 `SECURITY.md`。

## 4. 用户学习数据（`qingjian-learning`）

用户目录下（桌面为平台用户数据目录，移动端为 App/扩展的 user 目录）：

| 文件 | 内容 |
|---|---|
| `user.tsv` | 词频学习（词、频次、最近使用等） |
| `user-words.tsv` | 用户造词/自造词 |
| `user-english.tsv` | 英文词频/学习记录（另有 `user-english-days.tsv` 衰减日表） |
| `user-ngram.tsv` | 个人 n-gram（二元/三元） |
| `user-typos.tsv` | 个人敲错表（另有 `user-typos-days.tsv`） |
| `user-demoted.tsv` | 候选降权表（右键取消降权/移出） |
| `user-choices.tsv` | 选择历史（同输入串选择次数等） |
| `user-days.tsv` | 词频衰减日表 |
| `user-code-words.tsv` | 形码连续组词学习 |
| `user-vocab.tsv` / `vocab-log.tsv` | 生词本（词汇记录/曝光日志，按学习语言） |
| `input-log.jsonl` | 输入日志（追加写，可关闭/清空；回放评测用） |
| `usage-hourly.tsv`、`usage.tsv` | 输入统计（小时追加，定期整理） |
| `panel-usage.tsv` | 面板/符号使用次数（最多 300 条，用于「常用」排序） |
| `clipboard.jsonl` | 剪贴板历史（学习 crate 的简版历史存储；桌面另有 SQLite 实现） |
| `personal-glossary-*.tsv` | 个人释义表（用户修改/模型生成的译词，覆盖随包释义；按语言/输入法命名空间分表） |
| `phrases` / 剪贴板 JSON | 移动端常用语与剪贴板条目（`PanelStores`） |

- 写入采用原子写（`write_atomic`：临时文件 + fsync + 改名）或追加写（坏行跳过）；损坏容忍、panic 隔离、有界丢失等设计见 `docs/design/architecture.md`。
- 清空学习数据由 `clear_learning` / `qj_clear_learning` 执行；导出文件清单由 `export_files` / `qj_learning_files` 给出。

## 5. 移动端配置与存储

| 位置 | 内容 |
|---|---|
| Android SharedPreferences / 数据目录 | 设置项、学习数据、词库导入、剪贴板与常用语；由 Kotlin `Settings` 与 `apps/android/core` 的 store 管理 |
| 鸿蒙 `ImePrefs`（preferences `qj_prefs`，优先共享 `dataGroupId`） | 设置项与业务数据：方案（`zhMode`）、学习语言、外观/主题、标点全半角、剪贴板条数、常用语/剪贴板条目、云/语音配置、键盘比例等 |
| 鸿蒙扩展沙箱 `filesDir/data` | `DataBootstrap` 解包的随包数据 + 按需下载资源（manifest 管理） |
| 鸿蒙扩展 `filesDir/user` | 学习数据（共享目录不可用时的回退位置；可用时优先共享目录 `group/user`） |
| 鸿蒙共享目录（`ImeShare`） | 跨进程中转文件（见 06 §6）与跨进程共享的 `user` 数据 |

## 6. 剪贴板与同步

- `qingjian-clipboard`：条目模型（文本/图片/代码片段等）、SQLite 历史存储（预留同步字段）、面板位置、类型过滤与设置。
- `qingjian-clipboard-sync`：设备发现（mDNS）、配对（SPAKE2）、加密通道（snow/Noise）、记录合并与删除传播；Windows 与 Android（及鸿蒙壳内）复用同一 crate。
- 移动端剪贴板面板的历史由壳内 `ClipboardStore` / `PanelStores` 落盘，不依赖 SQLite。

## 7. 数据文件与实现细节索引

需要查具体文件名、字段、常数、生成命令或历史兼容策略时，直接看：

- [`docs/notes/crate-notes.md`](../notes/crate-notes.md)：各 crate / app / tool 的实现要点（数据文件、常数、生成命令）。
- [`docs/design/architecture.md`](../design/architecture.md)：`.qj` 容器、多词库、崩溃不丢与原子写。
- [`docs/user/advanced/data-files.md`](../user/advanced/data-files.md) 与 [`docs/user/advanced/config-file.md`](../user/advanced/config-file.md)：面向用户的数据文件与配置说明。
