/**
 * 开源鸿蒙适配底栏（「开源鸿蒙适配」开时挂在面板最下方，全形态都显示）：
 * 商业版鸿蒙的系统底栏（切输入法 / 收起）在开源鸿蒙上没有，这里自画一条补上。
 * 左侧地球弹系统的输入法列表（InputMethodListDialog，参考 inputMethod-ohos 工具栏的做法）；
 * 右侧「写」进出手写输入模式（再次点回当前键盘形态）。
 *
 * 悬浮键盘态：底栏中间的空白位就地当底部备用拖动区（把手 +「拖动移动」），与底栏合为一体，
 * 不再另加一条 FLOAT_BOTTOM_BAR_VP 的拖动条，面板不额外增高；左右两颗按钮照常可点。
 *
 * 拖动基准用触摸点的屏幕坐标（TouchObject.displayX / displayY，vp）：窗口跟着手指走，
 * 用窗口坐标或手势累计位移都会自我抵消。拖动中不写盘，松手才落盘。
 *
 * 按钮给显式尺寸：图标不能用内部 width('100%') 的 Glyph（会撑破不定宽按钮）。
 */
import { InputMethodListDialog } from '@kit.IMEKit';
import { ImeSession } from '../model/ImeSession';
import { ImeState, OHOS_BAR_VP } from '../model/ImeState';
import { PanelController } from '../model/PanelController';

/** 底栏按钮尺寸（vp）：贴着面板圆角放，宽一点才不会被圆角裁掉一半 */
const BTN_W: number = 48;
const BTN_H: number = 32;

@Component
export struct OhosBottomBar {
  @StorageProp(ImeState.PAL_GLOSS) palGloss: string = '#595959';
  @StorageProp(ImeState.PAL_KEY_FN) palKeyFn: string = '#D3D7CC';
  @StorageProp(ImeState.PAL_TEXT) palText: string = '#272727';
  @StorageProp(ImeState.PAL_BRAND) palBrand: string = '#6E9237';
  @StorageLink(ImeState.MODE) mode: string = ImeState.MODE_QWERTY;
  /** 悬浮键盘态：底栏中间当备用拖动区，按住可移动悬浮窗口 */
  @StorageProp(ImeState.KB_FLOAT) kbFloat: boolean = false;
  /** 拖动基准：按下时的窗口落点（px）与手指的屏幕坐标（vp） */
  private baseX: number = 0;
  private baseY: number = 0;
  private downX: number = 0;
  private downY: number = 0;
  private dragging: boolean = false;
  /** 系统的输入法列表弹窗：列出设备上已装的输入法供切换 */
  private listController: CustomDialogController = new CustomDialogController({
    builder: InputMethodListDialog(),
    customStyle: true,
    maskColor: '#00000000'
  });

  /** 左：地球，弹系统输入法列表 */
  @Builder
  imeButton() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      SymbolGlyph($r('sys.symbol.globe_and_keyboard'))
        .fontSize(20)
        .fontColor([this.palGloss])
    }
    .backgroundColor(Color.Transparent)
    .width(BTN_W)
    .height(BTN_H)
    .padding(0)
    .borderRadius(10)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
    .onClick((): void => {
      this.listController.open();
    })
  }

  /** 右：手写开关，手写态下亮起；再点一次回当前键盘形态 */
  @Builder
  handwriteButton() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Text('写')
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.mode === ImeState.MODE_HANDWRITE ? this.palBrand : this.palText)
    }
    .backgroundColor(Color.Transparent)
    .width(BTN_W)
    .height(BTN_H)
    .padding(0)
    .borderRadius(10)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
    .onClick((): void => {
      ImeSession.toggleHandwrite();
    })
  }

  build() {
    Row() {
      this.imeButton()
      if (this.kbFloat) {
        // 悬浮态：中间空白位即底部拖动区（不额外增高；顶部拖动条被通知栏挡住时靠它拖回）
        Row({ space: 6 }) {
          Column()
            .width(40)
            .height(4)
            .borderRadius(2)
            .backgroundColor(this.palKeyFn)

          Text('拖动移动')
            .fontSize(11)
            .fontColor(this.palGloss)
        }
        .layoutWeight(1)
        .height('100%')
        .justifyContent(FlexAlign.Center)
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
      } else {
        Blank()
      }
      this.handwriteButton()
    }
    .width('100%')
    .height(OHOS_BAR_VP)
    .padding({ left: 8, right: 8 })
    .alignItems(VerticalAlign.Center)
  }
}
