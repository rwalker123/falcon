//! **A settlement is derived, never founded** (#176): a tribe, or a lone band in none.
//!
//! Each turn [`advance_settlements`] reads every resident band, groups them into settlements (a
//! [`crate::tribe::Tribe`]'s members are one settlement; a band in no tribe is a settlement of its
//! own) and resolves each one's stage through [`crate::settlement_stage_config::resolve_settlement_stage`] over four inputs: the
//! people summed over the members, the highest fixed-store rung any member's owned store holds, the
//! food in the members' larders and owned stores, and the belief on the settlement's anchor tile.
//! The result is parked in [`SettlementStages`] (checkpoint state), which is what the wire, the
//! leaderless band's chief credit and the tribe closeness input read. A settlement that newly
//! reaches an `announce` stage (the shipped city row) is told once on the command feed; the stored
//! stage is the edge gate.
//!
//! Schedule: after `advance_tribes`, so a tribe formed or changed this turn is read as it stands.
//! The readers that run earlier in the turn (`advance_leadership`, `advance_tribes`' settlement
//! pull) see the previous turn's stages.

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use crate::{
    belief::BeliefRegistry,
    city::{self, CityBandParts, CityRegistry, LinkWorld},
    components::{BandId, PopulationCohort, ResidentBand, Tile, FOOD},
    demographics_config::{DemographicsConfigHandle, KeepingConfig},
    intensification::{LadderConfig, LadderConfigHandle},
    ladder_ids::RungId,
    orders::FactionId,
    resources::{CommandEventEntry, CommandEventKind, CommandEventLog, SimulationTick},
    settlement_stage_config::{
        stage_index, SettlementStageConfig, SettlementStageConfigHandle, SettlementStageInputs,
    },
    systems::band_label,
    tile_improvement::{TileImprovementKey, TileImprovementRegistry},
    tribe::{Tribe, TribeId, TribeRegistry},
};

/// **A group of bands that meets the city row and no city stands on yet** (`crate::city` founds it).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CityCandidate {
    /// The tribe the group belongs to; `None` for a lone chiefed band.
    pub tribe: Option<TribeId>,
    pub members: BTreeSet<BandId>,
}

/// **A settlement's progress toward the stage AFTER the one it is at**, read through the same
/// inputs the stage resolution reads ([`inputs_over`]). Parked in [`SettlementStages`] by
/// [`advance_settlements`], so a restored world publishes it before any turn runs.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct StageProgress {
    /// The next stage, an index into the stage config.
    pub stage: u32,
    /// People over the members, the stage's `min_size`, and the people of the largest linked group
    /// (the city row's count; every other row reads `people`).
    pub people: u32,
    pub people_need: u32,
    pub people_linked: u32,
    /// The store rung the stage asks, if any, and the highest store rung the settlement holds.
    pub store_need: Option<RungId>,
    pub store_have: Option<RungId>,
    pub store_met: bool,
    /// While the store is not met: the best build fraction among the members' builds toward it.
    pub store_build_fraction: f32,
    pub food: f32,
    pub food_need: f32,
    pub belief: f32,
    pub belief_need: f32,
}

/// **Every settlement's stage this turn**, as an index into `settlement_stage_config.json`'s
/// ordered `stages`. Checkpoint state: the stored value is the edge gate of the stage-reached event
/// and what the wire publishes right after a load.
#[derive(Resource, Default, Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SettlementStages {
    /// Each resident band's OWN stage, read over that band alone. This is what a band in no tribe
    /// is, what chief credit reads, and what a tribe member's row publishes as its own.
    bands: BTreeMap<BandId, u32>,
    /// Each tribe's stage, read over all its members.
    tribes: BTreeMap<TribeId, u32>,
    /// The groups that meet the city row this turn with no city standing on them: for a tribe the
    /// largest linked group of its members, for a lone chiefed band itself. Ascending by tribe.
    pub city_candidates: Vec<CityCandidate>,
    /// Each formed tribe's progress toward its next stage; absent at the top row and for a tribe
    /// with a city standing.
    progress_tribes: BTreeMap<TribeId, StageProgress>,
    /// Each lone band's (in no tribe, not a ward) progress toward its next stage.
    progress_bands: BTreeMap<BandId, StageProgress>,
}

impl SettlementStages {
    /// The stage index of `band` read over itself, if it was resident when last resolved.
    pub fn of_band(&self, band: BandId) -> Option<usize> {
        self.bands.get(&band).map(|index| *index as usize)
    }

    /// The progress toward the next stage of the settlement `band` wears the stage of: its tribe's if
    /// it is in one (`tribe`), else its own as a lone band.
    pub fn progress_of(&self, band: BandId, tribe: Option<TribeId>) -> Option<&StageProgress> {
        match tribe {
            Some(tribe) => self.progress_tribes.get(&tribe),
            None => self.progress_bands.get(&band),
        }
    }

    /// The stage index of `tribe`, if it existed when last resolved.
    pub fn of_tribe(&self, tribe: TribeId) -> Option<usize> {
        self.tribes.get(&tribe).map(|index| *index as usize)
    }
}

/// What the system reads of one resident band.
pub(crate) struct BandReading {
    faction: FactionId,
    size: u32,
    /// The larder's food.
    larder: f32,
    anchor: Option<UVec2>,
    /// Food in the band's owned fixed stores.
    stored: f32,
    /// The highest fixed-store rung any of the band's owned stores holds.
    store: Option<RungId>,
}

/// **WHICH MEMBER BAND A TRIBE'S STORE COUNTS FOR** (#1077 stage 2): a store the tribe owns is no
/// band's second larder, but a granary a tribe built at a member's camp must still let that
/// settlement become a city. It counts for the ONE member band whose camp is nearest to it within
/// `reach_tiles` (ties: the lower band id). A band-owned store is never in the map.
pub(crate) type TribeStoreCredit = BTreeMap<TileImprovementKey, BandId>;

pub(crate) fn tribe_store_credit(
    improvements: Option<&TileImprovementRegistry>,
    tribes: &TribeRegistry,
    camps: &BTreeMap<BandId, UVec2>,
    reach_tiles: u32,
    width: u32,
    wrap: bool,
) -> TribeStoreCredit {
    let mut credit = TribeStoreCredit::new();
    for improvement in improvements
        .into_iter()
        .flat_map(|registry| registry.iter())
    {
        let Some(tribe) = improvement.owner_tribe().and_then(|id| tribes.get(id)) else {
            continue;
        };
        let nearest = tribe
            .members
            .iter()
            .filter_map(|band| {
                let camp = camps.get(band)?;
                let distance =
                    crate::grid_utils::hex_distance_wrapped(*camp, improvement.tile, width, wrap);
                (distance <= reach_tiles).then_some((distance, *band))
            })
            .min();
        if let Some((_, band)) = nearest {
            credit.insert(
                (improvement.tile.y, improvement.tile.x, improvement.branch),
                band,
            );
        }
    }
    credit
}

/// What the three settlement readers need beyond their own parameters to credit a tribe's stores:
/// the tribes, the supply reach and the grid, and each band's camp tile.
#[derive(bevy::ecs::system::SystemParam)]
pub struct StoreCreditWorld<'w, 's> {
    pub tribes: Res<'w, TribeRegistry>,
    supply: Res<'w, crate::supply_network_config::SupplyNetworkConfigHandle>,
    tile_registry: Res<'w, crate::resources::TileRegistry>,
    sim_config: Res<'w, crate::resources::SimulationConfig>,
    tiles: Query<'w, 's, &'static Tile>,
}

impl StoreCreditWorld<'_, '_> {
    /// The credit map over `bands` (their `current_tile` read through the tile query).
    pub(crate) fn credit<'a>(
        &self,
        improvements: Option<&TileImprovementRegistry>,
        bands: impl Iterator<Item = (&'a BandId, &'a PopulationCohort)>,
    ) -> TribeStoreCredit {
        let camps: BTreeMap<BandId, UVec2> = bands
            .filter_map(|(band, cohort)| {
                Some((*band, self.tiles.get(cohort.current_tile).ok()?.position))
            })
            .collect();
        tribe_store_credit(
            improvements,
            &self.tribes,
            &camps,
            self.supply.get().reach_tiles,
            self.tile_registry.width,
            self.sim_config.map_topology.wrap_horizontal,
        )
    }
}

/// The higher of two store rungs by the ladder's own `order`.
fn higher_store(ladder: &LadderConfig, a: Option<RungId>, b: Option<RungId>) -> Option<RungId> {
    let order = |rung: RungId| ladder.rung_by_id(rung).map_or(0, |def| def.order);
    match (a, b) {
        (Some(a), Some(b)) => Some(if order(b) > order(a) { b } else { a }),
        (a, None) => a,
        (None, b) => b,
    }
}

/// **One settlement's inputs**: the people and food summed over `members`, the highest store rung
/// among them, and the belief on the first member anchor (a tribe's members share one; a lone
/// band reads its own).
fn settlement_inputs(
    members: &[&BandReading],
    belief: &BeliefRegistry,
    ladder: &LadderConfig,
) -> SettlementStageInputs {
    let mut inputs = SettlementStageInputs::default();
    for member in members {
        inputs.size += member.size;
        inputs.food += member.larder + member.stored;
        inputs.store = higher_store(ladder, inputs.store, member.store);
    }
    inputs.belief = members
        .iter()
        .find_map(|member| member.anchor)
        .map_or(0.0, |anchor| belief.get(anchor));
    inputs
}

/// **The inputs over the bands `members` name**, among the readings.
pub(crate) fn inputs_over(
    members: impl IntoIterator<Item = BandId>,
    readings: &BTreeMap<BandId, BandReading>,
    belief: &BeliefRegistry,
    ladder: &LadderConfig,
) -> SettlementStageInputs {
    let readings: Vec<&BandReading> = members
        .into_iter()
        .filter_map(|band| readings.get(&band))
        .collect();
    settlement_inputs(&readings, belief, ladder)
}

/// **Progress toward the stage after `current`** over `members`, or `None` at the top row.
/// `linked` is the largest linked group of `members`. The city row is evaluated per linked group
/// (`advance_settlements`), so for it the store, food and belief are read over `linked` - the group
/// whose people `people_linked` counts - while `people` stays the whole tribe's.
#[allow(clippy::too_many_arguments)]
fn progress_toward(
    current: u32,
    members: &BTreeSet<BandId>,
    linked: &BTreeSet<BandId>,
    readings: &BTreeMap<BandId, BandReading>,
    belief: &BeliefRegistry,
    ladder: &LadderConfig,
    config: &SettlementStageConfig,
    improvements: Option<&TileImprovementRegistry>,
    credit: &TribeStoreCredit,
) -> Option<StageProgress> {
    let next = current as usize + 1;
    let criteria = &config.stages.get(next)?.criteria;
    let all = inputs_over(members.iter().copied(), readings, belief, ladder);
    let is_city_row = next == config.city_index();
    let (judged, judged_members) = if is_city_row {
        (
            inputs_over(linked.iter().copied(), readings, belief, ladder),
            linked,
        )
    } else {
        (all, members)
    };
    let store_met = criteria.min_store_rung.is_none_or(|required| {
        judged
            .store
            .is_some_and(|held| ladder.at_or_above(held, required))
    });
    let store_build_fraction = match criteria.min_store_rung {
        Some(required) if !store_met => improvements
            .into_iter()
            .flat_map(|registry| registry.iter())
            .filter(|imp| {
                imp.owner_band()
                    .or_else(|| credit.get(&(imp.tile.y, imp.tile.x, imp.branch)).copied())
                    .is_some_and(|owner| judged_members.contains(&owner))
                    && imp.branch == required.branch
                    && imp.at_risk_rung() != imp.held_rung()
            })
            .map(|imp| imp.build_fraction(ladder))
            .fold(0.0_f32, f32::max),
        _ => 0.0,
    };
    let people_linked = if is_city_row { judged.size } else { all.size };
    Some(StageProgress {
        stage: next as u32,
        people: all.size,
        people_need: criteria.min_size,
        people_linked,
        store_need: criteria.min_store_rung,
        store_have: judged.store,
        store_met,
        store_build_fraction,
        food: judged.food,
        food_need: criteria.min_food.unwrap_or(0.0),
        belief: judged.belief,
        belief_need: criteria.min_belief.unwrap_or(0.0),
    })
}

/// The lowercase stage name a feed line uses ("city").
fn stage_noun(label: &str) -> String {
    label.to_lowercase()
}

fn stage_reached_entry(
    tick: u64,
    faction: FactionId,
    band: BandId,
    subject: String,
    detail: String,
    label: &str,
) -> CommandEventEntry {
    CommandEventEntry::new(
        tick,
        CommandEventKind::SettlementStageReached,
        faction,
        format!("{subject} becomes a {}", stage_noun(label)),
        Some(detail),
    )
    .with_band(band)
}

/// **Read every resident band** as a settlement input: its people, larder, anchor, and the fixed
/// stores it owns. The one definition both [`advance_settlements`] and the leaderless band's chief
/// credit (`leadership::advance_leadership`) resolve a band's own stage from, so the two cannot
/// disagree about what a band is.
pub(crate) fn read_bands<'a>(
    bands: impl Iterator<Item = (&'a BandId, &'a PopulationCohort)>,
    improvements: Option<&TileImprovementRegistry>,
    credit: &TribeStoreCredit,
    ladder: &LadderConfig,
    keeping: &KeepingConfig,
) -> BTreeMap<BandId, BandReading> {
    let mut readings: BTreeMap<BandId, BandReading> = bands
        .map(|(band, cohort)| {
            (
                *band,
                BandReading {
                    faction: cohort.faction,
                    size: cohort.size,
                    larder: cohort.stores.get(FOOD).to_f32().max(0.0),
                    anchor: cohort.belief_anchor,
                    stored: 0.0,
                    store: None,
                },
            )
        })
        .collect();
    // The owned fixed stores: an improvement holding a store rung, kept by a band of its people.
    for improvement in improvements.iter().flat_map(|registry| registry.iter()) {
        let Some(owner) = improvement.owner_band().or_else(|| {
            credit
                .get(&(improvement.tile.y, improvement.tile.x, improvement.branch))
                .copied()
        }) else {
            continue;
        };
        let Some(spec) = keeping.food_store_spec(ladder, improvement.held_rung()) else {
            continue;
        };
        let Some(reading) = readings.get_mut(&owner) else {
            continue;
        };
        if reading.faction != improvement.faction {
            continue;
        }
        reading.stored += improvement.contents.total().to_f32().max(0.0);
        reading.store = higher_store(ladder, reading.store, Some(spec.rung));
    }

    readings
}

/// **One band's OWN stage index** this turn, read over itself alone: the shared resolve of
/// [`advance_settlements`] and the chief credit.
pub(crate) fn band_stage(
    reading: &BandReading,
    belief: &BeliefRegistry,
    ladder: &LadderConfig,
    config: &SettlementStageConfig,
) -> u32 {
    let inputs = settlement_inputs(&[reading], belief, ladder);
    stage_index(&inputs, &config.stages, ladder).unwrap_or(0) as u32
}

/// **Resolve every settlement's stage**, then tell the player of any that newly reached an
/// `announce` stage. Bands and tribes are visited in id order, so the feed is deterministic.
///
/// **The city row counts the would-be wards** (`crate::city`): a tribe whose members as a whole
/// reach the city row is re-checked over each *linked group* of its members (herd-followers left
/// out); with no city standing and no group passing, the tribe reads the highest row below the city
/// row. A tribe with a city reads the row over the city's wards. The groups that pass are parked in
/// [`SettlementStages::city_candidates`] for `advance_cities` to found.
#[allow(clippy::too_many_arguments)] // Bevy system parameters require explicit resource access
pub fn advance_settlements(
    tick: Res<SimulationTick>,
    stage_config: Res<SettlementStageConfigHandle>,
    ladder: Res<LadderConfigHandle>,
    demographics: Res<DemographicsConfigHandle>,
    belief: Res<BeliefRegistry>,
    tribes: Res<TribeRegistry>,
    cities: Res<CityRegistry>,
    links: LinkWorld,
    improvements: Option<Res<TileImprovementRegistry>>,
    mut stages: ResMut<SettlementStages>,
    mut event_log: ResMut<CommandEventLog>,
    tiles: Query<&Tile>,
    bands: Query<CityBandParts, With<ResidentBand>>,
    store_world: StoreCreditWorld,
) {
    let config = stage_config.get();
    let ladder = ladder.get();
    let demographics = demographics.get();
    let keeping = &demographics.keeping;
    let city_index = config.city_index();

    let credit = store_world.credit(
        improvements.as_deref(),
        bands.iter().map(|(band, cohort, ..)| (band, cohort)),
    );
    let readings = read_bands(
        bands.iter().map(|(band, cohort, ..)| (band, cohort)),
        improvements.as_deref(),
        &credit,
        &ladder,
        keeping,
    );
    let views = city::read_views(bands.iter(), &tiles);
    let linker = links.linker();

    let resolve = |members: &[&BandReading]| -> u32 {
        let inputs = settlement_inputs(members, &belief, &ladder);
        stage_index(&inputs, &config.stages, &ladder).unwrap_or(0) as u32
    };
    // The highest row BELOW the city row: what a settlement whose would-be wards miss the city row
    // reads.
    let resolve_below_city = |members: &[&BandReading]| -> u32 {
        let inputs = settlement_inputs(members, &belief, &ladder);
        stage_index(&inputs, &config.stages[..city_index], &ladder).unwrap_or(0) as u32
    };

    let mut next = SettlementStages::default();
    for (band, reading) in &readings {
        next.bands
            .insert(*band, band_stage(reading, &belief, &ladder, &config));
    }
    for tribe in tribes.iter() {
        let members: Vec<&BandReading> = tribe
            .members
            .iter()
            .filter_map(|band| readings.get(band))
            .collect();
        if members.is_empty() {
            continue;
        }
        let mut stage = resolve(&members);
        if stage as usize >= city_index {
            if let Some(city) = cities.city_of_tribe(tribe.id) {
                let wards: Vec<&BandReading> = city
                    .wards
                    .iter()
                    .filter_map(|band| readings.get(band))
                    .collect();
                if resolve(&wards) < city_index as u32 {
                    stage = resolve_below_city(&members);
                }
            } else {
                // The would-be wards: each linked group of the tribe's members that is led.
                let groups = city::linked_groups(tribe.members.iter().copied(), &views, &linker);
                let best = groups
                    .into_iter()
                    .filter(|group| {
                        let group_readings: Vec<&BandReading> =
                            group.iter().filter_map(|band| readings.get(band)).collect();
                        resolve(&group_readings) as usize >= city_index
                            && city::largest_chiefed(group.iter(), &views).is_some()
                    })
                    .max_by_key(|group| {
                        (
                            group.iter().map(|b| views[b].size).sum::<u32>(),
                            std::cmp::Reverse(group.iter().next().copied()),
                        )
                    });
                match best {
                    Some(members) => next.city_candidates.push(CityCandidate {
                        tribe: Some(tribe.id),
                        members,
                    }),
                    None => stage = resolve_below_city(&members),
                }
            }
        }
        next.tribes.insert(tribe.id, stage);
    }
    // Each settlement's progress toward its next stage, through the same inputs.
    for tribe in tribes.iter() {
        let Some(&stage) = next.tribes.get(&tribe.id) else {
            continue;
        };
        if cities.city_of_tribe(tribe.id).is_some() {
            continue;
        }
        // The largest linked group, with the tie-break the city candidate uses.
        let linked_group = city::linked_groups(tribe.members.iter().copied(), &views, &linker)
            .into_iter()
            .max_by_key(|group| {
                (
                    group
                        .iter()
                        .filter_map(|band| readings.get(band))
                        .map(|reading| reading.size)
                        .sum::<u32>(),
                    std::cmp::Reverse(group.iter().next().copied()),
                )
            })
            .unwrap_or_default();
        if let Some(progress) = progress_toward(
            stage,
            &tribe.members,
            &linked_group,
            &readings,
            &belief,
            &ladder,
            &config,
            improvements.as_deref(),
            &credit,
        ) {
            next.progress_tribes.insert(tribe.id, progress);
        }
    }
    for band in readings.keys() {
        if tribes.tribe_of(*band).is_some() || cities.is_ward(*band) {
            continue;
        }
        if let Some(progress) = progress_toward(
            next.bands[band],
            &BTreeSet::from([*band]),
            &BTreeSet::from([*band]),
            &readings,
            &belief,
            &ladder,
            &config,
            improvements.as_deref(),
            &credit,
        ) {
            next.progress_bands.insert(*band, progress);
        }
    }
    // A lone chiefed band at the city row founds a city of its own.
    for band in readings.keys() {
        if tribes.tribe_of(*band).is_some()
            || cities.is_ward(*band)
            || (next.bands[band] as usize) < city_index
        {
            continue;
        }
        if views
            .get(band)
            .is_some_and(|view| view.leader.is_some() && !view.following)
        {
            next.city_candidates.push(CityCandidate {
                tribe: None,
                members: BTreeSet::from([*band]),
            });
        }
    }

    // The rising crossings, against the stored stage: a tribe first, then each lone band. A city
    // that stands on the settlement says nothing: a stage that dips and recovers inside the grace
    // is not announced again.
    let rose =
        |previous: u32, now: u32| -> Option<&crate::settlement_stage_config::SettlementStageDef> {
            let def = config.stages.get(now as usize)?;
            (def.announce && now > previous).then_some(def)
        };
    for tribe in tribes.iter() {
        let Some(&now) = next.tribes.get(&tribe.id) else {
            continue;
        };
        if cities.city_of_tribe(tribe.id).is_some() {
            continue;
        }
        // A tribe with no stored stage (formed this turn) inherits the highest stage its members
        // already stood at, so a stage a band had announced is not announced again for the tribe.
        let previous = stages.tribes.get(&tribe.id).copied().unwrap_or_else(|| {
            tribe
                .members
                .iter()
                .filter_map(|band| stages.bands.get(band).copied())
                .max()
                .unwrap_or(0)
        });
        if let Some(def) = rose(previous, now) {
            if let Some(entry) = tribe_entry(tick.0, tribe, def, &readings) {
                event_log.push(entry);
            }
        }
    }
    for (band, reading) in &readings {
        if tribes.tribe_of(*band).is_some() || cities.is_ward(*band) {
            continue;
        }
        let now = next.bands[band];
        let previous = stages.bands.get(band).copied().unwrap_or(0);
        if let Some(def) = rose(previous, now) {
            event_log.push(stage_reached_entry(
                tick.0,
                reading.faction,
                *band,
                band_label(*band),
                format!("stage={} band={}", def.id, band.0),
                &def.label,
            ));
        }
    }
    *stages = next;
}

/// The feed line for a tribe reaching `def`, filed against its leader's band while that band is
/// resident and else its first resident member.
fn tribe_entry(
    tick: u64,
    tribe: &Tribe,
    def: &crate::settlement_stage_config::SettlementStageDef,
    readings: &BTreeMap<BandId, BandReading>,
) -> Option<CommandEventEntry> {
    let band = if readings.contains_key(&tribe.leader.band) {
        tribe.leader.band
    } else {
        *tribe.members.iter().find(|b| readings.contains_key(b))?
    };
    Some(stage_reached_entry(
        tick,
        tribe.faction,
        band,
        format!("The {}", tribe.name),
        format!("stage={} tribe={}", def.id, tribe.id.0),
        &def.label,
    ))
}

/// The stage config's stage at `index`, for a reader that publishes it.
pub fn stage_def(
    config: &SettlementStageConfig,
    index: Option<usize>,
) -> Option<&crate::settlement_stage_config::SettlementStageDef> {
    config.stages.get(index?)
}
