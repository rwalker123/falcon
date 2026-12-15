//! **The orchestrator** — personality becomes a plan (`docs/plan_ai_driver.md` §3).
//!
//! It reads the view, the profile, the alarms raised since it last ran and its own memory, and
//! produces a [`Plan`]: the active stances, a budget per specialist in the units specialists
//! spend, a priority per specialist, and goals. It never emits a command and never sees a
//! proposal. Personality enters the AI here and only here — a specialist reads *its* budget,
//! priority and goals, never the profile's stances.
//!
//! The standing orchestrator is [`rules::RulesOrchestrator`]; an LLM one produces the same
//! `Plan`, so nothing below the plan changes when the orchestrator does.
//!
//! **It also resolves the demand board** (`plan_ai_driver.md` §4, *"The board's first customer
//! is outfitting"*): for every own band whose outfitting window is open, [`Orchestrator::outfit`]
//! turns the specialists' posted demands into one [`Outfit`] against the window's carry —
//! by its goals and personality — and the composite emits the `set_starting_loadout`. It still
//! never emits a command: it resolves, the composite sends.

pub mod llm;
pub mod llm_live;
pub mod rules;
pub mod triggers;

use std::collections::BTreeMap;

use clap::ValueEnum;
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};
use sim_runtime::{BandLoadoutWindowState, PopulationCohortState};

use crate::board::{Entry, Grant, Resource};
use crate::instruments::decisions::{DecisionRecord, GoalsRecord};
use crate::profile::{AiProfile, FoodPurpose, MIN_FIGHT_ODDS};
use crate::specialists::war::SPECIALIST_WAR;
use crate::specialists::{SpecialistId, SPECIALIST_FOOD};
use crate::view::{SeatMemory, SeatView};

/// The name the decision log files a loadout under — not a specialist, and never on the roster.
pub const ORCHESTRATOR_ID: &str = "orchestrator";
/// The loadout's intent kind: `orchestrator:outfit:<band>`.
pub const INTENT_OUTFIT: &str = "outfit";
/// The priority of a specialist the plan lists none for. A specialist with no profile weight funds
/// nothing and so has no entry in the plan; it is weighed at face value rather than scored to zero.
pub const UNLISTED_PRIORITY: f32 = 1.0;

/// **One window's loadout, resolved**: the kit and material lines to send (coalesced, never a
/// `none` kit, never above either budget) and, per demand **in the order given**, what each
/// was granted and why less, if less ([`Grant`]) — what the board is told.
#[derive(Debug, Clone, PartialEq)]
pub struct Outfit {
    pub band: u64,
    pub kits: Vec<(String, u32)>,
    pub materials: Vec<(String, u32)>,
    pub grants: Vec<(Resource, Grant)>,
}

/// **Which orchestrator plays a utility seat** (`--orchestrator`, the bench seat spec's `+<name>`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, ValueEnum)]
pub enum OrchestratorKind {
    /// `RulesOrchestrator`: the profile's primary stances, shifted by the threat and
    /// planned-attack triggers, equal worker shares over the funded specialists.
    Rules,
    /// `LlmOrchestrator`: a local model sets the stance scores, budgets and goals.
    Llm,
}

impl OrchestratorKind {
    /// The token `--orchestrator` and the seat spec share.
    pub fn as_str(self) -> &'static str {
        match self {
            OrchestratorKind::Rules => "rules",
            OrchestratorKind::Llm => "llm",
        }
    }

    /// Parse the token [`Self::as_str`] writes.
    pub fn parse(token: &str) -> Option<Self> {
        [Self::Rules, Self::Llm]
            .into_iter()
            .find(|kind| kind.as_str() == token)
    }
}

/// Where a plan came from, as the plan record's `source` carries it.
pub const SOURCE_RULES: &str = "rules";
/// A model's plan.
pub const SOURCE_LLM: &str = "llm";
/// A model's plan with the alarm shift applied.
pub const SOURCE_LLM_ALARM: &str = "llm_alarm";
/// The rules' plan, adopted because the model failed or did not answer in time.
pub const SOURCE_LLM_FALLBACK: &str = "llm_fallback";
/// The plan of a brain with no orchestrator.
pub const SOURCE_PASS_THROUGH: &str = "pass_through";

/// **A purpose** (`docs/plan_ai_opponents.md` §4): what a people is for. A profile names its
/// primary ones; a trigger can add `Military`. Ordered canonically (`growth`, `military`, `trade`,
/// `faith`) — the order a plan lists the active set in.
#[derive(
    Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize, JsonSchema,
)]
#[serde(rename_all = "snake_case")]
pub enum Stance {
    Growth,
    Military,
    Trade,
    Faith,
}

impl Stance {
    /// The token the plan record carries and the profile file spells.
    pub fn as_str(self) -> &'static str {
        match self {
            Stance::Growth => "growth",
            Stance::Military => "military",
            Stance::Trade => "trade",
            Stance::Faith => "faith",
        }
    }
}

/// What joins the stances of a plan into the one token records carry (`growth+military`).
pub const STANCE_TOKEN_JOINER: &str = "+";

/// What a specialist may spend this turn. **v1 unit: a share of the seat's working-age
/// population** — moves and labor rows are arbitrated by conflict (`Cost::claimed`), not budgeted.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Budget {
    pub worker_share: f32,
}

/// **The plant rungs a seat can be sent toward** (`core_sim/src/data/intensification_ladder.json`
/// → `rungs[branch == "plant"]`: `wild` → `tended` → `field`). Ordered: `Field > Tended > Wild`,
/// so "the goal is above wild" is a comparison.
#[derive(
    Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize, JsonSchema,
)]
#[serde(rename_all = "snake_case")]
pub enum GroundRung {
    Wild,
    Tended,
    Field,
}

impl GroundRung {
    /// The token the plan record carries — the ladder's own rung id.
    pub fn as_str(self) -> &'static str {
        match self {
            GroundRung::Wild => "wild",
            GroundRung::Tended => "tended",
            GroundRung::Field => "field",
        }
    }
}

/// What `Food` is for this cadence, in the units the frame reports (`plan_ai_driver.md` §3).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct FoodGoals {
    /// Target food income minus consumption, per turn, for the seat's bands together. ≥ 0.
    pub net_income_per_turn: f32,
    /// Target minimum own-band runway, in turns.
    pub runway_turns: f32,
    /// The rung the seat should be climbing toward: `Tended` (cultivate) or `Field` (sow).
    pub ground_rung: GroundRung,
}

impl FoodGoals {
    /// The goals a stance's purpose sets, over the profile's reserve.
    pub fn from_purpose(purpose: &FoodPurpose, runway_turns: f32) -> Self {
        Self {
            net_income_per_turn: purpose.net_income_per_turn,
            runway_turns,
            ground_rung: purpose.ground_rung,
        }
    }

    /// The goals as the plan record carries them.
    pub fn record(&self) -> GoalsRecord {
        GoalsRecord::Food {
            net_income_per_turn: self.net_income_per_turn,
            runway_turns: self.runway_turns,
            ground_rung: self.ground_rung.as_str().to_owned(),
        }
    }
}

/// **What the war is for** (`War`'s goal): the aim, the force it needs, and how it is fought.
/// Absent from a plan when nothing calls for a war.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct WarGoals {
    pub aim: WarAim,
    /// The warriors the aim needs: an attack sizes against the target, a defence against the
    /// strongest threat. At least `war_min_warriors_to_raid`.
    pub army_wanted: u32,
    /// The order a winning unit takes at a fallen camp.
    pub after_win: VictoryOrder,
    /// Whether sighted armies are attacked at all (`false`: hold against them).
    pub engage_armies: bool,
    /// The odds own warriors must have over a sighted army before it is attacked: the army's
    /// warriors times this must fit in the unit's. Read only while `engage_armies`.
    pub army_odds: f32,
}

/// The order a winning unit takes at a fallen camp (`unit_victory`; `withdraw` is not offered).
#[derive(
    Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema, Hash, PartialOrd, Ord,
)]
#[serde(rename_all = "snake_case")]
pub enum VictoryOrder {
    /// Take goods and captives.
    Raid,
    /// Raid, then burn the stores and wreck the fields and herds.
    Raze,
    /// Take the camp and its people as your own.
    Conquer,
}

impl VictoryOrder {
    pub fn as_str(self) -> &'static str {
        match self {
            VictoryOrder::Raid => "raid",
            VictoryOrder::Raze => "raze",
            VictoryOrder::Conquer => "conquer",
        }
    }

    /// The rules' order for a people: an expansionist one conquers, any other raids.
    pub fn default_for(expansionist: bool) -> Self {
        if expansionist {
            VictoryOrder::Conquer
        } else {
            VictoryOrder::Raid
        }
    }
}

/// How a model says armies are met: not at all, at the profile's odds, or at an even fight.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum Engage {
    /// Attack no army.
    Hold,
    /// Attack an army only at the profile's `fight_odds`.
    Cautious,
    /// Attack an army at an even fight or better (`MIN_FIGHT_ODDS`).
    Bold,
}

impl Engage {
    pub fn as_str(self) -> &'static str {
        match self {
            Engage::Hold => "hold",
            Engage::Cautious => "cautious",
            Engage::Bold => "bold",
        }
    }

    /// `(engage_armies, army_odds)` for a people whose own odds are `fight_odds`.
    pub fn odds(self, fight_odds: f32) -> (bool, f32) {
        match self {
            Engage::Hold => (false, fight_odds),
            Engage::Cautious => (true, fight_odds),
            Engage::Bold => (true, MIN_FIGHT_ODDS),
        }
    }
}

/// The aim of a war.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WarAim {
    /// Take the camp of this rival band.
    Attack { band: u64 },
    /// Meet the armies that threaten: no band is attacked.
    Defend,
}

impl WarGoals {
    /// The goals the rules write for a people with these `modifiers`: its default order after a
    /// win, armies met at its own odds.
    #[cfg(test)]
    pub fn of_people(aim: WarAim, army_wanted: u32, modifiers: &crate::profile::Modifiers) -> Self {
        Self {
            aim,
            army_wanted,
            after_win: VictoryOrder::default_for(modifiers.expansionist),
            engage_armies: true,
            army_odds: modifiers.fight_odds,
        }
    }

    /// The goals as the plan record carries them.
    pub fn record(&self) -> GoalsRecord {
        let (aim, target_band) = match self.aim {
            WarAim::Attack { band } => (WAR_AIM_ATTACK, Some(band)),
            WarAim::Defend => (WAR_AIM_DEFEND, None),
        };
        GoalsRecord::War {
            aim: aim.to_owned(),
            target_band,
            army_wanted: self.army_wanted,
            after_win: self.after_win.as_str().to_owned(),
            engage_armies: self.engage_armies,
            army_odds: self.army_odds,
        }
    }
}

/// The record tokens of a [`WarAim`].
pub const WAR_AIM_ATTACK: &str = "attack";
pub const WAR_AIM_DEFEND: &str = "defend";

/// A specialist's goals. `Land` gets none; the enum is the extension point.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Goals {
    Food(FoodGoals),
    War(WarGoals),
}

#[derive(Debug, Clone, PartialEq)]
pub struct Plan {
    /// The **active** stances — the profile's primary set plus any a trigger calls for — in
    /// canonical order, no duplicates. Empty for a pass-through plan.
    pub stances: Vec<Stance>,
    /// The triggers in force, each as a sentence naming its evidence (`threat: army 41 (6
    /// warriors) 3 hexes from band 2`, `planned attack: band 12 (size 18)`). Empty when the
    /// people holds only its primary stances.
    pub triggers: Vec<String>,
    pub budgets: BTreeMap<SpecialistId, Budget>,
    pub priorities: BTreeMap<SpecialistId, f32>,
    /// The targets each specialist scores progress toward.
    pub goals: BTreeMap<SpecialistId, Goals>,
    /// The tick this plan was adopted — hysteresis is measurable.
    pub since_turn: u64,
    /// Why this plan, in a sentence: the stances, any trigger shift and any alarm shift, or the model's own
    /// reason. What the plan record and the viewer show.
    pub reason: String,
    /// Where it came from: one of the `SOURCE_*` tokens.
    pub source: &'static str,
}

impl Plan {
    /// The plan a brain with no orchestrator runs under: no stance to hold, no budget to
    /// charge, no goals — the pass-through arbiter reads none of it, and the scripted brain it
    /// serves has no `Food` specialist.
    pub fn pass_through(tick: u64) -> Self {
        Self {
            stances: Vec::new(),
            triggers: Vec::new(),
            budgets: BTreeMap::new(),
            priorities: BTreeMap::new(),
            goals: BTreeMap::new(),
            since_turn: tick,
            reason: String::new(),
            source: SOURCE_PASS_THROUGH,
        }
    }

    /// The stances as the one token records carry (`growth+military`); empty for a pass-through
    /// plan.
    pub fn stance_token(&self) -> String {
        self.stances
            .iter()
            .map(|stance| stance.as_str())
            .collect::<Vec<_>>()
            .join(STANCE_TOKEN_JOINER)
    }

    /// `Food`'s goals, or `None` when the plan does not fund it — a rule that needs a goal and
    /// gets none proposes nothing.
    pub fn food_goals(&self) -> Option<FoodGoals> {
        match self.goals.get(SPECIALIST_FOOD) {
            Some(Goals::Food(goals)) => Some(*goals),
            _ => None,
        }
    }

    /// `War`'s goals, or `None` when nothing calls for a war: `War` starts no new one.
    pub fn war_goals(&self) -> Option<WarGoals> {
        match self.goals.get(SPECIALIST_WAR) {
            Some(Goals::War(goals)) => Some(*goals),
            _ => None,
        }
    }

    /// The goals as the plan record carries them.
    pub fn goals_record(&self) -> BTreeMap<String, GoalsRecord> {
        self.goals
            .iter()
            .map(|(id, goals)| {
                let record = match goals {
                    Goals::Food(food) => food.record(),
                    Goals::War(war) => war.record(),
                };
                ((*id).to_owned(), record)
            })
            .collect()
    }

    /// A specialist's share, or nothing: a specialist the plan does not fund spends nothing.
    pub fn worker_share(&self, specialist: SpecialistId) -> f32 {
        self.budgets
            .get(specialist)
            .map_or(0.0, |budget| budget.worker_share)
    }

    /// A specialist's priority, or [`UNLISTED_PRIORITY`] for one the plan lists none for: a
    /// specialist the profile carries no weight for (`Dealings`) is weighed at face value, where a
    /// priority of nothing would score its every proposal zero.
    pub fn priority(&self, specialist: SpecialistId) -> f32 {
        self.priorities
            .get(specialist)
            .copied()
            .unwrap_or(UNLISTED_PRIORITY)
    }

    /// The budgets as the plan record carries them.
    pub fn budgets_record(&self) -> BTreeMap<String, f32> {
        self.budgets
            .iter()
            .map(|(id, budget)| ((*id).to_owned(), budget.worker_share))
            .collect()
    }

    pub fn priorities_record(&self) -> BTreeMap<String, f32> {
        self.priorities
            .iter()
            .map(|(id, priority)| ((*id).to_owned(), *priority))
            .collect()
    }
}

/// What a specialist alarms about. One kind per specialist — the metric it owns, failing.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AlarmKind {
    /// `Food`: the minimum own-band runway is below the profile's floor.
    FoodShort,
    /// `Land`: a band's ground cannot feed it and nothing better is in view.
    LandShort,
}

impl AlarmKind {
    pub fn as_str(self) -> &'static str {
        match self {
            AlarmKind::FoodShort => "food_short",
            AlarmKind::LandShort => "land_short",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Alarm {
    pub specialist: SpecialistId,
    pub kind: AlarmKind,
    pub since_tick: u64,
}

/// The plug. `plan` is asked every turn and answers `Some` only when it re-plans — on its cadence
/// or on an alarm — so the caller records exactly the plans adopted.
pub trait Orchestrator {
    fn plan(
        &mut self,
        view: &SeatView,
        memory: &SeatMemory,
        profile: &AiProfile,
        alarms: &[Alarm],
    ) -> Option<Plan>;

    /// ⛔ **A DROPPED PLAN MUST DROP THE CADENCE THAT MADE IT.** A full frame at `tick` replaced the
    /// view with a world the standing plan is *later* than (a `new_game`, a load, a rollback), so
    /// the brain forgets it — and unless the orchestrator forgets its own bookkeeping with it, the
    /// next `plan` is still measured against the old world's `since_turn`.
    ///
    /// That is not a cosmetic mismatch. The new epoch starts at tick 0, `tick − since_turn`
    /// underflows to nothing, no re-plan is due, and `Composite::plan_for` falls back to
    /// [`Plan::pass_through`] — empty budgets and zero priorities, so `Food::budget_workers` is 0,
    /// every consideration returns `None` and the seat plays nothing at all until the old world's
    /// cadence would have come round.
    fn forget_after(&mut self, _tick: u64) {}

    /// The records this orchestrator wants in the decision log beyond its plans (the live model's
    /// `llm` rows), handed over once; the composite drains them after every `plan`.
    fn drain_records(&mut self) -> Vec<DecisionRecord> {
        Vec::new()
    }

    /// Resolve `band`'s open outfitting `window` against the `demands` posted for it (module
    /// docs): what to send, and what each demand was granted.
    fn outfit(
        &mut self,
        view: &SeatView,
        profile: &AiProfile,
        band: &PopulationCohortState,
        window: &BandLoadoutWindowState,
        demands: &[&Entry],
    ) -> Outfit;
}
