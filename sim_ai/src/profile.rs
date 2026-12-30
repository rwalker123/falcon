//! **Personality and difficulty** — `data/ai_profiles.json` (`docs/plan_ai_opponents.md` §4, §6;
//! `docs/plan_ai_driver.md` §6).
//!
//! A profile says *who* this people is: its primary stances (the purposes it holds when nothing
//! presses it), behaviours (whole action classes gated on or off), modifiers (the few values that
//! shape a choice within a purpose), commitment (the hysteresis term, ⛔ not optional), and the
//! floors its specialists alarm at. A difficulty says
//! *how well it follows through* and is chosen independently. Each key has exactly one consumer,
//! named on its field. **No lever anywhere grants material** — a seat has nowhere to receive it.
//!
//! The file is embedded at build time (`include_str!`, the builtin) and may be replaced whole by
//! `--profiles <path>`; a named file that is missing or broken fails the process rather than
//! quietly loading the builtin (`.claude/rules/core_sim/config-loading.md`'s rule, restated: only
//! an absent *default* falls back, and here the default is the builtin itself). `schemars` derives
//! the schema the shipped file is validated against in a unit test, and `deny_unknown_fields` makes
//! a misspelt key a load error rather than a default.

use std::collections::BTreeMap;
use std::path::Path;

use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

use crate::orchestrator::{GroundRung, Stance};
use crate::specialists::food::ledger::BEST_FLOOR;

/// The shipped file.
pub const BUILTIN_PROFILES: &str = include_str!("../data/ai_profiles.json");
/// The difficulty a seat plays at when none is named.
pub const DEFAULT_DIFFICULTY: &str = "normal";

/// The goodwill scale's bounds (`core_sim`'s `GOODWILL_FLOOR` / `GOODWILL_CEILING`, restated: this
/// crate cannot link the sim) — what `dealings.treaty_goodwill` is measured on.
pub const GOODWILL_MIN: f32 = -1.0;
pub const GOODWILL_MAX: f32 = 1.0;
/// The lowest `modifiers.fight_odds`: attacking at less than even strength is not a plan.
pub const MIN_FIGHT_ODDS: f32 = 1.0;
/// A difficulty's `selection_top_k` at which selection is argmax.
pub const ARGMAX_TOP_K: u32 = 1;
/// A difficulty's `memory_horizon_turns` meaning "never decay".
pub const NO_MEMORY_DECAY: u64 = 0;

/// Consumed by the arbiter's behaviour gate: intent classes gated off.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct Behaviors {
    pub will_raid: bool,
    pub will_trade: bool,
}

/// Consumed by `Food`: its alarm threshold.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct FoodFloors {
    /// `FoodShort` when the minimum own-band `turns_of_food` is below this.
    pub runway_floor_turns: f32,
    /// **The window a patch is judged over**, in turns; a herd's is its kill cadence
    /// (`ceil(body_food / likely)` off the sim's crew-take curve). A worked patch row realizing
    /// under `poor_yield_fraction` of its forecast, summed over this many turns at its current
    /// crew, is a **dead row**: its crew is moved and its source avoided while it stands at its
    /// floor.
    pub dead_row_turns: u32,
    /// The share of its forecast a worked row must realize **over its window** not to be a
    /// **dead row**. (A hunt row the sim marks `hunt_useful_workers == 0` is dead at once.)
    pub poor_yield_fraction: f32,
    /// *Runway*: the share by which the band's best worked row must out-pay its worst, per worker,
    /// before moving a crew between them is worth an order — `(high − low) / high`.
    ///
    /// ⛔ **NOT ZERO.** *Runway* scores highest exactly when the band is starving, and one order per
    /// band then rejects the idle-hands proposal as `conflict`; with only "are these distinct rows"
    /// between them, two rows paying the same shuffled workers back and forth every turn under the
    /// alarm while the band's idle hands stood still.
    pub runway_gain_fraction: f32,
    /// The projection ledger's horizon, in turns: how far ahead `Food` projects a band's stock
    /// under a proposed reassignment (`specialists::food::ledger::project`), and the longest
    /// payoff *upgrade the ground* will wait for.
    pub projection_horizon_turns: u32,
    /// *Split to feed*: the **near ring** — how far from the band, in hex steps, a site for a new
    /// band is looked for first (the supply link reach). A feasible site here always beats one
    /// in the far ring.
    pub split_search_tiles: u32,
    /// *Split to feed*: the **far ring** — the furthest, in hex steps, a site is looked for when
    /// the near ring has nothing feasible. At least `split_search_tiles`.
    pub split_reach_tiles: u32,
    /// *Split to feed*: turns a pending split waits for its child to appear before it is forgotten
    /// (the sim refused it), and the turns after its birth a child is still "freshly split" —
    /// exempt from *feed while moving*, so it does not strip the parent's ground on its way out.
    pub split_settle_turns: u32,
    /// *Spare hands into hunts*: the share of the net-income goal a band may be short by and still
    /// count as "near positive" — the rule fires at `net ≥ goal × (1 − this)`.
    pub near_positive_fraction: f32,
    /// *Draw down to survive*: the lowest harvest floor the rule may set on a worked patch, as a
    /// fraction of the patch's `K`, from `BEST_FLOOR` (0.5, the food peak) down. The goal floor
    /// stays Best; this is how far a starving band may spend the future for calories now — `0`
    /// lets it strip the patch (*"survival outranks the peak"*).
    pub survival_floor: f32,
    /// *Storage that pays back*: the horizon, in turns, over which what a store saves is weighed
    /// against its build work plus its keeping work. A store that does not earn its work back inside
    /// this many turns is not ordered (and a chief's proposal for it is put off).
    pub storage_payback_turns: u32,
    /// *Storage that pays back*: the work, in worker-turns, one unit of goods carry weight costs to
    /// make again - what a storehouse saves is priced in this. Derived from the shipped data
    /// (`.claude/rules/core_sim/ai-driver.md` -> "Storage that pays back"): between a gathered
    /// organic material (fibre ~15, hide ~14 work per weight) and a made kit item (median ~24).
    pub goods_weight_work: f32,
}

/// **What `Food` is for under one stance** (`docs/plan_ai_opponents.md` §4): the targets in the
/// units the frame reports, so a specialist scores a proposal by the gap it closes rather than by
/// a number times a weight. The runway target is the profile's `modifiers.reserve_turns`, not a
/// per-stance figure.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct FoodPurpose {
    /// Target food income minus consumption, per turn, over the seat's bands. Positive: build
    /// stock, do not merely break even. Divided by in `goal_progress`, so `> 0`.
    pub net_income_per_turn: f32,
    /// The rung the seat should be climbing toward: `tended` (cultivate) or `field` (sow).
    pub ground_rung: GroundRung,
}

/// Consumed by `RulesOrchestrator`: the food goals of each stance (`tuning.purposes`).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct Purposes {
    pub growth: FoodPurpose,
    pub military: FoodPurpose,
    pub trade: FoodPurpose,
    pub faith: FoodPurpose,
}

impl Purposes {
    /// The food goals of `stance`.
    pub fn of(&self, stance: Stance) -> FoodPurpose {
        match stance {
            Stance::Growth => self.growth,
            Stance::Military => self.military,
            Stance::Trade => self.trade,
            Stance::Faith => self.faith,
        }
    }
}

/// **The few values that shape a choice within a purpose** (`docs/plan_ai_opponents.md` §4): kept
/// to the ones that change a decision the AI actually makes. Army size is not one — it follows the
/// goal layer's intentions.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct Modifiers {
    /// Consumed by `Land` (*room*), `War` (a won fight is conquered, not raided) and
    /// `RulesOrchestrator` (only an expansionist people plans an attack): whether the people takes
    /// new ground for its purpose or holds what it has.
    pub expansionist: bool,
    /// Consumed by `RulesOrchestrator`: the runway target `Food` scores toward, in turns — the
    /// larder the people keeps in hand. `> 0`.
    pub reserve_turns: f32,
    /// Consumed by `War` and `RulesOrchestrator`: the strength ratio wanted before an attack — a
    /// force is sized to the opposing warriors (or the rival's people ÷ `war_people_per_warrior`)
    /// times this. Low is bold, high is cautious. `>= 1`.
    pub fight_odds: f32,
}

/// Consumed by `Land`: its floors and reach.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct LandFloors {
    /// *Blind*: fewer known tiles than this within `horizon_tiles` of a band posts scouts.
    pub known_tiles_floor: u32,
    /// *Room*: a band larger than this on owned ground splits, under `Expand`.
    pub split_size: u32,
    /// How far from a band *blind* counts and *better ground* looks, in hex steps.
    pub horizon_tiles: u32,
    /// How far past the band's local range *blind* asks to see, in tiles
    /// (`assign_labor … scout <tiles>`); the sim staffs the scouts that reach it.
    pub scout_range: u32,
    /// *Better ground*: the share by which a patch must out-pay the band's own ground, per worker,
    /// before the band is walked to it — `(target − own) / target`. The same lesson as
    /// `food.runway_gain_fraction`: distinctness is not improvement, and without a margin a band
    /// walked between two tiles paying nearly the same, dropping its rows on every arrival.
    pub better_ground_gain_fraction: f32,
    /// The land reading (`ground.rs`): the band's own hex is kept as the first planned band when
    /// its value is within this fraction of the best hex's, and a "move everyone" target must
    /// beat the first planned band by more than it. A fraction, `≥ 0`.
    pub stay_tolerance: f32,
    /// The land reading: a candidate hex within `food.split_search_tiles` (the supply link
    /// reach) of a hex already chosen has its value multiplied by `1 + this`. `≥ 0`.
    pub pooling_weight: f32,
}

/// Consumed by `Dealings`: how this people answers what another people sends or proposes
/// (`docs/plan_early_diplomacy.md` §1, §4). The judgement itself — what a gift is worth — is
/// `sim_runtime::worth`, the sim's own formula; only the people's temperament is a lever here.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct DealingsLevers {
    /// Consumed by `Dealings` on an **offer**: the share of the gift's worth to this people that it
    /// names back as a return — the return's load is sized to `this × worth(cargo)`. `1.0` pays back
    /// exactly what it judged the gift worth; below it keeps a margin, above it overpays. `>= 0`.
    pub return_fairness: f32,
    /// Consumed by `Dealings` on an **offer**: a band whose food runway is under this many turns
    /// names no food in its return, whatever else it names. `>= 0`.
    pub food_runway_floor_turns: f32,
    /// Consumed by `Dealings` on an **offer**: the share of the cargo's full load that its worth to
    /// this people must reach to be taken at all. A cargo whose `worth / load` is under it is a
    /// shipment this people does not want (it already holds plenty of it) and is refused outright;
    /// so is an empty one. `0` takes everything. A fraction in `0..=1`.
    pub want_floor: f32,
    /// Consumed by the treaty answer (a later slice; nothing reads it yet): the goodwill this people
    /// needs toward a proposer to accept a treaty, on the `-1..=+1` goodwill scale.
    pub treaty_goodwill: f32,
    /// Consumed by the treaty answer: the lowest word (the total of this people's own record of the
    /// proposer's kept, broken and unpaid promises, `-1..=+1`) it accepts a treaty from. A treaty
    /// needs `treaty_goodwill` AND this; a people never dealt with reads `0`.
    pub treaty_word: f32,
    /// Consumed by `Dealings` on a trade (an offer's return, a proposal or a counter): the least a
    /// trade is ever worth to this people, as a share of an even one. The factor on a trade is
    /// `max(1 + goodwill, this)`, so no opinion makes a trade impossible; a lopsided enough deal
    /// still clears a hostile people. In `(0, 1]`.
    pub hostile_trade_factor: f32,
    /// Consumed by `Dealings` on a demand to leave a source (`docs/plan_warn_off.md` §6): the share
    /// of the working band's food income the source gives, under which the source is a minor one
    /// and is left to a demander that is stronger or a friend (refused to any other). A fraction in
    /// `0..=1`.
    pub demand_minor_share: f32,
    /// Consumed by `Dealings` on a demand and a pay-to-stay offer: the share of the source's food
    /// over the contract's turns that staying is priced at. A people pays that much to stay and
    /// asks that much to let a people stay. A fraction in `0..=1`.
    pub stay_price_share: f32,
    /// Consumed by `WarnOff` when it demands: the share of one of this people's bands' food income
    /// a source another people also works must give before the people wants it. A fraction in
    /// `0..=1`.
    pub demand_want_share: f32,
    /// Consumed by `WarnOff`: the turns between two demands this people makes, and between two
    /// scatters under hostility alone. `>= 1`.
    pub demand_rest_turns: u32,
    /// Consumed by `WarnOff` when it offers peace: the turns a hostility goes without an attack
    /// before this people offers peace, and the turns between its offers. `>= 1`.
    pub peace_after_turns: u32,
    /// Consumed by `WarnOff` when it demands or offers peace: the hands of the envoy the dealing
    /// travels with. A demand or an offer of peace goes over a standing link (a kept road the whole
    /// way between two bands) or with an envoy; a band seldom has the road, so the seat sends the
    /// envoy and only from a band with that many working-age hands. `>= 1`.
    pub envoy_workers: u32,
}

/// Consumed by `Supply`: the duty that stands in for the retired pooling (#1075) — levelling the
/// larder per head across the seat's own linked bands, with `supply_move`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct SupplyLevers {
    /// Consumed by `Supply`: each turn, move food between directly linked own bands until every
    /// band of a linked network holds the same food per head (a led band is never a giver).
    pub level_food_per_head: bool,
    /// Consumed by `Supply`: the smallest move, in whole units, the levelling bothers to send.
    /// `>= 1`.
    pub level_min_units: u32,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct AiProfile {
    /// Consumed by `RulesOrchestrator`: the **primary stances** — the purposes this people holds
    /// when nothing presses it. Non-empty, no duplicates, canonical order (`growth`, `military`,
    /// `trade`, `faith`).
    pub stances: Vec<Stance>,
    pub behaviors: Behaviors,
    pub modifiers: Modifiers,
    /// Consumed twice, as `plan_ai_driver.md` §5 says: the orchestrator's stance switch margin and
    /// the arbiter's intent bonus (`score *= 1 + commitment` on an intent chosen last turn).
    pub commitment: f32,
    pub food: FoodFloors,
    pub land: LandFloors,
    /// Consumed by `Dealings`.
    pub dealings: DealingsLevers,
    /// Consumed by `Supply`.
    pub supply: SupplyLevers,
}

/// How long one `decide` may take. Well inside the server's `seat_turn_timeout_seconds` (120 s):
/// a brain that blocks loses flavour, not the turn — the loop submits `ready` after it regardless
/// and says so. Lives here because `tuning.llm.reply_wait_seconds` is validated against it.
pub const DECIDE_BUDGET: std::time::Duration = std::time::Duration::from_secs(30);

/// How well a seat follows through (`plan_ai_opponents.md` §6): three levers on one brain.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct Difficulty {
    /// Consumed by the arbiter: argmax at [`ARGMAX_TOP_K`], a uniform sample among the top k above.
    pub selection_top_k: u32,
    /// Consumed by the orchestrator: how many turns a plan stands before it is re-made.
    pub goal_cadence_turns: u64,
    /// Consumed by `SeatMemory`: a tile last seen longer ago than this is unknown again;
    /// [`NO_MEMORY_DECAY`] never forgets.
    pub memory_horizon_turns: u64,
}

/// Global levers with one consumer each.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct Tuning {
    #[serde(default, rename = "_comment_alarm_budget_shift", skip_serializing)]
    _comment_alarm_budget_shift: Option<String>,
    /// Consumed by `RulesOrchestrator`: the worker share moved to an alarming specialist for one
    /// cadence.
    pub alarm_budget_shift: f32,
    #[serde(
        default,
        rename = "_comment_hunt_search_beyond_work_range",
        skip_serializing
    )]
    _comment_hunt_search_beyond_work_range: Option<String>,
    /// Consumed by `SeatMemory::hunt_reach`: **the seat's hunting search radius**, in hex steps
    /// beyond a band's `work_range`. A herd inside `work_range + this` is one the seat asks about,
    /// ranks, prices a kit against and keeps a hunt row on. The seat's own horizon, never a sim
    /// rule — a work party follows its herd at any distance.
    pub hunt_search_beyond_work_range: u32,
    #[serde(
        default,
        rename = "_comment_war_min_warriors_to_raid",
        skip_serializing
    )]
    _comment_war_min_warriors_to_raid: Option<String>,
    /// Consumed by `War`: the fewest warriors before War acts: a lone band's militia must hold this many to raise a war
    /// party, a home Squad must hold this many to be marched, and a levied band's home Squad whose
    /// want is under it is asked to resize up to it.
    pub war_min_warriors_to_raid: u32,
    #[serde(default, rename = "_comment_war_reach_tiles", skip_serializing)]
    _comment_war_reach_tiles: Option<String>,
    /// Consumed by `War`: the furthest, in hex steps, a rival band may stand and still be a target.
    pub war_reach_tiles: u32,
    #[serde(default, rename = "_comment_war_people_per_warrior", skip_serializing)]
    _comment_war_people_per_warrior: Option<String>,
    /// Consumed by `War`: how many of a rival band's people one warrior of the party is judged to
    /// out-match. A band is "weaker" when its visible population is at most `party x this`.
    pub war_people_per_warrior: f32,
    #[serde(default, rename = "_comment_threat_clear_turns", skip_serializing)]
    _comment_threat_clear_turns: Option<String>,
    /// Consumed by `RulesOrchestrator`: quiet turns after the last threat observed before the
    /// threat trigger clears and the people returns to its primary stances.
    pub threat_clear_turns: u32,
    #[serde(default, rename = "_comment_attack_rest_turns", skip_serializing)]
    _comment_attack_rest_turns: Option<String>,
    /// Consumed by `RulesOrchestrator`: turns after a planned attack is made or dropped before
    /// the rules plan another.
    pub attack_rest_turns: u32,
    #[serde(default, rename = "_comment_craft_skip_after_turns", skip_serializing)]
    _comment_craft_skip_after_turns: Option<String>,
    /// Consumed by `Craft`: consecutive turns an auto-craft order short of materials may wait at
    /// the head of a bench before the seat skips it (`bench_auto_skip`); `> 0`.
    pub craft_skip_after_turns: u32,
    #[serde(default, rename = "_comment_purposes", skip_serializing)]
    _comment_purposes: Option<String>,
    /// Consumed by `RulesOrchestrator`: the food goals of each stance.
    pub purposes: Purposes,
    /// Consumed by the live LLM orchestrator (`orchestrator/llm_live.rs`): which model server to
    /// ask and how.
    pub llm: LlmTuning,
}

/// **The model server's levers** (`tuning.llm`), read by `LlmOrchestrator` and nothing else.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct LlmTuning {
    #[serde(default, rename = "_comment_endpoint", skip_serializing)]
    _comment_endpoint: Option<String>,
    /// The base URL of an Ollama-compatible server; `/api/chat` is appended.
    pub endpoint: String,
    #[serde(default, rename = "_comment_model", skip_serializing)]
    _comment_model: Option<String>,
    /// The model tag the request names.
    pub model: String,
    #[serde(default, rename = "_comment_temperature", skip_serializing)]
    _comment_temperature: Option<String>,
    /// Sampling temperature; `>= 0`.
    pub temperature: f32,
    #[serde(default, rename = "_comment_seed", skip_serializing)]
    _comment_seed: Option<String>,
    /// The sampling seed sent with every request.
    pub seed: u64,
    #[serde(default, rename = "_comment_num_ctx", skip_serializing)]
    _comment_num_ctx: Option<String>,
    /// The context window requested, in tokens; `> 0`.
    pub num_ctx: u32,
    #[serde(default, rename = "_comment_keep_alive", skip_serializing)]
    _comment_keep_alive: Option<String>,
    /// How long the server keeps the model loaded after a request (`"30m"`).
    pub keep_alive: String,
    #[serde(default, rename = "_comment_reply_wait_seconds", skip_serializing)]
    _comment_reply_wait_seconds: Option<String>,
    /// How long one `decide` waits for the reply before playing the rules' plan; `> 0` and under
    /// [`DECIDE_BUDGET`].
    pub reply_wait_seconds: f32,
    #[serde(default, rename = "_comment_request_timeout_seconds", skip_serializing)]
    _comment_request_timeout_seconds: Option<String>,
    /// How long the worker thread waits on one request before giving it up; `> 0`.
    pub request_timeout_seconds: f32,
}

impl Tuning {
    /// The war levers `War` and the rules' targeting read.
    pub fn war(&self) -> WarTuning {
        WarTuning {
            min_warriors_to_raid: self.war_min_warriors_to_raid,
            reach_tiles: self.war_reach_tiles,
            people_per_warrior: self.war_people_per_warrior,
        }
    }
}

/// The `tuning.war_*` levers, as `War` holds them.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct WarTuning {
    pub min_warriors_to_raid: u32,
    pub reach_tiles: u32,
    pub people_per_warrior: f32,
}

/// **The shipped file, parsed once** — the source of every default a component needs before a
/// profile is chosen (`SeatMemory::default`), so such a default is the shipped lever rather than a
/// second copy of its number.
static BUILTIN: std::sync::LazyLock<AiProfiles> = std::sync::LazyLock::new(AiProfiles::builtin);

/// The shipped [`Tuning`] — see [`BUILTIN`].
pub fn builtin_tuning() -> &'static Tuning {
    &BUILTIN.tuning
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct AiProfiles {
    #[serde(default, rename = "_comment", skip_serializing)]
    _comment: Option<String>,
    pub profiles: BTreeMap<String, AiProfile>,
    pub difficulties: BTreeMap<String, Difficulty>,
    pub tuning: Tuning,
}

#[derive(Debug, thiserror::Error)]
pub enum ProfileError {
    #[error("could not read the profiles file {path}: {source}")]
    Read {
        path: String,
        #[source]
        source: std::io::Error,
    },
    #[error("the profiles file {path} does not parse: {source}")]
    Parse {
        path: String,
        #[source]
        source: serde_json::Error,
    },
    #[error("the profiles file is incoherent: {0}")]
    Invalid(String),
    #[error("no profile named `{0}`; the file has {1:?}")]
    NoSuchProfile(String, Vec<String>),
    #[error("no difficulty named `{0}`; the file has {1:?}")]
    NoSuchDifficulty(String, Vec<String>),
}

impl AiProfiles {
    /// The embedded file, validated. A builtin that fails here is a build defect, so it panics.
    pub fn builtin() -> Self {
        Self::parse(BUILTIN_PROFILES, "<builtin>").expect("the shipped ai_profiles.json is valid")
    }

    /// A file named by the operator: missing or broken is an error, never the builtin.
    pub fn load(path: &Path) -> Result<Self, ProfileError> {
        let text = std::fs::read_to_string(path).map_err(|source| ProfileError::Read {
            path: path.display().to_string(),
            source,
        })?;
        Self::parse(&text, &path.display().to_string())
    }

    pub fn parse(text: &str, path: &str) -> Result<Self, ProfileError> {
        let profiles: Self = serde_json::from_str(text).map_err(|source| ProfileError::Parse {
            path: path.to_owned(),
            source,
        })?;
        profiles.validate()?;
        Ok(profiles)
    }

    /// The first profile in key order — what a seat plays when none is named.
    pub fn default_profile_id(&self) -> &str {
        self.profiles
            .keys()
            .next()
            .map(String::as_str)
            .expect("validate() refuses an empty profile set")
    }

    pub fn profile(&self, id: &str) -> Result<&AiProfile, ProfileError> {
        self.profiles.get(id).ok_or_else(|| {
            ProfileError::NoSuchProfile(id.to_owned(), self.profiles.keys().cloned().collect())
        })
    }

    pub fn difficulty(&self, id: &str) -> Result<Difficulty, ProfileError> {
        self.difficulties.get(id).copied().ok_or_else(|| {
            ProfileError::NoSuchDifficulty(
                id.to_owned(),
                self.difficulties.keys().cloned().collect(),
            )
        })
    }

    /// Parsed-but-incoherent counts as broken (`config-loading.md`).
    fn validate(&self) -> Result<(), ProfileError> {
        let invalid = |detail: String| Err(ProfileError::Invalid(detail));
        if self.profiles.is_empty() {
            return invalid("no profiles".to_owned());
        }
        if !self.difficulties.contains_key(DEFAULT_DIFFICULTY) {
            return invalid(format!("no `{DEFAULT_DIFFICULTY}` difficulty"));
        }
        for (id, profile) in &self.profiles {
            if profile.stances.is_empty() {
                return invalid(format!("profile `{id}`: stances is empty"));
            }
            for (index, stance) in profile.stances.iter().enumerate() {
                if profile.stances[..index].contains(stance) {
                    return invalid(format!(
                        "profile `{id}`: stance `{}` is named twice",
                        stance.as_str()
                    ));
                }
            }
            let reserve = profile.modifiers.reserve_turns;
            if !reserve.is_finite() || reserve <= 0.0 {
                return invalid(format!(
                    "profile `{id}`: modifiers.reserve_turns = {reserve} is not positive"
                ));
            }
            let odds = profile.modifiers.fight_odds;
            if !odds.is_finite() || odds < MIN_FIGHT_ODDS {
                return invalid(format!(
                    "profile `{id}`: modifiers.fight_odds = {odds} is under {MIN_FIGHT_ODDS}"
                ));
            }
            if !profile.commitment.is_finite() || profile.commitment < 0.0 {
                return invalid(format!("profile `{id}`: commitment {}", profile.commitment));
            }
            if !profile.food.runway_floor_turns.is_finite() || profile.food.runway_floor_turns < 0.0
            {
                return invalid(format!("profile `{id}`: food.runway_floor_turns"));
            }
            if profile.land.scout_range == 0 {
                return invalid(format!("profile `{id}`: land.scout_range is 0"));
            }
            let better = profile.land.better_ground_gain_fraction;
            if !better.is_finite() || !(0.0..=1.0).contains(&better) || better <= 0.0 {
                return invalid(format!(
                    "profile `{id}`: land.better_ground_gain_fraction = {better} is not a positive share"
                ));
            }
            let stay = profile.land.stay_tolerance;
            if !stay.is_finite() || stay < 0.0 {
                return invalid(format!(
                    "profile `{id}`: land.stay_tolerance = {stay} is not a non-negative fraction"
                ));
            }
            let pooling = profile.land.pooling_weight;
            if !pooling.is_finite() || pooling < 0.0 {
                return invalid(format!(
                    "profile `{id}`: land.pooling_weight = {pooling} is not a non-negative weight"
                ));
            }
            if profile.food.dead_row_turns == 0 {
                return invalid(format!("profile `{id}`: food.dead_row_turns is 0"));
            }
            let fraction = profile.food.poor_yield_fraction;
            if !fraction.is_finite() || !(0.0..=1.0).contains(&fraction) {
                return invalid(format!(
                    "profile `{id}`: food.poor_yield_fraction = {fraction}"
                ));
            }
            let gain = profile.food.runway_gain_fraction;
            if !gain.is_finite() || !(0.0..=1.0).contains(&gain) || gain <= 0.0 {
                return invalid(format!(
                    "profile `{id}`: food.runway_gain_fraction = {gain} is not a positive share"
                ));
            }
            if profile.food.projection_horizon_turns == 0 {
                return invalid(format!(
                    "profile `{id}`: food.projection_horizon_turns is 0"
                ));
            }
            if profile.food.split_reach_tiles < profile.food.split_search_tiles {
                return invalid(format!(
                    "profile `{id}`: food.split_reach_tiles = {} is under food.split_search_tiles = {}",
                    profile.food.split_reach_tiles, profile.food.split_search_tiles
                ));
            }
            let near = profile.food.near_positive_fraction;
            if !near.is_finite() || !(0.0..=1.0).contains(&near) {
                return invalid(format!(
                    "profile `{id}`: food.near_positive_fraction = {near} is not a share"
                ));
            }
            if profile.food.storage_payback_turns == 0 {
                return invalid(format!("profile `{id}`: food.storage_payback_turns is 0"));
            }
            let weight_work = profile.food.goods_weight_work;
            if !weight_work.is_finite() || weight_work < 0.0 {
                return invalid(format!(
                    "profile `{id}`: food.goods_weight_work = {weight_work} is not a work cost"
                ));
            }
            let survival = profile.food.survival_floor;
            if !survival.is_finite() || !(0.0..=BEST_FLOOR).contains(&survival) {
                return invalid(format!(
                    "profile `{id}`: food.survival_floor = {survival} is not a floor from 0 to {BEST_FLOOR}"
                ));
            }
            let fairness = profile.dealings.return_fairness;
            if !fairness.is_finite() || fairness < 0.0 {
                return invalid(format!(
                    "profile `{id}`: dealings.return_fairness = {fairness} is not a non-negative share"
                ));
            }
            let floor = profile.dealings.food_runway_floor_turns;
            if !floor.is_finite() || floor < 0.0 {
                return invalid(format!(
                    "profile `{id}`: dealings.food_runway_floor_turns = {floor} is not a non-negative number of turns"
                ));
            }
            let want = profile.dealings.want_floor;
            if !want.is_finite() || !(0.0..=1.0).contains(&want) {
                return invalid(format!(
                    "profile `{id}`: dealings.want_floor = {want} is not a fraction from 0 to 1"
                ));
            }
            let treaty = profile.dealings.treaty_goodwill;
            if !treaty.is_finite() || !(GOODWILL_MIN..=GOODWILL_MAX).contains(&treaty) {
                return invalid(format!(
                    "profile `{id}`: dealings.treaty_goodwill = {treaty} is not on the goodwill scale {GOODWILL_MIN}..={GOODWILL_MAX}"
                ));
            }
            let treaty_word = profile.dealings.treaty_word;
            if !treaty_word.is_finite() || !(GOODWILL_MIN..=GOODWILL_MAX).contains(&treaty_word) {
                return invalid(format!(
                    "profile `{id}`: dealings.treaty_word = {treaty_word} is not on the word scale {GOODWILL_MIN}..={GOODWILL_MAX}"
                ));
            }
            let hostile = profile.dealings.hostile_trade_factor;
            if !hostile.is_finite() || hostile <= 0.0 || hostile > 1.0 {
                return invalid(format!(
                    "profile `{id}`: dealings.hostile_trade_factor = {hostile} is not in (0, 1]"
                ));
            }
            for (key, share) in [
                ("demand_minor_share", profile.dealings.demand_minor_share),
                ("stay_price_share", profile.dealings.stay_price_share),
                ("demand_want_share", profile.dealings.demand_want_share),
            ] {
                if !share.is_finite() || !(0.0..=1.0).contains(&share) {
                    return invalid(format!(
                        "profile `{id}`: dealings.{key} = {share} is not a fraction from 0 to 1"
                    ));
                }
            }
            for (key, turns) in [
                ("demand_rest_turns", profile.dealings.demand_rest_turns),
                ("peace_after_turns", profile.dealings.peace_after_turns),
                ("envoy_workers", profile.dealings.envoy_workers),
            ] {
                if turns == 0 {
                    return invalid(format!(
                        "profile `{id}`: dealings.{key} = 0 is not a number of turns of at least 1"
                    ));
                }
            }
            if profile.supply.level_min_units == 0 {
                return invalid(format!(
                    "profile `{id}`: supply.level_min_units = 0 is not a whole unit of at least 1"
                ));
            }
        }
        for (id, difficulty) in &self.difficulties {
            if difficulty.selection_top_k < ARGMAX_TOP_K {
                return invalid(format!("difficulty `{id}`: selection_top_k is 0"));
            }
            if difficulty.goal_cadence_turns == 0 {
                return invalid(format!("difficulty `{id}`: goal_cadence_turns is 0"));
            }
        }
        let shift = self.tuning.alarm_budget_shift;
        if !shift.is_finite() || !(0.0..=1.0).contains(&shift) {
            return invalid(format!(
                "tuning.alarm_budget_shift = {shift} is not a share"
            ));
        }
        for stance in [
            Stance::Growth,
            Stance::Military,
            Stance::Trade,
            Stance::Faith,
        ] {
            let net = self.tuning.purposes.of(stance).net_income_per_turn;
            if !net.is_finite() || net <= 0.0 {
                return invalid(format!(
                    "tuning.purposes.{}.net_income_per_turn = {net} is not positive",
                    stance.as_str()
                ));
            }
        }
        if self.tuning.craft_skip_after_turns == 0 {
            return invalid("tuning.craft_skip_after_turns must be at least 1".to_owned());
        }
        let llm = &self.tuning.llm;
        let budget = DECIDE_BUDGET.as_secs_f32();
        if !llm.reply_wait_seconds.is_finite()
            || llm.reply_wait_seconds <= 0.0
            || llm.reply_wait_seconds >= budget
        {
            return invalid(format!(
                "tuning.llm.reply_wait_seconds = {} must be positive and under the decide budget of {budget} s",
                llm.reply_wait_seconds
            ));
        }
        if !llm.request_timeout_seconds.is_finite() || llm.request_timeout_seconds <= 0.0 {
            return invalid(format!(
                "tuning.llm.request_timeout_seconds = {} is not positive",
                llm.request_timeout_seconds
            ));
        }
        if !llm.temperature.is_finite() || llm.temperature < 0.0 {
            return invalid(format!(
                "tuning.llm.temperature = {} is not a non-negative number",
                llm.temperature
            ));
        }
        if llm.num_ctx == 0 {
            return invalid("tuning.llm.num_ctx is 0".to_owned());
        }
        if llm.endpoint.trim().is_empty() || llm.model.trim().is_empty() {
            return invalid("tuning.llm.endpoint and tuning.llm.model must be named".to_owned());
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_shipped_file_parses_validates_and_matches_its_own_schema() {
        let profiles = AiProfiles::builtin();
        assert!(profiles.profiles.len() >= 2, "shipped profiles that differ");
        assert_ne!(
            profiles.profile("forager").unwrap().modifiers,
            profiles.profile("rover").unwrap().modifiers
        );
        profiles.difficulty(DEFAULT_DIFFICULTY).unwrap();
        let schema = serde_json::to_value(schemars::schema_for!(AiProfiles)).unwrap();
        let compiled = jsonschema::JSONSchema::compile(&schema).expect("the schema compiles");
        let document: serde_json::Value = serde_json::from_str(BUILTIN_PROFILES).unwrap();
        let outcome = compiled
            .validate(&document)
            .map_err(|errors| errors.map(|error| error.to_string()).collect::<Vec<_>>());
        if let Err(errors) = outcome {
            panic!("ai_profiles.json does not match its schema: {errors:?}");
        }
    }

    #[test]
    fn the_llm_levers_are_validated() {
        let wait = DECIDE_BUDGET.as_secs_f32();
        for (key, value) in [
            ("reply_wait_seconds", serde_json::json!(wait)),
            ("reply_wait_seconds", serde_json::json!(0.0)),
            ("request_timeout_seconds", serde_json::json!(-1.0)),
            ("temperature", serde_json::json!(-0.5)),
            ("num_ctx", serde_json::json!(0)),
            ("model", serde_json::json!(" ")),
        ] {
            let mut document: serde_json::Value = serde_json::from_str(BUILTIN_PROFILES).unwrap();
            document["tuning"]["llm"][key] = value;
            let err = AiProfiles::parse(&document.to_string(), "<test>").unwrap_err();
            assert!(
                matches!(err, ProfileError::Invalid(ref detail) if detail.contains(key) || key == "model"),
                "{key}: {err}"
            );
        }
        let shipped = &AiProfiles::builtin().tuning.llm;
        assert!(shipped.reply_wait_seconds < wait);
    }

    #[test]
    fn the_dealings_levers_are_validated() {
        for (key, value) in [
            ("return_fairness", -0.1),
            ("food_runway_floor_turns", -1.0),
            ("want_floor", 1.5),
            ("want_floor", -0.1),
            ("treaty_goodwill", 1.5),
            ("treaty_word", -1.5),
            ("hostile_trade_factor", 0.0),
            ("hostile_trade_factor", 1.5),
            ("demand_minor_share", 1.5),
            ("demand_minor_share", -0.1),
            ("stay_price_share", 1.5),
            ("stay_price_share", -0.1),
            ("demand_want_share", 1.5),
            ("demand_want_share", -0.1),
        ] {
            let mut document: serde_json::Value = serde_json::from_str(BUILTIN_PROFILES).unwrap();
            document["profiles"]["forager"]["dealings"][key] = serde_json::json!(value);
            let err = AiProfiles::parse(&document.to_string(), "<test>").unwrap_err();
            assert!(
                matches!(err, ProfileError::Invalid(ref detail) if detail.contains(key)),
                "{key}: {err}"
            );
        }
        for key in ["demand_rest_turns", "peace_after_turns", "envoy_workers"] {
            let mut document: serde_json::Value = serde_json::from_str(BUILTIN_PROFILES).unwrap();
            document["profiles"]["forager"]["dealings"][key] = serde_json::json!(0);
            let err = AiProfiles::parse(&document.to_string(), "<test>").unwrap_err();
            assert!(
                matches!(err, ProfileError::Invalid(ref detail) if detail.contains(key)),
                "{key}: {err}"
            );
        }
        let mut document: serde_json::Value = serde_json::from_str(BUILTIN_PROFILES).unwrap();
        document["profiles"]["forager"]["dealings"]["haggle"] = serde_json::json!(0.5);
        assert!(matches!(
            AiProfiles::parse(&document.to_string(), "<test>"),
            Err(ProfileError::Parse { .. })
        ));
    }

    #[test]
    fn the_stances_are_validated_and_the_shipped_set_covers_every_primary_purpose() {
        let profiles = AiProfiles::builtin();
        assert_eq!(
            profiles.profile("forager").unwrap().stances,
            vec![Stance::Growth]
        );
        for id in ["warband", "garrison"] {
            assert_eq!(
                profiles.profile(id).unwrap().stances,
                vec![Stance::Military]
            );
        }
        assert_eq!(
            profiles.profile("trader").unwrap().stances,
            vec![Stance::Trade]
        );
        for stances in [
            serde_json::json!([]),
            serde_json::json!(["growth", "growth"]),
        ] {
            let mut document: serde_json::Value = serde_json::from_str(BUILTIN_PROFILES).unwrap();
            document["profiles"]["forager"]["stances"] = stances;
            let err = AiProfiles::parse(&document.to_string(), "<test>").unwrap_err();
            assert!(matches!(err, ProfileError::Invalid(_)), "{err}");
        }
        let mut document: serde_json::Value = serde_json::from_str(BUILTIN_PROFILES).unwrap();
        document["profiles"]["forager"]["stances"] = serde_json::json!(["conquest"]);
        assert!(matches!(
            AiProfiles::parse(&document.to_string(), "<test>"),
            Err(ProfileError::Parse { .. })
        ));
    }

    #[test]
    fn the_modifiers_and_purposes_are_validated() {
        for (path, value) in [
            ("reserve_turns", serde_json::json!(0.0)),
            ("fight_odds", serde_json::json!(0.5)),
        ] {
            let mut document: serde_json::Value = serde_json::from_str(BUILTIN_PROFILES).unwrap();
            document["profiles"]["forager"]["modifiers"][path] = value;
            let err = AiProfiles::parse(&document.to_string(), "<test>").unwrap_err();
            assert!(
                matches!(err, ProfileError::Invalid(ref detail) if detail.contains(path)),
                "{path}: {err}"
            );
        }
        let mut document: serde_json::Value = serde_json::from_str(BUILTIN_PROFILES).unwrap();
        document["tuning"]["purposes"]["military"]["net_income_per_turn"] = serde_json::json!(0.0);
        let err = AiProfiles::parse(&document.to_string(), "<test>").unwrap_err();
        assert!(
            matches!(err, ProfileError::Invalid(ref detail) if detail.contains("military")),
            "{err}"
        );
    }

    #[test]
    fn an_unknown_key_is_a_parse_error_not_a_default() {
        let mut document: serde_json::Value = serde_json::from_str(BUILTIN_PROFILES).unwrap();
        document["profiles"]["forager"]["scout_bias"] = serde_json::json!(0.2);
        assert!(matches!(
            AiProfiles::parse(&document.to_string(), "<test>"),
            Err(ProfileError::Parse { .. })
        ));
    }

    #[test]
    fn an_unknown_profile_or_difficulty_is_named_with_the_choices() {
        let profiles = AiProfiles::builtin();
        assert!(matches!(
            profiles.profile("warlord"),
            Err(ProfileError::NoSuchProfile(_, _))
        ));
        assert!(matches!(
            profiles.difficulty("brutal"),
            Err(ProfileError::NoSuchDifficulty(_, _))
        ));
        assert_eq!(profiles.default_profile_id(), "forager");
    }
}
