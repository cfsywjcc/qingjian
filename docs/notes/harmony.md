# Harmony 工程记录

鸿蒙端（`apps/ohos`）怎么接到框架与 Rust 内核、踩过的坑。设计见 [design/harmony-ui.md](../design/harmony-ui.md)，任务规划见 [plan/ohos-core.md](../plan/ohos-core.md)。
对应安卓端各功能怎么接 Core 的记录是 [notes/android.md](android.md)，本文件同它的角色，按时间追加。

## 2026-12-27 从别的输入法切回青简后输入方式面板混着上一个输入法的条目（真机复现，已修）

- **现象**：从其它输入法切回青简后，系统输入方式面板只展示青简配置里的一部分（中文 / 英文），其余条目仍是上一个输入法的；点那些条目会切回上一个输入法，有概率复现。
- **根因（两层）**：系统按「切换输入法」拉起扩展时，IMF `StartSwitch` 走 `GetValidSubtype(空 subName)`，把回调子类型的 `id/name` 写成字面量 `"undefined"`，`ime_cfg` 的 `currentSubName` 也留空，等输入法自己补报一个具体子类型（小艺就是这么做的：`OnSetSubtype` 收到 undefined 立刻 `switchCurrentInputMethodSubtype("InputZhService")`，随后系统再发一条带真实 `subtypeId` 的 `onInputMethodChange`）。上一版的 `ensureBound` 用 `getCurrentInputMethodSubtype().id` 判断是否已绑——IMF `ImeInfoInquirer::GetCurrentSubtype` 在 cfg 里找不到 `currentSubName` 时会回退返回 `subProps[0]`（id 是 `pinyin26`），于是青简误判「已绑定」，从不调 `switchCurrentInputMethodSubtype`。这是第一层，补上立刻补报后仍**有概率**复现：场景板（`com.ohos.sceneboard` `InputMethodPanelViewModel`）收到 undefined 这条 `onInputMethodChange` 时，因为方法名变了走 `MethodChange`，随后 `initLanguageList` 读到的还是上一个输入法（小艺）的列表（4 组）；紧接着它会按「语言变了」(`isInputMethodSubtypeEqual left != right` → `LanguageChange`) 调 `updateSubtypeIcon` / `getDefaultLanguageMode` 并于异步列表重建（`getInputMethods → listInputMethodSubtype → dealInputMethod`）交错。**关键在 `GetValidSubtype` 只改 id/name，其余字段（label/locale/language/mode）取配置第一条**：青简原第一条是中文 `pinyin26`，empty 子类型是中文，`LanguageChange` 分支会去逐项改旧列表并触发 `getDefaultLanguageMode`/`add language item`（把青简 6 条追加进旧列表、标题被改成英文 26 键），等真正的列表回调 `dealInputMethod` 回来时全部匹配已有项、不再走 `add language item`/`parseLanguageList` 重建，面板就留着「小艺旧条目 + 青简几条」的混合列表；点旧条目即切回小艺。小艺→讯飞从复现不了，是因为讯飞配置第一条就是英文（`InputMethodExtUSAbility`，locale en-US）：场景板收到的是英文 undefined 子类型，不会走上面那串中文改列表分支。另外我们的补报时刻也会和场景板这条异步链抢时间（onCreate 同步拨 / 定时 12ms / 150ms 都试过，hvigor 装机多轮各有 1/3~5/6 失败，且场景板内部两条异步链本身也有竞态——日志里 `add language item` 跑到 `Succeeded in listing inputMethodSubtype` 前面的轮次就会坏）。
- **修**：
  1. `resources/base/profile/input_method_config.json` 与 `ImeSubtype.SUBTYPES` 把 `english26`（en-US）挪到**第一条**（其余顺序不变；`mode` 按方案区分 `lower/double/wubi/zhuyin`，与系统按 locale 推导 language 一致）。这样切换时场景板收到的 undefined 子类型是英文，走的分支不再改上一个输入法的列表，列表重建稳定完成。
  2. `ImeSubtype.ets`：用 `bound` 标志判断是否真的绑到具体子类型（`setSubtype` 收到有效 id 才置真，不再信 `getCurrentInputMethodSubtype()` 的回退值）；`onSystemSubtype` 收到空 / `"undefined"` 置假并**立刻** `bindUnbound()` 补报当前方案 / 英文子类型（对齐小艺）；`ensureBound` 看 `bound`，拨不动仍记 `pendingSubtype` 给 `flushPending` / `syncEngine`；`report` 对 `pending` 中同一 id 去重。`InputMethodService.onCreate` 不再需要任何延时补报。
- **真机验证**（设备 `3QC0225624000484`，hvigor 构建 + `hdc install -r`）：按用户路径循环 12 轮——`ime -s 小艺` → 杀掉青简进程造冷启动 → 点开小艺输入方式面板关闭 → 开输入法列表点青简RQ → 再开输入方式面板 dumpLayout，12/12 面板 7 行全是青简（`英文 26 键` / 中文组 `拼音 26 键×2、双拼、五笔 86` / `注音大千` / `日语罗马音`，选中项 `拼音 26 键`），无小艺条目；另测青简→讯飞→青简、讯飞面板 2 项正常。hilog 可见 `subtype unbound, bind now` → `switch subtype: com.rqxjqr.zhenjian|pinyin26`，场景板 `left:{id:"undefined",label:"英文 26 键",locale:"en-US",language:"english"}`。

## 2026-12-27 常驻状态栏位置唤起重置（代码已修，待真机验）

- **现象**：PC 形态下拖动常驻状态栏，每次重新唤起输入法（换输入框 / 收键盘再点）都回到右下角初始位置，位置存不住。
- **根因**：`ImePrefs.putSync` 只写内存，原来落盘调的是异步 `flush()`；而 `ImePrefs.reload()` 会
  `removePreferencesFromCacheSync` 后重开重读盘。位置写完后本端 `onSettingsPersisted` 50 ms 后广播设置变更，
  扩展订阅同一事件收到回声就 `reload()`，加上每次 `inputStart` 的 `syncEngine()` 也 `reload()`——异步 flush
  还没落盘就先清了缓存，刚写的位置被旧盘值盖掉，下一次 `syncStatusBar → statusDefaultPos` 读不到就落回默认右下角。
  悬浮键盘 `floatPos` 同一写法同一风险。
- **修**：`ImePrefs` 落盘统一走 `flushSync()`（`flushStore`，失败退回异步 flush，记 `dirty`）；`reload()` 丢缓存前
  若 `dirty` 先同步刷盘，之后重读不会丢刚写的值。`statusBarPos` / `floatPos` 改走 `setInternal`（不触发设置广播 /
  修订号，省掉拖完松手触发的一整轮 `reload + syncEngine + publishState`）。`PanelController` 加
  `statusPosDragged`：本进程拖过而盘上读不到时按内存 `statusX/Y`（再 clamp）恢复，不弹回默认落点。
- **状态栏初始位置抬高一个身位**：默认落点底边再减去一个状态栏自身高度（`STATUS_H_VP`），避开 2in1 底部系统任务栏
  （原来贴右下角会被任务栏挡住）；用户拖过的存盘位置不受影响。
- **桌面候选窗不跟随光标**：`cursorContextChange` 回调原来只在 `desktopMode && panelShow` 时 `moveDesktop()`；
  `panelShow` 靠异步 show/hide 回调翻，连续上屏再输入时可能滞后为 false，光标变了也不重贴。改成桌面形态就无条件
  跟随（对齐参考工程 `KeyboardController` 的 cursor 回调直接 `MovePosition`）；另在 `syncDesktopSize()` resize 完成后
  补一次 `moveDesktop()`，候选行数 / 拼音行变化后也重新贴回光标。
- **打拼音时候选窗「飘走」、上屏又回来**：`moveDesktop` 原来「光标下方放得下就放下方，放不下翻上方」，判据用当前
  窗口高 `h`。桌面候选窗固定 9 行很高，而打拼音时多一条拼音行（窗口更高）、上屏后又变矮——光标在临界位置附近时，
  打拼音窗口变高就翻到光标上方、上屏变矮又翻回下方，如此循环，看着像飘走/忽上忽下。改成**按光标上下剩余空间选边**
  （`spaceAbove > spaceBelow` 就贴光标上方，否则贴下方），判据与窗口高无关；贴边时锚定光标顶 / 底（上边 `cursorTop
  - margin - h`、下边 `cursorY + margin`），窗口高度变化只朝远离光标一侧伸缩，边不动；最后只做屏幕内夹紧（上方
  不够贴顶 `y = 0`、下方不够贴底 `maxY`），不再出现临界翻边。

## 2026-12-26 剪贴板稳定记录 + 状态实时刷新（代码完成，待真机验）

- **剪贴板不再靠读系统剪贴板**：原来只在打开剪贴板面板 / 安全粘贴时调 `pasteboard.getData()`，普通输入框里剪切、复制根本不会记录，且 `getData` 从 API 12 起要受限权限 `READ_PASTEBOARD`，时灵时不灵。现在不需要权限：输入法本来就能看到输入框全文和选区——`ClipboardWatcher`（`inputmethod/model/ClipboardWatcher.ets`）在扩展 `onCreate` 订阅 `pasteboard.on('update')`（只通知剪贴板变了，不读内容），在 `PanelController.registerListeners` 里挂 `KeyboardDelegate.on('textChange')` 与 `on('selectionChange')`，`inputStart` 用 `InputClient.getTextIndexAtCursorSync / getForwardSync / getBackwardSync` 拉当前全文与光标位置（注意 SDK 的 Forward 指光标前、Backward 指光标后）。剪贴板 update 后延迟 90ms 判定：正文刚变短→取新旧文最长公共前后缀之间被删掉的那段（剪切，600ms 窗口内且与 update 时刻相邻才算，避免把删除键误记成剪切）；否则取当前选区切片（复制）；选区被立即收起时用 600ms 内最近一次非空选区文字兜底。同一段文字 1s 内只记一次；同一选区记过之后只要选区没变，后续无关的 update 不再重复记它（`recordedSelStart/End/Text`，选区变化时清空）；从剪贴板 / 常用语面板点「复制」自己 `setData` 时 `suppressOwnWrite` 吞掉下一次 update（最长 2s，不看固定短窗口），`ImeSession.addClip` 调 `noteOwnAdd` 同步去重状态。内核 `ClipboardHistory::add` 本身同文置顶不产生重复条目。旧 `ImeSession.syncPasteboard()` 已删，`openClipboard` 只重读 `ClipboardStore`；安全粘贴仍走 PasteButton 临时授权读剪贴板。
- **状态刷新统一走修订号**：新增 `ImeState.REVISION`（AppStorage 数值）。`ImePrefs.flush()`（写设置）、`applySnapshot`（远端设置快照真的变了）、扩展 `ImeTransfer` 写完 `ime-to-main.json` 都会推它；新增公共事件 `qingjian.state_changed`（扩展写完快照广播），主应用 `ImeSession` 订阅后 `bumpRevision()`。`ImeSession.syncEngine()` 在非扩展进程不再因 `ImeEngine.ready()` 为假直接 return——改为 `hydrateSettings + reload + loadIntoStorage + Palette.refresh + bumpRevision`（原来主应用收到设置广播等于没处理，设置子页只能切页重建才刷新）。`ImeTransfer.hydrateSettings` 先比 JSON 快照，设置没变就不整份回写 prefs（快照每次上屏/停键盘都会重写，避免无谓写盘和惊动界面）。`applyFrame` 有 `commit` 且非同步帧时 `ImeDataSync.publishStateSoon()`，打字停顿约 400ms 后统计就推给主应用。
- **页面订阅**：首页 `SettingsHome`、输入统计 `StatsSettingsPage`、`VocabView`、`SettingsNav` 与 输入 / 键盘 / 外观 / 手写 / 快捷键 / 语音 / 词库 / 剪贴板 各子页都加 `@StorageProp(ImeState.REVISION) @Watch` 重读本地状态；`SettingsHome` 前台每 1.5s 对比 `ime-to-main.json` 的 `at` 兜底广播丢失，`pollSnapshot` 看到新快照也 `bumpRevision()`。
- **键盘面板改设置后切回主应用不刷新（2026-12-26 晚）**：主页 `onPageShow` / 快照轮询看到新 `state.at` / 快照轮询命中时先 `syncFromSnapshot()` 再 `refresh()`；`syncFromSnapshot` 在共享 prefs 可用时改为 `ImePrefs.reload() + loadIntoStorage + Palette.refresh`（同一份 prefs 以盘上为准，不用可能滞后的快照反向覆盖），没有共享 prefs 才 `hydrateSettings()` 应用快照（`hydrateSettings` 开头 `ImePrefs.shared` 直接跳过）。主应用 `STATE_EVENT` 同样区分共享/非共享两条路，`SETTINGS_EVENT` 仍只重读 prefs。
- **@Builder 按值传参不刷新（2026-12-26 晚定位）**：设置主页各行的值（输入方案 / 键盘高度 / 外观主题 / 学习语言 / 剪贴板 / 关于）走 `navRow(new SettingsRow(...))` 这种带值参数的 `@Builder`，ArkUI 对按值传参的 Builder 不会随状态变化重建节点——所以改完设置主页仍显示旧值，要切 tab 重建页面才更新；输入统计页的 `bigStat / qualityCell / valueRow / vocabLevelRow`、外观页 `themeCard` 同样。现全部改成 `@Component + @Prop`（`HomeSettingsRow`、`StatsBigValue`、`StatsQualityCell`、`StatsValueRow`、`StatsVocabLevelRow`；外观主题卡直接内联到 ForEach，`palettes` 改 `@State`）。语音识别行保留但行尾不再显示「未配置」。
- **状态刷新回归修复（2026-12-26 晚）**：`ImePrefs.flush()` 改为先写共享目录请求（`onPersist → publishSettings`）再 `bumpRevision()`，`publishSettings/sendCommand` 的 `seq` 取 `max(now, 旧请求 seq+1, 快照 seq+1)` 严格递增（同毫秒连改不撞号）；`hydrateSettings()` 只在启动与主应用收到 `STATE_EVENT` 时执行，不再放进每次页面 `refresh()`（以前刷新时先 hydrate 旧快照，把本端刚写的设置盖回旧值，表现为输入方案 / 键盘高度 / 学习语言 / 主题切换后不刷新，要切页或切 tab 才变）。主应用 `SETTINGS_EVENT` 只 `reload prefs + loadIntoStorage + Palette.refresh`，不再 hydrate；扩展侧改设置（键盘面板设置页）无待消费请求时立刻 `publishState()` 写新快照给主应用；扩展 `consume()` 后照旧写快照。首页去掉「语音识别」行（主应用拿不到扩展的 `voiceLocalReady`，恒显示未配置），主题名用 `themeDisplayName()`（引擎中文名，兜底内置中文表）修掉非首主题显示英文 id。
- **全键盘数字与本地粘贴修复**：数字键统一走 `ImeSession.inputDigit`（注入与本地兜底共用）：无组句直接上屏数字并 `punctuate` 记直通（`3.` 保持半角）；组句中 1–9 仅当前页确有该格候选才选（越界 / 0 / 已在直输段则接进组句，如 `gpt6` / `foo1`），注音与算式模式仍进引擎。修掉数字首按被 `inputChar` 塞成拼音组句、第二次按 1 误选上屏而 2–9 无反应、0 只能不断接进组句的问题。本地模式 Ctrl+V 不再发 `ExtendAction.PASTE`（目标输入框需要 `READ_PASTEBOARD`，普通应用拿不到），改调 `ImeSession.safePaste()`：可读系统剪贴板就贴当前内容，读不到退回剪贴板历史最近一条（复制内容由 `ClipboardWatcher` 记录）。
- **权限**：`ohos.permission.READ_PASTEBOARD` 仍不声明、不申请；`module.json5` 未改。

## 2026-12-24 输入方案声明成系统子类型（系统设置里选输入方式，代码完成，待真机验）

- **两份声明，一处对照**：`resources/base/profile/input_method_config.json` 里每条 subtype 的 `id` 直接就是方案 id
  （`pinyin26` / `shuangpin` / `wubi86` / `zhuyin` / `japanese` / `english26`），`label` 与 `icon` 分别指向
  `string.json` 的 `subtype_*` 与 `media/subtype_*.png`。ArkTS 侧的对照表在 `inputmethod/model/ImeSubtype.ets`
  （id / locale 要跟 JSON 一致，改一处要改两处；`language` 不写在 profile 里，由系统按 locale 推导，见下条）。
  系统按 `icon` 字段取，没写 icon 的那条只会显示应用图标。
  九宫格拼音（`pinyin9`）**不**声明成子类型：只在面板里选，系统「输入方式」列表里没有这一条；`ImeSubtype.SUBTYPES`
  里也去掉了它，键盘里选九键时 `report` 查不到定义就不回拨系统（系统那项保持不动）。
- **图标是纯 alpha 字形，不带底色块**（2026-12-24 真机返工）：系统渲染子类型图标只读 alpha——把不透明区域整体
  涂成单色，**浅色模式涂黑、深色模式涂白**，RGB 颜色不用、透明区域不画。第一版画的是 144px 品牌绿圆角方块 + 白字，
  整张图 alpha 全满，真机上显示成**一块纯黑**，字形全看不出；小艺的 `ic_service_*.png` 就是 RGB 全 0、只有 alpha 的
  80×80 图（圆角方块实心、字形挖空透明），所以正常。现在改成跟小艺同规格：**80×80、透明底、只有字形本身有 alpha**
  （`拼` / `双` / `五` / `注` / `あ` / `En`），不再画方块底；字号按墨迹包围盒自动缩放，各张字形的视觉大小对齐
  （墨迹占 74px 见方居中）。
- **回调不是扩展的生命周期方法**：`InputMethodExtensionAbility` 到 26.0.0 SDK 也只有 `onCreate` / `onDestroy`，
  系统换子类型走的是 `inputMethodEngine.getInputMethodAbility().on('setSubtype', cb)`，回调里是
  `InputMethodSubtype`（只有 `id` 等字段，没有方案语义）。原来这里只按 `id !== 'english'` 拨中英状态，
  现在整体交给 `ImeSubtype.onSystemSubtype`。
- **回声必须吃掉**：输入法自己调 `inputMethod.switchCurrentInputMethodSubtype` 之后，系统会把同一个子类型再发回来
  一次；照着重放 `selectScheme` 会把正在组的句子原样上屏、候选清空。`ImeSubtype` 记 `pending`（刚报上去的）
  与 `current`（已知的系统当前项），回声只记账不落方案，同项也不重复拨。
- **英文那条只切语言**：`english26` 的 `scheme` 留空，落到 `ImeSession.toggleChinese` 而不是 `selectScheme`——
  同键盘上的中英键。否则「英文 → 中文」会把用户存的双拼 / 五笔顶成拼音 26。升级上来的用户系统里可能还存着
  老 id（`chinesePinyin` / `english`），同样只认语言不认方案。
- **主应用拨不动系统**：`switchCurrentInputMethodSubtype` 要求调用方是当前输入法，设置应用（EntryAbility 进程）
  里切方案会失败。失败时把方案记进 prefs 的 `pendingSubtype`，扩展下次 `inputStart`（`ImeSession.syncEngine`
  里 `ImeEngine.extension` 分支）`flushPending` 补报一次；两端都订阅了 `qingjian.settings_changed`，
  扩展活着时这一步是即时的。
- **待真机验**：系统设置「输入方式」是否按 `label` 各自列一行并取到图标、切完方案后键盘里 K14 的对勾是否跟着走。

## 2026-12-24 切到青简后有概率切回上一个输入法（真机反馈，代码已修，待复验）

- **现象**：切到青简后，系统「输入方式」列表里只有英文那条是 `input_method_config.json` 的配置，其余条目仍是上一个
  输入法的；点那些条目直接切回上一个输入法，且是「有概率」复现。
- **根因 1（主因，代码遗漏）**：`switchCurrentInputMethodSubtype(target)` 在系统侧（OpenHarmony `inputmethod_imf`
  的 `js_input_method.cpp`）**只读 `target.name` 与 `target.id`**，然后按 `SwitchInputMethod(CURRENT_IME, name, id)`
  执行——`name` 是目标输入法的**包名**，`id` 是子类型 id，`locale`/`language`/`label` 都不参与匹配。原来
  `ImeSubtype.imeName()` 抄 `getCurrentInputMethodSubtype().name`，在切换瞬间（或主应用进程里）它可能还是上一个
  输入法的包名，拼上我们的 `id` 去拨，系统就按 `name` 切回上一个输入法；撞不撞得上时间窗是随机的，所以有概率。
  现在改为 `bundleManager.getBundleInfoForSelfSync(GET_BUNDLE_INFO_DEFAULT).name` 取自己的包名（读不到退回
  `$r('app.media.foreground').bundleName`），并在 `switchTo` 拨之前先确认 `getCurrentInputMethod().name` 就是自己，
  否则只记 `pendingSubtype` 留给扩展补报；同时加 hilog 打 `switch subtype: <self>|<id>` 与
  `not current ime, defer subtype` 便于真机定位。
- **根因 2（叠加，系统缓存）**：IMF 服务的 `FullImeInfoManager` 按 `userId + bundleName` 缓存子类型列表，
  每小时才全量刷新一次，安装/更新/卸载、Bundle 扫描完成等事件才即时更新；查子类型先查缓存，缓存里没有对应
  `subName` 才回退读 profile，于是会出现「新 profile 的一条 + 缓存里的旧条目」这种混合列表。当前工作区把
  `bundleName` 从 `com.rqxjqr.qingjian` 改成了 `com.rqxjqr.zhenjian` 且 `versionCode` 没变、配置又从 2 条扩成
  6 条，设备上若还留着旧包/旧缓存就会撞上。真机复验前先卸载旧包（含旧包名）、重启或重新启用输入法，
  用 `hdc shell ime -g` / `-l` 核对当前 IME 与列表。
- **根因 3（配置规范）**：`input_method_config.json` 的官方格式只有 `id / label / icon / locale / mode`，
  已删掉多余的 `language` 字段。系统对新 IME 路径根本不读 `subtype.language`，而是由 `locale` 经
  `CovertToLanguage` 推导（`zh-CN/zh-TW → chinese`、`en-US → english`、`ja-JP → ja`）；`ImeSubtype.SUBTYPES`
  里的 `language` 只是内部对照表，已把 `japanese` 那条改成 `ja` 与系统推导一致。
- **回调过滤**：`PanelController` 的 `setSubtype` 现把 `subtype.name` 一并传给 `ImeSubtype.onSystemSubtype`，
  非空、不是字面量 `"undefined"` 且不是自己包名的回调直接忽略，避免切换竞态时把上一个输入法的子类型落到我们的方案上。
- **真机日志补充（2026-12-24 19:57 抓包）**：系统按「切换输入法」拉起扩展时打的是
  `OnSetSubtype,subtypeId: undefined`，且整个启动过程没有 `switch subtype:` 日志——说明这次并不是我们回拨
  把输入法切回去的，而是**系统压根没给青简绑具体子类型**（`InputMethodSystemAbility::GetValidSubtype`
  在 `subName` 为空时把 `subProp.id/name` 都写成字面量 `"undefined"` 发回来）。所以：
  ① `onSystemSubtype` 不能把 `"undefined"` 当外家包名拦掉，遇到它只清 `current` 返回；
  ② 新增 `ImeSubtype.ensureBound(chinese)`，在 `ImeSession.syncEngine()` 的扩展分支里（`flushPending()` 之后）
     检查 `getCurrentInputMethodSubtype().id` 为空或 `"undefined"` 时主动 `reportLanguage` 补报一个自己的子类型
     （中文方案若未声明成子类型如九键，回退 `pinyin26`），让系统 `ime_cfg.json` 的 `currentSubName`
     与「输入方式」列表对齐到青简。这条日志也说明此前 `imeName()` 的竞态是真实隐患但不是本次现象的直接触发。

## 2026-12-17 M7.2 桌面候选窗浮层（代码完成，待真机验）

- **面板复用与 FLAG_CANDIDATE**：单个输入法只能建一个 SOFT_KEYBOARD 面板、面板不支持子窗，桌面候选窗复用同一个
  面板：`changeFlag(FLAG_CANDIDATE)` + `resize(位图尺寸)` + `moveTo(光标处)`。PanelFlag 实查（26.0.0 SDK）：
  FLG_FIXED=0、FLG_FLOATING=1、FLAG_CANDIDATE=2（since 15）——候选窗样式、显隐完全由输入法控制，参考工程传的 2
  就是它。compatibleSdkVersion 15，正好可用。回软键盘 `changeFlag(FLG_FIXED)` + `applyKeyboardScale()`。
- **浮层的收起不是「键盘收起」**：组字与候选都空时 `hideDesktop()` 自己收浮层，但面板 hide 回调里的 resetHook
  （丢组句、断上文、落盘）要跳过一次（`desktopHideGuard`）——组句上文断了，云联想的句级上文就没了。inputStop /
  拔键盘才是真收起，照旧作废组字。
- **渲染走同一个 StripPainter**：`paint_desktop` 用同一份 `content.rows` 按页切片（`strip::desktop::desktop_frame`：
  页内重编号 1–9、页码 footer、翻页旗标、高亮折算页内下标），候选条与桌面窗共用 `last` 位图与 `copy_pixels`，
  不建第二个 Renderer、不重复加载字体。`DesktopMeta.hits` 的 candidate 在 Rust 侧折算成整份列表的绝对下标，
  ArkTS 点了直接 `selectCandidate`，页偏移不过壳。命中区带 HitTarget::Page（翻页箭头）的在 StripHit::new 里过滤掉，
  翻页全走键盘。整窗可见的候选照常记生词本（`qj_render_candidates` 里 note_displayed）。
- **按键的 UP 成对消费**：方向键 / 翻页键的 DOWN 是否消费要看当时状态（有没有候选列表、组字中），UP 记在
  `PhysicalKeys.heldKeys` 里成对消费，不把应用的按键抬起吞掉；字母数字这类 DOWN 恒消费的键仍走 `ours()` 静态表。
- **emoji 候选的彩色字形**：渲染器画不出 COLRv1，词的位置上只画全角空格占位，桌面浮层原来没接壳补绘的路。
  现在 `Rendered` 带 `words`（每个候选词文字的矩形 + 字号点，`Builder` 在绑定 `text` 的节点上记、排版后取矩形），
  `DesktopMeta.emoji` 由下标换成 `EmojiCell`（绝对下标、原文、矩形、字号），`DesktopCandidates` 按矩形叠 Text
  补画；字号是点（= vp），矩形是位图像素，除 density 得 vp。补画的字 `hitTestBehavior(None)`，不挡位图上的点击。
- **改共享 crate 不重编 .so**：entry 的 CMakeLists 原来用 `OUTPUT + DEPENDS` 只列 `apps/ohos/core` 的源码，
  改 `crates/qingjian-shell` / `qingjian-render` 时 cargo 不跑，HAP 里还是旧 `.so`（第一次改完 emoji 补画「没生效」
  就是它：新 ArkTS 拿到旧 JSON 的 `emoji: number[]`，`cell.text` 是 undefined）。现在改成每次构建都调 cargo 的
  `add_custom_target`，由 cargo 的依赖图决定重编，没变化时几百毫秒。
- **桌面候选窗的 Image 也要 `syncLoad(true)`**：每次按键都换一张新 PixelMap，Image 缺省异步加载，换源那一帧
  还画旧位图，而补画的 emoji（Text）已经是新帧的——看着就是「候选词变了、显示没刷新」「第二个候选对不上」，
  点击用的命中区也已经是新的，于是点上屏的词和看到的词不一致。同候选条（见上文「候选条闪烁」）的修法。
  ForEach 的键带上候选下标 + 文字 + 坐标，同一个下标换了 emoji 或换页挪了位置时也会重建。
- **切换输入法时软键盘与状态栏一起冒出来**（2026-12-17，真机已验）：两个原因叠在一起——
  ① `inputStart` 常常早于 `createPanel`，`enterDesktop()` 因为 `panel === undefined` 直接 return，形态没记下来；
  ② 面板建窗时写死 `FLAG_FIXED`，系统在 inputStart 时按软键盘几何（`[0 1439 3120 641]`）把它弹出来，
  之后热切 `FLAG_CANDIDATE` / resize 都改不动窗口几何。于是窗口停在底边键盘大小，页面按 `PHYS_KB` 画
  `DesktopCandidates`，「常驻状态栏 + 一块键盘大小的窗里画着候选浮层」。
  现在照参考工程 inputMethod-ohos：建窗时 `deviceType === '2in1' || PhysicalDevice.isConnected()` 就
  **直接建成 `FLAG_CANDIDATE`**（并置 `desktopMode`、按候选窗缺省尺寸 resize）；面板建好后补一次形态
  （有会话 + 实体键盘 → `enterDesktop`，否则 `exitDesktop` 回软键盘并 `show`）；`enterDesktop` 里先 hide
  再切 flag / resize，`desktopMode` 在 `panel === undefined` 时也先记下；面板 `on('show')` 兜底：桌面形态下
  没内容立刻 hide（guard 住，不算真收键盘），有内容按位图尺寸与光标位置重贴。`inputStart` / `keyboardShow`
  在没有实体键盘时补 `exitDesktop`，2in1 没接键盘仍走软键盘。
- **上屏后的联想词选不中**：数字键选候选原来只看 `ImeState.hasComposition()`，而联想词是上屏之后才出现的
  （这时没有组字），按 1–9 只会把数字打进组字。现在桌面候选窗里有候选（`PhysicalKeys.hasDesktopCandidates()`）
  也允许数字选词，当前页越界仍照常上数字。另外竖排候选的命中区原来只有「序号 + 词」那一窄条，
  行右侧空白点了没反应；`paint_desktop` 把候选（无译文）的命中区按内容宽度铺满，译文命中区不扩、仍先命中。
- **已知缺口**：光标坐标与 moveTo 的坐标系（窗口 vs 屏幕）真机才能确认，位置不对先查这里。

## 2026-11-28 真机反馈八：气泡选字 / 滑动挪光标

- **长按气泡滑动的初始位置**：候选气泡（`CandidateBubble`）的命中原先按「手指为气泡中心」算槽位、显示却固定面板居中，
  按键气泡（`ChoicePopup`）的命中按显示的槽位算、但气泡贴边夹紧时默认高亮项不在手指下——两处都是第一下手就先跳到另一侧
  （真机：明明向左滑，看着先向右划一下）。现在都改成按「相对按下点的位移」映射（按下点就是默认高亮项），
  向左滑只往左、向右滑往右，滑出两端才取消。
- **键上直接滑动挪光标**：长按到点之前滑动进光标移动状态（横竖锁轴，`ImeSession.moveCursor` 调
  `InputClient.moveCursor` 1 上 / 2 下 / 3 左 / 4 右），长按弹出气泡后再滑才是选字符；原先的横滑选字去掉。
  九宫格 / 数字键盘左列键传 `cursorDrag: false`，上下滑仍留给列滚动；组字中不挪光标。
- **气泡选字母的落地**：九宫格小写字母直接进拼音（`inputChoice` 不再在九宫格字面上屏，与敲键一致，
  没在组句也开始组字）；注音方案下气泡里选的字母（大小写都算）直接上屏，不进注音组字。

## 2026-11-27 真机走查修复：候选条闪烁 / 安全粘贴 / 按键反馈

- **候选条闪烁**：`StripRenderer` 原先每帧 `createPixelMapSync` 后先写 `STRIP_PIXELMAP` 再写 `STRIP_META`，
  中间存在「新位图 + 旧命中区」的一帧，加上 `ImeState.applyFrame` 连写多个 AppStorage 键，`CandidateBar`
  一轮按键重建多次。现在合成 `StripSnapshot`（pm / meta / background / preedit / candidates / notice）一次写进
  `ImeState.STRIP`，候选条只订阅这一个键；`onScroll` 的弃用警告仍在（跟踪横滚偏移用），不影响功能。
- **条底色偏淡蓝**：`CandidateBar` 原先拿 `palKey`（键盘键面）当条底，位图没铺满处与渲染器的
  `StripMeta.background`（主题 `surface`）不一致。现在直接用快照里的 `background`。
  同时 `Palette` 去掉硬编码的 `qingjian`，改读 `ImePrefs.theme()`，主题 / 候选字号改动经
  `ImeSession.applyAppearance()` 即时刷新键盘配色与候选条——之前候选条跟随所选主题、键盘却永远青简绿，
  选「大肥鱼」这类浅蓝主题时两边明显不同色。建 PixelMap 时显式声明 `AlphaType.PREMUL`。
- **安全粘贴**：工具栏改成横向 `List`（超宽可左右滑），首格用系统 `PasteButton`（参考
  `C:\Users\cfsyw\DevEcoStudioProjects\inputMethod-ohos` 的 `pages/toolbar.ets`）。应用级输入法不能用普通
  Button 直接读剪贴板；授权成功后 `ImeSession.safePaste()` 调 `pasteboard.getData()`，入历史并上屏，
  空内容或失败退回历史最近一条（失败时提示开启完整体验模式）。老用户已存的工具栏在
  `ImePrefs.loadIntoStorage` 里补上 `safepaste`，定制工具栏仍可增删。
- **声音与振动**：同样参考简单输入法的 `pages/SoundPool.ets`，但音效是自己合成的短 PCM WAV
  （`rawfile/key_tap.wav` / `key_delete.wav`，避免引入外部许可素材）。`KeyFeedback` 在扩展 onCreate 建一个
  SoundPool 复用，按下键（`KeyCap` 的 `TouchType.Down`）播放，删除键用另一音色；`vibrator.startVibration`
  按 `keyVibrateLevel` 的 轻/标准/重 给 12/26/40ms。新增 `KEY_CLICK_SOUND` 开关（A4 与 K16），
  `ohos.permission.VIBRATE` 已声明；基础体验模式下系统禁用扬声器 / 振动 / 剪贴板，`PanelController.fullAccess()`
  统一判断后静默降级。`media` / `audio` 的 syscap 警告是真机不支持的设备会走降级分支。
- **候选条高度（二次走查）**：原型常量 46vp 只够拼音行 + 候选，渲染器位图还带译文行，被
  `.clip(true)` 裁掉，看着像「候选挡一半、译文看不到」。现在 `StripSnapshot.contentH` 带位图实际高度
  （vp，不低于 46），`CandidateBar` 按它撑开、顶区高度写进 `ImeState.TOP_STRIP_H`，三个键盘组件订阅它，
  `keyboardAreaVp` 按顶区实际高度缩键高，底行不会被挤出面板。展开面板仍照原样显示完整译文。
- **工具栏按钮等宽**：安全粘贴（PasteButton 需要实底，最小 50vp）与其余工具统一 50vp，横滑列表里一样宽。
- **剪贴板 → 常用语**：安全粘贴的结果经 `ImeSession.addClip` 入剪贴板历史；剪贴板条目的「常用语」不再直接
  静默添加，改为带原文进 `PhraseEditor`，确认并可选填输入码后再存。
- **三次走查（尺寸 / 气泡 / 剪贴板 / 深色）**：
  - 候选条**不再随位图变高**（顶区一变大就把键盘挤得没法打字）：位图整体等比缩小到 46vp 内，
    `showScale()` 同时用于显示与命中区换算，拼音、候选、译文都留在同一张图里；拼音放悬浮面板的方案不需要了。
  - 长按候选弹译词气泡（对标安卓 `CandidateBarView`）：新增 `CandidateBubble`（纯逻辑）+ `CandidateBar` 的
    350ms 长按 / 横滑 / 抬手分流（译词上屏或 `forgetCandidate`）。气泡画在候选条下方、盖住键盘第一行，
    x 夹在面板内，不溢出输入法窗口；数据从 `ImeState.CANDIDATE_FULL` 的完整候选取（`senses/forgettable`）。
  - **剪贴板记录看不到的根因**：Rust `ClipboardItem.image: Option<String>` 序列化成 `null`，
    `ClipboardStore.reload()` 只认 `undefined`，把文字条目全过滤掉了。改成两者都认。
  - 安全粘贴按钮背景改用 `palKey`（与工具栏卡片同色），宽度与其它工具一致 50vp。
  - 深色模式：外观页读系统 `colorMode` 给主题格子推对应外观的 palette，兜底色与 `dark/element/color.json`
    的 `ime_*` 对齐；键盘侧 `Palette` 早已按主题 + 系统深浅推色。
- **四次走查（条高随字号 / 拼音钉住 / 气泡撑高）**：上轮「位图等比缩小到 46vp」的方案废弃——
  `ImageFit.None` 是按原始像素绘制再居中裁剪、根本不缩放，导致拼音被裁掉、候选左右错位、点击命中区全错。
  现在完全对标安卓 `CandidateBarView` / `CandidateStrip`：
  - **条高随候选字号档**：内容高度 = 62 × max(1, 档)（安卓同款公式），工具栏 / 候选条 / 提示条三者同高，
    档位写在 `ImeState.CANDIDATE_SCALE`，`applyAppearance()` 即时发布，键盘 `keyboardAreaVp` 按它扣顶区，
    设置页改完键高立即重排。
  - **位图 1:1 原尺寸贴**，不再缩放；拼音行那一截钉在视口顶端不随候选滚（安卓同款），候选 + 译文那截
    进 Scroll 横滑（位图用 `position` 上移拼音行高度裁出）；emoji 补绘字号 19 × 档。
  - **命中区换算**：拼音行用视口坐标（不滚，不加滚动偏移）；候选区 x 加 Scroll 偏移、y 加 `candidates_top`。
  - **气泡不再把键盘压下去**：ArkUI 的 Stack 会把 `position` 定位的子组件算进内容尺寸，气泡（56vp，
    y=条高+4）把 Stack 撑高、顶区变高挤压键盘——Stack 高度钉死为条高即修复。
- **功能面板设置入口合并**：「键盘设置」tab 与宫格里的「设置」进面板内同一个设置页（SettingsNav 根列表），
  原 tab 里的快捷开关（震动 / 声音 / 气泡 / 全面屏适配 / 换语言保留中文）并进根列表顶部「键盘」组；
  齿轮按钮维持只提示「完整设置在青简应用里」。两个入口都保留。
- **键盘深色模式**：输入法扩展的 `onConfigurationUpdate` 常收不到系统深浅色切换，配色又只在 onCreate 算一次，
  系统切深色后键盘还是白的。现在面板每次弹出（panel show / keyboardShow / inputStart）都重读
  `resourceManager.getConfigurationSync()` 刷一遍配色，深色模式切换后的第一帧就是对的。
- **长按气泡防误触**：长按延迟 350ms → 600ms；气泡纵向移到键盘区正中（`bubbleY()` 按 PANEL_H 居中），
  不再贴在候选条下面被手指挡住；横向显示固定面板居中（命中改按相对按下点的位移，见 2026-11-28 一节）。
- **长按气泡防误触**：误触的根因是计时方式——Down 直接覆盖 `holdTimer` 且回调里读最新 `pressedIndex`，
  快速连点时旧计时器在下一次按压期间到期就被判成长按。改为按压序号（`tapSeq`）：按下清旧计时并发号，
  到期核对立刻这一下还按着才弹；抬手 / Cancel 也递增序号兜底。延迟回到 500ms（系统长按阈值量级）；
  气泡纵向移到键盘区正中（`bubbleY()` 按 PANEL_H 居中），横向以按下点为零点算位移，
  显示固定面板居中（`drawLeft`），不随候选 / 手指位置变。
- **点候选莫名上屏英文的根因**：鸿蒙端点击命中把「译文格」也算进去且优先匹配（hitAt 先命中 sense），
  手指点候选时碰到词下面那条译文区就直接 selectTranslation 上屏英文。安卓 `indexAt` 只按 x 找
  词格命中（sense == null，不看 y），译文只能从长按气泡选——鸿蒙已对齐：`wordHitAt(x)` 点击与
  长按目标都只认词格，点候选永远上屏中文词。
- **构建**：`hvigorw --mode module -p module=entry@default assembleHap` 通过；未做真机验收。

## 2026-11-27 M3–M6：方案 / 面板 / 设置 / 云端与语音

M3–M6 一次做完（明细与未完项见 ohos-core.md 各节），**还没过真机验收**。踩坑与决定：

- **出口层分了三个文件**：`out.rs`（会话操作与手势）之外新增 `panels.rs`（面板目录 / 剪贴板 / 常用语）、`store.rs`（设置页数据：统计 / 生词本 / 词库 / 学习数据）、
  `cloud.rs`（云端与语音）。语义逐条对齐安卓 `jni/` 同名模块，NAPI 包装在 napi_init.cpp 用形状通用的封装（`FrameStrOp` / `Str3JsonFn` / `BoolOptStrOp`…），
  新出口只加一行声明 + 一行注册。可空配置（云端 / 语音 settings）走 null 指针 = 「没配」。
- **设置落 ArkTS preferences（`ImePrefs`）**，不进 Rust 配置：影响候选的项（模糊音、纠错、词库域…）由 `optionsObject()` 拼成 `InputOptions` JSON
  经 `set_options` 整份交引擎（与安卓同构），键面 / 工具栏 / 主题这类纯 UI 项留在壳侧。写盘同步走 `putSync + flush`（KeyboardController 非 UI、启动早期就要读）。
- **主应用与扩展是两个沙箱**：preferences 与学习数据都先试共享沙箱（module.json5 的 `dataGroupIds` 同时列出 AGC 申请到的 `group.1516753898738609178` 和开源鸿蒙自定义签名用的 `qingjian`，
  `ImeShare` / `ImePrefs` 里的 `DATA_GROUP_IDS` 也按同一顺序逐个探测：AGC 签名机器用 `group.151...`，开源鸿蒙自定义签名机器用 `qingjian`，不能只硬编码其中一个，否则切换签名环境后旧共享沙箱打不开、会静默退回空的本沙箱；
  `preferences.getPreferencesSync({dataGroupId})` 与 `context.getGroupDir()` 全部失败才退回本沙箱，不报错）。
  `ImeShare.init()` 拿到共享目录后会试写一次探针文件 `.qingjian_probe`（写完即删），写不进去也按共享沙箱不可用处理；
  `ImeShare.isUsable()` 是统一判断。主应用里共享沙箱不可用时，词库导入（`DictSettings`）在弹确认框 / 打开文件选择器之前就拦下，
  并弹 toast + 页面提示，引导到输入法面板操作（词库导入在扩展里本来就不开放，直接提示暂不可用）。
  （资源下载 / 删除的拦截随 2026-12-26 改为完全离线、资源全部随包而移除，见 `docs/notes/ohos-ondemand-downloads.md`。）
- **共享目录是文件中转站（不承担功能实现）**：只传递数据，扩展负责真正的引擎与数据读写。主应用写的设置改动与命令进 `main-to-ime.json`
  （`settings` 快照 + `commands` 队列：导出 / 备份 / 恢复 / 清空学习数据 / 清空剪贴板 / 删词库 / 生词本查询与改动），扩展 `ImeDataSync.sync()`（onCreate）、
  收到 `qingjian.settings_changed` 广播与每次 inputStart（`ImeSession.syncEngine`）时 `ImeTransfer.consume()`：应用设置补丁到 `ImePrefs`
  （`applyingRemote` 期间不回写）、执行命令、把设置快照 / 统计 / 生词本 / 词库 / 导出结果写回 `ime-to-main.json`，导出文件写共享目录 `export/`。
  主应用设置页、首页、生词本只读 `ime-to-main.json`，导出时再把 `export/` 里的文件复制到用户选的目录；输入结束（`resetHook`）防抖 400ms 刷新快照。
- **导出、备份与恢复（`ImeBackup`，在扩展里执行）**：导出仍把学习数据逐文件写到共享目录 `export/`，主应用用系统保存选择器（`DocumentViewPicker.save`）
  存到用户位置；数据页「恢复导出的文件」把选中的 `.tsv/.json` 拷进共享目录 `restore/` 并写 `restore` 命令，扩展覆盖回 userDir 后重建引擎，实现导出可逆。
  备份支持四个范围：`learning`（学习数据）、`dicts`（导入词库）、`resources`（随包安装的 `dicts/general.qj`、`glossary-en.qj`、`glossary-zh.qj`、
  `lm.qj`、`models/asr/`）与 `full`（以上全部 + `settings/settings.json`，不含剪贴板）。
  扩展把文件拷进临时目录、逐个算 SHA-256 写 `manifest.json`（`format: qingjian-backup`、`version: 1`、`scope`、`files[{path,size,sha256}]`），
  用 `@kit.BasicServicesKit` 的 `zlib.compressFile` 打成 zip 放到共享目录 `backup/`，结果写进 `ime-to-main.json` 的 `backup` 字段；主应用用 `save` 选择器保存。
  恢复时把选中的 zip 拷进共享目录 `restore/` 并写 `restore` 命令，扩展 `zlib.decompressFile` 解到临时目录，找到 `manifest.json` 后逐文件校验大小与
  SHA-256，再按 scope 覆盖回 userDir / userDir/dicts / dataDir，应用设置快照并重建引擎；结果写 `restore` 字段，`ImeTransfer.onRestored` 触发 `syncEngine`。
- **词库导入的跨沙箱通路**：主应用只负责把用户选的文件拷进共享沙箱 `incoming/`，扩展 `ImeDataSync.sync()`（onCreate）逐个调 `dictionaries` 出口导入
  （转 .qj 进扩展 user/dicts/）、删源文件、把结果写 `manifest.json`。通讯录功能已从鸿蒙壳删除（`DictSettings` 通讯录开关、`contacts.json` 通路、
  `ImeDataSync.loadContacts`、备份里的联系人姓名与 `Native.setContacts` / `ImeEngine.setContacts` 均已移除，Rust 内核的 `set_contacts` 保留）。
- **随包数据改走 resfile 直读（2026-12-26，替代解包与按需下载）**：应用完全离线，词库 / 释义表 / 语言模型 /
  语音模型（480ms 档）以成品文件放安装包 `resources/resfile/data/`（安装时系统自动解出、只读），
  `InputMethodService.onCreate` 直接 `ImeEngine.start(`${context.resourceDir}/data`, userDir)`，无解包无安装；
  语音模型目录写进 `ImePrefs.voiceLocalDir()`，扩展启动时校验 encoder 存在、失效重指 resfile。
  `DataBootstrap` / `ImeAssetInstall` / 下载页文件均已删除，`qj_asset` 仅剩 status 查询；备份 resources 范围
  只读备份、恢复时跳过（数据目录不再可写）。清单与缓存来源见 `docs/notes/ohos-ondemand-downloads.md`。
- **主应用设置补齐**：设置主页按安卓版布局——状态卡用系统 `inputMethod` 查当前/启用状态（`InputMethodListDialog` 切换，未启用打开系统输入法设置）；
  学习语言在主页面弹单选；新增剪贴板设置页（条数档位来自内核 `setting_choices`，清空历史写命令给扩展）；词库页删词库、数据页导出/清空/详细日志、
  生词本查询与标认识/删除都按上面的文件中转走。扩展未实现的项（剪贴板记录开关/代码高亮、局域网同步、游戏键盘、滑行等）主应用不放。
- **云端大模型、云端翻译与云端语音识别已从鸿蒙壳下线（2026-12-21）**：`CloudPage`、`TranslateBar`、工具栏「翻译」、语音识别页的云端选项、
  `ImeSession.applyVoice` 的 volcengine 分支、`ImePrefs` 的 `cloud*` / `glossFill` / `voiceResourceId` 配置、`SecretStore`（Asset Store Kit 密钥库）
  与 `Native.voiceTest` 等都已删除；`Native.ets` 也不再包 `setCloud` / `setGlossFill` / `translate` / `createTranslation` 等出口。
  Rust 侧（`apps/ohos/core/src/cloud.rs`、`qingjian-shell`、`qingjian-predict`、`qingjian-voice` 的 volcengine）代码原样保留，需要时可再接回。
  语音识别只保留本地离线模型，配置仅 `voiceProvider`（'' / local）与 `voiceLocal*`；旧版工具栏配置里的 `translate` 会在 `ImePrefs.filterTools` 里滤掉。
- **语音录音**：AudioCapturer 16 kHz / 单声道 / S16LE，4096 字节块 `read` 循环转发 `qj_voice_feed`（NAPI 直接传 ArrayBuffer），
  200 ms 定时器 `qj_poll_voice` 取 `{kind, text}`（partial / final / error）。权限 `ohos.permission.MICROPHONE`（module.json5），
  没授权 `start` 返回 false，VoicePanel 显示红字。
- **设置在键盘面板里就有一份**：`SettingsNav`（`ets/settings/`）被主应用二级页与 `SettingsPanel`（K16「设置」格）共用；
  扩展里 `allowImport=false` 隐藏导入词库（安全模式管控），其余就地可用。两边改的是同一批 AppStorage 键，改动即时生效。
- **hvigor 命令行**：`hvigorw assembleHap` 要 `DEVECO_SDK_HOME` 指到 `DevEco Studio/sdk`（system env 没配时只报 00303217），Path 加上
  `tools/node` 与 `tools/hvigor/bin` 即可脱离 IDE 构建。
- **store 出口的二次序列化坑**（真机炸过首页）：`store.rs` 第一版把 `stats_json` 等**已经序列化好的 JSON 字符串**再过一遍
  `serde_json::to_string`，壳拿到的是「JSON 字符串的 JSON 字符串」，`parseJson` 出来是 string 而不是对象——`s.today.hanzi` 直接
  TypeError。修法是 `read_json`（闭包返回 `String` 原样 `to_ptr`）；判据：调内核 `*_json` 函数的出口直接回字符串，自己 `serde_json::to_string`
  结构体的出口才算「序列化一次」。首页的 `s.today` 顺手加了可选链兜底。
- **hvigor 不重编 Rust 的坑**：CMake 对 Rust 产物的 DEPENDS 是 configure 时的 GLOB，改了 Rust 源有时 ninja 不重跑 cargo（链接报
  `undefined symbol: qj_*` 但 `cargo check` 是好的）。清掉 `entry/.cxx/**/rust/` 再 `hvigorw` 就会重编。

## 2026-12-17 M6 收尾 + M7.1：长按空格语音、物理键盘按键链路

两件事一次做完（明细见 ohos-core.md 对应节），**都没过真机验收**。

- **长按空格进语音**：`KeyCap` 的空格键（所有底行空格都走它）按下起 350ms 定时器（复用长按气泡的 `LONG_PRESS_MS`），到点
  `KeyFeedback.hold()`（只震不响）+ `ImeSession.openVoice()`，`voiceHeld` 记下这次长按、抬手不再上屏空格。挪光标是键上直接滑动
  （起判就 `cancelHold`），与语音长按天然不冲突；Down / Up / Cancel / 组件销毁 / 下次 Down 五处都复位 `voiceHeld`，防 Up 丢失后该键永远不出空格。
  voice-and-swipe.md 的「按住说话、滑到撤回/发送块松手」完整交互没做，进的是现有语音面板（点话筒开录）的简化模型。
- **物理键盘按键链路（M7.1）**：`PanelController.registerListeners()` 里 `delegate.on('keyEvent', ...)`（SDK 签名
  `callback: (event: KeyEvent) => boolean`，true 消费 / false 冒泡；`off` 要传同一个回调），映射与执行在 `model/PhysicalKeys.ets`。
  对照表记在 ohos-core.md M7.1；几个语义决定：
  - 字母大小写自己定（`shiftKey || capsLock`），`inputChar(ch, true)` 走 explicit，不碰软键盘的大写键三态；
  - 数字选词用 `ImeState.hasComposition()` 判断（不是 HAS_CANDIDATES——九宫格联想词不算组字），数字 1 → 下标 0；
  - Esc 有组字才消费（`reinput` → 引擎 escape 收回组句），无组字放行给应用；
  - Shift 单击切中英：按下置位、敲任何别的键取消、抬起时还挂着才 `toggleChinese`（参考工程 zh状态辅助 的做法）；
  - UP 与消费的 DOWN 成对消费；Ctrl/Alt/Win/Fn 组合、方向键、翻页、Tab、小键盘、Delete 全放行（高亮移动与翻页等 M7.2）。
  键码查证：SDK 26.0.0 的 `@ohos.multimodalInput.keyCode.d.ts`（Esc=2070 不是 2009 附近；参考工程里 2057/2058 当翻页用是
  MINUS/EQUALS，别照抄）。
- **实体键盘检测与软键盘隐藏（M7.1）**：`model/PhysicalDevice.ets`——`inputDevice.getDeviceIds()` 逐个 `getKeyboardTypeSync(id)` 认
  `ALPHABETIC_KEYBOARD`（=2）；`on('change')` 只当重新检测的触发条件，连接与否以枚举为准（设备列表拿到但类型查不出的逐个跳过）。
  onCreate 先 refresh 一遍再挂监听（开机前已连接的键盘能查到），状态写 `ImeState.PHYS_KB`、变化经 changeHook 通知 PanelController：
  接上 `panel.hide()`（组字随 hide 回调作废落盘）、拔掉有会话才 `panel.show()`；`keyboardShow` 里桌面形态直接跳过。
  面板窗口保留不销毁，M7.2 浮层或者复用它真机再定。inputDevice 没有把键盘类型写在 change 事件里，**别信事件参数**，一律重新枚举。
- **hvigor 沙箱坑**：命令行构建要写用户目录（`.hvigor` / `.ohpm` 缓存），Trae 沙箱默认挡掉、报 `File permission denied`，
  构建命令得跑在沙箱外。

## 2026-11-27 M1+M2：引擎接入与候选条渲染

Frame JSON 驱动 UI（M1）与 Rust 位图候选条、字体清单、键盘配色（M2）。**已过 hvigor 构建，真机验收（真词库候选 / 学习落盘 / 位图与安卓对照）还没做**，验收清单见 ohos-core.md。

- **仍不接 setPreviewText（2026-12-23 复核）**：试过把组字串走 `setPreviewTextSync / finishTextPreviewSync`，用户反馈看起来像拼音直接上屏，已撤回；组字串画在候选条上方的 24vp 透明悬浮带里（同优墨 Floating 编码条，窗口向上延伸但 `avoidY`/输入热区从带底算，不占键盘高度），候选词不画逐字拼音标注，候选条只留候选词与译文、位图固定 42vp 高，工具栏从 59vp 缩到 42vp。
- **出口对齐安卓**：M1 第一批（push/backspace/select/space/enter/escape/cleared/moveCaret/setNineKey/…）+ `hasOffer`（候选条上放着「撤销」、电话邮箱时删除先收起它们，同安卓 Composer）。`qj_render_strip` 里顺手把视口内候选按「看到过」记进生词本（同安卓 strip.rs）。
- **ImeEngine 只剩接口位置**：类名与位置保留，实现全换成 Native 出口的薄封装；`code` 字段与演示词表删了，组字串在引擎里，壳只看 Frame 的 preedit / candidates。九宫格开关跟键盘形态走（`setMode` / `backToPrevMode` / `switchKeyboard` 里同步 `setNineKey`）。
- **位图候选条**：`StripRenderer`（renderStrip → copyStrip 进 ArrayBuffer → `image.createPixelMapSync`）写 AppStorage，`CandidateBar` 贴图。注意 `createPixelMapSync` 的 `srcPixelFormat` 是**传入数据**的格式（渲染器出预乘 RGBA，传 RGBA_8888）、默认预乘 alpha 正好。命中区点击、拼音行 `preedit_edges` 挪光标直接用 StripMeta 的像素坐标（位图像素 = vp × density）。画不出（句柄 0 / 字体没起来）退回 ArkTS 按 Frame JSON 自画——兜底也是设置应用预览页用的路径。
- **拼音行钉住没做**：安卓把 preedit 行钉在视口、候选行单独横滚；鸿蒙第一版整张位图一起滚（Scroll 套 Image），拼音行点选仍可用（edge 找最近缝）。要钉住得像安卓那样拆两段画，等真机看了效果再说。
- **emoji 壳补绘**：StripMeta 的 `emoji` 下标（渲染器画不出 COLRv1 时占位），ArkTS 按 wordRect 叠 Text 补画（#902 同款），鸿蒙 emoji 字体（HmEmojiColor / HarmonyOS_Sans_Emoji）能不能画要真机实测。
- **键盘配色**：`keyboardPalette` 出的 `KeyboardColors` 写进 AppStorage 的 PAL_* 键，组件 `@StorageProp` 订阅（16 个组件的 `$r('app.color.ime_*')` 全换掉了，`ime_danger` 保留资源）。两个深浅色 API 的枚举不是一套：`getConfigurationSync().colorMode` 是 `resourceManager.ColorMode`（DARK=0），`Configuration.colorMode`（onConfigurationUpdate）是 `ConfigurationConstant.ColorMode`（COLOR_MODE_DARK=0），混着比编译不过。
- **`Scroll.onScroll` 已弃用**（跟踪横滚偏移算点击坐标用），编译只是 WARN，后续换 `onDidScroll` 或 ScrollController。
- **Rust cdylib 必须写 SONAME**：Rust 编的 `.so` 默认没有 SONAME，CMake 链 IMPORTED 库时 ld 把 `NEEDED` 记成构建期的相对路径（`rust/<target>/release/libqingjian_ohos.so`），真机上按这个名字找不到库，dlopen 失败——ArkTS 侧 `import native from 'libentry.so'` 拿到的模块对象是 `undefined`（不抛错），第一次碰 Native 就 TypeError，输入法扩展 onCreate 炸掉起不来（"panel is null"）。修法：CMakeLists 生成的 cargo config 里给两个 target 都加 `-C link-arg=-Wl,-soname,libqingjian_ohos.so`，`NEEDED` 落成纯文件名、按 HAP libs 目录平铺解析。真机首验（2026-11-27）就栽在这。
- **`.so` 加载失败的降级**：libentry.so 加载不上时模块对象是 `undefined` 而不是抛错，所以 Native.ets 每个出口都带 `native === undefined` 守卫退回安全值（create 返回 0、帧出口返回 null、palette 返回 null），壳按「引擎没装好」降级：字母原样上屏、ArkTS 自画候选、内置兜底色，输入法不崩。
- **READ_PASTEBOARD 编译 WARN**：`pasteboard.getData` 普通应用拿不到权限，静默退化（harmony-ui.md 已记录），维持现状。

## 2026-11-27 M0：Rust 内核接入

`.so` 装配、交叉编译、hvigor 接线与 NAPI 冒烟。要点在 crate-notes 的 `apps/ohos` 一节，这里记坑：

- **路径带空格**：DevEco SDK 装在 `D:/Program Files/...`，cargo 的 `RUSTFLAGS` 环境变量按空格切分、不解析引号，`--sysroot` 会碎掉。交叉编译的 linker / rustflags / CC / AR 全写在 `apps/ohos/core/.cargo/config.toml`（TOML 数组不吃空格亏），由 CMakeLists 配置阶段生成、不入库。cargo config 按调用 CWD 向上发现，构建时要 `WORKING_DIRECTORY` 在 crate 目录里跑。
- **NDK 的 target 封装是 sh 脚本**：`llvm/bin/aarch64-unknown-linux-ohos-clang` 在 Windows 用不了，直接用 `clang.exe` 带 `--target` 与 `--sysroot` 参数，效果一致。
- **rust-toolchain 升 1.97.1**：rustup 镜像（mirrors.hust）上 1.96.0 的 `x86_64-pc-windows-gnu` 包 404，每次 rustc 调用都会触发下载重试。
- **edition 2024**：workspace 用 edition 2024，C 出口要写 `#[unsafe(no_mangle)]`（裸 `#[no_mangle]` 是硬错误）。
- **napi_get_value_string_utf8** 的缓冲区参数是 `char *` 不是 `const char *`（比 NAPI 标准严），`std::string::data()` 返回 const，要 `&s[0]`。
- **rustls / ring 一次过**：`qingjian-predict` 的 rustls（ring 编 C）在 `aarch64-unknown-linux-ohos` 交叉编译无补丁直接过，整棵依赖树 release 编 2m31s。`x86_64-unknown-linux-ohos`（模拟器）同配置也过。
- **IMPORTED 库会进 HAP**：CMake 里 `add_library(qingjian_ohos SHARED IMPORTED)` 链进 entry 后，hvigor 的 `ProcessLibs` 把 `libqingjian_ohos.so` 拷进包里，不用手工塞。
- **ArkTS 接 NAPI 的类型**：`.so` 的类型声明放 `cpp/types/libentry/Index.d.ts`（oh-package 已有 `libentry.so → file:./src/main/cpp/types/libentry` 映射），ArkTS 侧 `import native from 'libentry.so'` 直接得类型；`.ets` 里对 native 返回值 `as ESObject` 会撞 `arkts-no-any-unknown`，帧 JSON 用 `JSON.parse` 转接口。
- **OpenMode 截断常量叫 `TRUNC`** 不是 `TRUNCATE`（`@ohos.file.fs`）。
- **shell 的 `ime enable/activate` 静默失败**（exit 0 无输出、不生效）：切输入法要系统设置或应用引导页，当前切换输入法没有可靠的命令行验证路径。
- **分支遗留**：`bd2e8e3a 优化ui` 提交时 ImeSession 调的 `PanelController.applyKeyboardScale` 与 SymbolPanel 用的 `SymbolData` 三个导出不存在，构建本来就是坏的；本次补齐（PanelController 加 `syncPanelSize` / `applyKeyboardScale`，SymbolData 加 catalog.tsv 装载）。
- 构建命令（命令行，Windows）：

```sh
$env:JAVA_HOME = "D:/Program Files/Huawei/DevEco Studio/jbr"
$env:DEVECO_SDK_HOME = "D:/Program Files/Huawei/DevEco Studio/sdk"
$env:Path = "D:/Program Files/Huawei/DevEco Studio/tools/node;$env:Path"
D:/Program Files/Huawei/DevEco Studio/tools/hvigor/bin/hvigorw.bat --mode module -p module=entry@default assembleHap --no-daemon
hdc install -r entry/build/default/outputs/default/entry-default-signed.hap
```

## 2026-12-18 M7.2 真机第三轮：状态栏显隐与虚拟键盘状态

真机反馈的三条都出在「桌面 ↔ 软键盘」这条切换链上，根子是 `show()/hide()` 的**回调时序**被当成了状态。

- **状态栏的显隐规则**：只在「实体键盘连接 + 有输入会话 + 开关开 + 不在临时软键盘态」时显示——
  它只是桌面形态的常驻辅助。进虚拟键盘（`SOFT_KB_FORCED`）就收起来，软键盘真收起（工具栏 ⌄ / 系统返回）
  清掉 forced 回桌面形态后再重新显示；输入框解绑（inputStop）随会话一起消失。
- **解绑输入框后状态栏有时不收**：`syncStatusBar()` 原来用 `desired === statusPanelShow` 去重，而
  `statusPanelShow` 只有 show/hide 回调才翻。会话刚显示完、`show` 回调还没到时 inputStop 就到了：
  那次收起被当成「已经收起」跳过，随后 show 回调把状态翻成 true——输入法已经解绑，状态栏一直挂在屏幕上。
  现在拆出 `hideStatusBar()`：**无条件** hide（不看条件、不看回调态），300 ms 后按 wanted 再补收一次；
  `inputStop` 与 `keyboardHide` 直接调它（对齐参考工程 `KeyboardController` 的 `onInputStop` / `keyboardHide`
  → `HidePage()` 同时收两个 panel 的做法——真机日志里 SDK 对 candidate flag 的 `HideKeyboard` 是
  `panel flag is candidate, no need to hide`，系统不会替我们收，必须自己收）。显示侧仍由 `syncStatusBar()`
  按「实体键盘 + 会话 + 开关 + 非虚拟键盘态」判断，`statusShowing` 只防重复 show，show 的 then 与面板
  `show` 事件里再核对 wanted，晚到的显示请求会被补收。拔键盘时 `exitDesktop` 在「本来就不在桌面形态」
  会提前 return，`onPhysicalKeyboardChanged` 末尾因此补一次 `syncStatusBar()`。
- **状态栏点键盘要两次才进得去**：两个原因。①`showSoftKeyboard()` 里 `exitDesktop()` 的 changeFlag/resize
  还没落定就 `panel.show()`，show 被框架当成「还在候选窗态」丢掉；现在等 `resize` 完成再 show
  （`revealSoftPanel`），失败回退 forced/pin 并回桌面形态。②软键盘被系统返回 / 工具栏 ⌄ 收起时
  `SOFT_KB_FORCED` 一直留着，下次点状态栏键盘时它还带着旧状态（要先把 forced 退掉才真进键盘）。
  现在面板 `hide` 回调里真收起时清 forced/pin 并回桌面形态，状态栏随之重新显示。
  切换过渡期间（`softShowInFlight`）忽略 changeFlag / resize 捎回来的过期 `hide` 与 `keyboardHide`，
  否则刚显示出来的键盘会被立刻收掉。
- **第一次拼音点「更多」候选列表空白**：`ImeSession.setMode()` 不管切什么形态都调 `syncNineKey()`。
  `nineSynced` 在会话复位后是 null（未知），这时点「更多」进展开面板会真的下发一帧 `set_nine_key`——
  它按「方案切换」把组句 **原样上屏**（`set_nine_key` 先 `take_raw()` 再 `refresh`），候选随之清空，
  展开列表就是空白；第二次因为 `nineSynced` 已知不再下发，所以正常。现在 `setMode` / `backToPrevMode`
  只在**键位形态之间**（26 键 ⇄ 九宫格 ⇄ 数字九宫格）真的换时才同步九键，面板形态不碰引擎；
  会话复位（`resetHook`）时组句已空，补一次对齐，别留到下次可能的组句中。

## 2026-12-18 M7 三问题修复：状态栏与浮层显隐

- **STATUS_BAR 面板与候选浮层是两个独立 Panel**：SDK（26.0.0）允许一个 SOFT_KEYBOARD + 一个 STATUS_BAR 并存，
  `inputMethodEngine.PanelType.STATUS_BAR`（枚举值 1）建的第二面板与软键盘面板同生命周期，flag 传 `PanelFlag.FLAG_CANDIDATE`
  让它自管显隐；`PanelInfo` 类型从 `inputMethodEngine` 命名空间取（kit 也单独导出一份，参考工程用的是命名空间那份）。
  第二面板要 `setUiContent` 到 main_pages.json 里注册的新页，否则详情页找不到。显隐由 `PanelController.syncStatusBar()`
  在「桌面形态 + 有会话 + 开关开」时驱动，接点在 enterDesktop / exitDesktop / inputStop / 面板建成回调四处——
  少一处就会在「会话先于面板建成」或「会话结束形态没变」时状态失步。
- **浮层显隐别拿 `panelShow` 当判据**：`panel.show()/hide()` 是异步的，`panelShow` 由回调翻，同一个状态每帧都发 show/hide
  会把异步回调打乱。用一个 `desktopWanted` 布尔做真源，`ensureDesktopVisible(desired)` 每帧比对去重，真正显隐在
  `applyDesktopVisibility()` 无条件执行。`enterDesktop()` 里必须无条件对齐一次：changeFlag 后面板可能还留着软键盘的显示态，
  此时 wanted 恰好等于目标值也会因去重被跳过——这正是「没输入拼音就冒空浮层」的根因。会话起始 syncEngine 那批
  `setOptions/setEnglishMode` 帧可能带联想候选，用 `desktopRevealMuted` 压住它们，别点亮浮层。
- **物理键 -/= 翻页**：`keyCode` 2057=MINUS、2058=EQUALS，夹在 GRAVE(2056)..PLUS(2066) 标点段里；翻页要在标点判断
  **之前**拦截，只在桌面且有候选列表时消费，否则照常输出标点（保住普通 `-`/`=` 输入）。
- **宿主机自检（无模拟器）**：把 `model/*.ets` 复制成 `.ts`、@kit 模块与全局（AppStorage/$r 等）打桩、用
  `tsc --noEmit` 只挑真实故障码 `TS2307/2305/2724/2552/2551/2459/2561`。这套在本次直接抓出一个真错误：
  `PanelController` 用了 `ImePrefs` 却没 import（TS2304）——真机要么编译失败、要么运行时 undefined。剩余 TS2347/TS2503
  等是 ArkTS 声明式语法在纯 TS 下的预期噪声，忽略即可。桩与脚本放临时目录，不入库；要在仓库里固化就按
  arkts-ui-host-selftest skill 的 `tools/uitest/` 骨架建一套。

## 2026-12-17 物理键盘与状态栏软键盘三问题

真机反馈的三条都在壳层分流 / 按键映射，Core 没动。

- **拼音每敲一个字母自动上屏**：`ImeSession.inputPhysicalChar` 一进函数就 `select(0)` 收组句，本意只给大写字母另起一段，
  小写也被收——第二个字母起每次都把上一位首选上屏。改成只在 `upper` 为真时收，小写原样进 `push`。
- **Shift+数字 / Shift+符号输不出**：`PhysicalKeys` 的数字键分支整段不看 `shiftKey`（Shift+1 出 1、组字中还当成选词）；
  标点键也是先信 `unicodeChar`。现在数字键 Shift 查 `SHIFT_DIGIT_BY_CODE`（1→! … 0→)）走 `PUNCT`，标点键 Shift 按下时
  以 `PUNCT_BY_CODE` 的上档为准（系统给 0 或下档都能出对）；Shift 下的 `-`/`=` 不再当翻页。中文全角由 Core 的
  `punctuate` 转，英文态原样出。
- **状态栏进软键盘后没候选**：`ImeSession.applyFrame` 只看 `PHYS_KB` 就刷桌面浮层位图，`SOFT_KB_FORCED` 时画的却是软键盘，
  候选条没有位图，看着就是「打不出字」。加 `desktopView() = physKb && !softKbForced` 决定刷桌面浮层还是候选条；
  `PhysicalKeys.desktop()` 同条件，软键盘临时态下方向键 / 翻页放行给应用。
- 没真机复验；宿主机只能按上面的 `tsc` 自检挑语法 / 漏 import 类错误。
