//! **`War`** — the seat's war, raised only when the plan has war goals (`docs/plan_battles.md` ->
//! "The AI's appetite for war"; `docs/plan_ai_opponents.md` §4). A people that will not raid never
//! gets here: every intent is `war:raid:<what>:<subject>`, so the arbiter's `will_raid` gate
//! forbids the lot for a profile that does not raid.
//!
//! **The plan decides whether there is a war.** `Plan::war_goals` is `None` unless the rules
//! orchestrator has a trigger in force (a threat, a planned attack); with none, `War` starts
//! **nothing new** — no raise, no march, no attack on an army. Its standing follow-ups stay: an
//! `awaiting_victory` unit is answered (`conquer` for an expansionist people, else `raid`) and a
//! `marching` unit out of supply is recalled, always.
//!
//! - **`Attack { band }`**: raise or march only against that band, and only while it is still a
//!   valid target from the band considered. A war party is `min(army_wanted, warPartyMax, militia)`
//!   warriors (and never under `war_min_warriors_to_raid`). A band in a tribe is levied: its home
//!   Squad is resized to `army_wanted` and marched once it holds enough.
//! - **`Defend`**: no band is attacked. A sighted army is attacked by the best home or away unit
//!   able to (below), a war party is raised for one, sized as above, and a tribe's Squad is levied
//!   to `army_wanted`.
//! - **A sighted army** may be attacked under either aim: weaker by `fight_odds` (`enemy warriors x
//!   fight_odds <= own warriors`) and within `war_reach_tiles` of the unit's own hex.
//!
//! **A target** is the shared reading in [`super::targeting`]: a foreign band the people has met,
//! visible, in reach, and weaker (the army a fight with it wants fits what the band can field).
//! The score is `gain`, in `0..=1` like the other specialists' (the arbiter applies the plan's
//! priority for War; War does not).
//! Ties go to the nearer band, then the lower band id.
//!
//! **No claims**: a raise and a march move no worker off a row and set no row, band move or split,
//! so `Cost` is `claimed(0, ..)` of the commands, which is empty. The sim refuses a march at a
//! people not yet met, so the seat targets only a band its people has met.

use sim_runtime::{CommandPayload, SightedArmyState, UnitOrderAction, UnitState};

use super::targeting::{
    estimated_size, is_sendable, marches_on_band, Target, Targeting, KIND_WAR_PARTY, STATUS_HOME,
};
use super::{intent_key, Cost, Proposal, Proposals, Specialist, SpecialistId, INTENT_CLASS_RAID};
use crate::geometry::Tile;
use crate::ground::GroundReadings;
use crate::orchestrator::{Plan, VictoryOrder, WarAim, WarGoals};
use crate::profile::{Modifiers, WarTuning};
use crate::view::{band_tile, SeatMemory, SeatView};

/// The specialist's id.
pub const SPECIALIST_WAR: SpecialistId = "war";

/// `UnitState::status` words (`army/mod.rs`).
const STATUS_MARCHING: &str = "marching";
const STATUS_RETURNING: &str = "returning";
/// A unit standing on a source it scattered a crew from (`warn_soldiers.rs`).
pub(crate) const STATUS_HOLDING: &str = "holding";
const STATUS_AWAITING_VICTORY: &str = "awaiting_victory";
/// The victory orders sent (`unit_victory`).
/// The `<what>` tokens of an intent key; the class token is [`INTENT_CLASS_RAID`].
const WHAT_RAISE: &str = "raise";
const WHAT_MARCH: &str = "march";
const WHAT_VICTORY: &str = "victory";
const WHAT_RECALL: &str = "recall";
const WHAT_ATTACK: &str = "attack";
/// `UnitState::status` words of an away unit that may still be sent at an army (not fighting, not
/// waiting on a victory order). An `assembling` unit is away (it stands in its own camp for its first
/// turn) and is retargeted in place without restarting the assembly.
const STATUSES_RETARGETABLE: [&str; 6] = [
    "assembling",
    "mustering",
    "marching",
    "arrived",
    STATUS_HOLDING,
    STATUS_RETURNING,
];
/// A duty is weighed at face value; the score only orders the log.
const DUTY_SCORE: f32 = 1.0;

/// What a raised war party is aimed at: a band, or a sighted army (by unit id).
#[derive(Debug, Clone, Copy, PartialEq)]
enum WarTarget {
    Band(u64),
    Army(u64),
}

/// **Whether giving soldiers to `squad` would put a headquarters past the units its leader handles.**
/// A unit counts once it has soldiers or is asked for them; asking in one that already does adds
/// nothing anywhere above it.
fn overloads_headquarters(army: &[UnitState], squad: &UnitState) -> bool {
    let occupied = |unit: &UnitState| unit.warriors > 0 || unit.soldiers_want > 0;
    let mut child = squad;
    while !occupied(child) {
        let Some(parent) = army.iter().find(|unit| unit.id == child.parent) else {
            break;
        };
        let under = army
            .iter()
            .filter(|unit| unit.parent == parent.id && occupied(unit))
            .count();
        if parent.hq_units_limit > 0 && under >= parent.hq_units_limit as usize {
            return true;
        }
        child = parent;
    }
    false
}

pub struct War {
    faction: u32,
    modifiers: Modifiers,
    targeting: Targeting,
}

impl War {
    pub fn new(faction: u32, modifiers: Modifiers, levers: WarTuning) -> Self {
        Self {
            faction,
            modifiers,
            targeting: Targeting::new(faction, levers, modifiers.fight_odds),
        }
    }

    /// **The best sighted army this unit may be sent at**: within `reach_tiles` of the unit's band
    /// and weaker by the odds lever (`enemy warriors x fight_odds <= own warriors`). Gain is
    /// `enemy / own x fight_odds` (`0..=1`, `1` at exactly the odds) discounted by distance as a
    /// band's is. Ties: nearer, then lower enemy unit id.
    fn best_army<'a>(
        &self,
        view: &'a SeatView,
        unit: &UnitState,
        odds: f32,
    ) -> Option<(&'a SightedArmyState, f32, u32)> {
        // The unit's own hex: the party's while away, the camp's at home.
        // **A unit on its way to a camp is not drawn off by the scouts watching it**: they step
        // back as it comes on, so a chase would only take it off its road.
        // A march or a hold at a source is no road to a camp: scouts may draw it off.
        let on_the_road =
            marches_on_band(unit) && unit.status != STATUS_HOME && unit.status != STATUS_RETURNING;
        self.best_army_for(
            view,
            Tile::new(unit.x, unit.y),
            unit.warriors,
            odds,
            !on_the_road,
        )
    }

    /// [`Targeting::best_army_for`]: the best army a would-be force of `own` warriors at `from`
    /// may be sent at.
    fn best_army_for<'a>(
        &self,
        view: &'a SeatView,
        from: Tile,
        own: u32,
        odds: f32,
        scouts_too: bool,
    ) -> Option<(&'a SightedArmyState, f32, u32)> {
        self.targeting
            .best_army_for(view, from, own, odds, scouts_too)
    }

    /// The `unit_attack` bid for `unit` on its best sighted army, if there is one.
    ///
    /// **Several camps, one gathering.** Every other home unit that would pick the same army joins
    /// the bid, and when they stand in two or more different camps each order carries `muster=` the
    /// tile of the camp nearest the army (`muster_tile`), so the units gather before they set off
    /// and arrive together. One unit, or every unit from one camp, carries no muster.
    fn attack(
        &self,
        view: &SeatView,
        sendable: &[&UnitState],
        unit: &UnitState,
        odds: f32,
    ) -> Option<Proposal> {
        let (enemy, gain, distance) = self.best_army(view, unit, odds)?;
        let mut group = vec![unit];
        if unit.status == STATUS_HOME {
            group.extend(sendable.iter().copied().filter(|other| {
                other.id != unit.id
                    && other.status == STATUS_HOME
                    && other.warriors > 0
                    && self
                        .best_army(view, other, odds)
                        .is_some_and(|(best, _, _)| best.unit == enemy.unit)
            }));
        }
        let muster = muster_tile(
            view.grid(),
            Tile::new(enemy.x, enemy.y),
            &group
                .iter()
                .map(|u| Tile::new(u.x, u.y))
                .collect::<Vec<_>>(),
        );
        let commands: Vec<CommandPayload> = group
            .iter()
            .map(|u| {
                self.unit_order(UnitOrderAction::Attack {
                    unit: u.id,
                    enemy_unit: enemy.unit,
                    muster: muster.map(|tile| (tile.x, tile.y)),
                })
            })
            .collect();
        let warriors: u32 = group.iter().map(|u| u.warriors).sum();
        let mut proposal = self.proposal(
            WHAT_ATTACK,
            enemy.unit,
            unit.home_band,
            commands[0].clone(),
            gain,
            format!(
                "attack {} ({}, {} warriors, {distance} tiles out) with {} warriors{}",
                enemy.unit_name,
                enemy.people_name,
                estimated_size(enemy),
                warriors,
                muster.map_or(String::new(), |tile| format!(
                    ", {} units mustering at {},{}",
                    group.len(),
                    tile.x,
                    tile.y
                ))
            ),
        );
        proposal.cost = Cost::claimed(0, unit.home_band, &commands);
        proposal.commands = commands;
        Some(proposal)
    }

    /// Whether `unit` is chasing an army that is still in the sighted set: it keeps it.
    fn keeps_chase(view: &SeatView, unit: &UnitState) -> bool {
        unit.target_unit != 0
            && view
                .snapshot
                .sighted_armies
                .iter()
                .any(|enemy| enemy.in_sight && enemy.unit == unit.target_unit)
    }

    fn proposal(
        &self,
        what: &str,
        subject: u64,
        band: u64,
        command: CommandPayload,
        score: f32,
        reason: String,
    ) -> Proposal {
        let commands = vec![command];
        Proposal {
            cost: Cost::claimed(0, band, &commands),
            commands,
            intent: intent_key(
                SPECIALIST_WAR,
                INTENT_CLASS_RAID,
                format!("{what}:{subject}"),
            ),
            score,
            reason,
            memo: None,
            standing: what == WHAT_VICTORY || what == WHAT_RECALL,
        }
    }

    fn unit_order(&self, action: UnitOrderAction) -> CommandPayload {
        CommandPayload::UnitOrder {
            faction_id: self.faction,
            action,
        }
    }

    /// What a unit that is away is owed this turn: the victory order, or a recall. Always
    /// proposed, whatever the plan says.
    fn follow_up(&self, plan: &Plan, unit: &UnitState) -> Option<Proposal> {
        match unit.status.as_str() {
            STATUS_AWAITING_VICTORY => {
                // The plan's order after a win; with no war in force, the profile's default.
                let order = plan
                    .war_goals()
                    .map_or_else(
                        || VictoryOrder::default_for(self.modifiers.expansionist),
                        |goals| goals.after_win,
                    )
                    .as_str();
                Some(self.proposal(
                    WHAT_VICTORY,
                    unit.id,
                    unit.home_band,
                    self.unit_order(UnitOrderAction::Victory {
                        unit: unit.id,
                        order: order.to_owned(),
                    }),
                    DUTY_SCORE,
                    format!("{} won at band {}: {order}", unit.name, unit.target_band),
                ))
            }
            STATUS_MARCHING if !unit.in_supply => Some(self.proposal(
                WHAT_RECALL,
                unit.id,
                unit.home_band,
                self.unit_order(UnitOrderAction::Recall { unit: unit.id }),
                DUTY_SCORE,
                if marches_on_band(unit) {
                    format!(
                        "{} is out of supply on the march to band {}: recall",
                        unit.name, unit.target_band
                    )
                } else {
                    format!(
                        "{} is out of supply on the march to a source: recall",
                        unit.name
                    )
                },
            )),
            _ => None,
        }
    }

    /// **The march of a ready Squad on the planned band** (`Attack` only): the home Squads holding
    /// at least the minimum, each weighed against the named band from its own band's camp with its
    /// own warriors as the force; the best one is marched.
    fn march_squad(&self, view: &SeatView, sendable: &[&UnitState], band: u64) -> Option<Proposal> {
        sendable
            .iter()
            .filter(|unit| self.targeting.is_ready_squad(unit))
            .filter_map(|unit| {
                let home = view.band(unit.home_band)?;
                let target =
                    self.targeting
                        .best(view, band_tile(home), unit.warriors, Some(band))?;
                Some((*unit, target))
            })
            .min_by(|a, b| Self::better(&a.1, a.0.id, &b.1, b.0.id))
            .map(|(unit, target)| {
                self.proposal(
                    WHAT_MARCH,
                    unit.id,
                    unit.home_band,
                    self.unit_order(UnitOrderAction::March {
                        unit: unit.id,
                        target_band: target.band,
                        source: None,
                        food_turns: None,
                        muster: None,
                    }),
                    target.gain,
                    format!(
                        "march {} warriors on band {} ({} people, {} tiles out)",
                        unit.warriors, target.band, target.size, target.distance
                    ),
                )
            })
    }

    /// Ordering for "the best": higher gain, then nearer, then lower id.
    fn better(a: &Target, a_id: u64, b: &Target, b_id: u64) -> std::cmp::Ordering {
        b.gain
            .total_cmp(&a.gain)
            .then(a.distance.cmp(&b.distance))
            .then(a_id.cmp(&b_id))
    }
}

/// **Where a group of units from different camps gathers**: the tile of the camp nearest the
/// target (ties to the lowest `(x, y)`), or `None` when every unit stands in one camp (or there is
/// one unit), since there is nothing to gather.
fn muster_tile(grid: crate::geometry::Grid, target: Tile, camps: &[Tile]) -> Option<Tile> {
    let first = camps.first()?;
    if camps.iter().all(|camp| camp == first) {
        return None;
    }
    camps
        .iter()
        .min_by_key(|camp| (grid.distance(**camp, target), camp.x, camp.y))
        .copied()
}

impl Specialist for War {
    fn id(&self) -> SpecialistId {
        SPECIALIST_WAR
    }

    fn propose(
        &mut self,
        view: &SeatView,
        plan: &Plan,
        _memory: &SeatMemory,
        _ground: &GroundReadings,
    ) -> Proposals {
        let mut proposals = Vec::new();
        let army = &view.snapshot.army;
        // The units that can be sent: a Squad (with a home band) and a war party.
        let sendable: Vec<&UnitState> = army.iter().filter(|u| is_sendable(u)).collect();
        proposals.extend(
            sendable
                .iter()
                .filter(|u| u.status != STATUS_HOME)
                .filter_map(|u| self.follow_up(plan, u)),
        );
        // **No war goals, no new war**: only the standing follow-ups above.
        let Some(goals) = plan.war_goals() else {
            return Proposals {
                proposals,
                ..Proposals::default()
            };
        };
        let at_war = sendable.iter().any(|u| u.status != STATUS_HOME);
        // The odds the plan wants over an army before it is attacked; `None` holds against armies.
        let army_odds = goals.engage_armies.then_some(goals.army_odds);
        // **A sighted army is weighed as a band is**, under either aim. A unit chasing an army
        // still in the sighted set keeps it; any other unit at home, or away (supplied, not
        // fighting), may be sent at the best army in reach. One attack a turn: the best of them.
        let mut attack = sendable
            .iter()
            .filter(|u| u.warriors > 0)
            .filter(|u| {
                u.status == STATUS_HOME
                    || (STATUSES_RETARGETABLE.contains(&u.status.as_str())
                        && u.in_supply
                        && u.battle == 0
                        && !Self::keeps_chase(view, u))
            })
            .filter_map(|u| self.attack(view, &sendable, u, army_odds?))
            .max_by(|a, b| a.score.total_cmp(&b.score));
        if !at_war {
            match goals.aim {
                WarAim::Attack { band } => {
                    // The better of a march on the planned band and an attack on an army.
                    if let Some(march) = self.march_squad(view, &sendable, band) {
                        if attack.as_ref().is_some_and(|a| a.score >= march.score) {
                            proposals.extend(attack.take());
                        } else {
                            proposals.push(march);
                            attack = None;
                        }
                    } else if attack.is_none() {
                        proposals.extend(self.raise_for_war(view, goals));
                    }
                }
                WarAim::Defend => {
                    if attack.is_none() {
                        proposals.extend(self.raise_for_war(view, goals));
                    }
                }
            }
        }
        proposals.extend(attack);
        Proposals {
            proposals,
            ..Proposals::default()
        }
    }
}

impl War {
    /// **Raise the people for the war the plan calls for**, when nobody is ready to march and no
    /// army is to be attacked:
    ///
    /// - A band in **no tribe** has no guard to levy: the best such band with a militia of at least
    ///   `war_min_warriors_to_raid` raises a `war_party` of `min(army_wanted, war_party_max,
    ///   militia)`, against the planned band (`Attack`) or a sighted army (`Defend`).
    /// - A band in a tribe is levied by its guard: a home Squad whose want is under `army_wanted`
    ///   is asked for it (`unit_resize`); the levy fills it over the next turns and the Squad is
    ///   then marched (or sent at an army).
    fn raise_for_war(&self, view: &SeatView, goals: WarGoals) -> Option<Proposal> {
        // What the aim picks for a force of `party` warriors standing at `from`: the target, its
        // gain, its distance and the reason's tail.
        let pick = |from: Tile, party: u32| -> Option<(WarTarget, f32, u32, String)> {
            match goals.aim {
                WarAim::Attack { band } => {
                    self.targeting
                        .best(view, from, party, Some(band))
                        .map(|target| {
                            let reason = format!(
                                "against band {} ({} people, {} tiles out)",
                                target.band, target.size, target.distance
                            );
                            (
                                WarTarget::Band(target.band),
                                target.gain,
                                target.distance,
                                reason,
                            )
                        })
                }
                WarAim::Defend => self
                    .best_army_for(view, from, party, goals.army_odds, true)
                    .filter(|_| goals.engage_armies)
                    .map(|(enemy, gain, d)| {
                        let reason = format!(
                            "against army {} ({}, {} warriors, {d} tiles out)",
                            enemy.unit_name,
                            enemy.people_name,
                            estimated_size(enemy)
                        );
                        (WarTarget::Army(enemy.unit), gain, d, reason)
                    }),
            }
        };
        let best = view
            .own_bands(self.faction)
            .filter_map(|band| {
                // Never ask for more than can go: the sim refuses a count above `war_party_max`.
                let party = self.targeting.war_party_size(band, goals.army_wanted)?;
                let (target, gain, distance, reason) = pick(band_tile(band), party)?;
                Some((band.band_id, party, (target, gain, distance, reason)))
            })
            .max_by(|a, b| {
                a.2 .1
                    .total_cmp(&b.2 .1)
                    .then(b.2 .2.cmp(&a.2 .2))
                    .then(b.0.cmp(&a.0))
            });
        if let Some((band, party, (target, gain, _, reason))) = best {
            let (target_band, target_unit) = match target {
                WarTarget::Band(id) => (id, 0),
                WarTarget::Army(id) => (0, id),
            };
            return Some(self.proposal(
                WHAT_RAISE,
                band,
                band,
                self.unit_order(UnitOrderAction::WarParty {
                    band_id: band,
                    count: party,
                    target_band,
                    target_unit,
                    source: None,
                    food_turns: None,
                }),
                gain,
                format!("raise a war party of {party} from band {band}'s militia {reason}"),
            ));
        }
        let want = goals.army_wanted;
        view.snapshot
            .army
            .iter()
            .filter(|u| u.kind != KIND_WAR_PARTY && u.has_home_band)
            .filter(|u| u.status == STATUS_HOME && u.soldiers_want < want)
            .filter_map(|squad| {
                let band = view.band(squad.home_band)?;
                let (_, gain, distance, reason) = pick(band_tile(band), want)?;
                Some((squad, gain, distance, reason))
            })
            .max_by(|a, b| {
                // A Squad that leaves every headquarters within what its leader handles comes first.
                let room = |squad: &UnitState| !overloads_headquarters(&view.snapshot.army, squad);
                room(a.0)
                    .cmp(&room(b.0))
                    .then(a.1.total_cmp(&b.1))
                    .then(b.2.cmp(&a.2))
                    .then(b.0.id.cmp(&a.0.id))
            })
            .map(|(squad, gain, _, reason)| {
                self.proposal(
                    WHAT_RAISE,
                    squad.id,
                    squad.home_band,
                    self.unit_order(UnitOrderAction::Resize {
                        unit: squad.id,
                        warriors: want,
                    }),
                    gain,
                    format!(
                        "ask the levy for {want} soldiers in {} {reason}",
                        squad.name
                    ),
                )
            })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::orchestrator::Goals;
    use crate::profile::AiProfiles;
    use crate::specialists::targeting::{KIND_HEADQUARTERS, KIND_SCOUTS};
    use crate::view::VISIBILITY_ACTIVE;
    use sim_runtime::{PopulationCohortState, WorldSnapshot};

    const FACTION: u32 = 2;
    const RIVAL: u32 = 5;
    const OWN_BAND: u64 = 10;
    const RIVAL_BAND: u64 = 50;
    const RASTER: u32 = 40;
    const HOME_WARRIORS: u32 = 10;
    /// `UnitState::kind` of a Squad.
    const KIND_SQUAD: &str = "squad";

    fn levers() -> WarTuning {
        AiProfiles::builtin().tuning.war()
    }

    /// The shipped rover's modifiers: expansionist, `fight_odds` 1.25.
    fn modifiers() -> Modifiers {
        AiProfiles::builtin().profile("rover").unwrap().modifiers
    }

    fn odds() -> f32 {
        modifiers().fight_odds
    }

    /// The warriors a fight with `size` people wants, as the shared reading counts them.
    fn wanted(size: u32) -> u32 {
        Targeting::new(FACTION, levers(), odds()).army_wanted(size)
    }

    fn band(id: u64, faction: u32, x: u32, size: u32) -> PopulationCohortState {
        PopulationCohortState {
            band_id: id,
            faction,
            current_x: x,
            current_y: 0,
            size,
            ..Default::default()
        }
    }

    fn unit(id: u64, kind: &str, warriors: u32, status: &str) -> UnitState {
        UnitState {
            id,
            kind: kind.to_owned(),
            home_band: OWN_BAND,
            has_home_band: true,
            warriors,
            status: status.to_owned(),
            in_supply: true,
            ..Default::default()
        }
    }

    fn view(army: Vec<UnitState>, rival_size: u32, rival_x: u32) -> SeatView {
        let mut snapshot = WorldSnapshot::default();
        snapshot.visibility_raster.width = RASTER;
        snapshot.visibility_raster.height = RASTER;
        snapshot.visibility_raster.samples = vec![VISIBILITY_ACTIVE; (RASTER * RASTER) as usize];
        snapshot.populations = vec![
            band(OWN_BAND, FACTION, 0, 40),
            band(RIVAL_BAND, RIVAL, rival_x, rival_size),
        ];
        snapshot.army = army;
        SeatView {
            snapshot,
            last_acted_tick: None,
        }
    }

    /// A view of a band whose militia is `militia` and no Squad (a band in no tribe).
    fn view_militia(militia: u32, rival_size: u32, rival_x: u32) -> SeatView {
        let mut v = view(Vec::new(), rival_size, rival_x);
        v.snapshot.populations[0].militia = militia;
        // Realistic: every militia member can go unless a test says workers are short.
        v.snapshot.populations[0].war_party_max = militia;
        v
    }

    /// A plan whose war goals are `goals` (none: the plan calls for no war).
    fn plan_of(goals: Option<WarGoals>) -> Plan {
        let mut plan = Plan::pass_through(0);
        if let Some(goals) = goals {
            plan.goals.insert(SPECIALIST_WAR, Goals::War(goals));
        }
        plan
    }

    fn attack_band(band: u64, army_wanted: u32) -> Plan {
        plan_of(Some(WarGoals::of_people(
            WarAim::Attack { band },
            army_wanted,
            &modifiers(),
        )))
    }

    fn defend(army_wanted: u32) -> Plan {
        plan_of(Some(WarGoals::of_people(
            WarAim::Defend,
            army_wanted,
            &modifiers(),
        )))
    }

    fn propose_as(modifiers: Modifiers, plan: &Plan, view: &SeatView) -> Vec<Proposal> {
        War::new(FACTION, modifiers, levers())
            .propose(view, plan, &SeatMemory::default(), &GroundReadings::new())
            .proposals
    }

    fn propose(plan: &Plan, view: &SeatView) -> Vec<Proposal> {
        propose_as(modifiers(), plan, view)
    }

    fn action(proposal: &Proposal) -> &UnitOrderAction {
        match &proposal.commands[..] {
            [CommandPayload::UnitOrder { action, .. }] => action,
            other => panic!("not one unit order: {other:?}"),
        }
    }

    /// **No war goals, no new war.** With ready warriors, a weaker band in reach and a weaker army
    /// sighted, the plan that calls for no war yields nothing; the standing follow-ups are always
    /// proposed.
    #[test]
    fn no_war_goals_means_only_the_standing_follow_ups() {
        let none = plan_of(None);
        let mut v = view_militia(HOME_WARRIORS, 20, 3);
        v.snapshot.army = vec![unit(2, KIND_SQUAD, 12, STATUS_HOME)];
        v.snapshot.sighted_armies = vec![sighted(77, 3, 3)];
        assert!(
            propose(&none, &v).is_empty(),
            "nothing raised, marched or attacked"
        );
        // The same world with the goals is a war.
        assert!(!propose(&attack_band(RIVAL_BAND, wanted(20)), &v).is_empty());
        // A won fight is answered and an unsupplied march recalled whatever the plan says.
        let mut owed = view(vec![unit(2, KIND_SQUAD, 6, STATUS_AWAITING_VICTORY)], 20, 3);
        let mut marching = unit(3, KIND_SQUAD, 6, STATUS_MARCHING);
        marching.in_supply = false;
        owed.snapshot.army.push(marching);
        let proposals = propose(&none, &owed);
        assert_eq!(proposals.len(), 2, "{proposals:?}");
        assert!(proposals.iter().all(|p| p.standing));
        assert!(matches!(
            action(&proposals[0]),
            UnitOrderAction::Victory { unit: 2, .. }
        ));
        assert!(matches!(
            action(&proposals[1]),
            UnitOrderAction::Recall { unit: 3 }
        ));
    }

    /// **An attack aim raises a party sized to the army wanted**, capped by `warPartyMax` and the
    /// militia, against the planned band only.
    #[test]
    fn an_attack_raises_a_party_of_the_army_wanted_capped_by_what_can_go() {
        let army_wanted = wanted(20);
        assert!(
            army_wanted < HOME_WARRIORS,
            "liveness: a party under the militia"
        );
        let v = view_militia(HOME_WARRIORS, 20, 3);
        let proposals = propose(&attack_band(RIVAL_BAND, army_wanted), &v);
        let [draft] = &proposals[..] else {
            panic!("liveness: one draft: {proposals:?}")
        };
        assert!(matches!(
            action(draft),
            UnitOrderAction::WarParty { band_id: OWN_BAND, count, target_band: RIVAL_BAND, target_unit: 0, .. }
                if *count == army_wanted
        ));
        assert!(draft.score > 0.0 && draft.score <= 1.0);
        assert_eq!(crate::specialists::intent_class(&draft.intent), "raid");
        assert!(draft.reason.contains("band 50"));
        // A larger want than can go (a threat sized the army up) is capped by warPartyMax, and by
        // the militia.
        let can_go = army_wanted + 2;
        let mut few = view_militia(HOME_WARRIORS, 20, 3);
        few.snapshot.populations[0].war_party_max = can_go;
        let capped = propose(&attack_band(RIVAL_BAND, HOME_WARRIORS * 4), &few);
        assert!(
            matches!(
                action(&capped[0]),
                UnitOrderAction::WarParty { count, .. } if *count == can_go
            ),
            "{capped:?}"
        );
        let all = propose(
            &attack_band(RIVAL_BAND, HOME_WARRIORS * 4),
            &view_militia(HOME_WARRIORS, 20, 3),
        );
        assert!(matches!(
            action(&all[0]),
            UnitOrderAction::WarParty { count, .. } if *count == HOME_WARRIORS
        ));
        // A band that cannot field what the target wants is no source for the attack.
        few.snapshot.populations[0].war_party_max = army_wanted - 1;
        assert!(propose(&attack_band(RIVAL_BAND, army_wanted), &few).is_empty());
    }

    /// **An attack aim names its band**: another weaker band in reach is never attacked, and a
    /// planned band no longer valid raises nothing.
    #[test]
    fn an_attack_aims_only_at_its_named_band() {
        let mut v = view_militia(HOME_WARRIORS, 20, 1);
        v.snapshot.populations.push(band(51, RIVAL, 5, 20));
        let proposals = propose(&attack_band(51, wanted(20)), &v);
        let [draft] = &proposals[..] else {
            panic!("liveness: one draft: {proposals:?}")
        };
        assert!(matches!(
            action(draft),
            UnitOrderAction::WarParty {
                target_band: 51,
                ..
            }
        ));
        // The named band is out of reach, or unknown: nothing, though band 50 is right there.
        v.snapshot.populations[2].current_x = levers().reach_tiles + 1;
        assert!(propose(&attack_band(51, wanted(20)), &v).is_empty());
        assert!(propose(&attack_band(99, wanted(20)), &v).is_empty());
    }

    /// **A defence attacks no band**: with a weaker band in reach and a Squad ready, nothing is
    /// marched or raised until an army is sighted.
    #[test]
    fn a_defence_attacks_no_band_but_answers_a_sighted_army() {
        let army_wanted = wanted(20);
        let plan = defend(army_wanted);
        let squads = vec![unit(2, KIND_SQUAD, 12, STATUS_HOME)];
        assert!(
            propose(&plan, &view(squads.clone(), 20, 3)).is_empty(),
            "no march on a band"
        );
        assert!(
            propose(&plan, &view_militia(HOME_WARRIORS, 20, 3)).is_empty(),
            "no raise at a band"
        );
        // A weaker army in reach: the lone band raises a party at it ...
        let mut lone = view_militia(HOME_WARRIORS, 4000, 3);
        let army_size = (army_wanted as f32 / odds()).floor() as u32;
        lone.snapshot.sighted_armies = vec![sighted(77, army_size, 2)];
        let proposals = propose(&plan, &lone);
        let [raise] = &proposals[..] else {
            panic!("liveness: one raise: {proposals:?}")
        };
        assert!(matches!(
            action(raise),
            UnitOrderAction::WarParty { band_id: OWN_BAND, target_band: 0, target_unit: 77, count, .. }
                if *count == army_wanted
        ));
        assert!(raise.reason.contains("army 77"), "{}", raise.reason);
        assert_eq!(raise.intent, "war:raid:raise:10");
        // ... a Squad at home attacks it.
        let mut home = view(squads, 20, 3);
        home.snapshot.sighted_armies = vec![sighted(77, army_size, 2)];
        assert_eq!(attack_of(&propose(&plan, &home)), Some((2, 77)));
        // An army out of sight is not a target; one that outmatches the party is not either.
        lone.snapshot.sighted_armies[0].in_sight = false;
        assert!(propose(&plan, &lone).is_empty());
        lone.snapshot.sighted_armies = vec![sighted(77, army_wanted * 4, 2)];
        assert!(propose(&plan, &lone).is_empty());
    }

    /// **A tribe's band is levied, never raised from**: the Squad is asked for the army wanted, a
    /// band in a tribe raises no war party of its own, and a Squad already asked waits.
    #[test]
    fn a_tribe_asks_the_levy_for_the_army_wanted_in_a_squad_and_raises_no_war_party() {
        let army_wanted = wanted(20);
        let plan = attack_band(RIVAL_BAND, army_wanted);
        let mut squad = unit(2, KIND_SQUAD, 0, STATUS_HOME);
        squad.soldiers_want = 0;
        let mut v = view(vec![squad], 20, 3);
        v.snapshot.populations[0].militia = HOME_WARRIORS;
        v.snapshot.populations[0].war_party_max = HOME_WARRIORS;
        v.snapshot.populations[0].tribe_id = 9;
        let proposals = propose(&plan, &v);
        let [ask] = &proposals[..] else {
            panic!("liveness: one resize: {proposals:?}")
        };
        assert!(matches!(
            action(ask),
            UnitOrderAction::Resize { unit: 2, warriors } if *warriors == army_wanted
        ));
        // A band in a tribe with no Squad raises nothing.
        v.snapshot.army.clear();
        assert!(propose(&plan, &v).is_empty());
        // A Squad already asked for the army waits for its soldiers.
        let mut asked = unit(2, KIND_SQUAD, 0, STATUS_HOME);
        asked.soldiers_want = army_wanted;
        v.snapshot.army = vec![asked];
        assert!(propose(&plan, &v).is_empty());
    }

    #[test]
    fn a_squad_at_home_is_marched_on_the_planned_band_once_it_holds_the_army_wanted() {
        let army_wanted = wanted(20);
        let plan = attack_band(RIVAL_BAND, army_wanted);
        let proposals = propose(
            &plan,
            &view(vec![unit(2, KIND_SQUAD, army_wanted, STATUS_HOME)], 20, 3),
        );
        let [march] = &proposals[..] else {
            panic!("liveness: one march: {proposals:?}")
        };
        assert!(matches!(
            action(march),
            UnitOrderAction::March {
                unit: 2,
                target_band: RIVAL_BAND,
                source: None,
                food_turns: None,
                muster: None
            }
        ));
        // Holding the minimum but not the army the band wants: not marched, the levy is asked.
        let mut thin = unit(2, KIND_SQUAD, levers().min_warriors_to_raid, STATUS_HOME);
        thin.soldiers_want = levers().min_warriors_to_raid;
        assert!(army_wanted > thin.warriors, "liveness: the band wants more");
        let proposals = propose(&plan, &view(vec![thin], 20, 3));
        assert!(
            matches!(action(&proposals[0]), UnitOrderAction::Resize { warriors, .. } if *warriors == army_wanted),
            "{proposals:?}"
        );
    }

    #[test]
    fn the_levy_is_asked_in_a_squad_whose_headquarters_has_room() {
        let army_wanted = wanted(20);
        let plan = attack_band(RIVAL_BAND, army_wanted);
        let squad = |id: u64, parent: u64, want: u32| UnitState {
            parent,
            soldiers_want: want,
            ..unit(id, KIND_SQUAD, 0, STATUS_HOME)
        };
        let headquarters = |id: u64, limit: u32| UnitState {
            hq_units_limit: limit,
            has_home_band: false,
            ..unit(id, "unit", 0, STATUS_HOME)
        };
        // Unit 20 already handles the one it can; unit 30 has room.
        let mut v = view(
            vec![
                headquarters(20, 1),
                headquarters(30, 1),
                squad(1, 20, army_wanted),
                squad(2, 20, 0),
                squad(3, 30, 0),
            ],
            20,
            3,
        );
        v.snapshot.populations[0].militia = HOME_WARRIORS;
        v.snapshot.populations[0].war_party_max = HOME_WARRIORS;
        v.snapshot.populations[0].tribe_id = 9;
        let asked = |v: &SeatView| match action(&propose(&plan, v)[0]) {
            UnitOrderAction::Resize { unit, .. } => *unit,
            other => panic!("a resize: {other:?}"),
        };
        assert_eq!(asked(&v), 3);
        // With no room anywhere the levy is still asked.
        v.snapshot.army.retain(|unit| unit.id != 3);
        assert_eq!(asked(&v), 2);
    }

    #[test]
    fn no_second_war_while_a_unit_is_away() {
        let army = vec![
            unit(2, KIND_SQUAD, 6, STATUS_MARCHING),
            unit(3, KIND_SQUAD, 6, STATUS_HOME),
        ];
        assert!(propose(&attack_band(RIVAL_BAND, wanted(20)), &view(army, 20, 3)).is_empty());
    }

    /// **The modifier decides the victory**: an expansionist people conquers, any other raids; both
    /// answers are standing bills.
    #[test]
    fn a_won_fight_is_conquered_by_an_expansionist_people_and_raided_by_any_other() {
        let army = || vec![unit(2, KIND_SQUAD, 6, STATUS_AWAITING_VICTORY)];
        let holder = Modifiers {
            expansionist: false,
            ..modifiers()
        };
        let raid = propose_as(holder, &plan_of(None), &view(army(), 20, 3));
        assert!(matches!(
            action(&raid[0]),
            UnitOrderAction::Victory { unit: 2, order } if order == "raid"
        ));
        assert!(raid[0].standing);
        let conquer = propose_as(
            Modifiers {
                expansionist: true,
                ..modifiers()
            },
            &plan_of(None),
            &view(army(), 20, 3),
        );
        assert!(matches!(
            action(&conquer[0]),
            UnitOrderAction::Victory { order, .. } if order == "conquer"
        ));
    }

    /// **The plan names the order after a win**; with no war in force, the profile's default.
    #[test]
    fn the_order_after_a_win_is_the_plans() {
        let won = || vec![unit(2, KIND_SQUAD, 6, STATUS_AWAITING_VICTORY)];
        let mut goals = WarGoals::of_people(WarAim::Defend, wanted(0), &modifiers());
        for order in [
            VictoryOrder::Raid,
            VictoryOrder::Raze,
            VictoryOrder::Conquer,
        ] {
            goals.after_win = order;
            let proposals = propose(&plan_of(Some(goals)), &view(won(), 20, 3));
            assert!(
                matches!(
                    action(&proposals[0]),
                    UnitOrderAction::Victory { order: sent, .. } if sent == order.as_str()
                ),
                "{order:?}"
            );
        }
    }

    /// **The plan's odds decide which armies are attacked**: hold attacks none, bold takes an even
    /// fight the profile's own odds would decline.
    #[test]
    fn the_plans_engagement_sets_the_odds_over_an_army() {
        let own = 12;
        let drafted = || vec![unit(2, KIND_SQUAD, own, STATUS_HOME)];
        // Stronger than the profile's odds allow, but not than an even fight.
        let even = vec![sighted(77, own, 3)];
        let mut goals = WarGoals::of_people(WarAim::Defend, wanted(0), &modifiers());
        let cautious = propose(
            &plan_of(Some(goals)),
            &view_with_army(drafted(), even.clone()),
        );
        assert_eq!(attack_of(&cautious), None, "{cautious:?}");
        goals.army_odds = crate::profile::MIN_FIGHT_ODDS;
        let bold = propose(
            &plan_of(Some(goals)),
            &view_with_army(drafted(), even.clone()),
        );
        assert_eq!(attack_of(&bold), Some((2, 77)), "{bold:?}");
        // Hold: a weak army in reach is left alone.
        goals.engage_armies = false;
        let weak = vec![sighted(77, 1, 3)];
        let held = propose(&plan_of(Some(goals)), &view_with_army(drafted(), weak));
        assert_eq!(attack_of(&held), None, "{held:?}");
    }

    #[test]
    fn a_marching_unit_out_of_supply_is_recalled() {
        let plan = defend(wanted(0));
        let mut marching = unit(2, KIND_SQUAD, 6, STATUS_MARCHING);
        assert!(propose(&plan, &view(vec![marching.clone()], 20, 3)).is_empty());
        marching.in_supply = false;
        let proposals = propose(&plan, &view(vec![marching], 20, 3));
        assert!(matches!(
            action(&proposals[0]),
            UnitOrderAction::Recall { unit: 2 }
        ));
    }

    #[test]
    fn too_few_warriors_a_stronger_band_or_one_out_of_reach_draft_nothing() {
        let army_wanted = wanted(20);
        let plan = attack_band(RIVAL_BAND, army_wanted);
        let few = levers().min_warriors_to_raid - 1;
        assert!(propose(&plan, &view_militia(few, 20, 3)).is_empty());
        let giant = (HOME_WARRIORS as f32 * levers().people_per_warrior / odds()).ceil() as u32 * 2;
        assert!(wanted(giant) > HOME_WARRIORS, "liveness: too big to match");
        assert!(propose(&plan, &view_militia(HOME_WARRIORS, giant, 3)).is_empty());
        assert!(propose(
            &plan,
            &view_militia(HOME_WARRIORS, 20, levers().reach_tiles + 1)
        )
        .is_empty());
        assert!(
            propose(&plan, &view_militia(HOME_WARRIORS, 0, 3)).is_empty(),
            "never seen with a population"
        );
    }

    /// **A band the people has not met is never a target, so nothing is raised for it** — the
    /// sim refuses the march, and the raised warriors would sit at home for good.
    #[test]
    fn an_unmet_band_is_no_target_and_a_connection_edge_or_a_sighting_meets_it() {
        let plan = attack_band(RIVAL_BAND, wanted(20));
        let mut unseen = view_militia(HOME_WARRIORS, 20, 3);
        let tile = band_tile(&unseen.snapshot.populations[1]);
        let index = unseen.grid().index(tile).unwrap();
        unseen.snapshot.visibility_raster.samples[index] = crate::view::VISIBILITY_DISCOVERED;
        assert!(propose(&plan, &unseen).is_empty(), "unseen, no edge: unmet");
        // A drafted unit at home is not marched at an unmet band either.
        let mut drafted = SeatView {
            snapshot: unseen.snapshot.clone(),
            last_acted_tick: None,
        };
        drafted.snapshot.army = vec![unit(2, KIND_SQUAD, 12, STATUS_HOME)];
        assert!(propose(&plan, &drafted).is_empty());
        // An edge from a band of another people does not count.
        unseen.snapshot.connections = vec![sim_runtime::ConnectionState {
            observer_band_id: RIVAL_BAND + 1,
            subject_band_id: RIVAL_BAND,
            ..Default::default()
        }];
        assert!(propose(&plan, &unseen).is_empty());
        // A parked edge (strength 0) from an own band is a meeting.
        unseen.snapshot.connections[0].observer_band_id = OWN_BAND;
        assert_eq!(propose(&plan, &unseen).len(), 1, "liveness: met by an edge");
    }

    fn sighted(unit: u64, size: u32, x: u32) -> SightedArmyState {
        SightedArmyState {
            unit,
            faction: RIVAL,
            unit_name: format!("army {unit}"),
            size_low: size,
            size_high: size,
            x,
            y: 0,
            in_sight: true,
            ..Default::default()
        }
    }

    fn view_with_army(units: Vec<UnitState>, armies: Vec<SightedArmyState>) -> SeatView {
        // The rival band is out of reach and unmet-proof: no band target competes.
        let mut v = view(units, 0, 0);
        v.snapshot.sighted_armies = armies;
        v
    }

    fn attack_of(proposals: &[Proposal]) -> Option<(u64, u64)> {
        proposals.iter().find_map(|p| match &p.commands[..] {
            [CommandPayload::UnitOrder {
                action:
                    UnitOrderAction::Attack {
                        unit, enemy_unit, ..
                    },
                ..
            }] => Some((*unit, *enemy_unit)),
            _ => None,
        })
    }

    /// Armies are attacked under either aim, never without goals.
    #[test]
    fn a_sighted_recon_party_in_reach_is_attacked_only_with_war_goals() {
        let drafted = || vec![unit(2, KIND_SQUAD, 12, STATUS_HOME)];
        let mut recon = sighted(1 << 62, 2, 3);
        recon.kind = "scouts".to_string();
        let proposals = propose(
            &defend(wanted(0)),
            &view_with_army(drafted(), vec![recon.clone()]),
        );
        assert_eq!(attack_of(&proposals), Some((2, 1 << 62)), "{proposals:?}");
        let under_attack = propose(
            &attack_band(RIVAL_BAND, wanted(20)),
            &view_with_army(drafted(), vec![recon.clone()]),
        );
        assert_eq!(
            attack_of(&under_attack),
            Some((2, 1 << 62)),
            "{under_attack:?}"
        );
        // No war goals, no chase.
        let calm = propose(&plan_of(None), &view_with_army(drafted(), vec![recon]));
        assert_eq!(attack_of(&calm), None, "{calm:?}");
    }

    #[test]
    fn a_sighted_headquarters_is_left_alone() {
        let drafted = || vec![unit(2, KIND_SQUAD, 12, STATUS_HOME)];
        let mut headquarters = sighted(1 << 61, 2, 1);
        headquarters.kind = KIND_HEADQUARTERS.to_string();
        let plan = defend(wanted(0));
        let ignored = propose(
            &plan,
            &view_with_army(drafted(), vec![headquarters.clone()]),
        );
        assert_eq!(attack_of(&ignored), None, "{ignored:?}");
        // An army farther off is still attacked.
        let army = propose(
            &plan,
            &view_with_army(drafted(), vec![headquarters, sighted(77, 2, 3)]),
        );
        assert_eq!(attack_of(&army), Some((2, 77)), "{army:?}");
    }

    #[test]
    fn a_unit_marching_on_a_camp_ignores_scouts_but_not_an_army() {
        let marching = || {
            let mut unit = unit(2, KIND_SQUAD, 12, STATUS_MARCHING);
            unit.target_band = RIVAL_BAND;
            unit.in_supply = true;
            vec![unit]
        };
        let mut recon = sighted(1 << 62, 2, 1);
        recon.kind = KIND_SCOUTS.to_string();
        let plan = defend(wanted(0));
        let ignored = propose(&plan, &view_with_army(marching(), vec![recon.clone()]));
        assert_eq!(attack_of(&ignored), None, "{ignored:?}");
        let army = propose(
            &plan,
            &view_with_army(marching(), vec![recon.clone(), sighted(77, 2, 3)]),
        );
        assert_eq!(attack_of(&army), Some((2, 77)), "{army:?}");
        // On its way home it has no camp to be drawn off from.
        let mut home_bound = marching();
        home_bound[0].status = STATUS_RETURNING.to_string();
        let chased = propose(&plan, &view_with_army(home_bound, vec![recon]));
        assert_eq!(attack_of(&chased), Some((2, 1 << 62)), "{chased:?}");
    }

    /// **A unit holding a source can answer a threat**: `holding` is a retargetable status, so a
    /// weaker army in reach is attacked by it; a unit in a status that is not retargetable is not.
    /// Scouts do not draw a source march off, as they do not draw one at a camp: but a march at a
    /// source is no road to a camp, so they may.
    #[test]
    fn a_unit_holding_a_source_is_retargeted_at_an_army() {
        let source = sim_runtime::WarnSourceState {
            kind: sim_runtime::WARN_SOURCE_TILE,
            x: 1,
            y: 0,
            herd_id: String::new(),
        };
        let at_source = |status: &str| {
            let mut held = unit(2, KIND_SQUAD, 12, status);
            held.target_band = RIVAL_BAND;
            held.target_source = source.clone();
            vec![held]
        };
        let plan = defend(wanted(0));
        let armies = || vec![sighted(77, 3, 3)];
        let holding = propose(&plan, &view_with_army(at_source(STATUS_HOLDING), armies()));
        assert_eq!(attack_of(&holding), Some((2, 77)), "{holding:?}");
        let awaiting = propose(
            &plan,
            &view_with_army(at_source(STATUS_AWAITING_VICTORY), armies()),
        );
        assert_eq!(
            attack_of(&awaiting),
            None,
            "liveness: a status that is not retargetable"
        );
        // Scouts watching a source march are a target: it is on no road to a camp.
        let mut recon = sighted(1 << 62, 2, 1);
        recon.kind = KIND_SCOUTS.to_string();
        let marching = propose(
            &plan,
            &view_with_army(at_source(STATUS_MARCHING), vec![recon]),
        );
        assert_eq!(attack_of(&marching), Some((2, 1 << 62)), "{marching:?}");
    }

    /// **The out-of-supply recall reads sensibly for a march on a source**: no band is named.
    #[test]
    fn the_recall_of_a_source_march_names_no_band() {
        let mut march = unit(3, KIND_SQUAD, 6, STATUS_MARCHING);
        march.in_supply = false;
        march.target_band = RIVAL_BAND;
        let on_band = propose(&plan_of(None), &view(vec![march.clone()], 20, 3));
        assert!(
            on_band[0].reason.contains("march to band 50"),
            "{}",
            on_band[0].reason
        );
        march.target_source = sim_runtime::WarnSourceState {
            kind: sim_runtime::WARN_SOURCE_TILE,
            x: 1,
            y: 0,
            herd_id: String::new(),
        };
        let on_source = propose(&plan_of(None), &view(vec![march], 20, 3));
        assert!(
            on_source[0].reason.contains("a source"),
            "{}",
            on_source[0].reason
        );
        assert!(
            !on_source[0].reason.contains("band 50"),
            "{}",
            on_source[0].reason
        );
    }

    #[test]
    fn a_sighted_army_is_attacked_only_when_weaker_in_reach_and_sighted() {
        let plan = defend(wanted(0));
        let own = 12;
        let weaker = (own as f32 / odds()).floor() as u32;
        let drafted = || vec![unit(2, KIND_SQUAD, own, STATUS_HOME)];
        // A weaker army in reach: attacked, by its id.
        let proposals = propose(
            &plan,
            &view_with_army(drafted(), vec![sighted(77, weaker, 3)]),
        );
        assert_eq!(attack_of(&proposals), Some((2, 77)), "{proposals:?}");
        assert_eq!(
            crate::specialists::intent_class(&proposals[0].intent),
            "raid"
        );
        assert!(proposals[0].score > 0.0 && proposals[0].score <= 1.0);
        // Stronger than the odds allow, out of reach, or not sighted at all: it keeps going.
        let stronger = vec![sighted(77, weaker + 1, 3)];
        assert!(attack_of(&propose(&plan, &view_with_army(drafted(), stronger))).is_none());
        let far = vec![sighted(77, weaker, levers().reach_tiles + 1)];
        assert!(attack_of(&propose(&plan, &view_with_army(drafted(), far))).is_none());
        assert!(attack_of(&propose(&plan, &view_with_army(drafted(), vec![]))).is_none());
        // The best of two: the nearer of equal armies.
        let two = vec![sighted(77, weaker, 6), sighted(78, weaker, 2)];
        assert_eq!(
            attack_of(&propose(&plan, &view_with_army(drafted(), two))),
            Some((2, 78))
        );
        // No war goals, no attack.
        let one = vec![sighted(77, weaker, 3)];
        assert!(propose(&plan_of(None), &view_with_army(drafted(), one)).is_empty());
    }

    #[test]
    fn reach_is_measured_from_the_units_own_hex() {
        let plan = defend(wanted(0));
        let weaker = (12.0 / odds()).floor() as u32;
        let reach = levers().reach_tiles;
        // The army is out of reach of the camp (x = 0) but beside the party standing out there.
        let army = || vec![sighted(77, weaker, reach + 2)];
        let mut away = unit(2, KIND_SQUAD, 12, STATUS_MARCHING);
        assert!(attack_of(&propose(&plan, &view_with_army(vec![away.clone()], army()))).is_none());
        away.x = reach + 1;
        assert_eq!(
            attack_of(&propose(&plan, &view_with_army(vec![away], army()))),
            Some((2, 77))
        );
    }

    #[test]
    fn an_army_standing_at_the_gates_is_answered_by_the_home_squad() {
        let own = 12;
        let weaker = (own as f32 / odds()).floor() as u32;
        let mut at_gates = sighted(77, weaker, 1);
        at_gates.status = "at_gates".to_owned();
        let home = vec![unit(1, KIND_SQUAD, own, STATUS_HOME)];
        let proposals = propose(&defend(wanted(0)), &view_with_army(home, vec![at_gates]));
        assert_eq!(attack_of(&proposals), Some((1, 77)), "{proposals:?}");
    }

    #[test]
    fn an_away_unit_may_be_retargeted_but_a_chase_in_progress_is_kept() {
        let plan = defend(wanted(0));
        let army = |chasing: u64, status: &str| {
            let mut u = unit(2, KIND_SQUAD, 12, status);
            u.target_unit = chasing;
            vec![u]
        };
        let armies = || vec![sighted(77, 4, 3), sighted(78, 4, 2)];
        // Marching on a band: weighed against the army and retargeted.
        let free = propose(&plan, &view_with_army(army(0, STATUS_MARCHING), armies()));
        assert_eq!(attack_of(&free), Some((2, 78)));
        // Already chasing 77, which is still sighted: kept, no new order.
        assert!(propose(&plan, &view_with_army(army(77, STATUS_MARCHING), armies())).is_empty());
        // Its target left the sighted set: free to choose again.
        let lost = propose(&plan, &view_with_army(army(99, STATUS_MARCHING), armies()));
        assert_eq!(attack_of(&lost), Some((2, 78)));
        // An assembling unit is away: it is retargeted in place, never recalled or re-raised.
        let assembling = propose(&plan, &view_with_army(army(0, "assembling"), armies()));
        assert_eq!(attack_of(&assembling), Some((2, 78)));
        assert!(
            !assembling.iter().any(|p| p.intent.contains(WHAT_RECALL)),
            "an assembling unit is not recalled"
        );
        // A unit in battle, or awaiting a victory order, is not sent.
        for status in ["engaged", STATUS_AWAITING_VICTORY] {
            let proposals = propose(&plan, &view_with_army(army(0, status), armies()));
            assert!(attack_of(&proposals).is_none(), "{status}");
        }
    }

    /// **A people that will not raid never attacks, through the whole brain**: with an army at its
    /// camp both a forager and a rover are threatened (War goals in both plans), and only the
    /// arbiter's `will_raid` gate tells them apart.
    #[test]
    fn a_forager_never_attacks_an_army_through_the_whole_brain() {
        use crate::brain::{Brain, UtilityBrain};
        use crate::instruments::decisions::VecSink;
        use crate::specialists::food::tests::{a_view, FACTION as SEAT};
        use rand::SeedableRng;
        let mut view = a_view();
        let own = view.own_bands(SEAT).next().unwrap().clone();
        view.snapshot.army = vec![UnitState {
            id: 2,
            kind: KIND_SQUAD.to_owned(),
            home_band: own.band_id,
            has_home_band: true,
            warriors: 12,
            status: STATUS_HOME.to_owned(),
            ..Default::default()
        }];
        view.snapshot.sighted_armies = vec![SightedArmyState {
            unit: 77,
            faction: SEAT + 1,
            size_low: 4,
            size_high: 4,
            in_sight: true,
            x: own.current_x,
            y: own.current_y,
            ..Default::default()
        }];
        let profiles = AiProfiles::builtin();
        let attacks = |profile: &str| {
            let mut brain = UtilityBrain::build(SEAT, &profiles, profile, "normal", &[]).unwrap();
            let mut rng = rand::rngs::StdRng::seed_from_u64(1);
            brain
                .decide(&view, &mut rng, &mut VecSink::default())
                .iter()
                .any(|c| {
                    matches!(
                        c,
                        CommandPayload::UnitOrder {
                            action: UnitOrderAction::Attack { .. },
                            ..
                        }
                    )
                })
        };
        assert!(attacks("rover"), "liveness: the rover attacks");
        assert!(attacks("warband"), "liveness: the warband attacks");
        assert!(!attacks("forager"));
    }

    #[test]
    fn the_nearer_of_two_equally_sized_bands_wins() {
        let mut view = view_militia(HOME_WARRIORS, 20, 6);
        view.snapshot.populations.push(band(51, RIVAL, 2, 20));
        // Two named-band-free attacks: the aim names one, so check the shared reading directly.
        let targeting = Targeting::new(FACTION, levers(), odds());
        let target = targeting
            .best(
                &view,
                band_tile(&view.snapshot.populations[0]),
                HOME_WARRIORS,
                None,
            )
            .unwrap();
        assert_eq!(target.band, 51);
    }

    #[test]
    fn the_shipped_peoples_are_told_apart_by_their_behaviours_and_modifiers() {
        let profiles = AiProfiles::builtin();
        let forager = profiles.profile("forager").unwrap();
        assert!(!forager.behaviors.will_raid && !forager.modifiers.expansionist);
        let rover = profiles.profile("rover").unwrap();
        assert!(rover.behaviors.will_raid && rover.modifiers.expansionist);
        let garrison = profiles.profile("garrison").unwrap();
        assert!(garrison.behaviors.will_raid && !garrison.modifiers.expansionist);
        let warband = profiles.profile("warband").unwrap();
        assert!(warband.behaviors.will_raid && warband.modifiers.expansionist);
        assert!(
            warband.modifiers.fight_odds < garrison.modifiers.fight_odds,
            "bold vs cautious"
        );
    }

    /// **Units from two camps muster at the camp nearest the army**; one camp, or one unit, carries
    /// no muster.
    #[test]
    fn units_from_different_camps_muster_at_the_camp_nearest_the_army() {
        let at = |id: u64, x: u32| {
            let mut u = unit(id, KIND_SQUAD, 12, STATUS_HOME);
            u.x = x;
            u
        };
        let musters = |units: Vec<UnitState>| -> Vec<(u64, Option<(u32, u32)>)> {
            propose(
                &defend(wanted(0)),
                &view_with_army(units, vec![sighted(77, 3, 3)]),
            )
            .iter()
            .flat_map(|p| p.commands.iter())
            .filter_map(|c| match c {
                CommandPayload::UnitOrder {
                    action: UnitOrderAction::Attack { unit, muster, .. },
                    ..
                } => Some((*unit, *muster)),
                _ => None,
            })
            .collect()
        };
        // Camps at x=0 and x=2, the army at x=3: both gather at the nearer camp, (2, 0).
        let two = musters(vec![at(1, 0), at(2, 2)]);
        assert_eq!(two.len(), 2, "{two:?}");
        assert!(two.iter().all(|(_, m)| *m == Some((2, 0))), "{two:?}");
        // Two units in one camp: no muster.
        let one_camp = musters(vec![at(1, 0), at(2, 0)]);
        assert_eq!(one_camp.len(), 2, "{one_camp:?}");
        assert!(one_camp.iter().all(|(_, m)| m.is_none()), "{one_camp:?}");
        // A lone unit: no muster.
        assert_eq!(musters(vec![at(1, 0)]), vec![(1, None)]);
    }
}
