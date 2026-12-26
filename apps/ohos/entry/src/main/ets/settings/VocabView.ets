/**
 * A7 生词本（harmony-ui.md）：搜索框 → 分段（全部 / 生词 / 近 7 天新见 / 认识了）→
 * 等级 chips → 「N 个词」+ 学习语言 → 词卡（词 + 中文 + 次数·日期 + 等级 chip + 认识/生词/眼熟标签）。
 * 数据走内核 `vocabulary` 出口（字段与 Rust store::vocabulary 的 VocabularyRequest / VocabularyPage 一致）。
 * 扩展进程里直接调内核；主应用只读扩展写进共享目录的状态快照 / 把查询与改动命令写给扩展。
 */
import { Context } from '@kit.AbilityKit';
import { ImeEngine } from '../inputmethod/model/ImeEngine';
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { ImeShare } from '../inputmethod/model/ImeShare';
import { ImeState } from '../inputmethod/model/ImeState';
import { ImeTransfer } from '../inputmethod/model/ImeTransfer';
import {
  TransferAssetJson,
  TransferCommandJson,
  VocabularyChangeJson,
  VocabularyRequestJson
} from '../inputmethod/model/SettingsJson';
import { SetChip, SetSegment } from './SettingsUI';

const FILTERS: string[] = ['全部', '生词', '近 7 天新见', '认识了'];
const FILTER_KEYS: string[] = ['all', 'fresh', 'week', 'known'];
const LEARNING_LANGUAGES: string[][] = [
  ['en', '英语'],
  ['off', '不显示']
];

interface VocabWord {
  word: string;
  source: string;
  example: string;
  seen: number;
  committed: number;
  used: number;
  last: string;
  /** 首次见到日期 YYYY-MM-DD，主应用本地筛「近 7 天新见」 */
  first: string;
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
  @State langCode: string = 'en';
  @State langName: string = '英语';
  /** 英文释义表是否已装：没装时英文生词记不进来，空态里给提示 */
  @State glossaryInstalled: boolean = true;
  /** 词条详情弹层 */
  @State detail: VocabWord | null = null;
  /** 学习语言单选弹层 */
  @State showLangPicker: boolean = false;
  /** 正在等扩展返回查询结果 / 新快照 */
  @State syncing: boolean = false;
  /** 查询已提交但扩展没在运行，等下次唤起输入法后刷新 */
  @State waitingExt: boolean = false;
  private pollTimer: number = -1;
  private pollToken: number = 0;
  private baseAt: number = -1;
  /** 快照里的全部生词（默认查询结果），搜索 / 筛选 / 等级都在本地基于它筛 */
  private baseVocab: VocabPage | null = null;
  @StorageProp(ImeState.REVISION) @Watch('onRevision') revision: number = 0;

  private onRevision(): void {
    this.syncLocal();
  }

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as Context;
    if (!ImeEngine.extension) {
      ImeTransfer.hydrateSettings();
    }
    this.syncLocal();
    if (!ImeEngine.extension) {
      void ImeShare.init(ctx).then((): void => {
        this.syncLocal();
        this.requestRefresh();
      });
    }
  }

  aboutToDisappear(): void {
    if (this.pollTimer !== -1) {
      clearTimeout(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private langLabel(code: string): string {
    const hit = LEARNING_LANGUAGES.find((item: string[]): boolean => item[0] === code);
    return hit === undefined ? code : hit[1];
  }

  private syncLocal(): void {
    this.langCode = ImePrefs.learningLanguage();
    this.langName = this.langLabel(this.langCode);
    this.reload();
  }

  private request(): VocabularyRequestJson {
    const levels = this.page === null ? [] : (this.page.levels ?? []);
    const level = this.level > 0 && this.level - 1 < levels.length ? levels[this.level - 1] : '';
    return {
      language: this.langCode,
      search: this.search,
      filter: FILTER_KEYS[this.filter],
      level: level
    };
  }

  /** 与扩展 ImeTransfer.vocabKeyOf 同一算法，用来判断快照里的 vocabPage 是不是当前筛选的结果 */
  private requestKey(): string {
    const req = this.request();
    return `${req.language ?? ''}|${req.search ?? ''}|${req.filter ?? 'all'}|${req.level ?? ''}`;
  }

  private levelLabels(): string[] {
    const labels: string[] = ['全部等级'];
    if (this.page !== null && this.page.levels !== undefined) {
      for (const level of this.page.levels) {
        labels.push(level);
      }
    }
    return labels;
  }

  private syncLevels(): void {
    const levels = this.page === null ? [] : (this.page.levels ?? []);
    if (this.level > levels.length) {
      this.level = 0;
    }
  }

  /** 从状态快照里找某份按需资源是否已装 */
  private hasAsset(assets: TransferAssetJson[], key: string): boolean {
    for (const asset of assets) {
      if (asset.key === key) {
        return asset.installed;
      }
    }
    return false;
  }

  /** 拉一页生词（扩展直接调内核；主应用读共享目录里的状态快照） */
  public reload(): void {
    if (ImeEngine.extension) {
      const raw = ImeEngine.vocabulary(this.request());
      this.page = raw === null ? null : raw as VocabPage;
      this.syncLevels();
      return;
    }
    const state = ImeTransfer.readState();
    if (state === null) {
      return;
    }
    if (state.assets !== undefined) {
      this.glossaryInstalled = this.hasAsset(state.assets, 'glossary');
    }
    // 快照还是旧的学习语言时先不用，等扩展按新语言重算生词本
    if (state.settings !== undefined) {
      const rawObj = (state.settings as Record<string, object>)['learningLanguage'];
      if (rawObj !== undefined && rawObj !== null) {
        const rawLang = `${rawObj}`;
        if (rawLang.length > 0 && rawLang !== this.langCode) {
          return;
        }
      }
    }
    if (state.vocab !== undefined && state.vocab !== null) {
      this.baseVocab = state.vocab as VocabPage;
      this.applyLocalFilter();
    }
    this.syncLevels();
  }

  /** 主应用请求扩展刷新状态快照（统计 / 生词本 / 词库） */
  private requestRefresh(): void {
    if (ImeEngine.extension || !ImeShare.isUsable()) {
      return;
    }
    const state = ImeTransfer.readState();
    this.baseAt = state === null ? 0 : state.at;
    if (!ImeTransfer.requestRefresh()) {
      return;
    }
    this.pollToken++;
    this.pollState(0, this.pollToken, '');
  }

  /** 轮询等扩展写回新快照；targetKey 为空表示等任意一次新快照 */
  private pollState(attempt: number, token: number, targetKey: string): void {
    if (token !== this.pollToken) {
      return;
    }
    const state = ImeTransfer.readState();
    if (state !== null) {
      if (targetKey.length > 0) {
        if (state.vocabKey === targetKey) {
          this.syncing = false;
          this.waitingExt = false;
          this.reload();
          return;
        }
      } else if (state.at > this.baseAt) {
        this.syncing = false;
        this.reload();
        return;
      }
    }
    if (attempt >= 10) {
      this.syncing = false;
      if (targetKey.length > 0) {
        this.waitingExt = true;
      }
      this.reload();
      return;
    }
    this.pollTimer = setTimeout((): void => {
      this.pollState(attempt + 1, token, targetKey);
    }, 200);
  }

  /** 把日期往前推 days 天，返回本地时区的 YYYY-MM-DD */
  private dateBefore(days: number): string {
    const d = new Date();
    d.setDate(d.getDate() - days);
    const month = `${d.getMonth() + 1}`.padStart(2, '0');
    const day = `${d.getDate()}`.padStart(2, '0');
    return `${d.getFullYear()}-${month}-${day}`;
  }

  /** 主应用里搜索 / 筛选 / 等级全部用快照里现成的生词本地筛，不提交同步申请；
   *  只在打开页面时通过 requestRefresh 提交一次刷新。扩展进程里直接走内核查询。 */
  private applyLocalFilter(): void {
    if (ImeEngine.extension) {
      this.reload();
      return;
    }
    const base = this.baseVocab;
    if (base === null) {
      return;
    }
    const levels = base.levels ?? [];
    const levelName = this.level > 0 && this.level - 1 < levels.length ? levels[this.level - 1] : '';
    const query = this.search.trim().toLowerCase();
    const fkey = FILTER_KEYS[this.filter];
    const weekFrom = this.dateBefore(6);
    const words = (base.words ?? []).filter((w: VocabWord): boolean => {
      if (levelName.length > 0 && w.level !== levelName) {
        return false;
      }
      if (fkey === 'fresh' && !w.fresh) {
        return false;
      }
      if (fkey === 'known' && !w.known) {
        return false;
      }
      if (fkey === 'week' && (w.first === undefined || w.first.length === 0 || w.first < weekFrom)) {
        return false;
      }
      if (query.length > 0
        && !w.word.toLowerCase().includes(query)
        && !w.source.toLowerCase().includes(query)
        && !w.example.toLowerCase().includes(query)) {
        return false;
      }
      return true;
    });
    this.page = {
      seen: base.seen,
      familiar: base.familiar,
      new_this_week: base.new_this_week,
      levels: levels,
      matched: words.length,
      words: words
    };
    this.syncing = false;
    this.waitingExt = false;
  }

  /** 标认识 / 取消 / 删除（VocabularyChange：known / remove），改完重拉 */
  private change(word: string, op: string, known: boolean): void {
    this.detail = null;
    const req = this.request();
    if (ImeEngine.extension) {
      const change: VocabularyChangeJson = { op: op, word: word };
      if (op === 'known') {
        change.known = known;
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
      this.syncLevels();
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
    if (op === 'known') {
      cmd.known = known;
    }
    const state = ImeTransfer.readState();
    this.baseAt = state === null ? 0 : state.at;
    if (!ImeTransfer.sendCommand(cmd)) {
      this.waitingExt = true;
      return;
    }
    this.syncing = true;
    this.waitingExt = false;
    this.pollToken++;
    this.pollState(0, this.pollToken, this.requestKey());
  }

  private confirmRemove(word: string): void {
    AlertDialog.show({
      title: '删除生词',
      message: `从生词本删掉「${word}」？之后再见到会从头记起。`,
      primaryButton: {
        value: '取消',
        action: (): void => {
        }
      },
      secondaryButton: {
        value: '删除',
        action: (): void => {
          this.change(word, 'remove', false);
        }
      }
    });
  }

  private pickLanguage(code: string): void {
    this.showLangPicker = false;
    this.langCode = code;
    this.langName = this.langLabel(code);
    this.search = '';
    this.filter = 0;
    this.level = 0;
    this.page = null;
    this.baseVocab = null;
    ImePrefs.setLearningLanguage(code);
    if (ImeEngine.extension) {
      this.reload();
    } else {
      // 学习语言改了：先写设置快照，再让扩展重算统计与生词本
      ImeTransfer.publishSettings();
      this.requestRefresh();
    }
  }

  private words(): VocabWord[] {
    return this.page === null ? [] : (this.page.words ?? []);
  }

  private lastDate(last: string): string {
    return last.length >= 10 ? last.substring(5) : last;
  }

  @Builder
  langPickerOverlay() {
    Column() {
      Column() {
        Text('学习语言')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.set_text'))
          .width('100%')
          .padding({ left: 4, bottom: 8 })
        ForEach(LEARNING_LANGUAGES, (item: string[], index: number) => {
          Row() {
            Text(item[1])
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Blank()
            if (this.langCode === item[0]) {
              Text('✓')
                .fontSize(16)
                .fontColor($r('app.color.set_brand'))
            }
          }
          .width('100%')
          .height(48)
          .padding({ left: 4, right: 4 })
          .border({
            width: { bottom: index === LEARNING_LANGUAGES.length - 1 ? 0 : 0.5 },
            color: $r('app.color.set_line')
          })
          .onClick((): void => {
            this.pickLanguage(item[0]);
          })
        }, (item: string[]) => `vocab_lang_${item[0]}`)
        Text('取消')
          .fontSize(16)
          .fontColor($r('app.color.set_sub'))
          .width('100%')
          .height(46)
          .textAlign(TextAlign.Center)
          .margin({ top: 8 })
          .onClick((): void => {
            this.showLangPicker = false;
          })
      }
      .width('84%')
      .padding({ left: 16, right: 16, top: 16, bottom: 8 })
      .backgroundColor($r('app.color.set_card'))
      .borderRadius(14)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.set_overlay'))
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  detailOverlay() {
    Column() {
      Column() {
        Row() {
          Text(this.detail?.word ?? '')
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.set_text'))
          if ((this.detail?.level ?? '').length > 0) {
            Text(this.detail?.level ?? '')
              .fontSize(12)
              .fontColor($r('app.color.set_sub'))
              .backgroundColor($r('app.color.set_fill'))
              .padding({ left: 7, right: 7, top: 3, bottom: 3 })
              .borderRadius(6)
              .margin({ left: 8 })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if ((this.detail?.source ?? '').length > 0) {
          Text(this.detail?.source ?? '')
            .fontSize(15)
            .fontColor($r('app.color.set_text'))
            .width('100%')
            .margin({ top: 8 })
        }
        if ((this.detail?.example ?? '').length > 0) {
          Text(`例句　${this.detail?.example ?? ''}`)
            .fontSize(13)
            .fontColor($r('app.color.set_sub'))
            .width('100%')
            .margin({ top: 6 })
        }
        Text(`看到 ${this.detail?.seen ?? 0} 次 · 上屏 ${this.detail?.committed ?? 0} 次` +
          ((this.detail?.used ?? 0) > 0 ? ` · 直接打出 ${this.detail?.used ?? 0} 次` : '') +
          ` · 最近 ${this.detail?.last ?? ''}`)
          .fontSize(12)
          .fontColor($r('app.color.set_sub'))
          .width('100%')
          .margin({ top: 8 })

        Row({ space: 10 }) {
          Text((this.detail?.known ?? false) ? '不认识了' : '认识了')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.set_brand'))
            .backgroundColor($r('app.color.set_brand_soft'))
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .borderRadius(16)
            .onClick((): void => {
              const word = this.detail?.word ?? '';
              const known = this.detail?.known ?? false;
              if (word.length > 0) {
                this.change(word, 'known', !known);
              }
            })
          Text('删除')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.set_fresh'))
            .backgroundColor($r('app.color.set_fresh_soft'))
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .borderRadius(16)
            .onClick((): void => {
              const word = this.detail?.word ?? '';
              if (word.length > 0) {
                this.confirmRemove(word);
              }
            })
          Blank()
          Text('关闭')
            .fontSize(14)
            .fontColor($r('app.color.set_sub'))
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .onClick((): void => {
              this.detail = null;
            })
        }
        .width('100%')
        .margin({ top: 16 })
        .alignItems(VerticalAlign.Center)
      }
      .width('86%')
      .padding(16)
      .backgroundColor($r('app.color.set_card'))
      .borderRadius(14)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.set_overlay'))
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  build() {
    Stack() {
      Column() {
        if (this.langCode !== 'off') {
          // 搜索框
          Row() {
            TextInput({ placeholder: '搜索词、中文或例句', text: this.search })
              .fontSize(15)
              .backgroundColor($r('app.color.set_fill'))
              .borderRadius(10)
              .height(38)
              .layoutWeight(1)
              .onChange((value: string): void => {
                this.search = value;
                this.applyLocalFilter();
              })
          }
          .width('100%')

          Column({ space: 10 }) {
            SetSegment({
              options: FILTERS,
              selected: this.filter,
              onPick: (index: number): void => {
                this.filter = index;
                this.applyLocalFilter();
              }
            })

            if (this.levelLabels().length > 1) {
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.levelLabels(), (label: string, index: number) => {
                    SetChip({
                      label: label,
                      selected: this.level === index,
                      onPick: (): void => {
                        this.level = index;
                        this.applyLocalFilter();
                      }
                    })
                  }, (label: string, index: number) => `lv_${index}_${label}`)
                }
              }
              .width('100%')
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .align(Alignment.Start)
            }
          }
          .width('100%')
          .margin({ top: 12 })
        }

        // 词数 + 学习语言
        Row() {
          Text(this.langCode === 'off' ? '打字时候选旁见过的译词都记在这里'
            : `${this.page !== null ? this.page.matched : 0} 个词` +
              (this.syncing ? ' · 同步中…' : (this.waitingExt ? ' · 打开输入法后刷新' : '')))
            .fontSize(13)
            .fontColor($r('app.color.set_sub'))
            .layoutWeight(1)
          Text(`${this.langName} ⌄`)
            .fontSize(13)
            .fontColor($r('app.color.set_brand'))
            .padding({ left: 12, right: 4, top: 4, bottom: 4 })
            .onClick((): void => {
              this.showLangPicker = true;
            })
        }
        .width('100%')
        .margin({ top: 12 })
        .padding({ bottom: 8 })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column() {
            if (this.langCode === 'off') {
              Text('学习语言选了「不显示」，没有在记生词\n点右上角的语言重新选')
                .fontSize(13.5)
                .fontColor($r('app.color.set_sub'))
                .width('100%')
                .textAlign(TextAlign.Center)
                .lineHeight(22)
                .padding({ top: 42, bottom: 42, left: 24, right: 24 })
                .backgroundColor($r('app.color.set_card'))
                .borderRadius(12)
            } else if (this.words().length === 0) {
              Column({ space: 6 }) {
                Text((this.page?.seen ?? 0) === 0 ? '还没有生词\n打字时候选旁的译词会记到这里' : '没有符合的词')
                  .fontSize(13)
                  .fontColor($r('app.color.set_sub'))
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .lineHeight(20)
                if ((this.page?.seen ?? 0) === 0 && this.langCode === 'en' && !this.glossaryInstalled) {
                  Text('英文释义表还没就绪（随包资源首启自动安装），稍后再看。')
                    .fontSize(12)
                    .fontColor($r('app.color.set_fresh'))
                    .width('100%')
                    .textAlign(TextAlign.Center)
                    .lineHeight(18)
                }
              }
              .width('100%')
              .padding({ top: 36, bottom: 36, left: 20, right: 20 })
              .backgroundColor($r('app.color.set_card'))
              .borderRadius(12)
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
                      if (w.level.length > 0) {
                        Text(w.level)
                          .fontSize(11)
                          .fontColor($r('app.color.set_sub'))
                          .backgroundColor($r('app.color.set_fill'))
                          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                          .borderRadius(5)
                      }
                    }
                    .alignItems(VerticalAlign.Bottom)
                    if (w.source.length > 0) {
                      Text(w.source)
                        .fontSize(13)
                        .fontColor($r('app.color.set_sub'))
                        .maxLines(2)
                        .margin({ top: 4 })
                    }
                    Text(`看到 ${w.seen} 次 · ${this.lastDate(w.last)}`)
                      .fontSize(11)
                      .fontColor($r('app.color.set_sub'))
                      .margin({ top: 4 })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (w.known) {
                    Text('认识')
                      .fontSize(12)
                      .fontColor($r('app.color.set_brand'))
                      .backgroundColor($r('app.color.set_brand_soft'))
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(6)
                  } else if (w.fresh) {
                    Text('生词')
                      .fontSize(12)
                      .fontColor($r('app.color.set_fresh'))
                      .backgroundColor($r('app.color.set_fresh_soft'))
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(6)
                  } else {
                    Text('眼熟')
                      .fontSize(12)
                      .fontColor($r('app.color.set_sub'))
                      .backgroundColor($r('app.color.set_fill'))
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(6)
                  }
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
              }
              .width('100%')
              .padding(14)
              .backgroundColor($r('app.color.set_card'))
              .borderRadius(12)
              .margin({ bottom: 10 })
              .onClick((): void => {
                this.detail = w;
              })
            }, (w: VocabWord) => `v_${w.word}_${w.seen}_${w.known ? 1 : 0}_${w.level}`)
            if (this.page !== null && this.page.matched > this.words().length) {
              Text(`只列出最近见到的 ${this.words().length} 个`)
                .fontSize(12)
                .fontColor($r('app.color.set_sub'))
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 6, bottom: 12 })
            }
          }
          .width('100%')
          .padding({ top: 4 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16, top: 12 })

      if (this.showLangPicker) {
        this.langPickerOverlay()
      }
      if (this.detail !== null) {
        this.detailOverlay()
      }
    }
    .width('100%')
    .height('100%')
  }
}
