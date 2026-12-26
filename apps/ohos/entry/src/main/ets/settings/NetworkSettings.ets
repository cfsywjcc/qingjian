/**
 * 语音识别设置（A11 二级页；主应用与输入法扩展的设置页都显示）：按钮开关（缺省开启）。
 * 语音只支持本地离线模型，识别过程不联网；模型（480ms 档）已随应用内置在安装包 resfile，
 * 运行时经 resourceDir 直接使用，无需下载与安装。配置存 ImePrefs，切换后 ImeSession.applyVoice() 重新接引擎。
 */
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { ImeSession } from '../inputmethod/model/ImeSession';
import { ImeEngine } from '../inputmethod/model/ImeEngine';
import { ImeState } from '../inputmethod/model/ImeState';
import { SetFoot, SetGroupTitle, SetSwitchRow } from './SettingsUI';
import { ImeShare } from '../inputmethod/model/ImeShare';
import { ImeTransfer } from '../inputmethod/model/ImeTransfer';
import { LocalVoiceStateFile } from '../inputmethod/model/LocalVoiceState';

@Component
export struct VoicePage {
  /** 识别方式：'' 不启用 / local 本地离线 */
  @State provider: string = '';
  /** 模型目录：扩展进程用扩展沙箱 dataDir；主应用进程只按共享状态展示，不直接读写模型文件 */
  private dataDir: string = '';
  private inExtension: boolean = false;
  @StorageProp(ImeState.REVISION) @Watch('onRevision') revision: number = 0;

  private onRevision(): void {
    this.provider = ImePrefs.voiceProvider();
  }

  aboutToAppear(): void {
    this.inExtension = ImeEngine.extension;
    if (!this.inExtension) {
      // 主应用：先把扩展写来的最新设置同步到本端
      ImeTransfer.hydrateSettings();
    }
    // 另一进程可能刚写过配置，进页先重读共享 prefs
    ImePrefs.reload();
    this.provider = ImePrefs.voiceProvider();
    // 语音模型在安装包 resfile（只读）；这个目录只作共享沙箱不可用时状态文件的落盘 fallback（可写沙箱）
    const ctx = this.getUIContext().getHostContext();
    if (ctx !== undefined) {
      this.dataDir = `${ctx.filesDir}/data`;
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
      return '当前：本地离线识别（识别过程不联网）';
    }
    return '当前：未启用，语音入口只显示提示，不影响打字';
  }

  /** 开关语音识别：模型文件随应用内置，正常始终就绪；读不到时（异常安装）不打开，避免把语音入口弄成不可用 */
  private toggleVoice(on: boolean): void {
    if (on === (this.provider === 'local')) {
      return;
    }
    if (on) {
      if (!this.localReady()) {
        this.toast('语音模型还没就绪，请重启输入法后再试');
        return;
      }
      this.setProvider('local');
      return;
    }
    AlertDialog.show({
      title: '关闭语音识别',
      message: '关闭后语音入口将不可用，打字不受影响。内置的语音模型会保留。',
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

  build() {
    Scroll() {
      Column() {
        SetGroupTitle({ label: '语音识别' })
        Column() {
          SetSwitchRow({
            title: '语音识别（本地离线）',
            desc: '识别过程不联网；模型已随应用内置，无需下载',
            on: this.provider === 'local',
            index: 0,
            total: 1,
            onChange: (on: boolean): void => {
              this.toggleVoice(on);
            }
          })
          Text(this.modeHint())
            .fontSize(12)
            .fontColor($r('app.color.set_sub'))
            .width('100%')
            .padding({ left: 14, right: 14, bottom: 10 })
        }
        .width('100%')
        .backgroundColor($r('app.color.set_card'))
        .borderRadius(12)
        SetFoot({ label: '首次开启后进语音入口会在后台加载模型（几秒）。' })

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
