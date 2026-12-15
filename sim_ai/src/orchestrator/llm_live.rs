//! **`LlmOrchestrator`** — a local model sets the stance scores, the two budgets and the food
//! goals (`docs/plan_ai_driver.md` §3, §9; `docs/plan_ai_opponents.md` §5). It implements
//! [`Orchestrator`], so nothing below the plan changes when the model does.
//!
//! It wraps a [`RulesOrchestrator`], which supplies everything the model does not: the plan a failed
//! or late reply falls back to, the alarm shift, the base a model's numbers are written over, and
//! the outfit resolution (**always delegated unchanged** — the model never sees a loadout).
//!
//! **When it asks**: on the first `plan` after a start or a rewind; every `goal_cadence_turns`
//! after the last ask; and on a *rising edge* — an alarm kind this tick that the previous `plan`
//! call did not carry. A persistent alarm is not a reason to ask: it re-plans the plan in force
//! with the alarm shift (`llm_alarm`), as `RulesOrchestrator` treats its own base plan.
//!
//! **How it asks**: a worker thread owns the HTTP call; `plan` sends the ask and waits
//! `tuning.llm.reply_wait_seconds`. A reply in time is evaluated and adopted. Otherwise the
//! rules' plan is adopted (`llm_fallback`) and the ask stays pending: a later `plan` collects the
//! reply when it lands and adopts it then (`late`), or drops it if a newer ask superseded it.
//!
//! **A model's numbers are clamped, never trusted**: every value to its range, the two shares
//! renormalised to sum to one, and the stance changes only past the profile's `commitment`
//! margin. `--llm-replay` feeds the very same evaluation from a previous run's `llm` records, so
//! a deterministic world replays the run exactly with no network.

use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;
use std::sync::mpsc::{self, Receiver, Sender};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use serde_json::{json, Value};
use tracing::{info, warn};

use super::llm::{
    band_reports, default_llm_stance, digest, llm_plan_schema_text, parse_reply, LlmPlan,
    LlmStance, PlanShown, StanceScores, INCOME_GOAL_MAX, INCOME_GOAL_MIN, PRIORITY_MAX,
    PRIORITY_MIN, REASON_MAX_CHARS, RUNWAY_GOAL_MAX, RUNWAY_GOAL_MIN, SHARE_MAX, SHARE_MIN,
    STANCE_SCORE_MAX, STANCE_SCORE_MIN, SYSTEM_PROMPT,
};
use super::rules::RulesOrchestrator;
use super::{
    Alarm, FoodGoals, Goals, Orchestrator, Outfit, Plan, SOURCE_LLM, SOURCE_LLM_ALARM,
    SOURCE_LLM_FALLBACK,
};
use crate::bench::measures::{read_jsonl, MeasureError};
use crate::board::Entry;
use crate::instruments::decisions::{
    DecisionRecord, LlmRecord, StanceScoresRecord, DECISIONS_FILE,
};
use crate::profile::{AiProfile, LlmTuning};
use crate::specialists::{SPECIALIST_FOOD, SPECIALIST_LAND};
use crate::view::{SeatMemory, SeatView};
use sim_runtime::{BandLoadoutWindowState, PopulationCohortState};

/// An `llm` record's outcome tokens.
pub const OUTCOME_ADOPTED: &str = "adopted";
pub const OUTCOME_LATE: &str = "late";
pub const OUTCOME_FALLBACK: &str = "fallback";
pub const OUTCOME_SUPERSEDED: &str = "superseded";
pub const OUTCOME_REPLAY_MISS: &str = "replay_miss";

/// An `llm` record's error kinds, written `<kind>: <detail>`.
pub const ERROR_TIMEOUT: &str = "timeout";
pub const ERROR_HTTP: &str = "http";
pub const ERROR_PARSE: &str = "parse";
pub const ERROR_REPLAY: &str = "replay";
const ERROR_SEPARATOR: &str = ": ";

/// What a plan's reason starts with when the model wrote it.
const REASON_PREFIX: &str = "llm: ";
/// The Ollama chat endpoint, appended to `tuning.llm.endpoint`.
const CHAT_PATH: &str = "/api/chat";
/// The name of the worker thread.
const WORKER_THREAD_NAME: &str = "llm-orchestrator";
/// Two shares whose sum is within this of one were not renormalised in any way worth recording.
const SHARE_SUM_EPSILON: f32 = 1e-4;

// =================================================================================================
// The worker: one thread, one HTTP call at a time
// =================================================================================================

struct Ask {
    id: u64,
    tick: u64,
    system: String,
    user: String,
}

/// What came back for ask `id`, `raw` the model's `message.content` or `<kind>: <detail>`.
#[derive(Debug, Clone)]
struct Reply {
    id: u64,
    tick: u64,
    raw: Result<String, String>,
    latency: Option<f32>,
}

/// The `/api/chat` request body.
fn request_body(tuning: &LlmTuning, schema: &Value, system: &str, user: &str) -> Value {
    json!({
        "model": tuning.model,
        "messages": [
            {"role": "system", "content": system},
            {"role": "user", "content": user},
        ],
        "format": schema,
        "stream": false,
        "think": false,
        "keep_alive": tuning.keep_alive,
        "options": {
            "temperature": tuning.temperature,
            "seed": tuning.seed,
            "num_ctx": tuning.num_ctx,
        },
    })
}

fn http_error(detail: impl std::fmt::Display) -> String {
    format!("{ERROR_HTTP}{ERROR_SEPARATOR}{detail}")
}

/// POST `body` and read `message.content` from the reply.
fn post_chat(agent: &ureq::Agent, url: &str, body: &Value) -> Result<String, String> {
    let mut response = agent.post(url).send_json(body).map_err(http_error)?;
    let value: Value = response.body_mut().read_json().map_err(http_error)?;
    value
        .pointer("/message/content")
        .and_then(Value::as_str)
        .map(str::to_owned)
        .ok_or_else(|| http_error("the reply has no message.content"))
}

struct Worker {
    asks: Sender<Ask>,
    replies: Receiver<Reply>,
    _thread: JoinHandle<()>,
}

impl Worker {
    fn spawn(tuning: LlmTuning, schema: Value) -> std::io::Result<Self> {
        let (ask_tx, ask_rx) = mpsc::channel::<Ask>();
        let (reply_tx, reply_rx) = mpsc::channel::<Reply>();
        let thread = std::thread::Builder::new()
            .name(WORKER_THREAD_NAME.to_owned())
            .spawn(move || {
                let config = ureq::Agent::config_builder()
                    .timeout_global(Some(Duration::from_secs_f32(
                        tuning.request_timeout_seconds,
                    )))
                    .proxy(None)
                    .build();
                let agent = ureq::Agent::new_with_config(config);
                let url = format!("{}{CHAT_PATH}", tuning.endpoint.trim_end_matches('/'));
                for ask in ask_rx {
                    let started = Instant::now();
                    let body = request_body(&tuning, &schema, &ask.system, &ask.user);
                    let raw = post_chat(&agent, &url, &body);
                    let reply = Reply {
                        id: ask.id,
                        tick: ask.tick,
                        raw,
                        latency: Some(started.elapsed().as_secs_f32()),
                    };
                    if reply_tx.send(reply).is_err() {
                        break;
                    }
                }
            })?;
        Ok(Self {
            asks: ask_tx,
            replies: reply_rx,
            _thread: thread,
        })
    }

    /// The reply to ask `id` if it lands within `wait`, and every other reply that arrived
    /// meanwhile (those of older asks).
    fn wait_for(&self, id: u64, wait: Duration) -> (Option<Reply>, Vec<Reply>) {
        let deadline = Instant::now() + wait;
        let mut stale = Vec::new();
        loop {
            let left = deadline.saturating_duration_since(Instant::now());
            match self.replies.recv_timeout(left) {
                Ok(reply) if reply.id == id => return (Some(reply), stale),
                Ok(reply) => stale.push(reply),
                Err(_) => return (None, stale),
            }
        }
    }
}

// =================================================================================================
// Where replies come from: the network, or a previous run's records
// =================================================================================================

struct Live {
    tuning: LlmTuning,
    schema: Value,
    worker: Option<Worker>,
}

impl Live {
    /// Send ask `id` (spawning the worker on first use, and again if it has stopped) and wait.
    fn fetch(&mut self, ask: Ask, wait: Duration) -> (Answer, Vec<Reply>) {
        let (id, tick) = (ask.id, ask.tick);
        let mut ask = Some(ask);
        for _attempt in 0..2 {
            if self.worker.is_none() {
                match Worker::spawn(self.tuning.clone(), self.schema.clone()) {
                    Ok(worker) => self.worker = Some(worker),
                    Err(err) => return (answer_error(id, tick, http_error(err)), Vec::new()),
                }
            }
            let worker = self.worker.as_ref().expect("spawned above");
            match worker.asks.send(ask.take().expect("sent once per attempt")) {
                Ok(()) => {
                    let (reply, stale) = worker.wait_for(id, wait);
                    return (reply.map_or(Answer::TimedOut, Answer::Reply), stale);
                }
                Err(mpsc::SendError(returned)) => {
                    // The thread is gone; start a fresh one for this ask.
                    ask = Some(returned);
                    self.worker = None;
                }
            }
        }
        (
            answer_error(id, tick, http_error("the worker thread stopped")),
            Vec::new(),
        )
    }

    /// Replies that landed since the last call.
    fn ready(&mut self) -> Vec<Reply> {
        self.worker
            .as_ref()
            .map(|worker| worker.replies.try_iter().collect())
            .unwrap_or_default()
    }
}

fn answer_error(id: u64, tick: u64, error: String) -> Answer {
    Answer::Reply(Reply {
        id,
        tick,
        raw: Err(error),
        latency: None,
    })
}

/// A late reply as an earlier run recorded it.
#[derive(Debug, Clone)]
struct LateReply {
    adopted_tick: u64,
    raw: String,
    latency: Option<f32>,
}

/// What an earlier run's `llm` records say about one ask.
#[derive(Debug, Clone)]
struct Recorded {
    first: LlmRecord,
    late: Option<LateReply>,
}

struct Replay {
    /// Every ask tick, in file order, with what became of it.
    asks: BTreeMap<u64, Recorded>,
    /// The recorded late reply for the pending ask: `(ask id, ask tick, reply)`.
    pending_late: Option<(u64, u64, LateReply)>,
}

impl Replay {
    fn new(records: Vec<LlmRecord>) -> Self {
        let mut asks: BTreeMap<u64, Recorded> = BTreeMap::new();
        for record in records {
            match asks.get_mut(&record.tick) {
                None => {
                    asks.insert(
                        record.tick,
                        Recorded {
                            first: record,
                            late: None,
                        },
                    );
                }
                Some(entry) => {
                    if entry.late.is_none() && record.outcome == OUTCOME_LATE {
                        if let (Some(adopted_tick), Some(raw)) =
                            (record.adopted_tick, record.raw.clone())
                        {
                            entry.late = Some(LateReply {
                                adopted_tick,
                                raw,
                                latency: record.latency_seconds,
                            });
                        }
                    }
                }
            }
        }
        Self {
            asks,
            pending_late: None,
        }
    }

    fn load(path: &Path) -> Result<Self, MeasureError> {
        let records: Vec<DecisionRecord> = read_jsonl(path)?;
        Ok(Self::new(
            records
                .into_iter()
                .filter_map(|record| match record {
                    DecisionRecord::Llm(llm) => Some(llm),
                    _ => None,
                })
                .collect(),
        ))
    }

    fn fetch(&mut self, id: u64, tick: u64) -> Answer {
        self.pending_late = None;
        let Some(recorded) = self.asks.get(&tick) else {
            return Answer::Miss;
        };
        let first = &recorded.first;
        if first.outcome == OUTCOME_REPLAY_MISS {
            return Answer::Miss;
        }
        match (&first.raw, &first.error) {
            (Some(raw), _) => Answer::Reply(Reply {
                id,
                tick,
                raw: Ok(raw.clone()),
                latency: first.latency_seconds,
            }),
            (None, Some(error)) if error.starts_with(ERROR_TIMEOUT) => {
                if let Some(late) = &recorded.late {
                    self.pending_late = Some((id, tick, late.clone()));
                }
                Answer::TimedOut
            }
            (None, error) => answer_error(
                id,
                tick,
                error
                    .clone()
                    .unwrap_or_else(|| http_error("no reply recorded")),
            ),
        }
    }

    /// The recorded late reply, once its adoption tick has come.
    fn ready(&mut self, tick: u64) -> Vec<Reply> {
        match self.pending_late.take() {
            Some((id, asked, late)) if late.adopted_tick <= tick => vec![Reply {
                id,
                tick: asked,
                raw: Ok(late.raw),
                latency: late.latency,
            }],
            other => {
                self.pending_late = other;
                Vec::new()
            }
        }
    }
}

enum Source {
    Live(Box<Live>),
    Replay(Replay),
}

/// What asking produced.
enum Answer {
    /// A reply (or an immediate failure) within the wait.
    Reply(Reply),
    /// Nothing within the wait; the ask stays pending.
    TimedOut,
    /// Replay only: the earlier run never asked at this tick.
    Miss,
}

// =================================================================================================
// Evaluating a reply
// =================================================================================================

/// A reply that parsed, clamped, and written over the profile's base plan.
struct Evaluated {
    /// The plan with no alarm shift.
    plan: Plan,
    scores: StanceScores,
    clamped: Vec<String>,
    /// The model's stance after the commitment margin.
    stance: LlmStance,
}

/// `value` clamped to `min..=max`, naming it in `clamped` when it moved. A non-finite value is
/// pulled to `min`.
fn clamp_value(name: &str, value: f32, min: f32, max: f32, clamped: &mut Vec<String>) -> f32 {
    let bounded = if value.is_finite() {
        value.clamp(min, max)
    } else {
        min
    };
    if bounded != value {
        clamped.push(format!("{name} {value} -> {bounded}"));
    }
    bounded
}

/// The stance a model's scores move the seat to, from the stance `current` in force: the best
/// score wins (a tie keeps `current`), but only when it beats `current`'s by `commitment` — the
/// profile's switch margin (`plan_ai_driver.md` §3).
pub fn stance_with_margin(scores: &StanceScores, current: LlmStance, commitment: f32) -> LlmStance {
    let mut best = current;
    for candidate in [LlmStance::Expand, LlmStance::Consolidate, LlmStance::Seek] {
        if scores.of(candidate) > scores.of(best) {
            best = candidate;
        }
    }
    if scores.of(best) >= scores.of(current) + commitment {
        best
    } else {
        current
    }
}

/// The plan a `reply` makes over `base` (the profile's plan, no alarm shift), the stance chosen
/// with the commitment margin from `current`. Returns the plan, the clamped scores, what was
/// clamped and the model's stance after the margin.
fn plan_from_reply(
    reply: &LlmPlan,
    mut base: Plan,
    current: LlmStance,
    commitment: f32,
) -> (Plan, StanceScores, Vec<String>, LlmStance) {
    let mut clamped = Vec::new();
    let scores = StanceScores {
        expand: clamp_value(
            "stance_scores.expand",
            reply.stance_scores.expand,
            STANCE_SCORE_MIN,
            STANCE_SCORE_MAX,
            &mut clamped,
        ),
        consolidate: clamp_value(
            "stance_scores.consolidate",
            reply.stance_scores.consolidate,
            STANCE_SCORE_MIN,
            STANCE_SCORE_MAX,
            &mut clamped,
        ),
        seek: clamp_value(
            "stance_scores.seek",
            reply.stance_scores.seek,
            STANCE_SCORE_MIN,
            STANCE_SCORE_MAX,
            &mut clamped,
        ),
    };
    let food_share = clamp_value(
        "food.worker_share",
        reply.food.worker_share,
        SHARE_MIN,
        SHARE_MAX,
        &mut clamped,
    );
    let land_share = clamp_value(
        "land.worker_share",
        reply.land.worker_share,
        SHARE_MIN,
        SHARE_MAX,
        &mut clamped,
    );
    let food_priority = clamp_value(
        "food.priority",
        reply.food.priority,
        PRIORITY_MIN,
        PRIORITY_MAX,
        &mut clamped,
    );
    let land_priority = clamp_value(
        "land.priority",
        reply.land.priority,
        PRIORITY_MIN,
        PRIORITY_MAX,
        &mut clamped,
    );
    let income = clamp_value(
        "food_goals.net_income_per_turn",
        reply.food_goals.net_income_per_turn,
        INCOME_GOAL_MIN,
        INCOME_GOAL_MAX,
        &mut clamped,
    );
    let runway = clamp_value(
        "food_goals.runway_turns",
        reply.food_goals.runway_turns,
        RUNWAY_GOAL_MIN,
        RUNWAY_GOAL_MAX,
        &mut clamped,
    );

    let food_funded = base.budgets.contains_key(SPECIALIST_FOOD);
    let land_funded = base.budgets.contains_key(SPECIALIST_LAND);
    // A specialist off the roster has no budget to set; the other takes the whole share. Both
    // shares zero leaves the base plan's own split.
    let shares = match (food_funded, land_funded) {
        (true, true) => {
            let sum = food_share + land_share;
            if sum > 0.0 {
                if (sum - SHARE_MAX).abs() > SHARE_SUM_EPSILON {
                    clamped.push(format!("worker shares {sum} renormalised to {SHARE_MAX}"));
                }
                Some((food_share / sum, land_share / sum))
            } else {
                None
            }
        }
        (true, false) => Some((SHARE_MAX, SHARE_MIN)),
        (false, true) => Some((SHARE_MIN, SHARE_MAX)),
        (false, false) => None,
    };
    if let Some((food, land)) = shares {
        for (id, share) in [(SPECIALIST_FOOD, food), (SPECIALIST_LAND, land)] {
            if let Some(budget) = base.budgets.get_mut(id) {
                budget.worker_share = share;
            }
        }
    }
    for (id, priority) in [
        (SPECIALIST_FOOD, food_priority),
        (SPECIALIST_LAND, land_priority),
    ] {
        if base.priorities.contains_key(id) {
            base.priorities.insert(id, priority);
        }
    }
    if food_funded {
        base.goals.insert(
            SPECIALIST_FOOD,
            Goals::Food(FoodGoals {
                net_income_per_turn: income,
                runway_turns: runway,
                ground_rung: reply.food_goals.ground_rung,
            }),
        );
    }
    let stance = stance_with_margin(&scores, current, commitment);
    let said: String = reply.reason.chars().take(REASON_MAX_CHARS).collect();
    if said.chars().count() < reply.reason.chars().count() {
        clamped.push(format!("reason cut to {REASON_MAX_CHARS} characters"));
    }
    base.reason = format!("{REASON_PREFIX}{said}");
    base.source = SOURCE_LLM;
    (base, scores, clamped, stance)
}

fn scores_record(scores: &StanceScores) -> StanceScoresRecord {
    StanceScoresRecord {
        expand: scores.expand,
        consolidate: scores.consolidate,
        seek: scores.seek,
    }
}

// =================================================================================================
// The orchestrator
// =================================================================================================

pub struct LlmOrchestrator {
    constant: RulesOrchestrator,
    faction: u32,
    profile_id: String,
    model: String,
    reply_wait: Duration,
    source: Source,
    /// The plan in force *before* any alarm shift — what a re-plan on an alarm starts from.
    base: Option<Plan>,
    /// The model's stance in force (`expand` / `consolidate` / `seek`, its own scoring model —
    /// distinct from the plan's `stances`, the rules' purposes).
    stance_held: Option<LlmStance>,
    /// The turn the stance in force was taken up — what the model is shown beside it.
    stance_since: Option<u64>,
    last_ask_tick: Option<u64>,
    /// The alarm kinds the previous `plan` call carried, for the rising edge.
    previous_alarms: BTreeSet<&'static str>,
    /// The id of the ask whose reply is still wanted.
    pending: Option<u64>,
    /// Asks not yet answered or dropped: id → (tick asked, the prompt), for the record.
    inflight: BTreeMap<u64, (u64, String)>,
    next_id: u64,
    records: Vec<DecisionRecord>,
}

impl LlmOrchestrator {
    /// An orchestrator asking the model at `tuning.endpoint`, or — with `replay` — answering from
    /// a previous run's `decisions.jsonl` with no network.
    pub fn new(
        constant: RulesOrchestrator,
        faction: u32,
        profile_id: &str,
        tuning: &LlmTuning,
        replay: Option<&Path>,
    ) -> Result<Self, MeasureError> {
        let source = match replay {
            Some(path) => Source::Replay(Replay::load(path)?),
            None => Source::Live(Box::new(Live {
                tuning: tuning.clone(),
                schema: serde_json::from_str(&llm_plan_schema_text())
                    .expect("the reply schema is JSON"),
                worker: None,
            })),
        };
        Ok(Self::with_source(
            constant, faction, profile_id, tuning, source,
        ))
    }

    fn with_source(
        constant: RulesOrchestrator,
        faction: u32,
        profile_id: &str,
        tuning: &LlmTuning,
        source: Source,
    ) -> Self {
        Self {
            constant,
            faction,
            profile_id: profile_id.to_owned(),
            model: tuning.model.clone(),
            reply_wait: Duration::from_secs_f32(tuning.reply_wait_seconds),
            source,
            base: None,
            stance_held: None,
            stance_since: None,
            last_ask_tick: None,
            previous_alarms: BTreeSet::new(),
            pending: None,
            inflight: BTreeMap::new(),
            next_id: 0,
            records: Vec::new(),
        }
    }

    /// The stance in force: the model's last, or the profile's default before any plan.
    fn stance_in_force(&self, profile: &AiProfile) -> LlmStance {
        self.stance_held
            .unwrap_or_else(|| default_llm_stance(profile))
    }

    fn record_base(&self, tick: u64, outcome: &str, prompt: String) -> LlmRecord {
        LlmRecord {
            tick,
            adopted_tick: None,
            model: self.model.clone(),
            outcome: outcome.to_owned(),
            latency_seconds: None,
            error: None,
            prompt,
            raw: None,
            stance_scores: None,
            stance: None,
            clamped: Vec::new(),
            reason: String::new(),
        }
    }

    /// Parse and evaluate `raw`; `Err` is a `parse: …` error.
    fn evaluate(&self, raw: &str, profile: &AiProfile, tick: u64) -> Result<Evaluated, String> {
        let reply =
            parse_reply(raw).map_err(|err| format!("{ERROR_PARSE}{ERROR_SEPARATOR}{err}"))?;
        let base = self.constant.base_standing_plan(profile, tick);
        let (plan, scores, clamped, stance) = plan_from_reply(
            &reply,
            base,
            self.stance_in_force(profile),
            profile.commitment,
        );
        Ok(Evaluated {
            plan,
            scores,
            clamped,
            stance,
        })
    }

    /// The rules' plan, adopted because `why` kept the model's from arriving. **It keeps the
    /// stance in force**: a model that switched stance through the commitment margin is not
    /// switched back by a missed reply, which would be churn the margin exists to prevent.
    fn fallback_base(&self, profile: &AiProfile, tick: u64, why: &str) -> Plan {
        let mut plan = self.constant.base_standing_plan(profile, tick);
        plan.reason = format!("llm fallback ({why}): {}", plan.reason);
        plan.source = SOURCE_LLM_FALLBACK;
        plan
    }

    /// Adopt `plan` as the plan in force, with `alarms` answered by the budget shift. Returns the
    /// plan to hand the brain.
    fn adopt(&mut self, plan: Plan, stance: LlmStance, alarms: &[Alarm]) -> Plan {
        if self.base.is_none() || self.stance_held != Some(stance) {
            self.stance_since = Some(plan.since_turn);
        }
        self.stance_held = Some(stance);
        self.base = Some(plan.clone());
        self.shifted(plan, alarms)
    }

    /// `plan` with `alarms` answered; an `llm` plan becomes `llm_alarm`.
    fn shifted(&self, mut plan: Plan, alarms: &[Alarm]) -> Plan {
        if self.constant.shift_for_alarms(&mut plan, alarms) && plan.source == SOURCE_LLM {
            plan.source = SOURCE_LLM_ALARM;
        }
        plan
    }

    fn superseded(&mut self, reply: Reply) {
        let (tick, prompt) = self
            .inflight
            .remove(&reply.id)
            .unwrap_or((reply.tick, String::new()));
        let mut record = self.record_base(tick, OUTCOME_SUPERSEDED, prompt);
        record.latency_seconds = reply.latency;
        match reply.raw {
            Ok(raw) => record.raw = Some(raw),
            Err(error) => record.error = Some(error),
        }
        self.records.push(DecisionRecord::Llm(record));
    }

    /// A reply for the pending ask that landed after its turn: adopt it, or note why not.
    fn on_late(
        &mut self,
        reply: Reply,
        profile: &AiProfile,
        tick: u64,
        alarms: &[Alarm],
    ) -> Option<Plan> {
        if self.pending != Some(reply.id) {
            self.superseded(reply);
            return None;
        }
        self.pending = None;
        let (asked, prompt) = self
            .inflight
            .remove(&reply.id)
            .unwrap_or((reply.tick, String::new()));
        let mut record = self.record_base(asked, OUTCOME_FALLBACK, prompt);
        record.latency_seconds = reply.latency;
        let raw = match reply.raw {
            Ok(raw) => raw,
            Err(error) => {
                record.error = Some(error);
                self.records.push(DecisionRecord::Llm(record));
                return None;
            }
        };
        record.raw = Some(raw.clone());
        match self.evaluate(&raw, profile, tick) {
            Err(error) => {
                record.error = Some(error);
                self.records.push(DecisionRecord::Llm(record));
                None
            }
            Ok(evaluated) => {
                record.outcome = OUTCOME_LATE.to_owned();
                record.adopted_tick = Some(tick);
                record.stance_scores = Some(scores_record(&evaluated.scores));
                record.stance = Some(evaluated.stance.as_str().to_owned());
                record.clamped = evaluated.clamped;
                record.reason = evaluated.plan.reason.clone();
                self.records.push(DecisionRecord::Llm(record));
                Some(self.adopt(evaluated.plan, evaluated.stance, alarms))
            }
        }
    }

    /// Ask the model at `tick` and adopt what that gives: its plan, or the rules' own.
    fn ask(
        &mut self,
        view: &SeatView,
        memory: &SeatMemory,
        profile: &AiProfile,
        alarms: &[Alarm],
        tick: u64,
    ) -> Plan {
        let bands = band_reports(view, memory, self.faction, profile);
        // Only the stance in force is shown, never the numbers: shown the whole plan, a model
        // copies it, and the stance is the one part of the plan a model should weigh keeping.
        let shown = match (&self.base, self.stance_since) {
            (Some(_), Some(since)) => PlanShown::Stance {
                stance: self.stance_in_force(profile),
                since,
            },
            _ => PlanShown::Nothing,
        };
        let prompt = digest(
            view,
            self.faction,
            &self.profile_id,
            profile,
            shown,
            alarms,
            &bands,
        );
        self.last_ask_tick = Some(tick);
        self.next_id += 1;
        let id = self.next_id;
        // A new ask supersedes the pending one: its reply, if it ever lands, is dropped.
        self.pending = Some(id);
        self.inflight.insert(id, (tick, prompt.clone()));
        info!(tick, id, model = %self.model, "asking the model for a plan");

        let (answer, stale) = match &mut self.source {
            Source::Live(live) => live.fetch(
                Ask {
                    id,
                    tick,
                    system: SYSTEM_PROMPT.to_owned(),
                    user: prompt.clone(),
                },
                self.reply_wait,
            ),
            Source::Replay(replay) => (replay.fetch(id, tick), Vec::new()),
        };
        for reply in stale {
            self.superseded(reply);
        }

        let mut record = self.record_base(tick, OUTCOME_FALLBACK, prompt);
        record.adopted_tick = Some(tick);
        let mut stance = self.stance_in_force(profile);
        let plan = match answer {
            Answer::Reply(reply) => {
                self.pending = None;
                self.inflight.remove(&id);
                record.latency_seconds = reply.latency;
                match reply.raw {
                    Ok(raw) => {
                        record.raw = Some(raw.clone());
                        match self.evaluate(&raw, profile, tick) {
                            Ok(evaluated) => {
                                record.outcome = OUTCOME_ADOPTED.to_owned();
                                record.stance_scores = Some(scores_record(&evaluated.scores));
                                record.stance = Some(evaluated.stance.as_str().to_owned());
                                record.clamped = evaluated.clamped;
                                record.reason = evaluated.plan.reason.clone();
                                stance = evaluated.stance;
                                evaluated.plan
                            }
                            Err(error) => self.failed(&mut record, error, profile, tick),
                        }
                    }
                    Err(error) => self.failed(&mut record, error, profile, tick),
                }
            }
            Answer::TimedOut => {
                let error = format!(
                    "{ERROR_TIMEOUT}{ERROR_SEPARATOR}no reply within {} s",
                    self.reply_wait.as_secs_f32()
                );
                warn!(tick, %error, "the model was too slow; playing the rules' plan");
                self.failed(&mut record, error, profile, tick)
            }
            Answer::Miss => {
                self.pending = None;
                self.inflight.remove(&id);
                record.outcome = OUTCOME_REPLAY_MISS.to_owned();
                let error =
                    format!("{ERROR_REPLAY}{ERROR_SEPARATOR}no record asked at tick {tick}");
                self.failed(&mut record, error, profile, tick)
            }
        };
        self.records.push(DecisionRecord::Llm(record));
        self.adopt(plan, stance, alarms)
    }

    /// Fill `record` for a failed ask and return the rules' plan to adopt instead.
    fn failed(
        &self,
        record: &mut LlmRecord,
        error: String,
        profile: &AiProfile,
        tick: u64,
    ) -> Plan {
        let plan = self.fallback_base(profile, tick, &error);
        record.error = Some(error);
        record.reason = plan.reason.clone();
        record.stance = Some(self.stance_in_force(profile).as_str().to_owned());
        plan
    }
}

impl Orchestrator for LlmOrchestrator {
    fn plan(
        &mut self,
        view: &SeatView,
        memory: &SeatMemory,
        profile: &AiProfile,
        alarms: &[Alarm],
    ) -> Option<Plan> {
        let tick = view.tick();
        self.constant.sense(view, profile, tick);
        let kinds: BTreeSet<&'static str> =
            alarms.iter().map(|alarm| alarm.kind.as_str()).collect();
        let rising = kinds.difference(&self.previous_alarms).next().is_some();
        self.previous_alarms = kinds;

        let mut adopted = None;
        let ready = match &mut self.source {
            Source::Live(live) => live.ready(),
            Source::Replay(replay) => replay.ready(tick),
        };
        for reply in ready {
            if let Some(plan) = self.on_late(reply, profile, tick, alarms) {
                adopted = Some(plan);
            }
        }

        let due = self.base.is_none()
            || self.last_ask_tick.is_none_or(|asked| {
                tick.saturating_sub(asked) >= self.constant.goal_cadence_turns()
            })
            || rising;
        if due {
            return Some(self.ask(view, memory, profile, alarms, tick));
        }
        if adopted.is_none() && !alarms.is_empty() {
            // A persistent alarm: the plan in force, answered again from its unshifted base.
            let mut base = self.base.clone()?;
            base.since_turn = tick;
            adopted = Some(self.shifted(base, alarms));
        }
        adopted
    }

    fn forget_after(&mut self, tick: u64) {
        self.base = None;
        self.stance_held = None;
        self.stance_since = None;
        self.constant.forget_after(tick);
        self.pending = None;
        self.last_ask_tick = None;
        self.previous_alarms.clear();
        if let Source::Replay(replay) = &mut self.source {
            replay.pending_late = None;
        }
    }

    fn drain_records(&mut self) -> Vec<DecisionRecord> {
        std::mem::take(&mut self.records)
    }

    fn outfit(
        &mut self,
        view: &SeatView,
        profile: &AiProfile,
        band: &PopulationCohortState,
        window: &BandLoadoutWindowState,
        demands: &[&Entry],
    ) -> Outfit {
        self.constant.outfit(view, profile, band, window, demands)
    }
}

/// The `decisions.jsonl` of a previous seat directory, as `--llm-replay` names it.
pub fn replay_file(seat_dir: &Path) -> std::path::PathBuf {
    seat_dir.join(DECISIONS_FILE)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::orchestrator::AlarmKind;
    use crate::profile::{builtin_tuning, AiProfiles};
    use crate::specialists::SpecialistId;
    use sim_runtime::WorldSnapshot;
    use std::io::{Read, Write};
    use std::net::TcpListener;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::Arc;

    const FACTION: u32 = 1;
    const ROSTER: [SpecialistId; 2] = [SPECIALIST_FOOD, SPECIALIST_LAND];
    const CADENCE: u64 = 8;
    /// A reply wait short enough that a test waits on it without noticing.
    const TEST_WAIT_SECONDS: f32 = 0.05;
    /// A server delay that outlasts [`TEST_WAIT_SECONDS`] by a margin.
    const SLOW: Duration = Duration::from_millis(250);
    /// How long a test sleeps for a slow reply to land.
    const LANDS_BY: Duration = Duration::from_millis(600);

    fn view_at(tick: u64) -> SeatView {
        let mut snapshot = WorldSnapshot::default();
        snapshot.header.tick = tick;
        SeatView {
            snapshot,
            last_acted_tick: None,
        }
    }

    fn forager() -> AiProfile {
        AiProfiles::builtin().profile("forager").unwrap().clone()
    }

    fn tuning() -> LlmTuning {
        let mut tuning = AiProfiles::builtin().tuning.llm.clone();
        tuning.reply_wait_seconds = TEST_WAIT_SECONDS;
        tuning
    }

    fn constant() -> RulesOrchestrator {
        RulesOrchestrator::new(FACTION, &ROSTER, CADENCE, builtin_tuning())
    }

    fn alarm(kind: AlarmKind, tick: u64) -> Alarm {
        Alarm {
            specialist: match kind {
                AlarmKind::FoodShort => SPECIALIST_FOOD,
                AlarmKind::LandShort => SPECIALIST_LAND,
            },
            kind,
            since_tick: tick,
        }
    }

    /// A reply text: scores, shares and the rest as given.
    fn reply_text(scores: [f32; 3], food_share: f32, land_share: f32) -> String {
        json!({
            "stance_scores": {"expand": scores[0], "consolidate": scores[1], "seek": scores[2]},
            "food": {"worker_share": food_share, "priority": 1.5},
            "land": {"worker_share": land_share, "priority": 0.5},
            "food_goals": {"net_income_per_turn": 2.0, "runway_turns": 15.0, "ground_rung": "tended"},
            "reason": "Food first.",
        })
        .to_string()
    }

    /// A model that likes consolidate (the forager's default stance) a little.
    fn calm_reply() -> String {
        reply_text([0.2, 0.7, 0.1], 0.6, 0.4)
    }

    fn recorded(tick: u64, raw: &str) -> LlmRecord {
        LlmRecord {
            tick,
            adopted_tick: Some(tick),
            model: "m".into(),
            outcome: OUTCOME_ADOPTED.into(),
            latency_seconds: Some(1.0),
            error: None,
            prompt: String::new(),
            raw: Some(raw.to_owned()),
            stance_scores: None,
            stance: None,
            clamped: Vec::new(),
            reason: String::new(),
        }
    }

    fn replaying(records: Vec<LlmRecord>) -> LlmOrchestrator {
        LlmOrchestrator::with_source(
            constant(),
            FACTION,
            "forager",
            &tuning(),
            Source::Replay(Replay::new(records)),
        )
    }

    fn plan_at(orchestrator: &mut LlmOrchestrator, tick: u64, alarms: &[Alarm]) -> Option<Plan> {
        orchestrator.plan(&view_at(tick), &SeatMemory::default(), &forager(), alarms)
    }

    fn llm_records(orchestrator: &mut LlmOrchestrator) -> Vec<LlmRecord> {
        orchestrator
            .drain_records()
            .into_iter()
            .filter_map(|record| match record {
                DecisionRecord::Llm(llm) => Some(llm),
                _ => None,
            })
            .collect()
    }

    fn parsed(text: &str) -> LlmPlan {
        parse_reply(text).unwrap()
    }

    #[test]
    fn values_are_clamped_and_the_shares_renormalised() {
        let profile = forager();
        let mut wild = parsed(&reply_text([1.4, -0.2, 0.3], 1.5, 0.5));
        wild.food.priority = 9.0;
        wild.food_goals.runway_turns = 0.0;
        wild.food_goals.net_income_per_turn = 99.0;
        let base = constant().base_standing_plan(&profile, 3);
        let (plan, scores, clamped, _) = plan_from_reply(&wild, base, LlmStance::Consolidate, 0.0);
        assert_eq!(scores.expand, STANCE_SCORE_MAX);
        assert_eq!(scores.consolidate, STANCE_SCORE_MIN);
        // 1.5 -> 1.0 then 1.0 : 0.5 renormalised.
        let food = plan.worker_share(SPECIALIST_FOOD);
        let land = plan.worker_share(SPECIALIST_LAND);
        assert!((food - 2.0 / 3.0).abs() < 1e-6 && (food + land - 1.0).abs() < 1e-6);
        assert_eq!(plan.priority(SPECIALIST_FOOD), PRIORITY_MAX);
        let goals = plan.food_goals().unwrap();
        assert_eq!(goals.runway_turns, RUNWAY_GOAL_MIN);
        assert_eq!(goals.net_income_per_turn, INCOME_GOAL_MAX);
        let said = clamped.join("\n");
        for name in [
            "stance_scores.expand",
            "stance_scores.consolidate",
            "food.worker_share",
            "food.priority",
            "runway_turns",
            "net_income_per_turn",
            "renormalised",
        ] {
            assert!(said.contains(name), "{name} missing from {said}");
        }
        // Both shares zero: the base plan's split stands.
        let zero = parsed(&reply_text([0.1, 0.8, 0.1], 0.0, 0.0));
        let base = constant().base_standing_plan(&profile, 3);
        let kept = base.worker_share(SPECIALIST_FOOD);
        let (plan, _, _, _) = plan_from_reply(&zero, base, LlmStance::Consolidate, 0.0);
        assert_eq!(plan.worker_share(SPECIALIST_FOOD), kept);
    }

    #[test]
    fn a_specialist_off_the_roster_leaves_the_other_the_whole_share() {
        let profile = forager();
        let solo = RulesOrchestrator::new(FACTION, &[SPECIALIST_LAND], CADENCE, builtin_tuning());
        let reply = parsed(&reply_text([0.1, 0.8, 0.1], 0.9, 0.1));
        let (plan, _, _, _) = plan_from_reply(
            &reply,
            solo.base_standing_plan(&profile, 1),
            LlmStance::Consolidate,
            0.0,
        );
        assert_eq!(plan.worker_share(SPECIALIST_LAND), 1.0);
        assert!(plan.food_goals().is_none(), "Food is off the roster");
    }

    #[test]
    fn the_stance_switches_only_past_the_commitment_margin() {
        let scores = StanceScores {
            expand: 0.8,
            consolidate: 0.5,
            seek: 0.1,
        };
        // 0.8 beats 0.5 by 0.3: a margin of 0.2 switches, 0.4 holds.
        assert_eq!(
            stance_with_margin(&scores, LlmStance::Consolidate, 0.2),
            LlmStance::Expand
        );
        assert_eq!(
            stance_with_margin(&scores, LlmStance::Consolidate, 0.4),
            LlmStance::Consolidate
        );
        // A tie keeps the current stance, margin or none.
        let tied = StanceScores {
            expand: 0.5,
            consolidate: 0.5,
            seek: 0.0,
        };
        assert_eq!(
            stance_with_margin(&tied, LlmStance::Consolidate, 0.0),
            LlmStance::Consolidate
        );
        assert_eq!(
            stance_with_margin(&tied, LlmStance::Expand, 0.0),
            LlmStance::Expand
        );
    }

    #[test]
    fn before_any_plan_the_profiles_default_is_the_stance_in_force() {
        // The forager is a consolidator. Expand outscoring it by less than its commitment holds.
        let profile = forager();
        assert!(profile.commitment > 0.0);
        let margin = profile.commitment;
        let just_under = 0.5 + margin * 0.5;
        let mut orchestrator = replaying(vec![recorded(
            1,
            &reply_text([just_under, 0.5, 0.0], 0.5, 0.5),
        )]);
        let plan = plan_at(&mut orchestrator, 1, &[]).unwrap();
        assert_eq!(orchestrator.stance_held, Some(LlmStance::Consolidate));
        assert_eq!(plan.source, SOURCE_LLM);
        assert!(plan.reason.starts_with(REASON_PREFIX));
        let over = 0.5 + margin * 2.0;
        let mut orchestrator = replaying(vec![recorded(
            1,
            &reply_text([over.min(1.0), 0.5 - margin, 0.0], 0.5, 0.5),
        )]);
        plan_at(&mut orchestrator, 1, &[]).unwrap();
        assert_eq!(orchestrator.stance_held, Some(LlmStance::Expand));
    }

    #[test]
    fn a_persistent_alarm_re_plans_with_the_shift_and_does_not_ask() {
        let mut orchestrator = replaying(vec![
            recorded(1, &calm_reply()),
            recorded(2, &calm_reply()),
            recorded(5, &calm_reply()),
        ]);
        let food_alarm = [alarm(AlarmKind::FoodShort, 2)];
        let first = plan_at(&mut orchestrator, 1, &[]).unwrap();
        // A new alarm kind: a rising edge, so the model is asked.
        let rising = plan_at(&mut orchestrator, 2, &food_alarm).unwrap();
        assert_eq!(
            llm_records(&mut orchestrator).len(),
            2,
            "first tick and the edge"
        );
        assert_eq!(rising.source, SOURCE_LLM_ALARM);
        // The same alarm again: no ask, the base re-answered.
        let again = plan_at(&mut orchestrator, 3, &food_alarm).unwrap();
        assert!(
            llm_records(&mut orchestrator).is_empty(),
            "a persistent alarm asks nothing"
        );
        assert_eq!(again.source, SOURCE_LLM_ALARM);
        assert!(
            again.worker_share(SPECIALIST_FOOD) > first.worker_share(SPECIALIST_FOOD),
            "the shift moved share to food"
        );
        assert!(again
            .reason
            .contains("food_short moved 0.25 of the budget to food"));
        // The alarm clears and nothing is asked or changed...
        assert!(plan_at(&mut orchestrator, 4, &[]).is_none());
        // ...and it rises again: asked again (tick 5 has a recording).
        plan_at(&mut orchestrator, 5, &food_alarm).unwrap();
        assert_eq!(llm_records(&mut orchestrator).len(), 1);
    }

    #[test]
    fn the_model_is_asked_on_its_cadence_and_not_between() {
        let mut orchestrator = replaying(vec![
            recorded(1, &calm_reply()),
            recorded(1 + CADENCE, &calm_reply()),
        ]);
        assert!(plan_at(&mut orchestrator, 1, &[]).is_some());
        for tick in 2..1 + CADENCE {
            assert!(
                plan_at(&mut orchestrator, tick, &[]).is_none(),
                "tick {tick}"
            );
        }
        assert!(plan_at(&mut orchestrator, 1 + CADENCE, &[]).is_some());
        let asked: Vec<u64> = llm_records(&mut orchestrator)
            .iter()
            .map(|r| r.tick)
            .collect();
        assert_eq!(asked, vec![1, 1 + CADENCE]);
    }

    #[test]
    fn a_reply_that_does_not_parse_plays_the_rules_plan() {
        let mut orchestrator = replaying(vec![recorded(1, "not json")]);
        let plan = plan_at(&mut orchestrator, 1, &[]).unwrap();
        assert_eq!(plan.source, SOURCE_LLM_FALLBACK);
        assert!(plan.reason.contains(ERROR_PARSE));
        let records = llm_records(&mut orchestrator);
        assert_eq!(records[0].outcome, OUTCOME_FALLBACK);
        assert!(records[0]
            .error
            .as_deref()
            .unwrap()
            .starts_with(ERROR_PARSE));
        assert_eq!(records[0].raw.as_deref(), Some("not json"));
    }

    /// The first ask shows no plan; every later ask shows the stance in force and the turn it
    /// was taken up, and never the plan's numbers.
    #[test]
    fn later_asks_show_the_stance_in_force_and_not_the_numbers() {
        let mut orchestrator = replaying(vec![
            recorded(1, &calm_reply()),
            recorded(1 + CADENCE, &calm_reply()),
        ]);
        plan_at(&mut orchestrator, 1, &[]).unwrap();
        plan_at(&mut orchestrator, 1 + CADENCE, &[]).unwrap();
        let prompts: Vec<String> = llm_records(&mut orchestrator)
            .into_iter()
            .map(|r| r.prompt)
            .collect();
        assert!(prompts[0].contains(super::super::llm::NO_PLAN_YET));
        assert!(
            prompts[1].contains("Stance in force: consolidate, held since turn 1."),
            "{}",
            prompts[1]
        );
        assert!(!prompts[1].contains("worker_share"));
    }

    /// A missed reply plays the rules' budgets and goals but not their stance: a stance the
    /// model moved through the commitment margin stays.
    #[test]
    fn a_fallback_keeps_the_stance_the_model_switched_to() {
        let profile = forager();
        let over = (0.5 + profile.commitment * 2.0).min(1.0);
        let mut orchestrator = replaying(vec![
            recorded(
                1,
                &reply_text([over, 0.5 - profile.commitment, 0.0], 0.5, 0.5),
            ),
            recorded(1 + CADENCE, "not json"),
        ]);
        plan_at(&mut orchestrator, 1, &[]).unwrap();
        assert_eq!(orchestrator.stance_held, Some(LlmStance::Expand));
        let fallback = plan_at(&mut orchestrator, 1 + CADENCE, &[]).unwrap();
        assert_eq!(fallback.source, SOURCE_LLM_FALLBACK);
        assert_eq!(orchestrator.stance_held, Some(LlmStance::Expand));
    }

    #[test]
    fn replay_gives_the_same_plan_for_the_same_raw_and_a_miss_for_no_record() {
        let raw = reply_text([0.1, 0.8, 0.1], 0.3, 0.7);
        let mut one = replaying(vec![recorded(1, &raw)]);
        let mut two = replaying(vec![recorded(1, &raw)]);
        let (a, b) = (
            plan_at(&mut one, 1, &[]).unwrap(),
            plan_at(&mut two, 1, &[]).unwrap(),
        );
        assert_eq!(a, b);
        assert!((a.worker_share(SPECIALIST_FOOD) - 0.3).abs() < 1e-6);
        let mut missing = replaying(Vec::new());
        let plan = plan_at(&mut missing, 1, &[]).unwrap();
        assert_eq!(plan.source, SOURCE_LLM_FALLBACK);
        assert_eq!(llm_records(&mut missing)[0].outcome, OUTCOME_REPLAY_MISS);
    }

    #[test]
    fn replay_adopts_a_late_reply_at_the_recorded_tick() {
        let mut timeout = recorded(1, "");
        timeout.raw = None;
        timeout.error = Some(format!("{ERROR_TIMEOUT}: no reply within 20 s"));
        timeout.outcome = OUTCOME_FALLBACK.into();
        let mut late = recorded(1, &calm_reply());
        late.outcome = OUTCOME_LATE.into();
        late.adopted_tick = Some(4);
        let mut orchestrator = replaying(vec![timeout, late]);
        let first = plan_at(&mut orchestrator, 1, &[]).unwrap();
        assert_eq!(first.source, SOURCE_LLM_FALLBACK);
        assert!(plan_at(&mut orchestrator, 2, &[]).is_none());
        assert!(plan_at(&mut orchestrator, 3, &[]).is_none());
        let adopted = plan_at(&mut orchestrator, 4, &[]).unwrap();
        assert_eq!(adopted.source, SOURCE_LLM);
        assert_eq!(adopted.since_turn, 4);
        let records = llm_records(&mut orchestrator);
        assert_eq!(records[1].outcome, OUTCOME_LATE);
        assert_eq!(records[1].tick, 1);
        assert_eq!(records[1].adopted_tick, Some(4));
    }

    #[test]
    fn forget_after_makes_the_next_plan_ask() {
        let mut orchestrator =
            replaying(vec![recorded(1, &calm_reply()), recorded(2, &calm_reply())]);
        plan_at(&mut orchestrator, 1, &[]).unwrap();
        assert!(plan_at(&mut orchestrator, 2, &[]).is_none());
        orchestrator.forget_after(0);
        assert!(plan_at(&mut orchestrator, 2, &[]).is_some());
    }

    #[test]
    fn the_base_plan_funds_the_worker_spenders_equally_under_the_rules_source() {
        let plan = constant().base_standing_plan(&forager(), 1);
        assert_eq!(
            plan.worker_share(SPECIALIST_FOOD),
            plan.worker_share(SPECIALIST_LAND)
        );
        assert_eq!(plan.source, super::super::SOURCE_RULES);
        assert_eq!(
            plan.priority(SPECIALIST_FOOD),
            plan.priority(SPECIALIST_LAND)
        );
    }

    /// A one-thread HTTP server on an ephemeral port answering the n-th request after
    /// `delays[n]` with `bodies[n]` as the model's `message.content`.
    fn serve(delays: Vec<Duration>, bodies: Vec<String>) -> String {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let endpoint = format!("http://{}", listener.local_addr().unwrap());
        let served = Arc::new(AtomicUsize::new(0));
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                let Ok(mut stream) = stream else { break };
                let index = served.fetch_add(1, Ordering::SeqCst);
                let delay = delays.get(index).copied().unwrap_or_default();
                let body = bodies.get(index).cloned().unwrap_or_default();
                std::thread::spawn(move || {
                    let mut seen = Vec::new();
                    let mut chunk = [0u8; 4096];
                    let (head_end, length) = loop {
                        let read = stream.read(&mut chunk).unwrap_or(0);
                        if read == 0 {
                            return;
                        }
                        seen.extend_from_slice(&chunk[..read]);
                        let text = String::from_utf8_lossy(&seen).to_string();
                        if let Some(end) = text.find("\r\n\r\n") {
                            let length = text[..end]
                                .lines()
                                .find_map(|line| {
                                    line.to_ascii_lowercase()
                                        .strip_prefix("content-length:")
                                        .map(|v| v.trim().parse::<usize>().unwrap_or(0))
                                })
                                .unwrap_or(0);
                            break (end + 4, length);
                        }
                    };
                    while seen.len() < head_end + length {
                        let read = stream.read(&mut chunk).unwrap_or(0);
                        if read == 0 {
                            return;
                        }
                        seen.extend_from_slice(&chunk[..read]);
                    }
                    std::thread::sleep(delay);
                    let payload =
                        json!({"message": {"role": "assistant", "content": body}}).to_string();
                    let _ = write!(
                        stream,
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{payload}",
                        payload.len()
                    );
                });
            }
        });
        endpoint
    }

    fn live(endpoint: String) -> LlmOrchestrator {
        let mut tuning = tuning();
        tuning.endpoint = endpoint;
        LlmOrchestrator::new(constant(), FACTION, "forager", &tuning, None).unwrap()
    }

    #[test]
    fn a_live_reply_in_time_is_adopted() {
        let mut tuning = tuning();
        tuning.reply_wait_seconds = 5.0;
        tuning.endpoint = serve(vec![Duration::ZERO], vec![calm_reply()]);
        let mut orchestrator =
            LlmOrchestrator::new(constant(), FACTION, "forager", &tuning, None).unwrap();
        let plan = plan_at(&mut orchestrator, 1, &[]).unwrap();
        assert_eq!(plan.source, SOURCE_LLM);
        let records = llm_records(&mut orchestrator);
        assert_eq!(records[0].outcome, OUTCOME_ADOPTED);
        assert!(records[0].latency_seconds.is_some());
        assert!(records[0].prompt.contains("WHO YOU ARE"));
    }

    #[test]
    fn a_slow_reply_falls_back_then_is_adopted_on_a_later_tick() {
        let mut orchestrator = live(serve(vec![SLOW], vec![calm_reply()]));
        let first = plan_at(&mut orchestrator, 1, &[]).unwrap();
        assert_eq!(first.source, SOURCE_LLM_FALLBACK);
        assert!(first.reason.contains(ERROR_TIMEOUT));
        std::thread::sleep(LANDS_BY);
        let adopted = plan_at(&mut orchestrator, 2, &[]).unwrap();
        assert_eq!(adopted.source, SOURCE_LLM);
        assert_eq!(adopted.since_turn, 2);
        let records = llm_records(&mut orchestrator);
        assert_eq!(records[0].outcome, OUTCOME_FALLBACK);
        assert!(records[0]
            .error
            .as_deref()
            .unwrap()
            .starts_with(ERROR_TIMEOUT));
        assert_eq!(records[1].outcome, OUTCOME_LATE);
        assert_eq!((records[1].tick, records[1].adopted_tick), (1, Some(2)));
    }

    #[test]
    fn a_reply_to_a_superseded_ask_is_recorded_and_dropped() {
        // The first reply lands only after a second ask has gone out behind it.
        let mut orchestrator = live(serve(
            vec![SLOW, Duration::ZERO],
            vec![calm_reply(), calm_reply()],
        ));
        plan_at(&mut orchestrator, 1, &[]).unwrap();
        // The cadence comes round: a second ask supersedes the first (its reply waits behind the
        // first on the one worker, so this one also times out).
        let second = plan_at(&mut orchestrator, 1 + CADENCE, &[]).unwrap();
        assert_eq!(second.source, SOURCE_LLM_FALLBACK);
        std::thread::sleep(LANDS_BY);
        let adopted = plan_at(&mut orchestrator, 2 + CADENCE, &[]).unwrap();
        assert_eq!(adopted.source, SOURCE_LLM);
        let outcomes: Vec<(u64, String)> = llm_records(&mut orchestrator)
            .into_iter()
            .map(|r| (r.tick, r.outcome))
            .collect();
        assert!(
            outcomes.contains(&(1, OUTCOME_SUPERSEDED.to_owned())),
            "{outcomes:?}"
        );
        assert!(
            outcomes.contains(&(1 + CADENCE, OUTCOME_LATE.to_owned())),
            "{outcomes:?}"
        );
    }

    #[test]
    fn an_unreachable_server_is_a_fallback_not_a_stall() {
        // A listener bound and dropped leaves a port nothing answers on.
        let endpoint = {
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            format!("http://{}", listener.local_addr().unwrap())
        };
        let mut orchestrator = live(endpoint);
        let plan = plan_at(&mut orchestrator, 1, &[]).unwrap();
        assert_eq!(plan.source, SOURCE_LLM_FALLBACK);
    }

    #[test]
    fn the_shipped_tuning_waits_less_than_a_decide_budget() {
        let shipped = &AiProfiles::builtin().tuning.llm;
        assert!(shipped.reply_wait_seconds < crate::profile::DECIDE_BUDGET.as_secs_f32());
    }

    #[test]
    fn the_request_names_the_model_the_schema_and_the_options() {
        let tuning = tuning();
        let schema: Value = serde_json::from_str(&llm_plan_schema_text()).unwrap();
        let body = request_body(&tuning, &schema, "sys", "usr");
        assert_eq!(body["model"], tuning.model.as_str());
        assert_eq!(body["stream"], false);
        assert_eq!(body["think"], false);
        assert_eq!(body["messages"][0]["role"], "system");
        assert_eq!(body["messages"][1]["content"], "usr");
        assert_eq!(body["options"]["seed"], tuning.seed);
        assert_eq!(body["options"]["num_ctx"], tuning.num_ctx);
        assert_eq!(body["format"]["additionalProperties"], false);
    }
}
