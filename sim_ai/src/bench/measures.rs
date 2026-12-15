//! **From the measured logs to a number per layer** (`docs/plan_ai_driver.md` §8.2).
//!
//! A seat's measures are computed from its `scoreboard.jsonl` and `decisions.jsonl`, plus the
//! first record of `observations.jsonl` for the **ground** measures (what the start could feed —
//! read there because the reading needs the seat's memory and the profile's horizon, which the
//! scoreboard row has neither of; a seat with no observation log reports them `None`). They are a
//! flat map of measure name → value, `None` where the record that would answer it is not written
//! yet — the orchestrator's rows need `PlanRecord`s and `AlarmRecord`s, which arrive with the real
//! brain — so a report is honest about what it could not read rather than silent.
//!
//! The names are dotted paths (`specialist.food.accepted`, `deaths.hunger`,
//! `link.turns_observed`) so a baseline file, a comparison and a table all key on one string.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io;
use std::path::Path;

use crate::board::{
    DEMAND_STATE_DECLINED, DEMAND_STATE_EXPIRED, DEMAND_STATE_FULFILLED, DEMAND_STATE_POSTED,
};
use crate::instruments::decisions::{
    DecisionRecord, DemandRecord, LinkEventKind, LlmRecord, Outcome, PlanRecord, DECISIONS_FILE,
};
use crate::instruments::observations::{
    GroundRecord, Observation, ObservationRecord, OBSERVATIONS_FILE,
};
use crate::instruments::scoreboard::{ScoreRow, DEATH_CAUSES, DEATH_CAUSE_HUNGER, SCOREBOARD_FILE};
use crate::orchestrator::llm_live::{
    OUTCOME_ADOPTED, OUTCOME_FALLBACK, OUTCOME_LATE, OUTCOME_REPLAY_MISS, OUTCOME_SUPERSEDED,
};
use crate::specialists::food::{INTENT_SPLIT, INTENT_UPGRADE};
use crate::specialists::{intent_key, INTENT_SEPARATOR, SPECIALIST_FOOD};

/// Measure name → value. `None` is "the log cannot answer this yet".
pub type Measures = BTreeMap<String, Option<f64>>;
/// Label name → a word, for what a log answers with a name rather than a number
/// (`ground.start_kind`). Reported, never compared or checked.
pub type Labels = BTreeMap<String, String>;

/// **The liveness window** (§8.2): a specialist is live when it has an accepted proposal in every
/// window of this many turns over the run. Also the churn window.
pub const LIVENESS_WINDOW_TURNS: u64 = 10;
/// Stance switches are quoted per this many turns.
const STANCE_SWITCH_PER_TURNS: f64 = 100.0;

// --- whole seat (the `ScoreRow` at the last tick) -----------------------------------------------
pub const M_POPULATION_CHILDREN: &str = "population_children";
pub const M_POPULATION_WORKING: &str = "population_working";
pub const M_POPULATION_ELDERS: &str = "population_elders";
pub const M_FOOD_STOCK: &str = "food_stock";
pub const M_FOOD_INCOME: &str = "food_income";
pub const M_FOOD_CONSUMPTION: &str = "food_consumption";
pub const M_SUSTAINABLE_YIELD: &str = "sustainable_yield";
pub const M_ACTUAL_YIELD: &str = "actual_yield";
pub const M_RUNWAY_TURNS: &str = "runway_turns";
pub const M_IDLE_WORKERS: &str = "idle_workers";
pub const M_PATCHES_OWNED: &str = "patches_owned";
pub const M_PATCHES_IMPROVED: &str = "patches_improved";
pub const M_HERD_BIOMASS_IN_VIEW: &str = "herd_biomass_in_view";
pub const M_HERDS_CORRALLED: &str = "herds_corralled";
/// Prefixes of the map-valued row fields, one measure per key.
pub const M_INTENSIFICATION_PREFIX: &str = "knowledge.intensification.";
pub const M_CRAFT_PREFIX: &str = "knowledge.craft.";
pub const M_DEATHS_PREFIX: &str = "deaths.";
pub const M_VICTORY_PREFIX: &str = "victory.";
/// The guard: hunger deaths summed over every row of the run.
pub const M_HUNGER_DEATHS_TOTAL: &str = "hunger_deaths_total";
/// Commands the sim refused, summed over the run — a specialist proposing what the server will
/// not take.
pub const M_COMMANDS_FAILED_TOTAL: &str = "commands_failed_total";
/// `intent.<specialist>:<kind>`: the share of accepted decisions under each intent class — the
/// histogram two profiles are told apart by (§8.2, profile divergence).
pub const M_INTENT_PREFIX: &str = "intent.";
/// **The two `Food` rule firings slice 6 is done-when'd on** (`plan_ai_driver.md` §11 row 6):
/// accepted `food:upgrade` intents (a `Cultivate`/`Sow` declared) and accepted `food:split`
/// intents, counted over the run. Absolute counts, not shares, so "never once" reads as 0.
pub const M_UPGRADES_DECLARED: &str = "food.upgrades_declared";
pub const M_SPLITS: &str = "food.splits";
// --- the ground at the start ----------------------------------------------------------------------
/// `ground.*`, off the seat's **first observation** (`observations::GroundObservation`): what the
/// start band's sites give per turn at the Best floor's regrowth from the tile it stands on
/// (`sustained_take_at_start`, summed over own bands), the best such reading within
/// `land.horizon_tiles` of it (`best_cluster_in_horizon`, the best over own bands), and the
/// consumption the first scoreboard row read (`consumption_at_start`). Ground whose sustained
/// cluster is at or near the consumption can feed the band — a seed there measures the rules
/// and not the start's luck, which is what the default seeds are chosen by. **Reported, not
/// ratcheted**: the world sets them, the brain cannot move them.
pub const M_GROUND_SUSTAINED_TAKE_AT_START: &str = "ground.sustained_take_at_start";
pub const M_GROUND_BEST_CLUSTER_IN_HORIZON: &str = "ground.best_cluster_in_horizon";
pub const M_GROUND_CONSUMPTION_AT_START: &str = "ground.consumption_at_start";
/// **The land reading at the start** (`observations::GroundRecord`, off the first observation
/// carrying one): the largest band's people, the people its wild ground feeds under each of the
/// four coverings (`stay`: its own hex; `local`: within `food.split_search_tiles`; `far`: within
/// `food.split_reach_tiles`; `visible`: everything discovered), the same near-ring ground farmed
/// (`tended`, `field`), the bands the near-ring covering plans, and the distance to the "move
/// everyone" target (0 = none). `ground.start_kind` is the classification as a string, carried
/// in `report.json`'s `labels` since a measure is a number. **Reported, not ratcheted.**
pub const M_GROUND_PEOPLE: &str = "ground.people";
pub const M_GROUND_FED_WILD_STAY: &str = "ground.people_fed_wild_stay";
pub const M_GROUND_FED_WILD_LOCAL: &str = "ground.people_fed_wild_local";
pub const M_GROUND_FED_WILD_FAR: &str = "ground.people_fed_wild_far";
pub const M_GROUND_FED_WILD_VISIBLE: &str = "ground.people_fed_wild_visible";
pub const M_GROUND_FED_TENDED_LOCAL: &str = "ground.people_fed_tended_local";
pub const M_GROUND_FED_FIELD_LOCAL: &str = "ground.people_fed_field_local";
pub const M_GROUND_PLANNED_BANDS_LOCAL: &str = "ground.planned_bands_local";
pub const M_GROUND_MOVE_TARGET_DISTANCE: &str = "ground.move_target_distance";
pub const L_GROUND_START_KIND: &str = "ground.start_kind";
/// The same reading with the herds struck out — the patches alone, no hunt kit assumed.
pub const M_GROUND_FED_WILD_LOCAL_PATCHES: &str = "ground.people_fed_wild_local_patches";
pub const M_GROUND_FED_WILD_VISIBLE_PATCHES: &str = "ground.people_fed_wild_visible_patches";
pub const L_GROUND_START_KIND_PATCHES: &str = "ground.start_kind_patches";
// --- the demand board -----------------------------------------------------------------------------
/// `board.*` (`plan_ai_driver.md` §4: *"the board is measurable — fulfilment rate and latency per
/// requester"*): `posted` (demands posted over the run), `expired`, `fulfilment_rate`
/// (`fulfilled / (fulfilled + expired)`, `null` with neither), `latency_turns` (mean ticks from a
/// demand's `posted` record to its `fulfilled` one), and `board.<requester>.fulfilment_rate`.
/// **Reported, not ratcheted**: the ratchet takes it on once the board has a second customer.
pub const M_BOARD_PREFIX: &str = "board.";
pub const M_BOARD_POSTED: &str = "board.posted";
pub const M_BOARD_EXPIRED: &str = "board.expired";
/// Demands the orchestrator refused with a reason (`board::DemandState::Declined`) — every hoe
/// craft today, since nothing crafts; neither fulfilled nor expired, so outside the rate.
pub const M_BOARD_DECLINED: &str = "board.declined";
pub const M_BOARD_FULFILMENT_RATE: &str = "board.fulfilment_rate";
pub const M_BOARD_LATENCY: &str = "board.latency_turns";
const M_FULFILMENT_RATE: &str = "fulfilment_rate";
// --- per specialist ------------------------------------------------------------------------------
pub const M_SPECIALIST_PREFIX: &str = "specialist.";
pub const M_ACCEPTED: &str = "accepted";
pub const M_REJECTED_PREFIX: &str = "rejected.";
pub const M_ACCEPTANCE_RATE: &str = "acceptance_rate";
pub const M_LIVENESS: &str = "liveness";
pub const M_INTENT_CHURN: &str = "intent_churn";
// --- orchestrator --------------------------------------------------------------------------------
pub const M_STANCE_SWITCHES: &str = "orchestrator.stance_switches_per_100_turns";
pub const M_ALARM_LATENCY: &str = "orchestrator.alarm_latency_turns";
/// The live LLM orchestrator's rows (`orchestrator.llm.*`), `null` on a seat that wrote no `llm`
/// record. Reported, not ratcheted.
pub const M_LLM_ASKS: &str = "orchestrator.llm.asks";
pub const M_LLM_ADOPTED: &str = "orchestrator.llm.adopted";
pub const M_LLM_LATE: &str = "orchestrator.llm.late";
pub const M_LLM_FALLBACKS: &str = "orchestrator.llm.fallbacks";
pub const M_LLM_REPLAY_MISSES: &str = "orchestrator.llm.replay_misses";
pub const M_LLM_LATENCY_MEAN: &str = "orchestrator.llm.latency_mean_seconds";
pub const M_LLM_LATENCY_MAX: &str = "orchestrator.llm.latency_max_seconds";
pub const M_LLM_STANCE_SWITCHES: &str = "orchestrator.llm.stance_switches";
// --- link ----------------------------------------------------------------------------------------
pub const M_TURNS_OBSERVED: &str = "link.turns_observed";
pub const M_TURNS_LOST: &str = "link.turns_lost_to_timeout";
pub const M_RECONNECTS: &str = "link.reconnects";

/// `true` as a measure — a specialist accepted in every window. **Reported, not a gate**: the
/// ratchet's precondition asks a specialist for one accepted decision over the whole run, not one
/// per window, because on a one-band seat a window lost to a higher-scoring sibling is ordinary
/// arbitration (`ratchet::Report::specialist_ignored_violations`). It is ratchetable through a
/// baseline `tolerance` like any other measure.
pub const LIVE: f64 = 1.0;
/// …and `false`: a window with nothing accepted in it.
pub const NOT_LIVE: f64 = 0.0;

#[derive(Debug, thiserror::Error)]
pub enum MeasureError {
    #[error("could not read {path}: {source}")]
    Read {
        path: String,
        #[source]
        source: io::Error,
    },
    #[error("{path} line {line} is not a record: {source}")]
    Parse {
        path: String,
        line: usize,
        #[source]
        source: serde_json::Error,
    },
}

/// Read one seat's measured logs from `log_dir` and compute its measures and labels. The
/// observation log is optional: a seat that wrote none reports the ground measures `None` and
/// no labels.
pub fn measures_for_seat(log_dir: &Path) -> Result<(Measures, Labels), MeasureError> {
    let rows: Vec<ScoreRow> = read_jsonl(&log_dir.join(SCOREBOARD_FILE))?;
    let records: Vec<DecisionRecord> = read_jsonl(&log_dir.join(DECISIONS_FILE))?;
    let observations_path = log_dir.join(OBSERVATIONS_FILE);
    let observations: Vec<Observation> = if observations_path.is_file() {
        read_jsonl::<ObservationRecord>(&observations_path)?
            .into_iter()
            .map(|ObservationRecord::Observation(observation)| observation)
            .collect()
    } else {
        Vec::new()
    };
    Ok((
        compute(&rows, &records, &observations),
        labels(&observations),
    ))
}

/// The labels of one seat: `ground.start_kind` off the first observation carrying a reading.
pub fn labels(observations: &[Observation]) -> Labels {
    let mut labels = Labels::new();
    if let Some(ground) = first_ground(observations) {
        labels.insert(
            L_GROUND_START_KIND.to_owned(),
            ground.kind.as_str().to_owned(),
        );
        labels.insert(
            L_GROUND_START_KIND_PATCHES.to_owned(),
            ground.kind_patches.as_str().to_owned(),
        );
    }
    labels
}

/// **The tick the `ground.*` measures and the `start_kind` labels are read at.** Not the first:
/// at tick 1 a band holds no kit — the outfit lands after the tick-1 command — so every herd's
/// crew-take curve reads nothing and the reading describes a bare band, not the start. At tick 2
/// the kits are in hand and the herds are re-asked under the new key. The observation carries
/// its `ground` block on every tick; only this capture moves.
const GROUND_CAPTURE_TICK: u64 = 2;

/// The land reading of the earliest observation at or after [`GROUND_CAPTURE_TICK`] that carries
/// one.
fn first_ground(observations: &[Observation]) -> Option<&GroundRecord> {
    observations
        .iter()
        .filter(|observation| {
            observation.ground.is_some() && observation.tick >= GROUND_CAPTURE_TICK
        })
        .min_by_key(|observation| observation.tick)
        .and_then(|observation| observation.ground.as_ref())
}

pub(crate) fn read_jsonl<T: serde::de::DeserializeOwned>(
    path: &Path,
) -> Result<Vec<T>, MeasureError> {
    let text = fs::read_to_string(path).map_err(|source| MeasureError::Read {
        path: path.display().to_string(),
        source,
    })?;
    text.lines()
        .enumerate()
        .filter(|(_, line)| !line.trim().is_empty())
        .map(|(index, line)| {
            serde_json::from_str(line).map_err(|source| MeasureError::Parse {
                path: path.display().to_string(),
                line: index + 1,
                source,
            })
        })
        .collect()
}

/// The measures of §8.2 from the rows, records and observations of one seat.
pub fn compute(
    rows: &[ScoreRow],
    records: &[DecisionRecord],
    observations: &[Observation],
) -> Measures {
    let mut measures = Measures::new();
    whole_seat(rows, &mut measures);
    specialists(rows, records, &mut measures);
    orchestrator(rows, records, &mut measures);
    board(records, &mut measures);
    link(rows, records, &mut measures);
    ground(rows, observations, &mut measures);
    measures
}

/// The `ground.*` measures, off the earliest observation and the earliest scoreboard row.
fn ground(rows: &[ScoreRow], observations: &[Observation], measures: &mut Measures) {
    let Some(first) = observations
        .iter()
        .min_by_key(|observation| observation.tick)
    else {
        return;
    };
    let take_here: f32 = first
        .bands
        .iter()
        .map(|band| band.ground.sustained_take_here)
        .sum();
    let best_in_horizon = first
        .bands
        .iter()
        .map(|band| band.ground.best_sustained_cluster_in_horizon)
        .fold(0.0, f32::max);
    put(
        measures,
        M_GROUND_SUSTAINED_TAKE_AT_START,
        f64::from(take_here),
    );
    put(
        measures,
        M_GROUND_BEST_CLUSTER_IN_HORIZON,
        f64::from(best_in_horizon),
    );
    if let Some(row) = rows.iter().min_by_key(|row| row.tick) {
        put(
            measures,
            M_GROUND_CONSUMPTION_AT_START,
            f64::from(row.food_consumption),
        );
    }
    if let Some(ground) = first_ground(observations) {
        put(measures, M_GROUND_PEOPLE, f64::from(ground.population));
        put(
            measures,
            M_GROUND_FED_WILD_STAY,
            f64::from(ground.stay.people_fed),
        );
        put(
            measures,
            M_GROUND_FED_WILD_LOCAL,
            f64::from(ground.local.people_fed),
        );
        put(
            measures,
            M_GROUND_FED_WILD_FAR,
            f64::from(ground.far.people_fed),
        );
        put(
            measures,
            M_GROUND_FED_WILD_VISIBLE,
            f64::from(ground.visible.people_fed),
        );
        put(
            measures,
            M_GROUND_FED_TENDED_LOCAL,
            f64::from(ground.local.people_fed_tended),
        );
        put(
            measures,
            M_GROUND_FED_FIELD_LOCAL,
            f64::from(ground.local.people_fed_field),
        );
        put(
            measures,
            M_GROUND_PLANNED_BANDS_LOCAL,
            ground.local.bands.len() as f64,
        );
        put(
            measures,
            M_GROUND_MOVE_TARGET_DISTANCE,
            f64::from(ground.move_target_distance),
        );
        put(
            measures,
            M_GROUND_FED_WILD_LOCAL_PATCHES,
            f64::from(ground.local_patches.people_fed),
        );
        put(
            measures,
            M_GROUND_FED_WILD_VISIBLE_PATCHES,
            f64::from(ground.visible_patches.people_fed),
        );
    }
}

fn put(measures: &mut Measures, name: impl Into<String>, value: f64) {
    measures.insert(name.into(), Some(value));
}

fn whole_seat(rows: &[ScoreRow], measures: &mut Measures) {
    let hunger_total: u32 = rows
        .iter()
        .filter_map(|row| row.deaths_by_cause.get(DEATH_CAUSE_HUNGER))
        .sum();
    put(measures, M_HUNGER_DEATHS_TOTAL, f64::from(hunger_total));
    let failed_total: u32 = rows.iter().map(|row| row.commands_failed).sum();
    put(measures, M_COMMANDS_FAILED_TOTAL, f64::from(failed_total));
    let Some(last) = rows.last() else {
        return;
    };
    put(
        measures,
        M_POPULATION_CHILDREN,
        f64::from(last.population_children),
    );
    put(
        measures,
        M_POPULATION_WORKING,
        f64::from(last.population_working),
    );
    put(
        measures,
        M_POPULATION_ELDERS,
        f64::from(last.population_elders),
    );
    put(measures, M_FOOD_STOCK, f64::from(last.food_stock));
    put(measures, M_FOOD_INCOME, f64::from(last.food_income));
    put(
        measures,
        M_FOOD_CONSUMPTION,
        f64::from(last.food_consumption),
    );
    put(
        measures,
        M_SUSTAINABLE_YIELD,
        f64::from(last.sustainable_yield),
    );
    put(measures, M_ACTUAL_YIELD, f64::from(last.actual_yield));
    put(measures, M_RUNWAY_TURNS, f64::from(last.runway_turns));
    put(measures, M_IDLE_WORKERS, f64::from(last.idle_workers));
    put(measures, M_PATCHES_OWNED, last.patches_owned as f64);
    put(measures, M_PATCHES_IMPROVED, last.patches_improved as f64);
    put(
        measures,
        M_HERD_BIOMASS_IN_VIEW,
        f64::from(last.herd_biomass_in_view),
    );
    put(measures, M_HERDS_CORRALLED, last.herds_corralled as f64);
    for (id, value) in &last.intensification_knowledge {
        put(
            measures,
            format!("{M_INTENSIFICATION_PREFIX}{id}"),
            f64::from(*value),
        );
    }
    for (id, value) in &last.craft_knowledge {
        put(measures, format!("{M_CRAFT_PREFIX}{id}"), f64::from(*value));
    }
    // Every cause in the vocabulary, zero when nobody died of it, so two runs always carry the
    // same death measures and a comparison never reads "absent" for "none".
    for cause in DEATH_CAUSES {
        let count = last.deaths_by_cause.get(cause).copied().unwrap_or(0);
        put(
            measures,
            format!("{M_DEATHS_PREFIX}{cause}"),
            f64::from(count),
        );
    }
    for (mode, progress) in &last.victory_progress {
        put(
            measures,
            format!("{M_VICTORY_PREFIX}{mode}"),
            f64::from(*progress),
        );
    }
}

/// The run's tick span, from the scoreboard: the windows are cut over it.
fn tick_span(rows: &[ScoreRow]) -> Option<(u64, u64)> {
    let first = rows.iter().map(|row| row.tick).min()?;
    let last = rows.iter().map(|row| row.tick).max()?;
    Some((first, last))
}

/// The windows of [`LIVENESS_WINDOW_TURNS`] over `[first, last]`, as `[start, end)` pairs.
fn windows(first: u64, last: u64) -> Vec<(u64, u64)> {
    (first..=last)
        .step_by(LIVENESS_WINDOW_TURNS as usize)
        .map(|start| (start, start.saturating_add(LIVENESS_WINDOW_TURNS)))
        .collect()
}

fn specialists(rows: &[ScoreRow], records: &[DecisionRecord], measures: &mut Measures) {
    let decisions: Vec<_> = records
        .iter()
        .filter_map(|record| match record {
            DecisionRecord::Decision(decision) => Some(decision),
            _ => None,
        })
        .collect();
    let names: BTreeSet<&str> = decisions
        .iter()
        .map(|decision| decision.specialist.as_str())
        .collect();
    let span = tick_span(rows);
    // The intent histogram: accepted decisions by `<specialist>:<kind>`, as shares.
    let accepted_all: Vec<_> = decisions
        .iter()
        .filter(|decision| decision.outcome == Outcome::Accepted)
        .collect();
    let mut histogram: BTreeMap<String, u32> = BTreeMap::new();
    for decision in &accepted_all {
        *histogram
            .entry(intent_class_key(&decision.intent))
            .or_insert(0) += 1;
    }
    for (class, count) in &histogram {
        put(
            measures,
            format!("{M_INTENT_PREFIX}{class}"),
            f64::from(*count) / accepted_all.len() as f64,
        );
    }
    let firings = |kind: &str| {
        f64::from(
            histogram
                .get(&intent_class_key(&intent_key(SPECIALIST_FOOD, kind, "")))
                .copied()
                .unwrap_or(0),
        )
    };
    put(measures, M_UPGRADES_DECLARED, firings(INTENT_UPGRADE));
    put(measures, M_SPLITS, firings(INTENT_SPLIT));
    for name in names {
        let own: Vec<_> = decisions
            .iter()
            .filter(|decision| decision.specialist == name)
            .collect();
        let accepted: Vec<_> = own
            .iter()
            .filter(|decision| decision.outcome == Outcome::Accepted)
            .collect();
        let mut rejected: BTreeMap<&str, u32> = BTreeMap::new();
        for decision in &own {
            if let Outcome::Rejected { rejected_by } = &decision.outcome {
                *rejected.entry(rejected_by.as_str()).or_insert(0) += 1;
            }
        }
        let prefix = format!("{M_SPECIALIST_PREFIX}{name}.");
        put(
            measures,
            format!("{prefix}{M_ACCEPTED}"),
            accepted.len() as f64,
        );
        for (reason, count) in &rejected {
            put(
                measures,
                format!("{prefix}{M_REJECTED_PREFIX}{reason}"),
                f64::from(*count),
            );
        }
        put(
            measures,
            format!("{prefix}{M_ACCEPTANCE_RATE}"),
            accepted.len() as f64 / own.len() as f64,
        );
        let (liveness, churn) = match span {
            Some((first, last)) => {
                let windows = windows(first, last);
                let live = windows.iter().all(|(start, end)| {
                    accepted
                        .iter()
                        .any(|decision| decision.tick >= *start && decision.tick < *end)
                });
                let distinct_per_window: f64 = windows
                    .iter()
                    .map(|(start, end)| {
                        accepted
                            .iter()
                            .filter(|decision| decision.tick >= *start && decision.tick < *end)
                            .map(|decision| decision.intent.as_str())
                            .collect::<BTreeSet<_>>()
                            .len() as f64
                    })
                    .sum::<f64>()
                    / windows.len() as f64;
                (if live { LIVE } else { NOT_LIVE }, distinct_per_window)
            }
            // No scoreboard rows: no turn was acted on, so nothing was live in any window.
            None => (NOT_LIVE, 0.0),
        };
        put(measures, format!("{prefix}{M_LIVENESS}"), liveness);
        put(measures, format!("{prefix}{M_INTENT_CHURN}"), churn);
    }
}

/// `<specialist>:<kind>` of an intent key — the first two tokens; a bare key is its own class.
fn intent_class_key(intent: &str) -> String {
    let mut tokens = intent.split(INTENT_SEPARATOR);
    match (tokens.next(), tokens.next()) {
        (Some(specialist), Some(kind)) => format!("{specialist}{INTENT_SEPARATOR}{kind}"),
        _ => intent.to_owned(),
    }
}

fn orchestrator(rows: &[ScoreRow], records: &[DecisionRecord], measures: &mut Measures) {
    let plans: Vec<_> = records
        .iter()
        .filter_map(|record| match record {
            DecisionRecord::Plan(plan) => Some(plan),
            _ => None,
        })
        .collect();
    let alarms: Vec<_> = records
        .iter()
        .filter_map(|record| match record {
            DecisionRecord::Alarm(alarm) => Some(alarm),
            _ => None,
        })
        .collect();

    let switches = match (plans.is_empty(), tick_span(rows)) {
        (false, Some((first, last))) => {
            let turns = (last - first + 1) as f64;
            let switches = plans
                .windows(2)
                .filter(|pair| pair[0].stance != pair[1].stance)
                .count() as f64;
            Some(switches * STANCE_SWITCH_PER_TURNS / turns)
        }
        _ => None,
    };
    measures.insert(M_STANCE_SWITCHES.to_owned(), switches);

    // From each alarm to the next plan whose budgets differ from the plan in force at the alarm.
    let latencies: Vec<f64> = alarms
        .iter()
        .filter_map(|alarm| {
            let in_force = plans
                .iter()
                .rev()
                .find(|plan| plan.tick <= alarm.tick)
                .map(|plan| &plan.budgets);
            plans
                .iter()
                .filter(|plan| plan.tick >= alarm.tick)
                .find(|plan| in_force != Some(&plan.budgets))
                .map(|plan| (plan.tick - alarm.tick) as f64)
        })
        .collect();
    // No alarm, no plan, or no plan that answered: nothing to average.
    let latency = if latencies.is_empty() {
        None
    } else {
        Some(latencies.iter().sum::<f64>() / latencies.len() as f64)
    };
    measures.insert(M_ALARM_LATENCY.to_owned(), latency);
    llm(&plans, records, measures);
}

/// The `orchestrator.llm.*` rows: what the model was asked, and how often its answer was used.
/// `asks` counts the asks made (an ask's first record: every outcome but `late` and
/// `superseded`, which are second words on an earlier ask); a stance switch is read off the
/// `plan` records as everywhere else.
fn llm(plans: &[&PlanRecord], records: &[DecisionRecord], measures: &mut Measures) {
    let rows: Vec<&LlmRecord> = records
        .iter()
        .filter_map(|record| match record {
            DecisionRecord::Llm(llm) => Some(llm),
            _ => None,
        })
        .collect();
    let counted = |outcome: &str| rows.iter().filter(|row| row.outcome == outcome).count() as f64;
    let live = (!rows.is_empty()).then_some(());
    let some = |value: f64| live.map(|()| value);
    let asks = rows
        .iter()
        .filter(|row| row.outcome != OUTCOME_LATE && row.outcome != OUTCOME_SUPERSEDED)
        .count() as f64;
    measures.insert(M_LLM_ASKS.to_owned(), some(asks));
    measures.insert(M_LLM_ADOPTED.to_owned(), some(counted(OUTCOME_ADOPTED)));
    measures.insert(M_LLM_LATE.to_owned(), some(counted(OUTCOME_LATE)));
    measures.insert(M_LLM_FALLBACKS.to_owned(), some(counted(OUTCOME_FALLBACK)));
    measures.insert(
        M_LLM_REPLAY_MISSES.to_owned(),
        some(counted(OUTCOME_REPLAY_MISS)),
    );
    let latencies: Vec<f64> = rows
        .iter()
        .filter_map(|row| row.latency_seconds.map(f64::from))
        .collect();
    let mean = (!latencies.is_empty())
        .then(|| latencies.iter().sum::<f64>() / latencies.len() as f64)
        .and_then(some);
    let max = latencies.iter().copied().reduce(f64::max).and_then(some);
    measures.insert(M_LLM_LATENCY_MEAN.to_owned(), mean);
    measures.insert(M_LLM_LATENCY_MAX.to_owned(), max);
    let switches = plans
        .windows(2)
        .filter(|pair| pair[0].stance != pair[1].stance)
        .count() as f64;
    measures.insert(M_LLM_STANCE_SWITCHES.to_owned(), some(switches));
}

/// `fulfilled / (fulfilled + expired)`, or nothing when neither happened.
fn fulfilment_rate(fulfilled: usize, expired: usize) -> Option<f64> {
    (fulfilled + expired > 0).then(|| fulfilled as f64 / (fulfilled + expired) as f64)
}

fn board(records: &[DecisionRecord], measures: &mut Measures) {
    let demands: Vec<&DemandRecord> = records
        .iter()
        .filter_map(|record| match record {
            DecisionRecord::Demand(demand) => Some(demand),
            _ => None,
        })
        .collect();
    let with_state = |state: &str| -> Vec<&DemandRecord> {
        demands
            .iter()
            .copied()
            .filter(|d| d.state == state)
            .collect()
    };
    let posted = with_state(DEMAND_STATE_POSTED);
    let fulfilled = with_state(DEMAND_STATE_FULFILLED);
    let expired = with_state(DEMAND_STATE_EXPIRED);
    let declined = with_state(DEMAND_STATE_DECLINED);
    put(measures, M_BOARD_POSTED, posted.len() as f64);
    put(measures, M_BOARD_EXPIRED, expired.len() as f64);
    put(measures, M_BOARD_DECLINED, declined.len() as f64);
    measures.insert(
        M_BOARD_FULFILMENT_RATE.to_owned(),
        fulfilment_rate(fulfilled.len(), expired.len()),
    );
    // From a demand's `posted` record — the latest one for the same requester, band and
    // resource at or before the fulfilment — to its `fulfilled` one.
    let latencies: Vec<f64> = fulfilled
        .iter()
        .filter_map(|done| {
            posted
                .iter()
                .filter(|post| {
                    post.tick <= done.tick
                        && post.requester == done.requester
                        && post.band == done.band
                        && post.resource == done.resource
                })
                .map(|post| post.tick)
                .max()
                .map(|posted_tick| (done.tick - posted_tick) as f64)
        })
        .collect();
    measures.insert(
        M_BOARD_LATENCY.to_owned(),
        (!latencies.is_empty()).then(|| latencies.iter().sum::<f64>() / latencies.len() as f64),
    );
    let requesters: BTreeSet<&str> = demands.iter().map(|d| d.requester.as_str()).collect();
    for requester in requesters {
        let of = |state: &str| {
            demands
                .iter()
                .filter(|d| d.requester == requester && d.state == state)
                .count()
        };
        measures.insert(
            format!("{M_BOARD_PREFIX}{requester}.{M_FULFILMENT_RATE}"),
            fulfilment_rate(of(DEMAND_STATE_FULFILLED), of(DEMAND_STATE_EXPIRED)),
        );
    }
}

fn link(rows: &[ScoreRow], records: &[DecisionRecord], measures: &mut Measures) {
    let observed: BTreeSet<u64> = rows.iter().map(|row| row.tick).collect();
    let ready: BTreeSet<u64> = records
        .iter()
        .filter_map(|record| match record {
            DecisionRecord::Ready(ready) => Some(ready.tick),
            _ => None,
        })
        .collect();
    let lost = observed.difference(&ready).count();
    let reconnects = records
        .iter()
        .filter(|record| {
            matches!(
                record,
                DecisionRecord::Link(link) if link.event == LinkEventKind::CommandReconnect
            )
        })
        .count();
    put(measures, M_TURNS_OBSERVED, observed.len() as f64);
    put(measures, M_TURNS_LOST, lost as f64);
    put(measures, M_RECONNECTS, reconnects as f64);
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ground::{PlannedBand, Shape, StartKind};
    use crate::instruments::decisions::{
        AlarmRecord, Decision, LinkRecord, PlanRecord, ReadyRecord,
    };
    use crate::instruments::observations::{BandObservation, GridInfo, GroundObservation, Ledger};

    const FIRST_TICK: u64 = 5;
    const FOOD: &str = "food";
    const LAND: &str = "land";

    fn row(tick: u64, hunger: u32) -> ScoreRow {
        let mut deaths = BTreeMap::new();
        if hunger > 0 {
            deaths.insert(DEATH_CAUSE_HUNGER.to_owned(), hunger);
        }
        ScoreRow {
            tick,
            faction: 1,
            population_children: 3,
            population_working: 10 + tick as u32,
            population_elders: 2,
            food_stock: 40.0,
            food_income: 5.0,
            food_consumption: 4.0,
            sustainable_yield: 6.0,
            actual_yield: 5.0,
            runway_turns: 8.0,
            idle_workers: 1,
            patches_owned: 2,
            patches_improved: 1,
            herd_biomass_in_view: 100.0,
            herds_corralled: 0,
            intensification_knowledge: BTreeMap::from([("corral".to_owned(), 0.25)]),
            craft_knowledge: BTreeMap::new(),
            deaths_by_cause: deaths,
            victory_progress: BTreeMap::from([("survive".to_owned(), 0.1)]),
            commands_failed: u32::from(tick == FIRST_TICK + 2),
        }
    }

    /// An observation carrying one band with the given ground reading and nothing else.
    fn observation(tick: u64, take_here: f32, best: f32) -> Observation {
        Observation {
            tick,
            faction: 1,
            radius: 3,
            grid: GridInfo {
                width: 8,
                height: 8,
                wrap_horizontal: false,
            },
            plan: None,
            alarms: Vec::new(),
            ledger: Ledger {
                stock: 40.0,
                income: 5.0,
                consumption: 4.0,
                runway_turns: 8.0,
                working_age: 10,
                idle_workers: 1,
                patches_owned: 2,
                patches_cultivated: 1,
                patches_field: 0,
            },
            bands: vec![BandObservation {
                band_id: 7,
                x: 3,
                y: 2,
                size: 12,
                working_age: 10,
                idle_workers: 1,
                turns_of_food: 8.0,
                food_income: 5.0,
                food_consumption: 4.0,
                work_range: 2,
                hunt_reach: 5,
                is_traveling: false,
                ground: GroundObservation {
                    sustained_take_here: take_here,
                    best_sustained_cluster_in_horizon: best,
                },
                assignments: Vec::new(),
                intent_in_force: None,
                move_target: None,
                born_by_split: None,
            }],
            neighborhood: Vec::new(),
            ground: None,
        }
    }

    /// A land reading: `people` fed under every covering, one planned band, the given kind.
    fn a_ground(people_fed: f32, kind: StartKind, move_target_distance: u32) -> GroundRecord {
        let shape = |fed: f32| Shape {
            bands: vec![PlannedBand {
                x: 3,
                y: 2,
                sites: vec![0],
                hands: 6,
                people: 8,
                food: fed * 0.4,
                tended_food: fed * 0.8,
                field_food: fed * 1.6,
                nearest_planned_distance: None,
                baskets: 6,
                hunt_kits: BTreeMap::new(),
            }],
            people_fed: fed,
            people_fed_tended: fed * 2.0,
            people_fed_field: fed * 4.0,
            people_uncovered: 4,
            move_target: None,
        };
        GroundRecord {
            band_id: 7,
            x: 3,
            y: 2,
            population: 12,
            working_age: 10,
            k_max: 2,
            per_person_consumption: 0.4,
            sites: Vec::new(),
            kind,
            stay: shape(people_fed),
            local: shape(people_fed + 1.0),
            far: shape(people_fed + 2.0),
            visible: shape(people_fed + 3.0),
            move_target: None,
            move_target_distance,
            around_target: None,
            kind_patches: StartKind::Short,
            local_patches: shape(people_fed - 1.0),
            visible_patches: shape(people_fed - 2.0),
        }
    }

    /// The ground measures are the first observation's, whatever order the log came in, and the
    /// consumption is the first row's; a seat without an observation log reports them `None`
    /// (absent), not zero.
    #[test]
    fn the_ground_measures_read_the_first_observation_and_the_first_row() {
        let rows = vec![row(FIRST_TICK, 0), row(FIRST_TICK + 1, 0)];
        let observations = vec![
            observation(FIRST_TICK + 1, 9.0, 9.0),
            observation(FIRST_TICK, 3.5, 6.0),
        ];
        let measures = compute(&rows, &[], &observations);
        assert_eq!(measures[M_GROUND_SUSTAINED_TAKE_AT_START], Some(3.5));
        assert_eq!(measures[M_GROUND_BEST_CLUSTER_IN_HORIZON], Some(6.0));
        assert_eq!(measures[M_GROUND_CONSUMPTION_AT_START], Some(4.0));
        assert!(
            !measures.contains_key(M_GROUND_PEOPLE),
            "no observation carries a reading"
        );
        assert!(labels(&observations).is_empty());
        let none = compute(&rows, &[], &[]);
        assert!(!none.contains_key(M_GROUND_SUSTAINED_TAKE_AT_START));
        assert!(!none.contains_key(M_GROUND_CONSUMPTION_AT_START));
    }

    /// The reading's measures and the start-kind label come off the earliest observation at or
    /// after the capture tick that carries a reading — not tick 1's, whose herds read a bare band,
    /// and not a later one.
    #[test]
    fn the_reading_measures_and_the_start_kind_read_the_first_observation_with_one() {
        let rows = vec![row(1, 0), row(GROUND_CAPTURE_TICK, 0)];
        let mut later = observation(GROUND_CAPTURE_TICK + 1, 9.0, 9.0);
        later.ground = Some(a_ground(20.0, StartKind::Stay, 0));
        let mut first = observation(GROUND_CAPTURE_TICK, 3.5, 6.0);
        first.ground = Some(a_ground(5.0, StartKind::MoveAll, 9));
        let mut bare = observation(1, 1.0, 1.0);
        bare.ground = Some(a_ground(1.0, StartKind::Short, 0));
        let observations = vec![later, bare, first];
        let measures = compute(&rows, &[], &observations);
        assert_eq!(measures[M_GROUND_PEOPLE], Some(12.0));
        assert_eq!(measures[M_GROUND_FED_WILD_STAY], Some(5.0));
        assert_eq!(measures[M_GROUND_FED_WILD_LOCAL], Some(6.0));
        assert_eq!(measures[M_GROUND_FED_WILD_FAR], Some(7.0));
        assert_eq!(measures[M_GROUND_FED_WILD_VISIBLE], Some(8.0));
        assert_eq!(measures[M_GROUND_FED_TENDED_LOCAL], Some(12.0));
        assert_eq!(measures[M_GROUND_FED_FIELD_LOCAL], Some(24.0));
        assert_eq!(measures[M_GROUND_PLANNED_BANDS_LOCAL], Some(1.0));
        assert_eq!(measures[M_GROUND_MOVE_TARGET_DISTANCE], Some(9.0));
        assert_eq!(measures[M_GROUND_FED_WILD_LOCAL_PATCHES], Some(4.0));
        assert_eq!(measures[M_GROUND_FED_WILD_VISIBLE_PATCHES], Some(3.0));
        let labels = labels(&observations);
        assert_eq!(labels[L_GROUND_START_KIND], "move_all");
        assert_eq!(labels[L_GROUND_START_KIND_PATCHES], "short");
    }

    fn demand(tick: u64, requester: &str, resource: &str, state: &str) -> DecisionRecord {
        DecisionRecord::Demand(DemandRecord {
            tick,
            requester: requester.to_owned(),
            band: 7,
            resource: resource.to_owned(),
            amount: 8,
            state: state.to_owned(),
            granted: (state != DEMAND_STATE_POSTED
                && state != DEMAND_STATE_EXPIRED
                && state != DEMAND_STATE_DECLINED)
                .then_some(8),
            reason: (state == DEMAND_STATE_DECLINED).then(|| "no crafter yet".to_owned()),
        })
    }

    /// Two demands posted on the first tick: Food's baskets fulfilled a tick later, Land's scout
    /// kit expired — posted 2, expired 1, a rate of one half, a latency of one turn, and the
    /// per-requester rates.
    #[test]
    fn the_board_measures_read_the_demand_records() {
        let rows = vec![row(FIRST_TICK, 0), row(FIRST_TICK + 1, 0)];
        let records = vec![
            demand(FIRST_TICK, "food", "kit:gathering", DEMAND_STATE_POSTED),
            demand(FIRST_TICK, "land", "kit:wayfinding", DEMAND_STATE_POSTED),
            demand(FIRST_TICK, "food", "kit:gathering", "planned"),
            demand(FIRST_TICK, "land", "kit:wayfinding", DEMAND_STATE_EXPIRED),
            demand(
                FIRST_TICK + 1,
                "food",
                "kit:gathering",
                DEMAND_STATE_FULFILLED,
            ),
            // A declined craft is counted, and is neither fulfilled nor expired.
            demand(FIRST_TICK, "food", "craft:hoes@t9", DEMAND_STATE_POSTED),
            demand(FIRST_TICK, "food", "craft:hoes@t9", DEMAND_STATE_DECLINED),
        ];
        let measures = compute(&rows, &records, &[]);
        assert_eq!(measures[M_BOARD_POSTED], Some(3.0));
        assert_eq!(measures[M_BOARD_EXPIRED], Some(1.0));
        assert_eq!(measures[M_BOARD_DECLINED], Some(1.0));
        assert_eq!(measures[M_BOARD_FULFILMENT_RATE], Some(0.5));
        assert_eq!(measures[M_BOARD_LATENCY], Some(1.0));
        assert_eq!(measures["board.food.fulfilment_rate"], Some(1.0));
        assert_eq!(measures["board.land.fulfilment_rate"], Some(0.0));
        // No demand records at all: nothing to rate.
        let none = compute(&rows, &[], &[]);
        assert_eq!(none[M_BOARD_POSTED], Some(0.0));
        assert_eq!(none[M_BOARD_DECLINED], Some(0.0));
        assert_eq!(none[M_BOARD_FULFILMENT_RATE], None);
        assert_eq!(none[M_BOARD_LATENCY], None);
    }

    fn decision(tick: u64, specialist: &str, intent: &str, outcome: Outcome) -> DecisionRecord {
        DecisionRecord::Decision(Decision {
            tick,
            specialist: specialist.to_owned(),
            intent: intent.to_owned(),
            score_raw: 1.0,
            score_final: 1.0,
            outcome,
            reason: String::new(),
            commands: 1,
            commands_text: Vec::new(),
        })
    }

    fn rejected(reason: &str) -> Outcome {
        Outcome::Rejected {
            rejected_by: reason.to_owned(),
        }
    }

    /// Two windows' worth of turns; `food` accepted in both, `land` only in the first.
    fn a_run() -> (Vec<ScoreRow>, Vec<DecisionRecord>) {
        let last = FIRST_TICK + LIVENESS_WINDOW_TURNS + 2;
        let rows: Vec<ScoreRow> = (FIRST_TICK..=last)
            .map(|tick| row(tick, u32::from(tick == FIRST_TICK + 1) * 2))
            .collect();
        let mut records = vec![
            decision(FIRST_TICK, FOOD, "forage", Outcome::Accepted),
            decision(FIRST_TICK, FOOD, "hunt", rejected("over_budget")),
            decision(FIRST_TICK + 1, FOOD, "hunt", Outcome::Accepted),
            decision(FIRST_TICK + 1, LAND, "cultivate", Outcome::Accepted),
            decision(FIRST_TICK + 2, LAND, "cultivate", rejected("conflict")),
            decision(FIRST_TICK + 2, LAND, "claim", rejected("conflict")),
            decision(last, FOOD, "forage", Outcome::Accepted),
        ];
        // Every tick but the last was submitted.
        records.extend((FIRST_TICK..last).map(|tick| DecisionRecord::Ready(ReadyRecord { tick })));
        records.push(DecisionRecord::Link(LinkRecord {
            tick: Some(FIRST_TICK + 3),
            event: LinkEventKind::CommandReconnect,
        }));
        records.push(DecisionRecord::Link(LinkRecord {
            tick: Some(FIRST_TICK + 4),
            event: LinkEventKind::StreamReopen,
        }));
        (rows, records)
    }

    fn value(measures: &Measures, name: &str) -> f64 {
        measures
            .get(name)
            .copied()
            .flatten()
            .unwrap_or_else(|| panic!("{name} is measured"))
    }

    #[test]
    fn the_whole_seat_reads_the_last_row_and_sums_hunger_over_the_run() {
        let (rows, records) = a_run();
        let measures = compute(&rows, &records, &[]);
        let last = rows.last().unwrap();
        assert_eq!(
            value(&measures, M_POPULATION_WORKING),
            f64::from(last.population_working)
        );
        assert_eq!(value(&measures, M_HUNGER_DEATHS_TOTAL), 2.0);
        assert_eq!(value(&measures, M_COMMANDS_FAILED_TOTAL), 1.0);
        assert_eq!(
            value(&measures, &format!("{M_INTENSIFICATION_PREFIX}corral")),
            0.25
        );
        assert_eq!(
            value(&measures, &format!("{M_VICTORY_PREFIX}survive")),
            f64::from(0.1f32),
            "an f32 row value is widened, not re-rounded"
        );
        assert_eq!(
            value(&measures, &format!("{M_DEATHS_PREFIX}{DEATH_CAUSE_HUNGER}")),
            0.0,
            "no death on the last tick reads as zero, not as absent"
        );
    }

    #[test]
    fn a_specialist_is_measured_on_acceptance_liveness_and_churn() {
        let (rows, records) = a_run();
        let measures = compute(&rows, &records, &[]);
        let food = |name: &str| value(&measures, &format!("{M_SPECIALIST_PREFIX}{FOOD}.{name}"));
        let land = |name: &str| value(&measures, &format!("{M_SPECIALIST_PREFIX}{LAND}.{name}"));
        assert_eq!(food(M_ACCEPTED), 3.0);
        assert_eq!(food(&format!("{M_REJECTED_PREFIX}over_budget")), 1.0);
        assert_eq!(food(M_ACCEPTANCE_RATE), 0.75);
        assert_eq!(food(M_LIVENESS), LIVE, "accepted in both windows");
        // First window: forage + hunt = 2 intents; second: forage = 1. Mean 1.5.
        assert_eq!(food(M_INTENT_CHURN), 1.5);
        assert_eq!(land(M_ACCEPTED), 1.0);
        assert_eq!(land(&format!("{M_REJECTED_PREFIX}conflict")), 2.0);
        assert_eq!(land(M_LIVENESS), NOT_LIVE, "the second window is empty");
        assert_eq!(land(M_INTENT_CHURN), 0.5);
        // Neither Food rule the slice counts fired: the bare fixture intents are not `food:*`.
        assert_eq!(value(&measures, M_UPGRADES_DECLARED), 0.0);
        assert_eq!(value(&measures, M_SPLITS), 0.0);
        let (rows, mut records) = a_run();
        records.push(decision(
            FIRST_TICK + 1,
            FOOD,
            "food:upgrade:7001",
            Outcome::Accepted,
        ));
        records.push(decision(
            FIRST_TICK + 2,
            FOOD,
            "food:upgrade:7001",
            rejected("conflict"),
        ));
        records.push(decision(
            FIRST_TICK + 2,
            FOOD,
            "food:split:7001",
            Outcome::Accepted,
        ));
        let with_firings = compute(&rows, &records, &[]);
        assert_eq!(
            value(&with_firings, M_UPGRADES_DECLARED),
            1.0,
            "accepted firings only"
        );
        assert_eq!(value(&with_firings, M_SPLITS), 1.0);
        // Four accepted with bare intents: forage, hunt, cultivate, forage.
        assert_eq!(value(&measures, &format!("{M_INTENT_PREFIX}forage")), 0.5);
        assert_eq!(value(&measures, &format!("{M_INTENT_PREFIX}hunt")), 0.25);
        assert_eq!(
            value(&measures, &format!("{M_INTENT_PREFIX}cultivate")),
            0.25
        );
    }

    #[test]
    fn the_link_counts_observed_lost_and_command_reconnects() {
        let (rows, records) = a_run();
        let measures = compute(&rows, &records, &[]);
        assert_eq!(value(&measures, M_TURNS_OBSERVED), rows.len() as f64);
        assert_eq!(
            value(&measures, M_TURNS_LOST),
            1.0,
            "the last tick had no ready"
        );
        assert_eq!(
            value(&measures, M_RECONNECTS),
            1.0,
            "a stream reopen is not a reconnect"
        );
    }

    #[test]
    fn the_orchestrator_rows_are_null_without_plan_records() {
        let (rows, records) = a_run();
        let measures = compute(&rows, &records, &[]);
        assert_eq!(measures.get(M_STANCE_SWITCHES), Some(&None));
        assert_eq!(measures.get(M_ALARM_LATENCY), Some(&None));
    }

    #[test]
    fn the_orchestrator_rows_read_switches_and_alarm_latency_from_plans() {
        let (rows, mut records) = a_run();
        let plan = |tick: u64, stance: &str, food_budget: f32| {
            DecisionRecord::Plan(PlanRecord {
                tick,
                stance: stance.to_owned(),
                since_tick: tick,
                budgets: BTreeMap::from([(FOOD.to_owned(), food_budget)]),
                priorities: BTreeMap::new(),
                triggers: Vec::new(),
                goals: BTreeMap::new(),
                source: "rules".to_owned(),
                reason: String::new(),
            })
        };
        records.push(plan(FIRST_TICK, "settle", 1.0));
        records.push(DecisionRecord::Alarm(AlarmRecord {
            tick: FIRST_TICK + 2,
            specialist: FOOD.to_owned(),
            alarm: "hunger".to_owned(),
        }));
        records.push(plan(FIRST_TICK + 3, "settle", 1.0)); // same budgets: not a response
        records.push(plan(FIRST_TICK + 5, "roam", 2.0)); // a switch, and the response
        let measures = compute(&rows, &records, &[]);
        let turns = rows.len() as f64;
        assert_eq!(
            value(&measures, M_STANCE_SWITCHES),
            STANCE_SWITCH_PER_TURNS / turns
        );
        assert_eq!(value(&measures, M_ALARM_LATENCY), 3.0);
    }

    fn llm_row(tick: u64, outcome: &str, latency: Option<f32>) -> DecisionRecord {
        DecisionRecord::Llm(LlmRecord {
            tick,
            adopted_tick: Some(tick),
            model: "m".to_owned(),
            outcome: outcome.to_owned(),
            latency_seconds: latency,
            error: None,
            prompt: String::new(),
            raw: None,
            attack_band: None,
            army_wanted: None,
            after_win: None,
            engage: None,
            stance: None,
            clamped: Vec::new(),
            reason: String::new(),
        })
    }

    #[test]
    fn the_llm_rows_count_asks_outcomes_and_latency_and_are_null_without_records() {
        let (rows, mut records) = a_run();
        let measures = compute(&rows, &records, &[]);
        assert_eq!(measures.get(M_LLM_ASKS), Some(&None));
        assert_eq!(measures.get(M_LLM_LATENCY_MEAN), Some(&None));
        records.extend([
            llm_row(1, OUTCOME_ADOPTED, Some(4.0)),
            llm_row(5, OUTCOME_FALLBACK, None),
            llm_row(5, OUTCOME_LATE, Some(8.0)),
            llm_row(9, OUTCOME_REPLAY_MISS, None),
        ]);
        let measures = compute(&rows, &records, &[]);
        assert_eq!(
            value(&measures, M_LLM_ASKS),
            3.0,
            "a late row is not an ask"
        );
        assert_eq!(value(&measures, M_LLM_ADOPTED), 1.0);
        assert_eq!(value(&measures, M_LLM_LATE), 1.0);
        assert_eq!(value(&measures, M_LLM_FALLBACKS), 1.0);
        assert_eq!(value(&measures, M_LLM_REPLAY_MISSES), 1.0);
        assert_eq!(value(&measures, M_LLM_LATENCY_MEAN), 6.0);
        assert_eq!(value(&measures, M_LLM_LATENCY_MAX), 8.0);
        assert_eq!(value(&measures, M_LLM_STANCE_SWITCHES), 0.0);
    }

    #[test]
    fn an_empty_scoreboard_measures_only_the_totals_and_the_link() {
        let measures = compute(&[], &[], &[]);
        assert_eq!(value(&measures, M_HUNGER_DEATHS_TOTAL), 0.0);
        assert_eq!(value(&measures, M_TURNS_OBSERVED), 0.0);
        assert!(!measures.contains_key(M_POPULATION_WORKING));
    }
}
