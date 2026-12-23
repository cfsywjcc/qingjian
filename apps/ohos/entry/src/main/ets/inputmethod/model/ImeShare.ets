/**
 * 主应用与输入法扩展之间经共享沙箱（dataGroupIds）传数据（M5）：
 * 词库导入（主应用选文件拷进 incoming/，扩展下次启动导入）。共享沙箱没批下来
 * （getGroupDir 拒绝）时一切降级：导入在设置页提示不可用，输入法照常用。
 *
 * `getGroupDir` 是异步接口，而各处都要同步拿路径：进程里在 onCreate 先 initAsync 探测一次，
 * 之后 `groupDir()` 读缓存；没探测或探测失败都是 ''（按没共享沙箱处理）。
 */
import { Context } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';

/** 与 module.json5 的 dataGroupIds 一致；AGC 签名用申请到的值，开源鸿蒙自定义签名用 qingjian。
 *  运行时按顺序探测，谁被当前签名 profile 授权就用谁；都不可用时退回本沙箱。 */
const DATA_GROUP_IDS: string[] = ['group.1516753898738609178', 'qingjian'];

export class ImeShare {
  private static dir: string = '';
  private static workRoot: string = '';
  /** 探测是否已经结束（不管共享目录是否可用）；主应用页面靠它决定何时读快照 */
  private static probed: boolean = false;
  /** 进程内只探测一次：EntryAbility 与页面同时调 init 时复用同一个 Promise */
  private static pending: Promise<void> | null = null;

  /** onCreate 里调一次（异步探测共享沙箱）：拿到目录后再试写一次探针，确认真的可读写 */
  public static init(context: Context): Promise<void> {
    if (ImeShare.pending === null) {
      ImeShare.pending = ImeShare.probeGroup(context);
    }
    return ImeShare.pending;
  }

  private static async probeGroup(context: Context): Promise<void> {
    ImeShare.workRoot = context.filesDir;
    ImeShare.dir = '';
    ImeShare.probed = true;
    for (const groupId of DATA_GROUP_IDS) {
      try {
        const dir = await context.getGroupDir(groupId);
        if (dir !== undefined && dir !== null && dir.length > 0 && ImeShare.probe(dir)) {
          ImeShare.dir = dir;
          return;
        }
      } catch (err) {
        // 当前签名 profile 没授权这个 data-group-id，继续试下一个
      }
    }
    ImeShare.dir = '';
  }

  /** 共享目录探测是否已经结束 */
  public static ready(): boolean {
    return ImeShare.probed;
  }

  /** 试写一次探针文件，确认共享目录不是只返回了路径却写不进去 */
  private static probe(dir: string): boolean {
    const path = `${dir}/.qingjian_probe`;
    try {
      const file = fileIo.openSync(path,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(file.fd, 'ok');
      } finally {
        fileIo.closeSync(file);
      }
      fileIo.unlinkSync(path);
      return true;
    } catch (err) {
      return false;
    }
  }

  /** 共享沙箱目录；没批下来、探测失败或还没探测都是 '' */
  public static groupDir(context?: Context): string {
    return ImeShare.dir;
  }

  /** 共享沙箱是否可用：主应用下载资源、导入词库前都要先过这一关 */
  public static isUsable(): boolean {
    return ImeShare.dir !== '';
  }

  /** 跨进程状态文件目录（只放配置/状态小文件，模型文件仍留在各自沙箱）：共享沙箱可用时用它，否则退回 fallback */
  public static stateDir(fallback: string): string {
    return ImeShare.dir !== '' ? `${ImeShare.dir}/state` : fallback;
  }

  /** 待导入词库的暂存目录（主应用写，扩展读） */
  public static incomingDir(context?: Context): string {
    const dir = ImeShare.dir;
    return dir === '' ? '' : `${dir}/incoming`;
  }

  /** 导入请求清单（主应用写请求，扩展写结果） */
  public static manifestPath(context?: Context): string {
    const dir = ImeShare.dir;
    return dir === '' ? '' : `${dir}/manifest.json`;
  }

  /** 主应用写给扩展的请求（设置补丁 + 命令队列） */
  public static outboxPath(): string {
    const dir = ImeShare.dir;
    return dir === '' ? '' : `${dir}/main-to-ime.json`;
  }

  /** 扩展写给主应用的状态快照与命令结果 */
  public static inboxPath(): string {
    const dir = ImeShare.dir;
    return dir === '' ? '' : `${dir}/ime-to-main.json`;
  }

  /** 导出文件中转目录：扩展写入，主应用复制到用户选的目录 */
  public static exportDir(): string {
    const dir = ImeShare.dir;
    return dir === '' ? '' : `${dir}/export`;
  }

  /** 备份包中转目录：扩展生成 zip，主应用复制到用户选的目录 */
  public static backupDir(): string {
    const dir = ImeShare.dir;
    return dir === '' ? '' : `${dir}/backup`;
  }

  /** 待恢复文件暂存目录：主应用写入，扩展读取并恢复 */
  public static restoreDir(): string {
    const dir = ImeShare.dir;
    return dir === '' ? '' : `${dir}/restore`;
  }

  /** 按需资源下载暂存目录：主应用下载后放这里，扩展消费 installAsset 命令校验并安装到扩展 dataDir */
  public static assetDir(): string {
    const dir = ImeShare.dir;
    return dir === '' ? '' : `${dir}/assets`;
  }

  /** 本进程的 filesDir（扩展里当备份/恢复的临时工作目录） */
  public static workDir(): string {
    return ImeShare.workRoot;
  }
}
