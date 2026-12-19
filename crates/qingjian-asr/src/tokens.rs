//! 识别结果的 BPE 词表与拼字：`tokens.txt` 里 `▁` 是词首空格标记，拼起来后再去掉中文之间、标点前的空格。
//! 去掉空格的两条规则与 sherpa-onnx `RemoveSpaceBetweenCjk` 一致（`docs/design/harmony-local-asr.md`）。

use std::path::Path;

use crate::AsrError;

/// `tokens.txt`：每行 `词 <空格> 编号`，编号从 0 起（0 / 1 是 `<blk>` / `<sos/eos>`）。
pub struct Tokens {
    texts: Vec<String>,
}

impl Tokens {
    pub fn load(path: &Path) -> Result<Self, AsrError> {
        let text = std::fs::read_to_string(path)
            .map_err(|error| AsrError::Model(format!("读不到词表 {}：{error}", path.display())))?;
        let mut pairs: Vec<(usize, String)> = Vec::new();
        for line in text.lines() {
            let line = line.trim_end_matches(['\r', '\n']);
            if line.is_empty() {
                continue;
            }
            let Some((token, id)) = line.rsplit_once(' ') else {
                continue;
            };
            let Ok(id) = id.parse::<usize>() else {
                continue;
            };
            pairs.push((id, token.to_owned()));
        }
        let len = pairs.iter().map(|(id, _)| *id + 1).max().unwrap_or(0);
        if len == 0 {
            return Err(AsrError::Model(format!("词表是空的：{}", path.display())));
        }
        let mut texts = vec![String::new(); len];
        for (id, token) in pairs {
            texts[id] = token;
        }
        Ok(Self { texts })
    }

    pub fn len(&self) -> usize {
        self.texts.len()
    }

    /// 词表里有没有这个编号（越界的编号当空串跳过）。
    pub fn text(&self, id: i64) -> &str {
        usize::try_from(id)
            .ok()
            .and_then(|id| self.texts.get(id))
            .map(String::as_str)
            .unwrap_or("")
    }

    /// 编号串 → 上屏文字：去掉特殊符号，`▁` 换成空格，剪掉首尾空白，再按中文规则合拢空格。
    pub fn decode(&self, ids: &[i64]) -> String {
        let mut raw = String::new();
        for &id in ids {
            let token = self.text(id);
            if token.is_empty() || token == "<blk>" || token == "<sos/eos>" || token == "<unk>" {
                continue;
            }
            for ch in token.chars() {
                raw.push(if ch == '▁' { ' ' } else { ch });
            }
        }
        remove_space_between_cjk(raw.trim())
    }
}

/// 去掉中文字之间和标点前的空格（英文单词之间、英文与中文之间的空格保留）。
fn remove_space_between_cjk(text: &str) -> String {
    let chars: Vec<char> = text.chars().collect();
    if chars.len() < 2 {
        return text.to_owned();
    }
    let mut out = String::with_capacity(text.len());
    out.push(chars[0]);
    for i in 1..chars.len() {
        if chars[i] == ' '
            && i + 1 < chars.len()
            && ((is_cjk_without_word_space(chars[i - 1])
                && is_cjk_without_word_space(chars[i + 1]))
                || is_punct(chars[i + 1]))
        {
            continue;
        }
        out.push(chars[i]);
    }
    out
}

/// 不用空格分词的文字（汉字、假名等）；韩文（Hangul）按词加空格，不算在内。
fn is_cjk_without_word_space(ch: char) -> bool {
    let cp = ch as u32;
    let cjk = (0x1100..=0x11FF).contains(&cp)
        || (0x2E80..=0xA4CF).contains(&cp)
        || (0xA840..=0xD7AF).contains(&cp)
        || (0xF900..=0xFAFF).contains(&cp)
        || (0xFE30..=0xFE4F).contains(&cp)
        || (0xFF65..=0xFFDC).contains(&cp)
        || (0x20000..=0x2FFFF).contains(&cp);
    let hangul = (0x1100..=0x11FF).contains(&cp)
        || (0x3130..=0x318F).contains(&cp)
        || (0xA960..=0xA97F).contains(&cp)
        || (0xAC00..=0xD7A3).contains(&cp)
        || (0xD7B0..=0xD7FF).contains(&cp)
        || (0xFFA0..=0xFFDC).contains(&cp);
    cjk && !hangul
}

fn is_punct(ch: char) -> bool {
    let cp = ch as u32;
    (0x21..=0x2F).contains(&cp)
        || (0x3A..=0x40).contains(&cp)
        || (0x5B..=0x60).contains(&cp)
        || (0x7B..=0x7E).contains(&cp)
        || (0x3000..=0x303F).contains(&cp)
        || (0xFF01..=0xFF0F).contains(&cp)
        || (0xFF1A..=0xFF20).contains(&cp)
        || (0xFF3B..=0xFF40).contains(&cp)
        || (0xFF5B..=0xFF65).contains(&cp)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn table() -> Tokens {
        Tokens {
            texts: vec![
                "<blk>".into(),
                "<sos/eos>".into(),
                "▁".into(),
                "▁，".into(),
                "▁昨".into(),
                "▁天".into(),
                "▁mo".into(),
                "n".into(),
                "da".into(),
                "y".into(),
                "▁is".into(),
                "▁礼".into(),
                "▁拜".into(),
            ],
        }
    }

    #[test]
    fn joins_bpe_tokens_and_collapses_cjk_spaces() {
        let tokens = table();
        let ids = [4, 5, 6, 7, 8, 9, 3, 10, 11, 12];
        assert_eq!(tokens.decode(&ids), "昨天 monday， is 礼拜");
    }
}
