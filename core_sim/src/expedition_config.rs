//! Data-driven tuning for scouting expeditions (traveling parties).
//!
//! Loaded from `data/expedition_config.json`. An **expedition** is a detached `StartingUnit` band
//! (a `PopulationCohort` tagged `Expedition`, deliberately lacking `ResidentBand`) that a faction
//! outfits with workers + provisions and drives out to explore. This config holds the levers that
//! shape how big a party can be, how far it can report from (communication range), what it observes
//! per turn, and how its carried provisions are drawn and consumed. Mirrors the `sites_config.rs` /
//! `fauna_config.rs` loader pattern (baked-in builtin + optional file/env override), so tuning an
//! expedition is a JSON edit, no code — **plus** the `crisis_config.rs` validation convention:
//! [`ExpeditionConfig::validate`] runs inside `from_json_str`, so no load path can hand the sim a
//! config that would silently disable expeditions (see that method for what is bounded and why).

use std::{
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
};

use bevy::prelude::Resource;
use serde::Deserialize;
use thiserror::Error;

use crate::carry::CarryConfig;
use crate::config_load::{load_config_from_env, ConfigLoadError};

pub const BUILTIN_EXPEDITION_CONFIG: &str = include_str!("data/expedition_config.json");

/// Root expedition configuration. Every lever here is a tuning knob read through the handle — no
/// bare literal drives expedition behavior. The builtin JSON carries all fields (it is the single
/// source of the shipped defaults), so no `#[serde(default)]` merge is needed; a malformed, partial,
/// **or invariant-breaking** override file is rejected and falls back to the builtin via
/// [`load_expedition_config_from_env`]. See [`ExpeditionConfig::validate`] for what is enforced and
/// what is deliberately left free.
#[derive(Debug, Clone, Deserialize)]
pub struct ExpeditionConfig {
    /// Base communication range (tiles): the expedition only flushes its observed tiles to the
    /// faction map while within this hex distance of its home band. Early-game default is short so
    /// distant exploration reports back "as a lump on return".
    pub comm_range_tiles: u32,
    /// Multiplier on `comm_range_tiles` reserved for a future movement/comm-tech signal. Stubbed at
    /// 1.0 today — mirrors migration's stubbed movement-tech factor.
    // TODO(phase2): scale by movement/comm tech; mirrors migration's stubbed factor.
    pub comm_range_tech_factor: f32,
    /// **The detached party's per-turn line-of-sight observation radius, at the EQUIPPED tier.** The
    /// party resolves it through
    /// [`crate::equipment_config::EquipmentConfig::expedition_sight_range`] against the kit it was
    /// launched with and its own wear — the same two-tier shape `labor_config.scout.vantage_range`
    /// has for a resident band's posted vantage.
    ///
    /// The **bare** reading is the `wayfinding` item's `expedition_sight_range` (`6.0`), which is
    /// the flat radius this key used to be and matches the band base sight
    /// (`visibility_config.json` BandScout `base_range` 6): a party carrying no wayfinding gear sees
    /// exactly as far as it always did and reports on a comm-range delay, and only a kitted one sees
    /// further.
    pub observe_sight_range: u32,
    /// Provisions drawn from the home band's larder at launch = `party × hex-distance-to-target ×
    /// this`.
    pub provision_draw_per_worker_per_tile: f32,
    /// Provisions the party consumes per turn = `party × this`. Non-fatal at zero in v1
    /// (deterministic success). Scouts and shipments only — a raiding party lives off its own kills.
    pub provision_upkeep_per_worker: f32,
    /// Raiding-party tuning — the pack a denial raid hauls home in, how close it must stand to its
    /// herd, and how far its forecast looks. The block keeps its `hunt` name: it is the hunt *job's*
    /// party, whichever mission sends it.
    pub hunt: HuntExpeditionConfig,
    /// **THE pack** — what one person carries and what each kind of good weighs in it, for every
    /// carrier: a band split, a long move, a trade shipment ([`crate::carry`]).
    pub carry: CarryConfig,
    /// Scout opportunistic-replenish (PR 2) tuning — when/where a scout tops up off passing game.
    pub replenish: ReplenishConfig,
    /// Band-fission floors — the two worker counts a `split_band` must clear, one on each half
    /// (`docs/plan_band_fission.md` §Q2).
    pub settle: SettleConfig,
    /// Party defection — when a detached party leaves its people for a better-off one
    /// (`docs/plan_band_fission.md` §Defection).
    pub defection: DefectionConfig,
}

/// Raiding-party levers — the detached party a denial raid sends (`docs/plan_denial_raid.md`). The
/// party follows its herd, works it, and carries home what fits in its pack (`carry::carry_capacity` of
/// the party — the raid has no pack lever of its own). A far *hunt* is not an expedition at all: it is a work party (`crate::work_party`), tuned in `labor_config.json`.
#[derive(Debug, Clone, Deserialize)]
pub struct HuntExpeditionConfig {
    /// How close (hex distance) the party must be to the herd to take food this turn.
    pub reach_tiles: u32,
    /// How far forward the denial forecast (`denial_forecast`) simulates the raid before giving up
    /// and reporting `horizon` (or `repelled`). Default **60**. It bounds query time — each
    /// projection costs `3 × this` turn-steps — and past it the exact turn count carries no
    /// information a player can act on. **Echoed onto every cohort** as
    /// `expeditionForecastHorizonTurns`, the scale the forecast's `0` sentinels are relative to.
    pub forecast_horizon_turns: u32,
}

/// Scout opportunistic-replenish levers: the scout's own use of the shared `hunt_take` primitive.
#[derive(Debug, Clone, Deserialize)]
pub struct ReplenishConfig {
    /// Top up when remaining provisions are below `party_workers × provision_upkeep_per_worker ×
    /// this` (i.e. fewer than this many turns of upkeep remain).
    pub low_turns: u32,
    /// The scout must be within this hex distance of a huntable herd to top up.
    pub reach_tiles: u32,
}

/// Band-fission floors (`docs/plan_band_fission.md` §Q2, *What floors must hold?*) — the gate on
/// `split_band`, where a resident band divides in two on the tile it stands on.
///
/// **Two dials, both counted in workers, both evaluated at the split**, which is the only moment
/// there is: the new band opens on the tile its parent already held, so neither reachability nor
/// habitability is a question anyone can ask. They are also reported **together** — a split that is
/// both too small and leaves the parent short has two things to fix, and naming one at a time would
/// teach the rules one refusal at a time.
#[derive(Debug, Clone, Deserialize)]
pub struct SettleConfig {
    /// The **new** band must start with at least this many working-age people. Below it there is no
    /// labor pool to allocate and the band is a death notice with a marker on it.
    pub min_founding_workers: u32,
    /// The **parent** must still hold at least this many working-age people once the split is made.
    /// The guard against hollowing out the home band to crew a second one and killing both.
    ///
    /// **`0` is a legitimate setting here, unlike its sibling above** — it means "the parent may
    /// give everything", which is a real (if unwise) policy and the way a playtest turns the floor
    /// off. `min_founding_workers` has no such reading: a band of nobody is not a band.
    pub parent_min_workers: u32,
}

/// Party-defection levers (`docs/plan_band_fission.md` §"Scouts: a party goes whole").
///
/// A detached party is a few people far from home, so a fraction of it is not a thing: it goes
/// whole or not at all. Each turn its home band is below the wellbeing push threshold and it has a
/// qualifying foreign band in sight, it accrues `migration_move_fraction(home morale)` of **pull**
/// (`advance_party_defection`); a turn without one resets it. Every other number is the wellbeing
/// trickle's own (`wellbeing_config.json` → `migration.*`) — one rule has one set of dials.
#[derive(Debug, Clone, Deserialize)]
pub struct DefectionConfig {
    /// The pull a party must accrue before it joins the band it has been watching. At rock-bottom
    /// home morale (rate `max_rate` 0.15) the shipped `0.3` is two turns in sight; at morale 0.2
    /// (rate 0.03) it is ten.
    ///
    /// **`0` is legal** and means "a party defects the first turn it qualifies" — the same turn it
    /// accrues any pull at all, since accrual needs a positive move fraction.
    pub party_pull_threshold: f32,
}

/// The smallest meaningful value for a **counted** lever (turns or tiles). At `0` the behaviour the
/// lever gates does not run *at all* rather than running weakly: a `0` forecast horizon simulates
/// **zero** turns (so every raid reports a verdict it never ran), a
/// `0` reach can never be satisfied against a roaming herd, a `0` `low_turns` never triggers a
/// replenish. That is a silently disabled feature, not a tuning — so these levers are bounded here.
const MIN_COUNTED_LEVER: u32 = 1;
/// The floor of `carry.travois_carry_multiplier`: `1.0` is "the skill changes nothing", and below it
/// the lesson would shrink the pack of the people who learned it.
const MIN_TRAVOIS_CARRY_MULTIPLIER: f32 = 1.0;

impl ExpeditionConfig {
    pub fn builtin() -> Arc<Self> {
        Arc::new(
            Self::from_json_str(BUILTIN_EXPEDITION_CONFIG)
                .expect("builtin expedition config should parse and validate"),
        )
    }

    pub fn from_json_str(json: &str) -> Result<Self, ExpeditionConfigError> {
        let config: ExpeditionConfig = serde_json::from_str(json)?;
        config.validate()?;
        Ok(config)
    }

    pub fn from_file(path: &Path) -> Result<Self, ExpeditionConfigError> {
        let contents = fs::read_to_string(path).map_err(|source| ExpeditionConfigError::Read {
            path: path.to_path_buf(),
            source,
        })?;
        ExpeditionConfig::from_json_str(&contents)
    }

    /// Enforce the invariants that, if broken, would make an expedition **silently do nothing**
    /// rather than behave differently — the class of hole a `0` is most likely to open. Mirrors the
    /// `crisis_config.rs` loader convention (validate inside `from_json_str`, so **every** load path
    /// — builtin, default file, and the `EXPEDITION_CONFIG_PATH` override — is covered).
    ///
    /// Deliberately **unbounded** (they have coherent meanings at their extremes, so bounding them
    /// would be inventing policy): `comm_range_tiles` (`0` = "the party must physically walk back
    /// into camp to report") and the upper end of `hunt.forecast_horizon_turns` (it costs query
    /// time, on demand, which is an operator's call rather than an invariant).
    pub fn validate(&self) -> Result<(), ExpeditionConfigError> {
        // Negative/NaN would saturate to `0` in `effective_comm_range`'s `as u32` cast, silently
        // zeroing the comm range whatever `comm_range_tiles` says.
        require_positive_finite("comm_range_tech_factor", self.comm_range_tech_factor)?;
        // A scout that observes nothing is not a scout.
        require_at_least(
            "observe_sight_range",
            self.observe_sight_range,
            MIN_COUNTED_LEVER,
        )?;
        // Both are legitimately `0` (free launches / no upkeep — v1 ships deterministic success), but
        // a *negative* draw would pay the band provisions for launching a party.
        require_non_negative_finite(
            "provision_draw_per_worker_per_tile",
            self.provision_draw_per_worker_per_tile,
        )?;
        require_non_negative_finite(
            "provision_upkeep_per_worker",
            self.provision_upkeep_per_worker,
        )?;

        // The take *and* the trip-completion decision both live inside the reach guard; `0` demands
        // the party stand on the herd's exact tile, which a roaming herd may never allow.
        require_at_least("hunt.reach_tiles", self.hunt.reach_tiles, MIN_COUNTED_LEVER)?;
        // **The bug this validator was written for.** The forecast loops `1..=horizon`, so a `0`
        // horizon simulates zero turns and every raid reports a verdict it never ran.
        require_at_least(
            "hunt.forecast_horizon_turns",
            self.hunt.forecast_horizon_turns,
            MIN_COUNTED_LEVER,
        )?;

        // THE pack = `workers × the porter's lift`. At `0` nobody can carry anything — every split
        // takes nothing, every long move sheds everything and every shipment is refused over its
        // cap, so the verbs silently cease to exist.
        self.validate_carriers()?;
        // `0` is a real setting on every weight ("weightless"), but a *negative* weight would let a
        // carrier buy pack space by loading goods, so a big enough load would cost nothing. (A
        // material's weight is `materials.json`'s, validated positive there.)
        require_non_negative_finite("carry.fodder_carry_weight", self.carry.fodder_carry_weight)?;
        require_non_negative_finite("carry.item_carry_weight", self.carry.item_carry_weight)?;
        require_non_negative_finite(
            "carry.opening_goods_per_worker",
            self.carry.opening_goods_per_worker,
        )?;
        // TRAVOIS multiplies the pack. Below 1.0 learning it would SHRINK a back's load, and a
        // non-finite value would poison every capacity.
        if !self.carry.travois_carry_multiplier.is_finite()
            || self.carry.travois_carry_multiplier < MIN_TRAVOIS_CARRY_MULTIPLIER
        {
            return Err(ExpeditionConfigError::Invalid {
                field: "carry.travois_carry_multiplier",
                constraint: format!("be finite and at least {MIN_TRAVOIS_CARRY_MULTIPLIER}"),
                value: self.carry.travois_carry_multiplier.to_string(),
            });
        }

        // Scouts top up below `party × upkeep × low_turns`; `0` never triggers, and a `0` reach
        // demands the herd's exact tile.
        require_at_least(
            "replenish.low_turns",
            self.replenish.low_turns,
            MIN_COUNTED_LEVER,
        )?;
        require_at_least(
            "replenish.reach_tiles",
            self.replenish.reach_tiles,
            MIN_COUNTED_LEVER,
        )?;

        // At `0` the founding-party gate cannot refuse anything — every party clears a floor of
        // none — which is a silently disabled feature rather than a tuning. The value that means
        // "turn the gate off for a playtest" is `1`: a party of one, which is a real party.
        require_at_least(
            "settle.min_founding_workers",
            self.settle.min_founding_workers,
            MIN_COUNTED_LEVER,
        )?;

        // `0` is a real setting (defect on the first qualifying turn), but a negative or NaN
        // threshold would compare as "already reached" or "never reached" for reasons no one set.
        require_non_negative_finite(
            "defection.party_pull_threshold",
            self.defection.party_pull_threshold,
        )?;

        Ok(())
    }

    /// **The carrier table's invariants** — ids unique, exactly one `porter` row, every lift
    /// positive and finite. The porter is required because [`crate::carry::per_worker_carry`]
    /// resolves to it, and a duplicate id would make "the row named X" ambiguous.
    fn validate_carriers(&self) -> Result<(), ExpeditionConfigError> {
        let mut seen = std::collections::BTreeSet::new();
        for row in &self.carry.carriers {
            if !seen.insert(row.id.as_str()) {
                return Err(ExpeditionConfigError::Invalid {
                    field: "carry.carriers.id",
                    constraint: "be unique across the carrier table".to_string(),
                    value: row.id.clone(),
                });
            }
            // The porter carries its own lift; an item row's lift is the item's own `lift_stat` (`hunt_carry` or `forage_hold`)
            // (validated against equipment.json at boot), so a number on it would be a second home.
            match (row.lift_per_worker, row.needs_item.is_some()) {
                (Some(lift), false) => {
                    require_positive_finite("carry.carriers.lift_per_worker", lift)?
                }
                (None, true) => {}
                _ => {
                    return Err(ExpeditionConfigError::Invalid {
                        field: "carry.carriers.lift_per_worker",
                        constraint:
                            "be present on the porter and absent on an item carrier (its lift is the item's own lift stat, hunt_carry or forage_hold)"
                                .to_string(),
                        value: row.id.clone(),
                    })
                }
            }
            if (row.id == crate::carry::PORTER_CARRIER_ID) != row.needs_item.is_none() {
                return Err(ExpeditionConfigError::Invalid {
                    field: "carry.carriers.needs_item",
                    constraint: "be absent on the porter and present on every other carrier"
                        .to_string(),
                    value: row.id.clone(),
                });
            }
        }
        let porters = self
            .carry
            .carriers
            .iter()
            .filter(|row| row.id == crate::carry::PORTER_CARRIER_ID)
            .count();
        if porters != 1 {
            return Err(ExpeditionConfigError::Invalid {
                field: "carry.carriers",
                constraint: format!("hold exactly one `{}` row", crate::carry::PORTER_CARRIER_ID),
                value: porters.to_string(),
            });
        }
        Ok(())
    }

    /// Effective communication range in tiles (`comm_range_tiles × comm_range_tech_factor`, rounded).
    pub fn effective_comm_range(&self) -> u32 {
        (self.comm_range_tiles as f32 * self.comm_range_tech_factor).round() as u32
    }
}

fn require_at_least(
    field: &'static str,
    value: u32,
    min: u32,
) -> Result<(), ExpeditionConfigError> {
    if value < min {
        return Err(ExpeditionConfigError::Invalid {
            field,
            constraint: format!("be at least {min}"),
            value: value.to_string(),
        });
    }
    Ok(())
}

fn require_positive_finite(field: &'static str, value: f32) -> Result<(), ExpeditionConfigError> {
    if !value.is_finite() || value <= 0.0 {
        return Err(ExpeditionConfigError::Invalid {
            field,
            constraint: "be finite and greater than 0".to_string(),
            value: value.to_string(),
        });
    }
    Ok(())
}

fn require_non_negative_finite(
    field: &'static str,
    value: f32,
) -> Result<(), ExpeditionConfigError> {
    if !value.is_finite() || value < 0.0 {
        return Err(ExpeditionConfigError::Invalid {
            field,
            constraint: "be finite and at least 0".to_string(),
            value: value.to_string(),
        });
    }
    Ok(())
}

#[derive(Debug, Error)]
pub enum ExpeditionConfigError {
    #[error("failed to read expedition config from {path:?}: {source}")]
    Read {
        path: PathBuf,
        #[source]
        source: io::Error,
    },
    #[error("failed to parse expedition config: {0}")]
    Parse(#[from] serde_json::Error),
    #[error("invalid expedition config: `{field}` must {constraint}, got {value}")]
    Invalid {
        field: &'static str,
        constraint: String,
        value: String,
    },
}

impl ConfigLoadError for ExpeditionConfigError {
    /// Only a genuinely absent file is a benign absence; every other variant is a file that is
    /// there and wrong, which the boot loader refuses to paper over with the builtin.
    fn is_not_found(&self) -> bool {
        matches!(self, Self::Read { source, .. } if source.kind() == io::ErrorKind::NotFound)
    }
}

/// Handle for accessing the expedition configuration.
#[derive(Resource, Debug, Clone)]
pub struct ExpeditionConfigHandle(pub Arc<ExpeditionConfig>);

impl ExpeditionConfigHandle {
    pub fn new(config: Arc<ExpeditionConfig>) -> Self {
        Self(config)
    }

    pub fn get(&self) -> Arc<ExpeditionConfig> {
        Arc::clone(&self.0)
    }

    pub fn replace(&mut self, config: Arc<ExpeditionConfig>) {
        self.0 = config;
    }
}

impl Default for ExpeditionConfigHandle {
    fn default() -> Self {
        Self(ExpeditionConfig::builtin())
    }
}

/// Metadata about the expedition configuration source.
#[derive(Resource, Debug, Clone, Default)]
pub struct ExpeditionConfigMetadata {
    path: Option<PathBuf>,
}

impl ExpeditionConfigMetadata {
    pub fn new(path: Option<PathBuf>) -> Self {
        Self { path }
    }

    pub fn path(&self) -> Option<&PathBuf> {
        self.path.as_ref()
    }

    pub fn set_path(&mut self, path: Option<PathBuf>) {
        self.path = path;
    }
}

/// Load expedition configuration from environment (`EXPEDITION_CONFIG_PATH`) or the default data
/// path. Not wired into the `reload_config` hot-reload path (mirrors `sites_config.json` /
/// `fauna_config.json`).
///
/// The file goes through [`ExpeditionConfig::from_json_str`], so it is **validated** before it can
/// reach the sim: a config that would silently disable a feature (a `0` forecast horizon, a `0`
/// carry cap, …) is refused, and a broken invariant is as fatal as a parse error — a bad config can
/// never quietly do something plausible.
///
/// Only an absent *default* path falls back to the builtin; a present-but-broken file, or a
/// `EXPEDITION_CONFIG_PATH` that names a missing or broken file, is a boot panic — see
/// [`crate::config_load::resolve_config`].
pub fn load_expedition_config_from_env() -> (Arc<ExpeditionConfig>, ExpeditionConfigMetadata) {
    let (config, source) = load_config_from_env(
        "EXPEDITION_CONFIG_PATH",
        "expedition_config",
        "src/data/expedition_config.json",
        ExpeditionConfig::builtin,
        ExpeditionConfig::from_file,
    );
    (config, ExpeditionConfigMetadata::new(source))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The shipped builtin, mutated per-test to break exactly one invariant.
    fn valid_config() -> ExpeditionConfig {
        ExpeditionConfig::from_json_str(BUILTIN_EXPEDITION_CONFIG).expect("builtin is valid")
    }

    /// Assert `config` is rejected by `validate()` and that the error names `field`.
    fn assert_rejects(config: ExpeditionConfig, field: &str) {
        match config.validate() {
            Err(ExpeditionConfigError::Invalid { field: got, .. }) => assert_eq!(
                got, field,
                "validate() rejected the config, but blamed the wrong field"
            ),
            other => panic!("expected `{field}` to be rejected, got {other:?}"),
        }
    }

    #[test]
    fn builtin_config_parses() {
        let config = ExpeditionConfig::builtin();
        assert_eq!(config.comm_range_tiles, 2);
        assert_eq!(config.observe_sight_range, 9);
        assert!(config.provision_draw_per_worker_per_tile > 0.0);
        assert!(config.provision_upkeep_per_worker > 0.0);
        assert!(config.hunt.reach_tiles >= 1);
        // The forecast horizon must simulate at least one turn — at `0` the forecast's
        // `1..=horizon` loop runs zero times and EVERY raid reports a verdict it never ran.
        assert!(config.hunt.forecast_horizon_turns >= 1);
        assert!(config.replenish.low_turns >= 1);
        assert!(config.replenish.reach_tiles >= 1);
        // A floor of `0` would refuse nothing, so the gate must ship above it.
        assert!(config.settle.min_founding_workers >= 1);
        assert!(config.defection.party_pull_threshold >= 0.0);
    }

    /// A negative or NaN pull threshold is refused — `0` is a real setting, below it is not.
    #[test]
    fn a_negative_or_nan_party_pull_threshold_is_refused() {
        let mut config = valid_config();
        config.defection.party_pull_threshold = -0.1;
        assert_rejects(config, "defection.party_pull_threshold");
        let mut config = valid_config();
        config.defection.party_pull_threshold = f32::NAN;
        assert_rejects(config, "defection.party_pull_threshold");
        let mut config = valid_config();
        config.defection.party_pull_threshold = 0.0;
        assert!(
            config.validate().is_ok(),
            "a zero threshold is a legal setting"
        );
    }

    /// **The regression this validator exists for.** A `0` forecast horizon used to be accepted
    /// silently and blanked every raid forecast (zero simulated turns). It must now be *rejected*,
    /// not merely "not shipped".
    #[test]
    fn zero_forecast_horizon_is_rejected() {
        let mut config = valid_config();
        config.hunt.forecast_horizon_turns = 0;
        assert_rejects(config, "hunt.forecast_horizon_turns");
    }

    /// The guard must hold through the real load path too — an `EXPEDITION_CONFIG_PATH`-style JSON
    /// override with a `0` horizon is refused by `from_json_str`, so it can never reach the sim.
    #[test]
    fn zero_forecast_horizon_is_rejected_when_loaded_from_json() {
        let json = BUILTIN_EXPEDITION_CONFIG.replace(
            "\"forecast_horizon_turns\": 60",
            "\"forecast_horizon_turns\": 0",
        );
        assert!(
            json != BUILTIN_EXPEDITION_CONFIG,
            "the builtin's forecast_horizon_turns default moved — update this test's patch"
        );
        match ExpeditionConfig::from_json_str(&json) {
            Err(ExpeditionConfigError::Invalid { field, .. }) => {
                assert_eq!(field, "hunt.forecast_horizon_turns");
            }
            other => panic!("a 0-horizon override must be rejected at load, got {other:?}"),
        }
    }

    /// One rejection case: the field the error must blame, and the mutation that breaks it.
    type RejectionCase = (&'static str, fn(&mut ExpeditionConfig));

    /// Every other lever whose `0` (or negative/NaN) would silently disable behaviour rather than
    /// tune it. One case per bounded lever — the guard is proven, not assumed.
    #[test]
    fn levers_that_would_silently_disable_a_feature_are_rejected() {
        let cases: Vec<RejectionCase> = vec![
            // Saturates to a 0 comm range in the `as u32` cast, whatever comm_range_tiles says.
            ("comm_range_tech_factor", |c| c.comm_range_tech_factor = 0.0),
            ("comm_range_tech_factor", |c| {
                c.comm_range_tech_factor = -1.0
            }),
            ("comm_range_tech_factor", |c| {
                c.comm_range_tech_factor = f32::NAN
            }),
            // A scout that observes nothing.
            ("observe_sight_range", |c| c.observe_sight_range = 0),
            // A negative draw would *pay* the band for launching a party.
            ("provision_draw_per_worker_per_tile", |c| {
                c.provision_draw_per_worker_per_tile = -1.0
            }),
            ("provision_upkeep_per_worker", |c| {
                c.provision_upkeep_per_worker = -1.0
            }),
            // Reach 0 → the party must stand on a roaming herd's exact tile to ever take or finish.
            ("hunt.reach_tiles", |c| c.hunt.reach_tiles = 0),
            // 0 → a scout never tops up / must stand on the herd's exact tile.
            ("replenish.low_turns", |c| c.replenish.low_turns = 0),
            ("replenish.reach_tiles", |c| c.replenish.reach_tiles = 0),
            // 0 → the founding-party floor refuses nothing; the gate is off rather than tuned.
            ("settle.min_founding_workers", |c| {
                c.settle.min_founding_workers = 0
            }),
            // A NEGATIVE cargo weight lets a party buy pack space by loading goods, so a big enough
            // shipment weighs nothing. `0` is a real setting on both ("weightless"), which is why
            // only the negative and non-finite cases appear here.
            ("carry.carriers.lift_per_worker", |c| {
                c.carry.set_porter_lift(0.0)
            }),
            ("carry.carriers.lift_per_worker", |c| {
                c.carry.set_porter_lift(f32::NAN)
            }),
            ("carry.carriers.id", |c| {
                let porter = c.carry.porter().clone();
                c.carry.carriers.push(porter)
            }),
            ("carry.carriers", |c| c.carry.carriers.clear()),
            // Renaming the porter leaves a carrier with an item and no porter: the missing `needs_item`
            // on the (renamed) porter row is what is refused first.
            ("carry.carriers.needs_item", |c| {
                c.carry.carriers[0].id = "cart".into()
            }),
            ("carry.fodder_carry_weight", |c| {
                c.carry.fodder_carry_weight = -1.0
            }),
            ("carry.fodder_carry_weight", |c| {
                c.carry.fodder_carry_weight = f32::NAN
            }),
            ("carry.item_carry_weight", |c| {
                c.carry.item_carry_weight = -1.0
            }),
            ("carry.item_carry_weight", |c| {
                c.carry.item_carry_weight = f32::INFINITY
            }),
        ];

        for (field, break_it) in cases {
            let mut config = valid_config();
            break_it(&mut config);
            assert_rejects(config, field);
        }
    }

    /// The invariants are a floor, not a straitjacket: the levers with coherent meanings at `0` stay
    /// loadable, so validation never invents policy the design didn't ask for.
    #[test]
    fn deliberately_unbounded_levers_still_validate() {
        let mut config = valid_config();
        // "The party must physically walk back into camp to report."
        config.comm_range_tiles = 0;
        // Free launches, no upkeep (v1 ships deterministic success).
        config.provision_draw_per_worker_per_tile = 0.0;
        config.provision_upkeep_per_worker = 0.0;
        // "Hay is weightless" / "gear is weightless" — coherent playtest settings on both cargo
        // weights, which is why they are bounded below at zero rather than above it.
        config.carry.fodder_carry_weight = 0.0;
        config.carry.item_carry_weight = 0.0;
        assert!(config.validate().is_ok());
    }

    #[test]
    fn effective_comm_range_applies_factor() {
        let config = ExpeditionConfig::builtin();
        assert_eq!(config.effective_comm_range(), config.comm_range_tiles);
    }
}
