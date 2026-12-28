/**
 * 输入法设置的落盘（preferences，同步读写，KeyboardController 非 UI、启动早期就要用，见参考工程 ImePrefs）。
 * 键盘面板与设置应用共用同一批 AppStorage 键（ImeState），这里负责三层搬运：
 * preferences ↔ AppStorage ↔ 引擎（InputOptions / 方案）。改动即写盘，重启保留。
 *
 * 主应用与输入法扩展是两个沙箱：配置了 dataGroupIds（AGC 申请下来）时经共享沙箱互见，
 * 没配置时各自一份（键盘内设置仍完整可用，主应用改动只在本应用生效），不报错。
 */
import { preferences } from '@kit.ArkData';
import { Context } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { ALL_TOOLS, ImeState, ToolDef } from './ImeState';
import { DeviceKind } from './DeviceKind';
import { InputOptionsJson, TransferSettingsJson } from './SettingsJson';

/** 与 module.json5 的 dataGroupIds 一致；AGC 签名用申请到的值，开源鸿蒙自定义签名用 qingjian。
 *  运行时按顺序探测，谁被当前签名 profile 授权就用谁；都不可用时才退回本地沙箱。 */
const DATA_GROUP_IDS: string[] = ['group.1516753898738609178', 'qingjian'];

const STORE_NAME = 'qj_prefs';

/** Core 双拼方案的 key（与 `ShuangpinScheme::ALL` 同序）；非 Core 的 key 会让引擎退回全拼，兜底回小鹤 */
export const SHUANGPIN_KEYS: string[] = ['xiaohe', 'ziranma', 'microsoft', 'sogou',
  'abc', 'xiaolang', 'shoudao', 'jiajia', 'ziguang'];

export class ImePrefs {
  private static store: preferences.Preferences | undefined = undefined;
  /** init 传进来的上下文（reload 重新取盘用） */
  private static context: Context | undefined = undefined;
  /** 当前 store 是否走共享沙箱（reload 按同样方式删缓存重开） */
  private static useGroup: boolean = false;
  /** 共享沙箱是否可用（决定设置页要不要提示「另一端不同步」） */
  public static shared: boolean = false;
  /** 当前实际打开的 dataGroupId（重开缓存时要用同一个） */
  private static groupId: string = '';
  /** 内存里有还没刷盘的改动：reload 丢缓存前要先同步刷盘，否则刚写的值会丢 */
  private static dirty: boolean = false;
  /** 设置写盘后的通知钩子：主应用与输入法扩展是两个进程，另一端要靠它知道设置变了
   *  （ImeSession.init 里挂上广播，避免 ImePrefs ↔ ImeSession 循环 import） */
  public static onSettingsPersisted: (() => void) | undefined = undefined;
  /** 主应用写盘后把设置快照写进共享目录中转（EntryAbility 挂上；扩展不挂） */
  public static onPersist: (() => void) | undefined = undefined;
  /** 正在应用共享目录转来的设置：只落盘，不再广播/回写，避免两端来回写 */
  public static applyingRemote: boolean = false;

  /** 进程内一次：InputMethodService.onCreate 与 EntryAbility.onCreate 各调一次 */
  public static init(context: Context): void {
    if (ImePrefs.store !== undefined) {
      return;
    }
    ImePrefs.context = context;
    if (!ImePrefs.open()) {
      return;
    }
    ImePrefs.loadIntoStorage();
  }

  /** 按共享沙箱优先、本沙箱兜底打开 prefs；拿不到返回 false */
  private static open(): boolean {
    const ctx = ImePrefs.context;
    if (ctx === undefined) {
      return false;
    }
    for (const groupId of DATA_GROUP_IDS) {
      try {
        ImePrefs.store = preferences.getPreferencesSync(ctx, {
          name: STORE_NAME,
          dataGroupId: groupId
        });
        ImePrefs.useGroup = true;
        ImePrefs.shared = true;
        ImePrefs.groupId = groupId;
        return true;
      } catch (err) {
        // 当前签名 profile 没授权这个 data-group-id，继续试下一个
      }
    }
    // 共享沙箱都不可用：退回本沙箱
    try {
      ImePrefs.store = preferences.getPreferencesSync(ctx, { name: STORE_NAME });
      ImePrefs.useGroup = false;
      ImePrefs.shared = false;
      ImePrefs.groupId = '';
      return true;
    } catch (inner) {
      return false;
    }
  }

  /**
   * 丢掉进程内缓存的 prefs 重新读盘：主应用与输入法扩展各持一份缓存，另一端写盘后
   * 本端必须重新打开才能读到新值（否则设置页改了语音识别，键盘端还拿着旧配置）。
   */
  public static reload(): void {
    const ctx = ImePrefs.context;
    if (ctx === undefined || ImePrefs.store === undefined) {
      return;
    }
    // putSync 只写内存，原来异步 flush 还没落盘就被清缓存重开，会读回旧盘值把刚写的改动丢掉
    // （状态栏 / 悬浮键盘位置表现为每次重新唤起都弹回初始位置）：丢缓存前先同步刷盘
    if (ImePrefs.dirty) {
      ImePrefs.flushStore();
    }
    try {
      if (ImePrefs.useGroup) {
        preferences.removePreferencesFromCacheSync(ctx, { name: STORE_NAME, dataGroupId: ImePrefs.groupId });
      } else {
        preferences.removePreferencesFromCacheSync(ctx, { name: STORE_NAME });
      }
    } catch (err) {
      // 删缓存失败也照常重开一次
    }
    ImePrefs.store = undefined;
    ImePrefs.open();
  }

  /** 读出的值写进 AppStorage（UI 与引擎从那里取；缺省值与 ImeState.init 一致）。
   *  主应用重读共享 prefs 后也调它，快捷开关等 @StorageLink 订阅的值才会跟着更新。 */
  public static loadIntoStorage(): void {
    AppStorage.setOrCreate(ImeState.SCHEME, ImePrefs.getString('scheme', 'pinyin26'));
    AppStorage.setOrCreate(ImeState.TRAD, ImePrefs.getBool('trad', false));
    AppStorage.setOrCreate(ImeState.KEY_SOUND, ImePrefs.getBool('keyVibrate', true));
    AppStorage.setOrCreate(ImeState.KEY_CLICK_SOUND, ImePrefs.getBool('keySound', true));
    AppStorage.setOrCreate(ImeState.KEY_POPUP, ImePrefs.getBool('keyPopup', true));
    // 缺省按设备厂商：华为设备关（商业版鸿蒙有系统底栏），其它设备开（开源鸿蒙缺系统底栏）；存过值的老用户不变
    AppStorage.setOrCreate(ImeState.FULL_FIT, ImePrefs.getBool('fullFit', !DeviceKind.isHuawei()));
    // 标点键的键面与转换跟着这个开关走（KeyLayout 读 AppStorage 这一个键）
    AppStorage.setOrCreate(ImeState.FULL_WIDTH, ImePrefs.fullWidthPunctuation());
    AppStorage.setOrCreate(ImeState.KEEP_CHINESE, ImePrefs.getBool('keepChinese', true));
    AppStorage.setOrCreate(ImeState.LEFT_HAND, ImePrefs.getBool('leftHand', false));
    // 桌面常驻状态栏开关（缺省开）
    AppStorage.setOrCreate(ImeState.STATUS_BAR, ImePrefs.getBool('statusBar', true));
    // 手写面板的田字参考格（A12，缺省开）
    AppStorage.setOrCreate(ImeState.HW_GRID, ImePrefs.getBool('hwGrid', true));
    // 键盘布局（中文基准形态）也持久化：九宫格收起 / 重启后还是九宫格（ImeState.init 在
    // 本函数之前跑过，这里的覆盖就是恢复存盘值）。悬浮编辑框开着时不抢 MODE，
    // 重读设置（inputStart 同步）不能把编辑页打回键盘形态
    const zhMode = ImePrefs.zhMode();
    AppStorage.setOrCreate(ImeState.ZH_MODE, zhMode);
    if (!(AppStorage.get<boolean>(ImeState.EDIT_OPEN) ?? false)) {
      AppStorage.setOrCreate(ImeState.MODE, zhMode);
      AppStorage.setOrCreate(ImeState.PREV_MODE, zhMode);
    }
    AppStorage.setOrCreate(ImeState.KB_SCALE, ImePrefs.getNumber('kbScale', 1));
    AppStorage.setOrCreate(ImeState.KB_FLOAT, ImePrefs.getBool('kbFloat', false));
    // 九宫格靠左 / 靠右（宽屏留白的一侧双击切换；默认靠左）
    AppStorage.setOrCreate(ImeState.NINE_SIDE, ImePrefs.nineSide());
    AppStorage.setOrCreate(ImeState.CANDIDATE_SCALE, ImePrefs.candidateScale());
    AppStorage.setOrCreate(ImeState.KEYCAP_SCALE, ImePrefs.keycapScale());
    // 老版本保存的工具栏没有安全粘贴：升级后补到最前面，其余顺序不动；
    // 同时滤掉已删除的工具（如旧版的「翻译」），避免工具栏留下点不动的空格
    const savedTools = ImePrefs.filterTools(ImePrefs.getStringArray('tools', ImeState.DEFAULT_TOOLS));
    if (savedTools.indexOf('safepaste') < 0) {
      savedTools.unshift('safepaste');
    }
    // 悬浮键盘也是后加的工具：补到末尾，老用户的工具栏也能直接点到
    if (savedTools.indexOf('float') < 0) {
      savedTools.push('float');
    }
    AppStorage.setOrCreate<string[]>(ImeState.TOOLS, savedTools);
  }

  // ---------- 基础读写（写完即落盘） ----------

  private static getBool(key: string, fallback: boolean): boolean {
    return ImePrefs.store !== undefined ? (ImePrefs.store.getSync(key, fallback) as boolean) : fallback;
  }

  private static getNumber(key: string, fallback: number): number {
    return ImePrefs.store !== undefined
      ? (ImePrefs.store.getSync(key, fallback) as number) : fallback;
  }

  private static getString(key: string, fallback: string): string {
    return ImePrefs.store !== undefined
      ? (ImePrefs.store.getSync(key, fallback) as string) : fallback;
  }

  private static getStringArray(key: string, fallback: string[]): string[] {
    const json = ImePrefs.getString(key, '');
    if (json.length === 0) {
      return fallback;
    }
    try {
      return JSON.parse(json) as string[];
    } catch (err) {
      return fallback;
    }
  }

  public static setBool(key: string, value: boolean): void {
    ImePrefs.store?.putSync(key, value);
    ImePrefs.dirty = true;
    ImePrefs.flush();
  }

  public static setNumber(key: string, value: number): void {
    ImePrefs.store?.putSync(key, value);
    ImePrefs.dirty = true;
    ImePrefs.flush();
  }

  public static setString(key: string, value: string): void {
    ImePrefs.store?.putSync(key, value);
    ImePrefs.dirty = true;
    ImePrefs.flush();
  }

  public static setStringArray(key: string, value: string[]): void {
    ImePrefs.setString(key, JSON.stringify(value));
  }

  /** 同步落盘：putSync 只改内存，写完必须马上刷到文件——本端广播回声 / 下次 inputStart 的
   *  reload 会清掉 prefs 缓存重读文件，异步 flush 没赶上的话新值就丢了 */
  private static flushStore(): void {
    const store = ImePrefs.store;
    if (store === undefined) {
      return;
    }
    try {
      store.flushSync();
      ImePrefs.dirty = false;
    } catch (err) {
      // 同步刷盘失败退回异步 flush，至少还有机会落盘
      try {
        store.flush().catch((): void => {
        });
      } catch (inner) {
      }
    }
  }

  private static flush(): void {
    ImePrefs.flushStore();
    if (ImePrefs.applyingRemote) {
      return;
    }
    // 先把本端设置写成共享目录请求 / 排好广播，再通知界面：界面收到 REVISION 后重读或
    // hydrate 时，能看到这份新请求（pending.seq 更大），不会被扩展写来的旧快照覆盖回去
    if (ImePrefs.onSettingsPersisted !== undefined) {
      ImePrefs.onSettingsPersisted();
    }
    if (ImePrefs.onPersist !== undefined) {
      ImePrefs.onPersist();
    }
    ImeState.bumpRevision();
  }

  // ---------- 类型化读写：AppStorage 与 preferences 同步走 ----------

  /** 键盘开关（ImeState 的布尔键）改了：写盘 + 写 AppStorage，返回新值 */
  public static toggleFlag(key: string): boolean {
    const next = !(AppStorage.get<boolean>(key) ?? false);
    AppStorage.setOrCreate(key, next);
    const stored = ImePrefs.storedKey(key);
    if (stored !== '') {
      ImePrefs.setBool(stored, next);
    }
    return next;
  }

  /** ImeState 的键 → preferences 的键；空串是不落盘的临时状态 */
  private static storedKey(key: string): string {
    if (key === ImeState.TRAD) {
      return 'trad';
    }
    if (key === ImeState.KEY_SOUND) {
      return 'keyVibrate';
    }
    if (key === ImeState.KEY_CLICK_SOUND) {
      return 'keySound';
    }
    if (key === ImeState.KEY_POPUP) {
      return 'keyPopup';
    }
    if (key === ImeState.FULL_FIT) {
      return 'fullFit';
    }
    if (key === ImeState.KEEP_CHINESE) {
      return 'keepChinese';
    }
    if (key === ImeState.LEFT_HAND) {
      return 'leftHand';
    }
    if (key === ImeState.STATUS_BAR) {
      return 'statusBar';
    }
    return '';
  }

  /** 直接把某个 AppStorage 布尔键设成指定值（设置页的开关行用，不翻转） */
  public static toggleFlagTo(key: string, on: boolean): void {
    AppStorage.setOrCreate(key, on);
    const stored = ImePrefs.storedKey(key);
    if (stored !== '') {
      ImePrefs.setBool(stored, on);
    }
  }

  /** AppStorage 布尔键（设置页读当前值） */
  public static getBoolPub(key: string, fallback: boolean): boolean {
    return AppStorage.get<boolean>(key) ?? fallback;
  }

  /** preferences 数字键的公开读写（震动档位等） */
  public static getNumberPub(key: string, fallback: number): number {
    return ImePrefs.getNumber(key, fallback);
  }

  public static setNumberPub(key: string, value: number): void {
    ImePrefs.setNumber(key, value);
  }

  public static setBoolPub(key: string, value: boolean): void {
    ImePrefs.setBool(key, value);
  }

  public static scheme(): string {
    return ImePrefs.getString('scheme', 'pinyin26');
  }

  public static setScheme(id: string): void {
    ImePrefs.setString('scheme', id);
    AppStorage.setOrCreate(ImeState.SCHEME, id);
  }

  /** 繁体输出开关（功能面板「繁体」持久化，新会话建好后要重交引擎） */
  public static traditional(): boolean {
    return ImePrefs.getBool('trad', false);
  }

  public static shuangpinScheme(): string {
    const key = ImePrefs.getString('shuangpin', 'xiaohe');
    return SHUANGPIN_KEYS.includes(key) ? key : 'xiaohe';
  }

  public static setShuangpinScheme(scheme: string): void {
    if (!SHUANGPIN_KEYS.includes(scheme)) {
      return;
    }
    ImePrefs.setString('shuangpin', scheme);
  }

  public static shuangpinRaw(): boolean {
    return ImePrefs.getBool('shuangpinRaw', false);
  }

  public static setShuangpinRaw(raw: boolean): void {
    ImePrefs.setBool('shuangpinRaw', raw);
  }

  public static wubiMixed(): boolean {
    return ImePrefs.getBool('wubiMixed', true);
  }

  public static setWubiMixed(mixed: boolean): void {
    ImePrefs.setBool('wubiMixed', mixed);
  }

  /** 中文基准键盘形态（'qwerty' | 'nine'）：持久化的键盘布局，键盘切换 / 九键方案都写它 */
  public static zhMode(): string {
    return ImePrefs.getString('zhMode', ImeState.MODE_QWERTY) === ImeState.MODE_NINE
      ? ImeState.MODE_NINE : ImeState.MODE_QWERTY;
  }

  public static setZhMode(mode: string): void {
    const v = mode === ImeState.MODE_NINE ? ImeState.MODE_NINE : ImeState.MODE_QWERTY;
    ImePrefs.setString('zhMode', v);
    AppStorage.setOrCreate(ImeState.ZH_MODE, v);
  }

  /** 手写面板的田字参考格（A12 手写设置） */
  public static handwriteGrid(): boolean {
    return ImePrefs.getBool('hwGrid', true);
  }

  public static setHandwriteGrid(on: boolean): void {
    ImePrefs.setBool('hwGrid', on);
    AppStorage.setOrCreate(ImeState.HW_GRID, on);
  }

  public static keyboardScale(): number {
    return ImePrefs.getNumber('kbScale', 1);
  }

  public static setKeyboardScale(scale: number): void {
    ImePrefs.setNumber('kbScale', scale);
    AppStorage.setOrCreate(ImeState.KB_SCALE, scale);
  }

  /** 悬浮键盘开关：面板形态由 PanelController 按它恢复 */
  public static keyboardFloat(): boolean {
    return ImePrefs.getBool('kbFloat', false);
  }

  public static setKeyboardFloat(on: boolean): void {
    ImePrefs.setBool('kbFloat', on);
    AppStorage.setOrCreate(ImeState.KB_FLOAT, on);
  }

  /** 是不是 2in1（自带实体键盘的 PC 形态）；取不到设备信息按否 */
  public static is2in1(): boolean {
    try {
      return deviceInfo.deviceType === '2in1';
    } catch (err) {
      return false;
    }
  }

  /** 监听物理键盘：2in1 缺省开（自带键盘就是主输入方式），手机 / 平板缺省关，设置页可改 */
  public static physKeys(): boolean {
    return ImePrefs.getBool('physKeys', ImePrefs.is2in1());
  }

  public static setPhysKeys(on: boolean): void {
    ImePrefs.setBool('physKeys', on);
  }

  /** 九宫格靠左 / 靠右（'left' | 'right'）：宽屏留白的一侧双击切换，默认靠左 */
  public static nineSide(): string {
    return ImePrefs.getString('nineSide', 'left') === 'right' ? 'right' : 'left';
  }

  public static setNineSide(side: string): void {
    const value = side === 'right' ? 'right' : 'left';
    ImePrefs.setString('nineSide', value);
    AppStorage.setOrCreate(ImeState.NINE_SIDE, value);
  }

  /** 悬浮键盘窗口位置（px）；没拖过返回 null */
  public static floatPos(): [number, number] | null {
    const json = ImePrefs.getString('floatPos', '');
    if (json.length === 0) {
      return null;
    }
    try {
      const arr = JSON.parse(json) as number[];
      if (arr.length === 2 && Number.isFinite(arr[0]) && Number.isFinite(arr[1])) {
        return [arr[0], arr[1]];
      }
    } catch (err) {
      // 坏数据当没存过
    }
    return null;
  }

  public static setFloatPos(x: number, y: number): void {
    // 位置走内部状态：不触发设置广播 / 修订号（广播回声会重读 prefs 并整轮 syncEngine，拖完松手白做一遍）
    ImePrefs.setInternal('floatPos', JSON.stringify([Math.round(x), Math.round(y)]));
  }

  /** 过滤掉已删除的工具 id（如旧版的「翻译」），避免工具栏留下点不动的空位 */
  private static filterTools(list: string[]): string[] {
    const valid: string[] = ALL_TOOLS.map((t: ToolDef): string => t.id);
    return list.filter((id: string): boolean => valid.indexOf(id) >= 0);
  }

  public static tools(): string[] {
    return ImePrefs.filterTools(ImePrefs.getStringArray('tools', ImeState.DEFAULT_TOOLS));
  }

  public static setTools(tools: string[]): void {
    const valid = ImePrefs.filterTools(tools);
    ImePrefs.setStringArray('tools', valid);
    AppStorage.setOrCreate<string[]>(ImeState.TOOLS, valid);
  }

  /** 学习语言：鸿蒙版目前只有英语释义表，历史存下的其它语言一律按英语处理，避免出现没有资源的语言 */
  public static learningLanguage(): string {
    const value = ImePrefs.getString('learningLanguage', 'en');
    return value === 'off' ? 'off' : 'en';
  }

  public static setLearningLanguage(language: string): void {
    ImePrefs.setString('learningLanguage', language === 'off' ? 'off' : 'en');
  }

  public static theme(): string {
    return ImePrefs.getString('theme', 'qingjian');
  }

  public static setTheme(theme: string): void {
    ImePrefs.setString('theme', theme);
  }

  public static candidateScale(): number {
    return ImePrefs.getNumber('candidateScale', 1);
  }

  public static setCandidateScale(scale: number): void {
    ImePrefs.setNumber('candidateScale', scale);
    AppStorage.setOrCreate(ImeState.CANDIDATE_SCALE, scale);
  }

  public static keycapScale(): number {
    return ImePrefs.getNumber('keycapScale', 1);
  }

  public static setKeycapScale(scale: number): void {
    ImePrefs.setNumber('keycapScale', scale);
    AppStorage.setOrCreate(ImeState.KEYCAP_SCALE, scale);
  }

  // ---------- 物理键盘快捷键（对齐 PC「快捷键」页） ----------

  /** 主翻页键对：`[]` / `,.` / `-=`（缺省 `-=` 沿用鸿蒙版原行为；注音方案仍固定用 `[]`，减号留给 ㄦ） */
  public static pageKeys(): string {
    const v = ImePrefs.getString('pageKeys', '-=');
    return v === '[]' || v === ',.' || v === '-=' ? v : '-=';
  }

  public static setPageKeys(pair: string): void {
    const v = pair === '[]' || pair === ',.' || pair === '-=' ? pair : '-=';
    ImePrefs.setString('pageKeys', v);
  }

  /** 额外翻页键（多选，`[]` / `,.` / `-=`） */
  public static extraPageKeys(): string[] {
    const list = ImePrefs.getStringArray('extraPageKeys', []);
    return list.filter((p: string): boolean => p === '[]' || p === ',.' || p === '-=');
  }

  public static setExtraPageKeys(list: string[]): void {
    const valid: string[] = ['[]', ',.', '-='];
    ImePrefs.setStringArray('extraPageKeys', list.filter((p: string): boolean => valid.indexOf(p) >= 0));
  }

  /** 高亮移动键：updown（↑↓ 移高亮、←→ 挪拼音光标）/ leftright（←→ 移高亮） */
  public static highlightKeys(): string {
    return ImePrefs.getString('highlightKeys', 'updown') === 'leftright' ? 'leftright' : 'updown';
  }

  public static setHighlightKeys(mode: string): void {
    ImePrefs.setString('highlightKeys', mode === 'leftright' ? 'leftright' : 'updown');
  }

  public static expressionKey(): string {
    const v = ImePrefs.getString('expressionKey', 'v');
    return v === 'v' || v === 'u' || v === 'i' ? v : 'v';
  }

  public static setExpressionKey(key: string): void {
    ImePrefs.setString('expressionKey', key === 'v' || key === 'u' || key === 'i' ? key : 'v');
  }

  public static questionKey(): string {
    const v = ImePrefs.getString('questionKey', 'u');
    return v === 'v' || v === 'u' || v === 'i' ? v : 'u';
  }

  public static setQuestionKey(key: string): void {
    ImePrefs.setString('questionKey', key === 'v' || key === 'u' || key === 'i' ? key : 'u');
  }

  public static questionMark(): boolean {
    return ImePrefs.getBool('questionMark', false);
  }

  public static setQuestionMark(on: boolean): void {
    ImePrefs.setBool('questionMark', on);
  }

  private static modifierValue(v: string, fallback: string): string {
    const valid: string[] = ['ctrl', 'alt', 'shift', 'shift+ctrl', 'ctrl+alt', 'shift+alt'];
    return valid.indexOf(v) >= 0 ? v : fallback;
  }

  /** 译词上屏修饰键（+ 候选序号 1–9）：第一 / 第二个译词，两组相同时退回 PC 缺省 ctrl / shift+ctrl */
  public static translationModifier(): string {
    return ImePrefs.modifierValue(ImePrefs.getString('translationMod', 'ctrl'), 'ctrl');
  }

  public static translationSecondModifier(): string {
    return ImePrefs.modifierValue(ImePrefs.getString('translationSecondMod', 'shift+ctrl'), 'shift+ctrl');
  }

  /** 两组译词修饰键；相同则整个退回缺省（与 PC ShortcutConfig::translation_keys 一致） */
  public static translationModifiers(): string[] {
    const first = ImePrefs.translationModifier();
    const second = ImePrefs.translationSecondModifier();
    return first === second ? ['ctrl', 'shift+ctrl'] : [first, second];
  }

  public static setTranslationModifier(mod: string, second: boolean): void {
    const own = second ? 'translationSecondMod' : 'translationMod';
    const otherKey = second ? 'translationMod' : 'translationSecondMod';
    const value = ImePrefs.modifierValue(mod, second ? 'shift+ctrl' : 'ctrl');
    const oldOwn = second ? ImePrefs.translationSecondModifier() : ImePrefs.translationModifier();
    const other = second ? ImePrefs.translationModifier() : ImePrefs.translationSecondModifier();
    ImePrefs.setString(own, value);
    // 两组不能相同：撞上另一组就互换，保留用户刚选的那组
    if (value === other) {
      ImePrefs.setString(otherKey, oldOwn === value ? (second ? 'ctrl' : 'shift+ctrl') : oldOwn);
    }
  }

  /** 上屏键的合法取值：space / shift+space / enter / shift+enter，或一个可见 ASCII 符号（非字母数字、非引号） */
  private static commitKeyValue(v: string, fallback: string): string {
    if (v === 'space' || v === 'shift+space' || v === 'enter' || v === 'shift+enter') {
      return v;
    }
    if (v.length === 1 && v !== "'") {
      const c = v.charCodeAt(0);
      const alnum = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
      if (c > 32 && c < 127 && !alnum) {
        return v;
      }
    }
    return fallback;
  }

  /** 上屏高亮候选键（PC `commit_candidate`），缺省空格 */
  public static commitCandidate(): string {
    return ImePrefs.commitKeyValue(ImePrefs.getString('commitCandidate', 'space'), 'space');
  }

  /** 原样上屏敲的字母键（PC `commit_raw`），缺省回车 */
  public static commitRaw(): string {
    return ImePrefs.commitKeyValue(ImePrefs.getString('commitRaw', 'enter'), 'enter');
  }

  /** 两个上屏键；相同或为空时退回缺省（同 PC CommitKeys::default） */
  public static commitKeys(): string[] {
    const candidate = ImePrefs.commitCandidate();
    const raw = ImePrefs.commitRaw();
    return candidate === raw ? ['space', 'enter'] : [candidate, raw];
  }

  public static setCommitKey(key: string, raw: boolean): void {
    const own = raw ? 'commitRaw' : 'commitCandidate';
    const otherKey = raw ? 'commitCandidate' : 'commitRaw';
    const value = ImePrefs.commitKeyValue(key, raw ? 'enter' : 'space');
    const oldOwn = raw ? ImePrefs.commitRaw() : ImePrefs.commitCandidate();
    const other = raw ? ImePrefs.commitCandidate() : ImePrefs.commitRaw();
    ImePrefs.setString(own, value);
    // 两项不能相同：撞上另一项就互换，保留用户刚选的那个
    if (value === other) {
      ImePrefs.setString(otherKey, oldOwn === value ? (raw ? 'space' : 'enter') : oldOwn);
    }
  }

  /** Ctrl + . 切换中文标点全 / 半角 */
  public static togglePunctuationShortcut(): boolean {
    return ImePrefs.getBool('togglePunctShortcut', false);
  }

  public static setTogglePunctuationShortcut(on: boolean): void {
    ImePrefs.setBool('togglePunctShortcut', on);
  }

  /** 切换简繁输出：'' 关闭 / ctrl+shift+f / ctrl+alt+f / alt+shift+f */
  public static toggleTraditionalShortcut(): string {
    const v = ImePrefs.getString('toggleTradShortcut', '');
    return v === 'ctrl+shift+f' || v === 'ctrl+alt+f' || v === 'alt+shift+f' ? v : '';
  }

  public static setToggleTraditionalShortcut(combo: string): void {
    ImePrefs.setString('toggleTradShortcut',
      combo === 'ctrl+shift+f' || combo === 'ctrl+alt+f' || combo === 'alt+shift+f' ? combo : '');
  }

  public static clipboardLimit(): number {
    return ImePrefs.getNumber('clipboardLimit', 1000);
  }

  public static setClipboardLimit(limit: number): void {
    ImePrefs.setNumber('clipboardLimit', limit);
  }

  // ---------- 模糊音与 InputOptions ----------

  /** 通用字符串存取（设置页的小项，如繁体字形 tradVariant） */
  public static getStored(key: string, fallback: string): string {
    return ImePrefs.getString(key, fallback);
  }

  public static setStored(key: string, value: string): void {
    ImePrefs.setString(key, value);
  }

  /** 开着的模糊音规则名 */
  public static fuzzyRules(): string[] {
    return ImePrefs.getStringArray('fuzzy', []);
  }

  public static setFuzzyRules(rules: string[]): void {
    ImePrefs.setStringArray('fuzzy', rules);
  }

  /** 打开的随包领域词库（缺省成语） */
  public static domains(): string[] {
    return ImePrefs.getStringArray('domains', ['idioms']);
  }

  public static setDomains(domains: string[]): void {
    ImePrefs.setStringArray('domains', domains);
  }

  /** 关掉的附加词库（含缺省打开的通用扩展词库 general，同 PC 的 [dictionaries] disabled） */
  public static disabledDictionaries(): string[] {
    return ImePrefs.getStringArray('disabled_dictionaries', []);
  }

  public static setDisabledDictionaries(disabled: string[]): void {
    ImePrefs.setStringArray('disabled_dictionaries', disabled);
  }

  /** 全角标点（A3「中文标点」） */
  public static fullWidthPunctuation(): boolean {
    return ImePrefs.getBool('fullWidthPunct', true);
  }

  /** 全角标点（A3「中文标点」）：写盘的同时刷新 AppStorage，标点键键面即时换 */
  public static setFullWidthPunctuation(on: boolean): void {
    AppStorage.setOrCreate(ImeState.FULL_WIDTH, on);
    ImePrefs.setBool('fullWidthPunct', on);
  }

  /** 英文也接入输入内核（缺省开）：英文态字母进引擎组词、候选栏出英文词候选；
   *  关掉后英文态字母直接上屏（不给英文候选，等同安卓 english_candidates = false 的直通） */
  public static englishEngine(): boolean {
    return ImePrefs.getBool('englishEngine', true);
  }

  public static setEnglishEngine(on: boolean): void {
    ImePrefs.setBool('englishEngine', on);
  }

  /** 拼 InputOptions（字段名同 PC 配置，与安卓 options.rs 一致），交给 Session::set_options */
  public static optionsObject(): InputOptionsJson {
    const options: InputOptionsJson = {
      fuzzy: ImePrefs.fuzzyRules(),
      full_width_punctuation: ImePrefs.fullWidthPunctuation(),
      pair_punctuation: true,
      english_pair_punctuation: false,
      blocked: [],
      english_in_chinese: ImePrefs.getBool('englishInChinese', true),
      chinese_first: true,
      learning_language: ImePrefs.learningLanguage(),
      traditional_variant: ImePrefs.getString('tradVariant', 'taiwan'),
      learning: ImePrefs.getBool('learning', true),
      hold_selections: ImePrefs.getBool('holdSelections', true),
      spelling_correction: ImePrefs.getBool('spellingCorrection', true),
      follow_ups: ImePrefs.getBool('followUps', true),
      domains: ImePrefs.domains(),
      disabled_dictionaries: ImePrefs.disabledDictionaries(),
      emoji: 3,
      kaomoji: 1,
      symbols: 1,
      expression: ImePrefs.expressionKey(),
      question: ImePrefs.questionKey(),
      question_mark: ImePrefs.questionMark()
    };
    return options;
  }

  /** InputOptions 里的单个布尔开关改了（A3 输入页） */
  public static setOptionFlag(storedKey: string, on: boolean): void {
    ImePrefs.setBool(storedKey, on);
  }

  public static optionFlag(storedKey: string, fallback: boolean): boolean {
    return ImePrefs.getBool(storedKey, fallback);
  }

  // ---------- 语音识别（仅本地离线模型） ----------

  /** 语音识别方式：local 本地离线（缺省开启，模型随包即就绪）/ '' 关闭 */
  public static voiceProvider(): string {
    return ImePrefs.getString('voiceProvider', 'local');
  }

  /** 改识别方式；本地模型装好后自动写 local */
  public static setVoiceProvider(provider: string): void {
    ImePrefs.setString('voiceProvider', provider);
  }

  /** 本地模型当前档位：随包内置的 480ms（高准确率）；160ms 那档不再分发 */
  public static voiceLocalTier(): string {
    return ImePrefs.getString('voiceLocalTier', '480ms');
  }

  public static setVoiceLocalTier(tier: string): void {
    ImePrefs.setString('voiceLocalTier', tier);
  }

  /** 本地模型是否就绪：模型随包内置在 resfile，扩展启动时校验目录并置 1（升级旧目录失效也会重指） */
  public static voiceLocalReady(): boolean {
    return ImePrefs.getBool('voiceLocalReady', false);
  }

  public static setVoiceLocalReady(on: boolean): void {
    ImePrefs.setBool('voiceLocalReady', on);
  }

  /** 本地模型目录绝对路径（安装包 resfile 下 models/asr/480ms，只读直用；扩展启动时写入） */
  public static voiceLocalDir(): string {
    return ImePrefs.getString('voiceLocalDir', '');
  }

  public static setVoiceLocalDir(dir: string): void {
    ImePrefs.setString('voiceLocalDir', dir);
  }

  // ---------- 桌面常驻状态栏位置（px，拖动后落盘） ----------

  /** 读回状态栏上次位置；没存过返回 null（调用方给默认落点） */
  public static statusBarPos(): [number, number] | null {
    const json = ImePrefs.getString('statusBarPos', '');
    if (json.length === 0) {
      return null;
    }
    try {
      const arr = JSON.parse(json) as number[];
      if (arr.length === 2 && Number.isFinite(arr[0]) && Number.isFinite(arr[1])) {
        return [arr[0], arr[1]];
      }
    } catch (err) {
      // 坏数据当没存过
    }
    return null;
  }

  public static setStatusBarPos(x: number, y: number): void {
    // 位置走内部状态：不触发设置广播 / 修订号（广播回声会重读 prefs 并整轮 syncEngine）
    ImePrefs.setInternal('statusBarPos', JSON.stringify([Math.round(x), Math.round(y)]));
  }

  // ---------- 隐私政策同意（主应用首次启动与输入法扩展共用同一份 prefs） ----------

  /** 是否已同意隐私政策；没同意前主应用不进主界面、扩展在共享 prefs 可用时提示先同意 */
  public static privacyAgreed(): boolean {
    return ImePrefs.getBool('privacyAgreed', false);
  }

  public static setPrivacyAgreed(agreed: boolean): void {
    ImePrefs.setBool('privacyAgreed', agreed);
  }

  // ---------- 共享目录中转：设置快照 ----------

  /** 当前设置快照（写进 main-to-ime.json / ime-to-main.json，字段名同存储键） */
  public static snapshot(): TransferSettingsJson {
    const snapshot: TransferSettingsJson = {
      scheme: ImePrefs.scheme(),
      shuangpin: ImePrefs.shuangpinScheme(),
      shuangpinRaw: ImePrefs.shuangpinRaw(),
      wubiMixed: ImePrefs.wubiMixed(),
      zhMode: ImePrefs.zhMode(),
      trad: ImePrefs.getBool('trad', false),
      tradVariant: ImePrefs.getString('tradVariant', 'taiwan'),
      fuzzy: ImePrefs.fuzzyRules(),
      domains: ImePrefs.domains(),
      disabledDictionaries: ImePrefs.disabledDictionaries(),
      fullWidthPunct: ImePrefs.fullWidthPunctuation(),
      englishInChinese: ImePrefs.getBool('englishInChinese', true),
      englishEngine: ImePrefs.englishEngine(),
      learning: ImePrefs.getBool('learning', true),
      holdSelections: ImePrefs.getBool('holdSelections', true),
      spellingCorrection: ImePrefs.getBool('spellingCorrection', true),
      followUps: ImePrefs.getBool('followUps', true),
      learningLanguage: ImePrefs.learningLanguage(),
      theme: ImePrefs.theme(),
      kbScale: ImePrefs.keyboardScale(),
      kbFloat: ImePrefs.keyboardFloat(),
      keyVibrate: ImePrefs.getBool('keyVibrate', true),
      keyVibrateLevel: ImePrefs.getNumber('keyVibrateLevel', 2),
      keySound: ImePrefs.getBool('keySound', true),
      keyPopup: ImePrefs.getBool('keyPopup', true),
      keycapScale: ImePrefs.keycapScale(),
      candidateScale: ImePrefs.candidateScale(),
      fullFit: ImePrefs.getBool('fullFit', !DeviceKind.isHuawei()),
      leftHand: ImePrefs.getBool('leftHand', false),
      statusBar: ImePrefs.getBool('statusBar', true),
      keepChinese: ImePrefs.getBool('keepChinese', true),
      nineSide: ImePrefs.nineSide(),
      hwGrid: ImePrefs.handwriteGrid(),
      physKeys: ImePrefs.physKeys(),
      clipboardLimit: ImePrefs.clipboardLimit(),
      verboseLog: ImePrefs.getBool('verboseLog', false),
      voiceProvider: ImePrefs.voiceProvider(),
      voiceLocalTier: ImePrefs.voiceLocalTier(),
      voiceLocalReady: ImePrefs.voiceLocalReady(),
      voiceLocalDir: ImePrefs.voiceLocalDir(),
      tools: ImePrefs.tools(),
      pageKeys: ImePrefs.pageKeys(),
      extraPageKeys: ImePrefs.extraPageKeys(),
      highlightKeys: ImePrefs.highlightKeys(),
      expressionKey: ImePrefs.expressionKey(),
      questionKey: ImePrefs.questionKey(),
      questionMark: ImePrefs.questionMark(),
      translationMod: ImePrefs.translationModifier(),
      translationSecondMod: ImePrefs.translationSecondModifier(),
      commitCandidate: ImePrefs.commitCandidate(),
      commitRaw: ImePrefs.commitRaw(),
      togglePunctShortcut: ImePrefs.togglePunctuationShortcut(),
      toggleTradShortcut: ImePrefs.toggleTraditionalShortcut()
    };
    return snapshot;
  }

  /**
   * 应用另一端传来的设置快照：只写出现过的字段；期间不广播/不回写（applySnapshot 返回后调用方
   * 再让引擎同步）。所有值仍走 typed setter，AppStorage 与 prefs 保持一致。
   */
  public static applySnapshot(s: TransferSettingsJson): boolean {
    const prev = ImePrefs.applyingRemote;
    const before = JSON.stringify(ImePrefs.snapshot());
    ImePrefs.applyingRemote = true;
    try {
      if (s.scheme !== undefined) {
        ImePrefs.setScheme(s.scheme);
      }
      if (s.shuangpin !== undefined) {
        ImePrefs.setShuangpinScheme(s.shuangpin);
      }
      if (s.shuangpinRaw !== undefined) {
        ImePrefs.setShuangpinRaw(s.shuangpinRaw);
      }
      if (s.wubiMixed !== undefined) {
        ImePrefs.setWubiMixed(s.wubiMixed);
      }
      if (s.zhMode !== undefined) {
        ImePrefs.setZhMode(s.zhMode);
      }
      if (s.trad !== undefined) {
        AppStorage.setOrCreate(ImeState.TRAD, s.trad);
        ImePrefs.setBool('trad', s.trad);
      }
      if (s.tradVariant !== undefined) {
        ImePrefs.setStored('tradVariant', s.tradVariant);
      }
      if (s.fuzzy !== undefined) {
        ImePrefs.setFuzzyRules(s.fuzzy);
      }
      if (s.domains !== undefined) {
        ImePrefs.setDomains(s.domains);
      }
      if (s.disabledDictionaries !== undefined) {
        ImePrefs.setDisabledDictionaries(s.disabledDictionaries);
      }
      if (s.fullWidthPunct !== undefined) {
        ImePrefs.setFullWidthPunctuation(s.fullWidthPunct);
      }
      if (s.englishInChinese !== undefined) {
        ImePrefs.setOptionFlag('englishInChinese', s.englishInChinese);
      }
      if (s.englishEngine !== undefined) {
        ImePrefs.setEnglishEngine(s.englishEngine);
      }
      if (s.learning !== undefined) {
        ImePrefs.setOptionFlag('learning', s.learning);
      }
      if (s.holdSelections !== undefined) {
        ImePrefs.setOptionFlag('holdSelections', s.holdSelections);
      }
      if (s.spellingCorrection !== undefined) {
        ImePrefs.setOptionFlag('spellingCorrection', s.spellingCorrection);
      }
      if (s.followUps !== undefined) {
        ImePrefs.setOptionFlag('followUps', s.followUps);
      }
      if (s.learningLanguage !== undefined) {
        ImePrefs.setLearningLanguage(s.learningLanguage);
      }
      if (s.theme !== undefined) {
        ImePrefs.setTheme(s.theme);
      }
      if (s.kbScale !== undefined) {
        ImePrefs.setKeyboardScale(s.kbScale);
      }
      if (s.kbFloat !== undefined) {
        ImePrefs.setKeyboardFloat(s.kbFloat);
      }
      if (s.keyVibrate !== undefined) {
        AppStorage.setOrCreate(ImeState.KEY_SOUND, s.keyVibrate);
        ImePrefs.setBool('keyVibrate', s.keyVibrate);
      }
      if (s.keyVibrateLevel !== undefined) {
        ImePrefs.setNumber('keyVibrateLevel', s.keyVibrateLevel);
      }
      if (s.keySound !== undefined) {
        AppStorage.setOrCreate(ImeState.KEY_CLICK_SOUND, s.keySound);
        ImePrefs.setBool('keySound', s.keySound);
      }
      if (s.keyPopup !== undefined) {
        AppStorage.setOrCreate(ImeState.KEY_POPUP, s.keyPopup);
        ImePrefs.setBool('keyPopup', s.keyPopup);
      }
      if (s.keycapScale !== undefined) {
        ImePrefs.setKeycapScale(s.keycapScale);
      }
      if (s.candidateScale !== undefined) {
        ImePrefs.setCandidateScale(s.candidateScale);
      }
      if (s.fullFit !== undefined) {
        AppStorage.setOrCreate(ImeState.FULL_FIT, s.fullFit);
        ImePrefs.setBool('fullFit', s.fullFit);
      }
      if (s.leftHand !== undefined) {
        AppStorage.setOrCreate(ImeState.LEFT_HAND, s.leftHand);
        ImePrefs.setBool('leftHand', s.leftHand);
      }
      if (s.statusBar !== undefined) {
        AppStorage.setOrCreate(ImeState.STATUS_BAR, s.statusBar);
        ImePrefs.setBool('statusBar', s.statusBar);
      }
      if (s.keepChinese !== undefined) {
        AppStorage.setOrCreate(ImeState.KEEP_CHINESE, s.keepChinese);
        ImePrefs.setBool('keepChinese', s.keepChinese);
      }
      if (s.nineSide !== undefined) {
        ImePrefs.setNineSide(s.nineSide);
      }
      if (s.hwGrid !== undefined) {
        ImePrefs.setHandwriteGrid(s.hwGrid);
      }
      if (s.physKeys !== undefined) {
        ImePrefs.setPhysKeys(s.physKeys);
      }
      if (s.clipboardLimit !== undefined) {
        ImePrefs.setClipboardLimit(s.clipboardLimit);
      }
      if (s.verboseLog !== undefined) {
        ImePrefs.setBool('verboseLog', s.verboseLog);
      }
      if (s.voiceProvider !== undefined) {
        // 旧版可能传来 volcengine：云端识别已下线，只保留 local / 空
        ImePrefs.setString('voiceProvider', s.voiceProvider === 'local' ? 'local' : '');
      }
      if (s.voiceLocalTier !== undefined) {
        ImePrefs.setVoiceLocalTier(s.voiceLocalTier);
      }
      if (s.voiceLocalReady !== undefined) {
        ImePrefs.setVoiceLocalReady(s.voiceLocalReady);
      }
      if (s.voiceLocalDir !== undefined) {
        ImePrefs.setVoiceLocalDir(s.voiceLocalDir);
      }
      if (s.tools !== undefined) {
        ImePrefs.setTools(s.tools);
      }
      if (s.pageKeys !== undefined) {
        ImePrefs.setPageKeys(s.pageKeys);
      }
      if (s.extraPageKeys !== undefined) {
        ImePrefs.setExtraPageKeys(s.extraPageKeys);
      }
      if (s.highlightKeys !== undefined) {
        ImePrefs.setHighlightKeys(s.highlightKeys);
      }
      if (s.expressionKey !== undefined) {
        ImePrefs.setExpressionKey(s.expressionKey);
      }
      if (s.questionKey !== undefined) {
        ImePrefs.setQuestionKey(s.questionKey);
      }
      if (s.questionMark !== undefined) {
        ImePrefs.setQuestionMark(s.questionMark);
      }
      if (s.translationMod !== undefined) {
        ImePrefs.setTranslationModifier(s.translationMod, false);
      }
      if (s.translationSecondMod !== undefined) {
        ImePrefs.setTranslationModifier(s.translationSecondMod, true);
      }
      if (s.commitCandidate !== undefined) {
        ImePrefs.setCommitKey(s.commitCandidate, false);
      }
      if (s.commitRaw !== undefined) {
        ImePrefs.setCommitKey(s.commitRaw, true);
      }
      if (s.togglePunctShortcut !== undefined) {
        ImePrefs.setTogglePunctuationShortcut(s.togglePunctShortcut);
      }
      if (s.toggleTradShortcut !== undefined) {
        ImePrefs.setToggleTraditionalShortcut(s.toggleTradShortcut);
      }
    } finally {
      ImePrefs.applyingRemote = prev;
    }
    // 值真的变了才惊动界面（快照每次输入结束都会重写，原样应用不能让页面反复重读）
    const after = JSON.stringify(ImePrefs.snapshot());
    if (!prev && before !== after) {
      ImeState.bumpRevision();
      return true;
    }
    return false;
  }

  // ---------- 内部状态（不广播、不算设置改动） ----------

  /** 写一条内部状态：落盘但不触发设置广播 / 修订号（剪贴板去重时间戳这类高频小数据用） */
  public static setInternal(key: string, value: string): void {
    try {
      ImePrefs.store?.putSync(key, value);
      ImePrefs.dirty = true;
      ImePrefs.flushStore();
    } catch (err) {
      // 写盘失败下次再写
    }
  }

  public static getInternal(key: string, fallback: string): string {
    return ImePrefs.getString(key, fallback);
  }

  /** 上次已收进剪贴板历史的系统剪贴板时间戳（跨进程重启保留，避免同一份内容反复记入） */
  public static clipboardSeen(): string {
    return ImePrefs.getString('clipLastSeen', '');
  }

  public static setClipboardSeen(stamp: string): void {
    ImePrefs.setInternal('clipLastSeen', stamp);
  }
}
