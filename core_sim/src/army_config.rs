//! Data-driven content for the order of battle (`.claude/rules/core_sim/battles.md` -> "The order of
//! battle").
//!
//! Loaded from `data/army_config.json`: the **naming ladders** (each faction names its unit levels
//! by one; a start archetype's `unit_ladder` picks it) the words a guard, a city's guard and a war party are named with, and the three levers of a
//! people learning unit sizes (`battles_per_size`, `guard_cap_tribe`, `guard_cap_city`). **The words are
//! CONTENT** - the engine names no ladder word.
//!
//! Strict, like every config: unknown keys are refused, every ladder must be non-empty with distinct
//! non-blank words, and the shared boot seam ([`crate::config_load`]) panics on a file that is there
//! and wrong.

use std::{
    collections::{BTreeMap, BTreeSet},
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
};

use bevy::prelude::Resource;
use serde::Deserialize;
use thiserror::Error;

use crate::config_load::{load_config_from_env, ConfigLoadError};

pub const BUILTIN_ARMY_CONFIG: &str = include_str!("data/army_config.json");

/// Root army configuration.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ArmyConfig {
    /// Ladder id -> the word for each level, level 0 first. A level past the end reads the last word.
    pub ladders: BTreeMap<String, Vec<String>>,
    /// The word a guard's name ends in: `<tribe name> <guard_word>`.
    pub guard_word: String,
    /// The word a city's guard names the city with: `<city name> <city_word> <guard_word>`.
    pub city_word: String,
    /// The word a war party's name ends in: `<band name> <war_party_word>`.
    pub war_party_word: String,
    /// **Battles a people's soldiers and war parties must fight to learn each unit size above
    /// Squad.** Every multiple of it adds one to the sizes a people has learned.
    pub battles_per_size: u32,
    /// The ladder index a **tribe's** guard stops at (`2` = the third word, Company on `modern`),
    /// clamped to the ladder's last index.
    pub guard_cap_tribe: u8,
    /// The ladder index a **city's** guard stops at (`3` = Battalion on `modern`), clamped to the
    /// ladder's last index.
    pub guard_cap_city: u8,
    /// **The most muster points one people may keep** (`muster_add` past it is refused).
    pub muster_points_max: u32,
    /// **The longest a muster point's name may be**, in characters.
    pub muster_name_max_chars: u32,
}

impl Default for ArmyConfig {
    fn default() -> Self {
        Self::from_json_str(BUILTIN_ARMY_CONFIG)
            .expect("builtin army config should parse and validate")
    }
}

impl ArmyConfig {
    pub fn builtin() -> Arc<Self> {
        Arc::new(Self::default())
    }

    /// Parse **and validate**.
    pub fn from_json_str(json: &str) -> Result<Self, ArmyConfigError> {
        let config: Self = serde_json::from_str(json)?;
        config.validate().map_err(ArmyConfigError::Invalid)?;
        Ok(config)
    }

    pub fn from_file(path: &Path) -> Result<Self, ArmyConfigError> {
        let contents = fs::read_to_string(path).map_err(|source| ArmyConfigError::Read {
            path: path.to_path_buf(),
            source,
        })?;
        Self::from_json_str(&contents)
    }

    fn validate(&self) -> Result<(), String> {
        if self.ladders.is_empty() {
            return Err("ladders must define at least one naming ladder".to_string());
        }
        for (name, word) in [
            ("guard_word", &self.guard_word),
            ("city_word", &self.city_word),
            ("war_party_word", &self.war_party_word),
        ] {
            if word.trim().is_empty() {
                return Err(format!("{name} must not be blank"));
            }
        }
        if self.muster_points_max == 0 {
            return Err("muster_points_max must be at least 1".to_string());
        }
        if self.muster_name_max_chars == 0 {
            return Err("muster_name_max_chars must be at least 1".to_string());
        }
        if self.battles_per_size == 0 {
            return Err("battles_per_size must be at least 1".to_string());
        }
        for (id, words) in &self.ladders {
            if id.trim().is_empty() {
                return Err("a ladder id must not be blank".to_string());
            }
            if words.is_empty() {
                return Err(format!("ladder `{id}` has no words"));
            }
            let mut seen = BTreeSet::new();
            for word in words {
                if word.trim().is_empty() {
                    return Err(format!("ladder `{id}` has a blank word"));
                }
                if !seen.insert(word.as_str()) {
                    return Err(format!("ladder `{id}` repeats the word `{word}`"));
                }
            }
        }
        Ok(())
    }

    /// The ladder `id` names, level 0 first.
    pub fn ladder(&self, id: &str) -> Option<&[String]> {
        self.ladders.get(id).map(Vec::as_slice)
    }

    /// **Every word of ladder `id`** in level order (index = level), reading an unknown ladder as
    /// the first one, as [`Self::level_word`] does.
    pub fn ladder_words(&self, id: &str) -> Vec<String> {
        self.ladder(id)
            .or_else(|| self.ladders.values().next().map(Vec::as_slice))
            .expect("validate guarantees at least one ladder")
            .to_vec()
    }

    /// **The highest level index on ladder `id`** (its last word's index), reading an unknown
    /// ladder as the first one, as [`Self::level_word`] does.
    pub fn top_level(&self, id: &str) -> u8 {
        let words = self
            .ladder(id)
            .or_else(|| self.ladders.values().next().map(Vec::as_slice))
            .map_or(1, <[String]>::len);
        u8::try_from(words - 1).unwrap_or(u8::MAX)
    }

    /// **The size a guard may not grow past**: the government's cap lever, clamped to the ladder.
    pub fn guard_cap(&self, id: &str, city: bool) -> u8 {
        let cap = if city {
            self.guard_cap_city
        } else {
            self.guard_cap_tribe
        };
        cap.min(self.top_level(id))
    }

    /// **The word for `level` on ladder `id`**: `ladder[min(level, len - 1)]`. An unknown ladder
    /// reads as the first ladder in id order, so a hand-built world still has words.
    pub fn level_word(&self, id: &str, level: u32) -> &str {
        let words = self
            .ladder(id)
            .or_else(|| self.ladders.values().next().map(Vec::as_slice))
            .expect("validate guarantees at least one ladder");
        let index = (level as usize).min(words.len() - 1);
        &words[index]
    }
}

#[derive(Debug, Error)]
pub enum ArmyConfigError {
    #[error("failed to read army config from {path:?}: {source}")]
    Read {
        path: PathBuf,
        #[source]
        source: io::Error,
    },
    #[error("failed to parse army config: {0}")]
    Parse(#[from] serde_json::Error),
    #[error("invalid army config: {0}")]
    Invalid(String),
}

impl ConfigLoadError for ArmyConfigError {
    fn is_not_found(&self) -> bool {
        match self {
            Self::Read { source, .. } => source.kind() == io::ErrorKind::NotFound,
            Self::Parse(_) | Self::Invalid(_) => false,
        }
    }
}

/// Handle for accessing the army configuration.
#[derive(Resource, Debug, Clone)]
pub struct ArmyConfigHandle(pub Arc<ArmyConfig>);

impl ArmyConfigHandle {
    pub fn new(config: Arc<ArmyConfig>) -> Self {
        Self(config)
    }

    pub fn get(&self) -> Arc<ArmyConfig> {
        Arc::clone(&self.0)
    }
}

impl Default for ArmyConfigHandle {
    fn default() -> Self {
        Self(ArmyConfig::builtin())
    }
}

/// Metadata about the army configuration source.
#[derive(Resource, Debug, Clone, Default)]
pub struct ArmyConfigMetadata {
    path: Option<PathBuf>,
}

impl ArmyConfigMetadata {
    pub fn new(path: Option<PathBuf>) -> Self {
        Self { path }
    }

    pub fn path(&self) -> Option<&PathBuf> {
        self.path.as_ref()
    }
}

/// Load army config from environment (`ARMY_CONFIG_PATH`) or the default data path.
pub fn load_army_config_from_env() -> (Arc<ArmyConfig>, ArmyConfigMetadata) {
    let (config, source) = load_config_from_env(
        "ARMY_CONFIG_PATH",
        "army_config",
        "src/data/army_config.json",
        ArmyConfig::builtin,
        ArmyConfig::from_file,
    );
    (config, ArmyConfigMetadata::new(source))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builtin_parses_and_reads_words_by_level() {
        let config = ArmyConfig::default();
        assert_eq!(config.level_word("decimal", 0), "Ten");
        assert_eq!(config.level_word("decimal", 1), "Hundred");
        assert_eq!(config.level_word("decimal", 99), "Great Host");
    }

    /// A config document with `ladders` and the rest at their opening values, plus `extra`.
    fn document(ladders: &str, extra: &str) -> String {
        format!(
            r#"{{"ladders":{ladders},"guard_word":"Guard","city_word":"City","war_party_word":"war party","battles_per_size":3,"guard_cap_tribe":2,"guard_cap_city":3,"muster_points_max":12,"muster_name_max_chars":32{extra}}}"#
        )
    }

    #[test]
    fn a_broken_ladder_is_refused() {
        assert!(ArmyConfig::from_json_str(&document("{}", "")).is_err());
        assert!(ArmyConfig::from_json_str(&document(r#"{"a":[]}"#, "")).is_err());
        assert!(ArmyConfig::from_json_str(&document(r#"{"a":["X","X"]}"#, "")).is_err());
        assert!(ArmyConfig::from_json_str(&document(r#"{"a":["X"]}"#, r#","extra":1"#)).is_err());
        assert!(ArmyConfig::from_json_str(&document(r#"{"a":["X"]}"#, "")).is_ok());
    }

    #[test]
    fn a_blank_word_or_a_zero_battle_count_is_refused() {
        let blank = document(r#"{"a":["X"]}"#, "").replace("Guard", " ");
        assert!(ArmyConfig::from_json_str(&blank).is_err());
        let zero = document(r#"{"a":["X"]}"#, "")
            .replace("\"battles_per_size\":3", "\"battles_per_size\":0");
        assert!(ArmyConfig::from_json_str(&zero).is_err());
    }

    #[test]
    fn the_shipped_levers_are_the_opening_values() {
        let config = ArmyConfig::default();
        assert_eq!(config.battles_per_size, 3);
        assert_eq!(config.guard_cap_tribe, 2);
        assert_eq!(config.guard_cap_city, 3);
    }
}
