//! **`Supply`** — a leaderless band's shortage is answered from the people's other bands (logistics
//! L1, #1075). A leaderless band sets no goals and asks nobody, so the seat asks for it: every own
//! resident band with no leader and a short good (a `storeRows` row whose `short` is above zero) gets
//! one `supply_fill <faction> <band>` per turn, the most urgent band first. The server plans the moves
//! (closest givers first, each up to what it can give at the asker's urgency).
//!
//! A chief's own asks need no code here: the engine's answer-for-me is on for AI factions.
//!
//! **A duty, not a bid**: always on, every proposal `standing` with an empty `Cost` (a fill spends no
//! worker and claims no row, band or move). Intent `supply:fill:<band>`.

use sim_runtime::{CommandPayload, PopulationCohortState};

use super::{intent_key, Cost, Proposal, Proposals, Specialist, SpecialistId, SPECIALIST_SUPPLY};
use crate::ground::GroundReadings;
use crate::orchestrator::Plan;
use crate::view::{SeatMemory, SeatView};

/// The intent class (`supply:fill:<band>`).
pub const INTENT_FILL: &str = "fill";
/// `PopulationCohortState::leader_kind`: the band has no leader.
const NO_LEADER: u8 = 0;
/// A duty is weighed at face value; the score only orders the log.
const DUTY_SCORE: f32 = 1.0;
/// `StoreRowState::urgency` of a good going hungry (the most urgent rung; 1 slipping, 2 routine).
const URGENCY_HUNGRY: u8 = 0;
/// `StoreRowState::runout` of a good that is not falling.
const NO_RUNOUT: f32 = -1.0;

pub struct Supply {
    faction: u32,
}

impl Supply {
    pub fn new(faction: u32) -> Self {
        Self { faction }
    }

    /// The band's most urgent short good as `(urgency, runout turns)`, lower first; `None` when
    /// nothing is short.
    fn urgency_of(band: &PopulationCohortState) -> Option<(u8, f32)> {
        band.store_rows
            .iter()
            .filter(|row| row.short > 0)
            .map(|row| {
                let runout = if row.runout == NO_RUNOUT {
                    f32::MAX
                } else {
                    row.runout
                };
                (row.urgency, runout)
            })
            .min_by(|a, b| a.0.cmp(&b.0).then(a.1.total_cmp(&b.1)))
    }
}

impl Specialist for Supply {
    fn id(&self) -> SpecialistId {
        SPECIALIST_SUPPLY
    }

    fn propose(
        &mut self,
        view: &SeatView,
        _plan: &Plan,
        _memory: &SeatMemory,
        _ground: &GroundReadings,
    ) -> Proposals {
        let mut short: Vec<(&PopulationCohortState, (u8, f32))> = view
            .own_bands(self.faction)
            .filter(|band| band.leader_kind == NO_LEADER)
            .filter_map(|band| Self::urgency_of(band).map(|urgency| (band, urgency)))
            .collect();
        short.sort_by(|a, b| {
            a.1 .0
                .cmp(&b.1 .0)
                .then(a.1 .1.total_cmp(&b.1 .1))
                .then(a.0.band_id.cmp(&b.0.band_id))
        });
        let proposals = short
            .into_iter()
            .map(|(band, (urgency, _))| Proposal {
                commands: vec![CommandPayload::SupplyFill {
                    faction_id: self.faction,
                    to_band: band.band_id,
                    good: None,
                }],
                intent: intent_key(SPECIALIST_SUPPLY, INTENT_FILL, band.band_id),
                score: DUTY_SCORE,
                cost: Cost::default(),
                reason: if urgency == URGENCY_HUNGRY {
                    "a leaderless band is going hungry: fill it from the others".to_owned()
                } else {
                    "a leaderless band is short of a good: fill it from the others".to_owned()
                },
                memo: None,
                standing: true,
            })
            .collect();
        Proposals {
            proposals,
            ..Proposals::default()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use sim_runtime::{StoreRowState, WorldSnapshot};

    const FACTION: u32 = 2;
    const CHIEF_KIND: u8 = 1;

    fn band(id: u64, leader_kind: u8, rows: Vec<StoreRowState>) -> PopulationCohortState {
        PopulationCohortState {
            band_id: id,
            faction: FACTION,
            leader_kind,
            store_rows: rows,
            ..Default::default()
        }
    }

    fn row(short: u32, urgency: u8, runout: f32) -> StoreRowState {
        StoreRowState {
            good: "food".to_owned(),
            short,
            urgency,
            runout,
            ..Default::default()
        }
    }

    fn run(bands: Vec<PopulationCohortState>) -> Vec<Proposal> {
        let snapshot = WorldSnapshot {
            populations: bands,
            ..Default::default()
        };
        let view = SeatView {
            snapshot,
            last_acted_tick: None,
        };
        Supply::new(FACTION)
            .propose(
                &view,
                &Plan::pass_through(0),
                &SeatMemory::default(),
                &GroundReadings::new(),
            )
            .proposals
    }

    #[test]
    fn a_short_leaderless_band_is_filled_most_urgent_first() {
        let proposals = run(vec![
            band(1, NO_LEADER, vec![row(5, 2, NO_RUNOUT)]),
            band(2, NO_LEADER, vec![row(9, URGENCY_HUNGRY, 1.0)]),
            band(3, CHIEF_KIND, vec![row(9, URGENCY_HUNGRY, 1.0)]),
            band(4, NO_LEADER, vec![row(0, URGENCY_HUNGRY, 1.0)]),
        ]);
        let intents: Vec<&str> = proposals.iter().map(|p| p.intent.as_str()).collect();
        assert_eq!(intents, vec!["supply:fill:2", "supply:fill:1"]);
        assert!(matches!(
            proposals[0].commands[0],
            CommandPayload::SupplyFill {
                to_band: 2,
                good: None,
                ..
            }
        ));
    }
}
