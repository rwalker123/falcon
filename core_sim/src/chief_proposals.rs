//! **A CHIEF PROPOSES A BUILD; THE PLAYER APPROVES IT.** The chief never declares one himself.
//!
//! Whenever a band has a leader and free hands (`BandWorkforce::idle()`, or crafters making only spares), [`refresh_proposals`]
//! offers **one** build: the best of every build the band could declare right now, judged by the
//! existing gates ([`crate::build_gates`], the very functions `build <verb>` runs), ranked food-first
//! (a build that adds or saves food, most food first - storage's figure is the band's `storageSaves`
//! gated by `band_orders.storage_build_min_saved`), then the rest in ladder order. A candidate short of
//! a material the band can gather is still eligible and carries the keep-target raise for it.
//!
//! The proposal is published on the band's cohort row (`chiefProposals`) with its words already
//! resolved ([`ChiefProposalState::text`]); the client only renders. `approve_proposal` re-validates
//! (the proposal may be stale), declares the build exactly as a player's declaration would and raises
//! the keep order in the same breath; `defer_proposal` ("Not now") hides that build for
//! `band_orders.proposal_not_now_turns` turns. An approved build that COMPLETES counts once as an order
//! met for the band's leader ([`ChiefProposalBook::met_builds_ready`], read by
//! `leadership::judge_leader`). Candidates are the band-kind builds (the drying rack) and the tile-kind
//! builds on the band's own tile (the storage pit, a monument).

use std::collections::BTreeMap;

use bevy::ecs::world::World;
use bevy::math::UVec2;
use bevy::prelude::{Entity, Resource, With};
use serde::{Deserialize, Serialize};
use sim_schema::{ChiefProposalState, KeepRaiseState};

use crate::band_spoilage::{band_spoilage_of, BandSpoilInputs};
use crate::build_gates::{validate_band_verb, validate_tile_verb};
use crate::components::{
    BandBench, BandId, BandName, BandWorkforce, BuildJob, BuildSource, LaborAllocation,
    LaborTarget, PopulationCohort, ResidentBand, Tile,
};
use crate::demographics_config::DemographicsConfigHandle;
use crate::fauna::HerdRegistry;
use crate::fauna_config::FaunaConfigHandle;
use crate::flora_config::FloraConfigHandle;
use crate::forage::ForageRegistry;
use crate::intensification::{
    BranchId, LadderConfig, LadderConfigHandle, RungDef, RungId, SourceKind,
};
use crate::keep_on_hand::Keeper;
use crate::labor_config::LaborConfigHandle;
use crate::leadership::BandLeadership;
use crate::orders::FactionId;
use crate::resources::{
    CommandEventLog, DiscoveryProgressLedger, SimulationConfig, SimulationTick, TileRegistry,
};
use crate::spoilage::PreservationScene;
use crate::supply_network_config::SupplyNetworkConfigHandle;
use crate::tile_improvement::TileImprovementRegistry;
use crate::{CommandEventEntry, CommandEventKind};

/// The escapement room at or under which a patch has nothing standing above its floor.
const NO_ROOM_ABOVE_THE_FLOOR: f32 = 0.0;

/// A build an approval is waiting on: tracked so its completion is credited once.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ApprovedBuild {
    pub branch: BranchId,
    pub dest: RungId,
    /// The tile of a tile-kind build; `None` for a band-kind one.
    pub tile: Option<UVec2>,
    /// The herd id of a herd build.
    pub herd: Option<String>,
}

/// One band's proposal state. Saved.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct BandProposals {
    /// Consecutive turns the band has had idle hands.
    pub idle_turns: u32,
    /// "Not now": build key -> the tick it comes back at.
    pub deferred: BTreeMap<String, u64>,
    /// Approved builds not yet completed.
    pub approved: Vec<ApprovedBuild>,
    /// Builds approved here that completed this turn (credited to the leader next turn).
    pub met_builds_fresh: u32,
    /// Builds the leader's next judgement counts as orders met, once.
    pub met_builds_ready: u32,
    /// The proposal on offer now (zero or one).
    pub current: Option<ChiefProposalState>,
    /// **The chief's land warning** (advice only), published beside the build offer while it stands.
    pub advice: Option<ChiefProposalState>,
    /// Consecutive turns the land in reach, improved as far as the band's knowledge goes, fell short of
    /// what the band eats ([]).
    pub land_shortfall_turns: u32,
    /// **THE CHIEF FOOD ROWS THE OFFER ON SCREEN RETIRES** (their source keys, poorest first): a new-ground offer the
    /// pool cannot crew beside every committed row is made over these rows' freed hands ([`retirement_for`]), and
    /// approving it removes exactly them. Empty for every other offer. In-sim only, not on the wire.
    pub retires: Vec<String>,
}

/// Every band's proposal state (`SimState`, saved).
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ChiefProposalBook {
    pub bands: BTreeMap<BandId, BandProposals>,
}

impl ChiefProposalBook {
    /// The builds the leader's next judgement counts as orders met.
    pub fn met_builds_ready(&self, band: BandId) -> u32 {
        self.bands
            .get(&band)
            .map_or(0, |state| state.met_builds_ready)
    }

    /// The proposal on offer to `band`.
    pub fn current(&self, band: BandId) -> Option<&ChiefProposalState> {
        self.bands
            .get(&band)
            .and_then(|state| state.current.as_ref())
    }

    /// Every row published for `band`: its build offer, then its land warning.
    pub fn published(&self, band: BandId) -> Vec<ChiefProposalState> {
        self.bands
            .get(&band)
            .map(|state| {
                state
                    .current
                    .iter()
                    .chain(state.advice.iter())
                    .cloned()
                    .collect()
            })
            .unwrap_or_default()
    }

    /// Credits the leader has been judged on become spent, and this turn's completions become next
    /// turn's judgement. Called once a turn at the foot of `advance_leadership`.
    pub fn rotate_met_builds(&mut self) {
        for state in self.bands.values_mut() {
            state.met_builds_ready = std::mem::take(&mut state.met_builds_fresh);
        }
    }
}

/// One build the band could declare now.
struct Candidate {
    key: String,
    branch: BranchId,
    dest: RungId,
    tile: Option<UVec2>,
    target: LaborTarget,
    /// Where it stands in the ladder file: branch index then rung order.
    ladder_order: (usize, u32),
    food_saved: Option<f32>,
    /// The carry weight a turn of spare goods a goods store would stop wearing out (the storehouse's
    /// `storageSaves` row); `None` on every other candidate. A goods build has no food figure, so food
    /// builds rank ahead of it.
    goods_saved: Option<f32>,
    /// The goods that figure is made of: lower-case names, most weight lost first.
    goods_names: Vec<String>,
    /// **What the site would bring home AFTER THE WALK**: [`Self::food_saved`] times the share of a
    /// hand's cut that lands at the camp (`food_orders::patch_landed_share`, the food order's own
    /// caravan forecast, transit rot included). The ranking's key; equal to `food_saved` inside the
    /// apron and for a build that is not on a patch.
    landed: Option<f32>,
    raises: Vec<KeepRaiseState>,
    phrase: String,
    rung_key: String,
    verb: String,
    /// A patch the band holds no row on yet (the one exception to "never a new source"): approving
    /// it stages the row as a player's row and declares the build in one step.
    new_ground: bool,
}

impl Candidate {
    /// Whether approving it stages the row the build stands on (a band or tile improvement, a new patch) rather than
    /// declaring on a row the band already works - [`Approval::source_build`] is `None` for exactly these.
    fn places_its_row(&self) -> bool {
        self.new_ground
            || matches!(
                self.target,
                LaborTarget::Band { .. } | LaborTarget::Tile { .. }
            )
    }
}

/// What a band is, read once.
pub(crate) struct BandView {
    pub(crate) entity: Entity,
    pub(crate) id: BandId,
    pub(crate) faction: FactionId,
    /// The forage tiles this band holds a crew row on.
    pub(crate) forage_rows: Vec<UVec2>,
}

/// The `trigger` a proposal rides: idle hands.
pub const TRIGGER_IDLE: &str = "idle";
/// The `trigger` a proposal rides: the chief's food order reads Falling.
pub const TRIGGER_FOOD_FALLING: &str = "food_falling";
/// The `trigger` a proposal rides: hands working for almost nothing on the chief's food rows.
pub const TRIGGER_LOW_YIELD: &str = "low_yield";
/// The `trigger` a proposal rides: food rotting that a storage build the band can raise would save.
pub const TRIGGER_SPOILING: &str = "spoiling";
/// The `trigger` of the chief's land warning: advice, not a build offer.
pub const TRIGGER_LAND_SHORTFALL: &str = "land_shortfall";
/// The build key the land warning answers to: `defer_proposal` with it dismisses the warning.
pub const LAND_SHORTFALL_KEY: &str = "land_shortfall";

/// The land warning's row: "Our land can't feed us all. It feeds about F of our N.", with the two things
/// the band can do about it. Advice only - nothing here declares or changes anything.
fn land_advice(keeper: &Keeper, reading: &crate::land_warning::LandReading) -> ChiefProposalState {
    let feedable = reading.feedable();
    let phrase = "split the band, or move camp".to_string();
    ChiefProposalState {
        build_key: LAND_SHORTFALL_KEY.to_string(),
        phrase: phrase.clone(),
        escalation: FALLING_ESCALATION,
        text: format!(
            "{} warns: Our land can't feed us all. It feeds about {feedable} of our {}. Perhaps {phrase}.",
            keeper.subject, reading.mouths
        ),
        trigger: TRIGGER_LAND_SHORTFALL.to_string(),
        feedable,
        mouths: reading.mouths,
        ..Default::default()
    }
}

/// The escalation rung of a proposal raised by a falling food order (amber).
const FALLING_ESCALATION: u32 = 2;
/// The escalation rung of a proposal raised by low-yield hands: the notice rung.
const LOW_YIELD_ESCALATION: u32 = 1;
/// The escalation rung of a proposal raised by spoiling food: the notice rung.
const SPOILING_ESCALATION: u32 = 1;

fn resident_bands(world: &mut World) -> Vec<BandView> {
    let mut query = world.query_filtered::<(
        Entity,
        &BandId,
        &PopulationCohort,
        Option<&LaborAllocation>,
    ), With<ResidentBand>>();
    let mut bands: Vec<BandView> = query
        .iter(world)
        .map(|(entity, id, cohort, allocation)| BandView {
            entity,
            id: *id,
            faction: cohort.faction,
            forage_rows: allocation.map_or_else(Vec::new, |allocation| {
                allocation
                    .assignments
                    .iter()
                    .filter_map(|row| match &row.target {
                        LaborTarget::Forage { tile, .. } => Some(*tile),
                        _ => None,
                    })
                    .collect()
            }),
        })
        .collect();
    bands.sort_by_key(|band| band.id);
    bands
}

fn band_tile(world: &World, cohort: &PopulationCohort) -> Option<UVec2> {
    world
        .get::<Tile>(cohort.current_tile)
        .map(|tile| tile.position)
}

fn source_of(target: &LaborTarget) -> Option<BuildSource> {
    BuildSource::of(target)
}

fn target_for(
    ladder: &LadderConfig,
    branch: BranchId,
    band: BandId,
    at: Option<UVec2>,
) -> Option<LaborTarget> {
    match ladder.source_kind(branch)? {
        SourceKind::Band => Some(LaborTarget::Band { band, branch }),
        SourceKind::Tile => at.map(|tile| LaborTarget::Tile { tile, branch }),
        _ => None,
    }
}

/// The build key `defer_proposal` names: the rung's wire key, with the tile for a tile-kind build.
fn build_key(rung: &RungDef, tile: Option<UVec2>) -> String {
    match tile {
        Some(tile) => format!("{}@{},{}", rung.wire_key(), tile.x, tile.y),
        None => rung.wire_key(),
    }
}

/// Every build `band` could declare right now, with its food figure and keep raises. The eligibility
/// is the gates' ([`crate::build_gates`]), never a second check here.
/// **THE BAND'S SPOILAGE READING** - the forecast the chief's storage candidates and a tribe
/// leader's storage-pit proposals both read (`storageSaves`): one function, so they cannot disagree.
pub(crate) fn band_spoilage_for(
    world: &World,
    view: &BandView,
) -> Option<crate::band_spoilage::BandSpoilage> {
    let cohort = world.get::<PopulationCohort>(view.entity)?;
    let allocation = world.get::<LaborAllocation>(view.entity)?;
    let ladder = world.resource::<LadderConfigHandle>().get();
    let labor = world.resource::<LaborConfigHandle>().get();
    let demographics = world.resource::<DemographicsConfigHandle>().get();
    let fauna = world.resource::<FaunaConfigHandle>().get();
    let flora = world.resource::<FloraConfigHandle>().get();
    let sim_config = world.resource::<SimulationConfig>();
    let tile_registry = world.resource::<TileRegistry>();
    let herds = world.resource::<HerdRegistry>();
    let forage = world.resource::<ForageRegistry>();
    let discovery = world.resource::<DiscoveryProgressLedger>();
    let improvements = world.resource::<TileImprovementRegistry>();
    let reach_tiles = world
        .get_resource::<SupplyNetworkConfigHandle>()
        .map_or(0, |handle| handle.get().reach_tiles);
    let at = band_tile(world, cohort);
    let scene = PreservationScene {
        keeping: &demographics.keeping,
        ladder: &ladder,
        improvements,
        reach_tiles,
        grid: (tile_registry.width, sim_config.map_topology.wrap_horizontal),
        cities: world.get_resource::<crate::city::CityRegistry>(),
    };
    let composition = |tile: UVec2| {
        let entity = tile_registry.index(tile.x, tile.y)?;
        let ground = world.get::<Tile>(entity)?;
        Some(
            crate::forage::tile_flora_composition(
                &flora,
                &labor.forage,
                ground,
                sim_config.map_seed,
            )
            .into_owned(),
        )
    };
    let held = scene.held_by(Some(view.id));
    let stores = crate::fixed_store::reachable_stores(&scene, Some(view.id), cohort.faction, at);
    let equipment = world
        .resource::<crate::equipment_config::EquipmentConfigHandle>()
        .get();
    let materials = world
        .resource::<crate::materials_config::MaterialsConfigHandle>()
        .get();
    let logistics = world.resource::<crate::LogisticsConfigHandle>().get();
    let item_weight = world
        .resource::<crate::expedition_config::ExpeditionConfigHandle>()
        .get()
        .carry
        .item_carry_weight;
    let shelter = crate::weathering::ShelterTerms {
        equipment: &equipment,
        materials: &materials,
        weathering: &logistics.weathering,
        item_weight,
    };
    let weather = world
        .get_resource::<crate::weathering::GoodsWeather>()
        .map(|weather| weather.lines_of(view.id).clone())
        .unwrap_or_default();
    Some(band_spoilage_of(&BandSpoilInputs {
        cohort,
        allocation,
        band: Some(view.id),
        at,
        demographics: &demographics,
        fauna: &fauna,
        flora: &flora,
        labor: &labor,
        herds,
        forage,
        composition: &|tile| composition(tile),
        ladder: &ladder,
        improvements,
        held: &held,
        stores: &stores,
        has_leader: world
            .get::<crate::leadership::BandLeadership>(view.entity)
            .is_some_and(|leadership| leadership.leader.is_some()),
        weather: &weather,
        shelter: &shelter,
        knows: &|discovery_id| {
            crate::intensification::knows(
                discovery,
                cohort.faction,
                discovery_id,
                ladder.knowledge.completion_threshold,
            )
        },
    }))
}

/// **WHETHER ANOTHER BAND OF THE FACTION, WITH A LEADER AND A CAMP CLOSER TO `tile`, HAS IT INSIDE ITS OWN RANGE**
/// (the apron and the chief's fence): that band's chief offers the site, so this band's chief lists his next closest.
/// `distance` is this band's own distance to the tile; a tie goes to the lower `BandId`.
fn closer_chief_wants(
    world: &World,
    view: &BandView,
    bands: &[BandView],
    tile: UVec2,
    distance: u32,
    apron: u32,
) -> bool {
    let Some(supply) = world.get_resource::<SupplyNetworkConfigHandle>() else {
        return false;
    };
    bands
        .iter()
        .filter(|other| other.id != view.id && other.faction == view.faction)
        .filter(|other| {
            world
                .get::<crate::leadership::BandLeadership>(other.entity)
                .is_some_and(|leadership| leadership.leader.is_some())
        })
        .any(|other| {
            let Some(camp) = crate::staffing::camp_of(world, other.entity) else {
                return false;
            };
            let other_distance = camp.distance_to(tile);
            let fence = crate::staffing::chief_fence_tiles(world, other.entity, &supply.get());
            let closer =
                other_distance < distance || (other_distance == distance && other.id < view.id);
            closer && other_distance <= apron.min(fence)
        })
}

fn candidates(world: &World, view: &BandView, bands: &[BandView]) -> Vec<Candidate> {
    let Some(cohort) = world.get::<PopulationCohort>(view.entity) else {
        return Vec::new();
    };
    let Some(allocation) = world.get::<LaborAllocation>(view.entity) else {
        return Vec::new();
    };
    let ladder = world.resource::<LadderConfigHandle>().get();
    let labor = world.resource::<LaborConfigHandle>().get();
    let demographics = world.resource::<DemographicsConfigHandle>().get();
    let flora = world.resource::<FloraConfigHandle>().get();
    let sim_config = world.resource::<SimulationConfig>();
    let tile_registry = world.resource::<TileRegistry>();
    let forage = world.resource::<ForageRegistry>();
    let improvements = world.resource::<TileImprovementRegistry>();
    let at = band_tile(world, cohort);
    // **The chief's fence**: a build he proposes stands inside the band's local range.
    let fence = world
        .get_resource::<SupplyNetworkConfigHandle>()
        .map_or(u32::MAX, |handle| {
            crate::staffing::chief_fence_tiles(world, view.entity, &handle.get())
        });
    let inside_fence = |tile: UVec2| {
        at.is_none_or(|camp| {
            crate::grid_utils::hex_distance_wrapped(
                camp,
                tile,
                tile_registry.width,
                sim_config.map_topology.wrap_horizontal,
            ) <= fence
        })
    };
    let Some(spoilage) = band_spoilage_for(world, view) else {
        return Vec::new();
    };
    let threshold = labor.band_orders.storage_build_min_saved;
    let goods_threshold = labor.band_orders.storehouse_build_min_saved;
    let tribe_member = world
        .get_resource::<crate::tribe::TribeRegistry>()
        .is_some_and(|tribes| tribes.tribe_of(view.id).is_some());
    let mut found = Vec::new();
    crate::build_gates::with_scene(world, |gates| {
        for (branch_index, branch) in ladder.branches_in_config_order().into_iter().enumerate() {
            let Some(target) = target_for(&ladder, branch, view.id, at) else {
                continue;
            };
            let tile = match &target {
                LaborTarget::Tile { tile, .. } => Some(*tile),
                _ => None,
            };
            let held_rung = match &target {
                LaborTarget::Band { band, .. } => improvements
                    .bands()
                    .get(*band, branch)
                    .map(|held| held.held_rung()),
                LaborTarget::Tile { tile, .. } => {
                    improvements.get(*tile, branch).map(|held| held.held_rung())
                }
                _ => None,
            };
            let Some(current) = held_rung.or_else(|| ladder.root_of(branch).map(RungDef::rung_id))
            else {
                continue;
            };
            let Some(rung) = ladder.above_rung(ladder.rung(current)) else {
                continue;
            };
            let (Some(verb), Some(build)) = (rung.verb.as_deref(), rung.build.as_ref()) else {
                continue;
            };
            let Some(source) = source_of(&target) else {
                continue;
            };
            if allocation.has_build(&source) {
                continue;
            }
            let eligible = match &target {
                LaborTarget::Band { band, .. } => {
                    validate_band_verb(gates, view.faction, *band, branch, rung)
                }
                LaborTarget::Tile { tile, .. } => {
                    validate_tile_verb(gates, view.faction, *tile, branch, rung)
                }
                _ => continue,
            };
            if eligible.is_err() {
                continue;
            }
            // **A member of a standing tribe leaves its tile stores to the tribe**: the tribe leader
            // proposes the storage pit, granary or storehouse for it (`tribe_proposals`), so its own
            // chief never does. The drying rack is no fixed store and stays.
            if tribe_member
                && matches!(target, LaborTarget::Tile { .. })
                && demographics
                    .keeping
                    .store_spec(&ladder, rung.rung_id())
                    .is_some()
            {
                continue;
            }
            // **A storage rung's figure is the band's own `storageSaves` row**, and it is gated by the
            // lever: a rack that would save next to nothing is not proposed.
            // A rung that keeps several classes (the rack: meat and greens) has a row per class; its
            // figure is the joint saving with every class it keeps held (`rung_food_saved`).
            let rung_key = rung.wire_key();
            let save = spoilage
                .storage_saves
                .iter()
                .find(|row| row.rung == rung_key);
            let joint = spoilage.rung_food_saved.get(&rung_key).copied();
            let mut goods_saved = None;
            let mut goods_names = Vec::new();
            let food_saved = match (save, joint) {
                (Some(row), Some(saved))
                    if row.lesson_known && !row.declared && saved >= threshold =>
                {
                    Some(saved)
                }
                (Some(row), None)
                    if row.goods_saved > 0.0
                        && row.lesson_known
                        && !row.declared
                        && row.goods_saved >= goods_threshold =>
                {
                    goods_saved = Some(row.goods_saved);
                    goods_names = spoilage.storehouse_goods.clone();
                    None
                }
                (Some(_), _) => continue,
                (None, _) => None,
            };
            let Some(raises) = keep_raises(cohort, allocation, &labor, &ladder, &build.materials)
            else {
                continue;
            };
            found.push(Candidate {
                key: build_key(rung, tile),
                branch,
                dest: rung.rung_id(),
                tile,
                target,
                ladder_order: (branch_index, rung.order),
                food_saved,
                goods_saved,
                goods_names,
                landed: None,
                raises,
                phrase: proposal_phrase(rung),
                rung_key,
                verb: verb.to_string(),
                new_ground: false,
            });
        }
    });
    // **Rung upgrades on sources the band ALREADY works**: its crew row exists, so declaring the build
    // is what a player's `build <verb>` on that source does. The band never proposes starting work on
    // a source it does not hold a row on.
    let mut seen_sources: Vec<BuildSource> = Vec::new();
    for row in &allocation.assignments {
        if !(row.workers > 0 || row.target.is_staffed()) {
            continue;
        }
        let (kind, tile, herd, material) = match &row.target {
            LaborTarget::Forage { tile, .. } => (SourceKind::Patch, Some(*tile), None, None),
            LaborTarget::Hunt { fauna_id, .. } => {
                (SourceKind::Herd, None, Some(fauna_id.clone()), None)
            }
            LaborTarget::Extract { tile, material, .. } => (
                SourceKind::Deposit,
                Some(*tile),
                None,
                Some(material.clone()),
            ),
            _ => continue,
        };
        let Some(source) = source_of(&row.target) else {
            continue;
        };
        if seen_sources.contains(&source) || allocation.has_build(&source) {
            continue;
        }
        if tile.is_some_and(|tile| !inside_fence(tile)) {
            continue;
        }
        // **A source another band of the people declares a build on is that band's** (the cargo rule
        // pins its row there): this chief never proposes a build on it.
        let declared_by_another = bands.iter().any(|other| {
            other.id != view.id
                && other.faction == view.faction
                && world
                    .get::<LaborAllocation>(other.entity)
                    .is_some_and(|held| held.has_build(&source))
        });
        if declared_by_another {
            continue;
        }
        seen_sources.push(source);
        for (branch_index, branch) in ladder.branches_in_config_order().into_iter().enumerate() {
            if ladder.source_kind(branch) != Some(kind) {
                continue;
            }
            for rung in ladder.rungs_of(branch) {
                let (Some(verb), Some(build)) = (rung.verb.as_deref(), rung.build.as_ref()) else {
                    continue;
                };
                let Some(verb_id) = rung.verb_id() else {
                    continue;
                };
                if crate::build_gates::validate_improvement(
                    world,
                    view.faction,
                    &row.target,
                    verb_id,
                )
                .is_err()
                {
                    continue;
                }
                let Some(raises) =
                    keep_raises(cohort, allocation, &labor, &ladder, &build.materials)
                else {
                    continue;
                };
                let food_saved = source_food_gain(
                    world,
                    &labor,
                    &flora,
                    sim_config.map_seed,
                    &row.target,
                    rung,
                    false,
                );
                let mut key = rung.wire_key();
                if let Some(tile) = tile {
                    key.push_str(&format!("@{},{}", tile.x, tile.y));
                }
                if let Some(herd) = &herd {
                    key.push_str(&format!("@{herd}"));
                }
                if let Some(material) = &material {
                    key.push_str(&format!(":{material}"));
                }
                found.push(Candidate {
                    key,
                    branch,
                    dest: rung.rung_id(),
                    tile,
                    target: row.target.clone(),
                    ladder_order: (branch_index, rung.order),
                    food_saved,
                    goods_saved: None,
                    goods_names: Vec::new(),
                    landed: None,
                    raises,
                    phrase: proposal_phrase(rung),
                    rung_key: rung.wire_key(),
                    verb: verb.to_string(),
                    new_ground: false,
                });
            }
        }
    }
    // **THE ONE NEW SOURCE: Cultivate on a forage patch in work range the band does not work yet.**
    // Eligibility is the gate set a player's `cultivate` on that ground passes (the site rule through
    // `rung_site_refusal`, the lesson, ownership); another band of this faction already on it, or
    // ground the band's people have not discovered, is skipped.
    if let (Some(at), Some(tended)) = (
        at,
        ladder
            .root_of(ladder.branch_of_kind(SourceKind::Patch))
            .and_then(|root| ladder.above_rung(root)),
    ) {
        if let (Some(verb), Some(build), Some(verb_id)) = (
            tended.verb.as_deref(),
            tended.build.as_ref(),
            tended.verb_id(),
        ) {
            let branch = tended.branch;
            let branch_index = ladder
                .branches_in_config_order()
                .into_iter()
                .position(|candidate| candidate == branch)
                .unwrap_or_default();
            let apron = crate::work_party::party_begins_past(&labor);
            let ground = crate::travel::TravelGrounds::in_world(world)
                .ground(view.faction, crate::travel::Traveller::WorkParty.class());
            let fog = sim_config.fog_enabled;
            let visibility = world.get_resource::<crate::visibility::VisibilityLedger>();
            let sites = world.get_resource::<crate::FoodSiteRegistry>();
            let mut tiles: Vec<UVec2> = forage.patches.keys().copied().collect();
            tiles.sort_by_key(|tile| (tile.y, tile.x));
            for tile in tiles {
                let distance = crate::grid_utils::hex_distance_wrapped(
                    at,
                    tile,
                    tile_registry.width,
                    sim_config.map_topology.wrap_horizontal,
                );
                let worked = bands.iter().any(|other| {
                    other.faction == view.faction && other.forage_rows.contains(&tile)
                });
                let unseen = fog
                    && !visibility
                        .is_some_and(|ledger| ledger.is_discovered(view.faction, tile.x, tile.y));
                if distance > fence
                    || !crate::work_party::in_apron(&ground, at, tile, apron)
                    || worked
                    || unseen
                {
                    continue;
                }
                // **A site two of the player's bands want goes to the band whose camp is closer**: a nearer
                // band's chief with the patch inside his own range is the one who offers it, so which band's
                // offer is approved first never decides (ties to the lower `BandId`).
                if closer_chief_wants(world, view, bands, tile, distance, apron) {
                    continue;
                }
                let target = LaborTarget::Forage {
                    tile,
                    floor: crate::DEFAULT_ESCAPEMENT_FLOOR,
                    species: None,
                    take_species: crate::components::TakeSelection::EVERYTHING,
                };
                if BuildSource::of(&target).is_some_and(|source| allocation.has_build(&source)) {
                    continue;
                }
                // **A patch with no room above the floor the chief will work it at cannot be built on**: the
                // build gate refuses it (`BuildGate::Escapement`), so the offer could never be crewed. The floor is
                // the learning floor, the higher of the two the chief's food order works a row at.
                if forage.patches.get(&tile).is_some_and(|patch| {
                    crate::forage::patch_take_room(patch, labor.band_orders.learning_floor)
                        <= NO_ROOM_ABOVE_THE_FLOOR
                }) {
                    continue;
                }
                if crate::build_gates::validate_improvement(world, view.faction, &target, verb_id)
                    .is_err()
                {
                    continue;
                }
                let off_site_wild = tile_registry
                    .index(tile.x, tile.y)
                    .and_then(|entity| world.get::<Tile>(entity))
                    .is_some_and(|ground| {
                        crate::forage::wild_ground_refuses_gathering(
                            &ladder,
                            &labor.forage,
                            ground,
                            sites.is_some_and(|sites| sites.is_site(tile)),
                        )
                    });
                let Some(food) = source_food_gain(
                    world,
                    &labor,
                    &flora,
                    sim_config.map_seed,
                    &target,
                    tended,
                    off_site_wild,
                ) else {
                    continue;
                };
                let Some(raises) =
                    keep_raises(cohort, allocation, &labor, &ladder, &build.materials)
                else {
                    continue;
                };
                let base = proposal_phrase(tended);
                let phrase = match base.strip_suffix(" a patch") {
                    Some(head) => format!("{head} the patch at ({}, {})", tile.x, tile.y),
                    None => format!("{base} at ({}, {})", tile.x, tile.y),
                };
                found.push(Candidate {
                    key: build_key(tended, Some(tile)),
                    branch,
                    dest: tended.rung_id(),
                    tile: Some(tile),
                    target,
                    ladder_order: (branch_index, tended.order),
                    food_saved: Some(food),
                    goods_saved: None,
                    goods_names: Vec::new(),
                    landed: None,
                    raises,
                    phrase,
                    rung_key: tended.wire_key(),
                    verb: verb.to_string(),
                    new_ground: true,
                });
            }
        }
    }
    // **What each patch build would bring home after the walk**, through the food order's own caravan
    // forecast: a far site loses to a near one of similar land.
    crate::staffing::with_dig_site_inputs(world, view.entity, |site| {
        for candidate in found.iter_mut() {
            let (Some(food), Some(tile), LaborTarget::Forage { .. }) =
                (candidate.food_saved, candidate.tile, &candidate.target)
            else {
                continue;
            };
            if let Some(share) =
                crate::food_orders::patch_landed_share(site, &demographics.keeping, tile)
            {
                candidate.landed = Some(food * share);
            }
        }
    });
    // **A source this people promised to leave is no build's ground**: the chief offers nothing on it
    // (`docs/plan_warn_off.md` §2), whichever trigger asks.
    // Nor a source soldiers hold against it (`warn_soldiers::held_against`).
    found.retain(|candidate| {
        crate::warn_off::SourceRef::of_target(&candidate.target)
            .is_none_or(|source| !crate::warn_off::promised_or_held(world, view.faction, &source))
    });
    found
}

/// **A shortfall of a material the band can gather is carried as a keep raise**; one it cannot gather
/// makes the build ineligible (`None`).
fn keep_raises(
    cohort: &PopulationCohort,
    allocation: &LaborAllocation,
    labor: &crate::labor_config::LaborConfig,
    ladder: &LadderConfig,
    materials: &BTreeMap<String, f32>,
) -> Option<Vec<KeepRaiseState>> {
    let mut raises = Vec::new();
    for (material, need) in materials {
        let on_hand = ladder.on_hand_for_want(&cohort.stores, material, true);
        if on_hand >= *need {
            continue;
        }
        let order = allocation.order_for(material);
        let from = order
            .map(|order| order.target)
            .or_else(|| labor.band_orders.starting_target_for(material))?;
        let player_owned =
            order.is_some_and(|order| order.owner == crate::components::OrderOwner::Player);
        if !labor.band_orders.is_ordered(material) || player_owned {
            return None;
        }
        raises.push(KeepRaiseState {
            material: material.clone(),
            from,
            to: from + need.ceil() as u32,
        });
    }
    Some(raises)
}

/// **The food a turn a source build adds**, from the figures the forecast reads: a patch's `forage::rung_payoff` at the destination rung less
/// the held one, a herd's sustained MSY at the destination block less the held block at the species'
/// hunt yield. `None` where the rung adds no food (and for a deposit, which yields none).
fn source_food_gain(
    world: &World,
    labor: &crate::labor_config::LaborConfig,
    flora: &crate::flora_config::FloraConfig,
    map_seed: u64,
    target: &LaborTarget,
    rung: &RungDef,
    held_gives_nothing: bool,
) -> Option<f32> {
    let gain = match target {
        LaborTarget::Forage { tile, .. } => {
            let patch = world.resource::<ForageRegistry>().patch(*tile)?;
            let registry = world.resource::<TileRegistry>();
            let ground = world.get::<Tile>(registry.index(tile.x, tile.y)?)?;
            let composition =
                crate::forage::tile_flora_composition(flora, &labor.forage, ground, map_seed)
                    .into_owned();
            let payoff_at = |payoff| {
                crate::forage::rung_payoff(
                    patch,
                    &composition,
                    &labor.forage,
                    flora,
                    UNBOOSTED_OUTPUT,
                    payoff,
                )
            };
            let finished = crate::forage::PlantPayoff::of(rung.trait_set());
            let held = crate::forage::PlantPayoff::of(patch.standing().traits);
            // Ground the wild rung refuses (off a gathering site) gives nothing while wild: the
            // whole payoff of the destination is the gain.
            let held_gives = if held_gives_nothing && !patch.is_cultivated() {
                NO_FOOD
            } else {
                payoff_at(held)
            };
            payoff_at(finished) - held_gives
        }
        LaborTarget::Hunt { fauna_id, .. } => {
            let fauna = world.resource::<FaunaConfigHandle>().get();
            let herd = world.resource::<HerdRegistry>().find(fauna_id)?;
            let yield_per_biomass =
                crate::fauna::herd_hunt_yield(herd, &fauna).provisions_per_biomass;
            let msy_at = |payoff| crate::fauna::herd_msy_biomass_at(herd, &fauna, payoff);
            let finished = crate::fauna::HerdPayoff::of(rung.trait_set());
            let held = crate::fauna::HerdPayoff::of(herd.standing().traits);
            (msy_at(finished) - msy_at(held)) * yield_per_biomass * UNBOOSTED_OUTPUT
        }
        _ => return None,
    };
    (gain > NO_FOOD).then_some(gain)
}

/// The productivity multiplier a rung quote is struck at: the identity.
const UNBOOSTED_OUTPUT: f32 = 1.0;
/// No food added.
const NO_FOOD: f32 = 0.0;

/// "dig a storage pit": the rung's configured phrase, else its verb and its article'd name.
pub(crate) fn proposal_phrase(rung: &RungDef) -> String {
    rung.proposal_phrase.clone().unwrap_or_else(|| {
        format!(
            "{} {}",
            rung.verb.as_deref().unwrap_or("build"),
            rung.label_fallback
        )
    })
}

/// The ranking: food first, most food first; then the rest in ladder order.
fn rank(candidates: &mut [Candidate]) {
    candidates.sort_by(|a, b| {
        let food = |c: &Candidate| c.landed.or(c.food_saved).unwrap_or(f32::NEG_INFINITY);
        food(b)
            .total_cmp(&food(a))
            .then(a.ladder_order.cmp(&b.ladder_order))
            .then(a.key.cmp(&b.key))
    });
}

/// "3 idle hands" / "3 hands idle 4 turns" / "3 hands wasted for 9 turns", or "3 spare hands" where
/// nobody is idle and the free hands are the ones making spares ([`BandBench::spare_crew_total`]):
/// those are free to take the build, but they are not wasted.
fn hands_phrase(escalation: u32, idle: u32, idle_turns: u32, spare_crafters: u32) -> String {
    if idle == 0 {
        let hands = if spare_crafters == 1 { "hand" } else { "hands" };
        return format!("{spare_crafters} spare {hands}");
    }
    let hands = if idle == 1 { "hand" } else { "hands" };
    let turns = if idle_turns == 1 { "turn" } else { "turns" };
    match escalation {
        0 => format!("{idle} idle {hands}"),
        1 => format!("{idle} {hands} idle {idle_turns} {turns}"),
        _ => format!("{idle} {hands} wasted for {idle_turns} {turns}"),
    }
}

/// The lead of a proposal raised by spoiling food.
const SPOILING_LEAD: &str = "Food spoiling";

/// How many goods a storehouse reason names before it says "and more".
const REASON_GOODS_NAMED: usize = 2;

/// **WHY A STOREHOUSE**: the goods it would shelter, most weight lost first - "hide lies in the
/// open", "hide and spears lie in the open", "hide, spears and more lie in the open".
fn wearing_reason(names: &[String]) -> String {
    match names {
        [] => "goods lie in the open".to_string(),
        [one] => format!("{one} lies in the open"),
        [a, b] if names.len() == REASON_GOODS_NAMED => format!("{a} and {b} lie in the open"),
        [a, b, ..] => format!("{a}, {b} and more lie in the open"),
    }
}

/// The lead of a proposal raised by spare goods wearing out in the open (the `spoiling` trigger's
/// goods half).
const WEARING_LEAD: &str = "Goods wearing out";

/// **WHETHER THE BAND'S FOOD IS ROTTING IN A WAY A STORAGE BUILD WOULD SAVE**: a row of its own
/// `storageSaves` (the reading the storage candidates are priced from) whose lesson is known, that
/// nothing declares yet, and that saves at least `storage_build_min_saved`. The fourth trigger's
/// test; checked before the candidate list is built, so a quiet band builds none.
fn storage_would_save(
    world: &World,
    view: &BandView,
    threshold: f32,
    goods_threshold: f32,
) -> bool {
    // A tribe member's tile stores are its tribe's to propose: only its drying rack can trigger.
    let tribe_member = world
        .get_resource::<crate::tribe::TribeRegistry>()
        .is_some_and(|tribes| tribes.tribe_of(view.id).is_some());
    band_spoilage_for(world, view).is_some_and(|spoilage| {
        (!tribe_member && spoilage.actionable_goods(goods_threshold).is_some())
            || spoilage.storage_saves.iter().any(|row| {
                row.lesson_known
                    && !(tribe_member && row.tile_kept)
                    && !row.declared
                    && spoilage
                        .rung_food_saved
                        .get(&row.rung)
                        .is_some_and(|saved| *saved >= threshold)
            })
    })
}

/// "3 hands working for almost nothing" / "1 hand working for almost nothing".
fn low_yield_phrase(hands: u32) -> String {
    let noun = if hands == 1 { "hand" } else { "hands" };
    format!("{hands} {noun} working for almost nothing")
}

/// **THE HANDS WORKING FOR ALMOST NOTHING**: the take heads (kitted plus bare, never a whole keeper)
/// summed over the rows the chief lists under the FOOD order whose food per take head - the row's
/// realized headline, the forward projection, so a hunt between kills is not misread - is below
/// `band_orders.proposal_low_yield_share` of one person's meal. Player rows and other orders are not
/// counted, nor a row with no take head; `0` where the band has no headcount or no need.
///
/// **A row whose yield record is still empty (`SourceYield::ZERO`) is not judged**: no turn has worked
/// it and no seed has priced it yet - a row the chief lists in a command's restaff, or takes over the
/// turn he arrives - so its `0` says nothing about what its hands bring in. Counted, every such row
/// would raise a new-ground proposal before anyone had worked it.
fn low_yield_hands(cohort: &PopulationCohort, allocation: &LaborAllocation, share: f32) -> u32 {
    if cohort.size == 0 || cohort.last_food_need <= NO_FOOD {
        return 0;
    }
    let line = share * cohort.last_food_need / cohort.size as f32;
    allocation
        .assignments
        .iter()
        .enumerate()
        .filter(|(_, row)| {
            crate::keep_on_hand::source_key(&row.target).is_some_and(|key| {
                allocation.order_rows.get(&key).map(String::as_str)
                    == Some(crate::keep_on_hand::FOOD_KIND)
            })
        })
        // A hunt that leaves its kill pays nothing on purpose.
        .filter(|(_, row)| !crate::work_party::leaves_the_kill(&row.target, row.party.is_some()))
        .filter_map(|(index, row)| {
            let heads = row.staffing.kitted + row.staffing.bare;
            if heads == 0 {
                return None;
            }
            let yields = allocation.last_yields.get(index)?;
            if *yields == crate::components::SourceYield::ZERO {
                return None;
            }
            (yields.realized / (heads as f32) < line).then_some(heads)
        })
        .sum()
}

/// The escalation rung for `idle_turns` against the two levers.
pub fn escalation_rung(idle_turns: u32, notice: u32, wasted: u32) -> u32 {
    if idle_turns >= wasted {
        2
    } else if idle_turns >= notice {
        1
    } else {
        0
    }
}

/// The fully resolved proposal row for the chosen candidate.
#[allow(clippy::too_many_arguments)] // the pass's own readings, resolved into one row
fn resolve(
    candidate: &Candidate,
    keeper: &Keeper,
    trigger: &str,
    idle: u32,
    idle_turns: u32,
    spare_crafters: u32,
    escalation: u32,
    low_yield: u32,
    retires: &[String],
) -> ChiefProposalState {
    let mut reason = candidate
        .goods_saved
        .map(|_| wearing_reason(&candidate.goods_names))
        .or(candidate.food_saved.map(|saved| {
            if candidate.new_ground {
                format!("+{saved:.1} food a turn once tended")
            } else if matches!(
                candidate.target,
                LaborTarget::Band { .. } | LaborTarget::Tile { .. }
            ) {
                format!("{saved:.1} food a turn spoiling")
            } else {
                format!("{saved:.1} more food a turn")
            }
        }))
        .unwrap_or_default();
    if let Some(replaced) = replaces_phrase(retires) {
        if !reason.is_empty() {
            reason.push_str(", ");
        }
        reason.push_str(&replaced);
    }
    let verb = if keeper.plural { "propose" } else { "proposes" };
    let lead = if trigger == TRIGGER_FOOD_FALLING {
        "Food falling".to_string()
    } else if trigger == TRIGGER_LOW_YIELD {
        low_yield_phrase(low_yield)
    } else if trigger == TRIGGER_SPOILING && candidate.goods_saved.is_some() {
        WEARING_LEAD.to_string()
    } else if trigger == TRIGGER_SPOILING {
        SPOILING_LEAD.to_string()
    } else {
        hands_phrase(escalation, idle, idle_turns, spare_crafters)
    };
    let mut text = format!(
        "{} \u{b7} {} {verb}: {}",
        lead, keeper.subject, candidate.phrase
    );
    if !reason.is_empty() {
        text.push_str(&format!(" \u{2014} {reason}"));
    }
    if !candidate.raises.is_empty() {
        let raised: Vec<String> = candidate
            .raises
            .iter()
            .map(|raise| format!("{} keep to {}", raise.material, raise.to))
            .collect();
        text.push_str(&format!(" (raises {})", raised.join(" and ")));
    }
    ChiefProposalState {
        build_key: candidate.key.clone(),
        rung: candidate.rung_key.clone(),
        branch: candidate.branch.as_str().to_string(),
        verb: candidate.verb.clone(),
        phrase: candidate.phrase.clone(),
        has_tile: candidate.tile.is_some(),
        tile_x: candidate.tile.map_or(0, |tile| tile.x),
        tile_y: candidate.tile.map_or(0, |tile| tile.y),
        reason,
        food_saved: candidate.food_saved.unwrap_or(0.0),
        idle,
        idle_turns,
        escalation,
        keep_raises: candidate.raises.clone(),
        text,
        trigger: trigger.to_string(),
        feedable: 0,
        mouths: 0,
    }
}

/// Has the approved build finished (the improvement or source stands at or above the rung it raised)?
fn approved_completed(world: &World, band: BandId, approved: &ApprovedBuild) -> bool {
    let ladder = world.resource::<LadderConfigHandle>().get();
    if let Some(herd) = &approved.herd {
        return world
            .resource::<HerdRegistry>()
            .find(herd)
            .is_some_and(|herd| {
                herd.standing()
                    .holds_at_or_above(ladder.rung(approved.dest))
            });
    }
    let improvements = world.resource::<TileImprovementRegistry>();
    let held = match approved.tile {
        Some(tile) => improvements
            .get(tile, approved.branch)
            .map(|held| held.held_rung()),
        None => improvements
            .bands()
            .get(band, approved.branch)
            .map(|held| held.held_rung()),
    };
    if let (None, Some(tile)) = (held, approved.tile) {
        // A patch build: no tile improvement, the patch itself holds the rung.
        return world
            .resource::<ForageRegistry>()
            .patch(tile)
            .is_some_and(|patch| {
                patch
                    .standing()
                    .holds_at_or_above(ladder.rung(approved.dest))
            });
    }
    held.is_some_and(|held| ladder.at_or_above(held, approved.dest))
}

/// Is the approved build still declared (so it is still in progress)?
fn approved_declared(world: &World, view: &BandView, approved: &ApprovedBuild) -> bool {
    let source = if let Some(herd) = &approved.herd {
        BuildSource::Herd(herd.clone())
    } else {
        match (
            approved.tile,
            world
                .resource::<LadderConfigHandle>()
                .get()
                .source_kind(approved.branch),
        ) {
            (Some(tile), Some(SourceKind::Patch)) => BuildSource::Patch(tile),
            (Some(tile), _) => BuildSource::Tile {
                tile,
                branch: approved.branch,
            },
            (None, _) => BuildSource::Band {
                band: view.id,
                branch: approved.branch,
            },
        }
    };
    world
        .get::<LaborAllocation>(view.entity)
        .is_some_and(|allocation| allocation.has_build(&source))
}

/// **THE PROPOSAL PASS**, run each turn after labor (`advance_chief_proposals`) and after any command
/// that changes what a proposal rests on. `advance` is true only for the turn's own pass: it moves the
/// idle streaks and credits completed approvals; a command's refresh leaves both alone.
pub fn refresh_proposals(world: &mut World, advance: bool) {
    refresh_proposals_for(world, advance, None);
}

/// [`refresh_proposals`] for the bands of the named peoples alone (`None` is every people). A
/// command re-derives only the offers of the people that sent it; the turn's own pass runs for
/// all, so another people's offer a command made stale is cleared by the next turn.
pub fn refresh_proposals_for(
    world: &mut World,
    advance: bool,
    only: Option<&std::collections::BTreeSet<crate::orders::FactionId>>,
) {
    let bands = resident_bands(world);
    let tick = world.resource::<SimulationTick>().0;
    let labor = world.resource::<LaborConfigHandle>().get();
    let orders = &labor.band_orders;
    world.resource_scope::<ChiefProposalBook, _>(|world, mut book| {
        book.bands
            .retain(|id, _| bands.iter().any(|band| band.id == *id));
        for view in &bands {
            if only.is_some_and(|peoples| !peoples.contains(&view.faction)) {
                continue;
            }
            let (idle, spare_crafters, led, keeper, falling, low_yield) = {
                let (Some(cohort), Some(allocation)) = (
                    world.get::<PopulationCohort>(view.entity),
                    world.get::<LaborAllocation>(view.entity),
                ) else {
                    continue;
                };
                let bench = world.get::<BandBench>(view.entity);
                let workforce = BandWorkforce::resolve(Some(cohort), Some(allocation), bench);
                // Crafters making only spares are free for a build the moment one is offered.
                let spare_crafters = bench.map_or(0, BandBench::spare_crew_total);
                let name = world
                    .get::<BandName>(view.entity)
                    .map_or_else(|| format!("Band {}", view.id.0), |name| name.0.clone());
                let keeper = Keeper::of(world.get::<BandLeadership>(view.entity), &name);
                (
                    workforce.idle(),
                    spare_crafters,
                    keeper.is_some(),
                    keeper,
                    crate::food_orders::food_order_is_falling(
                        cohort,
                        allocation,
                        crate::fixed_store::reachable_food_in_world(world, view.entity),
                    ),
                    low_yield_hands(cohort, allocation, orders.proposal_low_yield_share),
                )
            };
            let state = book.bands.entry(view.id).or_default();
            if advance {
                state.idle_turns = if idle > 0 { state.idle_turns + 1 } else { 0 };
                let approved = std::mem::take(&mut state.approved);
                for build in approved {
                    if approved_completed(world, view.id, &build) {
                        state.met_builds_fresh += 1;
                    } else if approved_declared(world, view, &build) {
                        state.approved.push(build);
                    }
                }
            }
            state.deferred.retain(|_, until| *until > tick);
            state.current = None;
            state.advice = None;
            if let (true, Some(keeper)) = (led, keeper.as_ref()) {
                let reading = band_tile(
                    world,
                    world.get::<PopulationCohort>(view.entity).expect("cohort"),
                )
                .zip(world.get_resource::<SupplyNetworkConfigHandle>())
                .and_then(|(camp, supply)| {
                    let fence =
                        crate::staffing::chief_fence_tiles(world, view.entity, &supply.get());
                    crate::land_warning::read_land(world, view, camp, fence)
                });
                if let Some(reading) = reading {
                    if advance {
                        state.land_shortfall_turns = if reading.is_short() {
                            state.land_shortfall_turns + 1
                        } else {
                            0
                        };
                    }
                    if reading.is_short()
                        && state.land_shortfall_turns >= orders.land_shortfall_warn_turns
                        && !state.deferred.contains_key(LAND_SHORTFALL_KEY)
                    {
                        state.advice = Some(land_advice(keeper, &reading));
                    }
                }
            }
            // **Two triggers**: idle hands (crafters making only spares count as free), or the food order reading Falling (the one judgement
            // leadership and the wire's order line use). When both hold the idle wording wins; a
            // Falling-only proposal offers only builds that add food.
            // **A third trigger**: hands working for almost nothing on the chief's food rows, with no
            // idle hand and food not falling. It offers new ground only.
            // **A fourth trigger**: food rotting that a storage build would save, with no other trigger
            // holding. It offers storage builds only (a band or tile build whose figure is a
            // `storageSaves` row), so a busy, fed band still hears that its meat is rotting.
            let idle_trigger = idle + spare_crafters > 0;
            let low_yield_trigger = !idle_trigger && !falling && low_yield > 0;
            let spoiling_trigger = led
                && !idle_trigger
                && !falling
                && !low_yield_trigger
                && storage_would_save(
                    world,
                    view,
                    orders.storage_build_min_saved,
                    orders.storehouse_build_min_saved,
                );
            let (true, Some(keeper)) = (
                led && (idle_trigger || falling || low_yield_trigger || spoiling_trigger),
                keeper,
            ) else {
                continue;
            };
            // **The chief waits until the builds underway are full**: a build of the band's own that
            // is short of builders and could take them holds every trigger's proposal back.
            if crate::staffing::band_has_a_build_short_of_builders(world, view.entity) {
                continue;
            }
            let mut found = candidates(world, view, &bands);
            found.retain(|candidate| !state.deferred.contains_key(&candidate.key));
            if low_yield_trigger {
                found.retain(|candidate| candidate.new_ground);
            } else if spoiling_trigger {
                found.retain(|candidate| {
                    (candidate.food_saved.is_some() || candidate.goods_saved.is_some())
                        && matches!(
                            candidate.target,
                            LaborTarget::Band { .. } | LaborTarget::Tile { .. }
                        )
                });
            } else if !idle_trigger {
                found.retain(|candidate| candidate.food_saved.is_some_and(|saved| saved > NO_FOOD));
            }
            rank(&mut found);
            // **The gate is the deal**: the best build is offered only if the band, with it declared as the newest job,
            // holds every build the chief took on in full once the turn's own deal has run. A new-ground offer the pool
            // alone refuses may retire the poorest food sites to free its crew ([`retirement_for`]).
            state.retires.clear();
            if let Some(best) = found.first() {
                if !offer_is_held_in_full(world, view, best, &[]) {
                    match retirement_for(world, view, best) {
                        Some(retires) => state.retires = retires,
                        None => continue,
                    }
                }
            }
            if let Some(best) = found.first() {
                let (trigger, escalation) = if idle_trigger {
                    (
                        TRIGGER_IDLE,
                        escalation_rung(
                            state.idle_turns,
                            orders.proposal_idle_turns_notice,
                            orders.proposal_idle_turns_wasted,
                        ),
                    )
                } else if falling {
                    (TRIGGER_FOOD_FALLING, FALLING_ESCALATION)
                } else if low_yield_trigger {
                    (TRIGGER_LOW_YIELD, LOW_YIELD_ESCALATION)
                } else {
                    (TRIGGER_SPOILING, SPOILING_ESCALATION)
                };
                state.current = Some(resolve(
                    best,
                    &keeper,
                    trigger,
                    idle,
                    state.idle_turns,
                    spare_crafters,
                    escalation,
                    low_yield,
                    &state.retires,
                ));
            }
        }
    });
}

/// **WHETHER THE BAND HOLDS THE CANDIDATE IN FULL BESIDE EVERY JOB ALREADY UNDERWAY**: the candidate is declared on a
/// copy of the band's allocation as the chief's newest build (a new patch's row staged and listed as approving would)
/// and the turn's own deal is run over it ([`crate::staffing::builds_held_in_full`]). A band or tile build is
/// priced the same way: the gate places its improvement on a copy of the registry, so its keeper is in the deal.
fn offer_is_held_in_full(
    world: &World,
    view: &BandView,
    candidate: &Candidate,
    retires: &[String],
) -> bool {
    match offered_allocation(world, view, candidate, retires) {
        Some(allocation) => crate::staffing::builds_held_in_full(world, view.entity, allocation),
        None => true,
    }
}

/// **THE CHIEF FOOD ROWS A NEW-GROUND OFFER MAY RETIRE**: the chief's committed forage and hunt rows (listed under the
/// food order) that are not pinned (no party out, no cargo walking home, no build on
/// the source) and stand on no improvement (a tended patch or a tamed herd, which the chief never retires) and carry no build site's harvest crew, with their sustainable yield, poorest first.
fn retirable_food_rows(
    allocation: &LaborAllocation,
    sources: &crate::take_claims::ClaimSources<'_>,
    no_farther_than: Option<(&crate::staffing::CampSite, u32)>,
) -> Vec<(String, f32)> {
    let mut rows: Vec<(String, f32)> = allocation
        .assignments
        .iter()
        .enumerate()
        .filter(|(_, row)| {
            matches!(
                row.target,
                LaborTarget::Forage { .. } | LaborTarget::Hunt { .. }
            )
        })
        .filter_map(|(index, row)| {
            let key = crate::keep_on_hand::source_key(&row.target)?;
            let listed = allocation.order_rows.get(&key).map(String::as_str)
                == Some(crate::keep_on_hand::FOOD_KIND);
            let free = !crate::food_orders::source_pinned(allocation, &row.target)
                && !crate::food_orders::row_is_improvement(sources, &row.target)
                && !allocation.keep_build_sites.contains_key(&key);
            // Hands go to the closest site first, so a row farther than every build the gate holds in full
            // (the new one and the chief's earlier ones) holds no hand any of them is owed: only rows no
            // farther than the farthest of them free hands.
            let nearer = no_farther_than.is_none_or(|(camp, site_distance)| {
                crate::systems::party_source_position(&row.target, sources.herds)
                    .is_some_and(|at| camp.distance_to(at) <= site_distance)
            });
            let sustainable = allocation.last_yields.get(index)?.sustainable;
            (listed && free && nearer).then_some((key, sustainable))
        })
        .collect();
    rows.sort_by(|a, b| a.1.total_cmp(&b.1).then_with(|| a.0.cmp(&b.0)));
    rows
}

/// Remove the chief food rows named by `keys` from the allocation: the row, its listing and its place in the
/// chief's roster, so the hands they held are free for the build taken on after.
fn retire_food_rows(allocation: &mut LaborAllocation, keys: &[String]) {
    for key in keys {
        let target = allocation
            .assignments
            .iter()
            .find(|row| crate::keep_on_hand::source_key(&row.target).as_ref() == Some(key))
            .map(|row| row.target.clone());
        if let Some(target) = target {
            allocation.drop_source_row(&target);
        }
        allocation.order_rows.remove(key);
        allocation.handed_rows.remove(key);
    }
}

/// **WHICH POOR FOOD SITES A NEW-GROUND OFFER RETIRES TO BE CREWED**, for an offer the pool alone refuses: the fewest
/// of the chief's retirable food rows, lowest sustainable yield first and whole rows only, whose retirement lets the
/// deal hold the build in full ([`offer_is_held_in_full`] over the allocation without them). Only rows whose summed
/// sustainable yield is below the planted field's expected yield (`Candidate::food_saved`, the "+N food a turn once tended" the offer states; `landed` reads 0 for an off-site wild patch)
/// may go; if those cannot free enough hands there is no set. `None` for any build that is not new ground.
fn retirement_for(world: &World, view: &BandView, candidate: &Candidate) -> Option<Vec<String>> {
    if !candidate.new_ground {
        return None;
    }
    let field_yield = candidate.food_saved?;
    let allocation = world.get::<LaborAllocation>(view.entity)?;
    let camp = crate::staffing::camp_of(world, view.entity);
    let rows = crate::take_claims::with_world_sources(world, view.faction, |sources| {
        let farthest_build = camp.as_ref().map(|camp| {
            let held = allocation
                .builds
                .iter()
                .filter_map(|build| crate::staffing::build_site_tile(&build.source, sources.herds));
            let farthest = held
                .chain(candidate.tile)
                .map(|tile| camp.distance_to(tile))
                .max()
                .unwrap_or_default();
            (camp, farthest)
        });
        retirable_food_rows(allocation, sources, farthest_build)
    });
    let mut within = 0;
    let mut total = 0.0;
    for (_, sustainable) in &rows {
        total += sustainable;
        if total >= field_yield {
            break;
        }
        within += 1;
    }
    let keys = |count: usize| -> Vec<String> {
        rows[..count].iter().map(|(key, _)| key.clone()).collect()
    };
    if within == 0 || !offer_is_held_in_full(world, view, candidate, &keys(within)) {
        return None;
    }
    // The fewest rows that free enough hands: retiring more rows only frees more, so the count is searched by halving.
    let (mut lacking, mut enough) = (0, within);
    while enough - lacking > 1 {
        let mid = (lacking + enough) / 2;
        if offer_is_held_in_full(world, view, candidate, &keys(mid)) {
            enough = mid;
        } else {
            lacking = mid;
        }
    }
    Some(keys(enough))
}

/// "replaces forage at 18,32 and 22,33" for the rows an offer retires (`None` for none).
fn replaces_phrase(retires: &[String]) -> Option<String> {
    let sites: Vec<String> = retires
        .iter()
        .map(|key| match key.split_once(':') {
            Some(("f", at)) => format!("forage at {at}"),
            Some(("h", herd)) => format!("the hunt of {herd}"),
            _ => key.clone(),
        })
        .collect();
    let (last, rest) = sites.split_last()?;
    Some(if rest.is_empty() {
        format!("replaces {last}")
    } else {
        format!("replaces {} and {last}", rest.join(", "))
    })
}

/// **THE ALLOCATION THE OFFER'S GATE DEALS**: the band's own with the candidate declared as the chief's newest build
/// (a new patch's row staged and listed as approving would). `None` where the candidate declares nothing.
fn offered_allocation(
    world: &World,
    view: &BandView,
    candidate: &Candidate,
    retires: &[String],
) -> Option<LaborAllocation> {
    let source = source_of(&candidate.target)?;
    let mut allocation = world.get::<LaborAllocation>(view.entity).cloned()?;
    retire_food_rows(&mut allocation, retires);
    if candidate.places_its_row() {
        allocation.set_staffed_row(candidate.target.clone(), None, None);
        if let (Some(key), Some(kind)) = (
            crate::keep_on_hand::source_key(&candidate.target),
            chiefs_order_kind_of_row(world, view.faction, view.entity, &candidate.target),
        ) {
            if allocation.chief_owns(kind) {
                crate::keep_on_hand::claim_row(&mut allocation, &key, kind);
            }
        }
    }
    if !allocation.declare_build(source.clone(), BuildJob::Climb(candidate.dest)) {
        return None;
    }
    Some(allocation)
}

/// The Population-chain system: see the module documentation. Exclusive because the gates read the
/// world through a [`crate::build_gates::GateScene`] and the pass writes the book.
pub fn advance_chief_proposals(world: &mut World) {
    refresh_proposals(world, true);
}

/// **THE OFFERS, JUDGED ON THE STAFFING THE PLAYER SEES**: the turn's last restaff (`restaff_freed_hands`) can move
/// hands after [`advance_chief_proposals`] gated the offers, and the gate judges the deal the approval and the next turn
/// run on the staffing it reads. This pass gates them again once the staffing is final, so the offer on the frame is the
/// one the deal holds. It moves no idle streak and credits no approval (that is the turn's own pass).
pub fn regate_chief_proposals(world: &mut World) {
    refresh_proposals(world, false);
}

/// A proposal that has been checked against the world as it stands now, ready to commit.
pub struct Approval {
    view_entity: Entity,
    candidate: Candidate,
    /// The chief food rows the offer retires (source keys), as the book held them when the player answered.
    retires: Vec<String>,
}

impl Approval {
    /// The allocation the offer's gate dealt for this build ([`offered_allocation`]).
    pub fn gate_allocation(&self, world: &World) -> Option<LaborAllocation> {
        let cohort = world.get::<PopulationCohort>(self.view_entity)?;
        let view = BandView {
            entity: self.view_entity,
            id: *world.get::<BandId>(self.view_entity)?,
            faction: cohort.faction,
            forage_rows: Vec::new(),
        };
        offered_allocation(world, &view, &self.candidate, &self.retires)
    }

    /// For a build on a source the band already works (a patch, a herd, a deposit): the row's target
    /// and the rung to raise. The caller declares it through the path a player's `build <verb>` on that
    /// source takes and then calls [`commit_approval`] with `declared = true`. `None` for a band or tile
    /// improvement, which [`commit_approval`] declares itself.
    pub fn source_build(&self) -> Option<(&LaborTarget, RungId)> {
        if self.candidate.new_ground {
            return None;
        }
        match self.candidate.target {
            LaborTarget::Band { .. } | LaborTarget::Tile { .. } => None,
            _ => Some((&self.candidate.target, self.candidate.dest)),
        }
    }
}

/// **CHECK THE BAND'S PROPOSAL AGAINST THE WORLD AS IT STANDS** (the offer may be stale): the band is
/// the faction's, it has a proposal, and the chosen build is still a candidate through the gates.
pub fn prepare_approval(
    world: &mut World,
    faction: FactionId,
    band: BandId,
) -> Result<Approval, String> {
    let view = resident_bands(world)
        .into_iter()
        .find(|view| view.id == band && view.faction == faction)
        .ok_or_else(|| format!("Band {} is not one of your people.", band.0))?;
    let key = world
        .resource::<ChiefProposalBook>()
        .current(band)
        .map(|proposal| proposal.build_key.clone())
        .ok_or_else(|| "Nobody is proposing a build for that band.".to_string())?;
    let retires = world
        .resource::<ChiefProposalBook>()
        .bands
        .get(&band)
        .map(|state| state.retires.clone())
        .unwrap_or_default();
    let all = resident_bands(world);
    let candidate = candidates(world, &view, &all)
        .into_iter()
        .find(|candidate| candidate.key == key)
        .ok_or_else(|| "That build is no longer possible.".to_string())?;
    Ok(Approval {
        view_entity: view.entity,
        candidate,
        retires,
    })
}

/// **COMMIT AN APPROVAL**: declare a band or tile build as a player's declaration would (a source build
/// was already declared by the caller, `declared`), raise the keep orders the proposal carries, track
/// the build for the order-met credit and say so on the feed.
pub fn commit_approval(
    world: &mut World,
    faction: FactionId,
    band: BandId,
    approval: &Approval,
    declared: bool,
) -> Result<(), String> {
    let candidate = &approval.candidate;
    let entity = approval.view_entity;
    let ladder = world.resource::<LadderConfigHandle>().get();
    let tick = world.resource::<SimulationTick>().0;
    let subject = {
        let name = world
            .get::<BandName>(entity)
            .map_or_else(|| format!("Band {}", band.0), |name| name.0.clone());
        Keeper::of(world.get::<BandLeadership>(entity), &name)
            .map(|keeper| keeper.subject)
            .unwrap_or(name)
    };
    if !declared {
        // The rows the offer retires go first, so their hands are free when the build is taken on.
        if let Some(mut allocation) = world.get_mut::<LaborAllocation>(entity) {
            retire_food_rows(&mut allocation, &approval.retires);
        }
        {
            let mut improvements = world.resource_mut::<TileImprovementRegistry>();
            match &candidate.target {
                LaborTarget::Band { band, branch } => {
                    improvements.bands_mut().place(*band, *branch, &ladder);
                }
                LaborTarget::Tile { tile, branch } => {
                    improvements.place_owned(
                        *tile,
                        *branch,
                        faction,
                        Some(crate::tile_improvement::StoreOwner::Band(band)),
                        &ladder,
                    );
                }
                // A patch the band holds no row on: the row is staged below as a player's row.
                LaborTarget::Forage { .. } if candidate.new_ground => {}
                _ => return Err("That build has no place to stand.".to_string()),
            }
        }
        let source = source_of(&candidate.target)
            .ok_or_else(|| "That build has no place to stand.".to_string())?;
        let key = crate::keep_on_hand::source_key(&candidate.target)
            .ok_or_else(|| "That build has no place to stand.".to_string())?;
        let order_kind = chiefs_order_kind_of_row(world, faction, entity, &candidate.target);
        let Some(mut allocation) = world.get_mut::<LaborAllocation>(entity) else {
            return Err("That band has no work to direct.".to_string());
        };
        allocation.set_staffed_row(candidate.target.clone(), None, None);
        // A new row the chief's order of its kind covers is HIS, as "Hand it to <leader>" makes it:
        // listed under the order and handed, so his pass never retires it. Under a player-owned
        // order it stays the player's row.
        if let Some(kind) = order_kind.filter(|kind| allocation.chief_owns(kind)) {
            crate::keep_on_hand::claim_row(&mut allocation, &key, kind);
        }
        if !allocation.declare_build(source, BuildJob::Climb(candidate.dest)) {
            return Err("That build could not be declared.".to_string());
        }
    }
    if let Some(mut allocation) = world.get_mut::<LaborAllocation>(entity) {
        for raise in &candidate.raises {
            let priority = allocation
                .order_for(&raise.material)
                .map(|order| order.priority)
                .unwrap_or_default();
            crate::keep_on_hand::set_order(&mut allocation, &raise.material, raise.to, priority);
        }
    }
    let note = ladder.rung(candidate.dest).label.to_lowercase();
    let herd = match &candidate.target {
        LaborTarget::Hunt { fauna_id, .. } => Some(fauna_id.clone()),
        _ => None,
    };
    let credited = !matches!(candidate.target, LaborTarget::Extract { .. });
    world.resource_scope::<ChiefProposalBook, _>(|_, mut book| {
        if credited {
            book.bands
                .entry(band)
                .or_default()
                .approved
                .push(ApprovedBuild {
                    branch: candidate.branch,
                    dest: candidate.dest,
                    tile: candidate.tile,
                    herd,
                });
        }
    });
    world.resource_mut::<CommandEventLog>().push(
        CommandEventEntry::new(
            tick,
            CommandEventKind::Extraction,
            faction,
            format!("{subject}: {} begins ({note}).", candidate.phrase),
            Some(format!(
                "status=applied action=approve_proposal build={}",
                candidate.key
            )),
        )
        .with_band(band),
    );
    refresh_proposals(world, false);
    Ok(())
}

/// **THE ORDER A PROBED SOURCE BELONGS TO**, by what a unit of biomass is worth as food against as
/// fodder. The rates, not `per_hand x rate`: a patch off a gathering site probes `per_hand == 0`
/// (nothing is gathered from it today), which would read every such patch as food.
fn order_kind_of_probe(probe: &crate::staffing::SourceProbe) -> &'static str {
    crate::food_orders::product_kind(probe.food_rate, probe.fodder_rate)
}

/// **THE ORDER KIND A NEW SOURCE ROW SERVES**: a forage patch or herd by the chief's own food-or-fodder
/// rule (`food_orders::product_kind` over the probe's food and fodder rates), a new row
/// is only ever a forage patch here; `None` for any other target, which no order lists.
pub fn chiefs_order_kind_of_row(
    world: &World,
    faction: FactionId,
    entity: bevy::prelude::Entity,
    target: &LaborTarget,
) -> Option<&'static str> {
    match target {
        LaborTarget::Forage { .. } | LaborTarget::Hunt { .. } => {
            probed_order_kind_of_row(world, faction, entity, target)
                .or(Some(crate::keep_on_hand::FOOD_KIND))
        }
        _ => None,
    }
}

/// [`chiefs_order_kind_of_row`] with no fallback: `None` where the source cannot be probed.
pub fn probed_order_kind_of_row(
    world: &World,
    faction: FactionId,
    entity: bevy::prelude::Entity,
    target: &LaborTarget,
) -> Option<&'static str> {
    let kit = world.get::<crate::components::BandEquipment>(entity)?;
    let hands = world
        .get::<crate::components::PopulationCohort>(entity)?
        .work_pool();
    crate::take_claims::with_world_sources(world, faction, |sources| {
        let refill = sources.labor.keep_on_hand_refill_turns as f32;
        let crew = crate::food_orders::probe_crew(hands);
        let probe = crate::staffing::probe_source(sources, kit, target, crew, refill)?;
        Some(order_kind_of_probe(&probe))
    })
}

/// **APPROVE THE CHIEF'S BUILD PROPOSAL - THE WHOLE OF WHAT THE PLAYER'S CLICK DOES**, the one function the
/// server's `approve_proposal` command and the tests both run: [`prepare_approval`] (the proposal may be
/// stale), the build declared on every band already working a source the offer builds on (the path a player's
/// `build <verb>` takes; a band or tile improvement is declared by the commit), [`commit_approval`] (which raises
/// the keep orders the offer carries), then the band restaffed and reseeded so the builders show at once and the
/// next offer is made. `Err` carries the sentence the player is told; nothing is changed when it is returned
/// before the commit.
pub fn approve_proposal(world: &mut World, faction: FactionId, band: BandId) -> Result<(), String> {
    let approval = prepare_approval(world, faction, band)?;
    let declared = if let Some((target, dest)) = approval.source_build() {
        let (target, dest) = (target.clone(), dest);
        if crate::labor_commands::queue_build_on_working_bands(
            world,
            faction,
            &target,
            BuildJob::Climb(dest),
        ) == 0
        {
            return Err("No band of yours works that source any more.".to_string());
        }
        true
    } else {
        false
    };
    commit_approval(world, faction, band, &approval, declared)?;
    // **A player's approval puts the band's hands on that source**: a promise to leave it is broken
    // (`docs/plan_warn_off.md` §2), once the approval has stood.
    if let Some(source) = crate::warn_off::SourceRef::of_target(&approval.candidate.target) {
        crate::warn_dealings::break_promise_if_any(world, faction, &source);
    }
    if let Some(entity) = resident_bands(world)
        .iter()
        .find(|view| view.id == band && view.faction == faction)
        .map(|view| view.entity)
    {
        crate::yield_seed::restaff_and_reseed(world, entity);
    }
    refresh_proposals(world, false);
    Ok(())
}

/// **"NOT NOW"** (`defer_proposal <faction> <band> <build-key>`): hide that build for
/// `band_orders.proposal_not_now_turns` turns.
pub fn defer_proposal(
    world: &mut World,
    faction: FactionId,
    band: BandId,
    key: &str,
) -> Result<(), String> {
    let owned = resident_bands(world)
        .iter()
        .any(|view| view.id == band && view.faction == faction);
    if !owned {
        return Err(format!("Band {} is not one of your people.", band.0));
    }
    let tick = world.resource::<SimulationTick>().0;
    let turns = u64::from(
        world
            .resource::<LaborConfigHandle>()
            .get()
            .band_orders
            .proposal_not_now_turns,
    );
    world.resource_scope::<ChiefProposalBook, _>(|_, mut book| {
        book.bands
            .entry(band)
            .or_default()
            .deferred
            .insert(key.to_string(), tick + turns);
    });
    refresh_proposals(world, false);
    Ok(())
}

#[cfg(test)]
mod order_kind_tests {
    use super::*;
    use crate::keep_on_hand::{FODDER_KIND, FOOD_KIND};
    use crate::staffing::SourceProbe;

    /// A probe of an off-site wild patch: nothing is gathered from it today (`per_hand == 0`), so
    /// only the rates say what it is for.
    fn off_site_probe(food_rate: f32, fodder_rate: f32) -> SourceProbe {
        SourceProbe {
            viable: true,
            sustainable: 0.0,
            cap: 0.0,
            per_hand: 0.0,
            hold_crew: 0,
            bare_can_work: true,
            food_rate,
            fodder_rate,
        }
    }

    /// The storehouse's reason names up to two goods, most weight lost first, then "and more".
    #[test]
    fn a_storehouse_reason_names_up_to_two_goods() {
        let names = |list: &[&str]| list.iter().map(|n| n.to_string()).collect::<Vec<_>>();
        assert_eq!(wearing_reason(&names(&["hide"])), "hide lies in the open");
        assert_eq!(
            wearing_reason(&names(&["hide", "spears"])),
            "hide and spears lie in the open"
        );
        assert_eq!(
            wearing_reason(&names(&["hide", "spears", "wood"])),
            "hide, spears and more lie in the open"
        );
    }

    #[test]
    fn a_fodder_dominant_off_site_patch_classifies_as_fodder() {
        assert_eq!(order_kind_of_probe(&off_site_probe(0.2, 1.0)), FODDER_KIND);
        assert_eq!(order_kind_of_probe(&off_site_probe(1.0, 0.2)), FOOD_KIND);
        assert_eq!(order_kind_of_probe(&off_site_probe(0.5, 0.5)), FOOD_KIND);
    }

    fn ranked_candidate(key: &str, food: f32, landed: Option<f32>) -> Candidate {
        let branch = BranchId::new("plant");
        Candidate {
            key: key.to_string(),
            branch,
            dest: RungId::new(branch, "tended"),
            tile: Some(UVec2::new(1, 1)),
            target: LaborTarget::Forage {
                tile: UVec2::new(1, 1),
                floor: crate::DEFAULT_ESCAPEMENT_FLOOR,
                species: None,
                take_species: crate::components::TakeSelection::EVERYTHING,
            },
            ladder_order: (0, 0),
            food_saved: Some(food),
            goods_saved: None,
            goods_names: Vec::new(),
            landed,
            raises: Vec::new(),
            phrase: String::new(),
            rung_key: String::new(),
            verb: String::new(),
            new_ground: true,
        }
    }

    /// **A FAR SITE LOSES TO A NEAR ONE OF SIMILAR LAND** - the ranking reads what the improved site
    /// brings home after the walk, not its raw yield.
    #[test]
    fn the_next_build_site_is_ranked_by_what_it_brings_home_after_the_walk() {
        let mut found = vec![
            // A richer site far out: most of what a hand cuts never lands.
            ranked_candidate("far", 10.0, Some(1.0)),
            ranked_candidate("near", 6.0, Some(6.0)),
        ];
        rank(&mut found);
        assert_eq!(found[0].key, "near");
        // With no landed figure (a build that is not on a patch) the raw gain ranks.
        let mut found = vec![
            ranked_candidate("a", 2.0, None),
            ranked_candidate("b", 5.0, None),
        ];
        rank(&mut found);
        assert_eq!(found[0].key, "b");
    }
}
