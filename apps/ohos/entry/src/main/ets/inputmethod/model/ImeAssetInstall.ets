/**
 * 扩展进程里异步执行按需资源的校验 / 解压 / 安装（Native.assetInstallAsync + 轮询）。
 * 主应用只负责把下载好的文件放进共享目录 assets/ 并发 installAsset 命令；真正的安装由扩展做，
 * 大模型解包不堵扩展主线程。
 */
import { AssetRequest, AssetResult, Native } from './Native';

export class ImeAssetInstall {
  public static start(request: AssetRequest, onDone: (result: AssetResult) => void): void {
    ImeAssetInstall.run(request, onDone);
  }

  private static async run(request: AssetRequest, onDone: (result: AssetResult) => void): Promise<void> {
    try {
      const job = Native.assetInstallAsync(request);
      if (job <= 0) {
        onDone({ ok: false, message: '安装任务没起来' });
        return;
      }
      while (true) {
        await new Promise<void>((resolve: () => void): void => {
          setTimeout((): void => {
            resolve();
          }, 200);
        });
        const result = Native.assetInstallPoll(job);
        if (result !== null) {
          onDone(result);
          return;
        }
      }
    } catch (err) {
      onDone({ ok: false, message: String(err) });
    }
  }
}
