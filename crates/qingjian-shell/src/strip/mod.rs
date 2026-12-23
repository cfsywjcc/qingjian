//! 候选条：把帧里的候选换成渲染器的行，画成位图交给壳贴（见 `docs/design/rendering.md`）。

mod desktop;
mod hit;
mod meta;
mod painter;

use qingjian_render::{Preedit, PreeditSegment, PreeditStyle, Row, Tone};

use crate::frame::{Frame, FrameCandidate};

pub use self::desktop::{
    DESKTOP_PAGE, DesktopMeta, EmojiCell, desktop_frame, emoji_cells, total_pages,
};
pub use self::hit::StripHit;
pub use self::meta::StripMeta;
pub use self::painter::StripPainter;

/// 候选条译文一行最宽（点），超出的截断加省略号；与主题里候选条的译文字号一起定。
const MAX_GLOSS_WIDTH: f32 = 120.0;

/// 桌面候选窗译文一行最宽（点）：比虚拟键盘候选条宽一些，放得下两个义项（`adv. certainly · surely`），对齐 PC。
const DESKTOP_GLOSS_WIDTH: f32 = 160.0;

/// 候选条译文的字号（点），与主题 `strip_cell` 里的一致，截断时量宽度用。
const GLOSS_SIZE: f32 = 11.5;

/// 候选下面的译文（词性 + 释义），长的截断。`desktop` 为真（桌面候选窗）时显示最多两条，
/// 多条之间用「 · 」分隔，同 PC；虚拟键盘候选条只画第一条——更多的可以长按看气泡。
/// `text_scale` 是设置里的字号档，宽度与字号一起放大。
fn rows(
    candidates: &[FrameCandidate],
    text_scale: f32,
    desktop: bool,
    mut measure: impl FnMut(&str, f32) -> f32,
) -> Vec<Row> {
    let base_width = if desktop { DESKTOP_GLOSS_WIDTH } else { MAX_GLOSS_WIDTH };
    let (room, size) = (base_width * text_scale, GLOSS_SIZE * text_scale);
    let sense_limit = if desktop { 2 } else { 1 };
    candidates
        .iter()
        .enumerate()
        .map(|(i, candidate)| {
            // emoji 由壳在词的位置上画，这里只占位：系统字体画得出彩色 emoji 时两份会叠成重影（#902）
            let emoji = has_emoji(&candidate.text);
            let text = if emoji {
                emoji_placeholder(&candidate.text)
            } else {
                candidate.text.clone()
            };
            let mut row = Row::plain(i, text);
            if !emoji {
                row.diff = candidate.diff.clone();
            }
            row.index.clear();
            row.cloud = candidate.cloud;
            let mut left = room;
            let mut first_pos: Option<&str> = None;
            for (index, sense) in candidate.senses.iter().take(sense_limit).enumerate() {
                if index > 0 {
                    row.annotation.push((" · ".to_owned(), Tone::Separator));
                    left -= measure(" · ", size);
                }
                // 第二条与第一条词性相同就省掉重复的 adv. / n.，把宽度留给译词
                if let Some(pos) = sense.pos.filter(|pos| index == 0 || first_pos != Some(*pos)) {
                    let label = format!("{pos} ");
                    left -= measure(&label, size);
                    row.annotation.push((label, Tone::Pos));
                }
                if index == 0 {
                    first_pos = sense.pos;
                }
                let gloss = fit(&sense.text, left, |text| measure(text, size));
                left -= measure(&gloss, size);
                let tone = if sense.fresh {
                    Tone::Fresh
                } else {
                    Tone::Gloss
                };
                row.annotation.push((gloss, tone));
            }
            row
        })
        .collect()
}

/// 拼音行：九宫格选定的那几个字（[`Frame::preedit_pinned`]）一段画下划线，前后照常。
fn preedit(frame: &Frame) -> Preedit {
    let chars: Vec<char> = frame.preedit.chars().collect();
    let end = frame.preedit_pinned.1.min(chars.len());
    let start = frame.preedit_pinned.0.min(end);
    let segments = [
        (0, start, PreeditStyle::Typed),
        (start, end, PreeditStyle::Pinned),
        (end, chars.len(), PreeditStyle::Typed),
    ]
    .into_iter()
    .filter(|(from, to, _)| from < to)
    .map(|(from, to, style)| PreeditSegment {
        text: chars[from..to].iter().collect(),
        style,
    })
    .collect();
    Preedit {
        segments,
        cursor: frame.preedit_cursor,
    }
}

/// 放不下 `room` 点宽就从尾部去字加「…」。
fn fit(text: &str, room: f32, mut width: impl FnMut(&str) -> f32) -> String {
    if width(text) <= room {
        return text.to_owned();
    }
    let mut chars: Vec<char> = text.chars().collect();
    while !chars.is_empty() {
        chars.pop();
        let candidate: String = chars.iter().collect::<String>() + "…";
        if width(&candidate) <= room {
            return candidate;
        }
    }
    String::from("…")
}

/// 文本里有没有要按彩色 emoji 画的字：象形符号区、杂项技术符号（⌚⌛⏰ 这些默认就是 emoji，不带 FE0F）、
/// 杂项符号、变体选择符 U+FE0F。
fn has_emoji(text: &str) -> bool {
    text.chars().any(|c| {
        matches!(c as u32,
            0x1F000..=0x1FAFF | 0x2300..=0x23FF | 0x2600..=0x27BF | 0x2B00..=0x2BFF | 0xFE0F)
    })
}

/// emoji 候选的占位：每个看得见的 emoji 一个全角空格，与壳画的 emoji 差不多宽。
/// 连接符、变体选择符、肤色、标签与键帽组合符不占位，国旗的两个区域指示符算一个。
fn emoji_placeholder(text: &str) -> String {
    let mut regional = 0;
    let count = text
        .chars()
        .filter(|&c| match c as u32 {
            0x200D | 0xFE0E | 0xFE0F | 0x20E3 | 0x1F3FB..=0x1F3FF | 0xE0020..=0xE007F => false,
            0x1F1E6..=0x1F1FF => {
                regional += 1;
                regional % 2 == 1
            }
            _ => true,
        })
        .count();
    "\u{3000}".repeat(count.max(1))
}

#[cfg(test)]
mod tests;
