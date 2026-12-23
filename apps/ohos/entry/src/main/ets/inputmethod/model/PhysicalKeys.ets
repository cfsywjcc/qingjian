/**
 * 物理键盘按键处理（M7.1/M7.2，docs/plan/ohos-core.md）：KeyboardDelegate.on('keyEvent') 的
 * 映射与执行。键码表见 @ohos.multimodalInput.keyCode；只处理 Action.DOWN（UP 只管
 * Shift 单击与成对消费），修饰键组合（Ctrl/Alt/Win/Fn）一律冒泡给应用。消费策略对标参考工程
 * inputMethod-ohos 的 KeyToString / KeyboardController 与 candidate-ui.md 的桌面键位表：
 * 字母 / 数字 / 标点 / 空格 / 回车 / 退格 / Esc 消费；桌面候选窗浮层（PHYS_KB）就绪后
 * ↑/↓ 移高亮（页边自动翻页）、PageUp/PageDown 翻页、←/→ 在组字中挪拼音光标。
 */
import { Action, KeyEvent } from '@kit.InputKit';
import { ImeSession } from './ImeSession';
import { ImeState } from './ImeState';
import { ImePrefs } from './ImePrefs';
import { NativeCandidate } from './Native';
import { DesktopRenderer } from './DesktopRenderer';

/** 键码（@ohos.multimodalInput.keyCode 摘录，26.0.0 SDK） */
const CODE_DIGIT_0: number = 2000;
const CODE_DIGIT_9: number = 2009;
const CODE_DPAD_UP: number = 2012;
const CODE_DPAD_DOWN: number = 2013;
const CODE_DPAD_LEFT: number = 2014;
const CODE_DPAD_RIGHT: number = 2015;
const CODE_COMMA: number = 2043;
const CODE_PERIOD: number = 2044;
const CODE_SHIFT_LEFT: number = 2047;
const CODE_SHIFT_RIGHT: number = 2048;
const CODE_TAB: number = 2049;
const CODE_SPACE: number = 2050;
const CODE_ENTER: number = 2054;
const CODE_DEL: number = 2055;
/** 半角符号区：GRAVE(2056) 到 PLUS(2066)，含 - = [ ] \ ; ' / @ + */
const CODE_GRAVE: number = 2056;
const CODE_MINUS: number = 2057;
const CODE_EQUALS: number = 2058;
const CODE_LEFT_BRACKET: number = 2059;
const CODE_RIGHT_BRACKET: number = 2060;
const CODE_SEMICOLON: number = 2062;
const CODE_SLASH: number = 2064;
const CODE_PLUS: number = 2066;
const CODE_PAGE_UP: number = 2068;
const CODE_PAGE_DOWN: number = 2069;
const CODE_ESCAPE: number = 2070;
const CODE_A: number = 2017;
const CODE_F: number = 2022;
const CODE_Z: number = 2042;

/** 桌面候选窗一页的候选数（与 qingjian-shell strip::desktop::DESKTOP_PAGE 一致） */
const DESKTOP_PAGE_SIZE: number = 9;

/** 标点键码 → [无 Shift 字符, 有 Shift 字符]（标准美式布局，2056–2066 + 逗号句号）。
 *  某些键盘 / 系统下 Shift+符号的 unicodeChar 是 0、或给的是下档字符，这时按键码 + shiftKey 兜底算出符号，
 *  避免把 '\0' 或下档字符当标点上屏（Shift+符号输不出就是它） */
const PUNCT_BY_CODE: Map<number, string[]> = new Map<number, string[]>([
  [2043, [',', '<']],   // COMMA
  [2044, ['.', '>']],   // PERIOD
  [2056, ['`', '~']],   // GRAVE
  [2057, ['-', '_']],   // MINUS
  [2058, ['=', '+']],   // EQUALS
  [2059, ['[', '{']],   // LEFT_BRACKET
  [2060, [']', '}']],   // RIGHT_BRACKET
  [2061, ['\\', '|']],  // BACKSLASH
  [2062, [';', ':']],   // SEMICOLON
  [2063, ["'", '"']],   // APOSTROPHE
  [2064, ['/', '?']],   // SLASH
  [2065, ['@', '@']],   // AT
  [2066, ['+', '+']]    // PLUS
]);

/** 大千注音占用的符号键：这些键在注音中文态下是注音符号（`-` ㄦ、`;` ㄤ、`,` ㄝ、`.` ㄡ、`/` ㄥ），
 *  不再当标点或翻页（同 Core `zhuyin::layout::map_key` 与桌面端约定） */
const ZHUYIN_PUNCT_BY_CODE: Map<number, string> = new Map<number, string>([
  [2043, ','],   // COMMA → ㄝ
  [2044, '.'],   // PERIOD → ㄡ
  [2057, '-'],   // MINUS → ㄦ
  [2062, ';'],   // SEMICOLON → ㄤ
  [2064, '/']    // SLASH → ㄥ
]);

/** 数字键 Shift 出的符号（标准美式布局）：1 ! 2 @ 3 # 4 $ 5 % 6 ^ 7 & 8 * 9 ( 0 ) */
const SHIFT_DIGIT_BY_CODE: Map<number, string> = new Map<number, string>([
  [2001, '!'],
  [2002, '@'],
  [2003, '#'],
  [2004, '$'],
  [2005, '%'],
  [2006, '^'],
  [2007, '&'],
  [2008, '*'],
  [2009, '('],
  [2000, ')']
]);

/** 消费后要执行的动作 */
export enum PhyAction {
  /** 字母 / 数字进组句：text 是最终字符（大小写已按 Shift / CapsLock 定好） */
  CHAR,
  /** 物理字母：text 是小写字母，upper 标志本次 Shift / CapsLock 是否要求大写（不走软键盘大写键状态） */
  LETTER,
  /** 标点：走 inputPunct 的全 / 半角转换与成对符号补对 */
  PUNCT,
  SPACE,
  ENTER,
  BACKSPACE,
  /** 数字选词：index 是候选下标（数字 1 → 0；桌面形态是当前页的第 n 个） */
  SELECT,
  /** Esc 收回组句（ImeSession.reinput → 引擎 escape） */
  ESCAPE,
  /** Shift 单击切中英 */
  TOGGLE_ZH_EN,
  /** 桌面候选窗：高亮上移 / 下移（页边自动翻页；第一项再按 ↑ 不动） */
  HIGHLIGHT_UP,
  HIGHLIGHT_DOWN,
  /** 桌面候选窗：上一页 / 下一页 */
  PAGE_UP,
  PAGE_DOWN,
  /** 组字中挪拼音光标（←/→；无组字冒泡给应用挪文本光标） */
  CARET_LEFT,
  CARET_RIGHT
}

/** 一个物理键事件的决定：消费还是冒泡，消费时执行什么 */
export interface PhyDecision {
  /** true = 输入法消费（不给应用），false = 冒泡 */
  consume: boolean;
  /** consume 且不为 null 时执行 */
  action: PhyAction | null;
  /** CHAR / PUNCT / LETTER 的字符 */
  text: string;
  /** SELECT 的候选下标 */
  index: number;
  /** LETTER 专用：本次按键是否要求大写（Shift / CapsLock）；其余动作为 undefined */
  upper?: boolean;
}

export class PhysicalKeys {
  /** Shift 单击跟踪：Shift 按下后到抬起之间没敲别的键才算单击（同参考工程 zh状态辅助） */
  private static shiftAlone: boolean = false;
  /** 消费过 DOWN 的条件键（方向键 / 翻页）：这些键的 DOWN 是否消费要看当时状态，
   *  UP 记着成对消费，别把应用的按键抬起吞了 */
  private static heldKeys: Set<number> = new Set();

  /** keyEvent 回调入口：hasClient 为 false 时全部放行（没有会话，消费了也没处上屏） */
  public static handle(event: KeyEvent, hasClient: boolean): boolean {
    if (!hasClient) {
      return false;
    }
    const d = PhysicalKeys.map(event);
    if (!d.consume) {
      return false;
    }
    if (d.action !== null) {
      PhysicalKeys.run(d);
    }
    return true;
  }

  private static bubble(): PhyDecision {
    return { consume: false, action: null, text: '', index: -1 };
  }

  private static act(action: PhyAction, text: string = '', index: number = -1): PhyDecision {
    return { consume: true, action: action, text: text, index: index };
  }

  // ---------- 桌面候选窗（M7.2）的按键状态 ----------

  /** 桌面候选窗是否真的在画：物理键盘连着、且用户没从状态栏临时切回软键盘。
   *  软键盘临时态下候选画在面板候选条上，方向键 / 翻页应放行给应用 */
  private static desktop(): boolean {
    return (AppStorage.get<boolean>(ImeState.PHYS_KB) ?? false)
      && !(AppStorage.get<boolean>(ImeState.SOFT_KB_FORCED) ?? false);
  }

  /** 方案选了注音大千：翻页键改用 [ ]（减号在注音里要用来打 ㄦ） */
  private static zhuyinScheme(): boolean {
    return (AppStorage.get<string>(ImeState.SCHEME) ?? '') === 'zhuyin';
  }

  /** 注音中文态：数字与 - ; , . / 都是大千注音键，不再选词 / 当标点 / 翻页 */
  private static zhuyinInput(): boolean {
    return PhysicalKeys.zhuyinScheme() && (AppStorage.get<boolean>(ImeState.CHINESE) ?? true);
  }

  private static candidatesTotal(): number {
    return (AppStorage.get<string[]>(ImeState.CANDIDATE_KEY) ?? []).length;
  }

  private static desktopHighlight(): number {
    return AppStorage.get<number>(ImeState.DESKTOP_HIGHLIGHT) ?? -1;
  }

  private static desktopPage(): number {
    return AppStorage.get<number>(ImeState.DESKTOP_PAGE) ?? 0;
  }

  /** 桌面候选窗有东西可导航（组字候选或上屏后的联想词） */
  private static hasDesktopList(): boolean {
    return PhysicalKeys.hasDesktopCandidates() || ImeState.hasComposition();
  }

  private static hasDesktopCandidates(): boolean {
    return (AppStorage.get<boolean>(ImeState.HAS_CANDIDATES) ?? false)
      && PhysicalKeys.candidatesTotal() > 0;
  }

  /** 这次按键对应的「上屏键」写法：space / shift+space / enter / shift+enter，或可见 ASCII 符号 */
  private static commitKeyName(event: KeyEvent): string {
    const code = event.key.code;
    if (code === CODE_SPACE) {
      return event.shiftKey ? 'shift+space' : 'space';
    }
    if (code === CODE_ENTER) {
      return event.shiftKey ? 'shift+enter' : 'enter';
    }
    const pair = PUNCT_BY_CODE.get(code);
    let ch = event.unicodeChar > 0 ? String.fromCodePoint(event.unicodeChar) : '';
    if (event.shiftKey && pair !== undefined) {
      ch = pair[1];
    }
    if (ch.length !== 1) {
      return '';
    }
    const c = ch.charCodeAt(0);
    const alnum = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
    if (c <= 32 || c >= 127 || alnum || ch === "'") {
      return '';
    }
    return ch;
  }

  /** 对齐 PC 的 commit_candidate / commit_raw：仅中文组句且非注音时生效；返回 null 表示照原分派走 */
  private static tryCommitKey(event: KeyEvent): PhyDecision | null {
    const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
    if (!chinese || !ImeState.hasComposition() || PhysicalKeys.zhuyinInput()
      || event.ctrlKey || event.altKey || event.logoKey || event.fnKey) {
      return null;
    }
    const pressed = PhysicalKeys.commitKeyName(event);
    if (pressed.length === 0) {
      return null;
    }
    const keys = ImePrefs.commitKeys();
    const candidate = keys[0];
    const raw = keys[1];
    if (pressed === candidate) {
      if (candidate === 'space') {
        // 缺省空格：走原空格路径（移过高亮上屏高亮，否则首选）
        return null;
      }
      if (PhysicalKeys.candidatesTotal() > 0) {
        const highlight = PhysicalKeys.desktop() ? PhysicalKeys.desktopHighlight() : -1;
        return PhysicalKeys.act(PhyAction.SELECT, '', highlight >= 0 ? highlight : 0);
      }
      return PhysicalKeys.act(PhyAction.ENTER);
    }
    if (pressed === raw) {
      if (raw === 'enter') {
        // 缺省回车：原回车路径就是原样上屏敲的字母（注音除外，上面已跳过）
        return null;
      }
      return PhysicalKeys.act(PhyAction.ENTER);
    }
    if (pressed === 'space' || pressed === 'enter') {
      // 空格或回车让给了另一项、自己又没配到上屏键：组句中吃掉不做事，免得把空格 / 换行插进应用
      return { consume: true, action: null, text: '', index: -1 };
    }
    return null;
  }

  /** 当前生效的翻页键对（每对 [上一页, 下一页] 键码）：主翻页键 + 额外翻页键。
   *  注音大千固定 [ / ]（减号等符号要留给注音），忽略设置里的其它键对 */
  private static pagePairs(): number[][] {
    if (PhysicalKeys.zhuyinScheme()) {
      return [[CODE_LEFT_BRACKET, CODE_RIGHT_BRACKET]];
    }
    const names: string[] = [ImePrefs.pageKeys()];
    for (const extra of ImePrefs.extraPageKeys()) {
      if (names.indexOf(extra) < 0) {
        names.push(extra);
      }
    }
    const pairs: number[][] = [];
    for (const name of names) {
      if (name === '[]') {
        pairs.push([CODE_LEFT_BRACKET, CODE_RIGHT_BRACKET]);
      } else if (name === ',.') {
        pairs.push([CODE_COMMA, CODE_PERIOD]);
      } else {
        pairs.push([CODE_MINUS, CODE_EQUALS]);
      }
    }
    return pairs;
  }

  /** 这个键码在当前翻页键配置里是上一页（-1）/ 下一页（1）/ 不是翻页键（0） */
  private static pageStep(code: number): number {
    for (const pair of PhysicalKeys.pagePairs()) {
      if (pair[0] === code) {
        return -1;
      }
      if (pair[1] === code) {
        return 1;
      }
    }
    return 0;
  }

  /** 修饰键组合是否恰好等于配置项（缺省/额外修饰键都按下的不算） */
  private static chordMatches(mod: string, ctrl: boolean, alt: boolean, shift: boolean): boolean {
    if (mod === 'ctrl') {
      return ctrl && !alt && !shift;
    }
    if (mod === 'alt') {
      return !ctrl && alt && !shift;
    }
    if (mod === 'shift') {
      return !ctrl && !alt && shift;
    }
    if (mod === 'shift+ctrl') {
      return ctrl && !alt && shift;
    }
    if (mod === 'ctrl+alt') {
      return ctrl && alt && !shift;
    }
    if (mod === 'shift+alt') {
      return !ctrl && alt && shift;
    }
    return false;
  }

  /** 修饰键快捷键（对齐 PC 快捷键页）：切简繁、Ctrl+. 切标点全半角、修饰键+数字上屏译词 */
  private static tryShortcut(event: KeyEvent): boolean {
    const code = event.key.code;
    const ctrl = event.ctrlKey;
    const alt = event.altKey;
    const shift = event.shiftKey;
    const trad = ImePrefs.toggleTraditionalShortcut();
    if (trad.length > 0 && code === CODE_F) {
      const hit = (trad === 'ctrl+shift+f' && ctrl && shift && !alt)
        || (trad === 'ctrl+alt+f' && ctrl && alt && !shift)
        || (trad === 'alt+shift+f' && !ctrl && alt && shift);
      if (hit) {
        ImeSession.toggleBool(ImeState.TRAD);
        return true;
      }
    }
    if (ImePrefs.togglePunctuationShortcut() && code === CODE_PERIOD && ctrl && !alt && !shift) {
      const cur = AppStorage.get<boolean>(ImeState.FULL_WIDTH) ?? true;
      ImeSession.setFullWidthPunctuation(!cur);
      return true;
    }
    if (ImeState.hasComposition() && !ImeState.expression()
      && code >= CODE_DIGIT_0 + 1 && code <= CODE_DIGIT_9) {
      const mods = ImePrefs.translationModifiers();
      let sense = -1;
      if (PhysicalKeys.chordMatches(mods[0], ctrl, alt, shift)) {
        sense = 0;
      } else if (PhysicalKeys.chordMatches(mods[1], ctrl, alt, shift)) {
        sense = 1;
      }
      if (sense >= 0) {
        const digit = code - CODE_DIGIT_0;
        const offset = PhysicalKeys.desktop() ? PhysicalKeys.desktopPage() * DESKTOP_PAGE_SIZE : 0;
        const index = offset + digit - 1;
        const list = AppStorage.get<NativeCandidate[]>(ImeState.CANDIDATE_FULL) ?? [];
        const candidate = index < list.length ? list[index] : undefined;
        // 没有这条译文也吞掉按键不动（同 PC）
        if (candidate !== undefined && candidate.senses.length > sense) {
          ImeSession.selectTranslation(index, sense);
        }
        return true;
      }
    }
    return false;
  }

  /** 高亮与页码写回状态并重画浮层位图 */
  private static setDesktopState(highlight: number, page: number): void {
    AppStorage.setOrCreate(ImeState.DESKTOP_HIGHLIGHT, highlight);
    AppStorage.setOrCreate(ImeState.DESKTOP_PAGE, page);
    DesktopRenderer.update();
  }

  /** 这些键的 UP 也要消费（DOWN 消费了，UP 保持成对），其余键的 UP 放行 */
  private static ours(code: number): boolean {
    return (code >= CODE_DIGIT_0 && code <= CODE_DIGIT_9)
      || (code >= CODE_A && code <= CODE_Z)
      || code === CODE_COMMA || code === CODE_PERIOD
      || (code >= CODE_GRAVE && code <= CODE_PLUS)
      || code === CODE_SPACE || code === CODE_ENTER || code === CODE_DEL
      || code === CODE_SHIFT_LEFT || code === CODE_SHIFT_RIGHT;
  }

  private static map(event: KeyEvent): PhyDecision {
    const code = event.key.code;
    if (event.action === Action.UP) {
      // 条件键 / 快捷键的 DOWN 消费过，UP 成对消费（修饰键还按着也要先吃掉）
      if (PhysicalKeys.heldKeys.has(code)) {
        PhysicalKeys.heldKeys.delete(code);
        return { consume: true, action: null, text: '', index: -1 };
      }
      if (event.ctrlKey || event.altKey || event.logoKey || event.fnKey) {
        return PhysicalKeys.bubble();
      }
      // Shift 单击（按下到抬起之间没敲别的键）切中英；桌面约定 Shift 中英切换
      if ((code === CODE_SHIFT_LEFT || code === CODE_SHIFT_RIGHT) && PhysicalKeys.shiftAlone) {
        PhysicalKeys.shiftAlone = false;
        return PhysicalKeys.act(PhyAction.TOGGLE_ZH_EN);
      }
      return PhysicalKeys.ours(code)
        ? { consume: true, action: null, text: '', index: -1 }
        : PhysicalKeys.bubble();
    }
    // 修饰键快捷键（对齐 PC「快捷键」页）：切换简繁 / Ctrl+. 标点全半角 / 修饰键+数字上屏译词
    if (event.logoKey || event.fnKey) {
      return PhysicalKeys.bubble();
    }
    if (PhysicalKeys.tryShortcut(event)) {
      PhysicalKeys.shiftAlone = false;
      PhysicalKeys.heldKeys.add(code);
      return { consume: true, action: null, text: '', index: -1 };
    }
    // 其余 Ctrl/Alt 组合一律冒泡：系统与应用的快捷键
    if (event.ctrlKey || event.altKey) {
      return PhysicalKeys.bubble();
    }
    if (code === CODE_SHIFT_LEFT || code === CODE_SHIFT_RIGHT) {
      // Shift 按下：开始计单击；大写不在这里切，字母事件里看 shiftKey / capsLock
      PhysicalKeys.shiftAlone = true;
      return { consume: true, action: null, text: '', index: -1 };
    }
    // 敲任何别的键都取消 Shift 单击资格
    PhysicalKeys.shiftAlone = false;
    // 字母 A-Z：直接取 unicodeChar（系统已按 Shift / CapsLock 给出正确大小写），
    // 不自己用键码硬算——那样 CapsLock 与 Shift 的组合会算错。交给 inputPhysicalChar 分别处理。
    if (code >= CODE_A && code <= CODE_Z) {
      const raw = event.unicodeChar > 0
        ? String.fromCodePoint(event.unicodeChar)
        : String.fromCharCode(code - CODE_A + 97);
      const lower = raw.toLowerCase();
      const upper = raw !== lower;
      const decision = PhysicalKeys.act(PhyAction.LETTER, lower);
      decision.upper = upper;
      return decision;
    }
    // 数字 0-9：Shift+数字出上档符号（1 → ! …），不当数字、也不当数字选词；
    // 无 Shift 时组字中 1-9 选候选（数字 1 → 下标 0），0 与无组字时照常上数字。
    // 桌面候选窗（M7.2）选当前页的第 n 个（页偏移 + n-1），这一格没有候选就照常上数字
    if (code >= CODE_DIGIT_0 && code <= CODE_DIGIT_9) {
      if (event.shiftKey) {
        const shifted = SHIFT_DIGIT_BY_CODE.get(code);
        if (shifted !== undefined) {
          return PhysicalKeys.act(PhyAction.PUNCT, shifted);
        }
      }
      // 大千注音：数字键是注音符号 / 声调（1 ㄅ、6 ˊ …），全部交进组句，不当选词键
      if (PhysicalKeys.zhuyinInput()) {
        return PhysicalKeys.act(PhyAction.CHAR, String.fromCharCode(code - CODE_DIGIT_0 + 48));
      }
      // 组字中、或桌面候选窗里有候选（含上屏后的联想词）时 1-9 选候选；否则照常上数字。
      // 联想词是在上屏之后出现的（这时没有组字），只按 hasComposition 判会让数字永远选不中它们。
      if (code !== CODE_DIGIT_0
        && (ImeState.hasComposition() || (PhysicalKeys.desktop() && PhysicalKeys.hasDesktopCandidates()))) {
        let index = code - CODE_DIGIT_0 - 1;
        if (PhysicalKeys.desktop()) {
          index += PhysicalKeys.desktopPage() * DESKTOP_PAGE_SIZE;
          if (index >= PhysicalKeys.candidatesTotal()) {
            return PhysicalKeys.act(PhyAction.CHAR, String.fromCharCode(code - CODE_DIGIT_0 + 48));
          }
        }
        return PhysicalKeys.act(PhyAction.SELECT, '', index);
      }
      return PhysicalKeys.act(PhyAction.CHAR, String.fromCharCode(code - CODE_DIGIT_0 + 48));
    }
    // 上屏键（PC commit_candidate / commit_raw，仅中文组句、注音除外）：可换空格 / 回车（含 Shift）或符号键
    const commit = PhysicalKeys.tryCommitKey(event);
    if (commit !== null) {
      if (commit.consume) {
        PhysicalKeys.heldKeys.add(code);
      }
      return commit;
    }
    // 翻页键：主翻页键 + 额外翻页键（设置页配置；注音大千固定 [ / ]，减号留给 ㄦ，见 pagePairs）
    // 桌面候选窗有候选列表时前一键上一页、后一键下一页；DOWN 记进 heldKeys 让 UP 成对消费。
    // Shift 按下的符号不翻页；非桌面形态或没有候选列表时不当翻页——落回下面的标点分支照常输出。
    const pageStep = PhysicalKeys.pageStep(code);
    if (pageStep !== 0 && !event.shiftKey && PhysicalKeys.desktop() && PhysicalKeys.hasDesktopList()) {
      PhysicalKeys.heldKeys.add(code);
      return PhysicalKeys.act(pageStep < 0 ? PhyAction.PAGE_UP : PhyAction.PAGE_DOWN);
    }
    // 标点：优先用 unicodeChar（系统给的最终字符，; → ; 、Shift+; → :）。
    // Shift 按下时以码表上档为准——部分键盘 Shift+符号时 unicodeChar 为 0，或给的是下档字符。
    // 交给 inputPunct：中文态引擎转全角、英文态出英文符号。
    if (code === CODE_COMMA || code === CODE_PERIOD
      || (code >= CODE_GRAVE && code <= CODE_PLUS)) {
      // 大千注音中文态：- ; , . / 交进注音组句（减号打 ㄦ），不当标点
      const dachen = PhysicalKeys.zhuyinInput() && !event.shiftKey
        ? ZHUYIN_PUNCT_BY_CODE.get(code)
        : undefined;
      if (dachen !== undefined) {
        return PhysicalKeys.act(PhyAction.CHAR, dachen);
      }
      const pair = PUNCT_BY_CODE.get(code);
      let ch = event.unicodeChar > 0 ? String.fromCodePoint(event.unicodeChar) : '';
      if (event.shiftKey && pair !== undefined) {
        ch = pair[1];
      }
      if (ch === '\0' || ch.length === 0) {
        ch = pair === undefined ? '' : pair[event.shiftKey ? 1 : 0];
      }
      return ch.length > 0 ? PhysicalKeys.act(PhyAction.PUNCT, ch) : PhysicalKeys.bubble();
    }
    // 桌面候选窗的方向键与翻页（M7.2）：有候选列表才消费，否则冒泡给应用挪光标。
    // 消费的 DOWN 记进 heldKeys，UP 成对消费
    switch (code) {
      case CODE_DPAD_UP:
      case CODE_DPAD_DOWN:
      case CODE_PAGE_UP:
      case CODE_PAGE_DOWN: {
        const nav = PhysicalKeys.mapDesktopNav(code);
        if (nav.consume) {
          PhysicalKeys.heldKeys.add(code);
        }
        return nav;
      }
      case CODE_DPAD_LEFT:
      case CODE_DPAD_RIGHT: {
        if (ImePrefs.highlightKeys() === 'leftright') {
          if (!PhysicalKeys.desktop() || !PhysicalKeys.hasDesktopList()) {
            return PhysicalKeys.bubble();
          }
          PhysicalKeys.heldKeys.add(code);
          return PhysicalKeys.act(code === CODE_DPAD_LEFT ? PhyAction.HIGHLIGHT_UP : PhyAction.HIGHLIGHT_DOWN);
        }
        const caret = PhysicalKeys.mapDesktopCaret(code);
        if (caret.consume) {
          PhysicalKeys.heldKeys.add(code);
        }
        return caret;
      }
      default:
        break;
    }
    switch (code) {
      case CODE_SPACE:
        return PhysicalKeys.act(PhyAction.SPACE);
      case CODE_ENTER:
        return PhysicalKeys.act(PhyAction.ENTER);
      case CODE_DEL:
        return PhysicalKeys.act(PhyAction.BACKSPACE);
      case CODE_ESCAPE:
        // Esc 收回组句；无组字时放行（Esc 是应用自己的快捷键）
        return ImeState.hasComposition()
          ? PhysicalKeys.act(PhyAction.ESCAPE)
          : PhysicalKeys.bubble();
      default:
        // Tab、小键盘(2103-2112)、Delete(2071)、功能键等照常冒泡
        return PhysicalKeys.bubble();
    }
  }

  /** ↑/↓ 移高亮（页边自动翻页）、PageUp/PageDown 翻页；不在桌面形态或没有候选列表时放行 */
  private static mapDesktopNav(code: number): PhyDecision {
    if (!PhysicalKeys.desktop() || !PhysicalKeys.hasDesktopList()) {
      return PhysicalKeys.bubble();
    }
    const highlight = PhysicalKeys.desktopHighlight();
    const page = PhysicalKeys.desktopPage();
    if (ImePrefs.highlightKeys() === 'leftright' && (code === CODE_DPAD_UP || code === CODE_DPAD_DOWN)) {
      // 高亮交给 ← / → 时 ↑ / ↓ 不做事（但消费，别让应用挪光标）
      return { consume: true, action: null, text: '', index: -1 };
    }
    switch (code) {
      case CODE_DPAD_UP:
        // 没移过或已在第一项：不动（但消费，别让应用挪光标）
        if (highlight <= 0) {
          return { consume: true, action: null, text: '', index: -1 };
        }
        return PhysicalKeys.act(PhyAction.HIGHLIGHT_UP);
      case CODE_DPAD_DOWN:
        // 没移过时首个候选已默认点亮，↓ 直接落到第二个；到最后一项：不动
        return PhysicalKeys.act(PhyAction.HIGHLIGHT_DOWN);
      case CODE_PAGE_UP:
        if (page <= 0) {
          return { consume: true, action: null, text: '', index: -1 };
        }
        return PhysicalKeys.act(PhyAction.PAGE_UP);
      default:
        return PhysicalKeys.act(PhyAction.PAGE_DOWN);
    }
  }

  /** ←/→ 组字中是拼音光标；无组字放行（挪输入框的文本光标） */
  private static mapDesktopCaret(code: number): PhyDecision {
    if (!PhysicalKeys.desktop() || !ImeState.hasComposition()) {
      return PhysicalKeys.bubble();
    }
    return PhysicalKeys.act(code === CODE_DPAD_LEFT ? PhyAction.CARET_LEFT : PhyAction.CARET_RIGHT);
  }

  private static run(d: PhyDecision): void {
    switch (d.action) {
      case PhyAction.CHAR:
        // 数字等非字母：原样上屏
        ImeSession.inputChar(d.text, true);
        break;
      case PhyAction.LETTER:
        // 物理字母：大小写由本次按键的 unicodeChar + Shift/CapsLock 决定，不走软键盘大写键
        ImeSession.inputPhysicalChar(d.text, d.upper === true);
        break;
      case PhyAction.PUNCT:
        ImeSession.inputPunct(d.text);
        break;
      case PhyAction.SPACE: {
        // 桌面候选窗：用户移过高亮就上屏高亮候选，没移过照常（首选 / 原样上空格）
        const highlight = PhysicalKeys.desktopHighlight();
        if (PhysicalKeys.desktop() && highlight >= 0 && PhysicalKeys.hasDesktopList()) {
          ImeSession.selectCandidate(highlight);
        } else {
          ImeSession.space();
        }
        break;
      }
      case PhyAction.ENTER:
        // 回车：原样上屏敲的字母（注音组句中上屏首选），对齐 PC 的 commit_raw 缺省；高亮候选用空格上屏
        ImeSession.enter();
        break;
      case PhyAction.BACKSPACE:
        ImeSession.backspace();
        break;
      case PhyAction.SELECT:
        ImeSession.selectCandidate(d.index);
        break;
      case PhyAction.ESCAPE:
        ImeSession.reinput();
        break;
      case PhyAction.TOGGLE_ZH_EN:
        ImeSession.toggleChinese();
        break;
      case PhyAction.HIGHLIGHT_UP:
        PhysicalKeys.moveHighlight(-1);
        break;
      case PhyAction.HIGHLIGHT_DOWN:
        PhysicalKeys.moveHighlight(1);
        break;
      case PhyAction.PAGE_UP:
      case PhyAction.PAGE_DOWN:
        PhysicalKeys.flipPage(d.action === PhyAction.PAGE_UP ? -1 : 1);
        break;
      case PhyAction.CARET_LEFT:
      case PhyAction.CARET_RIGHT:
        PhysicalKeys.moveCaret(d.action === PhyAction.CARET_LEFT ? -1 : 1);
        break;
      default:
        break;
    }
  }

  /** 高亮移动：方向 1 下 / -1 上。默认（-1）首个候选已视觉点亮，↓ 直接落到第二个；
   *  ↑ 在没移过或第一项时不动；跨过页边自动翻页（页码取新高亮所在的页） */
  private static moveHighlight(direction: number): void {
    const total = PhysicalKeys.candidatesTotal();
    if (total === 0) {
      return;
    }
    const cur = PhysicalKeys.desktopHighlight();
    let next: number;
    if (direction > 0) {
      next = cur < 0 ? 1 : cur + 1;
      if (next >= total) {
        return;
      }
    } else {
      if (cur <= 0) {
        return;
      }
      next = cur - 1;
    }
    // 页边自动翻页：跟着新高亮落到它所在的页
    const nextPage = Math.floor(next / DESKTOP_PAGE_SIZE);
    PhysicalKeys.setDesktopState(next, nextPage);
  }

  /** 翻页（PageUp / PageDown）：高亮还留在新页里就不动，不在新页里落到新页第一项，
   *  空格上屏的始终是看得见的那个；已在首页 / 末页不动 */
  private static flipPage(direction: number): void {
    const total = PhysicalKeys.candidatesTotal();
    const totalPages = Math.ceil(total / DESKTOP_PAGE_SIZE);
    const page = PhysicalKeys.desktopPage();
    const nextPage = page + direction;
    if (totalPages <= 1 || nextPage < 0 || nextPage >= totalPages) {
      return;
    }
    const highlight = PhysicalKeys.desktopHighlight();
    const inPage = highlight >= nextPage * DESKTOP_PAGE_SIZE
      && highlight < (nextPage + 1) * DESKTOP_PAGE_SIZE;
    PhysicalKeys.setDesktopState(inPage ? highlight : nextPage * DESKTOP_PAGE_SIZE, nextPage);
  }

  /** 拼音光标（←/→，组字中）：从当前光标位挪一格，夹在 [0, 组字长] 里 */
  private static moveCaret(direction: number): void {
    const preedit = AppStorage.get<string>(ImeState.PREEDIT) ?? '';
    const cursor = AppStorage.get<number>(ImeState.PREEDIT_CURSOR) ?? 0;
    const length = Array.from(preedit).length;
    const next = Math.min(length, Math.max(0, cursor + direction));
    if (next !== cursor) {
      ImeSession.moveCaret(next);
    }
  }
}
