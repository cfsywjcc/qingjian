/**
 * 开发期面板预览页：不走输入法框架，直接按面板尺寸挂各形态，
 * 用来截图校对布局（真机自检用）。
 */
import { display } from '@kit.ArkUI';
import { TopBar } from '../inputmethod/components/TopBar';
import { CandidateBar } from '../inputmethod/components/CandidateBar';
import { QwertyKeyboard } from '../inputmethod/components/QwertyKeyboard';
import { ZhuyinKeyboard } from '../inputmethod/components/ZhuyinKeyboard';
import { NineKeyKeyboard } from '../inputmethod/components/NineKeyKeyboard';
import { SymbolPadKeyboard } from '../inputmethod/components/SymbolPadKeyboard';
import { SymbolPanel } from '../inputmethod/components/SymbolPanel';
import { CandidateExpand } from '../inputmethod/components/CandidateExpand';
import { EmojiPanel } from '../inputmethod/components/EmojiPanel';
import { ClipboardPanel } from '../inputmethod/components/ClipboardPanel';
import { PhraseEditor } from '../inputmethod/components/PhraseEditor';
import { PiecesPanel } from '../inputmethod/components/PiecesPanel';
import { KeyboardPicker } from '../inputmethod/components/KeyboardPicker';
import { FunctionsPanel } from '../inputmethod/components/FunctionsPanel';
import { FullKeyboardPanel } from '../inputmethod/components/FullKeyboardPanel';
import { ToolbarTune } from '../inputmethod/components/ToolbarTune';
import { ResizeOverlay } from '../inputmethod/components/ResizeOverlay';
import { NoticeBar } from '../inputmethod/components/NoticeBar';
import { EDITOR_AREA_VP, ImeState } from '../inputmethod/model/ImeState';
import { ImeSession } from '../inputmethod/model/ImeSession';

/** 100% 档面板高度预览基准（vp）：原 272 × 0.9（90% 档重定义为 100% 档） */
const PREVIEW_HEIGHT_VP: number = 245;

@Entry
@Component
struct PanelPreview {
  @StorageLink(ImeState.MODE) mode: string = ImeState.MODE_QWERTY;
  @StorageLink(ImeState.HAS_COMPOSITION) hasComposition: boolean = false;
  @StorageLink(ImeState.KB_SCALE) kbScale: number = 1;
  /** 悬浮编辑框（预览页直接按 EDIT_OPEN 叠加在面板上，与真机一致） */
  @StorageProp(ImeState.EDIT_OPEN) editOpen: boolean = false;
  @StorageProp(ImeState.PAL_BOARD) palBoard: string = '#E7EBE3';
  /** 预览注音键盘用：切方案 chip 改这里，键盘派发跟着换 */
  @StorageProp(ImeState.SCHEME) scheme: string = 'pinyin26';
  @StorageProp(ImeState.CHINESE) chinese: boolean = true;

  private useZhuyin(): boolean {
    return this.scheme === 'zhuyin' && this.chinese;
  }

  aboutToAppear(): void {
    ImeSession.init();
    // 预览页不在输入法框架里，自己按屏幕密度算一份面板宽度，跟真机面板对齐
    try {
      const dis = display.getDefaultDisplaySync();
      const density = dis.densityDPI > 0 ? dis.densityDPI / 160 : 3;
      AppStorage.setOrCreate(ImeState.PANEL_W, dis.width / density);
    } catch (err) {
      // 取不到屏幕信息就沿用默认宽度
    }
    AppStorage.setOrCreate<string[]>(ImeState.CANDIDATE_KEY,
      ['你好', '拟好', '你号', '倪浩', '泥壕', '逆号']);
    AppStorage.setOrCreate(ImeState.PREEDIT, "ni'hao");
    AppStorage.setOrCreate(ImeState.CLIP_OPEN, 0);
    // 悬浮编辑框的样例内容（预览页点「悬浮编辑」直接看效果）
    AppStorage.setOrCreate(ImeState.EDIT_OPEN, false);
    AppStorage.setOrCreate(ImeState.EDIT_KIND, 'phrase');
    AppStorage.setOrCreate(ImeState.EDIT_INDEX, 0);
    AppStorage.setOrCreate(ImeState.EDIT_TEXT, '12345');
    AppStorage.setOrCreate(ImeState.EDIT_MAX, 500);
    AppStorage.setOrCreate(ImeState.EDIT_CURSOR, 5);
    AppStorage.setOrCreate(ImeState.EDIT_GROUP, '默认');
    AppStorage.setOrCreate<string[]>(ImeState.EDIT_GROUPS, ['默认']);
    AppStorage.setOrCreate(ImeState.PANEL_H, PREVIEW_HEIGHT_VP);
    ImeSession.addClip('cbc5c94562c1757126aa7bd36ae414f5c7abda6');
    ImeSession.addClip('明天下午三点在会议室对齐鸿蒙端的键盘布局，记得带上原型图。');
    ImeSession.addPhrase('收到，我稍后回复你。', 'sd');
  }

  private isKeyboardMode(): boolean {
    return this.mode === ImeState.MODE_QWERTY || this.mode === ImeState.MODE_NINE
      || this.mode === ImeState.MODE_NUMBER || this.mode === ImeState.MODE_SYMBOL_PAD
      || this.mode === ImeState.MODE_RESIZE || this.mode === ImeState.MODE_FULLKB
      || this.mode === ImeState.MODE_VOICE_NOTICE;
  }

  /** 悬浮编辑框预览 chip：开 / 关叠加层并同步键区高度基准（面板总高加了 190） */
  private toggleEditorPreview(): void {
    const next = !this.editOpen;
    AppStorage.setOrCreate(ImeState.EDIT_OPEN, next);
    if (next) {
      this.mode = ImeState.MODE_QWERTY;
    }
    AppStorage.setOrCreate(ImeState.PANEL_H, PREVIEW_HEIGHT_VP + (next ? EDITOR_AREA_VP : 0));
  }

  @Builder
  chip(label: string, m: string) {
    Text(label)
      .fontSize(11)
      .fontColor(this.mode === m ? $r('app.color.set_on_brand') : $r('app.color.set_text'))
      .backgroundColor(this.mode === m ? $r('app.color.set_brand') : $r('app.color.set_fill'))
      .padding({ left: 7, right: 7, top: 3, bottom: 3 })
      .borderRadius(6)
      .margin({ right: 5, bottom: 5 })
      .onClick((): void => {
        this.mode = m;
      })
  }

  /** 连方案一起切的 chip（26 键 / 注音） */
  @Builder
  schemeChip(label: string, m: string, scheme: string) {
    Text(label)
      .fontSize(11)
      .fontColor(this.mode === m && this.scheme === scheme
        ? $r('app.color.set_on_brand') : $r('app.color.set_text'))
      .backgroundColor(this.mode === m && this.scheme === scheme
        ? $r('app.color.set_brand') : $r('app.color.set_fill'))
      .padding({ left: 7, right: 7, top: 3, bottom: 3 })
      .borderRadius(6)
      .margin({ right: 5, bottom: 5 })
      .onClick((): void => {
        AppStorage.setOrCreate(ImeState.SCHEME, scheme);
        this.mode = m;
      })
  }

  build() {
    Column() {
      Flex({ wrap: FlexWrap.Wrap }) {
        this.schemeChip('26键', ImeState.MODE_QWERTY, 'pinyin26')
        this.schemeChip('注音', ImeState.MODE_QWERTY, 'zhuyin')
        this.chip('九宫格', ImeState.MODE_NINE)
        this.chip('数字键', ImeState.MODE_NUMBER)
        this.chip('符号键', ImeState.MODE_SYMBOL_PAD)
        this.chip('符号', ImeState.MODE_SYMBOL)
        this.chip('展开', ImeState.MODE_EXPAND)
        this.chip('表情', ImeState.MODE_EMOJI)
        this.chip('剪贴板', ImeState.MODE_CLIPBOARD)
        Text('悬浮编辑')
          .fontSize(11)
          .fontColor(this.editOpen ? $r('app.color.set_on_brand') : $r('app.color.set_text'))
          .backgroundColor(this.editOpen ? $r('app.color.set_brand') : $r('app.color.set_fill'))
          .padding({ left: 7, right: 7, top: 3, bottom: 3 })
          .borderRadius(6)
          .margin({ right: 5, bottom: 5 })
          .onClick((): void => {
            this.toggleEditorPreview();
          })
        this.chip('拆词', ImeState.MODE_PIECES)
        this.chip('输入方式', ImeState.MODE_PICKER)
        this.chip('功能', ImeState.MODE_FUNCTIONS)
        this.chip('全键盘', ImeState.MODE_FULLKB)
        this.chip('工具栏', ImeState.MODE_TOOLBAR_TUNE)
        this.chip('高度', ImeState.MODE_RESIZE)
        this.chip('语音提示', ImeState.MODE_VOICE_NOTICE)
        this.chip('候选条', 'cand')
      }
      .width('100%')
      .padding(8)

      Blank()

      Column() {
        if (this.editOpen) {
          PhraseEditor()
        }
        Column() {
          if (this.isKeyboardMode() || this.mode === 'cand') {
            if (this.mode === ImeState.MODE_VOICE_NOTICE) {
              NoticeBar()
            } else if (this.hasComposition || this.mode === 'cand') {
              CandidateBar()
            } else {
              TopBar()
            }
            if (this.mode === ImeState.MODE_FULLKB) {
              FullKeyboardPanel()
            } else if (this.mode === ImeState.MODE_RESIZE) {
              ResizeOverlay()
              if (this.useZhuyin()) {
                ZhuyinKeyboard()
              } else {
                QwertyKeyboard()
              }
            } else if (this.mode === ImeState.MODE_NINE || this.mode === ImeState.MODE_NUMBER) {
              NineKeyKeyboard()
            } else if (this.mode === ImeState.MODE_SYMBOL_PAD) {
              SymbolPadKeyboard()
            } else if (this.useZhuyin()) {
              ZhuyinKeyboard()
            } else {
              QwertyKeyboard()
            }
          } else if (this.mode === ImeState.MODE_SYMBOL) {
            SymbolPanel()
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
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
      .width('100%')
      .height((PREVIEW_HEIGHT_VP + (this.mode === ImeState.MODE_RESIZE ? 56 : 0)) * this.kbScale
        + (this.editOpen ? EDITOR_AREA_VP : 0))
      .backgroundColor(this.palBoard)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.set_bg'))
  }
}
