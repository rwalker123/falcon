//! **`War`** — the seat's appetite for taking a rival band's camp (`docs/plan_battles.md` -> "The
//! AI's appetite for war"). A people that will not raid never gets here: every intent is
//! `war:raid:<what>:<subject>`, so the arbiter's `will_raid` gate forbids the lot for a profile
//! that does not raid, and `weights.war_appetite` weighs a war against the seat's other wants.
//!
//! **One war at a time**, read off the seat's own `army` section (`UnitState`):
//!
//! - **Nobody ready, no army to attack**: a band in **no tribe** with a militia of at least
//!   `war_min_warriors_to_raid` and a target in reach *raises a war party* (`war_party`) of
//!   `round(militia x war_party_share)` against it, sent at once. A band in a tribe is levied: a
//!   home Squad whose want is under the minimum is asked for it (`unit_resize`).
//! - **A Squad at home** holding at least the minimum: *march* it on the best target for its band.
//! - **A unit away** (a Squad or a war party, any status but `home`): no new war. Its own follow-ups are standing bills:
//!   `awaiting_victory` is answered at once (`raid`, or `conquer` when `war_appetite >=
//!   war_conquer_appetite`) and a `marching` unit whose `in_supply` turned false is recalled.
//!
//! **A target** is a foreign, resident band in the frame whose visible `size` is above zero (a band
//! never seen with a population is skipped), within `war_reach_tiles` of the band, and judged
//! weaker: `size <= party x war_people_per_warrior`. Its gain is `size / (party x
//! war_people_per_warrior)` (it rises with the band's size toward the party's match) discounted
//! linearly to zero at the reach, so the score `war_appetite x gain` is in `0..=1` like the other
//! specialists'. Ties go to the nearer band, then the lower band id.
//!
//! **No claims**: a raise and a march move no worker off a row and set no row, band move or split,
//! so `Cost` is `claimed(0, ..)` of the commands, which is empty. The sim refuses a march at a
//! people not yet met, so the seat targets only a band its people has met (see `met`).

use sim_runtime::{
    CommandPayload, PopulationCohortState, SightedArmyState, UnitOrderAction, UnitState,
};

use super::{intent_key, Cost, Proposal, Proposals, Specialist, SpecialistId, INTENT_CLASS_RAID};
use crate::geometry::Tile;
use crate::ground::GroundReadings;
use crate::orchestrator::Plan;
use crate::profile::WarTuning;
use crate::view::{band_tile, SeatMemory, SeatView, VISIBILITY_ACTIVE};

/// The specialist's id.
pub const SPECIALIST_WAR: SpecialistId = "war";

/// `UnitState::kind` of the people's box and of a war party.
const KIND_ROOT: &str = "root";
const KIND_WAR_PARTY: &str = "war_party";
/// `UnitState::status` words (`army/mod.rs`).
const STATUS_HOME: &str = "home";
const STATUS_MARCHING: &str = "marching";
const STATUS_AWAITING_VICTORY: &str = "awaiting_victory";
/// The victory orders sent (`unit_victory`).
const VICTORY_RAID: &str = "raid";
const VICTORY_CONQUER: &str = "conquer";
/// The `<what>` tokens of an intent key; the class token is [`INTENT_CLASS_RAID`].
const WHAT_RAISE: &str = "raise";
const WHAT_MARCH: &str = "march";
const WHAT_VICTORY: &str = "victory";
const WHAT_RECALL: &str = "recall";
const WHAT_ATTACK: &str = "attack";
/// `UnitState::status` words of an away unit that may still be sent at an army (not fighting, not
/// waiting on a victory order). An `assembling` unit is away (it stands in its own camp for its first
/// turn) and is retargeted in place without restarting the assembly.
const STATUSES_RETARGETABLE: [&str; 4] = ["assembling", "marching", "arrived", "returning"];
/// A duty is weighed at face value; the score only orders the log.
const DUTY_SCORE: f32 = 1.0;

#[derive(Debug, Clone, Copy, PartialEq)]
struct Target {
    band: u64,
    distance: u32,
    gain: f32,
    size: u32,
}

/// What a raised war party is aimed at: a band, or a sighted army (by unit id).
#[derive(Debug, Clone, Copy, PartialEq)]
enum WarTarget {
    Band(u64),
    Army(u64),
}

pub struct War {
    faction: u32,
    appetite: f32,
    levers: WarTuning,
}

/// **The warriors an enemy army is judged to hold**: the midpoint of the range the sighting
/// publishes, the same estimate a player reads (the exact size never reaches a seat).
fn estimated_size(enemy: &SightedArmyState) -> u32 {
    (enemy.size_low + enemy.size_high) / 2
}

impl War {
    pub fn new(faction: u32, appetite: f32, levers: WarTuning) -> Self {
        Self {
            faction,
            appetite,
            levers,
        }
    }

    /// **Whether the seat's people has met `target`** — the sim's `dealings::check_destination`
    /// rule read off the frame: the band's tile is `Active` on the seat's map, or a connection
    /// edge (live or parked, so any strength) runs from ANY of the seat's resident bands to it.
    fn met(&self, view: &SeatView, target: &PopulationCohortState) -> bool {
        if view.visibility(band_tile(target)) >= VISIBILITY_ACTIVE {
            return true;
        }
        view.snapshot.connections.iter().any(|edge| {
            edge.subject_band_id == target.band_id
                && view
                    .own_bands(self.faction)
                    .any(|own| own.band_id == edge.observer_band_id)
        })
    }

    /// **The best sighted army this unit may be sent at**: within `reach_tiles` of the unit's band
    /// and weaker by the odds lever (`enemy warriors x army_odds <= own warriors`). Gain is
    /// `enemy / own x army_odds` (`0..=1`, `1` at exactly the odds) discounted by distance as a
    /// band's is. Ties: nearer, then lower enemy unit id.
    fn best_army<'a>(
        &self,
        view: &'a SeatView,
        unit: &UnitState,
    ) -> Option<(&'a SightedArmyState, f32, u32)> {
        // The unit's own hex: the party's while away, the camp's at home.
        self.best_army_for(view, Tile::new(unit.x, unit.y), unit.warriors)
    }

    /// [`Self::best_army`] for any would-be force: `own` warriors standing at `from`.
    fn best_army_for<'a>(
        &self,
        view: &'a SeatView,
        from: Tile,
        own: u32,
    ) -> Option<(&'a SightedArmyState, f32, u32)> {
        let grid = view.grid();
        let reach = self.levers.reach_tiles;
        view.snapshot
            .sighted_armies
            .iter()
            .filter(|enemy| enemy.in_sight && estimated_size(enemy) > 0)
            .filter(|enemy| estimated_size(enemy) as f32 * self.levers.army_odds <= own as f32)
            .filter_map(|enemy| {
                let distance = grid.distance(from, Tile::new(enemy.x, enemy.y));
                if distance > reach {
                    return None;
                }
                let nearness = 1.0 - distance as f32 / (reach as f32 + 1.0);
                let gain =
                    estimated_size(enemy) as f32 * self.levers.army_odds / own as f32 * nearness;
                Some((enemy, gain, distance))
            })
            .min_by(|a, b| {
                b.1.total_cmp(&a.1)
                    .then(a.2.cmp(&b.2))
                    .then(a.0.unit.cmp(&b.0.unit))
            })
    }

    /// The `unit_attack` bid for `unit` on its best sighted army, if there is one.
    fn attack(&self, view: &SeatView, unit: &UnitState) -> Option<Proposal> {
        let (enemy, gain, distance) = self.best_army(view, unit)?;
        Some(self.proposal(
            WHAT_ATTACK,
            enemy.unit,
            unit.home_band,
            self.unit_order(UnitOrderAction::Attack {
                unit: unit.id,
                enemy_unit: enemy.unit,
            }),
            self.appetite * gain,
            format!(
                "attack {} ({}, {} warriors, {distance} tiles out) with {} warriors",
                enemy.unit_name,
                enemy.people_name,
                estimated_size(enemy),
                unit.warriors
            ),
        ))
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

    /// The best foreign band for a party of `party` warriors standing at `from`.
    fn best_target(&self, view: &SeatView, from: Tile, party: u32) -> Option<Target> {
        let grid = view.grid();
        let match_size = party as f32 * self.levers.people_per_warrior;
        let reach = self.levers.reach_tiles;
        view.snapshot
            .populations
            .iter()
            .filter(|cohort| {
                cohort.faction != self.faction
                    && !cohort.is_expedition
                    && cohort.size > 0
                    && self.met(view, cohort)
            })
            .filter_map(|cohort: &PopulationCohortState| {
                let distance = grid.distance(from, band_tile(cohort));
                if distance > reach || cohort.size as f32 > match_size {
                    return None;
                }
                let nearness = 1.0 - distance as f32 / (reach as f32 + 1.0);
                Some(Target {
                    band: cohort.band_id,
                    distance,
                    gain: cohort.size as f32 / match_size * nearness,
                    size: cohort.size,
                })
            })
            .min_by(|a, b| {
                b.gain
                    .total_cmp(&a.gain)
                    .then(a.distance.cmp(&b.distance))
                    .then(a.band.cmp(&b.band))
            })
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

    /// What a unit that is away is owed this turn: the victory order, or a recall.
    fn follow_up(&self, unit: &UnitState) -> Option<Proposal> {
        match unit.status.as_str() {
            STATUS_AWAITING_VICTORY => {
                let order = if self.appetite >= self.levers.conquer_appetite {
                    VICTORY_CONQUER
                } else {
                    VICTORY_RAID
                };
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
                format!(
                    "{} is out of supply on the march to band {}: recall",
                    unit.name, unit.target_band
                ),
            )),
            _ => None,
        }
    }
}

impl Specialist for War {
    fn id(&self) -> SpecialistId {
        SPECIALIST_WAR
    }

    fn propose(
        &mut self,
        view: &SeatView,
        _plan: &Plan,
        _memory: &SeatMemory,
        _ground: &GroundReadings,
    ) -> Proposals {
        let mut proposals = Vec::new();
        let army = &view.snapshot.army;
        // The units that can be sent: a Squad (with a home band) and a war party.
        let sendable: Vec<&UnitState> = army
            .iter()
            .filter(|u| u.kind == KIND_WAR_PARTY || (u.has_home_band && u.kind != KIND_ROOT))
            .collect();
        proposals.extend(
            sendable
                .iter()
                .filter(|u| u.status != STATUS_HOME)
                .filter_map(|u| self.follow_up(u)),
        );
        let at_war = sendable.iter().any(|u| u.status != STATUS_HOME);
        // **A sighted army is weighed as a band is.** A unit chasing an army still in the sighted
        // set keeps it; any other unit at home, or away (supplied, not fighting), may be sent at
        // the best army in reach. One attack a turn: the best of them. Otherwise it keeps going.
        let mut attack = if self.appetite > 0.0 {
            sendable
                .iter()
                .filter(|u| u.warriors > 0)
                .filter(|u| {
                    u.status == STATUS_HOME
                        || (STATUSES_RETARGETABLE.contains(&u.status.as_str())
                            && u.in_supply
                            && u.battle == 0
                            && !Self::keeps_chase(view, u))
                })
                .filter_map(|u| self.attack(view, u))
                .max_by(|a, b| a.score.total_cmp(&b.score))
        } else {
            None
        };
        if !at_war && self.appetite > 0.0 {
            let ready = sendable.iter().find(|u| {
                u.status == STATUS_HOME
                    && u.kind != KIND_WAR_PARTY
                    && u.warriors >= self.levers.min_warriors_to_raid
            });
            if let Some(unit) = ready {
                // A Squad waiting at home with its soldiers: send it.
                if let Some(band) = view.band(unit.home_band) {
                    if let Some(target) = self.best_target(view, band_tile(band), unit.warriors) {
                        let march = self.proposal(
                            WHAT_MARCH,
                            unit.id,
                            unit.home_band,
                            self.unit_order(UnitOrderAction::March {
                                unit: unit.id,
                                target_band: target.band,
                                food_turns: None,
                            }),
                            self.appetite * target.gain,
                            format!(
                                "march {} warriors on band {} ({} people, {} tiles out)",
                                unit.warriors, target.band, target.size, target.distance
                            ),
                        );
                        // The better of a march on a band and an attack on an army.
                        if attack.as_ref().is_some_and(|a| a.score >= march.score) {
                            proposals.extend(attack.take());
                        } else {
                            proposals.push(march);
                            attack = None;
                        }
                    }
                }
            } else if attack.is_none() {
                proposals.extend(self.raise_for_war(view, army));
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
    /// **Raise the people for a war**, when nobody is ready to march and no army is to be attacked:
    ///
    /// - A band in **no tribe** has no guard to levy: the best such band with a militia of at least
    ///   `war_min_warriors_to_raid` raises a `war_party` of `round(militia x war_party_share)`, never more than its `war_party_max`.
    /// - A band in a tribe is levied by its guard: a home Squad whose want is under the minimum is
    ///   asked for it (`unit_resize`); the levy fills it over the next turns and the Squad is then
    ///   marched.
    fn raise_for_war(&self, view: &SeatView, army: &[UnitState]) -> Option<Proposal> {
        let party_for =
            |militia: u32| ((militia as f32 * self.levers.party_share).round() as u32).max(1);
        // Per band: the higher-scoring of its best band target and its best sighted army, weighed
        // with the would-be party as "own warriors". Then the best band overall.
        let best = view
            .own_bands(self.faction)
            .filter(|band| {
                band.tribe_id == 0
                    && band.militia >= self.levers.min_warriors_to_raid
                    && band.war_party_max >= self.levers.min_warriors_to_raid
            })
            .filter_map(|band| {
                // Never ask for more than can go: the sim refuses a count above `war_party_max`.
                let party = party_for(band.militia).min(band.war_party_max);
                let from = band_tile(band);
                let on_band = self.best_target(view, from, party).map(|target| {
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
                });
                let on_army = self
                    .best_army_for(view, from, party)
                    .map(|(enemy, gain, d)| {
                        let reason = format!(
                            "against army {} ({}, {} warriors, {d} tiles out)",
                            enemy.unit_name,
                            enemy.people_name,
                            estimated_size(enemy)
                        );
                        (WarTarget::Army(enemy.unit), gain, d, reason)
                    });
                // A band wins a tie: it is the older, cheaper target.
                let pick = match (on_band, on_army) {
                    (Some(b), Some(a)) => Some(if a.1 > b.1 { a } else { b }),
                    (b, a) => b.or(a),
                }?;
                Some((band.band_id, party, pick))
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
                    food_turns: None,
                }),
                self.appetite * gain,
                format!("raise a war party of {party} from band {band}'s militia {reason}"),
            ));
        }
        let want = self.levers.min_warriors_to_raid;
        army.iter()
            .filter(|u| u.kind != KIND_WAR_PARTY && u.has_home_band)
            .filter(|u| u.status == STATUS_HOME && u.soldiers_want < want)
            .filter_map(|squad| {
                let band = view.band(squad.home_band)?;
                let target = self.best_target(view, band_tile(band), want)?;
                Some((squad, target))
            })
            .max_by(|a, b| {
                a.1.gain
                    .total_cmp(&b.1.gain)
                    .then(b.1.distance.cmp(&a.1.distance))
                    .then(b.0.id.cmp(&a.0.id))
            })
            .map(|(squad, target)| {
                self.proposal(
                    WHAT_RAISE,
                    squad.id,
                    squad.home_band,
                    self.unit_order(UnitOrderAction::Resize {
                        unit: squad.id,
                        warriors: want,
                    }),
                    self.appetite * target.gain,
                    format!(
                        "ask the levy for {want} soldiers in {} against band {} ({} people, {} tiles out)",
                        squad.name, target.band, target.size, target.distance
                    ),
                )
            })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::profile::AiProfiles;
    use sim_runtime::WorldSnapshot;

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

    fn propose(appetite: f32, view: &SeatView) -> Vec<Proposal> {
        War::new(FACTION, appetite, levers())
            .propose(
                view,
                &Plan::pass_through(0),
                &SeatMemory::default(),
                &GroundReadings::new(),
            )
            .proposals
    }

    fn action(proposal: &Proposal) -> &UnitOrderAction {
        match &proposal.commands[..] {
            [CommandPayload::UnitOrder { action, .. }] => action,
            other => panic!("not one unit order: {other:?}"),
        }
    }

    #[test]
    fn a_rover_with_a_militia_and_a_weaker_band_in_reach_raises_a_war_party_of_the_share() {
        let view = view_militia(HOME_WARRIORS, 20, 3);
        let proposals = propose(0.5, &view);
        let [draft] = &proposals[..] else {
            panic!("liveness: one draft: {proposals:?}")
        };
        let expected = (HOME_WARRIORS as f32 * levers().party_share).round() as u32;
        assert!(matches!(
            action(draft),
            UnitOrderAction::WarParty { band_id: OWN_BAND, count, target_band: RIVAL_BAND, .. } if *count == expected
        ));
        assert!(draft.score > 0.0 && draft.score <= 0.5);
        assert_eq!(crate::specialists::intent_class(&draft.intent), "raid");
        assert!(draft.reason.contains("band 50"));
    }

    /// **A tribe's band is levied, never raised from**: with a Squad under the minimum want and a
    /// weaker band in reach the seat asks the levy for the minimum, and a band in a tribe raises no
    /// war party of its own.
    #[test]
    fn a_tribe_asks_the_levy_for_soldiers_in_a_squad_and_raises_no_war_party() {
        let mut squad = unit(2, KIND_SQUAD, 0, STATUS_HOME);
        squad.soldiers_want = 0;
        let mut v = view(vec![squad], 20, 3);
        v.snapshot.populations[0].militia = HOME_WARRIORS;
        v.snapshot.populations[0].war_party_max = HOME_WARRIORS;
        v.snapshot.populations[0].tribe_id = 9;
        let proposals = propose(0.5, &v);
        let [ask] = &proposals[..] else {
            panic!("liveness: one resize: {proposals:?}")
        };
        assert!(matches!(
            action(ask),
            UnitOrderAction::Resize { unit: 2, warriors } if *warriors == levers().min_warriors_to_raid
        ));
        // A band in a tribe with no Squad raises nothing.
        v.snapshot.army.clear();
        assert!(propose(0.5, &v).is_empty());
        // A Squad already asked for the minimum waits for its soldiers.
        let mut asked = unit(2, KIND_SQUAD, 0, STATUS_HOME);
        asked.soldiers_want = levers().min_warriors_to_raid;
        v.snapshot.army = vec![asked];
        assert!(propose(0.5, &v).is_empty());
    }

    #[test]
    fn no_appetite_no_proposal() {
        let view = view_militia(HOME_WARRIORS, 20, 3);
        assert!(propose(0.0, &view).is_empty());
    }

    #[test]
    fn too_few_warriors_a_stronger_band_or_one_out_of_reach_draft_nothing() {
        let few = levers().min_warriors_to_raid - 1;
        assert!(propose(0.5, &view_militia(few, 20, 3)).is_empty());
        assert!(propose(0.5, &view_militia(HOME_WARRIORS, 4000, 3)).is_empty());
        assert!(propose(
            0.5,
            &view_militia(HOME_WARRIORS, 20, levers().reach_tiles + 1)
        )
        .is_empty());
        assert!(
            propose(0.5, &view_militia(HOME_WARRIORS, 0, 3)).is_empty(),
            "never seen with a population"
        );
    }

    #[test]
    fn a_drafted_unit_at_home_is_marched_on_the_target() {
        let army = vec![unit(2, KIND_SQUAD, 6, STATUS_HOME)];
        let proposals = propose(0.5, &view(army, 20, 3));
        let [march] = &proposals[..] else {
            panic!("liveness: one march: {proposals:?}")
        };
        assert!(matches!(
            action(march),
            UnitOrderAction::March {
                unit: 2,
                target_band: RIVAL_BAND,
                food_turns: None
            }
        ));
    }

    #[test]
    fn no_second_war_while_a_unit_is_away() {
        let army = vec![
            unit(2, KIND_SQUAD, 6, STATUS_MARCHING),
            unit(3, KIND_SQUAD, 6, STATUS_HOME),
        ];
        assert!(propose(0.5, &view(army, 20, 3)).is_empty());
    }

    #[test]
    fn a_won_fight_is_raided_at_once_and_conquered_only_past_the_conquer_appetite() {
        let army = || vec![unit(2, KIND_SQUAD, 6, STATUS_AWAITING_VICTORY)];
        let raid = propose(0.5, &view(army(), 20, 3));
        assert!(matches!(
            action(&raid[0]),
            UnitOrderAction::Victory { unit: 2, order } if order == "raid"
        ));
        assert!(raid[0].standing);
        let conquer = propose(levers().conquer_appetite, &view(army(), 20, 3));
        assert!(matches!(
            action(&conquer[0]),
            UnitOrderAction::Victory { order, .. } if order == "conquer"
        ));
    }

    #[test]
    fn a_marching_unit_out_of_supply_is_recalled() {
        let mut marching = unit(2, KIND_SQUAD, 6, STATUS_MARCHING);
        assert!(propose(0.5, &view(vec![marching.clone()], 20, 3)).is_empty());
        marching.in_supply = false;
        let proposals = propose(0.5, &view(vec![marching], 20, 3));
        assert!(matches!(
            action(&proposals[0]),
            UnitOrderAction::Recall { unit: 2 }
        ));
    }

    /// **A band the people has not met is never a target, so nothing is raised for it** — the
    /// sim refuses the march, and the raised warriors would sit at home for good.
    #[test]
    fn an_unmet_band_is_no_target_and_a_connection_edge_or_a_sighting_meets_it() {
        let mut unseen = view_militia(HOME_WARRIORS, 20, 3);
        let tile = band_tile(&unseen.snapshot.populations[1]);
        let index = unseen.grid().index(tile).unwrap();
        unseen.snapshot.visibility_raster.samples[index] = crate::view::VISIBILITY_DISCOVERED;
        assert!(propose(0.5, &unseen).is_empty(), "unseen, no edge: unmet");
        // A drafted unit at home is not marched at an unmet band either.
        let mut drafted = SeatView {
            snapshot: unseen.snapshot.clone(),
            last_acted_tick: None,
        };
        drafted.snapshot.army = vec![unit(2, KIND_SQUAD, 6, STATUS_HOME)];
        assert!(propose(0.5, &drafted).is_empty());
        // An edge from a band of another people does not count.
        unseen.snapshot.connections = vec![sim_runtime::ConnectionState {
            observer_band_id: RIVAL_BAND + 1,
            subject_band_id: RIVAL_BAND,
            ..Default::default()
        }];
        assert!(propose(0.5, &unseen).is_empty());
        // A parked edge (strength 0) from an own band is a meeting.
        unseen.snapshot.connections[0].observer_band_id = OWN_BAND;
        assert_eq!(propose(0.5, &unseen).len(), 1, "liveness: met by an edge");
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
                action: UnitOrderAction::Attack { unit, enemy_unit },
                ..
            }] => Some((*unit, *enemy_unit)),
            _ => None,
        })
    }

    #[test]
    fn a_sighted_recon_party_in_reach_is_attacked_only_with_war_appetite() {
        let drafted = || vec![unit(2, KIND_SQUAD, 12, STATUS_HOME)];
        let mut recon = sighted(1 << 62, 2, 3);
        recon.kind = "scouts".to_string();
        let proposals = propose(0.5, &view_with_army(drafted(), vec![recon.clone()]));
        assert_eq!(attack_of(&proposals), Some((2, 1 << 62)), "{proposals:?}");
        // No appetite for war, no chase.
        let calm = propose(0.0, &view_with_army(drafted(), vec![recon]));
        assert_eq!(attack_of(&calm), None, "{calm:?}");
    }

    #[test]
    fn a_sighted_army_is_attacked_only_when_weaker_in_reach_and_sighted() {
        let odds = levers().army_odds;
        let own = 12;
        let weaker = (own as f32 / odds).floor() as u32;
        let drafted = || vec![unit(2, KIND_SQUAD, own, STATUS_HOME)];
        // A weaker army in reach: attacked, by its id.
        let proposals = propose(
            0.5,
            &view_with_army(drafted(), vec![sighted(77, weaker, 3)]),
        );
        assert_eq!(attack_of(&proposals), Some((2, 77)), "{proposals:?}");
        assert_eq!(
            crate::specialists::intent_class(&proposals[0].intent),
            "raid"
        );
        assert!(proposals[0].score > 0.0 && proposals[0].score <= 0.5);
        // Stronger than the odds allow, out of reach, or not sighted at all: it keeps going.
        let stronger = vec![sighted(77, weaker + 1, 3)];
        assert!(attack_of(&propose(0.5, &view_with_army(drafted(), stronger))).is_none());
        let far = vec![sighted(77, weaker, levers().reach_tiles + 1)];
        assert!(attack_of(&propose(0.5, &view_with_army(drafted(), far))).is_none());
        assert!(attack_of(&propose(0.5, &view_with_army(drafted(), vec![]))).is_none());
        // The best of two: the nearer of equal armies.
        let two = vec![sighted(77, weaker, 6), sighted(78, weaker, 2)];
        assert_eq!(
            attack_of(&propose(0.5, &view_with_army(drafted(), two))),
            Some((2, 78))
        );
        // No appetite, no attack.
        let one = vec![sighted(77, weaker, 3)];
        assert!(propose(0.0, &view_with_army(drafted(), one)).is_empty());
    }

    #[test]
    fn reach_is_measured_from_the_units_own_hex() {
        let odds = levers().army_odds;
        let weaker = (12.0 / odds).floor() as u32;
        let reach = levers().reach_tiles;
        // The army is out of reach of the camp (x = 0) but beside the party standing out there.
        let army = || vec![sighted(77, weaker, reach + 2)];
        let mut away = unit(2, KIND_SQUAD, 12, STATUS_MARCHING);
        assert!(attack_of(&propose(0.5, &view_with_army(vec![away.clone()], army()))).is_none());
        away.x = reach + 1;
        assert_eq!(
            attack_of(&propose(0.5, &view_with_army(vec![away], army()))),
            Some((2, 77))
        );
    }

    #[test]
    fn an_army_standing_at_the_gates_is_answered_by_the_home_squad() {
        let odds = levers().army_odds;
        let own = 12;
        let weaker = (own as f32 / odds).floor() as u32;
        let mut at_gates = sighted(77, weaker, 1);
        at_gates.status = "at_gates".to_owned();
        let home = vec![unit(1, KIND_SQUAD, own, STATUS_HOME)];
        let proposals = propose(0.5, &view_with_army(home, vec![at_gates]));
        assert_eq!(attack_of(&proposals), Some((1, 77)), "{proposals:?}");
    }

    #[test]
    fn an_away_unit_may_be_retargeted_but_a_chase_in_progress_is_kept() {
        let army = |chasing: u64, status: &str| {
            let mut u = unit(2, KIND_SQUAD, 12, status);
            u.target_unit = chasing;
            vec![u]
        };
        let armies = || vec![sighted(77, 4, 3), sighted(78, 4, 2)];
        // Marching on a band: weighed against the army and retargeted.
        let free = propose(0.5, &view_with_army(army(0, STATUS_MARCHING), armies()));
        assert_eq!(attack_of(&free), Some((2, 78)));
        // Already chasing 77, which is still sighted: kept, no new order.
        assert!(propose(0.5, &view_with_army(army(77, STATUS_MARCHING), armies())).is_empty());
        // Its target left the sighted set: free to choose again.
        let lost = propose(0.5, &view_with_army(army(99, STATUS_MARCHING), armies()));
        assert_eq!(attack_of(&lost), Some((2, 78)));
        // An assembling unit is away: it is retargeted in place, never recalled or re-raised.
        let assembling = propose(0.5, &view_with_army(army(0, "assembling"), armies()));
        assert_eq!(attack_of(&assembling), Some((2, 78)));
        assert!(
            !assembling.iter().any(|p| p.intent.contains(WHAT_RECALL)),
            "an assembling unit is not recalled"
        );
        // A unit in battle, or awaiting a victory order, is not sent.
        for status in ["engaged", STATUS_AWAITING_VICTORY] {
            let proposals = propose(0.5, &view_with_army(army(0, status), armies()));
            assert!(attack_of(&proposals).is_none(), "{status}");
        }
    }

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
        assert!(!attacks("forager"));
    }

    #[test]
    fn the_nearer_of_two_equally_sized_bands_wins() {
        let mut view = view_militia(HOME_WARRIORS, 20, 6);
        view.snapshot.populations.push(band(51, RIVAL, 2, 20));
        let proposals = propose(0.5, &view);
        assert!(
            proposals[0].reason.contains("band 51"),
            "{}",
            proposals[0].reason
        );
    }

    #[test]
    fn the_shipped_forager_is_gated_and_unappetised_and_the_rover_raids() {
        let profiles = AiProfiles::builtin();
        let forager = profiles.profile("forager").unwrap();
        assert!(!forager.behaviors.will_raid);
        assert_eq!(forager.weight(crate::profile::WEIGHT_WAR_APPETITE), 0.0);
        let rover = profiles.profile("rover").unwrap();
        assert!(rover.behaviors.will_raid);
        assert!(rover.weight(crate::profile::WEIGHT_WAR_APPETITE) < levers().conquer_appetite);
    }

    /// **A band in no tribe raises its war party at a sighted army** as well as at a band, and takes
    /// the higher-scoring of the two: the army weighed exactly as `best_army` weighs it, with the
    /// would-be party as its own warriors.
    #[test]
    fn a_lone_band_raises_its_war_party_at_a_sighted_army_when_that_outscores_the_band() {
        let party = ((HOME_WARRIORS as f32 * levers().party_share).round() as u32).max(1);
        // An army right at the odds, near; the only band is too big to match.
        let army_size = (party as f32 / levers().army_odds).floor() as u32;
        let mut v = view_militia(HOME_WARRIORS, 4000, 3);
        v.snapshot.sighted_armies = vec![sighted(77, army_size, 2)];
        let proposals = propose(0.5, &v);
        let [raise] = &proposals[..] else {
            panic!("liveness: one raise: {proposals:?}")
        };
        assert!(matches!(
            action(raise),
            UnitOrderAction::WarParty {
                band_id: OWN_BAND,
                target_band: 0,
                target_unit: 77,
                ..
            }
        ));
        assert!(raise.reason.contains("army 77"), "{}", raise.reason);
        assert_eq!(raise.intent, "war:raid:raise:10");

        // An army that is out of sight (last seen) is not a target.
        v.snapshot.sighted_armies[0].in_sight = false;
        assert!(propose(0.5, &v).is_empty());
        // One that outmatches the party is not either.
        v.snapshot.sighted_armies = vec![sighted(77, party * 4, 2)];
        assert!(propose(0.5, &v).is_empty());

        // With a band in reach too, the higher score wins: the weak, near band beats a far army.
        let mut both = view_militia(HOME_WARRIORS, 20, 1);
        both.snapshot.sighted_armies = vec![sighted(77, army_size, levers().reach_tiles)];
        let proposals = propose(0.5, &both);
        let [raise] = &proposals[..] else {
            panic!("liveness: one raise: {proposals:?}")
        };
        assert!(
            matches!(
                action(raise),
                UnitOrderAction::WarParty {
                    target_band: RIVAL_BAND,
                    target_unit: 0,
                    ..
                }
            ),
            "{}",
            raise.reason
        );
    }

    /// **The AI never asks for more than can go**: workers to spare under the militia's share cap the
    /// party at `war_party_max`, and a band that can send fewer than the minimum raises nothing.
    #[test]
    fn a_war_party_is_never_larger_than_war_party_max() {
        let share = ((HOME_WARRIORS as f32 * levers().party_share).round() as u32).max(1);
        let spare = levers().min_warriors_to_raid;
        assert!(
            spare < share,
            "liveness: spare is under the militia's share"
        );
        let mut v = view_militia(HOME_WARRIORS, 20, 3);
        v.snapshot.populations[0].war_party_max = spare;
        let proposals = propose(0.5, &v);
        let [raise] = &proposals[..] else {
            panic!("liveness: one raise: {proposals:?}")
        };
        assert!(
            matches!(action(raise), UnitOrderAction::WarParty { count, .. } if *count == spare),
            "{:?}",
            action(raise)
        );
        v.snapshot.populations[0].war_party_max = spare - 1;
        assert!(propose(0.5, &v).is_empty(), "under the minimum: nothing");
    }
}
