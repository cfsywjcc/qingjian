/**
 * 开源许可页（设置 → 关于 → 开源许可）。
 * 展示格式参考幽默输入法（youmo-ime）鸿蒙版的许可页：应用自身许可置顶，分组列出参考项目、
 * 源码仓库、开源库、数据资源与字体；每条只显示名称与许可证，点按打开详情查看完整许可原文与说明。
 * 条目数据与许可原文在 rawfile/licenses.json；换了依赖或数据资源要同步这份清单。
 */
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { SettingsBack } from './SettingsUI';

interface Credit {
  name: string;
  licence: string;
  url: string;
  note?: string;
  text: string;
}

interface CreditSection {
  title: string;
  credits: Credit[];
  /** 分组自带的说明（例如青简自身许可），不是独立条目，直接显示在分组卡片顶部 */
  introName?: string;
  introLicence?: string;
  intro?: string;
  introText?: string;
}

/** 把许可原文切成段落：整篇 GPL / Apache 放一个 Text 会卡住页面，分段懒加载 */
function paragraphs(text: string): string[] {
  return text.replace(/\r/g, '').split(/\n\s*\n/)
    .map((p: string): string => p.trimEnd())
    .filter((p: string): boolean => p.length > 0);
}

@Component
export struct LicensesPage {
  @State sections: CreditSection[] = [];
  @State failed: boolean = false;
  @State open: Credit | undefined = undefined;
  @State text: string[] = [];
  @State introOpen: boolean = false;
  /** 顶栏返回与系统返回键先关详情；没有详情时交给设置页栈弹整页 */
  private detailCloser: () => boolean = (): boolean => {
    if (this.open === undefined) {
      return false;
    }
    this.open = undefined;
    return true;
  };

  aboutToAppear(): void {
    SettingsBack.setDetailCloser(this.detailCloser);
    try {
      const context = this.getUIContext().getHostContext()!;
      const raw = context.resourceManager.getRawFileContentSync('licenses.json');
      const json = new util.TextDecoder('utf-8').decodeToString(raw);
      this.sections = JSON.parse(json) as CreditSection[];
    } catch (error) {
      this.failed = true;
    }
  }

  aboutToDisappear(): void {
    SettingsBack.clearDetailCloser(this.detailCloser);
  }

  /** 点链接走系统浏览器；输入法扩展里没有 openLink，退化为提示长按复制 */
  private openLink(address: string): void {
    if (address.length === 0) {
      return;
    }
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      context.openLink(address).catch((): void => {
        this.toast(`打不开浏览器，请手动访问 ${address}`);
      });
    } catch (error) {
      this.toast(`打不开浏览器，请手动访问 ${address}`);
    }
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (error) {
      // 设置页偶尔拿不到 PromptAction，静默即可
    }
  }

  @Builder
  heading(title: string) {
    Text(title)
      .fontSize(14)
      .fontColor($r('app.color.set_brand'))
      .fontWeight(FontWeight.Medium)
      .width('100%')
      .padding({ left: 4, top: 18, bottom: 6 })
  }

  @Builder
  creditRow(c: Credit, last: boolean) {
    Column({ space: 3 }) {
      Text(c.name)
        .fontSize(16)
        .fontColor($r('app.color.set_text'))
      Text(c.licence)
        .fontSize(13)
        .fontColor($r('app.color.set_sub'))
      if (c.note !== undefined && c.note.length > 0) {
        Text(c.note)
          .fontSize(12)
          .fontColor($r('app.color.set_sub'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .border({
      width: { bottom: last ? 0 : 0.5 },
      color: $r('app.color.set_line')
    })
    .onClick((): void => {
      this.text = paragraphs(c.text);
      this.open = c;
    })
  }

  @Builder
  list() {
    Scroll() {
      Column() {
        Column({ space: 6 }) {
          Text('开源软件许可')
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.set_text'))
          Text('青简以 GPL-3.0-or-later 发布；点按任一条目查看许可原文与说明。')
            .fontSize(13)
            .fontColor($r('app.color.set_sub'))
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding({ left: 4, right: 4, top: 8, bottom: 8 })

        if (this.failed) {
          Text('读不到许可清单')
            .fontSize(15)
            .fontColor($r('app.color.set_sub'))
            .padding({ left: 4, top: 12 })
        }

        ForEach(this.sections, (s: CreditSection) => {
          if (s.title.length > 0) {
            this.heading(s.title)
          }
          Column() {
            if (s.intro !== undefined && s.intro.length > 0) {
              Column({ space: 6 }) {
                Row({ space: 8 }) {
                  Text(s.introName ?? '')
                    .fontSize(16)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.set_text'))
                  Text(s.introLicence ?? '')
                    .fontSize(13)
                    .fontColor($r('app.color.set_sub'))
                  Blank()
                  if (s.introText !== undefined && s.introText.length > 0) {
                    Text(this.introOpen ? '收起许可原文' : '查看许可原文')
                      .fontSize(12)
                      .fontColor($r('app.color.set_brand'))
                      .onClick((): void => {
                        this.introOpen = !this.introOpen;
                      })
                  }
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                Text(s.intro)
                  .fontSize(13)
                  .fontColor($r('app.color.set_sub'))
                  .copyOption(CopyOptions.LocalDevice)
                if (this.introOpen && s.introText !== undefined) {
                  ForEach(paragraphs(s.introText), (p: string, index: number) => {
                    Text(p)
                      .fontSize(12)
                      .fontColor($r('app.color.set_text'))
                      .copyOption(CopyOptions.LocalDevice)
                  }, (p: string, index: number) => `intro_${index}_${p.length}`)
                }
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding({ left: 14, right: 14, top: 12, bottom: 12 })
              Divider().color($r('app.color.set_line')).strokeWidth(0.5).margin({ left: 14, right: 14 })
            }
            ForEach(s.credits, (c: Credit, index: number) => {
              this.creditRow(c, index === s.credits.length - 1)
            }, (c: Credit) => `${s.title}_${c.name}`)
          }
          .width('100%')
          .backgroundColor($r('app.color.set_card'))
          .borderRadius(12)
        }, (s: CreditSection) => s.title)

        Column().height(24)
      }
      .width('100%')
      .padding({ left: 16, right: 16 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .visibility(this.open === undefined ? Visibility.Visible : Visibility.Hidden)
  }

  @Builder
  detail(c: Credit) {
    List({ space: 10 }) {
      ListItem() {
        Column({ space: 6 }) {
          Text(c.name)
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.set_text'))
          Text(c.licence)
            .fontSize(13)
            .fontColor($r('app.color.set_sub'))
          if (c.url.length > 0) {
            Text(c.url)
              .fontSize(12)
              .fontColor($r('app.color.set_brand'))
              .copyOption(CopyOptions.LocalDevice)
              .onClick((): void => {
                this.openLink(c.url);
              })
          }
          if (c.note !== undefined && c.note.length > 0) {
            Text(c.note)
              .fontSize(13)
              .fontColor($r('app.color.set_sub'))
              .copyOption(CopyOptions.LocalDevice)
          }
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      }

      ForEach(this.text, (p: string, index: number) => {
        ListItem() {
          Text(p)
            .fontSize(13)
            .fontColor($r('app.color.set_text'))
            .copyOption(CopyOptions.LocalDevice)
        }
      }, (p: string, index: number) => `${index}_${p.length}`)
    }
    .contentStartOffset(16)
    .contentEndOffset(24)
    .padding({ left: 16, right: 16 })
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .backgroundColor($r('app.color.set_bg'))
  }

  build() {
    Stack() {
      this.list()
      if (this.open !== undefined) {
        this.detail(this.open)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.set_bg'))
  }
}
