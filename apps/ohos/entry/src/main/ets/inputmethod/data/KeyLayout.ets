/**
 * 键位表：26 键、九宫格、数字、符号与注音，尺寸与角标按原型 k01/k03（docs/design/prototype）。
 * 键宽只描述「比例」：weight > 0 的键平分剩余宽度，weight = 0 的键用固定 width。
 * 实际像素由 KeyboardBoard（26 键 / 注音 / 符号键盘）与 NineKeyKeyboard 按面板宽度算出来
 * 再传给 KeyCap（layoutRows 同时给出键面左边缘，宽屏时拆左右两段），
 * 这样不会被 Row 的默认测量撑破（旧版靠 layoutWeight 会溢出、把删除键挤出屏幕）。
 */
import { ImeSession } from '../model/ImeSession';
import { EDITOR_AREA_VP, FLOAT_BAR_VP, FLOAT_BOTTOM_BAR_VP, ImeState, OHOS_BAR_VP, PREEDIT_BAND_VP } from '../model/ImeState';

/** 键的行为类型 */
export enum KeyAct {
  /** 字母 */
  CHAR,
  /** 九宫格数字 */
  T9,
  /** 标点 */
  PUNCT,
  /** 大写 */
  SHIFT,
  /** 退格 */
  BACKSPACE,
  /** 空格 */
  SPACE,
  /** 回车 */
  ENTER,
  /** 中英切换 */
  CHINESE,
  /** 分词 */
  SPLIT,
  /** 重输 */
  REINPUT,
  /** 进 26 键符号键盘（「符」键） */
  SYMBOL,
  /** 进完整符号面板（符号键盘里的「更多」） */
  MORE_SYMBOL,
  /** 进数字九宫格（26 键与九宫格的「123」都走这里） */
  NUMBER,
  /** 回上一层键盘形态（数字键盘的「返回」） */
  BACK_PANEL,
  /** 26 键 / 九宫格切换 */
  SWITCH_KB,
  /** 收起键盘 */
  COLLAPSE,
  /** 切换系统输入法（地球，仅提示条态用） */
  LANG,
  /** 语音（打开语音未配置提示条） */
  VOICE,
  /** 成对符号：data 是整对（如 “”），上屏一对、光标退回中间（符号键盘的引号键） */
  PAIR,
  /** 符号原文上屏：点的是什么字符就上什么字符（符号键盘、数字键盘；不走引擎转换） */
  SYM,
  /** 无动作（符号键盘的行首标签） */
  NONE
}

/** 键的风格 */
export enum KeyStyle {
  /** 普通白键 */
  NORMAL,
  /** 功能键（灰） */
  FN,
  /** 强调键（分词） */
  ACCENT,
  /** 回车（品牌绿） */
  ENTER
}

/** 键定义 */
export class KeyDef {
  public act: KeyAct = KeyAct.CHAR;
  /** 行为参数：字母 / 数字 / 标点原文 */
  public data: string = '';
  /** 文本标签；为空时用 icon */
  public label: string = '';
  /** 内置符号图标（sys.symbol） */
  public icon: Resource | undefined = undefined;
  /** 激活态图标（大写键点亮时用） */
  public iconFill: Resource | undefined = undefined;
  /** 左上角标（数字行） */
  public sub: string = '';
  /** 顶部居中提示（上排符号） */
  public hint: string = '';
  /** 弹性宽度权重；> 0 时和同排其它弹性键平分剩余宽度 */
  public weight: number = 0;
  /** 固定宽（vp）；weight = 0 时生效 */
  public width: number = 0;
  public style: KeyStyle = KeyStyle.NORMAL;
  /** 字号缩放 */
  public fontScale: number = 1;
  /** 是可打字的字符键（按下时出气泡、可进组字） */
  public letter: boolean = false;
  /** 键面显示用（大写态时字母键要显示大写） */
  public upper: boolean = false;
  /** 长按气泡里的候选字符（字母键是「大写、角标、小写」）；空表示只有单字放大气泡 */
  public choices: string[] = [];
  /** 长按气泡不滑时默认选中第几个（字母键是角标） */
  public initialChoice: number = 0;

  public static flex(act: KeyAct, data: string, label: string, style: KeyStyle = KeyStyle.NORMAL,
    weight: number = 1, fontScale: number = 1): KeyDef {
    const k = new KeyDef();
    k.act = act;
    k.data = data;
    k.label = label;
    k.style = style;
    k.weight = weight;
    k.fontScale = fontScale;
    return k;
  }

  public static fixed(act: KeyAct, data: string, label: string, style: KeyStyle,
    width: number, fontScale: number = 1): KeyDef {
    const k = KeyDef.flex(act, data, label, style, 0, fontScale);
    k.width = width;
    return k;
  }

  /** 键面文字：字母键跟随大写态 */
  public text(): string {
    if (this.upper) {
      return this.label.toUpperCase();
    }
    return this.label;
  }
}

/** 派发按键：KeyCap 统一调这里 */
export function fireKey(k: KeyDef): void {
  switch (k.act) {
    case KeyAct.CHAR:
      ImeSession.inputChar(k.data);
      break;
    case KeyAct.T9:
      ImeSession.inputT9(k.data);
      break;
    case KeyAct.PUNCT:
      ImeSession.inputPunct(k.data);
      break;
    case KeyAct.SYM:
      ImeSession.inputSym(k.data);
      break;
    case KeyAct.PAIR:
      ImeSession.inputPair(k.data);
      break;
    case KeyAct.NONE:
      // 行首标签这类无动作键：点了什么也不做（之前误并进 toggleShift）
      break;
    case KeyAct.SHIFT:
      ImeSession.toggleShift();
      break;
    case KeyAct.BACKSPACE:
      ImeSession.backspace();
      break;
    case KeyAct.SPACE:
      ImeSession.space();
      break;
    case KeyAct.ENTER:
      ImeSession.enter();
      break;
    case KeyAct.CHINESE:
      ImeSession.toggleChinese();
      break;
    case KeyAct.SPLIT:
      ImeSession.split();
      break;
    case KeyAct.REINPUT:
      ImeSession.reinput();
      break;
    case KeyAct.SYMBOL:
      // 26 键先进符号键盘；九宫格 / 数字键盘直接进完整符号列表
      if (ImeState.mode() === ImeState.MODE_QWERTY) {
        ImeSession.openSymbolPad();
      } else {
        ImeSession.openSymbol(0);
      }
      break;
    case KeyAct.MORE_SYMBOL:
      ImeSession.openSymbol(0);
      break;
    case KeyAct.NUMBER:
      ImeSession.openNumberPad();
      break;
    case KeyAct.BACK_PANEL:
      ImeSession.backToPrevMode();
      break;
    case KeyAct.SWITCH_KB:
      ImeSession.switchKeyboard();
      break;
    case KeyAct.COLLAPSE:
      ImeSession.collapse();
      break;
    case KeyAct.VOICE:
      ImeSession.openVoice();
      break;
    case KeyAct.LANG:
    default:
      break;
  }
}

const ROW1_NUMS: string[] = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'];
const ROW1: string[] = ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'];
const ROW2: string[] = ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'];
const ROW2_HINTS_ZH: string[] = ['~', '!', '@', '#', '%', '“', '”', '*', '?'];
const ROW2_HINTS_EN: string[] = ['~', '!', '@', '#', '%', "'", '&', '*', '?'];
const ROW3: string[] = ['z', 'x', 'c', 'v', 'b', 'n', 'm'];
const ROW3_HINTS: string[] = ['(', ')', '-', '_', ':', ';', '/'];

/** 26 键四行键位（宽与角标按原型 k01）；英文态用半角逗号句点与英文角标（对齐安卓 KeyboardLayout.qwerty） */
export function qwertyRows(chinese: boolean = true): KeyDef[][] {
  const rows: KeyDef[][] = [];
  const row2Hints = chinese ? ROW2_HINTS_ZH : ROW2_HINTS_EN;

  const row1: KeyDef[] = [];
  for (let i = 0; i < ROW1.length; i++) {
    const k = KeyDef.flex(KeyAct.CHAR, ROW1[i], ROW1[i], KeyStyle.NORMAL, 1);
    k.sub = ROW1_NUMS[i];
    k.letter = true;
    k.upper = true;
    // 长按气泡：大写、角标数字、小写；不滑抬手出角标（同安卓 Letter.choices）
    k.choices = [ROW1[i].toUpperCase(), ROW1_NUMS[i], ROW1[i]];
    k.initialChoice = 1;
    row1.push(k);
  }
  rows.push(row1);

  const row2: KeyDef[] = [];
  for (let i = 0; i < ROW2.length; i++) {
    const k = KeyDef.flex(KeyAct.CHAR, ROW2[i], ROW2[i], KeyStyle.NORMAL, 1);
    k.hint = row2Hints[i];
    k.letter = true;
    k.upper = true;
    k.choices = [ROW2[i].toUpperCase(), row2Hints[i], ROW2[i]];
    k.initialChoice = 1;
    row2.push(k);
  }
  rows.push(row2);

  const shift = KeyDef.fixed(KeyAct.SHIFT, '', '', KeyStyle.FN, 44);
  shift.icon = $r('sys.symbol.arrowshape_up');
  shift.iconFill = $r('sys.symbol.arrowshape_up_frame_fill');
  const row3: KeyDef[] = [shift];
  for (let i = 0; i < ROW3.length; i++) {
    const k = KeyDef.flex(KeyAct.CHAR, ROW3[i], ROW3[i], KeyStyle.NORMAL, 1);
    k.hint = ROW3_HINTS[i];
    k.letter = true;
    k.upper = true;
    k.choices = [ROW3[i].toUpperCase(), ROW3_HINTS[i], ROW3[i]];
    k.initialChoice = 1;
    row3.push(k);
  }
  const del = KeyDef.fixed(KeyAct.BACKSPACE, '', '', KeyStyle.FN, 44);
  del.icon = $r('sys.symbol.delete_left');
  row3.push(del);
  rows.push(row3);

  const symbolKey = KeyDef.fixed(KeyAct.SYMBOL, '', '符', KeyStyle.FN, 32, 0.8);
  const numberKey = KeyDef.fixed(KeyAct.NUMBER, '', '123', KeyStyle.FN, 44, 0.78);
  const spaceKey = KeyDef.flex(KeyAct.SPACE, '', '青简', KeyStyle.NORMAL, 1, 0.82);
  const chineseKey = KeyDef.fixed(KeyAct.CHINESE, '', '', KeyStyle.FN, 42);
  const enterKey = KeyDef.fixed(KeyAct.ENTER, '', '', KeyStyle.ENTER, 56);
  enterKey.icon = $r('sys.symbol.return_down_left');
  rows.push(mainBottomRow(chinese));
  return rows;
}

/** 26 键与注音共用的底行：符 / 123 / ，空格 。/ 中 / ⏎；英文态为 !?# / 123 / , 空格 . / 中 / ⏎ */
function mainBottomRow(chinese: boolean = true): KeyDef[] {
  const symbolKey = KeyDef.fixed(KeyAct.SYMBOL, '', '符', KeyStyle.FN, 32, 0.8);
  const numberKey = KeyDef.fixed(KeyAct.NUMBER, '', '123', KeyStyle.FN, 44, 0.78);
  const spaceKey = KeyDef.flex(KeyAct.SPACE, '', '青简', KeyStyle.NORMAL, 1, 0.82);
  const chineseKey = KeyDef.fixed(KeyAct.CHINESE, '', '', KeyStyle.FN, 42);
  const enterKey = KeyDef.fixed(KeyAct.ENTER, '', '', KeyStyle.ENTER, 56);
  enterKey.icon = $r('sys.symbol.return_down_left');
  const comma = chinese ? punctKey('，', 30) : KeyDef.fixed(KeyAct.PUNCT, ',', ',', KeyStyle.NORMAL, 30);
  const period = chinese ? punctKey('。', 26) : KeyDef.fixed(KeyAct.PUNCT, '.', '.', KeyStyle.NORMAL, 26);
  return [symbolKey, numberKey, comma, spaceKey, period, chineseKey, enterKey];
}

/** 中文标点键的全角样子与对应的半角字符（对齐安卓 KeyboardLayout.PUNCTUATION） */
const PUNCT_PAIRS: string[][] = [['，', ','], ['。', '.'], ['？', '?'], ['！', '!'], ['：', ':']];

/** 全角标点开关的当前值（AppStorage，ImePrefs 写、syncEngine 跨进程刷新） */
function fullWidthOn(): boolean {
  return AppStorage.get<boolean>(ImeState.FULL_WIDTH) ?? true;
}

/** 中文标点键：全角开着印全角的样子、关着印半角；data 恒为半角码，
 *  全 / 半角转换交给 Core（开关在引擎里热生效）。之前句号键直接传 '。'，
 *  开关关了也照样出全角——键面与上屏都看不到开关的效果。 */
export function punctKey(full: string, width: number): KeyDef {
  const hit = PUNCT_PAIRS.find((p: string[]): boolean => p[0] === full || p[1] === full);
  if (hit === undefined) {
    // 、… 这类没有半角对应的：原样上屏，键面不随开关变
    return KeyDef.fixed(KeyAct.PUNCT, full, full, KeyStyle.NORMAL, width);
  }
  const label = fullWidthOn() ? hit[0] : hit[1];
  return KeyDef.fixed(KeyAct.PUNCT, hit[1], label, KeyStyle.NORMAL, width);
}

/** 行尾缩进：第二行左右各内缩 16，其余 5（原型 .kr 的 padding） */
export function rowInset(rowIndex: number): number {
  return rowIndex === 1 ? 16 : 5;
}

// ---------- 键盘排版：键位格子与宽屏左右分离 ----------
//
// 点击热区按「格子」算：一行的格子把键距、行缩进与板边距都吃掉，键面仍然画在原来的位置
// （格子比键面大，多出来的部分透明）。旧版把键距留给 Row 的 space、行间留给 margin，
// 手指落在键与键之间就没人接事件——真机上表现为「点了没反应」。

/** 面板宽到多少（vp）就在左右两侧分开：平板竖屏 800 左右，横屏更宽；手机竖屏不到 400 */
export const SPLIT_MIN_W: number = 600;

/** 分离键盘单个键面的最大宽度（vp）：宽屏上不把键面拉成一块大板 */
const SPLIT_MAX_KEY_W: number = 56;

/** 分离键盘中间至少留出的空白（vp） */
const SPLIT_MIN_MID: number = 72;

/** 手机 26 键的字母键宽（vp）：分离键盘拿它当基准，按比例放大删除 / 回车 / shift 这类固定宽键 */
const PHONE_KEY_UNIT: number = 30;

/** 固定宽键在宽屏分离里的最大放大倍数：键面宽了但别把功能键撑成一块板 */
const SPLIT_FIXED_MAX_SCALE: number = 1.7;

/** 一行里的一段（整行不分离时只有一段；分离时左右各一段） */
export class RowSegment {
  public keys: KeyDef[] = [];
  /** 每个键的键面宽 */
  public widths: number[] = [];
  /** 每个键键面左边缘在面板内的 x（长按气泡贴边夹紧用） */
  public lefts: number[] = [];
  /** 段在面板内的起点 x 与宽度 */
  public start: number = 0;
  public inner: number = 0;
  /** 段左右内缩：外边含板边距与行缩进，内边（朝中间空白）为 0 */
  public edgeL: number = 0;
  public edgeR: number = 0;
  /** 固定宽键排不满时贴右排（分离键盘右半区，外侧与屏幕边对齐） */
  public alignEnd: boolean = false;
}

/** 整块键盘的排版结果：每行一段或两段 */
export class BoardLayout {
  public split: boolean = false;
  public rows: RowSegment[][] = [];
}

/** 一行里有没有空格键（分离键盘要给另一边补一个） */
function hasSpace(keys: KeyDef[]): boolean {
  for (let i = 0; i < keys.length; i++) {
    if (keys[i].act === KeyAct.SPACE) {
      return true;
    }
  }
  return false;
}

/**
 * 一排键的实际宽度，固定宽键按 fixedScale 放大（分离键盘上用）：
 * 弹性键平分扣掉固定宽键后的剩余宽度。
 */
export function rowWidthsScaled(row: KeyDef[], inner: number, gap: number,
  fixedScale: number): number[] {
  let fixedSum = 0;
  let weightSum = 0;
  for (let i = 0; i < row.length; i++) {
    const k = row[i];
    if (k.weight > 0) {
      weightSum += k.weight;
    } else {
      fixedSum += k.width;
    }
  }
  const flexTotal = Math.max(0, inner - fixedSum * fixedScale - gap * (row.length - 1));
  const unit = weightSum > 0 ? flexTotal / weightSum : 0;
  const out: number[] = [];
  for (let i = 0; i < row.length; i++) {
    const k = row[i];
    out.push(k.weight > 0 ? unit * k.weight : k.width * fixedScale);
  }
  return out;
}

function makeSegment(keys: KeyDef[], start: number, inner: number, gap: number,
  edgeL: number, edgeR: number, alignEnd: boolean, scaleFixed: boolean): RowSegment {
  const seg = new RowSegment();
  seg.keys = keys;
  seg.start = start;
  seg.inner = inner;
  seg.edgeL = edgeL;
  seg.edgeR = edgeR;
  seg.alignEnd = alignEnd;
  const avail = Math.max(20, inner - edgeL - edgeR);
  // 分离键盘的字母键变宽了（每半区键数少），固定宽键（⌫ / ⏎ / shift / 符 / 中）要按
  // 字母键与手机键宽的比例一起放大，否则宽屏上只有功能键还是手机尺寸，显得特别小。
  let fixedScale = 1;
  let fixedSum = 0;
  let weightSum = 0;
  for (let i = 0; i < keys.length; i++) {
    if (keys[i].weight > 0) {
      weightSum += keys[i].weight;
    } else {
      fixedSum += keys[i].width;
    }
  }
  if (scaleFixed && fixedSum > 0 && weightSum > 0) {
    const gapSum = gap * (keys.length - 1);
    const plain = rowWidths(keys, avail, gap);
    let unitSum = 0;
    for (let i = 0; i < keys.length; i++) {
      if (keys[i].weight > 0) {
        unitSum += plain[i] / keys[i].weight;
      }
    }
    // 放大倍数上限再压一道：弹性键（空格等）至少留一个手机键宽，别被功能键挤没
    const roomCap = Math.max(1,
      (avail - gapSum - PHONE_KEY_UNIT * weightSum) / fixedSum);
    fixedScale = Math.min(SPLIT_FIXED_MAX_SCALE, roomCap,
      Math.max(1, unitSum / weightSum / PHONE_KEY_UNIT));
  }
  seg.widths = fixedScale > 1
    ? rowWidthsScaled(keys, avail, gap, fixedScale)
    : rowWidths(keys, avail, gap);
  let used = gap * (keys.length - 1);
  for (let i = 0; i < seg.widths.length; i++) {
    used += seg.widths[i];
  }
  const slack = alignEnd ? Math.max(0, avail - used) : 0;
  let x = start + edgeL + slack;
  for (let i = 0; i < seg.widths.length; i++) {
    seg.lefts.push(x);
    x += seg.widths[i] + gap;
  }
  return seg;
}

/** 一侧几个键在最大键宽下的自然宽度（含外侧留白） */
function halfNatural(count: number, gap: number, edge: number): number {
  return count * SPLIT_MAX_KEY_W + Math.max(0, count - 1) * gap + edge;
}

/** 分离键盘每半区的宽度：取各行较宽一侧的自然宽度，再夹到面板里（中间留白不小于下限） */
function splitHalfW(rows: KeyDef[][], panelW: number, gap: number, boardPad: number,
  insets: number[]): number {
  const minMid = Math.max(SPLIT_MIN_MID, panelW * 0.12);
  let natural = 0;
  for (let r = 0; r < rows.length; r++) {
    const n = rows[r].length;
    if (n < 2) {
      continue;
    }
    const idx = Math.ceil(n / 2);
    const edge = boardPad + (r < insets.length ? insets[r] : 0);
    natural = Math.max(natural, halfNatural(idx, gap, edge));
    natural = Math.max(natural, halfNatural(n - idx, gap, edge));
  }
  const limit = Math.max(0, (panelW - minMid) / 2);
  return Math.min(natural, limit);
}

/**
 * 整块键盘排版。split 为 true 时每行拆成左右两段贴两侧，
 * 中间留白 = 面板宽 − 2 × 半区宽；为 false 时整行一段（外侧内缩为板边距 + 行缩进）。
 */
export function layoutRows(rows: KeyDef[][], panelW: number, gap: number, boardPad: number,
  insets: number[], split: boolean): BoardLayout {
  const out = new BoardLayout();
  out.split = split;
  if (!split) {
    for (let r = 0; r < rows.length; r++) {
      const edge = boardPad + (r < insets.length ? insets[r] : 0);
      out.rows.push([makeSegment(rows[r], 0, panelW, gap, edge, edge, false, false)]);
    }
    return out;
  }
  const half = splitHalfW(rows, panelW, gap, boardPad, insets);
  const rightStart = panelW - half;
  for (let r = 0; r < rows.length; r++) {
    const row = rows[r];
    const n = row.length;
    const edge = boardPad + (r < insets.length ? insets[r] : 0);
    const idx = Math.min(n, Math.max(1, Math.ceil(n / 2)));
    let leftKeys = row.slice(0, idx);
    let rightKeys = row.slice(idx);
    // 空格两边各一个：底行只把空格分到一遍时，给另一遍补一个同样的空格键
    // （两个拇指都够得着，也不让那一半的底行空出一大块）。只有一行真拆成两段时才补。
    if (idx > 0 && idx < n) {
      for (let i = 0; i < row.length; i++) {
        if (row[i].act !== KeyAct.SPACE) {
          continue;
        }
        if (i < idx) {
          if (!hasSpace(rightKeys)) {
            rightKeys = [row[i]].concat(rightKeys);
          }
        } else if (!hasSpace(leftKeys)) {
          leftKeys = leftKeys.concat([row[i]]);
        }
        break;
      }
    }
    const segs: RowSegment[] = [];
    if (leftKeys.length > 0) {
      segs.push(makeSegment(leftKeys, 0, half, gap, edge, 0, false, true));
    }
    if (rightKeys.length > 0) {
      segs.push(makeSegment(rightKeys, rightStart, half, gap, 0, edge, true, true));
    }
    out.rows.push(segs.length > 0 ? segs
      : [makeSegment(row, rightStart, half, gap, 0, edge, true, true)]);
  }
  return out;
}

/** 宽屏是否做左右分离（悬浮键盘不分离：窗口本身已经收窄） */
export function splitActive(panelW: number): boolean {
  const floating = AppStorage.get<boolean>(ImeState.KB_FLOAT) ?? false;
  return !floating && panelW >= SPLIT_MIN_W;
}

/** 键盘左右外边距（vp）：26 键 / 注音 / 符号键盘共用 */
export const BOARD_PAD: number = 3;

/** 键距与行间（vp）：26 键 / 注音 / 符号键盘共用 */
export const BOARD_GAP: number = 5;

/**
 * 一种键盘形态的键位表。
 * kind 由 KeyboardBoard 的构造参数给定，同一个实例不会变；中文、全角标点这些
 * 会变的开关由组件用 @StorageProp 订阅后自己重取，避免普通变量不随父组件同步。
 */
export function boardRows(kind: string, chinese: boolean): KeyDef[][] {
  if (kind === 'zhuyin') {
    return zhuyinRows();
  }
  if (kind === 'symbolPad') {
    return symbolPadRows(chinese);
  }
  return qwertyRows(chinese);
}

/** 一种键盘形态各行两端的行缩进（26 键第二行 16，其余 5；注音与符号键盘 0） */
export function boardInsets(kind: string): number[] {
  if (kind === 'zhuyin') {
    return [0, 0, 0, 0, 0];
  }
  if (kind === 'symbolPad') {
    return [0, 0, 0, 0];
  }
  return [rowInset(0), rowInset(1), rowInset(2), rowInset(3)];
}

/** 一排键高：面板总高减去顶部条后按行数平分（注音五行，其余四行） */
export function boardKeyH(kind: string, panelH: number, resize: boolean): number {
  const area = keyboardAreaVp(panelH, resize);
  if (kind === 'zhuyin') {
    return Math.max(26, (area - BOARD_GAP * 4) / 5);
  }
  return Math.max(30, (area - BOARD_GAP * 3) / 4);
}

// ---------- 注音大千键盘（方案 zhuyin 的中文态；键位对齐安卓 KeyboardLayout.zhuyin） ----------

/** 大千键位：注音符号与它在电脑键盘上的键，一行行对齐（同 Core 的 `zhuyin::layout::map_key`，
 *  data 发的就是那个 ASCII 码，引擎解码成注音）。 */
const ZHUYIN_CODES: string[] = ['1234567890-', 'qwertyuiop', 'asdfghjkl;', 'zxcvbnm,./'];
const ZHUYIN_SYMBOLS: string[] = ['ㄅㄉˇˋㄓˊ˙ㄚㄞㄢㄦ', 'ㄆㄊㄍㄐㄔㄗㄧㄛㄟㄣ',
  'ㄇㄋㄎㄑㄕㄘㄨㄜㄠㄤ', 'ㄈㄌㄏㄒㄖㄙㄩㄝㄡㄥ'];

/** 注音键：键面印注音符号，左上角标是大千键位的 ASCII 码（会上屏的那个码）。
 *  长按气泡选键面上显示的备用字符：注音符号（不滑抬手默认，同直接敲键）与左上角标的大千码；
 *  选中大千码字母（大小写都算）直接上屏，不进注音组字 */
function zhuyinKey(code: string, symbol: string, weight: number): KeyDef {
  const k = KeyDef.flex(KeyAct.CHAR, code, symbol, KeyStyle.NORMAL, weight);
  k.sub = code;
  k.letter = true;
  k.choices = [symbol, code];
  k.initialChoice = 0;
  return k;
}

/** 注音四行键位：首行 11 键平分自然略窄；末行十键缩 0.85 给删除让位（同安卓）。
 *  空格键是一声（组字中还缺声调时，引擎在 Session::space 里补）。 */
export function zhuyinRows(): KeyDef[][] {
  const rows: KeyDef[][] = [];
  for (let r = 0; r < ZHUYIN_CODES.length; r++) {
    const codes = ZHUYIN_CODES[r];
    const symbols = ZHUYIN_SYMBOLS[r];
    const row: KeyDef[] = [];
    for (let i = 0; i < codes.length; i++) {
      row.push(zhuyinKey(codes[i], symbols[i], r === 3 ? 0.85 : 1));
    }
    if (r === 3) {
      const del = KeyDef.fixed(KeyAct.BACKSPACE, '', '', KeyStyle.FN, 44);
      del.icon = $r('sys.symbol.delete_left');
      row.push(del);
    }
    rows.push(row);
  }
  rows.push(mainBottomRow());
  return rows;
}

/** 顶部条内容高度（vp）：候选条去掉独立拼音行与逐字拼音标注后 42 × max(1, 候选字号档)，工具栏与候选条同高 */
export function topStripContentVp(): number {
  const scale = AppStorage.get<number>(ImeState.CANDIDATE_SCALE) ?? 1;
  return 42 * Math.max(1, scale);
}

/** 键盘高度调节时多出的把手条（vp） */
export const RESIZE_STRIP_VP: number = 56;

/** 键盘可用高度（vp）：必须等于键区容器（layoutWeight(1)）真实分到的高度——
 *  面板总高减去顶部条（内容 + 上下外边距）与开源鸿蒙底栏。
 *  绝不能用 Math.max(150, ...) 硬撑：横屏面板本身很矮时，容器只分到 40vp，
 *  这里却声明 150vp，键高按 150 算出来四行塞不进 40vp 的容器，键被压扁/重叠没法用。
 *  面板高还没测出来（<=0）时才用一个兜底值。 */
export function keyboardAreaVp(panelH: number, resize: boolean): number {
  const fit = AppStorage.get<boolean>(ImeState.FULL_FIT) ?? false;
  const floating = AppStorage.get<boolean>(ImeState.KB_FLOAT) ?? false;
  // 开源鸿蒙适配开着时底部拖动区并进 OhosBottomBar，不再另扣备用拖动条高度
  const floatBottom = floating && !fit ? FLOAT_BOTTOM_BAR_VP : 0;
  // 编辑框开着时顶部多一块悬浮编辑框，键区只分到剩下的高度
  const editing = (AppStorage.get<boolean>(ImeState.EDIT_OPEN) ?? false) ? EDITOR_AREA_VP : 0;
  const sysBottom = floating ? 0 : (AppStorage.get<number>(ImeState.SYS_BOTTOM_VP) ?? 0);
  const band = PREEDIT_BAND_VP;
  const used = topStripContentVp() + 11 + (fit ? OHOS_BAR_VP : 0) + (resize ? RESIZE_STRIP_VP : 0)
    + (floating ? FLOAT_BAR_VP + floatBottom : 0) + editing + sysBottom + band;
  if (panelH <= 0) {
    return 150;
  }
  // 与容器真实分配一致：不能小于 0，也不虚高
  return Math.max(0, panelH - used);
}

/**
 * 一排键的实际宽度：固定宽键占固定值，weight > 0 的键平分剩余宽度。
 * inner 是该排可用宽度（已扣掉左右缩进），gap 是键距。
 */
export function rowWidths(row: KeyDef[], inner: number, gap: number): number[] {
  let fixedSum = 0;
  let weightSum = 0;
  for (let i = 0; i < row.length; i++) {
    const k = row[i];
    if (k.weight > 0) {
      weightSum += k.weight;
    } else {
      fixedSum += k.width;
    }
  }
  const flexTotal = Math.max(0, inner - fixedSum - gap * (row.length - 1));
  const unit = weightSum > 0 ? flexTotal / weightSum : 0;
  const out: number[] = [];
  for (let i = 0; i < row.length; i++) {
    const k = row[i];
    out.push(k.weight > 0 ? unit * k.weight : k.width);
  }
  return out;
}

/** 九宫格左列：一列可上下滑的标点（对齐安卓 sidePunctuation 的 7 个；
 *  ，。？！：五个键面随全角开关换、上屏码恒为半角，、与 … 没有半角对应原样上屏） */
const NINE_SIDE: string[] = ['，', '。', '？', '！', '、', '：', '…'];

export function nineLeftCol(): KeyDef[] {
  return NINE_SIDE.map((s: string): KeyDef => {
    const k = punctKey(s, 0);
    k.weight = 1;
    k.style = KeyStyle.FN;
    return k;
  });
}

/** 九宫格长按气泡的候选：小写字母 + 数字 + 大写字母（abc2ABC，对齐安卓 Key.Digit），
 *  不滑直接抬手出数字。选中小写字母直接进拼音组字（与敲键一致，没在组句也开始组字）；数字先顶首选再上屏 */
function t9Choices(digit: string, letters: string): string[] {
  const lower = letters.toLowerCase();
  const out: string[] = [];
  for (let i = 0; i < lower.length; i++) {
    out.push(lower[i]);
  }
  out.push(digit);
  for (let i = 0; i < letters.length; i++) {
    out.push(letters[i]);
  }
  return out;
}

/** 九宫格 1 键（分词）长按气泡的候选：数字和几个常用符号（对齐安卓 Key.Digit('1')） */
const SPLIT_CHOICES: string[] = ['1', '@', '-', '_', '/'];

export function nineGridRows(): KeyDef[][] {
  const t9Labels: string[] = ['分词', 'ABC', 'DEF', 'GHI', 'JKL', 'MNO', 'PQRS', 'TUV', 'WXYZ'];
  const rows: KeyDef[][] = [];
  for (let r = 0; r < 3; r++) {
    const row: KeyDef[] = [];
    for (let c = 0; c < 3; c++) {
      const n: number = r * 3 + c + 1;
      if (n === 1) {
        const k = KeyDef.flex(KeyAct.SPLIT, '', '分词', KeyStyle.ACCENT, 1, 0.82);
        k.sub = '1';
        k.choices = SPLIT_CHOICES;
        row.push(k);
      } else {
        const k = KeyDef.flex(KeyAct.T9, String(n), t9Labels[n - 1], KeyStyle.NORMAL, 1, 0.85);
        k.sub = String(n);
        k.choices = t9Choices(String(n), t9Labels[n - 1]);
        k.initialChoice = t9Labels[n - 1].length;
        row.push(k);
      }
    }
    rows.push(row);
  }
  return rows;
}

export function nineRightCol(): KeyDef[] {
  const del = KeyDef.flex(KeyAct.BACKSPACE, '', '', KeyStyle.FN, 1);
  del.icon = $r('sys.symbol.delete_left');
  const redo = KeyDef.flex(KeyAct.REINPUT, '', '重输', KeyStyle.FN, 1, 0.78);
  return [del, redo, KeyDef.flex(KeyAct.T9, '0', '0', KeyStyle.NORMAL, 1)];
}

/** 九宫格底行：符 / 123 / 空格 / 中 / ⏎ */
export function nineBottomRow(): KeyDef[] {
  const enterKey = KeyDef.fixed(KeyAct.ENTER, '', '', KeyStyle.ENTER, 56);
  enterKey.icon = $r('sys.symbol.return_down_left');
  return [
    KeyDef.fixed(KeyAct.SYMBOL, '', '符', KeyStyle.FN, 44, 0.8),
    KeyDef.fixed(KeyAct.NUMBER, '', '123', KeyStyle.FN, 44, 0.78),
    KeyDef.flex(KeyAct.SPACE, '', '青简', KeyStyle.NORMAL, 1, 0.82),
    KeyDef.fixed(KeyAct.CHINESE, '', '', KeyStyle.FN, 42),
    enterKey
  ];
}

// ---------- 26 键符号键盘（「符」键直达，键位对齐安卓 symbols()） ----------

/** 数字行（中英共用） */
const SYM_DIGITS: string[] = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'];

function symRow(chars: string[]): KeyDef[] {
  return chars.map((s: string): KeyDef => KeyDef.flex(KeyAct.SYM, s, s, KeyStyle.NORMAL, 1, 1.1));
}

/** 符号键：点按上屏 data（看到的字符就是输出的字符）；长按气泡列 alt（对面的全 / 半角字符） */
class SymKey {
  public label: string = '';
  public data: string = '';
  public alt: string = '';

  constructor(label: string, data: string, alt: string) {
    this.label = label;
    this.data = data;
    this.alt = alt;
  }
}

/** 中文符号第一行：长按出半角（英文字符）；引号是成对键（一次上屏一对、光标落中间） */
const SYM_ZH_KEYS_ROW1: SymKey[] = [
  new SymKey('-', '-', '－'),
  new SymKey('/', '/', '／'),
  new SymKey('：', '：', ':'),
  new SymKey('；', '；', ';'),
  new SymKey('（', '（', '('),
  new SymKey('）', '）', ')'),
  new SymKey('—', '—', '-'),
  new SymKey('“”', '“”', '""'),
  new SymKey('@', '@', '＠'),
  new SymKey('…', '…', '...')
];

/** 中文符号第二行（剩下的字符 + 补几个额外成对键） */
const SYM_ZH_KEYS_ROW2: SymKey[] = [
  new SymKey('～', '～', '~'),
  new SymKey('、', '、', ','),
  new SymKey('？', '？', '?'),
  new SymKey('！', '！', '!'),
  new SymKey('.', '.', '。'),
  new SymKey('‘’', '‘’', "''"),
  new SymKey('《》', '《》', '<>'),
  new SymKey('【】', '【】', '[]')
];

/** 英文符号第一行：长按出全角（中文字符） */
const SYM_EN_KEYS_ROW1: SymKey[] = [
  new SymKey('-', '-', '－'),
  new SymKey('/', '/', '／'),
  new SymKey(':', ':', '：'),
  new SymKey(';', ';', '；'),
  new SymKey('(', '(', '（'),
  new SymKey(')', ')', '）'),
  new SymKey('_', '_', '＿'),
  new SymKey('$', '$', '￥'),
  new SymKey('&', '&', '＆'),
  new SymKey('""', '""', '“”')
];

/** 英文符号第二行（剩下的字符 + 补几个额外符号） */
const SYM_EN_KEYS_ROW2: SymKey[] = [
  new SymKey('~', '~', '～'),
  new SymKey('…', '…', '……'),
  new SymKey('@', '@', '＠'),
  new SymKey('?', '?', '？'),
  new SymKey('!', '!', '！'),
  new SymKey("''", "''", '‘’'),
  new SymKey('+', '+', '＋'),
  new SymKey('=', '=', '＝'),
  new SymKey('*', '*', '＊')
];

/** 符号键 → KeyDef：点按 SYM 原文上屏；两字符的成对符走 PAIR（上屏一对、光标退一格）；
 *  长按气泡只有一个候选 = 对面的全 / 半角字符（中文行长按出英文半角，英文行长按出中文全角） */
function symKeyRow(keys: SymKey[]): KeyDef[] {
  return keys.map((s: SymKey): KeyDef => {
    const k = KeyDef.flex(s.data.length > 1 ? KeyAct.PAIR : KeyAct.SYM, s.data, s.label,
      KeyStyle.NORMAL, 1, 1.1);
    k.choices = [s.alt];
    return k;
  });
}

/** 26 键符号键盘四行（布局不变，换中英字符集）：数字 / 标点行 / 长标点行 + ⌫ / 底行。
 *  点按原文上屏（看到的字符就是输出的字符）；中文行长按气泡出半角（英文字符），
 *  英文行长按气泡出全角（中文字符）；引号是成对键（一次上屏一对、光标落中间）。 */
export function symbolPadRows(chinese: boolean): KeyDef[][] {
  const rows: KeyDef[][] = [];
  rows.push(symRow(SYM_DIGITS));
  rows.push(symKeyRow(chinese ? SYM_ZH_KEYS_ROW1 : SYM_EN_KEYS_ROW1));

  const third = symKeyRow(chinese ? SYM_ZH_KEYS_ROW2 : SYM_EN_KEYS_ROW2);
  const del = KeyDef.fixed(KeyAct.BACKSPACE, '', '', KeyStyle.FN, 44);
  del.icon = $r('sys.symbol.delete_left');
  third.push(del);
  rows.push(third);

  const enterKey = KeyDef.fixed(KeyAct.ENTER, '', '', KeyStyle.ENTER, 56);
  enterKey.icon = $r('sys.symbol.return_down_left');
  rows.push([
    KeyDef.fixed(KeyAct.BACK_PANEL, '', '返回', KeyStyle.FN, 44, 0.78),
    KeyDef.fixed(KeyAct.MORE_SYMBOL, '', '更多', KeyStyle.FN, 44, 0.78),
    KeyDef.flex(KeyAct.SPACE, '', '空格', KeyStyle.NORMAL, 1, 0.82),
    KeyDef.fixed(KeyAct.CHINESE, '', '', KeyStyle.FN, 42),
    enterKey
  ]);
  return rows;
}

// ---------- 数字九宫格（「123」键直达，键位对齐安卓 numbers()） ----------

/** 数字键盘左列符号：跟九宫格拼音列同一个位置的竖列，可以上下滑 */
const NUMBER_SIDE: string[] = ['%', '/', '-', '+', '=', '*', ',', ':', '(', ')', '#', '$'];

export function numberLeftCol(): KeyDef[] {
  return NUMBER_SIDE.map((s: string): KeyDef => KeyDef.flex(KeyAct.SYM, s, s, KeyStyle.FN, 1));
}

/** 中间 3×3：1–9（0 在底行，与安卓一致） */
export function numberGridRows(): KeyDef[][] {
  const rows: KeyDef[][] = [];
  for (let r = 0; r < 3; r++) {
    const row: KeyDef[] = [];
    for (let c = 0; c < 3; c++) {
      const n: string = String(r * 3 + c + 1);
      row.push(KeyDef.flex(KeyAct.SYM, n, n, KeyStyle.NORMAL, 1, 0.95));
    }
    rows.push(row);
  }
  return rows;
}

/** 右列：删除 / 小数点 / @ */
export function numberRightCol(): KeyDef[] {
  const del = KeyDef.flex(KeyAct.BACKSPACE, '', '', KeyStyle.FN, 1);
  del.icon = $r('sys.symbol.delete_left');
  return [
    del,
    KeyDef.flex(KeyAct.SYM, '.', '.', KeyStyle.NORMAL, 1),
    KeyDef.flex(KeyAct.SYM, '@', '@', KeyStyle.NORMAL, 1)
  ];
}

/** 数字键盘底行：符 / 返回 / 0 / 空格 / ⏎；返回与 0、空格同为弹性等宽 */
export function numberBottomRow(): KeyDef[] {
  const enterKey = KeyDef.fixed(KeyAct.ENTER, '', '', KeyStyle.ENTER, 56);
  enterKey.icon = $r('sys.symbol.return_down_left');
  return [
    KeyDef.fixed(KeyAct.SYMBOL, '', '符', KeyStyle.FN, 44, 0.8),
    KeyDef.flex(KeyAct.BACK_PANEL, '', '返回', KeyStyle.FN, 1, 0.78),
    KeyDef.flex(KeyAct.SYM, '0', '0', KeyStyle.NORMAL, 1, 0.95),
    KeyDef.flex(KeyAct.SPACE, '', '空格', KeyStyle.NORMAL, 1, 0.82),
    enterKey
  ];
}
