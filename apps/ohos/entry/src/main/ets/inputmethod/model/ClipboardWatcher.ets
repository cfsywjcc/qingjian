/**
 * 剪贴板记录（鸿蒙）：不读系统剪贴板（不需要 READ_PASTEBOARD），
 * 靠「输入法能看到输入框内容」反推用户刚复制 / 剪切了什么：
 *
 * 1. 订阅系统剪贴板 update 事件（只通知「剪贴板变了」，不读内容，无需权限）；
 * 2. 通过 KeyboardDelegate 的 textChange / selectionChange 与 InputClient 读到的
 *    输入框全文、选区，知道当前选中的文字（复制）或刚被删掉的选区（剪切）；
 * 3. update 事件到达时取这份文字记进历史（同一份内容短时间去重）。
 *
 * 对方应用里没经过本输入框的复制（比如此时输入法没绑定输入框）拿不到内容，按设计不记。
 */
import { inputMethodEngine } from '@kit.IMEKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ClipboardStore } from './PanelStores';
import { ImeDataSync } from './ImeDataSync';

const DOMAIN = 0x0000;
const TAG = 'QingjianClipboard';
/** 一开始从输入框拉取全文时的单侧上限（字符） */
const MAX_TEXT: number = 65536;
/** update 事件后等一小会儿再判定：让紧随其后的 textChange / selectionChange 先到齐 */
const UPDATE_SETTLE_MS: number = 90;
/** 剪切时「文字变短」到剪贴板 update 之间的最长认定间隔 */
const CUT_WINDOW_MS: number = 600;
/** 选区被收起（有的系统复制后立刻取消高亮）到 update 的认定间隔 */
const SELECTION_FALLBACK_MS: number = 600;
/** 同一段文字在这段时间内重复到达只记一次 */
const SAME_TEXT_WINDOW_MS: number = 1000;

export class ClipboardWatcher {
  private static started: boolean = false;
  private static client: inputMethodEngine.InputClient | undefined = undefined;
  /** 输入框全文缓存与它在完整文本里的起始下标（通常 0；超长文本前截时 > 0） */
  private static currentText: string = '';
  private static textOffset: number = 0;
  /** 当前选区（绝对下标；-1 表示没有） */
  private static selStart: number = -1;
  private static selEnd: number = -1;
  /** 最近一次非空选区文字与时刻（复制后选区被立即收起的兜底） */
  private static lastSelectedText: string = '';
  private static lastSelectedAt: number = 0;
  /** 最近一次正文变短时删掉的片段（剪切的候选） */
  private static pendingCut: string = '';
  private static pendingCutAt: number = 0;
  /** 最近一次剪贴板 update 事件时刻 */
  private static lastUpdateAt: number = 0;
  private static updateTimer: number = -1;
  /** 自己写剪贴板（从剪贴板面板 / 常用语复制）时忽略随之而来的那一次 update */
  private static suppressPending: boolean = false;
  private static suppressUntil: number = 0;
  /** 刚按当前选区记过的那一段：同选区不变时，后面不相关的 update 不再重复记它 */
  private static recordedSelStart: number = -1;
  private static recordedSelEnd: number = -1;
  private static recordedSelText: string = '';
  private static lastAddedText: string = '';
  private static lastAddedAt: number = 0;

  private static readonly updateListener = (): void => {
    ClipboardWatcher.onPasteboardUpdate();
  };

  /** 扩展 onCreate 调一次：订阅剪贴板变化通知（只通知变化，不读内容，无需权限） */
  public static start(): void {
    if (ClipboardWatcher.started) {
      return;
    }
    ClipboardWatcher.started = true;
    try {
      pasteboard.getSystemPasteboard().on('update', ClipboardWatcher.updateListener);
      hilog.info(DOMAIN, TAG, 'clipboard update watcher started');
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'clipboard watcher start failed: %{public}s', String(err));
    }
  }

  public static stop(): void {
    if (!ClipboardWatcher.started) {
      return;
    }
    ClipboardWatcher.started = false;
    if (ClipboardWatcher.updateTimer !== -1) {
      clearTimeout(ClipboardWatcher.updateTimer);
      ClipboardWatcher.updateTimer = -1;
    }
    try {
      pasteboard.getSystemPasteboard().off('update', ClipboardWatcher.updateListener);
    } catch (err) {
      // 忽略
    }
  }

  /** 从剪贴板 / 常用语面板复制条目时自己写了系统剪贴板：别把随后的 update 当成用户复制。
   *  不管系统 update 晚到多久（最多 maxMs）都吞掉下一次 update，而不是只看固定 350ms。 */
  public static suppressOwnWrite(maxMs: number = 2000): void {
    ClipboardWatcher.suppressPending = true;
    ClipboardWatcher.suppressUntil = Date.now() + maxMs;
    ClipboardWatcher.pendingCut = '';
  }

  /** 本端自己直接加了一条历史（常用语 / 安全粘贴）：同步去重状态，防止随后 update 再记一遍 */
  public static noteOwnAdd(text: string): void {
    ClipboardWatcher.lastAddedText = text;
    ClipboardWatcher.lastAddedAt = Date.now();
    ClipboardWatcher.lastSelectedText = '';
  }

  /** 输入会话开始：重置缓存并从输入框读取当前全文（已有文字的长按复制 / 剪切也能认出来） */
  public static onInputStart(client: inputMethodEngine.InputClient): void {
    ClipboardWatcher.client = client;
    ClipboardWatcher.currentText = '';
    ClipboardWatcher.textOffset = 0;
    ClipboardWatcher.selStart = -1;
    ClipboardWatcher.selEnd = -1;
    ClipboardWatcher.lastSelectedText = '';
    ClipboardWatcher.lastSelectedAt = 0;
    ClipboardWatcher.pendingCut = '';
    ClipboardWatcher.pendingCutAt = 0;
    ClipboardWatcher.recordedSelStart = -1;
    ClipboardWatcher.recordedSelEnd = -1;
    ClipboardWatcher.recordedSelText = '';
    ClipboardWatcher.lastAddedText = '';
    ClipboardWatcher.lastAddedAt = 0;
    ClipboardWatcher.loadInitialText(client);
  }

  /** 输入会话结束：清掉输入框上下文（下次会话重新读） */
  public static onInputStop(): void {
    ClipboardWatcher.client = undefined;
    ClipboardWatcher.currentText = '';
    ClipboardWatcher.textOffset = 0;
    ClipboardWatcher.selStart = -1;
    ClipboardWatcher.selEnd = -1;
    ClipboardWatcher.lastSelectedText = '';
    ClipboardWatcher.pendingCut = '';
    ClipboardWatcher.recordedSelStart = -1;
    ClipboardWatcher.recordedSelEnd = -1;
    ClipboardWatcher.recordedSelText = '';
  }

  private static loadInitialText(client: inputMethodEngine.InputClient): void {
    try {
      const index = client.getTextIndexAtCursorSync();
      const beforeLen = index > 0 ? Math.min(index, MAX_TEXT) : 0;
      const before = beforeLen > 0 ? client.getForwardSync(beforeLen) : '';
      const after = client.getBackwardSync(MAX_TEXT);
      ClipboardWatcher.currentText = before + after;
      ClipboardWatcher.textOffset = index > 0 ? index - before.length : 0;
    } catch (err) {
      // 某些输入框禁止读取前后文：保留空缓存，等 textChange 再更新
      ClipboardWatcher.currentText = '';
      ClipboardWatcher.textOffset = 0;
    }
  }

  /** KeyboardDelegate textChange：输入框全文变了（粘贴、删除、剪切、输入法上屏都会来） */
  public static onTextChange(text: string): void {
    const old = ClipboardWatcher.currentText;
    const now = Date.now();
    if (old.length > 0 && text.length < old.length
      && ClipboardWatcher.selEnd > ClipboardWatcher.selStart && ClipboardWatcher.selStart >= 0
      && now - ClipboardWatcher.lastAddedAt > 300) {
      const removed = ClipboardWatcher.removedBetween(old, text);
      if (removed.length > 0) {
        ClipboardWatcher.pendingCut = removed;
        ClipboardWatcher.pendingCutAt = now;
      }
    }
    ClipboardWatcher.currentText = text;
    ClipboardWatcher.textOffset = 0;
  }

  /** KeyboardDelegate selectionChange：选区变了（长按全选、拖动选中都会来） */
  public static onSelectionChange(oldBegin: number, oldEnd: number, newBegin: number, newEnd: number): void {
    if (ClipboardWatcher.currentText.length === 0 && ClipboardWatcher.client !== undefined) {
      // 起始时取全文失败（或系统晚于 inputStart 才就绪）：选区来了再补取一次
      ClipboardWatcher.loadInitialText(ClipboardWatcher.client);
    }
    const start = Math.min(newBegin, newEnd);
    const end = Math.max(newBegin, newEnd);
    if (end !== ClipboardWatcher.recordedSelEnd || start !== ClipboardWatcher.recordedSelStart) {
      // 选区换了（或收起）：上一次已记录的那个选区不再算数
      ClipboardWatcher.recordedSelStart = -1;
      ClipboardWatcher.recordedSelEnd = -1;
      ClipboardWatcher.recordedSelText = '';
    }
    if (end > start) {
      ClipboardWatcher.selStart = start;
      ClipboardWatcher.selEnd = end;
      // 用户重新拉了一个选区：之前那次删字的剪切候选作废
      ClipboardWatcher.pendingCut = '';
      const selected = ClipboardWatcher.sliceSelection(start, end);
      if (selected.length > 0) {
        ClipboardWatcher.lastSelectedText = selected;
        ClipboardWatcher.lastSelectedAt = Date.now();
      }
      return;
    }
    ClipboardWatcher.selStart = -1;
    ClipboardWatcher.selEnd = -1;
  }

  /** 系统剪贴板 update 事件：延迟一小会儿判定这次被复制 / 剪切的是哪段文字 */
  private static onPasteboardUpdate(): void {
    ClipboardWatcher.lastUpdateAt = Date.now();
    if (ClipboardWatcher.updateTimer !== -1) {
      clearTimeout(ClipboardWatcher.updateTimer);
    }
    ClipboardWatcher.updateTimer = setTimeout((): void => {
      ClipboardWatcher.updateTimer = -1;
      ClipboardWatcher.handleUpdate();
    }, UPDATE_SETTLE_MS);
  }

  private static handleUpdate(): void {
    const now = Date.now();
    if (ClipboardWatcher.suppressPending) {
      ClipboardWatcher.suppressPending = false;
      ClipboardWatcher.pendingCut = '';
      if (now <= ClipboardWatcher.suppressUntil) {
        return;
      }
    }
    if (ClipboardWatcher.currentText.length === 0 && ClipboardWatcher.client !== undefined) {
      ClipboardWatcher.loadInitialText(ClipboardWatcher.client);
    }
    let text = '';
    let fromSelection = false;
    // 1) 剪切：正文刚删掉的那一段（update 可能先到、textChange 后到，所以在延迟后统一看）
    if (ClipboardWatcher.pendingCut.length > 0
      && now - ClipboardWatcher.pendingCutAt <= CUT_WINDOW_MS
      && Math.abs(ClipboardWatcher.pendingCutAt - ClipboardWatcher.lastUpdateAt) <= CUT_WINDOW_MS) {
      text = ClipboardWatcher.pendingCut;
    }
    ClipboardWatcher.pendingCut = '';
    // 2) 复制：当前选区仍是高亮状态（同一选区已经记过的不再重复记）
    if (text.length === 0 && ClipboardWatcher.selStart >= 0 && ClipboardWatcher.selEnd > ClipboardWatcher.selStart) {
      const selected = ClipboardWatcher.sliceSelection(ClipboardWatcher.selStart, ClipboardWatcher.selEnd);
      const already = ClipboardWatcher.recordedSelStart === ClipboardWatcher.selStart
        && ClipboardWatcher.recordedSelEnd === ClipboardWatcher.selEnd
        && ClipboardWatcher.recordedSelText === selected;
      if (selected.length > 0 && !already) {
        text = selected;
        fromSelection = true;
      }
    }
    // 3) 兜底：系统在复制后立刻把选区收起来了
    if (text.length === 0 && ClipboardWatcher.lastSelectedText.length > 0
      && now - ClipboardWatcher.lastSelectedAt <= SELECTION_FALLBACK_MS) {
      text = ClipboardWatcher.lastSelectedText;
    }
    if (text.length === 0) {
      ClipboardWatcher.lastSelectedText = '';
      return;
    }
    if (text === ClipboardWatcher.lastAddedText && now - ClipboardWatcher.lastAddedAt < SAME_TEXT_WINDOW_MS) {
      return;
    }
    if (ClipboardStore.add(text)) {
      ClipboardWatcher.lastAddedText = text;
      ClipboardWatcher.lastAddedAt = now;
      ClipboardWatcher.lastSelectedText = '';
      if (fromSelection) {
        ClipboardWatcher.recordedSelStart = ClipboardWatcher.selStart;
        ClipboardWatcher.recordedSelEnd = ClipboardWatcher.selEnd;
        ClipboardWatcher.recordedSelText = text;
      }
      hilog.info(DOMAIN, TAG, 'clipboard captured %{public}d chars', text.length);
      // 剪贴板条数 / 面板列表刷新给主应用与当前面板
      ImeDataSync.publishStateSoon();
    }
  }

  private static sliceSelection(start: number, end: number): string {
    const from = Math.max(start, ClipboardWatcher.textOffset);
    const to = Math.min(end, ClipboardWatcher.textOffset + ClipboardWatcher.currentText.length);
    if (to <= from) {
      return '';
    }
    return ClipboardWatcher.currentText.substring(from - ClipboardWatcher.textOffset, to - ClipboardWatcher.textOffset);
  }

  /** 旧文 → 新文删掉的那一段（最长公共前后缀之间） */
  private static removedBetween(oldText: string, newText: string): string {
    const minLen = Math.min(oldText.length, newText.length);
    let prefix = 0;
    while (prefix < minLen && oldText.charAt(prefix) === newText.charAt(prefix)) {
      prefix++;
    }
    let suffix = 0;
    while (suffix < minLen - prefix
      && oldText.charAt(oldText.length - 1 - suffix) === newText.charAt(newText.length - 1 - suffix)) {
      suffix++;
    }
    return oldText.substring(prefix, oldText.length - suffix);
  }
}
