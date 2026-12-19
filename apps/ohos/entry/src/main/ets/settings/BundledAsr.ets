/**
 * 测试期随包自带的本地语音模型（160ms 档）：
 * rawfile/models/asr/160ms/ 随 HAP 带五个运行文件，首次启动流式拷到主应用沙箱
 * filesDir/data/models/asr/160ms/，写好了本地识别配置后开箱即用。
 * 确认流程正常后再改回按需在线下载（删掉 rawfile/models 即可）。
 */
import { Context } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { LocalVoiceStateFile } from '../inputmethod/model/LocalVoiceState';

/** 随包自带的档位 */
export const BUNDLED_TIER: string = '160ms';
const BUNDLED_FILES: string[] = [
  'encoder.int8.onnx',
  'decoder.onnx',
  'joiner.int8.onnx',
  'tokens.txt',
  'bpe.model'
];
const CHUNK: number = 1024 * 1024;

export class BundledAsr {
  /** 拷贝进行中的 Promise（主应用与设置页同时触发时共用一次） */
  private static running: Promise<boolean> | null = null;

  /** 模型资源根目录（主应用沙箱；与设置页下载安装位置一致） */
  public static dataRoot(context: Context): string {
    return `${context.filesDir}/data`;
  }

  /** 随包档位的模型目录 */
  public static modelDir(context: Context): string {
    return `${BundledAsr.dataRoot(context)}/models/asr/${BUNDLED_TIER}`;
  }

  /** 模型文件是否已落盘（编码器存在且非空） */
  public static installed(dir: string): boolean {
    try {
      const path = `${dir}/encoder.int8.onnx`;
      if (!fs.accessSync(path)) {
        return false;
      }
      return fs.statSync(path).size > 0;
    } catch (err) {
      return false;
    }
  }

  /** 确保随包模型已安装并启用本地识别；已有模型时只补齐配置 */
  public static ensure(context: Context): Promise<boolean> {
    if (BundledAsr.running !== null) {
      return BundledAsr.running;
    }
    const task = BundledAsr.run(context);
    BundledAsr.running = task;
    task.then((): void => {
      if (BundledAsr.running === task) {
        BundledAsr.running = null;
      }
    });
    return task;
  }

  private static async run(context: Context): Promise<boolean> {
    const dir = BundledAsr.modelDir(context);
    if (!BundledAsr.installed(dir)) {
      const ok = await BundledAsr.copy(context, dir);
      if (!ok) {
        return false;
      }
    }
    ImePrefs.setVoiceLocalTier(BUNDLED_TIER);
    ImePrefs.setVoiceLocalDir(dir);
    ImePrefs.setVoiceLocalReady(true);
    const provider = ImePrefs.voiceProvider();
    if (provider !== 'volcengine' && provider !== 'local') {
      ImePrefs.setVoiceProvider('local');
    }
    // 跨进程：输入法扩展读不到本进程 prefs 时按 dataDir 里的状态文件接上本地识别
    LocalVoiceStateFile.write(BundledAsr.dataRoot(context), {
      enabled: ImePrefs.voiceProvider() === 'local',
      tier: BUNDLED_TIER,
      dir
    });
    return true;
  }

  /** 把 rawfile 里的五个运行文件流式拷到临时目录，齐了再改名到正式目录 */
  private static async copy(context: Context, dir: string): Promise<boolean> {
    const root = `${BundledAsr.dataRoot(context)}/models/asr`;
    const tmp = `${root}/.${BUNDLED_TIER}.bundled`;
    try {
      BundledAsr.removeTree(tmp);
      fs.mkdirSync(tmp, true);
      for (const name of BUNDLED_FILES) {
        await BundledAsr.copyRaw(context, `models/asr/${BUNDLED_TIER}/${name}`, `${tmp}/${name}`);
      }
      BundledAsr.removeTree(dir);
      fs.renameSync(tmp, dir);
      return true;
    } catch (err) {
      BundledAsr.removeTree(tmp);
      return false;
    }
  }

  /** 流式拷一个 rawfile：读 HAP 里的 raw fd 分块写到沙箱文件 */
  private static async copyRaw(context: Context, rawPath: string, dest: string): Promise<void> {
    const raw = await context.resourceManager.getRawFd(rawPath);
    let outFd = -1;
    try {
      outFd = fs.openSync(dest, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC).fd;
      const buf = new ArrayBuffer(CHUNK);
      let pos = 0;
      while (pos < raw.length) {
        const want = Math.min(CHUNK, raw.length - pos);
        const got = fs.readSync(raw.fd, buf, { offset: raw.offset + pos, length: want });
        if (got <= 0) {
          throw new Error(`读取随包资源中断：${rawPath}`);
        }
        fs.writeSync(outFd, buf.slice(0, got));
        pos += got;
      }
    } finally {
      if (outFd >= 0) {
        try {
          fs.closeSync(outFd);
        } catch (err) {
          // 关闭失败不盖住原始错误
        }
      }
      try {
        await context.resourceManager.closeRawFd(rawPath);
      } catch (err) {
        // 关掉 raw fd 失败只影响资源句柄，忽略
      }
    }
  }

  /** 递归删目录；目录不存在时静默返回 */
  private static removeTree(path: string): void {
    try {
      if (!fs.accessSync(path)) {
        return;
      }
      const stat = fs.statSync(path);
      if (!stat.isDirectory()) {
        fs.unlinkSync(path);
        return;
      }
      const names: string[] = fs.listFileSync(path);
      for (const name of names) {
        BundledAsr.removeTree(`${path}/${name}`);
      }
      fs.rmdirSync(path);
    } catch (err) {
      // 目录刚好不存在或权限不足：交给调用方后续报错
    }
  }
}
