/**
 * 在后台线程跑内核的资源安装（qj_asset_install_async + 轮询）：语音模型解包 134 MB tar.bz2 要十几秒，
 * 同步调会卡死 ArkTS 主线程并触发系统 APP_FREEZE。这里每 150 ms 查一次，装完返回结果。
 */
import { AssetRequest, AssetResult, Native } from '../inputmethod/model/Native';

export async function installAssetAsync(request: AssetRequest): Promise<AssetResult> {
  const job = Native.assetInstallAsync(request);
  if (job <= 0) {
    return { ok: false, message: '安装任务没起来' };
  }
  while (true) {
    await new Promise<void>((resolve: () => void): void => {
      setTimeout((): void => {
        resolve();
      }, 150);
    });
    const result = Native.assetInstallPoll(job);
    if (result !== null) {
      return result;
    }
  }
}
