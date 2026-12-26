/**
 * 输入法界面状态：统一走 AppStorage，子组件用 @StorageLink 订阅。
 * 框架事件由 PanelController 写入，按键动作由 ImeSession 写入，UI 只读。
 */
import { NativeCandidate, NativeFrame } from './Native';
import { DeviceKind } from './DeviceKind';

/** 开源鸿蒙适配底栏的高度（vp）：面板加高与键盘扣高共用这一个数 */
export const OHOS_BAR_VP: number = 34;

/** 悬浮编辑框的高度（vp）：编辑剪贴板 / 常用语时浮在完整键盘上方（同安卓 PhraseEditor 190dp） */
export const EDITOR_AREA_VP: number = 190;

/** 悬浮键盘拖动条的高度（vp）：面板加高与键盘扣高共用这一个数 */
export const FLOAT_BAR_VP: number = 30;

/** 悬浮键盘底部备用拖动条的高度（vp）：悬浮窗拖到屏幕顶端后，顶上的拖动条会落进
 *  状态栏/通知栏区域摸不到，底部这条保证仍能把窗口拖回来；面板加高与键区扣高同样共用它 */
export const FLOAT_BOTTOM_BAR_VP: number = 26;

/** 候选条上方悬浮显示组字拼音的透明带高度（vp）：同优墨编码悬浮条 24vp；
 *  面板窗口向上延伸、键区同步扣高，但系统避让线从带底开始，不占键盘高度，也不写进输入框 */
export const PREEDIT_BAND_VP: number = 24;

/** 剪贴板条目 */
export class ClipItem {
  public text: string = '';
  /** 毫秒时间戳 */
  public time: number = 0;

  constructor(text: string, time: number) {
    this.text = text;
    this.time = time;
  }
}

/** 常用语条目 */
export class PhraseItem {
  public text: string = '';
  /** 输入码（只收字母） */
  public code: string = '';
  public group: string = '默认';

  constructor(text: string, code: string, group: string) {
    this.text = text;
    this.code = code;
    this.group = group;
  }
}

/** 工具项：工具栏可定制的工具，顺序即展示顺序 */
export class ToolDef {
  public id: string = '';
  public label: string = '';

  constructor(id: string, label: string) {
    this.id = id;
    this.label = label;
  }
}

/** 全部可选工具（定制工具栏的「全部工具」） */
export const ALL_TOOLS: ToolDef[] = [
  new ToolDef('safepaste', '安全粘贴'),
  new ToolDef('emoji', '表情'),
  new ToolDef('keyboard', '切换键盘'),
  new ToolDef('voice', '语音'),
  // 手写（K22）：键盘区整块换书写区，与 K23 / K24 同一入口
  new ToolDef('handwrite', '手写'),
  new ToolDef('symbol', '符号'),
  new ToolDef('clipboard', '剪贴板'),
  // 编辑面板：光标 / 选择 / 复制粘贴（参考简单输入法编辑页）
  new ToolDef('edit', '编辑'),
  // 全键盘：按鸿蒙 PC 笔记本键盘布局复刻的完整键盘页（直接上屏）
  new ToolDef('fullkb', '全键盘'),
  new ToolDef('resize', '键盘高度'),
  // 悬浮键盘：面板切成可拖动的悬浮窗，再点一次回固定键盘
  new ToolDef('float', '悬浮')
];

/** 工具 id → 文字字形；空串表示用 toolIcon 的系统符号（少数工具没有合适的内置符号） */
export function toolGlyph(id: string): string {
  if (id === 'float') {
    return '浮';
  }
  return id === 'fullkb' ? '全' : '';
}

/** 工具 id → 图标；$r 只能用字面量，所以集中在这里用分支 */
export function toolIcon(id: string): Resource {
  if (id === 'safepaste') {
    return $r('sys.symbol.doc_text_on_doc_text');
  }
  if (id === 'emoji') {
    return $r('sys.symbol.face_smiling');
  }
  if (id === 'keyboard') {
    return $r('sys.symbol.keyboard');
  }
  if (id === 'voice') {
    return $r('sys.symbol.mic');
  }
  if (id === 'handwrite') {
    return $r('sys.symbol.paintbrush');
  }
  if (id === 'symbol') {
    return $r('sys.symbol.hash');
  }
  if (id === 'clipboard') {
    return $r('sys.symbol.doc_text_on_doc_text');
  }
  if (id === 'edit') {
    return $r('sys.symbol.square_and_pencil');
  }
  if (id === 'resize') {
    return $r('sys.symbol.arrow_up_and_down_square_portrait');
  }
  return $r('sys.symbol.circle');
}

export function toolLabel(id: string): string {
  const hit = ALL_TOOLS.find((t: ToolDef): boolean => t.id === id);
  return hit === undefined ? id : hit.label;
}

export class ImeState {
  /** 键盘形态：qwerty 26 键 / nine 九宫格 / 各覆盖面板 */
  public static readonly MODE: string = 'imeMode';
  /** 面板返回时要回到的键盘形态 */
  public static readonly PREV_MODE: string = 'imePrevMode';
  /** 切英文前的中文键盘形态：切回中文时回到它（九宫格方案就回九宫格） */
  public static readonly ZH_MODE: string = 'imeZhMode';
  /** 数字九宫格依托的基础键盘（26 键 / 九宫格），数字键盘的「返回」回它 */
  public static readonly PAD_BASE: string = 'imePadBase';
  /** 实体键盘已连接（蓝牙 / USB / 2in1）：桌面形态——软键盘不弹，M7.2 换桌面候选窗浮层 */
  public static readonly PHYS_KB: string = 'imePhysKb';
  /** 桌面形态下常驻悬浮状态栏（独立 STATUS_BAR 面板）：中英 / 标点 / 方案 / 键盘，可拖动 */
  public static readonly STATUS_BAR: string = 'imeStatusBar';
  /** 是否可以使用输入法（已同意隐私政策，或共享 prefs 不可用无法判定时不拦） */
  public static readonly PRIVACY_OK: string = 'imePrivacyOk';
  /** 用户从状态栏点「键盘」临时切到虚拟软键盘：一次性的，下次 inputStart 复位回桌面形态。
   *  Index 的桌面分支判 physKb && !softKbForced，物理键盘仍连着但本会话看软键盘；
   *  常驻状态栏也按它收起（syncStatusBar），软键盘真收起后清掉、状态栏重新出现 */
  public static readonly SOFT_KB_FORCED: string = 'imeSoftKbForced';
  /** 组字串（字母或数字） */
  public static readonly CODE: string = 'imeCode';
  /** 组字串显示形式（Core 帧的 preedit，含分词与纠错分段） */
  public static readonly PREEDIT: string = 'imePreedit';
  /** 光标在 preedit 里的字符下标（点拼音行挪过光标时在中间） */
  public static readonly PREEDIT_CURSOR: string = 'imePreeditCursor';
  /** 候选词列表（Core 帧候选的 text） */
  public static readonly CANDIDATE_KEY: string = 'imeCandidates';
  /** 完整候选（含译文 / 可删标记）：候选长按气泡用 */
  public static readonly CANDIDATE_FULL: string = 'imeCandidateFull';
  /** 每个候选的译文（展开面板词下面那行，与候选同下标；无译文是空串） */
  public static readonly CANDIDATE_SENSES: string = 'imeCandidateSenses';
  /** 九宫格拼音列（第一个没定下来的位置上的写法） */
  public static readonly PINYIN_CHOICES: string = 'imePinyinChoices';
  /** 拼音行右侧的一句话提示（删候选的结果），下一帧就没了 */
  public static readonly NOTICE: string = 'imeNotice';
  /** 随包数据解包的结果（'ok' 或逐个失败原因）：设置页「状态诊断」显示，排查引擎起不来用 */
  public static readonly BOOT_NOTE: string = 'imeBootNote';
  /** 组句处在算式 / 码点里：数字与运算符交进缓冲区 */
  public static readonly EXPRESSION: string = 'imeExpression';
  /** 这段组句在单字模式（展开面板的「单字」亮着） */
  public static readonly SINGLE_CHARS: string = 'imeSingleChars';
  /** 是否处于组字状态（候选条替换工具栏） */
  public static readonly HAS_COMPOSITION: string = 'imeHasComposition';
  /** 有没有候选（组字候选或上屏后的联想词）：入口页只订阅这个布尔，
   *  不订阅候选数组本身——数组每键都换新实例，订阅它会整页每键重建一遍 */
  public static readonly HAS_CANDIDATES: string = 'imeHasCandidates';
  /** 上屏计数（帧 commit 非空时 +1）：手写面板据此清笔迹 */
  public static readonly HANDWRITE_COMMIT: string = 'handwriteCommit';
  /** 手写面板的田字参考格（A12 手写设置，缺省开） */
  public static readonly HW_GRID: string = 'imeHandwriteGrid';
  /** 中 / 英 */
  public static readonly CHINESE: string = 'imeChinese';
  /** 大写键状态（ImeState.SHIFT_OFF / SHIFT_ONCE / SHIFT_LOCKED） */
  public static readonly SHIFT: string = 'imeShift';
  /** 大写键：灭 */
  public static readonly SHIFT_OFF: number = 0;
  /** 大写键：单次（英文态，上屏一个大写字母后自动熄掉） */
  public static readonly SHIFT_ONCE: number = 1;
  /** 大写键：锁定（连续大写，再点一次解除） */
  public static readonly SHIFT_LOCKED: number = 2;
  /** 输入框回车键类型（editorAttribute.enterKeyType） */
  public static readonly ENTER_TYPE: string = 'imeEnterType';
  /** 符号面板锁定：上屏一个符号后不回键盘 */
  public static readonly SYMBOL_LOCK: string = 'imeSymbolLock';
  /** 符号面板当前分类下标 */
  public static readonly SYMBOL_CAT: string = 'imeSymbolCat';
  /** 符号面板左手布局（分类竖排到左列） */
  public static readonly LEFT_HAND: string = 'imeLeftHand';
  /** 表情面板：0 Emoji / 1 颜文字 */
  public static readonly EMOJI_TAB: string = 'imeEmojiTab';
  /** 表情面板当前小类下标 */
  public static readonly EMOJI_CAT: string = 'imeEmojiCat';
  /** 剪贴板面板：0 剪贴板 / 1 常用语 */
  public static readonly CLIP_TAB: string = 'imeClipTab';
  /** 剪贴板里展开操作行的条目下标，-1 为都收起 */
  public static readonly CLIP_OPEN: string = 'imeClipOpen';
  /** 常用语当前选中的分组（底部胶囊栏；同安卓 ClipboardPanel.lastGroup，关了面板再开还在这组） */
  public static readonly PHRASE_GROUP: string = 'imePhraseGroup';
  /** 功能面板：0 常用功能 / 1 键盘设置 */
  public static readonly FN_TAB: string = 'imeFnTab';
  /** 当前输入方案 id */
  public static readonly SCHEME: string = 'imeScheme';
  /** 工具栏已选工具 id（按顺序） */
  public static readonly TOOLS: string = 'imeTools';
  /** 键盘高度缩放（1 = 100%） */
  public static readonly KB_SCALE: string = 'imeKbScale';
  /** 悬浮键盘：面板为悬浮态（可拖动），宽屏上也不做左右分离 */
  public static readonly KB_FLOAT: string = 'imeKbFloat';
  /** 悬浮键盘正被拖到屏幕底部停靠区：显示停靠提示，松手吸附回固定键盘 */
  public static readonly FLOAT_DOCK: string = 'imeFloatDock';
  /** 面板底部系统保留区域的高度（vp）：键盘背景色铺满，和键盘主体连成一片 */
  public static readonly SYS_BOTTOM_VP: string = 'imeSysBottomVp';
  /** 九宫格靠左 / 靠右（宽屏留白的一侧双击切换，默认靠左）：'left' | 'right' */
  public static readonly NINE_SIDE: string = 'imeNineSide';
  /** 候选字号档（0.85/1/1.15/1.3）：候选条、工具栏的高度都跟它走（同安卓 62dp×max(1,档)） */
  public static readonly CANDIDATE_SCALE: string = 'imeCandidateScale';
  /** 键面字号档（0.85/1/1.15/1.3）：键上的主字与按下气泡跟它缩放（同安卓键面字号） */
  public static readonly KEYCAP_SCALE: string = 'imeKeycapScale';
  /** 繁体输出 */
  public static readonly TRAD: string = 'imeTrad';
  /** 按键震动 */
  public static readonly KEY_SOUND: string = 'imeKeySound';
  /** 按键声音 */
  public static readonly KEY_CLICK_SOUND: string = 'imeKeyClickSound';
  /** 按键气泡 */
  public static readonly KEY_POPUP: string = 'imeKeyPopup';
  /** 开源鸿蒙适配（原「全面屏适配」）：华为设备默认关、其它设备默认开 */
  public static readonly FULL_FIT: string = 'imeFullFit';
  /** 中文标点全角（A3「中文标点」）：标点键的键面与转换跟着它走（KeyLayout 读） */
  public static readonly FULL_WIDTH: string = 'imeFullWidth';
  /** 换语言时保留中文 */
  public static readonly KEEP_CHINESE: string = 'imeKeepChinese';
  /** 剪贴板条目 */
  public static readonly CLIPS: string = 'imeClips';
  /** 常用语条目 */
  public static readonly PHRASES: string = 'imePhrases';
  /** 悬浮编辑框：是否开着（与 MODE 正交：编辑框浮在整块键盘页面最上方，底下的键盘 / 面板照常切） */
  public static readonly EDIT_OPEN: string = 'imeEditOpen';
  /** 悬浮编辑框：编辑对象（clip 剪贴板 / phrase 常用语） */
  public static readonly EDIT_KIND: string = 'imeEditKind';
  /** 悬浮编辑框：剪贴板条目下标，或常用语条目下标；-1 是新增常用语 */
  public static readonly EDIT_INDEX: string = 'imeEditIndex';
  /** 悬浮编辑框：剪贴板被编辑条的原文（写回时定位） */
  public static readonly EDIT_FROM: string = 'imeEditFrom';
  /** 悬浮编辑框：正文缓冲 */
  public static readonly EDIT_TEXT: string = 'imeEditText';
  /** 悬浮编辑框：输入码缓冲 */
  public static readonly EDIT_CODE: string = 'imeEditCode';
  /** 悬浮编辑框：当前选中的分组 */
  public static readonly EDIT_GROUP: string = 'imeEditGroup';
  /** 悬浮编辑框：正在输入的新分组名 */
  public static readonly EDIT_NEW_GROUP: string = 'imeEditNewGroup';
  /** 悬浮编辑框：是否正在新建分组 */
  public static readonly EDIT_CREATING: string = 'imeEditCreating';
  /** 悬浮编辑框：打字进哪一格（text / code / group） */
  public static readonly EDIT_FIELD: string = 'imeEditField';
  /** 悬浮编辑框：正文光标（UTF-16 下标） */
  public static readonly EDIT_CURSOR: string = 'imeEditCursor';
  /** 悬浮编辑框：分组列表（点目录轮换用） */
  public static readonly EDIT_GROUPS: string = 'imeEditGroups';
  /** 悬浮编辑框：正文上限（常用语 500，剪贴板正文比 500 长时按原文长度） */
  public static readonly EDIT_MAX: string = 'imeEditMax';
  /** 悬浮编辑框：字段值——正文 */
  public static readonly EDIT_FIELD_TEXT: string = 'text';
  /** 悬浮编辑框：字段值——输入码（只收字母、字母直通不过拼音） */
  public static readonly EDIT_FIELD_CODE: string = 'code';
  /** 悬浮编辑框：字段值——新分组名 */
  public static readonly EDIT_FIELD_GROUP: string = 'group';
  /** 滑动选词面板里待处理的文本 */
  public static readonly PIECE_TEXT: string = 'imePieceText';
  /** 面板实际宽度（vp），由 PanelController 按屏幕密度算好后写入 */
  public static readonly PANEL_W: string = 'imePanelW';
  /** 面板实际高度（vp），键盘按它算键高，随键盘高度缩放变化 */
  public static readonly PANEL_H: string = 'imePanelH';
  /** 候选条快照（位图 + 命中区 + 条底色 + 兜底要用的帧数据），一次写入、一次重建 */
  public static readonly STRIP: string = 'imeStrip';
  /** 桌面候选窗快照（M7.2，位图 + 命中区 + 底色），一次写入、一次重建（同 STRIP 模式） */
  public static readonly DESKTOP: string = 'imeDesktop';
  /** 桌面候选窗位图的像素尺寸（DesktopRenderer 写，PanelController 贴窗口尺寸用） */
  public static readonly DESKTOP_W: string = 'imeDesktopW';
  public static readonly DESKTOP_H: string = 'imeDesktopH';
  /** 桌面候选窗高亮的候选下标（整份列表的绝对下标；-1 = 没移过，空格照常上首选） */
  public static readonly DESKTOP_HIGHLIGHT: string = 'imeDesktopHighlight';
  /** 桌面候选窗当前页（从 0 起；数字键选当前页的第 n 个） */
  public static readonly DESKTOP_PAGE: string = 'imeDesktopPage';
  /** 双拼键印（方案 → {initial, finals} 的 JSON），26 键在双拼方案下显示 */
  public static readonly SP_CAPS: string = 'imeSpCaps';
  /** 设置 / 状态快照的修订号：任一端改了设置或扩展写出新快照就 +1，
   *  页面订阅它来重读自己的数据（不用等切页重建组件） */
  public static readonly REVISION: string = 'imeRevision';

  // ---------- 键盘配色（keyboardPalette 出的 Palette，切主题 / 深浅色即时生效） ----------

  /** 实际是深色（锁定浅色的主题在深色模式下也是 false）；候选条按它画 */
  public static readonly PAL_DARK: string = 'palDark';
  /** 键盘底板 */
  public static readonly PAL_BOARD: string = 'palBoard';
  /** 字母键与候选条的面 */
  public static readonly PAL_KEY: string = 'palKey';
  /** 功能键 */
  public static readonly PAL_KEY_FN: string = 'palKeyFn';
  /** 按下与首选高亮 */
  public static readonly PAL_PRESSED: string = 'palPressed';
  /** 回车键与品牌色 */
  public static readonly PAL_BRAND: string = 'palBrand';
  /** 品牌色上的文字 / 图标 */
  public static readonly PAL_ON_BRAND: string = 'palOnBrand';
  /** 键的下影 */
  public static readonly PAL_SHADOW: string = 'palShadow';
  /** 键面文字 */
  public static readonly PAL_TEXT: string = 'palText';
  /** 次要文字（角标、提示、图标） */
  public static readonly PAL_GLOSS: string = 'palGloss';
  /** 分隔线 */
  public static readonly PAL_FAINT: string = 'palFaint';
  /** 生词橙标 */
  public static readonly PAL_FRESH: string = 'palFresh';
  /** 云联想的词与整句 */
  public static readonly PAL_CLOUD: string = 'palCloud';
  /** 键的圆角（vp）；0 用各处自己的缺省 */
  public static readonly PAL_KEY_RADIUS: string = 'palKeyRadius';
  /** 工具栏卡片与长按气泡的圆角（vp）；0 用各处自己的缺省 */
  public static readonly PAL_RADIUS: string = 'palRadius';

  /** 26 键 */
  public static readonly MODE_QWERTY: string = 'qwerty';
  /** 九宫格 */
  public static readonly MODE_NINE: string = 'nine';
  /** 数字九宫格 */
  public static readonly MODE_NUMBER: string = 'number';
  /** 26 键符号键盘（「符」键直达，里面的「更多」才进完整符号面板） */
  public static readonly MODE_SYMBOL_PAD: string = 'symbolPad';
  /** 符号面板 */
  public static readonly MODE_SYMBOL: string = 'symbol';
  /** 候选展开 */
  public static readonly MODE_EXPAND: string = 'expand';
  /** 表情 / 颜文字 */
  public static readonly MODE_EMOJI: string = 'emoji';
  /** 剪贴板 / 常用语 */
  public static readonly MODE_CLIPBOARD: string = 'clipboard';
  /** 滑动选词 */
  public static readonly MODE_PIECES: string = 'pieces';
  /** 输入方式 */
  public static readonly MODE_PICKER: string = 'picker';
  /** 功能面板 */
  public static readonly MODE_FUNCTIONS: string = 'functions';
  /** 编辑面板（光标 / 选择 / 复制粘贴，参考简单输入法编辑页） */
  public static readonly MODE_EDIT: string = 'edit';
  /** 全键盘工具页（按鸿蒙 PC 笔记本键盘布局复刻，直接上屏） */
  public static readonly MODE_FULLKB: string = 'fullkb';
  /** 定制工具栏 */
  public static readonly MODE_TOOLBAR_TUNE: string = 'toolbarTune';
  /** 键盘高度 */
  public static readonly MODE_RESIZE: string = 'resize';
  /** 语音未配置提示条（不覆盖键盘） */
  public static readonly MODE_VOICE_NOTICE: string = 'voiceNotice';
  /** 手写输入（开源鸿蒙底栏右键进出，覆盖键盘；候选条保留） */
  public static readonly MODE_HANDWRITE: string = 'handwrite';
  /** 设置（键盘面板里的设置二级页，M5） */
  public static readonly MODE_SETTINGS: string = 'settings';
  /** 语音录入面板（配好识别服务后，M6） */
  public static readonly MODE_VOICE: string = 'voice';
  /** 长按空格临时语音：按住期间键盘区盖一层临时语音层，松手隐藏 */
  public static readonly VOICE_HOLD_ACTIVE: string = 'imeVoiceHoldActive';
  /** 临时语音层：手指滑进「撤回输入」区（松手不发送） */
  public static readonly VOICE_HOLD_CANCEL: string = 'imeVoiceHoldCancel';
  /** 临时语音层显示的实时识别文字 */
  public static readonly VOICE_HOLD_TEXT: string = 'imeVoiceHoldText';

  /** 默认工具栏工具 */
  public static readonly DEFAULT_TOOLS: string[] =
    ['safepaste', 'emoji', 'keyboard', 'voice', 'symbol', 'clipboard', 'edit', 'float'];

  /** 已初始化标记：init 在每个 inputStart 都会调，不能把用户改过的开关冲回默认 */
  private static inited: boolean = false;

  /** 进程内初始化一次；inputStop 复位走 resetSession，不走这里 */
  public static init(): void {
    if (ImeState.inited) {
      return;
    }
    ImeState.inited = true;
    AppStorage.setOrCreate(ImeState.MODE, ImeState.MODE_QWERTY);
    AppStorage.setOrCreate(ImeState.PREV_MODE, ImeState.MODE_QWERTY);
    AppStorage.setOrCreate(ImeState.ZH_MODE, ImeState.MODE_QWERTY);
    AppStorage.setOrCreate(ImeState.PAD_BASE, ImeState.MODE_QWERTY);
    AppStorage.setOrCreate(ImeState.CODE, '');
    AppStorage.setOrCreate(ImeState.PREEDIT, '');
    AppStorage.setOrCreate(ImeState.PREEDIT_CURSOR, 0);
    AppStorage.setOrCreate<string[]>(ImeState.CANDIDATE_KEY, []);
    AppStorage.setOrCreate<NativeCandidate[]>(ImeState.CANDIDATE_FULL, []);
    AppStorage.setOrCreate<string[]>(ImeState.PINYIN_CHOICES, []);
    AppStorage.setOrCreate(ImeState.NOTICE, '');
    AppStorage.setOrCreate(ImeState.EXPRESSION, false);
    AppStorage.setOrCreate(ImeState.SINGLE_CHARS, false);
    AppStorage.setOrCreate(ImeState.HAS_COMPOSITION, false);
    AppStorage.setOrCreate(ImeState.HAS_CANDIDATES, false);
    AppStorage.setOrCreate(ImeState.CHINESE, true);
    AppStorage.setOrCreate(ImeState.SHIFT, ImeState.SHIFT_OFF);
    // 桌面常驻状态栏缺省开（设置页可关）；只在 init 首轮落默认值，不冲用户改动
    AppStorage.setOrCreate(ImeState.STATUS_BAR, true);
    AppStorage.setOrCreate(ImeState.PRIVACY_OK, true);
    AppStorage.setOrCreate(ImeState.SOFT_KB_FORCED, false);
    AppStorage.setOrCreate(ImeState.ENTER_TYPE, 0);
    AppStorage.setOrCreate(ImeState.SYMBOL_LOCK, false);
    AppStorage.setOrCreate(ImeState.SYMBOL_CAT, 0);
    AppStorage.setOrCreate(ImeState.LEFT_HAND, false);
    AppStorage.setOrCreate(ImeState.EMOJI_TAB, 0);
    AppStorage.setOrCreate(ImeState.EMOJI_CAT, 0);
    AppStorage.setOrCreate(ImeState.CLIP_TAB, 0);
    AppStorage.setOrCreate(ImeState.CLIP_OPEN, -1);
    AppStorage.setOrCreate(ImeState.PHRASE_GROUP, '');
    AppStorage.setOrCreate(ImeState.FN_TAB, 0);
    AppStorage.setOrCreate(ImeState.SCHEME, 'pinyin26');
    AppStorage.setOrCreate<string[]>(ImeState.TOOLS, ImeState.DEFAULT_TOOLS);
    AppStorage.setOrCreate(ImeState.KB_SCALE, 1);
    AppStorage.setOrCreate(ImeState.KB_FLOAT, false);
    AppStorage.setOrCreate(ImeState.VOICE_HOLD_ACTIVE, false);
    AppStorage.setOrCreate(ImeState.VOICE_HOLD_CANCEL, false);
    AppStorage.setOrCreate(ImeState.VOICE_HOLD_TEXT, '');
    AppStorage.setOrCreate(ImeState.NINE_SIDE, 'left');
    AppStorage.setOrCreate(ImeState.CANDIDATE_SCALE, 1);
    AppStorage.setOrCreate(ImeState.KEYCAP_SCALE, 1);
    AppStorage.setOrCreate(ImeState.TRAD, false);
    AppStorage.setOrCreate(ImeState.KEY_SOUND, true);
    AppStorage.setOrCreate(ImeState.KEY_CLICK_SOUND, true);
    AppStorage.setOrCreate(ImeState.KEY_POPUP, true);
    // 开源鸿蒙适配缺省按设备厂商：华为设备关（商业版鸿蒙有系统底栏），其它设备开（缺系统底栏）
    AppStorage.setOrCreate(ImeState.FULL_FIT, !DeviceKind.isHuawei());
    AppStorage.setOrCreate(ImeState.FULL_WIDTH, true);
    AppStorage.setOrCreate(ImeState.KEEP_CHINESE, true);
    AppStorage.setOrCreate<ClipItem[]>(ImeState.CLIPS, []);
    AppStorage.setOrCreate<PhraseItem[]>(ImeState.PHRASES, []);
    AppStorage.setOrCreate(ImeState.EDIT_OPEN, false);
    AppStorage.setOrCreate(ImeState.EDIT_KIND, '');
    AppStorage.setOrCreate(ImeState.EDIT_INDEX, -1);
    AppStorage.setOrCreate(ImeState.EDIT_FROM, '');
    AppStorage.setOrCreate(ImeState.EDIT_TEXT, '');
    AppStorage.setOrCreate(ImeState.EDIT_CODE, '');
    AppStorage.setOrCreate(ImeState.EDIT_GROUP, '');
    AppStorage.setOrCreate(ImeState.EDIT_NEW_GROUP, '');
    AppStorage.setOrCreate(ImeState.EDIT_CREATING, false);
    AppStorage.setOrCreate(ImeState.EDIT_FIELD, ImeState.EDIT_FIELD_TEXT);
    AppStorage.setOrCreate(ImeState.EDIT_CURSOR, 0);
    AppStorage.setOrCreate<string[]>(ImeState.EDIT_GROUPS, []);
    AppStorage.setOrCreate(ImeState.EDIT_MAX, 500);
    AppStorage.setOrCreate(ImeState.PIECE_TEXT, '');
    AppStorage.setOrCreate(ImeState.PANEL_W, 360);
    AppStorage.setOrCreate(ImeState.PANEL_H, 272);
    AppStorage.setOrCreate(ImeState.REVISION, 0);
    AppStorage.setOrCreate<object | null>(ImeState.STRIP, null);
    AppStorage.setOrCreate<object | null>(ImeState.DESKTOP, null);
    AppStorage.setOrCreate(ImeState.DESKTOP_W, 0);
    AppStorage.setOrCreate(ImeState.DESKTOP_H, 0);
    AppStorage.setOrCreate(ImeState.DESKTOP_HIGHLIGHT, -1);
    AppStorage.setOrCreate(ImeState.DESKTOP_PAGE, 0);
    // 键盘配色兜底：内核起来前先用现在这套内置浅色（值与 resources 的 ime_* 一致）
    AppStorage.setOrCreate(ImeState.PAL_DARK, false);
    AppStorage.setOrCreate(ImeState.PAL_BOARD, '#E7EBE3');
    AppStorage.setOrCreate(ImeState.PAL_KEY, '#FFFFFF');
    AppStorage.setOrCreate(ImeState.PAL_KEY_FN, '#D3D7CC');
    AppStorage.setOrCreate(ImeState.PAL_PRESSED, '#D3D7CC');
    AppStorage.setOrCreate(ImeState.PAL_BRAND, '#6E9237');
    AppStorage.setOrCreate(ImeState.PAL_ON_BRAND, '#1F221A');
    AppStorage.setOrCreate(ImeState.PAL_SHADOW, '#BDC1BA');
    AppStorage.setOrCreate(ImeState.PAL_TEXT, '#272727');
    AppStorage.setOrCreate(ImeState.PAL_GLOSS, '#595959');
    AppStorage.setOrCreate(ImeState.PAL_FAINT, '#D8D8DC');
    AppStorage.setOrCreate(ImeState.PAL_FRESH, '#C2410C');
    AppStorage.setOrCreate(ImeState.PAL_CLOUD, '#3B82F6');
    AppStorage.setOrCreate(ImeState.PAL_KEY_RADIUS, 0);
    AppStorage.setOrCreate(ImeState.PAL_RADIUS, 0);
  }

  /** 中文态基准键盘形态：存盘的布局（ZH_MODE），英文态没有九宫格一律 26 键 */
  public static baseMode(): string {    const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
    return chinese && AppStorage.get<string>(ImeState.ZH_MODE) === ImeState.MODE_NINE
      ? ImeState.MODE_NINE : ImeState.MODE_QWERTY;
  }

  /** 一轮输入会话结束（inputStop）：清组字，形态回用户选的键盘布局（不再硬编码 26 键，
   *  否则九宫格每收起一次就被打回 26 键，重启后更是回不到） */
  public static resetSession(): void {
    ImeState.setCode('');
    const base = ImeState.baseMode();
    AppStorage.setOrCreate(ImeState.MODE, base);
    AppStorage.setOrCreate(ImeState.PREV_MODE, base);
    AppStorage.setOrCreate(ImeState.SHIFT, ImeState.SHIFT_OFF);
    AppStorage.setOrCreate(ImeState.SYMBOL_LOCK, false);
    AppStorage.setOrCreate(ImeState.CLIP_OPEN, -1);
    AppStorage.setOrCreate(ImeState.DESKTOP_HIGHLIGHT, -1);
    AppStorage.setOrCreate(ImeState.DESKTOP_PAGE, 0);
    // 悬浮编辑框随会话结束一起丢（同安卓 onFinishInputView → closeEditor）
    AppStorage.setOrCreate(ImeState.EDIT_OPEN, false);
    AppStorage.setOrCreate(ImeState.EDIT_KIND, '');
    AppStorage.setOrCreate(ImeState.EDIT_INDEX, -1);
    AppStorage.setOrCreate(ImeState.EDIT_FROM, '');
    AppStorage.setOrCreate(ImeState.EDIT_TEXT, '');
    AppStorage.setOrCreate(ImeState.EDIT_CODE, '');
    AppStorage.setOrCreate(ImeState.EDIT_GROUP, '');
    AppStorage.setOrCreate(ImeState.EDIT_NEW_GROUP, '');
    AppStorage.setOrCreate(ImeState.EDIT_CREATING, false);
    AppStorage.setOrCreate(ImeState.EDIT_FIELD, ImeState.EDIT_FIELD_TEXT);
    AppStorage.setOrCreate(ImeState.EDIT_CURSOR, 0);
    AppStorage.setOrCreate<string[]>(ImeState.EDIT_GROUPS, []);
    AppStorage.setOrCreate(ImeState.EDIT_MAX, 500);
  }

  // ---------- 变了才写的守卫：AppStorage.setOrCreate 值没变也会惊动一串订阅组件，
  //  打字时一帧十来个键全写一遍，键盘与顶区就每键白白重建一轮 ----------

  private static setString(key: string, value: string): void {
    if ((AppStorage.get<string>(key) ?? '') !== value) {
      AppStorage.setOrCreate(key, value);
    }
  }

  private static setNumber(key: string, value: number): void {
    if ((AppStorage.get<number>(key) ?? 0) !== value) {
      AppStorage.setOrCreate(key, value);
    }
  }

  private static setBool(key: string, value: boolean): void {
    if ((AppStorage.get<boolean>(key) ?? false) !== value) {
      AppStorage.setOrCreate(key, value);
    }
  }

  /** 字符串数组：逐项比对（候选一页就十几条，比整份换新实例再让组件重建便宜） */
  private static setStringArray(key: string, value: string[]): void {
    const cur = AppStorage.get<string[]>(key) ?? [];
    if (cur.length === value.length) {
      let same = true;
      for (let i = 0; i < value.length; i++) {
        if (cur[i] !== value[i]) {
          same = false;
          break;
        }
      }
      if (same) {
        return;
      }
    }
    AppStorage.setOrCreate(key, value);
  }

  public static setCode(code: string): void {
    ImeState.setString(ImeState.CODE, code);
    ImeState.setBool(ImeState.HAS_COMPOSITION, code.length > 0);
    if (code.length === 0) {
      ImeState.setStringArray(ImeState.CANDIDATE_KEY, []);
      AppStorage.setOrCreate<NativeCandidate[]>(ImeState.CANDIDATE_FULL, []);
      ImeState.setStringArray(ImeState.CANDIDATE_SENSES, []);
      ImeState.setString(ImeState.PREEDIT, '');
      ImeState.setBool(ImeState.HAS_CANDIDATES, false);
      // 组句清空后不再处于算式 / 码点模式（applyFrame 随后会按帧重设）
      ImeState.setBool(ImeState.EXPRESSION, false);
    }
  }

  /** 把 Core 的一帧写进界面状态（ImeSession 上屏完调用） */
  public static applyFrame(frame: NativeFrame): void {
    const composing = frame.preedit.length > 0;
    ImeState.setCode(composing ? frame.preedit : '');
    ImeState.setString(ImeState.PREEDIT, frame.preedit);
    ImeState.setNumber(ImeState.PREEDIT_CURSOR, frame.preedit_cursor);
    // 虚拟键盘候选与展开面板只显示第一条译文（更多的长按气泡里看）；桌面候选窗由 Rust 位图显示两条
    const senses = frame.candidates.map((c: NativeCandidate): string => {
      if (c.senses.length === 0) {
        return '';
      }
      const sense = c.senses[0];
      // Rust Option<&str> 序列化出来是 null 不是 undefined，这里不能直接判 undefined
      const raw = sense.pos;
      const pos: string = raw !== undefined && raw !== null ? raw : '';
      return pos.length > 0 ? `${pos} ${sense.text}` : sense.text;
    });
    const texts: string[] = [];
    for (const c of frame.candidates) {
      texts.push(c.text);
    }
    ImeState.setStringArray(ImeState.CANDIDATE_KEY, texts);
    AppStorage.setOrCreate<NativeCandidate[]>(ImeState.CANDIDATE_FULL, frame.candidates);
    ImeState.setStringArray(ImeState.CANDIDATE_SENSES, senses);
    ImeState.setStringArray(ImeState.PINYIN_CHOICES, frame.pinyin_choices);
    ImeState.setString(ImeState.NOTICE, frame.notice);
    ImeState.setBool(ImeState.EXPRESSION, frame.expression);
    ImeState.setBool(ImeState.SINGLE_CHARS, frame.single_chars);
    ImeState.setBool(ImeState.HAS_COMPOSITION, composing);
    ImeState.setBool(ImeState.HAS_CANDIDATES, texts.length > 0);
    // 桌面候选窗（M7.2）：候选整份换过，高亮与页码回起点
    ImeState.setNumber(ImeState.DESKTOP_HIGHLIGHT, -1);
    ImeState.setNumber(ImeState.DESKTOP_PAGE, 0);
    if (frame.commit.length > 0) {
      AppStorage.setOrCreate<number>(ImeState.HANDWRITE_COMMIT,
        (AppStorage.get<number>(ImeState.HANDWRITE_COMMIT) ?? 0) + 1);
    }
  }

  /** 是否在组字中（候选条替换工具栏） */
  public static hasComposition(): boolean {
    return AppStorage.get<boolean>(ImeState.HAS_COMPOSITION) ?? false;
  }

  /** 当前组句是否处于算式 / 码点模式（数字、运算符、字母要交进引擎缓冲区） */
  public static expression(): boolean {
    return AppStorage.get<boolean>(ImeState.EXPRESSION) ?? false;
  }

  /** 读当前候选（组件与动作层共用） */
  public static candidates(): string[] {
    return AppStorage.get<string[]>(ImeState.CANDIDATE_KEY) ?? [];
  }

  public static clips(): ClipItem[] {
    return AppStorage.get<ClipItem[]>(ImeState.CLIPS) ?? [];
  }

  public static phrases(): PhraseItem[] {
    return AppStorage.get<PhraseItem[]>(ImeState.PHRASES) ?? [];
  }

  public static mode(): string {
    return AppStorage.get<string>(ImeState.MODE) ?? ImeState.MODE_QWERTY;
  }

  /** 通知所有订阅了 REVISION 的页面重读数据（设置写盘、快照更新、收到另一端的变更通知时调） */
  public static bumpRevision(): void {
    const next = (AppStorage.get<number>(ImeState.REVISION) ?? 0) + 1;
    AppStorage.setOrCreate(ImeState.REVISION, next);
  }
}
