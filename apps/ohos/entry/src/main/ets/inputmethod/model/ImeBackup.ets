/**
 * 备份与恢复（只在输入法扩展里执行；共享目录只做文件中转）：
 * - 备份：把学习数据 / 导入词库 / 在线下载的资源 / 完整数据（再加设置）拷进临时目录，
 *   写 manifest.json（含每个文件的大小与 SHA-256），再用 zlib 打成 zip 放到共享目录 backup/。
 * - 恢复：解压到临时目录，先校验 manifest 与每个文件的 SHA-256，再覆盖回扩展自己的目录；
 *   也支持恢复旧版逐个导出的 .tsv / .json 学习数据文件。
 * 云端密钥（SecretStore）与剪贴板历史不进备份包。
 */
import { fileIo } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { ImeEngine } from './ImeEngine';
import { ImePrefs } from './ImePrefs';
import { ImeShare } from './ImeShare';
import { LocalVoiceStateFile } from './LocalVoiceState';
import { AssetRequest, AssetState, Native } from './Native';
import {
  ContactJson,
  TransferBackupJson,
  TransferFileJson,
  TransferManifestFileJson,
  TransferManifestJson,
  TransferRestoreJson,
  TransferSettingsJson
} from './SettingsJson';

interface RestoreZipOutcome {
  ok: boolean;
  files: number;
  data: boolean;
  settings: boolean;
  message: string;
}

export class ImeBackup {
  /** 启动备份（异步执行，完成后回调）；返回后立即让出主线程 */
  public static startBackup(scope: string, onDone: (info: TransferBackupJson) => void): void {
    ImeBackup.doBackup(scope, onDone);
  }

  /** 清空共享目录里的备份包与临时工作目录（不碰学习数据、词库、资源） */
  public static clearBackup(): string {
    const dir = ImeShare.backupDir();
    let removed = 0;
    if (dir !== '') {
      try {
        const names = fileIo.listFileSync(dir);
        for (const name of names) {
          const path = `${dir}/${name}`;
          try {
            if (fileIo.statSync(path).isDirectory()) {
              ImeBackup.removeTree(path);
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
    const workRoot = ImeShare.workDir();
    if (workRoot !== '') {
      try {
        const names = fileIo.listFileSync(workRoot);
        for (const name of names) {
          if (name.startsWith('backup-work-')) {
            ImeBackup.removeTree(`${workRoot}/${name}`);
          }
        }
      } catch (err) {
        // 忽略
      }
    }
    return removed > 0 ? `已清空 ${removed} 个备份缓存文件` : '备份缓存已清空';
  }

  private static async doBackup(scope: string, onDone: (info: TransferBackupJson) => void): Promise<void> {
    try {
      const info = await ImeBackup.runBackup(scope);
      onDone(info);
    } catch (err) {
      onDone({
        ready: false,
        scope: scope,
        name: '',
        size: 0,
        at: Date.now(),
        files: 0,
        sha256: '',
        message: `备份失败：${String(err)}`
      });
    }
  }

  /** 启动恢复（异步执行，完成后回调） */
  public static startRestore(scope: string, paths: string[],
    onDone: (info: TransferRestoreJson) => void): void {
    ImeBackup.doRestore(scope, paths, onDone);
  }

  private static async doRestore(scope: string, paths: string[],
    onDone: (info: TransferRestoreJson) => void): Promise<void> {
    try {
      const info = await ImeBackup.runRestore(scope, paths);
      onDone(info);
    } catch (err) {
      onDone({
        ok: false,
        scope: scope,
        files: 0,
        at: Date.now(),
        message: `恢复失败：${String(err)}`
      });
    }
  }

  private static exists(path: string): boolean {
    try {
      return fileIo.accessSync(path);
    } catch (err) {
      return false;
    }
  }

  private static ensureDir(dir: string): void {
    try {
      fileIo.mkdirSync(dir, true);
    } catch (err) {
      // 已存在
    }
  }

  private static removeTree(path: string): void {
    try {
      const stat = fileIo.statSync(path);
      if (stat.isDirectory()) {
        const names = fileIo.listFileSync(path);
        for (const name of names) {
          ImeBackup.removeTree(`${path}/${name}`);
        }
        fileIo.rmdirSync(path);
      } else {
        fileIo.unlinkSync(path);
      }
    } catch (err) {
      // 不存在或删不掉
    }
  }

  private static safeUnlink(path: string): void {
    try {
      fileIo.unlinkSync(path);
    } catch (err) {
      // 忽略
    }
  }

  private static baseName(path: string): string {
    const idx = path.lastIndexOf('/');
    return idx >= 0 ? path.substring(idx + 1) : path;
  }

  private static hex(data: Uint8Array): string {
    const digits = '0123456789abcdef';
    let out = '';
    for (let i = 0; i < data.length; i++) {
      const b = data[i];
      out += digits.charAt((b >> 4) & 0xf) + digits.charAt(b & 0xf);
    }
    return out;
  }

  private static formatSize(bytes: number): string {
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

  private static readText(path: string): string {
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

  /** 设备支持时建 SHA-256 摘要器；个别设备没有 CryptoFramework 能力时退回只用大小与 zip CRC 校验 */
  private static newMd(): cryptoFramework.Md | null {
    try {
      return cryptoFramework.createMd('SHA256');
    } catch (err) {
      return null;
    }
  }

  /** 异步算文件 SHA-256（按 1MB 分块，避免大模型一次读进内存）；不可用时返回空串 */
  private static async sha256File(path: string): Promise<string> {
    const md = ImeBackup.newMd();
    if (md === null) {
      return '';
    }
    const chunk = new ArrayBuffer(1024 * 1024);
    try {
      const file = await fileIo.open(path, fileIo.OpenMode.READ_ONLY);
      try {
        let len = await fileIo.read(file.fd, chunk);
        while (len > 0) {
          md.updateSync({ data: new Uint8Array(chunk, 0, len) });
          len = await fileIo.read(file.fd, chunk);
        }
      } finally {
        await fileIo.close(file);
      }
      return ImeBackup.hex(md.digestSync().data);
    } catch (err) {
      return '';
    }
  }

  /** 异步拷文件（按 1MB 分块） */
  private static async copyFile(src: string, dst: string): Promise<boolean> {
    if (!ImeBackup.exists(src)) {
      return false;
    }
    const slash = dst.lastIndexOf('/');
    if (slash > 0) {
      ImeBackup.ensureDir(dst.substring(0, slash));
    }
    const chunk = new ArrayBuffer(1024 * 1024);
    try {
      const srcFile = await fileIo.open(src, fileIo.OpenMode.READ_ONLY);
      const dstFile = await fileIo.open(dst,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        let len = await fileIo.read(srcFile.fd, chunk);
        while (len > 0) {
          await fileIo.write(dstFile.fd, chunk, { length: len });
          len = await fileIo.read(srcFile.fd, chunk);
        }
      } finally {
        await fileIo.close(srcFile);
        await fileIo.close(dstFile);
      }
      return true;
    } catch (err) {
      return false;
    }
  }

  /** 拷文件并同时算 SHA-256，登记进 manifest */
  private static async addFile(src: string, rel: string, stage: string,
    manifest: TransferManifestJson): Promise<void> {
    if (!ImeBackup.exists(src)) {
      return;
    }
    let size = 0;
    try {
      const stat = fileIo.statSync(src);
      if (!stat.isFile()) {
        return;
      }
      size = stat.size;
    } catch (err) {
      return;
    }
    const dst = `${stage}/${rel}`;
    const slash = dst.lastIndexOf('/');
    if (slash > 0) {
      ImeBackup.ensureDir(dst.substring(0, slash));
    }
    const md = ImeBackup.newMd();
    const chunk = new ArrayBuffer(1024 * 1024);
    const srcFile = await fileIo.open(src, fileIo.OpenMode.READ_ONLY);
    const dstFile = await fileIo.open(dst,
      fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    try {
      let len = await fileIo.read(srcFile.fd, chunk);
      while (len > 0) {
        if (md !== null) {
          md.updateSync({ data: new Uint8Array(chunk, 0, len) });
        }
        await fileIo.write(dstFile.fd, chunk, { length: len });
        len = await fileIo.read(srcFile.fd, chunk);
      }
    } finally {
      await fileIo.close(srcFile);
      await fileIo.close(dstFile);
    }
    const entry: TransferManifestFileJson = {
      path: rel,
      size: size,
      sha256: md !== null ? ImeBackup.hex(md.digestSync().data) : ''
    };
    manifest.files.push(entry);
    manifest.totalBytes += size;
  }

  private static async addDir(srcDir: string, relPrefix: string, stage: string,
    manifest: TransferManifestJson): Promise<void> {
    if (!ImeBackup.exists(srcDir)) {
      return;
    }
    let names: string[] = [];
    try {
      names = fileIo.listFileSync(srcDir);
    } catch (err) {
      return;
    }
    for (const name of names) {
      if (name.startsWith('.')) {
        continue;
      }
      const child = `${srcDir}/${name}`;
      try {
        const stat = fileIo.statSync(child);
        if (stat.isDirectory()) {
          await ImeBackup.addDir(child, `${relPrefix}/${name}`, stage, manifest);
        } else {
          await ImeBackup.addFile(child, `${relPrefix}/${name}`, stage, manifest);
        }
      } catch (err) {
        // 单个文件跳过
      }
    }
  }

  private static async addText(rel: string, text: string, stage: string,
    manifest: TransferManifestJson): Promise<void> {
    const dst = `${stage}/${rel}`;
    const slash = dst.lastIndexOf('/');
    if (slash > 0) {
      ImeBackup.ensureDir(dst.substring(0, slash));
    }
    const bytes = util.TextEncoder.create('utf-8').encodeInto(text);
    const file = await fileIo.open(dst,
      fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    try {
      await fileIo.write(file.fd, text);
    } finally {
      await fileIo.close(file);
    }
    const md = ImeBackup.newMd();
    let sha = '';
    if (md !== null) {
      md.updateSync({ data: bytes });
      sha = ImeBackup.hex(md.digestSync().data);
    }
    manifest.files.push({ path: rel, size: bytes.length, sha256: sha });
    manifest.totalBytes += bytes.length;
  }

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
        const entry = item as TransferFileJson;
        if (entry.name !== undefined && entry.path !== undefined) {
          list.push({ name: entry.name, path: entry.path });
        }
      }
    }
    return list;
  }

  private static async addLearning(stage: string, manifest: TransferManifestJson): Promise<void> {
    const raw = ImeEngine.learningFiles();
    if (raw === null) {
      return;
    }
    const files = ImeBackup.parseFiles(raw);
    for (const file of files) {
      const name = ImeBackup.baseName(file.name);
      if (name.length === 0) {
        continue;
      }
      await ImeBackup.addFile(file.path, `learning/${name}`, stage, manifest);
    }
  }

  private static async addDicts(stage: string, manifest: TransferManifestJson): Promise<void> {
    const dir = `${ImeEngine.userDir}/dicts`;
    if (!ImeBackup.exists(dir)) {
      return;
    }
    let names: string[] = [];
    try {
      names = fileIo.listFileSync(dir);
    } catch (err) {
      return;
    }
    for (const name of names) {
      if (!name.endsWith('.qj')) {
        continue;
      }
      await ImeBackup.addFile(`${dir}/${name}`, `dicts/${name}`, stage, manifest);
    }
  }

  private static async addResources(stage: string, manifest: TransferManifestJson): Promise<void> {
    const dataDir = ImeEngine.dataDir;
    if (dataDir.length === 0) {
      return;
    }
    const files: string[] = ['dicts/general.qj', 'glossary-en.qj', 'glossary-zh.qj', 'lm.qj'];
    for (const rel of files) {
      await ImeBackup.addFile(`${dataDir}/${rel}`, `resources/${rel}`, stage, manifest);
    }
    await ImeBackup.addDir(`${dataDir}/models/asr`, 'resources/models/asr', stage, manifest);
  }

  private static async addSettings(stage: string, manifest: TransferManifestJson): Promise<void> {
    await ImeBackup.addText('settings/settings.json', JSON.stringify(ImePrefs.snapshot()), stage, manifest);
    const contacts = ImeShare.contactsPath();
    if (contacts !== '' && ImeBackup.exists(contacts)) {
      const text = ImeBackup.readText(contacts);
      if (text.length > 0) {
        await ImeBackup.addText('settings/contacts.json', text, stage, manifest);
      }
    }
  }

  private static async runBackup(scope: string): Promise<TransferBackupJson> {
    const started = Date.now();
    const backupDir = ImeShare.backupDir();
    if (backupDir === '') {
      return {
        ready: false, scope: scope, name: '', size: 0, at: started, files: 0, sha256: '',
        message: '共享目录不可用，无法备份'
      };
    }
    ImeBackup.ensureDir(backupDir);
    const workRoot = ImeShare.workDir() !== '' ? ImeShare.workDir() : backupDir;
    const work = `${workRoot}/backup-work-${started}`;
    const stage = `${work}/stage`;
    ImeBackup.removeTree(work);
    ImeBackup.ensureDir(stage);
    try {
      const manifest: TransferManifestJson = {
        format: 'qingjian-backup',
        version: 1,
        scope: scope,
        created: started,
        files: [],
        totalFiles: 0,
        totalBytes: 0
      };
      if (scope === 'learning' || scope === 'full') {
        await ImeBackup.addLearning(stage, manifest);
      }
      if (scope === 'dicts' || scope === 'full') {
        await ImeBackup.addDicts(stage, manifest);
      }
      if (scope === 'resources' || scope === 'full') {
        await ImeBackup.addResources(stage, manifest);
      }
      if (scope === 'full') {
        await ImeBackup.addSettings(stage, manifest);
      }
      manifest.totalFiles = manifest.files.length;
      const manifestFile = await fileIo.open(`${stage}/manifest.json`,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        await fileIo.write(manifestFile.fd, JSON.stringify(manifest));
      } finally {
        await fileIo.close(manifestFile);
      }
      // 清掉同范围的旧备份包，只保留最新一份
      try {
        const old = fileIo.listFileSync(backupDir);
        for (const name of old) {
          if (name.startsWith(`qingjian-${scope}-`) && name.endsWith('.zip')) {
            ImeBackup.safeUnlink(`${backupDir}/${name}`);
          }
        }
      } catch (err) {
        // 目录为空或读不到
      }
      const zipName = `qingjian-${scope}-${started}.zip`;
      const zipPath = `${backupDir}/${zipName}`;
      const options: zlib.Options = {};
      options.level = zlib.CompressLevel.COMPRESS_LEVEL_DEFAULT_COMPRESSION;
      await zlib.compressFile(stage, zipPath, options);
      const stat = fileIo.statSync(zipPath);
      const zipSha = await ImeBackup.sha256File(zipPath);
      return {
        ready: true,
        scope: scope,
        name: zipName,
        size: stat.size,
        at: Date.now(),
        files: manifest.totalFiles,
        sha256: zipSha,
        message: `备份完成：${manifest.totalFiles} 个文件，${ImeBackup.formatSize(stat.size)}`
      };
    } finally {
      ImeBackup.removeTree(work);
    }
  }

  /** 在解压目录里找 manifest.json（兼容 zip 带顶层目录的情况） */
  private static findManifest(dir: string, depth: number): string {
    if (depth > 4) {
      return '';
    }
    let names: string[] = [];
    try {
      names = fileIo.listFileSync(dir);
    } catch (err) {
      return '';
    }
    for (const name of names) {
      if (name === 'manifest.json') {
        return `${dir}/${name}`;
      }
    }
    for (const name of names) {
      const child = `${dir}/${name}`;
      try {
        if (fileIo.statSync(child).isDirectory()) {
          const found = ImeBackup.findManifest(child, depth + 1);
          if (found.length > 0) {
            return found;
          }
        }
      } catch (err) {
        // 跳过
      }
    }
    return '';
  }

  private static async verifyManifest(root: string, manifest: TransferManifestJson): Promise<string> {
    if (manifest.format !== 'qingjian-backup') {
      return '不是青简的备份包';
    }
    if (manifest.version > 1) {
      return `备份包版本过新（${manifest.version}）`;
    }
    for (const entry of manifest.files) {
      const path = `${root}/${entry.path}`;
      if (!ImeBackup.exists(path)) {
        return `备份包缺少文件：${entry.path}`;
      }
      try {
        const stat = fileIo.statSync(path);
        if (stat.size !== entry.size) {
          return `备份包文件大小不符：${entry.path}`;
        }
      } catch (err) {
        return `读取备份文件失败：${entry.path}`;
      }
      if (entry.sha256.length > 0) {
        const sha = await ImeBackup.sha256File(path);
        if (sha !== entry.sha256) {
          return `备份包完整性校验失败：${entry.path}`;
        }
      }
    }
    return '';
  }

  private static async restoreZip(zipPath: string, requestedScope: string): Promise<RestoreZipOutcome> {
    const fail = (message: string): RestoreZipOutcome => {
      return { ok: false, files: 0, data: false, settings: false, message: message };
    };
    const workRoot = ImeShare.workDir() !== '' ? ImeShare.workDir() : ImeShare.backupDir();
    const work = `${workRoot}/restore-work-${Date.now()}`;
    const outDir = `${work}/out`;
    ImeBackup.removeTree(work);
    ImeBackup.ensureDir(outDir);
    try {
      try {
        await zlib.decompressFile(zipPath, outDir);
      } catch (err) {
        return fail('备份包损坏或不是 zip 格式');
      }
      const manifestPath = ImeBackup.findManifest(outDir, 0);
      if (manifestPath.length === 0) {
        return fail('备份包缺少 manifest.json');
      }
      let manifest: TransferManifestJson;
      try {
        manifest = JSON.parse(ImeBackup.readText(manifestPath)) as TransferManifestJson;
      } catch (err) {
        return fail('备份包 manifest.json 无法解析');
      }
      const root = manifestPath.substring(0, manifestPath.lastIndexOf('/'));
      const verifyError = await ImeBackup.verifyManifest(root, manifest);
      if (verifyError.length > 0) {
        return fail(verifyError);
      }
      let files = 0;
      let touchedData = false;
      let touchedSettings = false;
      const scope = manifest.scope !== undefined && manifest.scope.length > 0
        ? manifest.scope : (requestedScope !== '' && requestedScope !== 'auto' ? requestedScope : 'full');
      for (const entry of manifest.files) {
        const src = `${root}/${entry.path}`;
        if (entry.path.startsWith('learning/')) {
          const name = ImeBackup.baseName(entry.path);
          if (name.length === 0) {
            continue;
          }
          const ok = await ImeBackup.copyFile(src, `${ImeEngine.userDir}/${name}`);
          if (ok) {
            files++;
            touchedData = true;
          }
        } else if (entry.path.startsWith('dicts/')) {
          const name = ImeBackup.baseName(entry.path);
          if (name.length === 0) {
            continue;
          }
          const ok = await ImeBackup.copyFile(src, `${ImeEngine.userDir}/dicts/${name}`);
          if (ok) {
            files++;
            touchedData = true;
          }
        } else if (entry.path.startsWith('resources/')) {
          const rel = entry.path.substring('resources/'.length);
          if (rel.length === 0) {
            continue;
          }
          const ok = await ImeBackup.copyFile(src, `${ImeEngine.dataDir}/${rel}`);
          if (ok) {
            files++;
            touchedData = true;
          }
        } else if (entry.path === 'settings/settings.json') {
          try {
            const settings = JSON.parse(ImeBackup.readText(src)) as TransferSettingsJson;
            ImePrefs.applySnapshot(settings);
            files++;
            touchedSettings = true;
          } catch (err) {
            // 单个设置文件坏了继续
          }
        } else if (entry.path === 'settings/contacts.json') {
          const contactsPath = ImeShare.contactsPath();
          if (contactsPath !== '') {
            const ok = await ImeBackup.copyFile(src, contactsPath);
            if (ok) {
              ImeBackup.loadContactsFromText(ImeBackup.readText(src));
              files++;
              touchedSettings = true;
            }
          }
        }
      }
      const scopeName = scope === 'learning' ? '学习数据' : scope === 'dicts' ? '词库'
        : scope === 'resources' ? '下载资源' : '完整备份';
      return {
        ok: files > 0,
        files: files,
        data: touchedData,
        settings: touchedSettings,
        message: files > 0 ? `已从${scopeName}备份恢复 ${files} 个文件` : '备份包里没有可恢复的文件'
      };
    } finally {
      ImeBackup.removeTree(work);
    }
  }

  private static loadContactsFromText(text: string): void {
    try {
      const names = JSON.parse(text) as string[];
      if (!Array.isArray(names) || names.length === 0) {
        return;
      }
      const contacts: ContactJson[] = [];
      for (const name of names) {
        contacts.push({ name: name, details: [] });
      }
      ImeEngine.setContacts(contacts, true);
    } catch (err) {
      // 通讯录坏了跳过
    }
  }

  /**
   * 恢复后按实际模型文件重算本地语音就绪状态：
   * 删除模型时会把 voiceLocalReady / voice-local.json 置为不可用，恢复资源后如果只恢复文件、
   * 不重算状态，用户必须手动关一次再切回本地识别才能用语音。
   */
  private static syncVoiceLocalAfterRestore(): void {
    if (ImeEngine.dataDir.length === 0) {
      return;
    }
    const statusOf = (tier: string): boolean => {
      const req: AssetRequest = { op: 'status', kind: 'asr', data_dir: ImeEngine.dataDir, tier: tier };
      const res = Native.asset(req);
      const st = res.state as AssetState | undefined;
      return st !== undefined && st.installed;
    };
    const currentTier = ImePrefs.voiceLocalTier();
    let installedTier = '';
    if (statusOf(currentTier)) {
      installedTier = currentTier;
    } else if (statusOf('160ms')) {
      installedTier = '160ms';
    } else if (statusOf('480ms')) {
      installedTier = '480ms';
    }
    if (installedTier.length === 0) {
      if (ImePrefs.voiceLocalReady()) {
        ImePrefs.setVoiceLocalReady(false);
        LocalVoiceStateFile.write(ImeShare.stateDir(ImeEngine.dataDir), {
          enabled: false,
          tier: currentTier,
          dir: ImePrefs.voiceLocalDir()
        });
      }
      return;
    }
    const dir = `${ImeEngine.dataDir}/models/asr/${installedTier}`;
    ImePrefs.setVoiceLocalTier(installedTier);
    ImePrefs.setVoiceLocalDir(dir);
    ImePrefs.setVoiceLocalReady(true);
    LocalVoiceStateFile.write(ImeShare.stateDir(ImeEngine.dataDir), {
      enabled: ImePrefs.voiceProvider() === 'local',
      tier: installedTier,
      dir: dir
    });
  }

  private static isLearningName(name: string): boolean {
    if (name.length === 0 || name.indexOf('/') >= 0 || name.startsWith('.')) {
      return false;
    }
    return name.endsWith('.tsv') || name.endsWith('.json');
  }

  private static async runRestore(scope: string, paths: string[]): Promise<TransferRestoreJson> {
    const restoreDir = ImeShare.restoreDir();
    let hasValid = false;
    for (const path of paths) {
      if (restoreDir !== '' && path.startsWith(`${restoreDir}/`) && ImeBackup.exists(path)) {
        hasValid = true;
        break;
      }
    }
    // 先停引擎：销毁会把旧学习数据落盘，必须在覆盖恢复文件之前完成；恢复完再重建会话
    let suspended = false;
    if (hasValid) {
      ImeEngine.suspend();
      suspended = true;
    }
    let files = 0;
    let message = '';
    try {
      for (const path of paths) {
        if (restoreDir === '' || !path.startsWith(`${restoreDir}/`) || !ImeBackup.exists(path)) {
          continue;
        }
        if (path.endsWith('.zip')) {
          const res = await ImeBackup.restoreZip(path, scope);
          files += res.files;
          message = res.message;
          // 恢复尝试结束后就删掉暂存的备份包（解压临时目录在 restoreZip 的 finally 里已清掉）
          ImeBackup.safeUnlink(path);
        } else {
          const name = ImeBackup.baseName(path);
          if (!ImeBackup.isLearningName(name)) {
            message = `${name} 不是可恢复的学习数据文件`;
            ImeBackup.safeUnlink(path);
            continue;
          }
          ImeBackup.ensureDir(ImeEngine.userDir);
          const ok = await ImeBackup.copyFile(path, `${ImeEngine.userDir}/${name}`);
          ImeBackup.safeUnlink(path);
          if (ok) {
            files++;
            message = `已恢复学习数据文件 ${name}`;
          } else {
            message = `${name} 恢复失败`;
          }
        }
      }
      if (files > 0) {
        ImeBackup.syncVoiceLocalAfterRestore();
      }
    } finally {
      if (suspended) {
        ImeEngine.resume();
      }
    }
    return {
      ok: files > 0,
      scope: scope,
      files: files,
      at: Date.now(),
      message: files > 0 ? message : (message.length > 0 ? message : '没有可恢复的文件')
    };
  }
}
