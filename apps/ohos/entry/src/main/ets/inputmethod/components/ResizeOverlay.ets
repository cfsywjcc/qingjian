/**
 * 键盘高度（原型 K18）：键盘上方一条把手 + 提示 + 右上绿色「完成」胶囊。
 * 上下拖动把手改键盘高度（0.8–1.3 倍），面板窗口跟着重设，键盘键高实时缩放。
 */
import { ImeSession } from '../model/ImeSession';
import { ImeState } from '../model/ImeState';

/** 手指滑动多少 vp 对应键盘高度缩放变化 1.0（沿用原型手感） */
const RESIZE_SPAN_VP: number = 272;
/** 缩放变化小于该值不重新 resize：拖动时每帧都发异步 resize 会堆积回调、尺寸回跳（抖动） */
const APPLY_EPSILON: number = 0.008;

@Component
export struct ResizeOverlay {
  @StorageLink(ImeState.KB_SCALE) kbScale: number = 1;
  @StorageProp(ImeState.PAL_KEY_FN) palKeyFn: string = '#D3D7CC';
  @StorageProp(ImeState.PAL_BRAND) palBrand: string = '#6E9237';
  @StorageProp(ImeState.PAL_ON_BRAND) palOnBrand: string = '#1F221A';
  @StorageProp(ImeState.PAL_GLOSS) palGloss: string = '#595959';
  /** 手势开始时的缩放，按位移增量重算，避免累加漂移 */
  private startScale: number = 1;
  /** 手势起点手指的屏幕绝对 y（vp）：面板 resize 时把手自身位置会变，
   *  用 offsetY（相对组件起点）会被面板高度变化带偏、越滑越抖；用屏幕绝对坐标才稳。 */
  private startY: number = 0;
  /** 已下发的缩放：位移不足一个刻度就不重复 resize，避免每帧堆积异步 resize 造成抖动 */
  private lastApplied: number = -1;

  build() {
    Column() {
      Row() {
        Column().layoutWeight(1)

        // 把手
        Column()
          .width(52)
          .height(4)
          .borderRadius(2)
          .backgroundColor(this.palKeyFn)

        Row() {
          Text('完成')
            .fontSize(14)
            .fontColor(this.palOnBrand)
            .padding({ left: 18, right: 18, top: 7, bottom: 7 })
            .borderRadius(16)
            .backgroundColor(this.palBrand)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
            .onClick((): void => {
              ImeSession.backToPrevMode();
            })
        }
        .layoutWeight(1)
        .justifyContent(FlexAlign.End)
      }
      .width('100%')
      .height(30)
      .padding({ right: 10 })
      .alignItems(VerticalAlign.Center)
        .gesture(
          PanGesture({ direction: PanDirection.Vertical })
            .onActionStart((event: GestureEvent): void => {
              this.startScale = this.kbScale;
              this.lastApplied = this.kbScale;
              this.startY = event.fingerList.length > 0 ? event.fingerList[0].displayY : 0;
            })
            .onActionUpdate((event: GestureEvent): void => {
              if (event.fingerList.length === 0) {
                return;
              }
              // 用手指屏幕绝对 y 的位移：面板随缩放变高时把手会上移，
              // 组件相对坐标（offsetY）会把这段位移也算进去，形成越滑越大的正反馈抖动。
              const dy = event.fingerList[0].displayY - this.startY;
              const next = this.startScale - dy / RESIZE_SPAN_VP;
              if (Math.abs(next - this.lastApplied) < APPLY_EPSILON) {
                return;
              }
              this.lastApplied = next;
              ImeSession.setKeyboardScale(next);
            })
        )

      Text(`上下拖动调整键盘高度（${Math.round(this.kbScale * 100)}%）`)
        .fontSize(13)
        .fontColor(this.palGloss)
        .textAlign(TextAlign.Center)
        .width('100%')
        .padding({ bottom: 6 })
    }
    .width('100%')
    .padding({ top: 4 })
  }
}
