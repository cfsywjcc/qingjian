/**
 * 编辑面板（原样复刻简单输入法的编辑页，配色换成青简键盘主题）：
 * 左侧 45° 旋转的十字光标圆盘（四个圆角扇形拼成一个圆，长按连发挪光标；
 * 中心「选择」切换挪光标 / 扩选文本），下方 到开头 / 到末尾；
 * 右侧 全选 / 删除 / 剪切 / 换行 / 复制 / 粘贴 / 左定位 / 右定位（宽屏 3 列，其余 2 列）。
 * 左定位 / 右定位先后打点，两点都定了就按区间选中。
 * 进面板时组字已在 ImeSession.openEdit() 清掉，这里操作的都是输入框里已上屏的文本。
 */
import { inputMethodEngine } from '@kit.IMEKit';
import { ImeSession } from '../model/ImeSession';
import { ImeState } from '../model/ImeState';
import { PanelController } from '../model/PanelController';
import { KeyRepeat } from '../model/KeyRepeat';
import { PanelHead } from './PanelHead';
import { Glyph } from './Glyph';

/** 圆盘直径（vp），面板内容区高不足 200 时按比例缩 */
const DIAMETER: number = 150;
/** 到开头 / 到末尾单次循环步进上限 */
const EDGE_STEPS: number = 300;

@Component
export struct EditPanel {
  /** 中心「选择」：开着时光标移动变成按方向扩选文本 */
  @State choice: boolean = false;
  /** 左定位 / 右定位打点状态（右列表里的高亮跟这两个走） */
  @State start: boolean = false;
  @State end: boolean = false;
  @State iw: number = 1080;
  @State ih: number = 1920;
  @State diameter: number = DIAMETER;
  @StorageProp(ImeState.PAL_KEY) palKey: string = '#FFFFFF';
  @StorageProp(ImeState.PAL_PRESSED) palPressed: string = '#D3D7CC';
  @StorageProp(ImeState.PAL_ON_BRAND) palOnBrand: string = '#1F221A';
  @StorageProp(ImeState.PAL_BRAND) palBrand: string = '#6E9237';
  @StorageProp(ImeState.PAL_SHADOW) palShadow: string = '#BDC1BA';
  @StorageProp(ImeState.PAL_TEXT) palText: string = '#272727';
  @StorageProp(ImeState.PAL_GLOSS) palGloss: string = '#595959';

  private readonly padItems: string[] = ['上', '右', '左', '下'];
  private readonly butList: string[] =
    ['全选', '删除', '剪切', '换行', '复制', '粘贴', '左定位', '右定位'];
  /** 左定位 / 右定位打下的两个下标 */
  private startIndex: number = 0;
  private endIndex: number = 0;
  /** 十字键长按连发；同一时刻只按得下一个方向，单实例复用 */
  private repeat: KeyRepeat = new KeyRepeat();
  /** 「删除」长按连删（节奏同删除键连删） */
  private delRepeat: KeyRepeat = new KeyRepeat();
  /** 到开头 / 到末尾的异步循环进行中标记：防重入 */
  private edgeRunning: boolean = false;

  aboutToDisappear(): void {
    this.repeat.stop();
    this.delRepeat.stop();
    this.edgeRunning = false;
    this.start = false;
    this.end = false;
  }

  /** 圆盘第 index 格的外层旋转角（同简单输入法：0 / 90 / -90 / -180，叠上 List 的 45° 正好拼成圆） */
  private padRot(index: number): number {
    return index > 1 ? (1 - index) * 90 : index * 90;
  }

  /** 圆盘第 index 格对应的光标方向（同 InputClient.moveCursor：1 上 / 2 下 / 3 左 / 4 右） */
  private padDir(index: number): number {
    const dirs: number[] =
      [ImeSession.CURSOR_UP, ImeSession.CURSOR_RIGHT, ImeSession.CURSOR_LEFT, ImeSession.CURSOR_DOWN];
    return dirs[index];
  }

  /** 十字键走一步：选择模式下按方向扩选，否则挪光标 */
  private step(direction: number): void {
    if (this.choice) {
      PanelController.selectByMovement(direction);
    } else {
      ImeSession.moveCursor(direction);
    }
  }

  /** 十字键按下：先走一步，长按 420ms 后连发（KeyRepeat 节奏同删除键连删） */
  private holdStart(direction: number): void {
    this.step(direction);
    this.repeat.start((): void => {
      this.step(direction);
    });
  }

  private holdEnd(): void {
    this.repeat.stop();
  }

  /** 睡 ms 毫秒（到开头 / 末尾的循环要等框架把光标挪完再读下标） */
  private sleep(ms: number): Promise<void> {
    return new Promise((resolve: () => void) => {
      setTimeout(resolve, ms);
    });
  }

  /** 到开头 / 到末尾：按方向连挪，每 10 步读一次光标下标，不再变化就到头了；
   *  选择模式下走 selectByMovement（把这段文字扩选出来） */
  private async gotoEdge(end: boolean): Promise<void> {
    if (this.edgeRunning) {
      return;
    }
    this.edgeRunning = true;
    try {
      const direction = end ? ImeSession.CURSOR_RIGHT : ImeSession.CURSOR_LEFT;
      let last = -2;
      for (let i = 0; i < EDGE_STEPS; i++) {
        this.step(direction);
        if (i % 10 === 9) {
          await this.sleep(5);
          const index = await PanelController.getTextIndexAtCursor();
          if (index < 0 || index === last) {
            break;
          }
          last = index;
        }
      }
    } finally {
      this.edgeRunning = false;
    }
  }

  /** 左定位 / 右定位：打点记下当前光标下标；两点都定了就按区间选中并复位 */
  private async tapAnchor(left: boolean): Promise<void> {
    if (left) {
      this.start = !this.start;
    } else {
      this.end = !this.end;
    }
    const index = await PanelController.getTextIndexAtCursor();
    if (index >= 0) {
      if (left) {
        this.startIndex = index;
      } else {
        this.endIndex = index;
      }
      if (this.start && this.end) {
        PanelController.selectByRange(this.startIndex, this.endIndex);
        this.start = false;
        this.end = false;
      }
    }
  }

  /** 右列表按钮：左定位 / 右定位打点中用品牌色高亮 */
  private actColor(index: number): ResourceColor {
    if ((this.start && index === 6) || (this.end && index === 7)) {
      return this.palBrand;
    }
    return this.palText;
  }

  /** 圆盘扇形一枚：圆角只留在左上，外层按格转 90° 的倍数，叠上 List 的 45° 拼成整圆；
   *  内层箭头整体再转 -45°，四个方向正好指 上 / 右 / 左 / 下 */
  @Builder
  padBtn(index: number) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Glyph({
        icon: $r('sys.symbol.chevron_up'),
        iconSize: 23,
        tint: this.choice ? this.palBrand : this.palText
      })
        .rotate({ angle: -45 })
    }
    .height(this.diameter * 0.5)
    .width(this.diameter * 0.5)
    .backgroundColor(this.palKey)
    .clip(true)
    .borderRadius({ topLeft: this.diameter * 0.5 })
    .rotate({ angle: this.padRot(index) })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.holdStart(this.padDir(index));
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.holdEnd();
      }
    })
  }

  /** 圆盘中心「选择」：开着文字用品牌色 */
  @Builder
  choiceBtn() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Text('选择')
        .textAlign(TextAlign.Center)
        .width('100%')
        .height('100%')
        .fontSize(14)
        .fontColor(this.choice ? this.palBrand : this.palText)
    }
    .borderRadius(this.diameter * 0.21)
    .height(this.diameter * 0.42)
    .width(this.diameter * 0.42)
    .position({ x: this.diameter * 0.29, y: this.diameter * 0.29 })
    .borderWidth(1)
    .borderColor(this.palShadow)
    .backgroundColor(this.palKey)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
    .onClick((): void => {
      this.choice = !this.choice;
    })
  }

  /** 到开头 / 到末尾（图标键，同参考页尺寸） */
  @Builder
  edgeBtn(icon: Resource, desc: string, end: boolean) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Glyph({ icon: icon, iconSize: 20, tint: this.palText })
    }
    .borderRadius(this.diameter * 0.21)
    .height(this.diameter * 0.32)
    .width(this.diameter * 0.32)
    .backgroundColor(this.palKey)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
    .onClick((): void => {
      this.gotoEdge(end);
    })
  }

  /** 右列表一枚按钮；「删除」按下即删、长按连删（走 onTouch），其余照常点按 */
  @Builder
  actBtn(item: string, index: number) {
    ListItem() {
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        Text(item)
          .textAlign(TextAlign.Center)
          .width('100%')
          .height('100%')
          .fontSize(16)
          .fontColor(this.actColor(index))
      }
      .backgroundColor(this.palKey)
    }
    .width(this.diameter * 0.6)
    .height((this.iw > 2.8 * this.diameter) ? '32%' : '25%')
    .padding({ left: 5, top: 5 })
    .onClick((): void => {
      if (index === 0) {
        PanelController.sendExtendAction(inputMethodEngine.ExtendAction.SELECT_ALL);
      } else if (index === 2) {
        PanelController.sendExtendAction(inputMethodEngine.ExtendAction.CUT);
      } else if (index === 3) {
        // 固定发换行（enterKeyType 8），不随输入框的「发送 / 搜索」变
        PanelController.sendNewline();
      } else if (index === 4) {
        PanelController.sendExtendAction(inputMethodEngine.ExtendAction.COPY);
      } else if (index === 5) {
        PanelController.sendExtendAction(inputMethodEngine.ExtendAction.PASTE);
      } else if (index === 6) {
        this.tapAnchor(true);
      } else if (index === 7) {
        this.tapAnchor(false);
      }
    })
    .onTouch((event: TouchEvent): void => {
      if (index !== 1) {
        return;
      }
      if (event.type === TouchType.Down) {
        // 删光标前一个字符（OpenHarmony 的 Forward 指光标前），长按 420ms 后连删
        PanelController.deleteForward(1);
        this.delRepeat.start((): void => {
          PanelController.deleteForward(1);
        });
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.delRepeat.stop();
      }
    })
  }

  build() {
    Column() {
      PanelHead({
        title: '编辑',
        onBack: (): void => {
          ImeSession.backToPrevMode();
        }
      })

      Row() {
        // 左：光标圆盘 + 中心「选择」，下面 到开头 / 到末尾
        Column() {
          Stack() {
            List() {
              ForEach(this.padItems, (item: string, index: number) => {
                this.padBtn(index)
              }, (item: string) => `pad_${item}`)
            }
            .rotate({ angle: 45 })
            .lanes(2)
            .clip(true)
            .height(this.diameter)
            .width(this.diameter)

            this.choiceBtn()
          }

          Row() {
            this.edgeBtn($r('sys.symbol.arrow_left_to_line'), '到开头', false)
            this.edgeBtn($r('sys.symbol.arrow_right_to_line'), '到末尾', true)
          }
          .width(this.diameter)
          .height(this.diameter * 0.32)
          .justifyContent(FlexAlign.SpaceBetween)
          .margin({ top: 4 })
        }
        .height('100%')
        .justifyContent(FlexAlign.Center)

        Blank()

        Column() {
          List() {
            ForEach(this.butList, (item: string, index: number) => {
              this.actBtn(item, index)
            }, (item: string) => `act_${item}`)
          }
          .lanes((this.iw > 2.8 * this.diameter) ? 3 : 2)
          .height('100%')
          .width((this.iw > 2.8 * this.diameter) ? (this.diameter * 1.8) : (this.diameter * 1.2))
        }
        .height('100%')
      }
      .width('100%')
      .height('100%')
      .layoutWeight(1)
      .padding({ left: 8, right: 8 })
      .onAreaChange((oldValue: Area, newValue: Area): void => {
        if (oldValue.width !== newValue.width || oldValue.height !== newValue.height) {
          this.ih = Number(newValue.height);
          this.iw = Number(newValue.width);
          this.diameter = this.ih < 200 ? this.ih / 1.32 : DIAMETER;
        }
      })
    }
    .width('100%')
    .height('100%')
    .padding({ bottom: 6 })
  }
}
