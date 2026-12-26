# 鸿蒙端前端页面布局

本文定 HarmonyOS NEXT 输入法应用的界面：分哪几页、每页放什么、怎么排、用什么颜色和字号，界面怎么接 Rust 引擎的帧，以及接实体键盘后桌面模式的候选窗。

效果图在 `docs/design/prototype/`：`index.html` 是画廊（可切深浅色、按「输入法界面 / 设置应用 / 桌面模式」筛），每屏一个独立 HTML，共用 `proto.css`；`png/` 是逐屏导出的位图（`overview.png` 是一页总览），真机截图原图在 `prototype/screens/*.png`。

**改布局的流程固定为三步**，不要凭代码或经验推断：① `adb exec-out screencap -p` 截到 `prototype/screens/`；② 量截图像素（`px ÷ 3` 得 CSS 像素，`px ÷ 3.39` 得 dp）；③ 同改 HTML 与本文。首版按代码推断的稿子跟真机差得远，返工过一次。

平台框架接口（Panel、InputClient）见 `docs/notes/harmony.md`；本文只讲用户看得见的部分。

## 范围与原则

两块产品共用一份品牌与配置：

- **输入法界面**：键盘、候选条、符号 / 表情 / 剪贴板 / 输入方式 / 功能 / 语音面板。跑在 `InputMethodExtensionAbility` 的 Panel 里。
- **设置应用**：首页、生词本、设置主页与各二级页。跑在 `EntryAbility` 里。

原则：

- **照搬青简。** 视觉延续安卓端「素笺」：浅灰底、白色分组卡片、竹青色单一强调；图标、圆角、行高与既有平台一致。
- **壳只做壳。** 候选条的字与布局由 `qingjian-render` 算好出位图，ArkTS 只贴图 + 转发触摸坐标；键盘第一期用 ArkUI 画，但键位表、尺寸、配色规则必须来自 Rust 共享 crate。
- **一套帧数据，多端一致。** 帧 JSON（`Frame`）与候选条元数据（`StripMeta`）沿用 Android 字段。
- **两种形态。** 无实体键盘时是软键盘形态（键盘占屏幕下半）；**接上实体键盘切桌面形态**：软键盘不出现，只在光标旁浮出桌面式候选窗，与 macOS / Windows 的候选窗同构（见「桌面模式」）。
- **界面文字不写死。** 与 Rust 共用的走 `bamboo-slip-i18n` 的 `tr()`；ArkTS 独有的进 `resources/base/element/string.json`，简中/英文两份。

## 页面清单

截图与效果图一一对应，编号即文件名前缀。真机为 1084×2412 px、density 542（320×712 dp）。
K1–K19 已有 ArkTS 实现（`apps/ohos/entry/src/main/ets/inputmethod/`），面板与键盘在真机上按本文尺寸落地；K20（翻译·未配置）随云端大模型与云端翻译下线一并删除；K21–K24 是**规划态**：只有效果图、没有真机截图（手写面板还没做），实现后要按下面的三步流程用真机截图重出；A11–A13 三页还没出图。

### 输入法界面（软键盘）

| # | 界面 | 效果图 | 真机截图 | 内容 |
|---|---|---|---|---|
| K1 | 26 键·工具栏态 | `k01_qwerty_toolbar` | `10_keyboard_qwerty.png` | 工具栏（logo｜定制工具｜收起）+ 四行键 + 地球/麦克风 |
| K2 | 26 键·候选态 | `k02_qwerty_candidates` | `11_keyboard_candidates.png` | 拼音行 + 候选横滑（首选品牌浅底）+ 展开钮，工具栏让位 |
| K3 | 九宫格 | `k03_nine_key` | `22_keyboard_nine.png` | 左标点列 + 3×3 数字键 + 右列删除/重输/0 |
| K4 | 候选展开 | `k04_candidate_expand` | `23_panel_candidates.png` | 拼音 + 全部/单字 + 流式候选网格 + 右列返回/删除/重输 |
| K5 | 符号面板 | `k05_symbols` | `17_panel_symbols.png` | 6 列网格 + 右列 返回/删除/锁定 + 底部分类 |
| K6 | 符号·左手布局 | `k06_symbols_left_thumb` | `29_symbols_left_thumb.png` | 分类竖排左列，返回挪到左下 |
| K7 | 表情面板 | `k07_emoji` | `18_panel_emoji.png`（空） | 8 列方格 + Emoji/颜文字表头 + 底部小类 |
| K8 | 颜文字 | `k08_kaomoji` | `18b_kaomoji.png` | 3 列、行高固定 |
| K9 | 剪贴板 | `k09_clipboard` | `19_panel_clipboard.png` | 表头切页 + 清空 + 「共 N/M 条」+ 圆角条目卡 |
| K10 | 剪贴板·展开 | `k10_clipboard_expanded` | `30_clipboard_expanded.png` | 卡片下方一行：编辑 / 常用语 / 拆词 / 删除 |
| K11 | 常用语·空态 | `k11_phrases_empty` | `20_panel_phrases.png` | 摘要行 + 空态提示 + 左下分组标签 |
| K12 | 添加常用语 | `k12_phrase_editor` | `32_phrase_editor.png` | 折叠/标题/完成 + 文本域（0/500）+ 输入码 / 目录 |
| K13 | 滑动选词 | `k13_pieces` | `31_panel_pieces.png` | 单行文本 + 全选 / 复制 / 完成 |
| K14 | 输入方式 | `k14_keyboard_picker` | `21_panel_keyboards.png` | 7 种方案，键帽式图标 + 名称，当前项描边 + 对勾 |
| K15 | 功能面板·常用功能 | `k15_functions` | `15_panel_functions.png` | 5 列宫格 9 项（表情…设置） |
| K16 | 功能面板·键盘设置 | `k16_functions_settings` | `16_panel_functions_settings.png` | 四个就地开关 |
| K17 | 定制工具栏 | `k17_toolbar_tune` | `25_panel_toolbar_tune.png` | 已选（带减号）+ 全部工具，恢复默认 |
| K18 | 键盘高度 | `k18_resize` | `27_resize.png` | 顶部把手 + 提示 + 完成胶囊 |
| K19 | 语音·未配置 | `k19_voice_notice` | `24_panel_voice.png` | 工具栏原位换提示条 |
| K21 | 手写面板 | `k21_handwriting` | 待补 | 候选条 + 书写区（田字参考格）+ 功能行；规格见 [harmony-handwriting.md](harmony-handwriting.md) |
| K22 | 手写入口·定制工具栏 | `k22_handwriting_toolbar` | 待补 | 工具栏与「全部工具」各加一格「手写」 |
| K23 | 手写入口·功能面板 | `k23_handwriting_functions` | 待补 | 常用功能 9 格变 10 格，「手写」第 4 格 |
| K24 | 手写入口·输入方式 | `k24_handwriting_picker` | 待补 | 7 项变 8 项，手写选中态 |
| K25 | 开源鸿蒙底栏 | 待补 | 待补 | 开源鸿蒙适配开时键盘区下方的自画底栏：左地球切输入法、右「写」进手写 |
| K26 | 悬浮键盘 | 待补 | 待补 | 面板切成可拖动的悬浮小窗：顶部 30dp 拖动条（把手 +「拖动移动」+「还原」）+ 工具栏 + 键盘 + 底部 26dp 备用拖动条（居中把手 +「拖动移动」） |

### 桌面模式（接实体键盘）

| # | 界面 | 效果图 | 对照 |
|---|---|---|---|
| D1 | 竖排候选窗 | `d01_desktop_vertical` | `qingjian-render/tests/snapshots/macos/nihao-vertical-light.png` |
| D2 | 横排候选窗 | `d02_desktop_horizontal` | `.../nihao-horizontal-light.png` |
| D3 | 深色 | `d03_desktop_dark` | `.../nihao-vertical-dark.png` |

### 设置应用

| # | 页 | 效果图 | 真机截图 |
|---|---|---|---|
| A1 | 首页 | `a01_home` | `01_home.png` |
| A2 | 设置主页 | `a02_settings` | `02_settings_home.png`、`07_settings_scrolled.png` |
| A3 | 输入 | `a03_input` | `03_input_settings.png` |
| A4 | 键盘 | `a04_keyboard_settings` | `06_keyboard_settings.png` |
| A5 | 外观 | `a05_appearance` | `04_appearance.png` |
| A6 | 词库 | `a06_dictionaries` | `05_dictionaries.png` |
| A7 | 生词本 | `a07_vocabulary` | `08_vocabulary.png` |
| A8 | 输入统计 | `a08_stats` | `13_stats.png` |
| A9 | 数据 | `a09_data` | `12_data_check.png` |
| A10 | 关于 | `a10_about` | `14_about_check.png` |
| A11 | 语音识别 | 待补 | 待补 | 按钮开关（缺省开启；主应用与扩展设置页都显示）：本地离线识别，识别过程不联网；模型（480ms 档）已随应用内置（resfile），无需下载；云端识别已下线；见 [harmony-local-asr.md](harmony-local-asr.md) |
| A12 | 手写 | 待补 | 待补 | 连续书写 / 田字参考格 / 模型下载；见 [harmony-handwriting.md](harmony-handwriting.md) |
| A13 | 隐私政策 | 待补 | 待补 | 首次启动同意页（不同意退出、同意才进主界面）+「关于 → 隐私政策」入口；正文来自 `apps/ohos/PRIVACY.md` 的 rawfile 副本 `privacy_policy.md`，页面按 Markdown 简版渲染（标题 / 列表 / 段落 / 加粗）；输入法扩展在共享 prefs 可用且未同意时显示提示并引导打开主应用 |

导航：设置应用「三 tab（首页 / 生词本 / 设置）+ 二级页」，二级页统一「返回箭头 + 居中标题」顶栏。输入法界面「一个键盘底 + 多个覆盖面板」，面板只盖键盘区（顶栏与 tab 保留），同一时刻只显示一个。

## 视觉规范

### 色板

设置应用（素笺）：

| 用途 | 浅色 | 深色 |
|---|---|---|
| 背景 | `#F2F2F7` | `#000000` |
| 卡片面 | `#FFFFFF` | `#1C1C1E` |
| 顶/底栏 | `#F9F9F9` | `#161618` |
| 主文字 | `#1C1C1E` | `#F2F2F7` |
| 次文字 | `#6C6C70` | `#98989F` |
| 弱文字 | `#C4C4C7` | `#5A5A5E` |
| 分隔线 | `#D8D8DC` | `#38383A` |
| 品牌 | `#1F7A4A` | `#3FBF7A` |
| 品牌浅底 / 选中 | `#E3F1E8` | `#12301F` |
| 填充（搜索、分段底） | `#E3E3E8` | `#39393D` |
| 生词橙 | `#C2410C`（底 `#FBEADE`） | `#FF9F5A`（底 `#3A2517`） |
| 危险 | `#D92D35` | `#FF6369` |

键盘（默认主题「青简绿」浅色，实测）：

| 用途 | 值 |
|---|---|
| 底板 `board` | `#E7EBE3` |
| 键面 `surface` | `#FFFFFF`（底影 `#BDC1BA`） |
| 功能键 | `#D3D7CC` |
| 强调 `accent`（首选候选底、分词键、分类选中） | `#CADFA9`，字 `#1F221A` |
| 回车 `brand` | `#6E9237` |
| 键面字 / 次文字 / 图标 | `#272727` / `#595959` / `#8C8C8C` |

键盘配色不写死：由 Rust 按主题 + 深浅色推导成 `Palette`（`board` / `surface` / `accent` / `brand` / `cloud` / `fresh`），ArkTS 从帧元数据读。深色键盘（`#151715` 底 / `#232523` 键）是按 `AppColors` 深色值推的，没有真机深色截图，落地后要按真机校对一遍。

### 字号与尺寸

截图 px ÷ 3.39 = dp，下表给实测值。

| 元素 | 值 |
|---|---|
| 键面字 | 16dp；角标（数字行、标点）8dp |
| 键高 | 49dp（100% 高度；键盘设置里可整体缩放） |
| 行距 / 键距 | 5dp |
| 键圆角 | 7dp |
| 工具栏 | 高 50dp，左右内缩 2dp，圆角 13dp，底影 1.5dp；logo 30×30dp（圆角 8dp），两侧竖线分隔，右端 `⌄` |
| 候选条 | 拼音行 12dp、候选 19dp、首选浅底圆角 7dp；整条与键盘间一道 0.5dp 分隔 |
| 键盘总高 | 100% 档约 257dp（4 行 + 工具栏 + 底部地球/麦克风） |
| 面板表头 | 高 46dp、圆角 13dp、内缩 6dp；标题 17dp 粗；tab 16dp，选中下划线 2dp |
| 面板内容 | 圆角 14dp 白色卡片；符号网格细线 0.5dp、`rgba(0,0,0,.13)` |
| 键盘选择键帽 | 50×36dp、描边 1.5dp、名称 11dp |
| 设置行 | 高 ≥48dp、左右 16dp、圆角 12dp、分组间距 18dp、卡片间距 12dp |
| 设置字号 | 标题 17dp 粗、行标题 16dp、当前值 15dp、说明 13dp、脚注 13dp |
| 分段控件 | 底 `fill`、圆角 9dp、内衬 3dp、选中白底圆角 7dp |
| 开关 | 42×25dp、圆点 21dp |

### 图标

沿用青简私用区（PUA）图标字体，字体随包加载；系统级符号（返回、删除、空格）可用 `sys.symbol.*`。原型里的图标是同一套 24×24 线稿（见 `proto.js` 的 `ICONS`），只作占位。

**应用图标**：与 macOS / Windows 端 `app.svg` 同源——竹青绿渐变底 + 五根白竹简 + 一根 `#94BE52` 点缀。分层图标（`layered_image.json`：`background.png` / `foreground.png`，entry 与 AppScope 各一套）按鸿蒙规范两层都是 1024×1024 纯方形不裁圆角，圆角由桌面启动器统一裁切；前景竹简 glyph 居中占约 26%×68%。启动页 `startIcon.png`（512×512）是同一构图的圆角方块（四角透明），glyph 与桌面图标同比例，冷启动→桌面的过渡不跳变。源 SVG 与渲染脚本在 `assets/icon/harmonyos/`（需 `rsvg-convert`）。

## 各界面布局

### 键盘

**工具栏态**：白色圆角卡横在键盘上方，左端品牌 logo（绿底两根竹简）进功能面板，中间是可左右滑动的工具列表（首格「安全粘贴」用系统粘贴安全控件，其后依次表情、切换键盘、语音、符号、剪贴板、悬浮；键盘高度可在「定制工具栏」加进来），右端 `⌄` 收起键盘，两侧各一道竖线。下面四行键：

- 第一行 `Q…P` 带 1–0 角标（角标在左上，8dp 灰）
- 第二行 `A…L` 带 `~ ! @ # % “ ” * ?`，左右各内缩 13dp
- 第三行 `⇧` + `Z…M`（带 `( ) - – : ; /`）+ `⌫`
- 第四行 `符` `123` `,` 空格（显示「青简」）`。` `中` `⏎`
- 底部 26dp 条：左地球（切换输入法）、右麦克风（语音），全面屏适配时与手势条同色（原型如此；实际实现见「实现备忘」的底部栏一节——鸿蒙 OS 由系统绘制，开源鸿蒙由壳自画）

**点击热区**：键与键之间的键距、行间与两端的行缩进全部并进按键热区（`KeyCap` 的 `hitL / hitR / hitT / hitB` + `responseRegion`，行容器高度含行间、键面仍贴顶），手指落在缝里也会落到相邻的键上；键面尺寸、圆角、底影与排版一个像素都不变（见「实现备忘」）。

**宽屏左右分离**：面板宽 ≥ 600dp（平板竖屏 800 左右、横屏更宽）时，26 键 / 注音 / 符号键盘每行按 `ceil(n/2)` 拆成左右两段贴屏幕两侧，中间留白；半区宽按「单个键面最宽 56dp」的自然宽度算，再夹进面板（中间至少留 12% 面板宽），宽屏上键面不会被拉成大板。底行的空格左右各一个（原本只落在一半时，给另一半补一个同样的空格键）。固定宽的功能键（`⌫`、`⏎`、`⇧`、`符`、`中`）按字母键与手机键宽的比例等比放大（最多 1.7 倍），不会出现宽屏上只有功能键还是手机尺寸、显得特别小。右半区固定宽键排不满时贴右对齐。九宫格与数字九宫格没有分离形态：只有面板足够宽、限宽 480dp 后**仍不超过面板一半宽**（面板宽 ≥ 960dp，即留白 ≥ 键盘区）时，才限宽 480dp 靠边显示并开启留白侧双击换边与「双击切到右边 / 左边」提示（`boardW()`：`capped*2 <= panelW` 取 480，否则直接铺满面板）；**否则直接全屏铺满面板**（手机横屏 801vp 时 480 已占 60% > 50%，换边没意义，不再白留 321vp 空白、不给提示与手势）。**九键宽度平均分配**（2026-12-18 改）：整个键盘宽度平分成 5 列——左标点列、3×3 三列、右功能列同宽 `colW = (boardW − 2·BOARD_PAD − 4·GAP) / 5`（5 列之间 4 个 GAP）；底行按份额分宽（`bottomShare`）：**空格 2 份、123 与 中/英 各 0.75 份，符 / ⏎ 各 1 份**（数字键盘底行对应 返回 / 0 取 0.75 份），`bottomWidths` 按总份额 5.5 平分底行可用宽度（`Row({ space: GAP })`），面板 801vp 时约 符 141.6 / 123 106.2 / 空格 283.3 / 中 106.2 / ⏎ 141.6vp。原固定列宽（左 46 / 右 56 + 底行固定宽键 + 弹性空格）在全宽时会出现中间 3 列 214vp、左右 61/75vp 的失衡，已废弃。

**悬浮键盘**：工具栏「悬浮」（`ALL_TOOLS` 末尾，开着时图标亮品牌色）把面板切成悬浮态小窗（宽 = 屏宽 86%，上限 560dp），面板最上方多一条 30dp 拖动条：按住拖到屏幕任意位置（夹在屏内），右侧「还原」回底部固定键盘；位置落盘，下次进悬浮键盘回原处。面板最下方还有一条 26dp 备用拖动条（居中把手 +「拖动移动」，同样可拖）：悬浮窗拖到屏幕顶端时顶部拖动条会落进状态栏/通知栏区域摸不到，用底部这条仍能把窗口拖回来。**开源鸿蒙适配开着时底部拖动区直接并进 `OhosBottomBar`**：底栏中间的空白位在悬浮态显示居中把手 +「拖动移动」并可拖，左右地球 / 写按钮照常可点，不再另加 26dp 拖动条、面板不额外增高（`floatBottomBarVp()` 与 `keyboardAreaVp` 在 `fit` 开时都不计 `FLOAT_BOTTOM_BAR_VP`）；关着时才单挂底部 `FloatBar({ bottom: true })`。两条拖动条都从面板加高、键区扣高（`FLOAT_BAR_VP` / 仅 `!fit` 时的 `FLOAT_BOTTOM_BAR_VP`）。悬浮窗口本身已收窄，不再做左右分离。**拖到底部停靠区**（窗口下沿离屏幕底边 ≤ 32vp，`FLOAT_DOCK_ZONE_VP`）时 `Index` 在悬浮窗底部叠一条 32vp 强调色提示条（`palBrand` 20% 填充 + 50% 边线，`HitTestMode.None` 不拦拖动），松手 `commitFloatPos()` 直接 `setFloating(false)` 吸附回固定键盘并贴回屏幕底部；不在停靠区才落盘悬浮位置。

**候选态**：工具栏整条换成候选条——候选横滑，首选套 `accent` 浅底、其余无底；右端 `⌄` 进候选展开。云词带云标、生词译文用 `fresh` 橙。条底色取渲染器按当前主题算出的 `surface`（`StripMeta.background`），与键盘区一致；键盘色板也按用户选的主题推，不再固定青简绿。**候选条不再单占一行画组字串，也不用输入框预览文本（避免看起来像直接上屏）**：候选词上方悬浮逐字拼音（字号为候选的 0.5 倍，整词居中，首选 / 云词配色跟主题）；工具栏内容高从 59vp 收到 52vp（`TopBar` / `CandidateBar` / `NoticeBar` / `SymbolPanel` / `KeyLayout.topStripContentVp()` 同步），带译文行也装得下（`strip_cell` padding 2、译文行高 12、拼音行高 11、strip 底 padding 2）；候选位图根节点用 `Renderer::render_with_height` 固定为 52vp × max(1, 字号档)，无译文 / 英文帧也由条底色补满到与工具栏等高，避免位图缩水露底；没有读音可画的候选帧仍保留拼音行，并在位图层去掉译文行以保证不超出 52vp。

**九宫格**：左列四个标点（`'` `。` `?` `!`），中间 3×3（`分词` 在 1 位用 `accent`，2 ABC…9 WXYZ，数字标左上），右列 `⌫` / `重输` / `0`；底行 `符` `123` 空格 `中` `⏎`。数字键长按弹气泡选字符：`abc2ABC`（默认选中数字；选中小写字母直接进拼音组字，与敲键一致，没在组句也开始组字），数字先顶首选再上屏；`1` 分词键是 `1 @ - _ /`。上屏词后的联想词不算 offer：第一下退格直接删词（同安卓），联想帧被退格帧顶掉。

**注音大千**（方案选「注音」的中文态，键位对齐安卓 `KeyboardLayout.zhuyin` 与 Core 的 `zhuyin::layout::map_key`）：四行注音键 + 底行，共五行（键高按 `(键盘区 − 3×行距) / 5` 算）——

- 第一行 `1ㄅ 2ㄉ 3ˇ 4ˋ 5ㄓ 6ˊ 7˙ 8ㄚ 9ㄞ 0ㄢ -ㄦ`（11 键平分自然略窄）
- 第二行 `qㄆ wㄊ eㄍ rㄐ tㄔ yㄗ uㄧ iㄛ oㄟ pㄣ`
- 第三行 `aㄇ sㄋ dㄎ fㄑ gㄕ hㄘ jㄨ kㄜ lㄠ ;ㄤ`
- 第四行 `zㄈ xㄌ cㄏ vㄒ bㄖ nㄙ mㄩ ,ㄝ .ㄡ /ㄥ`（十键缩 0.85）+ `⌫`
- 底行同 26 键：`符` `123` `，` 空格（一声）`。` `中` `⏎`

注音符号印键面正中，大千键位的 ASCII 码作左上角标；上屏发的就是那个 ASCII 码，由引擎解码成注音进组字。注音键长按弹气泡选键面上显示的备用字符：注音符号（不滑抬手默认）与左上角标的大千码；选中大千码字母（大小写都算）直接上屏，不进注音组字。不做横滑换键（直接滑动是挪光标，见下）。英文态回 26 键。

**候选展开**：表头（拼音｜全部·单字｜收起），下面按字宽流式铺：长句两列、短词三列，右列固定 `返回` / `⌫` / `重输`；首选品牌色字，云词带注记，行间细线。

### 面板

**符号**：无表头，6 列 × 4 行网格满铺（成对括号在偶数位，不会被拆行），右列 46dp 宽：`返回` / `⌫` / `锁定`；底部横排分类（常用 / 中文标点 / 英文标点 / 网络 / 数学…），最右键盘图标回键盘。**左手布局**时分类竖排到左列、返回挪到左下，网格降为 4 列，右列只剩删除与锁定。

**表情**：表头 `Emoji / 颜文字`，8 列正方格（行高 = 宽/8），底部小类（常用 / 笑脸 / 人物 / 动物自然…），右下角删除；上屏后留在面板里。颜文字 3 列、行高 52dp。

**剪贴板 / 常用语**：表头 `剪贴板 / 常用语` + 右上 清空 / 新增（清空点一次先在摘要行提示「再点一次右上角清空全部剪贴板」、文字转危险色，点第二次才清空；点卡片 / 展开 / 切 tab / 点分组即取消确认，同安卓 clearArmed）；摘要行「共 N/M 条」「共 N 条常用语，打输入码可直接出」；条目卡圆角 12dp，文字最多 3 行，点开才出现操作行（带图标）——剪贴板是 编辑 / 常用语 / 拆词 / 删除，常用语是 编辑 / 移至首位 / 删除；常用语底部一排分组胶囊（默认组在前，其余按出现顺序；选中垫 `ime_accent` 底、加粗），选中分组只列该组的常用语（停在上一组，关面板再开仍在；写完常用语跳到它所在组），列表里卡片的下标始终是整份常用语的下标；常用语卡的输入码写成「输入码  code」；左滑删除。

**悬浮编辑框（剪贴板 / 常用语编辑，对齐安卓 PhraseEditor / FloatingEditor）**：点「编辑」或右上 `+` 进**完整键盘页面**（工具栏 / 候选条 / 四行键都在），键盘上方浮一块 190vp 编辑框（`EDIT_OPEN`，与 `MODE` 正交——底下的键盘 / 候选条 / 面板照常切换，编辑框始终在最上层，同安卓 `InputPanel.showEditor` 插到 root 第 0 位）：顶栏 `⌄ 收起 / 标题 / 完成`，白色圆角 12 框里是系统 `TextArea` 正文（草稿与光标绑定 `EDIT_TEXT / EDIT_CURSOR`，字数在右下角），常用语下面多一行 44vp 的「输入码：」「目录：」（点目录名字轮换分组，点 `＋新建` 打新分组名，再点「目录：」取消）。键盘打字不落外部输入框：`ImeSession.applyFrame / commit / backspace / enter / moveCursor / 成对符号` 在 `FloatingEditorModel.active()` 时全部重定向进编辑缓冲；输入码字段是 `lettersOnly`（键盘切英文全键盘、字母直通不过拼音，`EDIT_OPEN + EDIT_FIELD` 驱动 `Index` / `KeyboardBoard` / `KeyCap`）。完成写回 `ClipboardStore.edit` / `PhraseStore.add|update` 并回原页签（剪贴板或常用语），收起不写回也回原页签；打开时 `prepareEditor` 丢组字、`showEditor` 把底下切回原键盘页（收起剪贴板面板）并 `setMetered(false)`，关闭时 `hideEditor` 清缓冲并恢复。面板高度在 `panelHeightPx()` 里多算 `EDITOR_AREA_VP(190)`（仍受 70% 屏高封顶），`keyboardAreaVp()` 同步扣掉，键盘高度与编辑前一致。

**输入方式**：表头「输入方式」+ 齿轮；5 列键帽（拼音 9、拼音 26、双拼、五笔 86、注音大千、英文 26、日语罗马音），当前项品牌描边 + 浅底 + 右上对勾，名称 11dp 写在键帽下。除九宫格拼音外，其余方案也声明成系统侧的子类型（`profile/input_method_config.json`，每条一个 80×80 透明底白字形图标，见 `notes/harmony.md`），系统设置里的「输入方式」与键盘上这一页选的是同一件事，两边互相跟着走。

**功能面板**：表头两个 tab（常用功能 / 键盘设置）+ 齿轮进完整设置。常用功能 5 列宫格：表情、符号、切换键盘、繁体、左手布局、键盘高度、定制工具栏、切换输入法、设置（开着的是品牌色 + 对勾）。键盘设置页根列表顶部的快捷开关：按键震动、按键声音、按键气泡、开源鸿蒙适配、换语言时保留中文。

**定制工具栏**：「工具栏（按这个顺序排）」里每项右上角一个减号；下面「全部工具（点一下加到末尾）」；右上「恢复默认」。全部工具里含「全键盘」（可加到工具栏，再点一次回原键盘）。

**全键盘**：全键盘是键盘形态的一种（`isKeyboardMode` 含 `MODE_FULLKB`，顶部照常挂工具栏 / 候选条）；工具栏「全键盘」工具亮着时按钮用主题强调色实底 + 反色字形提示，再点一下退出全键盘；键区按鸿蒙 PC 笔记本键盘复刻，6 行 × 15u：顶部 Esc / F1–F12（副标注：亮度 −/+、键盘背光、静音、音量 −/+、麦克风静音、投屏、搜索 F9、录屏 F10、截屏 F11、Ins F12）/ Del（2u，去掉 PrtSc 免得误触截屏，凑满 15u）；其下数字符号排、QWERTY 排、Caps 排、Shift 排，底行 Ctrl / Fn（带灯）/ 鸿蒙键 / Alt / 空格 / Alt / 小艺 / Ctrl / ← ↑↓ →（↑↓ 半高堆叠）。字母数字标点、空格、回车、退格全部经事件注入回系统 → 输入法 `PhysicalKeys` 走组句 / 选词 / 全半角标点 / 空格上屏首选（组句与候选显示在顶部候选条）；英文是否进引擎出英文词候选由设置「输入 → 英文也接入输入内核」（prefs `englishEngine`，缺省开，主应用与扩展经 `TransferSettingsJson.englishEngine` 同步）控制，关掉后英文态字母直接上屏不给候选；全键盘形态下 `PanelController` 的 `keyEvent` 回调不受「监听物理键盘」开关限制（`ImePrefs.physKeys() || mode === MODE_FULLKB`），注入按键一定进输入法；上档时注入 Shift+键；注入不可用时退回本地走同一套引擎处理（字母 `inputPhysicalChar`、数字 `inputDigit`、标点 `inputPunct`），不直接 commit；Del / Tab / 方向键仍走 `ImeSession` / `PanelController` 本地；Shift 单击注入 Shift 键事件（经系统 → 输入法切中英），`ImeSession.toggleChinese` 在全键盘形态下不改 `MODE`（只更新 `PREV_MODE` 与引擎英文态，不再退出全键盘），按住 Shift 再敲别的键是上档组合、抬手不再单独注入 Shift；Caps 与 Fn 带指示灯并高亮对应副标注；键宽键高按板面实测宽高算（15u 平分、6 行平分），配色走 `PAL_*`。注入走原生 `libohinput`（`napi_init.cpp` 里 `dlopen` 后调 `OH_Input_CreateKeyEvent / SetKeyEventKeyCode / SetKeyEventAction / InjectKeyEvent`，NDK C API API 12+，不依赖 API 26 的 ETS `inputEventClient`；面板 `aboutToAppear` 时探测一次授权（`injectAuthorizedStatus` 返回 2 才走注入；查不到状态时用 `KEYCODE_UNKNOWN` 测试注入兜底判定），未授权先调 `OH_Input_RequestInjection`（API 20+）拉系统授权弹窗申请一次并轮询结果（500ms × 30），申请不到（设备不支持 / 用户拒绝 / 其他应用占用授权）才整键面切本地模式）：单点 Esc / F1–F12 / 小艺键（`KEYCODE_ASSISTANT`）注入单键；鸿蒙键单独点一下（按住期间没敲别的键）注入 `KEYCODE_META_LEFT`（按住当修饰键用则抬手不再单独注入）；Fn 按住或 Fn 锁亮着时 F 排注入副标注功能键（F1/F2 亮度减/加、F3 键盘灯、F4 静音、F5/F6 音量减/加、F7 麦克风静音、F8 投屏、F9 搜索、F10 录屏、F11 截屏、F12 Ins；按住 Fn 敲过别的键抬手不切 Fn 锁）。多点触控组合键：按住 Ctrl / Alt / 鸿蒙键（可叠 Shift）再点别的键，修饰键按下 → 目标键 → 修饰键逆序抬起一次同步完成；没注入权限（201）/ 801 不支持时当场切本地模式（此后按键不再尝试注入）并回退键盘内处理（按键路径不拉系统授权弹窗，避免弹窗抢焦点导致输入会话失联）：字母 / 标点进本地引擎组句出候选、空格 / 回车 / 退格走本地 `ImeSession`、Shift 本地 `toggleChinese`、Esc 本地 `reinput` 收回组句、Ctrl+A/C/X/V 走输入法自己的全选 / 剪切 / 复制 / 粘贴（V 走 `ImeSession.safePaste`：读不到系统剪贴板时贴历史最近一条），其余组合键提示一次。长按连发：每个可触发动作的键各持一个 `KeyRepeat`（按住 420ms 后每 55ms 重复走同一个按键动作：字母数字标点等连续注入、退格 / Del 连续删、空格 / 回车 / Tab / 方向键连发、Esc / F 排等连续注入；退格本地兜底连发带 `repeat=true`）；Shift / Caps / Fn 与按住生效的修饰键不连发；进入连发后抬手抑制这次 `onClick` 补发；连发期间不修改 `@State`（避免重建键节点打断触摸与定时器）；本地模式保持到面板退出，重进全键盘时重新探测授权。

**键盘高度**：键盘上方出现把手与「上下拖动调整键盘高度」，右上绿色「完成」胶囊；键盘实时缩放。

**语音未配置**：工具栏原位换成提示条（ⓘ + 一句话 + ›），文案区可点进对应设置页；右侧加了 × 退出，键盘上直接打字也会退出。语音面板本身（波形 + 撤回/发送 + 录音钮）在选好识别服务后覆盖键盘，规格见 `docs/design/voice-and-swipe.md`，本次没有可用截图，未出图。

### 设置应用

**首页**：操作卡（录音权限申请 + 切换输入法：华为设备跳系统输入法设置，其它设备调系统可选输入法列表）→ 今日统计卡（大字字数 + 「字 · 英文 N 词」+ 30 天柱状图 + 近 7 天 / 首选率 / 每字键数三栏）→ 最近生词（最多 3 个 + 等级 / 认识 / 生词 / 眼熟标签，学习语言选「不显示」时隐藏）→ 试打框。

**设置主页**：状态卡（品牌图标 + 真实输入法状态：当前输入法 / 已启用未切换 / 未启用 + 当前方案 + 切换 / 去切换 / 去设置胶囊）→ 打字（输入 / 键盘 / 外观 / 词库 / 手写 / 语音识别）→ 学语言（学习语言，点开单选弹层）→ 剪贴板（剪贴板：条数档位 + 清空历史；局域网同步扩展未实现暂不放）→ 其他（数据 / 关于）。主应用只读写共享目录中转文件，数据展示来自扩展写出的状态快照（见 `docs/wiki/06-ohos.md`）。（2026-12-26 起「资源下载」入口已移除：应用完全离线，资源全部随包，见 `docs/notes/ohos-ondemand-downloads.md`。）

**输入**：中文输入方案 5 个键帽 chip（当前项品牌描边 + 浅底）；脚注「英文都用全键盘。」；拼音组：模糊音 + 三个带说明的开关（拼音纠错、分次选词先不上屏、上屏后联想）。

**键盘**：尺寸组（键盘高度滑块 + 百分比、开源鸿蒙适配、左下角、右下角）+ 两条脚注；实体键盘组（监听物理键盘：2in1 缺省开、手机与平板缺省关）；按键组（按键震动 关/轻/标准/重、键面字号 小/标准/大/特大、按键气泡、布局）。

**外观**：顶部活预览（候选条 + 无字键帽的小键盘）→ 深浅色分段 → 脚注 → 主题两列网格（每格是缩小的活预览 + 名称，当前项品牌描边）→ 候选字号分段。

**词库**：领域词库（通用扩展词库 1273159 条 / 成语词库 3693 条，带开关）→ 导入的词库（空态 + 「导入词库」绿字）。

**生词本**：搜索框 → 分段（全部 / 生词 / 近 7 天新见 / 认识了）→ 等级 chips（全部等级 + 当前语言的等级）→ 「N 个词」+ 学习语言下拉（点开单选弹层）→ 词卡（词 + 中文 + 次数·日期 + 等级 chip + 认识 / 生词 / 眼熟标签）；点词卡弹详情（来源、例句、次数与最近日期，可标认识 / 取消认识或删除）；学习语言选「不显示」时显示关闭说明，英文生词为空且未装英文释义表时给出下载提示。

**输入统计**：时段分段（今天 / 近 7 天 / 本月 / 累计）→ 大字 + 柱状图（今天按 24 小时、每 6 小时刻度；近 7 天取最近 7 天；本月 / 累计用最近 30 天并标日期刻度）→ 打字质量 2×2（今天速度或平均速度、首选率、一次打对、平均码长）+ 口径脚注 → 其他数字（最多的一天、有输入的天数、有输入的日子平均）→ 学习语言词汇（汇总一句 + 按等级进度条：见过 / 看熟 / 该级总量）。

**数据**：导出与恢复（导出学习数据、恢复导出的 `.tsv/.json` 文件）+ 说明；备份（学习数据 / 词库 / 下载的资源 / 完整备份，zip 包内含 `manifest.json` 与逐文件 SHA-256；另有「保存最近备份包」）+ 说明；恢复（从 `.zip` 备份包恢复）+ 结果说明；清空学习数据（危险色，确认框）+ 说明；日志（打包日志、详细日志开关）+ 说明。导出/备份保存用系统保存文件选择器（`DocumentViewPicker.save`），恢复选择用文件选择器（`select`）；实际读写都在输入法扩展里经共享目录中转完成。

**关于**：品牌图标 88dp + 名称 + 版本；说明卡（全部在本机、开源许可 GPL-3.0-or-later）；鸿蒙版开发者与反馈分组（开发者、GitHub/Gitee 仓库、邮箱、QQ 交流群 902314603、GitHub Issues），点击用 `openLink` 打开，扩展里没有浏览器时提示地址。

## 桌面模式（接实体键盘）

插入实体键盘（2in1、平板键盘壳、蓝牙键盘）后，输入形态整体切换：

0. **先看「监听物理键盘」开关**（A4 键盘页，`ImePrefs.physKeys()`）：2in1 缺省开，手机与平板缺省关。关掉时按键事件一律冒泡给应用、面板按没接键盘处理（软键盘照常弹），下面的桌面形态不生效。

1. **软键盘收起**：`SOFT_KEYBOARD` Panel 隐藏，不再占屏幕下半。
2. **候选窗贴光标浮出**：在光标下方（下方放不下则上方）浮出桌面式候选窗，**不抢焦点**、不改变输入框高度；用独立浮层（`overlay` / 子窗）承载，位置每次取光标矩形。
3. **同一套渲染**：候选窗由 `qingjian-render` 出位图，与 macOS / Windows 的候选窗用同一份 `Frame` + 主题，像素级一致；ArkTS 只贴图、转发点击与方向键。
4. **键盘相关 UI 全部隐去**：工具栏、符号/表情面板、键盘高度、底部地球与麦克风、开源鸿蒙适配都不出现；这些操作交给实体键盘（`←/→/↑/↓` 移动高亮、`↑/↓` 翻页、数字键选词、`Shift` 中英切换、`Esc` 收回）。
5. **状态条按需**：需要就地切中英/标点/开设置时，在候选窗同一浮层里挂一条状态条（`中·小鹤｜，。｜⚙`），样式同 Windows 状态条。

候选窗规格（`2x` 快照折算成 dp，即 1:1 桌面）：

| 项 | 竖排 | 横排 |
|---|---|---|
| 卡片宽 | 268dp | 597dp（9 个候选一屏） |
| 圆角 / 投影 | 9dp；`0 10 26 rgba(0,0,0,.22)` + `0 1 3 rgba(0,0,0,.12)` | 同 |
| 内边距 | 上 8、左右 8、下 6 | 9 / 12 / 8 |
| 拼音行 | 15dp，第 8dp 处起；行尾细光标 | 同行内左端 |
| 行高 | 27dp/行，最多 9 行 | 单行 27dp |
| 序号 | 11dp `#8C8C8C`，宽 15dp | 同行序号 11dp |
| 候选 | 17.5dp `#272727` | 17dp |
| 译文 | 12dp `#8C8C8C`，距候选 16dp；生词 `#FF8D28` | 只给高亮项画一行，12dp |
| 高亮 | 整行浅底 `#D8E7BE`、圆角 6dp，序号与候选转深 | 候选套浅底胶囊、圆角 5dp |
| 页码 | 右下 11.5dp `#8C8C8C`，`1/6` | 行尾 11.5dp |
| 深色 | 卡片 `#1E1E1E`、字 `#DDDDDD`、高亮 `#244C24`、序号 `#838383` | 同 |

约束：

- 窗口尺寸在一轮查询里不变（列宽按整份候选估，不按可见行实测），滚动或移动高亮时不跳。
- 译文异步到达后补画，不等；缺译文留空，不放占位符。
- 矩阵（横排展开 6 行）沿用 Core 的 `candidate::layout::Grid` 规则，壳不自己算；云端大模型已下线，不再有云联想行。

## 与 Rust 帧的对接

| 用途 | NAPI 出口（对应 Android） | 返回 | ArkTS 侧处理 |
|---|---|---|---|
| 建/销会话 | `create` / `destroy` | `i64` 句柄 | 主线程调用，销毁置 0 |
| 打字/选词 | `push`/`backspace`/`select`/`space` 等 | `Frame` JSON | 解析后 `InputClient.insertText`、`replace` 先 `deleteForward` 再插。**不用 setPreviewText**（组字串进输入框会像直接上屏）；组字串画在候选条上方 24vp 的透明悬浮带里（同优墨 Floating 编码条，面板窗口向上延伸但不进避让线/输入热区，不占键盘高度）；候选词不画逐字拼音标注，只保留候选词与译文，候选条位图固定 42vp 高 |
| 候选条元数据 | `renderStrip` | `StripMeta` JSON（宽高、命中区、拼音行位置） | 按宽高备 ArrayBuffer；鸿蒙固定传 `hidePreedit=true`，候选位图不再画单独拼音行与逐字读音 |
| 候选条像素 | `copyStrip` | 预乘 RGBA | `image.createPixelMapSync` 建 PixelMap 贴 Panel |
| 桌面候选窗 | `renderCandidates` / `copyCandidates` | 同上，尺寸按桌面规格 | 浮层位图，坐标取光标矩形（M7） |
| 主题色 | `keyboardPalette` | `Palette` JSON | 写 AppStorage 的 PAL_* 键，组件 `@StorageProp` 订阅 |
| 词库/设置 | `store/*` | JSON | 各页读写 |

约定：句柄只在 UI 线程用；每个出口拦 panic，失败返回 null 当空帧；命中区直接用，不在 ArkTS 重算布局；彩色 emoji 渲染器画不出时由壳补绘。

## ArkTS 实现备忘

`inputmethod/pages/Index.ets` 是唯一入口：读 `ImeState.MODE` 决定挂哪个子组件，组字时用候选条替换工具栏，面板各自带表头。状态全部在 AppStorage，子组件用 `@StorageLink` 订阅，动作统一走 `ImeSession`。

- **键宽不许交给 layoutWeight。** `data/KeyLayout.ets` 只描述比例（弹性键 weight、功能键固定 width），键盘组件按面板宽度算出每键像素再传给 `KeyCap`。首版把宽度写成 `.layoutWeight(1)` 且宽高留 `undefined`，整排被内容撑宽，删除键和回车键直接掉到屏幕外（真机复现过）。
- **点击热区按格子算，键面不动（2026-12-17）。** 旧版键距留给 `Row` 的 `space`、行间留给 `margin`、行缩进留给 `padding`，这些区域没有节点接事件，真机上就是「点了没反应」。现在 `layoutRows()`（`data/KeyLayout.ets`）按面板宽算出每行的键面宽与键面左边缘，`KeyboardBoard`（26 键 / 注音 / 符号键盘共用）把行容器高度改成「键面高 + 行间」、键面贴顶，并把键距一半、行间整格、两端缩进（板边距 + 行缩进）经 `KeyCap` 的 `hitL / hitR / hitT / hitB` 用 `responseRegion` 外扩——外扩区域始终在父容器框内，键面位置、尺寸、圆角、底影都不变。九宫格的 3×3 行、左右列与底行同样处理（底行贴底、热区向上吃掉行间）。
- **宽屏分离与悬浮键盘（2026-12-17）。** `ImeState.KB_FLOAT`（存盘 `kbFloat`）为真时面板是悬浮态：`PanelController` 建窗（先用固定态，再 `changeFlag(FLG_FLOATING)`，设备不接受时退回固定）后按 `panelWidthPx()`（屏宽 86%，夹 300–560vp）重设尺寸、高度加 `FLOAT_BAR_VP`；`FloatBar`（`bottom: true` 时是底部备用条）用触摸点的屏幕坐标（`TouchObject.displayX / displayY`，单位 vp）算位移——窗口跟着手指走，窗口坐标与手势累计位移都会自我抵消——拖动中只 `moveFloatTo`，松手 `commitFloatPos` 把 `floatPos` 落盘。`panelWidthPx()` 是同步面板尺寸的唯一入口（`PANEL_W` 写它）。宽屏分离在 `layoutRows` 里：面板宽 ≥ `SPLIT_MIN_W`（600vp）且不在悬浮态时，每行拆两段（左段贴左、右段贴右、右段固定宽键贴右对齐），半区宽 = min(自然宽度, (面板宽 − 中间留白下限)/2)，悬浮态强制不分离；拆行时若空格只落在一半，给另一半补一个同样的空格键；`makeSegment` 里按字母键单元与手机键宽（30vp）的比值放大固定宽键（`rowWidthsScaled`，最多 1.7 倍），宽屏上删除 / 回车 / shift 这些键跟着变大。键盘的 `PANEL_W / PANEL_H / MODE / CHINESE / FULL_WIDTH / KB_FLOAT` 全部由 `KeyboardBoard` 用 `@StorageProp` 订阅自己重算——普通变量不随父组件更新同步，尺寸一变键面会停在旧宽高上；`ForEach` 的复用键也带上尺寸与开关，否则已有项不会重建。
- **布局宽高以 UI 实际监听为准，请求值只作首帧占位（2026-12-18 改）。** 数据流是严格单向的：`display.on('change')` / `onConfigurationUpdate` → `PanelController.onDisplayChange()` 先 `refreshDisplay()` 重读屏幕实际尺寸 → `panel.resize()`（目标宽高按当前屏幕实际尺寸算）→ 系统回传 `Panel.on('sizeChange')` 与 UI 根容器 `onAreaChange`（`inputmethod/pages/Index.ets` 最外层 Column）→ `reportUiArea()` 写 `PANEL_W / PANEL_H` → 键盘组件重排。**UI 事件是终点，绝不回写 resize**：`applyKeyboardScale()` 只 resize、不再把请求尺寸写进 AppStorage，避免「设置值→UI→再 resize」的循环依赖和把手越滑越抖。`seedPanelSize()` 只在首帧 / 屏幕方向刚变化时用请求值兜底（此时清 `panelMeasured`），UI 回报过真实尺寸后请求值不再覆盖——横竖屏切换、系统压缩面板高度时才不会按请求值排版导致底栏被挤到输入区。同值（差 < 0.5vp）不写，拖动把手每帧 `onAreaChange` 不引起无谓刷新。`display.on('change')` 的回调不按 displayId 过滤（个别机型横竖屏切回的 id 与缓存不一致，严过滤会漏掉整次变化）。
- **键盘高度按当前屏幕高度的百分比算，封顶 70%（2026-12-18 改）。** `panelHeightPx()` = 屏高(vp) × `KEYBOARD_BASE_RATE`(0.38，对齐原型 272vp@712vp) × 用户设置百分比(0.8–1.3) + 固定附加条（开源鸿蒙底栏 / 高度把手 / 悬浮拖动条，不缩放）；贴底键盘高度不得超过当前屏高的 70%（`KEYBOARD_MAX_RATE`），超出截断，悬浮窗不贴底不受此限。与参考工程 `inputMethod-ohos` 的 `dHeight × keyHeightRate` 同款——横竖屏、折叠展开后屏高变了键盘按比例自动缩放，不再是固定 272vp 乘百分比。
- **键高按面板高度平分。** 四行平分 `keyboardAreaVp(PANEL_H)`（顶部工具栏 / 提示条 / 底栏都从实测 `PANEL_H` 里扣），进「键盘高度」再多减 56dp 的把手条；缩放时 `applyKeyboardScale()` 先重读屏幕实际尺寸再 `panel.resize()`，真实高度由 UI 事件回传，不用请求值抢占中间帧。九宫格底行不再固定 50vp，而是和上面三行一起等比分配：`bottomH = (可用高度 − 2·GAP − BOTTOM_GAP) / 4`，上区三行同高（基准态≈50vp 与旧值一致，横屏 148vp 时四行各 34vp，比例均衡）；上区高度严格 = 可用高度 − 按比例分到的底行 − 行距，不再 `Math.max(120, …)` 硬撑（否则内容总高超出容器、底行被压到导航条下）；`KEYBOARD_MIN_CONTENT_VP` 提到 224vp，横屏 360vp 屏高下正好把 70% 额度用满。
- **底部导航条区域就归「开源鸿蒙适配」开关管（2026-12-18 改）。** 不再另留导航条空带（`NAV_INSET_VP` / `NAV_BAR_VP` 已删；真机上 `getSystemPanelCurrentInsets()` 在手势导航下恒返回 0，也不可靠）。开关开着：`panelHeightPx` 加 `OHOS_BAR_VP`(34vp)、`keyboardAreaVp` 扣同高，自画 `OhosBottomBar` 贴底占住底部区域——地球 / 写按钮在左右两角（x 16~112 / 1490~1586），系统手势条窗口 `[240,664][1122,56]` 只叠在底栏中间空段上，二者不冲突。开关关着：不画自画底栏；商业版鸿蒙仍有系统底栏（🌐 行）时，`PanelController.refreshSystemBottom()` 在 API 21+ 调 `getSystemPanelCurrentInsets(displayId).bottom` 取真实高度（老 API 按 45vp 估算），`panelHeightPx()` 加同高、`keyboardAreaVp()` 扣同高，`Index` 底部用 `palBoard` 铺一块同高 `Column`——系统手势条 / 底栏叠在这条与键盘同色的保留区上，不会再割出一条异色底边。`Index.ets` 键区 Stack 保持 `Alignment.Top`（避免内容往下沉）。关键点：API 15+ 固定键盘尺寸走 `PanelController.fitPanel → adjustPanelRect(FLG_FIXED, EnhancedPanelRect)`，把面板 rect 的 `top = 屏高 - 面板高`、底边贴到屏幕最底，才真正盖住系统底栏 / 手势条那截（单纯 `resize` 会被系统摆在底栏上方，变成往上多吃一段键盘自己的区域）；`portrait/landscape` 两个方向都算，`avoidY = 0`，失败再退回 `resize`。`portraitInputRegion / landscapeInputRegion` 必须用**相对面板窗口左上角的坐标**（`left: 0, top: band, width, height`）：传屏幕坐标会让整块面板落在输入区之外，点一下按键系统就当作点了外部输入框而 `StopInput` 收起键盘。顶部 24vp 透明悬浮拼音带只是窗口向上延伸的部分：`portraitAvoidY / landscapeAvoidY` 设成带高 `bandPx`、输入热区从 `top: bandPx` 起算，应用输入框只避开键盘本体、不被悬浮拼音顶起；再按优墨编码条的做法：拼音胶囊 `onAreaChange` 把实际宽度回报给 `PanelController.setPreeditTouchWidth`，`updateRegion` 只把「键盘本体 + 胶囊实际宽度」两段作为触摸区，透明带其余宽度不加、点空白仍落到后面的应用；组字清空或胶囊消失时把胶囊宽度收回 0（`clearPreeditTouch`）。悬浮键盘不贴底，不涉及此块（`FLOAT_DOCK` 吸附后按固定键盘重算）。
- **九宫格双击切边只在抬手时做，且仅键盘区 ≤ 50% 面板宽时开启（2026-12-18 改）。** 宽屏留白区双击换边的 `onTouch` 只在留白 Cell 上；按下时记屏幕绝对 `displayX`，`Up` 时若按下/抬起都在同一块留白内（位移 < 56vp）才算一次点击、两次才切边；且只有 `canSwitchSide()`（`blankW() > 0 && blankW() >= boardW()`，即键盘区不超过面板一半宽）才渲染留白 Cell；**键盘区超过 50% 宽时 `boardW()` 直接返回 `panelW` 铺满全屏**，提示、留白与手势都不存在。旧版在 `Down` 就切边，键盘瞬间挪到手指下方，同一次触摸的 `Up` 落到输入区按键上误触——横屏留白很宽时尤其明显。用 `displayX` 而非组件局部 `x`，避免切边换侧后局部坐标跳变判错。
- **底部栏不画（鸿蒙 OS）。** 系统在软键盘面板下方自带切换输入法 / 收起的栏，壳里不再画地球与麦克风，面板高度也就按 272dp 收。**开源鸿蒙适配（原「全面屏适配」，2026-11-28 改名）**：开源鸿蒙没有这条系统栏——开关打开时（开源鸿蒙设备缺省开、鸿蒙 OS 缺省关，按 `deviceInfo.osFullName` 判断）壳自画一条 34vp 底栏（`OhosBottomBar`）：左侧地球弹系统的输入法列表（`InputMethodListDialog`，参考 inputMethod-ohos 工具栏；功能面板宫格「切换输入法」同款），右侧「写」进出手写面板；**底栏是全局的**——面板入口页把内容层包进 `layoutWeight(1)` 的容器（覆盖面板都是 `height('100%)`，不包底栏会被挤出面板），按钮 48×32vp 贴边放，免得被面板圆角裁掉。面板总高加 34vp（`PanelController.panelHeightPx`），键盘四行扣掉同高（`keyboardAreaVp`）。
- **图标用 `Glyph`，定高时外面套 `Stack`。** `SymbolGlyph` 没有 `textAlign`，固定宽里没法居中；统一用 `SymbolSpan` 套 `Text` 画 `sys.symbol.*`。但给 `Glyph` 直接加 `.height(40)` 时 `Text` 会贴顶（工具栏图标整体偏上 10dp），要在外面套 `Stack({ alignContent: Alignment.Center })` 再定宽高。符号名要能在 SDK 资源表里查到（如 `arrow_up_and_down_square_portrait`、`slider_horizontal_2`、`globe_and_keyboard`），写别名会在编译期报 Unknown resource。
- **提示条要能退出。** 语音未配置提示条（K19）除整条可点去设置外，右侧有 × 回上一键盘形态；在键盘上直接打字（字母、数字、标点、空格、退格、回车、分词、大写）也会先 `exitNotice()` 再处理按键，避免提示条把键盘锁在一个出不去的形态里。
- **「符」按当前形态分流，返回链按形态保留。** 26 键的「符」进 26 键符号键盘（数字行 + 三行标点，底行 更多/返回/空格），「更多」才进完整符号列表，列表「返回」跳过符号键盘回 26 键；九宫格与数字九宫格的「符」直接进完整符号列表，列表「返回」不跳过、回进它之前的九宫格 / 数字九宫格。实现上 `fireKey` 查当前 `MODE` 分流，`setMode` 只在基础键盘（26 键 / 九宫格）切换时覆盖 `PREV_MODE`，`backToPrevMode` 允许回数字九宫格但永不回符号键盘（否则数字九宫格自己的「返回」会退不回去）。
- **九宫格左右列同宽、左列可滑、123 进数字九宫格。** 左标点列与右功能列都是 44dp（左列原先 30dp，比右列窄一截）；左列是一列可上下滑的列表（九宫格 7 个标点 `,。?!、：…`，数字键盘 12 个符号），底行「符」也按 44dp 宽，与左列左对齐、同宽。「123」不再进符号面板的数字页，而是切到 `MODE_NUMBER`：左列换成可上下滑的符号列（`% / - + = * , : ( ) # $`），中间 1–9，右列 删除 / `.` / `@`，底行 符 / 返回 / 0 / 空格 / ⏎——键位对齐安卓 `KeyboardLayout.numbers()`。
- **中英切换记形态。** 切英文时统一用 26 键并把当前中文形态记进 `ZH_MODE`，切回中文回到它：九宫格方案的用户按「中」还是回九宫格，不会被丢到 26 键。
- **删除键长按连删。** `model/KeyRepeat.ets`：按住 420ms 起连发、55ms 一次，抬手不补发。键帽同时在 `TouchType.Move` 里判位移，超过 20dp 当作滑动手势、这次按键作废——否则从键上起手滑数字键盘左列会顺手上屏一个符号（左列键传 `cursorDrag: false`，滑动留给列滚动）。
- **空格长按 350ms 进语音（2026-12-17，M6 收尾）。** `KeyCap` 的空格键（所有底行空格都走它）按下起一个 350ms 定时器（同长按气泡的 `LONG_PRESS_MS`），到点 `KeyFeedback.hold()`（只震不响）+ `ImeSession.openVoice()`——配好识别服务进语音面板，没配走 K19 提示条；`voiceHeld` 记下这次长按，抬手不再上屏空格。到点之前滑走（挪光标）会取消定时器，两个手势不冲突（鸿蒙挪光标是键上直接滑动，不需要长按）；组句中长按同样进语音，说完 commitVoiceText 走引擎替换组句。设计文档 voice-and-swipe.md 的「按住说话、滑到撤回/发送块松手」完整交互未做，进的是现有语音面板的简化模型。
- **直接滑动挪光标，上滑输入备选字符，长按再滑动才选气泡（2026-12-18）。** `KeyCap` 的 `TouchType.Move`：在键上往上一划（约 ±50° 扇形内、向上过 18vp）就是上滑输入——抬手经 `ImeSession.inputChoice` 上屏键面角标 / 顶部提示的备选字符（首排字母出数字，如 u→7；二三排字母出符号，如 v→`_`），不出键本身也不算挪光标；扇形内一挪就撤掉等着的长按定时器，够 18vp 时按键气泡改显备选字符，偏出扇形（横着走、往下、拐弯）这一笔上滑作废、落回挪光标判定（`flickChar()` 取 `hint` 优先、否则 `sub`，两者都空的键不做上滑输入）。另：`ROW3_HINTS` 的 v 原误写为 `–`（en dash），改为 `_`，与安卓 `BOTTOM_HINTS = "()-_:;/"` 一致。其余手势不变：长按到点（350ms）之前挪过 12vp 就进光标移动状态——按起手方向锁横轴或竖轴，每过 12vp（横）／18vp（竖）调一次 `ImeSession.moveCursor`（`InputClient.moveCursor`：1 上 / 2 下 / 3 左 / 4 右），这次按键与长按气泡都作废；长按气泡弹出后再滑才是选气泡里的字符。组字中不挪光标（`ImeSession.moveCursor` 里挡掉，拼音里的光标靠点拼音行挪）。原先的「按住横滑选字」（气泡字符跟着手指换、抬手上屏手指下的键）已按真机反馈去掉。
- **符号面板跟 Core 同源。** 分类与条目来自 `crates/qingjian-core/data/panel/catalog.tsv`（`tools/corpus/symbol_panel.py` 生成），原样拷一份到 `entry/src/main/resources/rawfile/panel/catalog.tsv`，`data/SymbolData.ets` 首次打开面板读一次并按行序分组（24 类、5297 项），读不到时退回内置兜底。网格每屏 4 行、上下滑看更多，底部分类条左右滑。
- **返回目标只认键盘。** `ImeSession.setMode` 只在进出 26 键 / 九宫格时更新 `PREV_MODE`，面板返回不会落到另一个面板上；从功能面板进「键盘高度」，完成后回键盘。
- **预览页。** `pages/PanelPreview.ets` 不接框架，直接按 272dp 挂各形态，真机截图校对布局用（`main_pages.json` 已注册，应用入口仍是设置首页 `pages/Index`）。
- **悬浮组字带与 42vp 候选条（2026-12-23 改，按优墨口径校正）。** 优墨默认「候选词注音 Off」、候选条只画候选词，编码行是面板顶部透明区里的 Floating 编码条（`above` 区只让窗口向上延伸，`avoidY` 与 `inputRegion` 都从编码条底 / 键盘本体起算）。青简照此改：候选条不再画逐字拼音标注，主题 `strip_cell` 恢复普通文本节点 + 译文，`strip` 内容 42vp；`StripPainter::paint_with(..., hide_preedit=true)` 去掉位图里的独立拼音行、清掉读音，`render_with_height` 把位图固定为 42vp × max(1, 字号档)、最小宽度铺满整块面板（`min_width`），根节点加裁剪并垂直居中（无译文时文字居中不留底部空档，位图包围盒不会被子节点译文/取整撑高，有译文与没译文始终等高，候选少时由条底色补满），与工具栏、提示条完全等高，译文不会被裁。组字串既不写进输入框也不占候选条：`Index.ets` 在面板顶部留一条 24vp 透明带 `PreeditBand`，把 `ImeState.PREEDIT` 画成贴着候选条上沿的顶部圆角拼音条，浮在应用上方；`PanelController.adjustFixedPanel` 里 `avoidY = bandPx`、输入热区与 `updateRegion` 从带底起算，所以键盘本体高度没增加、应用输入框也不会被顶起。
- **候选条一次按键只重建一次。** `StripRenderer` 把位图、命中区、条底色和兜底帧数据打成一个 `StripSnapshot` 写进 `ImeState.STRIP`，`CandidateBar` 只订阅这一个键。原先位图与 meta 分两次写，会出现「新位图配旧命中区」的中间帧；每次按键触发两轮重建，肉眼就是候选条闪烁。
- **工具栏是横向 `List`。** 定制工具超过一屏左右滑；首格「安全粘贴」是系统 `PasteButton`，授权成功后 `ImeSession.safePaste()` 读剪贴板、入历史、上屏，失败退回历史最近一条并提示开启完整体验模式。应用级输入法不能用普通按钮直接读剪贴板。
- **按键反馈。** `KeyFeedback` 用 `media.SoundPool` 复用两段随包短音效（`rawfile/key_tap.wav`、`key_delete.wav`），`vibrator.startVibration` 按震动档位振动；基础体验模式下系统禁用扬声器与振动，静默降级。开关在 A4 键盘页与 K16 功能面板。
- **大写键三态（2026-11-28 真机反馈六）。** `ImeState.SHIFT` 从布尔改成三态（`SHIFT_OFF` / `SHIFT_ONCE` / `SHIFT_LOCKED`，对齐安卓 `ShiftState`）。中文态点一下**锁定**连续大写——字母不再进拼音、直接连续上屏大写，再点一次解除（中文组句中大写另有含义，组字中不响应）；英文态点一下**单次**（上屏一个大写字母后自动熄掉），500ms 内点两下**锁定**（键面右上角补一个品牌色小点，与单次区分；计时是抬手到抬手，安卓 350ms 真机上第二击常被判「隔久了」，鸿蒙放宽到 500ms），锁定后再点解除。键面字母中文一律大写；英文跟着大写键走（亮着大写、灭了小写）。长按气泡显式选的小写不受大写键影响（`inputChar(text, true)`）。中英切换与 `resetSession` 都把大写键归零。
- **打字与面板的性能（2026-11-28 真机反馈六）。** 四处热点：
  ① 符号 / 表情面板的大分类（数学字母 1022、拉丁字母 706、人物 385 条）原来 `ForEach` 一次把整类格子全建出来，开面板与切分类都卡死 UI——网格改 `LazyForEach` + `model/GridSource.ets`（IDataSource 只建滚进视野的格子），换分类 `source.set()` 整体替换，本 SDK 的 `IDataSource` 方法名是 `registerDataChangeListener` / `unregisterDataChangeListener`（不是官方文档的 `registerDataListener`）。
  ② `ImeState.applyFrame` 一帧十来个键全写 `AppStorage.setOrCreate`，值没变也会惊动订阅组件——加了 `setString / setNumber / setBool / setStringArray` 守卫（数组逐项比对），没变不写。
  ③ 入口页原来订阅整份候选数组（每键换新实例 → 整页含键盘每键重建一遍），改订阅新的布尔 `ImeState.HAS_CANDIDATES`；`CandidateBar` 的完整候选（长按气泡用）也从 `@StorageLink` 改成按需读 `AppStorage`。
  ④ `PanelController.fullAccess()` 的 `getSecurityMode()` 是跨进程调用，按键反馈每键查一次——改成 `onCreate` / `inputStart` 时查一次缓存。
- **OpenHarmony 输入框架的方向词与直觉相反（2026-11-28 真机反馈七）。** `InputClient` 的 `deleteForward` 删**光标前**的文本、`getForward` 取**光标前**的文本，`deleteBackward` / `getBackward` 是**光标后**（见 OpenHarmony 4.0 changelog 对 `deleteForwardSync` 等同步接口的说明；`moveCursor` 的 3 = CURSOR_LEFT 正常）。`ImeSession.backspace` 组句外删字走 `deleteForward(1)` 是对的；成对符号补对后的退格（`deletePairIfMatching`）与右半边跳过（`skipCloser`）最初按「Forward = 光标后」写反了，已按官方语义纠正。
- **物理键盘按键链路（2026-12-17，M7.1）。** `PanelController` 挂 `KeyboardDelegate.on('keyEvent')`（true 消费 / false 冒泡），映射与执行在 `model/PhysicalKeys.ets`，键 → 动作对照表见 docs/plan/ohos-core.md M7.1；动作全走 `ImeSession`，软键盘候选条照常刷。方向键 / 翻页 / Delete 暂放行，M7.2 候选窗浮层就绪后接高亮移动与翻页；Shift 单击切中英，字母大小写看物理 `shiftKey / capsLock`，不碰软键盘大写键。**桌面形态**（`model/PhysicalDevice.ets` 检测实体键盘，状态在 `ImeState.PHYS_KB`）：接上软键盘不弹（`keyboardShow` 跳过）、插上时收起、拔掉有会话才弹回；面板窗口保留不销毁。

## 与已有文档的关系

- 控件口径（行高、分段、开关、脚注写法）以 `docs/design/settings.md` 为准，本文只写鸿蒙端差异。
- 候选窗的取舍（生词橙、译文策略、矩阵规则）以 `docs/design/candidate-ui.md` 为准。
- 语音面板与滑动手势见 `docs/design/voice-and-swipe.md`；本文未出图的两屏按它落地。

## 待办与取舍

- **表情数据**：真机 0.3.4 预览版没打包表情目录，面板是空的（颜文字有数据）。ArkTS 壳现在内置了一份演示表情（`data/EmojiData.ets`，6 个小类），表情目录接上后换成真实数据，并复核列宽与行高。
- **符号目录的副本**：`rawfile/panel/catalog.tsv` 是 `crates/qingjian-core/data/panel/catalog.tsv` 的手工拷贝（Rust NAPI 还没接，ArkTS 侧只能打包数据）。改了 Core 的目录要重新拷一份；接上 NAPI 后改成调 `panelCatalog()`，这份副本就可以删掉。
- **语音面板**：要先配服务，真机只能截到「未配置」提示条（K19）。配好服务后要补截语音面板，并替换 `k19` 之外的缺图。
- **左手布局**：目前只确认了符号面板的竖排分类（K6）；双拼键位图上的声韵母角标与左手布局无关，是双拼方案自带。左手布局对字母区的影响要单独截一张再定。
- **深色键盘**：没有真机深色截图，`--board/--key` 一组值是按 `AppColors` 推的，落地后校对。
- **键盘输入面**：第一期 ArkUI 画，规则来自 Rust；roadmap Phase 5「输入面统一到 Rust」后换位图，布局不变。
- **投影性能**：桌面候选窗带投影，浮层用预画九宫格阴影，不做三遍模糊。
- **共享沙箱（文件中转站）**：设置应用与输入法扩展不同沙箱，共享目录只负责传递数据、不承担功能实现。词库导入走 `incoming/`；主应用的设置改动、导出 / 清空学习数据 / 删词库 / 生词本查询与改动写成 `main-to-ime.json`（设置补丁 + 命令队列），扩展消费后执行引擎与数据操作，把设置快照、统计 / 生词本 / 词库、导出结果写回 `ime-to-main.json`（导出文件放 `export/`）。主应用不再直接读扩展数据目录；`dataGroupId` 未批下来时中转不可用，界面提示降级。
- **主应用设置补齐**：状态卡用系统 `inputMethod.getCurrentInputMethod` / `getInputMethodsSync(true)` 判当前与启用状态，已启用弹 `InputMethodListDialog` 切换，未启用打开系统输入法设置；学习语言在主页面弹单选；新增剪贴板设置页（条数档位来自内核 `setting_choices`，清空历史写命令给扩展）；数据页导出 / 备份 / 恢复 / 清空 / 详细日志与词库删除均按上面的中转规则走。
- **备份与恢复**：`ImeBackup` 在扩展里把学习数据 / 词库 / 下载资源 / 完整数据（含设置，不含剪贴板）打成 zip，内含 `manifest.json` 与逐文件 SHA-256，放在共享目录 `backup/`；恢复时解压校验后覆盖并重建引擎。数据页四个备份范围各自单独入口，完整备份走 `full`；恢复同时支持备份 zip 与旧版逐个导出的学习数据文件。
- **字体**：鸿蒙系统字体清单需在 Rust 侧新建（仿 `fonts/android.rs`），COLRv1/sbix 彩色 emoji 要实测。
- **剪贴板来源**：不读系统剪贴板内容（不需要 `ohos.permission.READ_PASTEBOARD`）；输入法能看到输入框全文与选区，`ClipboardWatcher` 订阅系统剪贴板 `update` 通知（只通知变化不读内容），结合 `KeyboardDelegate` 的 `textChange / selectionChange` 反推用户刚复制 / 剪切的文字并写入 `qingjian-clipboard` 历史（详见 `notes/harmony.md` 2026-12-26）。工具栏安全粘贴仍走 PasteButton 临时授权读系统剪贴板。
- **设置与状态刷新**：`ImeState.REVISION` 是 AppStorage 里的修订号，设置写盘、共享快照到达、跨进程 `settings_changed / state_changed` 广播都会 `bumpRevision()`；首页、输入统计、生词本与各设置子页用 `@StorageProp(REVISION) @Watch` 重读自己的数据，不再依赖切页重建组件。主应用前台还有 1.5s 对比快照时间戳的兜底轮询。
- **设置应用二级页**：入口页做了 A1 首页 / A7 生词本 / A2 设置主页三 tab；A3–A6、A8–A10、A12 与剪贴板页经 `SettingsNav` 复用扩展同一套组件（A11 语音识别页已由 `NetworkSettings` 提供，A13 隐私政策页由 `PrivacyPage` 提供；云端大模型与云端翻译已下线，设置页不再有「联网服务」分组）。主应用与扩展共用 `SettingsNav`，扩展里 `allowImport=false` 隐藏导入词库；通讯录功能已从鸿蒙壳删除。
