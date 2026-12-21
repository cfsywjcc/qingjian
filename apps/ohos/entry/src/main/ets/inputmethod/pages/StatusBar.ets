/**
 * 桌面常驻悬浮状态栏（独立 STATUS_BAR 面板，docs/design/harmony-ui.md「桌面模式」第5点）。
 * 接实体键盘时常驻屏幕，显示中/英、标点全半角、设置入口；整条可拖动，位置落盘。
 * 面板尺寸/定位/显隐由 PanelController 管，这里只画内容与处理拖动。
 */
import { ImeState } from '../model/ImeState';
import { ImeSession } from '../model/ImeSession';
import { PanelController } from '../model/PanelController';
import { Glyph } from '../components/Glyph';

// 注册进 main_pages.json、由 setUiContent 加载的页面必须有且只有一个 @Entry
@Entry
@Component
struct StatusBarPage {
  @StorageProp(ImeState.CHINESE) chinese: boolean = true;
  @StorageProp(ImeState.FULL_WIDTH) fullWidth: boolean = true;
  @StorageProp(ImeState.SCHEME) scheme: string = 'pinyin26';
  @StorageProp(ImeState.PAL_KEY) palKey: string = '#FFFFFF';
  @StorageProp(ImeState.PAL_TEXT) palText: string = '#272727';
  @StorageProp(ImeState.PAL_GLOSS) palGloss: string = '#595959';
  @StorageProp(ImeState.PAL_BRAND) palBrand: string = '#6E9237';
  @StorageProp(ImeState.PAL_ON_BRAND) palOnBrand: string = '#1F221A';
  @StorageProp(ImeState.PAL_SHADOW) palShadow: string = '#BDC1BA';

  /** 拖动：按下时记触点在面板内的偏移，移动用「全局坐标 - 这个偏移」算面板左上角，
   *  绝对定位、天然跟手（对齐参考工程 statusBar.ets 的 touche.displayX - touche.x） */
  private grabX: number = 0;
  private grabY: number = 0;
  private dragging: boolean = false;

  /** 方案短名：状态栏窄，双拼/五笔/注音各取两字 */
  private schemeLabel(): string {
    if (this.scheme === 'shuangpin') {
      return '双拼';
    }
    if (this.scheme === 'wubi86') {
      return '五笔';
    }
    if (this.scheme === 'zhuyin') {
      return '注音';
    }
    if (this.scheme === 'japanese') {
      return '日语';
    }
    if (this.scheme === 'english26') {
      return '英';
    }
    return '拼音';
  }

  private toggleWidth(): void {
    // 用统一入口：写盘 + 刷 AppStorage 键面 + 同步引擎 punctuate，中文/英文标点即时切换
    ImeSession.setFullWidthPunctuation(!this.fullWidth);
  }

  /** 点方案短名在 拼音 → 双拼 → 五笔 之间循环（三个主输入方案，状态栏窄不做选择面板） */
  private cycleScheme(): void {
    const order: string[] = ['pinyin26', 'shuangpin', 'wubi86'];
    let idx = order.indexOf(this.scheme);
    idx = (idx + 1) % order.length;
    ImeSession.selectScheme(order[idx]);
  }

  build() {
    Row({ space: 2 }) {
      // 中 / 英：点一下切换，品牌底表示当前中文态
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        Text(this.chinese ? '中' : 'En')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.chinese ? this.palOnBrand : this.palText)
      }
      .width(38)
      .height(30)
      .padding(0)
      .borderRadius(8)
      .backgroundColor(this.chinese ? this.palBrand : Color.Transparent)
      .onClick((): void => {
        ImeSession.toggleChinese();
      })

      // 输入方案短名（点击进输入方式面板切换）
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        Text(this.schemeLabel())
          .fontSize(12)
          .fontColor(this.palGloss)
      }
      .height(30)
      .padding({ left: 4, right: 4 })
      .borderRadius(8)
      .backgroundColor(Color.Transparent)
      .onClick((): void => {
        this.cycleScheme();
      })

      // 标点全 / 半角（固定宽度：全角「，。」与半角「,.」字宽不同，不固定会一点一下变宽）
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        Text(this.fullWidth ? '，。' : ',.')
          .fontSize(13)
          .fontColor(this.fullWidth ? this.palText : this.palGloss)
          .textAlign(TextAlign.Center)
      }
      .width(30).height(30)
      .borderRadius(8)
      .backgroundColor(this.fullWidth ? this.palKey : Color.Transparent)
      .onClick((): void => {
        this.toggleWidth();
      })

      Blank()

      // 键盘按钮：状态栏只在桌面形态显示（进虚拟键盘后它就收起来了），
      // 所以这里永远是「进虚拟键盘」；退出虚拟键盘后状态栏重新出现
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        Glyph({
          icon: $r('sys.symbol.keyboard'),
          iconSize: 16, tint: this.palGloss
        })
      }
      .width(30)
      .height(30)
      .padding(0)
      .borderRadius(8)
      .backgroundColor(Color.Transparent)
      .onClick((): void => {
        PanelController.showSoftKeyboard();
      })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 5, right: 5 })
    .backgroundColor(this.palKey)
    .borderRadius(10)
    .shadow({ radius: 4, offsetX: 0, offsetY: 2, color: this.palShadow })
    .onTouch((event: TouchEvent): void => {
      const t = event.touches.length > 0 ? event.touches[0] : undefined;
      if (t === undefined) {
        return;
      }
      if (event.type === TouchType.Down) {
        // touche.x / y 是触点在面板内的坐标（vp），displayX / Y 是屏幕全局坐标（vp）
        this.grabX = t.x;
        this.grabY = t.y;
        this.dragging = true;
      } else if (event.type === TouchType.Move && this.dragging) {
        // 面板左上角 = 全局触点 - 面板内偏移，换成 px 交给窗口定位；拖动中不写盘，保跟手
        const x = PanelController.vp2px(t.displayX - this.grabX);
        const y = PanelController.vp2px(t.displayY - this.grabY);
        PanelController.dragStatusBar(x, y);
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        if (this.dragging) {
          this.dragging = false;
          // 抬手落盘一次：重启后恢复位置
          PanelController.commitStatusBarPos();
        }
      }
    })
  }
}
