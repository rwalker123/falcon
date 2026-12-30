//! **The LLM orchestrator probe** — the Rust half of a feasibility harness for a small local model
//! acting as the strategy layer (`docs/plan_ai_opponents.md` §5, `docs/plan_ai_driver.md` §3, §9).
//!
//! The live orchestrator (`llm_live.rs`) and the offline runner share this file's pieces. It holds
//! what a runner needs and a model cannot be trusted to supply: the [`SYSTEM_PROMPT`], the reply type [`LlmPlan`] and the
//! JSON schema it derives ([`llm_plan_schema_text`]), a reply checker ([`parse_reply`] +
//! [`LlmPlan::violations`]), a text [`digest`] of a seat's situation, and [`fallback_plan`] — the
//! plan `RulesOrchestrator` would have adopted, to compare the model's against.

use schemars::gen::SchemaSettings;
use schemars::schema::RootSchema;
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

use super::rules::{MilitaryState, RulesOrchestrator};
use super::triggers::{attacked_camp, sighted_threats};
use super::{Alarm, Engage, GroundRung, Plan, Stance, VictoryOrder};
use crate::geometry::Tile;
use crate::instruments::scoreboard::{ScoreRow, DEATH_CAUSE_HUNGER, NOT_FOOD_LIMITED_TURNS};
use crate::profile::AiProfile;
use crate::specialists::food::steady_income;
use crate::specialists::food::{
    cluster_take_sustained, Food, NoSplit, ParentOutlook, SplitOption, ROLE_FORAGE, ROLE_HUNT,
};
use crate::specialists::targeting::{is_sendable, STATUS_HOME};
use crate::specialists::{SPECIALIST_FOOD, SPECIALIST_LAND};
use crate::view::{band_tile, SeatMemory, SeatView, VISIBILITY_ACTIVE, VISIBILITY_DISCOVERED};

/// The food-income goal, per turn, net of what the people eat. ⛔ **The floor is above zero**:
/// `Food` scores every rule by the gap to the goal NORMALISED BY THE GOAL (`ledger::goal_progress`),
/// so a goal of 0 makes every score NaN, written as `null` in the decision log (the bench then
/// refuses the log). A military people's "just break even" was the first reply to ask for 0.
pub const INCOME_GOAL_MIN: f32 = 0.1;
pub const INCOME_GOAL_MAX: f32 = 5.0;
/// The runway goal, in turns of food in the smallest larder.
pub const RUNWAY_GOAL_MIN: f32 = 1.0;
pub const RUNWAY_GOAL_MAX: f32 = 40.0;
/// The longest reason the schema admits, in characters.
pub const REASON_MAX_CHARS: usize = 240;
/// `attack_band` in the reply when the people plans no attack.
pub const NO_ATTACK: u64 = 0;

/// What the Food specialist is working toward.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct LlmFoodGoals {
    /// Target food income minus food eaten, per turn, over all bands together, 0.1 to 5.
    /// Near 0.1 is barely more than breaking even; higher builds a stock.
    #[schemars(range(min = 0.1, max = 5.0))]
    pub net_income_per_turn: f32,
    /// Target turns of food in the band with the least, 1 to 40.
    #[schemars(range(min = 1.0, max = 40.0))]
    pub runway_turns: f32,
    /// The stage of plant ground to climb toward: wild (gather as found), tended (cultivate),
    /// or field (sow).
    pub ground_rung: GroundRung,
}

/// **The model's whole reply**: the goal layer's judgement for the next few turns. Fields are in
/// decision order — the numbers come before the justification.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct LlmPlan {
    /// The band id from the report's TARGETS list the people plans to attack, or 0 for no attack.
    pub attack_band: u64,
    /// The warriors the people wants under arms for what it intends (an attack, a defence, or
    /// both); 0 for none. The people cannot keep more than its bands can raise.
    pub army_wanted: u32,
    /// The order a winning unit takes at a fallen camp: raid, raze or conquer.
    pub after_win: VictoryOrder,
    /// How armies in sight are met: hold (attack none), cautious (only at your usual odds) or
    /// bold (at an even fight or better).
    pub engage: Engage,
    /// What the people's food is working toward.
    pub goals: LlmFoodGoals,
    /// One short sentence naming the deciding fact.
    #[schemars(length(max = 240))]
    pub reason: String,
}

impl LlmPlan {
    /// Every way this reply is outside what the schema promised, in words a person can read.
    /// Empty when the plan is acceptable. (A grammar-constrained decoder keeps types right but not
    /// always ranges.)
    pub fn violations(&self) -> Vec<String> {
        let mut found = Vec::new();
        let mut check = |name: &str, value: f32, min: f32, max: f32| {
            if !value.is_finite() {
                found.push(format!("{name} is not a finite number"));
            } else if value < min || value > max {
                found.push(format!("{name} {value} is outside {min}..={max}"));
            }
        };
        check(
            "goals.net_income_per_turn",
            self.goals.net_income_per_turn,
            INCOME_GOAL_MIN,
            INCOME_GOAL_MAX,
        );
        check(
            "goals.runway_turns",
            self.goals.runway_turns,
            RUNWAY_GOAL_MIN,
            RUNWAY_GOAL_MAX,
        );
        if self.reason.trim().is_empty() {
            found.push("reason is empty".to_owned());
        }
        let length = self.reason.chars().count();
        if length > REASON_MAX_CHARS {
            found.push(format!(
                "reason is {length} characters, over {REASON_MAX_CHARS}"
            ));
        }
        found
    }
}

/// Parse a model's `message.content`.
pub fn parse_reply(text: &str) -> Result<LlmPlan, serde_json::Error> {
    serde_json::from_str(text.trim())
}

/// The reply schema, fully inlined (no `$ref`, no `definitions` — Ollama's grammar converter is
/// happiest that way), without `$schema`/`title`, with properties in the plan's field order.
fn plan_root_schema() -> RootSchema {
    let settings = SchemaSettings::draft07().with(|settings| {
        settings.inline_subschemas = true;
        settings.option_add_null_type = false;
    });
    let mut root = settings.into_generator().into_root_schema_for::<LlmPlan>();
    root.meta_schema = None;
    if let Some(metadata) = root.schema.metadata.as_mut() {
        metadata.title = None;
    }
    root
}

/// [`plan_root_schema`] as a JSON value (keys sorted — `serde_json::Map` is a `BTreeMap` here).
#[cfg(test)]
pub fn llm_plan_schema() -> serde_json::Value {
    serde_json::to_value(plan_root_schema()).expect("a schema serialises")
}

/// [`plan_root_schema`] as pretty JSON text with properties in **field order**, which is the text a
/// runner should send: a constrained decoder emits properties in the order the schema lists them.
pub fn llm_plan_schema_text() -> String {
    serde_json::to_string_pretty(&plan_root_schema()).expect("a schema serialises")
}

/// The CURRENT PLAN section of a digest written with no plan shown.
pub const NO_PLAN_YET: &str = "Not shown: choose the plan this situation calls for.";

/// What a digest shows of the plan in force. A model shown the whole plan copies it (the probe:
/// every model, every tick), so the live orchestrator shows only the stances in force and how long
/// they have held, and never the plan's numbers.
#[derive(Debug, Clone)]
pub enum PlanShown<'a> {
    /// Nothing: [`NO_PLAN_YET`].
    Nothing,
    /// The stances in force (their token) and the turn they were taken up.
    Stance { stances: String, since: u64 },
    /// The whole plan and its reason.
    Whole(&'a Plan, &'a str),
}

/// The system prompt, for a model of about eight billion parameters.
pub const SYSTEM_PROMPT: &str = "\
You are the goal layer of one people in a turn-based survival and strategy game.
Every few turns you read a situation report and give your judgement. You never give unit orders.
The rules carry out what you decide and keep the facts: which stances are in force, the triggers, the worker budgets and priorities. Your judgement is:
- attack_band: whether to plan an attack, and on whom. Give a band id from the TARGETS list, or 0 for no attack. Only a band marked as one your bands can raise an army against can be attacked. A people that does not raid has no targets. Attack when it serves your purpose and the odds are good; do not attack for its own sake.
- army_wanted: how many warriors to keep under arms for what you intend (an attack, a defence against the threats listed, or both); 0 for none. An army costs food and hands. A threat in force is always defended against, whatever you say.
- after_win: the order a winning force takes at a fallen camp: raid, raze or conquer (the report says what each does).
- engage: how armies in sight are met: hold (attack none), cautious (only at your usual odds), bold (at an even fight or better).
- goals: the food goals that serve your purposes. Food is the goal itself only for a people whose purpose is growth. For any other people, food is a constraint: enough to feed the people and the army with the reserve in hand, not the most it could make. net_income_per_turn is the surplus to aim for, runway_turns the turns of food to hold in the smallest larder, ground_rung the plant-ground stage to climb toward (wild, tended or field).
- reason: one short sentence naming the deciding fact.
Play in character: the report says who your people are and what they are for.
React to alarms: a food alarm means a band is close to running out of food.
Keep your judgement steady unless the situation has changed.
Use only what the report says. Do not invent mechanics.
Answer with only JSON matching the schema.";

/// The plan the rules would adopt at `tick` for `profile`, with `alarms` answered by the rules'
/// alarm shift — what a model's plan is compared against. `rules` has read the frame's triggers
/// ([`RulesOrchestrator::sense`]) so the stances in force are the ones the frame calls for.
pub fn fallback_plan(
    rules: &RulesOrchestrator,
    profile: &AiProfile,
    tick: u64,
    alarms: &[Alarm],
) -> Plan {
    rules.standing_plan(profile, tick, alarms)
}

/// What each primary stance is for and what food is to it: `docs/plan_ai_opponents.md` §4's table.
fn purpose_text(stance: Stance) -> (&'static str, &'static str) {
    match stance {
        Stance::Growth => (
            "More people, better ground, a larder that grows",
            "The goal: maximise the surplus and the population it feeds",
        ),
        Stance::Military => (
            "An army able to do what its military goals require",
            "A constraint: enough for the general population plus the army it wants, not the most it could make",
        ),
        Stance::Trade => (
            "Goods others want, and the exchanges that move them",
            "A constraint, plus a good to trade",
        ),
        Stance::Faith => (
            "The faith system's own ends, once it exists",
            "A constraint",
        ),
    }
}

/// **Who you are**, as prose generated from the profile — no profile has hand-written text.
pub fn personality_prose(profile: &AiProfile) -> Vec<String> {
    let mut lines: Vec<String> = profile
        .stances
        .iter()
        .map(|stance| {
            let (purpose, food) = purpose_text(*stance);
            format!(
                "Your purpose is {}. {purpose}. Food, to you: {}.",
                stance.as_str(),
                lowercase_first(food)
            )
        })
        .collect();
    lines.push(if profile.modifiers.expansionist {
        "You are expansionist: you claim new ground, split large bands to settle it, plan attacks \
         on other peoples, and conquer a people you defeat."
            .to_owned()
    } else {
        "You hold what you have: you do not seek new ground or plan attacks, and you raid rather \
         than conquer a people you defeat."
            .to_owned()
    });
    lines.push(format!(
        "You keep {} turns of food in reserve.",
        round1(profile.modifiers.reserve_turns)
    ));
    lines.push(format!(
        "You want to be {}x stronger than an enemy before you fight it.",
        round1(profile.modifiers.fight_odds)
    ));
    lines.push(format!(
        "You {} raid other peoples and {} trade with them.",
        if profile.behaviors.will_raid {
            "will"
        } else {
            "will not"
        },
        if profile.behaviors.will_trade {
            "will"
        } else {
            "will not"
        },
    ));
    lines.push(format!(
        "You become alarmed when any band has less than {} turns of food.",
        round1(profile.food.runway_floor_turns)
    ));
    lines
}

/// `text` with its first letter lowercased (a table cell read mid-sentence).
fn lowercase_first(text: &str) -> String {
    let mut chars = text.chars();
    match chars.next() {
        Some(first) => first.to_lowercase().chain(chars).collect(),
        None => String::new(),
    }
}

pub(crate) fn round1(value: f32) -> String {
    format!("{value:.1}")
}

fn round2(value: f32) -> String {
    format!("{value:.2}")
}

/// How long a band's food lasts over `horizon` turns, in words.
fn outlook_text(outlook: &ParentOutlook, horizon: u32) -> String {
    match outlook.runs_out_at {
        Some(turn) => format!("its food runs out in {turn} turns"),
        None => format!(
            "its food lasts the next {horizon} turns (runway then {})",
            runway_text(outlook.runway_at_end)
        ),
    }
}

/// A figure with its sign: `+0.4`, `-1.2`.
pub(crate) fn signed1(value: f32) -> String {
    format!("{}{}", if value >= 0.0 { "+" } else { "" }, round1(value))
}

pub(crate) fn runway_text(turns: f32) -> String {
    if turns >= NOT_FOOD_LIMITED_TURNS {
        "not food-limited".to_owned()
    } else {
        format!("{} turns", round1(turns))
    }
}

/// What one resident band could do about a split, in the report's own terms.
#[derive(Debug, Clone, PartialEq)]
pub enum SplitReport {
    Possible {
        crew: u32,
        x: u32,
        y: u32,
        distance: u32,
        far: bool,
        net_per_turn: f32,
        /// The band that stays, without and with the split, over `horizon` turns.
        parent_before: ParentOutlook,
        parent_after: ParentOutlook,
        horizon: u32,
    },
    /// Why not, in words.
    Not(String),
}

/// What the report says of one resident band beyond its food line: the ground it stands on and
/// whether it could split. **Read offline**: the memory behind it knows nothing the frames do not
/// (no accepted intents, so no pending splits), and holds no crew-take curve for any herd, so
/// herds are not sources here — the figures are patches-only on food sites.
#[derive(Debug, Clone, PartialEq)]
pub struct BandReport {
    pub band: u64,
    /// What the food sites in reach sustain per turn for the band's workers, patches only.
    pub ground_take: f32,
    pub split: SplitReport,
}

impl BandReport {
    pub fn split_possible(&self) -> bool {
        matches!(self.split, SplitReport::Possible { .. })
    }
}

fn split_words(why: NoSplit) -> String {
    match why {
        NoSplit::BelowFoundingFloors {
            working_age,
            needed,
        } => format!(
            "only {working_age} working-age hands; a split needs {needed} between the new band and the one that stays"
        ),
        NoSplit::SplitPending => {
            "a split from this band is already waiting for its new band".to_owned()
        }
        NoSplit::RefusedAtThisSize => {
            "a split of this band was refused at this size; it must grow first".to_owned()
        }
        NoSplit::WalkingChild => "the band is on the road to its site".to_owned(),
        NoSplit::NoFeasibleSite { reach_tiles } => {
            format!("no free site within {reach_tiles} tiles would feed a new band on its own")
        }
    }
}

fn split_report(option: Result<SplitOption, NoSplit>) -> SplitReport {
    match option {
        Ok(SplitOption {
            target: Tile { x, y },
            distance,
            crew,
            far,
            child_net_per_turn,
            parent_before,
            parent_after,
            horizon,
            ..
        }) => SplitReport::Possible {
            crew,
            x,
            y,
            distance,
            far,
            net_per_turn: child_net_per_turn,
            parent_before,
            parent_after,
            horizon,
        },
        Err(why) => SplitReport::Not(split_words(why)),
    }
}

/// **The BANDS reading**, one [`BandReport`] per own resident band, off `view` and the seat's
/// `memory` (built as the utility brain builds it for `profile`).
pub fn band_reports(
    view: &SeatView,
    memory: &SeatMemory,
    faction: u32,
    profile: &AiProfile,
) -> Vec<BandReport> {
    let food = Food::new(faction, profile.food);
    view.own_bands(faction)
        .map(|band| BandReport {
            band: band.band_id,
            ground_take: cluster_take_sustained(
                view,
                memory,
                band,
                band_tile(band),
                band.working_age,
            )
            .total,
            split: split_report(food.split_option(view, memory, band)),
        })
        .collect()
}

/// The stance token as words: `growth+military` -> `growth and military`.
fn stance_words(stances: &[Stance]) -> String {
    stances
        .iter()
        .map(|stance| stance.as_str())
        .collect::<Vec<_>>()
        .join(" and ")
}

/// The STANCES IN FORCE section: the stances, and the triggers behind any shift.
fn stance_lines(profile: &AiProfile, military: &MilitaryState) -> Vec<String> {
    let mut lines = vec![format!(
        "Stances in force: {}.",
        stance_words(&military.stances)
    )];
    if military.triggers.is_empty() {
        lines.push(format!(
            "No trigger holds: the people is at its primary stance{} ({}).",
            if profile.stances.len() == 1 { "" } else { "s" },
            stance_words(&profile.stances)
        ));
    } else {
        lines.push("Triggers in force:".to_owned());
        lines.extend(
            military
                .triggers
                .iter()
                .map(|trigger| format!("  {trigger}")),
        );
    }
    lines
}

/// The MILITARY section: threats, targets, the people's own force, the planned attack.
fn military_lines(
    view: &SeatView,
    faction: u32,
    profile: &AiProfile,
    military: &MilitaryState,
) -> Vec<String> {
    let targeting = &military.targeting;
    let mut lines = Vec::new();

    let mut threats = sighted_threats(view, faction, targeting.levers.reach_tiles);
    threats.sort_by_key(|threat| threat.unit);
    lines.push("Threats:".to_owned());
    let camp = attacked_camp(view, faction);
    if threats.is_empty() && camp.is_none() {
        lines.push("  none in sight.".to_owned());
    }
    lines.extend(
        threats
            .iter()
            .chain(camp.iter())
            .map(|threat| format!("  {}", threat.describe())),
    );

    if !profile.behaviors.will_raid {
        lines.push("Targets: this people does not raid.".to_owned());
    } else {
        lines.push("Targets (peoples you have met, in reach):".to_owned());
        let capacity = targeting.total_capacity(view);
        let candidates = targeting.candidates(view);
        if candidates.is_empty() {
            lines.push("  none met and in reach.".to_owned());
        }
        for candidate in &candidates {
            lines.push(format!(
                "  band {}: {} people (faction {}), {} tiles away, a fight wants {} warriors; {}.",
                candidate.band,
                candidate.size,
                candidate.faction,
                candidate.distance,
                candidate.army_wanted,
                if candidate.raisable {
                    "one of your bands can raise that"
                } else {
                    "beyond what any of your bands can raise"
                }
            ));
        }
        lines.push(format!(
            "  Your bands can field {capacity} warriors between them."
        ));
    }

    lines.push("Your force:".to_owned());
    for band in view.own_bands(faction) {
        lines.push(format!(
            "  Band {}: militia {}, war party up to {}.",
            band.band_id, band.militia, band.war_party_max
        ));
    }
    let away: Vec<_> = view
        .snapshot
        .army
        .iter()
        .filter(|unit| is_sendable(unit) && unit.status != STATUS_HOME)
        .collect();
    if away.is_empty() {
        lines.push("  No unit is away.".to_owned());
    }
    for unit in away {
        lines.push(format!(
            "  Away: {} {}, {} warriors, {}{}.",
            unit.kind,
            unit.id,
            unit.warriors,
            unit.status,
            if unit.target_source.kind != sim_runtime::WARN_SOURCE_NONE {
                ", on a source".to_owned()
            } else if unit.target_band != 0 {
                format!(", on band {}", unit.target_band)
            } else if unit.target_unit != 0 {
                format!(", on army {}", unit.target_unit)
            } else {
                String::new()
            }
        ));
    }

    lines.push("After a win you may order: raid (take goods and captives); raze (raid, then burn stores and wreck fields and herds); conquer (take the camp and its people as your own).".to_owned());
    lines.push(format!(
        "Armies in sight may be met: hold (attack none); cautious (attack only an army you outnumber {}x); bold (attack an army at an even fight or better).",
        round1(profile.modifiers.fight_odds)
    ));
    match &military.attack {
        Some(attack) => lines.push(format!(
            "Planned attack in force: band {} (since turn {}, {}).",
            attack.band,
            attack.since_tick,
            if attack.launched {
                "launched"
            } else {
                "not yet launched"
            }
        )),
        None => lines.push("Planned attack: none.".to_owned()),
    }
    if let Some(left) = military.rest_left {
        lines.push(format!(
            "The people is resting from its last attack for {left} more turns: it cannot plan another."
        ));
    }
    lines
}

/// **The situation report** a model reads: plain text, deterministic, units stated. `plan` is the
/// plan in force and its reason; `None` reports that there is none yet ([`NO_PLAN_YET`]), so a
/// model's first plan is its own rather than a copy of the one it was shown.
#[allow(clippy::too_many_arguments)]
pub fn digest(
    view: &SeatView,
    faction: u32,
    profile_id: &str,
    profile: &AiProfile,
    plan: PlanShown<'_>,
    alarms: &[Alarm],
    bands: &[BandReport],
    military: &MilitaryState,
) -> String {
    let snapshot = &view.snapshot;
    let row = ScoreRow::from_snapshot(snapshot, faction);
    let mut out: Vec<String> = Vec::new();
    out.push(format!("TURN {}", view.tick()));

    out.push(String::new());
    out.push(format!("WHO YOU ARE ({profile_id})"));
    out.extend(personality_prose(profile));

    out.push(String::new());
    out.push("STANCES IN FORCE".to_owned());
    out.extend(stance_lines(profile, military));
    out.push(String::new());
    out.push("MILITARY".to_owned());
    out.extend(military_lines(view, faction, profile, military));

    // Need, never what was eaten: a band short at meal time eats less than it needs. Summed over
    // the same cohorts the scoreboard's stock and income are.
    let need: f32 = snapshot
        .populations
        .iter()
        .filter(|cohort| cohort.faction == faction)
        .map(|cohort| cohort.food_need)
        .sum();
    // Steady income (what the rows average), never the turn's landing: a hunt lands in lumps.
    let steady: f32 = snapshot
        .populations
        .iter()
        .filter(|cohort| cohort.faction == faction)
        .map(steady_income)
        .sum();
    out.push(String::new());
    out.push("FOOD (units: food per turn; stock in food)".to_owned());
    out.push(format!(
        "Stock {}, income {}/turn, need {}/turn, net {}/turn.",
        round1(row.food_stock),
        round1(steady),
        round1(need),
        round1(steady - need),
    ));
    out.push(format!(
        "Smallest runway across bands: {}.",
        runway_text(row.runway_turns)
    ));
    let own: Vec<_> = view.own_bands(faction).collect();
    out.push(String::new());
    out.push("BANDS".to_owned());
    for band in &own {
        let rows_of = |kind: &str| {
            band.labor_assignments
                .iter()
                .filter(|assignment| assignment.kind == kind)
                .count()
        };
        out.push(format!(
            "Band {}: {} people, {} working-age, {} idle, runway {}, income {}/turn vs need {}/turn{}, {} forage rows, {} hunt rows.",
            band.band_id,
            band.size,
            band.working_age,
            band.idle_workers,
            runway_text(band.turns_of_food),
            round1(steady_income(band)),
            round1(band.food_need),
            if band.is_traveling { ", traveling" } else { "" },
            rows_of(ROLE_FORAGE),
            rows_of(ROLE_HUNT),
        ));
        let Some(report) = bands.iter().find(|report| report.band == band.band_id) else {
            continue;
        };
        out.push(format!(
            "  Ground here: the food sites in reach sustain {}/turn for its workers.",
            round1(report.ground_take)
        ));
        match &report.split {
            SplitReport::Possible {
                crew,
                x,
                y,
                distance,
                far,
                net_per_turn,
                parent_before,
                parent_after,
                horizon,
            } => {
                out.push(format!(
                    "  Split: could send {crew} workers to found a band at {x},{y} ({distance} tiles, {} ring); the site would give them {}/turn net.",
                    if *far { "far" } else { "near" },
                    signed1(*net_per_turn),
                ));
                out.push(format!(
                    "  The band that stays: without the split, net {}/turn and {}; with the split, net {}/turn and {}.",
                    signed1(parent_before.net_per_turn),
                    outlook_text(parent_before, *horizon),
                    signed1(parent_after.net_per_turn),
                    outlook_text(parent_after, *horizon),
                ));
            }
            SplitReport::Not(why) => out.push(format!("  Split: not possible: {why}.")),
        }
    }

    out.push(String::new());
    out.push("PEOPLE".to_owned());
    out.push(format!(
        "{} children, {} working, {} elders; {} resident band(s).",
        row.population_children,
        row.population_working,
        row.population_elders,
        own.len()
    ));
    let hunger = row
        .deaths_by_cause
        .get(DEATH_CAUSE_HUNGER)
        .copied()
        .unwrap_or(0);
    out.push(format!("Hunger deaths this turn: {hunger}."));

    let samples = &snapshot.visibility_raster.samples;
    let discovered = samples
        .iter()
        .filter(|s| **s >= VISIBILITY_DISCOVERED)
        .count();
    let in_sight = samples.iter().filter(|s| **s >= VISIBILITY_ACTIVE).count();
    let herds = snapshot.herds.iter().filter(|herd| herd.huntable).count();
    out.push(String::new());
    out.push("LAND (counts of tiles, sites, patches, herds)".to_owned());
    out.push(format!(
        "Discovered {discovered} tiles, {in_sight} in sight now; {} gathering sites known.",
        snapshot.food_modules.len()
    ));
    out.push(format!(
        "Patches owned {}, improved {}; huntable herds in view {herds}.",
        row.patches_owned, row.patches_improved
    ));

    out.push(String::new());
    out.push("KNOWLEDGE (progress 0 to 1)".to_owned());
    let known: Vec<String> = row
        .intensification_knowledge
        .iter()
        .filter(|(_, progress)| **progress > 0.0)
        .map(|(id, progress)| format!("{id} {}", round2(*progress)))
        .collect();
    out.push(if known.is_empty() {
        "none yet".to_owned()
    } else {
        known.join(", ")
    });

    out.push(String::new());
    out.push("ALARMS SINCE LAST PLAN".to_owned());
    if alarms.is_empty() {
        out.push("none".to_owned());
    }
    for alarm in alarms {
        out.push(format!(
            "{} (since turn {})",
            alarm.kind.as_str(),
            alarm.since_tick
        ));
    }

    out.push(String::new());
    out.push("CURRENT PLAN".to_owned());
    let (plan, plan_reason) = match plan {
        PlanShown::Nothing => {
            out.push(NO_PLAN_YET.to_owned());
            return out.join("\n") + "\n";
        }
        PlanShown::Stance { stances, since } => {
            out.push(format!(
                "Stances in force: {stances}, held since turn {since}. The rest of the plan is not shown: choose what this situation calls for."
            ));
            return out.join("\n") + "\n";
        }
        PlanShown::Whole(plan, reason) => (plan, reason),
    };
    out.push(format!("Stance {}.", plan.stance_token()));
    for (name, id) in [("Food", SPECIALIST_FOOD), ("Land", SPECIALIST_LAND)] {
        out.push(format!(
            "{name}: worker_share {}, priority {}.",
            round2(plan.worker_share(id)),
            round2(plan.priority(id)),
        ));
    }
    if let Some(goals) = plan.food_goals() {
        out.push(format!(
            "Food goals: net income {}/turn, runway {} turns, ground {}.",
            round1(goals.net_income_per_turn),
            round1(goals.runway_turns),
            goals.ground_rung.as_str(),
        ));
    }
    if let Some(war) = plan.war_goals() {
        out.push(format!(
            "War goals: {} with an army of {} warriors, {} after a win, armies {}.",
            match war.aim {
                crate::orchestrator::WarAim::Attack { band } => format!("attack band {band}"),
                crate::orchestrator::WarAim::Defend => "defend".to_owned(),
            },
            war.army_wanted,
            war.after_win.as_str(),
            if war.engage_armies {
                "engaged"
            } else {
                "held against"
            }
        ));
    }
    out.push(format!("Adopted on turn {}.", plan.since_turn));
    out.push(format!("Because: {plan_reason}"));
    out.join("\n") + "\n"
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::orchestrator::AlarmKind;
    use crate::profile::AiProfiles;
    use sim_runtime::{CohortStoreState, FIXED_POINT_SCALE, FOOD_CARGO_KEY};

    const FACTION: u32 = 1;
    const RAISED_AT: u64 = 7;

    fn good_plan() -> LlmPlan {
        LlmPlan {
            attack_band: 50,
            army_wanted: 6,
            goals: LlmFoodGoals {
                net_income_per_turn: 1.0,
                runway_turns: 12.0,
                ground_rung: GroundRung::Field,
            },
            after_win: VictoryOrder::Raid,
            engage: Engage::Cautious,
            reason: "Runway is short.".to_owned(),
        }
    }

    fn contains_ref(value: &serde_json::Value) -> bool {
        match value {
            serde_json::Value::Object(map) => {
                map.contains_key("$ref") || map.values().any(contains_ref)
            }
            serde_json::Value::Array(items) => items.iter().any(contains_ref),
            _ => false,
        }
    }

    #[test]
    fn the_schema_is_inlined_and_requires_every_field() {
        let schema = llm_plan_schema();
        assert!(!contains_ref(&schema), "{schema}");
        assert!(schema.get("definitions").is_none());
        assert!(schema.get("$schema").is_none() && schema.get("title").is_none());
        assert_eq!(schema["additionalProperties"], false);
        let mut required: Vec<&str> = schema["required"]
            .as_array()
            .unwrap()
            .iter()
            .map(|v| v.as_str().unwrap())
            .collect();
        required.sort_unstable();
        assert_eq!(
            required,
            [
                "after_win",
                "army_wanted",
                "attack_band",
                "engage",
                "goals",
                "reason"
            ]
        );
        assert_eq!(schema["properties"]["goals"]["additionalProperties"], false);
        assert_eq!(
            schema["properties"]["reason"]["maxLength"],
            REASON_MAX_CHARS
        );
    }

    /// The `#[schemars(range(..))]` attributes take literals; this pins them to the constants the
    /// checker uses.
    #[test]
    fn the_schema_bounds_are_the_checkers_constants() {
        let properties = &llm_plan_schema()["properties"];
        let bounds = |node: &serde_json::Value| {
            (
                node["minimum"].as_f64().unwrap() as f32,
                node["maximum"].as_f64().unwrap() as f32,
            )
        };
        let goals = &properties["goals"]["properties"];
        assert_eq!(
            bounds(&goals["net_income_per_turn"]),
            (INCOME_GOAL_MIN, INCOME_GOAL_MAX)
        );
        assert_eq!(
            bounds(&goals["runway_turns"]),
            (RUNWAY_GOAL_MIN, RUNWAY_GOAL_MAX)
        );
    }

    #[test]
    fn the_schema_text_keeps_the_plans_field_order() {
        let text = llm_plan_schema_text();
        let at = |key: &str| text.find(&format!("\"{key}\": {{")).unwrap();
        assert!(at("attack_band") < at("army_wanted"));
        assert!(at("army_wanted") < at("after_win"));
        assert!(at("after_win") < at("engage"));
        assert!(at("engage") < at("goals"));
        assert!(at("goals") < at("reason"));
    }

    #[test]
    fn a_good_reply_parses_and_has_no_violations() {
        let text = serde_json::to_string(&good_plan()).unwrap();
        let parsed = parse_reply(&format!("  {text}\n")).unwrap();
        assert_eq!(parsed, good_plan());
        assert!(parsed.violations().is_empty());
    }

    #[test]
    fn a_bad_reply_is_a_parse_error_and_a_stray_key_is_refused() {
        assert!(parse_reply("not json").is_err());
        let mut value = serde_json::to_value(good_plan()).unwrap();
        value["extra"] = serde_json::json!(1);
        assert!(parse_reply(&value.to_string()).is_err());
    }

    #[test]
    fn every_out_of_range_value_is_named() {
        let mut plan = good_plan();
        plan.goals.runway_turns = 0.5;
        plan.goals.net_income_per_turn = f32::NAN;
        plan.reason = String::new();
        let found = plan.violations().join("\n");
        for needle in ["runway_turns", "net_income_per_turn", "reason is empty"] {
            assert!(found.contains(needle), "{needle} missing from {found}");
        }
        let mut long = good_plan();
        long.reason = "x".repeat(REASON_MAX_CHARS + 1);
        assert_eq!(long.violations().len(), 1);
    }

    #[test]
    fn the_two_shipped_personalities_read_differently() {
        let profiles = AiProfiles::builtin();
        let prose: Vec<String> = profiles
            .profiles
            .values()
            .map(|profile| personality_prose(profile).join("\n"))
            .collect();
        let distinct: std::collections::BTreeSet<&String> = prose.iter().collect();
        assert_eq!(
            distinct.len(),
            profiles.profiles.len(),
            "every people reads differently"
        );
    }

    fn fixture_view() -> SeatView {
        let mut snapshot = sim_runtime::fixture::saturated_snapshot().expect("the fixture builds");
        for cohort in &mut snapshot.populations {
            cohort.faction = FACTION + 1;
        }
        let band = &mut snapshot.populations[0];
        band.faction = FACTION;
        band.is_expedition = false;
        band.turns_of_food = 2.0;
        band.stores = vec![CohortStoreState {
            item: FOOD_CARGO_KEY.to_owned(),
            quantity: 5 * FIXED_POINT_SCALE,
        }];
        snapshot.demographics[0].faction = FACTION;
        // The armies are remembered, not in sight, so none of them is a threat.
        for army in &mut snapshot.sighted_armies {
            army.in_sight = false;
        }
        SeatView {
            snapshot,
            last_acted_tick: None,
        }
    }

    #[test]
    fn a_digest_has_every_section_and_differs_by_profile() {
        let view = fixture_view();
        let profiles = AiProfiles::builtin();
        let enabled = [SPECIALIST_FOOD, SPECIALIST_LAND];
        let alarms = [Alarm {
            specialist: SPECIALIST_FOOD,
            kind: AlarmKind::FoodShort,
            since_tick: RAISED_AT,
        }];
        let texts: Vec<String> = profiles
            .profiles
            .iter()
            .map(|(id, profile)| {
                let mut rules = RulesOrchestrator::new(FACTION, &enabled, 0, &profiles.tuning)
                    .with_model_attacks();
                rules.sense(&view, profile, view.tick());
                let plan = fallback_plan(&rules, profile, view.tick(), &alarms);
                let military = rules.military_state(profile, view.tick());
                let bands = band_reports(&view, &SeatMemory::default(), FACTION, profile);
                digest(
                    &view,
                    FACTION,
                    id,
                    profile,
                    PlanShown::Whole(&plan, "standing plan"),
                    &alarms,
                    &bands,
                    &military,
                )
            })
            .collect();
        for text in &texts {
            for header in [
                "TURN ",
                "WHO YOU ARE",
                "STANCES IN FORCE",
                "No trigger holds",
                "MILITARY",
                "Threats:",
                "Targets",
                "Your force:",
                "Planned attack: none.",
                "FOOD",
                "BANDS",
                "  Ground here: the food sites in reach sustain",
                "  Split: ",
                "PEOPLE",
                "LAND",
                "KNOWLEDGE",
                "ALARMS SINCE LAST PLAN",
                "CURRENT PLAN",
            ] {
                assert!(text.contains(header), "{header} missing:\n{text}");
            }
            assert!(text.contains("food_short (since turn 7)"));
            assert!(text.lines().count() <= 90, "{text}");
        }
        assert_ne!(texts[0], texts[1]);
        println!("{}", texts[0]);

        // With no plan in force the section says so and names no stance, so the model's first
        // plan cannot be a copy of one it was shown.
        let (id, profile) = profiles.profiles.iter().next().expect("a shipped profile");
        let rules = RulesOrchestrator::new(FACTION, &enabled, 0, &profiles.tuning);
        let first = digest(
            &view,
            FACTION,
            id,
            profile,
            PlanShown::Nothing,
            &alarms,
            &[],
            &rules.military_state(profile, view.tick()),
        );
        let section = first
            .split("CURRENT PLAN")
            .nth(1)
            .expect("the plan section");
        assert_eq!(section.trim(), NO_PLAN_YET);
    }

    /// The band that stays is told as when its food runs out, never as a negative stock or
    /// runway a model would have to read past.
    #[test]
    fn the_outlook_says_when_food_runs_out() {
        const HORIZON: u32 = 40;
        const RUNS_OUT_AT: u32 = 33;
        const RUNWAY: f32 = 12.4;
        let short = ParentOutlook {
            net_per_turn: -1.1,
            runs_out_at: Some(RUNS_OUT_AT),
            runway_at_end: -5.0,
        };
        assert_eq!(
            outlook_text(&short, HORIZON),
            "its food runs out in 33 turns"
        );
        let fed = ParentOutlook {
            net_per_turn: -0.2,
            runs_out_at: None,
            runway_at_end: RUNWAY,
        };
        assert_eq!(
            outlook_text(&fed, HORIZON),
            "its food lasts the next 40 turns (runway then 12.4 turns)"
        );
    }

    #[test]
    fn the_fallback_plan_is_the_rules_primary_stances_and_shifts_for_an_alarm() {
        let profiles = AiProfiles::builtin();
        let profile = &profiles.profiles["forager"];
        let enabled = [SPECIALIST_FOOD, SPECIALIST_LAND];
        let rules = RulesOrchestrator::new(FACTION, &enabled, 0, &profiles.tuning);
        let calm = fallback_plan(&rules, profile, 3, &[]);
        let alarm = Alarm {
            specialist: SPECIALIST_FOOD,
            kind: AlarmKind::FoodShort,
            since_tick: 3,
        };
        let shifted = fallback_plan(&rules, profile, 3, &[alarm]);
        assert_eq!(calm.stances, vec![Stance::Growth]);
        assert!(shifted.worker_share(SPECIALIST_FOOD) > calm.worker_share(SPECIALIST_FOOD));
    }
}
