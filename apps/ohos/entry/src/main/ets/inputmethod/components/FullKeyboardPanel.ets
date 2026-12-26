/**
 * 全键盘工具页：按鸿蒙 PC 笔记本键盘的 6 行布局复刻（每行合计 15 键宽）——
 * 顶部 Esc / F1–F12（带 Fn 副标注：亮度、静音、音量、搜索 F9、录屏 F10、截屏 F11、Ins F12）/ Del（2u）；
 * 底行 Ctrl / Fn / 鸿蒙键 / Alt / 空格 / Alt / 小艺 / Ctrl / ← ↑↓ →（↑↓ 半高堆叠）。
 * 字母数字与标点直接原样上屏（不过拼音引擎），Shift 粘滞、Caps / Fn 带指示灯；
 * 面板只画键区，上面由 Index 照常挂工具栏 / 候选条（全键盘是键盘形态的一种）。
 * 注入走原生 libohinput（napi_init.cpp：OH_Input_InjectKeyEvent，API 12+；API 20+ 用
 * OH_Input_RequestInjection 弹窗申请注入授权，不依赖 API 26 的 ETS 注入）：
 * - 字母 / 数字 / 标点 / 空格 / 回车 / 退格全部注入系统按键事件，经系统分发回输入法
 *   （PhysicalKeys：组句、选词、全半角标点、空格上屏首选、退格删组句等），中文输入与物理键盘一致；
 *   需要上档（Shift 按住或 Caps 锁）时注入 Shift+键；
 *   授权状态在面板启动时探测一次（injectAuthorizedStatus，查不到再用 KEYCODE_UNKNOWN 测试注入兜底）：
 *   未授权先拉系统授权弹窗申请一次，申请不到（不支持 / 拒绝 / 被其他应用占用）才整个键面切本地模式——
 *   本地模式下字母 / 数字 / 标点 / 空格 / 回车直接进输入法内核（组句 / 候选 /
 *   中英切换与物理键盘一致），全选 / 剪贴板等走输入法自己的编辑动作，不逐键尝试注入；
 * - Shift 单击注入 Shift 键事件（系统 → 输入法 PhysicalKeys 单 Shift 抬手切中英），按住 Shift 再敲别的键
 *   则是上档组合（抬手不再单独注入 Shift）；
 * - Esc、F1–F12、小艺键单点注入（Fn 按住或 Fn 锁亮着时 F 排改注入副标注功能键：亮度 / 键盘灯 /
 *   静音 / 音量 / 麦克风 / 投屏 / 搜索 / 录屏 / 截屏 / Ins）；
 * - 组合键（多点触控）：按住 Ctrl / Alt / 鸿蒙键（可同时按住 Shift）再点另一个键注入系统，
 *   拿不到授权 / 不支持时退回输入法自己的 全选 / 剪切 / 复制 / 粘贴；
 * - 长按连发（每个可触发动作的键各持一个 KeyRepeat）：按住 420ms 后按 55ms 重复触发同一个动作；
 *   Shift / Caps / Fn 与按住生效的修饰键不连发，进入连发后抬手不再补发一次点按。
 */
import { inputMethodEngine } from '@kit.IMEKit';
import { KeyCode } from '@kit.InputKit';
import { ImeSession } from '../model/ImeSession';
import { KeyRepeat } from '../model/KeyRepeat';
import { Native } from '../model/Native';
import { ImeState } from '../model/ImeState';
import { PanelController } from '../model/PanelController';
import { KeyFeedback } from '../model/KeyFeedback';
import { Glyph } from './Glyph';

/** 键缝与板边内距（vp） */
const GAP: number = 3;
const PAD: number = 5;
/** 每行键宽单位数（u） */
const ROW_UNITS: number = 15;
/** 行数（Esc 排 + 5 行） */
const ROW_COUNT: number = 6;

/** 一枚键的定义：kind 决定动作，fn 决定功能键底色与字号 */
class KeyDef {
  public code: string = '';
  public cap: string = '';
  public kind: string = 'char';
  public w: number = 1;
  public fn: boolean = false;
  public sub: string = '';
  public led: boolean = false;
  public subIcon: Resource | undefined = undefined;
  public icon: Resource | undefined = undefined;
  /** kind === 'slot' 时上下两枚半高键（↑↓） */
  public inner: KeyDef[] = [];

  constructor(code: string, cap: string, kind: string, w: number, fn: boolean,
    sub: string, subIcon: Resource | undefined, icon: Resource | undefined, led: boolean) {
    this.code = code;
    this.cap = cap;
    this.kind = kind;
    this.w = w;
    this.fn = fn;
    this.sub = sub;
    this.subIcon = subIcon;
    this.icon = icon;
    this.led = led;
  }
}

function makeKey(code: string, cap: string, kind: string, w: number, fn: boolean,
  sub: string = '', subIcon: Resource | undefined = undefined,
  icon: Resource | undefined = undefined, led: boolean = false): KeyDef {
  return new KeyDef(code, cap, kind, w, fn, sub, subIcon, icon, led);
}

function charKey(code: string, cap: string, sub: string = ''): KeyDef {
  return makeKey(code, cap, 'char', 1, false, sub);
}

function letterRow(chars: string): KeyDef[] {
  const out: KeyDef[] = [];
  for (let i = 0; i < chars.length; i++) {
    const ch = chars.charAt(i);
    out.push(charKey('Key' + ch, ch));
  }
  return out;
}

function pushAll(target: KeyDef[], items: KeyDef[]): void {
  for (let i = 0; i < items.length; i++) {
    target.push(items[i]);
  }
}

/** 构建 6 行键位（每行 15u） */
function buildKeyRows(): KeyDef[][] {
  const rows: KeyDef[][] = [];

  // 第 1 行：Esc / F1–F12（副标注为 Fn 多媒体功能）/ Del（2u，去掉 PrtSc 免得误触截屏；凑满 15u）
  const r1: KeyDef[] = [];
  r1.push(makeKey('Escape', 'Esc', 'noop', 1, true));
  r1.push(makeKey('F1', 'F1', 'noop', 1, true, '', $r('sys.symbol.sun_min')));
  r1.push(makeKey('F2', 'F2', 'noop', 1, true, '', $r('sys.symbol.sun_max')));
  r1.push(makeKey('F3', 'F3', 'noop', 1, true, '', $r('sys.symbol.keyboard')));
  r1.push(makeKey('F4', 'F4', 'noop', 1, true, '', $r('sys.symbol.speaker_slash')));
  r1.push(makeKey('F5', 'F5', 'noop', 1, true, '', $r('sys.symbol.speaker_minus')));
  r1.push(makeKey('F6', 'F6', 'noop', 1, true, '', $r('sys.symbol.speaker_plus')));
  r1.push(makeKey('F7', 'F7', 'noop', 1, true, '', $r('sys.symbol.mic_slash')));
  r1.push(makeKey('F8', 'F8', 'noop', 1, true, '', $r('sys.symbol.wireless_projection')));
  r1.push(makeKey('F9', 'F9', 'noop', 1, true, '', $r('sys.symbol.magnifyingglass')));
  r1.push(makeKey('F10', 'F10', 'noop', 1, true, '', $r('sys.symbol.record_circle')));
  r1.push(makeKey('F11', 'F11', 'noop', 1, true, '', $r('sys.symbol.partial_screenshot')));
  r1.push(makeKey('F12', 'F12', 'noop', 1, true, 'Ins'));
  r1.push(makeKey('Delete', 'Del', 'del', 2, true));
  rows.push(r1);

  // 第 2 行：数字与符号排 + 退格（2u）
  const r2: KeyDef[] = [];
  r2.push(charKey('Backquote', '`', '~'));
  r2.push(charKey('Digit1', '1', '!'));
  r2.push(charKey('Digit2', '2', '@'));
  r2.push(charKey('Digit3', '3', '#'));
  r2.push(charKey('Digit4', '4', '$'));
  r2.push(charKey('Digit5', '5', '%'));
  r2.push(charKey('Digit6', '6', '^'));
  r2.push(charKey('Digit7', '7', '&'));
  r2.push(charKey('Digit8', '8', '*'));
  r2.push(charKey('Digit9', '9', '('));
  r2.push(charKey('Digit0', '0', ')'));
  r2.push(charKey('Minus', '-', '_'));
  r2.push(charKey('Equal', '=', '+'));
  r2.push(makeKey('Backspace', '', 'backspace', 2, true, '', undefined, $r('sys.symbol.delete_left')));
  rows.push(r2);

  // 第 3 行：Tab（1.5u）/ QWERTY 排 / 方括号 / 反斜杠（1.5u）
  const r3: KeyDef[] = [];
  r3.push(makeKey('Tab', 'Tab', 'tab', 1.5, true));
  pushAll(r3, letterRow('QWERTYUIOP'));
  r3.push(charKey('BracketLeft', '[', '{'));
  r3.push(charKey('BracketRight', ']', '}'));
  r3.push(makeKey('Backslash', '\\', 'char', 1.5, false, '|'));
  rows.push(r3);

  // 第 4 行：Caps（1.75u，带灯）/ ASDF 排 / 分号引号 / Enter（2.25u）
  const r4: KeyDef[] = [];
  r4.push(makeKey('CapsLock', 'Caps', 'caps', 1.75, true, '', undefined, undefined, true));
  pushAll(r4, letterRow('ASDFGHJKL'));
  r4.push(charKey('Semicolon', ';', ':'));
  r4.push(charKey('Quote', "'", '"'));
  r4.push(makeKey('Enter', 'Enter', 'enter', 2.25, true));
  rows.push(r4);

  // 第 5 行：左 Shift（2.25u）/ ZXCV 排 / 逗号句点斜杠 / 右 Shift（2.75u）
  const r5: KeyDef[] = [];
  r5.push(makeKey('ShiftLeft', 'Shift', 'shift', 2.25, true));
  pushAll(r5, letterRow('ZXCVBNM'));
  r5.push(charKey('Comma', ',', '<'));
  r5.push(charKey('Period', '.', '>'));
  r5.push(charKey('Slash', '/', '?'));
  r5.push(makeKey('ShiftRight', 'Shift', 'shift', 2.75, true));
  rows.push(r5);

  // 第 6 行：Ctrl / Fn / 鸿蒙键 / Alt / 空格（4.25u）/ Alt / 小艺 / Ctrl / 方向键
  const r6: KeyDef[] = [];
  r6.push(makeKey('ControlLeft', 'Ctrl', 'noop', 1.25, true));
  r6.push(makeKey('Fn', 'Fn', 'fn', 1, true, '', undefined, undefined, true));
  r6.push(makeKey('MetaLeft', '', 'noop', 1.25, true, '', undefined, $r('sys.symbol.dot_circle')));
  r6.push(makeKey('AltLeft', 'Alt', 'noop', 1, true));
  r6.push(makeKey('Space', '', 'space', 4.25, false));
  r6.push(makeKey('AltRight', 'Alt', 'noop', 1, true));
  r6.push(makeKey('XiaoYi', '', 'noop', 1, true, '', undefined, $r('sys.symbol.star_circle')));
  r6.push(makeKey('ControlRight', 'Ctrl', 'noop', 1.25, true));
  r6.push(makeKey('ArrowLeft', '', 'cursor', 1, true, '', undefined, $r('sys.symbol.chevron_left')));
  const slot = makeKey('ArrowSlot', '', 'slot', 1, true);
  slot.inner.push(makeKey('ArrowUp', '', 'cursor', 1, true, '', undefined, $r('sys.symbol.chevron_up')));
  slot.inner.push(makeKey('ArrowDown', '', 'cursor', 1, true, '', undefined, $r('sys.symbol.chevron_down')));
  r6.push(slot);
  r6.push(makeKey('ArrowRight', '', 'cursor', 1, true, '', undefined, $r('sys.symbol.chevron_right')));
  rows.push(r6);

  return rows;
}

const KEY_ROWS: KeyDef[][] = buildKeyRows();

/** 符号键的上档字符（Shift 生效时取第二项）；字母单独算 */
const SYM_PAIRS: Map<string, string[]> = new Map<string, string[]>([
  ['Backquote', ['`', '~']], ['Minus', ['-', '_']], ['Equal', ['=', '+']],
  ['BracketLeft', ['[', '{']], ['BracketRight', [']', '}']], ['Backslash', ['\\', '|']],
  ['Semicolon', [';', ':']], ['Quote', ["'", '"']], ['Comma', [',', '<']],
  ['Period', ['.', '>']], ['Slash', ['/', '?']],
  ['Digit1', ['1', '!']], ['Digit2', ['2', '@']], ['Digit3', ['3', '#']],
  ['Digit4', ['4', '$']], ['Digit5', ['5', '%']], ['Digit6', ['6', '^']],
  ['Digit7', ['7', '&']], ['Digit8', ['8', '*']], ['Digit9', ['9', '(']],
  ['Digit0', ['0', ')']]
]);

/** 按住生效的修饰键（多点触控：按住期间高亮，抬手熄灭）；Fn 按住时 F 排走副标注功能 */
const HOLD_MODIFIERS: string[] = [
  'ControlLeft', 'ControlRight', 'AltLeft', 'AltRight', 'MetaLeft', 'ShiftLeft', 'ShiftRight', 'Fn'
];

/** 事件注入用的键码对照（KeyDef.code → 系统 KeyCode）；没有对应项的键不做注入 */
function buildKeyCodes(): Map<string, KeyCode> {
  const m: Map<string, KeyCode> = new Map<string, KeyCode>();
  m.set('KeyA', KeyCode.KEYCODE_A);
  m.set('KeyB', KeyCode.KEYCODE_B);
  m.set('KeyC', KeyCode.KEYCODE_C);
  m.set('KeyD', KeyCode.KEYCODE_D);
  m.set('KeyE', KeyCode.KEYCODE_E);
  m.set('KeyF', KeyCode.KEYCODE_F);
  m.set('KeyG', KeyCode.KEYCODE_G);
  m.set('KeyH', KeyCode.KEYCODE_H);
  m.set('KeyI', KeyCode.KEYCODE_I);
  m.set('KeyJ', KeyCode.KEYCODE_J);
  m.set('KeyK', KeyCode.KEYCODE_K);
  m.set('KeyL', KeyCode.KEYCODE_L);
  m.set('KeyM', KeyCode.KEYCODE_M);
  m.set('KeyN', KeyCode.KEYCODE_N);
  m.set('KeyO', KeyCode.KEYCODE_O);
  m.set('KeyP', KeyCode.KEYCODE_P);
  m.set('KeyQ', KeyCode.KEYCODE_Q);
  m.set('KeyR', KeyCode.KEYCODE_R);
  m.set('KeyS', KeyCode.KEYCODE_S);
  m.set('KeyT', KeyCode.KEYCODE_T);
  m.set('KeyU', KeyCode.KEYCODE_U);
  m.set('KeyV', KeyCode.KEYCODE_V);
  m.set('KeyW', KeyCode.KEYCODE_W);
  m.set('KeyX', KeyCode.KEYCODE_X);
  m.set('KeyY', KeyCode.KEYCODE_Y);
  m.set('KeyZ', KeyCode.KEYCODE_Z);
  m.set('Digit0', KeyCode.KEYCODE_0);
  m.set('Digit1', KeyCode.KEYCODE_1);
  m.set('Digit2', KeyCode.KEYCODE_2);
  m.set('Digit3', KeyCode.KEYCODE_3);
  m.set('Digit4', KeyCode.KEYCODE_4);
  m.set('Digit5', KeyCode.KEYCODE_5);
  m.set('Digit6', KeyCode.KEYCODE_6);
  m.set('Digit7', KeyCode.KEYCODE_7);
  m.set('Digit8', KeyCode.KEYCODE_8);
  m.set('Digit9', KeyCode.KEYCODE_9);
  m.set('Backquote', KeyCode.KEYCODE_GRAVE);
  m.set('Minus', KeyCode.KEYCODE_MINUS);
  m.set('Equal', KeyCode.KEYCODE_EQUALS);
  m.set('BracketLeft', KeyCode.KEYCODE_LEFT_BRACKET);
  m.set('BracketRight', KeyCode.KEYCODE_RIGHT_BRACKET);
  m.set('Backslash', KeyCode.KEYCODE_BACKSLASH);
  m.set('Semicolon', KeyCode.KEYCODE_SEMICOLON);
  m.set('Quote', KeyCode.KEYCODE_APOSTROPHE);
  m.set('Comma', KeyCode.KEYCODE_COMMA);
  m.set('Period', KeyCode.KEYCODE_PERIOD);
  m.set('Slash', KeyCode.KEYCODE_SLASH);
  m.set('Space', KeyCode.KEYCODE_SPACE);
  m.set('Enter', KeyCode.KEYCODE_ENTER);
  m.set('Tab', KeyCode.KEYCODE_TAB);
  m.set('Escape', KeyCode.KEYCODE_ESCAPE);
  m.set('Backspace', KeyCode.KEYCODE_DEL);
  m.set('Delete', KeyCode.KEYCODE_FORWARD_DEL);
  m.set('CapsLock', KeyCode.KEYCODE_CAPS_LOCK);
  m.set('ArrowLeft', KeyCode.KEYCODE_DPAD_LEFT);
  m.set('ArrowRight', KeyCode.KEYCODE_DPAD_RIGHT);
  m.set('ArrowUp', KeyCode.KEYCODE_DPAD_UP);
  m.set('ArrowDown', KeyCode.KEYCODE_DPAD_DOWN);
  m.set('Fn', KeyCode.KEYCODE_FUNCTION);
  m.set('F1', KeyCode.KEYCODE_F1);
  m.set('F2', KeyCode.KEYCODE_F2);
  m.set('F3', KeyCode.KEYCODE_F3);
  m.set('F4', KeyCode.KEYCODE_F4);
  m.set('F5', KeyCode.KEYCODE_F5);
  m.set('F6', KeyCode.KEYCODE_F6);
  m.set('F7', KeyCode.KEYCODE_F7);
  m.set('F8', KeyCode.KEYCODE_F8);
  m.set('F9', KeyCode.KEYCODE_F9);
  m.set('F10', KeyCode.KEYCODE_F10);
  m.set('F11', KeyCode.KEYCODE_F11);
  m.set('F12', KeyCode.KEYCODE_F12);
  m.set('ShiftLeft', KeyCode.KEYCODE_SHIFT_LEFT);
  m.set('ShiftRight', KeyCode.KEYCODE_SHIFT_RIGHT);
  m.set('ControlLeft', KeyCode.KEYCODE_CTRL_LEFT);
  m.set('ControlRight', KeyCode.KEYCODE_CTRL_RIGHT);
  m.set('AltLeft', KeyCode.KEYCODE_ALT_LEFT);
  m.set('AltRight', KeyCode.KEYCODE_ALT_RIGHT);
  m.set('MetaLeft', KeyCode.KEYCODE_META_LEFT);
  return m;
}

const KEY_CODES: Map<string, KeyCode> = buildKeyCodes();

/** Fn 生效（按住 Fn 或 Fn 锁亮着）时 F 排的单点注入键码：亮度 / 键盘灯 / 静音 / 音量 /
 *  麦克风静音 / 投屏 / 搜索 / 录屏 / 截屏 / Ins，与键帽副标注一一对应 */
const FN_KEY_CODES: Map<string, KeyCode> = new Map<string, KeyCode>([
  ['F1', KeyCode.KEYCODE_BRIGHTNESS_DOWN],
  ['F2', KeyCode.KEYCODE_BRIGHTNESS_UP],
  ['F3', KeyCode.KEYCODE_KBDILLUM_TOGGLE],
  ['F4', KeyCode.KEYCODE_VOLUME_MUTE],
  ['F5', KeyCode.KEYCODE_VOLUME_DOWN],
  ['F6', KeyCode.KEYCODE_VOLUME_UP],
  ['F7', KeyCode.KEYCODE_MUTE],
  ['F8', KeyCode.KEYCODE_SWITCHVIDEOMODE],
  ['F9', KeyCode.KEYCODE_SEARCH],
  ['F10', KeyCode.KEYCODE_MEDIA_RECORD],
  ['F11', KeyCode.KEYCODE_SYSRQ],
  ['F12', KeyCode.KEYCODE_INSERT]
]);

/** 单点注入里没有常规键码的键：小艺键 → 智慧键 */
const EXTRA_KEY_CODES: Map<string, KeyCode> = new Map<string, KeyCode>([
  ['XiaoYi', KeyCode.KEYCODE_ASSISTANT]
]);

@Component
export struct FullKeyboardPanel {
  @State capsOn: boolean = false;
  @State fnLock: boolean = false;
  /** 正被手指按住的修饰键（多点触控：一根手指按住 Ctrl，另一根点别的键）。
   *  故意不做 @State：按住时重建键节点会打断另一根手指的触摸序列，按压高亮交给 stateStyles */
  private heldMods: string[] = [];
  /** 这次按住 Shift 期间已经敲过别的键：抬手时不再把 Shift 切成粘滞 */
  private shiftUsed: boolean = false;
  /** 这次按住 Fn 期间已经敲过别的键：抬手时不再把 Fn 切成锁定 */
  private fnUsed: boolean = false;
  /** 这次按住鸿蒙键期间已经敲过别的键（当修饰键用）：抬手不再单独注入鸿蒙键 */
  private metaUsed: boolean = false;
  /** 长按连发：每个正在按住的键各持一个 KeyRepeat（多指同时长按互不干扰） */
  private repeaters: Map<string, KeyRepeat> = new Map<string, KeyRepeat>();
  /** 已进入连发的键抬手后抑制这次 onClick 补发（下一次按下时清掉本键残留） */
  private suppressed: string[] = [];
  /** 板面实测宽高（vp）：键宽与键高都按它算，宽窄屏、横竖屏都保持 6 行 15u 的比例 */
  @State bw: number = 0;
  @State bh: number = 0;
  @StorageProp(ImeState.PAL_BOARD) palBoard: string = '#E7EBE3';
  @StorageProp(ImeState.PAL_KEY) palKey: string = '#FFFFFF';
  @StorageProp(ImeState.PAL_KEY_FN) palKeyFn: string = '#D3D7CC';
  @StorageProp(ImeState.PAL_PRESSED) palPressed: string = '#D3D7CC';
  @StorageProp(ImeState.PAL_BRAND) palBrand: string = '#6E9237';
  @StorageProp(ImeState.PAL_ON_BRAND) palOnBrand: string = '#1F221A';
  @StorageProp(ImeState.PAL_SHADOW) palShadow: string = '#BDC1BA';
  @StorageProp(ImeState.PAL_TEXT) palText: string = '#272727';
  @StorageProp(ImeState.PAL_GLOSS) palGloss: string = '#595959';
  @StorageProp(ImeState.PAL_FAINT) palFaint: string = '#D8D8DC';
  @StorageProp(ImeState.PAL_KEY_RADIUS) palKeyRadius: number = 0;

  /** 「无法注入」提示只说一次，免得连点组合键时刷屏 */
  private injectWarned: boolean = false;
  /** 本地模式：没拿到注入授权时整个键面直接本地处理，按键不再尝试注入 */
  private localMode: boolean = false;

  aboutToAppear(): void {
    this.probeInject();
  }

  /** 面板启动时探测注入授权：已授权直接注入；未授权先拉一次系统授权弹窗申请，
   *  申请不到（设备不支持授权 / 用户拒绝 / 其他应用占用）才切本地模式——
   *  字母 / 标点 / 空格 / 回车直接进输入法内核，编辑键直接操作输入框。 */
  private probeInject(): void {
    const status = Native.injectAuthorizedStatus();
    if (status === 2) {
      return;
    }
    if (status === 0) {
      this.requestAuth();
      return;
    }
    if (status === -1) {
      // 查不到授权状态（设备没有查询接口）：用一次测试注入判定，
      // KEYCODE_UNKNOWN 真授权了也只是分发一个无意义键码，无副作用
      if (Native.injectKey(KeyCode.KEYCODE_UNKNOWN as number) === 0) {
        return;
      }
      this.requestAuth();
      return;
    }
    this.localMode = true;
    this.warnInject();
  }

  /** 拉系统授权弹窗；用户的选择经原生回调落到授权状态里，轮询拿结论 */
  private requestAuth(): void {
    const result = Native.requestInjectAuthorize();
    if (result === 3900007) {
      return;
    }
    if (result === 0 || result === 3900005 || result === 3900006) {
      this.waitAuthResult(0);
      return;
    }
    // 801 设备不支持授权申请 / 3900008 其他应用已占用授权 / 其他错误：申请不到，切本地模式
    this.localMode = true;
    this.warnInject();
  }

  /** 等授权弹窗结果：2 已授权 → 注入模式；一直 0（用户拒绝或没选）超时后切本地模式 */
  private waitAuthResult(round: number): void {
    setTimeout((): void => {
      const status = Native.injectAuthorizedStatus();
      if (status === 2) {
        return;
      }
      if (round >= 30) {
        this.localMode = true;
        this.warnInject();
        return;
      }
      this.waitAuthResult(round + 1);
    }, 500);
  }

  /** 注入失败一次即整键面切本地模式，之后按键不再尝试注入 */
  private enterLocalMode(): void {
    this.localMode = true;
    this.warnInject();
  }

  aboutToDisappear(): void {
    this.repeaters.forEach((repeater: KeyRepeat): void => {
      repeater.stop();
    });
    this.repeaters.clear();
    this.suppressed = [];
    this.heldMods = [];
    this.capsOn = false;
    this.localMode = false;
  }

  /** 单个键宽单位（vp） */
  private unitW(): number {
    return Math.max(8, (this.bw - PAD * 2 - GAP * (ROW_UNITS - 1)) / ROW_UNITS);
  }

  /** 行高（vp） */
  private keyH(): number {
    return Math.max(18, (this.bh - PAD * 2 - GAP * (ROW_COUNT - 1)) / ROW_COUNT);
  }

  private keyW(key: KeyDef): number {
    return key.w * this.unitW();
  }

  private capFont(key: KeyDef): number {
    const base = Math.max(6.5, Math.min(13.5, this.unitW() * 0.5));
    if (key.fn) {
      return base * 0.86;
    }
    if (key.kind === 'char' && key.cap.length === 1 && key.cap >= 'A' && key.cap <= 'Z') {
      return base * 1.16;
    }
    return base;
  }

  private subFont(): number {
    return Math.max(5.5, Math.min(9.5, this.unitW() * 0.36));
  }

  private subIconSize(): number {
    // F 排 1u 的键很窄（约 19dp）：副图标只占右上角小角标，不能大到压住键帽字
    return Math.max(6, Math.min(12, this.unitW() * 0.42));
  }

  private iconSize(): number {
    return Math.max(8, Math.min(16, this.unitW() * 0.62));
  }

  private subTextW(key: KeyDef): number {
    return key.sub.length * this.subFont() * 0.62 + 2;
  }

  private keyRadius(kh: number): number {
    const r = this.palKeyRadius > 0 ? this.palKeyRadius : 7;
    return Math.min(r, kh * 0.28);
  }

  private isHoldModifier(code: string): boolean {
    return HOLD_MODIFIERS.indexOf(code) >= 0;
  }

  private ctrlHeld(): boolean {
    return this.heldMods.indexOf('ControlLeft') >= 0 || this.heldMods.indexOf('ControlRight') >= 0;
  }

  private altHeld(): boolean {
    return this.heldMods.indexOf('AltLeft') >= 0 || this.heldMods.indexOf('AltRight') >= 0;
  }

  private metaHeld(): boolean {
    return this.heldMods.indexOf('MetaLeft') >= 0;
  }

  private shiftHeld(): boolean {
    return this.heldMods.indexOf('ShiftLeft') >= 0 || this.heldMods.indexOf('ShiftRight') >= 0;
  }

  /** Shift 生效：按住 Shift（BigKeys 约定同物理键盘；单击 Shift 交给系统 / 输入法切中英） */
  private shiftActive(): boolean {
    return this.shiftHeld();
  }

  /** 这次字符是否需要 Shift 上档：字母按 Shift 与 Caps 异或，符号 / 数字只看 Shift */
  private needsShift(code: string): boolean {
    if (code.startsWith('Key')) {
      return this.shiftActive() !== this.capsOn;
    }
    return this.shiftActive();
  }

  /** Fn 正被手指按住 */
  private fnHeld(): boolean {
    return this.heldMods.indexOf('Fn') >= 0;
  }

  /** Fn 生效：按住 Fn 或 Fn 锁亮着（F 排改走亮度 / 音量等副标注功能） */
  private fnActive(): boolean {
    return this.fnLock || this.fnHeld();
  }

  private keyBg(key: KeyDef): ResourceColor {
    return key.fn ? this.palKeyFn : this.palKey;
  }

  private capTint(key: KeyDef): ResourceColor {
    return this.palText;
  }

  /** Shift 亮着时把符号键的上档副标注、Fn 锁亮着时把 F 排的功能副标注换成品牌色 */
  private subHot(key: KeyDef): boolean {
    if (key.subIcon !== undefined) {
      return this.fnActive();
    }
    if (key.sub.length === 0) {
      return false;
    }
    if (key.fn) {
      return this.fnActive();
    }
    return this.shiftActive() && key.kind === 'char';
  }

  private subTint(key: KeyDef): ResourceColor {
    return this.subHot(key) ? this.palBrand : this.palGloss;
  }

  private ledOn(key: KeyDef): boolean {
    if (key.code === 'CapsLock') {
      return this.capsOn;
    }
    if (key.code === 'Fn') {
      return this.fnLock;
    }
    return false;
  }

  /** 修饰键状态拼进复用键：ForEach 只在键变化时重建，状态变了得让键跟着变才会重画 */
  private stateKey(): string {
    return `${this.capsOn ? 1 : 0}${this.fnLock ? 1 : 0}`;
  }

  private charFor(code: string): string {
    if (code.startsWith('Key') && code.length === 4) {
      const ch = code.substring(3);
      const upper = this.shiftActive() !== this.capsOn;
      return upper ? ch : ch.toLowerCase();
    }
    const pair = SYM_PAIRS.get(code);
    if (pair === undefined) {
      return '';
    }
    return this.shiftActive() ? pair[1] : pair[0];
  }

  /** 可以长按连发的键：Shift / Caps / Fn 与按住生效的修饰键（Ctrl / Alt / 鸿蒙键）除外 */
  private isRepeatable(key: KeyDef): boolean {
    if (key.kind === 'slot' || key.kind === 'shift' || key.kind === 'caps' || key.kind === 'fn') {
      return false;
    }
    return !this.isHoldModifier(key.code);
  }

  /** 连发一拍：按重复语义再走一遍这个键（退格连发带 repeat，不会每个节拍都触发成对符号删除） */
  private repeatTick(key: KeyDef): void {
    this.handleKey(key, true);
  }

  private startRepeat(key: KeyDef): void {
    if (!this.isRepeatable(key)) {
      return;
    }
    if (this.suppressed.indexOf(key.code) >= 0) {
      this.suppressed = this.suppressed.filter((code: string): boolean => code !== key.code);
    }
    let repeater = this.repeaters.get(key.code);
    if (repeater === undefined) {
      repeater = new KeyRepeat();
      this.repeaters.set(key.code, repeater);
    }
    repeater.start((): void => {
      this.repeatTick(key);
    });
  }

  private stopRepeat(key: KeyDef): void {
    const repeater = this.repeaters.get(key.code);
    if (repeater === undefined) {
      return;
    }
    repeater.stop();
    if (repeater.fired) {
      // 已进入连发：抬手后的 onClick 不能再补发一次点按
      this.suppressed = this.suppressed.concat([key.code]);
    }
    this.repeaters.delete(key.code);
  }

  /** 这次 onClick 是否对应已连发过的按住：是则吞掉并清标记 */
  private consumeSuppressed(code: string): boolean {
    const index = this.suppressed.indexOf(code);
    if (index < 0) {
      return false;
    }
    const next: string[] = this.suppressed.slice();
    next.splice(index, 1);
    this.suppressed = next;
    return true;
  }

  /** 按下：修饰键记入 heldMods（按住生效），其余可连发的键起长按连发定时器 */
  private onKeyDown(key: KeyDef): void {
    if (this.isHoldModifier(key.code)) {
      if (this.heldMods.indexOf(key.code) < 0) {
        if (key.code === 'ShiftLeft' || key.code === 'ShiftRight') {
          this.shiftUsed = false;
        }
        if (key.code === 'Fn') {
          this.fnUsed = false;
        }
        if (key.code === 'MetaLeft') {
          this.metaUsed = false;
        }
        const next: string[] = this.heldMods.slice();
        next.push(key.code);
        this.heldMods = next;
      }
    }
    this.startRepeat(key);
  }

  /** 抬手 / 滑出取消：修饰键熄掉，连发定时器停掉 */
  private onKeyUp(key: KeyDef): void {
    if (this.heldMods.indexOf(key.code) >= 0) {
      this.heldMods = this.heldMods.filter((code: string): boolean => code !== key.code);
    }
    this.stopRepeat(key);
  }

  /** Ctrl / Alt / 鸿蒙键正被按住：这时点别的键是组合键，注入系统 */
  private comboHeld(): boolean {
    return this.ctrlHeld() || this.altHeld() || this.metaHeld();
  }

  private modifierCodes(): KeyCode[] {
    const mods: KeyCode[] = [];
    if (this.ctrlHeld()) {
      mods.push(KeyCode.KEYCODE_CTRL_LEFT);
    }
    if (this.altHeld()) {
      mods.push(KeyCode.KEYCODE_ALT_LEFT);
    }
    if (this.metaHeld()) {
      mods.push(KeyCode.KEYCODE_META_LEFT);
    }
    // 只带实际按住的 Shift
    if (this.shiftHeld()) {
      mods.push(KeyCode.KEYCODE_SHIFT_LEFT);
    }
    return mods;
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (err) {
      // 面板未挂好时提示失败不影响按键
    }
  }

  private warnInject(): void {
    if (this.injectWarned) {
      return;
    }
    this.injectWarned = true;
    this.toast('未获得「按键注入」授权，全键盘改用本地输入');
  }

  /** 注入不可用时的兜底：Ctrl + A/C/X/V 走输入法自己的选区 / 剪贴板操作 */
  private fallbackCombo(mods: KeyCode[], key: KeyCode): boolean {
    if (mods.length !== 1 || mods[0] !== KeyCode.KEYCODE_CTRL_LEFT) {
      return false;
    }
    if (key === KeyCode.KEYCODE_A) {
      PanelController.sendExtendAction(inputMethodEngine.ExtendAction.SELECT_ALL);
      return true;
    }
    if (key === KeyCode.KEYCODE_C) {
      PanelController.sendExtendAction(inputMethodEngine.ExtendAction.COPY);
      return true;
    }
    if (key === KeyCode.KEYCODE_X) {
      PanelController.sendExtendAction(inputMethodEngine.ExtendAction.CUT);
      return true;
    }
    if (key === KeyCode.KEYCODE_V) {
      // 不再发 PASTE 扩展操作：它由输入框应用读剪贴板（需要 READ_PASTEBOARD，普通应用拿不到）。
      // 改走输入法自己的安全粘贴：能读系统剪贴板就贴当前内容，读不到退回剪贴板历史最近一条
      if (ImeState.hasComposition()) {
        ImeSession.reinput();
      }
      ImeSession.safePaste();
      return true;
    }
    return false;
  }

  private degradeCombo(mods: KeyCode[], key: KeyCode): void {
    if (!this.fallbackCombo(mods, key)) {
      this.warnInject();
    }
  }

  private injectNative(mods: KeyCode[], key: KeyCode): number {
    const codes: number[] = [];
    for (let i = 0; i < mods.length; i++) {
      codes.push(mods[i] as number);
    }
    return Native.injectKeyCombo(codes, key as number);
  }

  /**
   * 本地模式判定：面板启动时探测一次授权（probeInject），没授权就整体切本地；
   * 注入模式下按键若失败（201 无权限 / 801 不支持 / 其他错误）也当场切本地并回退本动作。
   * 不拉系统授权弹窗——弹窗会抢焦点导致输入会话失联，后续本地按键也全部无效。
   * 本地模式下全键盘照常打字（组句 / 候选 / 编辑 / 中英切换），仅系统级功能键受限。
   */
  private injectOrLocal(code: number, local: () => void): void {
    if (this.localMode) {
      local();
      return;
    }
    const result = Native.injectKey(code);
    if (result === 0) {
      return;
    }
    this.enterLocalMode();
    local();
  }

  /** 上档键注入（注入 Shift+键），失败时退回本地动作 */
  private injectShiftedOrLocal(key: KeyCode, local: () => void): void {
    if (this.localMode) {
      local();
      return;
    }
    const result = this.injectNative([KeyCode.KEYCODE_SHIFT_LEFT], key);
    if (result === 0) {
      return;
    }
    this.enterLocalMode();
    local();
  }

  /** 组合键注入（同步）：原生一次完成「修饰键按下 → 目标键按下 / 抬起 → 修饰键松开」 */
  private injectCombo(mods: KeyCode[], key: KeyCode): void {
    if (this.localMode) {
      this.degradeCombo(mods, key);
      return;
    }
    const result = this.injectNative(mods, key);
    if (result === 0) {
      return;
    }
    // 没权限 / 不支持：切本地模式，Ctrl+A/C/X/V 走本地选区 / 剪贴板
    this.enterLocalMode();
    this.degradeCombo(mods, key);
  }

  /** 单键注入（同步）：Esc、F1–F12 / Fn 功能键、小艺键、鸿蒙键；本地模式下只跑有本地动作的键 */
  private injectSingleOr(code: number, local: (() => void) | undefined): void {
    if (this.localMode) {
      if (local !== undefined) {
        local();
      }
      return;
    }
    const result = Native.injectKey(code);
    if (result === 0) {
      return;
    }
    this.enterLocalMode();
    if (local !== undefined) {
      local();
    }
  }

  /** repeat 为 true 表示这一拍来自长按连发（退格走 repeat 语义，不重复触发成对符号删除） */
  private handleKey(key: KeyDef, repeat: boolean = false): void {
    if (key.kind === 'slot') {
      return;
    }
    KeyFeedback.tap(key.kind === 'backspace' || key.kind === 'del');
    if (this.shiftHeld() && key.kind !== 'shift') {
      this.shiftUsed = true;
    }
    if (this.fnHeld() && key.kind !== 'fn') {
      this.fnUsed = true;
    }
    if (this.metaHeld() && key.code !== 'MetaLeft') {
      this.metaUsed = true;
    }
    if (key.kind === 'shift') {
      // 按住 Shift 期间敲过别的键（上档组合）：抬手只熄掉按住态，不再单独注入 Shift；
      // 单独点一下 Shift：注入 Shift 键事件，经系统分发到输入法（PhysicalKeys 单 Shift 抬手切中英）
      if (this.shiftUsed) {
        this.shiftUsed = false;
      } else {
        this.injectOrLocal(KeyCode.KEYCODE_SHIFT_LEFT as number, (): void => {
          ImeSession.toggleChinese();
        });
      }
      return;
    }
    if (key.kind === 'caps') {
      this.capsOn = !this.capsOn;
      return;
    }
    if (key.kind === 'fn') {
      // 按住 Fn 期间敲过别的键（Fn+Fx 走功能键）：抬手不再切 Fn 锁；单独点一下才切换锁定
      if (this.fnUsed) {
        this.fnUsed = false;
      } else {
        this.fnLock = !this.fnLock;
      }
      return;
    }
    if (this.isHoldModifier(key.code)) {
      // Ctrl / Alt 只按住生效（heldMods 由 onTouch 维护），单独点一下不触发动作；
      // 鸿蒙键单独点一下（按住期间没敲别的键）注入 META_LEFT（系统回到桌面 / 唤起小艺），
      // 按住当修饰键用（鸿蒙键+其它键）则抬手不再单独注入
      if (key.code === 'MetaLeft') {
        if (this.metaUsed) {
          this.metaUsed = false;
        } else {
          // 鸿蒙键单点：没注入权限时键盘内没有等价动作，静默忽略
          this.injectSingleOr(KeyCode.KEYCODE_META_LEFT as number, undefined);
        }
      }
      return;
    }
    if (this.comboHeld()) {
      // 多点触控组合键（按住 Ctrl / Alt / 鸿蒙键再点别的键）：注入系统，不走本地上屏
      const target = KEY_CODES.get(key.code);
      if (target !== undefined) {
        this.injectCombo(this.modifierCodes(), target);
        return;
      }
    }
    if (key.kind === 'space') {
      // 空格注入给系统 → 输入法 PhysicalKeys：组句中上屏首选 / 候选，否则原样空格
      this.injectOrLocal(KeyCode.KEYCODE_SPACE as number, (): void => {
        if (repeat) {
          ImeSession.commitKeep(' ');
        } else {
          ImeSession.space();
        }
      });
      return;
    }
    if (key.kind === 'backspace') {
      this.injectOrLocal(KeyCode.KEYCODE_DEL as number, (): void => {
        ImeSession.backspace(repeat);
      });
      return;
    }
    if (key.kind === 'del') {
      if (AppStorage.get<boolean>(ImeState.EDIT_OPEN) ?? false) {
        ImeSession.backspace(repeat);
      } else {
        PanelController.deleteBackward(1);
      }
      return;
    }
    if (key.kind === 'enter') {
      this.injectOrLocal(KeyCode.KEYCODE_ENTER as number, (): void => {
        ImeSession.enter();
      });
      return;
    }
    if (key.kind === 'tab') {
      ImeSession.commitKeep('    ');
      return;
    }
    if (key.kind === 'cursor') {
      if (key.code === 'ArrowLeft') {
        ImeSession.moveCursor(ImeSession.CURSOR_LEFT);
      } else if (key.code === 'ArrowRight') {
        ImeSession.moveCursor(ImeSession.CURSOR_RIGHT);
      } else if (key.code === 'ArrowUp') {
        ImeSession.moveCursor(ImeSession.CURSOR_UP);
      } else if (key.code === 'ArrowDown') {
        ImeSession.moveCursor(ImeSession.CURSOR_DOWN);
      }
      return;
    }
    if (key.kind === 'char') {
      // 字母 / 数字 / 标点全部注入系统按键事件 → 经输入法 PhysicalKeys 进组句 / 选词 / 标点转换，
      // 中文输入与物理键盘一致；上档（Shift 按住或 Caps 锁）时注入 Shift+键；
      // 注入不可用时退回本地的同一套处理（字母进引擎组句、英文出候选、数字 / 标点按 PhysicalKeys 语义），
      // 不直接 commit——否则英文会绕过引擎直接上屏、候选栏空白
      const target = KEY_CODES.get(key.code);
      if (target === undefined) {
        return;
      }
      const local = (): void => {
        const ch = this.charFor(key.code);
        if (ch.length === 0) {
          return;
        }
        if (key.code.startsWith('Key')) {
          const lower = ch.toLowerCase();
          ImeSession.inputPhysicalChar(lower, ch !== lower);
        } else if (ch >= '0' && ch <= '9') {
          ImeSession.inputDigit(ch);
        } else {
          ImeSession.inputPunct(ch);
        }
      };
      if (this.needsShift(key.code)) {
        this.injectShiftedOrLocal(target, local);
      } else {
        this.injectOrLocal(target as number, local);
      }
      return;
    }
    // 剩下的无本地文字动作的键（Esc、F1–F12、小艺键）：单点注入系统；
    // Fn 生效时 F 排改注入副标注的功能键（亮度 / 音量 / 搜索 / 录屏 / 截屏 / Ins 等）
    let target: KeyCode | undefined = EXTRA_KEY_CODES.get(key.code);
    if (target === undefined) {
      target = KEY_CODES.get(key.code);
    }
    if (target !== undefined && this.fnActive()) {
      const fnTarget = FN_KEY_CODES.get(key.code);
      if (fnTarget !== undefined) {
        target = fnTarget;
      }
    }
    if (target !== undefined) {
      // 没注入权限时回退到键盘内处理：Esc 退回输入法自己的收回组句（同 PhysicalKeys ESCAPE 的本地动作）
      const local = key.code === 'Escape' ? (): void => {
        ImeSession.reinput();
      } : undefined;
      this.injectSingleOr(target as number, local);
    }
  }

  /** 上下两枚半高键（↑ / ↓ 共用一个键位） */
  @Builder
  slotView(key: KeyDef) {
    Column({ space: GAP }) {
      this.keyView(key.inner[0], this.unitW(), (this.keyH() - GAP) / 2)
      this.keyView(key.inner[1], this.unitW(), (this.keyH() - GAP) / 2)
    }
    .width(this.unitW())
    .height(this.keyH())
  }

  @Builder
  keyView(key: KeyDef, kw: number, kh: number) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Stack({ alignContent: Alignment.Center }) {
        if (key.icon !== undefined) {
          Row() {
            Glyph({ icon: key.icon, iconSize: this.iconSize(), tint: this.capTint(key) })
          }
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
        } else if (key.kind === 'space') {
          Column()
            .width(kw * 0.26)
            .height(3)
            .borderRadius(1.5)
            .backgroundColor(this.palText)
            .opacity(0.22)
        } else {
          Text(key.cap)
            .fontSize(this.capFont(key))
            .fontWeight(key.kind === 'char' && key.cap.length === 1
              && key.cap >= 'A' && key.cap <= 'Z' ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(this.capTint(key))
            .maxLines(1)
            .minFontSize(4)
            .maxFontSize(this.capFont(key))
            .textOverflow({ overflow: TextOverflow.Clip })
            .textAlign(TextAlign.Center)
            .padding({ left: 1, right: 1 })
        }

        if (key.subIcon !== undefined) {
          Row() {
            Glyph({ icon: key.subIcon, iconSize: this.subIconSize(), tint: this.subTint(key) })
          }
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .width(this.subIconSize() + 2)
          .height(this.subIconSize() + 2)
          .position({ x: kw - this.subIconSize() - 3, y: 2 })
        } else if (key.sub.length > 0) {
          Text(key.sub)
            .fontSize(this.subFont())
            .fontColor(this.subTint(key))
            .maxLines(1)
            .position({ x: kw - this.subTextW(key) - 4, y: 3 })
        }

        if (key.led) {
          Column()
            .width(5)
            .height(5)
            .borderRadius(2.5)
            .backgroundColor(this.ledOn(key) ? this.palBrand : this.palFaint)
            .position({ x: 4, y: 4 })
        }
      }
      .width(kw)
      .height(kh)
    }
    .width(kw)
    .height(kh)
    .padding(0)
    .backgroundColor(this.keyBg(key))
    .borderRadius(this.keyRadius(kh))
    .shadow({ radius: 0.6, offsetX: 0, offsetY: 1, color: this.palShadow })
    .stateStyles({
      pressed: {
        .backgroundColor(this.palPressed)
      }
    })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.onKeyDown(key);
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.onKeyUp(key);
      }
    })
    .onClick((): void => {
      // 长按已进入连发：抬手后的这次 onClick 不补发
      if (this.consumeSuppressed(key.code)) {
        return;
      }
      this.handleKey(key);
    })
  }

  build() {
    Column() {
      Column({ space: GAP }) {
        if (this.bw > 0 && this.bh > 0) {
          ForEach(KEY_ROWS, (row: KeyDef[], ri: number) => {
            Row({ space: GAP }) {
              ForEach(row, (key: KeyDef) => {
                if (key.kind === 'slot') {
                  this.slotView(key)
                } else {
                  this.keyView(key, this.keyW(key), this.keyH())
                }
              }, (key: KeyDef) => `${key.code}_${key.w}_${this.stateKey()}`)
            }
            .width('100%')
            .height(this.keyH())
          }, (row: KeyDef[], ri: number) => `fk_row_${ri}_${this.stateKey()}`)
        }
      }
      .width('100%')
      .layoutWeight(1)
      .padding(PAD)
      .alignItems(HorizontalAlign.Start)
      .backgroundColor(this.palBoard)
      .borderRadius(14)
      .border({ width: 1, color: this.palFaint })
      .onAreaChange((_old: Area, now: Area): void => {
        const w = Number(now.width);
        const h = Number(now.height);
        if (Math.abs(w - this.bw) > 0.5 || Math.abs(h - this.bh) > 0.5) {
          this.bw = w;
          this.bh = h;
        }
      })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 3, right: 3, top: 5, bottom: 6 })
  }
}
