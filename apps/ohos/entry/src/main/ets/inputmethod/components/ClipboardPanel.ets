/**
 * 剪贴板 / 常用语面板（原型 K9 / K10 / K11，对齐安卓 ClipboardPanel）：
 * 表头两个 tab + 右上 清空 / 新增；摘要行；条目卡点开才出现操作行：
 * 剪贴板 编辑 / 常用语 / 拆词 / 删除，常用语 编辑 / 移至首位 / 删除（都带图标）。
 * 常用语底部一排分组胶囊，选中分组只列该组的常用语。
 */
import { ImeSession } from '../model/ImeSession';
import { ClipItem, ImeState, PhraseItem } from '../model/ImeState';
import { FloatingEditorModel } from '../model/FloatingEditorModel';
import { PanelHead } from './PanelHead';
import { Glyph } from './Glyph';

/** 操作行高（vp，同安卓 ACTIONS_DP） */
const ACTIONS_VP: number = 40;
/** 常用语底部分组条高（vp，同安卓 GROUP_BAR_DP） */
const GROUP_BAR_VP: number = 48;

@Component
export struct ClipboardPanel {
  @StorageLink(ImeState.CLIP_TAB) tab: number = 0;
  @StorageLink(ImeState.CLIP_OPEN) openIndex: number = -1;
  /** 常用语当前选中的分组 */
  @StorageLink(ImeState.PHRASE_GROUP) phraseGroup: string = '';
  @StorageLink(ImeState.CLIPS) clips: ClipItem[] = [];
  @StorageLink(ImeState.PHRASES) phrases: PhraseItem[] = [];
  @StorageProp(ImeState.PAL_KEY) palKey: string = '#FFFFFF';
  @StorageProp(ImeState.PAL_PRESSED) palPressed: string = '#D3D7CC';
  @StorageProp(ImeState.PAL_ON_BRAND) palOnBrand: string = '#1F221A';
  @StorageProp(ImeState.PAL_TEXT) palText: string = '#272727';
  @StorageProp(ImeState.PAL_GLOSS) palGloss: string = '#595959';
  /** 清空已点过一次、等第二次确认（同安卓 clearArmed：摘要行提示，点别处取消） */
  @State clearArmed: boolean = false;

  private toggle(index: number): void {
    this.clearArmed = false;
    AppStorage.setOrCreate(ImeState.CLIP_OPEN, this.openIndex === index ? -1 : index);
  }

  /** 分组列表：默认组在前，其余按常用语里出现的顺序（同内核 PhraseBook::groups） */
  private groups(): string[] {
    return FloatingEditorModel.phraseGroups();
  }

  /** 当前选中的分组：记住的分组不在了就回默认组 */
  private currentGroup(): string {
    const list = this.groups();
    if (this.phraseGroup.length > 0 && list.indexOf(this.phraseGroup) >= 0) {
      return this.phraseGroup;
    }
    return list.length > 0 ? list[0] : '';
  }

  /** 当前分组里有几条常用语 */
  private groupCount(): number {
    const group = this.currentGroup();
    let count = 0;
    for (const item of this.phrases) {
      if (item.group === group) {
        count++;
      }
    }
    return count;
  }

  /** 点分组胶囊：切分组并收起展开的卡片（同安卓 tap group） */
  private selectGroup(name: string): void {
    this.clearArmed = false;
    if (this.currentGroup() === name) {
      return;
    }
    AppStorage.setOrCreate(ImeState.PHRASE_GROUP, name);
    AppStorage.setOrCreate(ImeState.CLIP_OPEN, -1);
  }

  /** 操作行里的一个按钮：图标 + 文字（同安卓 drawActions） */
  @Builder
  actionBtn(icon: Resource, label: string, act: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: 4 }) {
        Stack() {
          Glyph({ icon: icon, iconSize: 14, tint: this.palGloss })
        }
        .width(16)
        .height(16)
        Text(label)
          .fontSize(13.5)
          .fontColor(this.palText)
          .maxLines(1)
      }
      .alignItems(VerticalAlign.Center)
    }
    .layoutWeight(1)
    .height(ACTIONS_VP)
    .backgroundColor(Color.Transparent)
    .padding({ left: 8, right: 0 })
    .borderRadius(6)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
    .onClick((): void => {
      act();
    })
  }

  @Builder
  actRow(index: number, text: string, isPhrase: boolean, code: string, group: string) {
    Row() {
      this.actionBtn($r('sys.symbol.square_and_pencil'), '编辑', (): void => {
        // 跳完整键盘页面，编辑框悬浮在键盘上方（同安卓 editClip / editPhrase）
        if (isPhrase) {
          ImeSession.editPhrase(index, text, code, group);
        } else {
          ImeSession.editClip(index, text);
        }
      })
      if (isPhrase) {
        this.actionBtn($r('sys.symbol.arrow_up_to_line'), '移至首位', (): void => {
          ImeSession.topPhrase(index);
        })
      } else {
        this.actionBtn($r('sys.symbol.plus'), '常用语', (): void => {
          // 带原文进编辑页：确认文字并可选填输入码后再存
          ImeSession.openPhraseEditor(text, this.currentGroup());
        })
        this.actionBtn($r('sys.symbol.split'), '拆词', (): void => {
          ImeSession.openPieces(text);
        })
      }
      this.actionBtn($r('sys.symbol.trash'), '删除', (): void => {
        if (isPhrase) {
          ImeSession.removePhrase(index);
        } else {
          ImeSession.removeClip(index);
        }
      })
    }
    .width('100%')
    .height(ACTIONS_VP)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  clipCard(item: ClipItem, index: number) {
    Column() {
      Row() {
        Text(item.text)
          .fontSize(13)
          .fontColor(this.palText)
          .lineHeight(20)
          .maxLines(this.openIndex === index ? 6 : 3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Button({ type: ButtonType.Normal, stateEffect: true }) {
          Glyph({ icon: $r('sys.symbol.chevron_down'), iconSize: 15, tint: this.palGloss })
        }
        .backgroundColor(Color.Transparent)
        .width(32)
        .height(32)
        .padding(0)
        .rotate({ angle: this.openIndex === index ? 180 : 0 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
        .onClick((): void => {
          this.toggle(index);
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      if (this.openIndex === index) {
        this.actRow(index, item.text, false, '', '')
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .margin({ left: 8, right: 8, bottom: 8 })
    .backgroundColor(this.palKey)
    .borderRadius(12)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
    .onClick((): void => {
      this.clearArmed = false;
      ImeSession.commitKeep(item.text);
    })
  }

  @Builder
  phraseCard(item: PhraseItem, index: number) {
    Column() {
      Row() {
        Column() {
          Text(item.text)
            .fontSize(15)
            .fontColor(this.palText)
            .maxLines(this.openIndex === index ? 6 : 2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (item.code.length > 0) {
            Text(`输入码  ${item.code}`)
              .fontSize(12.5)
              .fontColor(this.palGloss)
              .margin({ top: 4 })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button({ type: ButtonType.Normal, stateEffect: true }) {
          Glyph({ icon: $r('sys.symbol.chevron_down'), iconSize: 15, tint: this.palGloss })
        }
        .backgroundColor(Color.Transparent)
        .width(32)
        .height(32)
        .padding(0)
        .rotate({ angle: this.openIndex === index ? 180 : 0 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
        .onClick((): void => {
          this.toggle(index);
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      if (this.openIndex === index) {
        this.actRow(index, item.text, true, item.code, item.group)
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .margin({ left: 8, right: 8, bottom: 8 })
    .backgroundColor(this.palKey)
    .borderRadius(12)
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
    .onClick((): void => {
      this.clearArmed = false;
      ImeSession.commitKeep(item.text);
    })
  }

  /** 底部分组胶囊：选中的垫一块浅品牌底，文字加粗（同安卓 Tabs.Style.PILL） */
  @Builder
  groupBar() {
    Scroll() {
      Row() {
        ForEach(this.groups(), (name: string, index: number) => {
          Button({ type: ButtonType.Normal, stateEffect: true }) {
            Text(name)
              .fontSize(15)
              .fontWeight(this.currentGroup() === name ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(this.currentGroup() === name
                ? this.palOnBrand : this.palGloss)
              .maxLines(1)
          }
          .height(32)
          .padding({ left: 14, right: 14 })
          .margin({ right: 4 })
          .backgroundColor(this.currentGroup() === name
            ? this.palPressed : Color.Transparent)
          .borderRadius(9)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
          .onClick((): void => {
            this.selectGroup(name);
          })
        }, (name: string) => `g_${name}`)
      }
      .height(GROUP_BAR_VP)
      .padding({ left: 6, right: 10 })
      .alignItems(VerticalAlign.Center)
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .height(GROUP_BAR_VP)
    .align(Alignment.Start)
  }

  @Builder
  emptyView(text: string) {
    Text(text)
      .fontSize(13)
      .fontColor(this.palGloss)
      .textAlign(TextAlign.Center)
      .width('100%')
      .padding({ top: 42, bottom: 42 })
  }

  build() {
    Column() {
      PanelHead({
        tabs: ['剪贴板', '常用语'],
        selectedTab: this.tab,
        actionKind: this.tab === 0 ? 'trash' : 'plus',
        onBack: (): void => {
          ImeSession.backToPrevMode();
        },
        onTab: (index: number): void => {
          this.clearArmed = false;
          AppStorage.setOrCreate(ImeState.CLIP_TAB, index);
          AppStorage.setOrCreate(ImeState.CLIP_OPEN, -1);
        },
        onAction: (): void => {
          if (this.tab === 0) {
            // 清空全部剪贴板：点一次先提示、再点一次才清（同安卓 clearArmed 二段确认）
            if (this.clips.length === 0) {
              this.clearArmed = false;
              return;
            }
            if (!this.clearArmed) {
              this.clearArmed = true;
              return;
            }
            this.clearArmed = false;
            ImeSession.clearClips();
          } else {
            ImeSession.openPhraseEditor('', this.currentGroup());
          }
        }
      })

      Text(this.tab === 0
        ? (this.clearArmed ? '再点一次右上角清空全部剪贴板' : `共 ${this.clips.length}/1000 条`)
        : `共 ${this.phrases.length} 条常用语，打输入码可直接出`)
        .fontSize(12)
        .fontColor(this.clearArmed && this.tab === 0
          ? $r('app.color.ime_danger') : this.palGloss)
        .textAlign(TextAlign.Center)
        .width('100%')
        .padding({ top: 8, bottom: 6 })

      Scroll() {
        Column() {
          if (this.tab === 0) {
            if (this.clips.length === 0) {
              this.emptyView('剪贴板还没有内容，复制点什么吧')
            } else {
              ForEach(this.clips, (item: ClipItem, index: number) => {
                this.clipCard(item, index)
              }, (item: ClipItem, index: number) => `c_${index}_${item.time}`)
            }
          } else {
            if (this.groupCount() === 0) {
              this.emptyView('这组还没有常用语，点右上角 + 加一条')
            } else {
              // 只列当前分组的；下标 index 仍是整份常用语里的下标（操作按它删改）
              ForEach(this.phrases, (item: PhraseItem, index: number) => {
                if (item.group === this.currentGroup()) {
                  this.phraseCard(item, index)
                }
              }, (item: PhraseItem, index: number) => `p_${index}_${item.text}`)
            }
          }
        }
        .width('100%')
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      if (this.tab === 1) {
        this.groupBar()
      }
    }
    .width('100%')
    .height('100%')
  }
}
