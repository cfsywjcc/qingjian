/**
 * 语音识别设置页的「本地模型」两档卡片（A11，设计见 docs/design/harmony-local-asr.md）。
 * 每张卡片自己持状态、自己下载：http.requestInStream 落盘到 tmpDir → Native.asset({op:'install', kind:'asr'})
 * 交 Rust 验 SHA-256 + 解包到 dataDir/models/asr/<档位>/；装好自动把识别方式切成 local 并重装引擎。
 * 两个档位只装一个（另一档已装时显示「先删除已装的模型」），大小与校验值来自 AssetSources。
 * 状态为什么在卡片自己身上：SetGroup 的 BuilderParam 插槽不会随父组件重建重跑，父组件推状态这条路走不通。
 */
import http from '@ohos.net.http';
import { fileIo } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { ImeSession } from '../inputmethod/model/ImeSession';
import { AssetRequest, AssetResult, AssetState, Native } from '../inputmethod/model/Native';
import { asrFileName, asrSha, asrUrls } from './AssetSources';
import { installAssetAsync } from './AssetInstall';
import { LocalVoiceStateFile } from '../inputmethod/model/LocalVoiceState';

/** 安装后占用的磁盘（解包五个运行文件，实测约 172 MB） */
export const ASR_INSTALLED_TEXT: string = '约 172 MB';

@Component
export struct AsrModelCard {
  /** 160ms / 480ms */
  tier: string = '160ms';
  title: string = '';
  desc: string = '';
  /** 压缩包大小（显示用） */
  sizeText: string = '约 128 MB';
  dataDir: string = '';
  tmpDir: string = '';
  /** 父页在任一卡片状态变化后自增，两档卡片据此互相同步「另一档已装」 */
  @Prop @Watch('onTick') tick: number = 0;
  /** 下载 / 删除 / 启用后通知父页刷新（父页用来更新 tick 与提示） */
  onChanged: () => void = (): void => {
  };

  @State installed: boolean = false;
  @State otherInstalled: boolean = false;
  @State active: boolean = false;
  @State busy: boolean = false;
  @State progress: number = 0;
  @State received: number = 0;
  @State total: number = 0;
  @State message: string = '';

  private req: http.HttpRequest | null = null;
  /** 当前这次下载的取消入口（取消时调，让 await 的 Promise 立刻落地） */
  private cancelCurrent: (() => void) | null = null;

  aboutToAppear(): void {
    this.refresh();
  }

  aboutToDisappear(): void {
    this.cancelCurrent?.();
    this.req?.destroy();
    this.req = null;
  }

  onTick(): void {
    this.refresh();
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (err) {
      // 面板没挂好时提示失败不影响主流程
    }
  }

  private status(tier: string): boolean {
    if (this.dataDir.length === 0) {
      return false;
    }
    const req: AssetRequest = { op: 'status', kind: 'asr', data_dir: this.dataDir, tier: tier };
    const res = Native.asset(req);
    const state = res.state as AssetState | undefined;
    return state?.installed ?? false;
  }

  /** 是否已装：自己看档位目录，另一档看「已装」来禁止同时装两份；当前是否启用看 ImePrefs */
  private refresh(): void {
    this.installed = this.status(this.tier);
    this.otherInstalled = this.status(this.tier === '160ms' ? '480ms' : '160ms');
    this.active = this.installed && ImePrefs.voiceProvider() === 'local'
      && ImePrefs.voiceLocalReady() && ImePrefs.voiceLocalTier() === this.tier;
  }

  private receivedText(): string {
    const mb = (n: number): string => (n / 1048576).toFixed(1);
    if (this.total > 0) {
      return `下载中 ${this.progress}% · ${mb(this.received)} / ${mb(this.total)} MB`;
    }
    return this.received > 0 ? `下载中 · 已收 ${mb(this.received)} MB` : '正在连接…';
  }

  /** 点下载：先把界面切到下载中，再去干可能抛错的事 */
  private start(): void {
    if (this.busy) {
      return;
    }
    if (this.dataDir.length === 0 || this.tmpDir.length === 0) {
      this.message = '拿不到应用目录，下载不了';
      this.toast('拿不到应用目录');
      return;
    }
    if (this.installed || this.otherInstalled) {
      return;
    }
    this.busy = true;
    this.progress = 0;
    this.received = 0;
    this.total = 0;
    this.message = '正在连接…';
    this.run();
  }

  /** 异步主体：按主源 / 备源顺序试，收完交内核校验安装；装好自动启用本地识别 */
  private async run(): Promise<void> {
    try {
      try {
        await fileIo.mkdir(this.tmpDir);
      } catch (err) {
        // 已存在
      }
      const target = `${this.tmpDir}/${asrFileName(this.tier)}`;
      const urls = asrUrls(this.tier);
      for (const candidate of urls) {
        this.req?.destroy();
        this.req = http.createHttp();
        try {
          this.message = '正在连接…';
          await this.downloadOne(candidate, target);
          const req: AssetRequest = {
            op: 'install', kind: 'asr', data_dir: this.dataDir,
            src: target, tier: this.tier, sha256: asrSha(this.tier)
          };
          this.message = '正在校验并解包…';
          const res: AssetResult = await installAssetAsync(req);
          if (res.ok) {
            ImePrefs.setVoiceLocalTier(this.tier);
            ImePrefs.setVoiceLocalDir(`${this.dataDir}/models/asr/${this.tier}`);
            ImePrefs.setVoiceLocalReady(true);
            ImePrefs.setVoiceProvider('local');
            LocalVoiceStateFile.write(this.dataDir, {
              enabled: true, tier: this.tier, dir: `${this.dataDir}/models/asr/${this.tier}`
            });
            this.message = res.message;
            this.toast('模型已装好，已启用本地识别');
            await ImeSession.applyCloudVoice();
            this.refresh();
            this.onChanged();
          } else {
            this.message = `安装失败：${res.message}`;
            this.toast(`安装失败：${res.message}`);
          }
          return;
        } catch (err) {
          this.req?.destroy();
          this.req = null;
          const text = String(err);
          const cancelled = text.indexOf('已取消') >= 0;
          this.message = cancelled ? '已取消' : `下载失败：${text}`;
          if (!cancelled) {
            this.toast(`下载失败：${text}`);
          }
        }
      }
    } catch (err) {
      this.message = `下载失败：${String(err)}`;
      this.toast(`下载失败：${String(err)}`);
    } finally {
      this.busy = false;
      this.progress = 0;
      this.cancelCurrent = null;
    }
  }

  /** 单地址流式下载（requestInStream 才能收 >50MB 的文件，边收边写） */
  private downloadOne(url: string, target: string): Promise<void> {
    return new Promise<void>((resolve, reject): void => {
      const request = this.req;
      if (request === null) {
        reject(new Error('没有下载对象'));
        return;
      }
      let fd = -1;
      let httpCode = 0;
      let settled = false;
      let shown = -1;
      const fail = (message: string): void => {
        if (settled) {
          return;
        }
        settled = true;
        if (fd >= 0) {
          fileIo.closeSync(fd);
        }
        reject(new Error(message));
      };
      this.cancelCurrent = (): void => fail('已取消');
      try {
        request.on('dataReceiveProgress', (p: http.DataReceiveProgressInfo): void => {
          this.received = p.receiveSize;
          this.total = p.totalSize;
          if (p.totalSize > 0) {
            const next = Math.round(p.receiveSize * 100 / p.totalSize);
            if (next !== shown) {
              shown = next;
              this.progress = next;
            }
          }
        });
        request.on('dataReceive', (chunk: ArrayBuffer): void => {
          if (fd < 0) {
            try {
              fd = fileIo.openSync(target, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC).fd;
            } catch (err) {
              fail(`建下载文件失败：${String(err)}`);
              return;
            }
          }
          try {
            fileIo.writeSync(fd, chunk);
          } catch (err) {
            fail(`写下载文件失败：${String(err)}`);
          }
        });
        request.on('dataEnd', (): void => {
          if (fd >= 0) {
            fileIo.closeSync(fd);
            fd = -1;
          }
          if (settled) {
            return;
          }
          settled = true;
          this.cancelCurrent = null;
          if (httpCode !== 0 && httpCode !== 200) {
            reject(new Error(`HTTP ${httpCode}`));
            return;
          }
          resolve();
        });
      } catch (err) {
        fail(`注册下载回调失败：${String(err)}`);
        return;
      }
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        connectTimeout: 15000,
        readTimeout: 0
      };
      request.requestInStream(url, options, (err: BusinessError, code: number): void => {
        if (err !== undefined && err !== null) {
          fail(err.message);
          return;
        }
        httpCode = code;
        if (code !== 0 && code !== 200) {
          fail(`HTTP ${code}`);
        }
      });
    });
  }

  private cancel(): void {
    this.cancelCurrent?.();
    this.cancelCurrent = null;
    this.req?.destroy();
    this.req = null;
    this.busy = false;
    this.progress = 0;
    this.message = '已取消';
  }

  private async enable(): Promise<void> {
    if (this.busy || !this.installed) {
      return;
    }
    ImePrefs.setVoiceLocalTier(this.tier);
    ImePrefs.setVoiceLocalDir(`${this.dataDir}/models/asr/${this.tier}`);
    ImePrefs.setVoiceLocalReady(true);
    ImePrefs.setVoiceProvider('local');
    LocalVoiceStateFile.write(this.dataDir, {
      enabled: true, tier: this.tier, dir: `${this.dataDir}/models/asr/${this.tier}`
    });
    this.message = '已启用本地识别';
    await ImeSession.applyCloudVoice();
    this.refresh();
    this.onChanged();
  }

  private async remove(): Promise<void> {
    if (this.busy || !this.installed) {
      return;
    }
    const req: AssetRequest = { op: 'remove', kind: 'asr', data_dir: this.dataDir, tier: this.tier };
    const res: AssetResult = Native.asset(req);
    if (!res.ok) {
      this.message = `删除失败：${res.message}`;
      return;
    }
    if (ImePrefs.voiceLocalTier() === this.tier) {
      ImePrefs.setVoiceLocalReady(false);
    }
    LocalVoiceStateFile.write(this.dataDir, {
      enabled: ImePrefs.voiceProvider() === 'local' && ImePrefs.voiceLocalReady(),
      tier: ImePrefs.voiceLocalTier(),
      dir: ImePrefs.voiceLocalDir()
    });
    this.message = '已删除模型';
    await ImeSession.applyCloudVoice();
    this.refresh();
    this.onChanged();
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text(this.installed ? '●' : '○')
          .fontSize(14)
          .fontColor(this.active ? $r('app.color.set_brand') : $r('app.color.set_faint'))
        Text(this.title)
          .fontSize(16)
          .fontColor($r('app.color.set_text'))
        Blank()
        if (this.active) {
          Text('使用中')
            .fontSize(12)
            .fontColor($r('app.color.set_brand'))
        } else if (this.installed) {
          Text('已安装')
            .fontSize(12)
            .fontColor($r('app.color.set_fresh'))
        }
      }
      .width('100%')

      Text(this.desc)
        .fontSize(13)
        .fontColor($r('app.color.set_sub'))
        .width('100%')

      if (!this.installed) {
        Text(`下载 ${this.sizeText} · 解开后 ${ASR_INSTALLED_TEXT} · 文件 ${asrFileName(this.tier)}`)
          .fontSize(12)
          .fontColor($r('app.color.set_faint'))
          .width('100%')
      }

      if (this.busy) {
        Progress({ value: this.progress, total: 100 })
          .width('100%').height(6).color($r('app.color.set_brand'))
        Row({ space: 8 }) {
          Text(this.receivedText()).fontSize(13).fontColor($r('app.color.set_brand'))
          Blank()
          Text('取消').fontSize(14).fontColor($r('app.color.set_fresh'))
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .onClick((): void => {
              this.cancel();
            })
        }
        .width('100%')
      } else {
        Row({ space: 10 }) {
          if (this.installed) {
            if (!this.active) {
              Text('启用').fontSize(14).fontColor($r('app.color.set_brand'))
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .backgroundColor($r('app.color.set_brand_soft')).borderRadius(8)
                .onClick((): void => {
                  this.enable();
                })
            }
            Text('删除').fontSize(14).fontColor($r('app.color.set_fresh'))
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .backgroundColor($r('app.color.set_fresh_soft')).borderRadius(8)
              .onClick((): void => {
                this.remove();
              })
          } else if (this.otherInstalled) {
            Text('先删除已装的模型').fontSize(13).fontColor($r('app.color.set_sub'))
          } else {
            Text('下载').fontSize(14).fontColor($r('app.color.set_brand'))
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .backgroundColor($r('app.color.set_brand_soft')).borderRadius(8)
              .onClick((): void => {
                this.start();
              })
          }
        }
        .width('100%')
      }

      if (this.message.length > 0) {
        Text(this.message)
          .fontSize(12)
          .fontColor($r('app.color.set_sub'))
          .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .alignItems(HorizontalAlign.Start)
  }
}
