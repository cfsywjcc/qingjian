/**
 * 悬浮键盘拖动条：悬浮态下挂在面板最上方（主拖动条，带「还原」）或最下方（备用拖动条）。
 * 按住左右上下拖改窗口位置，右侧「还原」回固定键盘。
 * 窗口尺寸、flag 与落点都在 PanelController，这里只处理手势；拖动中不写盘，松手才落盘。
 *
 * 为什么底部还要一条备用拖动条：悬浮窗拖到屏幕顶端时，顶部拖动条会落进状态栏/通知栏区域，
 * 手指按下去被系统通知栏接走、窗口就拖不回来了；底部这条留在窗口下方始终够得着。
 *
 * 拖动基准用触摸点的屏幕坐标（TouchObject.displayX / displayY，vp）：窗口会跟着手指走，
 * 用窗口坐标或手势累计位移都会自我抵消；屏幕坐标不受窗口移动影响。
 * 高度 FLOAT_BAR_VP / FLOAT_BOTTOM_BAR_VP 也是面板加高、键盘扣高用的同一个数（见 ImeState）。
 */
import { FLOAT_BAR_VP, FLOAT_BOTTOM_BAR_VP, ImeState } from '../model/ImeState';
import { ImeSession } from '../model/ImeSession';
import { PanelController } from '../model/PanelController';

@Component
export struct FloatBar {
  /** true = 面板底部的备用拖动条（居中细条，不带「还原」）；false = 顶部主拖动条 */
  bottom: boolean = false;
  @StorageProp(ImeState.PAL_KEY_FN) palKeyFn: string = '#D3D7CC';
  @StorageProp(ImeState.PAL_GLOSS) palGloss: string = '#595959';
  @StorageProp(ImeState.PAL_BRAND) palBrand: string = '#6E9237';
  /** 拖动基准：按下时的窗口落点（px）与手指的屏幕坐标（vp） */
  private baseX: number = 0;
  private baseY: number = 0;
  private downX: number = 0;
  private downY: number = 0;
  private dragging: boolean = false;

  build() {
    Row({ space: 6 }) {
      if (this.bottom) {
        // 底部备用：居中一条把手 + 提示，尽量少占高度（不抢键区）
        Column()
          .width(40)
          .height(4)
          .borderRadius(2)
          .backgroundColor(this.palKeyFn)

        Text('拖动移动')
          .fontSize(11)
          .fontColor(this.palGloss)
      } else {
        Blank()

        // 把手
        Column()
          .width(40)
          .height(4)
          .borderRadius(2)
          .backgroundColor(this.palKeyFn)

        Text('拖动移动')
          .fontSize(11)
          .fontColor(this.palGloss)

        Blank()

        // 回固定键盘（工具栏「悬浮」同一动作，这里给个就近入口）
        Text('还原')
          .fontSize(12)
          .fontColor(this.palBrand)
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .borderRadius(8)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
          .onClick((): void => {
            ImeSession.toggleFloat();
          })
      }
    }
    .width('100%')
    .height(this.bottom ? FLOAT_BOTTOM_BAR_VP : FLOAT_BAR_VP)
    .padding({ left: 10, right: 8 })
    .justifyContent(this.bottom ? FlexAlign.Center : FlexAlign.Start)
    .alignItems(VerticalAlign.Center)
    .onTouch((event: TouchEvent): void => {
      // 抬起时 touches 可能已经空了，先处理松手再取手指
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        if (this.dragging) {
          PanelController.commitFloatPos();
        }
        this.dragging = false;
        return;
      }
      const t = event.touches.length > 0 ? event.touches[0] : undefined;
      if (t === undefined) {
        return;
      }
      if (event.type === TouchType.Down) {
        const pos = PanelController.floatPos();
        this.baseX = pos[0];
        this.baseY = pos[1];
        this.downX = t.displayX;
        this.downY = t.displayY;
        this.dragging = true;
      } else if (event.type === TouchType.Move && this.dragging) {
        PanelController.moveFloatTo(
          this.baseX + PanelController.vp2px(t.displayX - this.downX),
          this.baseY + PanelController.vp2px(t.displayY - this.downY));
      }
    })
  }
}
