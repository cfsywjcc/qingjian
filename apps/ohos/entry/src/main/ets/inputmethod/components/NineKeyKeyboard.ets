/**
 * 九宫格键盘（原型 K3）：左标点列（一列可上下滑，一屏 4 个）+ 3×3（分词键在 1 位）
 * + 右列 删除/重输/0，底行 符/123/空格/中/⏎，底行「符」与左列同宽（44dp）好对齐。
 * 「123」进数字九宫格：左列换成可滑的符号列，右列 删除/./@，
 * 底行 符/返回/0/空格/⏎，对齐安卓 numbers()。
 *
 * 宽屏（平板，面板宽度 ≥ 2×上限宽 960vp）上九宫格没有左右分离的形态：整块限宽 480vp
 * 并靠边（默认靠左，留白 ≥ 键盘区时才允许留白侧双击换边）；限宽后超过面板一半宽时
 * （如手机横屏 801vp，480 占 60% 已超 50%）换边没意义，直接铺满整个面板全屏显示。
 * 宽度平均分配：整块宽度平分成 5 列，左标点列、3×3 三列、右功能列同宽（`colW`）；
 * 底行按份额分宽：空格 2 份、123 与 中/英 各 0.75 份，符 / ⏎ 各 1 份（数字键盘底行对应
 * 返回 / 0 取 0.75 份）；列间距与底行行距同为 GAP。
 * 键缝与行间都并进按键热区（见 KeyCap 的 hit*），手指落在缝里也会落到相邻的键上。
 */
import { KeyCap } from './KeyCap';
import { KeyAct, KeyDef, keyboardAreaVp, nineBottomRow, nineGridRows, nineLeftCol, nineRightCol,
  numberBottomRow, numberGridRows, numberLeftCol, numberRightCol } from '../data/KeyLayout';
import { ImeState } from '../model/ImeState';
import { ImeSession } from '../model/ImeSession';

const BOARD_PAD: number = 4;
const GAP: number = 3.5;
const BOTTOM_GAP: number = 5;
/** 底行与上面三行一样按可用高度等比分配（4 行平分，基准态≈50vp，与旧固定值一致） */
/** 宽屏上的最大宽度（vp）：再宽就只是把 3×3 拉大，并排放不下更多信息 */
const MAX_BOARD_W: number = 480;
/** 3×3 与右列的行数 */
const GRID_ROWS: number = 3;
/** 双击判定：两次按下之间的最长间隔（ms）与最大位移（vp） */
const DOUBLE_TAP_MS: number = 400;
const DOUBLE_TAP_SLOP: number = 56;

@Component
export struct NineKeyKeyboard {
  /** 面板实际宽度（vp）：由 PanelController 按屏幕密度算好 */
  @StorageProp(ImeState.PANEL_W) panelW: number = 360;
  @StorageProp(ImeState.PANEL_H) panelH: number = 272;
  @StorageProp(ImeState.MODE) mode: string = ImeState.MODE_NINE;
  /** 九宫格靠左 / 靠右（宽屏留白侧双击切换，默认靠左） */
  @StorageProp(ImeState.NINE_SIDE) side: string = 'left';
  @StorageProp(ImeState.PAL_GLOSS) palGloss: string = '#595959';
  /** 双击判定：上一次「点」（按下+抬起都在留白区）的时间与屏幕绝对 x */
  private lastTap: number = 0;
  private lastTapX: number = 0;
  /** 本次按下是否落在留白区内、按下时的屏幕绝对 x（用于排除滑向键盘区的手势） */
  private blankDown: boolean = false;
  private blankDownX: number = 0;

  /** 数字九宫格：键位表整组换成数字那套 */
  private isPad(): boolean {
    return this.mode === ImeState.MODE_NUMBER;
  }

  private leftCol(): KeyDef[] {
    return this.isPad() ? numberLeftCol() : nineLeftCol();
  }

  private gridRows(): KeyDef[][] {
    return this.isPad() ? numberGridRows() : nineGridRows();
  }

  private rightCol(): KeyDef[] {
    return this.isPad() ? numberRightCol() : nineRightCol();
  }

  private bottomRow(): KeyDef[] {
    return this.isPad() ? numberBottomRow() : nineBottomRow();
  }

  /** 底行各键的宽度份额：空格占 2 份、123 与 中/英 各 0.75 份，符 / ⏎（数字键盘的返回、0）各 1 份。
   *  按份额平分底行可用宽度（总份额 5.5），空间留给最常用的空格。 */
  private bottomShare(k: KeyDef): number {
    if (k.act === KeyAct.SPACE) {
      return 2;
    }
    if (k.act === KeyAct.NUMBER || k.act === KeyAct.CHINESE || k.act === KeyAct.BACK_PANEL) {
      return 0.75;
    }
    return 1;
  }

  /** 底行每键宽（vp）：按 `bottomShare` 份额平分底行可用宽度（行间距同列 GAP） */
  private bottomWidths(): number[] {
    const row = this.bottomRow();
    let shareSum = 0;
    for (let i = 0; i < row.length; i++) {
      shareSum += this.bottomShare(row[i]);
    }
    const avail = Math.max(20, this.boardW() - BOARD_PAD * 2 - GAP * (row.length - 1));
    const unit = shareSum > 0 ? avail / shareSum : 0;
    const out: number[] = [];
    for (let i = 0; i < row.length; i++) {
      out.push(Math.max(12, unit * this.bottomShare(row[i])));
    }
    return out;
  }

  /** 键盘区高度（vp）：面板总高减去顶部条与开源鸿蒙底栏 */
  private areaH(): number {
    return keyboardAreaVp(this.panelH, this.mode === ImeState.MODE_RESIZE);
  }

  /** 键盘整块宽度：只有限宽后仍不超过面板一半（留白更宽，换边才有意义）时才限宽
   *  480vp 靠边放、留白侧双击换边；否则（如手机横屏 801vp：480 已占 60%）换边没意义，
   *  直接铺满整个面板（全屏显示），不白留一条空白。 */
  private boardW(): number {
    const capped = Math.min(this.panelW, MAX_BOARD_W);
    return capped * 2 <= this.panelW ? capped : this.panelW;
  }

  /** 单列宽（vp）：整个键盘宽度平均分成 5 列——左标点列 + 3×3 三列 + 右功能列同宽，
   *  全宽显示时不再出现「中间 3 列拉得很宽、左右两列很窄」的比例失衡。
   *  5 列之间共 4 个 GAP（左列与 3×3 间、3×3 内两处、右列与 3×3 间）。 */
  private colW(): number {
    return Math.max(20, (this.boardW() - BOARD_PAD * 2 - GAP * 4) / 5);
  }

  /** 左列宽（与 3×3 每列同宽） */
  private sideW(): number {
    return this.colW();
  }

  /** 右列宽（与 3×3 每列同宽） */
  private rightW(): number {
    return this.colW();
  }

  /** 键盘左边缘在面板内的 x：靠左 0，靠右贴右边（宽屏留白集中在另一侧） */
  private boardLeft(): number {
    if (this.panelW <= this.boardW()) {
      return 0;
    }
    return this.side === 'right' ? this.panelW - this.boardW() : 0;
  }

  /** 留白宽度（vp）：宽屏上键盘没铺满的那一侧 */
  private blankW(): number {
    return Math.max(0, this.panelW - this.boardW());
  }

  /** 左右切换（留白侧双击换边）开不开：只有实际键盘区不超过面板一半宽（留白 ≥ 键盘区）
   *  时才开；键盘区超过 50% 宽度（如手机横屏 480/801≈60%）时换边没有意义——此时
   *  `boardW()` 直接铺满面板（全屏显示），既不留白也不给换边提示与手势。 */
  private canSwitchSide(): boolean {
    return this.blankW() > 0 && this.blankW() >= this.boardW();
  }

  private gridW(): number {
    return Math.max(60, this.boardW() - BOARD_PAD * 2 - this.sideW() - this.rightW() - GAP * 2);
  }

  private cellW(): number {
    return (this.gridW() - GAP * 2) / 3;
  }

  /** 底行高（vp）：跟上面三行一起按可用高度等比分配——底行 1 行 + 上区 3 行平分，
   *  扣掉行间（上区 2 个 GAP + 底行上方 BOTTOM_GAP）后每行同高。
   *  旧版底行固定 50vp，横屏/矮面板时上面三行被挤到 ~26vp、底行却仍占 50vp，比例失衡。 */
  private bottomH(): number {
    return Math.max(0, (this.areaH() - GAP * 2 - BOTTOM_GAP) / 4);
  }

  /** 上半区高度（含左列、3×3、右列）：严格由可用高度减掉按比例分到的底行得出，
   *  不设下限硬撑——硬撑（旧代码 Math.max(120, …)）会让内容总高超过容器，底行被压到导航条下面。 */
  private topH(): number {
    return Math.max(0, this.areaH() - this.bottomH() - BOTTOM_GAP);
  }

  private cellH(): number {
    return (this.topH() - GAP * 2) / 3;
  }

  private leftCellH(): number {
    return (this.topH() - GAP * 3) / 4;
  }

  /** 3×3 区左边缘在面板内的 x（长按气泡贴边夹紧要用真值） */
  private gridLeft(): number {
    return this.boardLeft() + BOARD_PAD + this.sideW() + GAP;
  }

  /** 一个格键左边缘在面板内的 x */
  private gridKeyLeft(col: number): number {
    return this.gridLeft() + col * (this.cellW() + GAP);
  }

  /** 左列：一列可上下滑的按键（九宫格是标点，数字键盘是符号），一屏 4 个。
   *  列里的键不接管滑动（cursorDrag: false），上下滑留给 Scroll；
   *  键高外扩一格键距、键宽外扩到列右侧的缝，缝里点按也落到相邻键上。 */
  @Builder
  sideColumn() {
    Scroll() {
      Column({ space: GAP }) {
        ForEach(this.leftCol(), (k: KeyDef, idx: number) => {
          KeyCap({
            k: k, w: this.sideW(), h: this.leftCellH(), cursorDrag: false,
            hitR: GAP, hitB: GAP
          })
        }, (k: KeyDef, idx: number) =>
          `side_${this.mode}_${idx}_${k.data}_${k.label}_${Math.round(this.leftCellH())}_`
            + `${Math.round(this.sideW())}`)
      }
      .width(this.sideW() + GAP)
      .alignItems(HorizontalAlign.Start)
    }
    .width(this.sideW() + GAP)
    .height('100%')
    .scrollBar(BarState.Off)
    .scrollable(ScrollDirection.Vertical)
    .edgeEffect(EdgeEffect.None)
  }

  /** 留白区的提示与双击热区：toSide 是双击后键盘要挪过去的一侧（左留白→left，右留白→right）。
   *  onTouch 只挂在这一块上，键盘输入区收不到切边手势，就不会「蔓延」到按键上。 */
  @Builder
  blankCell(toSide: string) {
    Column() {
      Text(toSide === 'left' ? '双击切到左边' : '双击切到右边')
        .fontSize(12)
        .fontColor(this.palGloss)
        .opacity(0.6)
        .maxLines(1)
    }
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .onTouch((event: TouchEvent): void => {
      this.onBlankTouch(event, toSide);
    })
  }

  /**
   * 留白区双击换边：监听只挂在留白 Cell 上（见 blankCell），键盘按键区收不到事件。
   * 目标侧由留白块所在侧直接给定，不用 t.x 与 PANEL_W 反推（横屏 PANEL_W 陈旧会判错边）。
   *
   * 关键：切边只在「抬起」时做，且必须按下与抬起都在同一块留白区内。
   * 若在 Down 就切边，键盘会瞬间挪到手指下方，这次触摸的后续 Up 就落到输入区按键上
   * ——这正是横屏留白很宽时「切边手势蔓延到输入区」误触的根因。
   * 用屏幕绝对坐标 displayX 判定位移，避免切边后组件换侧导致局部坐标跳变。
   */
  private onBlankTouch(event: TouchEvent, toSide: string): void {
    const t = event.touches.length > 0 ? event.touches[0] : undefined;
    if (t === undefined) {
      return;
    }
    if (event.type === TouchType.Down) {
      this.blankDown = true;
      this.blankDownX = t.displayX;
      return;
    }
    if (event.type === TouchType.Cancel) {
      this.blankDown = false;
      return;
    }
    if (event.type !== TouchType.Up || !this.blankDown) {
      return;
    }
    this.blankDown = false;
    // 按下到抬起滑出留白区（可能落到键盘按键上）就不算这次点击，杜绝蔓延误触
    if (Math.abs(t.displayX - this.blankDownX) >= DOUBLE_TAP_SLOP) {
      this.lastTap = 0;
      return;
    }
    const now = Date.now();
    if (now - this.lastTap < DOUBLE_TAP_MS && Math.abs(t.displayX - this.lastTapX) < DOUBLE_TAP_SLOP) {
      // 抬手后才切边：此刻手指已离开屏幕，键盘挪位不会让本次触摸落到输入区
      this.lastTap = 0;
      ImeSession.setNineSide(toSide);
    } else {
      this.lastTap = now;
      this.lastTapX = t.displayX;
    }
  }

  build() {
    Row() {
      // 靠右时留白在左边，提示也放左边（双击这块切回左）
      if (this.side === 'right' && this.canSwitchSide()) {
        this.blankCell('left')
      }

      Column() {
      // 三段之间不留 Row 间隙：列缝并进相邻列的宽度与按键热区（视觉位置不变）
      Row() {
        this.sideColumn()

        // 中间 3×3：行高含行间（键面贴顶），行间并进按键热区
        Column() {
          ForEach(this.gridRows(), (row: KeyDef[], rowIndex: number) => {
            Row({ space: GAP }) {
              ForEach(row, (k: KeyDef, colIndex: number) => {
                KeyCap({
                  k: k, w: this.cellW(), h: this.cellH(),
                  // 数字键有长按气泡（选字母 / 数字），气泡比键宽要贴边夹紧
                  panelLeft: this.gridKeyLeft(colIndex),
                  hitL: colIndex === 0 ? 0 : GAP / 2,
                  hitR: colIndex === row.length - 1 ? 0 : GAP / 2,
                  hitB: rowIndex === GRID_ROWS - 1 ? 0 : GAP
                })
              }, (k: KeyDef, colIndex: number) =>
                `g_${this.mode}_${rowIndex}_${colIndex}_${Math.round(this.cellW())}_`
                  + `${Math.round(this.cellH())}_${Math.round(this.gridKeyLeft(colIndex))}`)
            }
            .width('100%')
            .height(this.cellH() + (rowIndex === GRID_ROWS - 1 ? 0 : GAP))
            .alignItems(VerticalAlign.Top)
          }, (row: KeyDef[], rowIndex: number) =>
            // 行高/格宽也算进复用键：ForEach 不重跑已有项，面板尺寸变了要整行重建
            `gr_${this.mode}_${rowIndex}_${Math.round(this.cellW())}_${Math.round(this.cellH())}`)
        }
        .width(this.gridW())
        .height('100%')

        // 右列（与底行回车键同宽）：左内衬一格键距，键面位置不变，缝并进按键热区
        Column({ space: GAP }) {
          ForEach(this.rightCol(), (k: KeyDef, idx: number) => {
            KeyCap({
              k: k, w: this.rightW(), h: this.cellH(),
              hitL: GAP,
              hitB: idx === GRID_ROWS - 1 ? 0 : GAP
            })
          }, (k: KeyDef, idx: number) =>
            `r_${this.mode}_${idx}_${k.label}_${Math.round(this.cellH())}_${Math.round(this.rightW())}`)
        }
        .width(this.rightW() + GAP)
        .height('100%')
        .padding({ left: GAP })
      }
      .width('100%')
      .height(this.topH())
      .alignItems(VerticalAlign.Top)

      // 底行：行高含上方行间（键面贴底），行间并进按键热区；键高随可用高度等比分配，
      // 键宽与上面 5 列平均分配一致（同 GAP，键边与列边对齐）
      Row({ space: GAP }) {
        ForEach(this.bottomRow(), (k: KeyDef, idx: number) => {
          KeyCap({
            k: k,
            w: this.bottomWidths()[idx],
            h: this.bottomH(),
            hitL: idx === 0 ? 0 : GAP / 2,
            hitR: idx === this.bottomRow().length - 1 ? 0 : GAP / 2,
            hitT: BOTTOM_GAP
          })
        }, (k: KeyDef, idx: number) =>
          `b_${this.mode}_${idx}_${k.label}_${Math.round(this.bottomWidths()[idx])}_${Math.round(this.bottomH())}`)
      }
      .width('100%')
      .height(this.bottomH() + BOTTOM_GAP)
      .alignItems(VerticalAlign.Bottom)
    }
    .width(this.boardW())
    .height('100%')
    .padding({ left: BOARD_PAD, right: BOARD_PAD })
    .justifyContent(FlexAlign.Start)
    // 按键气泡浮在键上方（溢出键盘区、压到工具栏），键盘整块提到提示文字之上
    .zIndex(1)

      // 靠左时留白在右边，提示放右边（双击这块切到右）
      if (this.side !== 'right' && this.canSwitchSide()) {
        this.blankCell('right')
      }
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(this.side === 'right' ? FlexAlign.End : FlexAlign.Start)
    .alignItems(VerticalAlign.Top)
    // 按键气泡浮在键上方（溢出键盘区、压到工具栏），整层提到工具栏之上才不被遮住
    .zIndex(1)
    // 双击切边的 onTouch 已下移到留白 Cell 自己（见 blankCell），这里不再接收手势
  }
}
