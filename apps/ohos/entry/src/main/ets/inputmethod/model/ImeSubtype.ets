/**
 * 系统侧的「输入方式」：每个输入方案声明成一个子类型（subtype）。系统设置里的
 * 「输入方式」列表、键盘上的语言键弹的都是它，选中哪一项就经
 * `inputMethodAbility.on('setSubtype')` 回到这里。
 *
 * 声明在 `resources/base/profile/input_method_config.json`：id / icon / label 必须与下表一致
 * （id 直接就是方案 id，改一处要改两处，见 docs/notes/harmony.md）。两个方向都要通：
 *
 * - 系统 → 输入法：`onSystemSubtype` 记下当前项，再经 `onSystemChange` 交给壳落成方案；
 *   系统按「切换输入法」进来只发 id/name = "undefined" 的空子类型，此时立刻补报一个自己的
 *   具体子类型（对齐小艺输入法；不补报的话系统输入方式面板会混着上一个输入法的条目，
 *   点那些条目会切回上一个输入法）。`getCurrentInputMethodSubtype()` 在未绑定时会回退成
 *   第一项，不能拿它判断是否已绑定（见 `bound`）。
 *   这条空子类型除 id/name 外的字段取的是配置里的**第一条**（系统 `GetValidSubtype` 只改
 *   id/name）：所以第一条必须声明成英文（en-US，见 SUBTYPES 注释）——场景板收到英文空子类型时
 *   走的分支不会去动上一个输入法留下的列表，小艺→讯飞（第一条也是英文）从不复现；要是中文，
 *   场景板会按「语言变了」去改旧列表，和它自己的列表重建交错时就把小艺的条目留在面板里。
 * - 输入法 → 系统：切方案 / 中英切换后 `report` 一次 `switchCurrentInputMethodSubtype`,
 *   让系统设置里高亮的也是同一个方案。主应用（设置页）不是当前输入法，调这个接口会被拒，
 *   那时先把方案记进 `pendingSubtype`，扩展下次起来补报（`flushPending`）。
 *
 * `switchCurrentInputMethodSubtype` 在系统侧只认 target.name（所属输入法包名）与 target.id：
 * name 必须填自己应用的包名，绝不能从 `getCurrentInputMethodSubtype().name` 抄——切换瞬间
 * 它可能还是上一个输入法的包名，拼上我们的 id 会把当前输入法整个切回去（有概率复现）。
 * 拨之前还要确认 `getCurrentInputMethod().name` 就是自己，否则只记 pendingSubtype。
 *
 * 回声要吃掉：自己报上去之后系统会再把同一个子类型发回来，重放会把正在组的句子打掉。
 *
 * 中文四条（拼音 26 / 双拼 / 五笔 / 注音）与日语罗马音落到方案上；
 * 英文那条只切中英（同键盘上的中英键），不改用户选的中文方案——英文键盘本来就是全键盘。
 * 九宫格拼音不声明成子类型（只在键盘面板里选）。
 *
 * 图标跟小艺一致：80×80 透明底 PNG，只有字形本身有 alpha（白色字形），没有底色块——
 * 系统只读 alpha、把不透明区域涂成单色（浅色模式涂黑、深色模式涂白），RGB 不用；
 * 带底色的图会被整个涂成一块纯色方块（实测「纯黑」），字形全看不出。
 */
import { bundleManager } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { inputMethod, InputMethodSubtype } from '@kit.IMEKit';
import { ImePrefs } from './ImePrefs';
import { ImeState } from './ImeState';

const DOMAIN: number = 0x0000;
const TAG: string = 'QingjianSubtype';

/** 一个子类型：id / locale / mode 与 input_method_config.json 一致；language 是系统按 locale 推导的语言 */
export class SubtypeDef {
  public id: string = '';
  public locale: string = '';
  public language: string = '';
  /** 落到哪个方案；空串表示只切语言，不动方案 */
  public scheme: string = '';
  /** 系统场景板按 language + mode 归并/识别当前项：同一语言下各方案必须用不同 mode
   *  （拼音 26 lower / 双拼 double / 五笔 wubi，注音用独立的 zhuyin），否则多条会挤到同一格，
   *  切换时把上一个输入法多出来的条目留在面板里（点它会切回上一个输入法）。 */
  public mode: string = 'lower';

  constructor(id: string, locale: string, language: string, scheme: string, mode: string = 'lower') {
    this.id = id;
    this.locale = locale;
    this.language = language;
    this.scheme = scheme;
    this.mode = mode;
  }
}

/** 顺序同 input_method_config.json：第一条是系统在「切换输入法但没指定子类型」时拿到的缺省项
 *  （IMF `GetValidSubtype` 把空 subName 的子类型 id/name 写成 "undefined"，其余字段取第一条）。
 *  第一条必须是英文（en-US）：系统场景板收到这个 undefined 子类型时，按英文走的那条分支不会去
 *  改现有列表（小艺→讯飞不复现，因为讯飞第一条就是英文）；若第一条是中文，场景板会按「语言变了」
 *  去改上一个输入法留下的列表，列表重建/图标更新两个异步流程交错时就会把小艺的旧条目留在面板里。
 *  language 与系统按 locale 推导的结果一致（zh-* → chinese、en-* → english、ja-* → ja）；
 *  九宫格拼音不声明成子类型：系统「输入方式」列表是给设备级的输入入口用的，九键只在面板里选。 */
const SUBTYPES: SubtypeDef[] = [
  new SubtypeDef('english26', 'en-US', 'english', '', 'lower'),
  new SubtypeDef('pinyin26', 'zh-CN', 'chinese', 'pinyin26', 'lower'),
  new SubtypeDef('shuangpin', 'zh-CN', 'chinese', 'shuangpin', 'double'),
  new SubtypeDef('wubi86', 'zh-CN', 'chinese', 'wubi86', 'wubi'),
  new SubtypeDef('zhuyin', 'zh-TW', 'chinese', 'zhuyin', 'zhuyin'),
  new SubtypeDef('japanese', 'ja-JP', 'ja', 'japanese', 'lower')
];

/** 老版本声明过的两条（升级上来的用户系统里可能还存着这两个 id）：只认语言，不认方案，
 *  否则一上来就把用户存的双拼 / 五笔顶回拼音 26 */
const LEGACY_IDS: string[][] = [['chinesePinyin', 'chinese'], ['english', 'english']];

/** 主应用留给扩展补报的方案（prefs 键） */
const PENDING_KEY: string = 'pendingSubtype';

export class ImeSubtype {
  /** 系统换了子类型时通知壳（ImeSession.init 挂上，避免 model 之间互相 import） */
  public static onSystemChange: ((id: string) => void) | undefined = undefined;

  /** 自报中、等回声的那一个 id：回声到了只记账，不再重放方案 */
  private static pending: string = '';
  /** 已知的系统当前子类型：已经是它就不必再写一次系统配置 */
  private static current: string = '';
  /** 系统当前子类型是否真的落在本应用的具体项上（setSubtype 给过有效 id 才算）。
   *  不能用 getCurrentInputMethodSubtype().id 判断：系统 ime_cfg 的 currentSubName 为空 / undefined 时，
   *  该接口会回退成子类型表第一项（id 看着像有效值），导致误判已绑定、不补报。 */
  private static bound: boolean = false;

  /** 子类型 id → 方案 id；英文 / 手写这类不给方案的返回空串 */
  public static schemeOf(id: string): string {
    const def = ImeSubtype.defOf(id);
    return def !== undefined ? def.scheme : '';
  }

  /** 子类型 id → 是不是中文态；不认识返回 undefined */
  public static chineseOf(id: string): boolean | undefined {
    const def = ImeSubtype.defOf(id);
    if (def !== undefined) {
      return def.language !== 'english';
    }
    for (const pair of LEGACY_IDS) {
      if (pair[0] === id) {
        return pair[1] !== 'english';
      }
    }
    return undefined;
  }

  /** 系统选了一个子类型（设置里的输入方式 / 语言键 / 本应用回报后的回声）。
   *  name 是所属输入法包名：切换竞态时可能收到上一个输入法的回调，非本应用的直接忽略。
   *  系统按「切换输入法」进来且没绑具体子类型时，id / name 都是字面量 "undefined"：
   *  不落方案也不当外家回调，立刻补报一个自己的子类型（见 bindUnbound）。 */
  public static onSystemSubtype(id: string, name?: string): void {
    const foreign = name !== undefined && name.length > 0 && name !== 'undefined' && name !== ImeSubtype.imeName();
    if (foreign) {
      hilog.info(DOMAIN, TAG, 'ignore foreign subtype: %{public}s/%{public}s', name, id);
      return;
    }
    if (id.length === 0 || id === 'undefined') {
      hilog.info(DOMAIN, TAG, 'subtype unbound, bind now');
      ImeSubtype.bound = false;
      ImeSubtype.current = '';
      // 系统按「切换输入法」进来时只发 undefined，不会自己挑具体项：补报一个自己的子类型，
      // 让系统 ime_cfg 与输入方式面板对齐到本应用（对齐小艺：收到 undefined 就调 switchCurrentInputMethodSubtype）。
      // 此刻 prefs 已初始化；拨不动（不是当前输入法 / 调用失败）会记 pendingSubtype，留给 syncEngine 重试。
      ImeSubtype.bindUnbound();
      return;
    }
    ImeSubtype.bound = true;
    ImeSubtype.current = id;
    if (id === ImeSubtype.pending) {
      ImeSubtype.pending = '';
      return;
    }
    const hook = ImeSubtype.onSystemChange;
    if (hook !== undefined) {
      hook(id);
    }
  }

  /** 系统没给本应用绑具体子类型时补报一个自己的。不再问 getCurrentInputMethodSubtype()：
   *  它在未绑定时会回退成第一项，看着像已绑（见 bound 注释）。只认 setSubtype 是否给过有效 id。 */
  public static ensureBound(chinese: boolean): void {
    if (ImeSubtype.bound) {
      return;
    }
    ImeSubtype.current = '';
    const scheme = ImePrefs.scheme();
    if (chinese && ImeSubtype.defOf(scheme) === undefined) {
      // 九宫格等未声明成子类型的方案，落到拼音 26（系统列表里没有九键）
      ImeSubtype.report('pinyin26');
    } else {
      ImeSubtype.reportLanguage(chinese);
    }
  }

  /** 系统发来未绑定的子类型时补报；prefs 还没就绪就保持 bound=false，
   *  交 syncEngine 里的 ensureBound 兜底 */
  private static bindUnbound(): void {
    try {
      ImeSubtype.ensureBound(AppStorage.get<boolean>(ImeState.CHINESE) ?? true);
    } catch (err) {
      // 极端时序（prefs 未初始化）：留给下一次 syncEngine
    }
  }

  /** 方案变了：把系统那边的选择也拨过来 */
  public static report(scheme: string): void {
    const def = ImeSubtype.defOf(scheme);
    if (def === undefined || def.id === ImeSubtype.current || def.id === ImeSubtype.pending) {
      return;
    }
    ImeSubtype.pending = def.id;
    ImeSubtype.switchTo(def);
  }

  /** 中英切换：中文回当前方案（英文 26 换回拼音 26），英文切英文子类型 */
  public static reportLanguage(chinese: boolean): void {
    if (!chinese) {
      ImeSubtype.report('english26');
      return;
    }
    const scheme = ImePrefs.scheme();
    ImeSubtype.report(scheme === 'english26' ? 'pinyin26' : scheme);
  }

  /** 扩展起来后补报主应用记下的那次（ImeSession.syncEngine 在扩展里调） */
  public static flushPending(): void {
    const scheme = ImePrefs.getStored(PENDING_KEY, '');
    if (scheme.length === 0) {
      return;
    }
    ImePrefs.setStored(PENDING_KEY, '');
    // 系统当前的项还没对上过：强制认真发一次
    ImeSubtype.current = '';
    ImeSubtype.report(scheme);
  }

  /** 子类型 id → 定义；没有对应项返回 undefined */
  private static defOf(id: string): SubtypeDef | undefined {
    for (const def of SUBTYPES) {
      if (def.id === id) {
        return def;
      }
    }
    return undefined;
  }

  /** 真的去拨系统；失败（主应用里调 / 系统拒）就记下来留给扩展 */
  private static switchTo(def: SubtypeDef): void {
    const self = ImeSubtype.imeName();
    let currentIme = '';
    try {
      currentIme = inputMethod.getCurrentInputMethod().name;
    } catch (err) {
      currentIme = '';
    }
    // 系统按 target.name 定位输入法：不是当前输入法时绝不能拨，否则会切回上一个输入法
    if (currentIme !== self) {
      hilog.info(DOMAIN, TAG, 'not current ime, defer subtype: %{public}s (current=%{public}s, self=%{public}s)',
        def.id, currentIme, self);
      ImeSubtype.pending = '';
      ImeSubtype.bound = false;
      ImeSubtype.rememberPending(def.id);
      return;
    }
    hilog.info(DOMAIN, TAG, 'switch subtype: %{public}s|%{public}s', self, def.id);
    // 系统侧只读 target.name 与 target.id，mode 不参与匹配（真值取自 profile）；SDK 类型只允许 lower/upper
    const target: InputMethodSubtype = {
      id: def.id,
      name: self,
      locale: def.locale,
      language: def.language,
      mode: 'lower'
    };
    try {
      inputMethod.switchCurrentInputMethodSubtype(target)
        .then((ok: boolean): void => {
          if (ok) {
            ImeSubtype.bound = true;
            ImeSubtype.current = def.id;
            ImeSubtype.pending = '';
            return;
          }
          ImeSubtype.pending = '';
          ImeSubtype.bound = false;
          ImeSubtype.rememberPending(def.id);
        })
        .catch((): void => {
          ImeSubtype.pending = '';
          ImeSubtype.bound = false;
          ImeSubtype.rememberPending(def.id);
        });
    } catch (err) {
      ImeSubtype.pending = '';
      ImeSubtype.bound = false;
      ImeSubtype.rememberPending(def.id);
    }
  }

  private static rememberPending(scheme: string): void {
    ImePrefs.setStored(PENDING_KEY, scheme);
  }

  /** 子类型的 name 必须是自己应用的包名：从 bundle info 取，不能抄 getCurrentInputMethodSubtype().name */
  private static imeName(): string {
    try {
      return bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).name;
    } catch (err) {
      return $r('app.media.foreground').bundleName;
    }
  }
}
