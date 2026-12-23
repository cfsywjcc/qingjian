//! 桌面候选窗浮层（ohos M7.2）：同一份候选按页切片，交渲染器画成竖排 / 横排候选窗位图。
//! 切片与页码在这里算，位图与命中区由 [`super::StripPainter::paint_desktop`] 出。

use qingjian_render::{Frame as RenderFrame, Row, WordBox};

use super::StripHit;
use serde::Serialize;

/// 桌面候选窗一页的候选数（竖排一页 9 行、横排一屏 9 个）。
pub const DESKTOP_PAGE: usize = 9;

/// 桌面候选窗里要壳自己补画的彩色 emoji：词文字那块矩形（位图像素）、字号（点）与文字。
#[derive(Debug, Serialize)]
pub struct EmojiCell {
    /// 整份候选列表的绝对下标。
    pub candidate: usize,

    pub text: String,

    pub x: f32,

    pub y: f32,

    pub width: f32,

    pub height: f32,

    /// 字号（点）：与 vp 同值，壳按它画 Text 与候选字一样大。
    pub size: f32,
}

/// 画完一帧桌面候选窗交给壳的说明（JSON 过 JNI）；像素另经 `copy_candidates` 拷进壳的缓冲区。
#[derive(Debug, Serialize)]
pub struct DesktopMeta {
    /// 位图像素宽高；像素是预乘 RGBA。
    pub width: u32,

    pub height: u32,

    /// 主题的底色（ARGB），位图没铺满的地方壳用它填。
    pub background: u32,

    /// 可点区域，译文在前（先命中）；`candidate` 已折算成整份候选列表的绝对下标，
    /// 壳直接 `select(candidate)` 就行。
    pub hits: Vec<StripHit>,

    /// 候选词里有 emoji 的：渲染器画不出彩色 emoji，词的位置上只画了全角空格占位，
    /// 壳按这里的矩形与字号自己画。
    pub emoji: Vec<EmojiCell>,
}

/// 一页里要补画的 emoji：`emoji` 是整份列表的（下标，文字），`words` 是这一页的词文字矩形
/// （页内下标）；`start` 是这一页在整份列表里的起始下标，`offset` 是内容区在位图里的偏移。
/// 找不到词矩形的（布局退化）不画。
pub fn emoji_cells(
    emoji: &[(usize, String)],
    words: &[WordBox],
    start: usize,
    offset: (u32, u32),
) -> Vec<EmojiCell> {
    emoji
        .iter()
        .filter(|(index, _)| (start..start + DESKTOP_PAGE).contains(index))
        .filter_map(|(index, text)| {
            let word = words.iter().find(|word| word.candidate + start == *index)?;
            Some(EmojiCell {
                candidate: *index,
                text: text.clone(),
                x: word.x + offset.0 as f32,
                y: word.y + offset.1 as f32,
                width: word.width,
                height: word.height,
                size: word.size,
            })
        })
        .collect()
}

/// 整份候选按一页 [`DESKTOP_PAGE`] 个能切几页（至少一页）。
pub fn total_pages(rows: usize) -> usize {
    rows.div_ceil(DESKTOP_PAGE).max(1)
}

/// 桌面候选窗的一帧：整份 rows 按页切片、页内重新编号（1–9）、页码与翻页旗标、
/// 高亮折算成页内下标。`page` 从 0 起，超出按最后一页算；`highlighted` 是整份列表的
/// 绝对下标。候选条不印序号（rows 的 `index` 已清空），桌面候选窗要印 1–9。
pub fn desktop_frame(
    content: &RenderFrame,
    page: usize,
    highlighted: Option<usize>,
) -> RenderFrame {
    let total = total_pages(content.rows.len());
    let page = page.min(total - 1);
    let start = page * DESKTOP_PAGE;
    let mut rows: Vec<Row> = content.rows[start..]
        .iter()
        .take(DESKTOP_PAGE)
        .enumerate()
        .map(|(i, row)| {
            let mut row = row.clone();
            row.index = (i + 1).to_string();
            row
        })
        .collect();
    // 最后一页不足一页时补空行占位：位图高度始终按一页算，壳把窗口贴到位图尺寸时不会缩成一截畸形
    while rows.len() < DESKTOP_PAGE {
        let mut blank = Row::plain(rows.len(), "");
        blank.index.clear();
        rows.push(blank);
    }
    RenderFrame {
        preedit: content.preedit.clone(),
        rows,
        highlighted: highlighted
            .and_then(|i| i.checked_sub(start))
            .filter(|i| *i < DESKTOP_PAGE),
        // 单页不印页码
        footer: (total > 1).then(|| format!("{}/{}", page + 1, total)),
        previous_page: page > 0,
        next_page: page + 1 < total,
        sentence: content.sentence.clone(),
        // 候选条的「空格占位」是条形布局的撑高招，桌面窗不需要；真正的提示（删词结果）保留
        status: content
            .status
            .as_ref()
            .filter(|text| text.as_str() != " ")
            .cloned(),
        mode: content.mode.clone(),
        columns: content.columns,
        column_ems: content.column_ems.clone(),
        reversed: content.reversed,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use qingjian_render::Row;

    fn frame_with(rows: usize) -> RenderFrame {
        RenderFrame {
            preedit: None,
            rows: (0..rows)
                .map(|i| {
                    let mut row = Row::plain(i, "候选");
                    row.index.clear();
                    row
                })
                .collect(),
            highlighted: None,
            footer: None,
            previous_page: false,
            next_page: false,
            sentence: None,
            status: None,
            mode: Default::default(),
            columns: 0,
            column_ems: Vec::new(),
            reversed: false,
        }
    }

    #[test]
    fn empty_list_is_one_page() {
        assert_eq!(total_pages(0), 1);
        assert_eq!(total_pages(1), 1);
        assert_eq!(total_pages(DESKTOP_PAGE), 1);
        assert_eq!(total_pages(DESKTOP_PAGE + 1), 2);
    }

    #[test]
    fn page_out_of_range_clamps_to_the_last() {
        let content = frame_with(11);
        let frame = desktop_frame(&content, 5, None);
        // 末页补空行占位，位图高度始终按一页算（不然窗口会缩成一截畸形）
        assert_eq!(frame.rows.len(), DESKTOP_PAGE);
        assert_eq!(frame.rows[0].text, "候选");
        assert_eq!(frame.rows[1].text, "候选");
        assert!(frame.rows[2..].iter().all(|row| row.text.is_empty() && row.index.is_empty()));
        assert!(frame.previous_page);
        assert!(!frame.next_page);
        assert_eq!(frame.footer.as_deref(), Some("2/2"));
    }

    #[test]
    fn rows_are_renumbered_from_one_per_page() {
        let content = frame_with(DESKTOP_PAGE + 3);
        let second = desktop_frame(&content, 1, None);
        assert_eq!(second.rows.len(), DESKTOP_PAGE);
        assert_eq!(second.rows[0].index, "1");
        assert_eq!(second.rows[2].index, "3");
        assert!(second.rows[3..].iter().all(|row| row.index.is_empty()));
    }

    #[test]
    fn page_flags_and_footer_follow_the_page() {
        let content = frame_with(DESKTOP_PAGE * 2);
        let first = desktop_frame(&content, 0, None);
        assert!(!first.previous_page);
        assert!(first.next_page);
        assert_eq!(first.footer.as_deref(), Some("1/2"));
        let second = desktop_frame(&content, 1, None);
        assert!(second.previous_page);
        assert!(!second.next_page);
        assert_eq!(second.footer.as_deref(), Some("2/2"));
    }

    #[test]
    fn single_page_has_no_footer() {
        let content = frame_with(5);
        let frame = desktop_frame(&content, 0, None);
        assert!(frame.footer.is_none());
        assert!(!frame.previous_page);
        assert!(!frame.next_page);
    }

    #[test]
    fn highlight_is_relative_to_the_page() {
        let content = frame_with(DESKTOP_PAGE * 2);
        assert_eq!(desktop_frame(&content, 1, Some(10)).highlighted, Some(1));
        // 别页的绝对下标不高亮
        assert_eq!(desktop_frame(&content, 1, Some(5)).highlighted, None);
        assert_eq!(
            desktop_frame(&content, 0, Some(DESKTOP_PAGE)).highlighted,
            None
        );
        assert_eq!(desktop_frame(&content, 0, None).highlighted, None);
    }

    #[test]
    fn strip_space_placeholder_does_not_reach_the_desktop_window() {
        let mut content = frame_with(5);
        content.status = Some(" ".to_owned());
        assert_eq!(desktop_frame(&content, 0, None).status, None);
        content.status = Some("删掉了一个词".to_owned());
        assert_eq!(
            desktop_frame(&content, 0, None).status,
            Some("删掉了一个词".to_owned())
        );
    }

    fn word(candidate: usize) -> WordBox {
        WordBox {
            candidate,
            x: 10.0 + candidate as f32,
            y: 20.0,
            width: 16.0,
            height: 18.0,
            size: 16.0,
        }
    }

    #[test]
    fn emoji_cells_take_the_word_box_of_their_own_page() {
        let emoji = vec![(1, "😄".to_owned()), (DESKTOP_PAGE + 1, "🎉".to_owned())];
        let words = vec![word(0), word(1)];
        let cells = emoji_cells(&emoji, &words, 0, (4, 3));
        assert_eq!(cells.len(), 1);
        assert_eq!(cells[0].candidate, 1);
        assert_eq!(cells[0].text, "😄");
        // 位图像素 = 词文字矩形 + 内容区偏移
        assert_eq!((cells[0].x, cells[0].y), (15.0, 23.0));
        assert_eq!(
            (cells[0].width, cells[0].height, cells[0].size),
            (16.0, 18.0, 16.0)
        );
        // 第二页的 emoji 按页内下标找词文字
        let cells = emoji_cells(&emoji, &words, DESKTOP_PAGE, (0, 0));
        assert_eq!(cells.len(), 1);
        assert_eq!(cells[0].candidate, DESKTOP_PAGE + 1);
        assert_eq!(cells[0].text, "🎉");
        assert_eq!(cells[0].x, 11.0);
    }

    #[test]
    fn emoji_without_a_word_box_is_not_drawn() {
        let emoji = vec![(2, "😄".to_owned())];
        assert!(emoji_cells(&emoji, &[word(1)], 0, (0, 0)).is_empty());
    }
}
