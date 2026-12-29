//! Tuning for how a band comes to have a leader (`crate::leadership`).
//!
//! Loaded from `data/leadership_config.json` on the shared boot seam ([`crate::config_load`]): an
//! absent default path falls back to the builtin, anything else that is there and wrong is a boot
//! panic. The JSON is the sole source of the numbers: every field is required and unknown keys are
//! rejected, so a fat-fingered lever fails the load rather than running the default. Per-lever
//! rationale lives in `.claude/rules/core_sim/leadership.md`.

use std::{
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
};

use bevy::prelude::Resource;
use serde::Deserialize;
use thiserror::Error;

use crate::config_load::{load_config_from_env, ConfigLoadError};

pub const BUILTIN_LEADERSHIP_CONFIG: &str = include_str!("data/leadership_config.json");

/// Root leadership configuration.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct LeadershipConfig {
    /// The practice a place's first leader costs.
    pub practice_threshold: f64,
    /// Each leader already earned raises the next one's cost by this share of the threshold.
    pub practice_growth_per_leader: f64,
    /// Turns a member-band leader acts for a tribe before being made its leader for good.
    pub acting_leader_turns: u32,
    /// The most characters a `tribe_rename` name (a tribe's or city's) may hold.
    pub tribe_name_max_chars: u32,
    /// Practice one finished Cultivate, Sow, Tame, Corral, storage or monument build adds (`RungDef::directed_work`).
    pub practice_per_directed_build: f64,
    /// Practice a commanded band split adds to EACH of the two bands.
    pub practice_per_split: f64,
    /// Practice added per hex a resident band steps while following a herd.
    pub practice_per_herd_hex: f64,
    /// Practice added the first time a band reaches each settlement stage above the first.
    pub practice_per_stage_reached: f64,
    /// Practice added once ever when a band with no leader becomes a member of a tribe. `0` switches
    /// it off.
    pub practice_per_tribe_joined: f64,
    /// Weight of the shared-origin input in a pair's points rate (`crate::tribe`).
    pub tribe_weight_origin: f64,
    /// Weight of the culture-likeness input.
    pub tribe_weight_likeness: f64,
    /// Weight of the knowing-each-other (connection tie) input.
    pub tribe_weight_tie: f64,
    /// Weight of the belief-on-the-shared-urn input.
    pub tribe_weight_belief: f64,
    /// Weight of the acting-as-a-tribe input.
    pub tribe_weight_acting: f64,
    /// Weight of the kept-monument-on-the-shared-urn input.
    pub tribe_weight_monument: f64,
    /// Weight of the settlement-pull input: a pair banks faster while either band belongs to a
    /// tribe at or above the pull stage (`settlement_stage_config.json` -> `pull_from_stage`),
    /// scaled by that stage.
    pub tribe_weight_settlement: f64,
    /// Turns apart that empty a full points bank (a bank fades `tribe_score_threshold / this`
    /// points per turn while its pair is not local).
    pub tribe_points_fade_turns: f64,
    /// The banked points at which a pair is close.
    pub tribe_score_threshold: f64,
    /// People a band leader (chief or elders' council) runs well: the cohesion ceiling.
    pub reach_chief_people: f64,
    /// Member bands a tribe leader (paramount chief or council of chiefs) runs well.
    pub reach_paramount_bands: f64,
    /// The share of an order still carried out for the load past a leader's reach, in `(0, 1]`.
    pub over_reach_efficiency: f64,
    /// The share of a member band's free hands a tribe's `low` levy ceiling may take.
    pub levy_share_low: f64,
    /// The share a `normal` ceiling may take.
    pub levy_share_normal: f64,
    /// The share a `high` ceiling may take.
    pub levy_share_high: f64,
    /// The share of a tribe's working hands that, levied, reads as acting fully as a tribe.
    pub tribe_acting_full_share: f64,
    /// Turns a city's wards may miss the city row before the city layer comes off (`crate::city`).
    pub city_decay_grace_turns: u32,
    /// Turns a linked, stay-put band waits before the player is offered the city's join.
    pub city_join_offer_turns: u32,
    /// Further turns after the offer before the band joins on its own.
    pub city_join_auto_turns: u32,
    /// Turns of food the keep-on-hand target of a food-focus ward rises by.
    pub specialization_food_extra_turns: u32,
    /// The share of a turn's practice a learning-focus ward's spare hand teaches on top, per hand.
    pub teaching_share_per_teacher: f64,
    /// Belief a rites-focus ward's spare hands add per hand per turn at the start of the curve.
    pub rites_belief_per_worker: f64,
    /// The spare-hand count at which the rites curve is half spent (`n / (n + this)`).
    pub rites_half_saturation: f64,
    /// Religious points a band banks per unit of work it pays toward keeping a standing monument.
    /// `0` switches it off.
    pub practice_per_monument_keeping: f64,
    /// Religious points per unit of belief a ward's rites add where a monument stands. `0` switches
    /// it off.
    pub practice_per_rites_belief: f64,
    /// Engineer points per unit of work in an item a bench finishes. `0` switches it off.
    pub practice_per_craft_work: f64,
    /// Education points per whole lesson of progress a city's teachers add. `0` switches it off.
    pub practice_per_lesson_taught: f64,
    /// The share a leader's experience in a kind adds to that kind of work where they lead, per
    /// point (`crate::leader_work`). `0` switches it off.
    pub work_help_per_experience: f64,
    /// What that help is multiplied by for a leader at home.
    pub work_home_bonus: f64,
    /// The share of a tribe leader's help that reaches a member band.
    pub work_level_share: f64,
    /// The youngest a person appears as a leader, in turns of age.
    pub leader_age_youngest: u32,
    /// The oldest a person appears as a leader; at least the youngest.
    pub leader_age_oldest: u32,
    /// The age middle age usually begins.
    pub leader_middle_age: u32,
    /// The age old age usually begins.
    pub leader_old_age: u32,
    /// How far either way one leader's stages can begin from the usual, as a share in `[0, 1)`.
    pub leader_stage_spread: f64,
    /// A young adult's chance of dying in one turn.
    pub leader_death_young: f64,
    /// A middle aged leader's chance of dying in one turn.
    pub leader_death_middle: f64,
    /// An old leader's chance of dying in the turn old age begins.
    pub leader_death_old: f64,
    /// What an old leader's chance rises by with each turn since.
    pub leader_death_old_rise: f64,
}

/// The **only** `Default`: it parses the builtin JSON, so `default()` and the shipped tuning are
/// the same numbers by construction.
impl Default for LeadershipConfig {
    fn default() -> Self {
        Self::from_json_str(BUILTIN_LEADERSHIP_CONFIG)
            .expect("builtin leadership config should parse and validate")
    }
}

impl LeadershipConfig {
    pub fn builtin() -> Arc<Self> {
        Arc::new(Self::default())
    }

    /// Parse **and validate** - every load path (builtin, file, override, staged patch) runs the
    /// range checks here.
    pub fn from_json_str(json: &str) -> Result<Self, LeadershipConfigError> {
        let config: Self = serde_json::from_str(json)?;
        config.validate().map_err(LeadershipConfigError::Invalid)?;
        Ok(config)
    }

    pub fn from_file(path: &Path) -> Result<Self, LeadershipConfigError> {
        let contents = fs::read_to_string(path).map_err(|source| LeadershipConfigError::Read {
            path: path.to_path_buf(),
            source,
        })?;
        Self::from_json_str(&contents)
    }

    /// Every lever finite and `> 0`: a zero quantum would make a source count for nothing, and a
    /// zero threshold would crown a leader before any work had been done.
    fn validate(&self) -> Result<(), String> {
        for (name, value) in [
            ("practice_threshold", self.practice_threshold),
            (
                "practice_per_directed_build",
                self.practice_per_directed_build,
            ),
            ("practice_per_split", self.practice_per_split),
            ("practice_per_herd_hex", self.practice_per_herd_hex),
            (
                "practice_per_stage_reached",
                self.practice_per_stage_reached,
            ),
            ("tribe_points_fade_turns", self.tribe_points_fade_turns),
            ("tribe_score_threshold", self.tribe_score_threshold),
            ("reach_chief_people", self.reach_chief_people),
            ("reach_paramount_bands", self.reach_paramount_bands),
        ] {
            if !(value.is_finite() && value > 0.0) {
                return Err(format!("{name} must be finite and > 0, got {value}"));
            }
        }
        // A weight, or the tribe credit, may be zero (an input switched off) but never negative or non-finite.
        for (name, value) in [
            ("tribe_weight_origin", self.tribe_weight_origin),
            ("tribe_weight_likeness", self.tribe_weight_likeness),
            ("tribe_weight_tie", self.tribe_weight_tie),
            ("tribe_weight_belief", self.tribe_weight_belief),
            ("tribe_weight_acting", self.tribe_weight_acting),
            ("tribe_weight_monument", self.tribe_weight_monument),
            ("tribe_weight_settlement", self.tribe_weight_settlement),
            ("practice_per_tribe_joined", self.practice_per_tribe_joined),
            (
                "practice_per_monument_keeping",
                self.practice_per_monument_keeping,
            ),
            ("practice_per_rites_belief", self.practice_per_rites_belief),
            ("practice_per_craft_work", self.practice_per_craft_work),
            (
                "practice_per_lesson_taught",
                self.practice_per_lesson_taught,
            ),
            ("work_help_per_experience", self.work_help_per_experience),
            ("work_home_bonus", self.work_home_bonus),
            ("work_level_share", self.work_level_share),
        ] {
            if !(value.is_finite() && value >= 0.0) {
                return Err(format!("{name} must be finite and >= 0, got {value}"));
            }
        }
        // Zero growth is a flat price; a negative one would make later leaders cheaper than free.
        let growth = self.practice_growth_per_leader;
        if !(growth.is_finite() && growth >= 0.0) {
            return Err(format!(
                "practice_growth_per_leader must be finite and >= 0, got {growth}"
            ));
        }
        // The share of an order carried out past the reach: zero would refuse the order, and more
        // than one would make over-reaching pay.
        let efficiency = self.over_reach_efficiency;
        if !(efficiency.is_finite() && efficiency > 0.0 && efficiency <= 1.0) {
            return Err(format!(
                "over_reach_efficiency must be finite and in (0, 1], got {efficiency}"
            ));
        }
        let (low, normal, high) = (
            self.levy_share_low,
            self.levy_share_normal,
            self.levy_share_high,
        );
        if !(low.is_finite()
            && normal.is_finite()
            && high.is_finite()
            && low > 0.0
            && low <= normal
            && normal <= high
            && high <= 1.0)
        {
            return Err(format!(
                "levy shares must satisfy 0 < low <= normal <= high <= 1, got {low}, {normal}, {high}"
            ));
        }
        for (name, value) in [
            ("acting_leader_turns", self.acting_leader_turns),
            ("tribe_name_max_chars", self.tribe_name_max_chars),
            ("city_decay_grace_turns", self.city_decay_grace_turns),
            ("city_join_offer_turns", self.city_join_offer_turns),
            ("city_join_auto_turns", self.city_join_auto_turns),
        ] {
            if value < 1 {
                return Err(format!("{name} must be >= 1, got {value}"));
            }
        }
        for (name, value) in [
            (
                "teaching_share_per_teacher",
                self.teaching_share_per_teacher,
            ),
            ("rites_belief_per_worker", self.rites_belief_per_worker),
        ] {
            if !(value.is_finite() && value >= 0.0) {
                return Err(format!("{name} must be finite and >= 0, got {value}"));
            }
        }
        if !(self.rites_half_saturation.is_finite() && self.rites_half_saturation > 0.0) {
            return Err(format!(
                "rites_half_saturation must be finite and > 0, got {}",
                self.rites_half_saturation
            ));
        }
        if self.leader_age_oldest < self.leader_age_youngest {
            return Err(format!(
                "leader_age_oldest ({}) must be >= leader_age_youngest ({})",
                self.leader_age_oldest, self.leader_age_youngest
            ));
        }
        let spread = self.leader_stage_spread;
        if !(0.0..1.0).contains(&spread) {
            return Err(format!(
                "leader_stage_spread must be in [0, 1), got {spread}"
            ));
        }
        let latest_middle = f64::from(self.leader_middle_age) * (1.0 + spread);
        let earliest_old = f64::from(self.leader_old_age) * (1.0 - spread);
        if latest_middle >= earliest_old {
            return Err(format!(
                "old age must begin after middle age: leader_middle_age can reach {latest_middle} \
                 and leader_old_age can begin at {earliest_old}"
            ));
        }
        if f64::from(self.leader_age_oldest) >= earliest_old {
            return Err(format!(
                "leader_age_oldest ({}) must be under the earliest old age ({earliest_old}), so \
                 nobody appears old",
                self.leader_age_oldest
            ));
        }
        for (name, chance) in [
            ("leader_death_young", self.leader_death_young),
            ("leader_death_middle", self.leader_death_middle),
            ("leader_death_old", self.leader_death_old),
        ] {
            if !(0.0..=1.0).contains(&chance) {
                return Err(format!("{name} must be in [0, 1], got {chance}"));
            }
        }
        let rise = self.leader_death_old_rise;
        if !(rise.is_finite() && rise >= 0.0) {
            return Err(format!(
                "leader_death_old_rise must be finite and >= 0, got {rise}"
            ));
        }
        let full = self.tribe_acting_full_share;
        if !(full.is_finite() && full > 0.0 && full <= 1.0) {
            return Err(format!(
                "tribe_acting_full_share must be finite and in (0, 1], got {full}"
            ));
        }
        Ok(())
    }
}

#[derive(Debug, Error)]
pub enum LeadershipConfigError {
    #[error("failed to read leadership config from {path:?}: {source}")]
    Read {
        path: PathBuf,
        #[source]
        source: io::Error,
    },
    #[error("failed to parse leadership config: {0}")]
    Parse(#[from] serde_json::Error),
    #[error("invalid leadership config: {0}")]
    Invalid(String),
}

impl ConfigLoadError for LeadershipConfigError {
    /// Only a genuinely absent file is a benign absence; every other variant is a file that is
    /// there and wrong, which the boot loader refuses to paper over with the builtin.
    fn is_not_found(&self) -> bool {
        match self {
            Self::Read { source, .. } => source.kind() == io::ErrorKind::NotFound,
            Self::Parse(_) | Self::Invalid(_) => false,
        }
    }
}

/// Handle for accessing the leadership configuration.
#[derive(Resource, Debug, Clone)]
pub struct LeadershipConfigHandle(pub Arc<LeadershipConfig>);

impl LeadershipConfigHandle {
    pub fn new(config: Arc<LeadershipConfig>) -> Self {
        Self(config)
    }

    pub fn get(&self) -> Arc<LeadershipConfig> {
        Arc::clone(&self.0)
    }

    pub fn replace(&mut self, config: Arc<LeadershipConfig>) {
        self.0 = config;
    }
}

impl Default for LeadershipConfigHandle {
    fn default() -> Self {
        Self(LeadershipConfig::builtin())
    }
}

/// Metadata about the leadership configuration source.
#[derive(Resource, Debug, Clone, Default)]
pub struct LeadershipConfigMetadata {
    path: Option<PathBuf>,
}

impl LeadershipConfigMetadata {
    pub fn new(path: Option<PathBuf>) -> Self {
        Self { path }
    }

    pub fn path(&self) -> Option<&PathBuf> {
        self.path.as_ref()
    }
}

/// Load the leadership config from the environment (`LEADERSHIP_CONFIG_PATH`) or the default data
/// path. Only an absent *default* path falls back to the builtin - see
/// [`crate::config_load::resolve_config`].
pub fn load_leadership_config_from_env() -> (Arc<LeadershipConfig>, LeadershipConfigMetadata) {
    let (config, source) = load_config_from_env(
        "LEADERSHIP_CONFIG_PATH",
        "leadership_config",
        "src/data/leadership_config.json",
        LeadershipConfig::builtin,
        LeadershipConfig::from_file,
    );
    (config, LeadershipConfigMetadata::new(source))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builtin_loads_with_the_shipped_levers() {
        let config = LeadershipConfig::default();
        for lever in [
            config.practice_threshold,
            config.practice_per_directed_build,
            config.practice_per_split,
            config.practice_per_herd_hex,
            config.practice_per_stage_reached,
            config.practice_per_tribe_joined,
            config.tribe_weight_origin,
            config.tribe_weight_likeness,
            config.tribe_weight_tie,
            config.tribe_weight_belief,
            config.tribe_weight_acting,
            config.tribe_weight_monument,
            config.tribe_weight_settlement,
            config.tribe_points_fade_turns,
            config.tribe_score_threshold,
            config.reach_chief_people,
            config.reach_paramount_bands,
            config.over_reach_efficiency,
        ] {
            assert!(lever > 0.0);
        }
    }

    /// The shipped JSON with `key` replaced by `value`.
    fn with(key: &str, value: f64) -> String {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_LEADERSHIP_CONFIG).expect("builtin parses");
        json[key] = serde_json::json!(value);
        json.to_string()
    }

    #[test]
    fn a_zero_or_negative_lever_is_refused() {
        for key in [
            "practice_threshold",
            "practice_per_directed_build",
            "practice_per_split",
            "practice_per_herd_hex",
            "practice_per_stage_reached",
            "tribe_points_fade_turns",
            "tribe_score_threshold",
            "reach_chief_people",
            "reach_paramount_bands",
            "over_reach_efficiency",
        ] {
            for bad in [0.0, -1.0] {
                assert!(
                    matches!(
                        LeadershipConfig::from_json_str(&with(key, bad)),
                        Err(LeadershipConfigError::Invalid(_))
                    ),
                    "{key} = {bad} must be refused"
                );
            }
        }
    }

    #[test]
    fn a_negative_growth_and_a_zero_acting_wait_are_refused() {
        assert!(
            LeadershipConfig::from_json_str(&with("practice_growth_per_leader", -0.5)).is_err()
        );
        assert!(LeadershipConfig::from_json_str(&with("practice_growth_per_leader", 0.0)).is_ok());
        let mut json: serde_json::Value = serde_json::from_str(BUILTIN_LEADERSHIP_CONFIG).unwrap();
        json["acting_leader_turns"] = serde_json::json!(0);
        assert!(LeadershipConfig::from_json_str(&json.to_string()).is_err());
    }

    #[test]
    fn an_efficiency_above_one_is_refused_and_one_is_kept() {
        assert!(matches!(
            LeadershipConfig::from_json_str(&with("over_reach_efficiency", 1.5)),
            Err(LeadershipConfigError::Invalid(_))
        ));
        assert!(LeadershipConfig::from_json_str(&with("over_reach_efficiency", 1.0)).is_ok());
    }

    #[test]
    fn leader_stages_that_could_overlap_and_impossible_chances_are_refused() {
        for (key, value) in [
            ("leader_age_youngest", serde_json::json!(51)),
            ("leader_age_oldest", serde_json::json!(51)),
            ("leader_middle_age", serde_json::json!(45)),
            ("leader_old_age", serde_json::json!(50)),
            ("leader_stage_spread", serde_json::json!(1.0)),
            ("leader_stage_spread", serde_json::json!(-0.1)),
            ("leader_death_young", serde_json::json!(-0.1)),
            ("leader_death_middle", serde_json::json!(1.5)),
            ("leader_death_old", serde_json::json!(2.0)),
            ("leader_death_old_rise", serde_json::json!(-0.001)),
        ] {
            let mut json: serde_json::Value =
                serde_json::from_str(BUILTIN_LEADERSHIP_CONFIG).expect("the builtin");
            json[key] = value.clone();
            assert!(
                LeadershipConfig::from_json_str(&json.to_string()).is_err(),
                "{key} = {value}"
            );
        }
    }

    #[test]
    fn an_unknown_or_missing_key_is_refused() {
        assert!(LeadershipConfig::from_json_str(r#"{"practice_threshold": 3.0}"#).is_err());
        let mut json: serde_json::Value = serde_json::from_str(BUILTIN_LEADERSHIP_CONFIG).unwrap();
        json["extra"] = serde_json::json!(1);
        assert!(LeadershipConfig::from_json_str(&json.to_string()).is_err());
    }
}
