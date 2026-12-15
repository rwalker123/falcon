//! **`sim_ai llm-digest` and `sim_ai llm-check`** — the feasibility harness for a local model as
//! the orchestrator (`orchestrator/llm.rs`). Neither is on any decision path.
//!
//! `llm-digest` replays a recorded seat ([`crate::import_record::replay_record`]) and, for chosen
//! ticks × profiles, writes the situation report a model would read, plus the plan `ConstantStance`
//! would have adopted so a runner can compare the model's with it. `llm-check` parses a model's
//! reply with the Rust type, so the parse is never re-implemented in the runner.
//!
//! **Alarms are derived offline for `food_short` only** (the `Food` specialist's own rule, run on
//! the view). `land_short` needs the seat's memory of past turns and is not derived here.

use std::collections::BTreeSet;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use clap::Parser;
use serde::Serialize;
use tracing::{info, warn};

use crate::import_record::{replay_record, ImportError};
use crate::orchestrator::llm::{
    digest, fallback_plan, llm_plan_schema_text, parse_reply, LlmPlan, SYSTEM_PROMPT,
};
use crate::orchestrator::{Alarm, Plan};
use crate::profile::{AiProfile, AiProfiles, ProfileError, WEIGHT_FOOD_SECURITY};
use crate::specialists::food::Food;
use crate::specialists::{SpecialistId, SPECIALIST_FOOD, SPECIALIST_LAND};
use crate::view::SeatView;

/// `--ticks` value meaning "pick them" ([`auto_ticks`]).
const TICKS_AUTO: &str = "auto";
/// The early tick `auto` always includes: the opening, once the first frames have settled.
const AUTO_EARLY_TICK: u64 = 2;
/// `auto` looks for the first food alarm from this tick on (earlier ticks are the opening).
const AUTO_ALARM_FROM_TICK: u64 = 3;
const PLAN_REASON_STANDING: &str = "standing plan: the personality's default (constant stance)";
const PLAN_REASON_SHIFTED_SUFFIX: &str = "; budget shifted toward food for the food alarm";
const DIGESTS_DIR: &str = "digests";
const SCHEMA_FILE: &str = "schema.json";
const SYSTEM_PROMPT_FILE: &str = "system_prompt.txt";
const INDEX_FILE: &str = "index.json";

#[derive(Parser, Debug)]
#[command(
    name = "sim_ai llm-digest",
    about = "Write situation digests from a recorded game, for the LLM orchestrator probe."
)]
pub struct DigestArgs {
    /// The server's record directory (`SIM_RECORD_DIR`).
    #[arg(long)]
    pub record: PathBuf,
    /// The seat to report on.
    #[arg(long)]
    pub seat: u32,
    /// Profile ids, comma separated (default: every profile in the file).
    #[arg(long, value_delimiter = ',')]
    pub profiles: Vec<String>,
    /// Ticks, comma separated, or `auto`.
    #[arg(long, default_value = TICKS_AUTO)]
    pub ticks: String,
    /// The directory to write.
    #[arg(long)]
    pub out: PathBuf,
    /// A profiles file replacing the embedded one whole, as the player's `--profiles`.
    #[arg(long)]
    pub profiles_file: Option<PathBuf>,
    /// Write every digest with no plan in force (`NO_PLAN_YET`), so the model plans from the
    /// situation and the personality alone rather than being shown the fallback's plan.
    #[arg(long)]
    pub no_current_plan: bool,
}

#[derive(Parser, Debug)]
#[command(
    name = "sim_ai llm-check",
    about = "Parse and check a model's reply file; prints one JSON line."
)]
pub struct CheckArgs {
    /// A file holding the model's `message.content`.
    pub reply_file: PathBuf,
}

#[derive(Debug, thiserror::Error)]
pub enum DigestError {
    #[error(transparent)]
    Import(#[from] ImportError),
    #[error(transparent)]
    Profile(#[from] ProfileError),
    #[error("io at {path}: {source}")]
    Io {
        path: String,
        #[source]
        source: io::Error,
    },
    #[error("--ticks: {0:?} is not `auto` or a comma-separated list of ticks")]
    BadTicks(String),
    #[error("the record holds no frames to report on")]
    NoTicks,
}

fn io_at(path: &Path, source: io::Error) -> DigestError {
    DigestError::Io {
        path: path.display().to_string(),
        source,
    }
}

/// The plan, as an index row carries it.
#[derive(Debug, Serialize)]
struct FallbackRow {
    stance: String,
    food_share: f32,
    land_share: f32,
    food_priority: f32,
    land_priority: f32,
    net_income_goal: f32,
    runway_goal: f32,
    ground_rung: String,
}

impl FallbackRow {
    fn of(plan: &Plan) -> Self {
        let goals = plan.food_goals();
        Self {
            stance: plan.stance.as_str().to_owned(),
            food_share: plan.worker_share(SPECIALIST_FOOD),
            land_share: plan.worker_share(SPECIALIST_LAND),
            food_priority: plan.priority(SPECIALIST_FOOD),
            land_priority: plan.priority(SPECIALIST_LAND),
            net_income_goal: goals.map_or(0.0, |g| g.net_income_per_turn),
            runway_goal: goals.map_or(0.0, |g| g.runway_turns),
            ground_rung: goals.map_or_else(String::new, |g| g.ground_rung.as_str().to_owned()),
        }
    }
}

#[derive(Debug, Serialize)]
struct IndexRow {
    tick: u64,
    profile: String,
    file: String,
    alarms: Vec<String>,
    fallback: FallbackRow,
}

/// The `Food` specialist's alarm rule, run on `view` for `profile` (`Food::alarm`).
fn food_alarm(view: &SeatView, seat: u32, profile: &AiProfile) -> Option<Alarm> {
    Food::new(seat, profile.food, profile.weight(WEIGHT_FOOD_SECURITY)).alarm(view)
}

/// **The ticks `auto` picks**: the early tick, the middle tick, the last tick, and the first tick
/// at or after [`AUTO_ALARM_FROM_TICK`] at which `first_alarm` says a food alarm fires — only those
/// that the record holds.
fn auto_ticks(seen: &[u64], first_alarm: Option<u64>) -> Vec<u64> {
    let mut picked: BTreeSet<u64> = BTreeSet::new();
    if seen.contains(&AUTO_EARLY_TICK) {
        picked.insert(AUTO_EARLY_TICK);
    }
    if let Some(middle) = seen.get(seen.len() / 2) {
        picked.insert(*middle);
    }
    if let Some(last) = seen.last() {
        picked.insert(*last);
    }
    picked.extend(first_alarm);
    picked.into_iter().collect()
}

fn parse_ticks(text: &str) -> Result<Vec<u64>, DigestError> {
    text.split(',')
        .map(|part| {
            part.trim()
                .parse()
                .map_err(|_| DigestError::BadTicks(text.to_owned()))
        })
        .collect()
}

pub fn run_digest(args: DigestArgs) -> Result<(), DigestError> {
    let profiles = match &args.profiles_file {
        Some(path) => AiProfiles::load(path)?,
        None => AiProfiles::builtin(),
    };
    let ids: Vec<String> = if args.profiles.is_empty() {
        profiles.profiles.keys().cloned().collect()
    } else {
        args.profiles.clone()
    };
    let chosen: Vec<(&String, &AiProfile)> = ids
        .iter()
        .map(|id| profiles.profile(id).map(|profile| (id, profile)))
        .collect::<Result<_, _>>()?;

    // Pass one (auto only): which ticks exist, and when a food alarm first fires.
    let selected: Vec<u64> = if args.ticks == TICKS_AUTO {
        let mut seen = Vec::new();
        let mut first_alarm = None;
        replay_record(&args.record, args.seat, |view| {
            seen.push(view.tick());
            if first_alarm.is_none()
                && view.tick() >= AUTO_ALARM_FROM_TICK
                && chosen
                    .iter()
                    .any(|(_, profile)| food_alarm(view, args.seat, profile).is_some())
            {
                first_alarm = Some(view.tick());
            }
        })?;
        if seen.is_empty() {
            return Err(DigestError::NoTicks);
        }
        auto_ticks(&seen, first_alarm)
    } else {
        parse_ticks(&args.ticks)?
    };

    // Pass two: keep the views at the selected ticks only.
    let mut kept: Vec<(u64, SeatView)> = Vec::new();
    replay_record(&args.record, args.seat, |view| {
        if selected.contains(&view.tick()) {
            kept.push((
                view.tick(),
                SeatView {
                    snapshot: view.snapshot.clone(),
                    last_acted_tick: None,
                },
            ));
        }
    })?;
    for tick in &selected {
        if !kept.iter().any(|(held, _)| held == tick) {
            warn!(tick, "the record has no such tick; skipped");
        }
    }

    let digests = args.out.join(DIGESTS_DIR);
    fs::create_dir_all(&digests).map_err(|e| io_at(&digests, e))?;
    let enabled: [SpecialistId; 2] = [SPECIALIST_FOOD, SPECIALIST_LAND];
    let mut index = Vec::new();
    for (tick, view) in &kept {
        for (id, profile) in &chosen {
            let alarms: Vec<Alarm> = food_alarm(view, args.seat, profile).into_iter().collect();
            let plan = fallback_plan(
                profile,
                &enabled,
                *tick,
                &alarms,
                profiles.tuning.alarm_budget_shift,
            );
            let mut reason = PLAN_REASON_STANDING.to_owned();
            if !alarms.is_empty() {
                reason.push_str(PLAN_REASON_SHIFTED_SUFFIX);
            }
            let text = digest(
                view,
                args.seat,
                id,
                profile,
                (!args.no_current_plan).then_some((&plan, reason.as_str())),
                &alarms,
            );
            let file = format!("t{tick}_{id}.txt");
            let path = digests.join(&file);
            fs::write(&path, text).map_err(|e| io_at(&path, e))?;
            info!(file = %path.display(), alarms = alarms.len(), "digest written");
            index.push(IndexRow {
                tick: *tick,
                profile: (*id).clone(),
                file: format!("{DIGESTS_DIR}/{file}"),
                alarms: alarms.iter().map(|a| a.kind.as_str().to_owned()).collect(),
                fallback: FallbackRow::of(&plan),
            });
        }
    }
    let write = |name: &str, body: String| {
        let path = args.out.join(name);
        fs::write(&path, body).map_err(|e| io_at(&path, e))
    };
    write(SCHEMA_FILE, llm_plan_schema_text() + "\n")?;
    write(SYSTEM_PROMPT_FILE, SYSTEM_PROMPT.to_owned() + "\n")?;
    write(
        INDEX_FILE,
        serde_json::to_string_pretty(&index).expect("the index serialises") + "\n",
    )?;
    Ok(())
}

/// What `llm-check` prints.
#[derive(Debug, Serialize)]
struct CheckReport {
    parsed: bool,
    error: String,
    violations: Vec<String>,
    plan: Option<LlmPlan>,
}

fn check_text(text: &str) -> CheckReport {
    match parse_reply(text) {
        Ok(plan) => CheckReport {
            parsed: true,
            error: String::new(),
            violations: plan.violations(),
            plan: Some(plan),
        },
        Err(err) => CheckReport {
            parsed: false,
            error: err.to_string(),
            violations: Vec::new(),
            plan: None,
        },
    }
}

/// A reporter: exits 0 whatever the reply holds. An unreadable file is reported as unparsed.
pub fn run_check(args: CheckArgs) -> Result<(), DigestError> {
    let report = match fs::read_to_string(&args.reply_file) {
        Ok(text) => check_text(&text),
        Err(err) => CheckReport {
            parsed: false,
            error: format!("cannot read {}: {err}", args.reply_file.display()),
            violations: Vec::new(),
            plan: None,
        },
    };
    println!(
        "{}",
        serde_json::to_string(&report).expect("the report serialises")
    );
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn auto_picks_early_middle_last_and_the_alarm_tick() {
        let seen: Vec<u64> = (0..=10).collect();
        assert_eq!(auto_ticks(&seen, Some(4)), vec![2, 4, 5, 10]);
        assert_eq!(auto_ticks(&seen, None), vec![2, 5, 10]);
        assert_eq!(auto_ticks(&[5], None), vec![5]);
        assert!(auto_ticks(&[], None).is_empty());
    }

    #[test]
    fn ticks_parse_or_name_the_bad_list() {
        assert_eq!(parse_ticks("2, 9").unwrap(), vec![2, 9]);
        assert!(parse_ticks("2,x").is_err());
    }

    #[test]
    fn the_checker_reports_a_parse_failure_and_a_clean_plan() {
        let bad = check_text("nope");
        assert!(!bad.parsed && !bad.error.is_empty() && bad.plan.is_none());
        let good = check_text(
            r#"{"stance":"expand","food":{"worker_share":0.5,"priority":1},"land":{"worker_share":0.5,"priority":1},"food_goals":{"net_income_per_turn":1,"runway_turns":10,"ground_rung":"tended"},"reason":"Spread out."}"#,
        );
        assert!(good.parsed && good.violations.is_empty());
    }
}
