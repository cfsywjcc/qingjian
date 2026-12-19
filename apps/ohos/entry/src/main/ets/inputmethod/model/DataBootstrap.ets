/**
 * 随包数据解包：rawfile/data 里的词库解到沙箱 `filesDir/data`（`.qj` 要 mmap，必须真文件）。
 * 打包脚本 `apps/ohos/scripts/stage-data.py` 把产品 .qj（或样例 TSV）拷进 rawfile 并写 manifest.json（文件名 → 字节数）。
 * 产品数据上百 MB，不能每次启动都重解：比对沙箱里的 manifest，一致就跳过，变了才清空重解。
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { resourceManager } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { ImeState } from './ImeState';
import { AssetRequest, Native } from './Native';

/** manifest.json 在随包数据里的位置 */
const MANIFEST = 'manifest.json';
/** 已尝试过的随包清单（防止解包失败时每次启动都重拷） */
const ATTEMPT = '.boot-target';
/** 老包没有 manifest 时的兜底清单（M0 样例） */
const LEGACY_FILES: string[] = ['dict.tsv', 'english.tsv'];

type Manifest = Record<string, number>;

export class DataBootstrap {
  /** 返回随包数据目录；解不了返回空串（内核装配会失败，字母原样上屏） */
  public static unpack(resource: resourceManager.ResourceManager, filesDir: string): string {
    const dataDir = `${filesDir}/data`;
    try {
      if (!fs.accessSync(dataDir)) {
        fs.mkdirSync(dataDir, true);
      }
      const expected = DataBootstrap.readRawManifest(resource);
      if (expected === null) {
        for (const name of LEGACY_FILES) {
          DataBootstrap.unpackFile(resource, `data/${name}`, `${dataDir}/${name}`);
        }
        return dataDir;
      }
      const disk = DataBootstrap.readDiskManifest(dataDir);
      // 同一份随包清单只尝试解一次：某个可选文件失败时清单只记成功的，下次会「对不上」，
      // 没有这个标记就会每次唤起输入法都重拷 30MB。词库缺失除外（那是硬故障，必须每轮重试）。
      const target = `${dataDir}/${ATTEMPT}`;
      const attempted = DataBootstrap.readText(target) === JSON.stringify(expected);
      const canSkip = attempted && fs.accessSync(`${dataDir}/dict.qj`);
      if (!DataBootstrap.matches(expected, disk) && !canSkip) {
        // 只删上一版随包清单里的文件，别碰用户从设置页下载的资源（那些不在任何 manifest 里）。
        // 以前是清空整个目录，改成按需下载后，升级首启会把 general/lm 等下载件一起删掉。
        DataBootstrap.clearListed(dataDir, disk);
        // 单个文件失败不再拖垮整轮：以前一个解包失败就 return ''，引擎起不来，
        // 表现是「中文打不出、字母原样上屏」。现在记下来接着做，只把成功的写进 manifest，
        // 失败的下次启动会自动重试（写全量会让偶发失败被永久跳过）。
        const failed: string[] = [];
        const placed: Manifest = {};
        for (const name of Object.keys(expected)) {
          try {
            DataBootstrap.place(resource, name, dataDir, filesDir);
            placed[name] = expected[name];
          } catch (err) {
            failed.push(`${name}：${DataBootstrap.brief(err)}`);
          }
        }
        DataBootstrap.writeText(`${dataDir}/${MANIFEST}`, JSON.stringify(placed));
        DataBootstrap.writeText(target, JSON.stringify(expected));
        AppStorage.setOrCreate<string>(ImeState.BOOT_NOTE,
          failed.length === 0 ? `ok（${Object.keys(placed).length} 个文件）` : failed.join('；'));
      }
      // 基础词库是引擎装配的硬依赖（assembly.rs 里 `Dictionary::from_path(...)?`），
      // 没有它整台引擎起不来，不如早点说清楚
      if (!fs.accessSync(`${dataDir}/dict.qj`)) {
        AppStorage.setOrCreate<string>(ImeState.BOOT_NOTE,
          `${AppStorage.get<string>(ImeState.BOOT_NOTE) ?? ''}；dict.qj 缺失`);
        return '';
      }
      return dataDir;
    } catch (err) {
      AppStorage.setOrCreate<string>(ImeState.BOOT_NOTE, `解包异常：${DataBootstrap.brief(err)}`);
      return '';
    }
  }

  /** 异常压成一行短话，塞进诊断用 */
  private static brief(err: Object): string {
    const text = String(err);
    return text.length > 120 ? `${text.substring(0, 120)}…` : text;
  }

  /** 随包 manifest.json；读不出（老包没写）返回 null */
  private static readRawManifest(resource: resourceManager.ResourceManager): Manifest | null {
    try {
      const content = resource.getRawFileContentSync(`data/${MANIFEST}`);
      return JSON.parse(DataBootstrap.decode(content)) as Manifest;
    } catch (err) {
      return null;
    }
  }

  private static readDiskManifest(dataDir: string): Manifest | null {
    try {
      const file = fs.openSync(`${dataDir}/${MANIFEST}`, fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(file.fd);
      const buf = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, buf);
      fs.closeSync(file.fd);
      return JSON.parse(DataBootstrap.decode(new Uint8Array(buf))) as Manifest;
    } catch (err) {
      return null;
    }
  }

  /** 读一个小文本文件；读不到给空串 */
  private static readText(path: string): string {
    try {
      const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(file.fd);
      const buf = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, buf);
      fs.closeSync(file.fd);
      return DataBootstrap.decode(new Uint8Array(buf));
    } catch (err) {
      return '';
    }
  }

  /** 文件名与字节数都一致才算同一个版本 */
  private static matches(expected: Manifest, current: Manifest | null): boolean {
    if (current === null) {
      return false;
    }
    const names = Object.keys(expected);
    if (names.length !== Object.keys(current).length) {
      return false;
    }
    return names.every((name) => current[name] === expected[name]);
  }

  /**
   * 删掉上一版随包清单里列过的文件，别动用户下载的资源。
   * `disk` 为 null（老包没写 manifest）时退回整目录清空——那时还没有按需下载，不会有下载件。
   * 删完把空目录收掉（dicts/、handwriting/ 这类）。
   */
  private static clearListed(dir: string, disk: Manifest | null): void {
    if (disk === null) {
      DataBootstrap.clear(dir);
      return;
    }
    for (const name of Object.keys(disk)) {
      // 压缩态清单项落盘的是去掉 z 的真文件（dict.qjz → dict.qj），两个都试着删
      const paths = name.endsWith('.qjz')
        ? [`${dir}/${name}`, `${dir}/${name.substring(0, name.length - 1)}`]
        : [`${dir}/${name}`];
      for (const path of paths) {
        try {
          if (fs.accessSync(path)) {
            fs.unlinkSync(path);
          }
        } catch (err) {
          // 不在了就算了
        }
      }
    }
    // 清掉空目录（下载的资源若在同一目录下会保留，目录非空不删）
    DataBootstrap.pruneEmptyDirs(dir);
  }

  /** 递归收掉空目录；非空目录保留（多半是下载的资源） */
  private static pruneEmptyDirs(dir: string): void {
    let names: string[] = [];
    try {
      names = fs.listFileSync(dir);
    } catch (err) {
      return;
    }
    for (const name of names) {
      const path = `${dir}/${name}`;
      if (fs.statSync(path).isDirectory()) {
        DataBootstrap.pruneEmptyDirs(path);
        try {
          if (fs.listFileSync(path).length === 0) {
            fs.rmdirSync(path);
          }
        } catch (err) {
          // 目录刚好没了
        }
      }
    }
  }

  /** 整目录清空（老包无 manifest 时的兜底） */
  private static clear(dir: string): void {
    const names: string[] = fs.listFileSync(dir);
    for (const name of names) {
      const path = `${dir}/${name}`;
      if (fs.statSync(path).isDirectory()) {
        DataBootstrap.clear(path);
        fs.rmdirSync(path);
      } else {
        fs.unlinkSync(path);
      }
    }
  }

  /**
   * 把清单里的一项放进沙箱：`.qjz` 是压缩态（安装包里省一半体积），首启解开；其余原样拷。
   * 解包失败要抛出去——不能写 manifest，否则下次启动会跳过，沙箱里就一直是缺文件的状态。
   */
  private static place(resource: resourceManager.ResourceManager, name: string, dataDir: string, filesDir: string): void {
    if (name.endsWith('.qjz')) {
      DataBootstrap.unpackBundle(resource, name, dataDir, filesDir);
      return;
    }
    DataBootstrap.unpackFile(resource, `data/${name}`, `${dataDir}/${name}`);
  }

  /** 压缩态随包数据：rawfile 里的 .qjz 先落成临时文件，再交内核 gunzip 成 data_dir 下同名 .qj */
  private static unpackBundle(resource: resourceManager.ResourceManager,
    name: string, dataDir: string, filesDir: string): void {
    const bootDir = `${filesDir}/.boot`;
    if (!fs.accessSync(bootDir)) {
      fs.mkdirSync(bootDir, true);
    }
    const tmp = `${bootDir}/${name}`;
    DataBootstrap.unpackFile(resource, `data/${name}`, tmp);
    // dict.qjz → dict.qj：去掉末尾的 z 就是解压后的真名
    const req: AssetRequest = {
      op: 'install', kind: 'bundle', data_dir: dataDir, src: tmp, dest: name.substring(0, name.length - 1)
    };
    const res = Native.asset(req);
    try {
      fs.unlinkSync(tmp);
    } catch (err) {
      // 临时文件删不掉不影响使用，下次覆盖写
    }
    if (!res.ok) {
      throw new Error(`随包数据 ${name} 解包失败：${res.message}`);
    }
  }

  private static unpackFile(resource: resourceManager.ResourceManager, rawPath: string, targetPath: string): void {
    const content = resource.getRawFileContentSync(rawPath);
    const parent = targetPath.substring(0, targetPath.lastIndexOf('/'));
    if (!fs.accessSync(parent)) {
      fs.mkdirSync(parent, true);
    }
    // 内容一般正好包住整个 buffer，直接用；包不住（byteOffset ≠ 0）才拷一份
    const data = (content.byteOffset === 0 && content.byteLength === content.buffer.byteLength)
      ? content.buffer as ArrayBuffer
      : content.buffer.slice(content.byteOffset, content.byteOffset + content.byteLength) as ArrayBuffer;
    const file = fs.openSync(targetPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.writeSync(file.fd, data);
    fs.closeSync(file.fd);
  }

  private static writeText(path: string, text: string): void {
    const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.writeSync(file.fd, text);
    fs.closeSync(file.fd);
  }

  /** Uint8Array 转字符串（manifest 是 JSON） */
  private static decode(bytes: Uint8Array): string {
    return util.TextDecoder.create('utf-8').decodeToString(bytes);
  }
}
