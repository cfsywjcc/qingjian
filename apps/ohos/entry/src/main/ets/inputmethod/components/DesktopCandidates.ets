/**
 * 桌面候选窗浮层（M7.2）：面板整个窗口就是它（FLAG_CANDIDATE 浮层，PanelController 定位）。
 * 位图由 DesktopRenderer 按帧画好（圆角与投影位图自带），点击命中区选词 / 选译文——
 * 命中区的 candidate 是整份候选列表的绝对下标（页偏移已在 Rust 侧折算）。
 * 桌面形态键盘相关 UI 全隐：这里就是 Index 页唯一的分支内容，底透明。
 */
import { ImeState } from '../model/ImeState';
import { ImeSession } from '../model/ImeSession';
import { PanelController } from '../model/PanelController';
import { DesktopSnapshot } from '../model/DesktopRenderer';
import { NativeDesktopHit, NativeEmojiCell } from '../model/Native';

@Component
export struct DesktopCandidates {
  @StorageLink(ImeState.DESKTOP) snap: DesktopSnapshot | null = null;
  @StorageProp(ImeState.PAL_TEXT) palText: string = '#272727';

  /** 面板密度：位图像素 ↔ vp 的换算 */
  private density(): number {
    return PanelController.densityDPI > 0 ? PanelController.densityDPI / 160 : 3;
  }

  /** 点击坐标（vp）→ 像素，找位图上的命中区 */
  private hitAt(px: number, py: number): NativeDesktopHit | null {
    const meta = this.snap?.meta;
    if (meta === undefined || meta === null) {
      return null;
    }
    for (const hit of meta.hits) {
      if (px >= hit.x && px < hit.x + hit.width && py >= hit.y && py < hit.y + hit.height) {
        return hit;
      }
    }
    return null;
  }

  build() {
    Stack() {
      if (this.snap !== null && this.snap.pm !== null) {
        Image(this.snap.pm)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Fill)
          // 每次按键都换一张新 PixelMap；Image 缺省异步加载，换源那一帧还画旧位图，
          // 补画的 emoji 却已经是新帧的（看着就是「候选词变了、显示没刷新 / 第二个候选对不上」）。
          // 同 CandidateBar：出现加载闪烁 / 落后一帧时设 syncLoad(true)。
          .syncLoad(true)
          .onClick((event: ClickEvent): void => {
            const density = PanelController.densityDPI / 160;
            const hit = this.hitAt(event.x * density, event.y * density);
            if (hit === null) {
              return;
            }
            // 点译文上那条译文，点词上词
            if (hit.sense !== undefined) {
              ImeSession.selectTranslation(hit.candidate, hit.sense);
            } else {
              ImeSession.selectCandidate(hit.candidate);
            }
          })
        // 渲染器画不出彩色 emoji（COLRv1），词的位置上只有全角空格占位：Rust 给了词文字那块
        // 矩形与字号，这里按同一位置叠 Text 补画（同安卓 #902）；字号点是 vp，矩形是位图像素。
        ForEach(this.snap.meta?.emoji ?? [], (cell: NativeEmojiCell) => {
          Text(cell.text)
            .fontSize(cell.size)
            .fontColor(this.palText)
            .width(cell.width / this.density())
            .maxLines(1)
            .textAlign(TextAlign.Center)
            .position({ x: cell.x / this.density(), y: cell.y / this.density() })
            // 补画的字不能挡住位图上的点击
            .hitTestBehavior(HitTestMode.None)
        }, (cell: NativeEmojiCell) => `${cell.candidate}_${cell.text}_${cell.x}_${cell.y}`)
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(this.snap === null ? HitTestMode.None : HitTestMode.Default)
  }
}
