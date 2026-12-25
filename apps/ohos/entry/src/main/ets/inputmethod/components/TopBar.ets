/**
 * 工具栏（原型 K1）：品牌标 | 横滑工具列表 | ⌄ 收起，白色圆角卡横在键盘上方。
 * 工具列表来自 AppStorage 的 TOOLS（定制工具栏可改），超出一屏由 List 横向滑动。
 * 「安全粘贴」用系统 PasteButton：点击授权后 ImeSession 读剪贴板并上屏。
 */
import { ImeSession } from '../model/ImeSession';
import { ImeState, toolGlyph, toolIcon } from '../model/ImeState';
import { Glyph } from './Glyph';

@Component
export struct TopBar {
  @StorageLink(ImeState.TOOLS) tools: string[] = ImeState.DEFAULT_TOOLS;
  @StorageProp(ImeState.PAL_KEY) palKey: string = '#FFFFFF';
  @StorageProp(ImeState.CANDIDATE_SCALE) candScale: number = 1;
  @StorageProp(ImeState.PAL_BRAND) palBrand: string = '#6E9237';
  @StorageProp(ImeState.PAL_ON_BRAND) palOnBrand: string = '#1F221A';
  @StorageProp(ImeState.PAL_SHADOW) palShadow: string = '#BDC1BA';
  @StorageProp(ImeState.PAL_GLOSS) palGloss: string = '#595959';
  @StorageProp(ImeState.PAL_FAINT) palFaint: string = '#D8D8DC';
  @StorageProp(ImeState.PAL_KEY_FN) palKeyFn: string = '#D3D7CC';
  /** 悬浮键盘：工具栏「悬浮」亮起，点一下开 / 关 */
  @StorageProp(ImeState.KB_FLOAT) floating: boolean = false;
  /** 当前面板形态：语音面板时「语音」工具亮起，再点一下回键盘 */
  @StorageProp(ImeState.MODE) mode: string = ImeState.MODE_QWERTY;

  private fire(id: string): void {
    if (id === 'emoji') {
      ImeSession.openEmoji(0);
    } else if (id === 'keyboard') {
      ImeSession.openPicker();
    } else if (id === 'voice') {
      // 已在语音面板：再点一下语音工具回输入键盘（进行中的录音由面板卸载时取消）
      if (ImeState.mode() === ImeState.MODE_VOICE) {
        ImeSession.backToPrevMode();
      } else {
        ImeSession.openVoice();
      }
    } else if (id === 'handwrite') {
      ImeSession.toggleHandwrite();
    } else if (id === 'symbol') {
      ImeSession.openSymbol(0);
    } else if (id === 'clipboard') {
      ImeSession.openClipboard(0);
    } else if (id === 'edit') {
      ImeSession.openEdit();
    } else if (id === 'fullkb') {
      // 已在全键盘工具页：再点一下回输入键盘
      if (ImeState.mode() === ImeState.MODE_FULLKB) {
        ImeSession.backToPrevMode();
      } else {
        ImeSession.openFullKeyboard();
      }
    } else if (id === 'resize') {
      ImeSession.openResize();
    } else if (id === 'float') {
      ImeSession.toggleFloat();
    }
  }

  /** 全键盘工具亮着（全键盘形态）：按钮用主题强调色实底提示，再点一下退出 */
  private fullkbOn(): boolean {
    return this.mode === ImeState.MODE_FULLKB;
  }

  /** 工具图标色：开着的工具（悬浮 / 语音面板）用品牌色；全键盘亮着是强调色底配反色字 */
  private tintOf(id: string): ResourceColor {
    if (id === 'fullkb' && this.fullkbOn()) {
      return this.palOnBrand;
    }
    if (id === 'float' && this.floating) {
      return this.palBrand;
    }
    if (id === 'voice' && this.mode === ImeState.MODE_VOICE) {
      return this.palBrand;
    }
    if (id === 'handwrite' && this.mode === ImeState.MODE_HANDWRITE) {
      return this.palBrand;
    }
    return this.palGloss;
  }

  private toolBg(id: string): ResourceColor {
    if (id === 'fullkb' && this.fullkbOn()) {
      return this.palBrand;
    }
    return Color.Transparent;
  }

  /** 工具项的复用键：开 / 关状态影响图标色，必须带上 */
  private toolKey(id: string): string {
    const active = (id === 'float' && this.floating)
      || (id === 'voice' && this.mode === ImeState.MODE_VOICE)
      || (id === 'handwrite' && this.mode === ImeState.MODE_HANDWRITE)
      || (id === 'fullkb' && this.mode === ImeState.MODE_FULLKB);
    return `tool_${id}_${active ? 'on' : 'off'}`;
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (err) {
      // 面板还没挂好时提示失败不影响粘贴
    }
  }

  build() {
    Column() {
      Row({ space: 0 }) {
        // 品牌标：软件图标（前景 glyph 叠品牌底，与桌面图标同源），点进功能面板。
        // 原来画的两根白竖条太像暂停键，换掉
        Image($r('app.media.foreground'))
          .width(30)
          .height(30)
          .borderRadius(8)
          .backgroundColor(this.palBrand)
          .margin({ left: 6 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
          .onClick((): void => {
            ImeSession.openFunctions(0);
          })

        Divider().vertical(true).height(22).strokeWidth(0.5).color(this.palFaint).margin({ left: 6 })

        // 定制工具：列表式排列，工具多了可以左右滑（参考简单输入法工具栏）
        List({ space: 2 }) {
          ForEach(this.tools, (id: string) => {
            ListItem() {
              if (id === 'safepaste') {
                // 安全控件：用户点击即授权读剪贴板，样式受系统约束（必须显示图标/文字与实底）
                PasteButton({ icon: PasteIconStyle.LINES, buttonType: ButtonType.Normal })
                  .width(50)
                  .height(40)
                  .borderRadius(9)
                  // 与工具栏卡片同色：系统安全控件要求有实底，但不要比别的按钮突兀
                  .backgroundColor(this.palKey)
                  .iconColor(this.palGloss)
                  .onClick((event: ClickEvent, result: PasteButtonOnClickResult): void => {
                    if (result === PasteButtonOnClickResult.SUCCESS) {
                      ImeSession.safePaste();
                    } else {
                      ImeSession.pasteLastClip();
                      this.toast('请开启完整体验模式');
                    }
                  })
              } else {
                Button({ type: ButtonType.Normal, stateEffect: true }) {
                  if (toolGlyph(id).length > 0) {
                    // 没有合适内置符号的工具用文字字形（悬浮）
                    Text(toolGlyph(id))
                      .fontSize(17)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.tintOf(id))
                  } else {
                    Glyph({ icon: toolIcon(id), iconSize: 19, tint: this.tintOf(id) })
                  }
                }
                .backgroundColor(this.toolBg(id))
                .width(50)
                .height(40)
                .padding(0)
                .borderRadius(9)
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
                .onClick((): void => {
                  this.fire(id);
                })
              }
            }
          // 「悬浮」与语音面板的键带上开关态：ForEach 只在键变化时重建，不然图标不亮
          }, (id: string) => this.toolKey(id))
        }
        .listDirection(Axis.Horizontal)
        .alignListItem(ListItemAlign.Center)
        .scrollBar(BarState.Off)
        .layoutWeight(1)
        .height('100%')

        Divider().vertical(true).height(22).strokeWidth(0.5).color(this.palFaint)

        Button({ type: ButtonType.Normal, stateEffect: true }) {
          Glyph({ icon: $r('sys.symbol.chevron_down'), iconSize: 18, tint: this.palGloss })
        }
        .backgroundColor(Color.Transparent)
        .width(40)
        .height(38)
        .padding(0)
        .borderRadius(9)
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
        .onClick((): void => {
          ImeSession.collapse();
        })
      }
      .width('100%')
      // 高度随候选字号档：candScale 变化触发重建，设置页改完立即生效
      .height(42 * Math.max(1, this.candScale))
      .borderRadius(13)
      .backgroundColor(this.palKey)
      .shadow({ radius: 1, offsetX: 0, offsetY: 1.5, color: this.palShadow })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ left: 3, right: 3, top: 6, bottom: 5 })
  }
}
