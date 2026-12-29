//! Tuning for early diplomacy — offers, goodwill, treaties (`docs/plan_early_diplomacy.md` §5).
//!
//! Loaded from `data/diplomacy_config.json`, on the shared boot seam (`crate::config_load`): an
//! absent default path falls back to the builtin, anything else that is there and wrong is a boot
//! panic. Env override `DIPLOMACY_CONFIG_PATH`. No hot reload.
//!
//! **Every §5 key is loaded and validated now**, though the offer slice reads only
//! the two `offers.*` keys: the goodwill, roads and ai blocks belong to the slices that follow,
//! and a file that is wrong should stop the boot on the day it is edited rather than the day a
//! later slice first reads it. Every key is required — a missing one is a parse failure, never a
//! number nobody chose — and every table is closed (`deny_unknown_fields`); only the root accepts a
//! `_comment`.

use std::{
    fs, io,
    path::{Path, PathBuf},
    str::FromStr,
    sync::Arc,
};

use crate::config_load::{load_config_from_env, ConfigLoadError};
use crate::{
    intensification::LadderConfig,
    ladder_ids::RungId,
    routes::{first_built_rung, LinkFloor},
};
use bevy::prelude::Resource;
use serde::Deserialize;
use thiserror::Error;

pub const BUILTIN_DIPLOMACY_CONFIG: &str = include_str!("data/diplomacy_config.json");

/// The lowest `offers.offer_wait_turns` that means anything: an offer that expired the turn it was
/// posted would be refused before its receiver could answer.
const MIN_OFFER_WAIT_TURNS: u32 = 1;

/// The `order` of a floor whose rung the live ladder no longer carries: no road's rung reaches it.
const NO_ROAD_CLEARS_FLOOR: u32 = u32::MAX;
/// The lowest `history.trade_history_len` that keeps anything: at `0` every record would drop the
/// moment it was written.
const MIN_TRADE_HISTORY_LEN: u32 = 1;
/// A stay contract of no turns would end the turn it began.
pub const MIN_STAY_TURNS: u32 = 1;
/// A hostility that cools after no turns would end the turn it began.
const MIN_COOL_TURNS: u32 = 1;
/// Goodwill runs `-1..=+1`; the word cuts are measured on that scale.
const GOODWILL_FLOOR: f32 = -1.0;
const GOODWILL_CEILING: f32 = 1.0;

/// Root configuration for early diplomacy.
#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DiplomacyConfig {
    #[serde(default, rename = "_comment")]
    _comment: Option<String>,
    pub offers: OffersConfig,
    pub goodwill: GoodwillConfig,
    pub word: WordConfig,
    pub stay: StayConfig,
    pub hostility: HostilityConfig,
    pub roads: DiplomacyRoadsConfig,
    pub history: HistoryConfig,
}

/// How much of the past the sim keeps (read by the trade history).
#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct HistoryConfig {
    /// Past trades kept per people; the oldest drops when the cap is passed. At least 1.
    pub trade_history_len: u32,
}

/// How long a pending dealing waits.
#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct OffersConfig {
    /// Turns a pending dealing waits for an answer before silence refuses it.
    pub offer_wait_turns: u32,
    /// The lowest built road rung (a route-ladder wire key such as `route:dirt_road`) every tile
    /// between two camps must carry, keeping met, for the link between them to stand
    /// ([`crate::routes::standing_link`]). Validated to name a rung at or above the first built one.
    pub standing_link_min_rung: String,
}

impl OffersConfig {
    /// The rung `standing_link_min_rung` names, resolved against `ladder` (`LinkFloor`).
    pub fn standing_link_floor(&self, ladder: &LadderConfig) -> LinkFloor {
        let resolved = RungId::from_str(&self.standing_link_min_rung)
            .ok()
            .and_then(|rung| ladder.rung_by_id(rung).map(|def| (rung, def.order)));
        match resolved {
            Some((rung, order)) => LinkFloor { rung, order },
            // A hot-reloaded ladder can drop the rung the (boot-validated) key names: no road
            // clears the floor then, rather than a panic.
            None => LinkFloor {
                rung: RungId::from_str(&self.standing_link_min_rung)
                    .unwrap_or_else(|_| first_built_rung(ladder).rung_id()),
                order: NO_ROAD_CLEARS_FLOOR,
            },
        }
    }
}

/// What one people thinks of another (read by the goodwill slice).
#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct GoodwillConfig {
    /// Proportional fade toward zero each turn, a fraction in `0..=1`.
    pub fade_per_turn: f32,
    /// Goodwill per unit of worth, for gifts and exchanges.
    pub per_load: f32,
    /// Goodwill per stationed person per turn.
    pub per_person_stationed: f32,
    /// Goodwill per standing link per turn.
    pub per_link: f32,
    /// Goodwill per treaty term in force per turn.
    pub per_term: f32,
    /// The drop a breach costs, a fraction in `0..=1`.
    pub broken_treaty: f32,
    /// What a people that leaves a source on demand thinks less of the demander; a fraction in
    /// `0..=1`.
    pub complied_demand: f32,
    /// What each scatter or camp attack costs the attacker with the attacked; a fraction in
    /// `0..=1`.
    pub attack: f32,
    /// Goodwill below this reads *wary*.
    pub wary_below: f32,
    /// Goodwill above this reads *friendly*.
    pub friendly_above: f32,
}

/// Pay-to-stay contracts (`docs/plan_warn_off.md` §2).
#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct StayConfig {
    /// The turns a pay-to-stay offer opens at; at least 1.
    pub default_turns: u32,
}

/// Hostility between two peoples (`crate::hostility`).
#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct HostilityConfig {
    /// Turns without an attack before a hostility whose starting leader is gone cools; at least 1.
    pub cool_turns: u32,
}

/// How far one people trusts another's promises (`crate::word`).
#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct WordConfig {
    /// Proportional fade toward zero each turn, a fraction in `0..=1`.
    pub fade_per_turn: f32,
    /// Word gained per turn a treaty stands, each way, into `kept`; finite, `>= 0`.
    pub kept_per_turn: f32,
    /// The most `kept` can reach, a fraction in `0..=1`.
    pub kept_cap: f32,
    /// The drop a breach costs the breaker's word, a fraction in `0..=1`.
    pub broken_treaty: f32,
    /// The drop a shipment its receiver agreed to pay for but could not pay costs the receiver's
    /// word, a fraction in `0..=1`.
    pub unpaid_trade: f32,
    /// A word below this reads *doubted*.
    pub doubted_below: f32,
    /// A word above this reads *trusted*.
    pub trusted_above: f32,
}

/// What a foreigner's walk over a built road is worth (read by the treaty slice).
#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DiplomacyRoadsConfig {
    /// A foreigner's share of a built road's payoff, a fraction in `0..=1`.
    pub foreign_road_share: f32,
}

impl DiplomacyConfig {
    pub fn builtin() -> Arc<Self> {
        Arc::new(
            Self::from_json_str(BUILTIN_DIPLOMACY_CONFIG)
                .expect("builtin diplomacy config should parse and validate"),
        )
    }

    pub fn from_json_str(json: &str) -> Result<Self, DiplomacyConfigError> {
        let config: Self = serde_json::from_str(json)?;
        config.validate()?;
        Ok(config)
    }

    pub fn from_file(path: &Path) -> Result<Self, DiplomacyConfigError> {
        let contents = fs::read_to_string(path).map_err(|source| DiplomacyConfigError::Read {
            path: path.to_path_buf(),
            source,
        })?;
        Self::from_json_str(&contents)
    }

    fn validate(&self) -> Result<(), DiplomacyConfigError> {
        if self.offers.offer_wait_turns < MIN_OFFER_WAIT_TURNS {
            return Err(DiplomacyConfigError::Invalid {
                field: "offers.offer_wait_turns".to_string(),
                reason: format!("must be at least {MIN_OFFER_WAIT_TURNS}"),
            });
        }
        if self.history.trade_history_len < MIN_TRADE_HISTORY_LEN {
            return Err(DiplomacyConfigError::Invalid {
                field: "history.trade_history_len".to_string(),
                reason: format!("must be at least {MIN_TRADE_HISTORY_LEN}"),
            });
        }
        if self.stay.default_turns < MIN_STAY_TURNS {
            return Err(DiplomacyConfigError::Invalid {
                field: "stay.default_turns".to_string(),
                reason: format!("must be at least {MIN_STAY_TURNS}"),
            });
        }
        if self.hostility.cool_turns < MIN_COOL_TURNS {
            return Err(DiplomacyConfigError::Invalid {
                field: "hostility.cool_turns".to_string(),
                reason: format!("must be at least {MIN_COOL_TURNS}"),
            });
        }
        let builtin = LadderConfig::builtin();
        let first_built = first_built_rung(&builtin).rung_id();
        match RungId::from_str(&self.offers.standing_link_min_rung) {
            Ok(rung) if builtin.at_or_above(rung, first_built) => {}
            _ => {
                return Err(DiplomacyConfigError::Invalid {
                    field: "offers.standing_link_min_rung".to_string(),
                    reason: format!(
                        "must name a built route rung (a wire key at or above {}; was {:?})",
                        first_built.wire_key(),
                        self.offers.standing_link_min_rung
                    ),
                });
            }
        }
        let goodwill = &self.goodwill;
        for (field, value) in [
            ("goodwill.fade_per_turn", goodwill.fade_per_turn),
            ("goodwill.broken_treaty", goodwill.broken_treaty),
            ("goodwill.complied_demand", goodwill.complied_demand),
            ("goodwill.attack", goodwill.attack),
            ("word.fade_per_turn", self.word.fade_per_turn),
            ("word.kept_cap", self.word.kept_cap),
            ("word.broken_treaty", self.word.broken_treaty),
            ("word.unpaid_trade", self.word.unpaid_trade),
            ("roads.foreign_road_share", self.roads.foreign_road_share),
        ] {
            require_fraction(field, value)?;
        }
        for (field, value) in [
            ("goodwill.per_load", goodwill.per_load),
            (
                "goodwill.per_person_stationed",
                goodwill.per_person_stationed,
            ),
            ("goodwill.per_link", goodwill.per_link),
            ("goodwill.per_term", goodwill.per_term),
            ("word.kept_per_turn", self.word.kept_per_turn),
        ] {
            if !value.is_finite() || value < 0.0 {
                return Err(DiplomacyConfigError::Invalid {
                    field: field.to_string(),
                    reason: format!("must be finite and non-negative (was {value})"),
                });
            }
        }
        for (field, value) in [
            ("goodwill.wary_below", goodwill.wary_below),
            ("goodwill.friendly_above", goodwill.friendly_above),
            ("word.doubted_below", self.word.doubted_below),
            ("word.trusted_above", self.word.trusted_above),
        ] {
            if !value.is_finite() || !(GOODWILL_FLOOR..=GOODWILL_CEILING).contains(&value) {
                return Err(DiplomacyConfigError::Invalid {
                    field: field.to_string(),
                    reason: format!(
                        "must be finite and within {GOODWILL_FLOOR}..={GOODWILL_CEILING} \
                         (was {value})"
                    ),
                });
            }
        }
        if goodwill.wary_below > goodwill.friendly_above {
            return Err(DiplomacyConfigError::Invalid {
                field: "goodwill.wary_below".to_string(),
                reason: format!(
                    "must not exceed goodwill.friendly_above ({} > {})",
                    goodwill.wary_below, goodwill.friendly_above
                ),
            });
        }
        if self.word.doubted_below > self.word.trusted_above {
            return Err(DiplomacyConfigError::Invalid {
                field: "word.doubted_below".to_string(),
                reason: format!(
                    "must not exceed word.trusted_above ({} > {})",
                    self.word.doubted_below, self.word.trusted_above
                ),
            });
        }
        Ok(())
    }
}

fn require_fraction(field: &str, value: f32) -> Result<(), DiplomacyConfigError> {
    if !value.is_finite() || !(0.0..=1.0).contains(&value) {
        return Err(DiplomacyConfigError::Invalid {
            field: field.to_string(),
            reason: format!("must be a finite fraction within 0..=1 (was {value})"),
        });
    }
    Ok(())
}

#[derive(Debug, Error)]
pub enum DiplomacyConfigError {
    #[error("failed to read diplomacy config from {path:?}: {source}")]
    Read {
        path: PathBuf,
        #[source]
        source: io::Error,
    },
    #[error("failed to parse diplomacy config: {0}")]
    Parse(#[from] serde_json::Error),
    #[error("invalid diplomacy config: {field} {reason}")]
    Invalid { field: String, reason: String },
}

impl ConfigLoadError for DiplomacyConfigError {
    /// Only a genuinely absent file is a benign absence; every other variant is a file that is
    /// there and wrong, which the boot loader refuses to paper over with the builtin.
    fn is_not_found(&self) -> bool {
        matches!(self, Self::Read { source, .. } if source.kind() == io::ErrorKind::NotFound)
    }
}

/// Handle for accessing the diplomacy configuration.
#[derive(Resource, Debug, Clone)]
pub struct DiplomacyConfigHandle(pub Arc<DiplomacyConfig>);

impl DiplomacyConfigHandle {
    pub fn new(config: Arc<DiplomacyConfig>) -> Self {
        Self(config)
    }

    pub fn get(&self) -> Arc<DiplomacyConfig> {
        Arc::clone(&self.0)
    }

    pub fn replace(&mut self, config: Arc<DiplomacyConfig>) {
        self.0 = config;
    }
}

impl Default for DiplomacyConfigHandle {
    fn default() -> Self {
        Self(DiplomacyConfig::builtin())
    }
}

/// Metadata about the diplomacy configuration source.
#[derive(Resource, Debug, Clone, Default)]
pub struct DiplomacyConfigMetadata {
    path: Option<PathBuf>,
}

impl DiplomacyConfigMetadata {
    pub fn new(path: Option<PathBuf>) -> Self {
        Self { path }
    }

    pub fn path(&self) -> Option<&PathBuf> {
        self.path.as_ref()
    }
}

/// Load the diplomacy config from environment (`DIPLOMACY_CONFIG_PATH`) or the default data path.
/// Only an absent *default* path falls back to the builtin; see
/// [`crate::config_load::resolve_config`] for the rule and what it panics on.
pub fn load_diplomacy_config_from_env() -> (Arc<DiplomacyConfig>, DiplomacyConfigMetadata) {
    let (config, source) = load_config_from_env(
        "DIPLOMACY_CONFIG_PATH",
        "diplomacy_config",
        "src/data/diplomacy_config.json",
        DiplomacyConfig::builtin,
        DiplomacyConfig::from_file,
    );
    (config, DiplomacyConfigMetadata::new(source))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn with(edit: impl FnOnce(&mut serde_json::Value)) -> Result<DiplomacyConfig, String> {
        let mut value: serde_json::Value =
            serde_json::from_str(BUILTIN_DIPLOMACY_CONFIG).expect("the builtin is JSON");
        edit(&mut value);
        DiplomacyConfig::from_json_str(&value.to_string()).map_err(|err| err.to_string())
    }

    #[test]
    fn the_builtin_parses_with_the_spec_opening_values() {
        let config = DiplomacyConfig::builtin();
        assert_eq!(config.offers.offer_wait_turns, 1);
        let ladder = LadderConfig::builtin();
        assert_eq!(
            config.offers.standing_link_floor(&ladder).rung,
            first_built_rung(&ladder).rung_id()
        );
        assert_eq!(config.goodwill.fade_per_turn, 0.02);
        assert_eq!(config.goodwill.broken_treaty, 0.5);
        assert_eq!(config.goodwill.wary_below, -0.2);
        assert_eq!(config.goodwill.friendly_above, 0.2);
        assert_eq!(config.word.fade_per_turn, 0.002);
        assert_eq!(config.word.kept_per_turn, 0.004);
        assert_eq!(config.word.kept_cap, 0.2);
        assert_eq!(config.word.broken_treaty, 0.5);
        assert_eq!(config.word.unpaid_trade, 0.05);
        assert_eq!(config.word.doubted_below, -0.2);
        assert_eq!(config.word.trusted_above, 0.1);
        assert_eq!(config.roads.foreign_road_share, 0.9);
        assert_eq!(config.history.trade_history_len, 100);
    }

    #[test]
    fn a_word_lever_out_of_range_is_refused() {
        for key in ["fade_per_turn", "kept_cap", "broken_treaty", "unpaid_trade"] {
            let err = with(|v| v["word"][key] = serde_json::json!(1.5))
                .expect_err("a fraction past 1 must not load");
            assert!(err.contains(&format!("word.{key}")), "{err}");
        }
        assert!(with(|v| v["word"]["kept_per_turn"] = serde_json::json!(-0.1)).is_err());
        assert!(with(|v| v["word"]["doubted_below"] = serde_json::json!(-1.5)).is_err());
        let err = with(|v| v["word"]["doubted_below"] = serde_json::json!(0.5))
            .expect_err("the cuts must be ordered");
        assert!(err.contains("word.doubted_below"), "{err}");
    }

    #[test]
    fn a_history_that_keeps_nothing_is_refused() {
        let err = with(|v| v["history"]["trade_history_len"] = serde_json::json!(0))
            .expect_err("a zero cap drops every record at once");
        assert!(err.contains("history.trade_history_len"), "{err}");
    }

    #[test]
    fn a_missing_key_is_a_parse_failure_not_a_default() {
        let err = with(|v| {
            v["goodwill"].as_object_mut().unwrap().remove("per_link");
        })
        .expect_err("a missing lever must not parse");
        assert!(err.contains("per_link"), "{err}");
    }

    #[test]
    fn an_unknown_key_is_refused() {
        assert!(with(|v| {
            v["offers"]["offer_wait_turn"] = serde_json::json!(2);
        })
        .is_err());
    }

    #[test]
    fn the_standing_link_floor_must_name_a_built_route_rung() {
        for bad in ["route:trail", "plant:tended", "route:nonsense", ""] {
            let err = with(|v| v["offers"]["standing_link_min_rung"] = serde_json::json!(bad))
                .expect_err("a floor that is no built route rung must not load");
            assert!(err.contains("offers.standing_link_min_rung"), "{err}");
        }
        let paved =
            with(|v| v["offers"]["standing_link_min_rung"] = serde_json::json!("route:paved_road"))
                .expect("a higher built rung is a legal floor");
        assert_eq!(
            paved
                .offers
                .standing_link_floor(&LadderConfig::builtin())
                .rung,
            crate::ladder_ids::shipped::route_paved_road()
        );
    }

    #[test]
    fn an_offer_that_expires_before_it_can_be_answered_is_refused() {
        let err = with(|v| v["offers"]["offer_wait_turns"] = serde_json::json!(0))
            .expect_err("a zero wait refuses every offer unseen");
        assert!(err.contains("offers.offer_wait_turns"), "{err}");
    }

    #[test]
    fn a_fraction_outside_zero_to_one_is_refused() {
        for (block, key) in [
            ("goodwill", "fade_per_turn"),
            ("goodwill", "broken_treaty"),
            ("roads", "foreign_road_share"),
        ] {
            assert!(
                with(|v| v[block][key] = serde_json::json!(1.5)).is_err(),
                "{block}.{key}"
            );
            assert!(
                with(|v| v[block][key] = serde_json::json!(-0.1)).is_err(),
                "{block}.{key}"
            );
        }
    }

    #[test]
    fn the_word_cuts_must_stay_on_the_goodwill_scale_and_in_order() {
        assert!(with(|v| v["goodwill"]["wary_below"] = serde_json::json!(-2.0)).is_err());
        assert!(with(|v| v["goodwill"]["wary_below"] = serde_json::json!(0.5)).is_err());
    }

    #[test]
    fn a_negative_credit_is_refused() {
        assert!(with(|v| v["goodwill"]["per_load"] = serde_json::json!(-0.01)).is_err());
    }
}
