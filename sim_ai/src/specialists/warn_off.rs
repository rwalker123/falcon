//! **`WarnOff`** — the seat tells another people to leave a source, scatters the crew that refuses,
//! takes the source and offers peace after (`docs/plan_warn_off.md` §6; `.claude/rules/core_sim/
//! warn-off.md` for what the sim does). Always on, like `War` (not in `DISABLEABLE_SPECIALISTS`),
//! with an empty `Cost` and no worker budget: it moves no hands, a demand and a march claim no row.
//!
//! **Intents.** `warn_off:raid:demand:<source>`, `warn_off:raid:scatter:<source>`,
//! `warn_off:raid:take:<unit>` and `warn_off:raid:recall:<unit>` are all of the `raid` class, so
//! the arbiter's `will_raid` gate forbids them for a people that will not raid (and they are not
//! proposed at all for one); `warn_off:peace:<faction>` is never gated by it.
//!
//! 1. **Demand.** Only when one of our bands has a tribe (only a tribe can tell another people to
//!    leave), with no war goals in the plan and no demand of ours still out. For each
//!    source another people works that one of our bands also works and that gives at least
//!    `dealings.demand_want_share` of that band's steady food (`realized_yield`, not one turn's take): not a friend, not hostile, weaker (the
//!    army a fight with its band wants fits one of our bands), no refusal of ours standing on it, no
//!    promise to us, no stay contract. The largest share goes (ties: the lower source key), at least
//!    `dealings.demand_rest_turns` after the last demand.
//! 2. **Scatter.** The same sources while a refused demand of ours stands on one, or we are hostile
//!    to the people: only with no war goals and no sendable unit away, and the target still weaker.
//!    A people with no tribe scatters a wanted source directly under every other condition (it has no
//!    demand to be refused). A home Squad holding the force wanted marches on the source; failing one, a lone band's war
//!    party of that size is raised at it. A scatter waits `demand_rest_turns` after the last one.
//! 3. **Take, hold, recall.** The first turn a unit of ours holds a source it is told to `take` for
//!    the band of ours working it, once per hold. It then **keeps holding**: recalled the same turn,
//!    the crew would walk straight back and be scattered again, forever. The sim sends it home when
//!    its food runs low. It is recalled earlier when the plan gains war goals (unless `War` can
//!    send it at an army) or when none of our bands works the source any more.
//! 4. **Peace.** For each hostility where they are stronger or we will not raid, no attack is
//!    planned on them, `peace_after_turns` have passed since the last attack and since our last
//!    offer, and no peace dealing of ours is pending: `propose_peace` to their nearest visible, met
//!    band.
//!
//! **The memory is keyed by tick**, as `Craft`'s streak is: a stamp later than the frame's tick is
//! a rewind's and never reads as a continuation.

use std::collections::BTreeMap;

use sim_runtime::{
    CommandPayload, DealingSource, ForeignWorkingState, LaborAssignmentState,
    PopulationCohortState, UnitOrderAction, UnitState, WarnSourceState, WARN_SOURCE_HERD,
    WARN_SOURCE_TILE,
};

use super::food::{eaten_realized, ROLE_FORAGE, ROLE_HUNT};
use super::targeting::{any_unit_away, is_friend, Targeting};
use super::war::STATUS_HOLDING;
use super::{
    intent_key, Cost, Proposal, Proposals, Specialist, SpecialistId, INTENT_CLASS_RAID,
    ROLE_EXTRACT, SPECIALIST_WARN_OFF,
};
use crate::geometry::Tile;
use crate::ground::GroundReadings;
use crate::orchestrator::{Plan, WarAim};
use crate::profile::DealingsLevers;
use crate::view::{band_tile, SeatMemory, SeatView};

/// The intent class of a peace offer, which no behaviour gate reads.
const INTENT_CLASS_PEACE: &str = "peace";
/// The `<what>` tokens of a raid-class intent key.
const WHAT_DEMAND: &str = "demand";
const WHAT_SCATTER: &str = "scatter";
const WHAT_TAKE: &str = "take";
const WHAT_RECALL: &str = "recall";
/// `UnitOrderAction::Source::order` of taking a held source.
const ORDER_TAKE: &str = "take";
/// The dealing kinds of ours that are pending (`DealingState::kind`).
const KIND_DEMAND: &str = super::dealings::KIND_DEMAND;
const KIND_PEACE: &str = super::dealings::KIND_PEACE;
/// A duty is weighed at face value; the score only orders the log.
const DUTY_SCORE: f32 = 1.0;

/// **Whether a labor row works `source`**: a tile source is every forage or digging row on the hex,
/// a herd source the hunt row on that herd.
fn row_works(row: &LaborAssignmentState, source: &WarnSourceState) -> bool {
    match source.kind {
        WARN_SOURCE_TILE => {
            (row.kind == ROLE_FORAGE || row.kind == ROLE_EXTRACT)
                && row.target_x == source.x
                && row.target_y == source.y
        }
        WARN_SOURCE_HERD => row.kind == ROLE_HUNT && row.fauna_id == source.herd_id,
        _ => false,
    }
}

/// Whether `band` has a staffed row on `source`.
pub(crate) fn works_source(band: &PopulationCohortState, source: &WarnSourceState) -> bool {
    band.labor_assignments
        .iter()
        .any(|row| row.workers > 0 && row_works(row, source))
}

/// **The steady food `band`'s rows on `source` give per turn**: [`eaten_realized`] summed, the figure
/// `Food::steady_book` counts the band's income by. A hunt row's `actual_yield` pulses (nothing on a
/// wait turn, a whole animal on a kill turn), so a share read on it would flip with every kill. A
/// deposit gives no food.
pub(crate) fn food_on_source(band: &PopulationCohortState, source: &WarnSourceState) -> f32 {
    band.labor_assignments
        .iter()
        .filter(|row| row.kind != ROLE_EXTRACT && row_works(row, source))
        .map(eaten_realized)
        .sum()
}

/// **The share of `band`'s steady food `source` gives**: [`food_on_source`] over the steady yield of
/// every forage and hunt row of the band; `0` when the band's rows give nothing.
pub(crate) fn income_share(band: &PopulationCohortState, source: &WarnSourceState) -> f32 {
    let steady: f32 = band
        .labor_assignments
        .iter()
        .filter(|row| row.kind == ROLE_FORAGE || row.kind == ROLE_HUNT)
        .map(eaten_realized)
        .sum();
    if steady > 0.0 {
        food_on_source(band, source) / steady
    } else {
        0.0
    }
}

/// Whether two warn-off sources are the same place (a tile by position, a herd by id).
fn same_source(a: &WarnSourceState, b: &WarnSourceState) -> bool {
    a.kind == b.kind
        && match a.kind {
            WARN_SOURCE_TILE => a.x == b.x && a.y == b.y,
            WARN_SOURCE_HERD => a.herd_id == b.herd_id,
            _ => false,
        }
}

/// The source as a command names it.
fn command_source(source: &WarnSourceState) -> Option<DealingSource> {
    match source.kind {
        WARN_SOURCE_TILE => Some(DealingSource::Tile {
            x: source.x,
            y: source.y,
        }),
        WARN_SOURCE_HERD => Some(DealingSource::Herd {
            id: source.herd_id.clone(),
        }),
        _ => None,
    }
}

/// The source's key for an order: tiles before herds, then position or id.
fn source_key(source: &WarnSourceState) -> (u8, u32, u32, &str) {
    (source.kind, source.x, source.y, &source.herd_id)
}

/// The source as an intent subject: `x,y` for a tile, the id for a herd.
fn source_subject(source: &WarnSourceState) -> String {
    match source.kind {
        WARN_SOURCE_HERD => source.herd_id.clone(),
        _ => format!("{},{}", source.x, source.y),
    }
}

/// **A source another people works that one of our bands works too and wants.**
struct Want<'v> {
    working: &'v ForeignWorkingState,
    /// Our band working it.
    band: &'v PopulationCohortState,
    /// The share of that band's steady food the source gives.
    share: f32,
}

pub struct WarnOff {
    faction: u32,
    will_raid: bool,
    levers: DealingsLevers,
    targeting: Targeting,
    /// The tick of our last demand.
    last_demand: Option<u64>,
    /// The tick of our last scatter order.
    last_scatter: Option<u64>,
    /// The tick of our last peace offer, per people.
    last_peace: BTreeMap<u32, u64>,
    /// The holds (`unit`, `since_turn`) already told to take, and the tick they were.
    taken: BTreeMap<(u64, u64), u64>,
}

/// Whether `rest` turns have passed since `last`; a stamp later than `tick` is a rewind's and counts
/// as none.
fn rested(last: Option<&u64>, tick: u64, rest: u32) -> bool {
    last.and_then(|last| tick.checked_sub(*last))
        .is_none_or(|elapsed| elapsed >= u64::from(rest))
}

impl WarnOff {
    pub fn new(
        faction: u32,
        will_raid: bool,
        levers: DealingsLevers,
        targeting: Targeting,
    ) -> Self {
        Self {
            faction,
            will_raid,
            levers,
            targeting,
            last_demand: None,
            last_scatter: None,
            last_peace: BTreeMap::new(),
            taken: BTreeMap::new(),
        }
    }

    fn raid_intent(what: &str, subject: impl std::fmt::Display) -> String {
        intent_key(
            SPECIALIST_WARN_OFF,
            INTENT_CLASS_RAID,
            format!("{what}:{subject}"),
        )
    }

    fn proposal(intent: String, command: CommandPayload, reason: String) -> Proposal {
        Proposal {
            cost: Cost::default(),
            commands: vec![command],
            intent,
            score: DUTY_SCORE,
            reason,
            memo: None,
            standing: false,
        }
    }

    fn unit_order(&self, action: UnitOrderAction) -> CommandPayload {
        CommandPayload::UnitOrder {
            faction_id: self.faction,
            action,
        }
    }

    /// **The sources another people works that one of our bands wants**: for each foreign working,
    /// the band of ours working it that it gives the largest share of its food income (ties: the lower
    /// band id), when that share reaches `demand_want_share`.
    fn wants<'v>(&self, view: &'v SeatView) -> Vec<Want<'v>> {
        view.snapshot
            .warn_off
            .foreign_workings
            .iter()
            .filter(|working| working.faction != self.faction)
            .filter_map(|working| {
                view.own_bands(self.faction)
                    .filter(|band| works_source(band, &working.source))
                    .map(|band| (band, income_share(band, &working.source)))
                    .filter(|(_, share)| *share >= self.levers.demand_want_share)
                    .min_by(|a, b| b.1.total_cmp(&a.1).then(a.0.band_id.cmp(&b.0.band_id)))
                    .map(|(band, share)| Want {
                        working,
                        band,
                        share,
                    })
            })
            .collect()
    }

    /// The band of the people on the wire's row a warn-off is aimed at, when it is a weaker target.
    fn weaker_target<'v>(
        &self,
        view: &'v SeatView,
        want: &Want<'_>,
    ) -> Option<&'v PopulationCohortState> {
        self.targeting
            .aimed_band(
                view,
                want.working.faction,
                want.working.band,
                band_tile(want.band),
            )
            .filter(|target| self.targeting.is_weaker_target(view, target.band_id))
    }

    /// **Whether the seat's people has a tribe or a city**: one of its bands has a `tribe_id` or a
    /// `city_id` (a lone band can found a city with no tribe). Only such a people can
    /// tell another people to leave; a people without one can only fight for a place it works.
    fn has_tribe(&self, view: &SeatView) -> bool {
        view.own_bands(self.faction)
            .any(|band| band.tribe_id != 0 || band.city_id != 0)
    }

    fn is_hostile(view: &SeatView, people: u32) -> bool {
        view.snapshot
            .warn_off
            .hostilities
            .iter()
            .any(|hostility| hostility.other_faction == people)
    }

    /// Whether a demand of ours on `source` to `people` stands refused.
    fn refused(&self, view: &SeatView, people: u32, source: &WarnSourceState) -> bool {
        view.snapshot
            .warn_off
            .refused_demands
            .iter()
            .any(|refusal| {
                refusal.demander == self.faction
                    && refusal.refuser == people
                    && same_source(&refusal.source, source)
            })
    }

    /// Whether `people` promised us to leave `source`.
    fn promised_to_us(&self, view: &SeatView, people: u32, source: &WarnSourceState) -> bool {
        view.snapshot.warn_off.leave_promises.iter().any(|promise| {
            promise.promiser == people
                && promise.to == self.faction
                && same_source(&promise.source, source)
        })
    }

    /// Whether a message of ours (a demand or a stay offer) about `source` to `people` is still
    /// walking: the sim refuses a second one, so none is proposed.
    fn on_the_way(&self, view: &SeatView, people: u32, source: &WarnSourceState) -> bool {
        view.snapshot.warn_off.on_the_way.iter().any(|row| {
            row.from == self.faction && row.to == people && same_source(&row.source, source)
        })
    }

    /// Whether a stay contract between us and `people` covers `source`.
    fn under_contract(&self, view: &SeatView, people: u32, source: &WarnSourceState) -> bool {
        view.snapshot
            .warn_off
            .stay_contracts
            .iter()
            .any(|contract| {
                same_source(&contract.source, source)
                    && ((contract.payer == people && contract.demander == self.faction)
                        || (contract.payer == self.faction && contract.demander == people))
            })
    }

    /// **Tell a people to leave a source** (step 1).
    fn demand(&mut self, view: &SeatView, plan: &Plan) -> Option<Proposal> {
        let tick = view.tick();
        if !self.has_tribe(view)
            || plan.war_goals().is_some()
            || view
                .snapshot
                .dealings
                .iter()
                .any(|d| d.kind == KIND_DEMAND && d.sender_faction == self.faction)
            || !rested(
                self.last_demand.as_ref(),
                tick,
                self.levers.demand_rest_turns,
            )
        {
            return None;
        }
        let (want, target) = self
            .wants(view)
            .into_iter()
            .filter(|want| {
                let people = want.working.faction;
                let source = &want.working.source;
                want.band.working_age >= self.levers.envoy_workers
                    && !is_friend(view, people, self.levers.treaty_goodwill)
                    && !Self::is_hostile(view, people)
                    && !self.refused(view, people, source)
                    && !self.promised_to_us(view, people, source)
                    && !self.under_contract(view, people, source)
                    && !self.on_the_way(view, people, source)
            })
            .filter_map(|want| {
                let target = self.weaker_target(view, &want)?;
                Some((want, target))
            })
            .min_by(|a, b| {
                b.0.share
                    .total_cmp(&a.0.share)
                    .then(source_key(&a.0.working.source).cmp(&source_key(&b.0.working.source)))
            })?;
        let source = &want.working.source;
        let command = CommandPayload::DemandLeave {
            faction_id: self.faction,
            band_id: Some(want.band.band_id),
            destination_band_id: target.band_id,
            source: command_source(source)?,
            envoy_workers: Some(self.levers.envoy_workers),
        };
        self.last_demand = Some(tick);
        Some(Self::proposal(
            Self::raid_intent(WHAT_DEMAND, source_subject(source)),
            command,
            format!(
                "tell faction {} to leave {}: it gives band {} {:.3} of its steady food, band {} of theirs is weaker",
                want.working.faction,
                source_subject(source),
                want.band.band_id,
                want.share,
                target.band_id,
            ),
        ))
    }

    /// **Send soldiers at a crew that stays** (step 2).
    fn scatter(&mut self, view: &SeatView, plan: &Plan) -> Option<Proposal> {
        let tick = view.tick();
        if plan.war_goals().is_some()
            || any_unit_away(view)
            || !rested(
                self.last_scatter.as_ref(),
                tick,
                self.levers.demand_rest_turns,
            )
        {
            return None;
        }
        let tribeless = !self.has_tribe(view);
        let (want, target) = self
            .wants(view)
            .into_iter()
            .filter(|want| {
                let people = want.working.faction;
                let source = &want.working.source;
                // A people with no tribe cannot tell anyone to leave: it scatters a wanted source
                // directly (not a friend's), the one reason it has.
                (self.refused(view, people, source)
                    || Self::is_hostile(view, people)
                    || (tribeless && !is_friend(view, people, self.levers.treaty_goodwill)))
                    && !self.under_contract(view, people, source)
            })
            .filter_map(|want| {
                let target = self.weaker_target(view, &want)?;
                Some((want, target))
            })
            .min_by(|a, b| {
                b.0.share
                    .total_cmp(&a.0.share)
                    .then(source_key(&a.0.working.source).cmp(&source_key(&b.0.working.source)))
            })?;
        let source = &want.working.source;
        let at = Tile::new(want.working.x, want.working.y);
        let wanted = self.targeting.army_wanted(target.size);
        let grid = view.grid();
        let command_source = command_source(source)?;
        let squad = view
            .snapshot
            .army
            .iter()
            .filter(|unit| self.targeting.is_ready_squad(unit) && unit.warriors >= wanted)
            .filter_map(|unit| {
                let home = view.band(unit.home_band)?;
                Some((grid.distance(band_tile(home), at), unit))
            })
            .min_by_key(|(distance, unit)| (*distance, unit.id));
        let (action, what) = if let Some((_, unit)) = squad {
            (
                UnitOrderAction::March {
                    unit: unit.id,
                    target_band: target.band_id,
                    food_turns: None,
                    muster: None,
                    source: Some(command_source),
                },
                format!("march {} warriors of {}", unit.warriors, unit.name),
            )
        } else {
            let (band, party) = view
                .own_bands(self.faction)
                .filter_map(|band| {
                    let party = self.targeting.war_party_size(band, wanted)?;
                    (party >= wanted).then_some((band, party))
                })
                .min_by_key(|(band, _)| (grid.distance(band_tile(band), at), band.band_id))?;
            (
                UnitOrderAction::WarParty {
                    band_id: band.band_id,
                    count: party,
                    target_band: target.band_id,
                    target_unit: 0,
                    food_turns: None,
                    source: Some(command_source),
                },
                format!("raise a war party of {party} from band {}", band.band_id),
            )
        };
        self.last_scatter = Some(tick);
        Some(Self::proposal(
            Self::raid_intent(WHAT_SCATTER, source_subject(source)),
            self.unit_order(action),
            format!(
                "scatter faction {} from {}{}: {what}; the army wanted against band {} is {wanted}",
                want.working.faction,
                source_subject(source),
                if tribeless {
                    " (we have no tribe to tell them to leave, so we fight for the place we work)"
                } else {
                    ""
                },
                target.band_id,
            ),
        ))
    }

    /// Whether `War` would send `unit` at a sighted army this turn, so a recall would only undo it.
    fn war_can_use(&self, view: &SeatView, plan: &Plan, unit: &UnitState) -> bool {
        plan.war_goals().is_some_and(|goals| {
            goals.engage_armies
                && unit.in_supply
                && unit.battle == 0
                && self
                    .targeting
                    .best_army_for(
                        view,
                        Tile::new(unit.x, unit.y),
                        unit.warriors,
                        goals.army_odds,
                        true,
                    )
                    .is_some()
        })
    }

    /// **Take a source held, keep holding it, and recall it when it is no use** (step 3).
    fn hold(&mut self, view: &SeatView, plan: &Plan, out: &mut Vec<Proposal>) {
        let tick = view.tick();
        let held: Vec<_> = view
            .snapshot
            .warn_off
            .held_sources
            .iter()
            .filter(|held| held.holder == self.faction)
            .collect();
        for held in held {
            let Some(unit) = view.snapshot.army.iter().find(|unit| unit.id == held.unit) else {
                continue;
            };
            if unit.status != STATUS_HOLDING {
                continue;
            }
            let worker = view
                .own_bands(self.faction)
                .filter(|band| works_source(band, &held.source))
                .map(|band| band.band_id)
                .min();
            let war = plan.war_goals().is_some() && !self.war_can_use(view, plan, unit);
            if worker.is_none() || war {
                let why = if war {
                    "the plan has a war to fight"
                } else {
                    "none of our bands works it any more"
                };
                out.push(Self::proposal(
                    Self::raid_intent(WHAT_RECALL, unit.id),
                    self.unit_order(UnitOrderAction::Recall { unit: unit.id }),
                    format!(
                        "recall {} from {}: {why}",
                        unit.name,
                        source_subject(&held.source)
                    ),
                ));
                continue;
            }
            let key = (unit.id, held.since_turn);
            let told = self.taken.get(&key).is_some_and(|at| *at <= tick);
            if let Some(band) = worker.filter(|_| unit.can_take && !told) {
                self.taken.insert(key, tick);
                out.push(Self::proposal(
                    Self::raid_intent(WHAT_TAKE, unit.id),
                    self.unit_order(UnitOrderAction::Source {
                        unit: unit.id,
                        order: ORDER_TAKE.to_owned(),
                        band: Some(band),
                    }),
                    format!(
                        "{} holds {}: take it for band {band}",
                        unit.name,
                        source_subject(&held.source)
                    ),
                ));
            }
        }
    }

    /// **Offer peace to a people that is hostile** (step 4).
    fn peace(&mut self, view: &SeatView, plan: &Plan, out: &mut Vec<Proposal>) {
        let tick = view.tick();
        let attacking = |people: u32| {
            plan.war_goals().is_some_and(|goals| match goals.aim {
                WarAim::Attack { band } => view.band(band).is_some_and(|b| b.faction == people),
                WarAim::Defend => false,
            })
        };
        for hostility in &view.snapshot.warn_off.hostilities {
            let people = hostility.other_faction;
            let quiet = tick
                .checked_sub(hostility.last_attack_turn)
                .is_some_and(|since| since >= u64::from(self.levers.peace_after_turns));
            let pending = view.snapshot.dealings.iter().any(|dealing| {
                dealing.kind == KIND_PEACE
                    && dealing.sender_faction == self.faction
                    && dealing.receiver_faction == people
            });
            if !(self.targeting.is_stronger(view, people) || !self.will_raid)
                || attacking(people)
                || !quiet
                || pending
                || !rested(
                    self.last_peace.get(&people),
                    tick,
                    self.levers.peace_after_turns,
                )
            {
                continue;
            }
            let grid = view.grid();
            let Some((from, target)) = view
                .own_bands(self.faction)
                .filter(|band| band.working_age >= self.levers.envoy_workers)
                .filter_map(|band| {
                    let target = self
                        .targeting
                        .aimed_band(view, people, 0, band_tile(band))?;
                    Some((band, target))
                })
                .min_by_key(|(band, target)| {
                    (
                        grid.distance(band_tile(band), band_tile(target)),
                        band.band_id,
                        target.band_id,
                    )
                })
            else {
                continue;
            };
            self.last_peace.insert(people, tick);
            out.push(Self::proposal(
                intent_key(SPECIALIST_WARN_OFF, INTENT_CLASS_PEACE, people),
                CommandPayload::ProposePeace {
                    faction_id: self.faction,
                    band_id: Some(from.band_id),
                    destination_band_id: target.band_id,
                    envoy_workers: Some(self.levers.envoy_workers),
                    give: Vec::new(),
                },
                format!(
                    "offer faction {people} peace through band {}: no attack since turn {}",
                    target.band_id, hostility.last_attack_turn
                ),
            ));
        }
    }
}

impl Specialist for WarnOff {
    fn id(&self) -> SpecialistId {
        SPECIALIST_WARN_OFF
    }

    fn propose(
        &mut self,
        view: &SeatView,
        plan: &Plan,
        _memory: &SeatMemory,
        _ground: &GroundReadings,
    ) -> Proposals {
        let tick = view.tick();
        // A stamp later than this tick is a rewind's: forget it rather than read it as a
        // continuation.
        self.taken.retain(|_, at| *at <= tick);
        let mut proposals = Vec::new();
        if self.will_raid {
            self.hold(view, plan, &mut proposals);
            proposals.extend(self.scatter(view, plan));
            proposals.extend(self.demand(view, plan));
        }
        self.peace(view, plan, &mut proposals);
        Proposals {
            proposals,
            ..Proposals::default()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::orchestrator::{Goals, WarGoals};
    use crate::profile::AiProfiles;
    use crate::specialists::war::SPECIALIST_WAR;
    use crate::view::VISIBILITY_ACTIVE;
    use sim_runtime::{
        DealingState, GoodwillState, HeldSourceState, HostilityState, LeavePromiseState,
        RefusedDemandState, StayContractState, WarnOnTheWayState, WarnSourceState, WorldSnapshot,
    };

    const FACTION: u32 = 2;
    const RIVAL: u32 = 5;
    const OWN_BAND: u64 = 10;
    const RIVAL_BAND: u64 = 50;
    const RASTER: u32 = 40;
    const FIGHT_ODDS: f32 = 1.5;
    const TICK: u64 = 30;
    /// The tile the sources stand on, and the food income of our working band.
    const SOURCE_TILE: (u32, u32) = (3, 0);
    const FOOD_INCOME: f32 = 2.0;
    /// Ground of ours no other people works.
    const OTHER_TILE: (u32, u32) = (30, 30);
    /// A rival band of 20 wants an army of `ceil(20 / 5 x 1.5)` = 6, which our band of 10 fields.
    const WEAKER_PEOPLE: u32 = 20;
    /// A band of 100 wants 30 and shows 20 warriors: stronger than our 10.
    const STRONGER_PEOPLE: u32 = 100;
    const OUR_FORCE: u32 = 10;
    const SQUAD: u64 = 1;
    const SQUAD_WARRIORS: u32 = 8;

    fn targeting() -> Targeting {
        Targeting::new(FACTION, AiProfiles::builtin().tuning.war(), FIGHT_ODDS)
    }

    fn levers() -> DealingsLevers {
        AiProfiles::builtin().profile("rover").unwrap().dealings
    }

    fn specialist(will_raid: bool) -> WarnOff {
        WarnOff::new(FACTION, will_raid, levers(), targeting())
    }

    fn tile_source(x: u32, y: u32) -> WarnSourceState {
        WarnSourceState {
            kind: WARN_SOURCE_TILE,
            x,
            y,
            herd_id: String::new(),
        }
    }

    fn row(x: u32, y: u32, yield_: f32) -> LaborAssignmentState {
        LaborAssignmentState {
            kind: ROLE_FORAGE.to_owned(),
            workers: 3,
            target_x: x,
            target_y: y,
            // The steady yield is what a share reads; this turn's take is nothing to it.
            realized_yield: yield_,
            ..Default::default()
        }
    }

    /// Our one band works the source tile for `share` of its steady food; the rival's band is in
    /// reach, in sight and weaker, and works the same tile; a home Squad of 8 stands in our camp.
    /// The tribe the opening frame's own band belongs to.
    const OWN_TRIBE: u64 = 1;
    const OWN_CITY: u64 = 1;
    /// The seat's second band, the one that stands in the tribe.
    const TRIBE_MATE_BAND: u64 = 90;

    fn frame(share: f32) -> SeatView {
        let mut snapshot = WorldSnapshot::default();
        snapshot.header.tick = TICK;
        snapshot.visibility_raster.width = RASTER;
        snapshot.visibility_raster.height = RASTER;
        snapshot.visibility_raster.samples = vec![VISIBILITY_ACTIVE; (RASTER * RASTER) as usize];
        snapshot.populations = vec![
            PopulationCohortState {
                band_id: OWN_BAND,
                faction: FACTION,
                size: 40,
                working_age: 20,
                food_income: FOOD_INCOME,
                war_party_max: OUR_FORCE,
                militia: OUR_FORCE,
                labor_assignments: vec![
                    row(SOURCE_TILE.0, SOURCE_TILE.1, share * FOOD_INCOME),
                    // The rest of the band's steady food, from ground nobody else works.
                    row(OTHER_TILE.0, OTHER_TILE.1, (1.0 - share) * FOOD_INCOME),
                ],
                ..Default::default()
            },
            PopulationCohortState {
                band_id: RIVAL_BAND,
                faction: RIVAL,
                current_x: SOURCE_TILE.0 + 1,
                size: WEAKER_PEOPLE,
                ..Default::default()
            },
            // A tribe-mate with no hands to spare: it makes the seat's people a people with a
            // tribe (it may tell another to leave) without making the working band a levied one.
            PopulationCohortState {
                band_id: TRIBE_MATE_BAND,
                faction: FACTION,
                tribe_id: OWN_TRIBE,
                ..Default::default()
            },
        ];
        snapshot.army = vec![UnitState {
            id: SQUAD,
            kind: "squad".to_owned(),
            home_band: OWN_BAND,
            has_home_band: true,
            warriors: SQUAD_WARRIORS,
            status: "home".to_owned(),
            in_supply: true,
            ..Default::default()
        }];
        snapshot.warn_off.foreign_workings = vec![working(SOURCE_TILE.0, SOURCE_TILE.1)];
        SeatView {
            snapshot,
            last_acted_tick: None,
        }
    }

    fn working(x: u32, y: u32) -> ForeignWorkingState {
        ForeignWorkingState {
            source: tile_source(x, y),
            x,
            y,
            faction: RIVAL,
            band: RIVAL_BAND,
            ours_too: true,
        }
    }

    fn at(view: &mut SeatView, tick: u64) {
        view.snapshot.header.tick = tick;
    }

    fn plan_with_war(aim: WarAim) -> Plan {
        let modifiers = AiProfiles::builtin().profile("rover").unwrap().modifiers;
        let mut plan = Plan::pass_through(0);
        plan.goals.insert(
            SPECIALIST_WAR,
            Goals::War(WarGoals::of_people(aim, 6, &modifiers)),
        );
        plan
    }

    fn run(specialist: &mut WarnOff, view: &SeatView) -> Vec<Proposal> {
        run_under(specialist, view, &Plan::pass_through(0))
    }

    fn run_under(specialist: &mut WarnOff, view: &SeatView, plan: &Plan) -> Vec<Proposal> {
        specialist
            .propose(view, plan, &SeatMemory::default(), &GroundReadings::new())
            .proposals
    }

    fn intents(proposals: &[Proposal]) -> Vec<&str> {
        proposals.iter().map(|p| p.intent.as_str()).collect()
    }

    fn order(proposal: &Proposal) -> &UnitOrderAction {
        match &proposal.commands[..] {
            [CommandPayload::UnitOrder { action, .. }] => action,
            other => panic!("one unit order expected, got {other:?}"),
        }
    }

    fn refusal(view: &mut SeatView) {
        view.snapshot.warn_off.refused_demands = vec![RefusedDemandState {
            demander: FACTION,
            refuser: RIVAL,
            source: tile_source(SOURCE_TILE.0, SOURCE_TILE.1),
            turn: TICK - 1,
        }];
    }

    fn hostile(view: &mut SeatView, last_attack: u64) {
        view.snapshot.warn_off.hostilities = vec![HostilityState {
            other_faction: RIVAL,
            since_turn: 1,
            last_attack_turn: last_attack,
            started_by: RIVAL,
            war_leader: String::new(),
        }];
    }

    fn goodwill(view: &mut SeatView, total: f32) {
        view.snapshot.own_goodwill = vec![GoodwillState {
            other_faction: RIVAL,
            total,
            ..Default::default()
        }];
    }

    /// **A demand** on a source another people works and one of our bands wants: the order, its
    /// intent and who it is sent from and to.
    /// **The two paths of a people with no tribe** (#844): a rival without a tribe cannot talk about a
    /// place, so it skips the demand and scatters a wanted source it works at once, under every
    /// other condition the scatter has; a rival with a tribe keeps asking first.
    #[test]
    fn a_rival_with_no_tribe_scatters_where_a_tribe_demands_first() {
        let mut tribeless = frame(0.5);
        tribeless.snapshot.populations[2].tribe_id = 0;
        let proposals = run(&mut specialist(true), &tribeless);
        let [scatter] = &proposals[..] else {
            panic!("one scatter, no demand: {proposals:?}")
        };
        assert_eq!(scatter.intent, "warn_off:raid:scatter:3,0");
        assert!(
            scatter.reason.contains("no tribe"),
            "the reason says why: {}",
            scatter.reason
        );
        // The same conditions still hold it back: a peaceful people, a friend, a contract.
        assert!(run(&mut specialist(false), &tribeless).is_empty());
        let mut friend = frame(0.5);
        friend.snapshot.populations[2].tribe_id = 0;
        goodwill(&mut friend, 0.5);
        assert!(run(&mut specialist(true), &friend).is_empty());
        // A city counts, even one a lone band founded with no tribe.
        let mut city = frame(0.5);
        city.snapshot.populations[2].tribe_id = 0;
        city.snapshot.populations[2].city_id = OWN_CITY;
        assert_eq!(
            intents(&run(&mut specialist(true), &city)),
            vec!["warn_off:raid:demand:3,0"]
        );
        // With a tribe the same frame asks first.
        assert_eq!(
            intents(&run(&mut specialist(true), &frame(0.5))),
            vec!["warn_off:raid:demand:3,0"]
        );
    }

    #[test]
    fn a_wanted_source_of_a_weaker_people_is_demanded_back() {
        let proposals = run(&mut specialist(true), &frame(0.5));
        let [demand] = &proposals[..] else {
            panic!("one demand: {proposals:?}")
        };
        assert_eq!(demand.intent, "warn_off:raid:demand:3,0");
        assert!(!demand.standing && demand.cost == Cost::default());
        assert!(matches!(
            &demand.commands[..],
            [CommandPayload::DemandLeave {
                faction_id: FACTION,
                band_id: Some(OWN_BAND),
                destination_band_id: RIVAL_BAND,
                source: DealingSource::Tile { x: 3, y: 0 },
                envoy_workers: Some(1),
            }]
        ));
    }

    /// **The thresholds**: the want share (0.25) at and under; the friend line (0.2); the army
    /// wanted against what one band fields.
    #[test]
    fn the_demand_thresholds_hold_at_and_either_side() {
        // The share a source must give: exactly 0.25 of the income wants it, a hair under does not.
        assert_eq!(run(&mut specialist(true), &frame(0.25)).len(), 1);
        assert!(run(&mut specialist(true), &frame(0.24)).is_empty());
        // A friend at the treaty goodwill (0.2) is not warned off; just under is.
        let mut friend = frame(0.5);
        goodwill(&mut friend, 0.2);
        assert!(run(&mut specialist(true), &friend).is_empty());
        goodwill(&mut friend, 0.19);
        assert_eq!(run(&mut specialist(true), &friend).len(), 1);
        // Weaker: the army wanted (6 against 20 people) fits our 10; a band of 60 wants 18 and does
        // not, and one that wants exactly what we field (10, a band of 33) still does.
        let mut band = frame(0.5);
        band.snapshot.populations[1].size = 33;
        assert_eq!(targeting().army_wanted(33), OUR_FORCE, "liveness: the edge");
        assert_eq!(run(&mut specialist(true), &band).len(), 1);
        band.snapshot.populations[1].size = 34;
        assert!(targeting().army_wanted(34) > OUR_FORCE);
        assert!(run(&mut specialist(true), &band).is_empty());
        // A stronger people is never demanded of.
        let mut stronger = frame(0.5);
        stronger.snapshot.populations[1].size = STRONGER_PEOPLE;
        assert!(run(&mut specialist(true), &stronger).is_empty());
    }

    /// **No demand** while: hostile, a refusal of ours stands, they promised it to us, a stay
    /// contract covers it, the plan has war goals, or a demand of ours is still out.
    #[test]
    fn nothing_is_demanded_of_a_hostile_refusing_promising_or_contracted_people() {
        let silent = |view: SeatView| {
            !run(&mut specialist(true), &view)
                .iter()
                .any(|p| p.intent.contains(":demand:"))
        };
        assert!(!silent(frame(0.5)), "liveness");
        let mut hostile_view = frame(0.5);
        hostile(&mut hostile_view, 1);
        assert!(silent(hostile_view));
        let mut refused = frame(0.5);
        refusal(&mut refused);
        assert!(silent(refused));
        let mut promised = frame(0.5);
        promised.snapshot.warn_off.leave_promises = vec![LeavePromiseState {
            promiser: RIVAL,
            to: FACTION,
            source: tile_source(SOURCE_TILE.0, SOURCE_TILE.1),
            turn: 1,
        }];
        assert!(silent(promised));
        for (payer, demander) in [(RIVAL, FACTION), (FACTION, RIVAL)] {
            let mut contracted = frame(0.5);
            contracted.snapshot.warn_off.stay_contracts = vec![StayContractState {
                payer,
                demander,
                source: tile_source(SOURCE_TILE.0, SOURCE_TILE.1),
                ..Default::default()
            }];
            assert!(silent(contracted), "payer {payer}");
        }
        let mut out = frame(0.5);
        out.snapshot.dealings = vec![DealingState {
            id: 4,
            kind: "demand".to_owned(),
            sender_faction: FACTION,
            receiver_faction: RIVAL,
            ..Default::default()
        }];
        assert!(silent(out), "one demand at a time");
        // An envoy of ours still walking with a message about the source: no second one; another
        // people's, or another source's, row does not stand in the way.
        let walking_as = |from: u32, to: u32, source: WarnSourceState, returning: bool| {
            let mut view = frame(0.5);
            view.snapshot.warn_off.on_the_way = vec![WarnOnTheWayState {
                from,
                to,
                kind: "demand".to_owned(),
                source,
                party: 9,
                returning,
            }];
            view
        };
        let walking =
            |from: u32, to: u32, source: WarnSourceState| walking_as(from, to, source, false);
        assert!(silent(walking(
            FACTION,
            RIVAL,
            tile_source(SOURCE_TILE.0, SOURCE_TILE.1)
        )));
        // Walking home with their answer is still on its way: the envoy has not reported yet. The
        // scatter step never reads the rows, so a refusal in the same frame is not held back.
        assert!(silent(walking_as(
            FACTION,
            RIVAL,
            tile_source(SOURCE_TILE.0, SOURCE_TILE.1),
            true
        )));
        assert!(!silent(walking(FACTION, RIVAL, tile_source(9, 9))));
        assert!(!silent(walking(
            RIVAL,
            FACTION,
            tile_source(SOURCE_TILE.0, SOURCE_TILE.1)
        )));
        let war = run_under(
            &mut specialist(true),
            &frame(0.5),
            &plan_with_war(WarAim::Defend),
        );
        assert!(war.is_empty(), "no war goals, no demand: {war:?}");
        // A promise of ours to them, or another source's refusal, is no reason.
        let mut other = frame(0.5);
        other.snapshot.warn_off.refused_demands = vec![RefusedDemandState {
            demander: FACTION,
            refuser: RIVAL,
            source: tile_source(9, 9),
            turn: 1,
        }];
        assert!(!silent(other), "a refusal on another source stands aside");
    }

    /// **The largest share first, ties to the lower source key**; and the rest between demands.
    #[test]
    fn the_largest_share_is_demanded_first_and_demands_keep_their_rest() {
        let mut view = frame(0.5);
        let band = &mut view.snapshot.populations[0];
        band.labor_assignments = vec![row(7, 0, 0.6), row(3, 0, 1.0), row(5, 0, 1.0)];
        view.snapshot.warn_off.foreign_workings = vec![working(7, 0), working(5, 0), working(3, 0)];
        let mut warn = specialist(true);
        let first = run(&mut warn, &view);
        assert_eq!(
            intents(&first),
            vec!["warn_off:raid:demand:3,0"],
            "ties to the lower key"
        );
        // The rest: the next turn and the ninth after say nothing; the tenth demands again.
        for later in [TICK + 1, TICK + 9] {
            at(&mut view, later);
            assert!(run(&mut warn, &view).is_empty(), "tick {later}");
        }
        at(&mut view, TICK + 10);
        assert_eq!(run(&mut warn, &view).len(), 1);
        // A rewind to before the last demand never reads as a continuation: it may demand.
        at(&mut view, TICK - 5);
        assert_eq!(run(&mut warn, &view).len(), 1);
        view.snapshot.warn_off.foreign_workings = vec![working(7, 0)];
        at(&mut view, TICK - 5 + 1);
        assert!(
            run(&mut warn, &view).is_empty(),
            "the rewound demand is itself rested"
        );
    }

    /// **A people that will not raid never demands or scatters, but offers peace.**
    #[test]
    fn a_non_raider_offers_peace_and_nothing_else() {
        let mut view = frame(0.5);
        refusal(&mut view);
        hostile(&mut view, TICK - 10);
        let proposals = run(&mut specialist(false), &view);
        assert_eq!(intents(&proposals), vec!["warn_off:peace:5"]);
        assert!(matches!(
            &proposals[0].commands[..],
            [CommandPayload::ProposePeace {
                faction_id: FACTION,
                band_id: Some(OWN_BAND),
                destination_band_id: RIVAL_BAND,
                ..
            }]
        ));
        // The same frame for a raider scatters (the refusal stands) and does not offer peace to a
        // weaker people it can beat.
        let raider = run(&mut specialist(true), &view);
        assert_eq!(intents(&raider), vec!["warn_off:raid:scatter:3,0"]);
    }

    /// **A scatter** needs a reason (a standing refusal, or hostility), a weaker people, no war
    /// goal and no unit away; the Squad is marched on the source, else a war party is raised.
    #[test]
    fn a_refused_demand_is_scattered_at_once_with_the_home_squad() {
        let mut view = frame(0.5);
        refusal(&mut view);
        let proposals = run(&mut specialist(true), &view);
        let [scatter] = &proposals[..] else {
            panic!("one scatter: {proposals:?}")
        };
        assert_eq!(scatter.intent, "warn_off:raid:scatter:3,0");
        assert!(matches!(
            order(scatter),
            UnitOrderAction::March {
                unit: SQUAD,
                target_band: RIVAL_BAND,
                source: Some(DealingSource::Tile { x: 3, y: 0 }),
                food_turns: None,
                muster: None,
            }
        ));
        // No refusal and no hostility: a demand, not a scatter.
        assert_eq!(
            intents(&run(&mut specialist(true), &frame(0.5))),
            vec!["warn_off:raid:demand:3,0"]
        );
        // A refusal on another source is no reason for this one.
        let mut other = frame(0.5);
        other.snapshot.warn_off.refused_demands = vec![RefusedDemandState {
            demander: FACTION,
            refuser: RIVAL,
            source: tile_source(9, 9),
            turn: 1,
        }];
        assert!(
            !intents(&run(&mut specialist(true), &other)).contains(&"warn_off:raid:scatter:3,0")
        );
    }

    #[test]
    fn a_scatter_is_held_back_by_a_war_goal_an_away_unit_a_stay_contract_and_a_stronger_people() {
        let scatters = |view: &SeatView, plan: &Plan| {
            run_under(&mut specialist(true), view, plan)
                .iter()
                .any(|p| p.intent.contains(":scatter:"))
        };
        let mut base = frame(0.5);
        refusal(&mut base);
        assert!(scatters(&base, &Plan::pass_through(0)), "liveness");
        assert!(!scatters(&base, &plan_with_war(WarAim::Defend)));
        let mut away = base.snapshot.clone();
        away.army[0].status = "marching".to_owned();
        assert!(!scatters(
            &SeatView {
                snapshot: away,
                last_acted_tick: None
            },
            &Plan::pass_through(0)
        ));
        let mut contracted = frame(0.5);
        refusal(&mut contracted);
        contracted.snapshot.warn_off.stay_contracts = vec![StayContractState {
            payer: RIVAL,
            demander: FACTION,
            source: tile_source(SOURCE_TILE.0, SOURCE_TILE.1),
            ..Default::default()
        }];
        assert!(!scatters(&contracted, &Plan::pass_through(0)));
        let mut stronger = frame(0.5);
        refusal(&mut stronger);
        stronger.snapshot.populations[1].size = STRONGER_PEOPLE;
        assert!(
            !scatters(&stronger, &Plan::pass_through(0)),
            "no longer weaker"
        );
        // Under the share it wants the source at, it does not scatter either.
        let mut small = frame(0.2);
        refusal(&mut small);
        assert!(!scatters(&small, &Plan::pass_through(0)));
    }

    /// **Hostility alone is a reason, but waits `demand_rest_turns` after the last scatter**; a
    /// Squad too small for the force wanted is passed over for a lone band's war party, sized as
    /// `War` sizes it.
    #[test]
    fn hostility_alone_scatters_with_a_rest_and_a_war_party_stands_in_for_a_small_squad() {
        let mut view = frame(0.5);
        hostile(&mut view, TICK - 1);
        // The rival's band wants 6; the Squad of 8 is enough.
        let mut warn = specialist(true);
        assert_eq!(
            intents(&run(&mut warn, &view)),
            vec!["warn_off:raid:scatter:3,0"]
        );
        // A unit is away now (as the order made it): nothing, and once it is home the rest holds.
        for later in [TICK + 1, TICK + 9] {
            at(&mut view, later);
            assert!(run(&mut warn, &view).is_empty(), "tick {later}");
        }
        at(&mut view, TICK + 10);
        assert_eq!(run(&mut warn, &view).len(), 1);
        // A Squad of 5 holds less than the 6 wanted: the band raises a war party of 6 instead.
        let mut small = frame(0.5);
        hostile(&mut small, TICK - 1);
        small.snapshot.army[0].warriors = 5;
        small.snapshot.populations[2].tribe_id = 0;
        let proposals = run(&mut specialist(true), &small);
        assert!(matches!(
            order(&proposals[0]),
            UnitOrderAction::WarParty {
                band_id: OWN_BAND,
                count: 6,
                target_band: RIVAL_BAND,
                target_unit: 0,
                source: Some(DealingSource::Tile { x: 3, y: 0 }),
                ..
            }
        ));
        // A band in a tribe is levied, never raised from: with the small Squad, nothing goes.
        small.snapshot.populations[0].tribe_id = 1;
        assert!(run(&mut specialist(true), &small).is_empty());
    }

    fn holding(view: &mut SeatView, since: u64) {
        view.snapshot.warn_off.foreign_workings.clear();
        view.snapshot.army[0].status = "holding".to_owned();
        view.snapshot.army[0].can_take = true;
        view.snapshot.warn_off.held_sources = vec![HeldSourceState {
            holder: FACTION,
            against: RIVAL,
            source: tile_source(SOURCE_TILE.0, SOURCE_TILE.1),
            unit: SQUAD,
            since_turn: since,
        }];
    }

    /// **Take, hold, recall**: told to take once per hold, never recalled the turn it holds; recalled
    /// when the plan gains a war goal or none of our bands works the source; a new hold is taken
    /// again.
    #[test]
    fn a_held_source_is_taken_once_per_hold_and_kept() {
        let mut view = frame(0.5);
        holding(&mut view, TICK);
        let mut warn = specialist(true);
        let first = run(&mut warn, &view);
        let [take] = &first[..] else {
            panic!("one take: {first:?}")
        };
        assert_eq!(take.intent, "warn_off:raid:take:1");
        assert!(matches!(
            order(take),
            UnitOrderAction::Source { unit: SQUAD, order, band: Some(OWN_BAND) } if order == "take"
        ));
        // Next turns: it keeps holding and nothing is sent (no recall, no second take).
        for later in [TICK + 1, TICK + 2] {
            at(&mut view, later);
            assert!(run(&mut warn, &view).is_empty(), "tick {later}");
        }
        // A new hold of the same unit is a new hold.
        holding(&mut view, TICK + 3);
        at(&mut view, TICK + 3);
        assert_eq!(
            intents(&run(&mut warn, &view)),
            vec!["warn_off:raid:take:1"]
        );
        // A rewind forgets what was told after it.
        at(&mut view, TICK);
        holding(&mut view, TICK + 3);
        assert_eq!(
            intents(&run(&mut warn, &view)),
            vec!["warn_off:raid:take:1"]
        );
        // A unit that cannot take yet is told nothing.
        let mut early = frame(0.5);
        holding(&mut early, TICK);
        early.snapshot.army[0].can_take = false;
        assert!(run(&mut specialist(true), &early).is_empty());
    }

    #[test]
    fn a_held_source_is_recalled_on_a_war_goal_or_when_nobody_works_it() {
        let mut view = frame(0.5);
        holding(&mut view, TICK);
        // A war goal: recalled (no army in sight to send it at), and not taken.
        let war = run_under(&mut specialist(true), &view, &plan_with_war(WarAim::Defend));
        assert_eq!(intents(&war), vec!["warn_off:raid:recall:1"]);
        assert!(matches!(
            order(&war[0]),
            UnitOrderAction::Recall { unit: SQUAD }
        ));
        // A sighted army War can send the unit at is War's to use: no recall.
        let mut army = frame(0.5);
        holding(&mut army, TICK);
        army.snapshot.sighted_armies = vec![sim_runtime::SightedArmyState {
            unit: 77,
            faction: RIVAL,
            in_sight: true,
            size_low: 2,
            size_high: 2,
            kind: "army".to_owned(),
            x: 2,
            ..Default::default()
        }];
        let kept = run_under(&mut specialist(true), &army, &plan_with_war(WarAim::Defend));
        assert!(
            !intents(&kept).contains(&"warn_off:raid:recall:1"),
            "{kept:?}"
        );
        // None of our bands works the source any more: recalled, with no plan at all.
        let mut idle = frame(0.5);
        holding(&mut idle, TICK);
        idle.snapshot.populations[0].labor_assignments.clear();
        let gone = run(&mut specialist(true), &idle);
        assert_eq!(intents(&gone), vec!["warn_off:raid:recall:1"]);
        // Liveness: the same frame with the row is not recalled.
        let mut worked = frame(0.5);
        holding(&mut worked, TICK);
        assert!(!intents(&run(&mut specialist(true), &worked)).contains(&"warn_off:raid:recall:1"));
    }

    /// **Peace** is offered where they are stronger or we will not raid, no attack is planned on
    /// them, the hostility is `peace_after_turns` quiet, and neither a dealing nor an offer of ours
    /// is recent.
    #[test]
    fn peace_is_offered_to_the_stronger_after_the_quiet_and_then_spaced() {
        let stronger = || {
            let mut view = frame(0.5);
            view.snapshot.populations[1].size = STRONGER_PEOPLE;
            view
        };
        let after = |last_attack: u64| {
            let mut view = stronger();
            hostile(&mut view, last_attack);
            view
        };
        // 10 quiet turns offers, 9 does not.
        assert_eq!(
            intents(&run(&mut specialist(true), &after(TICK - 10))),
            vec!["warn_off:peace:5"]
        );
        assert!(run(&mut specialist(true), &after(TICK - 9)).is_empty());
        // A weaker people that we will fight is offered nothing.
        let mut weaker = frame(0.5);
        hostile(&mut weaker, TICK - 10);
        assert!(!intents(&run(&mut specialist(true), &weaker)).contains(&"warn_off:peace:5"));
        // An attack planned on a band of theirs holds it back, one on another people's does not.
        let attack_on = |band: u64| plan_with_war(WarAim::Attack { band });
        let view = after(TICK - 10);
        assert!(run_under(&mut specialist(true), &view, &attack_on(RIVAL_BAND)).is_empty());
        assert_eq!(
            run_under(&mut specialist(true), &view, &attack_on(OWN_BAND)).len(),
            1
        );
        // A peace dealing of ours still pending.
        let mut pending = after(TICK - 10);
        pending.snapshot.dealings = vec![DealingState {
            id: 6,
            kind: "peace".to_owned(),
            sender_faction: FACTION,
            receiver_faction: RIVAL,
            ..Default::default()
        }];
        assert!(run(&mut specialist(true), &pending).is_empty());
        // Our own offers keep `peace_after_turns` apart, and a rewind never reads as one.
        let mut view = after(TICK - 20);
        let mut warn = specialist(true);
        assert_eq!(run(&mut warn, &view).len(), 1);
        for later in [TICK + 1, TICK + 9] {
            at(&mut view, later);
            assert!(run(&mut warn, &view).is_empty(), "tick {later}");
        }
        at(&mut view, TICK + 10);
        assert_eq!(run(&mut warn, &view).len(), 1);
        at(&mut view, TICK - 5);
        assert_eq!(run(&mut warn, &view).len(), 1, "after a rewind");
    }

    /// **Peace is never gated by the raid class**; the raid ones are.
    #[test]
    fn only_the_peace_intent_escapes_the_raid_gate() {
        let mut view = frame(0.5);
        view.snapshot.populations[1].size = STRONGER_PEOPLE;
        hostile(&mut view, TICK - 10);
        for proposal in run(&mut specialist(true), &view) {
            assert_eq!(crate::specialists::intent_class(&proposal.intent), "peace");
        }
        let demand = run(&mut specialist(true), &frame(0.5));
        assert_eq!(crate::specialists::intent_class(&demand[0].intent), "raid");
    }

    /// **The share is the steady one**, never one turn's take: a hunt row that landed nothing this
    /// turn but realizes a steady yield is a major source (demanded, then scattered); one big kill on
    /// a poor herd is not.
    #[test]
    fn the_share_reads_the_steady_yield_not_this_turns_take() {
        let herd = WarnSourceState {
            kind: WARN_SOURCE_HERD,
            herd_id: "herd_1".to_owned(),
            ..Default::default()
        };
        // `realized` and `taken` are the herd row's steady yield and this turn's take; the rest of the
        // band's steady food is 1.0.
        let with_herd = |realized: f32, taken: f32| {
            let mut view = frame(0.5);
            view.snapshot.populations[0].labor_assignments = vec![
                LaborAssignmentState {
                    kind: ROLE_HUNT.to_owned(),
                    workers: 3,
                    fauna_id: "herd_1".to_owned(),
                    realized_yield: realized,
                    actual_yield: taken,
                    ..Default::default()
                },
                row(OTHER_TILE.0, OTHER_TILE.1, 1.0),
            ];
            view.snapshot.populations[0].food_income = taken + 1.0;
            view.snapshot.warn_off.foreign_workings = vec![ForeignWorkingState {
                source: herd.clone(),
                x: SOURCE_TILE.0,
                y: SOURCE_TILE.1,
                faction: RIVAL,
                band: RIVAL_BAND,
                ours_too: true,
            }];
            view
        };
        // A wait turn on the main herd (steady 1.0 of 2.0): still demanded.
        let wait = with_herd(1.0, 0.0);
        let demand = run(&mut specialist(true), &wait);
        assert_eq!(intents(&demand), vec!["warn_off:raid:demand:herd_1"]);
        assert!(matches!(
            &demand[0].commands[..],
            [CommandPayload::DemandLeave { source: DealingSource::Herd { id }, .. }] if id == "herd_1"
        ));
        // The same herd refused: scattered on a wait turn too.
        let mut refused = with_herd(1.0, 0.0);
        refused.snapshot.warn_off.refused_demands = vec![RefusedDemandState {
            demander: FACTION,
            refuser: RIVAL,
            source: herd.clone(),
            turn: TICK - 1,
        }];
        assert_eq!(
            intents(&run(&mut specialist(true), &refused)),
            vec!["warn_off:raid:scatter:herd_1"]
        );
        // One big kill on a poor herd (steady 0.1 of 1.1, a kill of 5.0): not major.
        let kill = with_herd(0.1, 5.0);
        assert!(run(&mut specialist(true), &kill).is_empty());
        let mut refused_kill = with_herd(0.1, 5.0);
        refused_kill.snapshot.warn_off.refused_demands =
            refused.snapshot.warn_off.refused_demands.clone();
        assert!(run(&mut specialist(true), &refused_kill).is_empty());
    }

    /// **A demand travels with an envoy**, and only a band with the hands for one sends it.
    #[test]
    fn a_band_without_the_hands_for_an_envoy_sends_no_demand() {
        let mut view = frame(0.5);
        view.snapshot.populations[0].working_age = 0;
        assert!(run(&mut specialist(true), &view).is_empty());
    }
}
