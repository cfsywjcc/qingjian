//! 候选条的画笔：记住最新一帧要显示的内容，壳要画时按宽度倍数与深浅色出一张位图。

use qingjian_render::{FontLibrary, Frame as RenderFrame, Layout, Mode, Rendered, Renderer, Theme};

use super::desktop::{DESKTOP_PAGE, DesktopMeta, desktop_frame, emoji_cells, total_pages};
use super::{StripHit, StripMeta, has_emoji, preedit, rows};
use crate::appearance;
use crate::error::ShellError;
use crate::frame::Frame;

/// 中日同形字按简体选字形；学习语言是日语时译文里的汉字也用简体字形，与桌面端一致。
const LOCALE: &str = "zh-CN";

/// 候选条位图最多画多少条：一整条位图是横向铺开的，帧里虽然带满 500 条候选供展开面板用，
/// 条上只画前 60 条，免得单张位图宽到几十万像素。下标仍与帧里一致。
pub const STRIP_MAX_CANDIDATES: usize = 60;

pub struct StripPainter {
    renderer: Renderer,

    light: Theme,

    dark: Theme,

    /// 字号档：候选字与译文一起的倍数，1 是主题自己的字号。
    text_scale: f32,

    /// 最新一帧要画的内容（桌面候选窗用：译文最多两条）。
    content: RenderFrame,

    /// 最新一帧的虚拟键盘候选条内容（只画前 60 条、每个候选只带第一条译文，长按看更多）。
    strip_content: RenderFrame,

    /// `content` 里有 emoji 的候选（下标，文字）：渲染器画不出彩色 emoji，只画占位，壳按它补画。
    emoji: Vec<(usize, String)>,

    /// 上次画的位图，等壳来拷。
    last: Option<Rendered>,
}

impl StripPainter {
    /// 加载字体（只按清单读几个系统字体文件，不扫目录）；在装配 Engine 的后台线程里建。
    pub fn new() -> Result<Self, ShellError> {
        let renderer = Renderer::new(FontLibrary::system(LOCALE)?);
        // 高亮移动的过渡要壳按帧回调，候选条先不播
        Ok(Self {
            renderer,
            light: Theme::light().with_animations(false),
            dark: Theme::dark().with_animations(false),
            text_scale: 1.0,
            content: RenderFrame::default(),
            strip_content: RenderFrame::default(),
            emoji: Vec::new(),
            last: None,
        })
    }

    /// 换主题（内置主题 id，没有的退回缺省）与字号档；下一帧起生效。
    pub fn set_appearance(&mut self, theme: &str, text_scale: f32) {
        let sized = |dark: bool| {
            let theme = appearance::theme(theme, dark);
            theme
                .with_text_sizes(appearance::text_sizes(&theme, text_scale))
                .with_animations(false)
        };
        self.light = sized(false);
        self.dark = sized(true);
        self.text_scale = text_scale;
    }

    /// 记下一帧要显示的拼音、提示与候选（整份保留，桌面候选窗按页翻到全部；候选条位图在 `paint` 里只取前 60 条）。
    pub fn show(&mut self, frame: &Frame) {
        self.emoji = frame
            .candidates
            .iter()
            .enumerate()
            .filter(|(_, candidate)| has_emoji(&candidate.text))
            .map(|(i, candidate)| (i, candidate.text.clone()))
            .collect();
        let full_rows = rows(&frame.candidates, self.text_scale, true, |text, size| {
            self.renderer.measure_points(text, size)
        });
        let strip_limit = frame.candidates.len().min(STRIP_MAX_CANDIDATES);
        let strip_rows = rows(&frame.candidates[..strip_limit], self.text_scale, false, |text, size| {
            self.renderer.measure_points(text, size)
        });
        // 联想 / 补全 / 手写帧没有拼音行：放一个空格占住拼音行那一截（同一样式同高），
        // 候选行与组字时从同一个高度开始，条也不会在字底下露出一道位图边。
        // 提示（删词结果）优先。手写态不再往拼音行画「手写 · N 笔」：顶栏工具栏已表明
        // 手写态，那行文字与工具栏叠着显示会重影（2026-12-01），有空格占位时拼音行
        // 点击区域是空的，点了没有副作用。
        let status = if !frame.notice.is_empty() {
            Some(frame.notice.clone())
        } else if frame.preedit.is_empty() && !full_rows.is_empty() {
            Some(" ".to_owned())
        } else {
            None
        };
        self.content = RenderFrame {
            preedit: (!frame.preedit.is_empty()).then(|| preedit(frame)),
            rows: full_rows,
            highlighted: None,
            footer: None,
            previous_page: false,
            next_page: false,
            sentence: None,
            status: status.clone(),
            mode: Mode::default(),
            columns: 0,
            column_ems: Vec::new(),
            reversed: false,
        };
        self.strip_content = RenderFrame {
            rows: strip_rows,
            ..self.content.clone()
        };
    }

    /// 画最新一帧。`scale` 是 dp → 像素的倍数（`displayMetrics.density`）。
    pub fn paint(
        &mut self,
        highlighted: Option<usize>,
        scale: f32,
        dark: bool,
    ) -> Result<StripMeta, ShellError> {
        self.paint_with(highlighted, scale, dark, false, None)
    }

    /// 同 [`Self::paint`]；`hide_preedit` 为真时鸿蒙候选条不再单占拼音行：
    /// 组字串显示在候选条上方悬浮的透明拼音带里，候选条只画候选词与译文、不再画逐字拼音标注，
    /// 位图高度固定为 42vp × max(1, 字号档)，与缩短后的工具栏完全等高。
    pub fn paint_with(
        &mut self,
        highlighted: Option<usize>,
        scale: f32,
        dark: bool,
        hide_preedit: bool,
        min_width_px: Option<f32>,
    ) -> Result<StripMeta, ShellError> {
        // 候选条只画前 STRIP_MAX_CANDIDATES 条且每个候选只带第一条译文（长按气泡看更多）；
        // content 里的完整候选与两条译文留给桌面候选窗翻页
        let mut view = self.strip_content.clone();
        if hide_preedit && !view.rows.is_empty() {
            // 组字串全部交给上方悬浮带，候选位图不再画拼音行；联想 / 补全帧的空格占位一起删掉；
            // 候选词不画逐字拼音标注（同优墨默认「候选词注音 Off」），译文照常保留
            view.preedit = None;
            if view.status.as_deref() == Some(" ") {
                view.status = None;
            }
        }
        view.highlighted = highlighted.filter(|&i| i < view.rows.len());
        let theme = if dark { &self.dark } else { &self.light };
        let rendered = if hide_preedit {
            // 鸿蒙候选条位图始终和工具栏内容同高：42vp × max(1, 字号档)，候选少时由条底色补满；
            // 宽度至少铺满整块面板/屏幕，候选少时不露边界
            let height = 42.0 * self.text_scale.max(1.0);
            let min_width = min_width_px.map(|px| px / scale.max(f32::EPSILON));
            self.renderer.render_with_height(
                &view,
                Layout::Strip,
                theme,
                scale,
                height,
                min_width,
            )?
        } else {
            self.renderer.render(&view, Layout::Strip, theme, scale)?
        };
        let offset = (rendered.content_x, rendered.content_y);
        let background = theme.variable("surface").map_or(0, appearance::argb);
        let meta = StripMeta {
            width: rendered.pixmap.width(),
            height: rendered.pixmap.height(),
            // 鸿蒙隐藏独立拼音行后位图里没有钉住的那截（内容上下居中会让命中区从 1vp 开始），
            // 顶部位置直接报 0，壳才不会把居中留白误当成拼音行再叠一层
            candidates_top: if hide_preedit { 0 } else { rendered.candidates_top() },
            background,
            hits: rendered
                .hits
                .iter()
                .filter_map(|region| StripHit::new(region, offset))
                .collect(),
            preedit_edges: rendered.preedit.as_ref().map_or_else(Vec::new, |hit| {
                hit.edges.iter().map(|x| x + offset.0 as f32).collect()
            }),
            preedit_top: rendered
                .preedit
                .as_ref()
                .map_or(0.0, |hit| hit.y + offset.1 as f32),
            preedit_bottom: rendered
                .preedit
                .as_ref()
                .map_or(0.0, |hit| hit.y + hit.height + offset.1 as f32),
            emoji: self
                .emoji
                .iter()
                .map(|(index, _)| *index)
                .filter(|&index| index < STRIP_MAX_CANDIDATES)
                .collect(),
        };
        self.last = Some(rendered);
        Ok(meta)
    }

    /// 画最新一帧的桌面候选窗浮层（ohos M7.2）：同一份 `content.rows` 按页切片，竖排（缺省）
    /// 或横排出一张候选窗位图。`highlighted` 是整份候选列表的绝对下标（不高亮传 `None`）；
    /// `page` 从 0 起，超出按最后一页算。与候选条共用一个画笔与 `last` 位图，两种形态不会同时用。
    pub fn paint_desktop(
        &mut self,
        vertical: bool,
        highlighted: Option<usize>,
        page: usize,
        scale: f32,
        dark: bool,
    ) -> Result<DesktopMeta, ShellError> {
        let start = page.min(total_pages(self.content.rows.len()) - 1) * DESKTOP_PAGE;
        let frame = desktop_frame(&self.content, page, highlighted);
        let layout = if vertical {
            Layout::Vertical
        } else {
            Layout::Horizontal
        };
        let theme = if dark { &self.dark } else { &self.light };
        let rendered = self.renderer.render(&frame, layout, theme, scale)?;
        let offset = (rendered.content_x, rendered.content_y);
        let background = theme.variable("surface").map_or(0, appearance::argb);
        let mut meta = DesktopMeta {
            width: rendered.pixmap.width(),
            height: rendered.pixmap.height(),
            background,
            hits: rendered
                .hits
                .iter()
                .filter_map(|region| StripHit::new(region, offset))
                .collect(),
            emoji: emoji_cells(&self.emoji, &rendered.words, start, offset),
        };
        // 竖排一行的空白处（候选词右边没有译文的那截）也要能点：候选命中区按内容宽度铺满。
        // 有译文的命中区不扩，点击顺序仍是译文在前，点译文照样选译文。
        if vertical {
            let left = offset.0 as f32;
            let right = left + rendered.content_width as f32;
            for hit in &mut meta.hits {
                if hit.sense.is_none() {
                    hit.x = left;
                    hit.width = (right - left).max(hit.width);
                }
            }
        }
        // 渲染器给的候选下标是页内的，折算成整份列表的绝对下标；末页补的空行不可点
        let real = self.content.rows.len();
        for hit in &mut meta.hits {
            hit.candidate += start;
        }
        meta.hits.retain(|hit| hit.candidate < real);
        self.last = Some(rendered);
        Ok(meta)
    }

    /// 把上次画的像素拷进 `out`；没画过或 `out` 不够大返回 `false`。
    pub fn copy_pixels(&self, out: &mut [u8]) -> bool {
        let Some(rendered) = &self.last else {
            return false;
        };
        let data = rendered.pixmap.data();
        match out.get_mut(..data.len()) {
            Some(target) => {
                target.copy_from_slice(data);
                true
            }
            None => false,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::frame::{Frame, FrameCandidate};

    fn emoji_frame() -> Frame {
        Frame {
            commit: String::new(),
            replace: 0,
            preedit: "kaixin".to_owned(),
            preedit_cursor: 6,
            preedit_pinned: (0, 0),
            notice: String::new(),
            pinyin_choices: Vec::new(),
            candidates: vec![
                FrameCandidate::plain("开心"),
                FrameCandidate::plain("😄"),
                FrameCandidate::plain("😊"),
            ],
            expression: false,
            handwriting_status: String::new(),
            single_chars: false,
        }
    }

    /// 候选条不再单独占一行画组字串：组字串交给悬浮带，候选条固定 42vp 高，
    /// 候选词不画读音标注、译文必须留在位图里且不能被底边裁掉，候选行顶坐标从 0 起。
    #[test]
    fn compact_candidates_keep_translations_within_toolbar_height() {
        let Ok(mut painter) = StripPainter::new() else {
            eprintln!("没有系统字体，跳过");
            return;
        };
        let mut word = FrameCandidate::plain("你好");
        word.senses = vec![crate::frame::FrameSense {
            pos: Some("int."),
            text: "hello".to_owned(),
            reading: None,
            fresh: false,
        }];
        let mut frame = emoji_frame();
        frame.preedit = "nihao".to_owned();
        frame.preedit_cursor = 5;
        frame.preedit_pinned = (0, 0);
        frame.candidates = vec![word, FrameCandidate::plain("拟好")];
        painter.show(&frame);
        // density 2：工具栏内容高 42vp = 84px，带译文的候选格必须在里面，否则译文被裁
        let meta = painter.paint_with(Some(0), 2.0, false, true, None).unwrap();
        assert_eq!(meta.height, 84, "位图高度必须固定为工具栏 42vp（density 2）");
        assert_eq!(meta.candidates_top, 0, "{meta:?}");
        assert!(meta.preedit_edges.is_empty(), "{meta:?}");
        // 译文画在候选字下方那截：取位图下半部分看有没有墨迹（读数标注/译文都没了就会是全空）
        let rendered = painter.last.as_ref().unwrap();
        let width = rendered.pixmap.width() as usize;
        let top = rendered.content_y as usize;
        let data = rendered.pixmap.data();
        let mut ink = 0;
        for y in top + 52..top + 82 {
            for x in 20..160 {
                let i = (y * width + x) * 4;
                if data[i] < 220 && data[i + 1] < 220 && data[i + 2] < 220 {
                    ink += 1;
                }
            }
        }
        assert!(ink > 20, "译文没画出来 ink={ink}");
        // 混合状态（第一条有译文、第二条无译文）：没有译文的那条候选自己要在 42vp 条内上下居中，
        // 不能贴着顶和带译文的候选词排在同一高度
        let bare = meta
            .hits
            .iter()
            .find(|hit| hit.candidate == 1 && hit.sense.is_none())
            .expect("第二条候选没有命中区");
        let bare_center = bare.y + bare.height / 2.0;
        assert!(
            (bare_center - 42.0).abs() <= 2.0,
            "无译文候选没有上下居中 center={bare_center} hit={bare:?}"
        );

        // 没有译文的候选帧位图也要和工具栏等高，不能缩成一小条露底
        let mut plain = emoji_frame();
        plain.candidates = vec![FrameCandidate::plain("你好")];
        painter.show(&plain);
        let plain_meta = painter
            .paint_with(Some(0), 2.0, false, true, Some(840.0))
            .unwrap();
        assert_eq!(plain_meta.height, 84);
        assert!(plain_meta.width >= 840, "位图宽度至少铺满屏幕 width={}", plain_meta.width);
        // 没有译文时内容在 42vp 条内上下居中：墨迹重心应落在中线附近，不能全挤在上半截
        let rendered = painter.last.as_ref().unwrap();
        let width = rendered.pixmap.width() as usize;
        let top = rendered.content_y as usize;
        let data = rendered.pixmap.data();
        let mut ink = 0usize;
        let mut weighted = 0usize;
        for y in top..top + 84 {
            for x in 20..160 {
                let i = (y * width + x) * 4;
                if data[i] < 220 && data[i + 1] < 220 && data[i + 2] < 220 {
                    ink += 1;
                    weighted += y - top;
                }
            }
        }
        assert!(ink > 20, "候选词没画出来 ink={ink}");
        let center = weighted as f32 / ink as f32;
        assert!(
            (center - 42.0).abs() <= 6.0,
            "没有译文时文字没有上下居中 center={center:.1}"
        );

        // 译文化/延迟到达、不同屏幕密度与字号档下，位图高度必须始终等于工具栏 42vp，
        // 不能因为候选内容多一行译文就把包围盒撑高
        for (density, text_scale) in [
            (2.0, 1.0),
            (3.0, 1.0),
            (3.375, 1.0),
            (3.375, 0.85),
            (3.375, 1.2),
            (3.375, 1.5),
        ] {
            painter.set_appearance("qingjian", text_scale);
            painter.show(&frame);
            let with_translation = painter
                .paint_with(Some(0), density, false, true, None)
                .unwrap();
            let mut plain = emoji_frame();
            plain.candidates = vec![
                FrameCandidate::plain("你好"),
                FrameCandidate::plain("拟好"),
            ];
            painter.show(&plain);
            let without_translation = painter
                .paint_with(Some(0), density, false, true, None)
                .unwrap();
            assert_eq!(
                with_translation.height, without_translation.height,
                "有/无译文位图高度不一致 density={density} text_scale={text_scale}"
            );
            let expected = 42.0 * text_scale.max(1.0) * density;
            assert!(
                (with_translation.height as f32 - expected).abs() <= 1.0,
                "位图高度 {} 偏离工具栏 {expected} density={density} text_scale={text_scale}",
                with_translation.height
            );
        }
    }

    /// 桌面候选窗要带要壳补画的 emoji：词文字矩形是位图像素、字号点与候选字一样大。
    #[test]
    fn desktop_meta_carries_the_emoji_cells() {
        let Ok(mut painter) = StripPainter::new() else {
            eprintln!("没有系统字体，跳过");
            return;
        };
        painter.show(&emoji_frame());
        let meta = painter.paint_desktop(true, Some(0), 0, 2.0, false).unwrap();
        assert_eq!(
            meta.emoji
                .iter()
                .map(|cell| cell.candidate)
                .collect::<Vec<_>>(),
            [1, 2]
        );
        for cell in &meta.emoji {
            assert!(cell.size > 0.0, "{cell:?}");
            assert!(cell.width > 0.0 && cell.height > 0.0, "{cell:?}");
            eprintln!("{cell:?}");
        }
    }
}
