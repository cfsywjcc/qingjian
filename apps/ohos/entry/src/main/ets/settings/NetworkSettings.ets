/**
 * 语音识别设置（A11 二级页，M6）：识别方式（关闭 / 本地离线识别）与本地语音模型下载切换。
 * 语音只支持本地离线模型，识别过程不联网；配置存 ImePrefs，切换后 ImeSession.applyVoice() 重新接引擎。
 */
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { ImeSession } from '../inputmethod/model/ImeSession';
import { ImeEngine } from '../inputmethod/model/ImeEngine';
import { SetFoot, SetGroupTitle, SetSegment } from './SettingsUI';
import { AsrModelCard } from './LocalModelSettings';
import { ImeShare } from '../inputmethod/model/ImeShare';
import { ImeTransfer } from '../inputmethod/model/ImeTransfer';
import { LocalVoiceStateFile } from '../inputmethod/model/LocalVoiceState';

@Component
export struct VoicePage {
  /** 识别方式：'' 不启用 / local 本地离线 */
  @State provider: string = '';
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
    const ctx = this.getUIContext().getHostContext();
    if (ctx !== undefined) {
      this.dataDir = this.inExtension && ImeEngine.dataDir.length > 0
        ? ImeEngine.dataDir
        : `${ctx.filesDir}/data`;
      this.tmpDir = `${ctx.filesDir}/asset-download`;
    } else if (this.inExtension) {
      this.dataDir = ImeEngine.dataDir;
    }
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (err) {
      // 页面没挂好时忽略
    }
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
    if (this.provider === 'local') {
      return '当前：本地离线识别（模型已下载，识别过程不联网）';
    }
    return '当前：未启用，语音入口只显示提示，不影响打字';
  }

  /** 选识别方式：没装本地模型时不切换，避免把语音入口弄成不可用 */
  private pickProvider(index: number): void {
    const next = index === 1 ? 'local' : '';
    if (next === this.provider) {
      return;
    }
    if (next === 'local') {
      if (!this.localReady()) {
        this.toast('请先下载本地语音模型，再开启本地识别');
        return;
      }
    } else if (this.provider !== '') {
      AlertDialog.show({
        title: '关闭语音识别',
        message: '关闭后语音入口将不可用，打字不受影响。已下载的本地模型会保留。',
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
    ImePrefs.setVoiceProvider(next);
    if (this.dataDir.length > 0) {
      LocalVoiceStateFile.write(ImeShare.stateDir(this.dataDir), {
        enabled: next === 'local',
        tier: ImePrefs.voiceLocalTier(),
        dir: ImePrefs.voiceLocalDir()
      });
    }
    ImeSession.applyVoice();
  }

  /** 本地卡片下载 / 删除 / 启用完成后：刷新分段选中态，让另一张卡片同步状态 */
  private onModelChanged(): void {
    if (!this.inExtension) {
      ImeTransfer.hydrateSettings();
    }
    this.tick++;
    this.provider = ImePrefs.voiceProvider();
  }

  build() {
    Scroll() {
      Column() {
        SetGroupTitle({ label: '识别方式' })
        Column({ space: 8 }) {
          SetSegment({
            options: ['关闭', '本地识别'],
            selected: this.provider === 'local' ? 1 : 0,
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
        SetFoot({ label: '语音只支持本地离线识别：先下载本地模型才能切过去；关闭后已下载的模型会保留。' })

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
