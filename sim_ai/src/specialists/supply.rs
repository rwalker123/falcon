//! **`Supply`** — a leaderless band's shortage is answered from the people's other bands (logistics
//! L1, #1075). A leaderless band sets no goals and asks nobody, so the seat asks for it: every own
//! resident band with no leader and a short good (a `storeRows` row whose `short` is above zero) gets
//! one `supply_fill <faction> <band>` per turn, the most urgent band first. The server plans the moves
//! (closest givers first, each up to what it can give at the asker's urgency).
//!
//! A chief's own asks need no code here: the engine has an AI people's leaderless bands answer them.
//!
//! **Levelling stands in for the retired pooling** (`supply.level_food_per_head`): each turn the seat
//! moves food between its own directly linked bands until every linked network holds the same food per
//! head (target = network food x the band's people / the network's people), with `supply_move`. Only a
//! leaderless band gives (a led band's goods are its chief's); any band receives. One proposal per
//! receiving band carries its moves, intent `supply:level:<to_band>`.
//!
//! **No fill to arm a militia** (#1077): a good short only for the band's militia (its craft
//! suggestion's sources are all `militia`) is not asked for; the band's bench makes those weapons.
//!
//! **A duty, not a bid**: always on, every proposal `standing` with an empty `Cost` (a fill spends no
//! worker and claims no row, band or move). Intent `supply:fill:<band>`.

use std::collections::BTreeMap;

use sim_runtime::{CommandPayload, PopulationCohortState, FOOD_CARGO_KEY};

use super::{intent_key, Cost, Proposal, Proposals, Specialist, SpecialistId, SPECIALIST_SUPPLY};
use crate::ground::GroundReadings;
use crate::orchestrator::Plan;
use crate::profile::SupplyLevers;
use crate::view::{SeatMemory, SeatView};

/// The intent class (`supply:fill:<band>`).
pub const INTENT_FILL: &str = "fill";
/// The intent class of a levelling (`supply:level:<to_band>`).
pub const INTENT_LEVEL: &str = "level";
/// The larder good: the `StoreRowState::good` of the larder, and the good a `supply_move` names.
const FOOD_GOOD: &str = FOOD_CARGO_KEY;
/// `PopulationCohortState::leader_kind`: the band has no leader.
const NO_LEADER: u8 = 0;
/// `CraftSuggestionSourceState::kind` of the band's militia's weapon line.
const SOURCE_KIND_MILITIA: &str = "militia";
/// A duty is weighed at face value; the score only orders the log.
const DUTY_SCORE: f32 = 1.0;
/// `StoreRowState::urgency` of a good going hungry (the most urgent rung; 1 slipping, 2 routine).
const URGENCY_HUNGRY: u8 = 0;
/// `StoreRowState::runout` of a good that is not falling.
const NO_RUNOUT: f32 = -1.0;

pub struct Supply {
    faction: u32,
    levers: SupplyLevers,
}

/// One own band as the levelling sees it.
struct Camp<'a> {
    band: &'a PopulationCohortState,
    stock: f32,
    people: f32,
}

impl Supply {
    pub fn new(faction: u32, levers: SupplyLevers) -> Self {
        Self { faction, levers }
    }

    /// The levelling moves, as `(receiver, [(giver, units)])` in receiver order.
    fn level(&self, view: &SeatView) -> Vec<(u64, Vec<(u64, u32)>)> {
        let camps: Vec<Camp> = view
            .own_bands(self.faction)
            .map(|band| Camp {
                band,
                stock: band
                    .store_rows
                    .iter()
                    .find(|row| row.good == FOOD_GOOD)
                    .map_or(0.0, |row| row.stock),
                people: band.size as f32,
            })
            .collect();
        let index: BTreeMap<u64, usize> = camps
            .iter()
            .enumerate()
            .map(|(i, camp)| (camp.band.band_id, i))
            .collect();
        // Union-find over the links between own bands.
        let mut root: Vec<usize> = (0..camps.len()).collect();
        fn find(root: &mut [usize], mut i: usize) -> usize {
            while root[i] != i {
                root[i] = root[root[i]];
                i = root[i];
            }
            i
        }
        for (i, camp) in camps.iter().enumerate() {
            for link in &camp.band.pooling_links {
                if let Some(&j) = index.get(&link.band_id) {
                    let (a, b) = (find(&mut root, i), find(&mut root, j));
                    root[a.max(b)] = a.min(b);
                }
            }
        }
        let mut components: BTreeMap<usize, Vec<usize>> = BTreeMap::new();
        for i in 0..camps.len() {
            let r = find(&mut root, i);
            components.entry(r).or_default().push(i);
        }
        let mut out = Vec::new();
        for members in components.values().filter(|m| m.len() >= 2) {
            let total: f32 = members.iter().map(|&i| camps[i].stock).sum();
            let people: f32 = members.iter().map(|&i| camps[i].people).sum();
            if people <= 0.0 {
                continue;
            }
            // Per band: (excess over target, positive = surplus).
            let mut excess: BTreeMap<u64, f32> = members
                .iter()
                .map(|&i| {
                    let camp = &camps[i];
                    (camp.band.band_id, camp.stock - total * camp.people / people)
                })
                .collect();
            let mut receivers: Vec<usize> = members
                .iter()
                .copied()
                .filter(|&i| excess[&camps[i].band.band_id] < 0.0)
                .collect();
            let per_head = |i: usize, excess: &BTreeMap<u64, f32>| {
                -excess[&camps[i].band.band_id] / camps[i].people.max(f32::MIN_POSITIVE)
            };
            receivers.sort_by(|&a, &b| {
                per_head(b, &excess)
                    .total_cmp(&per_head(a, &excess))
                    .then(camps[a].band.band_id.cmp(&camps[b].band.band_id))
            });
            for r in receivers {
                let to = camps[r].band.band_id;
                let mut givers: Vec<(u32, u64)> = members
                    .iter()
                    .filter(|&&g| g != r && camps[g].band.leader_kind == NO_LEADER)
                    .filter_map(|&g| {
                        camps[g]
                            .band
                            .pooling_links
                            .iter()
                            .find(|link| link.band_id == to)
                            .map(|link| (link.distance_tiles, camps[g].band.band_id))
                    })
                    .collect();
                givers.sort();
                let mut moves = Vec::new();
                for (_, from) in givers {
                    let deficit = -excess[&to];
                    let give = excess[&from].min(deficit).floor();
                    if give < self.levers.level_min_units as f32 {
                        continue;
                    }
                    *excess.get_mut(&from).expect("a member") -= give;
                    *excess.get_mut(&to).expect("a member") += give;
                    moves.push((from, give as u32));
                }
                if !moves.is_empty() {
                    out.push((to, moves));
                }
            }
        }
        out
    }

    /// Whether a short good is short only for the band's militia (#1077): the band's craft
    /// suggestion for it names nothing but `militia` sources. A seat moves no goods between its
    /// bands to arm a militia; the band's bench makes the weapons from spare hands.
    fn is_militia_only(band: &PopulationCohortState, good: &str) -> bool {
        band.craft_suggestions.iter().any(|suggestion| {
            suggestion.item_id == good
                && !suggestion.sources.is_empty()
                && suggestion
                    .sources
                    .iter()
                    .all(|source| source.kind == SOURCE_KIND_MILITIA)
        })
    }

    /// The band's most urgent short good as `(urgency, runout turns)`, lower first; `None` when
    /// nothing is short.
    fn urgency_of(band: &PopulationCohortState) -> Option<(u8, f32)> {
        band.store_rows
            .iter()
            .filter(|row| row.short > 0)
            .filter(|row| !Self::is_militia_only(band, &row.good))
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
            // A band with nobody in reach cannot be filled: the server refuses the verb.
            .filter(|band| !band.pooling_links.is_empty())
            .filter_map(|band| Self::urgency_of(band).map(|urgency| (band, urgency)))
            .collect();
        short.sort_by(|a, b| {
            a.1 .0
                .cmp(&b.1 .0)
                .then(a.1 .1.total_cmp(&b.1 .1))
                .then(a.0.band_id.cmp(&b.0.band_id))
        });
        let level: Vec<Proposal> = if self.levers.level_food_per_head {
            self.level(view)
                .into_iter()
                .map(|(to, moves)| Proposal {
                    commands: moves
                        .into_iter()
                        .map(|(from, amount)| CommandPayload::SupplyMove {
                            faction_id: self.faction,
                            from_band: from,
                            to_band: to,
                            good: FOOD_GOOD.to_owned(),
                            amount,
                            store: None,
                        })
                        .collect(),
                    intent: intent_key(SPECIALIST_SUPPLY, INTENT_LEVEL, to),
                    score: DUTY_SCORE,
                    cost: Cost::default(),
                    reason: "level the larder per head across the linked bands".to_owned(),
                    memo: None,
                    standing: true,
                })
                .collect()
        } else {
            Vec::new()
        };
        let mut proposals: Vec<Proposal> = short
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
        proposals.extend(level);
        Proposals {
            proposals,
            ..Proposals::default()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use sim_runtime::{PoolingLinkState, StoreRowState, WorldSnapshot};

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
        run_with(bands, levers())
    }

    fn levers() -> SupplyLevers {
        SupplyLevers {
            level_food_per_head: true,
            level_min_units: 1,
        }
    }

    fn run_with(bands: Vec<PopulationCohortState>, levers: SupplyLevers) -> Vec<Proposal> {
        let snapshot = WorldSnapshot {
            populations: bands,
            ..Default::default()
        };
        let view = SeatView {
            snapshot,
            last_acted_tick: None,
        };
        Supply::new(FACTION, levers)
            .propose(
                &view,
                &Plan::pass_through(0),
                &SeatMemory::default(),
                &GroundReadings::new(),
            )
            .proposals
    }

    /// The band with one link to a neighbour (the id is a stand-in: the fill only needs a link).
    fn linked(mut band: PopulationCohortState) -> PopulationCohortState {
        band.pooling_links = vec![PoolingLinkState {
            band_id: band.band_id + 1,
            distance_tiles: 1,
            rung_id: String::new(),
        }];
        band
    }

    #[test]
    fn a_short_band_with_nobody_in_reach_is_not_filled() {
        let proposals = run(vec![band(1, NO_LEADER, vec![row(9, URGENCY_HUNGRY, 1.0)])]);
        assert!(proposals.is_empty());
    }

    /// A band short only of the militia's weapon is not filled; one short of it for a worker too is.
    #[test]
    fn a_band_short_only_for_its_militia_is_not_filled() {
        use sim_runtime::{CraftSuggestionSourceState, CraftSuggestionState};
        let weapon_row = StoreRowState {
            good: "army_weapon".to_owned(),
            short: 4,
            urgency: 2,
            runout: NO_RUNOUT,
            ..Default::default()
        };
        let suggestion = |kinds: &[&str]| CraftSuggestionState {
            item_id: "army_weapon".to_owned(),
            count: 4,
            sources: kinds
                .iter()
                .map(|kind| CraftSuggestionSourceState {
                    kind: (*kind).to_owned(),
                    ..Default::default()
                })
                .collect(),
            ..Default::default()
        };
        let mut only = linked(band(1, NO_LEADER, vec![weapon_row.clone()]));
        only.craft_suggestions = vec![suggestion(&["militia"])];
        let mut shared = linked(band(2, NO_LEADER, vec![weapon_row]));
        shared.craft_suggestions = vec![suggestion(&["militia", "pool"])];
        let proposals = run(vec![only, shared]);
        let intents: Vec<&str> = proposals.iter().map(|p| p.intent.as_str()).collect();
        assert_eq!(intents, vec!["supply:fill:2"]);
    }

    #[test]
    fn a_short_leaderless_band_is_filled_most_urgent_first() {
        let proposals = run(vec![
            linked(band(1, NO_LEADER, vec![row(5, 2, NO_RUNOUT)])),
            linked(band(2, NO_LEADER, vec![row(9, URGENCY_HUNGRY, 1.0)])),
            band(3, CHIEF_KIND, vec![row(9, URGENCY_HUNGRY, 1.0)]),
            linked(band(4, NO_LEADER, vec![row(0, URGENCY_HUNGRY, 1.0)])),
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

    fn fed(
        id: u64,
        leader_kind: u8,
        people: u32,
        food: f32,
        links: &[(u64, u32)],
    ) -> PopulationCohortState {
        let mut b = band(
            id,
            leader_kind,
            vec![StoreRowState {
                good: FOOD_GOOD.to_owned(),
                stock: food,
                ..Default::default()
            }],
        );
        b.size = people;
        b.pooling_links = links
            .iter()
            .map(|&(band_id, distance_tiles)| PoolingLinkState {
                band_id,
                distance_tiles,
                rung_id: String::new(),
            })
            .collect();
        b
    }

    fn moves(proposals: &[Proposal]) -> Vec<(u64, u64, u32)> {
        proposals
            .iter()
            .filter(|p| p.intent.starts_with("supply:level:"))
            .flat_map(|p| p.commands.iter())
            .map(|c| match c {
                CommandPayload::SupplyMove {
                    from_band,
                    to_band,
                    amount,
                    ..
                } => (*from_band, *to_band, *amount),
                other => panic!("not a move: {other:?}"),
            })
            .collect()
    }

    #[test]
    fn a_rich_parent_levels_a_poor_child_per_head() {
        // 44 food over 15 people: the child's target is 14.67, so it is 10.67 short; floor is 10.
        let proposals = run(vec![
            fed(1, NO_LEADER, 10, 40.0, &[(2, 1)]),
            fed(2, NO_LEADER, 5, 4.0, &[(1, 1)]),
        ]);
        assert_eq!(moves(&proposals), vec![(1, 2, 10)]);
        assert_eq!(proposals[0].intent, "supply:level:2");
    }

    #[test]
    fn an_unlinked_pair_moves_nothing() {
        let proposals = run(vec![
            fed(1, NO_LEADER, 10, 40.0, &[]),
            fed(2, NO_LEADER, 5, 4.0, &[]),
        ]);
        assert!(moves(&proposals).is_empty());
    }

    #[test]
    fn a_led_giver_gives_nothing_but_a_led_band_receives() {
        let proposals = run(vec![
            fed(1, CHIEF_KIND, 10, 40.0, &[(2, 1)]),
            fed(2, NO_LEADER, 5, 4.0, &[(1, 1)]),
        ]);
        assert!(moves(&proposals).is_empty());
        let proposals = run(vec![
            fed(1, NO_LEADER, 10, 40.0, &[(2, 1)]),
            fed(2, CHIEF_KIND, 5, 4.0, &[(1, 1)]),
        ]);
        assert_eq!(moves(&proposals), vec![(1, 2, 10)]);
    }

    #[test]
    fn a_chain_moves_only_along_direct_links() {
        // A(1)-B(2)-C(3); A holds everything, C is linked to B alone. Equal people: target 10 each.
        let proposals = run(vec![
            fed(1, NO_LEADER, 5, 30.0, &[(2, 1)]),
            fed(2, NO_LEADER, 5, 0.0, &[(1, 1), (3, 1)]),
            fed(3, NO_LEADER, 5, 0.0, &[(2, 1)]),
        ]);
        let all = moves(&proposals);
        assert!(all.iter().all(|&(from, to, _)| (from, to) != (1, 3)));
        assert_eq!(all, vec![(1, 2, 10)]);
    }

    #[test]
    fn a_move_under_the_minimum_is_skipped() {
        let pair = || {
            vec![
                fed(1, NO_LEADER, 10, 40.0, &[(2, 1)]),
                fed(2, NO_LEADER, 5, 4.0, &[(1, 1)]),
            ]
        };
        let mut levers = levers();
        levers.level_min_units = 11;
        assert!(moves(&run_with(pair(), levers)).is_empty());
        levers.level_min_units = 10;
        assert_eq!(moves(&run_with(pair(), levers)), vec![(1, 2, 10)]);
        levers.level_food_per_head = false;
        assert!(moves(&run_with(pair(), levers)).is_empty());
    }
}
