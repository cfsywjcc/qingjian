/**
 * A7 生词本（harmony-ui.md）：搜索框 → 分段（全部 / 生词 / 近 7 天新见 / 认识了）→
 * 等级 chips → 「N 个词」→ 词卡（词 + 中文 + 次数·日期 + 等级 chip + 生词 chip）。
 * 数据走内核 `vocabulary` 出口（字段与 Rust store::vocabulary 的 VocabularyRequest / VocabularyPage 一致）。
 * 扩展进程里直接调内核；主应用只读扩展写进共享目录的状态快照 / 把查询与改动命令写给扩展。
 */
import { ImeEngine } from '../inputmethod/model/ImeEngine';
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { ImeTransfer } from '../inputmethod/model/ImeTransfer';
import {
  TransferCommandJson,
  VocabularyChangeJson,
  VocabularyRequestJson
} from '../inputmethod/model/SettingsJson';
import { SetChip, SetSegment } from './SettingsUI';

const FILTERS: string[] = ['全部', '生词', '近 7 天新见', '认识了'];
const FILTER_KEYS: string[] = ['all', 'fresh', 'week', 'known'];
/** 生词本里显示的等级（与 PC 一致的等级表名） */
const LEVELS: string[] = ['全部等级', 'A1', 'A2', 'B1', 'B2', 'C1'];

interface VocabWord {
  word: string;
  source: string;
  example: string;
  seen: number;
  committed: number;
  used: number;
  last: string;
  known: boolean;
  fresh: boolean;
  level: string;
}

interface VocabPage {
  seen: number;
  familiar: number;
  new_this_week: number;
  levels: string[];
  matched: number;
  words: VocabWord[];
}

@Component
export struct VocabView {
  @State search: string = '';
  @State filter: number = 0;
  @State level: number = 0;
  @State page: VocabPage | null = null;
  private queryTimer: number = -1;

  aboutToAppear(): void {
    if (!ImeEngine.extension) {
      ImeTransfer.hydrateSettings();
    }
    this.reload();
  }

  private request(): VocabularyRequestJson {
    return {
      language: ImePrefs.learningLanguage(),
      search: this.search,
      filter: FILTER_KEYS[this.filter],
      level: this.level === 0 ? '' : LEVELS[this.level]
    };
  }

  /** 拉一页生词（扩展直接调内核；主应用读共享目录里的状态快照） */
  public reload(): void {
    if (ImeEngine.extension) {
      const raw = ImeEngine.vocabulary(this.request());
      this.page = raw === null ? null : raw as VocabPage;
      return;
    }
    const state = ImeTransfer.readState();
    if (state !== null) {
      if (state.vocabPage !== undefined) {
        this.page = state.vocabPage as VocabPage;
      } else if (state.vocab !== undefined) {
        this.page = state.vocab as VocabPage;
      }
    }
  }

  /** 搜索 / 筛选变化：主应用写 vocabQuery 命令给扩展，稍后读回结果 */
  private queryRemote(): void {
    if (ImeEngine.extension) {
      this.reload();
      return;
    }
    if (this.queryTimer !== -1) {
      clearTimeout(this.queryTimer);
    }
    this.queryTimer = setTimeout((): void => {
      this.queryTimer = -1;
      const req = this.request();
      const cmd: TransferCommandJson = {
        id: Date.now(),
        op: 'vocabQuery',
        language: req.language,
        search: req.search,
        filter: req.filter,
        level: req.level
      };
      ImeTransfer.sendCommand(cmd);
      setTimeout((): void => {
        this.reload();
      }, 350);
    }, 150);
  }

  /** 标认识 / 删除（VocabularyChange：known / remove），改完重拉 */
  private change(word: string, op: string): void {
    const req = this.request();
    if (ImeEngine.extension) {
      const change: VocabularyChangeJson = { op: op, word: word };
      if (op === 'known') {
        change.known = true;
      }
      const request: VocabularyRequestJson = {
        language: req.language,
        search: req.search,
        filter: req.filter,
        level: req.level,
        change: change
      };
      const raw = ImeEngine.vocabulary(request);
      this.page = raw === null ? null : raw as VocabPage;
      return;
    }
    const cmd: TransferCommandJson = {
      id: Date.now(),
      op: 'vocabChange',
      language: req.language,
      search: req.search,
      filter: req.filter,
      level: req.level,
      text: word,
      change: op
    };
    ImeTransfer.sendCommand(cmd);
    setTimeout((): void => {
      this.reload();
    }, 350);
  }

  private words(): VocabWord[] {
    return this.page === null ? [] : (this.page.words ?? []);
  }

  build() {
    Column() {
      // 搜索框
      Row() {
        TextInput({ placeholder: '搜索生词', text: this.search })
          .fontSize(15)
          .backgroundColor($r('app.color.set_fill'))
          .borderRadius(10)
          .height(38)
          .layoutWeight(1)
          .onChange((value: string): void => {
            this.search = value;
            this.queryRemote();
          })
      }
      .width('100%')

      Column({ space: 10 }) {
        SetSegment({
          options: FILTERS,
          selected: this.filter,
          onPick: (index: number): void => {
            this.filter = index;
            this.queryRemote();
          }
        })

        Row({ space: 8 }) {
          ForEach(LEVELS, (label: string, index: number) => {
            SetChip({
              label: label,
              selected: this.level === index,
              onPick: (): void => {
                this.level = index;
                this.queryRemote();
              }
            })
          }, (label: string) => `lv_${label}`)
        }
        .width('100%')

        Text(`${this.page !== null ? this.page.matched : 0} 个词`)
          .fontSize(13)
          .fontColor($r('app.color.set_sub'))
          .width('100%')
      }
      .width('100%')
      .margin({ top: 12 })

      Scroll() {
        Column() {
          if (this.words().length === 0) {
            Text('还没有生词。打字时看到的词会记进来。')
              .fontSize(13)
              .fontColor($r('app.color.set_sub'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 42 })
          }
          ForEach(this.words(), (w: VocabWord) => {
            Column() {
              Row() {
                Column() {
                  Row({ space: 6 }) {
                    Text(w.word)
                      .fontSize(17)
                      .fontWeight(FontWeight.Bold)
                      .fontColor($r('app.color.set_text'))
                    Text(w.level)
                      .fontSize(11)
                      .fontColor($r('app.color.set_sub'))
                      .backgroundColor($r('app.color.set_fill'))
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(5)
                  }
                  Text(w.source)
                    .fontSize(13)
                    .fontColor($r('app.color.set_sub'))
                    .maxLines(2)
                    .margin({ top: 4 })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Column({ space: 4 }) {
                  if (w.fresh) {
                    Text('生词')
                      .fontSize(11)
                      .fontColor($r('app.color.set_fresh'))
                      .backgroundColor($r('app.color.set_fresh_soft'))
                      .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                      .borderRadius(5)
                  }
                  Text(`看到 ${w.seen} 次 · ${w.last}`)
                    .fontSize(11)
                    .fontColor($r('app.color.set_faint'))
                  Row({ space: 8 }) {
                    Text('认识了')
                      .fontSize(12)
                      .fontColor($r('app.color.set_brand'))
                      .onClick((): void => {
                        this.change(w.word, 'known');
                      })
                    Text('删除')
                      .fontSize(12)
                      .fontColor($r('app.color.set_fresh'))
                      .onClick((): void => {
                        this.change(w.word, 'remove');
                      })
                  }
                }
                .alignItems(HorizontalAlign.End)
              }
              .width('100%')
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.set_card'))
            .borderRadius(12)
            .margin({ bottom: 10 })
          }, (w: VocabWord) => `v_${w.word}`)
        }
        .width('100%')
        .padding({ top: 12 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 12 })
  }
}
