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
import { ImeShare } from '../inputmethod/model/ImeShare';
import { ImeTransfer } from '../inputmethod/model/ImeTransfer';
import { AssetRequest, AssetResult, AssetState, Native } from '../inputmethod/model/Native';
import { TransferCommandJson } from '../inputmethod/model/SettingsJson';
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
  /** 是否在输入法扩展进程里：主应用看不到扩展沙箱文件，只能按共享状态展示 */
  inExtension: boolean = true;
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

  /** 是否已装：扩展里看档位目录；主应用读扩展写进共享状态快照的 assets；当前是否启用看 ImePrefs */
  private refresh(): void {
    const other = this.tier === '160ms' ? '480ms' : '160ms';
    if (this.inExtension) {
      this.installed = this.status(this.tier);
      this.otherInstalled = this.status(other);
    } else {
      ImeTransfer.hydrateSettings();
      const state = ImeTransfer.readState();
      if (state !== null && state.assets !== undefined) {
        this.installed = false;
        this.otherInstalled = false;
        for (const item of state.assets) {
          if (item.key === `asr:${this.tier}`) {
            this.installed = item.installed;
          }
          if (item.key === `asr:${other}`) {
            this.otherInstalled = item.installed;
          }
        }
      } else {
        const ready = ImePrefs.voiceLocalReady();
        const activeTier = ImePrefs.voiceLocalTier();
        this.installed = ready && activeTier === this.tier;
        this.otherInstalled = ready && activeTier === other;
      }
    }
    this.active = this.installed && ImePrefs.voiceProvider() === 'local'
      && ImePrefs.voiceLocalTier() === this.tier;
  }

  private receivedText(): string {
    const mb = (n: number): string => (n / 1048576).toFixed(1);
    if (this.total > 0) {
      return `下载中 ${this.progress}% · ${mb(this.received)} / ${mb(this.total)} MB`;
    }
    return this.received > 0 ? `下载中 · 已收 ${mb(this.received)} MB` : '正在连接…';
  }

  /** 下载前确认，避免误触直接消耗流量；主应用还要先确认共享沙箱可用 */
  private confirmStart(): void {
    if (!this.inExtension && !ImeShare.isUsable()) {
      this.message = '共享沙箱不可用，主应用无法下载本地语音模型；请到输入法面板的「设置 → 语音识别」里下载';
      this.toast(this.message);
      return;
    }
    AlertDialog.show({
      title: '下载本地语音模型',
      message: `将联网下载本地语音模型（${this.tier}，${this.sizeText}），下载后自动启用本地识别。建议在 Wi-Fi 环境下下载，确定继续吗？`,
      primaryButton: {
        value: '取消',
        action: (): void => {
        }
      },
      secondaryButton: {
        value: '下载',
        action: (): void => {
          this.start();
        }
      }
    });
  }

  /** 点下载：先把界面切到下载中，再去干可能抛错的事 */
  private start(): void {
    if (this.busy) {
      return;
    }
    if (this.inExtension) {
      if (this.dataDir.length === 0 || this.tmpDir.length === 0) {
        this.message = '拿不到应用目录，下载不了';
        this.toast('拿不到应用目录');
        return;
      }
    } else if (!ImeShare.isUsable() || ImeShare.assetDir().length === 0) {
      this.message = '共享沙箱不可用，主应用无法下载本地语音模型；请到输入法面板的「设置 → 语音识别」里下载';
      this.toast(this.message);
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

  /** 主应用：轮询扩展安装结果；ok 成功 / failed 失败 / pending 扩展没在跑（已排队） */
  private async waitRemoteInstall(key: string): Promise<string> {
    const start = Date.now();
    let sawPending = false;
    while (Date.now() - start < 30000) {
      await new Promise<void>((resolve: () => void): void => {
        setTimeout((): void => {
          resolve();
        }, 250);
      });
      const state = ImeTransfer.readState();
      if (state !== null) {
        if (state.assetPending === key) {
          sawPending = true;
        }
        if (state.assets !== undefined) {
          for (const item of state.assets) {
            if (item.key === key && item.installed) {
              return 'ok';
            }
          }
        }
        if (sawPending && state.assetPending === '' && state.assetMessage !== undefined
          && state.assetMessage.indexOf('失败') >= 0) {
          this.message = state.assetMessage;
          return 'failed';
        }
      }
      if (!sawPending && Date.now() - start > 1500) {
        return 'pending';
      }
    }
    return sawPending ? 'failed' : 'pending';
  }

  /** 异步主体：按主源 / 备源顺序试，收完交内核校验安装；主应用交给扩展安装 */
  private async run(): Promise<void> {
    try {
      const targetDir = this.inExtension ? this.tmpDir : ImeShare.assetDir();
      try {
        await fileIo.mkdir(targetDir);
      } catch (err) {
        // 已存在
      }
      const target = `${targetDir}/${asrFileName(this.tier)}`;
      const urls = asrUrls(this.tier);
      for (const candidate of urls) {
        this.req?.destroy();
        this.req = http.createHttp();
        try {
          this.message = '正在连接…';
          await this.downloadOne(candidate, target);
          if (!this.inExtension) {
            const cmd: TransferCommandJson = {
              id: Date.now(),
              op: 'installAsset',
              target: 'asr',
              tier: this.tier,
              paths: [target],
              sha256: asrSha(this.tier)
            };
            if (!ImeTransfer.sendCommand(cmd)) {
              this.message = '共享目录不可用，无法提交安装';
              this.toast(this.message);
              return;
            }
            this.message = '已下载，正在安装…';
            const outcome = await this.waitRemoteInstall(`asr:${this.tier}`);
            if (outcome === 'ok') {
              try {
                fileIo.unlinkSync(target);
              } catch (err) {
                // 已由扩展删除
              }
              ImeTransfer.hydrateSettings();
              this.message = '模型已装好，已启用本地识别';
              this.toast('模型已装好，已启用本地识别');
              this.refresh();
              this.onChanged();
            } else if (outcome === 'failed') {
              try {
                fileIo.unlinkSync(target);
              } catch (err) {
                // 已由扩展删除
              }
              this.toast(this.message.length > 0 ? this.message : '安装失败');
            } else {
              this.message = '已下载，打开一次输入法后自动安装';
              this.toast(this.message);
            }
            return;
          }
          const req: AssetRequest = {
            op: 'install', kind: 'asr', data_dir: this.dataDir,
            src: target, tier: this.tier, sha256: asrSha(this.tier)
          };
          this.message = '正在校验并解包…';
          const res: AssetResult = await installAssetAsync(req);
          try {
            fileIo.unlinkSync(target);
          } catch (err) {
            // 下载临时文件已删或删不掉
          }
          if (res.ok) {
            ImePrefs.setVoiceLocalTier(this.tier);
            ImePrefs.setVoiceLocalDir(`${this.dataDir}/models/asr/${this.tier}`);
            ImePrefs.setVoiceLocalReady(true);
            ImePrefs.setVoiceProvider('local');
            LocalVoiceStateFile.write(ImeShare.stateDir(this.dataDir), {
              enabled: true, tier: this.tier, dir: `${this.dataDir}/models/asr/${this.tier}`
            });
            this.message = res.message;
            this.toast('模型已装好，已启用本地识别');
            await ImeSession.applyVoice();
            this.refresh();
            this.onChanged();
          } else {
            this.message = `安装失败：${res.message}`;
            this.toast(`安装失败：${res.message}`);
          }
          return;
        } catch (err) {
          try {
            fileIo.unlinkSync(target);
          } catch (unlinkErr) {
            // 没下完的临时文件删不掉不影响下次重下
          }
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
    // 主应用不持有模型文件：沿用扩展安装时写入的绝对路径，不能用主应用自己的 dataDir 覆盖
    const dir = this.inExtension ? `${this.dataDir}/models/asr/${this.tier}` : ImePrefs.voiceLocalDir();
    ImePrefs.setVoiceLocalTier(this.tier);
    if (dir.length > 0) {
      ImePrefs.setVoiceLocalDir(dir);
    }
    ImePrefs.setVoiceLocalReady(true);
    ImePrefs.setVoiceProvider('local');
    LocalVoiceStateFile.write(ImeShare.stateDir(this.dataDir), {
      enabled: true, tier: this.tier, dir: dir
    });
    this.message = '已启用本地识别';
    await ImeSession.applyVoice();
    this.refresh();
    this.onChanged();
  }

  /** 删除前确认，并提醒先到主应用备份到本地 */
  private confirmRemove(): void {
    if (!this.inExtension && !ImeShare.isUsable()) {
      this.message = '共享沙箱不可用，主应用无法删除本地语音模型；请到输入法面板的「设置 → 语音识别」里删除';
      this.toast(this.message);
      return;
    }
    AlertDialog.show({
      title: '删除本地语音模型',
      message: '删除后需要重新下载才能恢复。建议先到主应用「设置 → 数据」里备份到本地（完整备份或对应备份），再删除。确定要删除吗？',
      primaryButton: {
        value: '取消',
        action: (): void => {
        }
      },
      secondaryButton: {
        value: '删除',
        action: (): void => {
          this.remove();
        }
      }
    });
  }

  private async remove(): Promise<void> {
    if (this.busy || !this.installed) {
      return;
    }
    if (!this.inExtension) {
      if (!ImeShare.isUsable()) {
        this.message = '共享沙箱不可用，主应用无法删除本地语音模型；请到输入法面板的「设置 → 语音识别」里删除';
        this.toast(this.message);
        return;
      }
      const cmd: TransferCommandJson = {
        id: Date.now(),
        op: 'removeAsset',
        target: 'asr',
        tier: this.tier
      };
      if (!ImeTransfer.sendCommand(cmd)) {
        this.message = '共享目录不可用，无法删除';
        this.toast(this.message);
        return;
      }
      await new Promise<void>((resolve: () => void): void => {
        setTimeout((): void => {
          resolve();
        }, 1200);
      });
      ImeTransfer.hydrateSettings();
      this.refresh();
      this.message = this.installed ? '已提交删除，打开一次输入法后生效' : '已删除模型';
      this.toast(this.message);
      this.onChanged();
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
    LocalVoiceStateFile.write(ImeShare.stateDir(this.dataDir), {
      enabled: ImePrefs.voiceProvider() === 'local' && ImePrefs.voiceLocalReady(),
      tier: ImePrefs.voiceLocalTier(),
      dir: ImePrefs.voiceLocalDir()
    });
    this.message = '已删除模型';
    await ImeSession.applyVoice();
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
        if (!this.inExtension) {
          Text('主应用下载后交给输入法扩展安装；扩展没运行时打开一次键盘后自动完成')
            .fontSize(12)
            .fontColor($r('app.color.set_faint'))
            .width('100%')
        }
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
            Text('删除').fontSize(14).fontColor($r('app.color.set_danger'))
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .backgroundColor($r('app.color.set_fresh_soft')).borderRadius(8)
              .onClick((): void => {
                this.confirmRemove();
              })
          } else if (this.otherInstalled) {
            Text('先删除已装的模型').fontSize(13).fontColor($r('app.color.set_sub'))
          } else {
            Text('下载').fontSize(14).fontColor($r('app.color.set_brand'))
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .backgroundColor($r('app.color.set_brand_soft')).borderRadius(8)
              .onClick((): void => {
                this.confirmStart();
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
