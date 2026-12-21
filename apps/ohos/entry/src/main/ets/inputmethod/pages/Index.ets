/**
 * 输入法面板唯一入口页：挂在 SOFT_KEYBOARD Panel 上。
 * 单入口 + 子组件组合：组字时候选条替换工具栏（K1↔K2），其余形态整块换成覆盖面板
 * （符号 / 候选展开 / 表情 / 剪贴板 / 输入方式 / 功能 / 定制工具栏 / 键盘高度）。
 * 状态全部在 AppStorage，这里只按取到的模式决定挂哪个子组件。
 */
import { bundleManager, common, Want } from '@kit.AbilityKit';
import { TopBar } from '../components/TopBar';
import { CandidateBar } from '../components/CandidateBar';
import { QwertyKeyboard } from '../components/QwertyKeyboard';
import { ZhuyinKeyboard } from '../components/ZhuyinKeyboard';
import { NineKeyKeyboard } from '../components/NineKeyKeyboard';
import { SymbolPadKeyboard } from '../components/SymbolPadKeyboard';
import { SymbolPanel } from '../components/SymbolPanel';
import { CandidateExpand } from '../components/CandidateExpand';
import { EmojiPanel } from '../components/EmojiPanel';
import { ClipboardPanel } from '../components/ClipboardPanel';
import { PhraseEditor } from '../components/PhraseEditor';
import { PiecesPanel } from '../components/PiecesPanel';
import { KeyboardPicker } from '../components/KeyboardPicker';
import { FunctionsPanel } from '../components/FunctionsPanel';
import { ToolbarTune } from '../components/ToolbarTune';
import { ResizeOverlay } from '../components/ResizeOverlay';
import { NoticeBar } from '../components/NoticeBar';
import { SettingsPanel } from '../components/SettingsPanel';
import { VoicePanel } from '../components/VoicePanel';
import { VoiceHoldOverlay } from '../components/VoiceHoldOverlay';
import { OhosBottomBar } from '../components/OhosBottomBar';
import { FloatBar } from '../components/FloatBar';
import { HandwritePanel } from '../components/HandwritePanel';
import { DesktopCandidates } from '../components/DesktopCandidates';
import { ImeState } from '../model/ImeState';
import { ImeSession } from '../model/ImeSession';
import { PanelController } from '../model/PanelController';

@Entry
@Component
struct ImePanel {
  @StorageLink(ImeState.MODE) mode: string = ImeState.MODE_QWERTY;
  @StorageLink(ImeState.HAS_COMPOSITION) hasComposition: boolean = false;
  /** 有没有候选（组字候选或上屏后的联想词）：只订阅布尔不订阅候选数组——
   *  数组每键换新实例，订阅它会把整页（含键盘）每键重建一遍 */
  @StorageProp(ImeState.HAS_CANDIDATES) hasCandidates: boolean = false;
  /** 开源鸿蒙适配：开着时键盘区下方挂自画底栏（左切输入法、右手写） */
  @StorageProp(ImeState.FULL_FIT) ohosFit: boolean = false;
  @StorageProp(ImeState.PAL_BOARD) palBoard: string = '#E7EBE3';
  /** 注音方案（中文态）画注音大千键盘，英文态仍回 26 键 */
  @StorageProp(ImeState.SCHEME) scheme: string = 'pinyin26';
  @StorageProp(ImeState.CHINESE) chinese: boolean = true;
  /** 实体键盘已连接（M7.2）：面板整个换成桌面候选窗浮层，键盘相关 UI 全隐 */
  @StorageProp(ImeState.PHYS_KB) physKb: boolean = false;
  /** 用户从状态栏临时切到虚拟键盘（一次性）：此时即使物理键盘连着也画软键盘 */
  @StorageProp(ImeState.SOFT_KB_FORCED) softKbForced: boolean = false;
  /** 悬浮键盘：键盘形态下最上面挂一条拖动条 */
  @StorageProp(ImeState.KB_FLOAT) kbFloat: boolean = false;
  /** 悬浮编辑框：是否开着（浮在整块键盘页面最上方，与 MODE 正交） */
  @StorageProp(ImeState.EDIT_OPEN) editOpen: boolean = false;
  /** 悬浮编辑框：打字字段（输入码时键盘切英文全键盘，同安卓 lettersOnly） */
  @StorageProp(ImeState.EDIT_FIELD) editField: string = ImeState.EDIT_FIELD_TEXT;
  /** 长按空格临时语音层（按住期间显示，盖住键区不挡工具栏） */
  @StorageProp(ImeState.VOICE_HOLD_ACTIVE) voiceHoldActive: boolean = false;
  /** 是否可以使用输入法（主应用已同意隐私政策，或共享 prefs 不可用无法判定） */
  @StorageProp(ImeState.PRIVACY_OK) privacyOk: boolean = true;

  /** 是否桌面候选窗形态：物理键盘连着、且用户没临时切到软键盘 */
  private isDesktopView(): boolean {
    return this.physKb && !this.softKbForced;
  }

  /** 基础 26 键位形态该画哪块键盘 */
  private useZhuyin(): boolean {
    return this.scheme === 'zhuyin' && this.chinese;
  }

  onPageShow(): void {
    // 首次挂载兜底初始化（PanelController.onCreate 里也会调）
    ImeSession.init();
  }

  /** 键盘形态（含提示条与高度调节）才画工具栏区与字母键 */
  private isKeyboardMode(): boolean {
    return this.mode === ImeState.MODE_QWERTY
      || this.mode === ImeState.MODE_NINE || this.mode === ImeState.MODE_NUMBER
      || this.mode === ImeState.MODE_SYMBOL_PAD
      || this.mode === ImeState.MODE_RESIZE
      || this.mode === ImeState.MODE_VOICE_NOTICE;
  }

  /** 输入码字段只收字母：键盘换英文全键盘（九宫格 / 注音打不出字母），同安卓 lettersOnly */
  private lettersOnly(): boolean {
    return this.editOpen && this.editField === ImeState.EDIT_FIELD_CODE;
  }

  /** 底栏是全局的：只要开了开源鸿蒙适配，所有形态（含各覆盖面板）都挂在最下面 */
  private wantsBottomBar(): boolean {
    return this.ohosFit;
  }

  /** 未同意隐私政策时的提示（共享 prefs 可用时才拦截，降级环境不拦以免键盘不可用） */
  @Builder
  privacyGate() {
    Column({ space: 14 }) {
      Text('青简RQ')
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.set_text'))
      Text('使用青简RQ 输入法前，请先打开「青简RQ」应用，阅读并同意《青简RQ隐私政策》。')
        .fontSize(15)
        .fontColor($r('app.color.set_sub'))
        .lineHeight(22)
        .textAlign(TextAlign.Center)
      Button('打开青简RQ')
        .height(44)
        .padding({ left: 22, right: 22 })
        .fontSize(16)
        .fontColor($r('app.color.set_on_brand'))
        .backgroundColor($r('app.color.set_brand'))
        .onClick((): void => {
          this.openMainApp();
        })
      Text('不同意隐私政策时，可在系统设置中切换回其他输入法。')
        .fontSize(12)
        .fontColor($r('app.color.set_faint'))
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 24, right: 24 })
    .backgroundColor($r('app.color.set_bg'))
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  /** 拉起主应用阅读并同意隐私政策（扩展里 startAbility 失败时用户可手动打开） */
  private openMainApp(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      const want: Want = { bundleName: info.name, abilityName: 'EntryAbility' };
      ctx.startAbility(want).catch((): void => {
      });
    } catch (err) {
      // 启动失败时提示文字已说明可手动打开主应用
    }
  }

  build() {
    Stack() {
      if (!this.privacyOk) {
        this.privacyGate()
      } else {
    Column() {
      // 悬浮编辑框（EDIT_OPEN）：浮在整块键盘页面最上方（下面才是候选条 / 工具栏 / 各覆盖面板），
      // 同安卓 InputPanel.showEditor 把编辑条加到 root 第 0 位；底下的键盘与面板照常
      if (this.editOpen && !this.isDesktopView()) {
        PhraseEditor()
      }
      // 内容层：覆盖面板都是 height('100%')，底栏要全局挂在它们下面，
      // 必须给它们一个 layoutWeight(1) 的容器按剩余高度撑，不然底栏被挤出面板看不见
      Column() {
        if (this.isDesktopView()) {
        // 桌面形态（M7.2）：面板整个就是候选窗浮层（FLAG_CANDIDATE，位置尺寸在
        // PanelController），键盘相关 UI 全隐，底透明让位图自己的圆角投影透出来
        DesktopCandidates()
      } else if (this.mode === ImeState.MODE_VOICE) {
        // 语音面板保留顶部工具栏（其余高度给面板）
        TopBar()
        VoicePanel()
      } else if (this.mode === ImeState.MODE_HANDWRITE) {
        // 手写态保留顶栏：无候选时是工具栏（含「键盘」项回键盘），有识别候选时换成候选条。
        // 手写面板本身只画书写区，不再自带状态行/底部功能行。
        if (this.hasCandidates) {
          CandidateBar()
        } else {
          TopBar()
        }
        HandwritePanel()
      } else if (this.isKeyboardMode()) {
        // 悬浮键盘的拖动条：只在键盘形态出现（覆盖面板是 height('100%')，加条会溢出）
        if (this.kbFloat) {
          FloatBar()
        }

        // 顶区：提示条 > 候选条 > 工具栏
        if (this.mode === ImeState.MODE_VOICE_NOTICE) {
          NoticeBar()
        } else if (this.hasComposition || this.hasCandidates) {
          // 候选条也罩住上屏后的联想词：词刚上屏时组句已结束（HAS_COMPOSITION false），
          // 但引擎在帧候选里接着给了联想词——之前只看 HAS_COMPOSITION，
          // 候选条一上屏就被工具栏顶掉，联想永远看不见
          CandidateBar()
        } else {
          TopBar()
        }

        if (this.mode === ImeState.MODE_RESIZE) {
          ResizeOverlay()
        }
        // 键区单独包一层 Stack：长按空格临时语音层只盖键区（顶栏工具栏仍露着），
        // 且键盘组件不卸载，空格的按住滑动/抬手手势继续由 KeyCap 收。
        // 顶对齐：面板为避开系统底部导航条而多申请的高度留在 Stack 底部，键盘内容不会被压到底部
        // （若按 Bottom 对齐，内容会沉到底部重新被导航条盖住）。
        Stack({ alignContent: Alignment.Top }) {
          if (this.mode === ImeState.MODE_RESIZE) {
            if (this.useZhuyin()) {
              ZhuyinKeyboard()
            } else {
              QwertyKeyboard()
            }
          } else if (this.lettersOnly()) {
            QwertyKeyboard()
          } else if (this.mode === ImeState.MODE_NINE || this.mode === ImeState.MODE_NUMBER) {
            NineKeyKeyboard()
          } else if (this.mode === ImeState.MODE_SYMBOL_PAD) {
            SymbolPadKeyboard()
          } else if (this.useZhuyin()) {
            ZhuyinKeyboard()
          } else {
            QwertyKeyboard()
          }
          if (this.voiceHoldActive) {
            VoiceHoldOverlay()
          }
        }
        .width('100%')
        .layoutWeight(1)

        // 悬浮键盘底部备用拖动条：窗口拖到屏幕顶端时顶部拖动条会被通知栏挡住摸不到，
        // 这条留在窗口下沿兜底（面板高度里同样给它留了 FLOAT_BOTTOM_BAR_VP）。
        // 开源鸿蒙适配开着时底栏 OhosBottomBar 自己就是底部拖动区（不额外增高），这里不再单挂。
        if (this.kbFloat && !this.ohosFit) {
          FloatBar({ bottom: true })
        }
      } else if (this.mode === ImeState.MODE_SYMBOL) {
        // 符号面板也接候选条：算式 / 码点组字与邮箱、算式补全的候选照常显示，不锁定时上屏一个就回键盘
        Column() {
          if (this.hasComposition || this.hasCandidates) {
            CandidateBar()
          }
          SymbolPanel()
        }
        .width('100%')
        .layoutWeight(1)
      } else if (this.mode === ImeState.MODE_EXPAND) {
        CandidateExpand()
      } else if (this.mode === ImeState.MODE_EMOJI) {
        EmojiPanel()
      } else if (this.mode === ImeState.MODE_CLIPBOARD) {
        ClipboardPanel()
      } else if (this.mode === ImeState.MODE_PIECES) {
        PiecesPanel()
      } else if (this.mode === ImeState.MODE_PICKER) {
        KeyboardPicker()
      } else if (this.mode === ImeState.MODE_FUNCTIONS) {
        FunctionsPanel()
      } else if (this.mode === ImeState.MODE_TOOLBAR_TUNE) {
        ToolbarTune()
      } else if (this.mode === ImeState.MODE_SETTINGS) {
        SettingsPanel()
      } else {
        QwertyKeyboard()
      }
    }
      .width('100%')
      .layoutWeight(1)

      // 开源鸿蒙适配底栏：商业版鸿蒙的系统底栏在这里不存在，自画补上（桌面形态不出现）。
      // 底部导航条区域就归这条开关管：开着时底栏本身贴底占住该区域（按钮在左右两角，
      // 系统手势条只叠在底栏中间空段）；关着时不画底栏也不留空白，键盘直接铺到面板底。
      if (this.wantsBottomBar() && !this.isDesktopView()) {
        OhosBottomBar()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.isDesktopView() ? Color.Transparent : this.palBoard)
    // 布局宽高的唯一真源：以 UI 容器 actualArea（onAreaChange）实测为准，而不是面板请求值。
    // 横竖屏切换、系统压缩面板高度时，请求值与真实值不同，用真实值排版才不会溢出/遮挡底栏。
    // 桌面候选窗是浮层，尺寸跟位图，不能覆盖键盘面板的实测尺寸。
    .onAreaChange((oldValue: Area, newValue: Area): void => {
      if (this.isDesktopView()) {
        return;
      }
      // 新值单位是 vp（onAreaChange 的 width/height 已是 vp）
      PanelController.reportUiArea(Number(newValue.width), Number(newValue.height));
    })
      }
    }
    .width('100%')
    .height('100%')
  }
}
