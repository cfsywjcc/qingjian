/**
 * 资源下载页（扩展端 + 主应用共用）：不随包的三样大文件（扩展词库 / 语言模型 / 语音模型）按需下载。
 * 每份资源：一键下载（主源不通换备源）、进度与取消、装好显示删除；自定义链接用输入框 + 系统安全粘贴按钮。
 * 每份写清要下载的文件名、大小与 SHA-256，链接失效时用户能照名字自己找。
 *
 * 下载走系统 http 流式落盘，收完把本地路径交给内核 qj_asset 校验 SHA-256 + 解压 + 落盘到 data_dir；
 * 校验不过不会覆盖已装资源。
 *
 * 状态为什么全放在卡片自己身上（三轮踩坑的结论，别改回去）：
 * `SetGroup` 的 `@BuilderParam` 插槽只在**创建时**渲染一次，父组件重建不会重新执行插槽内容；
 * `ForEach` 在 key 不变时同样不会重跑 item 生成器。所以「父组件改数据 → 子组件刷新」这条路在本工程走不通
 * （表现：点按钮没反应、进度条不出来、档位切不了）。现在卡片自己持 `@State`、自己下载、自己刷新，
 * 不依赖任何父级推送，也不用 @ObjectLink。
 */
import http from '@ohos.net.http';
import { fileIo } from '@kit.CoreFileKit';
import { pasteboard, BusinessError } from '@kit.BasicServicesKit';
import { ImeEngine } from '../inputmethod/model/ImeEngine';
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { ImeSession } from '../inputmethod/model/ImeSession';
import { ImeShare } from '../inputmethod/model/ImeShare';
import { ImeState } from '../inputmethod/model/ImeState';
import { ImeTransfer } from '../inputmethod/model/ImeTransfer';
import { LocalVoiceStateFile } from '../inputmethod/model/LocalVoiceState';
import { AssetRequest, AssetResult, AssetState, Native } from '../inputmethod/model/Native';
import { TransferCommandJson } from '../inputmethod/model/SettingsJson';
import { ASSET_SOURCES, AssetSource, asrSha, asrUrl, asrUrls } from './AssetSources';
import { installAssetAsync } from './AssetInstall';
import { SetChip, SetFoot, SetGroup, SetGroupTitle } from './SettingsUI';

/** 单份资源卡片：自己的状态自己管，下载也自己跑 */
@Component
struct AssetCard {
  /** 资源定义与落盘目录（创建时给一次，之后不变） */
  source: AssetSource = ASSET_SOURCES[0];
  dataDir: string = '';
  tmpDir: string = '';

  @State installed: boolean = false;
  @State busy: boolean = false;
  @State progress: number = 0;
  @State received: number = 0;
  @State total: number = 0;
  @State message: string = '';
  @State customOpen: boolean = false;
  @State customUrl: string = '';
  @State tier: string = '';

  private url: string = '';
  private req: http.HttpRequest | null = null;
  /** 当前这次下载的中断入口（取消时调，让 await 的 Promise 立刻落地） */
  private cancelCurrent: (() => void) | null = null;
  /** 是否在输入法扩展进程里：主应用经共享目录把下载文件交给扩展安装 */
  private inExtension: boolean = false;

  aboutToAppear(): void {
    this.inExtension = ImeEngine.extension;
    if (!this.inExtension) {
      ImeTransfer.hydrateSettings();
    }
    const tiers: string[] | undefined = this.source.tiers;
    this.tier = tiers !== undefined && tiers.length > 0 ? tiers[0] : '';
    this.url = this.source.urls.length > 0 ? this.source.urls[0] : '';
    if (this.source.kind === 'asr') {
      // 重进页面时沿用当前档位，避免装好的 480ms 因默认回 160ms 看起来像「没了」
      const saved = ImePrefs.voiceLocalTier();
      if (tiers !== undefined && tiers.indexOf(saved) >= 0) {
        this.tier = saved;
      }
      this.url = asrUrls(this.tier)[0];
    }
    this.refresh();
  }

  aboutToDisappear(): void {
    this.cancelCurrent?.();
    this.req?.destroy();
    this.req = null;
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (err) {
      // 面板没挂好时提示失败不影响别的
    }
  }

  /** 落盘文件名：语音模型按档位拼，其余从 URL 取 */
  private fileName(): string {
    if (this.source.kind === 'asr') {
      return `sherpa-onnx-x-asr-${this.tier}-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05.tar.bz2`;
    }
    if (this.url.length === 0) {
      return 'download.bin';
    }
    const bare = this.url.split('?')[0];
    return bare.substring(bare.lastIndexOf('/') + 1);
  }

  /** 期望 SHA-256：语音模型按档位取 */
  private sha256(): string {
    return this.source.kind === 'asr' ? asrSha(this.tier) : this.source.sha256;
  }

  /** 下载中的一行话：还没收到响应头时不装死，明确说「正在连接」 */
  private receivedText(): string {
    const mb = (n: number): string => (n / 1048576).toFixed(1);
    if (this.total > 0) {
      return `下载中 ${this.progress}% · ${mb(this.received)} / ${mb(this.total)} MB`;
    }
    return this.received > 0 ? `下载中 · 已收 ${mb(this.received)} MB` : '正在连接…';
  }

  private assetKey(): string {
    return this.tier.length > 0 ? `${this.source.kind}:${this.tier}` : this.source.kind;
  }

  /** 是否已装上：扩展里查内核；主应用读扩展写来的状态快照 */
  private refresh(): void {
    if (this.inExtension) {
      if (this.dataDir.length === 0) {
        return;
      }
      const req: AssetRequest = { op: 'status', kind: this.source.kind, data_dir: this.dataDir, tier: this.tier };
      const res = Native.asset(req);
      const state = res.state as AssetState | undefined;
      this.installed = state?.installed ?? false;
      return;
    }
    const state = ImeTransfer.readState();
    this.installed = false;
    if (state !== null && state.assets !== undefined) {
      const key = this.assetKey();
      for (const item of state.assets) {
        if (item.key === key) {
          this.installed = item.installed;
        }
      }
    }
  }

  /** 主应用：轮询扩展的安装结果；ok 成功 / failed 失败 / pending 扩展没在跑（已排队） */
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

  /** 下载前确认，避免误触直接消耗流量；主应用还要先确认共享沙箱可用 */
  private confirmStart(url: string): void {
    if (!this.inExtension && !ImeShare.isUsable()) {
      this.message = '共享沙箱不可用，主应用无法下载资源；请到输入法面板的「设置 → 资源下载」里下载';
      this.toast(this.message);
      return;
    }
    const from = url.length > 0 ? url : this.url;
    if (from.length === 0) {
      this.start(url);
      return;
    }
    const size = this.source.bytes > 0
      ? `约 ${(this.source.bytes / 1048576).toFixed(1)} MB`
      : this.source.installed;
    AlertDialog.show({
      title: `下载${this.source.name}`,
      message: `将联网下载${this.source.name}（${size}）。建议在 Wi-Fi 环境下下载，确定继续吗？`,
      primaryButton: {
        value: '取消',
        action: (): void => {
        }
      },
      secondaryButton: {
        value: '下载',
        action: (): void => {
          this.start(url);
        }
      }
    });
  }

  /** 点一键下载：先把「开始了」画出来，再干可能抛错的事 */
  private start(url: string): void {
    if (this.busy) {
      return;
    }
    const from = url.length > 0 ? url : this.url;
    if (from.length === 0) {
      this.message = '没有可用的下载地址';
      return;
    }
    if (this.inExtension) {
      if (this.dataDir.length === 0 || this.tmpDir.length === 0) {
        this.message = '拿不到应用目录，下载不了';
        this.toast('拿不到应用目录');
        return;
      }
    } else if (!ImeShare.isUsable() || ImeShare.assetDir().length === 0) {
      this.message = '共享沙箱不可用，主应用无法下载资源；请到输入法面板的「设置 → 资源下载」里下载';
      this.toast(this.message);
      return;
    }
    this.busy = true;
    this.progress = 0;
    this.received = 0;
    this.total = 0;
    this.message = '正在连接…';
    this.run(from);
  }

  /** 异步主体：失败自动换备源，收完交内核安装；主应用交给扩展安装 */
  private async run(firstUrl: string): Promise<void> {
    try {
      const targetDir = this.inExtension ? this.tmpDir : ImeShare.assetDir();
      try {
        await fileIo.mkdir(targetDir);
      } catch (err) {
        // 已存在
      }
      const target = `${targetDir}/${this.fileName()}`;
      const urls = this.source.kind === 'asr'
        ? asrUrls(this.tier)
        : [firstUrl].concat(this.source.urls.filter((u: string): boolean => u !== firstUrl));
      this.req?.destroy();
      this.req = http.createHttp();
      for (const candidate of urls) {
        try {
          this.message = '正在连接…';
          await this.downloadOne(candidate, target);
          if (!this.inExtension) {
            const cmd: TransferCommandJson = {
              id: Date.now(),
              op: 'installAsset',
              target: this.source.kind,
              tier: this.tier,
              paths: [target],
              sha256: this.sha256()
            };
            if (!ImeTransfer.sendCommand(cmd)) {
              this.message = '共享目录不可用，无法提交安装';
              this.toast(this.message);
              return;
            }
            this.message = '已下载，正在安装…';
            const outcome = await this.waitRemoteInstall(this.assetKey());
            if (outcome === 'ok') {
              try {
                fileIo.unlinkSync(target);
              } catch (err) {
                // 已由扩展删除
              }
              ImeTransfer.hydrateSettings();
              this.message = '已安装';
              this.toast('安装完成');
              this.refresh();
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
            op: 'install', kind: this.source.kind, data_dir: this.dataDir,
            src: target, tier: this.tier, sha256: this.sha256()
          };
          this.message = '正在校验并解包…';
          const res: AssetResult = this.source.kind === 'asr' ? await installAssetAsync(req) : Native.asset(req);
          try {
            fileIo.unlinkSync(target);
          } catch (err) {
            // 下载临时文件已删或删不掉
          }
          this.message = res.ok ? res.message : `安装失败：${res.message}`;
          if (res.ok) {
            if (this.source.kind === 'asr') {
              // 语音模型装好后同步配置（共享沙箱下主应用与输入法扩展都能读到）
              const dir = `${this.dataDir}/models/asr/${this.tier}`;
              ImePrefs.setVoiceLocalTier(this.tier);
              ImePrefs.setVoiceLocalDir(dir);
              ImePrefs.setVoiceLocalReady(true);
              ImePrefs.setVoiceProvider('local');
              LocalVoiceStateFile.write(ImeShare.stateDir(this.dataDir), {
                enabled: true, tier: this.tier, dir: dir
              });
              await ImeSession.applyVoice();
            }
            this.toast(res.message);
            this.refresh();
          } else {
            this.toast(`安装失败：${res.message}`);
          }
          return;
        } catch (err) {
          try {
            fileIo.unlinkSync(target);
          } catch (unlinkErr) {
            // 没下完的临时文件删不掉不影响下次重下
          }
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
      // 取消按钮调这个：立刻让 Promise 落地，别让 run() 一直悬在 await 上
      this.cancelCurrent = (): void => fail('已取消');
      try {
        request.on('dataReceiveProgress', (p: http.DataReceiveProgressInfo): void => {
          this.received = p.receiveSize;
          this.total = p.totalSize;
          // 每变 1% 才刷一次，别让高频回调把界面刷上百遍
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
        // 非 200（404 / 被拦 / 跳转失败）不会有数据，dataEnd 也可能不来，这里直接判死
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

  /** 删除前确认，并提醒先到主应用备份到本地 */
  private confirmRemove(): void {
    if (!this.inExtension && !ImeShare.isUsable()) {
      this.message = '共享沙箱不可用，主应用无法删除资源；请到输入法面板的「设置 → 资源下载」里删除';
      this.toast(this.message);
      return;
    }
    AlertDialog.show({
      title: '删除下载的资源',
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
    if (!this.inExtension) {
      if (!ImeShare.isUsable()) {
        this.message = '共享沙箱不可用，主应用无法删除资源；请到输入法面板的「设置 → 资源下载」里删除';
        this.toast(this.message);
        return;
      }
      const cmd: TransferCommandJson = {
        id: Date.now(),
        op: 'removeAsset',
        target: this.source.kind,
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
      this.message = this.installed ? '已提交删除，打开一次输入法后生效' : '已删除';
      this.toast(this.message);
      return;
    }
    const req: AssetRequest = { op: 'remove', kind: this.source.kind, data_dir: this.dataDir, tier: this.tier };
    const res = Native.asset(req);
    this.message = res.ok ? '已删除' : `删除失败：${res.message}`;
    if (res.ok && this.source.kind === 'asr') {
      if (ImePrefs.voiceLocalTier() === this.tier) {
        ImePrefs.setVoiceLocalReady(false);
      }
      LocalVoiceStateFile.write(ImeShare.stateDir(this.dataDir), {
        enabled: ImePrefs.voiceProvider() === 'local' && ImePrefs.voiceLocalReady(),
        tier: ImePrefs.voiceLocalTier(),
        dir: ImePrefs.voiceLocalDir()
      });
      await ImeSession.applyVoice();
    }
    this.refresh();
  }

  /** 切档位：换地址与校验值，重新看安装状态 */
  private pickTier(tier: string): void {
    this.tier = tier;
    this.url = asrUrl(tier);
    this.message = `已切到 ${tier}`;
    this.refresh();
  }

  /** 安全粘贴授权后读剪贴板；没授权（非完整体验模式）也给提示并试一次普通读 */
  private paste(granted: boolean): void {
    if (!granted) {
      this.message = '系统没给剪贴板授权（需「完整体验模式」）';
      this.toast('未获剪贴板授权，试试手动输入');
    }
    pasteboard.getSystemPasteboard().getData().then((data: pasteboard.PasteData): void => {
      const url = (data.getPrimaryText() ?? '').trim();
      if (url.startsWith('http://') || url.startsWith('https://')) {
        this.customUrl = url;
        this.customOpen = true;
        this.message = '已粘贴，点「用此链接下载」';
      } else {
        this.message = '剪贴板里不是 http(s) 链接';
        this.toast('剪贴板里不是链接');
      }
    }).catch((): void => {
      this.message = '读不到剪贴板（需完整体验模式），请手动输入链接';
    });
  }

  build() {
    Column({ space: 8 }) {
      Row() {
        Text(this.source.name).fontSize(16).fontColor($r('app.color.set_text'))
        Blank()
        if (this.installed) {
          Text('已装').fontSize(12).fontColor($r('app.color.set_fresh'))
        }
      }
      .width('100%')

      Text(this.source.desc).fontSize(13).fontColor($r('app.color.set_sub')).width('100%')
      Text(`下载文件：${this.fileName()}`).fontSize(12).fontColor($r('app.color.set_sub')).width('100%')
      Text(`装好后约 ${this.source.installed}  ·  SHA-256：${this.sha256().slice(0, 16)}…`)
        .fontSize(12).fontColor($r('app.color.set_faint')).width('100%')

      // 档位只有两档：直接写两个 chip（ForEach 的 key 不变时不会更新 selected）
      if (this.source.tiers !== undefined && this.source.tiers.length > 0) {
        Row({ space: 8 }) {
          SetChip({
            label: this.source.tiers[0],
            selected: this.tier === this.source.tiers[0],
            onPick: (): void => {
              this.pickTier(this.source.tiers![0]);
            }
          })
          if (this.source.tiers.length > 1) {
            SetChip({
              label: this.source.tiers[1],
              selected: this.tier === this.source.tiers[1],
              onPick: (): void => {
                this.pickTier(this.source.tiers![1]);
              }
            })
          }
        }
      }

      if (this.busy) {
        // 下载中把话说死：进度条 + 「几 % · 已收/总」，别让人以为按钮没反应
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
            Text('删除').fontSize(14).fontColor($r('app.color.set_danger'))
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .backgroundColor($r('app.color.set_fresh_soft')).borderRadius(8)
              .onClick((): void => {
                this.confirmRemove();
              })
          }
          if (this.url.length > 0) {
            Text('一键下载').fontSize(14).fontColor($r('app.color.set_brand'))
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .backgroundColor($r('app.color.set_brand_soft')).borderRadius(8)
              .onClick((): void => {
                this.confirmStart('');
              })
          }
          Text(this.customOpen ? '收起' : '自定义…').fontSize(14).fontColor($r('app.color.set_sub'))
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .backgroundColor($r('app.color.set_fill')).borderRadius(8)
            .onClick((): void => {
              this.customOpen = !this.customOpen;
            })
        }
      }

      if (this.customOpen) {
        Column({ space: 8 }) {
          Text('可直接输入下载链接；输入法面板里打不了字，就从别处复制好链接再点右边的安全粘贴按钮：')
            .fontSize(12).fontColor($r('app.color.set_sub'))
            .width('100%')
          Row({ space: 8 }) {
            TextInput({ placeholder: '粘贴或输入下载链接', text: this.customUrl })
              .fontSize(13)
              .fontColor($r('app.color.set_text'))
              .placeholderColor($r('app.color.set_faint'))
              .backgroundColor($r('app.color.set_card'))
              .borderRadius(8)
              .height(38)
              .layoutWeight(1)
              .onChange((value: string): void => {
                this.customUrl = value;
              })
            // 与工具栏同一个写法（TopBar 的 safepaste）：系统安全控件，图标实底、样式受系统约束
            PasteButton({ icon: PasteIconStyle.LINES, buttonType: ButtonType.Normal })
              .width(50)
              .height(38)
              .borderRadius(9)
              .backgroundColor($r('app.color.set_card'))
              .iconColor($r('app.color.set_sub'))
              .onClick((event: ClickEvent, result: PasteButtonOnClickResult): void => {
                this.paste(result === PasteButtonOnClickResult.SUCCESS);
              })
          }
          .width('100%')

          Text('用此链接下载').fontSize(14).fontColor($r('app.color.set_brand'))
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .backgroundColor($r('app.color.set_brand_soft')).borderRadius(8)
            .onClick((): void => {
              this.confirmStart(this.customUrl);
            })
        }
        .width('100%')
        .padding(10)
        .backgroundColor($r('app.color.set_fill'))
        .borderRadius(10)
      }

      if (this.message.length > 0) {
        Text(this.message).fontSize(12).fontColor($r('app.color.set_sub')).width('100%')
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct AssetDownloadSettingsPage {
  /** 落盘目录在页面创建时算好，之后不变；卡片只读这两个字符串 */
  private dataDir: string = '';
  private tmpDir: string = '';
  /** 诊断三行：引擎有没有起来、dict.qj 在不在、随包解包有没有出错 */
  private engineLine: string = '';
  private dictLine: string = '';
  private bootLine: string = '';
  /** 是否在输入法扩展进程里 */
  private inExtension: boolean = false;

  aboutToAppear(): void {
    this.inExtension = ImeEngine.extension;
    if (!this.inExtension) {
      ImeTransfer.hydrateSettings();
    }
    // 另一进程可能刚改过配置，进页先重读共享 prefs
    ImePrefs.reload();
    // 资源与模型都放输入法扩展沙箱（ImeEngine.dataDir），共享沙箱只用于传状态
    let dir = ImeEngine.dataDir;
    if (dir.length === 0) {
      const ctx = this.getUIContext().getHostContext();
      if (ctx !== undefined) {
        dir = `${ctx.filesDir}/data`;
        this.tmpDir = `${ctx.filesDir}/asset-download`;
      }
    } else {
      // 扩展里 dataDir 是 filesDir/data，下载临时文件放它旁边的 asset-download
      const cut = dir.lastIndexOf('/');
      this.tmpDir = cut > 0 ? `${dir.substring(0, cut)}/asset-download` : '';
    }
    this.dataDir = dir;
    this.engineLine = ImeEngine.handle > 0
      ? `已启动（句柄 ${ImeEngine.handle}）`
      : '未启动 —— 中文打不出、字母会原样上屏';
    this.bootLine = AppStorage.get<string>(ImeState.BOOT_NOTE) ?? '（这次启动没有解包记录）';
    this.dictLine = this.dictState();
  }

  /** dict.qj 在不在、多大：它是引擎装配的硬依赖 */
  private dictState(): string {
    if (this.dataDir.length === 0) {
      return '数据目录没算出来';
    }
    try {
      const stat = fileIo.statSync(`${this.dataDir}/dict.qj`);
      return `已就位（${(stat.size / 1048576).toFixed(1)} MB）`;
    } catch (err) {
      return '缺失 —— 引擎必然起不来';
    }
  }

  build() {
    Scroll() {
      Column() {
        SetGroupTitle({ label: '按需下载' })
        SetGroup() {
          // 清单固定五项，直接写五次；卡片自己管状态与下载，不依赖父组件推送
          Column({ space: 0 }) {
            AssetCard({ source: ASSET_SOURCES[0], dataDir: this.dataDir, tmpDir: this.tmpDir })
            Divider().color($r('app.color.set_line')).strokeWidth(0.5)
              .margin({ left: 14, right: 14 })
            AssetCard({ source: ASSET_SOURCES[1], dataDir: this.dataDir, tmpDir: this.tmpDir })
            Divider().color($r('app.color.set_line')).strokeWidth(0.5)
              .margin({ left: 14, right: 14 })
            AssetCard({ source: ASSET_SOURCES[2], dataDir: this.dataDir, tmpDir: this.tmpDir })
            Divider().color($r('app.color.set_line')).strokeWidth(0.5)
              .margin({ left: 14, right: 14 })
            AssetCard({ source: ASSET_SOURCES[3], dataDir: this.dataDir, tmpDir: this.tmpDir })
            Divider().color($r('app.color.set_line')).strokeWidth(0.5)
              .margin({ left: 14, right: 14 })
            AssetCard({ source: ASSET_SOURCES[4], dataDir: this.dataDir, tmpDir: this.tmpDir })
          }
          .width('100%')
        }
        SetFoot({ label: '装好后下次唤起输入法生效。只从上面写的地址取文件，不做别的联网。' })
        SetFoot({ label: '链接失效时：照「下载文件」的名字去项目仓库 Release 或 ModelScope 找同一份，用「自定义…」填新链接。' })
        SetFoot({ label: '校验不通过不会覆盖已装资源。基础词库、英文词表、成语与手写模型已随包，这里不用再下。' })
        if (this.inExtension) {
          SetGroupTitle({ label: '状态诊断' })
          SetGroup() {
            Column({ space: 6 }) {
              Text(`引擎：${this.engineLine}`).fontSize(12)
                .fontColor(ImeEngine.handle > 0 ? $r('app.color.set_sub') : $r('app.color.set_fresh'))
                .width('100%')
              Text(`基础词库：${this.dictLine}`).fontSize(12)
                .fontColor(this.dictLine.indexOf('缺失') >= 0 ? $r('app.color.set_fresh') : $r('app.color.set_sub'))
                .width('100%')
              Text(`数据目录：${this.dataDir.length > 0 ? this.dataDir : '（空）'}`)
                .fontSize(11).fontColor($r('app.color.set_faint')).width('100%')
              Text(`随包解包：${this.bootLine}`).fontSize(11).fontColor($r('app.color.set_faint')).width('100%')
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 12, bottom: 12 })
            .alignItems(HorizontalAlign.Start)
          }
        } else {
          SetFoot({ label: '资源与模型由输入法扩展管理：主应用下载后自动交给扩展安装；扩展没运行时，打开一次键盘后自动完成。' })
        }
        Column().height(24)
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }
}
