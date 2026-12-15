//! **The LLM orchestrator probe** — the Rust half of a feasibility harness for a small local model
//! acting as the strategy layer (`docs/plan_ai_opponents.md` §5, `docs/plan_ai_driver.md` §3, §9).
//!
//! Nothing here is wired into the brain or the turn loop. It holds what a runner needs and a
//! model cannot be trusted to supply: the [`SYSTEM_PROMPT`], the reply type [`LlmPlan`] and the
//! JSON schema it derives ([`llm_plan_schema_text`]), a reply checker ([`parse_reply`] +
//! [`LlmPlan::violations`]), a text [`digest`] of a seat's situation, and [`fallback_plan`] — the
//! plan `ConstantStance` would have adopted, to compare the model's against.

use schemars::gen::SchemaSettings;
use schemars::schema::RootSchema;
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

use super::constant::ConstantStance;
use super::{Alarm, GroundRung, Plan, Stance};
use crate::geometry::Tile;
use crate::instruments::scoreboard::{ScoreRow, DEATH_CAUSE_HUNGER, NOT_FOOD_LIMITED_TURNS};
use crate::profile::{
    AiProfile, WEIGHT_CONTACT_SEEKING, WEIGHT_FOOD_SECURITY, WEIGHT_LAND_CLAIM, WEIGHT_WAR_APPETITE,
};
use crate::specialists::food::{
    cluster_take_sustained, Food, NoSplit, ParentOutlook, SplitOption, ROLE_FORAGE, ROLE_HUNT,
};
use crate::specialists::{SpecialistId, SPECIALIST_FOOD, SPECIALIST_LAND};
use crate::view::{band_tile, SeatMemory, SeatView, VISIBILITY_ACTIVE, VISIBILITY_DISCOVERED};

/// A worker share is a fraction of the people's working-age hands.
pub const SHARE_MIN: f32 = 0.0;
pub const SHARE_MAX: f32 = 1.0;
/// How far the two shares may stray from summing to one before the reply is called inconsistent.
pub const SHARE_SUM_TOLERANCE: f32 = 0.05;
/// A priority is a weight on a specialist's proposals; the shipped profiles' weights top out under 1.
pub const PRIORITY_MIN: f32 = 0.0;
pub const PRIORITY_MAX: f32 = 2.0;
/// The food-income goal, per turn, net of what the people eat.
pub const INCOME_GOAL_MIN: f32 = 0.0;
pub const INCOME_GOAL_MAX: f32 = 5.0;
/// The runway goal, in turns of food in the smallest larder.
pub const RUNWAY_GOAL_MIN: f32 = 1.0;
pub const RUNWAY_GOAL_MAX: f32 = 40.0;
/// The most band entries a reply may carry (the schema's `maxItems`; a seat rarely holds more).
pub const MAX_BANDS: usize = 16;
/// The longest reason the schema admits, in characters.
pub const REASON_MAX_CHARS: usize = 240;

/// The word a weight at or above this is spoken of as ("above all", then down the ladder).
const WEIGHT_ABOVE_ALL: f32 = 0.75;
const WEIGHT_STRONGLY: f32 = 0.4;
const WEIGHT_SOMEWHAT: f32 = 0.15;
/// Commitment at or above this is "slow to change course"; at or above [`COMMITMENT_STEADY`], steady.
const COMMITMENT_STUBBORN: f32 = 0.6;
const COMMITMENT_STEADY: f32 = 0.3;

/// What the people mean to do with the ground and its neighbours.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum LlmStance {
    // expand: claim land and spread. consolidate: secure food, improve ground in place.
    // seek: look for contact and new ground.
    Expand,
    Consolidate,
    Seek,
}

/// What one specialist is given.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct SpecialistBudget {
    /// Share of the people's working-age hands this specialist may reassign per turn, 0 to 1.
    /// food.worker_share + land.worker_share should sum to 1.
    #[schemars(range(min = 0.0, max = 1.0))]
    pub worker_share: f32,
    /// How much this specialist's proposals weigh against the other's, 0 to 2 (1 is neutral).
    #[schemars(range(min = 0.0, max = 2.0))]
    pub priority: f32,
}

/// What the Food specialist is working toward.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct LlmFoodGoals {
    /// Target food income minus food eaten, per turn, over all bands together, 0 to 5.
    /// Above 0 builds a stock instead of merely breaking even.
    #[schemars(range(min = 0.0, max = 5.0))]
    pub net_income_per_turn: f32,
    /// Target turns of food in the band with the least, 1 to 40.
    #[schemars(range(min = 1.0, max = 40.0))]
    pub runway_turns: f32,
    /// The stage of plant ground to climb toward: wild (gather as found), tended (cultivate),
    /// or field (sow).
    pub ground_rung: GroundRung,
}

/// What to do with one band this turn.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(rename_all = "snake_case")]
pub enum SplitChoice {
    // split: send the workers the report names to found a new band. hold: keep the band together.
    Split,
    Hold,
}

/// One band's decision.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct BandChoice {
    /// The band's number, as listed under BANDS in the report.
    pub band: u64,
    /// split sends the workers the report names to found a new band at the site it names; hold
    /// keeps the band together. Only choose split where the report says a split is possible.
    pub choice: SplitChoice,
}

/// **The model's whole reply**: the plan for the next few turns. Fields are in decision order —
/// the numbers come before the justification.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct LlmPlan {
    /// The overall posture: expand (claim land and spread), consolidate (secure food and improve
    /// ground in place) or seek (look for contact and new ground).
    pub stance: LlmStance,
    /// The Food specialist's budget: assigns workers to forage and hunt, splits bands, climbs the
    /// ground ladder.
    pub food: SpecialistBudget,
    /// The Land specialist's budget: moves bands to better ground, scouts, splits large bands.
    pub land: SpecialistBudget,
    /// What Food is working toward.
    pub food_goals: LlmFoodGoals,
    /// One entry per band listed under BANDS in the report: split or hold.
    #[schemars(length(max = 16))]
    pub bands: Vec<BandChoice>,
    /// One short sentence naming the deciding fact.
    #[schemars(length(max = 240))]
    pub reason: String,
}

impl LlmPlan {
    /// Every way this reply is outside what the schema promised, in words a person can read.
    /// Empty when the plan is acceptable. (A grammar-constrained decoder keeps types right but not
    /// always ranges, and nothing constrains the two shares to sum to one.)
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
            "food.worker_share",
            self.food.worker_share,
            SHARE_MIN,
            SHARE_MAX,
        );
        check(
            "land.worker_share",
            self.land.worker_share,
            SHARE_MIN,
            SHARE_MAX,
        );
        check(
            "food.priority",
            self.food.priority,
            PRIORITY_MIN,
            PRIORITY_MAX,
        );
        check(
            "land.priority",
            self.land.priority,
            PRIORITY_MIN,
            PRIORITY_MAX,
        );
        check(
            "food_goals.net_income_per_turn",
            self.food_goals.net_income_per_turn,
            INCOME_GOAL_MIN,
            INCOME_GOAL_MAX,
        );
        check(
            "food_goals.runway_turns",
            self.food_goals.runway_turns,
            RUNWAY_GOAL_MIN,
            RUNWAY_GOAL_MAX,
        );
        let sum = self.food.worker_share + self.land.worker_share;
        if sum.is_finite() && (sum - SHARE_MAX).abs() > SHARE_SUM_TOLERANCE {
            found.push(format!(
                "food.worker_share + land.worker_share is {sum}, not 1 within {SHARE_SUM_TOLERANCE}"
            ));
        }
        if self.reason.trim().is_empty() {
            found.push("reason is empty".to_owned());
        }
        if self.bands.len() > MAX_BANDS {
            found.push(format!(
                "bands has {} entries, over {MAX_BANDS}",
                self.bands.len()
            ));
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

impl LlmPlan {
    /// The ways the band choices disagree with the report: `bands` is `(band id, a split was
    /// possible)` for every band the report listed. Unknown, missing and repeated bands, and a
    /// split chosen where the report said it could not be done.
    pub fn band_violations(&self, bands: &[(u64, bool)]) -> Vec<String> {
        let mut found = Vec::new();
        let mut seen: Vec<u64> = Vec::new();
        for entry in &self.bands {
            let Some((_, possible)) = bands.iter().find(|(id, _)| *id == entry.band) else {
                found.push(format!("band {} is not in the report", entry.band));
                continue;
            };
            if seen.contains(&entry.band) {
                found.push(format!("band {} is listed twice", entry.band));
            }
            seen.push(entry.band);
            if entry.choice == SplitChoice::Split && !possible {
                found.push(format!(
                    "band {} chose split but the report says a split is not possible",
                    entry.band
                ));
            }
        }
        for (id, _) in bands {
            if !seen.contains(id) {
                found.push(format!("band {id} is missing from the reply"));
            }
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

/// The CURRENT PLAN section of a digest written with no plan in force.
pub const NO_PLAN_YET: &str = "None yet: this is your people's first plan.";

/// The system prompt, for a model of about eight billion parameters.
pub const SYSTEM_PROMPT: &str = "\
You are the strategy layer of one people in a turn-based survival and strategy game.
Every few turns you read a situation report and set the plan. You never give unit orders.
Two specialists carry out your plan, each within the budget and priority you give it:
- Food assigns workers to forage and hunt, splits bands to new ground, and works the people's plant ground up from wild to tended to field.
- Land moves bands to better ground, scouts when the people are blind to what is around them, and splits large bands when the stance is expand.
The plan fields:
- stance: expand = claim land and spread out; consolidate = secure food and improve ground in place; seek = look for contact and new ground.
- food and land: worker_share is the share of working-age hands that specialist may reassign per turn (the two should sum to 1); priority is how much its proposals weigh (1 is neutral).
- food_goals: the net food income per turn to aim for, the turns of food to hold in the smallest larder, and the plant-ground stage to climb toward (wild, tended or field).
- bands: one entry per band listed under BANDS, split or hold. Split sends the workers the report names to found a new band at the site it names; choose it only where the report says a split is possible. Splitting spreads the people over more ground and claims land, but the new band starts small and the parent loses those hands. Holding keeps the hands together. Let the personality shape it.
- reason: one short sentence naming the deciding fact.
Play in character: the report says who your people are, and their personality should shape the plan.
React to alarms: a food alarm means a band is close to running out of food.
Keep the plan stable unless the situation has changed; switching stance has a cost.
Use only what the report says. Do not invent mechanics.
Answer with only JSON matching the schema.";

/// The plan `ConstantStance` would adopt at `tick` for `profile` over `enabled`, with `alarms`
/// answered by a budget shift of `alarm_budget_shift` — what a model's plan is compared against.
pub fn fallback_plan(
    profile: &AiProfile,
    enabled: &[SpecialistId],
    tick: u64,
    alarms: &[Alarm],
    alarm_budget_shift: f32,
) -> Plan {
    ConstantStance::new(enabled, 0, alarm_budget_shift).standing_plan(profile, tick, alarms)
}

/// A weight, as the word a person would use.
fn weight_word(weight: f32) -> &'static str {
    if weight >= WEIGHT_ABOVE_ALL {
        "above all"
    } else if weight >= WEIGHT_STRONGLY {
        "strongly"
    } else if weight >= WEIGHT_SOMEWHAT {
        "somewhat"
    } else {
        "not at all"
    }
}

fn commitment_phrase(commitment: f32) -> &'static str {
    if commitment >= COMMITMENT_STUBBORN {
        "slow to change course once you have chosen one"
    } else if commitment >= COMMITMENT_STEADY {
        "willing to change course when the evidence is clear"
    } else {
        "quick to change course when things shift"
    }
}

fn rung_phrase(rung: GroundRung) -> &'static str {
    match rung {
        GroundRung::Wild => "gathering from wild ground is enough",
        GroundRung::Tended => "to tend and cultivate your plant ground",
        GroundRung::Field => "to sow fields",
    }
}

/// **Who you are**, as prose generated from the profile — no profile has hand-written text.
pub fn personality_prose(profile: &AiProfile) -> Vec<String> {
    let archetype = match profile.archetype.stance() {
        Stance::Expand => "Your people's instinct is to spread out and claim land.",
        Stance::Consolidate => {
            "Your people's instinct is to hold what they have, secure food and improve the ground in place."
        }
        Stance::Seek => "Your people's instinct is to look for new ground and for other peoples.",
    };
    let behaviors = format!(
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
    );
    let wants = format!(
        "You care {} about food security, {} about claiming land, {} about meeting other peoples, {} about war.",
        weight_word(profile.weight(WEIGHT_FOOD_SECURITY)),
        weight_word(profile.weight(WEIGHT_LAND_CLAIM)),
        weight_word(profile.weight(WEIGHT_CONTACT_SEEKING)),
        weight_word(profile.weight(WEIGHT_WAR_APPETITE)),
    );
    let temperament = format!("You are {}.", commitment_phrase(profile.commitment));
    let goals = format!(
        "You want {} turns of food in your smallest larder, a food surplus of {} per turn, and {}.",
        round1(profile.goals.runway_turns),
        round1(profile.goals.net_income_per_turn),
        rung_phrase(profile.goals.ground_rung),
    );
    let alarmed = format!(
        "You become alarmed when any band has less than {} turns of food.",
        round1(profile.food.runway_floor_turns)
    );
    vec![
        archetype.to_owned(),
        behaviors,
        wants,
        temperament,
        goals,
        alarmed,
    ]
}

fn round1(value: f32) -> String {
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
fn signed1(value: f32) -> String {
    format!("{}{}", if value >= 0.0 { "+" } else { "" }, round1(value))
}

fn runway_text(turns: f32) -> String {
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
    let food = Food::new(faction, profile.food, profile.weight(WEIGHT_FOOD_SECURITY));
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

/// **The situation report** a model reads: plain text, deterministic, units stated. `plan` is the
/// plan in force and its reason; `None` reports that there is none yet ([`NO_PLAN_YET`]), so a
/// model's first plan is its own rather than a copy of the one it was shown.
#[allow(clippy::too_many_arguments)]
pub fn digest(
    view: &SeatView,
    faction: u32,
    profile_id: &str,
    profile: &AiProfile,
    plan: Option<(&Plan, &str)>,
    alarms: &[Alarm],
    bands: &[BandReport],
) -> String {
    let snapshot = &view.snapshot;
    let row = ScoreRow::from_snapshot(snapshot, faction);
    let mut out: Vec<String> = Vec::new();
    out.push(format!("TURN {}", view.tick()));

    out.push(String::new());
    out.push(format!("WHO YOU ARE ({profile_id})"));
    out.extend(personality_prose(profile));

    // Need, never what was eaten: a band short at meal time eats less than it needs. Summed over
    // the same cohorts the scoreboard's stock and income are.
    let need: f32 = snapshot
        .populations
        .iter()
        .filter(|cohort| cohort.faction == faction)
        .map(|cohort| cohort.food_need)
        .sum();
    out.push(String::new());
    out.push("FOOD (units: food per turn; stock in food)".to_owned());
    out.push(format!(
        "Stock {}, income {}/turn, need {}/turn, net {}/turn.",
        round1(row.food_stock),
        round1(row.food_income),
        round1(need),
        round1(row.food_income - need),
    ));
    out.push(format!(
        "Smallest runway across bands: {}.",
        runway_text(row.runway_turns)
    ));
    let own: Vec<_> = view.own_bands(faction).collect();
    out.push(String::new());
    out.push("BANDS (reply with one split-or-hold entry for each)".to_owned());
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
            round1(band.food_income),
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
    let Some((plan, plan_reason)) = plan else {
        out.push(NO_PLAN_YET.to_owned());
        return out.join("\n") + "\n";
    };
    out.push(format!("Stance {}.", plan.stance.as_str()));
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
            stance: LlmStance::Consolidate,
            food: SpecialistBudget {
                worker_share: 0.7,
                priority: 1.0,
            },
            land: SpecialistBudget {
                worker_share: 0.3,
                priority: 0.8,
            },
            food_goals: LlmFoodGoals {
                net_income_per_turn: 1.0,
                runway_turns: 12.0,
                ground_rung: GroundRung::Field,
            },
            bands: vec![
                BandChoice {
                    band: 2,
                    choice: SplitChoice::Hold,
                },
                BandChoice {
                    band: 4,
                    choice: SplitChoice::Split,
                },
            ],
            reason: "Runway is short.".to_owned(),
        }
    }

    #[test]
    fn band_choices_are_checked_against_the_report() {
        let plan = good_plan();
        assert!(plan.band_violations(&[(2, false), (4, true)]).is_empty());
        let found = plan
            .band_violations(&[(2, true), (4, false), (7, true)])
            .join("\n");
        assert!(found.contains("band 4 chose split"), "{found}");
        assert!(found.contains("band 7 is missing"), "{found}");
        let mut odd = good_plan();
        odd.bands.push(BandChoice {
            band: 2,
            choice: SplitChoice::Hold,
        });
        odd.bands.push(BandChoice {
            band: 9,
            choice: SplitChoice::Hold,
        });
        let found = odd.band_violations(&[(2, true), (4, true)]).join("\n");
        assert!(found.contains("band 2 is listed twice"), "{found}");
        assert!(found.contains("band 9 is not in the report"), "{found}");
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
            ["bands", "food", "food_goals", "land", "reason", "stance"]
        );
        assert_eq!(schema["properties"]["bands"]["maxItems"], MAX_BANDS);
        assert_eq!(
            schema["properties"]["bands"]["items"]["additionalProperties"],
            false
        );
        assert_eq!(schema["properties"]["food"]["additionalProperties"], false);
        assert_eq!(
            schema["properties"]["food"]["properties"]["priority"]["maximum"],
            PRIORITY_MAX
        );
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
        assert_eq!(
            bounds(&properties["food"]["properties"]["worker_share"]),
            (SHARE_MIN, SHARE_MAX)
        );
        assert_eq!(
            bounds(&properties["land"]["properties"]["priority"]),
            (PRIORITY_MIN, PRIORITY_MAX)
        );
        let goals = &properties["food_goals"]["properties"];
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
        assert!(at("stance") < at("food"));
        assert!(at("food_goals") < at("reason"));
        assert!(text.find("\"reason\": {").unwrap() > text.find("\"land\": {").unwrap());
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
        plan.food.worker_share = 1.5;
        plan.land.priority = f32::NAN;
        plan.food_goals.runway_turns = 0.5;
        plan.food_goals.net_income_per_turn = 9.0;
        plan.reason = String::new();
        let found = plan.violations().join("\n");
        for needle in [
            "food.worker_share",
            "land.priority",
            "runway_turns",
            "net_income_per_turn",
            "not 1 within",
            "reason is empty",
        ] {
            assert!(found.contains(needle), "{needle} missing from {found}");
        }
        let mut long = good_plan();
        long.reason = "x".repeat(REASON_MAX_CHARS + 1);
        assert_eq!(long.violations().len(), 1);
        let mut skewed = good_plan();
        skewed.land.worker_share = 0.6;
        assert_eq!(skewed.violations().len(), 1);
    }

    #[test]
    fn the_two_shipped_personalities_read_differently() {
        let profiles = AiProfiles::builtin();
        let prose: Vec<String> = profiles
            .profiles
            .values()
            .map(|profile| personality_prose(profile).join("\n"))
            .collect();
        assert_eq!(prose.len(), 2);
        assert_ne!(prose[0], prose[1]);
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
                let plan = fallback_plan(
                    profile,
                    &enabled,
                    view.tick(),
                    &alarms,
                    profiles.tuning.alarm_budget_shift,
                );
                let bands = band_reports(&view, &SeatMemory::default(), FACTION, profile);
                digest(
                    &view,
                    FACTION,
                    id,
                    profile,
                    Some((&plan, "standing plan")),
                    &alarms,
                    &bands,
                )
            })
            .collect();
        for text in &texts {
            for header in [
                "TURN ",
                "WHO YOU ARE",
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
        let first = digest(&view, FACTION, id, profile, None, &alarms, &[]);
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
    fn the_fallback_plan_is_the_constant_stances_and_shifts_for_an_alarm() {
        let profiles = AiProfiles::builtin();
        let profile = &profiles.profiles["forager"];
        let enabled = [SPECIALIST_FOOD, SPECIALIST_LAND];
        let calm = fallback_plan(profile, &enabled, 3, &[], 0.25);
        let alarm = Alarm {
            specialist: SPECIALIST_FOOD,
            kind: AlarmKind::FoodShort,
            since_tick: 3,
        };
        let shifted = fallback_plan(profile, &enabled, 3, &[alarm], 0.25);
        assert_eq!(calm.stance, Stance::Consolidate);
        assert!(shifted.worker_share(SPECIALIST_FOOD) > calm.worker_share(SPECIALIST_FOOD));
    }
}
