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

use sim_runtime::{PopulationCohortState, SightedArmyState, UnitState, WARN_SOURCE_NONE};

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

/// **Whether a unit's `target_band` is the band it marches on.** A march at a source also names a
/// band (of the people whose crew is scattered), but it is no march on that band: the unit is
/// after the source, and no battle with the band is planned.
pub fn marches_on_band(unit: &UnitState) -> bool {
    unit.target_band != 0 && unit.target_source.kind == WARN_SOURCE_NONE
}

/// Whether a sendable unit is away on a march against `band` (`UnitState.target_band`): a unit
/// away chasing an army (`target_unit`), against another band, or at a source is not on this attack.
pub fn any_unit_away_on(view: &SeatView, band: u64) -> bool {
    view.snapshot.army.iter().any(|unit| {
        is_sendable(unit)
            && unit.status != STATUS_HOME
            && marches_on_band(unit)
            && unit.target_band == band
    })
}

/// **Whether `other` is a friend**: this people's own goodwill toward it is at least
/// `dealings.treaty_goodwill` (`snapshot.own_goodwill`, `0` where it holds none).
pub fn is_friend(view: &SeatView, other: u32, treaty_goodwill: f32) -> bool {
    view.snapshot
        .own_goodwill
        .iter()
        .find(|row| row.other_faction == other)
        .map_or(0.0, |row| row.total)
        >= treaty_goodwill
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

    /// **The force a people shows**: the warriors its visible, non-expedition bands would field
    /// (`ceil(size / war_people_per_warrior)` each) plus the estimated size of every army of its
    /// in sight now (a recon party and a headquarters are no army).
    pub fn their_force(&self, view: &SeatView, people: u32) -> u32 {
        let per_warrior = self.levers.people_per_warrior;
        let bands: u32 = view
            .snapshot
            .populations
            .iter()
            .filter(|cohort| cohort.faction == people && !cohort.is_expedition && cohort.size > 0)
            .map(|cohort| (cohort.size as f32 / per_warrior).ceil() as u32)
            .sum();
        let armies: u32 = view
            .snapshot
            .sighted_armies
            .iter()
            .filter(|army| {
                army.faction == people
                    && army.in_sight
                    && army.kind != KIND_SCOUTS
                    && army.kind != KIND_HEADQUARTERS
            })
            .map(estimated_size)
            .sum();
        bands + armies
    }

    /// **Whether a people is stronger**: [`Self::their_force`] above [`Self::total_capacity`]. A
    /// people with nothing in view shows no force and is never stronger — a seat does not give
    /// way to a people it cannot see.
    pub fn is_stronger(&self, view: &SeatView, people: u32) -> bool {
        self.their_force(view, people) > self.total_capacity(view)
    }

    /// **The band of `people` a warn-off is aimed at**: `named` when it is a visible band of that
    /// people the seat has met, else that people's nearest visible, met band to `from` (ties to the
    /// lower band id) — what the wire gives when it names no band (`0`).
    pub fn aimed_band<'v>(
        &self,
        view: &'v SeatView,
        people: u32,
        named: u64,
        from: Tile,
    ) -> Option<&'v PopulationCohortState> {
        let grid = view.grid();
        let visible = |cohort: &&PopulationCohortState| {
            cohort.faction == people
                && !cohort.is_expedition
                && cohort.size > 0
                && self.met(view, cohort)
        };
        view.snapshot
            .populations
            .iter()
            .filter(visible)
            .find(|cohort| cohort.band_id == named)
            .or_else(|| {
                view.snapshot
                    .populations
                    .iter()
                    .filter(visible)
                    .min_by_key(|cohort| (grid.distance(from, band_tile(cohort)), cohort.band_id))
            })
    }

    /// **Whether a band is a weaker target** for the seat: the army a fight with it wants fits
    /// what one own band can field, within reach ([`Self::best_from_own`]'s reading).
    pub fn is_weaker_target(&self, view: &SeatView, band: u64) -> bool {
        self.best_from_own(view, Some(band)).is_some()
    }

    /// Whether `unit` is a Squad that can be marched: at home, not a war party, holding at least
    /// `war_min_warriors_to_raid`.
    pub fn is_ready_squad(&self, unit: &UnitState) -> bool {
        is_sendable(unit)
            && unit.status == STATUS_HOME
            && unit.kind != KIND_WAR_PARTY
            && unit.warriors >= self.levers.min_warriors_to_raid
    }

    /// **The size of the war party a band raises for a fight wanting `wanted` warriors**:
    /// `min(wanted, warPartyMax, militia)`. Only a lone band (a tribe's band is levied, never raised
    /// from) holding at least `war_min_warriors_to_raid` of both can raise one; never above
    /// what the sim accepts (`warPartyMax`).
    pub fn war_party_size(&self, band: &PopulationCohortState, wanted: u32) -> Option<u32> {
        let min = self.levers.min_warriors_to_raid;
        (band.tribe_id == 0 && band.militia >= min && band.war_party_max >= min && wanted >= min)
            .then(|| wanted.min(band.war_party_max).min(band.militia))
    }

    /// **The best sighted army a force of `own` warriors standing at `from` may be sent at**:
    /// within `reach_tiles` and weaker by the odds (`enemy warriors x odds <= own warriors`). Gain
    /// is `enemy / own x odds` (`0..=1`, `1` at exactly the odds) discounted by distance as a
    /// band's is. Ties: nearer, then lower enemy unit id. Scouts are weighed only when
    /// `scouts_too`.
    pub fn best_army_for<'a>(
        &self,
        view: &'a SeatView,
        from: Tile,
        own: u32,
        odds: f32,
        scouts_too: bool,
    ) -> Option<(&'a SightedArmyState, f32, u32)> {
        let grid = view.grid();
        let reach = self.levers.reach_tiles;
        view.snapshot
            .sighted_armies
            .iter()
            .filter(|enemy| enemy.in_sight && estimated_size(enemy) > 0)
            .filter(|enemy| scouts_too || enemy.kind != KIND_SCOUTS)
            // A headquarters is left alone: its size is its own people, not the guard on it.
            .filter(|enemy| enemy.kind != KIND_HEADQUARTERS)
            .filter(|enemy| estimated_size(enemy) as f32 * odds <= own as f32)
            .filter_map(|enemy| {
                let distance = grid.distance(from, Tile::new(enemy.x, enemy.y));
                if distance > reach {
                    return None;
                }
                let nearness = 1.0 - distance as f32 / (reach as f32 + 1.0);
                let gain = estimated_size(enemy) as f32 * odds / own as f32 * nearness;
                Some((enemy, gain, distance))
            })
            .min_by(|a, b| {
                b.1.total_cmp(&a.1)
                    .then(a.2.cmp(&b.2))
                    .then(a.0.unit.cmp(&b.0.unit))
            })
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

    /// **Stronger** is `their_force > our_force`: their bands' warriors (`ceil(size / people per
    /// warrior)` each) plus their armies in sight (not scouts), against what our bands field. Equal
    /// is not stronger, and a people with nothing in view never is.
    #[test]
    fn a_people_is_stronger_only_when_its_visible_force_exceeds_what_we_field() {
        let t = targeting();
        let per = t.levers.people_per_warrior as u32;
        // Our band fields CAPACITY (10); a rival band of 10 warriors' worth of people is equal.
        let mut v = view(CAPACITY * per, 3, CAPACITY);
        assert_eq!(t.their_force(&v, RIVAL), CAPACITY);
        assert!(!t.is_stronger(&v, RIVAL), "equal is not stronger");
        v.snapshot.populations[1].size += 1;
        assert_eq!(
            t.their_force(&v, RIVAL),
            CAPACITY + 1,
            "ceil: one more person, one more"
        );
        assert!(t.is_stronger(&v, RIVAL));
        // An army in sight adds its estimated size; scouts and a stale sighting do not.
        let mut armed = view(per, 3, CAPACITY);
        let sighting = |unit: u64, kind: &str, in_sight: bool| sim_runtime::SightedArmyState {
            unit,
            faction: RIVAL,
            in_sight,
            kind: kind.to_owned(),
            size_low: 8,
            size_high: 10,
            ..Default::default()
        };
        armed.snapshot.sighted_armies = vec![
            sighting(1, "army", true),
            sighting(2, KIND_SCOUTS, true),
            sighting(3, "army", false),
            sighting(4, KIND_HEADQUARTERS, true),
        ];
        assert_eq!(
            t.their_force(&armed, RIVAL),
            1 + 9,
            "one band warrior and one army of 9; a headquarters is no army"
        );
        assert!(!t.is_stronger(&armed, RIVAL), "10 is not over 10");
        armed.snapshot.sighted_armies[0].size_high = 12;
        assert!(
            t.is_stronger(&armed, RIVAL),
            "a 10-warrior army and a band's one"
        );
        // Nothing in view: never stronger, however big we fear them to be.
        let mut unseen = view(CAPACITY * per * 10, 3, 0);
        unseen.snapshot.populations.remove(1);
        assert_eq!(t.their_force(&unseen, RIVAL), 0);
        assert!(!t.is_stronger(&unseen, RIVAL));
        // An expedition is no band of theirs.
        let mut party = view(CAPACITY * per * 10, 3, CAPACITY);
        party.snapshot.populations[1].is_expedition = true;
        assert!(!t.is_stronger(&party, RIVAL));
    }

    /// **A friend** has our goodwill at or above `treaty_goodwill`.
    #[test]
    fn a_friend_is_at_the_treaty_goodwill_or_over() {
        let with = |total: f32| {
            let mut v = view(20, 3, CAPACITY);
            v.snapshot.own_goodwill = vec![sim_runtime::GoodwillState {
                other_faction: RIVAL,
                total,
                ..Default::default()
            }];
            v
        };
        assert!(is_friend(&with(0.2), RIVAL, 0.2));
        assert!(!is_friend(&with(0.19), RIVAL, 0.2));
        assert!(!is_friend(&with(0.9), RIVAL + 1, 0.2), "no opinion reads 0");
    }

    /// **The band a warn-off is aimed at**: the wire's named band when it is visible and met, else
    /// that people's nearest visible, met band; none when none is met.
    #[test]
    fn a_warn_off_is_aimed_at_the_named_band_else_the_nearest_met_one() {
        let t = targeting();
        let mut v = view(20, 6, CAPACITY);
        v.snapshot.populations.push(PopulationCohortState {
            band_id: RIVAL_BAND + 1,
            faction: RIVAL,
            current_x: 2,
            size: 20,
            ..Default::default()
        });
        let from = Tile::new(0, 0);
        let aimed =
            |v: &SeatView, named: u64| t.aimed_band(v, RIVAL, named, from).map(|b| b.band_id);
        assert_eq!(aimed(&v, RIVAL_BAND), Some(RIVAL_BAND), "the named band");
        assert_eq!(
            aimed(&v, 0),
            Some(RIVAL_BAND + 1),
            "no band named: the nearest"
        );
        assert_eq!(
            aimed(&v, 999),
            Some(RIVAL_BAND + 1),
            "an unknown band: the nearest"
        );
        assert_eq!(
            t.aimed_band(&v, RIVAL + 1, 0, from).map(|b| b.band_id),
            None,
            "nobody of that people in view"
        );
        v.snapshot.visibility_raster.samples.fill(0);
        assert_eq!(aimed(&v, 0), None, "none met");
    }

    /// **A march at a source is no march on the band it names**: a unit away with a source is never
    /// "away on" that band.
    #[test]
    fn a_unit_marching_at_a_source_is_not_away_on_a_band() {
        let mut v = view(20, 3, CAPACITY);
        let mut unit = sim_runtime::UnitState {
            id: 1,
            kind: "squad".to_owned(),
            home_band: OWN_BAND,
            has_home_band: true,
            warriors: 8,
            status: "marching".to_owned(),
            target_band: RIVAL_BAND,
            ..Default::default()
        };
        v.snapshot.army = vec![unit.clone()];
        assert!(
            any_unit_away_on(&v, RIVAL_BAND),
            "liveness: a march on the band"
        );
        assert!(marches_on_band(&unit));
        unit.target_source = sim_runtime::WarnSourceState {
            kind: sim_runtime::WARN_SOURCE_TILE,
            x: 3,
            y: 0,
            herd_id: String::new(),
        };
        v.snapshot.army = vec![unit.clone()];
        assert!(!any_unit_away_on(&v, RIVAL_BAND));
        assert!(!marches_on_band(&unit));
        assert!(any_unit_away(&v), "it is still away");
    }

    /// **A war party is the lone band's**: `min(wanted, warPartyMax, militia)`, only from a band in no
    /// tribe holding the minimum of both.
    #[test]
    fn a_war_party_is_sized_by_the_wanted_the_cap_and_the_militia() {
        let t = targeting();
        let min = t.levers.min_warriors_to_raid;
        let band = |tribe: u64, max: u32, militia: u32| PopulationCohortState {
            tribe_id: tribe,
            war_party_max: max,
            militia,
            ..Default::default()
        };
        assert_eq!(t.war_party_size(&band(0, 10, 10), 6), Some(6));
        assert_eq!(
            t.war_party_size(&band(0, 5, 10), 6),
            Some(5),
            "capped by warPartyMax"
        );
        assert_eq!(
            t.war_party_size(&band(0, 10, 5), 6),
            Some(5),
            "capped by the militia"
        );
        assert_eq!(
            t.war_party_size(&band(0, 10, min - 1), 6),
            None,
            "militia under the floor"
        );
        assert_eq!(
            t.war_party_size(&band(0, min - 1, 10), 6),
            None,
            "cap under the floor"
        );
        assert_eq!(
            t.war_party_size(&band(1, 10, 10), 6),
            None,
            "a tribe's band is levied"
        );
    }
}
