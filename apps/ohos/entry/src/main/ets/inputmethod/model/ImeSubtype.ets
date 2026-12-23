/**
 * 系统侧的「输入方式」：每个输入方案声明成一个子类型（subtype）。系统设置里的
 * 「输入方式」列表、键盘上的语言键弹的都是它，选中哪一项就经
 * `inputMethodAbility.on('setSubtype')` 回到这里。
 *
 * 声明在 `resources/base/profile/input_method_config.json`：id / icon / label 必须与下表一致
 * （id 直接就是方案 id，改一处要改两处，见 docs/notes/harmony.md）。两个方向都要通：
 *
 * - 系统 → 输入法：`onSystemSubtype` 记下当前项，再经 `onSystemChange` 交给壳落成方案；
 * - 输入法 → 系统：切方案 / 中英切换后 `report` 一次 `switchCurrentInputMethodSubtype`，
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

const DOMAIN: number = 0x0000;
const TAG: string = 'QingjianSubtype';

/** 一个子类型：id / locale 与 input_method_config.json 一致；language 是系统按 locale 推导的语言 */
export class SubtypeDef {
  public id: string = '';
  public locale: string = '';
  public language: string = '';
  /** 落到哪个方案；空串表示只切语言，不动方案 */
  public scheme: string = '';

  constructor(id: string, locale: string, language: string, scheme: string) {
    this.id = id;
    this.locale = locale;
    this.language = language;
    this.scheme = scheme;
  }
}

/** 顺序同 input_method_config.json（第一条是系统挑的缺省）。language 与系统按 locale 推导的结果一致
 *  （zh-* → chinese、en-* → english、ja-* → ja）；九宫格拼音不声明成子类型：系统「输入方式」列表是
 *  给设备级的输入入口用的，九键只在面板里选。 */
const SUBTYPES: SubtypeDef[] = [
  new SubtypeDef('pinyin26', 'zh-CN', 'chinese', 'pinyin26'),
  new SubtypeDef('shuangpin', 'zh-CN', 'chinese', 'shuangpin'),
  new SubtypeDef('wubi86', 'zh-CN', 'chinese', 'wubi86'),
  new SubtypeDef('zhuyin', 'zh-TW', 'chinese', 'zhuyin'),
  new SubtypeDef('japanese', 'ja-JP', 'ja', 'japanese'),
  new SubtypeDef('english26', 'en-US', 'english', '')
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
   *  系统按「切换输入法」进来且没绑具体子类型时，id / name 都是字面量 "undefined"，
   *  只清 current 等 ensureBound 补报，不落方案也不当外家回调。 */
  public static onSystemSubtype(id: string, name?: string): void {
    if (id.length === 0) {
      return;
    }
    const foreign = name !== undefined && name.length > 0 && name !== 'undefined' && name !== ImeSubtype.imeName();
    if (foreign) {
      hilog.info(DOMAIN, TAG, 'ignore foreign subtype: %{public}s/%{public}s', name, id);
      return;
    }
    if (id === 'undefined') {
      hilog.info(DOMAIN, TAG, 'subtype unbound, wait ensureBound');
      ImeSubtype.current = '';
      return;
    }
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

  /** 系统按「切换输入法」进来时可能没绑任何子类型（setSubtype 的 id/name 都是 "undefined"）。
   *  扩展成为当前输入法后主动补报一个自己的子类型，让系统的 ime_cfg 与输入方式列表对齐到青简。 */
  public static ensureBound(chinese: boolean): void {
    let id = '';
    try {
      id = inputMethod.getCurrentInputMethodSubtype().id;
    } catch (err) {
      return;
    }
    if (id.length > 0 && id !== 'undefined') {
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

  /** 方案变了：把系统那边的选择也拨过来 */
  public static report(scheme: string): void {
    const def = ImeSubtype.defOf(scheme);
    if (def === undefined || def.id === ImeSubtype.current) {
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
      ImeSubtype.rememberPending(def.id);
      return;
    }
    hilog.info(DOMAIN, TAG, 'switch subtype: %{public}s|%{public}s', self, def.id);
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
            ImeSubtype.current = def.id;
            ImeSubtype.pending = '';
            return;
          }
          ImeSubtype.pending = '';
          ImeSubtype.rememberPending(def.id);
        })
        .catch((): void => {
          ImeSubtype.pending = '';
          ImeSubtype.rememberPending(def.id);
        });
    } catch (err) {
      ImeSubtype.pending = '';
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
