/**
 * 联网服务设置（A2「联网服务」组的两个二级页，M6）：云端大模型（地址 / 模型 / 密钥 /
 * 云联想开关 / 释义兜底开关 / 只在 Wi-Fi 下用 / 测试连接）与语音识别（服务选择 / 密钥 /
 * 资源 ID / 测试）。密钥存 Asset Store Kit（SecretStore），明面配置存 ImePrefs；
 * 保存后 ImeSession.applyCloudVoice() 重新接引擎。都填你自己的服务，不填时完全离线。
 */
import { SecretStore } from '../inputmethod/model/SecretStore';
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { ImeSession } from '../inputmethod/model/ImeSession';
import { ImeEngine } from '../inputmethod/model/ImeEngine';
import { Native } from '../inputmethod/model/Native';
import { CloudCfg, VoiceCfg } from '../inputmethod/model/SettingsJson';
import { SetFoot, SetGroup, SetGroupTitle, SetSegment, SetSwitchRow, SetTextField } from './SettingsUI';
import { AsrModelCard } from './LocalModelSettings';
import { ImeShare } from '../inputmethod/model/ImeShare';
import { ImeTransfer } from '../inputmethod/model/ImeTransfer';
import { LocalVoiceStateFile } from '../inputmethod/model/LocalVoiceState';

interface TestOutcome {
  ok: boolean;
  message: string;
}

@Component
export struct CloudPage {
  @State baseUrl: string = '';
  @State model: string = '';
  @State hasKey: boolean = false;
  @State predict: boolean = false;
  @State glossFill: boolean = false;
  @State wifiOnly: boolean = false;
  @State busy: boolean = false;
  @State result: string = '';

  aboutToAppear(): void {
    this.baseUrl = ImePrefs.cloudBaseUrl();
    this.model = ImePrefs.cloudModel();
    this.predict = ImePrefs.cloudPredict();
    this.glossFill = ImePrefs.glossFill();
    this.wifiOnly = ImePrefs.cloudWifiOnly();
    SecretStore.get(SecretStore.CLOUD_KEY).then((key: string | null): void => {
      this.hasKey = key !== null && key.length > 0;
    });
  }

  private async save(): Promise<void> {
    ImePrefs.setCloudConfig(this.baseUrl.trim(), this.model.trim(), this.predict, this.glossFill);
    ImePrefs.setCloudWifiOnly(this.wifiOnly);
    await ImeSession.applyCloudVoice();
  }

  /** 测试连接（阻塞的 Rust 请求，垫一层 setTimeout 让「测试中…」先画出来） */
  private test(): void {
    this.busy = true;
    this.result = '';
    setTimeout(async (): Promise<void> => {
      const key = (await SecretStore.get(SecretStore.CLOUD_KEY)) ?? '';
      const cfg: CloudCfg = {
        base_url: this.baseUrl.trim(),
        model: this.model.trim(),
        api_key: key,
        predict: this.predict
      };
      const outcome = Native.cloudTest(cfg) as TestOutcome | null;
      this.busy = false;
      this.result = outcome === null ? '测试失败（内核没装好）' : outcome.message;
    }, 60);
  }

  build() {
    Scroll() {
      Column() {
        SetGroupTitle({ label: '云端大模型（OpenAI 兼容接口）' })
        SetGroup() {
          Column({ space: 10 }) {
            SetTextField({ label: '接口地址', placeholder: 'https://…/v1', text: this.baseUrl })
            SetTextField({ label: '模型', placeholder: '如 deepseek-chat', text: this.model })
            Column({ space: 4 }) {
              Text('API 密钥')
                .fontSize(14)
                .fontColor($r('app.color.set_sub'))
              KeyInputInline({
                onDone: async (key: string): Promise<void> => {
                  if (key.length > 0) {
                    await SecretStore.set(SecretStore.CLOUD_KEY, key);
                    this.hasKey = true;
                    await this.save();
                  }
                }
              })
              Text(this.hasKey ? '已保存（重新输入可替换）' : '未填写')
                .fontSize(12)
                .fontColor($r('app.color.set_sub'))
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        }
        SetFoot({ label: '密钥存进系统级加密存储（Asset Store Kit），不落盘、不进日志。' })

        SetGroupTitle({ label: '用这些服务做什么' })
        SetGroup() {
          SetSwitchRow({
            title: '云联想与整句补全',
            desc: '候选里出云端词（带云标），停键后补全整句',
            on: this.predict,
            index: 0,
            total: 3,
            onChange: (on: boolean): void => {
              this.predict = on;
              this.save();
            }
          })
          SetSwitchRow({
            title: '释义兜底',
            desc: '词库里查不到释义时问一次模型（独立开关）',
            on: this.glossFill,
            index: 1,
            total: 3,
            onChange: (on: boolean): void => {
              this.glossFill = on;
              this.save();
            }
          })
          SetSwitchRow({
            title: '只在 Wi-Fi 下使用',
            desc: '蜂窝网络时云端词与补全都按未配置处理',
            on: this.wifiOnly,
            index: 2,
            total: 3,
            onChange: (on: boolean): void => {
              this.wifiOnly = on;
              this.save();
            }
          })
        }

        Button(this.busy ? '测试中…' : '测试连接')
          .width('100%')
          .height(44)
          .margin({ top: 18 })
          .backgroundColor($r('app.color.set_brand'))
          .fontColor($r('app.color.set_on_brand'))
          .fontSize(16)
          .enabled(!this.busy)
          .onClick((): void => {
            this.save().then((): void => {
              this.test();
            });
          })
        if (this.result.length > 0) {
          Text(this.result)
            .fontSize(13)
            .fontColor($r('app.color.set_sub'))
            .width('100%')
            .padding({ left: 4, top: 8 })
        }

        SetGroupTitle({ label: '快捷翻译' })
        SetGroup() {
          Text('工具栏的「翻译」把一句话发给上面配的模型，译文浮在工具栏；没有配置时显示提示条。')
            .fontSize(15)
            .fontColor($r('app.color.set_text'))
            .width('100%')
            .padding(14)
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

/** 密钥输入行（密码框 + 保存） */
@Component
export struct KeyInputInline {
  onDone: (key: string) => void = (_key: string): void => {
  };
  @State keyValue: string = '';

  build() {
    Row({ space: 8 }) {
      TextInput({ placeholder: 'sk-…', text: this.keyValue })
        .type(InputType.Password)
        .fontSize(15)
        .layoutWeight(1)
        .height(40)
        .onChange((value: string): void => {
          this.keyValue = value;
        })
      Button('保存')
        .height(40)
        .onClick((): void => {
          this.onDone(this.keyValue.trim());
        })
    }
    .width('100%')
    .margin({ top: 8 })
  }
}

@Component
export struct VoicePage {
  /** 识别方式：'' 不启用 / volcengine 云端 / local 本地离线 */
  @State provider: string = '';
  @State resourceId: string = '';
  @State hasKey: boolean = false;
  @State busy: boolean = false;
  @State result: string = '';
  /** 本地两张卡片任一变化后自增，让另一张同步「另一档已装」 */
  @State tick: number = 0;
  /** 模型目录：扩展进程用扩展沙箱 dataDir；主应用进程只按共享状态展示，不直接读写模型文件 */
  private dataDir: string = '';
  private tmpDir: string = '';
  private inExtension: boolean = false;

  aboutToAppear(): void {
    this.inExtension = ImeEngine.extension;
    if (!this.inExtension) {
      // 主应用：先把扩展写来的最新设置同步到本端
      ImeTransfer.hydrateSettings();
    }
    // 另一进程可能刚写过配置，进页先重读共享 prefs
    ImePrefs.reload();
    this.provider = ImePrefs.voiceProvider();
    this.resourceId = ImePrefs.voiceResourceId();
    const ctx = this.getUIContext().getHostContext();
    if (ctx !== undefined) {
      this.dataDir = this.inExtension && ImeEngine.dataDir.length > 0
        ? ImeEngine.dataDir
        : `${ctx.filesDir}/data`;
      this.tmpDir = `${ctx.filesDir}/asset-download`;
    } else if (this.inExtension) {
      this.dataDir = ImeEngine.dataDir;
    }
    SecretStore.get(SecretStore.VOICE_KEY).then((key: string | null): void => {
      this.hasKey = key !== null && key.length > 0;
    });
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (err) {
      // 页面没挂好时忽略
    }
  }

  private async save(): Promise<void> {
    ImePrefs.setVoiceConfig(this.provider, this.resourceId.trim());
    await ImeSession.applyCloudVoice();
  }

  /** 本地模型是否已装：扩展看 prefs；主应用同时看扩展写来的 assets 状态 */
  private localReady(): boolean {
    if (ImePrefs.voiceLocalReady() && ImePrefs.voiceLocalDir().length > 0) {
      return true;
    }
    const state = ImeTransfer.readState();
    if (state !== null && state.assets !== undefined) {
      for (const item of state.assets) {
        if ((item.key === 'asr:160ms' || item.key === 'asr:480ms') && item.installed) {
          return true;
        }
      }
    }
    return false;
  }

  private modeHint(): string {
    if (this.provider === 'volcengine') {
      return this.hasKey ? '当前：云端识别（火山引擎豆包，录音会发到云端并计费）' : '当前：云端识别（还没填 API 密钥，暂时不可用）';
    }
    if (this.provider === 'local') {
      return '当前：本地离线识别（模型已下载，识别过程不联网）';
    }
    return '当前：未启用，语音入口只显示提示，不影响打字';
  }

  /** 选识别方式：不满足条件的选项不切换，避免把语音入口弄成不可用 */
  private async pickProvider(index: number): Promise<void> {
    const next = index === 1 ? 'volcengine' : (index === 2 ? 'local' : '');
    if (next === this.provider) {
      return;
    }
    if (next === 'volcengine') {
      const key = await SecretStore.get(SecretStore.VOICE_KEY);
      if (key === null || key.length === 0) {
        this.toast('请先填写并保存云端识别的 API 密钥，再切到云端识别');
        return;
      }
      this.hasKey = true;
    } else if (next === 'local') {
      if (!this.localReady()) {
        this.toast('请先下载本地语音模型，再切到本地识别');
        return;
      }
    } else if (this.provider !== '') {
      AlertDialog.show({
        title: '关闭语音识别',
        message: '关闭后语音入口将不可用，打字不受影响。云端密钥与本地模型都会保留。',
        primaryButton: {
          value: '取消',
          action: (): void => {
          }
        },
        secondaryButton: {
          value: '关闭',
          action: (): void => {
            this.setProvider('');
          }
        }
      });
      return;
    }
    this.setProvider(next);
  }

  private setProvider(next: string): void {
    this.provider = next;
    ImePrefs.setVoiceConfig(next, this.resourceId.trim());
    if (this.dataDir.length > 0) {
      LocalVoiceStateFile.write(ImeShare.stateDir(this.dataDir), {
        enabled: next === 'local',
        tier: ImePrefs.voiceLocalTier(),
        dir: ImePrefs.voiceLocalDir()
      });
    }
    ImeSession.applyCloudVoice();
  }

  /** 本地卡片下载 / 删除 / 启用完成后：刷新分段选中态，让另一张卡片同步状态 */
  private onModelChanged(): void {
    if (!this.inExtension) {
      ImeTransfer.hydrateSettings();
    }
    this.tick++;
    this.provider = ImePrefs.voiceProvider();
  }

  private test(): void {
    if (this.provider !== 'volcengine') {
      return;
    }
    this.busy = true;
    this.result = '';
    setTimeout(async (): Promise<void> => {
      const key = (await SecretStore.get(SecretStore.VOICE_KEY)) ?? '';
      const cfg: VoiceCfg = {
        provider: this.provider,
        api_key: key,
        resource_id: this.resourceId.trim()
      };
      const outcome = Native.voiceTest(cfg) as TestOutcome | null;
      this.busy = false;
      this.result = outcome === null ? '测试失败（内核没装好）' : outcome.message;
    }, 60);
  }

  build() {
    Scroll() {
      Column() {
        SetGroupTitle({ label: '识别方式' })
        Column({ space: 8 }) {
          SetSegment({
            options: ['关闭', '云端识别', '本地识别'],
            selected: this.provider === 'volcengine' ? 1 : (this.provider === 'local' ? 2 : 0),
            onPick: (index: number): void => {
              this.pickProvider(index);
            }
          })
          Text(this.modeHint())
            .fontSize(12)
            .fontColor($r('app.color.set_sub'))
            .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor($r('app.color.set_card'))
        .borderRadius(12)
        SetFoot({ label: '三种方式只能选一种：云端要先填 API 密钥，本地要先下载模型；条件不满足不会切换，避免语音入口失效。切换不清掉已填密钥或已下模型。' })

        SetGroupTitle({ label: '本地模型' })
        Column({ space: 0 }) {
          AsrModelCard({
            tier: '160ms',
            title: '低延迟 160ms',
            desc: '缺省档；从 GitHub 下载，下载后自动启用。',
            sizeText: '约 128 MB',
            dataDir: this.dataDir,
            tmpDir: this.tmpDir,
            inExtension: this.inExtension,
            tick: this.tick,
            onChanged: (): void => {
              this.onModelChanged();
            }
          })
          Divider().color($r('app.color.set_line')).strokeWidth(0.5)
            .margin({ left: 14, right: 14 })
          AsrModelCard({
            tier: '480ms',
            title: '高准确率 480ms',
            desc: '网络与算力富余时换用；从魔搭社区（ModelScope）下载。',
            sizeText: '约 128 MB',
            dataDir: this.dataDir,
            tmpDir: this.tmpDir,
            inExtension: this.inExtension,
            tick: this.tick,
            onChanged: (): void => {
              this.onModelChanged();
            }
          })
        }
        .width('100%')
        .backgroundColor($r('app.color.set_card'))
        .borderRadius(12)
        SetFoot({ label: '只下一个；下载后自动启用。480ms 从魔搭社区（ModelScope）下载、GitHub 兜底，160ms 从 GitHub 下载（暂无镜像）；识别过程不联网。' })
        SetFoot({ label: '两档体积几乎相同（下载都约 128 MB，解包都约 172 MB）：文件组成一样，只有 encoder 的延迟档参数不同，不是按体积区分。' })
        SetFoot({ label: '装好后首次进语音入口会在后台加载模型（几秒）；删掉模型后入口会提示重新下载。' })

        if (this.provider === 'volcengine') {
          SetGroupTitle({ label: '云端识别（火山引擎豆包流式语音识别）' })
          Column({ space: 10 }) {
            Column({ space: 4 }) {
              Text('API 密钥')
                .fontSize(14)
                .fontColor($r('app.color.set_sub'))
              KeyInputInline({
                onDone: async (key: string): Promise<void> => {
                  if (key.length > 0) {
                    await SecretStore.set(SecretStore.VOICE_KEY, key);
                    this.hasKey = true;
                    await this.save();
                  }
                }
              })
              Text(this.hasKey ? '已保存' : '未填写')
                .fontSize(12)
                .fontColor($r('app.color.set_sub'))
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')

            Column({ space: 4 }) {
              Text('资源 ID（可选，按小时计费用默认值）')
                .fontSize(14)
                .fontColor($r('app.color.set_sub'))
              TextInput({ placeholder: 'volcengine.bigasr.sauc.duration', text: this.resourceId })
                .fontSize(15)
                .height(40)
                .onChange((value: string): void => {
                  this.resourceId = value;
                  this.save();
                })
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .backgroundColor($r('app.color.set_card'))
          .borderRadius(12)

          Button(this.busy ? '测试中…' : '测试连接')
            .width('100%')
            .height(44)
            .margin({ top: 18 })
            .backgroundColor($r('app.color.set_brand'))
            .fontColor($r('app.color.set_on_brand'))
            .fontSize(16)
            .enabled(!this.busy)
            .onClick((): void => {
              this.save().then((): void => {
                this.test();
              });
            })
          if (this.result.length > 0) {
            Text(this.result)
              .fontSize(13)
              .fontColor($r('app.color.set_sub'))
              .width('100%')
              .padding({ left: 4, top: 8 })
          }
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
