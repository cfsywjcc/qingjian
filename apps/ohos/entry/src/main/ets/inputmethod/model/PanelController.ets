/**
 * 输入法框架粘合层：创建软键盘 Panel、注册输入会话监听、向上屏接口转发。
 * 框架接口用法对齐 docs/design/harmony-ui.md「与 Rust 帧的对接」与参考工程
 * inputMethod-ohos 的 KeyboardController。
 */
import { display, window } from '@kit.ArkUI';
import { InputMethodSubtype, inputMethodEngine, InputMethodExtensionContext } from '@kit.IMEKit';
import { KeyEvent } from '@kit.InputKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { ImeState, FLOAT_BAR_VP, FLOAT_BOTTOM_BAR_VP, OHOS_BAR_VP, EDITOR_AREA_VP, PREEDIT_BAND_VP } from './ImeState';
import { ImePrefs } from './ImePrefs';
import { ImeSubtype } from './ImeSubtype';
import { Palette } from './Palette';
import { PhysicalKeys } from './PhysicalKeys';
import { PhysicalDevice } from './PhysicalDevice';
import { ClipboardWatcher } from './ClipboardWatcher';

/** 键盘高度基准系数：原 90% 档高度重新定义为 100% 档，各档百分比(0.8–1.3)不变、实际高度整体乘 0.9 */
const KEYBOARD_HEIGHT_BASE: number = 0.9;
/** 100% 档键盘内容高度占「当前屏幕高度」的比例：按屏高算，横竖屏/折叠展开自动缩放。
 *  基准取 0.38（约对齐原型 272vp@712vp 屏高）；再乘 KEYBOARD_HEIGHT_BASE 与用户设置的百分比(0.8–1.3)。 */
const KEYBOARD_BASE_RATE: number = 0.38;
/** 键盘内容区（顶栏 + 四行键）的可用下限（vp）：横屏屏高很小，按比例算会把键盘压到
 *  每行十几 vp 完全没法用。横屏 360vp 屏高 × 70% 上限 − 28vp 导航条避让 = 224vp，
 *  取下限 224 正好把 70% 额度用满，键区约 154vp（四行各 ~28vp）。 */
const KEYBOARD_MIN_CONTENT_VP: number = 224;

/** 键盘高度硬上限：不超过当前屏幕高度的 70%，超出部分不生效（贴底固定键盘） */
const KEYBOARD_MAX_RATE: number = 0.70;

/** 桌面候选窗浮层（M7.2）起手尺寸（vp）：位图没出来时先把窗立起来，位图到了再贴尺寸 */
const DESKTOP_DEFAULT_W_VP: number = 320;
const DESKTOP_DEFAULT_H_VP: number = 224;
/** 浮层离光标与屏幕边的留白（vp） */
const DESKTOP_MARGIN_VP: number = 8;

/** 桌面常驻状态栏（独立 STATUS_BAR 面板）尺寸（vp）与离屏幕右下角的留白 */
const STATUS_W_VP: number = 150;
const STATUS_H_VP: number = 40;
const STATUS_MARGIN_VP: number = 12;

/** 悬浮键盘窗口宽（vp）：占屏宽的比例、最大与最小；离屏幕底部的默认留白 */
const FLOAT_WIDTH_RATIO: number = 0.86;
const FLOAT_MAX_W_VP: number = 560;
const FLOAT_MIN_W_VP: number = 300;
const FLOAT_MARGIN_VP: number = 8;
const FLOAT_BOTTOM_VP: number = 64;
/** 悬浮键盘底部离屏幕底边不超过这个高度（vp）就算进了停靠区：显示提示，松手吸附回固定键盘 */
const FLOAT_DOCK_ZONE_VP: number = 32;

export class PanelController {
  private static mContext: InputMethodExtensionContext | undefined = undefined;
  private static panel: inputMethodEngine.Panel | undefined = undefined;
  /** 桌面常驻状态栏面板（独立 STATUS_BAR 类型，与软键盘面板并存） */
  private static statusPanel: inputMethodEngine.Panel | undefined = undefined;
  private static statusPanelShow: boolean = false;
  /** 状态栏「本意是显示」：show / hide 都是异步回调，statusPanelShow 只算确认，不能当去重判据
   *  ——show 还没回调时它仍是 false，会话已解绑的那次收起会被跳过，状态栏就一直挂着 */
  private static statusWanted: boolean = false;
  /** 状态栏 show 已发出、还没被回调确认：同一次显示别重复 moveTo + show */
  private static statusShowing: boolean = false;
  /** 收起后的确认计时器：仍本意要收就再 hide 一次（防解绑瞬间的 hide 被系统吞掉） */
  private static statusHideTimer: number = -1;
  /** 状态栏当前落点（px）：拖动基准从这里读，比读存盘值准（存盘可能早于 clamp） */
  private static statusX: number = 0;
  private static statusY: number = 0;
  /** 本进程里用户拖过状态栏：存盘读不到时按内存落点恢复，别弹回右下角初始位置 */
  private static statusPosDragged: boolean = false;
  private static textInputClient: inputMethodEngine.InputClient | undefined = undefined;
  private static kbController: inputMethodEngine.KeyboardController | undefined = undefined;
  private static delegate: inputMethodEngine.KeyboardDelegate = inputMethodEngine.getKeyboardDelegate();
  private static panelShow: boolean = false;

  public static dWidthPx: number = 1080;
  /** 屏幕高度（px）：面板请求高度按它封顶，横屏屏高小，过高会被系统压缩导致布局溢出 */
  public static dHeightPx: number = 1920;
  public static densityDPI: number = 480;
  /** 悬浮拼音胶囊实际宽度（px，面板窗口坐标）：只把这一截加进系统输入热区，透明带其余部分不挡应用 */
  private static preeditTouchPx: number = 0;
  /** 默认屏 id：display 的 change 事件外接屏也会发，只响应默认屏 */
  private static defaultDisplayId: number = -1;
  /** display 变化回调（SDK 签名 Callback<number>：参数是变化的 displayId，这里不用） */
  private static displayChangeCallback: ((displayId: number) => void) | undefined = undefined;
  /** 面板真实尺寸回调（SDK 要求 off 时传同一个引用） */
  private static panelSizeCallback: inputMethodEngine.SizeChangeCallback | undefined = undefined;
  /** 是否已量到面板真实尺寸（UI 根容器 onAreaChange / 面板 sizeChange）。
   *  量到之后布局只认真实尺寸，请求值不再覆盖——否则拖动把手时请求值与真实值来回写，
    *  会把底栏挤进输入区、滑动条越滑越抖。 */
  private static panelMeasured: boolean = false;

  /** 桌面候选窗形态（M7.2）：面板切成候选窗浮层，跟着光标走 */
  private static desktopMode: boolean = false;
  /** 用户从状态栏主动唤起软键盘后为真：物理键盘还连着，此时要屏蔽 keyboardShow / 插拔
   *  引起的桌面重入，让软键盘留住；拔键盘或新会话时清除 */
  private static softKeyboardPinned: boolean = false;
  /** 从状态栏切虚拟键盘的过渡中：changeFlag 与 resize 会捎回一条过期的 hide / keyboardHide，
   *  这期间忽略它们——否则刚显示出来的键盘会被立刻收掉（点第一次没反应、再点一次才出来） */
  private static softShowInFlight: boolean = false;
  /** 已贴到面板上的浮层尺寸（px）：位图尺寸没变就不重复 resize（窗口尺寸一轮查询内不变） */
  private static desktopW: number = 0;
  private static desktopH: number = 0;
  /** 桌面候选窗的光标位置（px，cursorContextChange）：x = 光标顶部 x，y = 光标底部 y */
  private static cursorX: number = 0;
  private static cursorY: number = 0;
  private static cursorHeight: number = 0;
  /** 桌面候选窗自己收起时不当作键盘收起：组句上文不断（hide 回调的 resetHook 跳过一次） */
  private static desktopHideGuard: boolean = false;
  /** 桌面候选窗「期望」显隐（有组字或候选才显示）。show/hide 是异步的，
   *  用这个做真源而不是 panelShow（回调才更新），避免「显示后立刻清空」时回调竞态 */
  private static desktopWanted: boolean = false;

  /** PanelFlag 数值（26.0.0 SDK）：FLG_FIXED=0、FLG_FLOATING=1、FLAG_CANDIDATE=2（since 15，
   *  候选窗样式，显隐完全由输入法控制，参考工程建面板传的就是它） */
  private static readonly FLAG_FIXED: number = 0;
  private static readonly FLAG_FLOATING: number = 1;
  private static readonly FLAG_CANDIDATE: number = 2;

  /** 悬浮键盘（档 3）：面板切成悬浮态、收窄成可拖动的窗口；位置存屏幕 px */
  private static floating: boolean = false;
  private static floatX: number = 0;
  private static floatY: number = 0;
  /** 悬浮窗口是否已经落过点：显示回调里按它补一次 moveTo（系统可能把窗口挪回默认位置） */
  private static floatPlaced: boolean = false;
  /** 悬浮键盘当前是否落在屏幕底部停靠区 */
  private static floatDock: boolean = false;

  /** 键盘下方系统保留区域高度（vp） */
  private static systemBottomVp: number = 0;

  /** inputStop 时由 ImeSession 注册的复位回调，避免 model 层相互 import */
  public static resetHook: (() => void) | undefined = undefined;
  /** inputStart 时由 ImeSession 注册的引擎同步回调（方案、外观、候选条位图） */
  public static startHook: (() => void) | undefined = undefined;
  /** 输入框属性（inputPattern）解析完 / 会话开始时由 ImeSession 注册：决定私密、直通、纯标点、数字键盘。
   *  -1 表示新会话先回到普通文本缺省，等 getEditorAttribute 返回再按实际类型交一次 */
  public static editorHook: ((inputPattern: number) => void) | undefined = undefined;
  /** inputStart 会话序号：异步 getEditorAttribute 回来时旧会话已结束就丢弃 */
  private static inputToken: number = 0;

  public static vp2px(vp: number): number {
    return vp * (PanelController.densityDPI / 160);
  }

  /**
   * 重读屏幕「实际」尺寸（px / density）——所有 resize 动作都必须先过这里，
   * 目标宽高以当前屏幕实际尺寸为准，而不是用可能陈旧的缓存。
   * 返回宽高/密度是否真的变了（没变就不必 resize/重排）。
   */
  private static refreshDisplay(): boolean {
    try {
      const dis = display.getDefaultDisplaySync();
      const changed = dis.width !== PanelController.dWidthPx
        || dis.height !== PanelController.dHeightPx
        || dis.densityDPI !== PanelController.densityDPI;
      PanelController.dWidthPx = dis.width;
      PanelController.dHeightPx = dis.height;
      PanelController.densityDPI = dis.densityDPI;
      PanelController.defaultDisplayId = dis.id;
      return changed;
    } catch (error) {
      return false;
    }
  }

  /**
   * 请求尺寸下发前，给 AppStorage 一个「请求值」占位，让首帧键盘不至于用默认宽度排版。
   * 注意：只有当 UI 还没回报真实尺寸时才写；一旦 onAreaChange / sizeChange 回报过真实
   * 尺寸（panelMeasured=true），这里的请求值绝不能再覆盖——布局必须以 UI 实际量到的
   * 宽高为准（横竖屏切换、系统压缩面板高度时请求值和真实值会不同，覆盖就显示异常）。
   */
  private static seedPanelSize(): void {
    if (PanelController.panelMeasured) {
      return;
    }
    const density = PanelController.densityDPI > 0 ? PanelController.densityDPI / 160 : 3;
    AppStorage.setOrCreate(ImeState.PANEL_W, PanelController.panelWidthPx() / density);
    AppStorage.setOrCreate(ImeState.PANEL_H, PanelController.panelHeightPx() / density);
  }

  /**
   * UI 根容器 onAreaChange 报上来的真实尺寸（vp）——布局的唯一真源。
   * 键盘组件读的 PANEL_W/PANEL_H 一律以它为准，请求值只作首帧占位。
   * 同值不写：拖动把手时 onAreaChange 每帧回调，去重避免无谓刷新引起抖动。
   */
  public static reportUiArea(widthVp: number, heightVp: number): void {
    if (!Number.isFinite(widthVp) || !Number.isFinite(heightVp) || widthVp <= 0 || heightVp <= 0) {
      return;
    }
    PanelController.panelMeasured = true;
    const oldW = AppStorage.get<number>(ImeState.PANEL_W) ?? 0;
    const oldH = AppStorage.get<number>(ImeState.PANEL_H) ?? 0;
    if (Math.abs(oldW - widthVp) < 0.5 && Math.abs(oldH - heightVp) < 0.5) {
      return;
    }
    AppStorage.setOrCreate(ImeState.PANEL_W, widthVp);
    AppStorage.setOrCreate(ImeState.PANEL_H, heightVp);
  }

  /**
   * 面板真实尺寸回来时以它为准（Panel.on('sizeChange')，API 12+）。
   * 我们 resize 的是「请求值」，系统可能压缩：横屏屏高小时尤其明显。
   * 键盘若按请求值排版，实际可见区域更矮，底栏就会被挤到按键区上。
   * 这里只写状态、不再 resize，避免和系统来回互相触发。
   */
  private static onPanelSizeChange(size: window.Size): void {
    if (PanelController.desktopMode || size === undefined || size.width <= 0 || size.height <= 0) {
      return;
    }
    const density = PanelController.densityDPI > 0 ? PanelController.densityDPI / 160 : 3;
    // 统一走 reportUiArea：与 UI 根容器 onAreaChange 共用同一条去重/写盘路径，
    // 并标记已量到真实尺寸，之后请求值不再覆盖 UI 实测宽高。
    PanelController.reportUiArea(size.width / density, size.height / density);
  }

  /**
   * 屏幕尺寸/方向变了（横竖屏切换、折叠屏展开）：重读 display，重排整个面板。
   * 横竖屏切换后宽高交换，若不重读：PANEL_W 停在旧值→宽屏键盘按窄屏排版显示异常；
   * PANEL_H 停在旧值→横屏窄高度里按竖屏高度排版、底栏被挤到输入区。
   * 面板尺寸不在软键盘里走 onAreaChange（不回调），只在这里 + 建窗/inputStart 时同步。
   */
  public static onDisplayChange(): void {
    // 横竖屏切换有传播延迟，尺寸没真正变化就别折腾面板（避免无谓 resize/重排）
    if (!PanelController.refreshDisplay()) {
      return;
    }
    if (PanelController.desktopMode) {
      // 桌面候选窗：浮层尺寸跟位图，位置重新贴光标（屏幕边界 clamp 用新屏宽）
      PanelController.moveDesktop();
      PanelController.syncStatusBar();
      return;
    }
    // 横竖屏切换后系统保留区高度可能变：重新查询并更新
    void PanelController.refreshSystemBottom(true);
    // 屏幕真的变了（横竖屏/折叠）：清掉旧方向的测量标记，允许用「按新屏幕实际尺寸算出的」
    // 请求值兜底排版；新方向的 onAreaChange / sizeChange 回来后再覆盖为 UI 实测值。
    // 不清的话，某些不回调 onAreaChange 的机型 PANEL_W/H 会永远停在旧方向尺寸。
    PanelController.panelMeasured = false;
    // 固定键盘 resize 到新屏宽/受屏高约束的高度；悬浮窗宽度按屏宽重算后也要重新落点
    const panel = PanelController.panel;
    if (panel === undefined) {
      PanelController.seedPanelSize();
      return;
    }
    PanelController.fitPanel(panel).then((): void => {
      PanelController.seedPanelSize();
      if (PanelController.floating) {
        const pos = PanelController.floatPlaced
          ? PanelController.floatPos() : PanelController.floatDefaultPos();
        PanelController.moveFloatTo(pos[0], pos[1]);
      }
    }).catch((): void => {
      // resize 没被接受：状态仍按新尺寸排版，下次 inputStart 再试
      PanelController.seedPanelSize();
    });
    // 状态栏在屏幕右下角：横竖屏切换后按新屏宽/高重新落点
    PanelController.syncStatusBar();
  }

  /** 键盘高度调节时顶部多出一条把手与提示 */
  private static extraHeightVp(): number {
    return AppStorage.get<string>(ImeState.MODE) === ImeState.MODE_RESIZE ? 56 : 0;
  }

  /** 悬浮编辑框（EDIT_OPEN）多出来的高度（vp）：编辑框浮在整块键盘页面最上方，键盘高度不变 */
  private static editorAreaVp(): number {
    return (AppStorage.get<boolean>(ImeState.EDIT_OPEN) ?? false) ? EDITOR_AREA_VP : 0;
  }

  /** 悬浮键盘拖动条的高度（vp）：悬浮态下多出来的那一条 */
  private static floatBarVp(): number {
    return PanelController.floating ? FLOAT_BAR_VP : 0;
  }

  /** 悬浮键盘底部备用拖动条的高度（vp）：顶部拖动条被通知栏挡住时的备用入口。
   *  开源鸿蒙适配开着时底部拖动区并进 OhosBottomBar（中间空白位就地拖），不再另加高。 */
  private static floatBottomBarVp(): number {
    if (!PanelController.floating) {
      return 0;
    }
    const fit = AppStorage.get<boolean>(ImeState.FULL_FIT) ?? false;
    return fit ? 0 : FLOAT_BOTTOM_BAR_VP;
  }

  /** 面板宽度（px）：悬浮键盘只占屏宽的一部分，固定键盘铺满 */
  public static panelWidthPx(): number {
    return PanelController.floating ? PanelController.vp2px(PanelController.floatingWidthVp())
      : PanelController.dWidthPx;
  }

  /** 悬浮窗口宽度（vp）：按屏宽比例给，夹在最小与最大之间 */
  private static floatingWidthVp(): number {
    const density = PanelController.densityDPI > 0 ? PanelController.densityDPI / 160 : 3;
    const screenVp = PanelController.dWidthPx / density;
    return Math.min(FLOAT_MAX_W_VP, Math.max(FLOAT_MIN_W_VP, screenVp * FLOAT_WIDTH_RATIO));
  }

  /** 面板目标高度（px）：键盘内容高度 = 当前屏幕高度 × 基准比例 × 用户设置百分比，
   *  再加上附加条（开源鸿蒙底栏 / 高度把手 / 悬浮拖动条）——附加条是固定高度，不跟着缩放。
   *  与参考工程 inputMethod-ohos 的 dHeight * keyHeightRate 同款：以「当前屏幕高度」为基准，
   *  横竖屏切换、折叠展开后屏高变了，键盘高度按比例自动跟着变，而不是拿固定数值乘百分比。
   *
   *  硬约束：固定键盘高度不得超过当前屏幕高度的 70%，超出部分不生效（截断）。
   *  悬浮窗整窗可拖动、不贴底，不受贴底上限约束。 */
  public static panelHeightPx(): number {
    return PanelController.panelHeightFor(PanelController.dHeightPx);
  }

  /** 指定屏幕高度（px）下的面板高度；横竖屏 adjustPanelRect 要同时给出两个方向的高度 */
  private static panelHeightFor(dispHeightPx: number): number {
    const scale = AppStorage.get<number>(ImeState.KB_SCALE) ?? 1;
    const fit = AppStorage.get<boolean>(ImeState.FULL_FIT) ?? false;
    const density = PanelController.densityDPI > 0 ? PanelController.densityDPI / 160 : 3;
    const screenVp = dispHeightPx / density;
    // 键盘内容按屏高比例算，但不低于可用下限——横屏屏高小，纯按比例会把键盘压扁没法用
    const contentVp = Math.max(screenVp * KEYBOARD_BASE_RATE * KEYBOARD_HEIGHT_BASE * scale,
      KEYBOARD_MIN_CONTENT_VP);
    // 附加条固定高度叠加（不缩放，否则底栏/把手会被放大）
    // 底部导航条区域由「开源鸿蒙适配」开关管：开着时自画底栏（OHOS_BAR_VP）就占这条区域，
    // 关着时不留任何空白，键盘直接铺到底（系统手势条叠在底部是系统行为）。
    const sysBottom = PanelController.floating ? 0 : PanelController.systemBottomVp;
    const barsVp = (fit ? OHOS_BAR_VP : 0) + PanelController.extraHeightVp()
      + PanelController.floatBarVp() + PanelController.floatBottomBarVp()
      + PanelController.editorAreaVp() + sysBottom + PREEDIT_BAND_VP;
    const wantVp = contentVp + barsVp;
    // 贴底固定键盘：70% 屏高封顶；悬浮窗不夹屏高
    const maxVp = screenVp * KEYBOARD_MAX_RATE;
    const capVp = PanelController.floating || screenVp <= 0 ? wantVp : Math.min(wantVp, maxVp);
    return PanelController.vp2px(Math.max(120, capVp));
  }

  /** 键盘高度/缩放变化后重设窗口高度；失败忽略（面板尚未创建时）。
   *
   *  单向数据流：设置只决定「请求尺寸」→ resize 面板窗口 → 系统回传 sizeChange /
   *  UI 容器回传 onAreaChange → reportUiArea 写 PANEL_W/H → 键盘重排。
   *  这里绝不把请求尺寸写进 PANEL_W/H（那就是用设置值反向驱动 UI、和 UI 事件形成循环），
   *  UI 布局尺寸只认实际量到的宽高。resize 前先重读屏幕实际尺寸，保证高度按当前屏高算。 */
  public static applyKeyboardScale(): void {
    PanelController.refreshDisplay();
    const panel = PanelController.panel;
    if (panel === undefined) {
      return;
    }
    PanelController.fitPanel(panel)
      .catch((): void => {
        // resize 未被接受：等下一次 inputStart 或屏幕事件再试，不写 UI 尺寸
      });
  }

  /** 固定软键盘的面板几何：API 15+ 用 adjustPanelRect 把窗口底边贴到屏幕最底，
   *  盖住系统底栏/手势条那截保留区，Index 底部用键盘背景色铺满；失败再退回 resize。 */
  private static adjustFixedPanel(panel: inputMethodEngine.Panel): boolean {
    if (PanelController.floating || PanelController.desktopMode || deviceInfo.sdkApiVersion < 15) {
      return false;
    }
    try {
      const screen = display.getDefaultDisplaySync();
      const short = Math.min(screen.width, screen.height);
      const long = Math.max(screen.width, screen.height);
      const uprightHeight = PanelController.panelHeightFor(long);
      const turnedHeight = PanelController.panelHeightFor(short);
      const upright: window.Rect = {
        left: 0,
        top: Math.max(0, long - uprightHeight),
        width: short,
        height: uprightHeight
      };
      const turned: window.Rect = {
        left: 0,
        top: Math.max(0, short - turnedHeight),
        width: long,
        height: turnedHeight
      };
      // 面板窗口顶部多出的 PREEDIT_BAND_VP 是盖在应用上的透明悬浮拼音带（同优墨 over-app 编码条）：
      // 避让线和输入热区都从带底（键盘真正开始处）算起，应用输入框只避开键盘本体，
      // 不会被这 24vp 顶上去——悬浮拼音不占键盘高度，只浮在候选条上方。
      const band = PanelController.vp2px(PREEDIT_BAND_VP);
      // inputRegion 坐标相对面板窗口左上角（不是屏幕坐标）：必须从带底开始，
      // 否则整块面板落在区域外或把透明带也算进键盘，点一下按键系统就当作点了外部输入框/顶起应用
      const uprightInput: window.Rect = { left: 0, top: band, width: short, height: uprightHeight - band };
      const turnedInput: window.Rect = { left: 0, top: band, width: long, height: turnedHeight - band };
      panel.adjustPanelRect(inputMethodEngine.PanelFlag.FLG_FIXED, {
        portraitRect: upright,
        portraitAvoidY: band,
        portraitInputRegion: [uprightInput],
        landscapeRect: turned,
        landscapeAvoidY: band,
        landscapeInputRegion: [turnedInput]
      } as inputMethodEngine.EnhancedPanelRect);
      // 系统输入热区 = 键盘本体 + 当前拼音胶囊实际宽度那一截（同优墨把编码条矩形加进 updateRegion）；
      // 透明带其余宽度不加，点空白处仍然落到后面的应用。胶囊宽度由 UI onAreaChange 实时回报。
      PanelController.applyFixedRegion(panel);
      return true;
    } catch (error) {
      return false;
    }
  }

  /** 固定键盘的输入热区：键盘本体从悬浮带底开始，只有真正显示拼音的胶囊宽度算面板触摸区 */
  private static applyFixedRegion(panel: inputMethodEngine.Panel): void {
    try {
      const dis = display.getDefaultDisplaySync();
      const short = Math.min(dis.width, dis.height);
      const long = Math.max(dis.width, dis.height);
      const turned = dis.width > dis.height;
      const width = turned ? long : short;
      const height = turned ? PanelController.panelHeightFor(short)
        : PanelController.panelHeightFor(long);
      const band = PanelController.vp2px(PREEDIT_BAND_VP);
      const body: window.Rect = {
        left: 0,
        top: band,
        width,
        height: Math.max(0, height - band)
      };
      const rects: window.Rect[] = [body];
      if (PanelController.preeditTouchPx > 0) {
        rects.push({
          left: 0,
          top: 0,
          width: Math.min(width, PanelController.preeditTouchPx),
          height: band
        });
      }
      panel.updateRegion(rects);
    } catch (error) {
      // 老版本不接受 updateRegion：输入热区保持 adjustPanelRect 给的键盘本体
    }
  }

  /** UI 回报悬浮拼音胶囊实际宽度（vp）：只把这截算进面板触摸区；0 表示没有拼音、整条透明带放行 */
  public static setPreeditTouchWidth(widthVp: number): void {
    const density = PanelController.densityDPI > 0 ? PanelController.densityDPI / 160 : 3;
    const widthPx = widthVp > 0 ? Math.ceil(widthVp * density) : 0;
    if (widthPx === PanelController.preeditTouchPx) {
      return;
    }
    PanelController.preeditTouchPx = widthPx;
    if (PanelController.panel === undefined || PanelController.floating
      || PanelController.desktopMode || deviceInfo.sdkApiVersion < 15) {
      return;
    }
    PanelController.applyFixedRegion(PanelController.panel);
  }

  public static clearPreeditTouch(): void {
    PanelController.setPreeditTouchWidth(0);
  }

  /** 按当前形态设置面板尺寸：固定键盘走 adjustPanelRect（贴屏幕底、含系统保留区），其余走 resize */
  private static fitPanel(panel: inputMethodEngine.Panel): Promise<void> {
    if (!PanelController.floating && !PanelController.desktopMode) {
      if (PanelController.adjustFixedPanel(panel)) {
        return Promise.resolve();
      }
    }
    return panel.resize(PanelController.panelWidthPx(), PanelController.panelHeightPx());
  }

  public static onCreate(context: InputMethodExtensionContext): void {
    PanelController.mContext = context;
    try {
      const dis = display.getDefaultDisplaySync();
      PanelController.dWidthPx = dis.width;
      PanelController.dHeightPx = dis.height;
      PanelController.densityDPI = dis.densityDPI;
      PanelController.defaultDisplayId = dis.id;
    } catch (error) {
      // 取不到屏幕信息时沿用默认值，窗口尺寸在 initWindow 里再试
    }
    // 屏幕尺寸变化（横竖屏切换 / 折叠屏展开）：重读宽高并重排面板。
    // 软键盘面板里 onAreaChange 不回调，尺寸/方向只能靠 display 的 change 事件感知。
    PanelController.displayChangeCallback = (displayId: number): void => {
      // 不按 displayId 过滤：横竖屏切换时个别机型回调的 id 与缓存的默认屏 id 不一致，
      // 严过滤会把这次变化整个丢掉（表现就是「监听不到宽高变化」）。
      // 外接屏插拔也会进这里，但 onDisplayChange 读的是默认屏、内部有尺寸去重，误触发无副作用。
      PanelController.onDisplayChange();
    };
    try {
      display.on('change', PanelController.displayChangeCallback);
    } catch (error) {
      // 监听挂不上就只靠 inputStart 时重读（输入框切换时也会读一次）
    }
    // 键盘配色按系统深浅色从内核推一遍（候选条与键面同一份规则）
    try {
      Palette.bind(PanelController.mContext.resourceManager);
    } catch (error) {
      // 读不到配置就用浅色兜底
    }
    PanelController.fullMode = PanelController.queryFullAccess();
    // 实体键盘检测（M7.1）：插拔与开机已连接都在这感知，接上了就不弹软键盘
    PhysicalDevice.changeHook = (connected: boolean): void => {
      PanelController.onPhysicalKeyboardChanged(connected);
    };
    PhysicalDevice.init();
    PanelController.registerListeners();
    PanelController.seedPanelSize();
    PanelController.initWindow();
    PanelController.initStatusBar();
  }

  public static onDestroy(): void {
    PhysicalDevice.onDestroy();
    if (PanelController.displayChangeCallback) {
      try {
        display.off('change', PanelController.displayChangeCallback);
      } catch (error) {
      }
      PanelController.displayChangeCallback = undefined;
    }
    PanelController.unregisterListeners();
    if (PanelController.statusPanel) {
      inputMethodEngine.getInputMethodAbility().destroyPanel(PanelController.statusPanel);
      PanelController.statusPanel = undefined;
    }
    PanelController.statusPanelShow = false;
    if (PanelController.panelSizeCallback && PanelController.panel) {
      try {
        PanelController.panel.off('sizeChange', PanelController.panelSizeCallback);
      } catch (error) {
      }
      PanelController.panelSizeCallback = undefined;
    }
    if (PanelController.panel) {
      inputMethodEngine.getInputMethodAbility().destroyPanel(PanelController.panel);
      PanelController.panel = undefined;
    }
    PanelController.textInputClient = undefined;
    PanelController.kbController = undefined;
    if (PanelController.mContext) {
      PanelController.mContext.destroy();
      PanelController.mContext = undefined;
    }
    PanelController.panelShow = false;
  }

  /** 初始化软键盘窗口并挂上本输入法的页面 */
  private static initWindow(): void {
    if (PanelController.mContext === undefined) {
      return;
    }
    // 悬浮键盘是存盘的形态：建窗时直接按悬浮态立起来，位置在贴内容前落好。
    // 建窗一律用固定态，悬浮靠 changeFlag 切——flag 不被设备接受时还能退回固定键盘，不至于建不出面板。
    PanelController.floating = ImePrefs.keyboardFloat();
    AppStorage.setOrCreate(ImeState.KB_FLOAT, PanelController.floating);
    // 建窗时就按形态定 flag（参考工程 inputMethod-ohos 同款）：2in1 / 已接实体键盘直接建成候选窗，
    // 系统就不会在 inputStart 时把它按软键盘弹出来（那一下热切 flag 改不动窗口几何，
    // 会留下「底边一块键盘大小的窗画着候选浮层」）。没实体键盘的 2in1 在会话到来后转回软键盘。
    // 设置页关掉「监听物理键盘」时按没接键盘处理：建成软键盘，物理按键全部交给应用。
    const desktopPC = ImePrefs.physKeys() && (deviceInfo.deviceType === '2in1' || PhysicalDevice.isConnected());
    const panelInfo: inputMethodEngine.PanelInfo = {
      type: inputMethodEngine.PanelType.SOFT_KEYBOARD,
      flag: desktopPC ? PanelController.FLAG_CANDIDATE : PanelController.FLAG_FIXED
    };
    if (desktopPC) {
      PanelController.desktopMode = true;
    }
    inputMethodEngine.getInputMethodAbility()
      .createPanel(PanelController.mContext, panelInfo)
      .then(async (inputPanel: inputMethodEngine.Panel): Promise<void> => {
        PanelController.panel = inputPanel;
        // 先问清系统保留区高度再定面板尺寸：底部用键盘背景色铺满，系统手势条不割出一条别的颜色
        await PanelController.refreshSystemBottom(false);
        // 面板真实尺寸（系统可能压缩请求值）：横竖屏切换后也靠它兜住 PANEL_W/PANEL_H。
        // 只软键盘面板有这个事件；桌面候选窗由位图尺寸驱动，不走这里。
        PanelController.panelSizeCallback = (size: window.Size): void => {
          PanelController.onPanelSizeChange(size);
        };
        try {
          inputPanel.on('sizeChange', PanelController.panelSizeCallback);
        } catch (error) {
          // 老版本 SDK 没有 sizeChange：继续用请求值 + display 事件
        }
        if (!desktopPC && PanelController.floating) {
          try {
            inputPanel.changeFlag(PanelController.FLAG_FLOATING);
          } catch (error) {
            // 这台设备不接受悬浮 flag：退回固定键盘（存盘也清掉，别让下次仍旧试）
            PanelController.dropFloating();
          }
        }
        try {
          if (desktopPC) {
            // 候选窗先按缺省尺寸立起来（位图出来后再按位图尺寸贴）
            await inputPanel.resize(PanelController.vp2px(DESKTOP_DEFAULT_W_VP),
              PanelController.vp2px(DESKTOP_DEFAULT_H_VP));
          } else {
            await PanelController.fitPanel(inputPanel);
          }
        } catch (error) {
          // 悬浮尺寸没被接受：退回固定键盘尺寸，别让建窗失败导致面板空白
          if (!desktopPC && PanelController.floating) {
            PanelController.dropFloating();
            await PanelController.fitPanel(inputPanel).catch((): void => {
            });
          }
        }
        if (!desktopPC && PanelController.floating) {
          const pos = PanelController.floatDefaultPos();
          PanelController.floatX = pos[0];
          PanelController.floatY = pos[1];
          PanelController.floatPlaced = true;
          // 落点失败不影响建窗（面板仍可显示，只是回到系统给的默认位置）
          await inputPanel.moveTo(pos[0], pos[1]).catch((): void => {
          });
        }
        // 先落尺寸再挂页面，首帧键盘就按真实面板宽度算键宽（否则会用兜底值，右侧留白）
        PanelController.seedPanelSize();
        await inputPanel.setUiContent('inputmethod/pages/Index');
        inputPanel.on('show', (): void => {
          // 面板每次弹出都按当前系统外观重刷配色（深色模式切换后第一帧就是对的）
          Palette.refresh();
          PanelController.panelShow = true;
          // show 回调到了才算切换落定：之后的 hide 才算用户真的收键盘
          PanelController.softShowInFlight = false;
          // 系统在 inputStart / 切换输入法时总会先把 SOFT_KEYBOARD 面板按软键盘几何弹出来
          // （[0 1439 3120 641] 那种）。桌面形态下要立刻改回候选窗，否则会看到「常驻状态栏 +
          // 一块键盘大小的窗里画着候选浮层」：没内容就收起，有内容就重贴尺寸与光标位置。
          if (PanelController.desktopMode) {
            const wanted = PanelController.desktopHasContent();
            PanelController.desktopWanted = wanted;
            if (!wanted) {
              PanelController.desktopHideGuard = true;
              inputPanel.hide().catch((): void => {
              });
              return;
            }
            PanelController.fitDesktopWindow(inputPanel);
          }
          // 悬浮窗口显示时按记住的落点再放一次（系统可能把窗口挪回默认位置）
          if (!PanelController.desktopMode && PanelController.floating && PanelController.floatPlaced) {
            inputPanel.moveTo(PanelController.floatX, PanelController.floatY).catch((): void => {
            });
          }
        });
        inputPanel.on('hide', (): void => {
          PanelController.panelShow = false;
          // 桌面 ↔ 软键盘切换的过渡中，changeFlag / resize 会捎带一条过期的收起：
          // 它不是用户收键盘，既不作废组句，也不改临时软键盘态
          if (PanelController.softShowInFlight) {
            return;
          }
          // 桌面候选窗自己收起（组字与候选清空）不当作键盘收起：组句上文不断
          if (PanelController.desktopHideGuard) {
            PanelController.desktopHideGuard = false;
            return;
          }
          // 软键盘真收起：临时软键盘态到此结束，状态栏按钮回到「进键盘」。
          // 不清的话状态栏停在「关闭」图标，用户点它只是退回桌面，要再点一次才进键盘
          const wasForced = AppStorage.get<boolean>(ImeState.SOFT_KB_FORCED) ?? false;
          // 键盘收起即作废本轮组字（引擎丢组句、学习数据落盘）
          if (PanelController.resetHook) {
            PanelController.resetHook();
          } else {
            ImeState.setCode('');
          }
          if (wasForced) {
            AppStorage.setOrCreate(ImeState.SOFT_KB_FORCED, false);
            PanelController.softKeyboardPinned = false;
            // 物理键盘还连着：回桌面形态（没内容时 enterDesktop 自己保持隐藏）
            if (PanelController.hasClient() && PhysicalDevice.isConnected()
              && !PanelController.desktopMode) {
              PanelController.enterDesktop();
            }
          }
          PanelController.syncStatusBar();
        });
        // 面板可能晚于 inputStart 建好：那时 enterDesktop 因为 panel 还没建被丢掉，
        // 面板会一直停在键盘大小的窗口里画桌面分支（系统还给一块键盘背板）。
        // 建好这里补一次形态：有实体键盘就进候选窗（没内容自己隐藏），否则转回软键盘并弹出来。
        if (PanelController.hasClient()) {
          if (PhysicalDevice.isConnected() && !PanelController.softKeyboardPinned) {
            PanelController.enterDesktop();
          } else {
            // 2in1 但没接实体键盘：面板是按候选窗建的，退回软键盘（尺寸落定后再弹）
            PanelController.exitDesktop();
            PanelController.softShowInFlight = true;
            PanelController.revealSoftPanel();
          }
        }
      })
      .catch((err: BusinessError): void => {
        console.error('createPanel failed: ' + JSON.stringify(err));
      });
  }

  /** 实体键盘插拔（M7.1/M7.2）：接上且输入会话活着 → 面板切桌面候选窗浮层；没有会话只收软键盘。
   *  拔掉 → 回软键盘形态（有会话就弹回来，没有等下次 inputStart） */
  private static onPhysicalKeyboardChanged(connected: boolean): void {
    if (connected) {
      // 用户主动 pin 了软键盘：插着键盘也保持软键盘形态，不重入桌面
      if (PanelController.softKeyboardPinned) {
        return;
      }
      if (PanelController.hasClient()) {
        PanelController.enterDesktop();
      } else {
        PanelController.panel?.hide();
      }
    } else {
      // 键盘拔掉：清除 pin 与临时软键盘态，回软键盘形态
      PanelController.softKeyboardPinned = false;
      AppStorage.setOrCreate(ImeState.SOFT_KB_FORCED, false);
      PanelController.exitDesktop();
      if (PanelController.hasClient() && PanelController.panel) {
        // 刚切完 flag / 尺寸：和状态栏进键盘同一条路，等尺寸落定再 show
        PanelController.softShowInFlight = true;
        PanelController.revealSoftPanel();
      }
      // exitDesktop 在「本来就不在桌面形态」时会提前返回，这里必须再对一次状态栏：
      // 没有物理键盘了，常驻状态栏该收起来
      PanelController.syncStatusBar();
    }
  }

  private static registerListeners(): void {
    const ability = inputMethodEngine.getInputMethodAbility();
    ability.on('inputStart', (kbController: inputMethodEngine.KeyboardController,
      textInputClient: inputMethodEngine.InputClient): void => {
      PanelController.textInputClient = textInputClient;
      PanelController.kbController = kbController;
      // 剪贴板记录：拿到输入框全文与选区，剪贴板一变就能反推出复制 / 剪切了什么
      ClipboardWatcher.onInputStart(textInputClient);
      void PanelController.refreshSystemBottom(true);
      // 兜底：display 的 change 事件若错过这次旋转，进新输入框时按当前屏幕尺寸重排一遍
      PanelController.onDisplayChange();
      PanelController.fullMode = PanelController.queryFullAccess();
      // 扩展的 onConfigurationUpdate 常收不到系统深浅色切换，弹键盘时按当前配置重刷一遍配色
      Palette.refresh();
      ImeState.init();
      // 软键盘临时态是一次性的：新会话（下次唤起输入法）回到桌面形态 + 常驻状态栏
      AppStorage.setOrCreate(ImeState.SOFT_KB_FORCED, false);
      PanelController.softKeyboardPinned = false;
      // 换输入框先回普通文本缺省（清掉上一个输入框的私密 / 直通 / 纯标点状态），
      // 等 getEditorAttribute 回来再按实际类型交一次
      if (PanelController.editorHook) {
        PanelController.editorHook(-1);
      }
      if (PanelController.startHook) {
        PanelController.startHook();
      }
      const token = ++PanelController.inputToken;
      textInputClient.getEditorAttribute().then((attr: inputMethodEngine.EditorAttribute): void => {
        if (token !== PanelController.inputToken) {
          return;
        }
        AppStorage.setOrCreate(ImeState.ENTER_TYPE, attr.enterKeyType);
        if (PanelController.editorHook) {
          PanelController.editorHook(attr.inputPattern);
        }
      }).catch((): void => {
        if (token !== PanelController.inputToken) {
          return;
        }
        AppStorage.setOrCreate(ImeState.ENTER_TYPE, 0);
        if (PanelController.editorHook) {
          PanelController.editorHook(0);
        }
      });
      // 实体键盘已连接（M7.2）：会话一开始就把面板立成桌面候选窗浮层，位置等
      // cursorContextChange 报上来光标坐标后再贴。用户主动 pin 了软键盘时不重入桌面
      if (PhysicalDevice.isConnected() && !PanelController.softKeyboardPinned) {
        PanelController.enterDesktop();
      } else if (PanelController.desktopMode) {
        // 2in1 但没接实体键盘（面板建窗时按候选窗立的）：会话开始就退回软键盘
        PanelController.exitDesktop();
        if (!PanelController.panelShow) {
          PanelController.panel?.show();
        }
      }
    });
    // SDK 要求 off 时传同一个回调，保存引用
    const inputStopCallback = (): void => {
      // 只复位会话状态；窗口与监听属于 Ability 生命周期，不能在这里销毁
      PanelController.inputToken++;
      ClipboardWatcher.onInputStop();
      PanelController.textInputClient = undefined;
      PanelController.kbController = undefined;
      // 软键盘临时态随会话一起结束
      AppStorage.setOrCreate(ImeState.SOFT_KB_FORCED, false);
      PanelController.softKeyboardPinned = false;
      // 桌面候选窗（M7.2）：会话结束连浮层一起收（这次是真收起，组字作废落盘）
      if (PanelController.desktopMode && PanelController.panelShow) {
        // 真收起：不走「浮层自收」的 guard，让 hide 回调照常作废组句
        PanelController.desktopHideGuard = false;
        PanelController.desktopWanted = false;
        PanelController.panel?.hide();
      }
      // 状态栏只在输入法激活时有：会话结束无条件收起（对齐参考工程 onInputStop → HidePage，
      // 不能只靠 syncStatusBar 的条件判断，否则会话状态稍有偏差它就留在屏幕上）
      PanelController.hideStatusBar();
      if (PanelController.resetHook) {
        PanelController.resetHook();
      }
    };
    PanelController.inputStopCallback = inputStopCallback;
    ability.on('inputStop', inputStopCallback);
    ability.on('keyboardShow', (): void => {
      Palette.refresh();
      // 用户 pin 了软键盘：直接显示软键盘，不进桌面
      if (PanelController.softKeyboardPinned) {
        if (!PanelController.panelShow && PanelController.panel) {
          PanelController.panel.show();
        }
        return;
      }
      // 桌面形态（M7.2）：实体键盘打字，面板立成桌面候选窗浮层而不是软键盘
      if (PhysicalDevice.isConnected()) {
        PanelController.enterDesktop();
        return;
      }
      // 没有实体键盘：候选窗建的窗先退回软键盘，再弹出来
      if (PanelController.desktopMode) {
        PanelController.exitDesktop();
      }
      if (!PanelController.panelShow && PanelController.panel) {
        PanelController.panel.show();
      }
    });
    ability.on('keyboardHide', (): void => {
      // 从状态栏切虚拟键盘时 changeFlag / resize 也会捎带一条 keyboardHide：
      // 过渡中不响应，否则刚显示出来的键盘会被它收掉
      if (PanelController.softShowInFlight) {
        return;
      }
      PanelController.panel?.hide();
      // 键盘收起 = 输入法不再激活：状态栏无条件一起收（参考工程 keyboardHide → HidePage）
      PanelController.hideStatusBar();
    });
    ability.on('setSubtype', (subtype: InputMethodSubtype): void => {
      // 系统侧换了输入方式（设置里的输入方式列表 / 语言键 / 本应用回报后的回声）：
      // 交给 ImeSubtype 落成方案，回声在那里吃掉，不在这里重放；带上 name 过滤他家输入法的回调
      ImeSubtype.onSystemSubtype(subtype.id, subtype.name);
    });
    // 物理键盘（M7.1）：keyEvent 返回 true 消费 / false 冒泡给应用；
    // 没有输入会话时全放行。设置页关掉「监听物理键盘」时一律放行（按键归应用 / 系统）；
    // 全键盘面板（MODE_FULLKB）例外：它的字母 / 空格 / 退格全靠注入按键事件回输入法，
    // 必须在这里消费进组句 / 候选（不受「监听物理键盘」开关影响，手机 / 平板没开也能用）。
    // SDK 要求 off 时传同一个回调，保存引用
    const keyEventCallback = (event: KeyEvent): boolean => {
      if (!ImePrefs.physKeys() && ImeState.mode() !== ImeState.MODE_FULLKB) {
        return false;
      }
      return PhysicalKeys.handle(event, PanelController.hasClient());
    };
    PanelController.keyEventCallback = keyEventCallback;
    PanelController.delegate.on('keyEvent', keyEventCallback);
    // 光标位置（M7.2）：桌面候选窗跟着光标走。x = 光标顶部 x，y = 光标底部 y（px）。
    // SDK 要求 off 时传同一个回调，保存引用
    const cursorCallback = (x: number, y: number, height: number): void => {
      PanelController.cursorX = x;
      PanelController.cursorY = y;
      PanelController.cursorHeight = height;
      // 桌面形态一律跟着光标重贴：不再看 panelShow（show/hide 回调异步，连续上屏再输入时
      // panelShow 可能滞后为 false，候选窗就不跟着光标走；面板没显示时 moveTo 也无害）
      if (PanelController.desktopMode) {
        PanelController.moveDesktop();
      }
    };
    PanelController.cursorCallback = cursorCallback;
    PanelController.delegate.on('cursorContextChange', cursorCallback);
    // 输入框内容 / 选区变化：供剪贴板记录反推复制与剪切（见 ClipboardWatcher）
    const textChangeCallback = (text: string): void => {
      ClipboardWatcher.onTextChange(text);
    };
    PanelController.textChangeCallback = textChangeCallback;
    PanelController.delegate.on('textChange', textChangeCallback);
    const selectionCallback = (oldBegin: number, oldEnd: number, newBegin: number, newEnd: number): void => {
      ClipboardWatcher.onSelectionChange(oldBegin, oldEnd, newBegin, newEnd);
    };
    PanelController.selectionCallback = selectionCallback;
    PanelController.delegate.on('selectionChange', selectionCallback);
  }

  private static inputStopCallback: (() => void) | undefined = undefined;

  private static keyEventCallback: ((event: KeyEvent) => boolean) | undefined = undefined;

  private static cursorCallback: ((x: number, y: number, height: number) => void) | undefined = undefined;

  private static textChangeCallback: ((text: string) => void) | undefined = undefined;

  private static selectionCallback: ((oldBegin: number, oldEnd: number, newBegin: number, newEnd: number) => void) | undefined = undefined;

  private static unregisterListeners(): void {
    const ability = inputMethodEngine.getInputMethodAbility();
    ability.off('inputStart');
    if (PanelController.inputStopCallback) {
      ability.off('inputStop', PanelController.inputStopCallback);
    }
    ability.off('keyboardShow');
    ability.off('keyboardHide');
    ability.off('setSubtype');
    if (PanelController.keyEventCallback) {
      PanelController.delegate.off('keyEvent', PanelController.keyEventCallback);
      PanelController.keyEventCallback = undefined;
    }
    if (PanelController.cursorCallback) {
      PanelController.delegate.off('cursorContextChange', PanelController.cursorCallback);
      PanelController.cursorCallback = undefined;
    }
    if (PanelController.textChangeCallback) {
      PanelController.delegate.off('textChange', PanelController.textChangeCallback);
      PanelController.textChangeCallback = undefined;
    }
    if (PanelController.selectionCallback) {
      PanelController.delegate.off('selectionChange', PanelController.selectionCallback);
      PanelController.selectionCallback = undefined;
    }
  }

  /** 完整体验模式的缓存：getSecurityMode 是跨进程调用，按键反馈每键都查（KeyFeedback.tap），
   *  原样每次问一遍会拖慢打字。onCreate 与 inputStart 时刷新，运行中极少变。 */
  private static fullMode: boolean = true;

  public static hasClient(): boolean {
    return PanelController.textInputClient !== undefined;
  }

  /** 完整体验模式才允许声音 / 振动 / 读剪贴板；读不到按可用处理，真调用处再兜底 */
  public static fullAccess(): boolean {
    return PanelController.fullMode;
  }

  private static queryFullAccess(): boolean {
    try {
      return inputMethodEngine.getInputMethodAbility().getSecurityMode()
        === inputMethodEngine.SecurityMode.FULL;
    } catch (error) {
      return true;
    }
  }

  /** 上屏文本（对应 Frame 的 commit 操作） */
  public static insertText(text: string): void {
    PanelController.textInputClient?.insertText(text).catch((): void => {
    });
  }

  /** 上屏并在写入完成后回调（补全要等输入框文本落定后再读光标前文） */
  public static insertTextThen(text: string, then: () => void): void {
    const client = PanelController.textInputClient;
    if (client === undefined) {
      then();
      return;
    }
    client.insertText(text).then((): void => {
      then();
    }).catch((): void => {
      then();
    });
  }

  /** 退格删字：删光标前 length 个字符（OpenHarmony 的 Forward 指光标前，见 deleteForwardSync 说明） */
  public static deleteForward(length: number): void {
    PanelController.textInputClient?.deleteForward(length).catch((): void => {
    });
  }

  /** 删字完成后回调（补全要按删除后的光标前文重算） */
  public static deleteForwardThen(length: number, then: () => void): void {
    const client = PanelController.textInputClient;
    if (client === undefined) {
      then();
      return;
    }
    client.deleteForward(length).then((): void => {
      then();
    }).catch((): void => {
      then();
    });
  }

  /** 读光标前最多 length 个字符（OpenHarmony 的 Forward 指光标前）；读不到返回空串 */
  public static getTextBeforeCursor(length: number): Promise<string> {
    const client = PanelController.textInputClient;
    if (client === undefined) {
      return Promise.resolve('');
    }
    return client.getForward(length).catch((): string => '');
  }

  /** 删除光标后 length 个字符（Backward 指光标后） */
  public static deleteBackward(length: number): void {
    PanelController.textInputClient?.deleteBackward(length).catch((): void => {
    });
  }

  /** 光标四向移动：direction 1 上 / 2 下 / 3 左 / 4 右（同 InputClient.moveCursor） */
  public static moveCursor(direction: number): void {
    PanelController.textInputClient?.moveCursor(direction).catch((): void => {
    });
  }

  /** 光标左移一格（成对符号上屏后光标退回中间） */
  public static moveCursorLeft(): void {
    PanelController.moveCursor(3);
  }

  /** 光标按方向选中文本（编辑面板；direction 同 moveCursor：1 上 / 2 下 / 3 左 / 4 右） */
  public static selectByMovement(direction: number): void {
    PanelController.textInputClient?.selectByMovement({ direction: direction }).catch((): void => {
    });
  }

  /** 按下标区间选中文本（编辑面板的「定位选段」） */
  public static selectByRange(start: number, end: number): void {
    PanelController.textInputClient?.selectByRange({ start: start, end: end }).catch((): void => {
    });
  }

  /** 发送扩展操作（编辑面板：全选 / 剪切 / 复制 / 粘贴） */
  public static sendExtendAction(action: inputMethodEngine.ExtendAction): void {
    PanelController.textInputClient?.sendExtendAction(action).catch((): void => {
    });
  }

  /** 读当前光标下标；读不到返回 -1 */
  public static getTextIndexAtCursor(): Promise<number> {
    const client = PanelController.textInputClient;
    if (client === undefined) {
      return Promise.resolve(-1);
    }
    return client.getTextIndexAtCursor().catch((): number => -1);
  }

  /**
   * 成对符号的右半边：光标后正好是它就删掉重新上屏同一个字（光标落到它后面，
   * 等于跳过补过的右半边）；不是（挪过光标）就照常上屏。对标安卓 Composer 的 skip。
   * 读「光标后的文本」用 getBackward（OpenHarmony 的 Backward 指光标后，与 Forward 相对）。
   */
  public static skipCloser(closer: string): void {
    const client = PanelController.textInputClient;
    if (client === undefined) {
      PanelController.insertText(closer);
      return;
    }
    client.getBackward(closer.length).then((after: string): void => {
      if (after === closer) {
        client.deleteBackward(closer.length).then((): boolean => {
          PanelController.insertText(closer);
          return true;
        }).catch((): void => {
          PanelController.insertText(closer);
        });
      } else {
        PanelController.insertText(closer);
      }
    }).catch((): void => {
      PanelController.insertText(closer);
    });
  }

  /** 光标前后正好是这一对就一起删（成对符号补对后的退格），否则只删光标前一个。
   *  getForward 是光标前（开半边）、getBackward 是光标后（闭半边）；
   *  先 deleteForward 删光标前的开半边，再 deleteBackward 删光标后的闭半边。 */
  public static deletePairIfMatching(pair: string): void {
    const client = PanelController.textInputClient;
    if (client === undefined || pair.length !== 2) {
      PanelController.deleteForward(1);
      return;
    }
    const open = pair.substring(0, 1);
    const close = pair.substring(1, 2);
    Promise.all([client.getForward(1), client.getBackward(1)])
      .then((texts: string[]): void => {
        if (texts.length === 2 && texts[0] === open && texts[1] === close) {
          client.deleteForward(1).then((): boolean => {
            PanelController.deleteBackward(1);
            return true;
          }).catch((): void => {
          });
        } else {
          PanelController.deleteForward(1);
        }
      }).catch((): void => {
        PanelController.deleteForward(1);
      });
  }

  /** 发送回车（按输入框声明的 enterKeyType） */
  public static sendEnter(): void {
    const enterType = AppStorage.get<number>(ImeState.ENTER_TYPE) ?? 0;
    PanelController.textInputClient?.sendKeyFunction(enterType).catch((): void => {
    });
  }

  /** 发送换行（编辑面板「换行」：固定 EnterKeyType.NEWLINE，不随输入框的发送 / 搜索变） */
  public static sendNewline(): void {
    PanelController.textInputClient?.sendKeyFunction(8).catch((): void => {
    });
  }

  /** 工具栏 ⌄ 收起键盘 */
  public static hidePanel(): void {
    PanelController.panel?.hide();
  }

  // ---------- 桌面常驻状态栏（独立 STATUS_BAR 面板） ----------

  /** 创建状态栏面板：与软键盘面板并存（系统允许一个 SOFT_KEYBOARD + 一个 STATUS_BAR）。
   *  初始不显示——桌面形态且有输入会话时才显。位置读存盘值，没有就落右下角。 */
  private static initStatusBar(): void {
    if (PanelController.mContext === undefined) {
      return;
    }
    const info: inputMethodEngine.PanelInfo = {
      type: inputMethodEngine.PanelType.STATUS_BAR,
      // FLAG_CANDIDATE：显隐完全由输入法自己控制，不随系统键盘显隐
      flag: inputMethodEngine.PanelFlag.FLAG_CANDIDATE
    };
    inputMethodEngine.getInputMethodAbility()
      .createPanel(PanelController.mContext, info)
      .then(async (panel: inputMethodEngine.Panel): Promise<void> => {
        PanelController.statusPanel = panel;
        await panel.resize(PanelController.vp2px(STATUS_W_VP), PanelController.vp2px(STATUS_H_VP));
        const pos = PanelController.statusDefaultPos();
        await panel.moveTo(pos[0], pos[1]);
        PanelController.statusX = pos[0];
        PanelController.statusY = pos[1];
        await panel.setUiContent('inputmethod/pages/StatusBar');
        panel.on('show', (): void => {
          PanelController.statusPanelShow = true;
          PanelController.statusShowing = false;
          // show 回调晚于收起请求（会话已经解绑）：补一次收起，
          // 不然 statusPanelShow 被翻回 true，下次 sync 会以为已经收起而跳过
          if (!PanelController.statusWanted) {
            PanelController.statusPanelShow = false;
            panel.hide().catch((): void => {
            });
          }
        });
        panel.on('hide', (): void => {
          PanelController.statusPanelShow = false;
          PanelController.statusShowing = false;
        });
        // 面板晚于会话建立时，这里补一次对齐（桌面形态有会话就显示）
        PanelController.syncStatusBar();
      })
      .catch((): void => {
        // 创建失败不致命：状态栏只是桌面辅助，打字不受影响
      });
  }

  /** 状态栏的存盘位置（像素），没存过按右下角默认；拖动越界在 statusClamp 里夹 */
  private static statusDefaultPos(): [number, number] {
    const saved = ImePrefs.statusBarPos();
    if (saved !== null) {
      return PanelController.statusClamp(saved[0], saved[1]);
    }
    // 存盘值读不到（prefs 重读丢了）但本进程拖过：用内存落点，别每次唤起都弹回初始位置
    if (PanelController.statusPosDragged) {
      return PanelController.statusClamp(PanelController.statusX, PanelController.statusY);
    }
    const margin = PanelController.vp2px(STATUS_MARGIN_VP);
    const w = PanelController.vp2px(STATUS_W_VP);
    const h = PanelController.vp2px(STATUS_H_VP);
    // 初始落点再往上抬一个自身高度：贴右下角会被 2in1 底部系统任务栏挡住
    return [Math.max(0, PanelController.dWidthPx - w - margin),
      Math.max(0, display.getDefaultDisplaySync().height - h - margin - h)];
  }

  /** 把落点夹在屏幕内（左上留出一点、右下留状态栏自身尺寸），拖动与恢复都走这里 */
  private static statusClamp(x: number, y: number): [number, number] {
    const w = PanelController.vp2px(STATUS_W_VP);
    const h = PanelController.vp2px(STATUS_H_VP);
    let dispH = 0;
    try {
      dispH = display.getDefaultDisplaySync().height;
    } catch (error) {
    }
    const maxX = Math.max(0, PanelController.dWidthPx - w);
    const maxY = dispH > 0 ? Math.max(0, dispH - h) : Math.max(0, y);
    // 夹紧到屏幕内，不强制留白（用户可拖到贴边）
    return [Math.round(Math.min(maxX, Math.max(0, x))),
      Math.round(Math.min(maxY, Math.max(0, y)))];
  }

  /** 状态栏显示与否：物理键盘连接 + 有输入会话 + 设置开关，且**不在**临时软键盘态。
   *  它只是桌面形态的常驻辅助：进虚拟键盘就收起来，退出虚拟键盘（面板真收起）再重新显示，
   *  会话解绑（输入框失焦）就随会话一起消失。 */
  public static syncStatusBar(): void {
    const panel = PanelController.statusPanel;
    if (panel === undefined) {
      return;
    }
    const enabled = AppStorage.get<boolean>(ImeState.STATUS_BAR) ?? true;
    const forced = AppStorage.get<boolean>(ImeState.SOFT_KB_FORCED) ?? false;
    const desired = PhysicalDevice.isConnected() && PanelController.hasClient() && enabled && !forced;
    if (!desired) {
      PanelController.hideStatusBar();
      return;
    }
    PanelController.statusWanted = true;
    if (PanelController.statusPanelShow || PanelController.statusShowing) {
      return;
    }
    PanelController.statusShowing = true;
    const pos = PanelController.statusDefaultPos();
    PanelController.statusX = pos[0];
    PanelController.statusY = pos[1];
    panel.moveTo(pos[0], pos[1]).catch((): void => {
    });
    panel.show().then((): void => {
      PanelController.statusShowing = false;
      PanelController.statusPanelShow = true;
      // show 期间又来了收起请求（会话解绑 / 进虚拟键盘 / 拔键盘）：补一次收起，
      // 别停在「显示着但本意是收」
      if (!PanelController.statusWanted) {
        PanelController.statusPanelShow = false;
        panel.hide().catch((): void => {
        });
      }
    }).catch((): void => {
      PanelController.statusShowing = false;
      PanelController.statusPanelShow = false;
    });
  }

  /**
   * 无条件收起状态栏（键盘收起 / 会话结束 / 进虚拟键盘都走这里，对齐参考工程 HidePage 的做法）。
   * 不能拿 statusPanelShow 去重：它只有 show/hide 回调才翻，show 回调晚于收起时那次收起会被跳过、
   * 随后状态翻回 true，状态栏就挂在没有会话的屏幕上。hide 本身幂等，这里直接发，
   * 并在 300 ms 后再确认一次（解绑那一刻的 hide 偶尔会被系统吞掉，迟到的显示回调也可能把它翻回来）。
   */
  public static hideStatusBar(): void {
    PanelController.statusWanted = false;
    PanelController.statusShowing = false;
    PanelController.statusPanelShow = false;
    const panel = PanelController.statusPanel;
    if (panel === undefined) {
      return;
    }
    panel.hide().catch((): void => {
    });
    if (PanelController.statusHideTimer !== -1) {
      clearTimeout(PanelController.statusHideTimer);
    }
    PanelController.statusHideTimer = setTimeout((): void => {
      PanelController.statusHideTimer = -1;
      if (!PanelController.statusWanted) {
        PanelController.statusPanelShow = false;
        panel.hide().catch((): void => {
        });
      }
    }, 300);
  }

  /** 状态栏拖动中：只移动窗口，不写盘。写盘会 flush + 广播设置变更，
   *  每帧一次会让拖动严重卡顿、不跟手；落盘留到抬手 commitStatusBarPos */
  public static dragStatusBar(x: number, y: number): void {
    const panel = PanelController.statusPanel;
    if (panel === undefined) {
      return;
    }
    const pos = PanelController.statusClamp(x, y);
    PanelController.statusX = pos[0];
    PanelController.statusY = pos[1];
    panel.moveTo(pos[0], pos[1]).catch((): void => {
    });
  }

  /** 拖动抬手：把当前落点写盘一次（重启后恢复） */
  public static commitStatusBarPos(): void {
    PanelController.statusPosDragged = true;
    ImePrefs.setStatusBarPos(PanelController.statusX, PanelController.statusY);
  }

  /** 状态栏当前落点（px），供拖动页取基准 */
  public static statusPos(): [number, number] {
    return [PanelController.statusX, PanelController.statusY];
  }

  /** 状态栏「键盘」按钮：从桌面形态临时切到虚拟（软）键盘。
   *  物理键盘仍连着，靠 SOFT_KB_FORCED 让 Index 画软键盘、softKeyboardPinned 屏蔽桌面重入。
   *  状态栏保持常驻——用户再点它（此时是「xmark」图标）就能回到桌面状态栏。
   *  这是一次性的：下次 inputStart 会把 forced / pin 复位回桌面形态。 */
  public static showSoftKeyboard(): void {
    if (!PanelController.hasClient() || !PhysicalDevice.isConnected()) {
      return;
    }
    AppStorage.setOrCreate(ImeState.SOFT_KB_FORCED, true);
    PanelController.softKeyboardPinned = true;
    // 过渡期间忽略捎回来的 hide / keyboardHide，直到这次 show 落定
    PanelController.softShowInFlight = true;
    PanelController.exitDesktop();
    PanelController.revealSoftPanel();
    // 状态栏保留：键盘按钮变成「关闭」，点它回桌面
    PanelController.syncStatusBar();
  }

  /**
   * 显示软键盘面板。changeFlag 与 resize 都要先落定再 show：紧接着 show 会被框架当成
   * 「面板还在候选窗态」丢掉——表现就是第一次点键盘按钮没反应，再点一次才出来。
   * 显示失败时回退临时软键盘态与 pin，别让状态栏停在点不动的「关闭」。
   */
  private static revealSoftPanel(): void {
    const panel = PanelController.panel;
    if (panel === undefined) {
      PanelController.softShowInFlight = false;
      return;
    }
    const reveal = (): void => {
      panel.show().then((): void => {
        PanelController.softShowInFlight = false;
      }).catch((): void => {
        PanelController.softShowInFlight = false;
        PanelController.revertSoftKeyboard();
      });
    };
    PanelController.fitPanel(panel)
      .then(reveal)
      .catch(reveal);
    // show 回调万一不来，兜底清掉过渡标记：不然之后真正收键盘的事件全被吞掉
    setTimeout((): void => {
      PanelController.softShowInFlight = false;
    }, 600);
  }

  /** 临时软键盘态回退（面板没显示出来）：清 forced / pin 并回桌面形态，
   *  状态栏随之重新出现，用户再点一次就能进 */
  private static revertSoftKeyboard(): void {
    if (!(AppStorage.get<boolean>(ImeState.SOFT_KB_FORCED) ?? false)) {
      return;
    }
    AppStorage.setOrCreate(ImeState.SOFT_KB_FORCED, false);
    PanelController.softKeyboardPinned = false;
    if (PanelController.hasClient() && PhysicalDevice.isConnected()) {
      PanelController.enterDesktop();
    }
    PanelController.syncStatusBar();
  }

  // ---------- 悬浮键盘（可拖动的小窗） ----------

  /** 悬浮键盘开关：切面板 flag、改窗口尺寸并按存盘位置落点；再点一次回固定键盘 */
  public static setFloating(on: boolean): void {
    if (PanelController.floating === on) {
      return;
    }
    const panel = PanelController.panel;
    if (panel === undefined) {
      // 面板还没建（预览页 / 尚未初始化）：不动状态，免得页面按窄宽排版却没有窗口
      return;
    }
    PanelController.floating = on;
    PanelController.setFloatDock(false);
    AppStorage.setOrCreate(ImeState.KB_FLOAT, on);
    ImePrefs.setKeyboardFloat(on);
    // 先把宽度/高度写回状态，页面按新尺寸排版；窗口尺寸随后跟上
    PanelController.seedPanelSize();
    try {
      panel.changeFlag(on ? PanelController.FLAG_FLOATING : PanelController.FLAG_FIXED);
    } catch (error) {
      // 切不动就退回固定键盘：页面不能按窄宽排版而窗口还是全宽
      if (on) {
        PanelController.dropFloating();
      }
    }
    const fitting = on
      ? panel.resize(PanelController.panelWidthPx(), PanelController.panelHeightPx())
      : PanelController.fitPanel(panel);
    fitting.then((): void => {
      PanelController.seedPanelSize();
      if (on && PanelController.floating) {
        const pos = PanelController.floatDefaultPos();
        PanelController.moveFloatTo(pos[0], pos[1]);
      } else if (!on && !PanelController.floating) {
        // 停靠 / 关悬浮：明确把固定键盘贴回屏幕底部
        const y = Math.max(0, PanelController.dHeightPx - PanelController.panelHeightPx());
        panel.moveTo(0, y).catch((): void => {
        });
      }
    }).catch((): void => {
      if (on) {
        // 窗口尺寸没被接受：回固定键盘，别停在「窄排版 + 全宽窗」的中间态
        PanelController.setFloating(false);
      }
    });
  }

  /** 退回固定键盘（不改窗口，调用方自己 resize）：设备不接受悬浮时用 */
  private static dropFloating(): void {
    PanelController.floating = false;
    PanelController.setFloatDock(false);
    AppStorage.setOrCreate(ImeState.KB_FLOAT, false);
    ImePrefs.setKeyboardFloat(false);
  }

  /** 悬浮窗口的默认落点（px）：存过就回上次位置，没存过水平居中、离屏幕底部一段 */
  private static floatDefaultPos(): [number, number] {
    const saved = ImePrefs.floatPos();
    if (saved !== null) {
      return PanelController.floatClamp(saved[0], saved[1]);
    }
    let dispH = 0;
    try {
      dispH = display.getDefaultDisplaySync().height;
    } catch (error) {
      // 取不到屏幕高度就落到屏幕上方
    }
    const x = Math.max(0, (PanelController.dWidthPx - PanelController.panelWidthPx()) / 2);
    const y = dispH > 0
      ? Math.max(0, dispH - PanelController.panelHeightPx() - PanelController.vp2px(FLOAT_BOTTOM_VP))
      : 0;
    return [Math.round(x), Math.round(y)];
  }

  /** 把悬浮窗口落点夹在屏幕内（拖动与恢复都走这里） */
  private static floatClamp(x: number, y: number): [number, number] {
    const w = PanelController.panelWidthPx();
    const h = PanelController.panelHeightPx();
    let dispH = 0;
    try {
      dispH = display.getDefaultDisplaySync().height;
    } catch (error) {
      // 取不到屏幕高度就只夹横向
    }
    const maxX = Math.max(0, PanelController.dWidthPx - w);
    const maxY = dispH > 0 ? Math.max(0, dispH - h) : Math.max(0, y);
    return [Math.round(Math.min(maxX, Math.max(0, x))),
      Math.round(Math.min(maxY, Math.max(0, y)))];
  }

  /** 拖动：移动悬浮窗口并记住落点（拖动中不写盘，松手 commitFloatPos） */
  public static moveFloatTo(x: number, y: number): void {
    const pos = PanelController.floatClamp(x, y);
    PanelController.floatX = pos[0];
    PanelController.floatY = pos[1];
    PanelController.floatPlaced = true;
    PanelController.panel?.moveTo(pos[0], pos[1]).catch((): void => {
    });
    PanelController.refreshFloatDock();
  }

  /** 松手：在停靠区就吸附回固定键盘，否则把当前落点落盘（下次进悬浮键盘回到这里） */
  public static commitFloatPos(): void {
    if (!PanelController.floating) {
      return;
    }
    if (PanelController.floatDock) {
      PanelController.setFloatDock(false);
      PanelController.setFloating(false);
      return;
    }
    ImePrefs.setFloatPos(PanelController.floatX, PanelController.floatY);
  }

  private static setFloatDock(inZone: boolean): void {
    if (PanelController.floatDock === inZone) {
      return;
    }
    PanelController.floatDock = inZone;
    AppStorage.setOrCreate(ImeState.FLOAT_DOCK, inZone);
  }

  /** 悬浮窗此刻是否落在底部停靠区（窗口下沿离屏幕底边不超过 FLOAT_DOCK_ZONE_VP） */
  private static refreshFloatDock(): void {
    if (!PanelController.floating) {
      PanelController.setFloatDock(false);
      return;
    }
    let dispH = 0;
    try {
      dispH = display.getDefaultDisplaySync().height;
    } catch (error) {
      // 取不到屏幕高度就不显示停靠提示
    }
    if (dispH <= 0) {
      PanelController.setFloatDock(false);
      return;
    }
    const bottom = PanelController.floatY + PanelController.panelHeightPx();
    PanelController.setFloatDock(dispH - bottom <= PanelController.vp2px(FLOAT_DOCK_ZONE_VP));
  }

  /** 查询键盘下方系统保留区域高度并写入状态；resize 为真时高度变了立即重设面板 */
  public static async refreshSystemBottom(resize: boolean): Promise<void> {
    const fit = AppStorage.get<boolean>(ImeState.FULL_FIT) ?? false;
    let bottomVp = 0;
    if (!fit) {
      if (deviceInfo.sdkApiVersion < 21) {
        // 老 API 取不到 insets：按系统底栏约 45vp 估算
        bottomVp = 45;
      } else {
        const panel = PanelController.panel;
        if (panel === undefined) {
          bottomVp = 45;
        } else {
          try {
            const displayId = PanelController.defaultDisplayId >= 0
              ? PanelController.defaultDisplayId : display.getDefaultDisplaySync().id;
            const insets = await panel.getSystemPanelCurrentInsets(displayId);
            const density = PanelController.densityDPI > 0 ? PanelController.densityDPI / 160 : 3;
            bottomVp = insets.bottom / density;
          } catch (error) {
            bottomVp = 45;
          }
        }
      }
    }
    const value = Math.max(0, Math.round(bottomVp * 100) / 100);
    const changed = Math.abs(value - PanelController.systemBottomVp) >= 0.5;
    PanelController.systemBottomVp = value;
    AppStorage.setOrCreate(ImeState.SYS_BOTTOM_VP, value);
    if (changed && resize && !PanelController.desktopMode && !PanelController.floating) {
      PanelController.applyKeyboardScale();
    }
  }

  /** 悬浮窗口当前落点（px），拖动基准从这里读 */
  public static floatPos(): [number, number] {
    return [PanelController.floatX, PanelController.floatY];
  }

  // ---------- 桌面候选窗浮层（M7.2） ----------

  /** 进桌面候选窗形态：面板切成候选窗浮层（FLAG_CANDIDATE），尺寸按最近一次位图
   *  （没有就先立起缺省尺寸），位置贴到光标处，然后按内容自己显出来（FLAG_CANDIDATE 不随系统显隐）。
   *
   *  切换输入法（键盘扩展刚起来）时，系统会先把这块 SOFT_KEYBOARD 面板按软键盘几何弹出来；
   *  那时热切 flag / resize 都不生效，窗口会一直停在底边键盘大小，候选位图被 ImageFill 拉满整条
   *  （看着就是「虚拟键盘里显示 PC 候选词列表」）。所以只要面板还显示着，先收起来再切 flag、resize，
   *  尺寸落定后按内容决定显不显示。 */
  public static enterDesktop(): void {
    const panel = PanelController.panel;
    PanelController.desktopMode = true;
    if (panel === undefined) {
      // 面板还没建好（inputStart 常常早于 createPanel）：形态先记下，initWindow 建完会补一次
      PanelController.syncStatusBar();
      return;
    }
    const w = AppStorage.get<number>(ImeState.DESKTOP_W) ?? 0;
    const h = AppStorage.get<number>(ImeState.DESKTOP_H) ?? 0;
    const targetW = w > 0 ? w : PanelController.vp2px(DESKTOP_DEFAULT_W_VP);
    const targetH = h > 0 ? h : PanelController.vp2px(DESKTOP_DEFAULT_H_VP);
    const apply = (): void => {
      try {
        panel.changeFlag(PanelController.FLAG_CANDIDATE);
      } catch (error) {
        // 切不动时窗口仍可用，只是不浮（真机验）
      }
      PanelController.desktopW = targetW;
      PanelController.desktopH = targetH;
      const done = (): void => {
        PanelController.moveDesktop();
        PanelController.applyDesktopVisibility(PanelController.desktopHasContent());
      };
      panel.resize(targetW, targetH).then(done).catch(done);
    };
    if (PanelController.panelShow) {
      // 切 flag / 改尺寸前先收：这次 hide 是形态切换，不算用户收键盘（guard 让回调跳过一次 reset）
      PanelController.desktopHideGuard = true;
      panel.hide().then(apply).catch(apply);
    } else {
      apply();
    }
    // 状态栏随桌面形态常驻显示（受开关与会话状态约束）
    PanelController.syncStatusBar();
  }

  /** 桌面形态下当前有没有可显示的内容（组字或候选） */
  private static desktopHasContent(): boolean {
    const composing = AppStorage.get<boolean>(ImeState.HAS_COMPOSITION) ?? false;
    const candidates = AppStorage.get<boolean>(ImeState.HAS_CANDIDATES) ?? false;
    return composing || candidates;
  }

  /**
   * 每帧调用的去重入口：显隐状态没变就不动窗口（show/hide 异步、回调才翻 panelShow，
   * 每帧都发会把异步回调打乱）。真正显隐在 applyDesktopVisibility。
   */
  public static ensureDesktopVisible(desired: boolean): void {
    if (!PanelController.desktopMode || desired === PanelController.desktopWanted) {
      return;
    }
    PanelController.applyDesktopVisibility(desired);
  }

  /**
   * 桌面候选窗显隐的底层：无条件把窗口显/隐到 desired，并同步 desktopWanted。
   * 有内容 show、无内容 hide；浮层自己收起时置 desktopHideGuard，hide 回调跳过一次
   * resetHook，组句上下文不断。inputStop 的真收起不走这里（那里显式清 guard）。
   */
  private static applyDesktopVisibility(desired: boolean): void {
    if (!PanelController.desktopMode) {
      return;
    }
    PanelController.desktopWanted = desired;
    const panel = PanelController.panel;
    if (panel === undefined) {
      return;
    }
    if (desired) {
      // 要显示：之前为切 flag 立起来的 guard 不再等那条回调，先清掉
      PanelController.desktopHideGuard = false;
      panel.show().catch((): void => {
      });
    } else {
      // 只有确实显示着才会等来这条 hide 回调；本来就没显示时别立 guard，
      // 否则这条 guard 会留到下一次真正的键盘收起把它吞掉
      if (PanelController.panelShow) {
        PanelController.desktopHideGuard = true;
      }
      panel.hide().catch((): void => {
      });
    }
  }

  /** 回软键盘形态：面板切回固定态，尺寸回键盘高度（applyKeyboardScale 负责 resize，
   *  回传的真实尺寸由 onAreaChange / sizeChange 写回 UI） */
  public static exitDesktop(): void {
    if (!PanelController.desktopMode) {
      return;
    }
    PanelController.desktopMode = false;
    PanelController.desktopHideGuard = false;
    PanelController.desktopWanted = false;
    PanelController.desktopW = 0;
    PanelController.desktopH = 0;
    const panel = PanelController.panel;
    if (panel === undefined) {
      return;
    }
    try {
      panel.changeFlag(PanelController.floating ? PanelController.FLAG_FLOATING : PanelController.FLAG_FIXED);
    } catch (error) {
    }
    PanelController.applyKeyboardScale();
    // 回软键盘时若开着悬浮键盘，落点也要恢复（桌面形态动过窗口尺寸与 flag）
    if (PanelController.floating) {
      const pos = PanelController.floatPlaced
        ? PanelController.floatPos() : PanelController.floatDefaultPos();
      PanelController.moveFloatTo(pos[0], pos[1]);
    }
    // 离开桌面形态：状态栏跟着收起
    PanelController.syncStatusBar();
  }

  /** 桌面形态下把窗口重贴成候选窗尺寸与光标位置。系统 show 时会先按软键盘几何摆一遍
   *  （整条底边），所以这里无条件 resize + move，不看 desktopW/H 的缓存。 */
  private static fitDesktopWindow(panel: inputMethodEngine.Panel): void {
    const w = AppStorage.get<number>(ImeState.DESKTOP_W) ?? 0;
    const h = AppStorage.get<number>(ImeState.DESKTOP_H) ?? 0;
    const targetW = w > 0 ? w : PanelController.vp2px(DESKTOP_DEFAULT_W_VP);
    const targetH = h > 0 ? h : PanelController.vp2px(DESKTOP_DEFAULT_H_VP);
    PanelController.desktopW = targetW;
    PanelController.desktopH = targetH;
    panel.resize(targetW, targetH).catch((): void => {
    });
    PanelController.moveDesktop();
  }

  /** 桌面候选窗尺寸跟位图走（DesktopRenderer 写 DESKTOP_W/H）；位图尺寸没变就不 resize */
  public static syncDesktopSize(): void {
    const panel = PanelController.panel;
    if (panel === undefined || !PanelController.desktopMode) {
      return;
    }
    const w = AppStorage.get<number>(ImeState.DESKTOP_W) ?? 0;
    const h = AppStorage.get<number>(ImeState.DESKTOP_H) ?? 0;
    if (w <= 0 || h <= 0
      || (w === PanelController.desktopW && h === PanelController.desktopH)) {
      return;
    }
    PanelController.desktopW = w;
    PanelController.desktopH = h;
    panel.resize(w, h).then((): void => {
      // 尺寸变了（候选行数 / 拼音行出现消失）重新贴回光标，别停在旧落点
      if (PanelController.desktopMode) {
        PanelController.moveDesktop();
      }
    }).catch((): void => {
    });
  }

  /** 浮层贴到光标处：按光标上下剩余空间选边（下方多就贴光标下方，否则贴光标上方），
   *  窗口高度变化（拼音行出现 / 消失、候选行数变化）时锚定边不动、不会上下来回跳；
   *  只负责夹在屏幕内。光标 y 是底部 y（px），光标高 cursorHeight。 */
  public static moveDesktop(): void {
    const panel = PanelController.panel;
    if (panel === undefined || !PanelController.desktopMode) {
      return;
    }
    let dispH = 0;
    try {
      dispH = display.getDefaultDisplaySync().height;
    } catch (error) {
    }
    const margin = PanelController.vp2px(DESKTOP_MARGIN_VP);
    const w = AppStorage.get<number>(ImeState.DESKTOP_W) ?? PanelController.desktopW;
    const h = AppStorage.get<number>(ImeState.DESKTOP_H) ?? PanelController.desktopH;
    const cursorTop = PanelController.cursorY - PanelController.cursorHeight;
    // 选边只看光标上下剩余空间，不看当前窗口高：原来「下方放不下就翻到上方」在临界位置
    // 会因打拼音多出拼音行（窗口变高）而翻边、上屏后窗口变矮又翻回下方，候选窗每打一个字
    // 就来回避让（看着像飘走）；锚定在光标顶 / 底后，高度变化只朝远离光标的一侧长
    const spaceAbove = Math.max(0, cursorTop);
    const spaceBelow = dispH > 0 ? Math.max(0, dispH - PanelController.cursorY) : 0;
    const preferAbove = dispH > 0 && spaceAbove > spaceBelow;
    let y = preferAbove ? cursorTop - margin - h : PanelController.cursorY + margin;
    if (dispH > 0 && h > 0) {
      const maxY = Math.max(0, dispH - h);
      if (y > maxY) {
        y = maxY;
      }
    }
    if (y < 0) {
      y = 0;
    }
    let x = PanelController.cursorX;
    if (PanelController.dWidthPx > 0 && w > 0) {
      const maxX = Math.max(0, PanelController.dWidthPx - w - margin);
      if (x > maxX) {
        x = maxX;
      }
    }
    if (x < 0) {
      x = 0;
    }
    panel.moveTo(Math.round(x), Math.round(y)).catch((): void => {
    });
  }

  /** 收起桌面候选窗（组字与候选都空了）：浮层自己的收起，组句上文不断。
   *  与 ensureDesktopVisible(false) 等价，保留这个语义化入口给后续调用方 */
  public static hideDesktop(): void {
    PanelController.ensureDesktopVisible(false);
  }
}
