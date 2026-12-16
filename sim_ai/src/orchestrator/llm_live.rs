//! **`LlmOrchestrator`** — a local model is the people's goal layer: it judges whether to plan an
//! attack and on whom, how large an army to keep, and the food goals that serve its purposes
//! (`docs/plan_ai_driver.md` §3, §9; `docs/plan_ai_opponents.md` §4, §5). It implements
//! [`Orchestrator`], so nothing below the plan changes when the model does.
//!
//! It wraps a [`RulesOrchestrator`], which keeps every fact the model does not decide: the primary
//! stances and the triggers (the threat is read by the rules; the planned attack is the model's
//! intention, its lifecycle the rules'), the worker budgets and priorities, the alarm shift, the
//! plan a failed or late reply falls back to, and the outfit resolution (**always delegated
//! unchanged** — the model never sees a loadout).
//!
//! **When it asks**: on the first `plan` after a start or a rewind; every `goal_cadence_turns`
//! after the last ask; and on a *rising edge* — an alarm kind this tick that the previous `plan`
//! call did not carry, or the threat trigger newly holding. A persistent alarm is not a reason to
//! ask: it re-plans the plan in force with the alarm shift (`llm_alarm`). A trigger that starts or
//! clears *between* asks (a planned attack made or dropped, a threat gone quiet) re-plans the plan
//! in force with the model's choices over the new stances, so the people returns home when the
//! trigger clears.
//!
//! **How it asks**: a worker thread owns the HTTP call; `plan` sends the ask and waits
//! `tuning.llm.reply_wait_seconds`. A reply in time is evaluated and adopted. Otherwise the
//! rules' plan is adopted (`llm_fallback`) and the ask stays pending: a later `plan` collects the
//! reply when it lands and adopts it then (`late`), or drops it if a newer ask superseded it.
//!
//! **A model's word is validated, never trusted**: `attack_band` must be a target the people may
//! attack, `army_wanted` is held to what its bands can raise, and the food goals are clamped to
//! their ranges; each change is recorded on the `llm` row. `--llm-replay` feeds the very same
//! evaluation from a previous run's `llm` records, so a deterministic world replays the run
//! exactly with no network.

use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;
use std::sync::mpsc::{self, Receiver, Sender};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use serde_json::{json, Value};
use tracing::{info, warn};

use super::llm::{
    band_reports, digest, llm_plan_schema_text, parse_reply, LlmPlan, PlanShown, INCOME_GOAL_MAX,
    INCOME_GOAL_MIN, REASON_MAX_CHARS, RUNWAY_GOAL_MAX, RUNWAY_GOAL_MIN, SYSTEM_PROMPT,
};
use super::rules::{ModelChoice, RulesOrchestrator};
use super::{
    Alarm, FoodGoals, Orchestrator, Outfit, Plan, SOURCE_LLM, SOURCE_LLM_ALARM,
    SOURCE_LLM_FALLBACK, STANCE_TOKEN_JOINER,
};
use crate::bench::measures::{read_jsonl, MeasureError};
use crate::board::Entry;
use crate::instruments::decisions::{DecisionRecord, LlmRecord, DECISIONS_FILE};
use crate::profile::{AiProfile, LlmTuning};
use crate::specialists::targeting::Targeting;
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

/// A reply that parsed, was validated, and was written over the rules' plan.
struct Evaluated {
    /// The plan with no alarm shift.
    plan: Plan,
    /// What the model chose, as the plan holds it.
    choice: ModelChoice,
    /// The planned attack in force after the model's word (`0` for none).
    attack_band: u64,
    /// The army the plan's war goals want (`0` with none).
    army_wanted: u32,
    clamped: Vec<String>,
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

/// The model's food goals and army from `reply`, clamped: the goals to their ranges, the army to
/// the most the people's bands can raise (`capacity`).
fn choice_from_reply(
    reply: &LlmPlan,
    capacity: u32,
    clamped: &mut Vec<String>,
) -> (ModelChoice, String) {
    let income = clamp_value(
        "goals.net_income_per_turn",
        reply.goals.net_income_per_turn,
        INCOME_GOAL_MIN,
        INCOME_GOAL_MAX,
        clamped,
    );
    let runway = clamp_value(
        "goals.runway_turns",
        reply.goals.runway_turns,
        RUNWAY_GOAL_MIN,
        RUNWAY_GOAL_MAX,
        clamped,
    );
    let army_wanted = reply.army_wanted.min(capacity);
    if army_wanted != reply.army_wanted {
        clamped.push(format!(
            "army_wanted {} -> {army_wanted}: no more can be raised",
            reply.army_wanted
        ));
    }
    let said: String = reply.reason.chars().take(REASON_MAX_CHARS).collect();
    if said.chars().count() < reply.reason.chars().count() {
        clamped.push(format!("reason cut to {REASON_MAX_CHARS} characters"));
    }
    (
        ModelChoice {
            army_wanted: Some(army_wanted),
            after_win: reply.after_win,
            engage: reply.engage,
            food: Some(FoodGoals {
                net_income_per_turn: income,
                runway_turns: runway,
                ground_rung: reply.goals.ground_rung,
            }),
        },
        said,
    )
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
    /// What the model chose in the plan in force, `None` when the rules' own plan is (a fallback):
    /// what a re-plan on a trigger shift writes over the new stances.
    held: Option<ModelChoice>,
    /// The stances in force (their token) and the turn they were taken up — what the model is
    /// shown beside them.
    stance_held: Option<String>,
    stance_since: Option<u64>,
    /// Whether the threat trigger held at the previous `plan` call, for the rising edge.
    previous_threat: bool,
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
            constant: constant.with_model_attacks(),
            faction,
            profile_id: profile_id.to_owned(),
            model: tuning.model.clone(),
            reply_wait: Duration::from_secs_f32(tuning.reply_wait_seconds),
            source,
            base: None,
            held: None,
            stance_held: None,
            stance_since: None,
            previous_threat: false,
            last_ask_tick: None,
            previous_alarms: BTreeSet::new(),
            pending: None,
            inflight: BTreeMap::new(),
            next_id: 0,
            records: Vec::new(),
        }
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
            attack_band: None,
            army_wanted: None,
            after_win: None,
            engage: None,
            stance: None,
            clamped: Vec::new(),
            reason: String::new(),
        }
    }

    /// Parse and evaluate `raw` against the frame; `Err` is a `parse: …` error. A reply that
    /// parses sets, keeps or drops the planned attack (the only effect on the rules' state).
    fn evaluate(
        &mut self,
        raw: &str,
        view: &SeatView,
        profile: &AiProfile,
        tick: u64,
    ) -> Result<Evaluated, String> {
        let reply =
            parse_reply(raw).map_err(|err| format!("{ERROR_PARSE}{ERROR_SEPARATOR}{err}"))?;
        let mut clamped = Vec::new();
        self.constant
            .choose_attack(view, profile, tick, reply.attack_band, &mut clamped);
        let targeting = Targeting::new(
            self.faction,
            self.constant.military_state(profile, tick).targeting.levers,
            profile.modifiers.fight_odds,
        );
        let (choice, said) =
            choice_from_reply(&reply, targeting.total_capacity(view), &mut clamped);
        let mut plan = self.constant.plan_with(profile, tick, Some(&choice));
        plan.reason = format!("{REASON_PREFIX}{said}");
        plan.source = SOURCE_LLM;
        let attack_band = self
            .constant
            .military_state(profile, tick)
            .attack
            .map_or(0, |attack| attack.band);
        let army_wanted = plan.war_goals().map_or(0, |war| war.army_wanted);
        Ok(Evaluated {
            plan,
            choice,
            attack_band,
            army_wanted,
            clamped,
        })
    }

    /// The rules' plan, adopted because `why` kept the model's from arriving. **It keeps the
    /// active stances the rules compute and the planned attack already in force.**
    fn fallback_base(&self, profile: &AiProfile, tick: u64, why: &str) -> Plan {
        let style = self.held.map(ModelChoice::style_only);
        let mut plan = self.constant.plan_with(profile, tick, style.as_ref());
        plan.reason = format!("llm fallback ({why}): {}", plan.reason);
        plan.source = SOURCE_LLM_FALLBACK;
        plan
    }

    /// Note the stances `plan` holds: the turn they were taken up moves when the token does.
    fn note_stances(&mut self, plan: &Plan) {
        let token = plan.stance_token();
        if self.stance_held.as_deref() != Some(token.as_str()) {
            self.stance_since = Some(plan.since_turn);
            self.stance_held = Some(token);
        }
    }

    /// Adopt `plan` as the plan in force, with `alarms` answered by the budget shift, holding what
    /// the model `choice`d in it (`None` for the rules' own plan). Returns the plan to hand the
    /// brain.
    fn adopt(&mut self, plan: Plan, choice: Option<ModelChoice>, alarms: &[Alarm]) -> Plan {
        self.note_stances(&plan);
        self.held = choice;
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

    /// **The plan in force re-made over what the triggers call for now**, when a trigger started
    /// or cleared since it was made: the same choices, the new stances and war. `None` when the
    /// plan in force still fits.
    fn replanned_for_triggers(&self, profile: &AiProfile, tick: u64) -> Option<Plan> {
        let base = self.base.as_ref()?;
        if !self
            .constant
            .differs_from(base, profile, tick, self.held.as_ref())
        {
            return None;
        }
        let mut plan = self.constant.plan_with(profile, tick, self.held.as_ref());
        plan.reason = base.reason.clone();
        plan.source = base.source;
        Some(plan)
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
        view: &SeatView,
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
        match self.evaluate(&raw, view, profile, tick) {
            Err(error) => {
                record.error = Some(error);
                self.records.push(DecisionRecord::Llm(record));
                None
            }
            Ok(evaluated) => {
                record.outcome = OUTCOME_LATE.to_owned();
                record.adopted_tick = Some(tick);
                record.attack_band = Some(evaluated.attack_band);
                record.army_wanted = Some(evaluated.army_wanted);
                record.after_win = Some(evaluated.choice.after_win.as_str().to_owned());
                record.engage = Some(evaluated.choice.engage.as_str().to_owned());
                record.stance = Some(evaluated.plan.stance_token());
                record.clamped = evaluated.clamped;
                record.reason = evaluated.plan.reason.clone();
                self.records.push(DecisionRecord::Llm(record));
                Some(self.adopt(evaluated.plan, Some(evaluated.choice), alarms))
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
        // Only the stances in force are shown, never the numbers: shown the whole plan, a model
        // copies it.
        let shown = match (&self.base, &self.stance_held, self.stance_since) {
            (Some(_), Some(token), Some(since)) => PlanShown::Stance {
                stances: token.replace(STANCE_TOKEN_JOINER, " and "),
                since,
            },
            _ => PlanShown::Nothing,
        };
        let military = self.constant.military_state(profile, tick);
        let prompt = digest(
            view,
            self.faction,
            &self.profile_id,
            profile,
            shown,
            alarms,
            &bands,
            &military,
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
        let mut choice = None;
        let plan = match answer {
            Answer::Reply(reply) => {
                self.pending = None;
                self.inflight.remove(&id);
                record.latency_seconds = reply.latency;
                match reply.raw {
                    Ok(raw) => {
                        record.raw = Some(raw.clone());
                        match self.evaluate(&raw, view, profile, tick) {
                            Ok(evaluated) => {
                                record.outcome = OUTCOME_ADOPTED.to_owned();
                                record.attack_band = Some(evaluated.attack_band);
                                record.army_wanted = Some(evaluated.army_wanted);
                                record.after_win =
                                    Some(evaluated.choice.after_win.as_str().to_owned());
                                record.engage = Some(evaluated.choice.engage.as_str().to_owned());
                                record.stance = Some(evaluated.plan.stance_token());
                                record.clamped = evaluated.clamped;
                                record.reason = evaluated.plan.reason.clone();
                                choice = Some(evaluated.choice);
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
        // A fallback keeps how the model last said a war is fought.
        let choice = choice.or_else(|| self.held.map(ModelChoice::style_only));
        self.adopt(plan, choice, alarms)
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
        record.stance = Some(plan.stance_token());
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
        let threat = self.constant.threat_holds(tick);
        let threat_rising = threat && !self.previous_threat;
        self.previous_threat = threat;

        let mut adopted = None;
        let ready = match &mut self.source {
            Source::Live(live) => live.ready(),
            Source::Replay(replay) => replay.ready(tick),
        };
        for reply in ready {
            if let Some(plan) = self.on_late(reply, view, profile, tick, alarms) {
                adopted = Some(plan);
            }
        }

        let due = self.base.is_none()
            || self.last_ask_tick.is_none_or(|asked| {
                tick.saturating_sub(asked) >= self.constant.goal_cadence_turns()
            })
            || rising
            || threat_rising;
        if due {
            return Some(self.ask(view, memory, profile, alarms, tick));
        }
        if adopted.is_none() {
            // A trigger that started or cleared since the plan in force was made.
            if let Some(plan) = self.replanned_for_triggers(profile, tick) {
                self.note_stances(&plan);
                self.base = Some(plan.clone());
                adopted = Some(self.shifted(plan, alarms));
            }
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
        self.held = None;
        self.previous_threat = false;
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
    use crate::orchestrator::{Engage, VictoryOrder, WarAim, WarGoals};
    use crate::profile::{builtin_tuning, AiProfiles};
    use crate::specialists::{SpecialistId, SPECIALIST_FOOD, SPECIALIST_LAND};
    use crate::view::VISIBILITY_ACTIVE;
    use sim_runtime::{SightedArmyState, UnitState, WorldSnapshot};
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

    /// A reply text: the attack, the army and the food goals as given.
    fn reply_text(attack_band: u64, army_wanted: u32) -> String {
        json!({
            "attack_band": attack_band,
            "army_wanted": army_wanted,
            "after_win": "raid",
            "engage": "cautious",
            "goals": {"net_income_per_turn": 2.0, "runway_turns": 15.0, "ground_rung": "tended"},
            "reason": "Food first.",
        })
        .to_string()
    }

    /// A model with no war on its mind.
    fn calm_reply() -> String {
        reply_text(0, 0)
    }

    const OWN_BAND: u64 = 10;
    const RIVAL: u32 = 5;
    const RIVAL_BAND: u64 = 50;
    const RIVAL_PEOPLE: u32 = 20;
    const RASTER: u32 = 40;
    /// What one own band can raise.
    const CAPACITY: u32 = 10;

    fn rover() -> AiProfile {
        AiProfiles::builtin().profile("rover").unwrap().clone()
    }

    /// One own band, one rival band three tiles away, everything in sight.
    fn war_view(tick: u64) -> SeatView {
        let mut snapshot = WorldSnapshot::default();
        snapshot.header.tick = tick;
        snapshot.visibility_raster.width = RASTER;
        snapshot.visibility_raster.height = RASTER;
        snapshot.visibility_raster.samples = vec![VISIBILITY_ACTIVE; (RASTER * RASTER) as usize];
        snapshot.populations = vec![
            PopulationCohortState {
                band_id: OWN_BAND,
                faction: FACTION,
                size: 40,
                war_party_max: CAPACITY,
                ..Default::default()
            },
            PopulationCohortState {
                band_id: RIVAL_BAND,
                faction: RIVAL,
                current_x: 3,
                size: RIVAL_PEOPLE,
                ..Default::default()
            },
        ];
        SeatView {
            snapshot,
            last_acted_tick: None,
        }
    }

    fn without_rival(mut view: SeatView) -> SeatView {
        view.snapshot.populations.truncate(1);
        view
    }

    fn with_army_near(mut view: SeatView, warriors: u32) -> SeatView {
        view.snapshot.sighted_armies = vec![SightedArmyState {
            unit: 77,
            faction: RIVAL,
            size_low: warriors,
            size_high: warriors,
            x: 2,
            in_sight: true,
            ..Default::default()
        }];
        view
    }

    fn with_unit_away(mut view: SeatView) -> SeatView {
        view.snapshot.army = vec![UnitState {
            id: 5,
            kind: "war_party".to_owned(),
            warriors: 4,
            status: "marching".to_owned(),
            has_home_band: true,
            home_band: OWN_BAND,
            ..Default::default()
        }];
        view
    }

    fn rover_orchestrator(records: Vec<LlmRecord>) -> LlmOrchestrator {
        LlmOrchestrator::with_source(
            constant(),
            FACTION,
            "rover",
            &tuning(),
            Source::Replay(Replay::new(records)),
        )
    }

    fn plan_in(
        orchestrator: &mut LlmOrchestrator,
        view: &SeatView,
        profile: &AiProfile,
        alarms: &[Alarm],
    ) -> Option<Plan> {
        orchestrator.plan(view, &SeatMemory::default(), profile, alarms)
    }

    fn war_of(plan: &Plan) -> Option<WarGoals> {
        plan.war_goals()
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
            attack_band: None,
            army_wanted: None,
            after_win: None,
            engage: None,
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
    fn values_are_clamped_and_the_army_is_held_to_what_can_be_raised() {
        let profile = rover();
        let mut orchestrator = rover_orchestrator(Vec::new());
        let view = war_view(3);
        let mut wild = parsed(&reply_text(0, 99));
        wild.goals.runway_turns = 0.0;
        wild.goals.net_income_per_turn = 99.0;
        let raw = serde_json::to_string(&wild).unwrap();
        // A threat is in force, so an army is wanted at all.
        let view = with_army_near(view, 2);
        orchestrator.constant.sense(&view, &profile, 3);
        let evaluated = orchestrator.evaluate(&raw, &view, &profile, 3).unwrap();
        let goals = evaluated.plan.food_goals().unwrap();
        assert_eq!(goals.runway_turns, RUNWAY_GOAL_MIN);
        assert_eq!(goals.net_income_per_turn, INCOME_GOAL_MAX);
        assert_eq!(evaluated.army_wanted, CAPACITY);
        let said = evaluated.clamped.join("\n");
        for name in [
            "runway_turns",
            "net_income_per_turn",
            "army_wanted 99 -> 10",
        ] {
            assert!(said.contains(name), "{name} missing from {said}");
        }
    }

    /// A "break even" reply of 0 is held at the floor: `Food` normalises its income gap by the
    /// goal, and a goal of 0 scored every rule NaN (the war scenario's warband, t1).
    #[test]
    fn a_zero_income_goal_is_held_above_zero() {
        let profile = rover();
        let mut orchestrator = rover_orchestrator(Vec::new());
        let view = war_view(3);
        let mut reply = parsed(&reply_text(0, 0));
        reply.goals.net_income_per_turn = 0.0;
        let raw = serde_json::to_string(&reply).unwrap();
        orchestrator.constant.sense(&view, &profile, 3);
        let evaluated = orchestrator.evaluate(&raw, &view, &profile, 3).unwrap();
        let goals = evaluated.plan.food_goals().unwrap();
        assert_eq!(goals.net_income_per_turn, INCOME_GOAL_MIN);
        assert!(goals.net_income_per_turn > 0.0);
    }

    /// The warriors a fight with the rival band wants, as the target reading counts them.
    fn rival_fight(profile: &AiProfile) -> u32 {
        Targeting::new(
            FACTION,
            builtin_tuning().war(),
            profile.modifiers.fight_odds,
        )
        .army_wanted(RIVAL_PEOPLE)
    }

    #[test]
    fn a_planned_attack_is_the_models_choice_and_the_plan_goes_military_over_it() {
        let profile = rover();
        let view = war_view(1);
        let mut orchestrator = rover_orchestrator(vec![recorded(1, &reply_text(RIVAL_BAND, 0))]);
        let plan = plan_in(&mut orchestrator, &view, &profile, &[]).unwrap();
        assert_eq!(plan.source, SOURCE_LLM);
        assert_eq!(plan.stance_token(), "growth+military");
        assert_eq!(
            war_of(&plan),
            Some(WarGoals {
                // The model said 0: what a fight with that band wants stands.
                army_wanted: rival_fight(&profile),
                after_win: VictoryOrder::Raid,
                engage_armies: true,
                army_odds: profile.modifiers.fight_odds,
                aim: WarAim::Attack { band: RIVAL_BAND },
            })
        );
        let record = &llm_records(&mut orchestrator)[0];
        assert_eq!(record.attack_band, Some(RIVAL_BAND));
        assert_eq!(record.stance.as_deref(), Some("growth+military"));
        assert!(plan
            .triggers
            .iter()
            .any(|t| t.starts_with("planned attack")));
    }

    #[test]
    fn the_models_army_is_used_over_an_attack_and_never_under_the_floor() {
        let profile = rover();
        let floor = builtin_tuning().war().min_warriors_to_raid;
        let view = war_view(1);
        let mut one = rover_orchestrator(vec![recorded(1, &reply_text(RIVAL_BAND, CAPACITY))]);
        let plan = plan_in(&mut one, &view, &profile, &[]).unwrap();
        assert_eq!(war_of(&plan).unwrap().army_wanted, CAPACITY);
        // The model's 1 is under the floor of any war.
        let mut two = rover_orchestrator(vec![recorded(1, &reply_text(RIVAL_BAND, 1))]);
        let plan = plan_in(&mut two, &view, &profile, &[]).unwrap();
        assert_eq!(
            war_of(&plan).unwrap().army_wanted,
            floor.max(rival_fight(&profile))
        );
    }

    #[test]
    fn a_model_that_under_asks_is_raised_to_what_the_attack_wants() {
        let profile = rover();
        let wanted = rival_fight(&profile);
        let asked = wanted - 1;
        assert!(
            asked >= builtin_tuning().war().min_warriors_to_raid,
            "the ask is over the floor, so only the attack's own army can raise it"
        );
        let view = war_view(1);
        let mut orchestrator =
            rover_orchestrator(vec![recorded(1, &reply_text(RIVAL_BAND, asked))]);
        let plan = plan_in(&mut orchestrator, &view, &profile, &[]).unwrap();
        assert_eq!(war_of(&plan).unwrap().army_wanted, wanted);
    }

    #[test]
    fn a_threat_is_defended_against_whatever_the_model_says() {
        let profile = rover();
        let view = with_army_near(without_rival(war_view(1)), 4);
        let mut orchestrator = rover_orchestrator(vec![recorded(1, &calm_reply())]);
        let plan = plan_in(&mut orchestrator, &view, &profile, &[]).unwrap();
        let expected = Targeting::new(
            FACTION,
            builtin_tuning().war(),
            profile.modifiers.fight_odds,
        )
        .army_wanted_against_warriors(4);
        assert_eq!(
            war_of(&plan),
            Some(WarGoals {
                army_wanted: expected,
                after_win: VictoryOrder::Raid,
                engage_armies: true,
                army_odds: profile.modifiers.fight_odds,
                aim: WarAim::Defend,
            })
        );
        assert_eq!(plan.stance_token(), "growth+military");
    }

    #[test]
    fn an_attack_the_people_may_not_make_is_zero_and_recorded() {
        // Not a target in reach.
        let profile = rover();
        let view = war_view(1);
        let mut orchestrator = rover_orchestrator(vec![recorded(1, &reply_text(999, 6))]);
        let plan = plan_in(&mut orchestrator, &view, &profile, &[]).unwrap();
        assert!(war_of(&plan).is_none());
        let record = &llm_records(&mut orchestrator)[0];
        assert_eq!(record.attack_band, Some(0));
        assert!(record
            .clamped
            .join("\n")
            .contains("attack_band 999 -> 0: not a target"));
        // A people that does not raid.
        let forager = forager();
        let mut orchestrator = replaying(vec![recorded(1, &reply_text(RIVAL_BAND, 6))]);
        let plan = plan_in(&mut orchestrator, &view, &forager, &[]).unwrap();
        assert!(war_of(&plan).is_none());
        assert!(llm_records(&mut orchestrator)[0]
            .clamped
            .join("\n")
            .contains("does not raid"));
    }

    #[test]
    fn an_attack_is_ignored_while_the_rest_timer_runs() {
        let profile = rover();
        let rest = AiProfiles::builtin().tuning.attack_rest_turns;
        let mut orchestrator = rover_orchestrator(vec![
            recorded(1, &reply_text(RIVAL_BAND, 0)),
            recorded(1 + CADENCE, &reply_text(RIVAL_BAND, 0)),
        ]);
        plan_in(&mut orchestrator, &war_view(1), &profile, &[]).unwrap();
        // The target leaves: the attack is dropped at tick 2 and the rest begins.
        let gone = without_rival(war_view(2));
        let replanned = plan_in(&mut orchestrator, &gone, &profile, &[]).unwrap();
        assert!(war_of(&replanned).is_none());
        assert_eq!(
            replanned.stance_token(),
            "growth",
            "the people returns home"
        );
        // The rival is back at the next ask, still inside the rest.
        assert!(u64::from(rest) > CADENCE - 1);
        let plan = plan_in(&mut orchestrator, &war_view(1 + CADENCE), &profile, &[]).unwrap();
        assert!(war_of(&plan).is_none());
        let records = llm_records(&mut orchestrator);
        assert!(
            records[1].clamped.join("\n").contains("resting"),
            "{:?}",
            records[1].clamped
        );
    }

    #[test]
    fn the_attack_in_force_is_kept_while_a_unit_is_away_on_it() {
        let profile = rover();
        let mut orchestrator = rover_orchestrator(vec![
            recorded(1, &reply_text(RIVAL_BAND, 0)),
            recorded(1 + CADENCE, &reply_text(0, 0)),
        ]);
        plan_in(&mut orchestrator, &war_view(1), &profile, &[]).unwrap();
        // A unit goes: the attack is launched. At the next ask the model changes its mind.
        let away = with_unit_away(war_view(2));
        assert!(plan_in(&mut orchestrator, &away, &profile, &[]).is_none());
        let away = with_unit_away(war_view(1 + CADENCE));
        let plan = plan_in(&mut orchestrator, &away, &profile, &[]).unwrap();
        assert_eq!(
            war_of(&plan).map(|war| war.aim),
            Some(WarAim::Attack { band: RIVAL_BAND })
        );
        assert!(llm_records(&mut orchestrator)[1]
            .clamped
            .join("\n")
            .contains("a unit is away"));
    }

    #[test]
    fn a_trigger_that_clears_between_asks_sends_the_people_home() {
        let profile = rover();
        let clear = AiProfiles::builtin().tuning.threat_clear_turns;
        let mut orchestrator = rover_orchestrator(vec![recorded(1, &calm_reply())]);
        let threat = with_army_near(without_rival(war_view(1)), 4);
        let first = plan_in(&mut orchestrator, &threat, &profile, &[]).unwrap();
        assert_eq!(first.stance_token(), "growth+military");
        // Quiet turns, then the threat clears: re-planned with no ask.
        let quiet = clear as u64;
        for tick in 2..1 + quiet {
            assert!(
                plan_in(
                    &mut orchestrator,
                    &without_rival(war_view(tick)),
                    &profile,
                    &[]
                )
                .is_none(),
                "tick {tick}"
            );
        }
        let home = plan_in(
            &mut orchestrator,
            &without_rival(war_view(1 + quiet)),
            &profile,
            &[],
        )
        .unwrap();
        assert_eq!(home.stance_token(), "growth");
        assert!(war_of(&home).is_none());
        assert_eq!(home.source, SOURCE_LLM, "the model's choices stand");
        assert_eq!(llm_records(&mut orchestrator).len(), 1, "nothing was asked");
    }

    #[test]
    fn the_threat_rising_asks_the_model() {
        let profile = rover();
        let mut orchestrator =
            rover_orchestrator(vec![recorded(1, &calm_reply()), recorded(3, &calm_reply())]);
        plan_in(
            &mut orchestrator,
            &without_rival(war_view(1)),
            &profile,
            &[],
        )
        .unwrap();
        assert!(plan_in(
            &mut orchestrator,
            &without_rival(war_view(2)),
            &profile,
            &[]
        )
        .is_none());
        let threat = with_army_near(without_rival(war_view(3)), 4);
        let plan = plan_in(&mut orchestrator, &threat, &profile, &[]).unwrap();
        assert_eq!(plan.stance_token(), "growth+military");
        let asked: Vec<u64> = llm_records(&mut orchestrator)
            .iter()
            .map(|r| r.tick)
            .collect();
        assert_eq!(asked, vec![1, 3]);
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

    /// The first ask shows no plan; every later ask shows the stances in force and the turn they
    /// were taken up, and never the plan's numbers.
    #[test]
    fn later_asks_show_the_stances_in_force_and_not_the_numbers() {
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
            prompts[1].contains("Stances in force: growth, held since turn 1."),
            "{}",
            prompts[1]
        );
        assert!(prompts[1].contains("STANCES IN FORCE") && prompts[1].contains("MILITARY"));
        assert!(!prompts[1].contains("worker_share"));
    }

    /// A missed reply plays the rules' plan over the stances the rules compute and the attack
    /// already in force.
    #[test]
    fn a_fallback_keeps_the_stances_and_the_attack_in_force() {
        let profile = rover();
        let mut orchestrator = rover_orchestrator(vec![
            recorded(1, &reply_text(RIVAL_BAND, 0)),
            recorded(1 + CADENCE, "not json"),
        ]);
        plan_in(&mut orchestrator, &war_view(1), &profile, &[]).unwrap();
        let fallback = plan_in(&mut orchestrator, &war_view(1 + CADENCE), &profile, &[]).unwrap();
        assert_eq!(fallback.source, SOURCE_LLM_FALLBACK);
        assert_eq!(fallback.stance_token(), "growth+military");
        assert_eq!(
            war_of(&fallback).map(|war| war.aim),
            Some(WarAim::Attack { band: RIVAL_BAND })
        );
        assert_eq!(orchestrator.stance_held.as_deref(), Some("growth+military"));
    }

    #[test]
    fn the_models_order_after_a_win_and_engagement_reach_the_war_goals_and_survive_a_fallback() {
        let profile = rover();
        let said = json!({
            "attack_band": RIVAL_BAND,
            "army_wanted": CAPACITY,
            "after_win": "raze",
            "engage": "hold",
            "goals": {"net_income_per_turn": 2.0, "runway_turns": 15.0, "ground_rung": "tended"},
            "reason": "Burn them.",
        })
        .to_string();
        let mut orchestrator =
            rover_orchestrator(vec![recorded(1, &said), recorded(1 + CADENCE, "not json")]);
        let plan = plan_in(&mut orchestrator, &war_view(1), &profile, &[]).unwrap();
        let war = war_of(&plan).unwrap();
        assert_eq!(war.after_win, VictoryOrder::Raze);
        assert!(!war.engage_armies);
        let record = &llm_records(&mut orchestrator)[0];
        assert_eq!(record.after_win.as_deref(), Some("raze"));
        assert_eq!(record.engage.as_deref(), Some(Engage::Hold.as_str()));
        // A missed reply: the rules' army and food goals, the model's way of fighting.
        let fallback = plan_in(&mut orchestrator, &war_view(1 + CADENCE), &profile, &[]).unwrap();
        assert_eq!(fallback.source, SOURCE_LLM_FALLBACK);
        let war = war_of(&fallback).unwrap();
        assert_eq!(war.after_win, VictoryOrder::Raze);
        assert!(!war.engage_armies);
        assert_ne!(war.army_wanted, CAPACITY, "the army is the rules' again");
    }

    #[test]
    fn replay_gives_the_same_plan_for_the_same_raw_and_a_miss_for_no_record() {
        let raw = reply_text(RIVAL_BAND, CAPACITY);
        let profile = rover();
        let mut one = rover_orchestrator(vec![recorded(1, &raw)]);
        let mut two = rover_orchestrator(vec![recorded(1, &raw)]);
        let (a, b) = (
            plan_in(&mut one, &war_view(1), &profile, &[]).unwrap(),
            plan_in(&mut two, &war_view(1), &profile, &[]).unwrap(),
        );
        assert_eq!(a, b);
        assert_eq!(war_of(&a).unwrap().army_wanted, CAPACITY);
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
        assert_eq!(plan.stance_token(), "growth");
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
