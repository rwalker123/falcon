//! ⛔ **ONE BAND OF A PEOPLE PER TAKE SOURCE, AND THE NEAREST BAND WINS IT.**
//!
//! Within one people a forage patch, a herd or a deposit working is worked by ONE band. The labor
//! pass settles bands in `BandId` order and every take draws the source down at that band's own
//! floor, so two bands of one people on one source meant the lower-numbered band took its share and
//! the other brought home nothing. Across peoples nothing changes: bands of different peoples on one
//! source are still settled in `BandId` order.
//!
//! **Which band holds a source the chiefs could both list is the one nearest to it** (wrap-aware hex
//! distance from the band's camp to the source's tile, [`crate::grid_utils::hex_distance_wrapped`], the
//! distance the levy and the road carrier read; ties to the lowest `BandId`). A chief-listed row is
//! displaced only by a nearer band's chief-listed row; a nearer band that does not list the source leaves
//! it to the next, so land nobody nearer works is never locked out. The player's rows, a row with a build
//! or a party on it, and an improved source (a tended patch, a Field, a pen) keep the first-holder rule.
//!
//! This module is the one seam that answers *which bands of a faction hold a row on this source, and
//! is each row the chief's (listed under an order) or the player's*:
//!
//! - [`SourceHolders`] is every band's holdings, keyed by [`crate::keep_on_hand::source_key`]
//!   (`f:x,y`, `h:herd`, `d:material:x,y`). The labor pass builds it from every band's allocation
//!   before the per-band loop and refreshes a band's entries after that band's managing passes; the
//!   command path builds it from the world ([`SourceHolders::from_world`]).
//! - [`OtherBands`] is that map as one band sees it: the OTHER bands of its people only.
//!
//! **A promised source is held too** (`docs/plan_warn_off.md`; `.claude/rules/core_sim/warn-off.md`):
//! [`SourceHolders::with_promises`] loads the people's `LeavePromises`, and
//! [`OtherBands::promised`] makes [`OtherBands::blocks_candidate`] and
//! [`OtherBands::outranks_my_listed_row`] answer true for it, so a chief neither lists a source his
//! people promised to leave nor keeps a listed row on one. This is the one seam the automatic paths use.
//!
//! Who reads it: `food_orders::manage_food_orders` and `keep_on_hand::manage_dig_rows` (a chief never
//! lists a source another band of his people holds, and retires a duplicate row he loses),
//! `assign_labor` and the staffing preview ([`other_band_working`]), and the AI seat's source picks.
//!
//! Scope: [`LaborTarget::Forage`], [`LaborTarget::Hunt`] and [`LaborTarget::Extract`]. A tile
//! improvement, a band improvement, Roadwork, Scout and Warrior are not take sources: several bands
//! may build one tile improvement together.

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::{Resource, World};

use bevy::prelude::UVec2;

use crate::components::{BandId, LaborAllocation, LaborTarget, PopulationCohort};
use crate::grid_utils::hex_distance_wrapped;
use crate::keep_on_hand::source_key;
use crate::orders::FactionId;
use crate::warn_off::{LeavePromises, SourceRef};

/// **THE KEY OF A TAKE SOURCE ROW**, `None` for any other target.
pub fn take_source_key(target: &LaborTarget) -> Option<String> {
    match target {
        LaborTarget::Forage { .. } | LaborTarget::Hunt { .. } | LaborTarget::Extract { .. } => {
            source_key(target)
        }
        _ => None,
    }
}

/// **THE SOURCES A SCENARIO FILE'S LABOR ROWS NAME, while the loader replays them**: source key to the
/// band (and its people) whose row it is. Present only inside `scenario::finish_scenario`, from the
/// leaders' appointment to the end of the labor replay. A chief's managing pass reads it through
/// [`SourceHolders::with_reservations`] and treats a source reserved by a different band as held, so
/// a chief appointed early never lists what a later band's own file row is about to hold. Explicit
/// rows and `assign_labor`'s own refusal ([`other_band_working`]) never read it.
#[derive(Resource, Debug, Clone, Default)]
pub struct ScenarioLaborReservations {
    by_key: BTreeMap<String, (BandId, FactionId)>,
}

impl ScenarioLaborReservations {
    /// Reserve `key` for `band` of `faction`; the first band to name a source keeps it.
    pub fn reserve(&mut self, key: String, band: BandId, faction: FactionId) {
        self.by_key.entry(key).or_insert((band, faction));
    }

    /// Whether anything is reserved.
    pub fn is_empty(&self) -> bool {
        self.by_key.is_empty()
    }
}

/// One band's row on a source.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Holder {
    pub band: BandId,
    pub faction: FactionId,
    /// Whether the row is listed under a chief's order (`order_rows`); `false` is the player's.
    pub listed: bool,
    /// Whether the row cannot be displaced by a nearer band: a build is declared on its source or its
    /// party is out.
    pub protected: bool,
}

/// **EVERY BAND'S HOLDINGS ON THE TAKE SOURCES**, keyed by source key.
#[derive(Debug, Clone, Default)]
pub struct SourceHolders {
    by_key: BTreeMap<String, Vec<Holder>>,
    /// Each band's camp, for the nearest-band rule.
    camps: BTreeMap<BandId, UVec2>,
    /// The sources each people promised to leave (`LeavePromises`): off limits to every automatic
    /// path of that people, and no source a chief may list or keep a row on.
    promised: BTreeSet<(FactionId, SourceRef)>,
    /// The grid width and whether it wraps: what the distance reads.
    geometry: (u32, bool),
}

impl SourceHolders {
    /// These holdings plus the sources each people has promised to leave. A promise stays with the
    /// people that made it, so a band that changes people is judged by its new people's promises.
    pub fn with_promises(mut self, promises: &LeavePromises) -> Self {
        self.promised = promises
            .iter()
            .map(|(promiser, _, source, _)| (promiser, source.clone()))
            .collect();
        self
    }

    /// These holdings plus the sources soldiers hold against each people
    /// ([`crate::warn_soldiers::held_sources`]): off limits to every automatic path exactly as a
    /// promised one is, through the same set - there is no second seam. The hold lifts with the unit.
    pub fn with_held(mut self, oob: Option<&crate::army::OrderOfBattle>) -> Self {
        if let Some(oob) = oob {
            self.promised.extend(
                crate::warn_soldiers::held_sources(oob)
                    .into_iter()
                    .map(|held| (held.against, held.source)),
            );
        }
        self
    }

    /// The holdings of `bands` (a band with no durable id holds nothing here).
    pub fn from_bands<'a>(
        bands: impl IntoIterator<
            Item = (
                Option<BandId>,
                FactionId,
                &'a LaborAllocation,
                Option<UVec2>,
            ),
        >,
        geometry: (u32, bool),
    ) -> Self {
        let mut holders = Self {
            geometry,
            ..Self::default()
        };
        for (band, faction, allocation, camp) in bands {
            if let (Some(band), Some(camp)) = (band, camp) {
                holders.camps.insert(band, camp);
            }
            holders.set_band(band, faction, allocation);
        }
        holders
    }

    /// The holdings of every band in the world.
    pub fn from_world(world: &World) -> Self {
        Self::from_world_over(world, &BTreeMap::new())
    }

    /// [`Self::from_world`] with the allocations in `over` standing in for the ones the world holds.
    pub fn from_world_over(
        world: &World,
        over: &BTreeMap<bevy::prelude::Entity, LaborAllocation>,
    ) -> Self {
        let promises = world
            .get_resource::<LeavePromises>()
            .cloned()
            .unwrap_or_default();
        let width = world
            .get_resource::<crate::resources::TileRegistry>()
            .map_or(0, |registry| registry.width);
        let wrap = world
            .get_resource::<crate::resources::SimulationConfig>()
            .is_some_and(|config| config.map_topology.wrap_horizontal);
        Self::from_bands(
            world.iter_entities().filter_map(|entity| {
                let cohort = entity.get::<PopulationCohort>()?;
                let allocation = over
                    .get(&entity.id())
                    .or_else(|| entity.get::<LaborAllocation>())?;
                let camp = world
                    .get::<crate::components::Tile>(cohort.current_tile)
                    .map(|tile| tile.position);
                Some((
                    entity.get::<BandId>().copied(),
                    cohort.faction,
                    allocation,
                    camp,
                ))
            }),
            (width, wrap),
        )
        .with_promises(&promises)
        .with_held(world.get_resource::<crate::army::OrderOfBattle>())
    }

    /// These holdings plus the sources a scenario load has reserved (a reservation is a player row of
    /// the reserving band). The world's own holdings are unchanged where no reservation is present.
    pub fn with_reservations(mut self, world: &World) -> Self {
        if let Some(reserved) = world.get_resource::<ScenarioLaborReservations>() {
            for (key, (band, faction)) in &reserved.by_key {
                self.by_key.entry(key.clone()).or_default().push(Holder {
                    band: *band,
                    faction: *faction,
                    listed: false,
                    protected: true,
                });
            }
        }
        self
    }

    /// Replace `band`'s entries with what `allocation` holds now.
    pub fn set_band(
        &mut self,
        band: Option<BandId>,
        faction: FactionId,
        allocation: &LaborAllocation,
    ) {
        let Some(band) = band else {
            return;
        };
        for rows in self.by_key.values_mut() {
            rows.retain(|holder| holder.band != band);
        }
        self.by_key.retain(|_, rows| !rows.is_empty());
        for row in &allocation.assignments {
            let Some(key) = take_source_key(&row.target) else {
                continue;
            };
            let listed = allocation.order_rows.contains_key(&key);
            let protected = row.party.is_some()
                || allocation.builds.iter().any(|build| {
                    matches!((&build.source, &row.target),
                        (crate::components::BuildSource::Patch(at), LaborTarget::Forage { tile, .. }) if at == tile)
                        || matches!((&build.source, &row.target),
                            (crate::components::BuildSource::Herd(id), LaborTarget::Hunt { fauna_id, .. }) if id == fauna_id)
                });
            self.by_key.entry(key).or_default().push(Holder {
                band,
                faction,
                listed,
                protected,
            });
        }
    }

    /// The other bands of `faction` as `band` sees them.
    pub fn for_band(&self, band: Option<BandId>, faction: FactionId) -> OtherBands {
        let held = self
            .by_key
            .iter()
            .filter_map(|(key, rows)| {
                let others: Vec<(BandId, bool, bool)> = rows
                    .iter()
                    .filter(|holder| holder.faction == faction && Some(holder.band) != band)
                    .map(|holder| (holder.band, holder.listed, holder.protected))
                    .collect();
                (!others.is_empty()).then(|| (key.clone(), others))
            })
            .collect();
        let promised = self
            .promised
            .iter()
            .filter(|(promiser, _)| *promiser == faction)
            .map(|(_, source)| source.clone())
            .collect();
        OtherBands {
            me: band,
            held,
            promised,
            camps: self.camps.clone(),
            geometry: self.geometry,
        }
    }
}

/// **THE OTHER BANDS OF ONE BAND'S PEOPLE, and the rows they hold on each take source.**
#[derive(Debug, Clone, Default)]
pub struct OtherBands {
    me: Option<BandId>,
    /// Per key: `(band, listed, protected)` of every other band's row.
    held: BTreeMap<String, Vec<(BandId, bool, bool)>>,
    /// The sources this band's people promised to leave.
    promised: BTreeSet<SourceRef>,
    camps: BTreeMap<BandId, UVec2>,
    geometry: (u32, bool),
}

impl OtherBands {
    /// No other band holds anything (a fixture, or a band alone of its people).
    pub fn none() -> Self {
        Self::default()
    }

    /// **Has this band's people promised to leave the source `key` names?** No automatic path opens,
    /// staffs, lists or keeps a row on such a source; a player's own order is never asked.
    pub fn promised(&self, key: &str) -> bool {
        !self.promised.is_empty()
            && SourceRef::of_key(key).is_some_and(|source| self.promised.contains(&source))
    }

    /// Whether any other band of the people holds a row on `key`.
    pub fn holds(&self, key: &str) -> bool {
        self.held.contains_key(key)
    }

    /// The lowest-numbered other band holding a row on `key`.
    pub fn first_holder(&self, key: &str) -> Option<BandId> {
        self.held
            .get(key)?
            .iter()
            .map(|(band, _, _)| *band)
            .min_by_key(|band| band.0)
    }

    /// **IS `other` AHEAD OF THIS BAND FOR THE SOURCE AT `tile`?** Strictly nearer by camp distance, ties to
    /// the lower `BandId`; where a camp is unknown the `BandId` alone decides (the rule this one replaced).
    fn ahead_of_me(&self, other: BandId, tile: UVec2) -> bool {
        let me = self.me.map_or(u64::MAX, |band| band.0);
        let distance = |band: Option<BandId>| {
            let camp = self.camps.get(&band?)?;
            Some(hex_distance_wrapped(
                *camp,
                tile,
                self.geometry.0,
                self.geometry.1,
            ))
        };
        match (distance(Some(other)), distance(self.me)) {
            (Some(theirs), Some(mine)) => (theirs, other.0) < (mine, me),
            _ => other.0 < me,
        }
    }

    /// **THE OTHER BANDS' CHIEF ROWS ON `key` THAT THIS BAND, BEING NEARER, TAKES THE SOURCE FROM**: listed,
    /// unprotected rows of bands this one is ahead of. A band the labor pass has already settled this turn
    /// cannot retire such a row itself, so the pass retires it once every band has run.
    pub fn trailing_holders(&self, key: &str, tile: UVec2) -> Vec<BandId> {
        self.held.get(key).map_or_else(Vec::new, |rows| {
            rows.iter()
                .filter(|(band, listed, protected)| {
                    *listed && !*protected && !self.ahead_of_me(*band, tile)
                })
                .map(|(band, _, _)| *band)
                .collect()
        })
    }

    /// **DOES ANOTHER BAND'S ROW TAKE THE SOURCE AT `tile` FROM THIS BAND'S CHIEF-LISTED ROW?** True when
    /// that row is the player's or protected (a build or a party on it), or is chief-listed and its band
    /// is ahead of this one (nearer, ties to the lower `BandId`). An `improved` source keeps the first-
    /// holder rule: the lower `BandId` wins between chief rows, as before.
    pub fn outranks_my_listed_row(&self, key: &str, tile: UVec2, improved: bool) -> bool {
        // A promised source is nobody's to hold: a chief row that stands on one is retired.
        if self.promised(key) {
            return true;
        }
        let me = self.me.map_or(u64::MAX, |band| band.0);
        self.held.get(key).is_some_and(|rows| {
            rows.iter().any(|(band, listed, protected)| {
                !listed
                    || *protected
                    || if improved {
                        band.0 < me
                    } else {
                        self.ahead_of_me(*band, tile)
                    }
            })
        })
    }

    /// **IS `key` (at `tile`) OFF LIMITS TO THIS BAND'S CHIEF AS A CANDIDATE?** A source the band holds
    /// no row on is off limits when another band's row there is the player's, is protected, or is a chief
    /// row of a band AHEAD of this one; a farther band's chief row does not block it (this band is the
    /// nearer and may take it, and that band's row retires). On an `improved` source any other holder
    /// blocks. A chief-listed row the band already holds is off limits only when it loses the duplicate
    /// ([`Self::outranks_my_listed_row`]).
    pub fn blocks_candidate(
        &self,
        key: &str,
        tile: UVec2,
        mine_listed: bool,
        improved: bool,
    ) -> bool {
        if self.promised(key) {
            return true;
        }
        if mine_listed {
            return self.outranks_my_listed_row(key, tile, improved);
        }
        self.held.get(key).is_some_and(|rows| {
            rows.iter().any(|(band, listed, protected)| {
                !listed || *protected || improved || self.ahead_of_me(*band, tile)
            })
        })
    }
}

/// **THE OTHER BAND OF `band`'S PEOPLE THAT WORKS `target`, WHEN `band` HAS NO ROW THERE**: the
/// refusal `assign_labor` and the staffing preview give a new row on a source another band of the
/// same people already holds. `None` for a source `band` already holds a row on (editing it is never
/// refused), for a target that is no take source, and where no other band of the people holds one.
pub fn other_band_working(
    world: &World,
    band: bevy::prelude::Entity,
    target: &LaborTarget,
) -> Option<BandId> {
    let key = take_source_key(target)?;
    let allocation = world.get::<LaborAllocation>(band)?;
    if allocation
        .assignments
        .iter()
        .any(|row| row.target.same_source(target))
    {
        return None;
    }
    let faction = world.get::<PopulationCohort>(band)?.faction;
    SourceHolders::from_world(world)
        .for_band(world.get::<BandId>(band).copied(), faction)
        .first_holder(&key)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::components::{LaborTarget, TakeSelection};

    const FACTION: FactionId = FactionId(0);
    const GRID_WIDTH: u32 = 80;
    /// The source every case is about, and the two camps: `NEAR` a few tiles from it, `FAR` many.
    const SOURCE: UVec2 = UVec2::new(10, 10);
    const NEAR_CAMP: UVec2 = UVec2::new(10, 12);
    const FAR_CAMP: UVec2 = UVec2::new(10, 30);

    fn key() -> String {
        crate::keep_on_hand::source_key(&target()).expect("a forage key")
    }

    fn target() -> LaborTarget {
        LaborTarget::Forage {
            tile: SOURCE,
            floor: 0.5,
            species: None,
            take_species: TakeSelection::EVERYTHING,
        }
    }

    /// An allocation holding a row on the source: the chief's (listed) or the player's.
    fn holding(listed: bool) -> LaborAllocation {
        let mut allocation = LaborAllocation::default();
        allocation.set_staffed_row(target(), None, None);
        if listed {
            allocation.order_rows.insert(key(), "food".to_string());
        }
        allocation
    }

    /// The near band is `near_id`, the far one `far_id`; each holds what is given (`None` holds nothing).
    fn view(
        near_id: u64,
        far_id: u64,
        near_holds: Option<bool>,
        far_holds: Option<bool>,
    ) -> (OtherBands, OtherBands) {
        let empty = LaborAllocation::default();
        let near = near_holds.map(holding);
        let far = far_holds.map(holding);
        let holders = SourceHolders::from_bands(
            [
                (
                    Some(BandId(near_id)),
                    FACTION,
                    near.as_ref().unwrap_or(&empty),
                    Some(NEAR_CAMP),
                ),
                (
                    Some(BandId(far_id)),
                    FACTION,
                    far.as_ref().unwrap_or(&empty),
                    Some(FAR_CAMP),
                ),
            ],
            (GRID_WIDTH, true),
        );
        (
            holders.for_band(Some(BandId(near_id)), FACTION),
            holders.for_band(Some(BandId(far_id)), FACTION),
        )
    }

    /// **THE NEAREST BAND WINS, WHATEVER THE BAND IDS (so whatever the processing order)**: the farther
    /// band's chief row does not block the nearer one, and retires once the nearer one lists it.
    #[test]
    fn the_nearer_band_takes_the_source_whatever_the_band_numbers() {
        for (near_id, far_id) in [(2, 1), (1, 2)] {
            // The far band holds it as a chief row; the near band is not blocked and may list it.
            let (near, far) = view(near_id, far_id, None, Some(true));
            assert!(
                !near.blocks_candidate(&key(), SOURCE, false, false),
                "near {near_id} / far {far_id}: the nearer band may take it"
            );
            // Once the near band lists it, the far band's row loses the duplicate.
            let (near, far_after) = view(near_id, far_id, Some(true), Some(true));
            assert!(far_after.outranks_my_listed_row(&key(), SOURCE, false));
            assert!(!near.outranks_my_listed_row(&key(), SOURCE, false));
            // And the far band's candidacy is blocked while the near band holds it.
            let (_, far_blocked) = view(near_id, far_id, Some(true), None);
            assert!(far_blocked.blocks_candidate(&key(), SOURCE, false, false));
            let _ = far;
        }
    }

    /// **A NEARER BAND THAT DOES NOT LIST THE SOURCE LEAVES IT TO THE NEXT**: land nobody nearer works is
    /// never locked out, and the farther band keeps its row.
    #[test]
    fn a_nearer_band_that_does_not_list_it_leaves_it_to_the_next() {
        let (_, far) = view(5, 1, None, None);
        assert!(!far.blocks_candidate(&key(), SOURCE, false, false));
        let (_, far) = view(5, 1, None, Some(true));
        assert!(!far.outranks_my_listed_row(&key(), SOURCE, false));
    }

    /// **WHAT THE RULE LEAVES ALONE**: a player's row holds the source against everyone, and an improved
    /// source keeps the first-holder rule.
    #[test]
    fn the_players_rows_and_improvements_keep_the_first_holder_rule() {
        // The far band holds it as the player's row: the near band is blocked.
        let (near, _) = view(5, 1, None, Some(false));
        assert!(near.blocks_candidate(&key(), SOURCE, false, false));
        // An improved source: any other holder blocks, near or not.
        let (near, _) = view(5, 1, None, Some(true));
        assert!(near.blocks_candidate(&key(), SOURCE, false, true));
        // Improved, the far band's chief row loses only to a LOWER band number.
        let (_, far) = view(5, 1, Some(true), Some(true));
        assert!(!far.outranks_my_listed_row(&key(), SOURCE, true));
        let (_, far) = view(0, 1, Some(true), Some(true));
        assert!(far.outranks_my_listed_row(&key(), SOURCE, true));
    }
}
