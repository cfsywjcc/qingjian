/**
 * A8 输入统计 / A9 数据 / A10 关于（harmony-ui.md）：数据都从内核 store 出口读
 * （`statsDetail` 与 PC / 安卓同源 `qingjian_learning::figures`）。
 * 数据页：导出（把清单里的文件拷到用户选的目录）、清空学习数据（危险色，先落盘再删）、
 * 打包日志（文件清单）。关于页：版本号与两张说明卡。
 */
import { fileIo, picker } from '@kit.CoreFileKit';
import { bundleManager, common } from '@kit.AbilityKit';
import { Context } from '@kit.AbilityKit';
import { ImeEngine } from '../inputmethod/model/ImeEngine';
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { ImeShare } from '../inputmethod/model/ImeShare';
import { ImeState } from '../inputmethod/model/ImeState';
import { ImeTransfer } from '../inputmethod/model/ImeTransfer';
import {
  TransferBackupJson,
  TransferCommandJson,
  TransferExportJson,
  TransferFileJson,
  TransferRestoreJson
} from '../inputmethod/model/SettingsJson';
import { SetFoot, SetGroup, SetGroupTitle, SetRow, SetSegment } from './SettingsUI';

/** 鸿蒙版开发者信息（关于页） */
const DEV_NAME = '绒球形机器人';
const DEV_bili_bili = 'https://space.bilibili.com/31261043';
const DEV_QQ_GROUP = '849943201';
/** 上游青简项目（qingjian-team/qingjian）的联系方式，不是鸿蒙版专用 */
const UPSTREAM_QQ_GROUP = '902314603';
const UPSTREAM_QQ_GROUP_URL = 'https://qm.qq.com/q/jBvn2gGTxm';
const UPSTREAM_ISSUES_URL = 'https://github.com/qingjian-team/qingjian/issues/new/choose';

/** statsDetail 的 JSON（字段与 PC / 安卓同源，qingjian-shell store::stats::detail） */
interface StatsCountJson {
  hanzi: number;
  english: number;
}

interface StatsDayJson {
  date: string;
  hanzi: number;
}

interface StatsLevelJson {
  name: string;
  total: number;
  seen: number;
  familiar: number;
  committed: number;
}

interface StatsVocabularyJson {
  language: string;
  seen: number;
  familiar: number;
  committed: number;
  used: number;
  new_this_week: number;
  levels: StatsLevelJson[];
}

interface StatsDetailJson {
  today: StatsCountJson;
  recent: StatsCountJson;
  month: StatsCountJson;
  total: StatsCountJson;
  /** 过去 24 小时每小时的汉字数，最后一格是现在这个钟点 */
  hours: number[];
  hour: number;
  /** 最近 30 天（含今天），早的在前 */
  days: StatsDayJson[];
  best_day: StatsDayJson | null;
  active_days: number;
  average: number;
  today_speed: number | null;
  average_speed: number | null;
  first_choice_rate: number | null;
  clean_rate: number | null;
  keys_per_hanzi: number | null;
  /** 学习语言关着为 null */
  vocabulary: StatsVocabularyJson | null;
}

const LEARNING_LANGUAGE_NAMES: string[][] = [
  ['en', '英语'],
  ['off', '不显示']
];

const PERIODS: string[] = ['今天', '近 7 天', '本月', '累计'];

interface LearnFile {
  name: string;
  path: string;
}

@Component
export struct StatsSettingsPage {
  @State period: number = 0;
  @State total: number = 0;
  @State words: number = 0;
  @State bars: number[] = [];
  @State chartLabels: string[] = [];
  @State speed: string = '—';
  @State speedLabel: string = '今天速度';
  @State firstRate: string = '—';
  @State onceRate: string = '—';
  @State codeLen: string = '—';
  @State best: string = '—';
  @State activeDays: string = '—';
  @State average: string = '—';
  @State vocabOff: boolean = false;
  @State vocabSummary: string = '';
  @State vocabLevels: StatsLevelJson[] = [];
  /** 快照 / 设置一变就重读，不靠切页重建 */
  @StorageProp(ImeState.REVISION) @Watch('onRevision') revision: number = 0;
  private detail: StatsDetailJson | null = null;
  private refreshTimer: number = -1;
  private refreshBase: number = -1;

  private onRevision(): void {
    this.load(this.period);
  }

  aboutToAppear(): void {
    if (!ImeEngine.extension) {
      ImeTransfer.hydrateSettings();
    }
    this.load(0);
    if (!ImeEngine.extension) {
      const ctx = this.getUIContext().getHostContext() as Context;
      void ImeShare.init(ctx).then((): void => {
        this.load(this.period);
        this.requestRefresh();
      });
    }
  }

  aboutToDisappear(): void {
    if (this.refreshTimer !== -1) {
      clearTimeout(this.refreshTimer);
      this.refreshTimer = -1;
    }
  }

  /** 主应用请求扩展刷新快照，短暂轮询等新数据写回 */
  private requestRefresh(): void {
    if (!ImeShare.isUsable()) {
      return;
    }
    const state = ImeTransfer.readState();
    this.refreshBase = state === null ? 0 : state.at;
    if (!ImeTransfer.requestRefresh()) {
      return;
    }
    this.pollRefresh(0);
  }

  private pollRefresh(attempt: number): void {
    if (this.refreshTimer !== -1) {
      clearTimeout(this.refreshTimer);
      this.refreshTimer = -1;
    }
    const state = ImeTransfer.readState();
    if (state !== null && state.at > this.refreshBase) {
      ImeState.bumpRevision();
      return;
    }
    if (attempt >= 8) {
      return;
    }
    this.refreshTimer = setTimeout((): void => {
      this.refreshTimer = -1;
      this.pollRefresh(attempt + 1);
    }, 200);
  }

  private formatCount(value: number): string {
    const text = `${value}`;
    let out = '';
    let count = 0;
    for (let i = text.length - 1; i >= 0; i--) {
      out = text.charAt(i) + out;
      count++;
      if (count % 3 === 0 && i > 0) {
        out = ',' + out;
      }
    }
    return out;
  }

  private shortDate(date: string): string {
    return date.length >= 10 ? date.substring(5) : date;
  }

  private languageName(code: string): string {
    const hit = LEARNING_LANGUAGE_NAMES.find((item: string[]): boolean => item[0] === code);
    return hit === undefined ? code : hit[1];
  }

  /** 24 小时柱状图每 6 小时一个刻度（最后一格是当前钟点） */
  private hourLabels(hour: number): string[] {
    const labels: string[] = [];
    for (let index = 0; index < 24; index++) {
      const clock = (hour - 23 + index + 24) % 24;
      if (clock % 6 === 0) {
        labels.push(`${clock}:00`);
      }
    }
    return labels;
  }

  /** 天柱状图的 4 个日期刻度（MM-DD） */
  private dayLabels(days: StatsDayJson[]): string[] {
    if (days.length === 0) {
      return [];
    }
    const picks: number[] = [0, Math.floor(days.length / 3), Math.floor(days.length * 2 / 3), days.length - 1];
    const labels: string[] = [];
    for (const index of picks) {
      const label = this.shortDate(days[index].date);
      if (labels.length === 0 || labels[labels.length - 1] !== label) {
        labels.push(label);
      }
    }
    return labels;
  }

  private load(period: number): void {
    this.period = period;
    let raw: object | null = null;
    if (ImeEngine.extension) {
      // 扩展进程直接读自己的数据目录
      const language = ImePrefs.learningLanguage();
      raw = ImeEngine.statsDetail(language === '' ? 'en' : language);
    } else {
      // 主应用只读扩展写进共享目录的状态快照（不直接读扩展数据）
      const state = ImeTransfer.readState();
      if (state !== null && state.statsDetail !== undefined) {
        raw = state.statsDetail;
      }
    }
    if (raw === null) {
      return;
    }
    const detail = raw as StatsDetailJson;
    this.detail = detail;
    const count = period === 0 ? detail.today
      : period === 1 ? detail.recent
        : period === 2 ? detail.month : detail.total;
    this.total = count.hanzi;
    this.words = count.english;
    // 柱状：今天用 24 小时逐时；近 7 天 / 本月 / 累计用最近 30 天（近 7 天取最后 7 根），归一化到 0–1
    let source: number[] = [];
    if (period === 0) {
      source = detail.hours;
      this.chartLabels = this.hourLabels(detail.hour);
    } else if (period === 1) {
      const last7 = detail.days.slice(Math.max(0, detail.days.length - 7));
      source = last7.map((d: StatsDayJson): number => d.hanzi);
      this.chartLabels = this.dayLabels(last7);
    } else {
      source = detail.days.map((d: StatsDayJson): number => d.hanzi);
      this.chartLabels = this.dayLabels(detail.days);
    }
    let peak = 0;
    for (const h of source) {
      peak = Math.max(peak, h);
    }
    this.bars = source.map((h: number): number => peak > 0 ? h / peak : 0);
    const speed = period === 0 ? detail.today_speed : detail.average_speed;
    this.speed = speed === null ? '—' : `${Math.round(speed)} 字/分`;
    this.speedLabel = period === 0 ? '今天速度' : '平均速度';
    this.firstRate = this.pct(detail.first_choice_rate);
    this.onceRate = this.pct(detail.clean_rate);
    this.codeLen = detail.keys_per_hanzi === null ? '—' : `${detail.keys_per_hanzi.toFixed(1)} 键/字`;
    const best = detail.best_day;
    this.best = best === null ? '—' : `${this.shortDate(best.date)} · ${this.formatCount(best.hanzi)} 字`;
    this.activeDays = `${detail.active_days} 天`;
    this.average = detail.active_days === 0 ? '—' : `${this.formatCount(detail.average)} 字`;
    // 学习语言词汇一节
    const vocab = detail.vocabulary;
    if (vocab === null || vocab === undefined) {
      this.vocabOff = true;
      this.vocabSummary = '学习语言选了「不显示」，不统计词汇';
      this.vocabLevels = [];
    } else {
      this.vocabOff = false;
      const name = this.languageName(vocab.language);
      this.vocabSummary = vocab.seen === 0
        ? `${name}：还没见过译词`
        : `${name}：见过 ${this.formatCount(vocab.seen)} 个词，看熟 ${this.formatCount(vocab.familiar)} 个，` +
          `上屏过 ${this.formatCount(vocab.committed)} 个，近 7 天新见 ${this.formatCount(vocab.new_this_week)} 个`;
      this.vocabLevels = vocab.levels ?? [];
    }
  }

  /** 0–1 比例 → 百分数；没有记录是 — */
  private pct(value: number | null): string {
    return value === null ? '—' : `${Math.round(value * 100)}%`;
  }

  build() {
    Scroll() {
      Column() {
        SetSegment({
          options: PERIODS,
          selected: this.period,
          onPick: (index: number): void => {
            this.load(index);
          }
        })

        Column() {
          SetGroup() {
            Column({ space: 8 }) {
              StatsBigValue({
                value: this.formatCount(this.total),
                label: '字',
                sub: `· 英文 ${this.formatCount(this.words)} 词`
              })
              // 柱状图
              Row({ space: 2 }) {
                ForEach(this.bars, (h: number, index: number) => {
                  Column()
                    .layoutWeight(1)
                    .height(Math.max(2, 64 * Math.min(1, h)))
                    .borderRadius(2)
                    .backgroundColor(index === this.bars.length - 1
                      ? $r('app.color.set_brand') : $r('app.color.set_chart'))
                }, (h: number, index: number) => `bar_${index}_${Math.round(h * 100)}`)
              }
              .width('100%')
              .height(66)
              .alignItems(VerticalAlign.Bottom)
              if (this.chartLabels.length > 0) {
                Row() {
                  ForEach(this.chartLabels, (label: string, index: number) => {
                    if (index > 0) {
                      Blank()
                    }
                    Text(label)
                      .fontSize(11)
                      .fontColor($r('app.color.set_faint'))
                  }, (label: string, index: number) => `chart_label_${index}_${label}`)
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding(16)
          }
          if (this.period === 3) {
            SetFoot({ label: '柱子是最近 30 天，不是全部历史。' })
          }
        }
        .margin({ top: 12 })

        SetGroupTitle({ label: '打字质量' })
        SetGroup() {
          Column() {
            Row() {
              StatsQualityCell({ label: this.speedLabel, value: this.speed })
              StatsQualityCell({ label: '首选率', value: this.firstRate })
            }
            .width('100%')
            Row() {
              StatsQualityCell({ label: '一次打对', value: this.onceRate })
              StatsQualityCell({ label: '平均码长', value: this.codeLen })
            }
            .width('100%')
          }
          .width('100%')
          .padding({ top: 8, bottom: 8 })
        }
        SetFoot({ label: '首选率是第一就选中意的比例；一次打对是没有用退格修正的比例。' })

        SetGroupTitle({ label: '其他数字' })
        SetGroup() {
          Column() {
            StatsValueRow({ label: '最多的一天', value: this.best })
            Divider().color($r('app.color.set_line')).strokeWidth(0.5).margin({ left: 16, right: 16 })
            StatsValueRow({ label: '有输入的天数', value: this.activeDays })
            Divider().color($r('app.color.set_line')).strokeWidth(0.5).margin({ left: 16, right: 16 })
            StatsValueRow({ label: '有输入的日子平均', value: this.average })
          }
          .width('100%')
        }

        SetGroupTitle({ label: '词汇' })
        SetGroup() {
          Column() {
            Text(this.vocabSummary)
              .fontSize(14)
              .fontColor($r('app.color.set_text'))
              .lineHeight(20)
              .width('100%')
              .padding({ left: 16, right: 16, top: 12, bottom: 10 })
            if (this.vocabLevels.length > 0) {
              Divider().color($r('app.color.set_line')).strokeWidth(0.5).margin({ left: 16, right: 16 })
              Column() {
                ForEach(this.vocabLevels, (level: StatsLevelJson) => {
                  StatsVocabLevelRow({
                    name: level.name,
                    seen: level.seen,
                    familiar: level.familiar,
                    total: level.total
                  })
                }, (level: StatsLevelJson) => `level_${level.name}_${level.seen}_${level.familiar}`)
              }
              .width('100%')
              .padding({ top: 4, bottom: 10 })
            }
          }
          .width('100%')
        }
        if (this.vocabLevels.length > 0) {
          SetFoot({ label: '进度条：浅色是见过的词，深色是看熟的词，底是这一级的全部词汇。' })
        }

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

/** 输入统计页的数值块：用 @Prop 接收，数值变化时随父组件刷新（@Builder 按值传参不会刷新） */
@Component
struct StatsBigValue {
  @Prop value: string = '';
  @Prop label: string = '';
  @Prop sub: string = '';

  build() {
    Column() {
      Text(this.value)
        .fontSize(40)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.set_text'))
      Row({ space: 6 }) {
        Text(this.label)
          .fontSize(15)
          .fontColor($r('app.color.set_sub'))
        Text(this.sub)
          .fontSize(13)
          .fontColor($r('app.color.set_sub'))
      }
      .margin({ top: 2 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ top: 6, bottom: 6 })
  }
}

@Component
struct StatsQualityCell {
  @Prop label: string = '';
  @Prop value: string = '';

  build() {
    Column() {
      Text(this.value)
        .fontSize(18)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.set_text'))
      Text(this.label)
        .fontSize(12)
        .fontColor($r('app.color.set_sub'))
        .margin({ top: 3 })
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
    .padding({ top: 8, bottom: 8 })
  }
}

@Component
struct StatsValueRow {
  @Prop label: string = '';
  @Prop value: string = '';

  build() {
    Row() {
      Text(this.label)
        .fontSize(15)
        .fontColor($r('app.color.set_text'))
        .layoutWeight(1)
      Text(this.value)
        .fontSize(14)
        .fontColor($r('app.color.set_sub'))
    }
    .width('100%')
    .constraintSize({ minHeight: 46 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }
}

@Component
struct StatsVocabLevelRow {
  @Prop name: string = '';
  @Prop seen: number = 0;
  @Prop familiar: number = 0;
  @Prop total: number = 0;

  private levelWidth(value: number, total: number): string {
    if (total <= 0) {
      return '0%';
    }
    const pct = Math.min(100, Math.max(0, value * 100 / total));
    return `${pct}%`;
  }

  build() {
    Column() {
      Row() {
        Text(this.name)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.set_text'))
          .layoutWeight(1)
        Text(`见过 ${this.seen} · 看熟 ${this.familiar} / 共 ${this.total}`)
          .fontSize(12)
          .fontColor($r('app.color.set_sub'))
      }
      .width('100%')

      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width('100%')
          .height(6)
          .borderRadius(3)
          .backgroundColor($r('app.color.set_fill'))
        Row()
          .width(this.levelWidth(this.seen, this.total))
          .height(6)
          .borderRadius(3)
          .backgroundColor($r('app.color.set_chart'))
        Row()
          .width(this.levelWidth(this.familiar, this.total))
          .height(6)
          .borderRadius(3)
          .backgroundColor($r('app.color.set_brand'))
      }
      .width('100%')
      .height(6)
      .margin({ top: 6 })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 6, bottom: 6 })
  }
}

@Component
export struct DataSettingsPage {
  @State files: LearnFile[] = [];
  @State exportReady: boolean = false;
  @State exportNames: string[] = [];
  @State toast: string = '';
  @State backupReady: boolean = false;
  @State backupScope: string = '';
  @State backupName: string = '';
  @State backupSize: number = 0;
  @State backupMessage: string = '';
  @State restoreMessage: string = '';
  @State busy: boolean = false;
  private context: Context | undefined = undefined;
  private refreshTimer: number = -1;
  private backupAt: number = 0;
  private backupPendingSeen: boolean = false;
  private pendingBackupScope: string = '';
  private pendingBackupSince: number = 0;
  private restorePendingSince: number = 0;
  private restorePendingSeen: boolean = false;

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as Context;
    if (!ImeEngine.extension) {
      ImeTransfer.hydrateSettings();
    }
    this.reload();
    // 备份在扩展里异步执行：页面开着时定时刷新状态，完成后自动弹保存框
    this.refreshTimer = setInterval((): void => {
      this.reload();
    }, 1200);
  }

  aboutToDisappear(): void {
    if (this.refreshTimer !== -1) {
      clearInterval(this.refreshTimer);
      this.refreshTimer = -1;
    }
  }

  /** 页内提示 + 系统 toast，避免提示落在屏幕下方看不到 */
  private showToast(message: string): void {
    this.toast = message;
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (err) {
      // 页面还没挂好时忽略
    }
  }

  /** 解析 learning_files 出口（{name,path} 数组，兼容 [[name,path]]） */
  private parseFiles(raw: object): LearnFile[] {
    const list: LearnFile[] = [];
    if (!Array.isArray(raw)) {
      return list;
    }
    for (const item of raw as object[]) {
      if (Array.isArray(item)) {
        const pair = item as string[];
        if (pair.length >= 2) {
          list.push({ name: pair[0], path: pair[1] });
        }
      } else {
        const entry = item as TransferFileJson;
        if (entry.name !== undefined && entry.path !== undefined) {
          list.push({ name: entry.name, path: entry.path });
        }
      }
    }
    return list;
  }

  private reload(): void {
    const state = ImeTransfer.readState();
    if (ImeEngine.extension) {
      const raw = ImeEngine.learningFiles();
      if (raw !== null) {
        this.files = this.parseFiles(raw);
      }
    } else if (state !== null) {
      // 主应用只读扩展写出的状态快照：导出由扩展生成到共享目录 export/
      if (state.files !== undefined) {
        const list: LearnFile[] = [];
        for (const item of state.files) {
          list.push({ name: item.name, path: item.path });
        }
        this.files = list;
      }
      if (state.export !== undefined) {
        const info: TransferExportJson = state.export;
        this.exportReady = info.ready && info.names.length > 0;
        this.exportNames = info.names;
      }
      if (state.lastResult !== undefined && state.lastResult.length > 0 && this.toast.length === 0) {
        this.toast = state.lastResult;
      }
    }
    if (state !== null) {
      if (state.backup !== undefined) {
        const info: TransferBackupJson = state.backup;
        this.backupReady = info.ready && info.name.length > 0 && this.backupFileExists(info.name);
        this.backupScope = info.scope;
        this.backupName = info.name;
        this.backupSize = info.size;
        this.backupMessage = info.message;
        this.backupAt = info.at;
      }
      if (state.restore !== undefined) {
        this.restoreMessage = state.restore.message;
      }
    }
    this.checkPendingBackup();
    this.checkPendingRestore();
  }

  /** 后台恢复完成时弹结果对话框；成功与失败都明确提示 */
  private checkPendingRestore(): void {
    if (this.restorePendingSince === 0) {
      return;
    }
    const state = ImeTransfer.readState();
    if (state === null || state.restore === undefined) {
      return;
    }
    const info = state.restore;
    if (info.at < this.restorePendingSince) {
      return;
    }
    if (info.done === false) {
      this.restoreMessage = '正在恢复…';
      return;
    }
    this.finishRestore(info);
  }

  private finishRestore(info: TransferRestoreJson): void {
    this.restorePendingSince = 0;
    this.busy = false;
    this.restoreMessage = info.message;
    if (!ImeEngine.extension) {
      ImeTransfer.hydrateSettings();
    }
    this.reload();
    AlertDialog.show({
      title: info.ok ? '恢复完成' : '恢复失败',
      message: info.ok ? `${info.message}，恢复内容已重新加载。` : info.message,
      confirm: {
        value: '知道了',
        action: (): void => {
        }
      }
    });
  }

  private backupFileExists(name: string): boolean {
    const dir = ImeShare.backupDir();
    if (dir === '' || name.length === 0) {
      return false;
    }
    try {
      return fileIo.accessSync(`${dir}/${name}`);
    } catch (err) {
      return false;
    }
  }

  /** 后台备份完成 / 失败时给提示；成功就直接弹保存框 */
  private checkPendingBackup(): void {
    if (this.pendingBackupScope === '' || this.backupAt < this.pendingBackupSince) {
      return;
    }
    if (this.backupScope !== this.pendingBackupScope) {
      return;
    }
    if (this.backupReady) {
      this.pendingBackupScope = '';
      this.pendingBackupSince = 0;
      this.busy = false;
      this.showToast(this.backupMessage.length > 0 ? this.backupMessage : '备份完成');
      this.saveLatestBackup();
    } else if (this.backupMessage.indexOf('失败') >= 0) {
      this.pendingBackupScope = '';
      this.pendingBackupSince = 0;
      this.busy = false;
      this.showToast(this.backupMessage);
    }
  }

  private scopeLabel(scope: string): string {
    if (scope === 'learning') {
      return '学习数据';
    }
    if (scope === 'dicts') {
      return '词库';
    }
    if (scope === 'resources') {
      return '内置资源';
    }
    return '完整备份';
  }

  private formatSize(bytes: number): string {
    if (bytes >= 1024 * 1024 * 1024) {
      return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
    }
    if (bytes >= 1024 * 1024) {
      return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
    }
    if (bytes >= 1024) {
      return `${Math.round(bytes / 1024)} KB`;
    }
    return `${bytes} B`;
  }

  private sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void): void => {
      setTimeout((): void => {
        resolve();
      }, ms);
    });
  }

  private ensureDir(dir: string): void {
    try {
      fileIo.mkdirSync(dir, true);
    } catch (err) {
      // 已存在
    }
  }

  /** 异步分块复制：共享目录里的文件 → 系统保存选择器返回的 URI（大备份包也不一次读进内存） */
  private async copyPathToUri(srcPath: string, dstUri: string): Promise<void> {
    const chunk = new ArrayBuffer(1024 * 1024);
    const src = await fileIo.open(srcPath, fileIo.OpenMode.READ_ONLY);
    const dst = await fileIo.open(dstUri, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      let len = await fileIo.read(src.fd, chunk);
      while (len > 0) {
        await fileIo.write(dst.fd, chunk, { length: len });
        len = await fileIo.read(src.fd, chunk);
      }
    } finally {
      await fileIo.close(src);
      await fileIo.close(dst);
    }
  }

  /** 异步分块复制：选择器返回的 URI → 共享目录 restore/ */
  private async copyUriToPath(srcUri: string, dstPath: string): Promise<void> {
    const chunk = new ArrayBuffer(1024 * 1024);
    const src = await fileIo.open(srcUri, fileIo.OpenMode.READ_ONLY);
    const dst = await fileIo.open(dstPath,
      fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    try {
      let len = await fileIo.read(src.fd, chunk);
      while (len > 0) {
        await fileIo.write(dst.fd, chunk, { length: len });
        len = await fileIo.read(src.fd, chunk);
      }
    } finally {
      await fileIo.close(src);
      await fileIo.close(dst);
    }
  }

  private uriName(uri: string, fallback: string): string {
    const clean = uri.split('?')[0];
    const idx = clean.lastIndexOf('/');
    let name = idx >= 0 ? clean.substring(idx + 1) : clean;
    try {
      name = decodeURIComponent(name);
    } catch (err) {
      // 保持原样
    }
    return name.length > 0 ? name : fallback;
  }

  /** 点备份先确认是否提交请求 */
  private confirmStartBackup(scope: string): void {
    AlertDialog.show({
      title: '提交备份请求',
      message: `确定要备份${this.scopeLabel(scope)}吗？`,
      primaryButton: {
        value: '取消',
        action: (): void => {
        }
      },
      secondaryButton: {
        value: '备份',
        action: (): void => {
          this.startBackup(scope);
        }
      }
    });
  }

  /** 清空共享目录里的备份包缓存（不碰学习数据、词库、资源） */
  private clearBackupCache(): void {
    const dir = ImeShare.backupDir();
    let removed = 0;
    if (dir !== '') {
      try {
        const names = fileIo.listFileSync(dir);
        for (const name of names) {
          const path = `${dir}/${name}`;
          try {
            if (fileIo.statSync(path).isDirectory()) {
              fileIo.rmdirSync(path);
            } else {
              fileIo.unlinkSync(path);
            }
            removed++;
          } catch (err) {
            // 单个文件删不掉不影响其余
          }
        }
      } catch (err) {
        // 目录不存在
      }
    }
    this.backupReady = false;
    this.backupScope = '';
    this.backupName = '';
    this.backupSize = 0;
    this.backupMessage = '';
    const cmd: TransferCommandJson = { id: Date.now(), op: 'clearBackup' };
    ImeTransfer.sendCommand(cmd);
    this.showToast(removed > 0 ? `已清空 ${removed} 个备份缓存文件` : '备份缓存已清空');
  }

  private confirmClearBackup(): void {
    AlertDialog.show({
      title: '清空备份缓存',
      message: '删除共享目录里缓存的备份包与临时文件；学习数据、词库、内置资源不受影响。',
      primaryButton: {
        value: '取消',
        action: (): void => {
        }
      },
      secondaryButton: {
        value: '清空',
        action: (): void => {
          this.clearBackupCache();
        }
      }
    });
  }

  /** 启动备份；等一会儿如果已完成就直接弹保存框，否则后台继续，完成后自动弹保存框 */
  private async startBackup(scope: string): Promise<void> {
    if (this.busy) {
      this.showToast('正在处理中，请稍候');
      return;
    }
    const before = Date.now();
    this.busy = true;
    this.backupPendingSeen = false;
    this.pendingBackupScope = scope;
    this.pendingBackupSince = before;
    this.showToast(`正在备份${this.scopeLabel(scope)}…`);
    if (ImeEngine.extension) {
      ImeTransfer.requestBackup(scope);
    } else {
      const cmd: TransferCommandJson = { id: before, op: 'backup', target: scope };
      const ok = ImeTransfer.sendCommand(cmd);
      if (!ok) {
        this.busy = false;
        this.pendingBackupScope = '';
        this.pendingBackupSince = 0;
        this.showToast('共享目录不可用，无法备份');
        return;
      }
    }
    const done = await this.waitBackup(before, scope, 2000);
    this.busy = false;
    this.reload();
    if (this.pendingBackupScope === '') {
      // reload 里已处理完成或失败
      return;
    }
    if (done) {
      this.pendingBackupScope = '';
      this.pendingBackupSince = 0;
      this.showToast(this.backupMessage.length > 0 ? this.backupMessage : '备份完成');
      await this.saveLatestBackup();
    } else if (this.backupPendingSeen) {
      this.showToast('备份进行中，完成后会自动弹出保存窗口');
    } else {
      this.pendingBackupScope = '';
      this.pendingBackupSince = 0;
      this.showToast('已提交备份请求，打开一次键盘后生效');
    }
  }

  private async waitBackup(before: number, scope: string, timeoutMs: number): Promise<boolean> {
    const start = Date.now();
    while (Date.now() - start < timeoutMs) {
      await this.sleep(200);
      const state = ImeTransfer.readState();
      if (state !== null && state.backup !== undefined) {
        const info = state.backup;
        if (info.at >= before && info.scope === scope) {
          this.backupReady = info.ready && info.name.length > 0;
          this.backupScope = info.scope;
          this.backupName = info.name;
          this.backupSize = info.size;
          this.backupMessage = info.message;
          this.backupAt = info.at;
          this.backupPendingSeen = true;
          if (info.ready) {
            return true;
          }
          if (info.message.indexOf('失败') >= 0) {
            return false;
          }
        }
      }
    }
    return false;
  }

  /** 把共享目录 backup/ 里最近一份备份包保存到用户选择的位置 */
  private async saveLatestBackup(): Promise<void> {
    if (this.context === undefined) {
      return;
    }
    if (!this.backupReady || this.backupName.length === 0) {
      this.showToast('还没有可保存的备份包');
      return;
    }
    const src = `${ImeShare.backupDir()}/${this.backupName}`;
    try {
      const view = new picker.DocumentViewPicker(this.context);
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [this.backupName];
      const uris = await view.save(options);
      if (uris.length === 0) {
        return;
      }
      await this.copyPathToUri(src, uris[0]);
      this.showToast(`已保存备份包 ${this.backupName}`);
    } catch (err) {
      this.showToast(`保存备份失败：${String(err)}`);
    }
  }

  private async restoreBackupZip(): Promise<void> {
    if (this.context === undefined || this.busy) {
      return;
    }
    try {
      const view = new picker.DocumentViewPicker(this.context);
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      const uris = await view.select(options);
      if (uris.length === 0) {
        return;
      }
      const name = this.uriName(uris[0], `restore-${Date.now()}.zip`);
      if (!name.endsWith('.zip')) {
        this.showToast('请选择 .zip 备份包');
        return;
      }
      const dir = ImeShare.restoreDir();
      if (dir === '') {
        this.showToast('共享目录不可用，无法恢复');
        return;
      }
      this.ensureDir(dir);
      this.showToast('正在读取备份包…');
      const dest = `${dir}/${name}`;
      await this.copyUriToPath(uris[0], dest);
      await this.submitRestore('auto', [dest]);
    } catch (err) {
      this.showToast(`选择备份包失败：${String(err)}`);
    }
  }

  private async submitRestore(scope: string, paths: string[]): Promise<void> {
    const before = Date.now();
    this.busy = true;
    this.restorePendingSince = before;
    this.restorePendingSeen = false;
    this.restoreMessage = '正在恢复…';
    this.showToast('正在恢复，请稍候…');
    if (ImeEngine.extension) {
      ImeTransfer.requestRestore(scope, paths);
    } else {
      const cmd: TransferCommandJson = { id: before, op: 'restore', target: scope, paths: paths };
      const ok = ImeTransfer.sendCommand(cmd);
      if (!ok) {
        this.busy = false;
        this.restorePendingSince = 0;
        this.showToast('共享目录不可用，无法恢复');
        return;
      }
    }
    const res = await this.waitRestore(before, 30000);
    if (this.restorePendingSince === 0) {
      // 定时刷新已先一步弹出结果
      return;
    }
    if (res !== null) {
      this.finishRestore(res);
      return;
    }
    this.busy = false;
    if (!this.restorePendingSeen) {
      this.restorePendingSince = 0;
      this.restoreMessage = '已提交恢复请求，打开一次输入法后生效';
      this.showToast(this.restoreMessage);
    } else {
      this.restoreMessage = '恢复仍在进行，完成后会弹出提示…';
      this.showToast(this.restoreMessage);
    }
  }

  private async waitRestore(before: number, timeoutMs: number): Promise<TransferRestoreJson | null> {
    const start = Date.now();
    while (Date.now() - start < timeoutMs) {
      await this.sleep(200);
      const state = ImeTransfer.readState();
      if (state !== null && state.restore !== undefined) {
        const info = state.restore;
        if (info.at >= before) {
          if (info.done === false) {
            this.restorePendingSeen = true;
            this.restoreMessage = '正在恢复…';
            continue;
          }
          return info;
        }
      }
      if (!this.restorePendingSeen && Date.now() - start > 1500) {
        return null;
      }
    }
    return null;
  }

  /** 导出：走系统保存文件选择器（save），把清单里的文件写到用户选定的位置 */
  private async pickAndCopy(files: LearnFile[]): Promise<void> {
    if (this.context === undefined) {
      return;
    }
    if (files.length === 0) {
      this.toast = '没有可导出的文件';
      return;
    }
    try {
      const view = new picker.DocumentViewPicker(this.context);
      const names: string[] = [];
      for (const file of files) {
        names.push(file.name);
      }
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = names;
      const uris = await view.save(options);
      if (uris.length === 0) {
        return;
      }
      let copied = 0;
      const count = Math.min(files.length, uris.length);
      for (let i = 0; i < count; i++) {
        try {
          const src = await fileIo.open(files[i].path, fileIo.OpenMode.READ_ONLY);
          const stat = await fileIo.stat(src.fd);
          const buf = new ArrayBuffer(stat.size);
          await fileIo.read(src.fd, buf);
          await fileIo.close(src);
          const dst = await fileIo.open(uris[i],
            fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
          await fileIo.write(dst.fd, buf);
          await fileIo.close(dst);
          copied++;
        } catch (err) {
          // 单个文件失败继续
        }
      }
      this.toast = `已导出 ${copied} 个文件`;
    } catch (err) {
      this.toast = `导出失败：${String(err)}`;
    }
  }

  private async exportData(): Promise<void> {
    if (ImeEngine.extension) {
      await this.pickAndCopy(this.files);
      return;
    }
    if (this.exportReady) {
      const dir = ImeShare.exportDir();
      const list: LearnFile[] = [];
      for (const name of this.exportNames) {
        list.push({ name: name, path: `${dir}/${name}` });
      }
      await this.pickAndCopy(list);
      return;
    }
    // 扩展不在这边进程里：只写导出命令到共享目录，扩展唤起时生成文件
    const cmd: TransferCommandJson = { id: Date.now(), op: 'export' };
    const ok = ImeTransfer.sendCommand(cmd);
    this.toast = ok ? '已请求导出，唤起输入法后回到此页保存' : '共享目录不可用，无法导出';
  }

  /** 清空学习数据：扩展进程里直接清；主应用写命令交给扩展 */
  private clearLearning(): void {
    if (ImeEngine.extension) {
      const removed = ImeEngine.rebuildAfterClear();
      this.toast = removed >= 0 ? `已清空（删了 ${removed} 个文件），继续打字即可` : '清空失败';
      this.reload();
      return;
    }
    const cmd: TransferCommandJson = {
      id: Date.now(),
      op: 'clearLearning',
      habits: true,
      vocabulary: true
    };
    const ok = ImeTransfer.sendCommand(cmd);
    this.toast = ok ? '已请求清空，唤起输入法后生效' : '共享目录不可用，无法清空';
  }

  private confirmClear(): void {
    AlertDialog.show({
      title: '清空学习数据',
      message: '删除全部学习记录；词库与设置保留，不可恢复。',
      primaryButton: {
        value: '取消',
        action: (): void => {
        }
      },
      secondaryButton: {
        value: '清空',
        action: (): void => {
          this.clearLearning();
        }
      }
    });
  }

  build() {
    Scroll() {
      Column() {
        SetGroupTitle({ label: '备份' })
        SetGroup() {
          SetRowProxy({
            title: '备份学习数据',
            value: '习惯 / 统计 / 生词本',
            onPick: (): void => {
              this.confirmStartBackup('learning');
            }
          })
          SetRowProxy({
            title: '备份词库',
            value: '导入的词库',
            onPick: (): void => {
              this.confirmStartBackup('dicts');
            }
          })
          SetRowProxy({
            title: '备份内置资源',
            value: '词库与模型',
            onPick: (): void => {
              this.confirmStartBackup('resources');
            }
          })
          SetRowProxy({
            title: '完整备份',
            value: '全部数据与设置',
            onPick: (): void => {
              this.confirmStartBackup('full');
            }
          })
          SetRowProxy({
            title: '保存最近备份包',
            value: this.backupReady
              ? `${this.scopeLabel(this.backupScope)} · ${this.formatSize(this.backupSize)}`
              : (this.busy ? '处理中…' : '还没有'),
            onPick: (): void => {
              this.saveLatestBackup();
            }
          })
          SetRowProxy({
            title: '清空备份缓存',
            value: this.backupReady ? this.formatSize(this.backupSize) : '无',
            danger: true,
            onPick: (): void => {
              this.confirmClearBackup();
            }
          })
        }
        SetFoot({ label: '备份包是 zip，内含校验清单，可用于完整性检查与恢复；剪贴板历史不进备份。' })

        SetGroupTitle({ label: '恢复' })
        SetGroup() {
          SetRowProxy({
            title: '从备份包恢复',
            value: this.busy && this.restorePendingSince > 0 ? '正在恢复…' : '选 .zip 备份包',
            onPick: (): void => {
              this.restoreBackupZip();
            }
          })
        }
        SetFoot({ label: this.restoreMessage.length > 0 ? this.restoreMessage
          : '恢复会覆盖同名文件；学习数据 / 词库 / 资源恢复后引擎自动重载。' })

        SetGroupTitle({ label: '清空' })
        SetGroup() {
          SetRowProxy({
            title: '清空学习数据',
            danger: true,
            onPick: (): void => {
              this.confirmClear();
            }
          })
        }
        SetFoot({ label: '删除全部学习记录；词库与设置保留，不可恢复。' })
        if (this.toast.length > 0) {
          SetFoot({ label: this.toast })
        }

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

/** 行（只这里用的转发，避免多一层 prop） */
@Component
struct SetRowProxy {
  title: string = '';
  value: string = '';
  danger: boolean = false;
  onPick: () => void = (): void => {
  };

  build() {
    Row() {
      Text(this.title)
        .fontSize(16)
        .fontColor(this.danger ? $r('app.color.set_danger') : $r('app.color.set_text'))
      Blank()
      if (this.value.length > 0) {
        Text(this.value)
          .fontSize(15)
          .fontColor($r('app.color.set_sub'))
      }
      Text('›')
        .fontSize(18)
        .fontColor($r('app.color.set_faint'))
        .margin({ left: 6 })
    }
    .width('100%')
    .height(48)
    .padding({ left: 14, right: 14 })
    .onClick((): void => {
      this.onPick();
    })
  }
}

@Component
export struct AboutSettingsPage {
  @State version: string = '';
  /** 进开源许可页（SettingsNav 把栈操作传进来） */
  onOpenLicenses: () => void = (): void => {
  };
  /** 进隐私政策页（SettingsNav 把栈操作传进来） */
  onOpenPrivacy: () => void = (): void => {
  };

  aboutToAppear(): void {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.version = info.versionName;
    } catch (err) {
      this.version = '';
    }
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (err) {
      // 页面没挂好时忽略
    }
  }

  /** 主应用里拉起系统浏览器/邮件；扩展里没有 openLink，退回提示手动访问 */
  private openLink(address: string): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      ctx.openLink(address).catch((): void => {
        this.toast(`打不开，请手动访问 ${address}`);
      });
    } catch (err) {
      this.toast(`打不开，请手动访问 ${address}`);
    }
  }

  build() {
    Scroll() {
      Column() {
        Column({ space: 8 }) {
          // 品牌图标（两根竹简）
          Image($r('app.media.startIcon'))
            .width(80).height(80)
            .borderRadius(11)
          Text('青简RQ')
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.set_text'))
          Text(this.version.length > 0 ? `版本 ${this.version}` : '输入法')
            .fontSize(13)
            .fontColor($r('app.color.set_sub'))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding({ top: 24, bottom: 24 })

        SetGroup() {
          Column() {
            Text('全部在本机')
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Text('打字、学习、统计都在设备上完成，应用不联网。')
              .fontSize(13)
              .fontColor($r('app.color.set_sub'))
              .margin({ top: 4 })
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding(14)
          Divider().color($r('app.color.set_line')).strokeWidth(0.5).margin({ left: 14, right: 14 })
          Row({ space: 10 }) {
            Column() {
              Text('隐私政策')
                .fontSize(16)
                .fontColor($r('app.color.set_text'))
              Text('青简RQ 如何处理你的信息。')
                .fontSize(13)
                .fontColor($r('app.color.set_sub'))
                .margin({ top: 4 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Text('›')
              .fontSize(18)
              .fontColor($r('app.color.set_faint'))
          }
          .width('100%')
          .padding(14)
          .alignItems(VerticalAlign.Center)
          .onClick((): void => {
            this.onOpenPrivacy();
          })
          Divider().color($r('app.color.set_line')).strokeWidth(0.5).margin({ left: 14, right: 14 })
          Row({ space: 10 }) {
            Column() {
              Text('开源许可')
                .fontSize(16)
                .fontColor($r('app.color.set_text'))
              Text('开源库与数据资源的来源和许可。')
                .fontSize(13)
                .fontColor($r('app.color.set_sub'))
                .margin({ top: 4 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Text('›')
              .fontSize(18)
              .fontColor($r('app.color.set_faint'))
          }
          .width('100%')
          .padding(14)
          .alignItems(VerticalAlign.Center)
          .onClick((): void => {
            this.onOpenLicenses();
          })
        }

        SetGroupTitle({ label: '鸿蒙版开发者' })
        SetGroup() {
          SetRow({
            title: '哔哩哔哩',
            value: '绒球形机器人',
            onPick: (): void => {
              this.openLink(DEV_bili_bili);
            }
          })
          Divider().color($r('app.color.set_line')).strokeWidth(0.5).margin({ left: 14, right: 14 })
          SetRow({
            title: '鸿蒙开发交流群',
            value: DEV_QQ_GROUP,
            onPick: (): void => {
              this.toast(`鸿蒙开发交流群：${DEV_QQ_GROUP}`);
            }
          })
        }

        SetGroupTitle({ label: '上游青简项目' })
        SetGroup() {
          SetRow({
            title: '上游 QQ 群（青简内测）',
            value: UPSTREAM_QQ_GROUP,
            onPick: (): void => {
              this.openLink(UPSTREAM_QQ_GROUP_URL);
            }
          })
          Divider().color($r('app.color.set_line')).strokeWidth(0.5).margin({ left: 14, right: 14 })
          SetRow({
            title: '上游问题反馈',
            value: 'GitHub Issues',
            onPick: (): void => {
              this.openLink(UPSTREAM_ISSUES_URL);
            }
          })
        }
        SetFoot({ label: '「上游青简项目」的 QQ 群与 GitHub Issues 属于上游仓库 qingjian-team/qingjian，不是鸿蒙版专用；鸿蒙版开发者信息见上面一组。' })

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
