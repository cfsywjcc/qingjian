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
import { ImeState } from './ImeState';
import { DeviceKind } from './DeviceKind';
import { InputOptionsJson, TransferSettingsJson } from './SettingsJson';

/** 与签名 profile 的 data-group-ids 一致（开源鸿蒙 profile 为 qingjian）；不可用时 getPreferencesSync 会抛，走本地沙箱 */
const DATA_GROUP_ID = 'qingjian';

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
    try {
      ImePrefs.store = preferences.getPreferencesSync(ctx, {
        name: STORE_NAME,
        dataGroupId: DATA_GROUP_ID
      });
      ImePrefs.useGroup = true;
      ImePrefs.shared = true;
      return true;
    } catch (err) {
      // data-group-id 还没批下来：退回本沙箱
      try {
        ImePrefs.store = preferences.getPreferencesSync(ctx, { name: STORE_NAME });
        ImePrefs.useGroup = false;
        return true;
      } catch (inner) {
        return false;
      }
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
    try {
      if (ImePrefs.useGroup) {
        preferences.removePreferencesFromCacheSync(ctx, { name: STORE_NAME, dataGroupId: DATA_GROUP_ID });
      } else {
        preferences.removePreferencesFromCacheSync(ctx, { name: STORE_NAME });
      }
    } catch (err) {
      // 删缓存失败也照常重开一次
    }
    ImePrefs.store = undefined;
    ImePrefs.open();
  }

  /** 读出的值写进 AppStorage（UI 与引擎从那里取；缺省值与 ImeState.init 一致） */
  private static loadIntoStorage(): void {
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
    // 老版本保存的工具栏没有安全粘贴：升级后补到最前面，其余顺序不动
    const savedTools = ImePrefs.getStringArray('tools', ImeState.DEFAULT_TOOLS);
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
    ImePrefs.flush();
  }

  public static setNumber(key: string, value: number): void {
    ImePrefs.store?.putSync(key, value);
    ImePrefs.flush();
  }

  public static setString(key: string, value: string): void {
    ImePrefs.store?.putSync(key, value);
    ImePrefs.flush();
  }

  public static setStringArray(key: string, value: string[]): void {
    ImePrefs.setString(key, JSON.stringify(value));
  }

  private static flush(): void {
    try {
      ImePrefs.store?.flush();
    } catch (err) {
      // 写盘失败不影响本次会话
    }
    if (ImePrefs.applyingRemote) {
      return;
    }
    // 每次写盘都广播（防抖在钩子实现里）：另一端进程收到后重读配置
    if (ImePrefs.onSettingsPersisted !== undefined) {
      ImePrefs.onSettingsPersisted();
    }
    if (ImePrefs.onPersist !== undefined) {
      ImePrefs.onPersist();
    }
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
    ImePrefs.setString('floatPos', JSON.stringify([Math.round(x), Math.round(y)]));
  }

  public static tools(): string[] {
    return ImePrefs.getStringArray('tools', ImeState.DEFAULT_TOOLS);
  }

  public static setTools(tools: string[]): void {
    ImePrefs.setStringArray('tools', tools);
    AppStorage.setOrCreate<string[]>(ImeState.TOOLS, tools);
  }

  public static learningLanguage(): string {
    return ImePrefs.getString('learningLanguage', 'en');
  }

  public static setLearningLanguage(language: string): void {
    ImePrefs.setString('learningLanguage', language);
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

  /** 全角标点（A3「中文标点」） */
  public static fullWidthPunctuation(): boolean {
    return ImePrefs.getBool('fullWidthPunct', true);
  }

  /** 全角标点（A3「中文标点」）：写盘的同时刷新 AppStorage，标点键键面即时换 */
  public static setFullWidthPunctuation(on: boolean): void {
    AppStorage.setOrCreate(ImeState.FULL_WIDTH, on);
    ImePrefs.setBool('fullWidthPunct', on);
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
      emoji: 3,
      kaomoji: 1,
      symbols: 1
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

  // ---------- 云端与语音（密钥在 Asset Store Kit，这里只放非密钥部分） ----------

  /** 云端配置的明面部分（base_url / model / 云联想开关 / 释义兜底开关） */
  public static cloudBaseUrl(): string {
    return ImePrefs.getString('cloudBaseUrl', '');
  }

  public static cloudModel(): string {
    return ImePrefs.getString('cloudModel', '');
  }

  public static cloudPredict(): boolean {
    return ImePrefs.getBool('cloudPredict', false);
  }

  public static glossFill(): boolean {
    return ImePrefs.getBool('glossFill', false);
  }

  public static setCloudConfig(baseUrl: string, model: string, predict: boolean,
    glossFill: boolean): void {
    ImePrefs.setString('cloudBaseUrl', baseUrl);
    ImePrefs.setString('cloudModel', model);
    ImePrefs.setBool('cloudPredict', predict);
    ImePrefs.setBool('glossFill', glossFill);
  }

  /** 语音配置的明面部分（provider / resource_id） */
  public static voiceProvider(): string {
    return ImePrefs.getString('voiceProvider', '');
  }

  public static voiceResourceId(): string {
    return ImePrefs.getString('voiceResourceId', '');
  }

  public static setVoiceConfig(provider: string, resourceId: string): void {
    ImePrefs.setString('voiceProvider', provider);
    ImePrefs.setString('voiceResourceId', resourceId);
  }

  /** 只改识别方式（保留密钥与资源 ID）；本地模型装好后自动写 local */
  public static setVoiceProvider(provider: string): void {
    ImePrefs.setString('voiceProvider', provider);
  }

  /** 本地模型当前档位：160ms（低延迟，缺省）/ 480ms（高准确率） */
  public static voiceLocalTier(): string {
    return ImePrefs.getString('voiceLocalTier', '160ms');
  }

  public static setVoiceLocalTier(tier: string): void {
    ImePrefs.setString('voiceLocalTier', tier);
  }

  /** 本地模型是否已装好（安装完成写 1；删掉模型写 0，入口据此提示重新下载） */
  public static voiceLocalReady(): boolean {
    return ImePrefs.getBool('voiceLocalReady', false);
  }

  public static setVoiceLocalReady(on: boolean): void {
    ImePrefs.setBool('voiceLocalReady', on);
  }

  /** 本地模型目录绝对路径（主应用装好模型后写，输入法扩展按它加载，不猜沙箱路径） */
  public static voiceLocalDir(): string {
    return ImePrefs.getString('voiceLocalDir', '');
  }

  public static setVoiceLocalDir(dir: string): void {
    ImePrefs.setString('voiceLocalDir', dir);
  }

  /** Wi-Fi 下才用云端 */
  public static cloudWifiOnly(): boolean {
    return ImePrefs.getBool('cloudWifiOnly', false);
  }

  public static setCloudWifiOnly(on: boolean): void {
    ImePrefs.setBool('cloudWifiOnly', on);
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
    ImePrefs.setString('statusBarPos', JSON.stringify([Math.round(x), Math.round(y)]));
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
      fullWidthPunct: ImePrefs.fullWidthPunctuation(),
      englishInChinese: ImePrefs.getBool('englishInChinese', true),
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
      cloudBaseUrl: ImePrefs.cloudBaseUrl(),
      cloudModel: ImePrefs.cloudModel(),
      cloudPredict: ImePrefs.cloudPredict(),
      glossFill: ImePrefs.glossFill(),
      cloudWifiOnly: ImePrefs.cloudWifiOnly(),
      voiceProvider: ImePrefs.voiceProvider(),
      voiceResourceId: ImePrefs.voiceResourceId(),
      voiceLocalTier: ImePrefs.voiceLocalTier(),
      voiceLocalReady: ImePrefs.voiceLocalReady(),
      voiceLocalDir: ImePrefs.voiceLocalDir(),
      tools: ImePrefs.tools(),
      contactsOn: ImePrefs.getBool('contactsOn', false)
    };
    return snapshot;
  }

  /**
   * 应用另一端传来的设置快照：只写出现过的字段；期间不广播/不回写（applySnapshot 返回后调用方
   * 再让引擎同步）。所有值仍走 typed setter，AppStorage 与 prefs 保持一致。
   */
  public static applySnapshot(s: TransferSettingsJson): void {
    const prev = ImePrefs.applyingRemote;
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
      if (s.fullWidthPunct !== undefined) {
        ImePrefs.setFullWidthPunctuation(s.fullWidthPunct);
      }
      if (s.englishInChinese !== undefined) {
        ImePrefs.setOptionFlag('englishInChinese', s.englishInChinese);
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
      if (s.cloudBaseUrl !== undefined) {
        ImePrefs.setString('cloudBaseUrl', s.cloudBaseUrl);
      }
      if (s.cloudModel !== undefined) {
        ImePrefs.setString('cloudModel', s.cloudModel);
      }
      if (s.cloudPredict !== undefined) {
        ImePrefs.setBool('cloudPredict', s.cloudPredict);
      }
      if (s.glossFill !== undefined) {
        ImePrefs.setBool('glossFill', s.glossFill);
      }
      if (s.cloudWifiOnly !== undefined) {
        ImePrefs.setCloudWifiOnly(s.cloudWifiOnly);
      }
      if (s.voiceProvider !== undefined) {
        ImePrefs.setString('voiceProvider', s.voiceProvider);
      }
      if (s.voiceResourceId !== undefined) {
        ImePrefs.setString('voiceResourceId', s.voiceResourceId);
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
      if (s.contactsOn !== undefined) {
        ImePrefs.setOptionFlag('contactsOn', s.contactsOn);
      }
    } finally {
      ImePrefs.applyingRemote = prev;
    }
  }
}
