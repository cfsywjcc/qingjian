//! 候选条的画笔：记住最新一帧要显示的内容，壳要画时按宽度倍数与深浅色出一张位图。

use qingjian_render::{FontLibrary, Frame as RenderFrame, Layout, Mode, Rendered, Renderer, Theme};

use super::desktop::{DESKTOP_PAGE, DesktopMeta, desktop_frame, emoji_cells, total_pages};
use super::{StripHit, StripMeta, has_emoji, preedit, rows};
use crate::appearance;
use crate::error::ShellError;
use crate::frame::Frame;

/// 中日同形字按简体选字形；学习语言是日语时译文里的汉字也用简体字形，与桌面端一致。
const LOCALE: &str = "zh-CN";

pub struct StripPainter {
    renderer: Renderer,

    light: Theme,

    dark: Theme,

    /// 字号档：候选字与译文一起的倍数，1 是主题自己的字号。
    text_scale: f32,

    /// 最新一帧要画的内容。
    content: RenderFrame,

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

    /// 记下一帧要显示的拼音、提示与候选。
    pub fn show(&mut self, frame: &Frame) {
        self.emoji = frame
            .candidates
            .iter()
            .enumerate()
            .filter(|(_, candidate)| has_emoji(&candidate.text))
            .map(|(i, candidate)| (i, candidate.text.clone()))
            .collect();
        let rows = rows(&frame.candidates, self.text_scale, |text, size| {
            self.renderer.measure_points(text, size)
        });
        // 联想 / 补全 / 手写帧没有拼音行：放一个空格占住拼音行那一截（同一样式同高），
        // 候选行与组字时从同一个高度开始，条也不会在字底下露出一道位图边。
        // 提示（删词结果）优先。手写态不再往拼音行画「手写 · N 笔」：顶栏工具栏已表明
        // 手写态，那行文字与工具栏叠着显示会重影（2026-12-01），有空格占位时拼音行
        // 点击区域是空的，点了没有副作用。
        let status = if !frame.notice.is_empty() {
            Some(frame.notice.clone())
        } else if frame.preedit.is_empty() && !rows.is_empty() {
            Some(" ".to_owned())
        } else {
            None
        };
        self.content = RenderFrame {
            preedit: (!frame.preedit.is_empty()).then(|| preedit(frame)),
            rows,
            highlighted: None,
            footer: None,
            previous_page: false,
            next_page: false,
            sentence: None,
            status,
            mode: Mode::default(),
            columns: 0,
            column_ems: Vec::new(),
            reversed: false,
        };
    }

    /// 画最新一帧。`scale` 是 dp → 像素的倍数（`displayMetrics.density`）。
    pub fn paint(
        &mut self,
        highlighted: Option<usize>,
        scale: f32,
        dark: bool,
    ) -> Result<StripMeta, ShellError> {
        self.content.highlighted = highlighted.filter(|&i| i < self.content.rows.len());
        let theme = if dark { &self.dark } else { &self.light };
        let rendered = self
            .renderer
            .render(&self.content, Layout::Strip, theme, scale)?;
        let offset = (rendered.content_x, rendered.content_y);
        let background = theme.variable("surface").map_or(0, appearance::argb);
        let meta = StripMeta {
            width: rendered.pixmap.width(),
            height: rendered.pixmap.height(),
            candidates_top: rendered.candidates_top(),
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
            emoji: self.emoji.iter().map(|(index, _)| *index).collect(),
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
        // 渲染器给的候选下标是页内的，折算成整份列表的绝对下标
        for hit in &mut meta.hits {
            hit.candidate += start;
        }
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
