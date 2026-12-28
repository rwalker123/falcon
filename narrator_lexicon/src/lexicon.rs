//! The pronunciation table: chunk text → phonemes per language.

use std::collections::BTreeMap;

use crate::assemble;

/// The languages a row carries, in the data file's column order.
pub const LANGUAGES: [&str; 2] = ["en-gb", "en-us"];

/// Separates the columns of a data row.
const COLUMN_SEPARATOR: char = '\t';
/// Starts a header line. A row is told apart by its separators, so a chunk may start with it.
const COMMENT_PREFIX: char = '#';

const EMBEDDED: &str = include_str!("../data/lexicon.tsv");

/// Pronunciations generated ahead of time, keyed by exact chunk text (see [`crate::chunks`]).
#[derive(Debug, Clone)]
pub struct Lexicon {
    rows: BTreeMap<String, [String; LANGUAGES.len()]>,
}

impl Lexicon {
    /// The table shipped in the binary.
    pub fn embedded() -> Self {
        Self::parse(EMBEDDED).expect("the embedded narrator lexicon is well formed")
    }

    /// Parse `chunk<TAB>en-gb<TAB>en-us` rows under `#` header lines.
    pub fn parse(data: &str) -> Result<Self, String> {
        let mut rows = BTreeMap::new();
        for (index, line) in data.lines().enumerate() {
            let is_comment = line.starts_with(COMMENT_PREFIX) && !line.contains(COLUMN_SEPARATOR);
            if line.is_empty() || is_comment {
                continue;
            }
            let number = index + 1;
            let mut columns = line.split(COLUMN_SEPARATOR);
            let chunk = columns.next().unwrap_or_default();
            let phonemes: Vec<String> = columns.map(str::to_string).collect();
            let phonemes: [String; LANGUAGES.len()] = phonemes
                .try_into()
                .map_err(|_| format!("lexicon line {number} has the wrong number of columns"))?;
            if rows.insert(chunk.to_string(), phonemes).is_some() {
                return Err(format!("lexicon line {number} repeats {chunk:?}"));
            }
        }
        Ok(Self { rows })
    }

    /// The chunks the table holds, sorted.
    pub fn chunks(&self) -> impl Iterator<Item = &str> {
        self.rows.keys().map(String::as_str)
    }

    /// The stored phonemes of one chunk in `lang`.
    pub fn get(&self, chunk: &str, lang: &str) -> Option<&str> {
        let column = LANGUAGES.iter().position(|known| *known == lang)?;
        self.rows.get(chunk).map(|row| row[column].as_str())
    }

    /// The phonemes of `text`, before any vocabulary filter. A chunk the table does not hold is
    /// an error naming it: a pronunciation is never guessed.
    pub fn phonemize(&self, text: &str, lang: &str) -> Result<String, String> {
        if !LANGUAGES.contains(&lang) {
            return Err(format!("the narrator lexicon has no language {lang:?}"));
        }
        assemble(text, |chunk| {
            self.get(chunk, lang)
                .map(str::to_string)
                .ok_or_else(|| format!("no {lang} pronunciation for {chunk:?}"))
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TABLE: &str = "# header\nHello\th1 \th2 \nworld\tw1 \tw2 \n";

    #[test]
    fn known_chunks_are_looked_up_per_language_and_keep_their_marks() {
        let lexicon = Lexicon::parse(TABLE).unwrap();
        assert_eq!(
            lexicon.phonemize("Hello, world.", "en-gb").as_deref(),
            Ok("h1, w1. ")
        );
        assert_eq!(lexicon.get("world", "en-us"), Some("w2 "));
    }

    #[test]
    fn an_unknown_chunk_or_language_is_an_error_naming_it() {
        let lexicon = Lexicon::parse(TABLE).unwrap();
        let err = lexicon.phonemize("Hello, there.", "en-gb").unwrap_err();
        assert!(err.contains("\"there\""), "{err}");
        assert!(lexicon.phonemize("Hello", "fr").is_err());
    }

    #[test]
    fn a_short_or_repeated_row_is_refused() {
        assert!(Lexicon::parse("Hello\th1 \n").is_err());
        assert!(Lexicon::parse("a\tb\tc\na\tb\tc\n").is_err());
    }

    #[test]
    fn the_embedded_table_parses() {
        Lexicon::embedded();
    }
}
