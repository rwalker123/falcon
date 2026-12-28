//! **`Leaders`** — the seat picks a leader for a tribe that only has an acting one. The choice is
//! the best organiser of the pool and that tribe's band leaders ([`best_organiser`]); a band it leaves
//! is filled from the pool the same way. Settled tribes and band posts are left as they are: a
//! leader's Civic experience widens their reach there, and the best organiser is already who this
//! picks, but the seat does not reshuffle people for it.
//!
//! **Unit posts** are filled after that: each of the seat's own units with no leader that stands at
//! home takes a pool leader, highest unit first. A unit with a headquarters takes whoever handles the
//! most units, then reaches furthest; a soldier unit takes whoever adds most in a fight; then the
//! most military experience. A band's or a tribe's leader is never moved, a unit in the field is left
//! alone, and headquarters stay where they are (no `unit_headquarters` is ever sent).
//!
//! **A duty, not a bid**: it spends no worker and claims nothing, so it is a standing proposal.

use std::collections::{BTreeMap, BTreeSet};

use sim_runtime::{
    CommandPayload, LeaderPostTarget, LeaderState, PopulationCohortState, UnitState,
    LEADER_POST_BAND, LEADER_POST_POOL,
};

use super::{intent_key, Cost, Proposal, Proposals, Specialist, SpecialistId, SPECIALIST_LEADERS};
use crate::ground::GroundReadings;
use crate::orchestrator::Plan;
use crate::view::{SeatMemory, SeatView};

/// The intent class of an order (`leaders:assign:<tribe>`).
pub const INTENT_ASSIGN: &str = "assign";
/// The intent class of a unit's post (`leaders:unit:<unit>`).
pub const INTENT_UNIT: &str = "unit";
/// The unit kinds that can have a leader of their own.
const LED_UNIT_KINDS: [&str; 3] = ["guard", "unit", "squad"];
/// The status of a unit that is not away.
const STATUS_HOME: &str = "home";
/// A duty is weighed at face value; the score only orders the log.
const DUTY_SCORE: f32 = 1.0;

/// Whether `unit` is where a pool leader can be given to it: at home, in no battle, not walking,
/// its headquarters (if it has one) where it was making for.
fn at_home(unit: &UnitState) -> bool {
    unit.status == STATUS_HOME
        && unit.battle == 0
        && unit.walking_to == 0
        && (!unit.has_headquarters || unit.hq_turns_left == 0)
}

/// The wire tokens of the two kinds this specialist ranks by.
const CIVIC_KIND: &str = "civic";
const MILITARY_KIND: &str = "military";

/// The experience `leader` has of one kind.
fn experience_in(leader: &LeaderState, kind: &str) -> f32 {
    leader
        .experience_by_kind
        .iter()
        .find(|row| row.specialty == kind)
        .map_or(0.0, |row| row.points)
}

/// What a leader adds to a soldier unit in a fight, as its wire shares summed.
fn fighting(leader: &LeaderState) -> f32 {
    let army = &leader.army;
    army.help + army.attacking + army.defending + army.hold
}

/// **Which of two pool leaders suits `unit` better**, the greater winning: by what its post uses,
/// then military experience, total experience and the lowest id.
fn suits(unit: &UnitState, a: &LeaderState, b: &LeaderState) -> std::cmp::Ordering {
    let by_post = if unit.has_headquarters {
        a.army
            .units
            .cmp(&b.army.units)
            .then_with(|| a.army.range_hexes.cmp(&b.army.range_hexes))
    } else {
        fighting(a).total_cmp(&fighting(b))
    };
    by_post
        .then_with(|| experience_in(a, MILITARY_KIND).total_cmp(&experience_in(b, MILITARY_KIND)))
        .then_with(|| a.experience.total_cmp(&b.experience))
        .then_with(|| b.id.cmp(&a.id))
}

/// The best at organising work: the most Civic experience, then in all. The tribe
/// and band posts are ranked by it, so a Military Leader is left for the army.
fn best_organiser<'a>(leaders: impl Iterator<Item = &'a LeaderState>) -> Option<&'a LeaderState> {
    leaders.max_by(|a, b| {
        experience_in(a, CIVIC_KIND)
            .total_cmp(&experience_in(b, CIVIC_KIND))
            .then_with(|| a.experience.total_cmp(&b.experience))
            .then_with(|| b.id.cmp(&a.id))
    })
}

pub struct Leaders {
    faction: u32,
}

impl Leaders {
    pub fn new(faction: u32) -> Self {
        Self { faction }
    }

    /// One order per tribe led by a stand-in, tribes in id order. A pool leader one order takes is
    /// not offered to the next: a second order would move them out of the first tribe.
    fn orders(&self, view: &SeatView) -> Vec<Proposal> {
        let mut tribes: BTreeMap<u64, Vec<&PopulationCohortState>> = BTreeMap::new();
        for band in view.own_bands(self.faction) {
            if band.tribe_id != 0 {
                tribes.entry(band.tribe_id).or_default().push(band);
            }
        }
        let mut taken = BTreeSet::new();
        let mut proposals = Vec::new();
        for (tribe, members) in tribes {
            if !members.iter().any(|band| band.tribe_leader_acting) {
                continue;
            }
            let leads_member = |leader: &LeaderState| {
                leader.post_kind == LEADER_POST_BAND
                    && members.iter().any(|band| band.band_id == leader.post_id)
            };
            let Some(chosen) = best_organiser(view.snapshot.leaders.iter().filter(|leader| {
                (leader.post_kind == LEADER_POST_POOL && !taken.contains(&leader.id))
                    || leads_member(leader)
            })) else {
                continue;
            };
            taken.insert(chosen.id);
            let fill = (chosen.post_kind == LEADER_POST_BAND)
                .then(|| {
                    best_organiser(view.snapshot.leaders.iter().filter(|leader| {
                        leader.post_kind == LEADER_POST_POOL && !taken.contains(&leader.id)
                    }))
                })
                .flatten()
                .map(|leader| leader.id);
            taken.extend(fill);
            proposals.push(Proposal {
                commands: vec![CommandPayload::AssignLeader {
                    faction_id: self.faction,
                    leader_id: chosen.id,
                    target: LeaderPostTarget::Tribe(tribe),
                    fill,
                }],
                intent: intent_key(SPECIALIST_LEADERS, INTENT_ASSIGN, tribe),
                score: DUTY_SCORE,
                cost: Cost::default(),
                reason: format!(
                    "tribe {tribe} has an acting leader: {} is the best organiser (experience {:.1})",
                    chosen.name, chosen.experience
                ),
                memo: None,
                standing: true,
            });
        }
        proposals.extend(self.unit_posts(view, &mut taken));
        proposals
    }

    /// One order per empty unit post a pool leader is left for, highest unit first.
    fn unit_posts(&self, view: &SeatView, taken: &mut BTreeSet<u64>) -> Vec<Proposal> {
        let mut units: Vec<&UnitState> = view
            .snapshot
            .army
            .iter()
            .filter(|unit| {
                LED_UNIT_KINDS.contains(&unit.kind.as_str()) && unit.leader_id == 0 && at_home(unit)
            })
            .collect();
        units.sort_by(|a, b| b.level.cmp(&a.level).then(a.id.cmp(&b.id)));
        let mut proposals = Vec::new();
        for unit in units {
            let Some(chosen) = view
                .snapshot
                .leaders
                .iter()
                .filter(|leader| {
                    leader.post_kind == LEADER_POST_POOL && !taken.contains(&leader.id)
                })
                .max_by(|a, b| suits(unit, a, b))
            else {
                break;
            };
            taken.insert(chosen.id);
            proposals.push(Proposal {
                commands: vec![CommandPayload::AssignLeader {
                    faction_id: self.faction,
                    leader_id: chosen.id,
                    target: LeaderPostTarget::Unit(unit.id),
                    fill: None,
                }],
                intent: intent_key(SPECIALIST_LEADERS, INTENT_UNIT, unit.id),
                score: DUTY_SCORE,
                cost: Cost::default(),
                reason: format!("{} has no leader: {} takes it", unit.name, chosen.name),
                memo: None,
                standing: true,
            });
        }
        proposals
    }
}

impl Specialist for Leaders {
    fn id(&self) -> SpecialistId {
        SPECIALIST_LEADERS
    }

    fn propose(
        &mut self,
        view: &SeatView,
        _plan: &Plan,
        _memory: &SeatMemory,
        _ground: &GroundReadings,
    ) -> Proposals {
        Proposals {
            proposals: self.orders(view),
            ..Default::default()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::specialists::food::tests::{a_view, BAND, FACTION};
    use sim_runtime::{
        parse_command_line, render_command_line, LeaderArmyState, LeaderExperienceState,
    };

    const TRIBE: u64 = 7;
    const MEMBER: u64 = BAND;
    const OTHER_MEMBER: u64 = BAND + 1;
    const OUTSIDE: u64 = BAND + 2;

    fn kind_row(kind: &str, points: f32) -> LeaderExperienceState {
        LeaderExperienceState {
            specialty: kind.to_owned(),
            points,
            ..Default::default()
        }
    }

    /// A leader whose experience is all Civic unless a test says otherwise.
    fn leader(id: u64, experience: f32, band: Option<u64>) -> LeaderState {
        LeaderState {
            id,
            experience,
            experience_by_kind: vec![kind_row(CIVIC_KIND, experience)],
            post_kind: band.map_or(LEADER_POST_POOL, |_| LEADER_POST_BAND),
            post_id: band.unwrap_or_default(),
            ..Default::default()
        }
    }

    /// Two member bands of an acting-led tribe and one band outside it.
    fn view(leaders: Vec<LeaderState>) -> SeatView {
        let mut view = a_view();
        let template = view.snapshot.populations[0].clone();
        view.snapshot.populations = [MEMBER, OTHER_MEMBER, OUTSIDE]
            .into_iter()
            .map(|band_id| {
                let member = band_id != OUTSIDE;
                PopulationCohortState {
                    band_id,
                    tribe_id: if member { TRIBE } else { 0 },
                    tribe_leader_acting: member,
                    ..template.clone()
                }
            })
            .collect();
        view.snapshot.leaders = leaders;
        view
    }

    fn orders(view: &SeatView) -> Vec<CommandPayload> {
        Leaders::new(FACTION)
            .orders(view)
            .into_iter()
            .flat_map(|proposal| proposal.commands)
            .collect()
    }

    fn assign(leader_id: u64, tribe: u64, fill: Option<u64>) -> CommandPayload {
        CommandPayload::AssignLeader {
            faction_id: FACTION,
            leader_id,
            target: LeaderPostTarget::Tribe(tribe),
            fill,
        }
    }

    #[test]
    fn the_pool_best_takes_the_tribe_with_no_fill() {
        let view = view(vec![
            leader(1, 3.0, Some(MEMBER)),
            leader(2, 9.0, None),
            leader(3, 5.0, None),
        ]);
        assert_eq!(orders(&view), vec![assign(2, TRIBE, None)]);
    }

    #[test]
    fn a_band_leader_who_is_best_is_replaced_by_the_pool_best() {
        let view = view(vec![
            leader(1, 9.0, Some(OTHER_MEMBER)),
            leader(2, 3.0, None),
            leader(3, 5.0, None),
        ]);
        assert_eq!(orders(&view), vec![assign(1, TRIBE, Some(3))]);
    }

    #[test]
    fn a_band_leader_with_an_empty_pool_names_no_fill() {
        let view = view(vec![
            leader(1, 3.0, Some(MEMBER)),
            leader(2, 9.0, Some(OTHER_MEMBER)),
        ]);
        assert_eq!(orders(&view), vec![assign(2, TRIBE, None)]);
    }

    #[test]
    fn a_tie_goes_to_the_lowest_id() {
        let view = view(vec![leader(2, 4.0, Some(MEMBER)), leader(5, 4.0, None)]);
        assert_eq!(orders(&view), vec![assign(2, TRIBE, Some(5))]);
    }

    #[test]
    fn a_general_is_left_for_the_army() {
        let general = LeaderState {
            experience_by_kind: vec![kind_row(MILITARY_KIND, 50.0)],
            ..leader(3, 50.0, None)
        };
        let view = view(vec![
            leader(1, 9.0, Some(OTHER_MEMBER)),
            leader(2, 3.0, None),
            general,
        ]);
        assert_eq!(orders(&view), vec![assign(1, TRIBE, Some(2))]);
    }

    #[test]
    fn a_settled_tribe_gets_no_order() {
        let mut view = view(vec![leader(1, 3.0, Some(MEMBER)), leader(2, 9.0, None)]);
        for band in &mut view.snapshot.populations {
            band.tribe_leader_acting = false;
        }
        assert!(orders(&view).is_empty());
    }

    #[test]
    fn a_leader_of_a_band_outside_the_tribe_is_never_taken() {
        let view = view(vec![
            leader(1, 3.0, Some(MEMBER)),
            leader(2, 9.0, Some(OUTSIDE)),
        ]);
        assert_eq!(orders(&view), vec![assign(1, TRIBE, None)]);
    }

    #[test]
    fn two_tribes_in_a_turn_never_share_a_pool_leader() {
        let mut view = view(vec![leader(1, 9.0, None), leader(2, 5.0, None)]);
        let outside = &mut view.snapshot.populations[2];
        outside.tribe_id = TRIBE + 1;
        outside.tribe_leader_acting = true;
        assert_eq!(
            orders(&view),
            vec![assign(1, TRIBE, None), assign(2, TRIBE + 1, None)]
        );
    }

    #[test]
    fn empty_unit_posts_take_pool_leaders_highest_unit_and_best_soldier_first() {
        let unit = |id: u64, level: u32, status: &str| UnitState {
            id,
            level,
            kind: "squad".to_string(),
            status: status.to_string(),
            ..Default::default()
        };
        let soldier = |id: u64, military: f32| LeaderState {
            experience_by_kind: vec![kind_row(MILITARY_KIND, military)],
            ..leader(id, military, None)
        };
        let mut view = view(vec![
            soldier(1, 2.0),
            soldier(2, 8.0),
            leader(3, 50.0, Some(MEMBER)),
        ]);
        for band in &mut view.snapshot.populations {
            band.tribe_leader_acting = false;
        }
        view.snapshot.army = vec![
            unit(4, 0, STATUS_HOME),
            unit(5, 1, STATUS_HOME),
            unit(6, 2, "marching"),
        ];
        let post = |leader_id, unit| CommandPayload::AssignLeader {
            faction_id: FACTION,
            leader_id,
            target: LeaderPostTarget::Unit(unit),
            fill: None,
        };
        assert_eq!(orders(&view), vec![post(2, 5), post(1, 4)]);
    }

    #[test]
    fn a_headquarters_takes_the_commander_and_a_squad_the_fighter() {
        let pool = |id: u64, army: LeaderArmyState| LeaderState {
            army,
            ..leader(id, 0.0, None)
        };
        let commander = pool(
            1,
            LeaderArmyState {
                units: 2,
                range_hexes: 1,
                ..Default::default()
            },
        );
        let reacher = pool(
            2,
            LeaderArmyState {
                units: 1,
                range_hexes: 9,
                ..Default::default()
            },
        );
        let fighter = pool(
            3,
            LeaderArmyState {
                help: 0.1,
                attacking: 0.05,
                hold: 0.05,
                ..Default::default()
            },
        );
        let helper = pool(
            4,
            LeaderArmyState {
                help: 0.15,
                ..Default::default()
            },
        );
        let mut view = view(vec![helper, reacher, commander, fighter]);
        for band in &mut view.snapshot.populations {
            band.tribe_leader_acting = false;
        }
        view.snapshot.army = vec![
            UnitState {
                id: 5,
                level: 1,
                kind: "unit".to_string(),
                status: STATUS_HOME.to_string(),
                has_headquarters: true,
                ..Default::default()
            },
            UnitState {
                id: 6,
                kind: "squad".to_string(),
                status: STATUS_HOME.to_string(),
                ..Default::default()
            },
        ];
        let post = |leader_id, unit| CommandPayload::AssignLeader {
            faction_id: FACTION,
            leader_id,
            target: LeaderPostTarget::Unit(unit),
            fill: None,
        };
        assert_eq!(orders(&view), vec![post(1, 5), post(3, 6)]);
    }

    #[test]
    fn the_order_parses_through_the_command_parser() {
        let view = view(vec![leader(1, 9.0, Some(MEMBER)), leader(2, 3.0, None)]);
        let commands = orders(&view);
        let line = render_command_line(&commands[0]);
        assert_eq!(
            line,
            format!("assign_leader {FACTION} 1 tribe={TRIBE} fill=2")
        );
        assert_eq!(parse_command_line(&line).expect("parses"), commands[0]);
    }
}
