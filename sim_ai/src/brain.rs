//! **Brains** — the plug the turn loop drives (`docs/plan_ai_opponents.md` §2;
//! `docs/plan_ai_driver.md` §1).
//!
//! `decide` is handed the seat's view and hands back the commands to send this turn; the loop
//! sends them and then submits `ready` whatever came back. Three brains ship, and two of them are
//! configurations of one [`Composite`] — the layered shape with parts removed, not separate code:
//!
//! | Brain | Orchestrator | Specialists | Arbiter |
//! |---|---|---|---|
//! | [`PassBrain`] | none | none | emits only `ready` — the **control** |
//! | [`ScriptedBrain`] | none | `Scripted` | pass-through — the **fixture** |
//! | [`UtilityBrain`] | `RulesOrchestrator` | `Food`, `Land` | the six steps — the opponent |

use std::path::{Path, PathBuf};

use rand::rngs::StdRng;
use sim_runtime::{BandOrderAction, CommandPayload};
use tracing::{info, warn};

use sim_runtime::{render_command_line, StartingKitAllocation, StartingMaterialAllocation};

use crate::arbiter::{Arbiter, Offered};
use crate::board::{Board, Entry, Resource};
use crate::ground::{read_all, GroundLevers, GroundReadings};
use crate::instruments::decisions::{
    AlarmRecord, Decision, DecisionRecord, DecisionSink, IncomeSearchRecord, Outcome, PlanRecord,
    SEARCH_BLOCKED, SEARCH_NOT_FIRED, SEARCH_NO_IMPROVING_CANDIDATE, SEARCH_PROPOSED,
};
use crate::instruments::scoreboard::{COMMAND_FAILED_LABEL_SUFFIX, EVENT_TICK_LAG};
use crate::oracle::{CrewTakeOracle, Unasked};
use crate::orchestrator::llm_live::LlmOrchestrator;
use crate::orchestrator::rules::RulesOrchestrator;
use crate::orchestrator::{
    Alarm, Orchestrator, OrchestratorKind, Plan, INTENT_OUTFIT, ORCHESTRATOR_ID,
};
use crate::orders::release_chief_rows;
use crate::profile::{AiProfile, AiProfiles, Difficulty, ProfileError, Tuning};
use crate::specialists::craft::Craft;
use crate::specialists::dealings::Dealings;
use crate::specialists::food::Food;
use crate::specialists::land::Land;
use crate::specialists::leaders::Leaders;
use crate::specialists::scripted::{ScriptError, Scripted};
use crate::specialists::targeting::Targeting;
use crate::specialists::war::War;
use crate::specialists::warn_off::WarnOff;
use crate::specialists::SearchEnd;
use crate::specialists::{
    intent_key, Specialist, SpecialistId, DISABLEABLE_SPECIALISTS, SPECIALIST_FOOD, SPECIALIST_LAND,
};
use crate::view::{SeatMemory, SeatView};

/// **A loadout's score on the decision log**: it passes no arbiter step — it spends no worker
/// budget and no band order — so it is recorded accepted at a score that means "not weighed",
/// as the scripted fixture's `SCRIPT_SCORE` does.
pub const OUTFIT_SCORE: f32 = 1.0;

/// The plug. An external program in another language implements the same contract over the
/// socket; inside this crate it is this trait.
///
/// `sink` is where the brain's decision records go (`docs/plan_ai_driver.md` §8.1): a brain that
/// weighs proposals writes one `Decision` per proposal, accepted or not, so every command it
/// returns has a row behind it (§10). A brain with nothing to say leaves the sink untouched — the
/// `ready` row is the loop's, not the brain's.
pub trait Brain {
    /// **Fold the frame in ahead of `decide`** — the memory's sightings and realized rows, the
    /// sim's crew-take curves for the herds in reach (asked through `oracle`, within the tick's
    /// budget), and the land reading of every own band — so an observation captured between the
    /// two records the state the brain decides on: the reading `Food` sizes the outfit and the
    /// splits by is the one the log shows. `decide` folds the frame in itself when nothing has,
    /// with nothing to ask (`oracle::Unasked`); calling this twice on one tick is one fold.
    fn observe(&mut self, _view: &SeatView, _oracle: &mut dyn CrewTakeOracle) {}

    fn decide(
        &mut self,
        view: &SeatView,
        rng: &mut StdRng,
        sink: &mut dyn DecisionSink,
    ) -> Vec<CommandPayload>;

    /// A full frame at `tick` replaced the view (a resync, a rollback): memory stamped later than
    /// it is for a world that no longer exists.
    fn on_full_frame(&mut self, _tick: u64) {}

    /// What this brain holds that the frame does not — the plan and alarms in force and its
    /// memory — so the observation record (`instruments::observations`) can say what the brain
    /// was looking at. A brain with none of it (`PassBrain`) answers the empty lens.
    fn lens(&self) -> BrainLens<'_> {
        BrainLens::default()
    }
}

/// A read-only window into a brain's state at the moment before it decides
/// (`docs/plan_ai_driver.md` §8.4). Every field is optional because the pass and scripted brains
/// hold none of it.
#[derive(Default, Clone, Copy)]
pub struct BrainLens<'a> {
    /// The plan in force — adopted on an earlier tick; this tick's `decide` may replace it.
    pub plan: Option<&'a Plan>,
    /// The alarms raised since that plan, which the next plan will weigh.
    pub alarms: &'a [Alarm],
    pub memory: Option<&'a SeatMemory>,
    /// The profile's `land.horizon_tiles`: how far `Land` looks, and the observation's radius floor.
    pub horizon_tiles: u32,
    /// The levers the land reading (`ground.rs`) is shaped by; `None` on a brain with no
    /// profile, whose observation then carries no reading.
    pub ground: Option<GroundLevers>,
    /// **The readings this turn's decisions are sized from**, one per own band
    /// (`ground::read_all`, taken in `observe`) — the observation records the largest band's off
    /// this, never a second computation.
    pub readings: Option<&'a GroundReadings>,
}

/// Submits end-turn and nothing else.
#[derive(Debug, Default)]
pub struct PassBrain;

impl Brain for PassBrain {
    fn decide(
        &mut self,
        _view: &SeatView,
        _rng: &mut StdRng,
        _sink: &mut dyn DecisionSink,
    ) -> Vec<CommandPayload> {
        Vec::new()
    }
}

#[derive(Debug, thiserror::Error)]
pub enum BrainError {
    #[error(transparent)]
    Profile(#[from] ProfileError),
    #[error(
        "`{0}` is not a specialist that can be disabled; the roster is {DISABLEABLE_SPECIALISTS:?}"
    )]
    NoSuchSpecialist(String),
    #[error("--llm-replay could not be read: {0}")]
    LlmReplay(String),
}

/// The layered shape: orchestrator → specialists → arbiter, over one memory and one board.
pub struct Composite {
    faction: u32,
    profile: AiProfile,
    difficulty: Difficulty,
    orchestrator: Option<Box<dyn Orchestrator>>,
    specialists: Vec<Box<dyn Specialist>>,
    arbiter: Arbiter,
    memory: SeatMemory,
    plan: Option<Plan>,
    /// The demand board (`board.rs`): nothing but this composite and the orchestrator touch it,
    /// and a specialist never sees it.
    board: Board,
    /// The land reading of every own band, taken once per tick in `observe` and handed to every
    /// specialist and to the observation record.
    ground: GroundReadings,
    /// The tick `observe` last folded in, so `decide` folds a frame in exactly once.
    observed_tick: Option<u64>,
}

impl Composite {
    fn new(
        faction: u32,
        profile: AiProfile,
        difficulty: Difficulty,
        tuning: &Tuning,
        orchestrator: Option<Box<dyn Orchestrator>>,
        specialists: Vec<Box<dyn Specialist>>,
        arbiter: Arbiter,
    ) -> Self {
        let memory = SeatMemory::new(
            difficulty.memory_horizon_turns,
            profile.food.split_settle_turns,
            profile.food.dead_row_turns,
        )
        .with_hunt_search(tuning.hunt_search_beyond_work_range);
        Self {
            faction,
            profile,
            difficulty,
            orchestrator,
            specialists,
            arbiter,
            memory,
            plan: None,
            board: Board::default(),
            ground: GroundReadings::default(),
            observed_tick: None,
        }
    }

    /// **The loadouts for every own band whose window is open**, one `set_starting_loadout`
    /// each, resolved by the orchestrator from the board's open demands and recorded as an
    /// accepted decision under `orchestrator:outfit:<band>`. A window with nothing to send gets
    /// no order: an empty order on a splinter's take *"would hand the whole dowry back"*
    /// (`BandLoadoutWindowState::kits`).
    fn outfit_windows(
        &mut self,
        view: &SeatView,
        tick: u64,
        sink: &mut dyn DecisionSink,
    ) -> Vec<CommandPayload> {
        let mut commands = Vec::new();
        let Some(orchestrator) = self.orchestrator.as_mut() else {
            return commands;
        };
        let roster: Vec<SpecialistId> = self.specialists.iter().map(|s| s.id()).collect();
        for band in view.own_bands(self.faction) {
            let Some(window) = band.loadout_window.as_ref().filter(|window| window.open) else {
                continue;
            };
            let entries: Vec<Entry> = self.board.open_for(band.band_id, tick).cloned().collect();
            let borrowed: Vec<&Entry> = entries.iter().collect();
            let outfit = orchestrator.outfit(view, &self.profile, band, window, &borrowed);
            self.board.plan(tick, band.band_id, &outfit.grants, sink);
            if outfit.kits.is_empty() && outfit.materials.is_empty() {
                continue;
            }
            let command = CommandPayload::SetStartingLoadout {
                faction_id: self.faction,
                band_id: band.band_id,
                kits: outfit
                    .kits
                    .iter()
                    .map(|(kit_id, count)| StartingKitAllocation {
                        kit_id: kit_id.clone(),
                        count: *count,
                    })
                    .collect(),
                materials: outfit
                    .materials
                    .iter()
                    .map(|(material_id, units)| StartingMaterialAllocation {
                        material_id: material_id.clone(),
                        units: *units,
                    })
                    .collect(),
            };
            let sent: Vec<String> = outfit
                .kits
                .iter()
                .map(|(kit, count)| format!("{kit} {count}"))
                .chain(
                    outfit
                        .materials
                        .iter()
                        .map(|(material, units)| format!("{material} {units}")),
                )
                .collect();
            let asked: Vec<String> = roster
                .iter()
                .map(|specialist| {
                    let kits: u32 = entries
                        .iter()
                        .filter(|entry| entry.demand.requester == *specialist)
                        .filter(|entry| matches!(entry.demand.resource, Resource::Kit(_)))
                        .map(|entry| entry.demand.amount)
                        .sum();
                    format!("{specialist} {kits} asked")
                })
                .collect();
            sink.record(DecisionRecord::Decision(Decision {
                tick,
                specialist: ORCHESTRATOR_ID.to_owned(),
                intent: intent_key(ORCHESTRATOR_ID, INTENT_OUTFIT, band.band_id),
                score_raw: OUTFIT_SCORE,
                score_final: OUTFIT_SCORE,
                outcome: Outcome::Accepted,
                reason: format!("outfit: {} [{}]", sent.join(", "), asked.join(", ")),
                commands: 1,
                commands_text: vec![render_command_line(&command)],
            }));
            commands.push(command);
        }
        commands
    }

    #[cfg(test)]
    pub fn specialist_ids(&self) -> Vec<SpecialistId> {
        self.specialists.iter().map(|s| s.id()).collect()
    }

    /// The plan in force at `tick`: the orchestrator's when it re-plans, else the standing one,
    /// else — with no orchestrator — the unbounded pass-through plan.
    fn plan_for(&mut self, view: &SeatView, sink: &mut dyn DecisionSink) -> Plan {
        let tick = view.tick();
        let alarms = self.memory.take_alarms();
        if let Some(orchestrator) = self.orchestrator.as_mut() {
            let planned = orchestrator.plan(view, &self.memory, &self.profile, &alarms);
            for record in orchestrator.drain_records() {
                sink.record(record);
            }
            if let Some(plan) = planned {
                sink.record(DecisionRecord::Plan(PlanRecord {
                    tick,
                    stance: plan.stance_token(),
                    since_tick: plan.since_turn,
                    budgets: plan.budgets_record(),
                    priorities: plan.priorities_record(),
                    triggers: plan.triggers.clone(),
                    goals: plan.goals_record(),
                    source: plan.source.to_owned(),
                    reason: plan.reason.clone(),
                }));
                self.plan = Some(plan);
            }
        }
        self.plan
            .clone()
            .unwrap_or_else(|| Plan::pass_through(tick))
    }
}

impl Brain for Composite {
    fn observe(&mut self, view: &SeatView, oracle: &mut dyn CrewTakeOracle) {
        let tick = view.tick();
        if self.observed_tick == Some(tick) {
            return;
        }
        // The rows are folded against the curves they were staffed under, then the curves are
        // refreshed, then the ground is read off the refreshed curves.
        self.memory.observe(view, self.faction);
        let asks = self.memory.refresh_crew_takes(view, self.faction, oracle);
        if asks.asked > 0 || asks.waiting > 0 {
            info!(
                tick,
                asked = asks.asked,
                waiting = asks.waiting,
                elapsed_ms = asks.elapsed.as_millis(),
                slowest_ms = asks.slowest.as_millis(),
                "crew take asked"
            );
        }
        let outfit_asks = self.memory.refresh_outfit_takes(view, self.faction, oracle);
        if outfit_asks > 0 {
            info!(tick, asked = outfit_asks, "outfit crew take asked");
        }
        self.ground = read_all(
            view,
            &self.memory,
            self.faction,
            &GroundLevers::of(&self.profile),
        );
        self.observed_tick = Some(tick);
    }

    fn decide(
        &mut self,
        view: &SeatView,
        rng: &mut StdRng,
        sink: &mut dyn DecisionSink,
    ) -> Vec<CommandPayload> {
        let tick = view.tick();
        Brain::observe(self, view, &mut Unasked);
        // A command the sim refused last turn is a specialist's bug; say which, with the sim's reason.
        for refused in view
            .snapshot
            .command_events
            .iter()
            .filter(|event| event.tick + EVENT_TICK_LAG == tick && event.faction == self.faction)
            .filter(|event| event.label.ends_with(COMMAND_FAILED_LABEL_SUFFIX))
        {
            warn!(
                tick,
                label = %refused.label,
                detail = refused.detail.as_deref().unwrap_or_default(),
                "the server refused a command"
            );
        }
        // The board settles on the frame before anything is asked of it: a grant the last frame
        // carried is fulfilled, one it did not is expired.
        self.board.settle(tick, view, sink);
        let plan = self.plan_for(view, sink);

        let mut offered = Vec::new();
        let mut demands = Vec::new();
        for specialist in &mut self.specialists {
            let id = specialist.id();
            let proposals = specialist.propose(view, &plan, &self.memory, &self.ground);
            if let Some(alarm) = proposals.alarm {
                sink.record(DecisionRecord::Alarm(AlarmRecord {
                    tick,
                    specialist: alarm.specialist.to_owned(),
                    alarm: alarm.kind.as_str().to_owned(),
                }));
                self.memory.push_alarm(alarm);
            }
            for search in proposals.searches {
                let (ended, gate) = match search.ended {
                    SearchEnd::NotFired => (SEARCH_NOT_FIRED, None),
                    SearchEnd::Proposed => (SEARCH_PROPOSED, None),
                    SearchEnd::NoImprovingCandidate => (SEARCH_NO_IMPROVING_CANDIDATE, None),
                    SearchEnd::Blocked(gate) => (SEARCH_BLOCKED, Some(gate.to_owned())),
                };
                sink.record(DecisionRecord::IncomeSearch(IncomeSearchRecord {
                    tick,
                    band: search.band,
                    fired: search.fired,
                    ended: ended.to_owned(),
                    gate,
                }));
            }
            demands.extend(proposals.demands);
            offered.extend(proposals.proposals.into_iter().map(|proposal| Offered {
                specialist: id,
                proposal,
            }));
        }
        self.board.post(tick, demands, sink);
        // The loadouts go first, and they do not pass the arbiter: they spend no worker budget
        // and no band order (`arbiter.rs`).
        let loadouts = self.outfit_windows(view, tick, sink);

        let working_age_total: u32 = view
            .own_bands(self.faction)
            .map(|band| band.working_age)
            .sum();
        let accepted = self.arbiter.arbitrate(
            tick,
            offered,
            &plan,
            &self.profile,
            &self.difficulty,
            &self.memory,
            working_age_total,
            rng,
            sink,
        );
        self.memory.record_choices(
            tick,
            accepted
                .iter()
                .map(|accepted| (accepted.intent.clone(), accepted.memo)),
        );
        let commands: Vec<CommandPayload> = loadouts
            .into_iter()
            .chain(accepted.into_iter().flat_map(|accepted| accepted.commands))
            .collect();
        self.memory.remember_runways(view, self.faction);
        // A row the chief works is crewed by hand only after the seat releases it (`orders.rs`).
        restaffs_last(release_chief_rows(view, self.faction, commands))
    }

    fn lens(&self) -> BrainLens<'_> {
        BrainLens {
            plan: self.plan.as_ref(),
            alarms: self.memory.pending_alarms(),
            memory: Some(&self.memory),
            horizon_tiles: self.profile.land.horizon_tiles,
            ground: Some(GroundLevers::of(&self.profile)),
            readings: Some(&self.ground),
        }
    }

    fn on_full_frame(&mut self, tick: u64) {
        self.memory.forget_after(tick);
        self.board.forget_after(tick);
        // The readings were of the world that is gone; the next `observe` takes them afresh.
        self.ground.clear();
        self.observed_tick = None;
        // The orchestrator forgets with the plan: a stale `since_turn` is what would leave the seat
        // on `Plan::pass_through` — no budget, no priority, no orders — for a whole cadence after a
        // rebuild (`Orchestrator::forget_after`).
        if let Some(orchestrator) = self.orchestrator.as_mut() {
            orchestrator.forget_after(tick);
        }
        if self
            .plan
            .as_ref()
            .is_some_and(|plan| plan.since_turn > tick)
        {
            self.plan = None;
        }
    }
}

/// **The answers to a chief's proposals and the ranks of his orders go after the turn's other
/// commands**, order kept within each half. Both restaff the band, and the chief's managing pass in
/// that restaff may retire a row of his or take a free source: a release or stop the seat sent after
/// it for that row was then refused ("Band 2 has no food row there", bench seed 54, t43), and so was
/// another band's assign onto the source ("Otterbank already works (58, 7)", bench seed 50, t47).
/// Every other command is about the frame the seat read, so it goes first.
fn restaffs_last(commands: Vec<CommandPayload>) -> Vec<CommandPayload> {
    let (restaffs, rest): (Vec<_>, Vec<_>) = commands.into_iter().partition(|command| {
        matches!(
            command,
            CommandPayload::ApproveProposal { .. }
                | CommandPayload::DeferProposal { .. }
                | CommandPayload::BandOrder {
                    action: BandOrderAction::Set { .. },
                    ..
                }
        )
    });
    rest.into_iter().chain(restaffs).collect()
}

/// The fixture: one `Scripted` specialist through a pass-through arbiter.
pub struct ScriptedBrain;

impl ScriptedBrain {
    pub fn load(path: &Path, faction: u32) -> Result<Composite, ScriptError> {
        Ok(Self::composite(Scripted::load(path, faction)?, faction))
    }

    #[cfg(test)]
    pub fn from_script(text: &str, faction: u32) -> Result<Composite, ScriptError> {
        Ok(Self::composite(
            Scripted::from_script(text, faction)?,
            faction,
        ))
    }

    fn composite(scripted: Scripted, faction: u32) -> Composite {
        let profiles = AiProfiles::builtin();
        let profile = profiles
            .profile(profiles.default_profile_id())
            .expect("the default profile exists")
            .clone();
        let difficulty = profiles
            .difficulty(crate::profile::DEFAULT_DIFFICULTY)
            .expect("the default difficulty exists");
        Composite::new(
            faction,
            profile,
            difficulty,
            &profiles.tuning,
            None,
            vec![Box::new(scripted)],
            Arbiter::PassThrough,
        )
    }
}

/// **Which orchestrator a utility seat plays under**, and the model-server overrides the LLM one
/// takes (`--orchestrator`, `--llm-endpoint`, `--llm-model`, `--llm-replay`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OrchestratorOptions {
    pub kind: OrchestratorKind,
    /// Replaces `tuning.llm.endpoint`.
    pub llm_endpoint: Option<String>,
    /// Replaces `tuning.llm.model`.
    pub llm_model: Option<String>,
    /// Answer the model's asks from this `decisions.jsonl` instead of the network.
    pub llm_replay: Option<PathBuf>,
}

impl Default for OrchestratorOptions {
    fn default() -> Self {
        Self {
            kind: OrchestratorKind::Rules,
            llm_endpoint: None,
            llm_model: None,
            llm_replay: None,
        }
    }
}

/// The opponent: `RulesOrchestrator` (or the LLM one), `Food`, `Land`, `War`, the six-step arbiter.
pub struct UtilityBrain;

impl UtilityBrain {
    /// The composite for `profile_id` at `difficulty_id`, minus the `disabled` specialists, under
    /// the rules orchestrator.
    #[cfg(test)]
    pub fn build(
        faction: u32,
        profiles: &AiProfiles,
        profile_id: &str,
        difficulty_id: &str,
        disabled: &[String],
    ) -> Result<Composite, BrainError> {
        Self::build_with(
            faction,
            profiles,
            profile_id,
            difficulty_id,
            disabled,
            &OrchestratorOptions::default(),
        )
    }

    /// The composite for `profile_id` at `difficulty_id`, minus the `disabled` specialists,
    /// under the orchestrator `options` names (`build`, test-only, is this with the defaults).
    pub fn build_with(
        faction: u32,
        profiles: &AiProfiles,
        profile_id: &str,
        difficulty_id: &str,
        disabled: &[String],
        options: &OrchestratorOptions,
    ) -> Result<Composite, BrainError> {
        for name in disabled {
            if !DISABLEABLE_SPECIALISTS.contains(&name.as_str()) {
                return Err(BrainError::NoSuchSpecialist(name.clone()));
            }
        }
        let profile = profiles.profile(profile_id)?.clone();
        let difficulty = profiles.difficulty(difficulty_id)?;
        let enabled = |id: SpecialistId| !disabled.iter().any(|name| name == id);
        let mut specialists: Vec<Box<dyn Specialist>> = Vec::new();
        if enabled(SPECIALIST_FOOD) {
            specialists.push(Box::new(Food::new(faction, profile.food)));
        }
        if enabled(SPECIALIST_LAND) {
            specialists.push(Box::new(Land::new(
                faction,
                profile.land,
                profile.modifiers.expansionist,
                profile.food.runway_floor_turns,
            )));
        }
        // A duty, always on: the seat answers every dealing addressed to its people.
        let targeting =
            Targeting::new(faction, profiles.tuning.war(), profile.modifiers.fight_odds);
        specialists.push(Box::new(Dealings::new(
            faction,
            profile.dealings,
            targeting,
        )));
        // A duty, always on: a tribe under an acting leader is given one.
        specialists.push(Box::new(Leaders::new(faction)));
        // A duty, always on: each band's bench auto-craft follows its food.
        specialists.push(Box::new(Craft::new(
            faction,
            profile.food.runway_floor_turns,
            profiles.tuning.craft_skip_after_turns,
        )));
        // A duty, always on: a leaderless band's shortage is filled from the people's other bands.
        specialists.push(Box::new(crate::specialists::supply::Supply::new(
            faction,
            profile.supply,
        )));
        // A duty, always on: a chief's stone and wood come after food and builds.
        specialists.push(Box::new(crate::specialists::stores::Stores::new(faction)));
        // The war: always on, gated by `will_raid` at the arbiter and started only by the plan's
        // war goals.
        specialists.push(Box::new(War::new(
            faction,
            profile.modifiers,
            profiles.tuning.war(),
        )));
        // The warn-off: always on, its `raid` intents gated by `will_raid` at the arbiter.
        specialists.push(Box::new(WarnOff::new(
            faction,
            profile.behaviors.will_raid,
            profile.dealings,
            targeting,
        )));
        let roster: Vec<SpecialistId> = specialists.iter().map(|s| s.id()).collect();
        let rules = RulesOrchestrator::new(
            faction,
            &roster,
            difficulty.goal_cadence_turns,
            &profiles.tuning,
        );
        let orchestrator: Box<dyn Orchestrator> = match options.kind {
            OrchestratorKind::Rules => Box::new(rules),
            OrchestratorKind::Llm => {
                let mut tuning = profiles.tuning.llm.clone();
                if let Some(endpoint) = &options.llm_endpoint {
                    tuning.endpoint = endpoint.clone();
                }
                if let Some(model) = &options.llm_model {
                    tuning.model = model.clone();
                }
                Box::new(
                    LlmOrchestrator::new(
                        rules,
                        faction,
                        profile_id,
                        &tuning,
                        options.llm_replay.as_deref(),
                    )
                    .map_err(|err| BrainError::LlmReplay(err.to_string()))?,
                )
            }
        };
        info!(
            faction,
            profile = profile_id,
            difficulty = difficulty_id,
            orchestrator = options.kind.as_str(),
            ?roster,
            "utility brain"
        );
        Ok(Composite::new(
            faction,
            profile,
            difficulty,
            &profiles.tuning,
            Some(orchestrator),
            specialists,
            Arbiter::Weighing,
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::instruments::decisions::{Decision, Outcome, VecSink};
    use crate::profile::DEFAULT_DIFFICULTY;
    use crate::specialists::food::tests::{a_view, FACTION};
    use crate::specialists::scripted::{SCRIPT_INTENT, SCRIPT_SCORE};
    use crate::specialists::{SPECIALIST_DEALINGS, SPECIALIST_SCRIPTED};
    use rand::SeedableRng;
    use sim_runtime::{OrdersDirective, PopulationCohortState, WorldSnapshot};

    const A_TICK: u64 = 12;

    /// **A proposal answer and an order's rank go after the turn's other commands**, each half in its
    /// own order, so no command on a row is sent after the restaff they run. A chief's row release is
    /// not one of them: it stays in front of the hand command it is for.
    #[test]
    fn commands_that_restaff_a_chief_are_sent_after_every_other_command() {
        let approve = CommandPayload::ApproveProposal {
            faction_id: 1,
            band_id: 2,
        };
        let defer = CommandPayload::DeferProposal {
            faction_id: 1,
            band_id: 4,
            build_key: "food_stores:storage_pit@4,9".to_string(),
        };
        let walk = |band: u64| CommandPayload::MoveBand {
            faction_id: 1,
            band_id: Some(band),
            target_x: 3,
            target_y: 4,
        };
        let order = |action: BandOrderAction| CommandPayload::BandOrder {
            faction_id: 1,
            band_id: 2,
            kind: "stone".to_string(),
            action,
            row: None,
        };
        let rank = order(BandOrderAction::Set {
            target: 30,
            priority: "low".to_string(),
        });
        let release = order(BandOrderAction::Release);
        let sent = restaffs_last(vec![
            approve.clone(),
            rank.clone(),
            release.clone(),
            walk(2),
            defer.clone(),
            walk(4),
        ]);
        assert_eq!(sent, vec![release, walk(2), walk(4), approve, rank, defer]);
    }

    /// **The gate end to end**: the same frame (a ten-warrior militia, a weak rival band in
    /// reach) yields a raise from the rover and nothing from the forager, whose `will_raid` is off.
    #[test]
    fn only_a_raiding_profile_raises_a_war_party_through_the_whole_brain() {
        const RIVAL: u32 = FACTION + 1;
        let mut view = a_view();
        let own = view.own_bands(FACTION).next().unwrap().clone();
        view.snapshot.populations.push(PopulationCohortState {
            band_id: own.band_id + 1000,
            faction: RIVAL,
            current_x: own.current_x,
            current_y: own.current_y,
            size: 10,
            ..Default::default()
        });
        // The fixture frame carries filler units; the seat has no army.
        view.snapshot.army.clear();
        view.snapshot.sighted_armies.clear();
        // A band in no tribe with a militia of ten: the rover raises a war party from it.
        view.snapshot
            .populations
            .iter_mut()
            .filter(|band| band.band_id == own.band_id)
            .for_each(|band| {
                band.militia = 10;
                band.war_party_max = 10;
                band.tribe_id = 0;
            });
        let profiles = AiProfiles::builtin();
        let raises = |profile: &str| {
            let mut brain =
                UtilityBrain::build(FACTION, &profiles, profile, DEFAULT_DIFFICULTY, &[]).unwrap();
            brain
                .decide(&view, &mut rng(), &mut VecSink::default())
                .iter()
                .any(|c| {
                    matches!(
                        c,
                        CommandPayload::UnitOrder {
                            action: sim_runtime::UnitOrderAction::WarParty { .. },
                            ..
                        }
                    )
                })
        };
        assert!(raises("rover"), "liveness: the rover raises");
        assert!(!raises("forager"));
    }

    fn rng() -> StdRng {
        StdRng::seed_from_u64(0)
    }

    fn a_view_at(tick: u64) -> SeatView {
        let mut snapshot = WorldSnapshot::default();
        snapshot.header.tick = tick;
        snapshot.populations.push(PopulationCohortState {
            faction: 1,
            band_id: 7001,
            ..Default::default()
        });
        SeatView {
            snapshot,
            last_acted_tick: None,
        }
    }

    fn decisions(sink: VecSink) -> Vec<Decision> {
        sink.0
            .into_iter()
            .filter_map(|record| match record {
                DecisionRecord::Decision(decision) => Some(decision),
                _ => None,
            })
            .collect()
    }

    #[test]
    fn the_pass_brain_submits_nothing_and_records_nothing() {
        let mut sink = VecSink::default();
        assert!(PassBrain
            .decide(&a_view_at(A_TICK), &mut rng(), &mut sink)
            .is_empty());
        assert!(sink.0.is_empty());
    }

    #[test]
    fn the_scripted_brain_records_slice_threes_decision_and_never_a_plan() {
        let mut brain = ScriptedBrain::from_script(
            &format!("{A_TICK}: split_band {{faction}} {{own_band:0}} 4"),
            1,
        )
        .expect("parses");
        let mut sink = VecSink::default();
        assert!(brain
            .decide(&a_view_at(A_TICK - 1), &mut rng(), &mut sink)
            .is_empty());
        let commands = brain.decide(&a_view_at(A_TICK), &mut rng(), &mut sink);
        assert_eq!(commands.len(), 1);
        assert!(!sink.0.iter().any(|r| matches!(r, DecisionRecord::Plan(_))));
        let decisions = decisions(sink);
        assert_eq!(decisions.len(), 1);
        let decision = &decisions[0];
        assert_eq!(decision.specialist, SPECIALIST_SCRIPTED);
        assert_eq!(decision.intent, SCRIPT_INTENT);
        assert_eq!(
            (decision.score_raw, decision.score_final),
            (SCRIPT_SCORE, SCRIPT_SCORE)
        );
        assert_eq!(decision.outcome, Outcome::Accepted);
        assert_eq!(decision.reason, "split_band 1 7001 4");
        assert_eq!(decision.commands, 1);
    }

    #[test]
    fn the_utility_brain_plans_on_its_first_turn_assigns_idle_hands_and_never_sends_ready() {
        let profiles = AiProfiles::builtin();
        let mut brain =
            UtilityBrain::build(FACTION, &profiles, "forager", DEFAULT_DIFFICULTY, &[]).unwrap();
        assert_eq!(
            brain.specialist_ids(),
            vec![
                SPECIALIST_FOOD,
                SPECIALIST_LAND,
                SPECIALIST_DEALINGS,
                crate::specialists::SPECIALIST_LEADERS,
                crate::specialists::SPECIALIST_CRAFT,
                crate::specialists::SPECIALIST_SUPPLY,
                crate::specialists::SPECIALIST_STORES,
                crate::specialists::war::SPECIALIST_WAR,
                crate::specialists::SPECIALIST_WARN_OFF
            ]
        );
        let mut sink = VecSink::default();
        let commands = brain.decide(&a_view(), &mut rng(), &mut sink);
        assert!(
            !commands.iter().any(|c| matches!(
                c,
                CommandPayload::Orders {
                    directive: OrdersDirective::Ready,
                    ..
                }
            )),
            "ready is the loop's, and always last"
        );
        assert!(
            sink.0.iter().any(|r| matches!(r, DecisionRecord::Plan(_))),
            "a plan on the first turn"
        );
        let decisions = decisions(sink);
        let assigned = decisions
            .iter()
            .find(|d| d.intent == "food:assign:7001")
            .expect("idle hands proposed");
        assert_eq!(assigned.outcome, Outcome::Accepted);
        assert!(commands
            .iter()
            .any(|c| matches!(c, CommandPayload::AssignLabor { .. })));
    }

    #[test]
    fn a_disabled_specialist_is_off_the_roster_and_an_unknown_one_is_refused() {
        let profiles = AiProfiles::builtin();
        let brain = UtilityBrain::build(
            FACTION,
            &profiles,
            "rover",
            "hard",
            &[SPECIALIST_LAND.to_owned()],
        )
        .unwrap();
        assert_eq!(
            brain.specialist_ids(),
            vec![
                SPECIALIST_FOOD,
                SPECIALIST_DEALINGS,
                crate::specialists::SPECIALIST_LEADERS,
                crate::specialists::SPECIALIST_CRAFT,
                crate::specialists::SPECIALIST_SUPPLY,
                crate::specialists::SPECIALIST_STORES,
                crate::specialists::war::SPECIALIST_WAR,
                crate::specialists::SPECIALIST_WARN_OFF
            ],
            "the dealings duty is never ablated"
        );
        assert!(matches!(
            UtilityBrain::build(FACTION, &profiles, "rover", "hard", &["herd".to_owned()]),
            Err(BrainError::NoSuchSpecialist(_))
        ));
        assert!(matches!(
            UtilityBrain::build(FACTION, &profiles, "warlord", "hard", &[]),
            Err(BrainError::Profile(_))
        ));
    }

    /// A band whose outfitting window is open: the specialists post, the orchestrator resolves,
    /// the loadout is the first command and is recorded under `orchestrator:outfit:<band>`, and
    /// the board records the round trip — posted and planned on the tick, fulfilled on the next
    /// frame that carries the kit.
    #[test]
    fn an_open_window_is_outfitted_first_from_the_specialists_demands_and_the_board_records_it() {
        use crate::instruments::decisions::DemandRecord;
        use sim_runtime::BandLoadoutWindowState;
        let profiles = AiProfiles::builtin();
        let mut brain = UtilityBrain::build(FACTION, &profiles, "forager", "hard", &[]).unwrap();
        let mut view = a_view();
        let working_age = view.snapshot.populations[0].working_age;
        view.snapshot.populations[0].loadout_window = Some(BandLoadoutWindowState {
            open: true,
            carry_capacity: crate::specialists::food::tests::FIXTURE_BAND_CARRY,
            ..Default::default()
        });
        let mut sink = VecSink::default();
        let commands = brain.decide(&view, &mut rng(), &mut sink);
        let CommandPayload::SetStartingLoadout { band_id, kits, .. } = &commands[0] else {
            panic!("the loadout goes first: {:?}", commands[0]);
        };
        assert_eq!(*band_id, 7001);
        assert_eq!(
            kits.iter().map(|kit| kit.count).sum::<u32>(),
            working_age,
            "one kit per hand: {kits:?}"
        );
        // The composite read the ground for the band on this tick, and the lens shows it.
        assert!(
            brain
                .lens()
                .readings
                .is_some_and(|readings| readings.contains_key(&7001)),
            "the composite reads the ground in observe"
        );
        let outfit = decisions(VecSink(sink.0.clone()))
            .into_iter()
            .find(|d| d.intent == "orchestrator:outfit:7001")
            .expect("the loadout is recorded");
        assert_eq!(outfit.specialist, "orchestrator");
        assert_eq!(outfit.outcome, Outcome::Accepted);
        assert!(
            outfit.commands_text[0].starts_with("set_starting_loadout 3 7001 kit "),
            "{}",
            outfit.commands_text[0]
        );
        assert!(outfit.reason.starts_with("outfit: "), "{}", outfit.reason);
        let states = |sink: &VecSink| -> Vec<(String, String)> {
            sink.0
                .iter()
                .filter_map(|record| match record {
                    DecisionRecord::Demand(DemandRecord {
                        resource, state, ..
                    }) => Some((resource.clone(), state.clone())),
                    _ => None,
                })
                .collect()
        };
        let recorded = states(&sink);
        assert!(
            recorded.contains(&("kit:gathering".to_owned(), "posted".to_owned()))
                && recorded.contains(&("kit:gathering".to_owned(), "planned".to_owned())),
            "{recorded:?}"
        );
        // The next frame carries the baskets: the demand is fulfilled.
        let mut next = a_view();
        next.snapshot.header.tick += 1;
        for tier in &mut next.snapshot.populations[0].kit_tiers {
            if tier.kit_id == "gathering" {
                tier.forage_carry_per_worker_biomass = 8.0;
            }
        }
        let mut sink = VecSink::default();
        brain.decide(&next, &mut rng(), &mut sink);
        assert!(
            states(&sink).contains(&("kit:gathering".to_owned(), "fulfilled".to_owned())),
            "{:?}",
            states(&sink)
        );
    }

    /// ⛔ **A REBUILT WORLD PLAYS ON ITS FIRST TICK.** Dropping the plan is half the job: the
    /// orchestrator still held the old world's `since_turn`, so at the new epoch's tick 0 no
    /// re-plan was due, `plan_for` fell back to `Plan::pass_through` — no budget, no priority —
    /// and the seat proposed nothing at all until the old cadence would have come round.
    #[test]
    fn a_full_frame_earlier_than_the_plan_drops_it_and_the_band_acts_at_the_new_epoch() {
        let profiles = AiProfiles::builtin();
        let mut brain =
            UtilityBrain::build(FACTION, &profiles, "forager", DEFAULT_DIFFICULTY, &[]).unwrap();
        let mut sink = VecSink::default();
        brain.decide(&a_view(), &mut rng(), &mut sink);
        assert!(brain.plan.is_some());

        // The rebuild: a full frame at tick 0 of a world the standing plan is later than.
        let rebuilt_tick = 0;
        brain.on_full_frame(rebuilt_tick);
        assert!(
            brain.plan.is_none(),
            "a rollback before the plan forgets it"
        );

        let mut rebuilt = a_view();
        rebuilt.snapshot.header.tick = rebuilt_tick;
        let mut sink = VecSink::default();
        let commands = brain.decide(&rebuilt, &mut rng(), &mut sink);
        let plan = sink
            .0
            .iter()
            .find_map(|record| match record {
                DecisionRecord::Plan(plan) => Some(plan),
                _ => None,
            })
            .expect("the first tick of the new epoch re-plans");
        assert_eq!(plan.since_tick, rebuilt_tick);
        assert!(
            plan.budgets.values().any(|share| *share > 0.0),
            "a pass-through plan funds nobody: {:?}",
            plan.budgets
        );
        assert!(
            commands
                .iter()
                .any(|command| matches!(command, CommandPayload::AssignLabor { .. })),
            "the band puts its idle hands to work on the new world's first tick"
        );
    }
}
