/**
 * A5 外观页（harmony-ui.md）：深浅色跟随系统（说明脚注）→ 主题两列网格（每格用主题的
 * 键盘配色画一块缩小的键帽排 + 名称，当前项品牌描边）→ 候选字号分段。
 * 主题与配色都从内核读（`themes` / `keyboardPalette` 出口），与应用、桌面同一份规则。
 */
import { Context } from '@kit.AbilityKit';
import { resourceManager } from '@kit.LocalizationKit';
import { ImePrefs } from '../inputmethod/model/ImePrefs';
import { ImeSession } from '../inputmethod/model/ImeSession';
import { ImeEngine } from '../inputmethod/model/ImeEngine';
import { ImeState } from '../inputmethod/model/ImeState';
import { NativePalette } from '../inputmethod/model/Native';
import { SetFoot, SetGroup, SetGroupTitle, SetSegment } from './SettingsUI';

interface ThemeEntry {
  id: string;
  name: string;
}

const CANDIDATE_SCALES: string[] = ['小', '标准', '大', '特大'];
const SCALE_VALUES: number[] = [0.85, 1.0, 1.15, 1.3];

/** 内置主题 id → 中文显示名（引擎清单取不到中文名时兜底，主页「外观」行也用） */
const THEME_LABELS: string[][] = [
  ['qingjian', '青简绿'],
  ['sakura', '樱花'],
  ['sujian', '素笺'],
  ['slate', '墨岩'],
  ['system-blue', '系统蓝'],
  ['wechat', '微信绿'],
  ['glass', '玻璃'],
  ['dafeiyu', '大肥鱼'],
  ['miku', '初音未来'],
  ['bocchi', '波奇酱']
];

/** 主题显示名：给了引擎返回的名字且不是 id 就用它，否则查内置中文名表，最后退回 id */
export function themeDisplayName(id: string, engineName: string = ''): string {
  if (engineName.length > 0 && engineName !== id) {
    return engineName;
  }
  const hit = THEME_LABELS.find((item: string[]): boolean => item[0] === id);
  if (hit !== undefined) {
    return hit[1];
  }
  return engineName.length > 0 ? engineName : id;
}

/** 深浅色跟随系统，这里只给说明；主题网格每格画 4 行小键帽 */
@Component
export struct AppearanceSettingsPage {
  @State themes: ThemeEntry[] = [];
  @State theme: string = 'qingjian';
  @State candidateScale: number = 1;
  /** 跟随系统深浅色：主题格子画对应的那套配色 */
  @State dark: boolean = false;
  /** Palette 刷新的系统深浅色：系统切换时跟着重画主题缩略图 */
  @StorageProp(ImeState.PAL_DARK) @Watch('onPalDark') palDark: boolean = false;
  /** 每个主题的当前外观配色（id → palette），画格子用；状态变量才能让深色切换后缩略图跟着刷 */
  @State palettes: Record<string, NativePalette> = {};
  @StorageProp(ImeState.REVISION) @Watch('onRevision') revision: number = 0;

  private onRevision(): void {
    this.reloadPrefs();
  }

  onPalDark(): void {
    if (this.dark === this.palDark) {
      return;
    }
    this.dark = this.palDark;
    this.loadPalettes();
  }

  private loadPalettes(): void {
    this.palettes = {};
    for (let i = 0; i < this.themes.length; i++) {
      const entry = this.themes[i];
      const palette = ImeEngine.keyboardPaletteRaw(entry.id, this.dark);
      if (palette !== null) {
        this.palettes[entry.id] = palette;
      }
    }
  }

  aboutToAppear(): void {
    this.reloadPrefs();
    try {
      const ctx = this.getUIContext().getHostContext() as Context;
      this.dark = ctx.resourceManager.getConfigurationSync().colorMode
        === resourceManager.ColorMode.DARK;
    } catch (err) {
      this.dark = this.palDark;
    }
    const raw = ImeEngine.themes();
    if (raw !== null && Array.isArray(raw)) {
      const list: ThemeEntry[] = raw as ThemeEntry[];
      if (list.length > 0) {
        this.themes = list;
      }
    }
    if (this.themes.length === 0) {
      this.themes = [{ id: 'qingjian', name: '青简绿' }];
    }
    this.loadPalettes();
  }

  /** 只重读会变的偏好（主题 / 候选字号 / 深浅色），主题列表不动 */
  private reloadPrefs(): void {
    this.theme = ImePrefs.theme();
    this.candidateScale = ImePrefs.candidateScale();
    if (this.themes.length > 0) {
      this.loadPalettes();
    }
  }

  private palOf(id: string): NativePalette {
    const hit = this.palettes[id];
    if (hit !== undefined) {
      return hit;
    }
    // 与 dark/element/color.json 的 ime_* 一致，内核没起来时也能画对深浅色
    return this.dark ? {
      dark: true, board: 0xFF151715, key: 0xFF232523, function_key: 0xFF303330,
      pressed: 0xFF3A3D3A, brand: 0xFF3F7A3F, on_brand: 0xFFDEE8DE, shadow: 0xFF0B0D0B,
      text: 0xFFF0F2EF, gloss: 0xFFA5A8A2, faint: 0xFF5A5A5E, fresh: 0xFFFF9F5A, cloud: 0xFF00D2E0
    } as NativePalette : {
      dark: false, board: 0xFFE7EBE3, key: 0xFFFFFFFF, function_key: 0xFFD3D7CC,
      pressed: 0xFFD3D7CC, brand: 0xFF6E9237, on_brand: 0xFF1F221A, shadow: 0xFFBDC1BA,
      text: 0xFF272727, gloss: 0xFF595959, faint: 0xFFD8D8DC, fresh: 0xFFC2410C, cloud: 0xFF3B82F6
    } as NativePalette;
  }

  /** argb 整数 → #RRGGBB */
  private hex(argb: number): string {
    const v = argb >>> 0;
    const r = (v >>> 16) & 0xFF;
    const g = (v >>> 8) & 0xFF;
    const b = v & 0xFF;
    return `#${r.toString(16).padStart(2, '0')}${g.toString(16).padStart(2, '0')}${b.toString(16).padStart(2, '0')}`;
  }

  build() {
    Scroll() {
      Column() {
        SetGroupTitle({ label: '深浅色' })
        SetGroup() {
          Text('跟随系统；键盘与候选条在深色模式下自动换深色配色。')
            .fontSize(15)
            .fontColor($r('app.color.set_text'))
            .width('100%')
            .padding(14)
        }

        SetGroupTitle({ label: '主题' })
        Grid() {
          ForEach(this.themes, (entry: ThemeEntry) => {
            GridItem() {
              Column({ space: 6 }) {
                // 缩小的键帽排（底板 + 三行键 + 一条品牌色键）
                Column({ space: 2 }) {
                  Row({ space: 2 }) {
                    Column().layoutWeight(1).height(6).borderRadius(2)
                      .backgroundColor(this.hex(this.palOf(entry.id).key))
                    Column().layoutWeight(1).height(6).borderRadius(2)
                      .backgroundColor(this.hex(this.palOf(entry.id).key))
                    Column().width(14).height(6).borderRadius(2)
                      .backgroundColor(this.hex(this.palOf(entry.id).brand))
                  }
                  .width('100%')
                  Row({ space: 2 }) {
                    Column().layoutWeight(3).height(6).borderRadius(2)
                      .backgroundColor(this.hex(this.palOf(entry.id).key))
                    Column().width(14).height(6).borderRadius(2)
                      .backgroundColor(this.hex(this.palOf(entry.id).function_key))
                  }
                  .width('100%')
                  Row({ space: 2 }) {
                    Column().layoutWeight(1).height(6).borderRadius(2)
                      .backgroundColor(this.hex(this.palOf(entry.id).key))
                    Column().layoutWeight(1).height(6).borderRadius(2)
                      .backgroundColor(this.hex(this.palOf(entry.id).key))
                    Column().width(14).height(6).borderRadius(2)
                      .backgroundColor(this.hex(this.palOf(entry.id).brand))
                  }
                  .width('100%')
                }
                .width('100%')
                .padding(8)
                .borderRadius(9)
                .backgroundColor(this.hex(this.palOf(entry.id).board))

                Text(themeDisplayName(entry.id, entry.name))
                  .fontSize(13)
                  .fontColor(this.theme === entry.id
                    ? $r('app.color.set_brand') : $r('app.color.set_text'))
              }
              .width('100%')
              .padding(10)
              .borderRadius(12)
              .border({
                width: this.theme === entry.id ? 1.5 : 1,
                color: this.theme === entry.id
                  ? $r('app.color.set_brand') : $r('app.color.set_line')
              })
              .onClick((): void => {
                this.theme = entry.id;
                ImePrefs.setTheme(entry.id);
                ImeSession.applyAppearance();
              })
            }
          }, (entry: ThemeEntry) => `th_${entry.id}`)
        }
        .columnsTemplate('1fr 1fr')
        .columnsGap(12)
        .rowsGap(12)
        .width('100%')
        .height(Math.ceil(this.themes.length / 2) * 110)

        SetGroupTitle({ label: '候选字号' })
        SetGroup() {
          Column({ space: 10 }) {
            SetSegment({
              options: CANDIDATE_SCALES,
              selected: SCALE_VALUES.indexOf(this.candidateScale) >= 0
                ? SCALE_VALUES.indexOf(this.candidateScale) : 1,
              onPick: (index: number): void => {
                this.candidateScale = SCALE_VALUES[index];
                ImePrefs.setCandidateScale(SCALE_VALUES[index]);
                ImeSession.applyAppearance();
              }
            })
          }
          .width('100%')
          .padding(14)
        }
        SetFoot({ label: '候选与译文一起缩放；即时生效。' })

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
