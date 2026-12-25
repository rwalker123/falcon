//! **`Leaders`** — the seat picks a leader for a tribe that only has an acting one. The choice is
//! the most experienced of the pool and that tribe's band leaders (ties: the lowest id, the sim's
//! `most_experienced` rule); a band it leaves is filled from the pool. Settled tribes and band posts
//! are left as they are: experience has no effect on play, so moving people would be churn.
//!
//! **A duty, not a bid**: it spends no worker and claims nothing, so it is a standing proposal.

use std::collections::{BTreeMap, BTreeSet};

use sim_runtime::{
    CommandPayload, LeaderPostTarget, LeaderState, PopulationCohortState, LEADER_POST_BAND,
    LEADER_POST_POOL,
};

use super::{intent_key, Cost, Proposal, Proposals, Specialist, SpecialistId, SPECIALIST_LEADERS};
use crate::ground::GroundReadings;
use crate::orchestrator::Plan;
use crate::view::{SeatMemory, SeatView};

/// The intent class of an order (`leaders:assign:<tribe>`).
pub const INTENT_ASSIGN: &str = "assign";
/// A duty is weighed at face value; the score only orders the log.
const DUTY_SCORE: f32 = 1.0;

/// The sim's "most experienced": the most total experience, ties to the lowest id.
fn most_experienced<'a>(leaders: impl Iterator<Item = &'a LeaderState>) -> Option<&'a LeaderState> {
    leaders.max_by(|a, b| {
        a.experience
            .total_cmp(&b.experience)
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
            let Some(chosen) = most_experienced(view.snapshot.leaders.iter().filter(|leader| {
                (leader.post_kind == LEADER_POST_POOL && !taken.contains(&leader.id))
                    || leads_member(leader)
            })) else {
                continue;
            };
            taken.insert(chosen.id);
            let fill = (chosen.post_kind == LEADER_POST_BAND)
                .then(|| {
                    most_experienced(view.snapshot.leaders.iter().filter(|leader| {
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
                    "tribe {tribe} has an acting leader: {} has the most experience ({:.1})",
                    chosen.name, chosen.experience
                ),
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
    use sim_runtime::{parse_command_line, render_command_line};

    const TRIBE: u64 = 7;
    const MEMBER: u64 = BAND;
    const OTHER_MEMBER: u64 = BAND + 1;
    const OUTSIDE: u64 = BAND + 2;

    fn leader(id: u64, experience: f32, band: Option<u64>) -> LeaderState {
        LeaderState {
            id,
            experience,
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
