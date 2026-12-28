/**
 * 按键动作统一入口：所有子组件的按键都调到这里，再由它调 ImeEngine（Rust NAPI）出 Frame、
 * 把 Frame 翻成 InputClient 调用（commit → insertText、replace → 先删后插）并写 AppStorage。
 * UI 组件不直接碰框架接口。引擎没装好时字母原样上屏。
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { commonEventManager } from '@kit.BasicServicesKit';
import { ImeState } from './ImeState';
import { ImeEngine } from './ImeEngine';
import { ImePrefs } from './ImePrefs';
import { ImeSubtype } from './ImeSubtype';
import { NativeFrame } from './Native';
import { PanelController } from './PanelController';
import { PhysicalDevice } from './PhysicalDevice';
import { Palette } from './Palette';
import { ClipboardStore, PhraseStore } from './PanelStores';
import { FloatingEditorModel } from './FloatingEditorModel';
import { VoiceCfg } from './SettingsJson';
import { ShuangpinKeys } from './ShuangpinKeys';
import { StripRenderer } from './StripRenderer';
import { DesktopRenderer } from './DesktopRenderer';
import { KeyFeedback } from './KeyFeedback';
import { LocalVoiceStateFile } from './LocalVoiceState';
import { ImeShare } from './ImeShare';
import { ImeDataSync } from './ImeDataSync';
import { ImeTransfer } from './ImeTransfer';
import { Recorder } from './Recorder';
import { ClipboardWatcher } from './ClipboardWatcher';

export class ImeSession {
  /** 九宫格方案在引擎里的开关缓存：null 是未知（进程启动 / 会话复位后），强制下发一次；
   *  复位只改 MODE 不碰引擎，不置回 null 的话引擎与键面会一直失步 */
  private static nineSynced: boolean | null = null;
  /** 删除键这次按住开始时正在组字：长按只删组字，删完就停，不许继续删输入框里已上屏的字 */
  private static deleteHoldGuard: boolean = false;

  // ---------- 输入框类型（EditorKind，同安卓 Composer） ----------
  // OpenHarmony EditorAttribute.inputPattern 的固定取值（见 @ohos.inputMethodEngine）
  private static readonly PATTERN_NUMBER: number = 2;
  private static readonly PATTERN_PHONE: number = 3;
  private static readonly PATTERN_DATETIME: number = 4;
  private static readonly PATTERN_EMAIL: number = 5;
  private static readonly PATTERN_URI: number = 6;
  private static readonly PATTERN_PASSWORD: number = 7;
  private static readonly PATTERN_PASSWORD_SCREEN_LOCK: number = 8;
  private static readonly PATTERN_PASSWORD_NUMBER: number = 9;
  private static readonly PATTERN_NEW_PASSWORD: number = 11;
  private static readonly PATTERN_NUMBER_DECIMAL: number = 12;
  private static readonly PATTERN_ONE_TIME_CODE: number = 13;

  /** 直通输入（密码 / 邮箱 / 数字电话日期等）：字母数字直接上屏，不过拼音引擎 */
  private static directInput: boolean = false;
  /** 纯标点输入（网址）：字母仍可组字，标点原样半角上屏、不成对 */
  private static plainPunctuation: boolean = false;
  /** 私密输入（密码 / 验证码）：不学习、不记统计与生词、不发云端 */
  private static privateInput: boolean = false;

  // ---------- 上屏后补全（邮箱域名、算式结果） ----------
  /** 候选条上当前是不是补全候选（光标前文补全，不是组字） */
  private static completing: boolean = false;
  /** 补全刷新防抖计时器；-1 为没有待执行 */
  private static completionTimer: number = -1;
  /** 补全刷新代号：异步读光标前文期间又有新按键就作废旧结果 */
  private static completionGen: number = 0;
  /** 补全最多读光标前多少个字符（同安卓 Composer.refreshCompletions） */
  private static readonly COMPLETION_CONTEXT: number = 80;
  /** 上屏 / 删字后等输入框落定的防抖毫秒数 */
  private static readonly COMPLETION_DELAY_MS: number = 30;

  /** 设置变更的公共事件名（自定义事件，同 bundle 内发布订阅不需要权限） */
  private static readonly SETTINGS_EVENT: string = 'qingjian.settings_changed';
  /** 广播防抖计时器：一次设置操作可能连写好几条 prefs，只发一次事件 */
  private static settingsNotifyTimer: number = -1;
  /** 订阅只挂一次：两个进程的 init 可能被调多次 */
  private static settingsSubscribed: boolean = false;

  /** 同步引擎的那一批帧（setOptions / setEnglishMode / setNineKey 等）不带真实输入，
   *  即使帧里因联想带候选也不许点亮桌面浮层——会话一建立就冒候选窗就是它引起的。
   *  syncEngine 全过程中为真，真实按键路径为假 */
  private static desktopRevealMuted: boolean = false;

  /** 上次交给引擎的语音配置（JSON）；同一份不重建识别方（见 applyVoice） */
  private static appliedVoice: string = '';

  /** 注册会话复位；在 InputMethodService.onCreate 里调用 */
  public static init(): void {
    ImeState.init();
    Palette.refresh();
    ImeSession.subscribeSettingsChanged();
    // 系统侧换了输入方式（子类型）：落到方案上，见 ImeSubtype
    ImeSubtype.onSystemChange = (id: string): void => {
      ImeSession.applySubtype(id);
    };
    // 备份恢复完成后（异步）重新同步方案 / 外观 / 语音
    ImeTransfer.onRestored = (): void => {
      ImeSession.syncEngine();
    };
    PanelController.resetHook = (): void => {
      // 编辑框随会话一起收起时恢复输入统计（同安卓 closeEditor → setMetered(true)）
      ImeSession.setMetered(true);
      ImeState.resetSession();
      ImeSession.nineSynced = null;
      ImeSession.resetEditorKind();
      ImeEngine.reset();
      StripRenderer.clear();
      DesktopRenderer.clear();
      // 复位后键面回 baseMode（可能是九宫格）：这时没有组句，补一次九键对齐。
      // 别留到下一次 setMode——那时往往正在组句，下发那一帧会按「方案切换」把拼音
      // 原样上屏、候选清空（展开列表空白就是它）
      ImeSession.syncNineKey();
      // 学习数据已落盘：把最新统计/生词本快照写给主应用（共享目录中转）
      if (ImeEngine.extension) {
        ImeDataSync.publishStateSoon();
      }
    };
    PanelController.startHook = (): void => {
      ImeSession.syncEngine();
    };
    PanelController.editorHook = (inputPattern: number): void => {
      ImeSession.applyEditorPattern(inputPattern);
    };
  }

  /**
   * 设置写盘 → 广播公共事件；本进程订阅同一事件，收到就重读配置。
   * 没有这一层时，主应用（EntryAbility 进程）里改的设置输入法扩展永远不知道——
   * 共享沙箱只让两边读同一份盘，不会主动通知，这就是「设置点了没效果」的根因。
   */
  private static subscribeSettingsChanged(): void {
    if (ImeSession.settingsSubscribed) {
      return;
    }
    ImeSession.settingsSubscribed = true;
    ImePrefs.onSettingsPersisted = (): void => {
      if (ImeSession.settingsNotifyTimer !== -1) {
        clearTimeout(ImeSession.settingsNotifyTimer);
      }
      ImeSession.settingsNotifyTimer = setTimeout((): void => {
        ImeSession.settingsNotifyTimer = -1;
        try {
          commonEventManager.publish(ImeSession.SETTINGS_EVENT, (): void => {
          });
        } catch (err) {
          // 广播失败只影响另一端的即时同步，下次 inputStart 仍会读到新配置
        }
      }, 50);
    };
    try {
      const subscriber = commonEventManager.createSubscriberSync({
        events: [ImeSession.SETTINGS_EVENT]
      });
      commonEventManager.subscribe(subscriber, (): void => {
        if (ImeEngine.extension) {
          // 扩展进程：重读共享 prefs，组字中先不同步引擎（等这轮输入结束）
          ImePrefs.reload();
          AppStorage.setOrCreate(ImeState.PRIVACY_OK, !ImePrefs.shared || ImePrefs.privacyAgreed());
          if (ImeState.hasComposition()) {
            return;
          }
          // 扩展进程先消费共享目录里的设置补丁/命令，再重读 prefs 并全量同步
          const consumed = ImeDataSync.consumePending();
          ImeSession.syncEngine();
          // 扩展自己改的设置（键盘面板里的设置页）立刻写一份新状态快照给主应用，
          // 否则主应用 refresh 时拿到的仍是旧快照（未共享 prefs 时会被旧值盖回去）
          if (!consumed) {
            ImeDataSync.publishState();
          }
          // 让键盘面板里正开着的设置页 / 主应用里的设置页与首页都重读
          ImeState.bumpRevision();
        } else {
          // 主应用进程没有引擎：重读共享 prefs 并同步 AppStorage
          ImeSession.syncEngine();
        }
      });
    } catch (err) {
      // 订阅失败降级为老行为：另一端等下一次 inputStart 才读到
    }
    // 扩展写完状态快照（ime-to-main.json）会广播 STATE_EVENT：主应用收到后立刻让页面重读，
    // 不用等切页或重新进前台（主应用里还有定时读文件兜底，见 SettingsHome）
    try {
      const stateSubscriber = commonEventManager.createSubscriberSync({
        events: [ImeTransfer.STATE_EVENT]
      });
      commonEventManager.subscribe(stateSubscriber, (): void => {
        if (ImeEngine.extension) {
          return;
        }
        // 扩展写来新快照：先把设置同步进本端（共享 prefs 时重读即可；否则应用快照设置，
        // 有未消费的本地改动时 hydrate 会自己跳过），再通知各页面重读；
        // 不要把 hydrate 放到每次页面 refresh 里（本地刚改的值会被旧快照盖回）
        if (ImePrefs.shared) {
          ImePrefs.reload();
          ImePrefs.loadIntoStorage();
          Palette.refresh();
        } else if (ImeTransfer.hydrateSettings()) {
          ImePrefs.loadIntoStorage();
          Palette.refresh();
        }
        ImeState.bumpRevision();
      });
    } catch (err) {
      // 订阅失败由主应用定时对比快照时间兜底
    }
  }

  /** 引擎装好（或换输入框）后同步一次方案与外观 */
  public static syncEngine(): void {
    if (!ImeEngine.extension) {
      // 主应用进程没有引擎：设置广播说明另一端（或本端）刚写盘，重读共享 prefs 并把新值
      // 灌回 AppStorage 再通知界面；这里不 hydrate 快照，快照可能还没跟上刚落盘的设置
      ImePrefs.reload();
      ImePrefs.loadIntoStorage();
      Palette.refresh();
      ImeState.bumpRevision();
      return;
    }
    // 扩展里每次唤起都重读 prefs：主应用可能刚同意隐私政策（广播丢失时也靠这里补上）
    ImePrefs.reload();
    AppStorage.setOrCreate(ImeState.PRIVACY_OK, !ImePrefs.shared || ImePrefs.privacyAgreed());
    if (!ImeEngine.ready()) {
      return;
    }
    // 主应用设置改动经共享目录中转：每次输入开始先消费待处理请求
    // （广播可能丢，扩展进程常驻时 inputStart 不会重走 onCreate 的 ImeDataSync.sync）
    if (ImeEngine.extension) {
      ImeDataSync.consumePending();
    }
    // 另一端进程（主应用设置页）可能刚写盘：重读 prefs，别拿旧缓存同步
    ImePrefs.reload();
    // 主应用里切过方案（当时不是当前输入法，拨不动系统）：这里补报一次
    if (ImeEngine.extension) {
      ImeSubtype.flushPending();
      // 系统按「切换输入法」进来时可能没绑具体子类型（id/name 都是 "undefined"），补报一个自己的
      ImeSubtype.ensureBound(AppStorage.get<boolean>(ImeState.CHINESE) ?? true);
    }
    // 主题 / 候选字号 / 配色可能刚被另一端改过（快照里没有 AppStorage 键的也要刷新）
    AppStorage.setOrCreate(ImeState.CANDIDATE_SCALE, ImePrefs.candidateScale());
    Palette.refresh();
    // 「监听物理键盘」可能刚被改过（另一端广播过来）：重新判定实体键盘，面板形态随之跟上
    void PhysicalDevice.refresh();
    // 这一批帧不是真实输入：期间压住桌面浮层显隐，避免会话一建立就冒空候选窗
    ImeSession.desktopRevealMuted = true;
    // 全角标点键面跟设置走（主应用里改过开关后，广播同步到这里要刷新键面）
    AppStorage.setOrCreate(ImeState.FULL_WIDTH, ImePrefs.fullWidthPunctuation());
    ImeSession.applyOptions();
    ImeEngine.setPrivate(ImeSession.privateInput);
    ImeSession.applyScheme(ImePrefs.scheme());
    // 基础键盘形态与存盘的布局对齐（重启、收起重开、另一端改了方案都回到用户选的布局）；
    // 面板类形态（符号 / 剪贴板等）不动，等面板自己返回
    const mode = ImeState.mode();
    if (mode === ImeState.MODE_QWERTY || mode === ImeState.MODE_NINE) {
      const base = ImeState.baseMode();
      if (mode !== base) {
        AppStorage.setOrCreate(ImeState.MODE, base);
        AppStorage.setOrCreate(ImeState.PREV_MODE, base);
      }
    }
    ImeSession.syncNineKey();
    // 面板高度按当前设置重算一次（含开源鸿蒙适配的底栏；主应用里改过开关后这里跟上）
    PanelController.applyKeyboardScale();
    // 中英状态与引擎对齐（进程重启后 AppStorage 回中文缺省，引擎也是中文）
    ImeSession.applyFrame(ImeEngine.setEnglishMode(!(AppStorage.get<boolean>(ImeState.CHINESE) ?? true)));
    // 繁体开关存过盘的要重新交一次引擎（新会话默认简体，不补的话重启后要再点一次才生效）
    ImeSession.applyFrame(ImeEngine.setTraditional(ImePrefs.traditional()));
    ShuangpinKeys.refresh();
    // 剪贴板历史与常用语从盘里读进来（面板打开时也会再刷）
    ClipboardStore.reload();
    PhraseStore.reload();
    // 语音识别（仅本地离线模型）
    ImeSession.applyVoice();
    StripRenderer.setAppearance(ImePrefs.theme(), ImePrefs.candidateScale());
    StripRenderer.update();
    ImeSession.desktopRevealMuted = false;
  }

  /** 外观页改主题 / 候选字号后立刻同步键盘配色与候选条，不等下一次输入 */
  public static applyAppearance(): void {
    Palette.refresh();
    // 字号档即时生效：候选条与工具栏的高度跟它走（键盘按新顶区高度重排）
    AppStorage.setOrCreate(ImeState.CANDIDATE_SCALE, ImePrefs.candidateScale());
    if (ImeEngine.ready()) {
      StripRenderer.setAppearance(ImePrefs.theme(), ImePrefs.candidateScale());
      StripRenderer.update();
    }
  }

  /** InputOptions 全量交进引擎（M3）：模糊音、纠错、学习、繁体字形、学习语言等 */
  public static applyOptions(): void {
    if (!ImeEngine.ready()) {
      return;
    }
    ImeSession.applyFrame(ImeEngine.setOptions(ImePrefs.optionsObject()));
  }

  // ---------- M6：语音识别 ----------

  /**
   * 语音识别按设置接进引擎（设置页存好、inputStart 各一次）。
   * 只支持本地离线模型；没装模型就是 null（引擎断开，静默降级）。
   */
  public static async applyVoice(): Promise<void> {
    if (!ImeEngine.ready()) {
      return;
    }
    const provider = ImePrefs.voiceProvider();
    // 主应用与输入法扩展没共享沙箱时 prefs 不通：以共享状态目录里的状态文件为准（主应用设置页写）
    const stateDir = ImeShare.stateDir(ImeEngine.dataDir);
    const fileState = stateDir.length > 0 ? LocalVoiceStateFile.read(stateDir) : null;
    let voice: VoiceCfg | null = null;
    if (provider === 'local' && ImePrefs.voiceLocalReady()) {
      // 模型目录由内核按 local_dir 绝对路径找；ONNX Runtime 动态库随 HAP 的 libs 打进进程，内核自己定位
      voice = {
        provider: 'local',
        api_key: '',
        resource_id: '',
        local_tier: ImePrefs.voiceLocalTier(),
        local_dir: ImePrefs.voiceLocalDir()
      };
    } else if (fileState !== null && fileState.enabled) {
      const tier = fileState.tier;
      const dir = fileState.dir.length > 0 ? fileState.dir : `${ImeEngine.dataDir}/models/asr/${tier}`;
      voice = {
        provider: 'local',
        api_key: '',
        resource_id: '',
        local_tier: tier,
        local_dir: dir
      };
    }
    // 配置没变、识别方还在加载或已就绪：不重建。syncEngine 每次 inputStart 都走这里，
    // 重建会再起一个后台加载线程，切几次输入框就有好几份模型同时加载（本地 ASR 尤其重）。
    const json = voice === null ? '' : JSON.stringify(voice);
    if (json !== ImeSession.appliedVoice || !(ImeEngine.voiceAvailable() || ImeEngine.voiceLoading())) {
      ImeSession.appliedVoice = json;
      ImeEngine.setVoice(voice);
    }
  }

  /** 浮动编辑条开着时关输入统计（常用语 / 剪贴板编辑） */
  public static setMetered(metered: boolean): void {
    ImeEngine.setMetered(metered);
  }

  /** 输入方案进引擎：pinyin26 全关；双拼 / 五笔 / 注音 / 日语各开各的（M3） */
  public static applyScheme(id: string): void {
    if (!ImeEngine.ready()) {
      return;
    }
    // 先把别的方案都关掉，再开当前方案（引擎侧互斥）
    ImeSession.applyFrame(ImeEngine.setShuangpin('', false));
    ImeSession.applyFrame(ImeEngine.setWubi(false, false));
    ImeSession.applyFrame(ImeEngine.setZhuyin(false));
    ImeSession.applyFrame(ImeEngine.setJapanese(false));
    if (id === 'shuangpin') {
      ImeSession.applyFrame(
        ImeEngine.setShuangpin(ImePrefs.shuangpinScheme(), ImePrefs.shuangpinRaw()));
    } else if (id === 'wubi86') {
      ImeSession.applyFrame(ImeEngine.setWubi(true, ImePrefs.wubiMixed()));
    } else if (id === 'zhuyin') {
      ImeSession.applyFrame(ImeEngine.setZhuyin(true));
    } else if (id === 'japanese') {
      ImeSession.applyFrame(ImeEngine.setJapanese(true));
    }
    // pinyin9 / pinyin26 / english26 不需要额外开关，九宫格由 syncNineKey 按键盘形态交
  }

  /** 输入框类型判定（同安卓 EditorKind）：按 OpenHarmony EditorAttribute.inputPattern 决定
   *  直通、纯标点、私密输入，数字类输入框自动弹数字键盘。pattern < 0 表示新会话先回普通文本缺省。 */
  public static applyEditorPattern(pattern: number): void {
    if (pattern < 0) {
      ImeSession.setEditorKind(false, false, false);
      ImeSession.completing = false;
      ImeSession.cancelCompletionRefresh();
      return;
    }
    const password = pattern === ImeSession.PATTERN_PASSWORD
      || pattern === ImeSession.PATTERN_PASSWORD_SCREEN_LOCK
      || pattern === ImeSession.PATTERN_PASSWORD_NUMBER
      || pattern === ImeSession.PATTERN_NEW_PASSWORD;
    const privateInput = password || pattern === ImeSession.PATTERN_ONE_TIME_CODE;
    const direct = privateInput
      || pattern === ImeSession.PATTERN_NUMBER
      || pattern === ImeSession.PATTERN_PHONE
      || pattern === ImeSession.PATTERN_DATETIME
      || pattern === ImeSession.PATTERN_EMAIL
      || pattern === ImeSession.PATTERN_NUMBER_DECIMAL;
    const plain = pattern === ImeSession.PATTERN_URI;
    const numbers = pattern === ImeSession.PATTERN_NUMBER
      || pattern === ImeSession.PATTERN_PHONE
      || pattern === ImeSession.PATTERN_DATETIME
      || pattern === ImeSession.PATTERN_PASSWORD_NUMBER
      || pattern === ImeSession.PATTERN_NUMBER_DECIMAL
      || pattern === ImeSession.PATTERN_ONE_TIME_CODE;
    ImeSession.setEditorKind(direct, plain, privateInput);
    if (numbers) {
      ImeSession.openNumberPad();
    } else if (ImeState.mode() === ImeState.MODE_NUMBER) {
      // 新输入框不是数字类：上一个数字框留下的数字页自动退回原键盘
      ImeSession.backToPrevMode();
    }
  }

  private static setEditorKind(direct: boolean, plain: boolean, privateInput: boolean): void {
    ImeSession.directInput = direct;
    ImeSession.plainPunctuation = plain;
    ImeSession.privateInput = privateInput;
    if (ImeEngine.ready()) {
      ImeEngine.setPrivate(privateInput);
    }
  }

  /** 会话结束 / 收起键盘：清掉上一个输入框的输入类型与补全状态 */
  private static resetEditorKind(): void {
    ImeSession.setEditorKind(false, false, false);
    ImeSession.completing = false;
    ImeSession.cancelCompletionRefresh();
  }

  /** 键盘形态（九宫格）同步进引擎：缓存未知（复位 / 启动后）时强制下发，
   *  避免引擎 nine 还开着、MODE 已被打回 26 键的失步 */
  private static syncNineKey(): void {
    const nine = ImeState.mode() === ImeState.MODE_NINE;
    if (ImeSession.nineSynced !== null && ImeSession.nineSynced === nine) {
      return;
    }
    ImeSession.nineSynced = nine;
    ImeSession.applyFrame(ImeEngine.setNineKey(nine));
  }

  /** 清空组字与候选（重输键）；候选条上放着「撤销」等补全时先只收起它们 */
  public static reinput(): void {
    ImeSession.exitNotice();
    ImeSession.applyFrame(ImeEngine.escape());
  }

  /** 提示条（语音未配置）只是提示，一旦真的开始敲键盘就退回原键盘形态 */
  private static exitNotice(): void {
    const cur = ImeState.mode();
    if (cur === ImeState.MODE_VOICE_NOTICE) {
      ImeSession.backToPrevMode();
    }
  }

  /** 26 键字母；explicit 为 true 时大小写由调用方决定（长按气泡显式选的小写），不受大写键影响 */
  public static inputChar(ch: string, explicit: boolean = false): void {
    ImeSession.exitNotice();
    // 输入码只收字母、不过拼音；密码 / 邮箱 / 数字等直通输入框也字母直接上屏：
    // 同安卓 directInput（Composer 不进引擎，字母直接 commit）
    if (FloatingEditorModel.lettersOnly() || ImeSession.directInput) {
      const shiftState = AppStorage.get<number>(ImeState.SHIFT) ?? ImeState.SHIFT_OFF;
      const out = shiftState > 0 && !explicit ? ch.toUpperCase() : ch.toLowerCase();
      ImeSession.consumeShift();
      ImeSession.commit(out);
      return;
    }
    const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
    const shift = AppStorage.get<number>(ImeState.SHIFT) ?? ImeState.SHIFT_OFF;
    if (!chinese) {
      // 英文态也走引擎：字母进组句出英文词候选（对齐安卓 Composer 的 englishCandidates 缺省开）。
      // 之前直接 commit 把英文词表彻底绕过，英文引擎等于没接。英文的大小写跟着大写键走，
      // 引擎的英文词表按小写码查询，候选词形由词表给（Compa → Company）。
      // 设置「英文也接入输入内核」关掉时退回直接上屏（纯直通，不给英文候选）。
      const c = shift > 0 && !explicit ? ch.toUpperCase() : ch.toLowerCase();
      ImeSession.consumeShift();
      if (!ImePrefs.englishEngine()) {
        ImeSession.commit(c);
        return;
      }
      if (!ImeEngine.ready()) {
        ImeSession.commit(c);
        return;
      }
      const frame = ImeEngine.push(c);
      if (frame === null) {
        ImeSession.commit(c);
        return;
      }
      ImeSession.applyFrame(frame);
      return;
    }
    // 中文态锁定大写：字母不当拼音，直接连续上屏大写（再点一次大写键解除）
    if (shift === ImeState.SHIFT_LOCKED && !explicit) {
      ImeSession.commit(ch.toUpperCase());
      return;
    }
    const frame = ImeEngine.push(ch.toLowerCase());
    if (frame === null) {
      // 引擎没装好：字母原样上屏
      ImeSession.commit(ch.toLowerCase());
      return;
    }
    ImeSession.applyFrame(frame);
  }

  /**
   * 全键盘 / 物理键盘数字键（1–9 选词、0 与无组句直出数字）——注入按键与本地兜底共用。
   * - 注音中文态、算式 / 码点模式：数字是注音符号 / 算式内容，进引擎；
   * - 组句中（或桌面候选窗有候选）且 1–9 对应当前页确有候选：选第 N 个（未越界才选）；
   * - 其余组句中（候选不足、数字 0、已在英文直输段）：接进组句（如 gpt6 / foo1）；
   * - 没在组句：原样上屏数字，并告知内核上一个直通字符是数字（`3.` 的句点保持半角）。
   */
  public static inputDigit(digit: string): void {
    if (digit.length !== 1 || digit < '0' || digit > '9') {
      return;
    }
    ImeSession.exitNotice();
    if (FloatingEditorModel.lettersOnly() || ImeSession.directInput) {
      ImeSession.commit(digit);
      return;
    }
    const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
    const scheme = AppStorage.get<string>(ImeState.SCHEME) ?? 'pinyin26';
    // 大千注音：数字键是注音符号 / 声调（1 ㄅ、6 ˊ …），无论是否在组句都进引擎
    if (chinese && scheme === 'zhuyin') {
      ImeSession.inputChar(digit, true);
      return;
    }
    const composing = ImeState.hasComposition();
    // 算式 / 码点模式：数字交进缓冲区，不当选词键
    if (composing && ImeState.expression()) {
      ImeSession.inputChar(digit, true);
      return;
    }
    const desktop = (AppStorage.get<boolean>(ImeState.PHYS_KB) ?? false)
      && !(AppStorage.get<boolean>(ImeState.SOFT_KB_FORCED) ?? false);
    const candidates = ImeState.candidates();
    const digitValue = digit.charCodeAt(0) - 48;
    const preedit = AppStorage.get<string>(ImeState.PREEDIT) ?? '';
    // 已进入直输段（拼音后接了越界数字 / 英文单词里已有数字）：后面的数字继续接在组句里，不再当选词键
    let raw = false;
    for (let i = 0; i < preedit.length; i++) {
      const c = preedit.charCodeAt(i);
      if (c >= 48 && c <= 57) {
        raw = true;
        break;
      }
    }
    const hasList = composing || (desktop && candidates.length > 0);
    if (digitValue >= 1 && hasList && !raw) {
      let index = digitValue - 1;
      if (desktop) {
        index += (AppStorage.get<number>(ImeState.DESKTOP_PAGE) ?? 0) * 9;
      }
      if (index < candidates.length) {
        ImeSession.selectCandidate(index);
        return;
      }
    }
    if (composing) {
      // 候选不足这一格（gpt6）或按了 0：数字作为内容接进组句，由内核成为直输段 / 英文单词的一部分
      ImeSession.inputChar(digit, true);
      return;
    }
    // 没在组句：直接上屏数字；过一遍 punctuate 让内核记下刚才直通的是数字（后续句点半角）
    let out = digit;
    if (ImeEngine.ready()) {
      const converted = ImeEngine.punctuate(digit.charCodeAt(0));
      if (converted !== null && converted.length > 0) {
        out = converted;
      }
    }
    ImeSession.commit(out);
  }

  /**
   * 物理键盘字母：大小写由本次按键的 unicodeChar + Shift/CapsLock 决定，不走软键盘大写键状态。
   * 大写字母在中文态不进拼音（Shift/CapsLock 就是要直接出大写），英文态也直接上屏保留大小写；
   * 只有小写字母在英文态进引擎出英文词候选、中文态进引擎组拼音。
   * 这样 CapsLock 锁定态能连续出大写、Shift+字母出大写，不再被 inputChar 的 explicit 逻辑压回小写。
   */
  public static inputPhysicalChar(ch: string, upper: boolean): void {
    ImeSession.exitNotice();
    // 输入码直通：物理键盘字母也只进输入码缓冲（过滤规则同软键盘）；
    // 密码 / 邮箱 / 数字等直通输入框同理，字母数字直接上屏
    if (FloatingEditorModel.lettersOnly() || ImeSession.directInput) {
      ImeSession.commit(ch);
      return;
    }
    if (upper) {
      // 只有大写要另起一段：先把当前组句按首选上屏，别把大写字母并进拼音串。
      // 小写必须原样接进组句——之前不判 upper 就 select(0)，每敲一个字母都把上一位的
      // 首选上屏了（「每输入一个字母都自动上屏」的根因）。
      if (ImeState.hasComposition()) {
        ImeSession.applyFrame(ImeEngine.select(0));
      }
      ImeSession.commit(ch.toUpperCase());
      return;
    }
    // 设置「英文也接入输入内核」关掉时：英文态小写直接上屏，不进引擎不出候选
    const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
    if (!chinese && !ImePrefs.englishEngine()) {
      ImeSession.commit(ch.toLowerCase());
      return;
    }
    if (!ImeEngine.ready()) {
      ImeSession.commit(ch);
      return;
    }
    const frame = ImeEngine.push(ch.toLowerCase());
    if (frame === null) {
      ImeSession.commit(ch.toLowerCase());
      return;
    }
    ImeSession.applyFrame(frame);
  }

  /** 九宫格数字键 */
  public static inputT9(digit: string): void {
    ImeSession.exitNotice();
    if (ImeSession.directInput) {
      ImeSession.commit(digit);
      return;
    }
    const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
    if (!chinese) {
      // 英文态九宫格直接上屏数字
      ImeSession.commit(digit);
      return;
    }
    const frame = ImeEngine.push(digit);
    if (frame === null) {
      ImeSession.commit(digit);
      return;
    }
    ImeSession.applyFrame(frame);
  }

  /** 分词键：组字中插入分词点；候选条上放着联想词 / 补全时先只收起它们 */
  public static split(): void {
    ImeSession.exitNotice();
    if (!ImeState.hasComposition()) {
      ImeSession.dismissOffer();
      return;
    }
    ImeSession.applyFrame(ImeEngine.push("'"));
  }

  /** 标点键：中文键盘交 Core 转全 / 半角（「中文标点全角」开关在这生效——
   *  原来壳侧 mapPunct 硬编码全角，开关形同虚设），再走成对符号编辑上屏。
   *  算式 / 码点模式下运算符交进缓冲区；密码 / 邮箱直通与网址纯标点原样半角上屏、不成对。 */
  public static inputPunct(raw: string): void {
    ImeSession.exitNotice();
    if (ImeState.hasComposition() && ImeState.expression()) {
      if (ImeSession.inputExpressionText(raw)) {
        return;
      }
    }
    if (ImeState.hasComposition()) {
      const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
      if (raw === '@' || !chinese || ImeSession.plainPunctuation) {
        ImeSession.applyFrame(ImeEngine.enter());
      } else {
        ImeSession.applyFrame(ImeEngine.select(0));
      }
    }
    if (ImeSession.directInput || ImeSession.plainPunctuation) {
      ImeSession.commitSymbol(raw, false);
      return;
    }
    const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
    const out = (chinese && ImeEngine.ready())
      ? (ImeEngine.punctuate(raw.charCodeAt(0)) ?? raw)
      : ImeSession.mapPunct(raw);
    ImeSession.commitSymbol(out, chinese);
  }

  /** 符号键盘 / 数字键盘的符号键：原文上屏——看到什么字符就输出什么字符，
   *  不走引擎的全 / 半角转换（那是 26 键键盘标点键的事），也不自动补对。
   *  算式 / 码点模式下数字与运算符交进缓冲区（'=' 选「算式=结果」那条候选）；
   *  组字中按 '@' / 英文态 / 纯标点输入框先原样上屏已敲字母，不让符号把组字顶成候选。 */
  public static inputSym(raw: string): void {
    ImeSession.exitNotice();
    if (ImeState.hasComposition() && ImeState.expression()) {
      if (ImeSession.inputExpressionText(raw)) {
        return;
      }
    }
    if (ImeState.hasComposition()) {
      const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
      if (raw === '@' || !chinese || ImeSession.plainPunctuation) {
        ImeSession.applyFrame(ImeEngine.enter());
      } else {
        ImeSession.applyFrame(ImeEngine.select(0));
      }
    }
    ImeSession.commit(raw);
  }

  /** 算式 / 码点模式里按了数字、运算符或符号：算式字符交进缓冲区；
   *  '=' 上屏「算式=结果」那条（没有就首选）；别的先顶首选再原样上屏（同安卓 onExpressionText）。 */
  private static inputExpressionText(raw: string): boolean {
    if (!ImeState.hasComposition() || !ImeState.expression() || raw.length !== 1) {
      return false;
    }
    const code = ImeEngine.expressionChar(raw.charCodeAt(0));
    if (code !== 0) {
      const frame = ImeEngine.push(String.fromCharCode(code));
      if (frame !== null) {
        ImeSession.applyFrame(frame);
        return true;
      }
      return false;
    }
    if (raw === '=') {
      const candidates = ImeState.candidates();
      let index = 0;
      for (let i = 0; i < candidates.length; i++) {
        if (candidates[i].indexOf('=') >= 0) {
          index = i;
          break;
        }
      }
      ImeSession.selectIndex(index);
      return true;
    }
    ImeSession.selectIndex(0);
    return false;
  }

  /** 选第 index 个候选；这帧没上屏东西却还在组字（还没定下来）就退回原样上屏 */
  private static selectIndex(index: number): void {
    let frame = ImeEngine.select(index);
    if (frame === null) {
      return;
    }
    if (frame.commit.length === 0 && frame.preedit.length > 0) {
      const raw = ImeEngine.enter();
      if (raw !== null) {
        frame = raw;
      }
    }
    ImeSession.applyFrame(frame);
  }

  /** 长按气泡选中的字符上屏（同安卓 onKeyChoice）：小写字母进拼音（26 键照常敲键；
   *  九宫格组句中定这一位的字母，没在组句也开始组字）；注音方案下气泡里显式选的字母
   *  （大小写都算）直接上屏，不进注音组字；其余原样上屏（选的什么就是什么），
   *  成对符（"" '' 这类）上屏一对、光标退中间 */
  public static inputChoice(text: string): void {
    ImeSession.exitNotice();
    const letter = text.length === 1 && text >= 'a' && text <= 'z' ? text : '';
    const upper = text.length === 1 && text >= 'A' && text <= 'Z';
    const scheme = AppStorage.get<string>(ImeState.SCHEME) ?? 'pinyin26';
    // 注音键面印的是注音符号，气泡里的字母是大千码：显式选它就是要输入框里出这个字母
    if (scheme === 'zhuyin' && (letter !== '' || upper)) {
      if (ImeState.hasComposition()) {
        ImeSession.applyFrame(ImeEngine.select(0));
      }
      ImeSession.commit(text);
      return;
    }
    if (letter !== '') {
      // 显式选的小写：不受大写键状态影响
      ImeSession.inputChar(letter, true);
      return;
    }
    if (ImeState.hasComposition() && ImeState.expression()) {
      if (ImeSession.inputExpressionText(text)) {
        return;
      }
    }
    if (ImeState.hasComposition()) {
      const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
      if (text === '@' || !chinese || ImeSession.plainPunctuation) {
        ImeSession.applyFrame(ImeEngine.enter());
      } else {
        ImeSession.applyFrame(ImeEngine.select(0));
      }
    }
    if (!ImeSession.directInput && !ImeSession.plainPunctuation && ImeSession.isPairText(text)) {
      ImeSession.insertPair(text);
      return;
    }
    ImeSession.commit(text);
  }

  /** 成对符号表：这两半总是成对上屏（引号、括号、书名号这类），不管中英态 */
  private static readonly PAIRS: string[] = ['()', '（）', '""', '“”', "''", '‘’',
    '[]', '【】', '{}', '《》', '〈〉', '「」', '『』'];

  private static isPairText(text: string): boolean {
    return ImeSession.PAIRS.indexOf(text) >= 0;
  }

  /** 上屏一对包裹符、光标退回中间（符号键盘的引号键直接走这里，不问引擎） */
  public static insertPair(pair: string): void {
    if (FloatingEditorModel.active()) {
      FloatingEditorModel.insertPair(pair, 1);
      return;
    }
    PanelController.insertText(pair);
    PanelController.moveCursorLeft();
  }

  /**
   * 符号 / 标点上屏（对标安卓 Composer.commitSymbol）：成对符号由 Core 定——
   * 左半边连右半边一起上屏、光标停在中间；光标后正好是补过的右半边就跳过它，不是就照常上屏。
   */
  private static commitSymbol(text: string, pairable: boolean): void {
    if (FloatingEditorModel.active()) {
      // 编辑框里只有正文做成对符号；输入码 / 分组名与“不可成对”时照常上屏（进缓冲再按字段过滤）
      const textField = FloatingEditorModel.field() === ImeState.EDIT_FIELD_TEXT;
      const edit = (pairable && textField && ImeEngine.ready())
        ? ImeEngine.pairPunctuation(text, !(AppStorage.get<boolean>(ImeState.CHINESE) ?? true))
        : null;
      if (edit === null) {
        ImeSession.commit(text);
        return;
      }
      const editorSep = edit.indexOf(':');
      const editorKind = edit.substring(0, editorSep);
      const editorRest = edit.substring(editorSep + 1);
      if (editorKind === 'insert') {
        const editorBsep = editorRest.indexOf(':');
        const editorBack = Math.min(Math.max(parseInt(editorRest.substring(0, editorBsep)), 0), 4);
        FloatingEditorModel.insertPair(editorRest.substring(editorBsep + 1), editorBack);
      } else if (editorKind === 'skip') {
        FloatingEditorModel.skipCloser(editorRest);
      } else {
        ImeSession.commit(text);
      }
      return;
    }
    const edit = (pairable && ImeEngine.ready())
      ? ImeEngine.pairPunctuation(text, !(AppStorage.get<boolean>(ImeState.CHINESE) ?? true))
      : null;
    if (edit === null) {
      ImeSession.commit(text);
      return;
    }
    const sep = edit.indexOf(':');
    const kind = edit.substring(0, sep);
    const rest = edit.substring(sep + 1);
    if (kind === 'insert') {
      const bsep = rest.indexOf(':');
      const back = Math.min(Math.max(parseInt(rest.substring(0, bsep)), 0), 4);
      const pair = rest.substring(bsep + 1);
      PanelController.insertText(pair);
      for (let i = 0; i < back; i++) {
        PanelController.moveCursorLeft();
      }
    } else if (kind === 'skip') {
      PanelController.skipCloser(rest);
    } else {
      ImeSession.commit(text);
    }
  }

  /** 中英文标点映射：中文态输出全角 */
  public static mapPunct(raw: string): string {
    const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
    if (!chinese) {
      return raw === '。' ? '.' : raw;
    }
    if (raw === ',') {
      return '，';
    }
    if (raw === '?') {
      return '？';
    }
    if (raw === '!') {
      return '！';
    }
    return raw;
  }

  /** 候选条上放着补全（电话邮箱、「撤销」；联想词不算，退格直接删词）时先只收起它们，不动输入框 */
  private static dismissOffer(): void {
    if (ImeEngine.ready() && ImeEngine.hasOffer()) {
      ImeSession.applyFrame(ImeEngine.escape());
    }
  }

  /** 退格：组字中缩码，否则删输入框字符。
   *  候选条上放着上屏后的联想词 / 电话邮箱 / 「撤销」这类补全时，先只收起候选条，不动输入框里的字；
   *  再点一次删除才删输入框字符。
   *  组句外刚补完一对时（光标前后正是这一对）连右半边一起删（同安卓）。
   *  长按连发（repeat）：组字中整段一次清空；组字外连删输入框。 */
  public static backspace(repeat: boolean = false): void {
    // 语音输入待上屏时：删除键先撤回语音（不删输入框文字）；撤回后长按也不再连删
    if (ImeSession.withdrawVoice()) {
      return;
    }
    // 长按删除只清组字（拼音等）：组字删完就停，不接着删输入框里已上屏的文本
    if (ImeSession.deleteHoldGuard && !ImeState.hasComposition()) {
      return;
    }
    ImeSession.exitNotice();
    if (!ImeState.hasComposition()) {
      if (ImeEngine.ready() && ImeEngine.hasFollowUps()) {
        ImeSession.applyFrame(ImeEngine.escape());
        return;
      }
      if (ImeEngine.hasOffer()) {
        ImeSession.applyFrame(ImeEngine.escape());
        return;
      }
    }
    if (ImeState.hasComposition()) {
      if (repeat) {
        // 长按删除：整段组字一次清空（同「重输」清拼音），不逐字缩码，也不碰输入框里已上屏的文本；
        // 下一次点按 / 长按才轮到删输入框
        ImeSession.applyFrame(ImeEngine.escape());
        return;
      }
      ImeSession.applyFrame(ImeEngine.backspace(repeat));
      return;
    }
    if (!repeat && ImeEngine.ready()) {
      const pair = ImeEngine.pairBackspace();
      if (pair !== null && pair.length === 2) {
        if (FloatingEditorModel.active()) {
          FloatingEditorModel.deletePair(pair);
        } else {
          PanelController.deletePairIfMatching(pair);
        }
        return;
      }
    }
    if (FloatingEditorModel.active()) {
      FloatingEditorModel.deleteBefore(1);
      return;
    }
    PanelController.deleteForwardThen(1, (): void => {
      ImeSession.scheduleCompletionRefresh();
    });
  }

  /** 空格：组字中上首选，否则上空格 */
  public static space(): void {
    ImeSession.exitNotice();
    if (ImeState.hasComposition()) {
      const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
      if (!chinese) {
        // 英文态空格：敲的字母原样落下再补空格（对齐安卓 Composer），不把字母换成英文候选词。
        // 英文候选只在按 Tab / 方向键选中时才用，空格照给字母，打验证码 / 型号才不被改。
        ImeSession.applyFrame(ImeEngine.enter());
        ImeSession.commit(' ');
        return;
      }
      ImeSession.applyFrame(ImeEngine.space());
      return;
    }
    ImeSession.commit(' ');
  }

  /** 回车：组字中敲的字母原样上屏（注音组句里是键位 ASCII，落下没意义，改上屏首选，同安卓 settle），
   *  否则按输入框的回车类型发送；编辑框里只在正文换行 */
  public static enter(): void {
    ImeSession.exitNotice();
    if (ImeState.hasComposition()) {
      const scheme = AppStorage.get<string>(ImeState.SCHEME) ?? 'pinyin26';
      if (scheme === 'zhuyin' && (AppStorage.get<boolean>(ImeState.CHINESE) ?? true)) {
        ImeSession.selectIndex(0);
        return;
      }
      ImeSession.applyFrame(ImeEngine.enter());
      return;
    }
    if (FloatingEditorModel.active()) {
      FloatingEditorModel.insertNewline();
      return;
    }
    PanelController.sendEnter();
    // 回车换行后补全候选按新光标前文重算（焦点切走时 resetHook 会取消）
    ImeSession.scheduleCompletionRefresh();
  }

  /** 点选候选（index 从 0 起，0 是首选）；拼音没吃完就接着组句 */
  public static selectCandidate(index: number): void {
    ImeSession.applyFrame(ImeEngine.select(index));
  }

  /** 长按气泡里选了译文：上屏第 index 个候选的第 sense 条译文 */
  public static selectTranslation(index: number, sense: number): void {
    ImeSession.applyFrame(ImeEngine.selectTranslation(index, sense));
  }

  /** 长按气泡里选了「删除」：删候选（用户词、学习记录），结果在帧的 notice 里 */
  public static forgetCandidate(index: number): void {
    ImeSession.applyFrame(ImeEngine.forget(index));
  }

  /** 点拼音行把光标挪到第 index 个字之后 */
  public static moveCaret(index: number): void {
    ImeSession.applyFrame(ImeEngine.moveCaret(index));
  }

  /** 键盘上直接滑动挪光标的方向码（同 InputClient.moveCursor：1 上 / 2 下 / 3 左 / 4 右） */
  public static readonly CURSOR_UP: number = 1;
  public static readonly CURSOR_DOWN: number = 2;
  public static readonly CURSOR_LEFT: number = 3;
  public static readonly CURSOR_RIGHT: number = 4;

  /** 键上直接滑动挪光标（长按再滑动才是气泡选字符）；组字中不挪——
   *  组字的拼音只在候选条上，先上屏再挪会插错位置（同安卓：拼音里的光标靠点拼音行挪）。 */
  public static moveCursor(direction: number): void {
    if (ImeState.hasComposition()) {
      return;
    }
    ImeSession.exitNotice();
    if (FloatingEditorModel.active()) {
      FloatingEditorModel.moveCursor(direction);
      return;
    }
    PanelController.moveCursor(direction);
    // 光标挪过之后补全候选按新光标前文重算 / 收起（拖动手势连发，防抖到最后一次）
    ImeSession.scheduleCompletionRefresh();
  }

  /** 展开面板的「全部 / 单字」切换单字模式 */
  public static toggleSingleChars(): void {
    ImeSession.applyFrame(ImeEngine.toggleSingleChars());
  }

  /** 直接上屏（符号 / 表情 / 剪贴板 / 常用语）；未锁定时上屏一个就回键盘 */
  public static commitRaw(text: string): void {
    ImeSession.commit(text);
    ImeSession.leavePanelIfUnlocked();
  }

  /** 上屏并留在面板里（表情面板按原型：上屏后留在面板） */
  public static commitKeep(text: string): void {
    ImeSession.commit(text);
  }

  /** 完整符号面板里点了一个符号：与符号键盘 / 数字键盘同一套候选逻辑——
   *  算式 / 码点模式下数字、运算符交进缓冲区（'=' 选「算式=结果」那条候选）；
   *  其余组字先按中英 / 纯标点规则收尾，再原文上屏；未锁定时上屏一个就回键盘 */
  public static inputPanelSymbol(sym: string): void {
    ImeSession.exitNotice();
    if (ImeState.hasComposition() && ImeState.expression()) {
      if (ImeSession.inputExpressionText(sym)) {
        if (ImeState.hasComposition()) {
          return;
        }
        ImeSession.leavePanelIfUnlocked();
        return;
      }
    }
    if (ImeState.hasComposition()) {
      const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
      if (sym === '@' || !chinese || ImeSession.plainPunctuation) {
        ImeSession.applyFrame(ImeEngine.enter());
      } else {
        ImeSession.selectIndex(0);
      }
    }
    ImeSession.commit(sym);
    ImeSession.leavePanelIfUnlocked();
  }

  /** 符号键盘上的成对键（引号、括号等）：先按候选逻辑收尾 / 交进算式缓冲区，
   *  直通与纯标点输入框不成对、原样上屏；其余上屏一对、光标退中间 */
  public static inputPair(pair: string): void {
    ImeSession.exitNotice();
    if (ImeState.hasComposition() && ImeState.expression()) {
      if (ImeSession.inputExpressionText(pair)) {
        return;
      }
    }
    if (ImeState.hasComposition()) {
      const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
      if (pair === '@' || !chinese || ImeSession.plainPunctuation) {
        ImeSession.applyFrame(ImeEngine.enter());
      } else {
        ImeSession.selectIndex(0);
      }
    }
    if (ImeSession.directInput || ImeSession.plainPunctuation) {
      ImeSession.commit(pair);
      return;
    }
    ImeSession.insertPair(pair);
  }

  /** 符号 / 表情面板未锁定时：上屏一个就回键盘（候选条随键盘露出） */
  private static leavePanelIfUnlocked(): void {
    const mode = ImeState.mode();
    const panelMode = mode === ImeState.MODE_SYMBOL || mode === ImeState.MODE_EMOJI;
    if (!ImeState.hasComposition() && panelMode
      && !(AppStorage.get<boolean>(ImeState.SYMBOL_LOCK) ?? false)) {
      ImeSession.backToPrevMode();
    }
  }

  /** 两次点大写键间隔在这以内算双击（英文态锁定大写）。计时是抬手到抬手，
   *  第二击的按下到抬起也占在窗口里，真机自然双击普遍在 400ms 上下——
   *  安卓的 350ms 太紧，第二击常被判成「隔久了」直接熄灭，这里放宽到 500ms。 */
  private static readonly SHIFT_DOUBLE_TAP_MS: number = 500;
  /** 上次点大写键的时刻（英文态双击判定用） */
  private static lastShiftTap: number = 0;

  /** 大写键：中文态点一下锁定连续大写（字母直接上屏、不进拼音），再点一次解除；
   *  英文态点一下只大写下一个字母（上屏后自动熄掉），双击锁定连续大写，锁定后再点解除。
   *  中文组句中大写另有含义（拼音不收大写），不响应。 */
  public static toggleShift(): void {
    ImeSession.exitNotice();
    const chinese = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
    if (chinese && ImeState.hasComposition()) {
      return;
    }
    const cur = AppStorage.get<number>(ImeState.SHIFT) ?? ImeState.SHIFT_OFF;
    const now = Date.now();
    let next: number;
    if (chinese) {
      next = cur === ImeState.SHIFT_LOCKED ? ImeState.SHIFT_OFF : ImeState.SHIFT_LOCKED;
    } else if (cur === ImeState.SHIFT_OFF) {
      next = ImeState.SHIFT_ONCE;
    } else if (cur === ImeState.SHIFT_ONCE) {
      next = now - ImeSession.lastShiftTap < ImeSession.SHIFT_DOUBLE_TAP_MS
        ? ImeState.SHIFT_LOCKED : ImeState.SHIFT_OFF;
    } else {
      next = ImeState.SHIFT_OFF;
    }
    ImeSession.lastShiftTap = now;
    AppStorage.setOrCreate(ImeState.SHIFT, next);
  }

  /** 出过一个字母：单次的大写熄掉，锁定的留着 */
  private static consumeShift(): void {
    if ((AppStorage.get<number>(ImeState.SHIFT) ?? ImeState.SHIFT_OFF) === ImeState.SHIFT_ONCE) {
      AppStorage.setOrCreate(ImeState.SHIFT, ImeState.SHIFT_OFF);
    }
  }

  /** 中 / 英切换：英文统一 26 键，切回中文时回到原来的中文形态（九宫格方案回九宫格） */
  public static toggleChinese(): void {
    const cur = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
    const next = !cur;
    const mode = ImeState.mode();
    AppStorage.setOrCreate(ImeState.CHINESE, next);
    // 组句中的字母先原样上屏再切（引擎的 reset 只丢组句，落盘交 destroy / inputStop）
    if (ImeState.hasComposition()) {
      ImeSession.applyFrame(ImeEngine.enter());
    }
    ImeState.setCode('');
    // 引擎中英状态必须跟着切：安卓 Composer.applyLanguage() 每次都调 setEnglishMode(!chinese)，
    // 这里漏了就会「界面是中文、引擎还在英文模式」，候选全是英文词 + 中文释义，
    // 要等下次 inputStart 的 syncEngine 才纠正（2026-12-01 修）。
    if (ImeEngine.ready()) {
      ImeSession.applyFrame(ImeEngine.setEnglishMode(!next));
    }
    // 全键盘形态不因中英切换而退出：只更新 PREV_MODE（退出全键盘时回到对应语言的 26 / 九宫格）
    const keepFullKeyboard = mode === ImeState.MODE_FULLKB;
    if (!next) {
      // 记下当前中文键盘形态；数字键盘、面板等临时形态不当成中文形态
      if (mode === ImeState.MODE_NINE || mode === ImeState.MODE_QWERTY) {
        AppStorage.setOrCreate(ImeState.ZH_MODE, mode);
      }
      if (!keepFullKeyboard) {
        AppStorage.setOrCreate(ImeState.MODE, ImeState.MODE_QWERTY);
      }
      AppStorage.setOrCreate(ImeState.PREV_MODE, ImeState.MODE_QWERTY);
      AppStorage.setOrCreate(ImeState.SHIFT, ImeState.SHIFT_OFF);
    } else {
      let back = AppStorage.get<string>(ImeState.ZH_MODE) ?? ImeState.MODE_QWERTY;
      if (back !== ImeState.MODE_NINE && back !== ImeState.MODE_QWERTY) {
        back = ImeState.MODE_QWERTY;
      }
      if (!keepFullKeyboard) {
        AppStorage.setOrCreate(ImeState.MODE, back);
      }
      AppStorage.setOrCreate(ImeState.PREV_MODE, back);
      AppStorage.setOrCreate(ImeState.SHIFT, ImeState.SHIFT_OFF);
    }
    // 系统那边的输入方式跟着切（中文回当前方案，英文切英文子类型）；拨不动时留给扩展补报
    ImeSubtype.reportLanguage(next);
  }

  /** 切换键盘形态（26 键 ↔ 九宫格 ↔ 面板）；面板类形态记下来源便于返回 */
  public static setMode(mode: string): void {
    const cur = ImeState.mode();
    if (cur === mode) {
      return;
    }
    const curIsBase = cur === ImeState.MODE_QWERTY || cur === ImeState.MODE_NINE;
    // 面板的返回目标：基础键盘，或数字九宫格（从它进的列表返回不跳过它）；
    // 26 键符号键盘不作为返回目标——从它进列表时保持 PREV 为其基础键盘
    if (curIsBase || cur === ImeState.MODE_NUMBER) {
      AppStorage.setOrCreate(ImeState.PREV_MODE, cur);
    }
    // 进数字九宫格记住依托的基础键盘；只有基础键盘切换才覆盖 PREV，
    // 否则数字键盘自己的「返回」退不回进它之前的九宫格 / 26 键
    if (mode === ImeState.MODE_NUMBER && curIsBase) {
      AppStorage.setOrCreate(ImeState.PAD_BASE, cur);
    }
    if (mode === ImeState.MODE_QWERTY || mode === ImeState.MODE_NINE) {
      AppStorage.setOrCreate(ImeState.PREV_MODE, mode);
    }
    AppStorage.setOrCreate(ImeState.MODE, mode);
    AppStorage.setOrCreate(ImeState.CLIP_OPEN, -1);
    // 只有「键位形态之间」真的换了才动引擎的九键开关（26 键 ⇄ 九宫格 ⇄ 数字九宫格）。
    // 展开 / 符号 / 剪贴板这类面板形态不动键位，不能顺手下发——nineSynced 未知时那一帧
    // 是真操作，会按「方案切换」把正在组的拼音原样上屏、候选清空（第一次点「更多」列表空白就是它）
    if (ImeSession.isLayoutMode(cur) && ImeSession.isLayoutMode(mode)
      && (cur === ImeState.MODE_NINE) !== (mode === ImeState.MODE_NINE)) {
      ImeSession.syncNineKey();
    }
    PanelController.applyKeyboardScale();
  }

  /** 会决定键位的形态：26 键 / 九宫格 / 数字九宫格；其余都是不动键位的覆盖面板 */
  private static isLayoutMode(mode: string): boolean {
    return mode === ImeState.MODE_QWERTY || mode === ImeState.MODE_NINE
      || mode === ImeState.MODE_NUMBER;
  }

  /** 面板返回键：回进入前的键盘形态 */
  public static backToPrevMode(): void {
    const cur = ImeState.mode();
    let prev = AppStorage.get<string>(ImeState.PREV_MODE) ?? ImeState.MODE_QWERTY;
    // 26 键符号键盘不作为面板的返回目标（跳过回 26 键）；数字九宫格要保留
    if (prev !== ImeState.MODE_QWERTY && prev !== ImeState.MODE_NINE
      && prev !== ImeState.MODE_NUMBER) {
      prev = ImeState.MODE_QWERTY;
    }
    AppStorage.setOrCreate(ImeState.MODE, prev);
    // 退回数字九宫格后，它下一次「返回」回它依托的基础键盘，
    // 避免 PREV 还停在自己身上、再按返回出不去
    if (prev === ImeState.MODE_NUMBER) {
      AppStorage.setOrCreate(ImeState.PREV_MODE,
        AppStorage.get<string>(ImeState.PAD_BASE) ?? ImeState.MODE_QWERTY);
    }
    AppStorage.setOrCreate(ImeState.CLIP_OPEN, -1);
    // 同 setMode：两类键位形态之间才下发九键帧，面板 ⇄ 键盘别把组句上屏掉
    if (ImeSession.isLayoutMode(cur) && ImeSession.isLayoutMode(prev)
      && (cur === ImeState.MODE_NINE) !== (prev === ImeState.MODE_NINE)) {
      ImeSession.syncNineKey();
    }
    PanelController.applyKeyboardScale();
  }

  /** 切换键盘（26 键 ↔ 九宫格） */
  public static switchKeyboard(): void {
    const cur = ImeState.mode();
    const next = cur === ImeState.MODE_NINE ? ImeState.MODE_QWERTY : ImeState.MODE_NINE;
    AppStorage.setOrCreate(ImeState.MODE, next);
    AppStorage.setOrCreate(ImeState.PREV_MODE, next);
    // 中文态下的形态切换要记住并落盘，切回中文、重启、收起重开都回这里
    if (AppStorage.get<boolean>(ImeState.CHINESE) ?? true) {
      AppStorage.setOrCreate(ImeState.ZH_MODE, next);
      ImePrefs.setZhMode(next);
    }
    ImeSession.syncNineKey();
    PanelController.applyKeyboardScale();
  }

  /** 收起键盘：回用户选的键盘布局并通知框架；组句丢掉 */
  public static collapse(): void {
    // 编辑框开着时收起：丢弃缓冲、关编辑层、恢复统计，别把组字带上屏（同安卓 closeEditor + abandon）
    if (FloatingEditorModel.active()) {
      ImeSession.hideEditor();
    }
    const base = ImeState.baseMode();
    AppStorage.setOrCreate(ImeState.MODE, base);
    AppStorage.setOrCreate(ImeState.PREV_MODE, base);
    // 形态变了引擎还没被告知：置回未知，下一次 syncEngine 强制下发
    ImeSession.nineSynced = null;
    ImeSession.applyFrame(ImeEngine.reset());
    ImeState.setCode('');
    PanelController.hidePanel();
  }

  /** 打开符号面板并定位分类：算式 / 码点模式下保留组句（面板里的数字、运算符继续交进缓冲区），
   *  其余组字先顶首选上屏 */
  public static openSymbol(cat: number): void {
    if (ImeState.hasComposition() && !ImeState.expression()) {
      ImeSession.selectIndex(0);
    }
    AppStorage.setOrCreate(ImeState.SYMBOL_CAT, cat);
    ImeSession.setMode(ImeState.MODE_SYMBOL);
  }

  /** 进 26 键符号键盘（「符」键）；里面的「更多」再进完整符号面板。
   *  算式 / 码点模式下保留组句（里面的数字、运算符要继续交进缓冲区），其余组字先顶首选 */
  public static openSymbolPad(): void {
    if (ImeState.hasComposition() && !ImeState.expression()) {
      ImeSession.selectIndex(0);
    }
    ImeSession.setMode(ImeState.MODE_SYMBOL_PAD);
  }

  /** 进数字九宫格（「123」键）；返回键回进入前的键盘形态。
   *  算式 / 码点模式下保留组句（v1+2 要在这里敲数字和运算符），其余组字先顶首选 */
  public static openNumberPad(): void {
    if (ImeState.hasComposition() && !ImeState.expression()) {
      ImeSession.selectIndex(0);
    }
    ImeSession.setMode(ImeState.MODE_NUMBER);
  }

  /** 打开表情面板（可指定 Emoji / 颜文字） */
  public static openEmoji(tab: number): void {
    AppStorage.setOrCreate(ImeState.EMOJI_TAB, tab);
    ImeSession.setMode(ImeState.MODE_EMOJI);
  }

  /** 打开剪贴板并重读历史（复制 / 剪切由 ClipboardWatcher 在输入框里实时记，不在这里读系统剪贴板） */
  public static openClipboard(tab: number): void {
    AppStorage.setOrCreate(ImeState.CLIP_TAB, tab);
    ImeSession.setMode(ImeState.MODE_CLIPBOARD);
    if (tab === 0) {
      ClipboardStore.reload();
    } else {
      PhraseStore.reload();
    }
  }

  /** 打开功能面板 */
  public static openFunctions(tab: number): void {
    AppStorage.setOrCreate(ImeState.FN_TAB, tab);
    ImeSession.setMode(ImeState.MODE_FUNCTIONS);
  }

  /** 打开编辑面板（光标 / 选择 / 复制粘贴，参考简单输入法编辑页）；组字先清掉——
   *  编辑面板操作的是输入框文本，拼音组字不在输入框里，留着只会挡住光标移动 */
  public static openEdit(): void {
    if (ImeState.hasComposition() && ImeEngine.ready()) {
      ImeSession.applyFrame(ImeEngine.escape());
    }
    ImeSession.setMode(ImeState.MODE_EDIT);
  }

  /** 打开全键盘工具页（按鸿蒙 PC 笔记本键盘布局复刻）；组字先清掉——
   *  这页的字母数字标点直接原样上屏，不过拼音引擎 */
  public static openFullKeyboard(): void {
    if (ImeState.hasComposition() && ImeEngine.ready()) {
      ImeSession.applyFrame(ImeEngine.escape());
    }
    ImeSession.setMode(ImeState.MODE_FULLKB);
  }

  /** 打开输入方式 */
  public static openPicker(): void {
    ImeSession.setMode(ImeState.MODE_PICKER);
  }

  /** 打开键盘面板里的设置（不依赖主应用；导入词库只有主应用能做） */
  public static openSettings(): void {
    ImeSession.setMode(ImeState.MODE_SETTINGS);
  }

  /** 语音入口（工具栏 / 底部话筒，M6）：配好识别服务（或本地模型还在后台加载）进语音面板，没配走提示条 */
  public static openVoice(): void {
    if (ImeEngine.voiceAvailable() || ImeEngine.voiceLoading()) {
      ImeSession.setMode(ImeState.MODE_VOICE);
    } else {
      ImeSession.setMode(ImeState.MODE_VOICE_NOTICE);
    }
  }

  /** 语音识别出的一段文字上屏（VoicePanel 发送）；直通输入框不进引擎、原样上屏 */
  public static commitVoiceText(text: string): void {
    if (ImeSession.directInput || !ImeEngine.ready()) {
      ImeSession.commit(text);
      return;
    }
    ImeSession.applyFrame(ImeEngine.commitVoice(text));
  }

  /** 删除键按下时登记：这次按住开始时有没有组字（长按只删组字，删完不碰已上屏文本） */
  public static beginDeleteHold(): void {
    ImeSession.deleteHoldGuard = ImeState.hasComposition();
  }

  /** 删除键抬手 / 取消：解除长按组字保护 */
  public static endDeleteHold(): void {
    ImeSession.deleteHoldGuard = false;
  }

  /** 有语音输入待上屏（正在录或收尾等最终结果） */
  public static voicePending(): boolean {
    return Recorder.pending();
  }

  /**
   * 撤回进行中的语音输入：丢掉当前待上屏内容、不删输入框已有文字；
   * 停在当前界面（语音面板留在面板里，长按空格的临时层收起）。
   * 没有语音待上屏返回 false（调用方继续按普通删除处理）。
   */
  public static withdrawVoice(): boolean {
    if (!Recorder.pending()) {
      return false;
    }
    Recorder.cancel();
    ImeSession.hideHoldVoice();
    return true;
  }

  /** 隐藏长按空格临时语音层 */
  private static hideHoldVoice(): void {
    AppStorage.setOrCreate(ImeState.VOICE_HOLD_ACTIVE, false);
    AppStorage.setOrCreate(ImeState.VOICE_HOLD_CANCEL, false);
    AppStorage.setOrCreate(ImeState.VOICE_HOLD_TEXT, '');
  }

  /**
   * 长按空格进入临时语音模式：开始录音但不切面板（键盘保持挂载，手指移动/抬起还归空格键处理）。
   * 实时结果写 AppStorage 的 VOICE_HOLD_TEXT；松手后由 finishHoldVoice 收尾并在最终结果回来时上屏。
   */
  public static startHoldVoice(): void {
    if (!ImeEngine.voiceAvailable()) {
      return;
    }
    AppStorage.setOrCreate(ImeState.VOICE_HOLD_ACTIVE, true);
    AppStorage.setOrCreate(ImeState.VOICE_HOLD_CANCEL, false);
    AppStorage.setOrCreate(ImeState.VOICE_HOLD_TEXT, '');
    Recorder.start((kind: string, text: string): void => {
      if (kind === 'partial') {
        if (AppStorage.get<boolean>(ImeState.VOICE_HOLD_ACTIVE) === true) {
          AppStorage.setOrCreate(ImeState.VOICE_HOLD_TEXT, text);
        }
      } else if (kind === 'final') {
        ImeSession.hideHoldVoice();
        if (text.length > 0) {
          ImeSession.commitVoiceText(text);
        }
      } else {
        ImeSession.hideHoldVoice();
      }
    }).then((ok: boolean): void => {
      if (!ok) {
        ImeSession.hideHoldVoice();
      }
    });
  }

  /** 按住空格时滑动：true 是选到「撤回输入」区（松手撤销这段语音） */
  public static setHoldVoiceCancel(cancel: boolean): void {
    if (AppStorage.get<boolean>(ImeState.VOICE_HOLD_ACTIVE) === true) {
      AppStorage.setOrCreate(ImeState.VOICE_HOLD_CANCEL, cancel);
    }
  }

  /** 松开空格（非撤回区）：隐藏临时语音层、停录收尾，最终结果回来上屏（键盘立刻恢复） */
  public static finishHoldVoice(): void {
    ImeSession.hideHoldVoice();
    Recorder.finish();
  }

  /** 松在撤回区：丢掉这段录音不上屏 */
  public static cancelHoldVoice(): void {
    ImeSession.hideHoldVoice();
    Recorder.cancel();
  }

  /** 打开定制工具栏 */
  public static openToolbarTune(): void {
    ImeSession.setMode(ImeState.MODE_TOOLBAR_TUNE);
  }

  /** 打开键盘高度调节 */
  public static openResize(): void {
    ImeSession.setMode(ImeState.MODE_RESIZE);
  }

  /** 进出手写（开源鸿蒙底栏右键、K22–K24 三处入口）：键盘区整块换书写区，退出回原键盘形态 */
  public static toggleHandwrite(): void {
    if (ImeState.mode() === ImeState.MODE_HANDWRITE) {
      ImeSession.handwriteReset();
      ImeSession.backToPrevMode();
    } else {
      ImeSession.handwritePrepare();
      ImeSession.setMode(ImeState.MODE_HANDWRITE);
    }
  }

  // ---------- 手写（K21，模型 ochwpro 随包） ----------

  /** 模型装过了：进面板第一次同步加载（3MB 权重 + 建图），之后直接查可用性 */
  private static handwritePrepared: boolean = false;

  /** 进手写面板时调：返回模型可用性；失败时面板提示「模型未就绪」，入口不灰 */
  public static handwritePrepare(): boolean {
    if (!ImeEngine.ready()) {
      return false;
    }
    if (ImeSession.handwritePrepared) {
      return true;
    }
    ImeSession.handwritePrepared = ImeEngine.handwriteLoad();
    return ImeSession.handwritePrepared;
  }

  /** 抬笔后的累计笔迹交识别：候选走帧回壳，候选条照常画 */
  public static handwriteRecognize(strokes: number[][][]): void {
    if (ImeEngine.ready()) {
      ImeSession.applyFrame(ImeEngine.handwriteRecognize(strokes));
    }
  }

  /** 重输 / 回键盘：收掉手写候选（笔迹由面板自己清） */
  public static handwriteReset(): void {
    if (ImeEngine.ready()) {
      ImeSession.applyFrame(ImeEngine.handwriteClear());
    }
  }

  /** 打开滑动选词（对剪贴板里的一段文字） */
  public static openPieces(text: string): void {
    AppStorage.setOrCreate(ImeState.PIECE_TEXT, text);
    ImeSession.setMode(ImeState.MODE_PIECES);
  }

  /**
   * 悬浮编辑框（对齐安卓 PhraseEditor / FloatingEditor）：编辑剪贴板或常用语时浮在完整键盘上方，
   * 键盘照常打字，字经本类各上屏出口重定向进编辑缓冲；完成写回并回原页签。
   */

  /** 进编辑框前 / 切字段时：丢掉正在组的字（同安卓 composer.abandon，不上屏），大写复位 */
  private static prepareEditor(): void {
    ImeEngine.reset();
    ImeState.setCode('');
    StripRenderer.clear();
    AppStorage.setOrCreate(ImeState.SHIFT, ImeState.SHIFT_OFF);
  }

  /** 编辑框下面露出的键盘页（收起剪贴板面板后回到的键盘形态，同安卓 closePanel） */
  private static editorBasePage(): string {
    const prev = AppStorage.get<string>(ImeState.PREV_MODE) ?? ImeState.baseMode();
    if (prev === ImeState.MODE_QWERTY || prev === ImeState.MODE_NINE
      || prev === ImeState.MODE_NUMBER || prev === ImeState.MODE_SYMBOL_PAD) {
      return prev;
    }
    return ImeState.baseMode();
  }

  /** 打开悬浮编辑框：先置开再切回键盘页（同安卓 closePanel + showEditor，高度一起加 EDITOR_AREA_VP） */
  private static showEditor(): void {
    AppStorage.setOrCreate(ImeState.EDIT_OPEN, true);
    ImeSession.setMode(ImeSession.editorBasePage());
    // setMode 在 MODE 恰好已是键盘形态时会提前返回：这里补一次重设高度，确保编辑框那块一定加上
    PanelController.applyKeyboardScale();
    ImeSession.setMetered(false);
  }

  /** 收起悬浮编辑框：清缓冲、关编辑层、恢复输入统计（同安卓 closeEditor）；
   *  面板高度立即回退（即使 MODE 已是剪贴板面板不会走 setMode 的 resize） */
  private static hideEditor(): void {
    FloatingEditorModel.clear();
    ImeSession.prepareEditor();
    AppStorage.setOrCreate(ImeState.EDIT_OPEN, false);
    ImeSession.setMetered(true);
    PanelController.applyKeyboardScale();
  }

  /** 编辑剪贴板的一条：只有正文，完成后写回并回剪贴板页签（同安卓 editClip） */
  public static editClip(index: number, text: string): void {
    ImeSession.prepareEditor();
    FloatingEditorModel.openClip(index, text);
    ImeSession.showEditor();
  }

  /** 编辑 / 新增常用语：正文 + 输入码 + 分组，完成后写回并回常用语页签（同安卓 editPhrase） */
  public static editPhrase(index: number, text: string, code: string, group: string): void {
    ImeSession.prepareEditor();
    FloatingEditorModel.openPhrase(index, text, code, group, FloatingEditorModel.phraseGroups());
    ImeSession.showEditor();
  }

  /** 打开添加常用语；从剪贴板记录进来时带原文，用户确认后再存（可填输入码）；
   *  group 是当前选中的分组（同安卓 editPhrase(null, selectedGroup)） */
  public static openPhraseEditor(draft: string = '', group: string = ''): void {
    ImeSession.editPhrase(-1, draft, '', group);
  }

  /** 编辑框「完成」：按类型写回存储，收起编辑框并回原页签（同安卓 onDone） */
  public static finishEditor(): void {
    if (!FloatingEditorModel.active()) {
      return;
    }
    const text = FloatingEditorModel.textValue();
    const index = FloatingEditorModel.entryIndex();
    if (FloatingEditorModel.isClip()) {
      ClipboardStore.edit(index, FloatingEditorModel.fromText(), text);
      AppStorage.setOrCreate(ImeState.CLIP_TAB, 0);
    } else {
      const code = FloatingEditorModel.codeValue();
      const group = FloatingEditorModel.chosenGroup();
      // 加 / 改完停在这条所在的分组（同安卓 lastGroup 跟着写完的分组走）
      AppStorage.setOrCreate(ImeState.PHRASE_GROUP, group);
      if (index < 0) {
        PhraseStore.add(text, code, group);
      } else {
        PhraseStore.update(index, text, code, group);
      }
      AppStorage.setOrCreate(ImeState.CLIP_TAB, 1);
    }
    AppStorage.setOrCreate(ImeState.CLIP_OPEN, -1);
    ImeSession.hideEditor();
    ImeSession.setMode(ImeState.MODE_CLIPBOARD);
  }

  /** 编辑框收起：不写回，直接回原页签（同安卓 onCancel） */
  public static cancelEditor(): void {
    if (!FloatingEditorModel.active()) {
      return;
    }
    AppStorage.setOrCreate(ImeState.CLIP_TAB, FloatingEditorModel.isClip() ? 0 : 1);
    AppStorage.setOrCreate(ImeState.CLIP_OPEN, -1);
    ImeSession.hideEditor();
    ImeSession.setMode(ImeState.MODE_CLIPBOARD);
  }

  /** 切打字字段（点正文 / 输入码 / 分组）：先收掉正在组的字落到旧字段，再切；
   *  焦点在输入码与别处之间切换时 abandon 并让键盘切英文全键盘 / 回拼音（同安卓 focus + onFocusCode） */
  public static focusField(field: string): void {
    if (!FloatingEditorModel.active() || FloatingEditorModel.field() === field) {
      return;
    }
    const wasCode = FloatingEditorModel.lettersOnly();
    if (ImeState.hasComposition()) {
      ImeSession.applyFrame(ImeEngine.enter());
    }
    FloatingEditorModel.setField(field);
    const isCode = field === ImeState.EDIT_FIELD_CODE;
    if (wasCode !== isCode) {
      ImeSession.prepareEditor();
    }
  }

  /**
   * 切换输入方案（输入方式面板 K14 与 A3 输入页）：方案持久化并同步进引擎。
   * `report` 关着时不回拨系统子类型——那是系统选过来的，拨回去就是回声。
   */
  public static selectScheme(id: string, report: boolean = true): void {
    ImePrefs.setScheme(id);
    // 英文方案切英文态，其余方案回中文态
    const english = id === 'english26';
    if ((AppStorage.get<boolean>(ImeState.CHINESE) ?? true) !== !english) {
      AppStorage.setOrCreate(ImeState.CHINESE, !english);
      if (ImeEngine.ready()) {
        ImeSession.applyFrame(ImeEngine.setEnglishMode(english));
      }
    }
    ImeSession.applyScheme(id);
    ShuangpinKeys.refresh();
    const mode = id === 'pinyin9' ? ImeState.MODE_NINE : ImeState.MODE_QWERTY;
    AppStorage.setOrCreate(ImeState.MODE, mode);
    AppStorage.setOrCreate(ImeState.PREV_MODE, mode);
    // 布局跟着方案落盘：九键方案重启后还是九宫格
    ImePrefs.setZhMode(mode);
    if (AppStorage.get<boolean>(ImeState.CHINESE) ?? true) {
      AppStorage.setOrCreate(ImeState.ZH_MODE, mode);
    }
    ImeSession.syncNineKey();
    PanelController.applyKeyboardScale();
    if (report) {
      ImeSubtype.report(id);
    }
  }

  /**
   * 系统设置里选了一个输入方式（子类型）：落成方案。已经是它就不重放——
   * 重放一次方案切换会把正在组的句子原样上屏、候选清空。
   * 英文那条只切中英（同中英键），不动用户选的中文方案。
   */
  public static applySubtype(id: string): void {
    const chinese = ImeSubtype.chineseOf(id);
    if (chinese === undefined) {
      return;
    }
    const scheme = ImeSubtype.schemeOf(id);
    if (scheme.length > 0 && scheme !== ImePrefs.scheme()) {
      ImeSession.selectScheme(scheme, false);
      return;
    }
    const chineseNow = AppStorage.get<boolean>(ImeState.CHINESE) ?? true;
    if (chinese !== chineseNow) {
      ImeSession.toggleChinese();
    }
  }

  /** 键盘高度缩放（0.8–1.3），并让面板跟着改高；持久化 */
  public static setKeyboardScale(scale: number): void {
    const v = Math.min(1.3, Math.max(0.8, scale));
    ImePrefs.setKeyboardScale(v);
    PanelController.applyKeyboardScale();
  }

  /** 工具开关（繁体 / 左手 / 震动 / 气泡 / 开源鸿蒙适配 / 保留中文）：写盘并接引擎 */
  public static toggleBool(key: string): void {
    const next = ImePrefs.toggleFlag(key);
    if (key === ImeState.TRAD) {
      ImeSession.applyFrame(ImeEngine.setTraditional(next));
    }
    if (key === ImeState.FULL_FIT) {
      // 底栏出现 / 消失要连着面板高度与键盘扣高一起变
      void PanelController.refreshSystemBottom(true);
      PanelController.applyKeyboardScale();
    }
    if (key === ImeState.STATUS_BAR) {
      // 桌面常驻状态栏开关：立即显隐，不等下次会话
      PanelController.syncStatusBar();
    }
  }

  /** 开源鸿蒙适配开关（设置页直接设值，不翻转）：底栏出现 / 消失连着面板高度一起变 */
  public static setFullFit(on: boolean): void {
    ImePrefs.toggleFlagTo(ImeState.FULL_FIT, on);
    void PanelController.refreshSystemBottom(true);
    PanelController.applyKeyboardScale();
  }

  /** 桌面常驻状态栏开关（设置页直接设值）：写盘并立即显隐 */
  public static setStatusBar(on: boolean): void {
    ImePrefs.toggleFlagTo(ImeState.STATUS_BAR, on);
    PanelController.syncStatusBar();
  }

  /** 监听物理键盘开关（设置页直接设值）：写盘并重新判定实体键盘状态，
   *  面板在桌面候选窗与软键盘之间立刻切换（关掉时按键全部冒泡给应用）。 */
  public static setPhysicalKeys(on: boolean): void {
    ImePrefs.setPhysKeys(on);
    void PhysicalDevice.refresh();
  }

  /** 中文标点全角开关：写盘 + 刷键面 + 同步引擎 punctuate 选项，状态栏与设置页共用 */
  public static setFullWidthPunctuation(on: boolean): void {
    ImePrefs.setFullWidthPunctuation(on);
    ImeSession.applyOptions();
  }

  /** 悬浮键盘开关（工具栏「悬浮」）：面板切成可拖动的悬浮窗，再点一次回固定键盘 */
  public static toggleFloat(): void {
    PanelController.setFloating(!(AppStorage.get<boolean>(ImeState.KB_FLOAT) ?? false));
  }

  /** 九宫格靠边：宽屏留白的那一侧双击切换（默认靠左），写盘并轻震一下 */
  public static setNineSide(side: string): void {
    const next = side === 'right' ? 'right' : 'left';
    if ((AppStorage.get<string>(ImeState.NINE_SIDE) ?? 'left') === next) {
      return;
    }
    ImePrefs.setNineSide(next);
    KeyFeedback.tap(false);
  }

  // ---------- 工具栏 ----------

  public static addTool(id: string): void {
    const list = (AppStorage.get<string[]>(ImeState.TOOLS) ?? []).slice();
    if (list.indexOf(id) >= 0) {
      return;
    }
    list.push(id);
    ImePrefs.setTools(list);
  }

  public static removeTool(id: string): void {
    const list = (AppStorage.get<string[]>(ImeState.TOOLS) ?? [])
      .filter((t: string): boolean => t !== id);
    ImePrefs.setTools(list);
  }

  public static resetTools(): void {
    ImePrefs.setTools(ImeState.DEFAULT_TOOLS.slice());
  }

  // ---------- 剪贴板（历史落盘见 ClipboardStore，M4 接） ----------

  /**
   * 工具栏「安全粘贴」：PasteButton 授权成功后才走到这里，读系统剪贴板入历史并上屏。
   * 空剪贴板或读取失败退回历史里最近一条（同简单输入法工具栏）。
   */
  public static safePaste(): void {
    if (!PanelController.fullAccess()) {
      ImeSession.pasteLastClip();
      return;
    }
    try {
      pasteboard.getSystemPasteboard().getData().then((data: pasteboard.PasteData): void => {
        let text = '';
        try {
          text = data.getPrimaryText() ?? '';
        } catch (err) {
          text = '';
        }
        if (text.length > 0) {
          ImeSession.addClip(text);
          ImeSession.commitRaw(text);
        } else {
          ImeSession.pasteLastClip();
        }
      }).catch((): void => {
        ImeSession.pasteLastClip();
      });
    } catch (err) {
      ImeSession.pasteLastClip();
    }
  }

  /** 剪贴板读不到时退回历史里最近一条 */
  public static pasteLastClip(): void {
    const clips = ImeState.clips();
    if (clips.length > 0 && clips[0].text.length > 0) {
      ImeSession.commitRaw(clips[0].text);
    }
  }

  /** 加入一条剪贴板记录（同文置顶；落盘在 ClipboardStore） */
  public static addClip(text: string): void {
    ClipboardWatcher.noteOwnAdd(text);
    ClipboardStore.add(text);
  }

  public static removeClip(index: number): void {
    ClipboardStore.remove(index);
    AppStorage.setOrCreate(ImeState.CLIP_OPEN, -1);
  }

  public static clearClips(): void {
    ClipboardStore.clear();
  }

  /** 整条写回系统剪贴板（复制按钮） */
  public static copyToPasteboard(text: string): void {
    // 自己写剪贴板会触发系统 update 通知：别把这次当成用户复制又记一条
    ClipboardWatcher.suppressOwnWrite();
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data).catch((): void => {
      });
    } catch (err) {
    }
  }

  // ---------- 常用语（落盘在 PhraseStore，带输入码的短语重挂进引擎） ----------

  public static addPhrase(text: string, code: string): void {
    const body = text.trim();
    if (body.length === 0) {
      return;
    }
    PhraseStore.add(body, code.trim().toLowerCase(), PhraseStore.rules().group);
  }

  public static removePhrase(index: number): void {
    PhraseStore.remove(index);
    // 删掉后列表下标会前移，展开的卡片收起（同安卓 reloadPhrases → collapse）
    AppStorage.setOrCreate(ImeState.CLIP_OPEN, -1);
  }

  /** 常用语「移至首位」：挪到最前并收起展开的操作行（同安卓 phraseToTop + collapse） */
  public static topPhrase(index: number): void {
    PhraseStore.top(index);
    AppStorage.setOrCreate(ImeState.CLIP_OPEN, -1);
  }

  /** 当前面板是不是桌面候选窗形态：物理键盘连着、且用户没从状态栏临时切到软键盘。
   *  软键盘临时态（SOFT_KB_FORCED）画的是键盘与候选条，帧必须走 StripRenderer，
   *  否则只刷了看不见的桌面浮层，候选条没有位图、看着就是「打不出字」。 */
  private static desktopView(): boolean {
    return (AppStorage.get<boolean>(ImeState.PHYS_KB) ?? false)
      && !(AppStorage.get<boolean>(ImeState.SOFT_KB_FORCED) ?? false);
  }

  /** 面板在桌面候选窗 / 虚拟键盘之间切换后，用引擎里现成的组句状态重画对应的候选视图。
   *  切换本身没有新按键帧，不补这一次的话：桌面切虚拟时候选条没位图（有组字却看不到候选），
   *  虚拟切回桌面时桌面候选窗只留着旧快照。 */
  public static refreshSurface(): void {
    const composing = ImeState.hasComposition()
      || (AppStorage.get<boolean>(ImeState.HAS_CANDIDATES) ?? false);
    if (!composing || ImeEngine.handle === 0) {
      return;
    }
    if (ImeSession.desktopView()) {
      DesktopRenderer.update();
      PanelController.syncDesktopSize();
    } else {
      StripRenderer.resetHighlight();
      StripRenderer.update();
    }
  }

  /** 把 Core 的一帧翻译成壳的动作：先上屏（replace 是先删光标前几个字符），再写界面状态与位图；
   *  编辑框开着时替换与上屏落进编辑缓冲，不进外部输入框。
   *  fromCompletion 为 true 表示这帧是光标前文补全（邮箱 / 算式）的候选，不是真实按键帧 */
  private static applyFrame(frame: NativeFrame | null, fromCompletion: boolean = false): void {
    if (frame === null) {
      return;
    }
    if (!fromCompletion) {
      // 真实按键 / 同步帧会改写候选条：作废还没回来的补全查询，别让旧结果覆盖新状态
      ImeSession.cancelCompletionRefresh();
    }
    if (FloatingEditorModel.active()) {
      FloatingEditorModel.applyCommit(frame.replace, frame.commit);
    } else if (frame.replace > 0) {
      // 先删后插（补全候选把光标前的算式替换成结果）：等删除落定再上屏，别让两条异步调用乱序
      const commitText = frame.commit;
      PanelController.deleteForwardThen(frame.replace, (): void => {
        if (commitText.length > 0) {
          PanelController.insertText(commitText);
        }
      });
    } else if (frame.commit.length > 0) {
      PanelController.insertText(frame.commit);
    }
    ImeState.applyFrame(frame);
    // 上屏后防抖刷新给主应用的状态快照：首页 / 输入统计用键盘时不用切页也能看到新数字
    if (frame.commit.length > 0 && ImeEngine.extension && !ImeSession.desktopRevealMuted
      && !FloatingEditorModel.active()) {
      ImeDataSync.publishStateSoon();
    }
    ImeSession.completing = frame.preedit.length === 0 && frame.candidates.length > 0;
    if (ImeSession.desktopView()) {
      // 桌面形态（M7.2）：候选窗浮层刷位图、面板贴新尺寸；候选条位图不用
      DesktopRenderer.update();
      PanelController.syncDesktopSize();
      // 显隐由内容统一驱动：有组字或候选就显示，都空了就自己收起。
      // 会话起始的同步帧不点亮（mute），真实按键帧照常——修「没输入就出现 / 消失后出不来」
      if (!ImeSession.desktopRevealMuted) {
        const reveal = ImeState.hasComposition()
          || (AppStorage.get<boolean>(ImeState.HAS_CANDIDATES) ?? false);
        PanelController.ensureDesktopVisible(reveal);
      }
    } else {
      // 新一帧的高亮回到首选（0）：位图重画时首选套品牌浅底
      StripRenderer.resetHighlight();
      StripRenderer.update();
    }
  }

  /** 上屏并收尾：组字串、候选清空（面板与英文态直上用，不经引擎）；编辑框开着时落进编辑缓冲 */
  private static commit(text: string): void {
    if (FloatingEditorModel.active()) {
      FloatingEditorModel.insert(text);
    } else {
      PanelController.insertTextThen(text, (): void => {
        ImeSession.scheduleCompletionRefresh();
      });
    }
    ImeState.setCode('');
    StripRenderer.clear();
  }

  // ---------- 上屏后补全（邮箱域名 / 算式结果；同安卓 Composer.refreshCompletions） ----------

  /** 上屏 / 删字后安排一次补全刷新（防抖；期间又有新动作就作废重排） */
  private static scheduleCompletionRefresh(): void {
    if (ImeSession.completionTimer !== -1) {
      clearTimeout(ImeSession.completionTimer);
    }
    const gen = ++ImeSession.completionGen;
    ImeSession.completionTimer = setTimeout((): void => {
      ImeSession.completionTimer = -1;
      if (gen !== ImeSession.completionGen) {
        return;
      }
      void ImeSession.refreshCompletions(gen);
    }, ImeSession.COMPLETION_DELAY_MS);
  }

  /** 作废待执行的补全刷新（真实按键帧 / 会话复位 / 换输入框时调） */
  private static cancelCompletionRefresh(): void {
    ImeSession.completionGen++;
    if (ImeSession.completionTimer !== -1) {
      clearTimeout(ImeSession.completionTimer);
      ImeSession.completionTimer = -1;
    }
  }

  /**
   * 按光标前文向引擎要补全候选：邮箱域名（刚敲完 '@' 或在域名里继续敲）、算式结果（光标前是数字 / ')' / '='）。
   * 与安卓一致：组字中 / 编辑框里 / 私密输入框不补全；补全候选只在候选条展示，不碰输入框文本。
   */
  private static async refreshCompletions(gen: number): Promise<void> {
    if (!ImeEngine.ready() || ImeState.hasComposition()) {
      return;
    }
    if (FloatingEditorModel.active() || ImeSession.privateInput) {
      return;
    }
    const before = await PanelController.getTextBeforeCursor(ImeSession.COMPLETION_CONTEXT);
    if (gen !== ImeSession.completionGen || ImeState.hasComposition()) {
      return;
    }
    if (!ImeSession.completing) {
      const last = before.length > 0 ? before.charCodeAt(before.length - 1) : 0;
      const mayCalc = last !== 0 && ImeEngine.mayEndCalculation(last);
      if (before.indexOf('@') < 0 && !mayCalc) {
        return;
      }
    }
    const frame = ImeEngine.complete(before);
    if (frame === null || gen !== ImeSession.completionGen || ImeState.hasComposition()) {
      return;
    }
    const has = frame.candidates.length > 0;
    if (!has && !ImeSession.completing) {
      return;
    }
    ImeSession.completing = has;
    ImeSession.applyFrame(frame, true);
  }
}
