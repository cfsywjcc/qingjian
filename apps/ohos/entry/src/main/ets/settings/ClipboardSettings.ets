/**
 * 剪贴板设置页（主应用设置「剪贴板」组；布局参考安卓 ClipboardSettingsActivity）。
 * 只放输入法扩展已实现的项：最多存多少条 + 清空历史。代码高亮 / 局域网同步扩展未实现，暂不放。
 * 主应用里改动写 ImePrefs 经共享目录中转给扩展；清空历史作为命令交给扩展执行（共享目录只传递数据）。
 */
import { LengthMetrics } from '@kit.ArkUI';
import { ImeEngine } from '../inputmethod/model/ImeEngine';
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { ImeState } from '../inputmethod/model/ImeState';
import { ImeTransfer } from '../inputmethod/model/ImeTransfer';
import { ClipRequestJson, TransferCommandJson } from '../inputmethod/model/SettingsJson';
import { SetChip, SetFoot, SetGroup, SetGroupTitle, SetRow } from './SettingsUI';

interface SettingChoicesLike {
  clipboard_limits?: number[];
  default_clipboard_limit?: number;
}

@Component
export struct ClipboardSettingsPage {
  @State limit: number = 1000;
  @State limits: number[] = [100, 500, 1000, 5000];
  @State count: number = 0;
  @State toast: string = '';
  @StorageProp(ImeState.REVISION) @Watch('onRevision') revision: number = 0;

  private onRevision(): void {
    this.limit = ImePrefs.clipboardLimit();
    this.reloadCount();
  }

  aboutToAppear(): void {
    if (!ImeEngine.extension) {
      ImeTransfer.hydrateSettings();
    }
    this.limit = ImePrefs.clipboardLimit();
    const raw = ImeEngine.settingChoices();
    if (raw !== null) {
      const choices = raw as SettingChoicesLike;
      if (choices.clipboard_limits !== undefined && choices.clipboard_limits.length > 0) {
        this.limits = choices.clipboard_limits;
      }
    }
    this.reloadCount();
  }

  private reloadCount(): void {
    if (ImeEngine.extension) {
      const req: ClipRequestJson = { op: 'list' };
      const raw = ImeEngine.clipboard(req, this.limit);
      if (raw !== null && Array.isArray(raw)) {
        this.count = (raw as object[]).length;
      }
    } else {
      const state = ImeTransfer.readState();
      this.count = state !== null && state.clipboardCount !== undefined ? state.clipboardCount : 0;
    }
  }

  private setLimit(value: number): void {
    this.limit = value;
    ImePrefs.setClipboardLimit(value);
    if (ImeEngine.extension) {
      const req: ClipRequestJson = { op: 'list' };
      ImeEngine.clipboard(req, value);
      this.reloadCount();
    } else {
      this.toast = '已保存，唤起输入法后按新条数截断';
    }
  }

  /** 清空前确认，避免误触把密码 / 验证码记录清掉 */
  private confirmClear(): void {
    AlertDialog.show({
      title: '清空剪贴板历史',
      message: `将清空本机保存的剪贴板历史（共 ${this.count} 条），清空后不可恢复。确定继续吗？`,
      primaryButton: {
        value: '取消',
        action: (): void => {
        }
      },
      secondaryButton: {
        value: '清空',
        action: (): void => {
          this.clearHistory();
        }
      }
    });
  }

  private clearHistory(): void {
    if (ImeEngine.extension) {
      const req: ClipRequestJson = { op: 'clear' };
      const raw = ImeEngine.clipboard(req, this.limit);
      this.toast = raw !== null ? '已清空剪贴板历史' : '清空失败';
      this.reloadCount();
    } else {
      const cmd: TransferCommandJson = { id: Date.now(), op: 'clearClipboard' };
      const ok = ImeTransfer.sendCommand(cmd);
      this.toast = ok ? '已请求清空，唤起输入法后生效' : '共享目录不可用，无法清空';
    }
  }

  build() {
    Scroll() {
      Column() {
        SetGroupTitle({ label: '剪贴板' })
        SetGroup() {
          Column({ space: 8 }) {
            Text('最多保存多少条')
              .fontSize(14)
              .fontColor($r('app.color.set_sub'))
              .width('100%')
            Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
              ForEach(this.limits, (value: number) => {
                SetChip({
                  label: `${value} 条`,
                  selected: this.limit === value,
                  onPick: (): void => {
                    this.setLimit(value);
                  }
                })
              }, (value: number) => `clip_${value}`)
            }
            .width('100%')
          }
          .width('100%')
          .padding(14)
        }
        SetFoot({ label: '改小了下次记录时丢最旧的；剪贴板历史只存在本机，不参与数据导出。' })

        SetGroupTitle({ label: '历史记录' })
        SetGroup() {
          SetRow({
            title: '清空剪贴板历史',
            value: `共 ${this.count} 条`,
            danger: true,
            onPick: (): void => {
              this.confirmClear();
            }
          })
        }
        SetFoot({ label: '剪贴板里可能有密码、验证码，清空后不可恢复。' })
        if (this.toast.length > 0) {
          SetFoot({ label: this.toast })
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
