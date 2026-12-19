/**
 * 悬浮编辑框的状态与缓冲（对齐安卓 PhraseEditor / FloatingEditor）：
 * 编辑剪贴板或常用语时浮在完整键盘上方，键盘照常打字，打的字经 ImeSession 重定向进这里，
 * 而不是外部输入框。缓冲与字段放 AppStorage，PhraseEditor 的原生输入框直接绑定显示；
 * 光标、字段、新建分组、完成写回都在这里维护（纯逻辑，可宿主自检）。
 */
import { ImeState, PhraseItem } from './ImeState';
import { PhraseStore } from './PanelStores';

export class FloatingEditorModel {
  /** 编辑对象：剪贴板条目（只有正文） */
  public static readonly KIND_CLIP: string = 'clip';
  /** 编辑对象：常用语（正文 + 输入码 + 分组） */
  public static readonly KIND_PHRASE: string = 'phrase';
  /** 正文默认上限（对齐安卓 PhraseEditor MAX_TEXT） */
  public static readonly MAX_TEXT: number = 500;
  /** 新分组名最多几个字（对齐安卓 MAX_GROUP） */
  public static readonly MAX_GROUP: number = 8;

  /** 光标移动方向码（同 InputClient.moveCursor）：左 */
  private static readonly CURSOR_LEFT: number = 3;
  /** 光标移动方向码：右 */
  private static readonly CURSOR_RIGHT: number = 4;

  /** 输入码上限与默认分组（内核规则，进程内不变，读到就缓存） */
  private static codeLimit: number = 0;
  private static defaultGroup: string = '';

  /** 编辑框是否开着（EDIT_OPEN：浮在整块键盘页面最上方，与 MODE 正交） */
  public static active(): boolean {
    return AppStorage.get<boolean>(ImeState.EDIT_OPEN) ?? false;
  }

  public static kind(): string {
    return AppStorage.get<string>(ImeState.EDIT_KIND) ?? '';
  }

  public static isClip(): boolean {
    return FloatingEditorModel.kind() === FloatingEditorModel.KIND_CLIP;
  }

  /** 编辑的条目下标（剪贴板 / 常用语）；-1 是新增常用语 */
  public static entryIndex(): number {
    return AppStorage.get<number>(ImeState.EDIT_INDEX) ?? -1;
  }

  /** 剪贴板被编辑的原文（写回时定位那条记录） */
  public static fromText(): string {
    return AppStorage.get<string>(ImeState.EDIT_FROM) ?? '';
  }

  public static field(): string {
    return AppStorage.get<string>(ImeState.EDIT_FIELD) ?? ImeState.EDIT_FIELD_TEXT;
  }

  /** 正在打输入码：只收字母、字母直通不过拼音（同安卓 Editor.lettersOnly） */
  public static lettersOnly(): boolean {
    return FloatingEditorModel.active()
      && FloatingEditorModel.field() === ImeState.EDIT_FIELD_CODE;
  }

  public static textValue(): string {
    return AppStorage.get<string>(ImeState.EDIT_TEXT) ?? '';
  }

  public static codeValue(): string {
    return AppStorage.get<string>(ImeState.EDIT_CODE) ?? '';
  }

  public static groupName(): string {
    return AppStorage.get<string>(ImeState.EDIT_GROUP) ?? '';
  }

  public static newGroupValue(): string {
    return AppStorage.get<string>(ImeState.EDIT_NEW_GROUP) ?? '';
  }

  public static creating(): boolean {
    return AppStorage.get<boolean>(ImeState.EDIT_CREATING) ?? false;
  }

  public static groups(): string[] {
    return AppStorage.get<string[]>(ImeState.EDIT_GROUPS) ?? [];
  }

  public static cursorValue(): number {
    const text = FloatingEditorModel.textValue();
    const cur = AppStorage.get<number>(ImeState.EDIT_CURSOR) ?? 0;
    return Math.min(Math.max(0, cur), text.length);
  }

  public static maxLength(): number {
    return Math.max(FloatingEditorModel.MAX_TEXT,
      AppStorage.get<number>(ImeState.EDIT_MAX) ?? FloatingEditorModel.MAX_TEXT);
  }

  /** 输入码最长几个字母（内核 PhraseRules.max_code） */
  public static codeLength(): number {
    if (FloatingEditorModel.codeLimit <= 0) {
      FloatingEditorModel.codeLimit = PhraseStore.rules().codeLength;
    }
    return FloatingEditorModel.codeLimit;
  }

  private static codeMax(): number {
    return FloatingEditorModel.codeLength();
  }

  private static defaultGroupName(): string {
    if (FloatingEditorModel.defaultGroup.length === 0) {
      FloatingEditorModel.defaultGroup = PhraseStore.rules().group;
    }
    return FloatingEditorModel.defaultGroup;
  }

  /** 分组列表：默认组总在第一个，其余按常用语里出现的顺序（同内核 PhraseBook::groups） */
  public static phraseGroups(): string[] {
    const out: string[] = [FloatingEditorModel.defaultGroupName()];
    const items: PhraseItem[] = ImeState.phrases();
    for (const item of items) {
      if (item.group.length > 0 && out.indexOf(item.group) < 0) {
        out.push(item.group);
      }
    }
    return out;
  }

  /** 打开编辑剪贴板的一条：只有正文，没有输入码与分组（同安卓 editClip） */
  public static openClip(index: number, text: string): void {
    AppStorage.setOrCreate(ImeState.EDIT_KIND, FloatingEditorModel.KIND_CLIP);
    AppStorage.setOrCreate(ImeState.EDIT_INDEX, index);
    AppStorage.setOrCreate(ImeState.EDIT_FROM, text);
    AppStorage.setOrCreate(ImeState.EDIT_TEXT, text);
    AppStorage.setOrCreate(ImeState.EDIT_CODE, '');
    AppStorage.setOrCreate(ImeState.EDIT_GROUP, '');
    AppStorage.setOrCreate(ImeState.EDIT_NEW_GROUP, '');
    AppStorage.setOrCreate(ImeState.EDIT_CREATING, false);
    AppStorage.setOrCreate(ImeState.EDIT_FIELD, ImeState.EDIT_FIELD_TEXT);
    AppStorage.setOrCreate(ImeState.EDIT_CURSOR, text.length);
    AppStorage.setOrCreate<string[]>(ImeState.EDIT_GROUPS, []);
    AppStorage.setOrCreate(ImeState.EDIT_MAX, Math.max(FloatingEditorModel.MAX_TEXT, text.length));
  }

  /** 打开编辑 / 新增常用语（同安卓 editPhrase）：index < 0 是新增 */
  public static openPhrase(index: number, text: string, code: string, group: string,
    groups: string[]): void {
    const list: string[] = [];
    for (const name of groups) {
      if (name.length > 0 && list.indexOf(name) < 0) {
        list.push(name);
      }
    }
    let selected = group.length > 0 ? group : FloatingEditorModel.defaultGroupName();
    if (list.indexOf(selected) < 0) {
      list.push(selected);
    }
    if (selected.length === 0) {
      selected = FloatingEditorModel.defaultGroupName();
    }
    AppStorage.setOrCreate(ImeState.EDIT_KIND, FloatingEditorModel.KIND_PHRASE);
    AppStorage.setOrCreate(ImeState.EDIT_INDEX, index);
    AppStorage.setOrCreate(ImeState.EDIT_FROM, '');
    AppStorage.setOrCreate(ImeState.EDIT_TEXT, text);
    AppStorage.setOrCreate(ImeState.EDIT_CODE, code);
    AppStorage.setOrCreate(ImeState.EDIT_GROUP, selected);
    AppStorage.setOrCreate(ImeState.EDIT_NEW_GROUP, '');
    AppStorage.setOrCreate(ImeState.EDIT_CREATING, false);
    AppStorage.setOrCreate(ImeState.EDIT_FIELD, ImeState.EDIT_FIELD_TEXT);
    AppStorage.setOrCreate(ImeState.EDIT_CURSOR, text.length);
    AppStorage.setOrCreate<string[]>(ImeState.EDIT_GROUPS, list);
    AppStorage.setOrCreate(ImeState.EDIT_MAX, Math.max(FloatingEditorModel.MAX_TEXT, text.length));
  }

  /** 收起 / 结束编辑：缓冲与字段全部回初始值 */
  public static clear(): void {
    AppStorage.setOrCreate(ImeState.EDIT_KIND, '');
    AppStorage.setOrCreate(ImeState.EDIT_INDEX, -1);
    AppStorage.setOrCreate(ImeState.EDIT_FROM, '');
    AppStorage.setOrCreate(ImeState.EDIT_TEXT, '');
    AppStorage.setOrCreate(ImeState.EDIT_CODE, '');
    AppStorage.setOrCreate(ImeState.EDIT_GROUP, '');
    AppStorage.setOrCreate(ImeState.EDIT_NEW_GROUP, '');
    AppStorage.setOrCreate(ImeState.EDIT_CREATING, false);
    AppStorage.setOrCreate(ImeState.EDIT_FIELD, ImeState.EDIT_FIELD_TEXT);
    AppStorage.setOrCreate(ImeState.EDIT_CURSOR, 0);
    AppStorage.setOrCreate<string[]>(ImeState.EDIT_GROUPS, []);
    AppStorage.setOrCreate(ImeState.EDIT_MAX, FloatingEditorModel.MAX_TEXT);
  }

  /** 完成时写回的分组：新建中且名字非空用新名字，否则用当前选中的分组 */
  public static chosenGroup(): string {
    const fresh = FloatingEditorModel.newGroupValue().trim();
    if (FloatingEditorModel.creating() && fresh.length > 0) {
      return fresh;
    }
    const current = FloatingEditorModel.groupName();
    return current.length > 0 ? current : FloatingEditorModel.defaultGroupName();
  }

  /** 点目录名字：轮换到下一组（新建中不轮换） */
  public static cycleGroup(): void {
    if (FloatingEditorModel.creating()) {
      return;
    }
    const list = FloatingEditorModel.groups();
    if (list.length === 0) {
      return;
    }
    const index = list.indexOf(FloatingEditorModel.groupName());
    const next = list[(index < 0 ? 0 : index + 1) % list.length];
    AppStorage.setOrCreate(ImeState.EDIT_GROUP, next);
  }

  /** 点「＋新建」：清空新分组名并切到分组字段（新名字由键盘打进 EDIT_NEW_GROUP） */
  public static startNewGroup(): void {
    AppStorage.setOrCreate(ImeState.EDIT_NEW_GROUP, '');
    AppStorage.setOrCreate(ImeState.EDIT_CREATING, true);
  }

  /** 取消新建分组（回到已选分组） */
  public static cancelNewGroup(): void {
    AppStorage.setOrCreate(ImeState.EDIT_CREATING, false);
    AppStorage.setOrCreate(ImeState.EDIT_NEW_GROUP, '');
  }

  /** 切打字字段：输入码 / 正文 / 分组（键盘形态与直输由调用方跟着同步） */
  public static setField(field: string): void {
    if (FloatingEditorModel.field() === field) {
      return;
    }
    AppStorage.setOrCreate(ImeState.EDIT_FIELD, field);
  }

  /** 只留字母、转小写（输入码过滤，同安卓 filterCode） */
  public static filterCode(value: string): string {
    let out = '';
    for (let i = 0; i < value.length; i++) {
      const c = value.charAt(i).toLowerCase();
      if (c >= 'a' && c <= 'z') {
        out += c;
      }
    }
    return out;
  }

  /** 键上屏 / 提交的一段字：按当前字段落进正文或输入码 / 分组名（对齐安卓 connection.commitText） */
  public static insert(value: string): void {
    if (value.length === 0) {
      return;
    }
    const field = FloatingEditorModel.field();
    if (field === ImeState.EDIT_FIELD_CODE) {
      const cur = FloatingEditorModel.codeValue();
      const room = Math.max(0, FloatingEditorModel.codeMax() - cur.length);
      const add = FloatingEditorModel.filterCode(value).slice(0, room);
      if (add.length > 0) {
        AppStorage.setOrCreate(ImeState.EDIT_CODE, cur + add);
      }
      return;
    }
    if (field === ImeState.EDIT_FIELD_GROUP) {
      const cur = FloatingEditorModel.newGroupValue();
      const room = Math.max(0, FloatingEditorModel.MAX_GROUP - cur.length);
      const add = value.replace(/\n/g, '').slice(0, room);
      if (add.length > 0) {
        AppStorage.setOrCreate(ImeState.EDIT_NEW_GROUP, cur + add);
      }
      return;
    }
    const cur = FloatingEditorModel.cursorValue();
    const text = FloatingEditorModel.textValue();
    const room = Math.max(0, FloatingEditorModel.maxLength() - text.length);
    const add = value.slice(0, room);
    if (add.length === 0) {
      return;
    }
    AppStorage.setOrCreate(ImeState.EDIT_TEXT, text.slice(0, cur) + add + text.slice(cur));
    AppStorage.setOrCreate(ImeState.EDIT_CURSOR, cur + add.length);
  }

  /** 回车：只在正文里换行（输入码 / 分组名不收，同安卓 onKey） */
  public static insertNewline(): void {
    if (FloatingEditorModel.field() === ImeState.EDIT_FIELD_TEXT) {
      FloatingEditorModel.insert('\n');
    }
  }

  /** 光标前删 count 个字符（输入码 / 分组名只从末尾删） */
  public static deleteBefore(count: number): void {
    if (count <= 0) {
      return;
    }
    const field = FloatingEditorModel.field();
    if (field === ImeState.EDIT_FIELD_CODE) {
      let s = FloatingEditorModel.codeValue();
      for (let i = 0; i < count && s.length > 0; i++) {
        s = s.slice(0, FloatingEditorModel.prevIndex(s, s.length));
      }
      AppStorage.setOrCreate(ImeState.EDIT_CODE, s);
      return;
    }
    if (field === ImeState.EDIT_FIELD_GROUP) {
      let s = FloatingEditorModel.newGroupValue();
      for (let i = 0; i < count && s.length > 0; i++) {
        s = s.slice(0, FloatingEditorModel.prevIndex(s, s.length));
      }
      AppStorage.setOrCreate(ImeState.EDIT_NEW_GROUP, s);
      return;
    }
    const text = FloatingEditorModel.textValue();
    let cur = FloatingEditorModel.cursorValue();
    const from = cur;
    for (let i = 0; i < count && cur > 0; i++) {
      cur = FloatingEditorModel.prevIndex(text, cur);
    }
    if (cur === from) {
      return;
    }
    AppStorage.setOrCreate(ImeState.EDIT_TEXT, text.slice(0, cur) + text.slice(from));
    AppStorage.setOrCreate(ImeState.EDIT_CURSOR, cur);
  }

  /** 退格：正文里光标前后正好一对成对符就一起删，否则删光标前一个（同安卓 deleteBackward） */
  public static deletePair(pair: string): void {
    if (FloatingEditorModel.field() !== ImeState.EDIT_FIELD_TEXT) {
      FloatingEditorModel.deleteBefore(1);
      return;
    }
    const text = FloatingEditorModel.textValue();
    const cur = FloatingEditorModel.cursorValue();
    if (pair.length === 2 && cur > 0 && cur < text.length
      && text.slice(cur - 1, cur) === pair.substring(0, 1)
      && text.slice(cur, cur + 1) === pair.substring(1, 2)) {
      AppStorage.setOrCreate(ImeState.EDIT_TEXT, text.slice(0, cur - 1) + text.slice(cur + 1));
      AppStorage.setOrCreate(ImeState.EDIT_CURSOR, cur - 1);
      return;
    }
    FloatingEditorModel.deleteBefore(1);
  }

  /** 插入一对包裹符并把光标退回中间（back 是回退格数）；只有正文这么做 */
  public static insertPair(pair: string, back: number): void {
    if (FloatingEditorModel.field() !== ImeState.EDIT_FIELD_TEXT) {
      FloatingEditorModel.insert(pair);
      return;
    }
    const text = FloatingEditorModel.textValue();
    const cur = FloatingEditorModel.cursorValue();
    const room = Math.max(0, FloatingEditorModel.maxLength() - text.length);
    const add = pair.slice(0, room);
    if (add.length === 0) {
      return;
    }
    AppStorage.setOrCreate(ImeState.EDIT_TEXT, text.slice(0, cur) + add + text.slice(cur));
    const moveBack = Math.min(Math.max(back, 0), add.length);
    AppStorage.setOrCreate(ImeState.EDIT_CURSOR, cur + add.length - moveBack);
  }

  /** 成对符号的右半边：光标后正好是它就跳过（光标挪到它后面），不是就照常上屏 */
  public static skipCloser(closer: string): void {
    if (FloatingEditorModel.field() !== ImeState.EDIT_FIELD_TEXT) {
      FloatingEditorModel.insert(closer);
      return;
    }
    const text = FloatingEditorModel.textValue();
    const cur = FloatingEditorModel.cursorValue();
    if (text.slice(cur, cur + closer.length) === closer) {
      AppStorage.setOrCreate(ImeState.EDIT_CURSOR, cur + closer.length);
      return;
    }
    FloatingEditorModel.insert(closer);
  }

  /** 把 Core 的一帧落到编辑缓冲：先按 replace 删光标前几个字，再插 commit */
  public static applyCommit(replace: number, commit: string): void {
    if (replace > 0) {
      FloatingEditorModel.deleteBefore(replace);
    }
    if (commit.length > 0) {
      FloatingEditorModel.insert(commit);
    }
  }

  /** 键盘直接滑动挪光标：编辑正文时按方向挪一格（输入码 / 分组名的光标总在末尾，不挪） */
  public static moveCursor(direction: number): void {
    if (FloatingEditorModel.field() !== ImeState.EDIT_FIELD_TEXT) {
      return;
    }
    const text = FloatingEditorModel.textValue();
    let cur = FloatingEditorModel.cursorValue();
    if (direction === FloatingEditorModel.CURSOR_LEFT && cur > 0) {
      cur = FloatingEditorModel.prevIndex(text, cur);
    } else if (direction === FloatingEditorModel.CURSOR_RIGHT && cur < text.length) {
      cur = FloatingEditorModel.nextIndex(text, cur);
    } else {
      return;
    }
    AppStorage.setOrCreate(ImeState.EDIT_CURSOR, cur);
  }

  /** 原生输入框的正文改动回写缓冲（用户在框里直接编辑 / 粘贴时） */
  public static setTextFromUi(value: string): void {
    const max = FloatingEditorModel.maxLength();
    const next = value.length > max ? value.slice(0, max) : value;
    AppStorage.setOrCreate(ImeState.EDIT_TEXT, next);
    const cur = AppStorage.get<number>(ImeState.EDIT_CURSOR) ?? 0;
    if (cur > next.length) {
      AppStorage.setOrCreate(ImeState.EDIT_CURSOR, next.length);
    }
  }

  /** 光标位置同步（原生输入框点选 / 程序改字后对齐） */
  public static setCursor(position: number): void {
    const text = FloatingEditorModel.textValue();
    const pos = Math.min(Math.max(0, Math.floor(position)), text.length);
    if ((AppStorage.get<number>(ImeState.EDIT_CURSOR) ?? -1) !== pos) {
      AppStorage.setOrCreate(ImeState.EDIT_CURSOR, pos);
    }
  }

  /** 原生输入码框的改动回写（只留字母、转小写、截到规则上限） */
  public static setCodeFromUi(value: string): void {
    const next = FloatingEditorModel.filterCode(value).slice(0, FloatingEditorModel.codeMax());
    if ((AppStorage.get<string>(ImeState.EDIT_CODE) ?? '') !== next) {
      AppStorage.setOrCreate(ImeState.EDIT_CODE, next);
    }
  }

  /** 原生分组框的改动回写（去掉换行、截到 8 个字） */
  public static setNewGroupFromUi(value: string): void {
    const next = value.replace(/\n/g, '').slice(0, FloatingEditorModel.MAX_GROUP);
    if ((AppStorage.get<string>(ImeState.EDIT_NEW_GROUP) ?? '') !== next) {
      AppStorage.setOrCreate(ImeState.EDIT_NEW_GROUP, next);
    }
  }

  /** 前一个字符边界（按码点，别把代理对拆开） */
  private static prevIndex(s: string, at: number): number {
    if (at <= 0) {
      return 0;
    }
    if (at >= 2) {
      const low = s.charCodeAt(at - 1);
      if (low >= 0xDC00 && low <= 0xDFFF) {
        const high = s.charCodeAt(at - 2);
        if (high >= 0xD800 && high <= 0xDBFF) {
          return at - 2;
        }
      }
    }
    return at - 1;
  }

  /** 后一个字符边界（按码点） */
  private static nextIndex(s: string, at: number): number {
    if (at >= s.length) {
      return s.length;
    }
    if (at + 1 < s.length) {
      const high = s.charCodeAt(at);
      if (high >= 0xD800 && high <= 0xDBFF) {
        const low = s.charCodeAt(at + 1);
        if (low >= 0xDC00 && low <= 0xDFFF) {
          return at + 2;
        }
      }
    }
    return at + 1;
  }
}
