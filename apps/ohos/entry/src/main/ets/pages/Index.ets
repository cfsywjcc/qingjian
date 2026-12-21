/**
 * 设置应用入口（原型 A1 首页 / A2 设置主页 / A7 生词本）：三 tab + 二级页。
 * 三个 tab 共用一份 AppStorage 状态，键盘相关的开关与输入法面板同一份数据，
 * 改动即时反映到软键盘上。数据全从内核 store 出口读（统计 / 生词本 / 词库），
 * 二级页（A3–A10、语音识别、隐私政策）经 SettingsNav 承载，与键盘面板里的设置同一套组件。
 * 试打框可直接验证输入法。
 */
import { abilityAccessCtrl, bundleManager, common, Context, Want } from '@kit.AbilityKit';
import { inputMethod } from '@kit.IMEKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { ImeSession } from '../inputmethod/model/ImeSession';
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { ImeTransfer } from '../inputmethod/model/ImeTransfer';
import { ImeShare } from '../inputmethod/model/ImeShare';
import { ImeEngine } from '../inputmethod/model/ImeEngine';
import { ImeState } from '../inputmethod/model/ImeState';
import { DeviceKind } from '../inputmethod/model/DeviceKind';
import { SettingsNav } from '../settings/SettingsNav';
import { VocabView } from '../settings/VocabView';
import { PrivacyPolicyView } from '../settings/PrivacyPage';
import { SetGroup, SetGroupTitle } from '../settings/SettingsUI';

/** 记录是否已经用系统授权框申请过麦克风权限：之后每次点击改用设置弹窗，保证每次都能弹出授权界面 */
PersistentStorage.persistProp('qingjianMicAsked', false);

/** 学习语言选项（与 Core 的 learning_languages 一致） */
const LEARNING_LANGUAGES: string[][] = [
  ['en', '英语'],
  ['ja', '日语'],
  ['es', '西班牙语'],
  ['vi', '越南语'],
  ['de', '德语'],
  ['off', '不显示']
];

/** 生词本词条（Rust store::vocabulary 的 VocabularyWord） */
interface RawVocabWord {
  word: string;
  source: string;
  example: string;
  seen: number;
  committed: number;
  used: number;
  last: string;
  known: boolean;
  fresh: boolean;
  level: string;
}

/** StatsSummary（today/recent/total 各 {hanzi, english}） */
interface StatsCount {
  hanzi: number;
  english: number;
}

interface StatsSummary {
  today: StatsCount;
  recent: StatsCount;
  total: StatsCount;
  days: number;
}

interface VocabWord {
  text: string;
  gloss: string;
  count: number;
  level: string;
  fresh: boolean;
  known: boolean;
}

/** statsDetail 里的最近 30 天柱状图数据（qingjian-shell store::stats::day） */
interface StatsDayJson {
  date: string;
  hanzi: number;
}

/** 首页统计卡需要的 statsDetail 字段（完整字段见 DataPages.ets） */
interface StatsDetailHomeJson {
  today: StatsCount;
  recent: StatsCount;
  days: StatsDayJson[];
  first_choice_rate: number | null;
  keys_per_hanzi: number | null;
}

class SettingsRow {
  public page: string;
  public title: string;
  public value: string;

  constructor(page: string, title: string, value: string) {
    this.page = page;
    this.title = title;
    this.value = value;
  }
}

@Entry
@Component
struct SettingsHome {
  @State tab: number = 0;
  @State typed: string = '';
  /** 二级页（空串是主页）；同一时刻最多一层，二级页里的导航由 SettingsNav 自己管 */
  @State subPage: string = '';
  /** 二级页导航栈（SettingsNav 的 @Link，系统返回键也弹它） */
  @State navStack: string[] = [];
  /** 首页数字 */
  @State todayHanzi: number = 0;
  @State todayEnglish: number = 0;
  @State recentHanzi: number = 0;
  @State firstRate: string = '—';
  @State perKey: string = '—';
  /** 首页「最近见过的生词」 */
  @State vocab: VocabWord[] = [];
  /** 首页统计卡最近 30 天柱状图（归一化到 0–1） */
  @State bars: number[] = [];
  /** 学习语言选「不显示」时不展示生词入口 */
  @State langOff: boolean = false;
  /** 麦克风权限当前是否已授权；micAsked 记是否已用系统授权框申请过 */
  @State micGranted: boolean = false;
  @StorageLink('qingjianMicAsked') micAsked: boolean = false;
  /** 设置主页各行的当前值 */
  @State schemeName: string = '拼音 26 键';
  @State kbHeight: string = '100%';
  @State themeName: string = '青简绿';
  @State dictCount: string = '';
  @State langName: string = '英语';
  @State langCode: string = 'en';
  @State voiceState: string = '未配置';
  @State clipboardState: string = '最多 1000 条';
  @State version: string = '1.0.0';
  /** 当前输入法状态（系统 inputMethod 查询结果） */
  @State imeCurrent: boolean = false;
  @State imeEnabled: boolean = false;
  @State imeStatusTitle: string = '正在检查输入法状态…';
  @State imeStatusNote: string = '';
  @State imeAction: string = '去设置';
  /** 学习语言单选弹层 */
  @State showLangPicker: boolean = false;
  /** 是否已同意隐私政策（首次启动先看政策，同意后才进主界面） */
  @State privacyAgreed: boolean = false;
  /** 请求扩展刷新快照后的轮询计时器 */
  private snapshotTimer: number = -1;
  private snapshotBase: number = -1;

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as Context;
    ImePrefs.init(ctx);
    this.privacyAgreed = ImePrefs.privacyAgreed();
    if (!this.privacyAgreed) {
      return;
    }
    this.enterApp(ctx);
  }

  /** 同意隐私政策后（或本来已同意）进入主界面：初始化会话、读快照 */
  private enterApp(ctx: Context): void {
    // 设置页与输入法面板共用一份键位状态
    if (AppStorage.get<string>(ImeState.MODE) === undefined) {
      ImeSession.init();
    }
    // 共享目录只做文件中转：先读扩展写来的状态快照（设置/统计/生词本/词库）
    ImeTransfer.hydrateSettings();
    this.refresh();
    // 共享目录探测是异步的：冷启动时首帧可能还没拿到目录，探测结束后补读一次并请求扩展刷新
    void ImeShare.init(ctx).then((): void => {
      this.refresh();
      this.requestSnapshotRefresh();
    });
  }

  /** 点「同意并继续」：记录同意并进入主界面 */
  private acceptPrivacy(): void {
    const ctx = this.getUIContext().getHostContext() as Context;
    if (AppStorage.get<string>(ImeState.MODE) === undefined) {
      ImeSession.init();
    }
    ImePrefs.setPrivacyAgreed(true);
    this.privacyAgreed = true;
    this.enterApp(ctx);
  }

  /** 点「不同意」：说明后退出应用 */
  private declinePrivacy(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    AlertDialog.show({
      title: '无法使用青简RQ',
      message: '你需要同意《青简RQ隐私政策》后才能使用青简RQ。不同意将退出应用。',
      primaryButton: {
        value: '退出',
        action: (): void => {
          ctx.terminateSelf().catch((): void => {
          });
        }
      },
      secondaryButton: {
        value: '再次查看',
        action: (): void => {
        }
      }
    });
  }

  onPageShow(): void {
    // 未同意隐私政策时停留在政策页；同意后刷新输入法状态与数据
    if (!this.privacyAgreed) {
      return;
    }
    this.refresh();
    this.requestSnapshotRefresh();
  }

  aboutToDisappear(): void {
    if (this.snapshotTimer !== -1) {
      clearTimeout(this.snapshotTimer);
      this.snapshotTimer = -1;
    }
  }

  /** 读当前麦克风权限状态 */
  private refreshMicState(): void {
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      const status = atManager.checkAccessTokenSync(info.appInfo.accessTokenId, 'ohos.permission.MICROPHONE');
      this.micGranted = status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (err) {
      this.micGranted = false;
    }
  }

  /** 点录音权限按钮：首次用系统授权框申请，之后每次点都拉起权限设置弹窗，保证每次点击都有授权界面 */
  private async requestMic(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const atManager = abilityAccessCtrl.createAtManager();
    try {
      let granted = false;
      if (!this.micGranted && !this.micAsked) {
        this.micAsked = true;
        const data = await atManager.requestPermissionsFromUser(ctx, ['ohos.permission.MICROPHONE']);
        granted = data.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
      } else {
        const data = await atManager.requestPermissionOnSetting(ctx, ['ohos.permission.MICROPHONE']);
        granted = data[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
      }
      this.micGranted = granted;
      this.toast(granted ? '已授权' : '未授权，可再次点击申请或在系统设置中开启');
    } catch (err) {
      // 设置弹窗打不开时退回系统授权框，避免按钮点了没反应
      try {
        this.micAsked = true;
        const data = await atManager.requestPermissionsFromUser(ctx, ['ohos.permission.MICROPHONE']);
        const granted = data.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
        this.micGranted = granted;
        this.toast(granted ? '已授权' : '未授权，可再次点击申请');
      } catch (inner) {
        this.toast('申请权限失败，请到系统设置中开启麦克风权限');
      }
    }
  }

  /** 页内 toast */
  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (err) {
      // 页面未挂载时忽略
    }
  }

  /** 主应用请求扩展刷新状态快照，并短暂轮询等新快照写入（扩展没运行时就留在请求队列里） */
  private requestSnapshotRefresh(): void {
    if (ImeEngine.extension || !ImeShare.isUsable()) {
      return;
    }
    const state = ImeTransfer.readState();
    this.snapshotBase = state === null ? 0 : state.at;
    if (!ImeTransfer.requestRefresh()) {
      return;
    }
    this.pollSnapshot(0);
  }

  private pollSnapshot(attempt: number): void {
    if (this.snapshotTimer !== -1) {
      clearTimeout(this.snapshotTimer);
      this.snapshotTimer = -1;
    }
    const state = ImeTransfer.readState();
    if (state !== null && state.at > this.snapshotBase) {
      this.refresh();
      return;
    }
    if (attempt >= 8) {
      return;
    }
    this.snapshotTimer = setTimeout((): void => {
      this.snapshotTimer = -1;
      this.pollSnapshot(attempt + 1);
    }, 200);
  }

  /** 学习语言代码 → 界面名 */
  private langLabel(code: string): string {
    const hit = LEARNING_LANGUAGES.find((item: string[]): boolean => item[0] === code);
    return hit === undefined ? code : hit[1];
  }

  /** 首页与主页各行的数字（进页面时读一次；数据来自扩展写出的状态快照） */
  private refresh(): void {
    ImeTransfer.hydrateSettings();
    const state = ImeTransfer.readState();
    this.langCode = ImePrefs.learningLanguage();
    this.langName = this.langLabel(this.langCode);
    this.langOff = this.langCode === 'off';
    if (state !== null) {
      let snapshotLang = '';
      if (state.settings !== undefined) {
        const rawObj = (state.settings as Record<string, object>)['learningLanguage'];
        if (rawObj !== undefined && rawObj !== null) {
          snapshotLang = `${rawObj}`;
        }
      }
      if (state.stats !== undefined) {
        const s = state.stats as StatsSummary;
        this.todayHanzi = s.today?.hanzi ?? 0;
        this.todayEnglish = s.today?.english ?? 0;
        this.recentHanzi = s.recent?.hanzi ?? 0;
      } else {
        this.todayHanzi = 0;
        this.todayEnglish = 0;
        this.recentHanzi = 0;
      }
      if (state.statsDetail !== undefined) {
        const d = state.statsDetail as StatsDetailHomeJson;
        const rate = d.first_choice_rate ?? -1;
        this.firstRate = rate >= 0 ? `${Math.round(rate * 100)}%` : '—';
        const keys = d.keys_per_hanzi ?? -1;
        this.perKey = keys >= 0 ? keys.toFixed(1) : '—';
        // 最近 30 天柱状图：按峰值归一化，最后一根（今天）用品牌色
        const days: StatsDayJson[] = d.days ?? [];
        let peak = 0;
        for (const day of days) {
          peak = Math.max(peak, day.hanzi);
        }
        this.bars = days.map((day: StatsDayJson): number => peak > 0 ? day.hanzi / peak : 0);
      } else {
        this.firstRate = '—';
        this.perKey = '—';
        this.bars = [];
      }
      if (state.vocab !== undefined && (snapshotLang.length === 0 || snapshotLang === this.langCode)) {
        const page = state.vocab as Record<string, object>;
        const words = page['words'];
        if (Array.isArray(words)) {
          const list: VocabWord[] = [];
          for (const raw of words as RawVocabWord[]) {
            list.push({
              text: raw.word,
              gloss: raw.source,
              count: raw.seen,
              level: raw.level,
              fresh: raw.fresh,
              known: raw.known
            });
            if (list.length >= 3) {
              break;
            }
          }
          this.vocab = list;
        }
      } else {
        this.vocab = [];
      }
      if (state.dicts !== undefined) {
        const dicts = state.dicts as Record<string, object>;
        const imported = dicts['imported'];
        if (Array.isArray(imported)) {
          this.dictCount = imported.length > 0 ? `${imported.length} 本` : '';
        }
      }
    } else {
      this.todayHanzi = 0;
      this.todayEnglish = 0;
      this.recentHanzi = 0;
      this.firstRate = '—';
      this.perKey = '—';
      this.bars = [];
      this.vocab = [];
    }
    // 各行的值
    const scheme = ImePrefs.scheme();
    this.schemeName = scheme === 'pinyin9' ? '拼音 9 键' : scheme === 'shuangpin' ? '双拼'
      : scheme === 'wubi86' ? '五笔 86' : scheme === 'zhuyin' ? '注音大千'
        : scheme === 'japanese' ? '日语罗马音' : '拼音 26 键';
    this.kbHeight = `${Math.round(ImePrefs.keyboardScale() * 100)}%`;
    this.themeName = ImePrefs.theme() === 'qingjian' ? '青简绿' : ImePrefs.theme();
    this.voiceState = ImePrefs.voiceProvider() === 'local' && ImePrefs.voiceLocalReady() ? '本地离线' : '未配置';
    let clip = `最多 ${ImePrefs.clipboardLimit()} 条`;
    if (state !== null && state.clipboardCount !== undefined) {
      clip += ` · 已存 ${state.clipboardCount} 条`;
    }
    this.clipboardState = clip;
    try {
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.version = info.versionName;
    } catch (err) {
      // 保持缺省
    }
    this.refreshImeState();
    this.refreshMicState();
  }

  /** 当前输入法是不是青简、有没有启用（系统 inputMethod 查询；取不到按未启用） */
  private refreshImeState(): void {
    let bundleName = '';
    try {
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      bundleName = info.name;
    } catch (err) {
      // 取不到包名时按 id 里含 qingjian 判断
    }
    let current = false;
    try {
      const prop = inputMethod.getCurrentInputMethod();
      current = this.isQingjianIme(prop.id, prop.name, bundleName);
    } catch (err) {
      current = false;
    }
    let enabled = false;
    try {
      const list = inputMethod.getSetting().getInputMethodsSync(true);
      for (const prop of list) {
        if (this.isQingjianIme(prop.id, prop.name, bundleName)) {
          enabled = true;
          break;
        }
      }
    } catch (err) {
      enabled = current;
    }
    this.imeCurrent = current;
    this.imeEnabled = enabled || current;
    if (current) {
      this.imeStatusTitle = '青简是当前输入法';
      this.imeStatusNote = `${this.schemeName} · ${this.themeName}`;
      this.imeAction = '切换';
    } else if (this.imeEnabled) {
      this.imeStatusTitle = '青简已启用，还不是当前输入法';
      this.imeStatusNote = '点右边切换输入法';
      this.imeAction = '去切换';
    } else {
      this.imeStatusTitle = '还没有启用青简';
      this.imeStatusNote = '去系统设置里启用并选择青简';
      this.imeAction = '去设置';
    }
  }

  private isQingjianIme(id: string, name: string, bundleName: string): boolean {
    if (bundleName.length > 0 && (id === bundleName || name === bundleName
      || id.indexOf(bundleName) >= 0 || name.indexOf(bundleName) >= 0)) {
      return true;
    }
    return id.indexOf('qingjian') >= 0 || name.indexOf('qingjian') >= 0;
  }

  /** 打开华为系统设置里的输入法页（手机是 set_input，2in1 是 pc_keyboard） */
  private openSettingsImePage(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const uri = deviceInfo.deviceType === '2in1' ? 'pc_keyboard' : 'set_input';
      const want: Want = {
        bundleName: 'com.huawei.hmos.settings',
        abilityName: 'com.huawei.hmos.settings.MainAbility',
        uri: uri
      };
      ctx.startAbility(want).catch((): void => {
        this.toast('无法打开系统输入法设置');
      });
    } catch (err) {
      this.toast('无法打开系统输入法设置');
    }
  }

  /** 开源鸿蒙设备：用系统输入法接口拉起可选输入法列表，失败再退回系统设置页 */
  private showOptionalInputMethods(): void {
    try {
      inputMethod.getSetting().showOptionalInputMethods().catch((): void => {
        this.openSettingsImePage();
      });
    } catch (err) {
      this.openSettingsImePage();
    }
  }

  /** 切换输入法：华为设备跳系统设置，其它设备走开源鸿蒙的可选输入法接口 */
  private switchInputMethod(): void {
    if (DeviceKind.isHuawei()) {
      this.openSettingsImePage();
    } else {
      this.showOptionalInputMethods();
    }
  }

  /** 学习语言单选：写 prefs（共享目录中转会把快照交给扩展） */
  private pickLanguage(code: string): void {
    this.langCode = code;
    this.langName = this.langLabel(code);
    this.showLangPicker = false;
    ImePrefs.setLearningLanguage(code);
    this.refresh();
  }

  // ---------- 首页 ----------

  /** 千位分隔：12,345（同安卓首页字数写法） */
  private formatCount(value: number): string {
    const text = `${value}`;
    let out = '';
    let count = 0;
    for (let i = text.length - 1; i >= 0; i--) {
      out = text.charAt(i) + out;
      count++;
      if (count % 3 === 0 && i > 0) {
        out = ',' + out;
      }
    }
    return out;
  }

  /** 首页顶部：录音权限申请 + 切换输入法（参考简单输入法首页的入口按钮） */
  @Builder
  setupCard() {
    Column() {
      Row({ space: 12 }) {
        Column() {
          Text('录音权限')
            .fontSize(16)
            .fontColor($r('app.color.set_text'))
          Text(this.micGranted ? '已授权，语音输入可以使用麦克风' : '语音输入需要麦克风权限，点击右侧申请')
            .fontSize(12)
            .fontColor($r('app.color.set_sub'))
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(this.micGranted ? '重新申请' : '申请权限')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.set_brand'))
          .backgroundColor($r('app.color.set_fill'))
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(16)
          .onClick((): void => {
            void this.requestMic();
          })
      }
      .width('100%')
      .padding(14)
      .alignItems(VerticalAlign.Center)

      Divider().color($r('app.color.set_line')).strokeWidth(0.5).margin({ left: 14, right: 14 })

      Row({ space: 12 }) {
        Column() {
          Text('切换输入法')
            .fontSize(16)
            .fontColor($r('app.color.set_text'))
          Text(`${this.imeStatusTitle} · ${this.imeStatusNote}`)
            .fontSize(12)
            .fontColor($r('app.color.set_sub'))
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(this.imeAction)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.set_brand'))
          .backgroundColor($r('app.color.set_fill'))
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(16)
          .onClick((): void => {
            this.switchInputMethod();
          })
      }
      .width('100%')
      .padding(14)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .backgroundColor($r('app.color.set_card'))
    .borderRadius(14)
    .margin({ bottom: 14 })
  }

  @Builder
  statCard() {
    Column() {
      Row() {
        Text('今天')
          .fontSize(13)
          .fontColor($r('app.color.set_sub'))
        Blank()
        Text('输入统计')
          .fontSize(13)
          .fontColor($r('app.color.set_brand'))
          .onClick((): void => {
            this.openSub('stats');
          })
      }
      .width('100%')

      Row({ space: 6 }) {
        Text(this.formatCount(this.todayHanzi))
          .fontSize(40)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.set_text'))
        Text(`字 · 英文 ${this.formatCount(this.todayEnglish)} 词`)
          .fontSize(13)
          .fontColor($r('app.color.set_sub'))
          .margin({ bottom: 7 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)
      .margin({ top: 2 })

      // 最近 30 天柱状图（同安卓首页统计卡）
      if (this.bars.length > 0) {
        Row({ space: 2 }) {
          ForEach(this.bars, (h: number, index: number) => {
            Column()
              .layoutWeight(1)
              .height(Math.max(2, 42 * Math.min(1, h)))
              .borderRadius(2)
              .backgroundColor(index === this.bars.length - 1
                ? $r('app.color.set_brand') : $r('app.color.set_chart'))
          }, (h: number, index: number) => `home_bar_${index}_${Math.round(h * 100)}`)
        }
        .width('100%')
        .height(44)
        .alignItems(VerticalAlign.Bottom)
        .margin({ top: 12 })
      }

      Divider().color($r('app.color.set_line')).strokeWidth(0.5).margin({ top: 12 })

      Row() {
        Column() {
          Text('近 7 天')
            .fontSize(12)
            .fontColor($r('app.color.set_sub'))
          Text(`${this.formatCount(this.recentHanzi)} 字`)
            .fontSize(15)
            .fontColor($r('app.color.set_text'))
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Column() {
          Text('首选率')
            .fontSize(12)
            .fontColor($r('app.color.set_sub'))
          Text(this.firstRate)
            .fontSize(15)
            .fontColor($r('app.color.set_text'))
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Center)
        .layoutWeight(1)

        Column() {
          Text('每字键数')
            .fontSize(12)
            .fontColor($r('app.color.set_sub'))
          Text(this.perKey)
            .fontSize(15)
            .fontColor($r('app.color.set_text'))
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.End)
        .layoutWeight(1)
      }
      .width('100%')
      .margin({ top: 12 })
    }
    .width('100%')
    .padding(16)
    .backgroundColor($r('app.color.set_card'))
    .borderRadius(14)
  }

  @Builder
  vocabPeek() {
    if (!this.langOff) {
      Column() {
        Row() {
          Text('最近见过的生词')
            .fontSize(14)
            .fontColor($r('app.color.set_sub'))
          Blank()
          Text('生词本')
            .fontSize(15)
            .fontColor($r('app.color.set_brand'))
            .onClick((): void => {
              this.tab = 1;
            })
        }
        .width('100%')
        .padding({ bottom: 8 })

        Column() {
          if (this.vocab.length === 0) {
            Text('还没有生词\n打字时候选旁的译词会记到这里')
              .fontSize(13)
              .fontColor($r('app.color.set_sub'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .lineHeight(20)
              .padding(14)
          }
          ForEach(this.vocab, (w: VocabWord, index: number) => {
            Row() {
              Column() {
                Row({ space: 6 }) {
                  Text(w.text)
                    .fontSize(17)
                    .fontWeight(FontWeight.Bold)
                    .fontColor($r('app.color.set_text'))
                  if (w.gloss.length > 0) {
                    Text(w.gloss)
                      .fontSize(14)
                      .fontColor($r('app.color.set_sub'))
                      .maxLines(1)
                      .layoutWeight(1)
                  }
                }
                Text(`看到 ${w.count} 次`)
                  .fontSize(12)
                  .fontColor($r('app.color.set_sub'))
                  .margin({ top: 3 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              if (w.known) {
                Text('认识')
                  .fontSize(12)
                  .fontColor($r('app.color.set_brand'))
                  .backgroundColor($r('app.color.set_brand_soft'))
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .borderRadius(6)
              } else if (w.fresh) {
                Text('生词')
                  .fontSize(12)
                  .fontColor($r('app.color.set_fresh'))
                  .backgroundColor($r('app.color.set_fresh_soft'))
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .borderRadius(6)
              } else {
                Text('眼熟')
                  .fontSize(12)
                  .fontColor($r('app.color.set_sub'))
                  .backgroundColor($r('app.color.set_fill'))
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .borderRadius(6)
              }
            }
            .width('100%')
            .padding({ top: 10, bottom: 10 })
            .border({
              width: { top: index === 0 ? 0 : 0.5 },
              color: $r('app.color.set_line')
            })
            .alignItems(VerticalAlign.Top)
          }, (w: VocabWord) => `peek_${w.text}_${w.count}`)
        }
        .width('100%')
        .padding({ left: 14, right: 14 })
        .backgroundColor($r('app.color.set_card'))
        .borderRadius(12)
      }
      .width('100%')
      .margin({ top: 14 })
    }
  }

  @Builder
  tryBox() {
    Column() {
      Text('试一试')
        .fontSize(14)
        .fontColor($r('app.color.set_sub'))
        .width('100%')
        .padding({ bottom: 8 })
      TextArea({ text: this.typed, placeholder: '在这里试打' })
        .placeholderColor($r('app.color.set_faint'))
        .fontSize(17)
        .fontColor($r('app.color.set_text'))
        .backgroundColor($r('app.color.set_card'))
        .borderRadius(12)
        .height(96)
        .width('100%')
        .onChange((value: string): void => {
          this.typed = value;
        })
    }
    .width('100%')
    .margin({ top: 18 })
  }

  // ---------- 设置主页 ----------

  @Builder
  groupTitle(text: string) {
    SetGroupTitle({ label: text })
  }

  @Builder
  navRow(row: SettingsRow, index: number, total: number) {
    Row() {
      Text(row.title)
        .fontSize(16)
        .fontColor($r('app.color.set_text'))
      Blank()
      Text(row.value)
        .fontSize(15)
        .fontColor($r('app.color.set_sub'))
      Text('›')
        .fontSize(18)
        .fontColor($r('app.color.set_faint'))
        .margin({ left: 6 })
    }
    .width('100%')
    .height(48)
    .padding({ left: 14, right: 14 })
    .border({
      width: { bottom: index === total - 1 ? 0 : 0.5 },
      color: $r('app.color.set_line')
    })
    .onClick((): void => {
      if (row.page === 'lang') {
        this.showLangPicker = true;
      } else {
        this.openSub(row.page);
      }
    })
  }

  /** 推开一个二级页（学习语言在主页面弹单选，不进二级页）；栈随二级页重置，系统返回键弹同一份 */
  private openSub(page: string): void {
    this.subPage = page;
    this.navStack = [page];
  }

  /** 学习语言单选弹层（布局参考安卓 SettingsPage 的单选对话框） */
  @Builder
  langPickerOverlay() {
    Column() {
      Column() {
        Text('学习语言')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.set_text'))
          .width('100%')
          .padding({ left: 4, bottom: 8 })
        ForEach(LEARNING_LANGUAGES, (item: string[], index: number) => {
          Row() {
            Text(item[1])
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Blank()
            if (this.langCode === item[0]) {
              Text('✓')
                .fontSize(16)
                .fontColor($r('app.color.set_brand'))
            }
          }
          .width('100%')
          .height(48)
          .padding({ left: 4, right: 4 })
          .border({
            width: { bottom: index === LEARNING_LANGUAGES.length - 1 ? 0 : 0.5 },
            color: $r('app.color.set_line')
          })
          .onClick((): void => {
            this.pickLanguage(item[0]);
          })
        }, (item: string[]) => `lang_${item[0]}`)
        Text('取消')
          .fontSize(16)
          .fontColor($r('app.color.set_sub'))
          .width('100%')
          .height(46)
          .textAlign(TextAlign.Center)
          .margin({ top: 8 })
          .onClick((): void => {
            this.showLangPicker = false;
          })
      }
      .width('84%')
      .padding({ left: 16, right: 16, top: 16, bottom: 8 })
      .backgroundColor($r('app.color.set_card'))
      .borderRadius(14)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.set_overlay'))
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  /** 系统返回（手势 / 导航栏）：二级页先弹栈，弹完才让系统退出应用 */
  onBackPress(): boolean {
    // 未同意隐私政策时返回键不关闭政策页（须点「同意并继续」或「不同意」）
    if (!this.privacyAgreed) {
      return true;
    }
    if (this.showLangPicker) {
      this.showLangPicker = false;
      return true;
    }
    if (this.navStack.length > 1) {
      this.navStack.pop();
      return true;
    }
    if (this.subPage.length > 0) {
      this.navStack = [];
      this.subPage = '';
      this.refresh();
      return true;
    }
    return false;
  }

  @Builder
  switchRow(title: string, desc: string, on: boolean, key: string, index: number, total: number) {
    Row({ space: 10 }) {
      Column() {
        Text(title)
          .fontSize(16)
          .fontColor($r('app.color.set_text'))
        if (desc.length > 0) {
          Text(desc)
            .fontSize(12)
            .fontColor($r('app.color.set_sub'))
            .margin({ top: 3 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Toggle({ type: ToggleType.Switch, isOn: on })
        .selectedColor($r('app.color.set_brand'))
        .switchPointColor(Color.White)
        .onChange((isOn: boolean): void => {
          if (isOn !== on) {
            ImeSession.toggleBool(key);
          }
        })
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .border({
      width: { bottom: index === total - 1 ? 0 : 0.5 },
      color: $r('app.color.set_line')
    })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  settingsPage() {
    Scroll() {
      Column() {
        // 状态卡
        Row({ space: 14 }) {
          Row({ space: 2 }) {
            Column().width(4).height(15).borderRadius(1).backgroundColor($r('app.color.set_on_brand'))
            Column().width(4).height(15).borderRadius(1).backgroundColor($r('app.color.set_on_brand'))
          }
          .width(44)
          .height(44)
          .borderRadius(11)
          .backgroundColor($r('app.color.set_brand'))
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)

          Column() {
            Text(this.imeStatusTitle)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.set_text'))
            Text(this.imeStatusNote)
              .fontSize(13)
              .fontColor($r('app.color.set_sub'))
              .margin({ top: 3 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text(this.imeAction)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.set_brand'))
            .backgroundColor($r('app.color.set_fill'))
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .borderRadius(16)
            .onClick((): void => {
              this.switchInputMethod();
            })
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.set_card'))
        .borderRadius(14)
        .alignItems(VerticalAlign.Center)

        SetGroupTitle({ label: '打字' })
        SetGroup() {
          this.navRow(new SettingsRow('input', '输入', this.schemeName), 0, 6)
          this.navRow(new SettingsRow('keyboard', '键盘', this.kbHeight), 1, 6)
          this.navRow(new SettingsRow('appearance', '外观', this.themeName), 2, 6)
          this.navRow(new SettingsRow('dict', '词库', this.dictCount), 3, 6)
          this.navRow(new SettingsRow('handwrite', '手写', ''), 4, 6)
          this.navRow(new SettingsRow('voice', '语音识别', this.voiceState), 5, 6)
        }

        SetGroupTitle({ label: '学语言' })
        SetGroup() {
          this.navRow(new SettingsRow('lang', '学习语言', this.langName), 0, 1)
        }
        SetGroupTitle({ label: ' ' })

        SetGroupTitle({ label: '剪贴板' })
        SetGroup() {
          this.navRow(new SettingsRow('clipboard', '剪贴板', this.clipboardState), 0, 1)
        }

        SetGroupTitle({ label: '其他' })
        SetGroup() {
          // 主应用下载资源后经共享目录交给扩展安装（数据仍归扩展管理）
          this.navRow(new SettingsRow('assets', '资源下载', ''), 0, 3)
          this.navRow(new SettingsRow('data', '数据', ''), 1, 3)
          this.navRow(new SettingsRow('about', '关于', this.version), 2, 3)
        }

        Column().height(20)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8 })
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }

  // ---------- 外壳 ----------

  @Builder
  tabBar() {
    Row() {
      this.tabItem('首页', 0)
      this.tabItem('生词本', 1)
      this.tabItem('设置', 2)
    }
    .width('100%')
    .height(52)
    .backgroundColor($r('app.color.set_bar'))
    .border({ width: { top: 0.5 }, color: $r('app.color.set_line') })
  }

  @Builder
  tabItem(label: string, index: number) {
    Column({ space: 2 }) {
      if (index === 0) {
        GlyphTab({ icon: $r('sys.symbol.house'), on: this.tab === index })
      } else if (index === 1) {
        GlyphTab({ icon: $r('sys.symbol.book'), on: this.tab === index })
      } else {
        GlyphTab({ icon: $r('sys.symbol.gearshape'), on: this.tab === index })
      }
      Text(label)
        .fontSize(11)
        .fontColor(this.tab === index
          ? $r('app.color.set_brand') : $r('app.color.set_sub'))
    }
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .onClick((): void => {
      this.tab = index;
      // 换 tab 收掉开着的二级页
      this.navStack = [];
      this.subPage = '';
      this.refresh();
      if (index === 0) {
        this.requestSnapshotRefresh();
      }
    })
  }

  build() {
    Stack() {
      if (!this.privacyAgreed) {
        PrivacyPolicyView({
          consentMode: true,
          onAgree: (): void => {
            this.acceptPrivacy();
          },
          onDecline: (): void => {
            this.declinePrivacy();
          }
        })
      } else {
      Column() {
        Row() {
          Column().width(40)
          Text(this.tab === 0 ? '青简' : (this.tab === 1 ? '生词本' : '设置'))
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.set_text'))
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
          Column().width(40)
        }
        .width('100%')
        .height(52)
        .padding({ left: 16, right: 16 })
        .alignItems(VerticalAlign.Center)

        if (this.tab === 0) {
          Scroll() {
            Column() {
              this.setupCard()
              this.statCard()
              this.vocabPeek()
              this.tryBox()
              Column().height(20)
            }
            .width('100%')
            .padding({ left: 16, right: 16 })
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
        } else if (this.tab === 1) {
          // 生词本：占 header 与底栏之间的剩余高度（根节点是 height('100%')，
          // 不用 layoutWeight 包住会把底栏顶出屏幕）
          Column() {
            VocabView()
          }
          .width('100%')
          .layoutWeight(1)
        } else {
          this.settingsPage()
        }

        this.tabBar()
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.set_bg'))

      // 二级页盖在 tab 页上（顶栏 + 内容），返回到主页；栈由宿主持有，系统返回键同源
      if (this.subPage.length > 0) {
        Column() {
          SettingsNav({
            stack: this.navStack,
            allowImport: true,
            onExit: (): void => {
              this.navStack = [];
              this.subPage = '';
              this.refresh();
            }
          })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.set_bg'))
      }

      if (this.showLangPicker) {
        this.langPickerOverlay()
      }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.set_bg'))
  }
}

@Component
struct GlyphTab {
  icon: Resource = $r('sys.symbol.circle');
  @Prop on: boolean = false;

  build() {
    Text() {
      SymbolSpan(this.icon)
        .fontSize(21)
    }
    .fontColor(this.on ? $r('app.color.set_brand') : $r('app.color.set_sub'))
    .textAlign(TextAlign.Center)
    .width('100%')
  }
}
