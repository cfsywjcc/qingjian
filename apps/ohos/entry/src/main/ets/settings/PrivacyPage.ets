/**
 * 隐私政策页：首次启动同意页（consentMode）与「设置 → 关于 → 隐私政策」入口共用。
 * 正文来自 rawfile/privacy_policy.md（与 apps/ohos/PRIVACY.md 保持一致），
 * 只解析本页用到的 Markdown 简版：标题、二级/三级标题、列表、段落与 **加粗**。
 */
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';

/** 一段正文块：kind 是 title / meta / h2 / h3 / li / note / p */
interface PolicyBlock {
  kind: string;
  text: string;
}

/** 行内片段：按 ** 切开后的普通或加粗文字 */
interface PolicySpan {
  text: string;
  bold: boolean;
}

/** 解析 Markdown 简版正文（逐行判断，不处理表格与嵌套列表） */
function parsePolicy(markdown: string): PolicyBlock[] {
  const blocks: PolicyBlock[] = [];
  const lines: string[] = markdown.split('\n');
  for (const raw of lines) {
    const line: string = raw.trim();
    if (line.length === 0) {
      continue;
    }
    if (line.startsWith('### ')) {
      blocks.push({ kind: 'h3', text: line.substring(4) });
    } else if (line.startsWith('## ')) {
      blocks.push({ kind: 'h2', text: line.substring(3) });
    } else if (line.startsWith('# ')) {
      blocks.push({ kind: 'title', text: line.substring(2) });
    } else if (line.startsWith('- ')) {
      blocks.push({ kind: 'li', text: line.substring(2) });
    } else if (line.startsWith('> ')) {
      blocks.push({ kind: 'note', text: line.substring(2) });
    } else if (line.startsWith('更新日期：') || line.startsWith('生效日期：')) {
      blocks.push({ kind: 'meta', text: line });
    } else {
      blocks.push({ kind: 'p', text: line });
    }
  }
  return blocks;
}

/** 行内加粗：把 **文字** 渲染成粗体 Span */
@Component
struct PolicyRichText {
  text: string = '';
  fontSize: number = 14;
  color: ResourceColor = $r('app.color.set_text');
  lineHeight: number = 22;
  marginBottom: number = 0;

  private spans(): PolicySpan[] {
    const parts: string[] = this.text.split('**');
    const list: PolicySpan[] = [];
    for (let i = 0; i < parts.length; i++) {
      if (parts[i].length > 0) {
        list.push({ text: parts[i], bold: i % 2 === 1 });
      }
    }
    return list;
  }

  build() {
    Text() {
      ForEach(this.spans(), (s: PolicySpan, index: number) => {
        Span(s.text)
          .fontWeight(s.bold ? FontWeight.Bold : FontWeight.Normal)
      }, (s: PolicySpan, index: number) => `${index}_${s.bold}`)
    }
    .fontSize(this.fontSize)
    .fontColor(this.color)
    .lineHeight(this.lineHeight)
    .width('100%')
    .margin({ bottom: this.marginBottom })
  }
}

@Component
export struct PrivacyPolicyView {
  /** true：首次启动同意模式，底部显示「不同意 / 同意并继续」 */
  consentMode: boolean = false;
  onAgree: () => void = (): void => {
  };
  onDecline: () => void = (): void => {
  };
  @State blocks: PolicyBlock[] = [];

  aboutToAppear(): void {
    this.blocks = this.loadPolicy();
  }

  private fallback(): PolicyBlock[] {
    const list: PolicyBlock[] = [{ kind: 'p', text: '隐私政策加载失败，请稍后重试。' }];
    return list;
  }

  /** 从 rawfile 读正文（主应用与输入法扩展里都能读包内资源） */
  private loadPolicy(): PolicyBlock[] {
    try {
      const ctx: common.Context | undefined = this.getUIContext().getHostContext();
      if (ctx === undefined) {
        return this.fallback();
      }
      const bytes: Uint8Array = ctx.resourceManager.getRawFileContentSync('privacy_policy.md');
      const markdown: string = util.TextDecoder.create('utf-8').decodeToString(bytes);
      const blocks: PolicyBlock[] = parsePolicy(markdown);
      return blocks.length > 0 ? blocks : this.fallback();
    } catch (err) {
      return this.fallback();
    }
  }

  @Builder
  blockView(b: PolicyBlock) {
    if (b.kind === 'title') {
      Text(b.text)
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.set_text'))
        .width('100%')
        .margin({ bottom: 8 })
    } else if (b.kind === 'meta') {
      Text(b.text)
        .fontSize(12)
        .fontColor($r('app.color.set_sub'))
        .width('100%')
        .margin({ bottom: 2 })
    } else if (b.kind === 'h2') {
      Text(b.text)
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.set_text'))
        .width('100%')
        .margin({ top: 14, bottom: 8 })
    } else if (b.kind === 'h3') {
      Text(b.text)
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.set_text'))
        .width('100%')
        .margin({ top: 10, bottom: 6 })
    } else if (b.kind === 'li') {
      Row({ space: 6 }) {
        Text('•')
          .fontSize(14)
          .fontColor($r('app.color.set_brand'))
          .margin({ top: 1 })
        Column() {
          PolicyRichText({
            text: b.text,
            fontSize: 14,
            lineHeight: 22
          })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      .margin({ bottom: 6 })
    } else if (b.kind === 'note') {
      PolicyRichText({
        text: b.text,
        fontSize: 13,
        color: $r('app.color.set_sub'),
        lineHeight: 20,
        marginBottom: 8
      })
    } else {
      PolicyRichText({
        text: b.text,
        fontSize: 14,
        lineHeight: 22,
        marginBottom: 8
      })
    }
  }

  @Builder
  consentBar() {
    Column({ space: 10 }) {
      Text('请阅读并同意《青简RQ隐私政策》后开始使用')
        .fontSize(12)
        .fontColor($r('app.color.set_sub'))
      Row({ space: 12 }) {
        Button('不同意')
          .layoutWeight(1)
          .height(46)
          .fontSize(16)
          .fontColor($r('app.color.set_text'))
          .backgroundColor($r('app.color.set_fill'))
          .onClick((): void => {
            this.onDecline();
          })
        Button('同意并继续')
          .layoutWeight(1)
          .height(46)
          .fontSize(16)
          .fontColor($r('app.color.set_on_brand'))
          .backgroundColor($r('app.color.set_brand'))
          .onClick((): void => {
            this.onAgree();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 10, bottom: 16 })
    .backgroundColor($r('app.color.set_bar'))
    .border({ width: { top: 0.5 }, color: $r('app.color.set_line') })
  }

  build() {
    Column() {
      Scroll() {
        Column() {
          ForEach(this.blocks, (b: PolicyBlock, index: number) => {
            this.blockView(b)
          }, (b: PolicyBlock, index: number) => `${index}_${b.kind}`)
        }
        .width('100%')
        .padding({ left: 18, right: 18, top: 14, bottom: 20 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      if (this.consentMode) {
        this.consentBar()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.set_bg'))
  }
}
