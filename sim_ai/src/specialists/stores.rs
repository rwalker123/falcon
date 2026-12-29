//! **`Stores`** — a chief's stone and wood come after food and builds. A chief keeps stone and wood
//! on hand from the turn he takes his post, and at the priority those orders open at the deal funds
//! a store ahead of a build: a small band's builders leave a half-finished patch to dig. Every
//! material order an own band's chief runs is set to Low (`band_order … set <target> low`), its
//! target unchanged, so a store is dug with the hands food and builds leave.
//!
//! An order is sent only while the frame shows it above Low, so once per order. Food and fodder
//! orders are never touched, and neither is an order the chief does not run.
//!
//! **A duty, not a bid**: always on, every proposal `standing` with an empty `Cost`. One proposal
//! per band, intent `stores:last:<band>`. The orders are sent after the turn's other commands
//! (`brain::restaffs_last`).

use sim_runtime::{BandOrderAction, BandOrderState, CommandPayload, SourcePriorityState};

use super::{
    intent_key, Cost, Proposal, Proposals, Specialist, SpecialistId, ORDER_KIND_FODDER,
    ORDER_KIND_FOOD, SPECIALIST_STORES,
};
use crate::ground::GroundReadings;
use crate::orchestrator::Plan;
use crate::view::{SeatMemory, SeatView};

/// The intent class (`stores:last:<band>`).
pub const INTENT_LAST: &str = "last";
/// A duty is weighed at face value; the score only orders the log.
const DUTY_SCORE: f32 = 1.0;
/// The wire token of [`SourcePriorityState::Low`].
const PRIORITY_LOW: &str = "low";

/// Whether `order` is a store the chief digs ahead of a build.
fn outranks_builds(order: &BandOrderState) -> bool {
    order.chief_owned
        && order.priority != SourcePriorityState::Low
        && order.kind != ORDER_KIND_FOOD
        && order.kind != ORDER_KIND_FODDER
}

pub struct Stores {
    faction: u32,
}

impl Stores {
    pub fn new(faction: u32) -> Self {
        Self { faction }
    }
}

impl Specialist for Stores {
    fn id(&self) -> SpecialistId {
        SPECIALIST_STORES
    }

    fn propose(
        &mut self,
        view: &SeatView,
        _plan: &Plan,
        _memory: &SeatMemory,
        _ground: &GroundReadings,
    ) -> Proposals {
        let proposals = view
            .own_bands(self.faction)
            .filter_map(|band| {
                let commands: Vec<CommandPayload> = band
                    .band_orders
                    .iter()
                    .filter(|order| outranks_builds(order))
                    .map(|order| CommandPayload::BandOrder {
                        faction_id: self.faction,
                        band_id: band.band_id,
                        kind: order.kind.clone(),
                        action: BandOrderAction::Set {
                            target: order.target,
                            priority: PRIORITY_LOW.to_owned(),
                        },
                        row: None,
                    })
                    .collect();
                (!commands.is_empty()).then(|| Proposal {
                    commands,
                    intent: intent_key(SPECIALIST_STORES, INTENT_LAST, band.band_id),
                    score: DUTY_SCORE,
                    cost: Cost::default(),
                    reason: "the chief's stone and wood come after food and builds".to_owned(),
                    memo: None,
                    standing: true,
                })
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
    use sim_runtime::{PopulationCohortState, WorldSnapshot};

    const FACTION: u32 = 1;
    const BAND: u64 = 4;
    const TARGET: u32 = 30;

    fn order(kind: &str, priority: SourcePriorityState, chief_owned: bool) -> BandOrderState {
        BandOrderState {
            kind: kind.to_owned(),
            target: TARGET,
            priority,
            chief_owned,
            ..Default::default()
        }
    }

    fn proposals(faction: u32, orders: Vec<BandOrderState>) -> Vec<Proposal> {
        let mut snapshot = WorldSnapshot::default();
        snapshot.populations.push(PopulationCohortState {
            faction,
            band_id: BAND,
            band_orders: orders,
            ..Default::default()
        });
        let view = SeatView {
            snapshot,
            last_acted_tick: None,
        };
        Stores::new(FACTION)
            .propose(
                &view,
                &Plan::pass_through(0),
                &SeatMemory::default(),
                &GroundReadings::default(),
            )
            .proposals
    }

    /// Each store the chief digs is set to Low at the target it already has; food and fodder stay.
    #[test]
    fn a_chiefs_stores_are_set_to_low_and_his_food_is_not() {
        let normal = SourcePriorityState::Normal;
        let sent = proposals(
            FACTION,
            vec![
                order("stone", normal, true),
                order("wood", SourcePriorityState::High, true),
                order("food", normal, true),
                order("fodder", normal, true),
            ],
        );
        assert_eq!(sent.len(), 1, "one proposal per band: {sent:?}");
        assert!(sent[0].standing);
        let lines: Vec<String> = sent[0]
            .commands
            .iter()
            .map(sim_runtime::render_command_line)
            .collect();
        assert_eq!(
            lines,
            vec![
                "band_order 1 4 stone set 30 low",
                "band_order 1 4 wood set 30 low"
            ]
        );
    }

    /// An order already Low, one the chief does not run, and another people's are left alone.
    #[test]
    fn nothing_is_sent_for_a_store_already_low_or_not_the_chiefs() {
        let normal = SourcePriorityState::Normal;
        assert!(proposals(
            FACTION,
            vec![
                order("stone", SourcePriorityState::Low, true),
                order("wood", normal, false),
            ],
        )
        .is_empty());
        assert!(proposals(FACTION + 1, vec![order("stone", normal, true)]).is_empty());
    }
}
