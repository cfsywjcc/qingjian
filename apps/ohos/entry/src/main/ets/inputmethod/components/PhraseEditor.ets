/**
 * 悬浮编辑框（对齐安卓 PhraseEditor / FloatingEditor）：编辑剪贴板或常用语时浮在完整键盘上方，
 * 键盘照常打字，字经 ImeSession 重定向进这里的缓冲。正文用系统 TextArea、输入码 / 新分组名用系统
 * TextInput 显示与放光标，内容绑定 AppStorage 的编辑缓冲；顶栏 ⌄ 收起 / 标题 / 完成，
 * 中间正文 + 字数，下面「输入码：」「目录：」（仅常用语）。完成写回并回原页签，收起丢弃。
 */
import { ImeSession } from '../model/ImeSession';
import { EDITOR_AREA_VP, ImeState } from '../model/ImeState';
import { FloatingEditorModel } from '../model/FloatingEditorModel';
import { Glyph } from './Glyph';

/** 顶栏高（vp，同安卓 TITLE_DP） */
const TITLE_VP: number = 48;
/** 输入码 / 目录那一行高（vp，同安卓 FIELDS_DP） */
const FIELDS_VP: number = 44;

@Component
export struct PhraseEditor {
  @StorageLink(ImeState.EDIT_KIND) kind: string = '';
  @StorageLink(ImeState.EDIT_INDEX) entryIndex: number = -1;
  @StorageLink(ImeState.EDIT_TEXT) @Watch('syncCaret') draft: string = '';
  @StorageLink(ImeState.EDIT_CODE) @Watch('syncCodeCaret') codeValue: string = '';
  @StorageLink(ImeState.EDIT_GROUP) groupName: string = '';
  @StorageLink(ImeState.EDIT_NEW_GROUP) @Watch('syncGroupCaret') newGroup: string = '';
  @StorageLink(ImeState.EDIT_CREATING) creating: boolean = false;
  @StorageLink(ImeState.EDIT_FIELD) field: string = ImeState.EDIT_FIELD_TEXT;
  @StorageLink(ImeState.EDIT_CURSOR) @Watch('syncCaret') cursorPos: number = 0;
  @StorageLink(ImeState.EDIT_MAX) maxText: number = 500;
  @StorageProp(ImeState.PAL_KEY) palKey: string = '#FFFFFF';
  @StorageProp(ImeState.PAL_BOARD) palBoard: string = '#E7EBE3';
  @StorageProp(ImeState.PAL_BRAND) palBrand: string = '#6E9237';
  @StorageProp(ImeState.PAL_TEXT) palText: string = '#272727';
  @StorageProp(ImeState.PAL_GLOSS) palGloss: string = '#595959';
  @StorageProp(ImeState.PAL_FAINT) palFaint: string = '#D8D8DC';

  private draftCtrl: TextAreaController = new TextAreaController();
  private codeCtrl: TextInputController = new TextInputController();
  private groupCtrl: TextInputController = new TextInputController();
  /** 输入码最长几个字母（内核规则） */
  private codeLimit: number = 32;
  /** 组件挂上以后才调 controller（放光标），卸载时置回 */
  private mounted: boolean = false;

  aboutToAppear(): void {
    this.codeLimit = FloatingEditorModel.codeLength();
  }

  private isPhrase(): boolean {
    return this.kind !== FloatingEditorModel.KIND_CLIP;
  }

  private title(): string {
    if (this.kind === FloatingEditorModel.KIND_CLIP) {
      return '编辑剪贴板';
    }
    return this.entryIndex < 0 ? '添加常用语' : '编辑常用语';
  }

  /** 正在新建分组（读状态真值，回调用，避免依赖异步渲染的成员） */
  private creatingNow(): boolean {
    return FloatingEditorModel.creating();
  }

  /** 把原生输入框的光标挪到缓冲记录的位置（程序改字后） */
  private syncCaret(): void {
    if (!this.mounted || this.field !== ImeState.EDIT_FIELD_TEXT) {
      return;
    }
    const pos = this.cursorPos;
    setTimeout((): void => {
      try {
        this.draftCtrl.caretPosition(pos);
      } catch (err) {
      }
    }, 0);
  }

  private syncCodeCaret(): void {
    if (!this.mounted) {
      return;
    }
    const pos = this.codeValue.length;
    setTimeout((): void => {
      try {
        this.codeCtrl.caretPosition(pos);
      } catch (err) {
      }
    }, 0);
  }

  private syncGroupCaret(): void {
    if (!this.mounted) {
      return;
    }
    const pos = this.newGroup.length;
    setTimeout((): void => {
      try {
        this.groupCtrl.caretPosition(pos);
      } catch (err) {
      }
    }, 0);
  }

  /** 输入码一半：标签 + 原生输入框（只收字母，聚焦直通不过拼音） */
  @Builder
  codeField() {
    Row() {
      Text('输入码：')
        .fontSize(13.5)
        .fontColor(this.palGloss)
      TextInput({ text: this.codeValue, placeholder: '只收字母，可不填', controller: this.codeCtrl })
        .placeholderColor(this.palFaint)
        .placeholderFont({ size: 14 })
        .fontSize(14)
        .fontColor(this.palText)
        .backgroundColor(Color.Transparent)
        .borderRadius(0)
        .caretColor(this.palBrand)
        .padding({ left: 0, right: 0, top: 0, bottom: 0 })
        .height(32)
        .layoutWeight(1)
        .maxLength(this.codeLimit)
        .onChange((value: string): void => {
          FloatingEditorModel.setCodeFromUi(value);
        })
        .onFocus((): void => {
          ImeSession.focusField(ImeState.EDIT_FIELD_CODE);
        })
    }
    .layoutWeight(1)
    .height(36)
    .padding({ left: 10, right: 6 })
    .margin({ left: 4, top: 4, bottom: 4 })
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.field === ImeState.EDIT_FIELD_CODE ? this.palBoard : Color.Transparent)
    .borderRadius(9)
    .onClick((): void => {
      ImeSession.focusField(ImeState.EDIT_FIELD_CODE);
    })
  }

  /** 目录一半：点名字轮换分组，点「＋新建」打新分组名；新建中再点「目录：」取消 */
  @Builder
  groupField() {
    Row() {
      Text('目录：')
        .fontSize(13.5)
        .fontColor(this.palGloss)
        .onClick((): void => {
          if (this.creatingNow()) {
            FloatingEditorModel.cancelNewGroup();
            ImeSession.focusField(ImeState.EDIT_FIELD_TEXT);
          }
        })
      if (this.creating) {
        TextInput({ text: this.newGroup, placeholder: '新分组名', controller: this.groupCtrl })
          .placeholderColor(this.palFaint)
          .placeholderFont({ size: 14 })
          .fontSize(14)
          .fontColor(this.palText)
          .backgroundColor(Color.Transparent)
          .borderRadius(0)
          .caretColor(this.palBrand)
          .padding({ left: 0, right: 0, top: 0, bottom: 0 })
          .height(32)
          .layoutWeight(1)
          .maxLength(FloatingEditorModel.MAX_GROUP)
          .onChange((value: string): void => {
            FloatingEditorModel.setNewGroupFromUi(value);
          })
          .onFocus((): void => {
            ImeSession.focusField(ImeState.EDIT_FIELD_GROUP);
          })
      } else {
        Text(`${this.groupName} ›`)
          .fontSize(14)
          .fontColor(this.palText)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
          .onClick((): void => {
            FloatingEditorModel.cycleGroup();
          })
        Text('＋新建')
          .fontSize(13.5)
          .fontColor(this.palBrand)
          .padding({ left: 6 })
          .onClick((): void => {
            FloatingEditorModel.startNewGroup();
            ImeSession.focusField(ImeState.EDIT_FIELD_GROUP);
          })
      }
    }
    .layoutWeight(1)
    .height(36)
    .padding({ left: 10, right: 10 })
    .margin({ right: 4, top: 4, bottom: 4 })
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.field === ImeState.EDIT_FIELD_GROUP ? this.palBoard : Color.Transparent)
    .borderRadius(9)
    .onClick((): void => {
      if (this.creatingNow()) {
        ImeSession.focusField(ImeState.EDIT_FIELD_GROUP);
      }
    })
  }

  @Builder
  fieldsRow() {
    Row() {
      this.codeField()
      this.groupField()
    }
    .width('100%')
    .height(FIELDS_VP)
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Column() {
      // 顶栏：⌄ 收起 / 标题 / 完成
      Stack({ alignContent: Alignment.Center }) {
        Row() {
          Button({ type: ButtonType.Normal, stateEffect: true }) {
            Glyph({ icon: $r('sys.symbol.chevron_down'), iconSize: 20, tint: this.palText })
          }
          .width(64)
          .height(TITLE_VP)
          .padding(0)
          .backgroundColor(Color.Transparent)
          .borderRadius(0)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
          .onClick((): void => {
            ImeSession.cancelEditor();
          })

          Button({ type: ButtonType.Normal, stateEffect: true }) {
            Text('完成')
              .fontSize(15.5)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.palText)
          }
          .height(TITLE_VP)
          .padding({ left: 16, right: 20 })
          .backgroundColor(Color.Transparent)
          .borderRadius(0)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
          .onClick((): void => {
            ImeSession.finishEditor();
          })
        }
        .width('100%')
        .height(TITLE_VP)
        .justifyContent(FlexAlign.SpaceBetween)
        .alignItems(VerticalAlign.Center)

        Text(this.title())
          .fontSize(16.5)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palBrand)
          .maxLines(1)
      }
      .width('100%')
      .height(TITLE_VP)

      // 白色圆角框：正文（系统输入框）+ 字数 + 输入码 / 目录（仅常用语）
      Column() {
        Column() {
          TextArea({
            text: this.draft,
            placeholder: this.isPhrase() ? '在这里输入常用语' : '在这里输入',
            controller: this.draftCtrl
          })
            .placeholderColor(this.palFaint)
            .placeholderFont({ size: 15.5 })
            .fontSize(15.5)
            .fontColor(this.palText)
            .backgroundColor(Color.Transparent)
            .borderRadius(0)
            .caretColor(this.palBrand)
            .padding({ left: 10, right: 10, top: 6, bottom: 2 })
            .width('100%')
            .layoutWeight(1)
            .maxLength(this.maxText)
            .onChange((value: string): void => {
              if (value !== this.draft) {
                FloatingEditorModel.setTextFromUi(value);
              }
            })
            .onTextSelectionChange((start: number, end: number): void => {
              if (this.field !== ImeState.EDIT_FIELD_TEXT) {
                return;
              }
              FloatingEditorModel.setCursor(end);
            })
            .onFocus((): void => {
              ImeSession.focusField(ImeState.EDIT_FIELD_TEXT);
            })
        }
        .width('100%')
        .layoutWeight(1)
        .margin(4)
        .borderRadius(9)
        .backgroundColor(this.field === ImeState.EDIT_FIELD_TEXT ? this.palBoard : Color.Transparent)
        .clip(true)
        .onClick((): void => {
          ImeSession.focusField(ImeState.EDIT_FIELD_TEXT);
        })

        Text(`${this.draft.length}/${this.maxText}`)
          .fontSize(11.5)
          .fontColor(this.palGloss)
          .width('100%')
          .textAlign(TextAlign.End)
          .padding({ left: 10, right: 14, bottom: 4 })

        if (this.isPhrase()) {
          this.fieldsRow()
        }
      }
      .width('100%')
      .layoutWeight(1)
      .margin({ left: 10, right: 10, bottom: 6 })
      .backgroundColor(this.palKey)
      .borderRadius(12)
      .clip(true)
    }
    .width('100%')
    .height(EDITOR_AREA_VP)
    .backgroundColor(this.palBoard)
    .onAppear((): void => {
      this.mounted = true;
    })
    .onDisAppear((): void => {
      this.mounted = false;
    })
  }
}
