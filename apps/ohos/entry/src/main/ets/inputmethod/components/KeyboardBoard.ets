/**
 * 字母键盘通用排版：26 键、注音、26 键符号键盘共用（kind 区分）。
 * 每行的键位由 data/KeyLayout 的 layoutRows 算好（键宽、键面在面板内的位置、左右分离）；
 * 这里只把格子铺出来，并把点击热区铺满键距、行间与两端缩进——键面本身仍按原尺寸画，
 * 只是按下时手指落在键缝里也能落到相邻的键上（旧版键缝是死区，容易点了没反应）。
 *
 * 宽屏（面板宽 ≥ SPLIT_MIN_W）时 layoutRows 把每行拆成左右两段贴两侧、中间留白，
 * 方便平板双手输入；悬浮键盘窗口本身已收窄，不再分离。
 *
 * 面板宽高、旋转后的缩放与全角标点开关都用 @StorageProp 订阅：普通变量不会随父组件
 * 更新同步，尺寸一变键面就会停在旧宽高上。键位表也由这里按 kind 重取。
 */
import { KeyCap } from './KeyCap';
import {
  BOARD_GAP,
  BOARD_PAD,
  BoardLayout,
  boardInsets,
  boardKeyH,
  boardRows,
  KeyDef,
  layoutRows,
  RowSegment,
  splitActive
} from '../data/KeyLayout';
import { ImeState } from '../model/ImeState';

@Component
export struct KeyboardBoard {
  /** 键盘形态：qwerty / zhuyin / symbolPad（同一实例内不变） */
  kind: string = 'qwerty';
  /** 面板实际宽度（vp）：由 PanelController 按屏幕密度算好 */
  @StorageProp(ImeState.PANEL_W) panelW: number = 360;
  @StorageProp(ImeState.PANEL_H) panelH: number = 272;
  @StorageProp(ImeState.MODE) mode: string = ImeState.MODE_QWERTY;
  /** 悬浮编辑框：开着且聚焦输入码时键盘切英文全键盘（同安卓 lettersOnly） */
  @StorageProp(ImeState.EDIT_OPEN) editOpen: boolean = false;
  @StorageProp(ImeState.EDIT_FIELD) editField: string = ImeState.EDIT_FIELD_TEXT;
  /** 符号键盘的中英键面 */
  @StorageProp(ImeState.CHINESE) chinese: boolean = true;
  /** 全角标点开关：变了重取键位（键面标签要换） */
  @StorageProp(ImeState.FULL_WIDTH) fullWidth: boolean = true;
  /** 悬浮键盘：窗口已收窄，不做左右分离 */
  @StorageProp(ImeState.KB_FLOAT) floating: boolean = false;

  /** 键位表缓存：一次 build 里会被问很多次，开关没变就不重复造键位对象 */
  private cachedRows: KeyDef[][] = [];
  private cachedKind: string = '';
  private cachedZh: boolean | null = null;
  private cachedFull: boolean | null = null;

  /** 输入码字段：字母直通、键面按英文（同安卓 editor.lettersOnly → qwerty(chinese = false)） */
  private lettersOnly(): boolean {
    return this.editOpen && this.editField === ImeState.EDIT_FIELD_CODE;
  }

  /** 实际用于键位表的中文态 */
  private effectiveZh(): boolean {
    return this.chinese && !this.lettersOnly();
  }

  private rows(): KeyDef[][] {
    const zh = this.effectiveZh();
    if (this.cachedKind !== this.kind || this.cachedZh !== zh
      || this.cachedFull !== this.fullWidth) {
      this.cachedRows = boardRows(this.kind, zh);
      this.cachedKind = this.kind;
      this.cachedZh = zh;
      this.cachedFull = this.fullWidth;
    }
    return this.cachedRows;
  }

  private split(): boolean {
    return !this.floating && splitActive(this.panelW);
  }

  private layout(): BoardLayout {
    return layoutRows(this.rows(), this.panelW, BOARD_GAP, BOARD_PAD,
      boardInsets(this.kind), this.split());
  }

  private keyH(): number {
    return boardKeyH(this.kind, this.panelH, this.mode === ImeState.MODE_RESIZE);
  }

  /** 一行格子高：非末行带行间（键面贴格子顶部，行间并进本行热区） */
  private rowH(rowIndex: number, rowCount: number): number {
    return this.keyH() + (rowIndex === rowCount - 1 ? 0 : BOARD_GAP);
  }

  /**
   * 键帽的复用键带上键面宽高与左边缘：ForEach 只在键变化时重建子组件，
   * 不带上尺寸的话，面板宽高或分离状态一变，键面会停在旧宽高上。
   */
  private capKey(rowIndex: number, segIndex: number, i: number, k: KeyDef,
    w: number, left: number): string {
    return `kb_${rowIndex}_${segIndex}_${i}_${k.label}_${k.data}_${Math.round(w)}_`
      + `${Math.round(left)}_${Math.round(this.keyH())}_${this.fullWidth ? 1 : 0}_`
      + `${this.effectiveZh() ? 1 : 0}`;
  }

  /**
   * 行的复用键带上几何与键位开关：ForEach 对已存在的键不会重跑 itemGenerator，
   * 不带上的话面板宽高、分离状态或全角标点一变，整行（含里面的键帽）都停在旧布局上。
   */
  private rowKey(rowIndex: number, split: boolean): string {
    return `kbrow_${rowIndex}_${Math.round(this.panelW)}_${Math.round(this.keyH())}_`
      + `${split ? 1 : 0}_${this.fullWidth ? 1 : 0}_${this.effectiveZh() ? 1 : 0}`;
  }

  build() {
    Column() {
      ForEach(this.layout().rows, (segs: RowSegment[], rowIndex: number) => {
        Row() {
          ForEach(segs, (seg: RowSegment, segIndex: number) => {
            Row({ space: BOARD_GAP }) {
              ForEach(seg.keys, (k: KeyDef, i: number) => {
                KeyCap({
                  k: k,
                  w: seg.widths[i],
                  h: this.keyH(),
                  // 键面左边缘在面板内的真值（长按气泡贴边夹紧用）
                  panelLeft: seg.lefts[i],
                  // 首末键把段内缩（板边距 + 行缩进）也并进热区，屏幕边缘不再有死区
                  hitL: i === 0 ? seg.edgeL + BOARD_GAP / 2 : BOARD_GAP / 2,
                  hitR: i === seg.keys.length - 1 ? seg.edgeR + BOARD_GAP / 2 : BOARD_GAP / 2,
                  hitB: rowIndex === this.rows().length - 1 ? 0 : BOARD_GAP
                })
              }, (k: KeyDef, i: number) => this.capKey(rowIndex, segIndex, i, k,
                seg.widths[i], seg.lefts[i]))
            }
            .width(seg.inner)
            .height('100%')
            .padding({ left: seg.edgeL, right: seg.edgeR })
            .justifyContent(seg.alignEnd ? FlexAlign.End : FlexAlign.Start)
            .alignItems(VerticalAlign.Top)
          }, (seg: RowSegment, segIndex: number) => `kbseg_${rowIndex}_${segIndex}`)
        }
        .width('100%')
        .height(this.rowH(rowIndex, this.rows().length))
        .justifyContent(FlexAlign.SpaceBetween)
        .alignItems(VerticalAlign.Top)
      }, (segs: RowSegment[], rowIndex: number) => this.rowKey(rowIndex, this.split()))
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Start)
    // 按键气泡浮在键上方（溢出键盘区、压到工具栏），整层提到工具栏之上才不被遮住
    .zIndex(1)
  }
}
