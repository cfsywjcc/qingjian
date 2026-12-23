/**
 * 共享目录中转（主应用 ↔ 输入法扩展）。
 * 共享目录只做文件中转站，不承担功能实现：主应用把设置补丁与命令写进 main-to-ime.json，
 * 扩展消费后真正调用内核/改设置，再把状态快照与结果写进 ime-to-main.json；
 * 导出文件由扩展写到 export/，主应用只负责复制到用户选择的目录。
 * 共享目录没批下来（groupDir 为空）时所有方法安全降级为空操作。
 */
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { commonEventManager } from '@kit.BasicServicesKit';
import { ImeAssetInstall } from './ImeAssetInstall';
import { ImeBackup } from './ImeBackup';
import { ImeEngine } from './ImeEngine';
import { ImePrefs } from './ImePrefs';
import { ImeShare } from './ImeShare';
import { LocalVoiceStateFile } from './LocalVoiceState';
import { AssetRequest, AssetResult, AssetState, Native } from './Native';
import {
  ClipRequestJson,
  DictRequestJson,
  TransferAssetJson,
  TransferBackupJson,
  TransferCommandJson,
  TransferExportJson,
  TransferFileJson,
  TransferRequestJson,
  TransferRestoreJson,
  TransferStateJson,
  VocabularyChangeJson,
  VocabularyRequestJson
} from './SettingsJson';

interface CommandOutcome {
  message: string;
  exportInfo?: TransferExportJson;
  vocabPage?: object;
  vocabKey?: string;
}

interface DictPageLike {
  message?: string;
}

export class ImeTransfer {
  /** 最近一次消费的请求序号（写进状态快照给主应用看） */
  private static lastSeq: number = 0;

  /** 恢复完成后的回调（扩展里由 ImeSession 挂上，重新同步引擎/外观） */
  public static onRestored: (() => void) | undefined = undefined;

  /** 按需资源安装 / 删除完成后的回调（扩展里由 ImeSession 挂上，重同步语音等配置） */
  public static onAssetsChanged: (() => void) | undefined = undefined;

  /** 当前异步安装的资源 key（kind 或 kind:tier），写进状态给主应用看 */
  private static assetPending: string = '';
  private static assetMessage: string = '';

  /** 共享目录是否可用 */
  public static shared(): boolean {
    return ImeShare.groupDir() !== '';
  }

  private static readText(path: string): string {
    if (path === '') {
      return '';
    }
    try {
      const stat = fileIo.statSync(path);
      if (stat.size <= 0) {
        return '';
      }
      const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const buf = new ArrayBuffer(stat.size);
      fileIo.readSync(file.fd, buf);
      fileIo.closeSync(file);
      return util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf));
    } catch (err) {
      return '';
    }
  }

  private static writeText(path: string, text: string): boolean {
    if (path === '') {
      return false;
    }
    try {
      const file = fileIo.openSync(path,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(file.fd, text);
      fileIo.closeSync(file);
      return true;
    } catch (err) {
      return false;
    }
  }

  private static readRequest(): TransferRequestJson | null {
    const text = ImeTransfer.readText(ImeShare.outboxPath());
    if (text.length === 0) {
      return null;
    }
    try {
      return JSON.parse(text) as TransferRequestJson;
    } catch (err) {
      return null;
    }
  }

  /** 主应用：读取扩展写来的状态快照 */
  public static readState(): TransferStateJson | null {
    const text = ImeTransfer.readText(ImeShare.inboxPath());
    if (text.length === 0) {
      return null;
    }
    try {
      return JSON.parse(text) as TransferStateJson;
    } catch (err) {
      return null;
    }
  }

  /** 主应用：把状态快照里的设置同步进本端 prefs（不回写，不广播） */
  public static hydrateSettings(): boolean {
    const state = ImeTransfer.readState();
    if (state === null || state.settings === undefined) {
      return false;
    }
    // 本端还有没被扩展消费的设置补丁时，快照里的设置是旧的，别覆盖本地刚改的值
    const pending = ImeTransfer.readRequest();
    if (pending !== null && pending.settings !== undefined && pending.seq > state.seq) {
      return false;
    }
    ImePrefs.applySnapshot(state.settings);
    return true;
  }

  /** 主应用：当前设置快照合并进 outbox（保留还没消费的命令） */
  public static publishSettings(): void {
    const path = ImeShare.outboxPath();
    if (path === '') {
      return;
    }
    const existing = ImeTransfer.readRequest();
    const now = Date.now();
    const request: TransferRequestJson = {
      seq: now,
      at: now,
      settings: ImePrefs.snapshot()
    };
    if (existing !== null && existing.commands !== undefined) {
      request.commands = existing.commands;
    }
    const ok = ImeTransfer.writeText(path, JSON.stringify(request));
    if (ok) {
      try {
        commonEventManager.publish('qingjian.settings_changed', (): void => {
        });
      } catch (err) {
        // 广播失败只影响即时同步，下次 inputStart 仍会消费
      }
    }
  }

  /** 主应用：追加一条命令到 outbox（保留待消费的设置补丁） */
  public static sendCommand(cmd: TransferCommandJson): boolean {
    const path = ImeShare.outboxPath();
    if (path === '') {
      return false;
    }
    const existing = ImeTransfer.readRequest();
    const commands: TransferCommandJson[] = existing !== null && existing.commands !== undefined
      ? existing.commands : [];
    commands.push(cmd);
    const now = Date.now();
    const request: TransferRequestJson = {
      seq: now,
      at: now,
      commands: commands
    };
    if (existing !== null && existing.settings !== undefined) {
      request.settings = existing.settings;
    }
    const ok = ImeTransfer.writeText(path, JSON.stringify(request));
    if (ok) {
      // 通知可能正在运行的输入法扩展立刻消费（事件名与 ImeSession 的订阅一致）
      try {
        commonEventManager.publish('qingjian.settings_changed', (): void => {
        });
      } catch (err) {
        // 广播失败只影响即时执行，下次 inputStart 仍会消费
      }
    }
    return ok;
  }

  /** 主应用：请求扩展刷新状态快照（统计 / 生词本 / 词库）；已有待处理的 refresh 就不重复加 */
  public static requestRefresh(): boolean {
    const existing = ImeTransfer.readRequest();
    if (existing !== null && existing.commands !== undefined) {
      for (const cmd of existing.commands) {
        if (cmd.op === 'refresh') {
          try {
            commonEventManager.publish('qingjian.settings_changed', (): void => {
            });
          } catch (err) {
            // 广播失败只影响即时执行，下次 inputStart 仍会消费
          }
          return true;
        }
      }
    }
    const cmd: TransferCommandJson = { id: Date.now(), op: 'refresh' };
    return ImeTransfer.sendCommand(cmd);
  }

  /** 扩展：消费 outbox 请求（应用设置、执行命令），写回状态快照并确认删除请求 */
  public static consume(): boolean {
    const path = ImeShare.outboxPath();
    if (path === '') {
      return false;
    }
    const request = ImeTransfer.readRequest();
    if (request === null) {
      return false;
    }
    if (request.settings !== undefined) {
      ImePrefs.applySnapshot(request.settings);
    }
    let message = '';
    let lastCommand = '';
    let lastResult = '';
    let exportInfo: TransferExportJson | undefined = undefined;
    let vocabPage: object | undefined = undefined;
    let vocabKey: string | undefined = undefined;
    if (request.commands !== undefined) {
      for (const cmd of request.commands) {
        const outcome = ImeTransfer.execute(cmd);
        lastCommand = cmd.op;
        lastResult = outcome.message;
        if (outcome.message.length > 0) {
          message = outcome.message;
        }
        if (outcome.exportInfo !== undefined) {
          exportInfo = outcome.exportInfo;
        }
        if (outcome.vocabPage !== undefined) {
          vocabPage = outcome.vocabPage;
        }
        if (outcome.vocabKey !== undefined) {
          vocabKey = outcome.vocabKey;
        }
      }
    }
    ImeTransfer.lastSeq = request.seq;
    const prev = ImeTransfer.readState();
    const state = ImeTransfer.buildState(prev, message, lastCommand, lastResult, exportInfo, vocabPage, vocabKey);
    ImeTransfer.writeText(ImeShare.inboxPath(), JSON.stringify(state));
    // 确认后删除 outbox；期间如果主应用又写了新请求（seq 变了）就留着下次消费
    const again = ImeTransfer.readRequest();
    if (again === null || again.seq === request.seq) {
      try {
        fileIo.unlinkSync(path);
      } catch (err) {
        // 删不掉下次再消费一次（幂等）
      }
    }
    return true;
  }

  /** 扩展：写状态快照给主应用（不消费请求，只刷新数据） */
  public static publishState(message: string = '', lastCommand: string = '',
    lastResult: string = '', exportInfo?: TransferExportJson): void {
    const path = ImeShare.inboxPath();
    if (path === '') {
      return;
    }
    const prev = ImeTransfer.readState();
    const state = ImeTransfer.buildState(prev, message, lastCommand, lastResult, exportInfo, undefined, undefined);
    ImeTransfer.writeText(path, JSON.stringify(state));
  }

  /** 扩展：开始备份（异步），先写一条进行中状态，完成后更新状态快照 */
  public static requestBackup(scope: string): void {
    const pending: TransferBackupJson = {
      ready: false,
      scope: scope,
      name: '',
      size: 0,
      at: Date.now(),
      files: 0,
      sha256: '',
      message: '正在备份…'
    };
    ImeTransfer.writeBackupInfo(pending);
    ImeBackup.startBackup(scope, (info: TransferBackupJson): void => {
      ImeTransfer.writeBackupInfo(info);
    });
  }

  /** 扩展：开始恢复（异步），先写进行中状态，完成后刷新状态并通知引擎重同步 */
  public static requestRestore(scope: string, paths: string[]): void {
    const pending: TransferRestoreJson = {
      ok: false,
      scope: scope,
      files: 0,
      at: Date.now(),
      message: '正在恢复…',
      done: false
    };
    ImeTransfer.writeRestoreInfo(pending);
    ImeBackup.startRestore(scope, paths, (info: TransferRestoreJson): void => {
      const done: TransferRestoreJson = {
        ok: info.ok,
        scope: info.scope,
        files: info.files,
        at: info.at,
        message: info.message,
        done: true
      };
      ImeTransfer.writeRestoreInfo(done);
      if (ImeTransfer.onRestored !== undefined) {
        ImeTransfer.onRestored();
      }
    });
  }

  private static writeBackupInfo(info: TransferBackupJson): void {
    const path = ImeShare.inboxPath();
    if (path === '') {
      return;
    }
    const prev = ImeTransfer.readState();
    const state = ImeTransfer.buildState(prev, info.message, 'backup', info.message, undefined, undefined, undefined);
    state.backup = info;
    ImeTransfer.writeText(path, JSON.stringify(state));
  }

  private static writeRestoreInfo(info: TransferRestoreJson): void {
    const path = ImeShare.inboxPath();
    if (path === '') {
      return;
    }
    const prev = ImeTransfer.readState();
    const state = ImeTransfer.buildState(prev, info.message, 'restore', info.message, undefined, undefined, undefined);
    state.restore = info;
    ImeTransfer.writeText(path, JSON.stringify(state));
  }

  /** 解析 learning_files 出口（{name,path} 数组，兼容 [[name,path]]） */
  private static parseFiles(raw: object): TransferFileJson[] {
    const list: TransferFileJson[] = [];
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
        const obj = item as Record<string, object>;
        const name = obj['name'];
        const path = obj['path'];
        if (typeof name === 'string' && typeof path === 'string') {
          list.push({ name: name, path: path });
        }
      }
    }
    return list;
  }

  /** 扩展：把学习数据文件拷到共享目录 export/（导出功能真正在扩展里做） */
  private static exportFiles(): TransferExportJson {
    const info: TransferExportJson = {
      ready: false,
      names: [],
      at: Date.now(),
      message: '共享目录不可用，无法导出'
    };
    const dir = ImeShare.exportDir();
    if (dir === '') {
      return info;
    }
    try {
      fileIo.mkdirSync(dir, true);
    } catch (err) {
      // 已存在
    }
    try {
      const old = fileIo.listFileSync(dir);
      for (const name of old) {
        try {
          fileIo.unlinkSync(`${dir}/${name}`);
        } catch (err) {
          // 单个旧文件删不掉继续
        }
      }
    } catch (err) {
      // 目录刚建或为空
    }
    const raw = ImeEngine.learningFiles();
    const files = raw === null ? [] : ImeTransfer.parseFiles(raw);
    const names: string[] = [];
    for (const file of files) {
      try {
        const stat = fileIo.statSync(file.path);
        const src = fileIo.openSync(file.path, fileIo.OpenMode.READ_ONLY);
        const buf = new ArrayBuffer(stat.size);
        fileIo.readSync(src.fd, buf);
        fileIo.closeSync(src);
        const dst = fileIo.openSync(`${dir}/${file.name}`,
          fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
        fileIo.writeSync(dst.fd, buf);
        fileIo.closeSync(dst);
        names.push(file.name);
      } catch (err) {
        // 单个文件失败继续
      }
    }
    info.ready = true;
    info.names = names;
    info.at = Date.now();
    info.message = `已生成 ${names.length} 个导出文件`;
    return info;
  }

  private static execute(cmd: TransferCommandJson): CommandOutcome {
    const outcome: CommandOutcome = { message: '' };
    if (cmd.op === 'export') {
      const info = ImeTransfer.exportFiles();
      outcome.message = info.message;
      outcome.exportInfo = info;
    } else if (cmd.op === 'backup') {
      const scope = cmd.target ?? 'full';
      ImeTransfer.requestBackup(scope);
      outcome.message = `已开始备份（${scope}）`;
    } else if (cmd.op === 'restore') {
      const scope = cmd.target ?? 'auto';
      const paths = cmd.paths ?? [];
      ImeTransfer.requestRestore(scope, paths);
      outcome.message = '已开始恢复';
    } else if (cmd.op === 'installAsset') {
      const kind = cmd.target ?? '';
      const tier = cmd.tier ?? '';
      const src = cmd.paths !== undefined && cmd.paths.length > 0 ? cmd.paths[0] : '';
      const sha = cmd.sha256 ?? '';
      const assetDir = ImeShare.assetDir();
      if (assetDir === '' || src.indexOf(`${assetDir}/`) !== 0) {
        outcome.message = '共享目录不可用，无法安装资源';
      } else {
        const key = tier.length > 0 ? `${kind}:${tier}` : kind;
        ImeTransfer.assetPending = key;
        ImeTransfer.assetMessage = '正在安装…';
        const req: AssetRequest = {
          op: 'install',
          kind: kind,
          data_dir: ImeEngine.dataDir,
          src: src,
          tier: tier,
          sha256: sha
        };
        ImeAssetInstall.start(req, (res: AssetResult): void => {
          ImeTransfer.assetPending = '';
          ImeTransfer.assetMessage = res.ok ? res.message : `安装失败：${res.message}`;
          // 安装结束（无论成败）都删掉暂存下载文件，避免缓存越积越多
          try {
            fileIo.unlinkSync(src);
          } catch (err) {
            // 暂存文件删不掉下次覆盖
          }
          if (res.ok) {
            // lm / glossary 只在组装引擎时读，装好或删掉都要重建会话，否则本次进程里不生效
            if (kind === 'lm' || kind === 'glossary' || kind === 'glossary-zh') {
              ImeEngine.reload();
            }
            if (kind === 'asr') {
              const dir = `${ImeEngine.dataDir}/models/asr/${tier}`;
              ImePrefs.setVoiceLocalTier(tier);
              ImePrefs.setVoiceLocalDir(dir);
              ImePrefs.setVoiceLocalReady(true);
              ImePrefs.setVoiceProvider('local');
              LocalVoiceStateFile.write(ImeShare.stateDir(ImeEngine.dataDir), {
                enabled: true,
                tier: tier,
                dir: dir
              });
            }
            if (ImeTransfer.onAssetsChanged !== undefined) {
              ImeTransfer.onAssetsChanged();
            }
          }
          ImeTransfer.publishState(ImeTransfer.assetMessage, 'installAsset', ImeTransfer.assetMessage);
        });
        outcome.message = '已开始安装资源';
      }
    } else if (cmd.op === 'removeAsset') {
      const kind = cmd.target ?? '';
      const tier = cmd.tier ?? '';
      const res = Native.asset({
        op: 'remove',
        kind: kind,
        data_dir: ImeEngine.dataDir,
        tier: tier
      });
      if (res.ok && (kind === 'lm' || kind === 'glossary' || kind === 'glossary-zh')) {
        ImeEngine.reload();
        if (ImeTransfer.onAssetsChanged !== undefined) {
          ImeTransfer.onAssetsChanged();
        }
      }
      if (res.ok && kind === 'asr') {
        if (ImePrefs.voiceLocalTier() === tier) {
          ImePrefs.setVoiceLocalReady(false);
        }
        LocalVoiceStateFile.write(ImeShare.stateDir(ImeEngine.dataDir), {
          enabled: ImePrefs.voiceProvider() === 'local' && ImePrefs.voiceLocalReady(),
          tier: ImePrefs.voiceLocalTier(),
          dir: ImePrefs.voiceLocalDir()
        });
        if (ImeTransfer.onAssetsChanged !== undefined) {
          ImeTransfer.onAssetsChanged();
        }
      }
      outcome.message = res.ok ? res.message : `删除失败：${res.message}`;
    } else if (cmd.op === 'clearBackup') {
      const message = ImeBackup.clearBackup();
      ImeTransfer.writeBackupInfo({
        ready: false,
        scope: '',
        name: '',
        size: 0,
        at: Date.now(),
        files: 0,
        sha256: '',
        message: message
      });
      outcome.message = message;
    } else if (cmd.op === 'clearLearning') {
      const removed = ImeEngine.rebuildAfterClear();
      outcome.message = removed >= 0 ? `已清空学习数据（删除 ${removed} 个文件）` : '清空学习数据失败';
    } else if (cmd.op === 'clearClipboard') {
      const req: ClipRequestJson = { op: 'clear' };
      const raw = ImeEngine.clipboard(req, ImePrefs.clipboardLimit());
      outcome.message = raw !== null ? '已清空剪贴板历史' : '清空剪贴板失败';
    } else if (cmd.op === 'removeDict') {
      const target = cmd.target ?? '';
      if (target.length === 0) {
        outcome.message = '词库 id 为空';
      } else {
        const req: DictRequestJson = { remove: target };
        const raw = ImeEngine.dictionariesAt(ImeEngine.dataDir, ImeEngine.userDir, req);
        if (raw !== null) {
          const page = raw as DictPageLike;
          outcome.message = page.message !== undefined && page.message.length > 0
            ? page.message : '已删除词库';
        } else {
          outcome.message = '删除词库失败';
        }
      }
    } else if (cmd.op === 'vocabQuery') {
      const req: VocabularyRequestJson = {
        language: cmd.language ?? '',
        search: cmd.search ?? '',
        filter: cmd.filter ?? 'all',
        level: cmd.level ?? ''
      };
      const raw = ImeEngine.vocabulary(req);
      if (raw !== null) {
        outcome.vocabPage = raw;
        outcome.vocabKey = ImeTransfer.vocabKeyOf(req);
        outcome.message = '已刷新生词本';
      } else {
        outcome.message = '读取生词本失败';
      }
    } else if (cmd.op === 'vocabChange') {
      const op = cmd.change ?? 'known';
      const change: VocabularyChangeJson = { op: op, word: cmd.text ?? '' };
      if (op === 'known') {
        change.known = cmd.known ?? true;
      }
      const req: VocabularyRequestJson = {
        language: cmd.language ?? '',
        search: cmd.search ?? '',
        filter: cmd.filter ?? 'all',
        level: cmd.level ?? '',
        change: change
      };
      const raw = ImeEngine.vocabulary(req);
      if (raw !== null) {
        outcome.vocabPage = raw;
        outcome.vocabKey = ImeTransfer.vocabKeyOf(req);
        outcome.message = '已更新生词本';
      } else {
        outcome.message = '更新生词本失败';
      }
    } else if (cmd.op === 'refresh') {
      // 刷新命令由主应用自动触发，不写提示文案，避免数据页把它当成操作结果弹出来
      outcome.message = '';
    } else {
      outcome.message = `未知命令：${cmd.op}`;
    }
    return outcome;
  }

  /** 生词本查询签名：与主应用 VocabView.requestKey 同一算法，用来判断 vocabPage 是否对应当前筛选 */
  private static vocabKeyOf(req: VocabularyRequestJson): string {
    return `${req.language ?? ''}|${req.search ?? ''}|${req.filter ?? 'all'}|${req.level ?? ''}`;
  }

  private static buildState(prev: TransferStateJson | null, message: string,
    lastCommand: string, lastResult: string, exportInfo?: TransferExportJson,
    vocabPage?: object, vocabKey?: string): TransferStateJson {
    const state: TransferStateJson = {
      seq: ImeTransfer.lastSeq,
      at: Date.now(),
      engineReady: ImeEngine.ready(),
      message: message,
      lastCommand: lastCommand,
      lastResult: lastResult
    };
    if (prev !== null) {
      if (message.length === 0) {
        state.message = prev.message;
      }
      if (lastCommand.length === 0) {
        state.lastCommand = prev.lastCommand;
        state.lastResult = prev.lastResult;
      }
      if (prev.export !== undefined) {
        state.export = prev.export;
      }
      if (prev.vocabPage !== undefined) {
        state.vocabPage = prev.vocabPage;
      }
      if (prev.vocabKey !== undefined) {
        state.vocabKey = prev.vocabKey;
      }
      if (prev.backup !== undefined) {
        state.backup = prev.backup;
      }
      if (prev.restore !== undefined) {
        state.restore = prev.restore;
      }
    }
    state.settings = ImePrefs.snapshot();
    if (exportInfo !== undefined) {
      state.export = exportInfo;
    }
    if (vocabPage !== undefined) {
      state.vocabPage = vocabPage;
    }
    if (vocabKey !== undefined) {
      state.vocabKey = vocabKey;
    }
    const stats = ImeEngine.usageStats();
    if (stats !== null) {
      state.stats = stats;
    }
    const language = ImePrefs.learningLanguage();
    const detail = ImeEngine.statsDetail(language === '' ? 'en' : language);
    if (detail !== null) {
      state.statsDetail = detail;
    }
    const vocabReq: VocabularyRequestJson = {
      language: language,
      search: '',
      filter: 'all',
      level: ''
    };
    const vocab = ImeEngine.vocabulary(vocabReq);
    if (vocab !== null) {
      state.vocab = vocab;
    }
    const dictReq: DictRequestJson = { op: 'list' };
    const dicts = ImeEngine.dictionariesAt(ImeEngine.dataDir, ImeEngine.userDir, dictReq);
    if (dicts !== null) {
      state.dicts = dicts;
    }
    const files = ImeEngine.learningFiles();
    if (files !== null) {
      state.files = ImeTransfer.parseFiles(files);
    }
    const clipReq: ClipRequestJson = { op: 'list' };
    const clip = ImeEngine.clipboard(clipReq, ImePrefs.clipboardLimit());
    if (clip !== null && Array.isArray(clip)) {
      state.clipboardCount = (clip as object[]).length;
    }
    state.assets = ImeTransfer.collectAssets();
    state.assetPending = ImeTransfer.assetPending;
    state.assetMessage = ImeTransfer.assetMessage;
    return state;
  }

  /** 扩展：查各份按需资源是否已装（主应用按这份状态显示资源卡片） */
  private static collectAssets(): TransferAssetJson[] {
    const list: TransferAssetJson[] = [];
    if (ImeEngine.dataDir.length === 0) {
      return list;
    }
    const specs: string[][] = [
      ['dict', ''],
      ['glossary', ''],
      ['glossary-zh', ''],
      ['lm', ''],
      ['asr', '160ms'],
      ['asr', '480ms']
    ];
    for (const spec of specs) {
      const kind = spec[0];
      const tier = spec[1];
      const req: AssetRequest = {
        op: 'status',
        kind: kind,
        data_dir: ImeEngine.dataDir,
        tier: tier
      };
      const res = Native.asset(req);
      const st = res.state as AssetState | undefined;
      list.push({
        key: tier.length > 0 ? `${kind}:${tier}` : kind,
        installed: st !== undefined && st.installed,
        bytes: st !== undefined ? st.bytes : 0,
        message: res.message,
        at: Date.now()
      });
    }
    return list;
  }
}
