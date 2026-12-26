/**
 * 快捷键设置页：对齐 PC 版「快捷键」页（仅外接 / 2in1 实体键盘生效）。
 * 翻页键、额外翻页键、高亮移动键、表达式 / 问字模式键、译词上屏修饰键、
 * Ctrl + . 标点全半角、切换简繁输出；云端 AI 相关（按需联想、划词翻译）鸿蒙版没有对应能力，不列。
 */
import { LengthMetrics } from '@kit.ArkUI';
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { ImeSession } from '../inputmethod/model/ImeSession';
import { ImeState } from '../inputmethod/model/ImeState';
import { SetChip, SetFoot, SetGroup, SetGroupTitle, SetSegment, SetSwitchRow } from './SettingsUI';

const PAGE_PAIRS: string[] = ['[]', ',.', '-='];
const PAGE_LABELS: string[] = ['方括号 [ ]', '逗号句号 , .', '减号等号 - ='];
const HIGHLIGHT_MODES: string[] = ['updown', 'leftright'];
const HIGHLIGHT_LABELS: string[] = ['↑ / ↓', '← / →'];
const MODE_KEYS: string[] = ['v', 'u', 'i'];
const COMMIT_VALUES: string[] = ['space', 'shift+space', 'enter', 'shift+enter', ';', '/'];
const COMMIT_LABELS: string[] = ['空格', 'Shift + 空格', '回车', 'Shift + 回车', '分号 ;', '斜杠 /'];
const MODIFIERS: string[] = ['ctrl', 'alt', 'shift', 'shift+ctrl', 'ctrl+alt', 'shift+alt'];
const MODIFIER_LABELS: string[] = [
  'Ctrl + 序号', 'Alt + 序号', 'Shift + 序号',
  'Ctrl + Shift + 序号', 'Ctrl + Alt + 序号', 'Alt + Shift + 序号'
];
const TRAD_COMBOS: string[] = ['', 'ctrl+shift+f', 'ctrl+alt+f', 'alt+shift+f'];
const TRAD_LABELS: string[] = ['关闭', 'Ctrl + Shift + F', 'Ctrl + Alt + F', 'Alt + Shift + F'];

@Component
export struct ShortcutSettingsPage {
  @State pageKeys: string = '-=';
  @State extraPageKeys: string[] = [];
  @State highlightKeys: string = 'updown';
  @State expressionKey: string = 'v';
  @State questionKey: string = 'u';
  @State commitCand: string = 'space';
  @State commitRaw: string = 'enter';
  @State transMod: string = 'ctrl';
  @State transSecond: string = 'shift+ctrl';
  @State togglePunct: boolean = false;
  @State tradCombo: string = '';
  @StorageProp(ImeState.REVISION) @Watch('onRevision') revision: number = 0;

  aboutToAppear(): void {
    this.reload();
  }

  private onRevision(): void {
    this.reload();
  }

  private reload(): void {
    this.pageKeys = ImePrefs.pageKeys();
    this.extraPageKeys = ImePrefs.extraPageKeys();
    this.highlightKeys = ImePrefs.highlightKeys();
    this.expressionKey = ImePrefs.expressionKey();
    this.questionKey = ImePrefs.questionKey();
    const commit = ImePrefs.commitKeys();
    this.commitCand = commit[0];
    this.commitRaw = commit[1];
    this.transMod = ImePrefs.translationModifier();
    this.transSecond = ImePrefs.translationSecondModifier();
    this.togglePunct = ImePrefs.togglePunctuationShortcut();
    this.tradCombo = ImePrefs.toggleTraditionalShortcut();
  }

  private toggleExtra(pair: string): void {
    const next: string[] = this.extraPageKeys.slice();
    const at = next.indexOf(pair);
    if (at >= 0) {
      next.splice(at, 1);
    } else {
      next.push(pair);
    }
    this.extraPageKeys = next;
    ImePrefs.setExtraPageKeys(next);
  }

  private pickModes(expression: boolean, key: string): void {
    if (expression) {
      if (key === this.expressionKey) {
        return;
      }
      const previous = this.expressionKey;
      this.expressionKey = key;
      // 两个前缀键不能相同：撞上另一项就互换，跟译词修饰键一致
      if (key === this.questionKey) {
        this.questionKey = previous;
      }
    } else {
      if (key === this.questionKey) {
        return;
      }
      const previous = this.questionKey;
      this.questionKey = key;
      if (key === this.expressionKey) {
        this.expressionKey = previous;
      }
    }
    ImePrefs.setExpressionKey(this.expressionKey);
    ImePrefs.setQuestionKey(this.questionKey);
    ImeSession.applyOptions();
  }

  private pickCommit(value: string, raw: boolean): void {
    ImePrefs.setCommitKey(value, raw);
    const commit = ImePrefs.commitKeys();
    this.commitCand = commit[0];
    this.commitRaw = commit[1];
  }

  private pickModifier(value: string, second: boolean): void {
    ImePrefs.setTranslationModifier(value, second);
    this.transMod = ImePrefs.translationModifier();
    this.transSecond = ImePrefs.translationSecondModifier();
  }

  build() {
    Scroll() {
      Column() {
        SetGroupTitle({ label: '候选与翻页' })

        SetGroup() {
          Column({ space: 10 }) {
            Text('翻页键')
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Text('在候选之间翻页的主键')
              .fontSize(12)
              .fontColor($r('app.color.set_sub'))
            Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
              ForEach(PAGE_PAIRS, (pair: string, index: number) => {
                SetChip({
                  label: PAGE_LABELS[index],
                  selected: this.pageKeys === pair,
                  onPick: (): void => {
                    this.pageKeys = pair;
                    ImePrefs.setPageKeys(pair);
                  }
                })
              }, (pair: string) => `page_${pair}`)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(HorizontalAlign.Start)

          Column({ space: 10 }) {
            Text('额外翻页键')
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Text('可多选；与主翻页键同时生效，表达式、英文直输段仍按原有规则处理')
              .fontSize(12)
              .fontColor($r('app.color.set_sub'))
            Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
              ForEach(PAGE_PAIRS, (pair: string, index: number) => {
                SetChip({
                  label: PAGE_LABELS[index],
                  selected: this.extraPageKeys.indexOf(pair) >= 0,
                  onPick: (): void => {
                    this.toggleExtra(pair);
                  }
                })
              }, (pair: string) => `extra_page_${pair}`)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(HorizontalAlign.Start)

          Column({ space: 10 }) {
            Text('高亮移动键')
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Text('↑ / ↓：上下移动高亮，← / → 在组字中挪拼音光标；← / →：左右移动高亮')
              .fontSize(12)
              .fontColor($r('app.color.set_sub'))
            SetSegment({
              options: HIGHLIGHT_LABELS,
              selected: HIGHLIGHT_MODES.indexOf(this.highlightKeys),
              onPick: (index: number): void => {
                this.highlightKeys = HIGHLIGHT_MODES[index];
                ImePrefs.setHighlightKeys(HIGHLIGHT_MODES[index]);
              }
            })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(HorizontalAlign.Start)
        }
        SetFoot({ label: '注音大千方案固定用 [ ] 翻页，减号留给 ㄦ。' })

        SetGroupTitle({ label: '上屏' })
        SetGroup() {
          Column({ space: 10 }) {
            Text('上屏高亮候选')
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Text('中文组句中按这个键上屏当前高亮候选（没移过高亮时是首选）；缺省空格')
              .fontSize(12)
              .fontColor($r('app.color.set_sub'))
            Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
              ForEach(COMMIT_VALUES, (value: string, index: number) => {
                SetChip({
                  label: COMMIT_LABELS[index],
                  selected: this.commitCand === value,
                  onPick: (): void => {
                    this.pickCommit(value, false);
                  }
                })
              }, (value: string) => `commit_cand_${value}`)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(HorizontalAlign.Start)

          Column({ space: 10 }) {
            Text('上屏敲的字母')
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Text('中文组句中按这个键把敲的字母原样上屏；缺省回车。两项不能相同，撞了自动互换；空格或回车让给另一项后组句中按它不做事')
              .fontSize(12)
              .fontColor($r('app.color.set_sub'))
            Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
              ForEach(COMMIT_VALUES, (value: string, index: number) => {
                SetChip({
                  label: COMMIT_LABELS[index],
                  selected: this.commitRaw === value,
                  onPick: (): void => {
                    this.pickCommit(value, true);
                  }
                })
              }, (value: string) => `commit_raw_${value}`)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(HorizontalAlign.Start)
        }
        SetFoot({ label: '大千注音的空格是一声、回车另有规则，不受这两项影响；符号键与翻页键重复时翻页优先。' })

        SetGroupTitle({ label: '模式键' })
        SetGroup() {
          Column({ space: 10 }) {
            Text('表达式模式键')
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Text('先敲这个字母再敲算式（如 v1+2）')
              .fontSize(12)
              .fontColor($r('app.color.set_sub'))
            SetSegment({
              options: MODE_KEYS,
              selected: MODE_KEYS.indexOf(this.expressionKey),
              onPick: (index: number): void => {
                this.pickModes(true, MODE_KEYS[index]);
              }
            })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(HorizontalAlign.Start)

          Column({ space: 10 }) {
            Text('问字模式键')
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Text('先敲这个字母再敲描述（如 u4e00 查码点）；与表达式键不能相同，撞了自动互换')
              .fontSize(12)
              .fontColor($r('app.color.set_sub'))
            SetSegment({
              options: MODE_KEYS,
              selected: MODE_KEYS.indexOf(this.questionKey),
              onPick: (index: number): void => {
                this.pickModes(false, MODE_KEYS[index]);
              }
            })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(HorizontalAlign.Start)
        }

        SetGroupTitle({ label: '组合键' })
        SetGroup() {
          Column({ space: 10 }) {
            Text('译词上屏（第一个译词）')
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Text('组句中按住修饰键再按候选序号 1–9，上屏该候选的第一条译文')
              .fontSize(12)
              .fontColor($r('app.color.set_sub'))
            Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
              ForEach(MODIFIERS, (mod: string, index: number) => {
                SetChip({
                  label: MODIFIER_LABELS[index],
                  selected: this.transMod === mod,
                  onPick: (): void => {
                    this.pickModifier(mod, false);
                  }
                })
              }, (mod: string) => `trans1_${mod}`)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(HorizontalAlign.Start)

          Column({ space: 10 }) {
            Text('译词上屏（第二个译词）')
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Text('两组不能相同，撞了自动互换；候选没有译文时按键不做事')
              .fontSize(12)
              .fontColor($r('app.color.set_sub'))
            Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
              ForEach(MODIFIERS, (mod: string, index: number) => {
                SetChip({
                  label: MODIFIER_LABELS[index],
                  selected: this.transSecond === mod,
                  onPick: (): void => {
                    this.pickModifier(mod, true);
                  }
                })
              }, (mod: string) => `trans2_${mod}`)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(HorizontalAlign.Start)

          SetSwitchRow({
            title: '全半角标点切换键',
            desc: '打开后按 Ctrl + . 切换中文标点的全 / 半角',
            on: this.togglePunct,
            index: 0,
            total: 2,
            onChange: (on: boolean): void => {
              this.togglePunct = on;
              ImePrefs.setTogglePunctuationShortcut(on);
            }
          })

          Column({ space: 10 }) {
            Text('切换简繁输出')
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
              ForEach(TRAD_COMBOS, (combo: string, index: number) => {
                SetChip({
                  label: TRAD_LABELS[index],
                  selected: this.tradCombo === combo,
                  onPick: (): void => {
                    this.tradCombo = combo;
                    ImePrefs.setToggleTraditionalShortcut(combo);
                  }
                })
              }, (combo: string) => `trad_${combo}`)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .alignItems(HorizontalAlign.Start)
        }
        SetFoot({ label: '仅对外接 / 2in1 实体键盘生效；软键盘不受影响。' })

        Column().height(24)
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }
}
