//! **`War`** — the seat's appetite for taking a rival band's camp (`docs/plan_battles.md` -> "The
//! AI's appetite for war"). A people that will not raid never gets here: every intent is
//! `war:raid:<what>:<subject>`, so the arbiter's `will_raid` gate forbids the lot for a profile
//! that does not raid, and `weights.war_appetite` weighs a war against the seat's other wants.
//!
//! **One war at a time**, read off the seat's own `army` section (`UnitState`):
//!
//! - **No drafted unit at all**: the best band (home guard at least `war_min_warriors_to_raid`
//!   with a target in reach) *drafts* `round(home warriors x war_party_share)` of them. A draft
//!   returns no unit id in the same turn, so the march is the **next** turn's proposal.
//! - **A drafted unit at home**: *march* it on the best target for its band.
//! - **A unit away** (any status but `home`): no new war. Its own follow-ups are standing bills:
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
//! **No claims**: a draft and a march move no worker off a row and set no row, band move or split,
//! so `Cost` is `claimed(0, ..)` of the commands, which is empty. The sim refuses a march at a
//! people not yet met, so the seat targets only a band its people has met (see `met`).

use sim_runtime::{CommandPayload, PopulationCohortState, UnitOrderAction, UnitState};

use super::{intent_key, Cost, Proposal, Proposals, Specialist, SpecialistId, INTENT_CLASS_RAID};
use crate::geometry::Tile;
use crate::ground::GroundReadings;
use crate::orchestrator::Plan;
use crate::profile::WarTuning;
use crate::view::{band_tile, SeatMemory, SeatView, VISIBILITY_ACTIVE};

/// The specialist's id.
pub const SPECIALIST_WAR: SpecialistId = "war";

/// `UnitState::kind` of a band's home guard and of a drafted unit.
const KIND_HOME: &str = "home";
const KIND_DRAFTED: &str = "drafted";
/// `UnitState::status` words (`army/mod.rs`).
const STATUS_HOME: &str = "home";
const STATUS_MARCHING: &str = "marching";
const STATUS_AWAITING_VICTORY: &str = "awaiting_victory";
/// The victory orders sent (`unit_victory`).
const VICTORY_RAID: &str = "raid";
const VICTORY_CONQUER: &str = "conquer";
/// The `<what>` tokens of an intent key; the class token is [`INTENT_CLASS_RAID`].
const WHAT_DRAFT: &str = "draft";
const WHAT_MARCH: &str = "march";
const WHAT_VICTORY: &str = "victory";
const WHAT_RECALL: &str = "recall";
/// A duty is weighed at face value; the score only orders the log.
const DUTY_SCORE: f32 = 1.0;

#[derive(Debug, Clone, Copy, PartialEq)]
struct Target {
    band: u64,
    distance: u32,
    gain: f32,
    size: u32,
}

pub struct War {
    faction: u32,
    appetite: f32,
    levers: WarTuning,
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
                    unit.band,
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
                unit.band,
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
        let drafted: Vec<&UnitState> = army.iter().filter(|u| u.kind == KIND_DRAFTED).collect();
        proposals.extend(
            drafted
                .iter()
                .filter(|u| u.status != STATUS_HOME)
                .filter_map(|u| self.follow_up(u)),
        );
        let at_war = drafted.iter().any(|u| u.status != STATUS_HOME);
        if !at_war && self.appetite > 0.0 {
            if let Some(unit) = drafted.iter().find(|u| u.has_band && u.warriors > 0) {
                // A drafted unit waiting at home: send it.
                if let Some(band) = view.band(unit.band) {
                    if let Some(target) = self.best_target(view, band_tile(band), unit.warriors) {
                        proposals.push(self.proposal(
                            WHAT_MARCH,
                            unit.id,
                            unit.band,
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
                        ));
                    }
                }
            } else if drafted.is_empty() {
                // Nobody drafted: the best band drafts a party.
                let best = army
                    .iter()
                    .filter(|u| u.kind == KIND_HOME && u.has_band)
                    .filter(|u| u.warriors >= self.levers.min_warriors_to_raid)
                    .filter_map(|home| {
                        let band = view
                            .own_bands(self.faction)
                            .find(|b| b.band_id == home.band)?;
                        let party = ((home.warriors as f32 * self.levers.party_share).round()
                            as u32)
                            .max(1);
                        let target = self.best_target(view, band_tile(band), party)?;
                        Some((home.band, party, target))
                    })
                    .max_by(|a, b| {
                        a.2.gain
                            .total_cmp(&b.2.gain)
                            .then(b.2.distance.cmp(&a.2.distance))
                            .then(b.0.cmp(&a.0))
                    });
                if let Some((band, party, target)) = best {
                    proposals.push(self.proposal(
                        WHAT_DRAFT,
                        band,
                        band,
                        self.unit_order(UnitOrderAction::Draft {
                            band_id: band,
                            warriors: party,
                            name: None,
                        }),
                        self.appetite * target.gain,
                        format!(
                            "draft {party} warriors of band {band} against band {} ({} people, {} tiles out)",
                            target.band, target.size, target.distance
                        ),
                    ));
                }
            }
        }
        Proposals {
            proposals,
            ..Proposals::default()
        }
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
            band: OWN_BAND,
            has_band: true,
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
    fn a_rover_with_warriors_and_a_weaker_band_in_reach_drafts_the_party_share() {
        let view = view(vec![unit(1, KIND_HOME, HOME_WARRIORS, STATUS_HOME)], 20, 3);
        let proposals = propose(0.5, &view);
        let [draft] = &proposals[..] else {
            panic!("liveness: one draft: {proposals:?}")
        };
        let expected = (HOME_WARRIORS as f32 * levers().party_share).round() as u32;
        assert!(matches!(
            action(draft),
            UnitOrderAction::Draft { band_id: OWN_BAND, warriors, .. } if *warriors == expected
        ));
        assert!(draft.score > 0.0 && draft.score <= 0.5);
        assert_eq!(crate::specialists::intent_class(&draft.intent), "raid");
        assert!(draft.reason.contains("band 50"));
    }

    #[test]
    fn no_appetite_no_proposal() {
        let view = view(vec![unit(1, KIND_HOME, HOME_WARRIORS, STATUS_HOME)], 20, 3);
        assert!(propose(0.0, &view).is_empty());
    }

    #[test]
    fn too_few_warriors_a_stronger_band_or_one_out_of_reach_draft_nothing() {
        let few = levers().min_warriors_to_raid - 1;
        let army = || vec![unit(1, KIND_HOME, HOME_WARRIORS, STATUS_HOME)];
        assert!(propose(
            0.5,
            &view(vec![unit(1, KIND_HOME, few, STATUS_HOME)], 20, 3)
        )
        .is_empty());
        assert!(propose(0.5, &view(army(), 4000, 3)).is_empty());
        assert!(propose(0.5, &view(army(), 20, levers().reach_tiles + 1)).is_empty());
        assert!(
            propose(0.5, &view(army(), 0, 3)).is_empty(),
            "never seen with a population"
        );
    }

    #[test]
    fn a_drafted_unit_at_home_is_marched_on_the_target() {
        let army = vec![
            unit(1, KIND_HOME, 4, STATUS_HOME),
            unit(2, KIND_DRAFTED, 6, STATUS_HOME),
        ];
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
            unit(1, KIND_HOME, HOME_WARRIORS, STATUS_HOME),
            unit(2, KIND_DRAFTED, 6, STATUS_MARCHING),
            unit(3, KIND_DRAFTED, 6, STATUS_HOME),
        ];
        assert!(propose(0.5, &view(army, 20, 3)).is_empty());
    }

    #[test]
    fn a_won_fight_is_raided_at_once_and_conquered_only_past_the_conquer_appetite() {
        let army = || vec![unit(2, KIND_DRAFTED, 6, STATUS_AWAITING_VICTORY)];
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
        let mut marching = unit(2, KIND_DRAFTED, 6, STATUS_MARCHING);
        assert!(propose(0.5, &view(vec![marching.clone()], 20, 3)).is_empty());
        marching.in_supply = false;
        let proposals = propose(0.5, &view(vec![marching], 20, 3));
        assert!(matches!(
            action(&proposals[0]),
            UnitOrderAction::Recall { unit: 2 }
        ));
    }

    /// **A band the people has not met is never a target, so nothing is drafted for it** — the
    /// sim refuses the march, and the drafted warriors would sit at home for good.
    #[test]
    fn an_unmet_band_is_no_target_and_a_connection_edge_or_a_sighting_meets_it() {
        let army = || vec![unit(1, KIND_HOME, HOME_WARRIORS, STATUS_HOME)];
        let mut unseen = view(army(), 20, 3);
        let tile = band_tile(&unseen.snapshot.populations[1]);
        let index = unseen.grid().index(tile).unwrap();
        unseen.snapshot.visibility_raster.samples[index] = crate::view::VISIBILITY_DISCOVERED;
        assert!(propose(0.5, &unseen).is_empty(), "unseen, no edge: unmet");
        // A drafted unit at home is not marched at an unmet band either.
        let mut drafted = SeatView {
            snapshot: unseen.snapshot.clone(),
            last_acted_tick: None,
        };
        drafted.snapshot.army = vec![unit(2, KIND_DRAFTED, 6, STATUS_HOME)];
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

    #[test]
    fn the_nearer_of_two_equally_sized_bands_wins() {
        let mut view = view(vec![unit(1, KIND_HOME, HOME_WARRIORS, STATUS_HOME)], 20, 6);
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
}
