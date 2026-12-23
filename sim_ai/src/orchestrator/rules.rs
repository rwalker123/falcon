//! **`RulesOrchestrator`** — the standing orchestrator (`docs/plan_ai_driver.md` §3,
//! `docs/plan_ai_opponents.md` §4).
//!
//! **The stances** are the profile's primary set plus `Military` while a trigger holds
//! ([`super::triggers`]: a threat, a planned attack). **The budgets** are equal worker shares over
//! the worker-spending specialists on the roster (`Food`, `Land`); `Dealings` and `War` spend no
//! workers and get none. **The priorities** are `Food` and `Land` at 1, `War` at 1 while Military
//! is active and 0 otherwise. **The goals**: `Food`'s are the active stances' purposes
//! (`tuning.purposes`) over the profile's `modifiers.reserve_turns`; `War`'s are the war the
//! triggers call for — an attack on the planned band or a defence against the strongest threat —
//! and the army it wants, absent when nothing does. An alarm is answered by moving
//! `tuning.alarm_budget_shift` of worker share to the alarming specialist, taken from the others
//! in proportion to what they hold, for **one cadence** — the next cadence plan reverts it.
//!
//! It re-plans when `tick − since_turn ≥ goal_cadence_turns`, when an alarm arrived since the last
//! plan, **or on the turn a trigger starts or clears** (the active stances or the war goals the
//! rules would now write differ from the plan in force). Its stance therefore moves only with the
//! triggers: `orchestrator.stance_switches_per_100_turns` counts trigger shifts.
//!
//! **The outfit resolution** ([`Orchestrator::outfit`]): the kit demands ranked by
//! `priority`, ties by requester id, walked granting `min(asked, what the carry left can
//! hold)` — **one carry budget** (`loadoutWindow.carryCapacity`), a kit weighing its items ×
//! `openingLoadout.itemCarryWeight` and a material unit its `MaterialDefState.carryWeight`, the exact load the
//! sim refuses an order on — and on a splinter's take, also capped by the parent's supply of
//! **every item** the kit lists; two demands for one kit coalesced into one line. On a grant
//! window **the campaign pre-fill fills whatever carry the demands leave**
//! (`opening_loadout.material_defaults`, the sim's own suggestion, scaled to the units the carry
//! left can hold in its own proportions and floored — [`prefill_over`]). Never a `none` kit, a kit
//! the roster does not name, or a load above the carry: the sim refuses the whole order for any of
//! them. **Every grant under the ask says why** ([`Grant`]): a demand the carry cannot reach at
//! all is declined, one it reaches partly is trimmed — and a craft demand is declined
//! `no crafter yet`, because nothing runs a bench for the seat.

use std::collections::BTreeMap;

use sim_runtime::{BandLoadoutWindowState, OpeningMaterialDefaultState, PopulationCohortState};

use super::llm::NO_ATTACK;
use super::triggers::{read_threat, AttackState, PlannedAttack, ThreatState};
use super::{
    Alarm, Budget, Engage, FoodGoals, Goals, Orchestrator, Outfit, Plan, Stance, VictoryOrder,
    WarAim, WarGoals, SOURCE_RULES,
};
use crate::board::{Entry, Grant, Resource, BARE_KIT_ID};
use crate::profile::{AiProfile, FoodPurpose, Purposes, Tuning, WarTuning};
use crate::specialists::targeting::{any_unit_away, any_unit_away_on, Targeting};
use crate::specialists::war::SPECIALIST_WAR;
use crate::specialists::{SpecialistId, SPECIALIST_FOOD, SPECIALIST_LAND};
use crate::view::{SeatMemory, SeatView};

/// A grant window: `parent_band_id` is `0` — *"`0` — a GRANT window. The picks mint gear, capped
/// by `carry_capacity`"* (`BandLoadoutWindowState`); non-zero is a take on that band, capped by
/// the parent's supply as well.
const GRANT_WINDOW: u64 = 0;

/// **Why a grant fell short**, as the board records it.
pub const DECLINED_NO_CRAFTER: &str = "no crafter yet";
/// A craft demand on a band whose bench has auto-craft on: `Craft` runs the bench, so the ask is
/// recorded and left to it.
pub const DECLINED_AUTO_CRAFT: &str = "auto-craft decides";
pub const DECLINED_BARE_KIT: &str = "the bare kit is never a line";
pub const DECLINED_UNKNOWN_KIT: &str = "not on the kit roster";
pub const DECLINED_CARRY: &str = "carry spent";
pub const DECLINED_PARENT_SUPPLY: &str = "parent cannot supply";
pub const DECLINED_NOT_PICKABLE: &str = "not on the pick list";

/// The grant for `asked` against `cap`, with the reason when it falls short.
fn grant_against(asked: u32, cap: u32, short_because: &str) -> Grant {
    let granted = asked.min(cap);
    if granted == 0 {
        Grant::declined(short_because)
    } else if granted < asked {
        Grant::trimmed(
            granted,
            format!("trimmed from {asked} to {granted}: {short_because}"),
        )
    } else {
        Grant::whole(granted)
    }
}

/// **What one unit of material `id` weighs on a carrier's back**, off the frame's material catalog
/// (`MaterialDefState::carry_weight`, `materials.json` `weight`, the one weight table every mover
/// reads). The catalog is the whole roster, so a material it lacks is a bug in the frame: the AI
/// process must not crash on it, so it logs a warning and prices it at 0 (skipped from the load).
fn material_weight(view: &SeatView, id: &str) -> f32 {
    match view.snapshot.materials.iter().find(|def| def.id == id) {
        Some(def) => def.carry_weight,
        None => {
            tracing::warn!(
                material = id,
                "material missing from the frame's catalog; weighing it 0"
            );
            0.0
        }
    }
}

/// **The campaign pre-fill over the carry load left**: each default row scaled by
/// `min(1, load_left / the defaults' load)` and floored — proportional on load, remainder unspent,
/// the sim's own `fit_to_carry` rule — so a grant that spent part of its carry on what a specialist
/// asked for still carries the sim's suggestion for the rest, in the suggestion's own mix.
/// Clamping row by row instead spent the whole budget on the first rows and none on the last;
/// skipping the pre-fill when anything was asked left a third of the budget on the table.
fn prefill_over(
    defaults: &[OpeningMaterialDefaultState],
    load_left: f32,
    weight_of: impl Fn(&str) -> f32,
) -> Vec<(String, u32)> {
    let total: f32 = defaults
        .iter()
        .map(|row| row.units as f32 * weight_of(&row.material_id))
        .sum();
    if total <= 0.0 || load_left <= 0.0 {
        return Vec::new();
    }
    let scale = (load_left / total).min(1.0);
    defaults
        .iter()
        .map(|row| {
            (
                row.material_id.clone(),
                (row.units as f32 * scale).floor() as u32,
            )
        })
        .filter(|(_, units)| *units > 0)
        .collect()
}

/// Add `units` of `id` to a coalesced line list.
fn coalesce(lines: &mut Vec<(String, u32)>, id: &str, units: u32) {
    match lines.iter_mut().find(|(held, _)| held == id) {
        Some((_, held)) => *held += units,
        None => lines.push((id.to_owned(), units)),
    }
}

/// The priority of a specialist the plan funds at face value.
const PRIORITY_ON: f32 = 1.0;
/// The priority of `War` while Military is not active: nothing new is started under it.
const PRIORITY_OFF: f32 = 0.0;
/// The worker-spending specialists, in the order the budgets name them: `Dealings` and `War` spend
/// no workers and get no budget.
const WORKER_SPENDERS: [SpecialistId; 2] = [SPECIALIST_FOOD, SPECIALIST_LAND];

/// **What the circumstances call for at one tick**: the active stances, the triggers behind any
/// shift, and the war goals.
#[derive(Debug, Clone, PartialEq)]
struct Situation {
    stances: Vec<Stance>,
    triggers: Vec<String>,
    war: Option<WarGoals>,
}

/// **What a goal layer that is not the rules chooses** and the rules write into the plan: the
/// army the people wants under arms, and the food goals that serve its purposes.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct ModelChoice {
    /// The army the model wants; `None` leaves the rules' sizing.
    pub army_wanted: Option<u32>,
    pub after_win: VictoryOrder,
    pub engage: Engage,
    /// The model's food goals; `None` leaves the rules' purposes.
    pub food: Option<FoodGoals>,
}

impl ModelChoice {
    /// The choice a fallback keeps: how a war is fought stays, the army and the food goals are the
    /// rules' again.
    pub(crate) fn style_only(self) -> Self {
        Self {
            army_wanted: None,
            food: None,
            ..self
        }
    }
}

/// **The military picture at one tick**, as the LLM digest tells it: the stances in force, the
/// triggers behind any shift, the planned attack in force and the rest timer.
#[derive(Debug, Clone)]
pub struct MilitaryState {
    pub stances: Vec<Stance>,
    pub triggers: Vec<String>,
    pub attack: Option<PlannedAttack>,
    /// Turns until the people may plan another attack, while the rest timer runs.
    pub rest_left: Option<u64>,
    pub targeting: Targeting,
}

pub struct RulesOrchestrator {
    faction: u32,
    /// Whether a model, not the rules, chooses the planned attack's target (`--orchestrator llm`):
    /// the rules then never plan one themselves but keep its lifecycle.
    model_attacks: bool,
    /// The specialists the plan funds.
    enabled: Vec<SpecialistId>,
    goal_cadence_turns: u64,
    alarm_budget_shift: f32,
    threat_clear_turns: u32,
    attack_rest_turns: u32,
    purposes: Purposes,
    war: WarTuning,
    threat: ThreatState,
    attack: AttackState,
    current: Option<Plan>,
}

impl RulesOrchestrator {
    pub fn new(
        faction: u32,
        enabled: &[SpecialistId],
        goal_cadence_turns: u64,
        tuning: &Tuning,
    ) -> Self {
        Self {
            faction,
            model_attacks: false,
            enabled: enabled.to_vec(),
            goal_cadence_turns,
            alarm_budget_shift: tuning.alarm_budget_shift,
            threat_clear_turns: tuning.threat_clear_turns,
            attack_rest_turns: tuning.attack_rest_turns,
            purposes: tuning.purposes,
            war: tuning.war(),
            threat: ThreatState::default(),
            attack: AttackState::default(),
            current: None,
        }
    }

    /// The same orchestrator with the planned attack's target left to a model: the rules never
    /// plan an attack, but the one a model sets lives and ends by the rules' lifecycle.
    pub(crate) fn with_model_attacks(mut self) -> Self {
        self.model_attacks = true;
        self
    }

    /// Turns a plan stands before it is re-made.
    pub(crate) fn goal_cadence_turns(&self) -> u64 {
        self.goal_cadence_turns
    }

    /// **Read the frame's triggers into the orchestrator's memory** — once per turn, before a plan
    /// is asked for: the threat seen now refreshes the threat's clock; the planned attack takes
    /// its next step.
    pub(crate) fn sense(&mut self, view: &SeatView, profile: &AiProfile, tick: u64) {
        let seen = read_threat(view, self.faction, self.war.reach_tiles);
        self.threat.observe(tick, seen);
        let targeting = self.targeting(profile);
        let may_plan =
            !self.model_attacks && profile.behaviors.will_raid && profile.modifiers.expansionist;
        self.attack
            .step(view, &targeting, tick, may_plan, self.attack_rest_turns);
    }

    fn targeting(&self, profile: &AiProfile) -> Targeting {
        Targeting::new(self.faction, self.war, profile.modifiers.fight_odds)
    }

    /// Whether the threat trigger holds at `tick`.
    pub(crate) fn threat_holds(&self, tick: u64) -> bool {
        self.threat.holding(tick, self.threat_clear_turns).is_some()
    }

    /// Whether what the circumstances call for at `tick` (with a model's `choice` over it) differs
    /// from `plan` in the stances or the war goals: a trigger started or cleared.
    pub(crate) fn differs_from(
        &self,
        plan: &Plan,
        profile: &AiProfile,
        tick: u64,
        model: Option<&ModelChoice>,
    ) -> bool {
        let now = self.situation(profile, tick, model);
        plan.stances != now.stances || plan.war_goals() != now.war
    }

    /// **The military picture at `tick`**: what the LLM digest tells of the stances in force, the
    /// triggers, the planned attack and the rest timer.
    pub(crate) fn military_state(&self, profile: &AiProfile, tick: u64) -> MilitaryState {
        let situation = self.situation(profile, tick, None);
        let attack = self.attack.attack.clone();
        let rest_left = match (&attack, self.attack.last_end) {
            (None, Some(end)) => {
                let over = end + u64::from(self.attack_rest_turns);
                (over > tick).then(|| over - tick)
            }
            _ => None,
        };
        MilitaryState {
            stances: situation.stances,
            triggers: situation.triggers,
            attack,
            rest_left,
            targeting: self.targeting(profile),
        }
    }

    /// **The people's planned attack as a model chose it** (`band`, `0` for none): validated
    /// against what the rules know, with every change of the model's word noted in `clamped`.
    /// The attack's lifecycle stays the rules': it holds while its target qualifies or a unit is
    /// away, is made once all are home again, and is dropped when its target no longer qualifies.
    ///
    /// - a band the people cannot attack (it will not raid, the band is not a target in reach, or
    ///   no band of its own can raise the army a fight with it wants) is `0` and leaves an attack
    ///   in force untouched: only the model's own `0` drops one;
    /// - a new attack while the rest timer runs is `0`;
    /// - the attack in force while a unit is away on it is kept, whatever the model says;
    /// - otherwise the model's word sets, switches or drops the attack.
    pub(crate) fn choose_attack(
        &mut self,
        view: &SeatView,
        profile: &AiProfile,
        tick: u64,
        band: u64,
        clamped: &mut Vec<String>,
    ) {
        let targeting = self.targeting(profile);
        let away = any_unit_away(view);
        let in_force = self.attack.attack.as_ref().map(|attack| attack.band);
        let engaged = away || self.attack.attack.as_ref().is_some_and(|a| a.launched);
        let mut band = band;
        // A band the rules refused is not the model saying 0: an attack in force survives it.
        let mut refused = false;
        if band != NO_ATTACK && in_force != Some(band) {
            if !profile.behaviors.will_raid {
                clamped.push(format!(
                    "attack_band {band} -> 0: this people does not raid"
                ));
                band = 0;
                refused = true;
            } else if !targeting.candidates(view).iter().any(|c| c.band == band) {
                clamped.push(format!("attack_band {band} -> 0: not a target in reach"));
                band = 0;
                refused = true;
            } else if targeting.best_from_own(view, Some(band)).is_none() {
                clamped.push(format!(
                    "attack_band {band} -> 0: no band of yours can raise the army it wants"
                ));
                band = 0;
                refused = true;
            } else if in_force.is_none() && self.military_state(profile, tick).rest_left.is_some() {
                clamped.push(format!(
                    "attack_band {band} -> 0: the people is resting from its last attack"
                ));
                band = 0;
                refused = true;
            }
        }
        match (in_force, band) {
            (Some(_), NO_ATTACK) if refused => {}
            (Some(held), wanted) if wanted == held => {}
            (Some(held), wanted) if engaged => {
                clamped.push(format!(
                    "attack_band {wanted} -> {held}: a unit is away on that attack"
                ));
            }
            (Some(_), NO_ATTACK) => {
                self.attack.attack = None;
                self.attack.last_end = Some(tick);
            }
            (Some(_), wanted) | (None, wanted) if wanted != NO_ATTACK => {
                if let Some((_, target)) = targeting.best_from_own(view, Some(wanted)) {
                    self.attack.attack = Some(PlannedAttack {
                        band: wanted,
                        size: target.size,
                        army_wanted: target.army_wanted,
                        since_tick: tick,
                        launched: any_unit_away_on(view, wanted),
                    });
                }
            }
            _ => {}
        }
    }

    /// **What the circumstances call for at `tick`**: the profile's primary stances plus Military
    /// while a trigger holds, the triggers in force, and the war goals they set.
    fn situation(&self, profile: &AiProfile, tick: u64, model: Option<&ModelChoice>) -> Situation {
        let threat = self.threat.holding(tick, self.threat_clear_turns);
        let attack = self.attack.attack.as_ref();
        let mut stances = profile.stances.clone();
        if threat.is_some() || attack.is_some() {
            stances.push(Stance::Military);
        }
        stances.sort();
        stances.dedup();
        let mut triggers = Vec::new();
        triggers.extend(threat.map(|threat| threat.describe()));
        triggers.extend(attack.map(|attack| attack.describe()));
        let targeting = self.targeting(profile);
        let against_threat =
            threat.map(|threat| targeting.army_wanted_against_warriors(threat.warriors));
        let army_wanted = match model.and_then(|choice| choice.army_wanted) {
            None => {
                let against_target = attack.map(|attack| attack.army_wanted);
                against_threat.into_iter().chain(against_target).max()
            }
            // The model's army, never under the floor of a war, never talked out of defence and
            // never under what the planned attack's own fight wants (a smaller party would be
            // rejected by the target reading and nothing would be raised).
            Some(asked) => (threat.is_some() || attack.is_some()).then(|| {
                let wanted = if asked == 0 {
                    against_threat.unwrap_or(0)
                } else {
                    asked
                };
                let against_target = attack.map_or(0, |attack| attack.army_wanted);
                wanted
                    .max(against_target)
                    .max(self.war.min_warriors_to_raid)
            }),
        };
        // The rules fight armies at the profile's odds and take the order a people's character
        // calls for; a model's choice replaces both.
        let (after_win, engage) = model.map_or(
            (
                VictoryOrder::default_for(profile.modifiers.expansionist),
                Engage::Cautious,
            ),
            |choice| (choice.after_win, choice.engage),
        );
        let (engage_armies, army_odds) = engage.odds(profile.modifiers.fight_odds);
        let war = army_wanted.map(|army_wanted| WarGoals {
            aim: attack.map_or(WarAim::Defend, |attack| WarAim::Attack {
                band: attack.band,
            }),
            army_wanted,
            after_win,
            engage_armies,
            army_odds,
        });
        Situation {
            stances,
            triggers,
            war,
        }
    }

    /// **`Food`'s goals under `stances`**: under Growth, growth's purpose; otherwise the largest
    /// net income and the highest rung over the active stances' purposes. The runway is always the
    /// profile's reserve.
    fn food_goals(&self, profile: &AiProfile, stances: &[Stance]) -> FoodGoals {
        let purpose = if stances.contains(&Stance::Growth) {
            self.purposes.of(Stance::Growth)
        } else {
            let mut held = stances.iter().map(|stance| self.purposes.of(*stance));
            let first = held.next().expect("a plan holds at least one stance");
            held.fold(first, |best, purpose| FoodPurpose {
                net_income_per_turn: best.net_income_per_turn.max(purpose.net_income_per_turn),
                ground_rung: best.ground_rung.max(purpose.ground_rung),
            })
        };
        FoodGoals::from_purpose(&purpose, profile.modifiers.reserve_turns)
    }

    /// The plan the circumstances call for at `tick` with no alarm answered — what every plan this
    /// crate adopts starts from (the model's fills in over it).
    pub(crate) fn base_standing_plan(&self, profile: &AiProfile, tick: u64) -> Plan {
        self.plan_with(profile, tick, None)
    }

    /// The plan the circumstances call for at `tick`, with a model's `choice` of army and food
    /// goals written over the rules' where it is given.
    pub(crate) fn plan_with(
        &self,
        profile: &AiProfile,
        tick: u64,
        model: Option<&ModelChoice>,
    ) -> Plan {
        let situation = self.situation(profile, tick, model);
        let spenders: Vec<SpecialistId> = WORKER_SPENDERS
            .into_iter()
            .filter(|specialist| self.enabled.contains(specialist))
            .collect();
        let share = 1.0 / spenders.len() as f32;
        let budgets = spenders
            .iter()
            .map(|specialist| {
                (
                    *specialist,
                    Budget {
                        worker_share: share,
                    },
                )
            })
            .collect();
        let mut priorities: BTreeMap<SpecialistId, f32> = spenders
            .iter()
            .map(|specialist| (*specialist, PRIORITY_ON))
            .collect();
        let military = situation.stances.contains(&Stance::Military);
        priorities.insert(
            SPECIALIST_WAR,
            if military { PRIORITY_ON } else { PRIORITY_OFF },
        );
        let mut goals = BTreeMap::new();
        if self.enabled.contains(&SPECIALIST_FOOD) {
            let food = model
                .and_then(|choice| choice.food)
                .unwrap_or_else(|| self.food_goals(profile, &situation.stances));
            goals.insert(SPECIALIST_FOOD, Goals::Food(food));
        }
        if let Some(war) = situation.war {
            goals.insert(SPECIALIST_WAR, Goals::War(war));
        }
        let primary = profile
            .stances
            .iter()
            .map(|stance| stance.as_str())
            .collect::<Vec<_>>()
            .join(super::STANCE_TOKEN_JOINER);
        let mut reason = format!("{primary} people");
        if military && !profile.stances.contains(&Stance::Military) {
            reason.push_str(&format!(
                "; military while {}",
                situation.triggers.join("; ")
            ));
        } else if !situation.triggers.is_empty() {
            reason.push_str(&format!("; {}", situation.triggers.join("; ")));
        }
        Plan {
            stances: situation.stances,
            triggers: situation.triggers,
            budgets,
            priorities,
            goals,
            since_turn: tick,
            reason,
            source: SOURCE_RULES,
        }
    }

    /// Answer `alarms` on `plan`: the most recent alarm's specialist is handed the budget shift,
    /// and the reason says so. Returns whether the plan moved.
    pub(crate) fn shift_for_alarms(&self, plan: &mut Plan, alarms: &[Alarm]) -> bool {
        let Some(alarm) = alarms.last() else {
            return false;
        };
        Self::shift_toward(plan, alarm.specialist, self.alarm_budget_shift);
        plan.reason.push_str(&format!(
            "; {} moved {} of the budget to {}",
            alarm.kind.as_str(),
            self.alarm_budget_shift,
            alarm.specialist
        ));
        true
    }

    /// **The plan this orchestrator adopts at `tick`**: the circumstances' plan, with the most
    /// recent alarm's specialist handed the budget shift (it wins; one cadence later the base plan
    /// is back). `plan` adopts exactly this; the LLM probe (`llm::fallback_plan`) reads it as the
    /// plan to compare a model's against.
    pub(crate) fn standing_plan(&self, profile: &AiProfile, tick: u64, alarms: &[Alarm]) -> Plan {
        let mut plan = self.base_standing_plan(profile, tick);
        self.shift_for_alarms(&mut plan, alarms);
        plan
    }

    /// Move `alarm_budget_shift` of share to `to`, from the others in proportion to their holding.
    fn shift_toward(plan: &mut Plan, to: SpecialistId, shift: f32) {
        let others: f32 = plan
            .budgets
            .iter()
            .filter(|(id, _)| **id != to)
            .map(|(_, budget)| budget.worker_share)
            .sum();
        if others <= 0.0 || !plan.budgets.contains_key(to) {
            return;
        }
        let moved = shift.min(others);
        for (id, budget) in plan.budgets.iter_mut() {
            if *id == to {
                budget.worker_share += moved;
            } else {
                budget.worker_share -= moved * (budget.worker_share / others);
            }
        }
    }
}

impl Orchestrator for RulesOrchestrator {
    fn plan(
        &mut self,
        view: &SeatView,
        _memory: &SeatMemory,
        profile: &AiProfile,
        alarms: &[Alarm],
    ) -> Option<Plan> {
        let tick = view.snapshot.header.tick;
        self.sense(view, profile, tick);
        let due = match &self.current {
            None => true,
            Some(plan) => tick.saturating_sub(plan.since_turn) >= self.goal_cadence_turns,
        };
        // A trigger that started or cleared: what the rules would write now differs from the plan
        // in force in the stances or the war it calls for.
        let shifted = self.current.as_ref().is_some_and(|plan| {
            let now = self.situation(profile, tick, None);
            plan.stances != now.stances || plan.war_goals() != now.war
        });
        if !due && !shifted && alarms.is_empty() {
            return None;
        }
        let plan = self.standing_plan(profile, tick, alarms);
        self.current = Some(plan.clone());
        Some(plan)
    }

    /// Drop a plan the new epoch is earlier than, so the very next `plan` is due at the new tick
    /// rather than waiting out a `since_turn` from a world that no longer exists; and the trigger
    /// state stamped after `tick` with it.
    fn forget_after(&mut self, tick: u64) {
        if self
            .current
            .as_ref()
            .is_some_and(|plan| plan.since_turn > tick)
        {
            self.current = None;
        }
        self.threat.forget_after(tick);
        self.attack.forget_after(tick);
    }

    fn outfit(
        &mut self,
        view: &SeatView,
        _profile: &AiProfile,
        band: &PopulationCohortState,
        window: &BandLoadoutWindowState,
        demands: &[&Entry],
    ) -> Outfit {
        let mut order: Vec<usize> = (0..demands.len()).collect();
        order.sort_by(|&a, &b| {
            demands[b]
                .demand
                .priority
                .total_cmp(&demands[a].demand.priority)
                .then_with(|| demands[a].demand.requester.cmp(demands[b].demand.requester))
        });
        let is_take = window.parent_band_id != GRANT_WINDOW;
        // **One carry budget for kits and materials alike**, weighed exactly as the sim weighs an
        // order: a kit at its items × `itemCarryWeight`, a material unit at its own `carryWeight` (the material catalog).
        let item_weight = view.snapshot.opening_loadout.item_carry_weight;
        // **A splinter keeps the food its default gave it.** A split loads goods first and food fills
        // the room they leave (`BandLoadoutWindowState::food_carried`), so spending that room on
        // goods would hand the food back to the parent; the goods budget is what the food left.
        // The opening band carries no food share, so its whole carry is goods.
        let mut carry_left = (window.carry_capacity - window.food_carried).max(0.0);
        // How many units of `weight` the carry left can hold. A weightless unit is never bound by
        // the carry, so it answers the whole ask.
        let units_carried = |carry_left: f32, weight: f32, asked: u32| -> u32 {
            if weight <= 0.0 {
                asked
            } else {
                (carry_left.max(0.0) / weight).floor() as u32
            }
        };
        // A take's caps: `BandLoadoutSupplyRowState` is *"One cap row … how many units of `id`
        // this take may claim"*, keyed per **item** — *"A kit row cannot be capped on its own …
        // what the sim validates is the expanded item list, whole"* — so a kit's cap is the
        // minimum over its items, and every kit granted draws its items down.
        let mut item_supply: BTreeMap<&str, u32> = window
            .parent_item_supply
            .iter()
            .map(|row| (row.id.as_str(), row.units))
            .collect();
        let mut material_supply: BTreeMap<&str, u32> = window
            .parent_material_supply
            .iter()
            .map(|row| (row.id.as_str(), row.units))
            .collect();
        let mut grants: Vec<(Resource, Grant)> = demands
            .iter()
            .map(|entry| {
                (
                    entry.demand.resource.clone(),
                    Grant::declined(DECLINED_CARRY),
                )
            })
            .collect();
        let mut kits = Vec::new();
        let mut materials = Vec::new();
        for index in order {
            let demand = &demands[index].demand;
            match &demand.resource {
                Resource::Kit(id) => {
                    if id == BARE_KIT_ID {
                        grants[index].1 = Grant::declined(DECLINED_BARE_KIT);
                        continue;
                    }
                    let Some(kit) = view.snapshot.kits.iter().find(|kit| &kit.id == id) else {
                        grants[index].1 = Grant::declined(DECLINED_UNKNOWN_KIT);
                        continue;
                    };
                    let kit_weight = kit.item_ids.len() as f32 * item_weight;
                    let carry_cap = units_carried(carry_left, kit_weight, demand.amount);
                    let supply_cap = if is_take {
                        kit.item_ids
                            .iter()
                            .map(|item| item_supply.get(item.as_str()).copied().unwrap_or(0))
                            .min()
                            .unwrap_or(0)
                    } else {
                        u32::MAX
                    };
                    let (cap, short_because) = if supply_cap < carry_cap {
                        (supply_cap, DECLINED_PARENT_SUPPLY)
                    } else {
                        (carry_cap, DECLINED_CARRY)
                    };
                    let grant = grant_against(demand.amount, cap, short_because);
                    let granted = grant.granted;
                    grants[index].1 = grant;
                    if granted == 0 {
                        continue;
                    }
                    if is_take {
                        for item in &kit.item_ids {
                            if let Some(units) = item_supply.get_mut(item.as_str()) {
                                *units -= granted;
                            }
                        }
                    }
                    carry_left -= granted as f32 * kit_weight;
                    coalesce(&mut kits, id, granted);
                }
                Resource::Material(id) => {
                    let carry_cap =
                        units_carried(carry_left, material_weight(view, id), demand.amount);
                    let (cap, short_because) = if is_take {
                        let supply_cap = material_supply.get(id.as_str()).copied().unwrap_or(0);
                        if supply_cap < carry_cap {
                            (supply_cap, DECLINED_PARENT_SUPPLY)
                        } else {
                            (carry_cap, DECLINED_CARRY)
                        }
                    } else if view
                        .snapshot
                        .opening_loadout
                        .pickable_materials
                        .contains(id)
                    {
                        (carry_cap, DECLINED_CARRY)
                    } else {
                        (0, DECLINED_NOT_PICKABLE)
                    };
                    let grant = grant_against(demand.amount, cap, short_because);
                    let granted = grant.granted;
                    grants[index].1 = grant;
                    if granted == 0 {
                        continue;
                    }
                    if is_take {
                        if let Some(units) = material_supply.get_mut(id.as_str()) {
                            *units -= granted;
                        }
                    }
                    carry_left -= granted as f32 * material_weight(view, id);
                    coalesce(&mut materials, id, granted);
                }
                // The ask and its timing are recorded and nothing is crafted for it: a band whose
                // bench has auto-craft on leaves the choice to it; any other has no crafter.
                Resource::Craft { .. } => {
                    grants[index].1 = Grant::declined(if band.bench.auto {
                        DECLINED_AUTO_CRAFT
                    } else {
                        DECLINED_NO_CRAFTER
                    });
                }
            }
        }
        // A grant window: the campaign's own pre-fill over whatever carry the demands left, in its
        // own proportions. A splinter's take carries no pre-fill.
        if !is_take {
            let defaults = &view.snapshot.opening_loadout.material_defaults;
            for (id, units) in prefill_over(defaults, carry_left, |id| material_weight(view, id)) {
                coalesce(&mut materials, &id, units);
            }
        }
        Outfit {
            band: band.band_id,
            kits,
            materials,
            grants,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::instruments::decisions::GoalsRecord;
    use crate::orchestrator::AlarmKind;
    use crate::profile::{builtin_tuning, AiProfiles, DEFAULT_DIFFICULTY};
    use crate::specialists::{SPECIALIST_FOOD, SPECIALIST_LAND};
    use crate::view::SeatMemory;
    use sim_runtime::WorldSnapshot;

    const SHIFT: f32 = 0.25;
    const FACTION: u32 = 2;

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

    fn rules(enabled: &[SpecialistId]) -> RulesOrchestrator {
        RulesOrchestrator::new(FACTION, enabled, cadence(), builtin_tuning())
    }

    fn cadence() -> u64 {
        AiProfiles::builtin()
            .difficulty(DEFAULT_DIFFICULTY)
            .unwrap()
            .goal_cadence_turns
    }

    use crate::board::{Demand, DemandState};
    use crate::specialists::food::tests::{a_view, BAND, FORAGE_KIT, HUNT_KIT, HUNT_KIT_ITEM};
    use sim_runtime::{BandLoadoutSupplyRowState, KitOptionState, OpeningMaterialDefaultState};

    fn entry(requester: SpecialistId, resource: Resource, amount: u32, priority: f32) -> Entry {
        Entry {
            demand: Demand {
                requester,
                band: BAND,
                resource,
                amount,
                by_tick: 1,
                priority,
            },
            posted_tick: 1,
            state: DemandState::Posted,
        }
    }

    fn grant_window(carry_capacity: f32) -> BandLoadoutWindowState {
        BandLoadoutWindowState {
            open: true,
            carry_capacity,
            ..Default::default()
        }
    }

    /// Two kit demands over the carry: the higher-ranked (`priority × domain weight`) is granted
    /// whole and the other what is left; a `none` kit is never a line; a grant window nobody
    /// asked material for takes the campaign pre-fill over the carry the kits left, scaled in its
    /// own proportions (17 : 8 over the 19 units left of 30 is 12 : 6, floored).
    #[test]
    fn outfit_grants_in_priority_order_and_pre_fills_material_on_a_grant_window() {
        let mut orchestrator = rules(&[SPECIALIST_FOOD, SPECIALIST_LAND]);
        let mut view = a_view();
        view.snapshot.opening_loadout.material_defaults = vec![
            OpeningMaterialDefaultState {
                material_id: "fibre".to_owned(),
                units: 17,
            },
            OpeningMaterialDefaultState {
                material_id: "hide".to_owned(),
                units: 8,
            },
        ];
        let band = &view.snapshot.populations[0];
        // Land's scout kit at priority 0.5 ranks under Food's baskets at 1.0 and its spears at 0.8; a carry of 10 (each fixture kit weighs one item) covers 8 baskets and 2 of
        // the 3 spears, and no scout kit (the fixture roster does not carry one either).
        let entries = [
            entry(
                SPECIALIST_LAND,
                Resource::Kit("wayfinding".to_owned()),
                1,
                0.5,
            ),
            entry(
                SPECIALIST_FOOD,
                Resource::Kit(FORAGE_KIT.to_owned()),
                8,
                1.0,
            ),
            entry(SPECIALIST_FOOD, Resource::Kit(HUNT_KIT.to_owned()), 3, 0.8),
            entry(SPECIALIST_FOOD, Resource::Kit("none".to_owned()), 1, 1.0),
        ];
        let demands: Vec<&Entry> = entries.iter().collect();
        let outfit = orchestrator.outfit(&view, &forager(), band, &grant_window(10.0), &demands);
        assert_eq!(outfit.band, BAND);
        assert_eq!(
            outfit.kits,
            vec![(FORAGE_KIT.to_owned(), 8), (HUNT_KIT.to_owned(), 2)]
        );
        assert_eq!(
            outfit.grants,
            vec![
                (
                    Resource::Kit("wayfinding".to_owned()),
                    Grant::declined(DECLINED_UNKNOWN_KIT)
                ),
                (Resource::Kit(FORAGE_KIT.to_owned()), Grant::whole(8)),
                (
                    Resource::Kit(HUNT_KIT.to_owned()),
                    Grant::trimmed(2, format!("trimmed from 3 to 2: {DECLINED_CARRY}"))
                ),
                (
                    Resource::Kit("none".to_owned()),
                    Grant::declined(DECLINED_BARE_KIT)
                ),
            ]
        );
        assert!(
            outfit.materials.is_empty(),
            "the kits spent the whole carry"
        );
        // Thirty: the kits take 11, and the pre-fill fills the 19 left in its own mix.
        let outfit = orchestrator.outfit(&view, &forager(), band, &grant_window(30.0), &demands);
        assert_eq!(
            outfit.kits,
            vec![(FORAGE_KIT.to_owned(), 8), (HUNT_KIT.to_owned(), 3)]
        );
        assert_eq!(
            outfit.materials,
            vec![("fibre".to_owned(), 12), ("hide".to_owned(), 6)],
            "the pre-fill, scaled to the 19 units the kits left in its own mix"
        );
        // A material demand is capped by the budget and the pick list; a budget it spends whole
        // leaves no pre-fill.
        view.snapshot.opening_loadout.pickable_materials = vec!["bone".to_owned()];
        let entries = [
            entry(
                SPECIALIST_FOOD,
                Resource::Material("bone".to_owned()),
                25,
                1.0,
            ),
            entry(
                SPECIALIST_FOOD,
                Resource::Material("gold".to_owned()),
                1,
                1.0,
            ),
            entry(
                SPECIALIST_FOOD,
                Resource::Craft {
                    item: "hoes".to_owned(),
                    start_tick: 9,
                },
                4,
                1.0,
            ),
        ];
        let demands: Vec<&Entry> = entries.iter().collect();
        let band = &view.snapshot.populations[0];
        let outfit = orchestrator.outfit(&view, &forager(), band, &grant_window(20.0), &demands);
        assert_eq!(outfit.materials, vec![("bone".to_owned(), 20)]);
        assert_eq!(
            outfit.grants[0].1,
            Grant::trimmed(20, format!("trimmed from 25 to 20: {DECLINED_CARRY}"))
        );
        assert_eq!(
            outfit.grants[1].1,
            Grant::declined(DECLINED_NOT_PICKABLE),
            "not on the pick list"
        );
        assert_eq!(
            outfit.grants[2].1,
            Grant::declined(DECLINED_NO_CRAFTER),
            "a craft is recorded and declined; nothing crafts"
        );
        // The same ask on a band whose bench runs itself is left to auto-craft.
        let mut auto_band = band.clone();
        auto_band.bench.auto = true;
        let outfit =
            orchestrator.outfit(&view, &forager(), &auto_band, &grant_window(20.0), &demands);
        assert_eq!(outfit.grants[2].1, Grant::declined(DECLINED_AUTO_CRAFT));
    }

    /// **Demands first, the pre-fill over what is left.** Six bone asked of a carry of thirty with a
    /// pre-fill of bone 3 / fibre 17 / hide 8 (28): the six are granted, the 24 of carry left take
    /// the pre-fill at 24/28 — bone 2, fibre 14, hide 6, floored — so the line reads bone 8,
    /// fibre 14, hide 6; nothing is displaced and nothing is spent past the carry. A pre-fill
    /// smaller than what is left goes whole.
    #[test]
    fn outfit_fills_the_carry_the_demands_leave_with_the_pre_fill() {
        let mut orchestrator = rules(&[SPECIALIST_FOOD]);
        let mut view = a_view();
        let default = |id: &str, units: u32| OpeningMaterialDefaultState {
            material_id: id.to_owned(),
            units,
        };
        view.snapshot.opening_loadout.material_defaults =
            vec![default("bone", 3), default("fibre", 17), default("hide", 8)];
        view.snapshot.opening_loadout.pickable_materials =
            vec!["bone".to_owned(), "fibre".to_owned(), "hide".to_owned()];
        let entries = [entry(
            SPECIALIST_FOOD,
            Resource::Material("bone".to_owned()),
            6,
            1.0,
        )];
        let demands: Vec<&Entry> = entries.iter().collect();
        let band = &view.snapshot.populations[0];
        let outfit = orchestrator.outfit(&view, &forager(), band, &grant_window(30.0), &demands);
        assert_eq!(outfit.grants[0].1, Grant::whole(6));
        assert_eq!(
            outfit.materials,
            vec![
                ("bone".to_owned(), 8),
                ("fibre".to_owned(), 14),
                ("hide".to_owned(), 6)
            ]
        );
        assert!(
            outfit.materials.iter().map(|(_, units)| units).sum::<u32>() <= 30,
            "never past the budget"
        );
        // A carry of sixty: the pre-fill goes whole on top of the demand.
        let outfit = orchestrator.outfit(&view, &forager(), band, &grant_window(60.0), &demands);
        assert_eq!(
            outfit.materials,
            vec![
                ("bone".to_owned(), 9),
                ("fibre".to_owned(), 17),
                ("hide".to_owned(), 8)
            ]
        );
        assert_eq!(
            prefill_over(&[], 30.0, |_| 1.0),
            Vec::<(String, u32)>::new()
        );
        assert_eq!(
            prefill_over(&[default("hide", 8)], 0.0, |_| 1.0),
            Vec::new()
        );
    }

    /// A splinter's take is capped by the parent's supply of every item the kit lists — the
    /// sled both hunting kits carry is drawn down by the first grant — and takes no material
    /// pre-fill.
    #[test]
    fn outfit_caps_a_splinters_take_at_the_parents_supply_of_every_item() {
        let mut orchestrator = rules(&[SPECIALIST_FOOD]);
        let mut view = a_view();
        for kit in &mut view.snapshot.kits {
            if kit.id == HUNT_KIT {
                kit.item_ids.push("sled".to_owned());
            }
        }
        view.snapshot.kits.push(KitOptionState {
            id: "trapping".to_owned(),
            jobs: vec!["hunt".to_owned()],
            item_ids: vec!["traps".to_owned(), "sled".to_owned()],
            ..Default::default()
        });
        view.snapshot.opening_loadout.material_defaults = vec![OpeningMaterialDefaultState {
            material_id: "fibre".to_owned(),
            units: 17,
        }];
        let supply = |id: &str, units: u32| BandLoadoutSupplyRowState {
            id: id.to_owned(),
            units,
        };
        let window = BandLoadoutWindowState {
            open: true,
            parent_band_id: BAND,
            parent_item_supply: vec![
                supply(HUNT_KIT_ITEM, 6),
                supply("traps", 4),
                supply("sled", 5),
            ],
            carry_capacity: crate::specialists::food::tests::FIXTURE_BAND_CARRY,
            ..Default::default()
        };
        let entries = [
            entry(SPECIALIST_FOOD, Resource::Kit(HUNT_KIT.to_owned()), 9, 0.9),
            entry(
                SPECIALIST_FOOD,
                Resource::Kit("trapping".to_owned()),
                9,
                0.8,
            ),
        ];
        let demands: Vec<&Entry> = entries.iter().collect();
        let band = &view.snapshot.populations[0];
        let outfit = orchestrator.outfit(&view, &forager(), band, &window, &demands);
        // Spears cap the stalking kit at 5 (6 spears, 5 sleds); the trapping kit gets the 0
        // sleds left — nothing.
        assert_eq!(outfit.kits, vec![(HUNT_KIT.to_owned(), 5)]);
        assert_eq!(outfit.grants[1].1, Grant::declined(DECLINED_PARENT_SUPPLY));
        assert!(outfit.materials.is_empty(), "a splinter takes no pre-fill");
        // **And a take is capped by what the splinter can CARRY**: six of load holds three
        // two-item stalking kits whatever the parent holds, and the shortfall names the carry.
        let carried = BandLoadoutWindowState {
            carry_capacity: 6.0,
            ..window
        };
        let outfit = orchestrator.outfit(&view, &forager(), band, &carried, &demands);
        assert_eq!(outfit.kits, vec![(HUNT_KIT.to_owned(), 3)]);
        assert_eq!(
            outfit.grants[0].1,
            Grant::trimmed(3, format!("trimmed from 9 to 3: {DECLINED_CARRY}"))
        );
        // **And the food the default gave the splinter stays**: of a ten-load carry with four of
        // food already packed, the goods get six — three two-item kits, not five.
        let fed = BandLoadoutWindowState {
            carry_capacity: 10.0,
            food_share: 8.0,
            food_carried: 4.0,
            ..carried
        };
        let outfit = orchestrator.outfit(&view, &forager(), band, &fed, &demands);
        assert_eq!(outfit.kits, vec![(HUNT_KIT.to_owned(), 3)]);
    }

    #[test]
    fn budgets_are_equal_shares_over_the_worker_spenders_and_priorities_are_one() {
        let mut orchestrator = rules(&[SPECIALIST_FOOD, SPECIALIST_LAND]);
        let profile = forager();
        let memory = SeatMemory::default();
        let plan = orchestrator
            .plan(&view_at(1), &memory, &profile, &[])
            .expect("the first call plans");
        assert_eq!(plan.stances, vec![Stance::Growth]);
        assert_eq!(plan.stance_token(), "growth");
        assert!(plan.triggers.is_empty());
        assert_eq!(plan.worker_share(SPECIALIST_FOOD), 0.5);
        assert_eq!(plan.worker_share(SPECIALIST_LAND), 0.5);
        assert_eq!(
            plan.worker_share(SPECIALIST_WAR),
            0.0,
            "War spends no workers"
        );
        assert_eq!(plan.priority(SPECIALIST_FOOD), 1.0);
        assert_eq!(plan.priority(SPECIALIST_LAND), 1.0);
        assert_eq!(plan.priority(SPECIALIST_WAR), 0.0, "no Military, no war");
        assert_eq!(plan.war_goals(), None);
        assert_eq!(plan.since_turn, 1);
        assert_eq!(plan.source, SOURCE_RULES);
        assert_eq!(plan.reason, "growth people");
        // Only Food enabled: it holds the whole budget.
        let mut solo = rules(&[SPECIALIST_FOOD]);
        let plan = solo.plan(&view_at(1), &memory, &profile, &[]).unwrap();
        assert_eq!(plan.worker_share(SPECIALIST_FOOD), 1.0);
        assert_eq!(plan.worker_share(SPECIALIST_LAND), 0.0);
    }

    #[test]
    fn food_goals_are_the_active_purposes_over_the_profiles_reserve() {
        let memory = SeatMemory::default();
        let tuning = builtin_tuning();
        let profiles = AiProfiles::builtin();
        let ask = |id: &str| {
            let profile = profiles.profile(id).unwrap();
            rules(&[SPECIALIST_FOOD, SPECIALIST_LAND])
                .plan(&view_at(1), &memory, profile, &[])
                .unwrap()
                .food_goals()
                .expect("Food is funded")
        };
        let forager = ask("forager");
        let growth = tuning.purposes.growth;
        assert_eq!(forager.net_income_per_turn, growth.net_income_per_turn);
        assert_eq!(forager.ground_rung, growth.ground_rung);
        assert_eq!(
            forager.runway_turns,
            profiles.profile("forager").unwrap().modifiers.reserve_turns
        );
        let warband = ask("warband");
        assert_eq!(
            warband.net_income_per_turn, tuning.purposes.military.net_income_per_turn,
            "a military people holds only the food its purpose needs"
        );
        assert_eq!(warband.ground_rung, tuning.purposes.military.ground_rung);
        assert_eq!(
            warband.runway_turns,
            profiles.profile("warband").unwrap().modifiers.reserve_turns
        );
        // Two primary stances without Growth take the largest income and the highest rung.
        let mut both = profiles.profile("warband").unwrap().clone();
        both.stances = vec![Stance::Military, Stance::Trade];
        let plan = rules(&[SPECIALIST_FOOD])
            .plan(&view_at(1), &memory, &both, &[])
            .unwrap();
        let goals = plan.food_goals().unwrap();
        assert_eq!(
            goals.net_income_per_turn,
            tuning
                .purposes
                .military
                .net_income_per_turn
                .max(tuning.purposes.trade.net_income_per_turn)
        );
        assert_eq!(
            goals.ground_rung,
            tuning
                .purposes
                .military
                .ground_rung
                .max(tuning.purposes.trade.ground_rung)
        );
        // A plan without Food carries no goals; an alarm shifts budget, never the goals.
        let profile = forager_profile();
        let mut orchestrator = rules(&[SPECIALIST_FOOD, SPECIALIST_LAND]);
        let plan = orchestrator
            .plan(&view_at(1), &memory, &profile, &[])
            .unwrap();
        let goals = plan.food_goals().unwrap();
        let alarm = Alarm {
            specialist: SPECIALIST_LAND,
            kind: AlarmKind::LandShort,
            since_tick: 2,
        };
        let shifted = orchestrator
            .plan(&view_at(2), &memory, &profile, &[alarm])
            .unwrap();
        assert_eq!(shifted.food_goals(), Some(goals));
        let record = plan.goals_record();
        assert_eq!(record.len(), 1, "no war, no Land goals: {record:?}");
        let mut land_only = orchestrator_for_land();
        let plan = land_only.plan(&view_at(1), &memory, &profile, &[]).unwrap();
        assert_eq!(plan.food_goals(), None);
        assert_eq!(Plan::pass_through(1).food_goals(), None);
    }

    fn forager_profile() -> AiProfile {
        forager()
    }

    fn orchestrator_for_land() -> RulesOrchestrator {
        rules(&[SPECIALIST_LAND])
    }

    #[test]
    fn it_replans_on_its_cadence_and_not_before() {
        let mut orchestrator = rules(&[SPECIALIST_FOOD, SPECIALIST_LAND]);
        let profile = forager();
        let memory = SeatMemory::default();
        assert!(orchestrator
            .plan(&view_at(1), &memory, &profile, &[])
            .is_some());
        assert!(orchestrator
            .plan(&view_at(1 + cadence() - 1), &memory, &profile, &[])
            .is_none());
        let renewed = orchestrator
            .plan(&view_at(1 + cadence()), &memory, &profile, &[])
            .expect("the cadence came round");
        assert_eq!(renewed.since_turn, 1 + cadence());
    }

    #[test]
    fn an_alarm_shifts_budget_to_the_alarming_specialist_and_the_next_cadence_reverts_it() {
        let mut orchestrator = rules(&[SPECIALIST_FOOD, SPECIALIST_LAND]);
        let profile = forager();
        let memory = SeatMemory::default();
        let base = orchestrator
            .plan(&view_at(1), &memory, &profile, &[])
            .unwrap();
        let alarm = Alarm {
            specialist: SPECIALIST_LAND,
            kind: AlarmKind::LandShort,
            since_tick: 2,
        };
        let shifted = orchestrator
            .plan(&view_at(2), &memory, &profile, &[alarm])
            .expect("an alarm re-plans early");
        assert!(
            (shifted.worker_share(SPECIALIST_LAND) - (base.worker_share(SPECIALIST_LAND) + SHIFT))
                .abs()
                < 1e-6
        );
        let total: f32 = shifted.budgets.values().map(|b| b.worker_share).sum();
        assert!(
            (total - 1.0).abs() < 1e-6,
            "the shift is a transfer, not a grant"
        );
        assert_eq!(
            shifted.stances, base.stances,
            "an alarm never moves the stance"
        );
        let reverted = orchestrator
            .plan(&view_at(2 + cadence()), &memory, &profile, &[])
            .expect("the cadence came round");
        assert_eq!(reverted.budgets, base.budgets);
    }

    // ---- the triggers -------------------------------------------------------------------------

    use crate::view::VISIBILITY_ACTIVE;
    use sim_runtime::{PopulationCohortState, SightedArmyState, UnitState};

    const OWN_BAND: u64 = 10;
    const RIVAL_BAND: u64 = 50;
    const RASTER: u32 = 40;

    /// A world with one own band (able to field 10) and one rival band 3 tiles out.
    fn world(tick: u64) -> SeatView {
        let mut view = view_at(tick);
        let snapshot = &mut view.snapshot;
        snapshot.visibility_raster.width = RASTER;
        snapshot.visibility_raster.height = RASTER;
        snapshot.visibility_raster.samples = vec![VISIBILITY_ACTIVE; (RASTER * RASTER) as usize];
        snapshot.populations = vec![
            PopulationCohortState {
                band_id: OWN_BAND,
                faction: FACTION,
                size: 40,
                war_party_max: 10,
                ..Default::default()
            },
            PopulationCohortState {
                band_id: RIVAL_BAND,
                faction: 5,
                current_x: 3,
                size: 20,
                ..Default::default()
            },
        ];
        view
    }

    fn raiding(id: &str) -> AiProfile {
        AiProfiles::builtin().profile(id).unwrap().clone()
    }

    fn army_at(view: &mut SeatView, warriors: u32, x: u32) {
        view.snapshot.sighted_armies = vec![SightedArmyState {
            unit: 41,
            faction: 5,
            size_low: warriors,
            size_high: warriors,
            x,
            in_sight: true,
            ..Default::default()
        }];
    }

    /// **A threat shifts a growth people to Military, sizes the defence to the strongest army, and
    /// clears after the quiet turns** — each shift a re-plan on its own turn, off the cadence.
    #[test]
    fn a_threat_shifts_the_stance_to_military_and_clears_after_the_quiet_turns() {
        let memory = SeatMemory::default();
        let mut orchestrator = rules(&[SPECIALIST_FOOD, SPECIALIST_LAND]);
        let profile = forager(); // never raids: only the threat can shift it
        let calm = orchestrator
            .plan(&world(1), &memory, &profile, &[])
            .unwrap();
        assert_eq!(calm.stances, vec![Stance::Growth]);
        let mut threatened = world(2);
        army_at(&mut threatened, 6, 4);
        let plan = orchestrator
            .plan(&threatened, &memory, &profile, &[])
            .expect("a threat re-plans on the turn it starts");
        assert_eq!(plan.stance_token(), "growth+military");
        assert_eq!(plan.priority(SPECIALIST_WAR), 1.0);
        let wanted = (6.0 * profile.modifiers.fight_odds).ceil() as u32;
        assert_eq!(
            plan.war_goals(),
            Some(WarGoals::of_people(
                WarAim::Defend,
                wanted,
                &profile.modifiers
            ))
        );
        assert_eq!(plan.triggers.len(), 1);
        assert!(plan.triggers[0].starts_with("threat: army 41 (6 warriors) 4 hexes"));
        assert!(plan
            .reason
            .starts_with("growth people; military while threat:"));
        // Growth is still active, so the food goals are growth's.
        assert_eq!(
            plan.food_goals().unwrap().net_income_per_turn,
            builtin_tuning().purposes.growth.net_income_per_turn
        );
        // The army leaves: the trigger holds through the quiet turns, then clears — off cadence.
        let clear = u64::from(builtin_tuning().threat_clear_turns);
        assert!(clear < cadence(), "the clear is off the cadence");
        assert!(orchestrator
            .plan(&world(2 + clear - 1), &memory, &profile, &[])
            .is_none());
        let back = orchestrator
            .plan(&world(2 + clear), &memory, &profile, &[])
            .expect("the trigger cleared");
        assert_eq!(back.stances, vec![Stance::Growth]);
        assert!(back.triggers.is_empty() && back.war_goals().is_none());
        assert_eq!(back.priority(SPECIALIST_WAR), 0.0);
    }

    #[test]
    fn a_rewound_world_forgets_the_threat() {
        let memory = SeatMemory::default();
        let mut orchestrator = rules(&[SPECIALIST_FOOD]);
        let profile = forager();
        let mut threatened = world(30);
        army_at(&mut threatened, 6, 4);
        assert!(orchestrator
            .plan(&threatened, &memory, &profile, &[])
            .unwrap()
            .stances
            .contains(&Stance::Military));
        orchestrator.forget_after(1);
        let plan = orchestrator
            .plan(&world(1), &memory, &profile, &[])
            .unwrap();
        assert_eq!(plan.stances, vec![Stance::Growth]);
    }

    /// **An expansionist raiding people plans an attack on the target `War` would pick**, holds the
    /// plan while the target stands, ends it when a unit has gone and come home, and rests.
    #[test]
    fn an_expansionist_raider_plans_an_attack_makes_it_and_rests() {
        let memory = SeatMemory::default();
        let mut orchestrator = rules(&[SPECIALIST_FOOD, SPECIALIST_LAND]);
        let profile = raiding("rover");
        let plan = orchestrator
            .plan(&world(1), &memory, &profile, &[])
            .unwrap();
        assert_eq!(plan.stance_token(), "growth+military");
        assert_eq!(plan.triggers, vec!["planned attack: band 50 (size 20)"]);
        let goals = plan.war_goals().expect("an attack is a war goal");
        assert_eq!(goals.aim, WarAim::Attack { band: RIVAL_BAND });
        let people_per_warrior = builtin_tuning().war_people_per_warrior;
        assert_eq!(
            goals.army_wanted,
            ((20.0 / people_per_warrior * profile.modifiers.fight_odds).ceil() as u32)
                .max(builtin_tuning().war_min_warriors_to_raid)
        );
        let record = plan.goals_record();
        assert!(matches!(
            &record[SPECIALIST_WAR],
            GoalsRecord::War { aim, target_band: Some(RIVAL_BAND), .. } if aim == "attack"
        ));
        // A unit goes (no re-plan: nothing about the stances or the goals changed) ...
        let mut away = world(2);
        away.snapshot.army = vec![UnitState {
            id: 1,
            kind: "war_party".to_owned(),
            status: "marching".to_owned(),
            target_band: RIVAL_BAND,
            ..Default::default()
        }];
        assert!(orchestrator.plan(&away, &memory, &profile, &[]).is_none());
        // ... and comes home: the attack is made, the rover shifts back off Military.
        let home = orchestrator
            .plan(&world(3), &memory, &profile, &[])
            .expect("the attack ended");
        assert_eq!(home.stances, vec![Stance::Growth]);
        assert_eq!(home.war_goals(), None);
        // The rest: no new attack until attack_rest_turns have passed.
        let rest = u64::from(builtin_tuning().attack_rest_turns);
        assert!(orchestrator
            .plan(&world(3 + rest - 1), &memory, &profile, &[])
            .is_none_or(|plan| plan.war_goals().is_none()));
        let again = orchestrator
            .plan(&world(3 + rest), &memory, &profile, &[])
            .expect("rested: the next attack is planned");
        assert!(again.war_goals().is_some());
    }

    /// **A band the rules refuse is not a model's 0**: an attack in force stays, with no rest
    /// timer started; only the model's own 0 drops it.
    #[test]
    fn an_invalid_attack_band_leaves_the_attack_in_force_and_only_a_zero_drops_it() {
        let memory = SeatMemory::default();
        let mut orchestrator = rules(&[SPECIALIST_FOOD, SPECIALIST_LAND]);
        let profile = raiding("rover");
        orchestrator
            .plan(&world(1), &memory, &profile, &[])
            .unwrap();
        let view = world(2);
        let mut clamped = Vec::new();
        let not_a_band = RIVAL_BAND + 1000;
        orchestrator.choose_attack(&view, &profile, 2, not_a_band, &mut clamped);
        assert_eq!(clamped.len(), 1, "the clamp is still recorded");
        assert_eq!(
            orchestrator.attack.attack.as_ref().map(|a| a.band),
            Some(RIVAL_BAND),
            "the attack in force survives a band that is no target"
        );
        assert_eq!(orchestrator.attack.last_end, None, "no rest timer");
        orchestrator.choose_attack(&view, &profile, 3, NO_ATTACK, &mut Vec::new());
        assert_eq!(
            orchestrator.attack.attack, None,
            "the model's own 0 drops it"
        );
        assert_eq!(orchestrator.attack.last_end, Some(3));
    }

    /// A people that will not raid, or does not expand, never plans an attack however weak the
    /// neighbour; and a military people with no trigger holds no war goals.
    #[test]
    fn only_an_expansionist_raiding_people_plans_an_attack() {
        let memory = SeatMemory::default();
        for id in ["forager", "garrison", "trader"] {
            let profile = raiding(id);
            let plan = rules(&[SPECIALIST_FOOD])
                .plan(&world(1), &memory, &profile, &[])
                .unwrap();
            assert_eq!(plan.war_goals(), None, "{id}");
            assert!(plan.triggers.is_empty(), "{id}");
        }
        let warband = raiding("warband");
        assert!(rules(&[SPECIALIST_FOOD])
            .plan(&world(1), &memory, &warband, &[])
            .unwrap()
            .war_goals()
            .is_some());
        // A military people's War is already on its priority; with no trigger it holds no goals.
        let calm = {
            let mut view = world(1);
            view.snapshot.populations.pop();
            view
        };
        let plan = rules(&[SPECIALIST_FOOD])
            .plan(&calm, &memory, &warband, &[])
            .unwrap();
        assert_eq!(plan.stances, vec![Stance::Military]);
        assert_eq!(plan.priority(SPECIALIST_WAR), 1.0);
        assert_eq!(plan.war_goals(), None);
    }

    /// When both an attack and a threat hold, the aim is the attack and the army the larger.
    #[test]
    fn an_attack_and_a_threat_together_aim_at_the_attack_and_want_the_larger_army() {
        let memory = SeatMemory::default();
        let profile = raiding("warband");
        let mut view = world(1);
        let giants = 30;
        army_at(&mut view, giants, 4);
        let plan = rules(&[SPECIALIST_FOOD])
            .plan(&view, &memory, &profile, &[])
            .unwrap();
        let goals = plan.war_goals().unwrap();
        assert_eq!(goals.aim, WarAim::Attack { band: RIVAL_BAND });
        assert_eq!(
            goals.army_wanted,
            (giants as f32 * profile.modifiers.fight_odds).ceil() as u32
        );
        assert_eq!(plan.triggers.len(), 2);
        assert_eq!(plan.stances, vec![Stance::Military], "already primary");
    }
}
