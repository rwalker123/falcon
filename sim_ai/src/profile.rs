//! **Personality and difficulty** — `data/ai_profiles.json` (`docs/plan_ai_opponents.md` §4, §6;
//! `docs/plan_ai_driver.md` §6).
//!
//! A profile says *who* this people is: an archetype (the stance it starts from), behaviours (whole
//! action classes gated on or off), weights (the budget split and priorities), commitment (the
//! hysteresis term, ⛔ not optional), and the floors its specialists alarm at. A difficulty says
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
use crate::specialists::{SpecialistId, SPECIALIST_FOOD, SPECIALIST_LAND};

/// The shipped file.
pub const BUILTIN_PROFILES: &str = include_str!("../data/ai_profiles.json");
/// The difficulty a seat plays at when none is named.
pub const DEFAULT_DIFFICULTY: &str = "normal";

/// **A weight key → the specialist it funds.** `contact_seeking` is in the schema with no consumer
/// until `Contact` exists (`plan_ai_driver.md` §4 roster), so it is read, kept, and funds nothing.
pub const WEIGHT_FOOD_SECURITY: &str = "food_security";
pub const WEIGHT_LAND_CLAIM: &str = "land_claim";
pub const WEIGHT_CONTACT_SEEKING: &str = "contact_seeking";
/// **How much a war is wanted**, `0..=1`, consumed by `War` (it multiplies the plunder gain). It
/// funds no budget share: `will_raid` stays the gate, this weighs a war against the other wants.
pub const WEIGHT_WAR_APPETITE: &str = "war_appetite";
pub const WEIGHT_TO_SPECIALIST: [(&str, SpecialistId); 2] = [
    (WEIGHT_FOOD_SECURITY, SPECIALIST_FOOD),
    (WEIGHT_LAND_CLAIM, SPECIALIST_LAND),
];
/// Every key `weights` may carry.
const KNOWN_WEIGHTS: [&str; 4] = [
    WEIGHT_FOOD_SECURITY,
    WEIGHT_LAND_CLAIM,
    WEIGHT_CONTACT_SEEKING,
    WEIGHT_WAR_APPETITE,
];
/// The goodwill scale's bounds (`core_sim`'s `GOODWILL_FLOOR` / `GOODWILL_CEILING`, restated: this
/// crate cannot link the sim) — what `dealings.treaty_goodwill` is measured on.
pub const GOODWILL_MIN: f32 = -1.0;
pub const GOODWILL_MAX: f32 = 1.0;
/// A difficulty's `selection_top_k` at which selection is argmax.
pub const ARGMAX_TOP_K: u32 = 1;
/// A difficulty's `memory_horizon_turns` meaning "never decay".
pub const NO_MEMORY_DECAY: u64 = 0;

/// The goal an archetype pursues — the stance it resolves to (`plan_ai_driver.md` §3).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum Archetype {
    Expand,
    Consolidate,
    Seek,
}

impl Archetype {
    /// Consumed by the orchestrator: the stance it starts from.
    pub fn stance(self) -> Stance {
        match self {
            Archetype::Expand => Stance::Expand,
            Archetype::Consolidate => Stance::Consolidate,
            Archetype::Seek => Stance::Seek,
        }
    }
}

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
    /// band is looked for first (the supply-pooling reach). A feasible site here always beats one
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
}

/// Consumed by the orchestrator: what `Food` is *for* this cadence (`plan_ai_driver.md` §3). The
/// targets are in the units the frame reports, so a specialist scores a proposal by the gap it
/// closes rather than by a number times a weight.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct FoodGoalLevers {
    /// Target food income minus consumption, per turn, over the seat's bands. Positive: build
    /// stock, do not merely break even.
    pub net_income_per_turn: f32,
    /// Target minimum own-band runway, in turns — what `Food` scores toward; distinct from
    /// `food.runway_floor_turns`, which is where it alarms.
    pub runway_turns: f32,
    /// The rung the seat should be climbing toward: `tended` (cultivate) or `field` (sow).
    pub ground_rung: GroundRung,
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
    /// The land reading: a candidate hex within `food.split_search_tiles` (the supply-pooling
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
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct AiProfile {
    pub archetype: Archetype,
    pub behaviors: Behaviors,
    /// Consumed by the orchestrator: normalised over the enabled specialists as budgets, and as
    /// priorities un-normalised.
    pub weights: BTreeMap<String, f32>,
    /// Consumed twice, as `plan_ai_driver.md` §5 says: the orchestrator's stance switch margin and
    /// the arbiter's intent bonus (`score *= 1 + commitment` on an intent chosen last turn).
    pub commitment: f32,
    pub food: FoodFloors,
    /// Consumed by the orchestrator: `Food`'s goals, written into every plan that funds it.
    pub goals: FoodGoalLevers,
    pub land: LandFloors,
    /// Consumed by `Dealings`.
    pub dealings: DealingsLevers,
}

impl AiProfile {
    /// The weight under `key`, or zero: a profile that omits a weight funds nothing with it.
    pub fn weight(&self, key: &str) -> f32 {
        self.weights.get(key).copied().unwrap_or_default()
    }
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
    /// Consumed by `ConstantStance`: the worker share moved to an alarming specialist for one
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
    #[serde(default, rename = "_comment_war_party_share", skip_serializing)]
    _comment_war_party_share: Option<String>,
    /// Consumed by `War`: the share of a lone band's militia raised into one war party: the party is
    /// `max(1, round(militia x this))` warriors. `0..=1`.
    pub war_party_share: f32,
    #[serde(default, rename = "_comment_war_conquer_appetite", skip_serializing)]
    _comment_war_conquer_appetite: Option<String>,
    /// Consumed by `War`: the `war_appetite` at or above which a won fight is answered with
    /// `conquer` instead of `raid`.
    pub war_conquer_appetite: f32,
    #[serde(default, rename = "_comment_war_people_per_warrior", skip_serializing)]
    _comment_war_people_per_warrior: Option<String>,
    /// Consumed by `War`: how many of a rival band's people one warrior of the party is judged to
    /// out-match. A band is "weaker" when its visible population is at most `party x this`.
    pub war_people_per_warrior: f32,
    #[serde(default, rename = "_comment_war_army_odds", skip_serializing)]
    _comment_war_army_odds: Option<String>,
    /// Consumed by `War`: the ratio of own warriors to a sighted army's warriors needed to send a
    /// unit at it (`enemy x this <= own`).
    pub war_army_odds: f32,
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
    /// The war levers `War` reads.
    pub fn war(&self) -> WarTuning {
        WarTuning {
            min_warriors_to_raid: self.war_min_warriors_to_raid,
            reach_tiles: self.war_reach_tiles,
            party_share: self.war_party_share,
            conquer_appetite: self.war_conquer_appetite,
            people_per_warrior: self.war_people_per_warrior,
            army_odds: self.war_army_odds,
        }
    }
}

/// The `tuning.war_*` levers, as `War` holds them.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct WarTuning {
    pub min_warriors_to_raid: u32,
    pub reach_tiles: u32,
    pub party_share: f32,
    pub conquer_appetite: f32,
    pub people_per_warrior: f32,
    pub army_odds: f32,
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
            for (key, weight) in &profile.weights {
                if !KNOWN_WEIGHTS.contains(&key.as_str()) {
                    return invalid(format!("profile `{id}`: unknown weight `{key}`"));
                }
                if !weight.is_finite() || *weight < 0.0 {
                    return invalid(format!("profile `{id}`: weight `{key}` = {weight}"));
                }
                if key == WEIGHT_WAR_APPETITE && *weight > 1.0 {
                    return invalid(format!(
                        "profile `{id}`: weight `{key}` = {weight} is above 1"
                    ));
                }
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
            let net = profile.goals.net_income_per_turn;
            if !net.is_finite() || net <= 0.0 {
                return invalid(format!(
                    "profile `{id}`: goals.net_income_per_turn = {net} is not positive"
                ));
            }
            let runway = profile.goals.runway_turns;
            if !runway.is_finite() || runway <= 0.0 {
                return invalid(format!(
                    "profile `{id}`: goals.runway_turns = {runway} is not positive"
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
        assert!(
            profiles.profiles.len() >= 2,
            "two shipped profiles that differ"
        );
        assert_ne!(
            profiles.profile("forager").unwrap().weights,
            profiles.profile("rover").unwrap().weights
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
        ] {
            let mut document: serde_json::Value = serde_json::from_str(BUILTIN_PROFILES).unwrap();
            document["profiles"]["forager"]["dealings"][key] = serde_json::json!(value);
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
    fn every_shipped_weight_names_a_known_key_and_a_stranger_is_refused() {
        let mut document: serde_json::Value = serde_json::from_str(BUILTIN_PROFILES).unwrap();
        document["profiles"]["forager"]["weights"]["warlike"] = serde_json::json!(0.5);
        let err = AiProfiles::parse(&document.to_string(), "<test>").unwrap_err();
        assert!(matches!(err, ProfileError::Invalid(_)), "{err}");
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
