//! Resolver tuning for the combat subsystem (`data/combat_config.json`).
//!
//! This file is **resolver tuning, not creature identity** (`docs/plan_predators.md`): the severity
//! constants [`crate::combat::resolve_fight`] reads. Creature stats live with their creature (animals
//! → [`crate::fauna_config::SpeciesDef`], humans → [`crate::creatures_config`]); this holds only the
//! knobs that shape *how a fight resolves*. Mirrors the `expedition_config.rs` loader convention
//! (baked-in builtin + `COMBAT_CONFIG_PATH` override + [`CombatConfig::validate`] inside
//! `from_json_str`, so a broken override is rejected at **error** level and the builtin used).

use std::{
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
};

use bevy::prelude::Resource;
use serde::Deserialize;
use thiserror::Error;

use crate::combat::CombatTuning;
use crate::config_load::{load_config_from_env, ConfigLoadError};

pub const BUILTIN_COMBAT_CONFIG: &str = include_str!("data/combat_config.json");

/// Root combat-resolver configuration. Every lever is read through the handle into a
/// [`CombatTuning`] passed to the pure resolver — no bare literal drives the fight math.
#[derive(Debug, Clone, Deserialize)]
pub struct CombatConfig {
    /// Scales every side's total losses (`docs/plan_predators.md`). Ships **1.0**.
    pub lethality: f32,
    /// A loser whose losses exceed this fraction of its headcount is driven off (`disengaged`) rather
    /// than annihilated. Ships **0.5**.
    pub disengage_fraction: f32,
    /// **How much bloodier a hunt is when a detached expedition fights it** — a multiplier on
    /// `lethality` applied only in the expedition-hunt adapter (`advance_expeditions`), never the
    /// resident-band path. A hunting party is far from home, unsupported and tired, so the same beast
    /// costs it more. Ships **1.5**. A deferred general combat-modifiers layer (proximity / fatigue /
    /// supply, plus a *home-advantage* discount for local hunts) will supersede this flat dial. Ships
    /// finite & `> 0`.
    pub expedition_danger_multiplier: f32,
    /// **The most attackers that can fight ONE target at once** in close combat
    /// ([`crate::combat::blows_reaching`]) — the world's cap; each weapon and species authors its own
    /// `full_strength` / `crowd_falloff` shape under it. Ships **4**; finite and `>= 1`.
    pub close_combat_max: f32,
    /// **The least a crew's expected take per hunter per turn must be, in FOOD, for the staffing
    /// readouts to plan around it** (`fauna::crew_worth_planning`). The roll gives every pairing a
    /// chance, so a bare hand on a boar is not forbidden, only worthless; this is where worthless
    /// starts. Below it the auto-hunt does not send the crew and the kit picker does not count the
    /// hand as armed; the player can still send it. Ships **0.02** (bare hands on a boar take about
    /// 0.012 and fall under it). Finite and `>= 0`.
    pub min_viable_take: f32,
    /// **How steeply the lucky blow climbs with a blow's weight against the target's durability**:
    /// a landed blow downs its target outright with chance `min(1, (blow / durability)^this)`.
    /// Ships **2**; finite and `>= 1` (below 1 a feather would out-roll a hammer).
    pub lucky_steepness: f32,
    /// **How much of its own `durability` a wounded body knits back per turn out of contact** — the
    /// decay half of [`crate::combat::DamageLedger`]. Ships **0.2** (five quiet turns clear any
    /// wound); finite, `> 0` and `<= 1`.
    pub wound_recovery_rate: f32,
    /// **Damage a hunt does to its own party per ANIMAL ENGAGED**, independent of what the quarry
    /// swings (`docs/plan_hunt_through_combat.md` §4.6) — hunters fall, are trampled in a drive, cut
    /// themselves butchering.
    ///
    /// **A lever, not a per-species field**: the danger is in the activity, not in the rabbit, so it
    /// scales with the *engagement* and lives here beside `expedition_danger_multiplier` — the other
    /// dial in this file that only the hunt adapter reads. Ships **0.15**, finite and `> 0`.
    pub hunt_injury_damage_per_animal: f32,
    /// **How wide the pre-commit forecast's reported range is**, in standard deviations of the take's
    /// own binomials (`docs/plan_hunt_through_combat.md` §6.4).
    ///
    /// A forecast has no event seed — [`crate::fauna::retreat_seed`] is `(map_seed, tick, herd,
    /// party)` and a projection cannot know a future tick — so it draws nothing and reads the
    /// distribution instead: the point estimate is the mean, the reported bounds are this many
    /// sigmas either side. Ships **2.0** (~95% of a normal-approximated binomial), which is the
    /// *"6–11, likely 9"* the design asks for.
    ///
    /// **It is a READOUT width, never a model term** — no resolution path reads it, so widening it
    /// cannot move a single animal. Finite and `> 0`: a `0` would report a point estimate as a
    /// certainty, which is exactly the promise this slice exists to stop making.
    pub forecast_range_sigmas: f32,
    /// **The brawl at a camp** — every lever a battle (`crate::battle`) reads. Required: a combat
    /// config without it is broken, not "default".
    pub battle: BattleConfig,
    /// **War between peoples** — every lever a unit sent at a rival camp reads
    /// (`.claude/rules/core_sim/battles.md` -> "War between peoples"). Required.
    pub war: WarConfig,
}

/// **War tuning** (`combat_config.json` -> `war`). Opening values to playtest.
#[derive(Debug, Clone, Deserialize)]
pub struct WarConfig {
    /// Turns of food a march carries beyond the walk there and back. Finite, `>= 0`.
    pub food_margin_turns: f32,
    /// Extra turns of food a march on a source carries, on top of the walk there and back
    /// (`docs/plan_warn_off.md` §3): the time the soldiers can hold the source before the food no
    /// longer covers the walk home. Bounded by the carry; `food=` overrides the whole figure.
    /// Finite, `>= 0`.
    pub source_hold_turns: f32,
    /// Hexes from the target camp at which a marching unit has arrived (`0` = the same tile).
    pub assault_radius: u32,
    /// Hexes within which two away units of different peoples, out of camp, open a battle in the
    /// open (`0` = the same hex only, `1` = the same or an adjacent hex).
    pub contact_radius: u32,
    /// Hexes within which an away unit sights another people's away unit (`army::sighting`). It
    /// feeds the sighted-armies set only; an away party's sight never reveals its people's map.
    pub unit_sight_tiles: u32,
    /// Turns a sighted army that left sight is kept as a last-seen entry (`in_sight` false, its
    /// last known tile) before it is dropped. `0` keeps none. A last-seen entry is never a target.
    pub last_seen_fade_turns: u32,
    /// Turns a unit marching on a camp stands at the gates (`MarchPhase::AtGates`, wire status
    /// `at_gates`) before the battle opens. `0` opens the battle on arrival, as before.
    pub standoff_turns: u32,
    /// Hexes from the camp at which a unit halts at the gates (read only when `standoff_turns > 0`;
    /// the larger of this and `assault_radius` is the halt distance). `>= 1`.
    pub standoff_radius: u32,
    /// Turns a following scout may have its army out of its sight before it turns for home. `>= 1`.
    pub scout_follow_lose_turns: u32,
    /// Hexes a scout party's sight is cut by when anyone looks for it (`war::sight_against_scouts`):
    /// a small party is hard to see. `0` hides nothing extra.
    pub scout_conceal_tiles: u32,
    /// Loss share (of start headcount) at which a recon party breaks and goes home: a small party
    /// of scouts does not stand. In `(0, 1]`.
    pub scout_break_share: f32,
    /// Turns a wounded person is out of work and out of fighting before healing. `>= 1`.
    pub wound_heal_turns: u32,
    /// Share of the healed who can never fight again (they work). In `[0, 1]`.
    pub wound_disability_share: f32,
    /// Share of those unfit to fight who can never work either (dependents like elders). In `[0, 1]`.
    pub wound_invalid_share: f32,
    /// Morale a band loses when its camp is taken (`CampTaken`, any victory order). In `[0, 1]`.
    pub camp_taken_morale_shock: f32,
    /// Morale a band loses for each warrior of its own killed in a battle at its camp. In `[0, 1]`.
    pub warrior_lost_morale_shock: f32,
    /// Turns a won unit waits for an order before it Raids. `>= 1`.
    pub victory_order_wait_turns: u32,
    /// Captives a raid may take per standing warrior of the unit. Finite, `>= 0`.
    pub captives_per_warrior: f32,
    /// Share of every store the band still holds that a raze burns. In `[0, 1]`.
    pub raze_burn_share: f32,
    /// The grievance a conquered band is set to. In `[0, 1]`.
    pub conquest_grievance: f32,
    /// Share of a march's warriors that desert each turn it has no food. In `[0, 1]`.
    pub starving_desertion_share: f32,
    /// Certainty a people gains of an enemy army per turn it is in sight at distance 1 (`army::sighting`).
    /// In `[0, 1]`.
    pub intel_gain_per_turn: f32,
    /// Each hex of distance beyond 1 multiplies the certainty gain by this. In `[0, 1]`.
    pub intel_gain_falloff: f32,
    /// Share of an army's size the published count range spans on each side at certainty 0.
    /// Finite, `>= 0`.
    pub intel_count_spread: f32,
    /// Hexes within which the nearest eye reads an army's weapons.
    pub intel_weapons_tiles: u32,
    /// Hexes within which the nearest eye reads an army's wounded.
    pub intel_wounded_tiles: u32,
    /// Sweeps a recon party must have followed an army before its stance is known.
    pub intel_stance_follow_turns: u32,
    /// Sweeps a recon party must have followed an army before its front order is known.
    pub intel_front_follow_turns: u32,
    /// Sweeps a recon party must have followed an army before its pursuit is known.
    pub intel_pursuit_follow_turns: u32,
    /// Readiness at or above which an army reads `fresh`. In `[0, 1]`, `>= readiness_worn_at`.
    pub readiness_fresh_at: f32,
    /// Readiness at or above which an army reads `worn` (below it, `battered`). In `[0, 1]`.
    pub readiness_worn_at: f32,
    /// Morale under which a unit in a battle is flagged `near_breaking`. In `[0, 1]`.
    pub near_breaking_morale: f32,
    /// Certainty at which a viewer makes a sighted unit out and learns its chain of command. In `[0, 1]`.
    pub intel_units_certainty: f32,
}

impl WarConfig {
    fn validate(&self) -> Result<(), CombatConfigError> {
        require_non_negative_finite("war.food_margin_turns", self.food_margin_turns)?;
        require_non_negative_finite("war.source_hold_turns", self.source_hold_turns)?;
        if self.victory_order_wait_turns == 0 {
            return Err(CombatConfigError::Invalid {
                field: "war.victory_order_wait_turns",
                constraint: "be at least 1".to_string(),
                value: self.victory_order_wait_turns.to_string(),
            });
        }
        if self.standoff_radius == 0 {
            return Err(CombatConfigError::Invalid {
                field: "war.standoff_radius",
                constraint: "be at least 1".to_string(),
                value: self.standoff_radius.to_string(),
            });
        }
        if self.scout_follow_lose_turns == 0 {
            return Err(CombatConfigError::Invalid {
                field: "war.scout_follow_lose_turns",
                constraint: "be at least 1".to_string(),
                value: self.scout_follow_lose_turns.to_string(),
            });
        }
        if !(self.scout_break_share > 0.0 && self.scout_break_share <= 1.0) {
            return Err(CombatConfigError::Invalid {
                field: "war.scout_break_share",
                constraint: "be in (0, 1]".to_string(),
                value: self.scout_break_share.to_string(),
            });
        }
        if self.wound_heal_turns == 0 {
            return Err(CombatConfigError::Invalid {
                field: "war.wound_heal_turns",
                constraint: "be at least 1".to_string(),
                value: self.wound_heal_turns.to_string(),
            });
        }
        require_unit_range(
            "war.wound_disability_share",
            self.wound_disability_share,
            true,
        )?;
        require_unit_range("war.wound_invalid_share", self.wound_invalid_share, true)?;
        require_unit_range(
            "war.camp_taken_morale_shock",
            self.camp_taken_morale_shock,
            true,
        )?;
        require_unit_range(
            "war.warrior_lost_morale_shock",
            self.warrior_lost_morale_shock,
            true,
        )?;
        require_non_negative_finite("war.captives_per_warrior", self.captives_per_warrior)?;
        require_unit_range("war.intel_gain_per_turn", self.intel_gain_per_turn, true)?;
        require_unit_range("war.intel_gain_falloff", self.intel_gain_falloff, true)?;
        require_non_negative_finite("war.intel_count_spread", self.intel_count_spread)?;
        require_unit_range("war.readiness_fresh_at", self.readiness_fresh_at, true)?;
        require_unit_range("war.readiness_worn_at", self.readiness_worn_at, true)?;
        if self.readiness_worn_at > self.readiness_fresh_at {
            return Err(CombatConfigError::Invalid {
                field: "war.readiness_worn_at",
                constraint: "be at most war.readiness_fresh_at".to_string(),
                value: self.readiness_worn_at.to_string(),
            });
        }
        require_unit_range("war.near_breaking_morale", self.near_breaking_morale, true)?;
        require_unit_range(
            "war.intel_units_certainty",
            self.intel_units_certainty,
            true,
        )?;
        require_unit_range("war.raze_burn_share", self.raze_burn_share, true)?;
        require_unit_range("war.conquest_grievance", self.conquest_grievance, true)?;
        require_unit_range(
            "war.starving_desertion_share",
            self.starving_desertion_share,
            true,
        )
    }
}

/// **Battle tuning** (`combat_config.json` → `battle`, `.claude/rules/core_sim/battles.md`). Every
/// one is an opening value to playtest, never a fact about the world; battle code reads these and
/// holds no number of its own.
#[derive(Debug, Clone, Deserialize)]
pub struct BattleConfig {
    /// Rounds a battle fights inside one turn's resolution. A battle unsettled after them carries
    /// over to the next turn. Whole, `>= 1`.
    pub rounds_per_turn: u32,
    /// Share of the blows a group on **Regroup** takes, against `1` for a group that holds. In
    /// `[0, 1]`.
    pub regroup_blow_share: f32,
    /// Share of the attacker's blows that land on the camp's **hidden non-fighters** each round
    /// while the defence holds. In `[0, 1]`; once the defence routs the attacker reaches them
    /// through its success action instead.
    pub stray_share: f32,
    /// Loss share (of start headcount) at which a group on **defence** breaks. In `(0, 1]`.
    pub break_point_defence: f32,
    /// Loss share at which a group on **attack** breaks. In `(0, 1]`.
    pub break_point_attack: f32,
    /// The fewest people (killed plus wounded) any group must lose before it can break: a small
    /// group's break share is raised to this many bodies. A count, finite and `>= 1`.
    pub break_min_losses: f32,
    /// Share of a normal round's blows a pursuit round strikes a fleeing group with. In `(0, 1]`.
    pub pursuit_blow_share: f32,
    /// The share of a new band's working-age workers its militia opens at (rounded to a count). In
    /// `[0, 1]`.
    pub militia_opening_share: f32,
    /// The army's opening defence share — what a Warrior card starts at before the player moves the
    /// slider. In `[0, 1]`.
    pub opening_defence_share: f32,
    /// Tiredness a fighter at the front gains each round, before its species' `tire_rate`. In
    /// `[0, 1]`.
    pub tiredness_per_round: f32,
    /// The least a tired cohort fights at (`m = max(this, 1 - tiredness)`): an exhausted group
    /// still fights. In `(0, 1]`.
    pub tiredness_floor: f32,
    /// Tiredness a waiting cohort recovers each round. In `[0, 1]`.
    pub recovery_waiting: f32,
    /// Tiredness every cohort of a group on Regroup recovers each round. In `[0, 1]`.
    pub recovery_regroup: f32,
    /// Tiredness everyone recovers between one turn and the next. In `[0, 1]`.
    pub recovery_overnight: f32,
    /// The top of the skill scale: a skill level lives in `[0, skill_max]` and multiplies a group's
    /// attack and defence by `(1 + skill)`. Finite and `> 0`.
    pub skill_max: f32,
    /// The level the army trains to in peace. In `[0, skill_max]`.
    pub skill_trained: f32,
    /// Skill the army gains per turn out of battle while under `skill_trained`. Finite, `>= 0`.
    pub train_rate_per_turn: f32,
    /// Skill a group gains for a round fought, scaled by `(1 - skill / skill_max)`. Finite, `>= 0`.
    pub battle_gain: f32,
    /// The skill at which the tier word reads *trained*; below it, *raw*. Positive.
    pub skill_tier_trained: f32,
    /// The skill at which the tier word reads *seasoned*. Above `skill_tier_trained`.
    pub skill_tier_seasoned: f32,
    /// The skill at which the tier word reads *veteran*. Above `skill_tier_seasoned`.
    pub skill_tier_veteran: f32,
    /// The share of a surprised side that can be engaged in round 1. In `(0, 1]`.
    pub surprise_ready_share: f32,
    /// The landing multiplier a surprised side fights round 1 at. In `(0, 1]`.
    pub surprise_landing: f32,
}
impl BattleConfig {
    fn validate(&self) -> Result<(), CombatConfigError> {
        if self.rounds_per_turn == 0 {
            return Err(CombatConfigError::Invalid {
                field: "battle.rounds_per_turn",
                constraint: "be at least 1".to_string(),
                value: self.rounds_per_turn.to_string(),
            });
        }
        require_unit_range("battle.regroup_blow_share", self.regroup_blow_share, true)?;
        require_unit_range("battle.stray_share", self.stray_share, true)?;
        require_unit_range(
            "battle.break_point_defence",
            self.break_point_defence,
            false,
        )?;
        require_unit_range("battle.break_point_attack", self.break_point_attack, false)?;
        if !self.break_min_losses.is_finite() || self.break_min_losses < 1.0 {
            return Err(CombatConfigError::Invalid {
                field: "battle.break_min_losses",
                constraint: "be finite and at least 1".to_string(),
                value: self.break_min_losses.to_string(),
            });
        }
        require_unit_range("battle.pursuit_blow_share", self.pursuit_blow_share, false)?;
        require_unit_range(
            "battle.militia_opening_share",
            self.militia_opening_share,
            true,
        )?;
        require_unit_range(
            "battle.opening_defence_share",
            self.opening_defence_share,
            true,
        )?;
        require_unit_range("battle.tiredness_per_round", self.tiredness_per_round, true)?;
        require_unit_range("battle.tiredness_floor", self.tiredness_floor, false)?;
        require_unit_range("battle.recovery_waiting", self.recovery_waiting, true)?;
        require_unit_range("battle.recovery_regroup", self.recovery_regroup, true)?;
        require_unit_range("battle.recovery_overnight", self.recovery_overnight, true)?;
        require_positive_finite("battle.skill_max", self.skill_max)?;
        if !self.skill_trained.is_finite()
            || self.skill_trained < 0.0
            || self.skill_trained > self.skill_max
        {
            return Err(CombatConfigError::Invalid {
                field: "battle.skill_trained",
                constraint: "be finite and in [0, skill_max]".to_string(),
                value: self.skill_trained.to_string(),
            });
        }
        require_non_negative_finite("battle.train_rate_per_turn", self.train_rate_per_turn)?;
        require_non_negative_finite("battle.battle_gain", self.battle_gain)?;
        require_positive_finite("battle.skill_tier_trained", self.skill_tier_trained)?;
        if !self.skill_tier_seasoned.is_finite()
            || self.skill_tier_seasoned <= self.skill_tier_trained
        {
            return Err(CombatConfigError::Invalid {
                field: "battle.skill_tier_seasoned",
                constraint: "be finite and above skill_tier_trained".to_string(),
                value: self.skill_tier_seasoned.to_string(),
            });
        }
        if !self.skill_tier_veteran.is_finite()
            || self.skill_tier_veteran <= self.skill_tier_seasoned
        {
            return Err(CombatConfigError::Invalid {
                field: "battle.skill_tier_veteran",
                constraint: "be finite and above skill_tier_seasoned".to_string(),
                value: self.skill_tier_veteran.to_string(),
            });
        }
        require_unit_range(
            "battle.surprise_ready_share",
            self.surprise_ready_share,
            false,
        )?;
        require_unit_range("battle.surprise_landing", self.surprise_landing, false)
    }
}

/// `value` must be finite and at least `0`.
fn require_non_negative_finite(field: &'static str, value: f32) -> Result<(), CombatConfigError> {
    if !value.is_finite() || value < 0.0 {
        return Err(CombatConfigError::Invalid {
            field,
            constraint: "be finite and at least 0".to_string(),
            value: value.to_string(),
        });
    }
    Ok(())
}

/// `value` must be finite and in `[0, 1]` (`zero_ok`) or `(0, 1]`.
fn require_unit_range(
    field: &'static str,
    value: f32,
    zero_ok: bool,
) -> Result<(), CombatConfigError> {
    let floor_ok = if zero_ok { value >= 0.0 } else { value > 0.0 };
    if !value.is_finite() || !floor_ok || value > MAX_FRACTION {
        return Err(CombatConfigError::Invalid {
            field,
            constraint: format!(
                "be finite and in {}0, {MAX_FRACTION}]",
                if zero_ok { "[" } else { "(" }
            ),
            value: value.to_string(),
        });
    }
    Ok(())
}

impl CombatConfig {
    pub fn builtin() -> Arc<Self> {
        Arc::new(
            Self::from_json_str(BUILTIN_COMBAT_CONFIG)
                .expect("builtin combat config should parse and validate"),
        )
    }

    pub fn from_json_str(json: &str) -> Result<Self, CombatConfigError> {
        let config: CombatConfig = serde_json::from_str(json)?;
        config.validate()?;
        Ok(config)
    }

    pub fn from_file(path: &Path) -> Result<Self, CombatConfigError> {
        let contents = fs::read_to_string(path).map_err(|source| CombatConfigError::Read {
            path: path.to_path_buf(),
            source,
        })?;
        CombatConfig::from_json_str(&contents)
    }

    /// The [`CombatTuning`] the pure resolver reads. Keeping the two types separate lets combat depend
    /// on nothing from the config layer.
    pub fn tuning(&self) -> CombatTuning {
        CombatTuning {
            lethality: self.lethality,
            disengage_fraction: self.disengage_fraction,
            close_combat_max: self.close_combat_max,
            person_body_mass: crate::combat::DEFAULT_PERSON_BODY_MASS,
            min_viable_take: self.min_viable_take,
            lucky_steepness: self.lucky_steepness,
            wound_recovery_rate: self.wound_recovery_rate,
            // Config describes a **live** fight; a forecast substitutes its own draw mode at the
            // point of use (`fauna::HuntDraw`), never in the loaded tuning.
            draw: crate::combat::StrikeDraw::Seeded,
        }
    }

    /// **[`Self::tuning`] as a DETACHED PARTY fights at it** — the base dials with `lethality` scaled
    /// by [`Self::expedition_danger_multiplier`]. A hunting party takes casualties like a resident
    /// band but bloodier: far from home and unsupported, so the same beast costs it more.
    ///
    /// **It is a named constructor because the scaling was being open-coded, and one caller got it
    /// wrong.** `advance_expeditions` (the live raid), the launch line and the in-flight ETA all
    /// applied it; the per-herd estimate tables did not, so both pre-launch tables priced a detached
    /// raid at *resident-hunt* lethality — under-stating casualties, and therefore over-stating the
    /// take and under-stating the fill time, on every expedition and denial raid they quoted. With
    /// one constructor there is no second copy of the multiplication to forget.
    ///
    /// Anything projecting or resolving an **expedition** reads this; a resident band reads
    /// [`Self::tuning`].
    pub fn expedition_tuning(&self) -> CombatTuning {
        let mut tuning = self.tuning();
        tuning.lethality *= self.expedition_danger_multiplier;
        tuning
    }

    /// Both severity dials must be finite and `> 0` (at `0` a fight is bloodless — the whole
    /// subsystem is silently disabled), and `disengage_fraction <= 1` (above a full headcount no loser
    /// could ever be flagged as merely driven off).
    pub fn validate(&self) -> Result<(), CombatConfigError> {
        require_positive_finite("lethality", self.lethality)?;
        require_positive_finite(
            "expedition_danger_multiplier",
            self.expedition_danger_multiplier,
        )?;
        require_positive_finite("disengage_fraction", self.disengage_fraction)?;
        if self.disengage_fraction > MAX_FRACTION {
            return Err(CombatConfigError::Invalid {
                field: "disengage_fraction",
                constraint: format!("be at most {MAX_FRACTION}"),
                value: self.disengage_fraction.to_string(),
            });
        }
        // A crowd of fewer than one attacker round a target is no fight at all, and a lucky
        // exponent under one lets a light blow out-roll a heavy one.
        if !self.min_viable_take.is_finite() || self.min_viable_take < 0.0 {
            return Err(CombatConfigError::Invalid {
                field: "min_viable_take",
                constraint: "be finite and at least 0".to_string(),
                value: self.min_viable_take.to_string(),
            });
        }
        for (field, value) in [
            ("close_combat_max", self.close_combat_max),
            ("lucky_steepness", self.lucky_steepness),
        ] {
            if !value.is_finite() || value < 1.0 {
                return Err(CombatConfigError::Invalid {
                    field,
                    constraint: "be finite and at least 1".to_string(),
                    value: value.to_string(),
                });
            }
        }
        // A share of `durability`, so the same `(0, 1]` bound. **`0` is rejected** on the same
        // reasoning as the dials above: a ledger that never decays is a wound the quarry carries for
        // the rest of the campaign, which is the "never forgets" end the design explicitly refused.
        require_positive_finite("wound_recovery_rate", self.wound_recovery_rate)?;
        if self.wound_recovery_rate > MAX_FRACTION {
            return Err(CombatConfigError::Invalid {
                field: "wound_recovery_rate",
                constraint: format!("be at most {MAX_FRACTION}"),
                value: self.wound_recovery_rate.to_string(),
            });
        }
        // Damage, not a fraction, so only the positive-finite half applies — but `0` is rejected for
        // the same reason every other severity dial here is: it silently deletes the baseline risk
        // rather than tuning it down.
        require_positive_finite(
            "hunt_injury_damage_per_animal",
            self.hunt_injury_damage_per_animal,
        )?;
        // A width in sigmas, so unbounded above but never `0`: a zero-width range reports a
        // distribution as a promise, which is the failure mode the range readout exists to end.
        require_positive_finite("forecast_range_sigmas", self.forecast_range_sigmas)?;
        self.battle.validate()?;
        self.war.validate()?;
        Ok(())
    }
}

/// The largest a fraction-valued lever may be.
const MAX_FRACTION: f32 = 1.0;

fn require_positive_finite(field: &'static str, value: f32) -> Result<(), CombatConfigError> {
    if !value.is_finite() || value <= 0.0 {
        return Err(CombatConfigError::Invalid {
            field,
            constraint: "be finite and greater than 0".to_string(),
            value: value.to_string(),
        });
    }
    Ok(())
}

#[derive(Debug, Error)]
pub enum CombatConfigError {
    #[error("failed to read combat config from {path:?}: {source}")]
    Read {
        path: PathBuf,
        #[source]
        source: io::Error,
    },
    #[error("failed to parse combat config: {0}")]
    Parse(#[from] serde_json::Error),
    #[error("invalid combat config: `{field}` must {constraint}, got {value}")]
    Invalid {
        field: &'static str,
        constraint: String,
        value: String,
    },
}

impl ConfigLoadError for CombatConfigError {
    /// Only a genuinely absent file is a benign absence; every other variant is a file that is
    /// there and wrong, which the boot loader refuses to paper over with the builtin.
    fn is_not_found(&self) -> bool {
        matches!(self, Self::Read { source, .. } if source.kind() == io::ErrorKind::NotFound)
    }
}

/// **TEST-ONLY SEAM: resolve every LIVE hunt at the roll's expectation instead of drawing it.**
///
/// Not a config lever and never inserted by the shipped game — the shipped game always rolls. A
/// harness (`crate::build_test_app`) inserts it so a take is a function of the crew, the floor and
/// the quarry alone and `forecast == actual` is exact. The live hunt systems
/// (`advance_labor_allocation`, `advance_expeditions`) read it through [`live_hunt_draw`]; a test
/// about the draw itself removes the resource.
#[derive(Resource, Debug, Clone, Copy, Default)]
pub struct HoldHuntsAtExpectation;

/// **The draw a live hunt resolves at** — the per-event `seed` unless [`HoldHuntsAtExpectation`] is
/// present, in which case the roll's expectation. The one place both live hunt systems read it.
pub fn live_hunt_draw(hold: Option<&HoldHuntsAtExpectation>, seed: u64) -> crate::fauna::HuntDraw {
    if hold.is_some() {
        crate::fauna::HuntDraw::EXPECTED
    } else {
        crate::fauna::HuntDraw::Seeded(seed)
    }
}

/// Handle for accessing the combat configuration.
#[derive(Resource, Debug, Clone)]
pub struct CombatConfigHandle(pub Arc<CombatConfig>);

impl CombatConfigHandle {
    pub fn new(config: Arc<CombatConfig>) -> Self {
        Self(config)
    }

    pub fn get(&self) -> Arc<CombatConfig> {
        Arc::clone(&self.0)
    }

    pub fn replace(&mut self, config: Arc<CombatConfig>) {
        self.0 = config;
    }
}

impl Default for CombatConfigHandle {
    fn default() -> Self {
        Self(CombatConfig::builtin())
    }
}

/// Metadata about the combat configuration source.
#[derive(Resource, Debug, Clone, Default)]
pub struct CombatConfigMetadata {
    path: Option<PathBuf>,
}

impl CombatConfigMetadata {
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

/// Load combat configuration from environment (`COMBAT_CONFIG_PATH`) or the default data path.
/// The file is **validated** before it can reach the sim, and a broken invariant is as fatal as a
/// parse error.
/// Only an absent *default* path falls back to the builtin; a present-but-broken file, or a
/// `COMBAT_CONFIG_PATH` that names a missing or broken file, is a boot panic — see
/// [`crate::config_load::resolve_config`].
pub fn load_combat_config_from_env() -> (Arc<CombatConfig>, CombatConfigMetadata) {
    let (config, source) = load_config_from_env(
        "COMBAT_CONFIG_PATH",
        "combat_config",
        "src/data/combat_config.json",
        CombatConfig::builtin,
        CombatConfig::from_file,
    );
    (config, CombatConfigMetadata::new(source))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builtin_config_parses_and_matches_the_shipped_defaults() {
        let config = CombatConfig::builtin();
        assert_eq!(config.lethality, 1.0);
        assert_eq!(config.disengage_fraction, 0.5);
        assert_eq!(config.expedition_danger_multiplier, 1.5);
        assert_eq!(config.wound_recovery_rate, 0.2);
        assert_eq!(config.hunt_injury_damage_per_animal, 0.15);
        assert_eq!(config.forecast_range_sigmas, 2.0);
    }

    /// The fresh / worn cuts must keep their order, or no army could read `worn`.
    #[test]
    fn validate_rejects_a_worn_cut_above_the_fresh_cut() {
        let mut config = CombatConfig::builtin().as_ref().clone();
        config.war.readiness_worn_at = 0.9;
        config.war.readiness_fresh_at = 0.8;
        assert!(matches!(
            config.validate(),
            Err(CombatConfigError::Invalid {
                field: "war.readiness_worn_at",
                ..
            })
        ));
    }

    #[test]
    fn validate_rejects_a_force_card_lever_outside_zero_to_one() {
        for set in [
            (|c: &mut CombatConfig| c.war.near_breaking_morale = 1.5) as fn(&mut CombatConfig),
            |c| c.war.intel_units_certainty = -0.1,
            |c| c.war.readiness_fresh_at = 2.0,
        ] {
            let mut config = CombatConfig::builtin().as_ref().clone();
            set(&mut config);
            assert!(config.validate().is_err());
        }
    }

    /// A zero-width range would report the point estimate as a certainty — the exact promise the
    /// range readout exists to stop making.
    #[test]
    fn validate_rejects_a_zero_forecast_range() {
        let mut config = CombatConfig::builtin().as_ref().clone();
        config.forecast_range_sigmas = 0.0;
        assert!(matches!(
            config.validate(),
            Err(CombatConfigError::Invalid {
                field: "forecast_range_sigmas",
                ..
            })
        ));
    }

    #[test]
    fn validate_rejects_a_wound_recovery_rate_above_one() {
        let mut config = CombatConfig::builtin().as_ref().clone();
        config.wound_recovery_rate = 1.5;
        assert!(matches!(
            config.validate(),
            Err(CombatConfigError::Invalid {
                field: "wound_recovery_rate",
                ..
            })
        ));
    }

    /// A ledger that never decays is the "never forgets" model the design refused — a party chipping
    /// at a mammoth across fifty turns of unrelated play.
    #[test]
    fn validate_rejects_a_wound_recovery_rate_of_zero() {
        let mut config = CombatConfig::builtin().as_ref().clone();
        config.wound_recovery_rate = 0.0;
        assert!(matches!(
            config.validate(),
            Err(CombatConfigError::Invalid {
                field: "wound_recovery_rate",
                ..
            })
        ));
    }

    #[test]
    fn validate_rejects_a_non_positive_hunt_injury_damage() {
        let mut config = CombatConfig::builtin().as_ref().clone();
        config.hunt_injury_damage_per_animal = 0.0;
        assert!(matches!(
            config.validate(),
            Err(CombatConfigError::Invalid {
                field: "hunt_injury_damage_per_animal",
                ..
            })
        ));
    }

    #[test]
    fn validate_rejects_a_non_positive_expedition_danger_multiplier() {
        let mut config = CombatConfig::builtin().as_ref().clone();
        config.expedition_danger_multiplier = 0.0;
        assert!(matches!(
            config.validate(),
            Err(CombatConfigError::Invalid {
                field: "expedition_danger_multiplier",
                ..
            })
        ));
    }

    #[test]
    fn the_shipped_battle_block_carries_the_opening_values() {
        let battle = &CombatConfig::builtin().battle;
        assert_eq!(battle.rounds_per_turn, 3);
        assert_eq!(battle.stray_share, 0.1);
        assert_eq!(battle.break_point_defence, 0.35);
        assert_eq!(battle.break_point_attack, 0.2);
        assert_eq!(battle.break_min_losses, 2.0);
        assert_eq!(battle.militia_opening_share, 0.3);
        assert_eq!(battle.opening_defence_share, 0.8);
    }

    /// Every battle lever is validated and rejected at the edit, by name.
    #[test]
    fn validate_rejects_each_out_of_range_battle_lever() {
        type Poke = fn(&mut BattleConfig);
        let cases: [(&str, Poke); 23] = [
            ("battle.rounds_per_turn", |b| b.rounds_per_turn = 0),
            ("battle.regroup_blow_share", |b| b.regroup_blow_share = 1.5),
            ("battle.stray_share", |b| b.stray_share = -0.1),
            ("battle.break_point_defence", |b| {
                b.break_point_defence = 0.0
            }),
            ("battle.break_point_attack", |b| b.break_point_attack = 2.0),
            ("battle.break_min_losses", |b| b.break_min_losses = 0.5),
            ("battle.pursuit_blow_share", |b| b.pursuit_blow_share = 0.0),
            ("battle.militia_opening_share", |b| {
                b.militia_opening_share = f32::NAN
            }),
            ("battle.opening_defence_share", |b| {
                b.opening_defence_share = 1.01
            }),
            ("battle.tiredness_per_round", |b| {
                b.tiredness_per_round = -0.1
            }),
            ("battle.tiredness_floor", |b| b.tiredness_floor = 0.0),
            ("battle.recovery_waiting", |b| b.recovery_waiting = 1.5),
            ("battle.recovery_regroup", |b| b.recovery_regroup = -1.0),
            ("battle.recovery_overnight", |b| {
                b.recovery_overnight = f32::NAN
            }),
            ("battle.skill_max", |b| b.skill_max = 0.0),
            ("battle.skill_trained", |b| b.skill_trained = 0.9),
            ("battle.train_rate_per_turn", |b| {
                b.train_rate_per_turn = -1.0
            }),
            ("battle.battle_gain", |b| b.battle_gain = f32::INFINITY),
            ("battle.skill_tier_trained", |b| b.skill_tier_trained = 0.0),
            ("battle.skill_tier_seasoned", |b| {
                b.skill_tier_seasoned = b.skill_tier_trained
            }),
            ("battle.skill_tier_veteran", |b| {
                b.skill_tier_veteran = b.skill_tier_seasoned
            }),
            ("battle.surprise_ready_share", |b| {
                b.surprise_ready_share = 0.0
            }),
            ("battle.surprise_landing", |b| b.surprise_landing = 1.5),
        ];
        for (name, poke) in cases {
            let mut config = CombatConfig::builtin().as_ref().clone();
            poke(&mut config.battle);
            match config.validate() {
                Err(CombatConfigError::Invalid { field, .. }) => assert_eq!(field, name),
                other => panic!("{name} should be rejected, got {other:?}"),
            }
        }
    }

    #[test]
    fn a_combat_config_without_a_battle_block_is_broken() {
        let mut value: serde_json::Value = serde_json::from_str(BUILTIN_COMBAT_CONFIG).unwrap();
        value.as_object_mut().unwrap().remove("battle");
        assert!(CombatConfig::from_json_str(&value.to_string()).is_err());
    }

    #[test]
    fn validate_rejects_a_non_positive_lethality() {
        let mut config = CombatConfig::builtin().as_ref().clone();
        config.lethality = 0.0;
        assert!(matches!(
            config.validate(),
            Err(CombatConfigError::Invalid {
                field: "lethality",
                ..
            })
        ));
    }

    #[test]
    fn validate_rejects_a_disengage_fraction_above_one() {
        let mut config = CombatConfig::builtin().as_ref().clone();
        config.disengage_fraction = 1.5;
        assert!(matches!(
            config.validate(),
            Err(CombatConfigError::Invalid {
                field: "disengage_fraction",
                ..
            })
        ));
    }
}
