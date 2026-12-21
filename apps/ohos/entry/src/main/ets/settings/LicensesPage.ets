/**
 * 开源许可页（设置 → 关于 → 开源许可）：列出鸿蒙版随包 / 链接的开源库、随包与按需下载的数据资源，以及源码仓库地址。
 * 与仓库 deny.toml 的许可证清单、assets/ 各 README、docs/design/landscape.md 的来源说明对应；
 * 换了依赖或数据资源要同步这份清单。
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
  ['tracing / tracing-subscriber', 'MIT', '结构化日志'],
  ['thiserror', 'MIT / Apache-2.0', '错误类型定义'],
  ['jiff', 'Unlicense / MIT', '日期与时间（快捷候选、输入统计）'],
  ['foldhash', 'Zlib', '热路径字符串哈希（词频、语言模型）'],
  ['memmap2 / zerocopy', 'MIT / Apache-2.0 / BSD-2', '词库 .qj 容器的 mmap 零拷贝读取'],
  ['ferrous-opencc', 'Apache-2.0', '简繁转换（OpenCC 的纯 Rust 实现）'],
  ['candle-core / candle-nn', 'MIT / Apache-2.0', '神经模型推理（含章整句、知意选词、手写识别）'],
  ['rayon', 'MIT / Apache-2.0', '多线程数据并行'],
  ['cosmic-text / harfrust', 'MIT / Apache-2.0', '文字排版与整形（cosmic-text 为本仓库维护的 opsz 补丁分支）'],
  ['swash / zeno', 'MIT / Apache-2.0', '字形栅格化与轮廓'],
  ['ttf-parser / fontdb', 'MIT / Apache-2.0', '字体解析、按清单加载'],
  ['tiny-skia', 'BSD-3-Clause', '2D 栅格化（候选条、面板位图）'],
  ['resvg / usvg / png', 'MIT / Apache-2.0', 'SVG 图标与位图渲染'],
  ['taffy / kurbo', 'MIT / Apache-2.0', 'flexbox / grid 布局与几何运算'],
  ['tokio', 'MIT', '异步运行时（网络与内核任务）'],
  ['reqwest / hyper', 'MIT / Apache-2.0', 'HTTP 客户端'],
  ['rustls / ring / rustls-platform-verifier', 'Apache-2.0 / ISC / MIT', 'TLS 加密连接与系统证书校验'],
  ['webpki-roots', 'CDLA-Permissive-2.0', '内置的 Mozilla 根证书库'],
  ['tungstenite', 'MIT / Apache-2.0', 'WebSocket 客户端（云端语音等内核功能）'],
  ['async-openai', 'MIT', 'OpenAI 兼容接口客户端（内核依赖）'],
  ['RustCrypto（aes-gcm、chacha20poly1305、hkdf、hmac、blake2）', 'MIT / Apache-2.0', '剪贴板同步的加密通道'],
  ['curve25519-dalek', 'BSD-3-Clause', '剪贴板同步的密钥交换'],
  ['mdns-sd', 'MIT / Apache-2.0', '局域网设备发现（mDNS）'],
  ['uuid', 'MIT / Apache-2.0', '设备与请求标识'],
  ['sha2', 'MIT / Apache-2.0', '下载资源与备份的 SHA-256 校验'],
  ['flate2 / bzip2 / tar / zip', 'MIT / Apache-2.0', '下载资源与备份的压缩解包'],
  ['libloading', 'ISC', '运行时动态加载 ONNX Runtime'],
  ['ONNX Runtime 1.16.3', 'MIT', '本地语音识别推理引擎（仅 arm64-v8a 随包，第三方声明见 third_party/onnxruntime/ThirdPartyNotices.txt）'],
  ['vi', 'MIT', '越南语输入处理（内核依赖，鸿蒙版未提供越南语方案）'],
  ['icu4x / unicode-*', 'Unicode-3.0 / MIT / Apache-2.0', 'Unicode 字符数据（分类、规范、断行）'],
];

/** 随包数据资源的来源与许可 */
const RESOURCES: string[][] = [
  ['基础词库（dict.qj）', 'MIT / Unicode-3.0', '通用规范汉字表、现代汉语常用词表（转录），THUOCL 常见领域词（清华 NLP，MIT），jieba 词表（MIT）；读音取自 Unihan（Unicode License v3）'],
  ['成语词库（idioms.qj）', 'MIT', 'THUOCL 领域词中的成语表（清华大学自然语言处理实验室，MIT）'],
  ['英文词表（english.qj）', 'ESDB/SCOWL/MIT/CC BY-SA', 'ESDB / SCOWL（© Kevin Atkinson，按其许可保留版权声明）、CSpell 技术词（MIT）、typos 误拼表（MIT）；词频来自 wordfreq'],
  ['五笔 86 码表（wubi86.qj）', 'Apache-2.0', '86 五笔极点码表（sxjudya/rime-wubi86-jidian，Apache-2.0）；词频按词面由青简词库回填'],
  ['Unicode CLDR emoji 注解', 'Unicode License v3', 'emoji 联想词表（emoji-zh/en.tsv），许可文本见源码仓库 assets/emoji/LICENSE-unicode.txt'],
  ['CEFR-J Wordlist 1.5（Yukio Tono）', '免费须署名 / CC BY-SA 4.0', '英语词汇等级表 levels-en.tsv（A1–B2）；C1–C2 取自 Octanove Vocabulary Profile（CC BY-SA 4.0）'],
  ['JLPT 词表（Jonathan Waller，tanos.co.uk）', 'CC BY / MIT', '日语词汇等级表 levels-ja.tsv（N5–N1）；CSV 整理版来自 elzup/jlpt-word-list（MIT）'],
  ['ochwpro 手写识别模型', '许可确认中', 'StrokeTransformer 权重，来源 github.com/ximeiorg/ochwpro（ModelScope bikeand/ochwpro），训练数据 CASIA-OLHWDB；再分发条款确认前仅随包提供'],
];

/** 按需下载的数据资源（不随 HAP 打包，用户下载后使用） */
const ON_DEMAND: string[][] = [
  ['通用扩展词库（general.qj）', 'MIT / Unicode-3.0', '青简词库仓库发行的大词库，来源与许可同基础词库（THUOCL、jieba 为 MIT，读音 Unihan）'],
  ['英文释义表（glossary-en.qj）', '青简自建', '由大语言模型离线生成，供青简翻译（中译英）使用，不含第三方词典内容'],
  ['中文释义表（glossary-zh.qj）', '青简自建', '由大语言模型离线生成，供输入英文单词时显示中文释义'],
  ['语言模型（lm.qj）', 'CC BY-SA 4.0 / MIT', '由中文维基百科（CC BY-SA 4.0）与 LCCC（清华 CoAI，MIT）语料统计得到'],
  ['本地语音模型（sherpa-onnx X-ASR）', 'Apache-2.0', 'k2-fsa / sherpa-onnx 的流式 Zipformer 中英标点 int8 模型，上游 X-ASR（Gilgamesh-J/X-ASR）与 sherpa-onnx 均为 Apache-2.0'],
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
            + '鸿蒙版由 ArkTS 界面、Rust 内核与随包数据组成；界面只使用 HarmonyOS 系统 Kit，Rust 内核链接了以下开源库，'
            + '随包与按需下载的数据资源见下方清单。感谢各位作者。')
            .fontSize(13)
            .fontColor($r('app.color.set_sub'))
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding({ left: 4, top: 12, bottom: 4 })

        SetGroupTitle({ label: '本构建源码（鸿蒙版）' })
        SetGroup() {
          Column() {
            ForEach(DISTRIBUTION_REPOS, (repo: string[], index: number) => {
              this.repoRow(repo[0], repo[1], index === DISTRIBUTION_REPOS.length - 1)
            }, (repo: string[]) => repo[1])
          }
          .width('100%')
        }
        SetFoot({ label: 'GPL-3.0 要求在分发二进制时提供对应源码：本构建的源码即上面两个仓库，可与下方上游主仓比对差异。' })

        SetGroupTitle({ label: '上游主仓' })
        SetGroup() {
          Column() {
            ForEach(UPSTREAM_REPOS, (repo: string[], index: number) => {
              this.repoRow(repo[0], repo[1], index === UPSTREAM_REPOS.length - 1)
            }, (repo: string[]) => repo[1])
          }
          .width('100%')
        }

        SetGroupTitle({ label: '开源库（随程序打包 / 链接）' })
        this.itemRows(LIBS)
        SetFoot({ label: '以上为直接依赖与主要传递依赖；完整第三方依赖（约 366 个 crate，含间接与构建期依赖）及许可证原文以源码仓库 Cargo.lock、deny.toml 为准。' })

        SetGroupTitle({ label: '数据资源（随包数据）' })
        this.itemRows(RESOURCES)
        SetFoot({ label: '以上文件随 HAP 打包在 rawfile/data 下；来源与许可说明见源码仓库 docs/design/landscape.md 与 assets/ 各目录。' })

        SetGroupTitle({ label: '数据资源（按需下载，不随包）' })
        this.itemRows(ON_DEMAND)
        SetFoot({ label: '以上资源不占安装包体积，由用户在「资源下载」中手动下载后保存在本机；下载源与校验值见源码仓库 apps/ohos/entry/src/main/ets/settings/AssetSources.ets。' })

        SetGroupTitle({ label: '字体' })
        SetGroup() {
          Column() {
            Text('系统字体')
              .fontSize(16)
              .fontColor($r('app.color.set_text'))
            Text('界面与自绘候选条使用系统自带字体（HarmonyOS Sans 等），随系统提供，不随包再分发。')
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
