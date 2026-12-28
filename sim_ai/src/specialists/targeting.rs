//! **Whom a people may attack, and with how many** — one pure reading, called by `War` (which
//! raises and marches) and by the rules orchestrator (which decides to plan an attack), so the two
//! cannot disagree about what a target is (`docs/plan_ai_opponents.md` §4).
//!
//! A target is a foreign, non-expedition band the seat's people has **met** (the sim's
//! `dealings::check_destination` rule read off the frame), with a visible population above zero,
//! within `war_reach_tiles` of an own band, and **weaker**: the force it would take to beat it,
//! [`Targeting::army_wanted`] = `max(war_min_warriors_to_raid, ceil(size / war_people_per_warrior x
//! fight_odds))`, is no more than what the own band can field ([`Targeting::capacity`]: its
//! published `warPartyMax`, or the warriors of its home Squad when those are more).

use sim_runtime::{PopulationCohortState, UnitState};

use crate::geometry::Tile;
use crate::profile::WarTuning;
use crate::view::{band_tile, SeatView, VISIBILITY_ACTIVE};

/// `UnitState::kind` of the people's box and of a war party: neither is a Squad.
pub const KIND_ROOT: &str = "root";
pub const KIND_WAR_PARTY: &str = "war_party";
/// `UnitState::status` of a unit standing in its camp (`army/mod.rs`); any other word is away.
pub const STATUS_HOME: &str = "home";

/// **Whether a unit can be sent**: a Squad (a unit with a home band) or a war party.
pub fn is_sendable(unit: &UnitState) -> bool {
    unit.kind == KIND_WAR_PARTY || (unit.has_home_band && unit.kind != KIND_ROOT)
}

/// Whether any sendable unit of the seat's army is away from its camp.
pub fn any_unit_away(view: &SeatView) -> bool {
    view.snapshot
        .army
        .iter()
        .any(|unit| is_sendable(unit) && unit.status != STATUS_HOME)
}

/// `SightedArmyState::kind` of a recon party: seen, but not an army.
pub const KIND_SCOUTS: &str = "scouts";
/// The sighted kind of an enemy headquarters: its count is its people, and it threatens no camp.
pub const KIND_HEADQUARTERS: &str = "headquarters";

/// Whether a sendable unit is away on a march against `band` (`UnitState.target_band`): a unit
/// away chasing an army (`target_unit`) or against another band is not on this attack.
pub fn any_unit_away_on(view: &SeatView, band: u64) -> bool {
    view.snapshot
        .army
        .iter()
        .any(|unit| is_sendable(unit) && unit.status != STATUS_HOME && unit.target_band == band)
}

/// One foreign band that may be attacked, as seen from one place.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Target {
    pub band: u64,
    pub distance: u32,
    /// `army_wanted / capacity` discounted linearly to zero at the reach: `0..=1`.
    pub gain: f32,
    pub size: u32,
    /// The warriors a fight with this band wants.
    pub army_wanted: u32,
}

/// One foreign band within reach of the seat's own bands, whatever the army a fight with it wants:
/// what a model is shown to choose a target from.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Candidate {
    pub band: u64,
    /// The band's faction.
    pub faction: u32,
    /// Its people.
    pub size: u32,
    /// Hex steps from the nearest own band.
    pub distance: u32,
    /// The warriors a fight with it wants.
    pub army_wanted: u32,
    /// Whether some own band can raise that army ([`Targeting::best_from_own`] finds it).
    pub raisable: bool,
}

/// The levers a targeting reading needs: the war levers and the people's `fight_odds`.
#[derive(Debug, Clone, Copy)]
pub struct Targeting {
    pub faction: u32,
    pub levers: WarTuning,
    pub fight_odds: f32,
}

impl Targeting {
    pub fn new(faction: u32, levers: WarTuning, fight_odds: f32) -> Self {
        Self {
            faction,
            levers,
            fight_odds,
        }
    }

    /// The warriors a force wants against `warriors` opposing warriors: `ceil(warriors x
    /// fight_odds)`, at least `war_min_warriors_to_raid`.
    pub fn army_wanted_against_warriors(&self, warriors: u32) -> u32 {
        let wanted = (warriors as f32 * self.fight_odds).ceil() as u32;
        wanted.max(self.levers.min_warriors_to_raid)
    }

    /// The warriors a fight with a band of `size` people wants: `max(war_min_warriors_to_raid,
    /// ceil(size / war_people_per_warrior x fight_odds))`.
    pub fn army_wanted(&self, size: u32) -> u32 {
        let wanted = (size as f32 / self.levers.people_per_warrior * self.fight_odds).ceil() as u32;
        wanted.max(self.levers.min_warriors_to_raid)
    }

    /// **Whether the seat's people has met `target`** — the sim's `dealings::check_destination`
    /// rule read off the frame: the band's tile is `Active` on the seat's map, or a connection
    /// edge (live or parked, so any strength) runs from ANY of the seat's resident bands to it.
    pub fn met(&self, view: &SeatView, target: &PopulationCohortState) -> bool {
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

    /// **The best foreign band for a force of `capacity` warriors standing at `from`**, or the one
    /// band `only` names when it qualifies. Gain is `army_wanted / capacity` discounted by
    /// distance; ties go to the nearer band, then the lower band id.
    pub fn best(
        &self,
        view: &SeatView,
        from: Tile,
        capacity: u32,
        only: Option<u64>,
    ) -> Option<Target> {
        if capacity == 0 {
            return None;
        }
        let grid = view.grid();
        let reach = self.levers.reach_tiles;
        view.snapshot
            .populations
            .iter()
            .filter(|cohort| {
                cohort.faction != self.faction
                    && !cohort.is_expedition
                    && cohort.size > 0
                    && only.is_none_or(|band| band == cohort.band_id)
                    && self.met(view, cohort)
            })
            .filter_map(|cohort: &PopulationCohortState| {
                let distance = grid.distance(from, band_tile(cohort));
                let wanted = self.army_wanted(cohort.size);
                if distance > reach || wanted > capacity {
                    return None;
                }
                let nearness = 1.0 - distance as f32 / (reach as f32 + 1.0);
                Some(Target {
                    band: cohort.band_id,
                    distance,
                    gain: wanted as f32 / capacity as f32 * nearness,
                    size: cohort.size,
                    army_wanted: wanted,
                })
            })
            .min_by(|a, b| {
                b.gain
                    .total_cmp(&a.gain)
                    .then(a.distance.cmp(&b.distance))
                    .then(a.band.cmp(&b.band))
            })
    }

    /// **Every band a model could be offered as a target**: foreign, not an expedition, met,
    /// with people, within reach of some own resident band — raisable against or not — in band-id
    /// order.
    pub fn candidates(&self, view: &SeatView) -> Vec<Candidate> {
        let grid = view.grid();
        let reach = self.levers.reach_tiles;
        let mut found: Vec<Candidate> = view
            .snapshot
            .populations
            .iter()
            .filter(|cohort| {
                cohort.faction != self.faction
                    && !cohort.is_expedition
                    && cohort.size > 0
                    && self.met(view, cohort)
            })
            .filter_map(|cohort| {
                let distance = view
                    .own_bands(self.faction)
                    .map(|own| grid.distance(band_tile(own), band_tile(cohort)))
                    .min()?;
                (distance <= reach).then(|| Candidate {
                    band: cohort.band_id,
                    faction: cohort.faction,
                    size: cohort.size,
                    distance,
                    army_wanted: self.army_wanted(cohort.size),
                    raisable: self.best_from_own(view, Some(cohort.band_id)).is_some(),
                })
            })
            .collect();
        found.sort_by_key(|candidate| candidate.band);
        found
    }

    /// The most warriors the seat's own bands could field between them: Σ [`Self::capacity`].
    pub fn total_capacity(&self, view: &SeatView) -> u32 {
        view.own_bands(self.faction)
            .map(|band| self.capacity(view, band))
            .sum()
    }

    /// **The most an own band can field**: for a lone band its published `warPartyMax`, or the
    /// warriors of a Squad standing on it when those are more. **A band in a tribe is levied, never
    /// raised from** (`War` raises a war party only from a lone band), so its `warPartyMax` is no
    /// force: only the Squad homed on it counts, and none means nothing. Counting it planned
    /// attacks no unit could ever launch.
    pub fn capacity(&self, view: &SeatView, band: &PopulationCohortState) -> u32 {
        let squad = view
            .snapshot
            .army
            .iter()
            .filter(|unit| {
                unit.has_home_band
                    && unit.home_band == band.band_id
                    && unit.kind != KIND_ROOT
                    && unit.kind != KIND_WAR_PARTY
            })
            .map(|unit| unit.warriors)
            .max()
            .unwrap_or(0);
        if band.tribe_id != 0 {
            squad
        } else {
            band.war_party_max.max(squad)
        }
    }

    /// **The best target any own resident band could attack** (or the one `only` names), as the
    /// own band it is best attacked from and the target: the rules orchestrator's reading.
    pub fn best_from_own(&self, view: &SeatView, only: Option<u64>) -> Option<(u64, Target)> {
        view.own_bands(self.faction)
            .filter_map(|band| {
                let target = self.best(view, band_tile(band), self.capacity(view, band), only)?;
                Some((band.band_id, target))
            })
            .min_by(|a, b| {
                b.1.gain
                    .total_cmp(&a.1.gain)
                    .then(a.1.distance.cmp(&b.1.distance))
                    .then(a.1.band.cmp(&b.1.band))
                    .then(a.0.cmp(&b.0))
            })
    }
}

/// **The warriors an enemy army is judged to hold**: the midpoint of the range the sighting
/// publishes, the same estimate a player reads (the exact size never reaches a seat).
pub fn estimated_size(enemy: &sim_runtime::SightedArmyState) -> u32 {
    (enemy.size_low + enemy.size_high) / 2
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
    const FIGHT_ODDS: f32 = 1.5;
    const CAPACITY: u32 = 10;

    fn targeting() -> Targeting {
        Targeting::new(FACTION, AiProfiles::builtin().tuning.war(), FIGHT_ODDS)
    }

    fn view(rival_size: u32, rival_x: u32, war_party_max: u32) -> SeatView {
        let mut snapshot = WorldSnapshot::default();
        snapshot.visibility_raster.width = RASTER;
        snapshot.visibility_raster.height = RASTER;
        snapshot.visibility_raster.samples = vec![VISIBILITY_ACTIVE; (RASTER * RASTER) as usize];
        snapshot.populations = vec![
            PopulationCohortState {
                band_id: OWN_BAND,
                faction: FACTION,
                size: 40,
                war_party_max,
                ..Default::default()
            },
            PopulationCohortState {
                band_id: RIVAL_BAND,
                faction: RIVAL,
                current_x: rival_x,
                size: rival_size,
                ..Default::default()
            },
        ];
        SeatView {
            snapshot,
            last_acted_tick: None,
        }
    }

    #[test]
    fn the_army_a_band_wants_is_its_people_per_warrior_times_the_odds_and_never_under_the_floor() {
        let t = targeting();
        let ppw = t.levers.people_per_warrior;
        let floor = t.levers.min_warriors_to_raid;
        // Eight warriors' worth of people x 1.5 is twelve.
        assert_eq!(t.army_wanted((ppw * 8.0) as u32), 12);
        assert_eq!(
            t.army_wanted(1),
            floor,
            "a small band still wants the floor"
        );
        assert_eq!(t.army_wanted_against_warriors(7), 11, "ceil(7 x 1.5)");
        assert_eq!(t.army_wanted_against_warriors(1), floor);
    }

    #[test]
    fn a_band_is_a_target_only_when_the_army_it_wants_fits_what_the_own_band_can_field() {
        let t = targeting();
        let size = (t.levers.people_per_warrior * 6.0) as u32; // wants 9
        let strong = view(size, 3, CAPACITY);
        let (own, target) = t.best_from_own(&strong, None).expect("9 <= 10");
        assert_eq!(
            (own, target.band, target.army_wanted),
            (OWN_BAND, RIVAL_BAND, 9)
        );
        assert!(target.gain > 0.0 && target.gain <= 1.0);
        let weak = view(size, 3, 8);
        assert!(t.best_from_own(&weak, None).is_none(), "9 > 8");
    }

    #[test]
    fn a_target_must_be_in_reach_seen_and_the_named_one_when_one_is_named() {
        let t = targeting();
        let near = view(20, 3, CAPACITY);
        assert!(t.best_from_own(&near, Some(RIVAL_BAND)).is_some());
        assert!(t.best_from_own(&near, Some(RIVAL_BAND + 1)).is_none());
        let far = view(20, t.levers.reach_tiles + 1, CAPACITY);
        assert!(t.best_from_own(&far, None).is_none(), "out of reach");
        let empty = view(0, 3, CAPACITY);
        assert!(
            t.best_from_own(&empty, None).is_none(),
            "never seen with people"
        );
        let mut unseen = view(20, 3, CAPACITY);
        unseen.snapshot.visibility_raster.samples.fill(0);
        assert!(t.best_from_own(&unseen, None).is_none(), "not met");
    }

    #[test]
    fn a_home_squad_adds_its_warriors_to_what_a_band_can_field() {
        let t = targeting();
        let mut v = view(60, 3, 0);
        assert!(t.best_from_own(&v, None).is_none(), "no party, no squad");
        v.snapshot.army = vec![sim_runtime::UnitState {
            id: 1,
            kind: "squad".to_owned(),
            home_band: OWN_BAND,
            has_home_band: true,
            warriors: 20,
            ..Default::default()
        }];
        assert!(t.best_from_own(&v, None).is_some(), "the squad can go");
    }

    /// **A tribe's band is levied, not raised from**: its `warPartyMax` is no force, so a target in
    /// reach of only such a band (the tribe's Squad homed elsewhere) is not raisable — the plan
    /// must never name an attack `War` cannot launch.
    #[test]
    fn a_tribe_bands_war_party_max_is_no_force_without_a_squad_on_it() {
        let t = targeting();
        let mut v = view(60, 3, CAPACITY);
        v.snapshot.populations[0].tribe_id = 1;
        assert_eq!(t.capacity(&v, &v.snapshot.populations[0]), 0);
        assert!(t.best_from_own(&v, None).is_none(), "levied, not raised");
        assert_eq!(t.total_capacity(&v), 0);
        v.snapshot.army = vec![sim_runtime::UnitState {
            id: 1,
            kind: "guard".to_owned(),
            home_band: OWN_BAND,
            has_home_band: true,
            warriors: 20,
            ..Default::default()
        }];
        assert_eq!(t.capacity(&v, &v.snapshot.populations[0]), 20);
        assert!(t.best_from_own(&v, None).is_some(), "its Squad can go");
        // A lone band is unchanged.
        v.snapshot.populations[0].tribe_id = 0;
        v.snapshot.army.clear();
        assert_eq!(t.capacity(&v, &v.snapshot.populations[0]), CAPACITY);
    }
}
