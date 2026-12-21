/**
 * 开源许可页（设置 → 关于 → 开源许可）：列出鸿蒙版随包使用的开源库与数据资源，以及源码仓库地址。
 * 与仓库 deny.toml 的许可证清单、assets/ 各 README 的来源说明对应；
 * 换了依赖或随包数据要同步这份清单。
 */
import { common } from '@kit.AbilityKit';
import { SetFoot, SetGroup, SetGroupTitle } from './SettingsUI';

/**
 * 上游主仓：[站点, 地址]。GitHub / GitLab / GitCode / Gitee 指向同一份上游源码，GitLab / GitCode / Gitee 均作镜像。
 * GPLv3 要求分发二进制时提供对应源码，所以两组都要列：上游 + 本构建实际分发仓。
 */
const UPSTREAM_REPOS: string[][] = [
  ['GitHub', 'https://github.com/qingjian-team/qingjian'],
  ['GitLab', 'https://gitlab.com/qingjian-team/qingjian'],
  ['GitCode', 'https://gitcode.com/gh_mirrors/qi/qingjian'],
  ['Gitee', 'https://gitee.com/qingjian-team/qingjian'],
];

/** 本构建（鸿蒙版）的分发仓：[站点, 地址]。 */
const DISTRIBUTION_REPOS: string[][] = [
  ['GitHub', 'https://github.com/cfsywjcc/qingjian/tree/rqxjqr'],
  ['Gitee', 'https://gitee.com/cgwlos/qingjian/tree/rqxjqr'],
];

/** 每条：[名称, 许可, 说明] */
const LIBS: string[][] = [
  ['serde / serde_json', 'MIT / Apache-2.0', '配置、帧数据与落盘存储的序列化'],
  ['tracing', 'MIT / Apache-2.0', '结构化日志'],
  ['thiserror', 'MIT / Apache-2.0', '错误类型定义'],
  ['jiff', 'MIT / Apache-2.0', '日期与时间（快捷候选、输入统计）'],
  ['foldhash', 'Apache-2.0', '热路径字符串哈希（词频、语言模型）'],
  ['memmap2 / zerocopy', 'Apache-2.0 / MIT / BSD-2', '词库 .qj 容器的 mmap 零拷贝读取'],
  ['ferrous-opencc', 'Apache-2.0', '简繁转换（OpenCC 的纯 Rust 实现）'],
  ['candle-core / candle-nn', 'Apache-2.0 / MIT', '神经模型推理（含章整句、知意选词、手写识别）'],
  ['rayon', 'MIT / Apache-2.0', '多线程数据并行'],
  ['cosmic-text', 'MIT / Apache-2.0', '文字排版与整形（含 harfrust 整形，本仓库维护 opsz 补丁分支）'],
  ['swash / zeno', 'MIT / Apache-2.0', '字形栅格化与轮廓'],
  ['ttf-parser / fontdb', 'MIT / Apache-2.0', '字体解析、按清单加载'],
  ['tiny-skia', 'BSD-3-Clause', '2D 栅格化（候选条、面板位图）'],
  ['taffy', 'MIT / Apache-2.0', 'flexbox / grid 布局（自绘界面）'],
  ['kurbo', 'MIT / Apache-2.0', '贝塞尔曲线与几何运算'],
  ['tokio', 'MIT', '异步运行时（语音识别等内核任务）'],
  ['reqwest / hyper', 'MIT / Apache-2.0', 'HTTP 客户端'],
  ['rustls / ring', 'Apache-2.0 / MIT / ISC / OpenSSL', 'TLS 加密连接'],
  ['webpki-roots', 'CDLA-Permissive-2.0', '内置的 Mozilla 根证书库'],
  ['async-openai', 'Apache-2.0 / MIT', 'OpenAI 兼容接口客户端（内核依赖）'],
  ['RustCrypto（aes-gcm、chacha20poly1305、curve25519-dalek、hkdf、hmac、blake2）', 'MIT / Apache-2.0', '剪贴板同步的加密通道'],
  ['mdns-sd', 'MIT / Apache-2.0', '局域网设备发现（mDNS）'],
  ['uuid', 'Apache-2.0 / MIT', '设备与请求标识'],
  ['icu4x / unicode-*', 'Unicode-3.0 / MIT / Apache-2.0', 'Unicode 字符数据（分类、规范、断行）'],
];

/** 随包数据资源的来源与许可 */
const RESOURCES: string[][] = [
  ['Unicode CLDR emoji 注解', 'Unicode License v3', 'emoji 联想词表（emoji-zh/en.tsv），随包附 LICENSE-unicode.txt'],
  ['CNS11643 全字庫筆順資料', 'OFL-1.1', '笔画辅码（codes/stroke.qj），随包附 LICENSE-CNS11643.txt'],
  ['ochwpro 手写识别模型', '许可确认中', 'StrokeTransformer 权重，来源 github.com/ximeiorg/ochwpro（ModelScope bikeand/ochwpro），训练数据 CASIA-OLHWDB；再分发条款确认前仅随包提供'],
  ['CEFR-J Wordlist 1.5（Yukio Tono）', '研究与商业免费，须署名', '英语词汇等级表 A1–B2；C1–C2 取自 Octanove Vocabulary Profile（CC BY-SA 4.0）'],
  ['JLPT 词表（Jonathan Waller，tanos.co.uk）', 'CC BY', '日语词汇等级表 N5–N1；CSV 整理版来自 elzup/jlpt-word-list（MIT）'],
  ['极点五笔 86 码表', 'Apache-2.0', '五笔 86 方案（wubi86.qj）'],
  ['青简词库仓库（qingjian-dicts）', '各本见词库页', '随包的词库、释义表与语言模型；领域词库含 THUOCL，每本的许可与署名在「设置 → 词库」逐本写明'],
];

@Component
export struct LicensesPage {
  /**
   * 点仓库行拉起浏览器。主应用里 host context 是 UIAbilityContext，有 openLink；
   * 输入法扩展里是 UIExtensionContext，没有这个方法（调用会抛），这时只提示手动访问。
   * 地址本身在行里长按可复制，所以即使跳不过去也不至于拿不到。
   */
  private openRepo(address: string): void {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      context.openLink(address).catch((): void => {
        this.toast(`打不开浏览器，请手动访问 ${address}`);
      });
    } catch (err) {
      this.toast(`打不开浏览器，请手动访问 ${address}`);
    }
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (err) {
      // 面板里偶尔拿不到 PromptAction，静默即可
    }
  }

  @Builder
  repoRow(site: string, address: string, last: boolean) {
    Row({ space: 10 }) {
      Column() {
        Text(site)
          .fontSize(16)
          .fontColor($r('app.color.set_text'))
        Text(address)
          .fontSize(12)
          .fontColor($r('app.color.set_sub'))
          .margin({ top: 3 })
          .copyOption(CopyOptions.LocalDevice)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text('打开')
        .fontSize(14)
        .fontColor($r('app.color.set_brand'))
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .border({
      width: { bottom: last ? 0 : 0.5 },
      color: $r('app.color.set_line')
    })
    .alignItems(VerticalAlign.Center)
    .onClick((): void => {
      this.openRepo(address);
    })
  }

  @Builder
  itemRows(items: string[][]) {
    Column() {
      ForEach(items, (item: string[], index: number) => {
        Row({ space: 10 }) {
          Column() {
            Row() {
              Text(item[0])
                .fontSize(16)
                .fontColor($r('app.color.set_text'))
                .layoutWeight(1)
              Text(item[1])
                .fontSize(12)
                .fontColor($r('app.color.set_sub'))
                .margin({ left: 8 })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Text(item[2])
              .fontSize(12)
              .fontColor($r('app.color.set_sub'))
              .margin({ top: 3 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 10, bottom: 10 })
        .border({
          width: { bottom: index === items.length - 1 ? 0 : 0.5 },
          color: $r('app.color.set_line')
        })
        .alignItems(VerticalAlign.Center)
      }, (item: string[]) => `li_${item[0]}`)
    }
    .width('100%')
    .backgroundColor($r('app.color.set_card'))
    .borderRadius(12)
    .padding({ top: 4, bottom: 4 })
  }

  build() {
    Scroll() {
      Column() {
        Column() {
          Text('青简以 GPL-3.0-or-later 发布。本构建（鸿蒙版）的对应源码见「本构建源码」，上游主仓一并列出。'
            + '构建鸿蒙版用到了以下开源项目与数据资源，感谢各位作者。')
            .fontSize(13)
            .fontColor($r('app.color.set_sub'))
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding({ left: 4, top: 12, bottom: 4 })

        SetGroupTitle({ label: '本构建源码（鸿蒙版）' })
        SetGroup() {
          Column() {
            this.repoRow(DISTRIBUTION_REPOS[0][0], DISTRIBUTION_REPOS[0][1], false)
            this.repoRow(DISTRIBUTION_REPOS[1][0], DISTRIBUTION_REPOS[1][1], true)
          }
          .width('100%')
        }
        SetFoot({ label: 'GPL-3.0 要求在分发二进制时提供对应源码：本构建的源码即上面两个仓库，可与下方上游主仓比对差异。' })

        SetGroupTitle({ label: '上游主仓' })
        SetGroup() {
          Column() {
            this.repoRow(UPSTREAM_REPOS[0][0], UPSTREAM_REPOS[0][1], false)
            this.repoRow(UPSTREAM_REPOS[1][0], UPSTREAM_REPOS[1][1], true)
          }
          .width('100%')
        }

        SetGroupTitle({ label: '开源库（随程序打包）' })
        this.itemRows(LIBS)

        SetGroupTitle({ label: '数据资源（随包数据）' })
        this.itemRows(RESOURCES)

        SetGroupTitle({ label: '字体' })
        SetGroup() {
          Column() {
            Text('系统字体')
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Text('界面与候选条使用系统自带的 HarmonyOS Sans / Noto Sans / Roboto，随系统提供，不随包再分发。')
              .fontSize(13)
              .fontColor($r('app.color.set_sub'))
              .margin({ top: 4 })
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding(14)
        }

        // 底部留白，最后几行能滚进可视区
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
