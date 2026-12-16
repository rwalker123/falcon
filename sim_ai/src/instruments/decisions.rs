//! **The decision log** — `decisions.jsonl`, one JSON line per record, tagged by `kind`
//! (`docs/plan_ai_driver.md` §5, §8.1).
//!
//! Every proposal the arbiter weighs becomes a [`Decision`], accepted or not; every plan the
//! orchestrator adopts a [`PlanRecord`]; every alarm a specialist raises an [`AlarmRecord`]; every
//! `ready` the loop submits a [`ReadyRecord`], so a lost turn is countable; every reconnect a
//! [`LinkRecord`]; and every transition of a demand on the board a [`DemandRecord`], so the
//! outfitting of every band is measurable. The records are written through a [`DecisionSink`], which is what a brain is
//! handed — a brain never sees a file, and a brain that records nothing ignores the sink.
//!
//! The log carries the faction id and never the seat token (§10).

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};
use sim_runtime::{render_command_line, CommandPayload};

/// The file the records go to, under `--log-dir`.
pub const DECISIONS_FILE: &str = "decisions.jsonl";

/// What became of a proposal (§5). `rejected_by` is the arbiter's step token —
/// `behavior_gated` / `over_budget` / `conflict` / `outscored` — and is the key the bench's
/// rejection mix groups on.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "outcome", rename_all = "snake_case")]
pub enum Outcome {
    Accepted,
    Rejected { rejected_by: String },
}

/// One proposal, weighed. `reason` is the specialist's own account of why it proposed this — the
/// consideration that fired — distinct from the arbiter's `rejected_by`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Decision {
    pub tick: u64,
    pub specialist: String,
    pub intent: String,
    pub score_raw: f32,
    pub score_final: f32,
    #[serde(flatten)]
    pub outcome: Outcome,
    pub reason: String,
    /// How many commands the proposal carried (0 for a rejected one that emitted nothing).
    pub commands: usize,
    /// The same commands, one readable line each ([`command_text`]) — what the viewer shows.
    ///
    /// `default` (the empty list) so a log written before this field existed still deserializes:
    /// `bench::measures::read_jsonl` collects into a `Result`, so one unreadable line
    /// would fail the whole run rather than that record.
    #[serde(default)]
    pub commands_text: Vec<String>,
}

/// **A command as a line of the text grammar** — `sim_runtime::render_command_line`, the one
/// renderer both sides of the wire share (the server's run record writes the same lines), so a
/// `commands_text` line reads exactly as an operator would type it and parses back through
/// `parse_command_line`.
pub fn command_text(payload: &CommandPayload) -> String {
    render_command_line(payload)
}

/// A specialist's goals as the plan record carries them (§3) — one row per specialist with
/// goals, in the shape of that specialist's goals (untagged: a `Food` row has `net_income_per_turn`,
/// a `War` row has `aim`). A specialist without any has no entry.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(untagged)]
pub enum GoalsRecord {
    Food {
        net_income_per_turn: f32,
        runway_turns: f32,
        /// The plant rung the seat is climbing toward (`wild` / `tended` / `field`).
        ground_rung: String,
    },
    War {
        /// `attack` or `defend`.
        aim: String,
        /// The band an `attack` aims at; absent for `defend`.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        target_band: Option<u64>,
        /// The warriors the aim needs.
        army_wanted: u32,
        /// The order a winning unit takes: `raid`, `raze` or `conquer`.
        after_win: String,
        /// Whether sighted armies are attacked (`false`: hold against them).
        engage_armies: bool,
        /// The odds over an army wanted before it is attacked.
        army_odds: f32,
    },
}

/// A plan adopted by the orchestrator (§3).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PlanRecord {
    pub tick: u64,
    /// The active stances, joined by `+` (`growth+military`) — `Plan::stance_token`.
    pub stance: String,
    pub since_tick: u64,
    pub budgets: BTreeMap<String, f32>,
    pub priorities: BTreeMap<String, f32>,
    /// The triggers in force, one sentence each; empty when the primary stances hold.
    #[serde(default)]
    pub triggers: Vec<String>,
    /// `default` (no goals) for the same reason `Decision::commands_text` carries it: a log
    /// written before goals existed still reads, or `read_jsonl` fails the whole run.
    #[serde(default)]
    pub goals: BTreeMap<String, GoalsRecord>,
    /// Where the plan came from: `rules`, `llm`, `llm_alarm` (a model's plan with the
    /// alarm shift applied) or `llm_fallback` (the rules' plan, because the model failed or was
    /// late).
    pub source: String,
    /// Why this plan, in a sentence.
    pub reason: String,
}

/// An alarm a specialist raised (§4).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct AlarmRecord {
    pub tick: u64,
    pub specialist: String,
    pub alarm: String,
}

/// **One ask of the model and what became of it** (`kind: llm`, `docs/plan_ai_driver.md` §3).
/// `tick` is the tick the ask was made; `adopted_tick` the tick its plan was adopted (a late reply's
/// is later than `tick`; `None` when the reply changed nothing). Enough to replay the run with no
/// network: the `prompt` and the `raw` reply are verbatim.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct LlmRecord {
    pub tick: u64,
    pub adopted_tick: Option<u64>,
    pub model: String,
    /// `adopted` | `late` | `fallback` | `superseded` | `replay_miss` (`llm_live::OUTCOME_*`).
    pub outcome: String,
    pub latency_seconds: Option<f32>,
    /// `timeout: …`, `http: …` or `parse: …`.
    pub error: Option<String>,
    /// The situation report the model read.
    pub prompt: String,
    /// The reply text, when one arrived.
    pub raw: Option<String>,
    /// The planned attack's band as adopted (`0` for none), when the reply parsed.
    pub attack_band: Option<u64>,
    /// The army the model asked for as adopted (clamped to what the bands can raise), when the
    /// reply parsed.
    pub army_wanted: Option<u32>,
    /// The order after a win the model chose (`raid` / `raze` / `conquer`), when the reply parsed.
    pub after_win: Option<String>,
    /// How the model meets armies (`hold` / `cautious` / `bold`), when the reply parsed.
    pub engage: Option<String>,
    /// The stances in force the plan adopted (their `+` token), when a plan was adopted.
    pub stance: Option<String>,
    /// Every value that was outside its range and was clamped.
    pub clamped: Vec<String>,
    pub reason: String,
}

/// One `ready` submission. Written by the turn loop, not a brain, because the loop is what
/// submits — a brain that overran its budget still gets one.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ReadyRecord {
    pub tick: u64,
}

/// A link event worth counting (§8.2, the Link row). `tick` is the last tick the view held, or
/// `None` before the first frame.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct LinkRecord {
    pub tick: Option<u64>,
    pub event: LinkEventKind,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LinkEventKind {
    /// The command socket dropped and the seat was re-claimed with a fresh token.
    CommandReconnect,
    /// The stream socket dropped alone and was reopened with the token the seat still held.
    StreamReopen,
}

/// **A demand's transition on the board** (`docs/plan_ai_driver.md` §4, the demand board):
/// `state` is `posted` | `planned` | `fulfilled` | `expired` | `declined`
/// (`board::DemandState::as_str`), `resource` the loadout word (`kit:<id>` / `material:<id>` /
/// `craft:<recipe>@t<start>`), `granted` what the orchestrator granted on a `planned` /
/// `fulfilled` row, and `reason` the orchestrator's on a `declined` row or a trimmed `planned`
/// one. One row per transition, so a demand's life reads off the log in order.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DemandRecord {
    pub tick: u64,
    pub requester: String,
    pub band: u64,
    pub resource: String,
    pub amount: u32,
    pub state: String,
    pub granted: Option<u32>,
    /// `default` so a log written before the field existed still reads (`Decision::commands_text`'s
    /// reason).
    #[serde(default)]
    pub reason: Option<String>,
}

/// **How one band's Food income search ended on one tick** (`kind: income_search`): the instrument
/// that lets a quiet window be told from a silent seat. One row per own band per tick, written
/// whether or not the trigger fired. `fired` is rule 1's own trigger (income below need, idle
/// hands, or surplus/dead rows in the seat's memory); `ended` is one of the
/// `SEARCH_*` tokens, and `gate` names what blocked a fired search.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct IncomeSearchRecord {
    pub tick: u64,
    pub band: u64,
    pub fired: bool,
    pub ended: String,
    #[serde(default)]
    pub gate: Option<String>,
}

/// The trigger did not fire: nothing to search for.
pub const SEARCH_NOT_FIRED: &str = "not_fired";
/// The search produced a proposal (which the arbiter then weighed: see the `decision` rows).
pub const SEARCH_PROPOSED: &str = "proposed";
/// The trigger fired and the candidate search found nothing that closes the goal gap.
pub const SEARCH_NO_IMPROVING_CANDIDATE: &str = "no_improving_candidate";
/// The trigger fired and a gate stopped the search before it priced a candidate; `gate` says which.
pub const SEARCH_BLOCKED: &str = "blocked";

/// The one line type: every record, tagged by `kind`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum DecisionRecord {
    Decision(Decision),
    Plan(PlanRecord),
    Alarm(AlarmRecord),
    Ready(ReadyRecord),
    Link(LinkRecord),
    Demand(DemandRecord),
    IncomeSearch(IncomeSearchRecord),
    Llm(LlmRecord),
}

/// Where a brain's records go. The loop hands one to `decide`; a brain that has nothing to record
/// never calls it, and a brain from another crate needs nothing from `instruments` to be one.
pub trait DecisionSink {
    fn record(&mut self, record: DecisionRecord);
}

/// The sink of a process with no `--log-dir`: drops everything.
#[derive(Debug, Default)]
pub struct NullSink;

impl DecisionSink for NullSink {
    fn record(&mut self, _record: DecisionRecord) {}
}

/// A sink that keeps what it is given, so a test can read a brain's records back.
#[cfg(test)]
#[derive(Debug, Default)]
pub struct VecSink(pub Vec<DecisionRecord>);

#[cfg(test)]
impl DecisionSink for VecSink {
    fn record(&mut self, record: DecisionRecord) {
        self.0.push(record);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const A_TICK: u64 = 7;

    fn every_record() -> Vec<DecisionRecord> {
        vec![
            DecisionRecord::Decision(Decision {
                tick: A_TICK,
                specialist: "food".into(),
                intent: "forage".into(),
                score_raw: 0.5,
                score_final: 0.75,
                outcome: Outcome::Accepted,
                reason: "runway short".into(),
                commands: 1,
                commands_text: vec!["assign_labor 1 7 forage 3 4 5".into()],
            }),
            DecisionRecord::Decision(Decision {
                tick: A_TICK,
                specialist: "land".into(),
                intent: "cultivate".into(),
                score_raw: 0.4,
                score_final: 0.1,
                outcome: Outcome::Rejected {
                    rejected_by: "over_budget".into(),
                },
                reason: "patch free".into(),
                commands: 0,
                commands_text: Vec::new(),
            }),
            DecisionRecord::Plan(PlanRecord {
                tick: A_TICK,
                stance: "growth+military".into(),
                since_tick: A_TICK - 1,
                budgets: BTreeMap::from([("food".to_owned(), 3.0)]),
                priorities: BTreeMap::from([("food".to_owned(), 1.0)]),
                triggers: vec!["threat: army 41 (6 warriors) 3 hexes from band 2".to_owned()],
                goals: BTreeMap::from([
                    (
                        "food".to_owned(),
                        GoalsRecord::Food {
                            net_income_per_turn: 1.0,
                            runway_turns: 12.0,
                            ground_rung: "field".to_owned(),
                        },
                    ),
                    (
                        "war".to_owned(),
                        GoalsRecord::War {
                            aim: "attack".to_owned(),
                            target_band: Some(12),
                            army_wanted: 6,
                            after_win: "conquer".to_owned(),
                            engage_armies: true,
                            army_odds: 1.25,
                        },
                    ),
                    (
                        "war_defend".to_owned(),
                        GoalsRecord::War {
                            aim: "defend".to_owned(),
                            target_band: None,
                            army_wanted: 9,
                            after_win: "raze".to_owned(),
                            engage_armies: false,
                            army_odds: 1.0,
                        },
                    ),
                ]),
                source: "llm".into(),
                reason: "llm: food first".into(),
            }),
            DecisionRecord::Alarm(AlarmRecord {
                tick: A_TICK,
                specialist: "food".into(),
                alarm: "hunger".into(),
            }),
            DecisionRecord::Ready(ReadyRecord { tick: A_TICK }),
            DecisionRecord::Link(LinkRecord {
                tick: Some(A_TICK),
                event: LinkEventKind::CommandReconnect,
            }),
            DecisionRecord::Demand(DemandRecord {
                tick: A_TICK,
                requester: "food".into(),
                band: 7,
                resource: "kit:gathering".into(),
                amount: 8,
                state: "planned".into(),
                granted: Some(8),
                reason: None,
            }),
            DecisionRecord::IncomeSearch(IncomeSearchRecord {
                tick: A_TICK,
                band: 7,
                fired: true,
                ended: SEARCH_BLOCKED.into(),
                gate: Some("room_wanted".into()),
            }),
            DecisionRecord::Llm(LlmRecord {
                tick: A_TICK,
                adopted_tick: Some(A_TICK + 2),
                model: "qwen3.5:9b".into(),
                outcome: "late".into(),
                latency_seconds: Some(21.5),
                error: None,
                prompt: "TURN 12".into(),
                raw: Some("{}".into()),
                attack_band: Some(12),
                army_wanted: Some(6),
                after_win: Some("raze".into()),
                engage: Some("bold".into()),
                stance: Some("growth+military".into()),
                clamped: vec!["goals.runway_turns 60 -> 40".into()],
                reason: "llm: food first".into(),
            }),
        ]
    }

    #[test]
    fn every_record_round_trips_through_one_json_line() {
        for record in every_record() {
            let line = serde_json::to_string(&record).expect("serialises");
            assert!(!line.contains('\n'), "one line: {line}");
            let back: DecisionRecord = serde_json::from_str(&line).expect("parses");
            assert_eq!(back, record);
        }
    }

    /// ⛔ **A log written before `commands_text` existed still reads.** `read_jsonl` collects into
    /// a `Result`, so one line that will not deserialize fails the whole viewer page rather than
    /// that record.
    #[test]
    fn a_decision_line_without_commands_text_parses_with_none() {
        let line = r#"{"kind":"decision","tick":7,"specialist":"food","intent":"food:assign:2",
            "score_raw":0.5,"score_final":0.75,"outcome":"accepted","reason":"idle hands",
            "commands":1}"#;
        let record: DecisionRecord = serde_json::from_str(line).expect("parses without the field");
        match record {
            DecisionRecord::Decision(decision) => {
                assert!(decision.commands_text.is_empty());
                assert_eq!(decision.commands, 1);
            }
            other => panic!("expected a decision, got {other:?}"),
        }
    }

    /// The line is the shared renderer's (`sim_runtime::render_command_line`, tested there): it
    /// parses back through the grammar.
    #[test]
    fn a_rendered_command_parses_back_to_itself() {
        use sim_runtime::parse_command_line;
        let payload = CommandPayload::SplitBand {
            faction_id: 1,
            band_id: Some(7001),
            workers: 4,
        };
        let line = command_text(&payload);
        assert_eq!(line, "split_band 1 7001 4");
        assert_eq!(parse_command_line(&line).expect("parses"), payload);
    }

    /// A plan line written before goals existed reads as a plan with none, for the reason
    /// `commands_text` defaults: one unreadable line fails the whole viewer page.
    #[test]
    fn a_plan_line_without_goals_parses_with_none_and_goals_are_flat() {
        let line = r#"{"kind":"plan","tick":7,"stance":"growth","since_tick":7,
            "budgets":{"food":0.75},"priorities":{"food":0.9},
            "source":"rules","reason":"growth people"}"#;
        let record: DecisionRecord = serde_json::from_str(line).expect("parses without goals");
        match record {
            DecisionRecord::Plan(plan) => assert!(plan.goals.is_empty()),
            other => panic!("expected a plan, got {other:?}"),
        }
        let plan: serde_json::Value = serde_json::to_value(&every_record()[2]).unwrap();
        assert_eq!(plan["goals"]["food"]["ground_rung"], "field");
        assert_eq!(plan["goals"]["food"]["runway_turns"], 12.0);
        assert_eq!(plan["goals"]["war"]["aim"], "attack");
        assert_eq!(plan["goals"]["war"]["target_band"], 12);
        assert_eq!(plan["goals"]["war"]["army_wanted"], 6);
        assert!(plan["goals"]["war_defend"].get("target_band").is_none());
        assert_eq!(
            plan["triggers"][0],
            "threat: army 41 (6 warriors) 3 hexes from band 2"
        );
    }

    #[test]
    fn the_kind_tag_and_the_outcome_tag_are_flat_keys() {
        let records = every_record();
        let accepted: serde_json::Value = serde_json::to_value(&records[0]).unwrap();
        assert_eq!(accepted["kind"], "decision");
        assert_eq!(accepted["outcome"], "accepted");
        assert!(accepted.get("rejected_by").is_none());
        let rejected: serde_json::Value = serde_json::to_value(&records[1]).unwrap();
        assert_eq!(rejected["outcome"], "rejected");
        assert_eq!(rejected["rejected_by"], "over_budget");
        let ready: serde_json::Value = serde_json::to_value(&records[4]).unwrap();
        assert_eq!(ready["kind"], "ready");
        assert_eq!(ready["tick"], A_TICK);
    }
}
