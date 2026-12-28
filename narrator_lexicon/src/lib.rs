//! The narrator's text pipeline and its pronunciation lexicon.
//!
//! The pipeline mirrors `phonemizer.phonemize(text, lang, preserve_punctuation=True,
//! with_stress=True)` as `kokoro_onnx.Tokenizer.phonemize` calls it: punctuation marks are cut
//! out of the text, each punctuation-free CHUNK is phonemized on its own, and the marks are put
//! back where they were. Because a chunk is phonemized in isolation, a table keyed by exact chunk
//! text reproduces the phonemizer bit for bit; `data/lexicon.tsv` is that table, generated ahead
//! of time by `narrator_lexicon_gen` so that no phonemizer ships with the game.

mod lexicon;

use std::collections::VecDeque;

pub use lexicon::{Lexicon, LANGUAGES};

/// The marks phonemizer's `Punctuation.default_marks()` preserves.
const PUNCTUATION_MARKS: &str = ";:,.!?¡¿—…\"«»“”(){}[]";
/// Marks that double as decimal separators: they stay inside a number (`1,5`).
const DECIMAL_SEPARATORS: &str = ",.";

/// The lines of `text` that are phonemized, each on its own; blank lines say nothing.
fn spoken_lines(text: &str) -> impl Iterator<Item = &str> {
    text.split('\n')
        .map(|line| line.trim_matches(['\n', '\r']))
        .filter(|line| !line.trim().is_empty())
}

/// Every punctuation-free chunk of `text`, in reading order — the lexicon's keys.
pub fn chunks(text: &str) -> Vec<String> {
    spoken_lines(text)
        .flat_map(|line| preserve_punctuation(line).0)
        .collect()
}

/// `phonemizer.phonemize` over `text`, before any vocabulary filter, with `chunk_phonemes`
/// supplying the RAW phonemizer output of one chunk. Multi-line input is phonemized line by line
/// and concatenated, the `\n` joins phonemizer makes being dropped by that filter anyway.
pub fn phonemize_with(
    text: &str,
    mut chunk_phonemes: impl FnMut(&str) -> Result<String, String>,
) -> Result<String, String> {
    assemble(text, |chunk| {
        chunk_phonemes(chunk).map(|raw| postprocess_line(&raw))
    })
}

/// The shared pipeline over chunk phonemes that are ALREADY [`postprocess_line`]d.
fn assemble(
    text: &str,
    mut processed: impl FnMut(&str) -> Result<String, String>,
) -> Result<String, String> {
    let mut out = String::new();
    for line in spoken_lines(text) {
        let (chunks, marks) = preserve_punctuation(line);
        let phonemized = chunks
            .iter()
            .map(|chunk| processed(chunk))
            .collect::<Result<Vec<_>, _>>()?;
        out.push_str(&restore_punctuation(phonemized, marks).concat());
    }
    Ok(out)
}

/// `EspeakBackend._postprocess_line` with `strip=False`, stress kept, no tie: every word ends
/// up followed by exactly one space, and the `_` phone separators are removed.
pub fn postprocess_line(line: &str) -> String {
    let line = line.trim().replace('\n', " ").replace("  ", " ");
    // `re.sub(r'_+', '_')` then `re.sub(r'_ ', ' ')`.
    let mut collapsed = String::with_capacity(line.len());
    let mut prev_underscore = false;
    for c in line.chars() {
        if c == '_' {
            if !prev_underscore {
                collapsed.push('_');
            }
            prev_underscore = true;
        } else {
            collapsed.push(c);
            prev_underscore = false;
        }
    }
    let line = collapsed.replace("_ ", " ");
    let mut out = String::new();
    for word in line.split(' ') {
        // `word.strip()`, then `+ '_'` and `.replace('_', '')` cancel out.
        out.push_str(word.trim().replace('_', "").as_str());
        out.push(' ');
    }
    out
}

#[derive(Debug, Clone, PartialEq)]
enum Position {
    Begin,
    Inside,
    End,
    Alone,
}

#[derive(Debug, Clone)]
struct Mark {
    text: String,
    position: Position,
}

fn is_mark_char(chars: &[char], i: usize) -> bool {
    let c = chars[i];
    if PUNCTUATION_MARKS.contains(c) && !DECIMAL_SEPARATORS.contains(c) {
        return true;
    }
    if DECIMAL_SEPARATORS.contains(c) {
        // A decimal separator is a mark unless it sits between two digits.
        let digit_before = i > 0 && chars[i - 1].is_ascii_digit();
        let digit_after = i + 1 < chars.len() && chars[i + 1].is_ascii_digit();
        return !(digit_before && digit_after);
    }
    false
}

/// `Punctuation.preserve` for one line: the text chunks (empties dropped) and the marks.
fn preserve_punctuation(line: &str) -> (Vec<String>, Vec<Mark>) {
    let chars: Vec<char> = line.chars().collect();
    // Each match is the maximal run of whitespace and marks that contains a mark.
    let mut matches: Vec<(usize, usize)> = Vec::new();
    let mut i = 0;
    while i < chars.len() {
        if chars[i].is_whitespace() || is_mark_char(&chars, i) {
            let start = i;
            let mut has_mark = false;
            while i < chars.len() && (chars[i].is_whitespace() || is_mark_char(&chars, i)) {
                if !chars[i].is_whitespace() {
                    has_mark = true;
                }
                i += 1;
            }
            if has_mark {
                matches.push((start, i));
            }
        } else {
            i += 1;
        }
    }
    if matches.is_empty() {
        return (vec![line.to_string()], Vec::new());
    }
    let slice = |(a, b): (usize, usize)| chars[a..b].iter().collect::<String>();
    if matches.len() == 1 && matches[0] == (0, chars.len()) {
        return (
            Vec::new(),
            vec![Mark {
                text: line.to_string(),
                position: Position::Alone,
            }],
        );
    }
    let mut marks = Vec::new();
    let last = matches.len() - 1;
    for (n, &m) in matches.iter().enumerate() {
        let position = if n == 0 && m.0 == 0 {
            Position::Begin
        } else if n == last && m.1 == chars.len() {
            Position::End
        } else {
            Position::Inside
        };
        marks.push(Mark {
            text: slice(m),
            position,
        });
    }
    // Split the line at the first remaining occurrence of each mark's text.
    let mut chunks = Vec::new();
    let mut rest = line.to_string();
    for mark in &marks {
        match rest.find(&mark.text) {
            Some(at) => {
                chunks.push(rest[..at].to_string());
                rest = rest[at + mark.text.len()..].to_string();
            }
            None => chunks.push(String::new()),
        }
    }
    chunks.push(rest);
    (
        chunks.into_iter().filter(|c| !c.is_empty()).collect(),
        marks,
    )
}

/// `Punctuation.restore` for a single line with `strip=False` and `sep.word == " "`.
fn restore_punctuation(text: Vec<String>, marks: Vec<Mark>) -> Vec<String> {
    let mut text: VecDeque<String> = text.into();
    let mut marks: VecDeque<Mark> = marks.into();
    let mut out: Vec<String> = Vec::new();
    // Marks all carry line index 0 here, so `pos` only matters once an End mark advances it.
    let mut pos = 0usize;
    while !text.is_empty() || !marks.is_empty() {
        if marks.is_empty() {
            for mut line in text.drain(..) {
                if !line.ends_with(' ') {
                    line.push(' ');
                }
                out.push(line);
            }
        } else if text.is_empty() {
            out.push(marks.drain(..).map(|m| m.text).collect::<String>());
        } else if pos == 0 {
            let mark = marks.pop_front().expect("checked non-empty");
            if let Some(head) = text.front_mut() {
                if head.ends_with(' ') {
                    head.pop();
                }
            }
            match mark.position {
                Position::Begin => {
                    if let Some(head) = text.front_mut() {
                        *head = format!("{}{}", mark.text, head);
                    }
                }
                Position::End => {
                    let head = text.pop_front().expect("checked non-empty");
                    let tail = if mark.text.ends_with(' ') { "" } else { " " };
                    out.push(format!("{head}{}{tail}", mark.text));
                    pos += 1;
                }
                Position::Alone => {
                    let tail = if mark.text.ends_with(' ') { "" } else { " " };
                    out.push(format!("{}{tail}", mark.text));
                    pos += 1;
                }
                Position::Inside => {
                    if text.len() == 1 {
                        if let Some(head) = text.front_mut() {
                            head.push_str(&mark.text);
                        }
                    } else {
                        let first = text.pop_front().expect("checked non-empty");
                        if let Some(head) = text.front_mut() {
                            *head = format!("{first}{}{head}", mark.text);
                        }
                    }
                }
            }
        } else {
            out.push(text.pop_front().expect("checked non-empty"));
            pos += 1;
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn punctuation_round_trips_around_chunks() {
        let (chunks, marks) = preserve_punctuation("Hello, brave world.");
        assert_eq!(chunks, vec!["Hello", "brave world"]);
        assert_eq!(marks.len(), 2);
        assert_eq!(marks[0].position, Position::Inside);
        assert_eq!(marks[1].position, Position::End);
        let restored = restore_punctuation(vec!["a ".into(), "b c ".into()], marks);
        assert_eq!(restored.concat(), "a, b c. ");
    }

    #[test]
    fn a_decimal_separator_between_digits_is_not_a_mark() {
        let (chunks, marks) = preserve_punctuation("1.5 days");
        assert_eq!(chunks, vec!["1.5 days"]);
        assert!(marks.is_empty());
    }

    #[test]
    fn a_line_of_only_punctuation_comes_back_alone() {
        let (chunks, marks) = preserve_punctuation("...");
        assert!(chunks.is_empty());
        assert_eq!(restore_punctuation(Vec::new(), marks).concat(), "...");
    }

    #[test]
    fn lines_are_phonemized_apart_and_blank_ones_skipped() {
        assert_eq!(chunks("One, two\r\n\nthree."), vec!["One", "two", "three"]);
        let got = phonemize_with("a, b\nc", |chunk| Ok(chunk.to_uppercase()));
        assert_eq!(got.as_deref(), Ok("A, B C "));
    }
}
