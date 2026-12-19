/**
 * 长按空格临时语音层：盖在键盘键区上（不挡顶部工具栏），按住说话时显示实时识别文字；
 * 手指上滑 / 左滑进入「撤回输入」区时整层高亮提示「松开撤回」，松手由空格键取消本段不上屏。
 * 手势与录音都由仍挂载的空格键（KeyCap）驱动，本层只显示、透传触摸（HitTestMode.None）。
 */
import { ImeState } from '../model/ImeState';

@Component
export struct VoiceHoldOverlay {
  @StorageProp(ImeState.VOICE_HOLD_ACTIVE) active: boolean = false;
  @StorageProp(ImeState.VOICE_HOLD_CANCEL) cancel: boolean = false;
  @StorageProp(ImeState.VOICE_HOLD_TEXT) text: string = '';
  @StorageProp(ImeState.PAL_BOARD) palBoard: string = '#E7EBE3';
  @StorageProp(ImeState.PAL_TEXT) palText: string = '#272727';
  @StorageProp(ImeState.PAL_GLOSS) palGloss: string = '#595959';
  @StorageProp(ImeState.PAL_BRAND) palBrand: string = '#6E9237';
  @StorageProp(ImeState.PAL_KEY_FN) palKeyFn: string = '#D3D7CC';

  build() {
    Column() {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.mic'))
            .fontSize(20)
            .fontColor([this.cancel ? $r('app.color.ime_danger') : this.palBrand])
          Text(this.cancel ? '松开 撤回输入'
            : (this.text.length > 0 ? '正在听…' : '正在听，请说话…'))
            .fontSize(16)
            .fontColor(this.cancel ? $r('app.color.ime_danger') : this.palText)
        }
        .alignItems(VerticalAlign.Center)

        Text(this.text.length > 0 ? this.text : '……')
          .fontSize(this.cancel ? 15 : 18)
          .fontColor(this.cancel ? this.palGloss : this.palText)
          .textAlign(TextAlign.Center)
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .padding({ left: 18, right: 18 })

        Text(this.cancel ? '松手丢掉这一段，不上屏' : '松开上屏  ·  上滑或左滑撤回输入')
          .fontSize(12)
          .fontColor(this.cancel ? $r('app.color.ime_danger') : this.palGloss)
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.cancel ? this.palKeyFn : this.palBoard)
    .padding({ left: 16, right: 16, top: 12, bottom: 16 })
    // 键盘整块有 zIndex(1)（让按键气泡浮在工具栏上），盖住键盘必须再高一层
    .zIndex(2)
    .hitTestBehavior(HitTestMode.None)
  }
}
