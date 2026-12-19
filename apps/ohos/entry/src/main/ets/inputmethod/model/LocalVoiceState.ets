/**
 * 本地语音识别配置的跨进程落盘（主应用写给输入法扩展看）。
 * dataGroupIds 还没批下来时两个进程各有一份 preferences，主应用设置页写的 provider / tier
 * 扩展读不到；而 dataDir（filesDir/data）两边都能访问，就用其中一份小 JSON 传本地模型状态。
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

export interface LocalVoiceState {
  enabled: boolean;
  tier: string;
  dir: string;
}

const FILE_NAME: string = 'voice-local.json';

export class LocalVoiceStateFile {
  public static path(dataRoot: string): string {
    return `${dataRoot}/${FILE_NAME}`;
  }

  /** 写状态（原子替换）；失败静默，不影响设置本身 */
  public static write(dataRoot: string, state: LocalVoiceState): void {
    try {
      if (!fs.accessSync(dataRoot)) {
        fs.mkdirSync(dataRoot, true);
      }
      const target = LocalVoiceStateFile.path(dataRoot);
      const tmp = `${target}.tmp`;
      try {
        fs.unlinkSync(tmp);
      } catch (err) {
        // 上次残留可忽略
      }
      const file = fs.openSync(tmp, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, JSON.stringify(state));
      } finally {
        fs.closeSync(file.fd);
      }
      try {
        fs.unlinkSync(target);
      } catch (err) {
        // 不存在也可忽略
      }
      fs.renameSync(tmp, target);
    } catch (err) {
      // 写不进去时按扩展读不到处理
    }
  }

  /** 读状态；文件不存在或解不开返回 null */
  public static read(dataRoot: string): LocalVoiceState | null {
    try {
      const path = LocalVoiceStateFile.path(dataRoot);
      if (!fs.accessSync(path)) {
        return null;
      }
      const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
      try {
        const stat = fs.statSync(file.fd);
        if (stat.size <= 0) {
          return null;
        }
        const buf = new ArrayBuffer(stat.size);
        fs.readSync(file.fd, buf);
        const text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf));
        const obj = JSON.parse(text) as LocalVoiceState;
        if (typeof obj.enabled !== 'boolean') {
          return null;
        }
        return {
          enabled: obj.enabled,
          tier: obj.tier === '480ms' ? '480ms' : '160ms',
          dir: typeof obj.dir === 'string' ? obj.dir : ''
        };
      } finally {
        fs.closeSync(file.fd);
      }
    } catch (err) {
      return null;
    }
  }
}
