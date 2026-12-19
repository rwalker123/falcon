//! **Control** - how firmly a people holds each hex, recomputed every turn
//! (`docs/plan_borders.md` -> "Control"; the arc's rationale is `.claude/rules/core_sim/borders.md`).
//!
//! `control(p, h) = clamp(Σ weight_i × term_i(h), 0, 1)` over five terms, each in `[0, 1]` and each
//! the **maximum** over its sources on that hex, never a sum within a term:
//!
//! | term | source |
//! |---|---|
//! | presence | every resident band radiates from where it STANDS, widening with its size and the people's Influence, strengthened near home by Heritage |
//! | reach | every hex of the bands' ancestors' reach region |
//! | use | every hex the people works or has built on |
//! | force | a unit stationed at a band's camp: the camp's hex in full, its six neighbours at a share |
//! | watch | one hex around where the people stands |
//!
//! [`control_grid`] is the pure function from plain inputs to one people's grid; [`advance_control`]
//! gathers those inputs from the world and calls it. Control has no view and no wire field yet: the
//! [`ControlMap`] is DERIVED, rebuilt whole every turn, and is not saved.

use std::collections::{BTreeMap, BTreeSet};

use bevy::ecs::system::SystemParam;
use bevy::prelude::*;

use crate::{
    army::OrderOfBattle,
    components::{BandId, LaborAllocation, LaborTarget, PopulationCohort, ResidentBand, Tile},
    control_config::{ControlConfig, ControlConfigHandle},
    fauna::HerdRegistry,
    forage::ForageRegistry,
    grid_utils::{hex_distance_wrapped, hex_neighbors_wrapped, hex_range_tiles},
    mobility::MobilityScore,
    orders::{FactionId, FactionRegistry},
    resources::SimulationConfig,
    routes::RoadRegistry,
    sedentarization::SedentarizationScore,
    systems::WalkReachInputs,
    tile_improvement::TileImprovementRegistry,
    wellbeing_config::WellbeingConfigHandle,
};

/// The top of the Heritage (`SedentarizationScore`) and Influence (`MobilityScore`) scales; a score
/// is divided by it to read as a `0..=1` share.
const SCORE_SCALE: f32 = 100.0;

/// The most any control term, or control itself, reads.
const FULL_CONTROL: f32 = 1.0;

/// **Each people's control of each hex**, row-major `y * width + x` like every grid in the sim.
/// Derived: rebuilt whole by [`advance_control`] every turn.
#[derive(Resource, Debug, Clone, Default, PartialEq)]
pub struct ControlMap {
    pub width: u32,
    pub height: u32,
    pub by_faction: BTreeMap<FactionId, Vec<f32>>,
}

impl ControlMap {
    /// `faction`'s control of `(x, y)`; `0.0` for a faction with no grid or a hex off the map.
    pub fn get(&self, faction: FactionId, x: u32, y: u32) -> f32 {
        if x >= self.width || y >= self.height {
            return 0.0;
        }
        self.by_faction
            .get(&faction)
            .and_then(|grid| grid.get((y * self.width + x) as usize))
            .copied()
            .unwrap_or(0.0)
    }
}

/// The grid a control computation runs on.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ControlGrid {
    pub width: u32,
    pub height: u32,
    pub wrap_horizontal: bool,
}

/// One resident band, as presence sees it.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct StandingBand {
    /// Where the band stands now, never its home.
    pub tile: UVec2,
    /// Its head-count.
    pub size: u32,
}

/// **Everything one people's control is computed from**, gathered from the world by
/// [`advance_control`] and handed in plain so a test can state it directly.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct PeopleStanding {
    pub bands: Vec<StandingBand>,
    /// The union of the bands' ancestors' reach regions.
    pub reach: Vec<UVec2>,
    /// Hexes the people works or has built on.
    pub used: Vec<UVec2>,
    /// The camp hex of each unit stationed holding soldiers (one entry per unit).
    pub stationed: Vec<UVec2>,
    /// Where the people's work parties stand.
    pub work_parties: Vec<UVec2>,
    /// The people's Heritage score, `0..=100`.
    pub heritage: f32,
    /// The people's Influence score, `0..=100`.
    pub influence: f32,
}

/// One term's grid: raising a hex keeps the larger value, so a term is a max over its sources.
struct Term {
    values: Vec<f32>,
    grid: ControlGrid,
}

impl Term {
    fn new(grid: ControlGrid) -> Self {
        Self {
            values: vec![0.0; (grid.width * grid.height) as usize],
            grid,
        }
    }

    fn raise(&mut self, x: u32, y: u32, value: f32) {
        if x < self.grid.width && y < self.grid.height {
            let slot = &mut self.values[(y * self.grid.width + x) as usize];
            *slot = slot.max(value.min(FULL_CONTROL));
        }
    }

    fn raise_tiles(&mut self, tiles: &[UVec2], value: f32) {
        for tile in tiles {
            self.raise(tile.x, tile.y, value);
        }
    }
}

/// How far a band's presence radiates: `min(max_radius, base + per_person × size + bonus × Influence)`.
pub fn presence_radius(config: &ControlConfig, size: u32, influence: f32) -> f32 {
    let wanted = config.presence.base_radius
        + config.presence.radius_per_person * size as f32
        + config.influence.radius_bonus * influence / SCORE_SCALE;
    wanted.min(config.presence.max_radius)
}

/// **One people's control of every hex**, row-major. See the module docs for the formula.
pub fn control_grid(
    config: &ControlConfig,
    grid: ControlGrid,
    standing: &PeopleStanding,
) -> Vec<f32> {
    let ControlGrid {
        width,
        height,
        wrap_horizontal,
    } = grid;

    let mut presence = Term::new(grid);
    let heritage_gain = 1.0 + config.heritage.near_home_gain * standing.heritage / SCORE_SCALE;
    for band in &standing.bands {
        let radius = presence_radius(config, band.size, standing.influence);
        let disk = hex_range_tiles(
            band.tile,
            radius.floor() as u32,
            width,
            height,
            wrap_horizontal,
        );
        for tile in disk {
            let distance = hex_distance_wrapped(band.tile, tile, width, wrap_horizontal) as f32;
            if distance <= radius {
                presence.raise(
                    tile.x,
                    tile.y,
                    (FULL_CONTROL - distance / (radius + 1.0)) * heritage_gain,
                );
            }
        }
    }

    let mut reach = Term::new(grid);
    reach.raise_tiles(&standing.reach, FULL_CONTROL);

    let mut used = Term::new(grid);
    used.raise_tiles(&standing.used, FULL_CONTROL);
    used.raise_tiles(&standing.work_parties, FULL_CONTROL);

    let mut force = Term::new(grid);
    for camp in &standing.stationed {
        force.raise(camp.x, camp.y, FULL_CONTROL);
        for (x, y) in hex_neighbors_wrapped(camp.x, camp.y, width, height, wrap_horizontal) {
            force.raise(x, y, config.force.neighbor_share);
        }
    }

    let mut watch = Term::new(grid);
    let watchers = standing
        .bands
        .iter()
        .map(|band| band.tile)
        .chain(standing.work_parties.iter().copied());
    for tile in watchers {
        watch.raise(tile.x, tile.y, FULL_CONTROL);
        for (x, y) in hex_neighbors_wrapped(tile.x, tile.y, width, height, wrap_horizontal) {
            watch.raise(x, y, FULL_CONTROL);
        }
    }

    let weights = &config.weights;
    (0..presence.values.len())
        .map(|index| {
            let total = weights.presence * presence.values[index]
                + weights.reach * reach.values[index]
                + weights.use_ * used.values[index]
                + weights.force * force.values[index]
                + weights.watch * watch.values[index];
            total.clamp(0.0, FULL_CONTROL)
        })
        .collect()
}

/// A resident band as control reads it: the cohort, its id and its labor rows.
type BandRow = (
    &'static PopulationCohort,
    Option<&'static BandId>,
    Option<&'static LaborAllocation>,
);

/// **What control is gathered from**: every system and registry that already knows where a people
/// stands, what it works and what it keeps.
#[derive(SystemParam)]
pub struct ControlSources<'w, 's> {
    config: Res<'w, ControlConfigHandle>,
    wellbeing: Res<'w, WellbeingConfigHandle>,
    sim_config: Res<'w, SimulationConfig>,
    factions: Res<'w, FactionRegistry>,
    mobility: Res<'w, MobilityScore>,
    sedentarization: Res<'w, SedentarizationScore>,
    order_of_battle: Res<'w, OrderOfBattle>,
    herds: Res<'w, HerdRegistry>,
    forage: Res<'w, ForageRegistry>,
    improvements: Res<'w, TileImprovementRegistry>,
    walk_inputs: WalkReachInputs<'w>,
    bands: Query<'w, 's, BandRow, With<ResidentBand>>,
    tiles: Query<'w, 's, &'static Tile>,
}

/// **Recompute every people's control of every hex** from the world as the Visibility stage leaves
/// it. Runs in `TurnStage::Visibility`, behind the whole chain that settles sight and sites.
pub fn advance_control(mut control: ResMut<ControlMap>, sources: ControlSources) {
    let ControlSources {
        config,
        wellbeing,
        sim_config,
        factions,
        mobility,
        sedentarization,
        order_of_battle,
        herds,
        forage,
        improvements,
        walk_inputs,
        bands,
        tiles,
    } = sources;
    let config = config.get();
    let wrap = sim_config.map_topology.wrap_horizontal;
    let grid = ControlGrid {
        width: walk_inputs.tile_registry.width,
        height: walk_inputs.tile_registry.height,
        wrap_horizontal: wrap,
    };
    let walk = walk_inputs.walk_reach(wellbeing.get().migration.base_reach, wrap);
    let roads: &RoadRegistry = &walk_inputs.roads;

    let mut standing: BTreeMap<FactionId, PeopleStanding> = factions
        .factions()
        .iter()
        .map(|&faction| (faction, PeopleStanding::default()))
        .collect();
    let mut anchors: BTreeMap<FactionId, BTreeSet<(u32, u32)>> = BTreeMap::new();
    let mut band_tiles: BTreeMap<(FactionId, BandId), UVec2> = BTreeMap::new();

    for (cohort, band_id, allocation) in &bands {
        let Some(people) = standing.get_mut(&cohort.faction) else {
            continue;
        };
        let Ok(tile) = tiles.get(cohort.current_tile) else {
            continue;
        };
        people.bands.push(StandingBand {
            tile: tile.position,
            size: cohort.size,
        });
        if let Some(band_id) = band_id {
            band_tiles.insert((cohort.faction, *band_id), tile.position);
        }
        if let Some(anchor) = cohort.belief_anchor {
            anchors
                .entry(cohort.faction)
                .or_default()
                .insert((anchor.y, anchor.x));
        }
        // A row with no hands is a held source, not work: only a staffed row marks its tile. A
        // party out is counted at its position below, whatever the row's headcount.
        for row in allocation.iter().flat_map(|a| &a.assignments) {
            if row.workers > 0 {
                match &row.target {
                    LaborTarget::Forage { tile, .. }
                    | LaborTarget::Extract { tile, .. }
                    | LaborTarget::Tile { tile, .. } => people.used.push(*tile),
                    LaborTarget::Hunt { fauna_id, .. } => {
                        if let Some(herd) = herds.find(fauna_id) {
                            people.used.push(herd.current_pos);
                        }
                    }
                    _ => {}
                }
            }
            if let Some(party) = &row.party {
                people.work_parties.push(party.position);
            }
        }
    }

    let treaties = walk_inputs.rights.treaties();
    for (faction, set) in &anchors {
        if let Some(people) = standing.get_mut(faction) {
            for &(y, x) in set {
                people.reach.extend(walk.belief_region(
                    roads,
                    *faction,
                    treaties,
                    UVec2::new(x, y),
                ));
            }
        }
    }

    for patch in forage.patches.values() {
        if let Some(people) = patch.owner.and_then(|owner| standing.get_mut(&owner)) {
            people.used.push(patch.tile);
        }
    }
    for herd in herds.entries() {
        if let Some(people) = herd.owner.and_then(|owner| standing.get_mut(&owner)) {
            people.used.push(herd.current_pos);
        }
    }
    for improvement in improvements.iter() {
        if let Some(people) = standing.get_mut(&improvement.faction) {
            people.used.push(improvement.tile);
        }
    }
    for (tile, road) in roads.iter() {
        if let Some(keeper) = road.keeper {
            if let Some(people) = standing.get_mut(&keeper.faction) {
                people.used.push(tile);
            }
        }
    }

    for unit in order_of_battle.units.values() {
        if !unit.holds_soldiers() {
            continue;
        }
        let Some(band) = unit.stands_at() else {
            continue;
        };
        if let (Some(people), Some(&camp)) = (
            standing.get_mut(&unit.faction),
            band_tiles.get(&(unit.faction, band)),
        ) {
            people.stationed.push(camp);
        }
    }

    control.width = grid.width;
    control.height = grid.height;
    control.by_faction.clear();
    for (faction, mut people) in standing {
        people.heritage = sedentarization.score(faction);
        people.influence = mobility.score(faction);
        control
            .by_faction
            .insert(faction, control_grid(&config, grid, &people));
    }
}
