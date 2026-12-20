/**
 * 语音面板（docs/design/voice-and-swipe.md，M6）：顶栏工具栏由入口页保留，面板占下方，
 * 中间一句话 / 状态 + 底部 删除（撤回）/ 录音钮 / 发送。
 * 录音与识别事件经 Recorder 管（录音块 voiceFeed，partial / final / error 轮询取回）。
 * 左下键：有语音待上屏（录着 / 收尾 / 已有识别文字）时显示「撤回」，点一下撤掉当前预上屏文本
 * （留在语音面板可重说）；没有待上屏文本时显示「删除」，点按删输入框一个字，长按连删；
 * 长按时撤回一次就不再进连删。
 */
import { ImeSession } from '../model/ImeSession';
import { ImeEngine } from '../model/ImeEngine';
import { ImeState } from '../model/ImeState';
import { KeyRepeat } from '../model/KeyRepeat';
import { Recorder } from '../model/Recorder';

@Component
export struct VoicePanel {
  /** 跟随当前键盘主题（与其它面板共用 Palette 推来的动态色） */
  @StorageProp(ImeState.PAL_BOARD) palBoard: string = '#E7EBE3';
  @StorageProp(ImeState.PAL_KEY_FN) palKeyFn: string = '#D3D7CC';
  @StorageProp(ImeState.PAL_BRAND) palBrand: string = '#6E9237';
  @StorageProp(ImeState.PAL_ON_BRAND) palOnBrand: string = '#1F221A';
  @StorageProp(ImeState.PAL_TEXT) palText: string = '#272727';
  @StorageProp(ImeState.PAL_GLOSS) palGloss: string = '#595959';
  @StorageProp(ImeState.PAL_FRESH) palFresh: string = '#C2410C';
  @State hearing: string = '';
  @State recording: boolean = false;
  /** 已松手/点了停止，正在等最终结果（这段仍算待上屏） */
  @State finishing: boolean = false;
  @State error: string = '';
  /** 本地模型还在后台加载（进来后轮询到加载完再允许录音） */
  @State loading: boolean = false;
  private loadTimer: number = -1;
  /** 左下删除键长按连删（只在没有语音待上屏时用） */
  private deleteRepeat: KeyRepeat = new KeyRepeat();
  /** 这次按住删除键是「撤回语音」：撤回后不许再进删除模式 */
  private deleteWithdraw: boolean = false;

  aboutToAppear(): void {
    this.loading = ImeEngine.voiceLoading();
    if (this.loading) {
      this.loadTimer = setInterval((): void => {
        const now = ImeEngine.voiceLoading();
        if (now !== this.loading) {
          this.loading = now;
        }
        if (!now) {
          this.clearLoadTimer();
          if (!ImeEngine.voiceAvailable()) {
            this.error = '本地语音模型加载失败，请到设置里检查或重新下载';
          }
        }
      }, 300);
    }
  }

  aboutToDisappear(): void {
    this.clearLoadTimer();
    this.deleteRepeat.stop();
    // 离开面板时还在录 / 收尾：丢掉这一段，别让麦克风常开
    if (Recorder.pending()) {
      Recorder.cancel();
    }
  }

  private clearLoadTimer(): void {
    if (this.loadTimer >= 0) {
      clearInterval(this.loadTimer);
      this.loadTimer = -1;
    }
  }

  /** 有语音输入待上屏（录着 / 等最终结果 / 已有识别文字） */
  private pending(): boolean {
    return this.recording || this.finishing || this.hearing.length > 0 || Recorder.pending();
  }

  /** 点录音钮：开始 / 停止（停止后等最终结果自动上屏） */
  private toggle(): void {
    if (this.finishing) {
      return;
    }
    if (this.recording) {
      this.recording = false;
      this.finishing = true;
      Recorder.finish();
      return;
    }
    if (!ImeEngine.voiceAvailable()) {
      this.error = this.loading ? '本地模型正在加载，稍等几秒再点' : '语音识别还不能用';
      return;
    }
    this.error = '';
    this.hearing = '';
    Recorder.start((kind: string, text: string): void => {
      if (kind === 'partial') {
        this.hearing = text;
      } else if (kind === 'final') {
        this.hearing = '';
        this.recording = false;
        this.finishing = false;
        // 识别完整一句：直接上屏
        if (text.length > 0) {
          ImeSession.commitVoiceText(text);
        }
      } else if (kind === 'error') {
        this.error = text;
        this.hearing = '';
        this.recording = false;
        this.finishing = false;
      }
    }).then((ok: boolean): void => {
      if (!ok) {
        this.recording = false;
        this.finishing = false;
        this.error = '拿不到麦克风（未授权或不支持）';
        return;
      }
      this.recording = true;
    });
  }

  /** 撤回：丢掉当前这段待上屏的语音（还停在语音面板，可以重新说），不删输入框已有文本 */
  private withdraw(): void {
    Recorder.cancel();
    this.hearing = '';
    this.recording = false;
    this.finishing = false;
    this.error = '';
  }

  /** 发送：把已听到的话上屏（没识别完也不再等最终结果） */
  private send(): void {
    const text = (this.hearing.length > 0 ? this.hearing : Recorder.lastText).trim();
    if (Recorder.pending()) {
      Recorder.cancel();
    }
    this.recording = false;
    this.finishing = false;
    this.hearing = '';
    if (text.length > 0) {
      ImeSession.commitVoiceText(text);
    }
  }

  /** 左下键按下：有待上屏语音就立刻撤回（这次按住结束，不进删除）；否则开始长按连删计时 */
  private onDeleteDown(): void {
    if (this.pending()) {
      this.deleteWithdraw = true;
      this.deleteRepeat.stop();
      this.deleteRepeat.fired = false;
      this.withdraw();
      return;
    }
    this.deleteWithdraw = false;
    this.deleteRepeat.start((): void => {
      ImeSession.backspace(true);
    });
  }

  /** 左下键抬起：短按删一个字；已触发连删或刚撤回了语音都不补发 */
  private onDeleteUp(): void {
    const fired = this.deleteRepeat.fired;
    this.deleteRepeat.stop();
    if (this.deleteWithdraw) {
      this.deleteWithdraw = false;
      this.deleteRepeat.fired = false;
      return;
    }
    if (!fired) {
      ImeSession.backspace(false);
    }
    this.deleteRepeat.fired = false;
  }

  build() {
    Column() {
      // 中间：识别中的一句话
      Column() {
        Text(this.hearing.length > 0 ? this.hearing
          : (this.loading ? '正在加载本地模型…'
            : (this.finishing ? '正在识别…' : (this.recording ? '在听…' : '点话筒开始说话'))))
          .fontSize(17)
          .fontColor(this.hearing.length > 0 ? this.palText : this.palGloss)
          .textAlign(TextAlign.Center)
          .width('100%')
          .padding({ left: 16, right: 16 })
        if (this.error.length > 0) {
          Text(this.error)
            .fontSize(12)
            .fontColor(this.palFresh)
            .margin({ top: 6 })
        }
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)

      // 底部：删除（撤回）/ 录音钮 / 发送
      Row() {
        Button({ type: ButtonType.Normal, stateEffect: true }) {
          Text(this.pending() ? '撤回' : '删除')
            .fontSize(15)
            .fontColor(this.palText)
        }
        .layoutWeight(1)
        .height(46)
        .backgroundColor(this.palKeyFn)
        .borderRadius(12)
        .onTouch((event: TouchEvent): void => {
          if (event.type === TouchType.Down) {
            this.onDeleteDown();
          } else if (event.type === TouchType.Up) {
            this.onDeleteUp();
          } else if (event.type === TouchType.Cancel) {
            this.deleteRepeat.stop();
            this.deleteRepeat.fired = false;
            this.deleteWithdraw = false;
          }
        })

        Button({ type: ButtonType.Circle, stateEffect: true }) {
          SymbolGlyph($r('sys.symbol.mic'))
            .fontSize(24)
            .fontColor([this.recording ? this.palKeyFn : this.palOnBrand])
        }
        .width(62)
        .height(62)
        .margin({ left: 12, right: 12 })
        .backgroundColor(this.recording ? this.palFresh : this.palBrand)
        .onClick((): void => {
          this.toggle();
        })

        Button({ type: ButtonType.Normal, stateEffect: true }) {
          Text('发送')
            .fontSize(15)
            .fontColor(this.palOnBrand)
        }
        .layoutWeight(1)
        .height(46)
        .backgroundColor(this.palBrand)
        .borderRadius(12)
        .onClick((): void => {
          this.send();
        })
      }
      .width('100%')
      .padding({ left: 12, right: 12, bottom: 12 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ top: 10 })
    .backgroundColor(this.palBoard)
  }
}
