/**
 * 桌面候选窗位图（M7.2）：Rust 渲染器按主题画好（renderCandidates 出宽高与命中区，
 * copyCandidates 拷预乘 RGBA 像素），这里建 PixelMap 打成快照一次写进 AppStorage，
 * DesktopCandidates 只订阅这一个键（同 StripRenderer 的一次重建模式）。
 * 高亮与页码由 PhysicalKeys 写进 ImeState，这里每帧照读；竖排缺省（横排出口留参，配置后开）。
 * 线程约束同 StripRenderer：渲染器是 thread_local，只在主线程调。
 */
import { image } from '@kit.ImageKit';
import { ImeState } from './ImeState';
import { Native, NativeDesktopMeta } from './Native';
import { ImeEngine } from './ImeEngine';
import { Palette } from './Palette';
import { PanelController } from './PanelController';

/** 一帧桌面候选窗的全部内容；AppStorage 里只有一个实例引用，换帧整体替换 */
export class DesktopSnapshot {
  /** 渲染器画好的位图 */
  public pm: image.PixelMap | null = null;
  public meta: NativeDesktopMeta | null = null;
  /** 位图没铺满时露出的底色，取渲染器按主题算出的 surface */
  public background: string = '#FFFFFF';
}

export class DesktopRenderer {
  /** 画当前页与高亮的桌面候选窗并写进 AppStorage；画不出来清掉快照（窗口保持空） */
  public static update(): void {
    const handle = ImeEngine.handle;
    if (handle === 0) {
      DesktopRenderer.clear();
      return;
    }
    const density = PanelController.densityDPI / 160;
    const stored = AppStorage.get<number>(ImeState.DESKTOP_HIGHLIGHT) ?? -1;
    const candidates = AppStorage.get<string[]>(ImeState.CANDIDATE_KEY) ?? [];
    // 用户还没用方向键移过高亮（-1）时视觉上默认点亮首个候选：状态仍保留 -1，
    // 这样空格 / 回车在「没移过」时的原有语义（尤其在英文态和联想词上）不受影响
    const highlight = stored < 0 && candidates.length > 0 ? 0 : stored;
    const page = AppStorage.get<number>(ImeState.DESKTOP_PAGE) ?? 0;
    const meta = Native.renderCandidates(handle, true, highlight, page, density, Palette.dark);
    if (meta === null || meta.width <= 0 || meta.height <= 0) {
      DesktopRenderer.clear();
      return;
    }
    const buffer = new ArrayBuffer(meta.width * meta.height * 4);
    if (!Native.copyCandidates(handle, buffer)) {
      DesktopRenderer.clear();
      return;
    }
    let pixelMap: image.PixelMap | null = null;
    try {
      pixelMap = image.createPixelMapSync(buffer, {
        size: { width: meta.width, height: meta.height },
        // 渲染器出的是预乘 RGBA；目标同格式同 alpha 语义，不转换
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        alphaType: image.AlphaType.PREMUL,
        editable: false
      });
    } catch (err) {
      pixelMap = null;
    }
    if (pixelMap === null) {
      DesktopRenderer.clear();
      return;
    }
    const snap = new DesktopSnapshot();
    snap.pm = pixelMap;
    snap.meta = meta;
    snap.background = meta.background === 0
      ? (AppStorage.get<string>(ImeState.PAL_KEY) ?? '#FFFFFF')
      : Palette.hex(meta.background);
    // 位图尺寸写状态：PanelController 把面板窗口贴到这个尺寸（px）
    AppStorage.setOrCreate(ImeState.DESKTOP_W, meta.width);
    AppStorage.setOrCreate(ImeState.DESKTOP_H, meta.height);
    AppStorage.setOrCreate<object>(ImeState.DESKTOP, snap);
  }

  public static clear(): void {
    AppStorage.setOrCreate<object | null>(ImeState.DESKTOP, null);
  }
}
