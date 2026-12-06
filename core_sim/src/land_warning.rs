//! **THE CHIEF'S LAND WARNING** - advice, never an action (`.claude/rules/core_sim/leadership.md`, "The
//! chief warns when the land cannot feed everyone").
//!
//! The ceiling is the sum, over the food sites INSIDE THE CHIEF'S FENCE, of each site's steady take at the
//! best rung the band can reach with the knowledge it HAS: a rung already built counts, a build in progress
//! counts at its finished yield, a known rung nobody has started counts as if built, and a rung whose
//! lesson is not learned does not count. The need is what the band eats in a turn. When the ceiling stays
//! under the need for `land_shortfall_warn_turns` turns running the chief publishes "Our land can't feed us
//! all. It feeds about F of our N."; it clears when the ceiling covers the need. Where the land COULD feed
//! everyone once improved there is no warning - the chief proposes the build instead.

use bevy::ecs::world::World;
use bevy::math::UVec2;

use crate::chief_proposals::BandView;
use crate::components::{BuildJob, BuildSource, LaborAllocation, PopulationCohort, Tile};
use crate::fauna_config::FaunaConfigHandle;
use crate::flora_config::FloraConfigHandle;
use crate::intensification::{knows, LadderConfig, LadderConfigHandle, RungDef, SourceKind};
use crate::labor_config::LaborConfigHandle;
use crate::resources::{DiscoveryProgressLedger, SimulationConfig, TileRegistry};

/// The productivity multiplier a rung's quote is struck at: the identity.
const UNBOOSTED_OUTPUT: f32 = 1.0;
/// What a band with no food need is owed: nothing, so it is never short.
const NO_NEED: f32 = 0.0;

/// **WHAT THE LAND IN REACH CAN FEED**: the food a turn the sites inside `fence` give at the best rung
/// the band reaches, against what the band eats.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct LandReading {
    /// Food a turn the land gives, improved as far as the band's knowledge reaches.
    pub ceiling: f32,
    /// Food a turn the band eats.
    pub need: f32,
    /// People in the band.
    pub mouths: u32,
}

impl LandReading {
    /// Whether the land falls short of the need.
    pub fn is_short(&self) -> bool {
        self.need > NO_NEED && self.ceiling < self.need
    }

    /// How many of the band's mouths the land feeds, rounded down.
    pub fn feedable(&self) -> u32 {
        if self.need <= NO_NEED {
            return self.mouths;
        }
        ((self.ceiling / self.need) * self.mouths as f32)
            .floor()
            .max(0.0) as u32
    }
}

/// Whether `rung` of a source counts for the ceiling: built or in progress at or above it, or known with
/// every rung beneath it counting too (`beneath_counts`).
fn rung_counts(
    ladder: &LadderConfig,
    rung: &RungDef,
    held: impl Fn(&RungDef) -> bool,
    declared: Option<crate::intensification::RungId>,
    known: bool,
    beneath_counts: bool,
) -> bool {
    held(rung)
        || declared.is_some_and(|dest| ladder.at_or_above(dest, rung.rung_id()))
        || (beneath_counts && known)
}

/// Read the land inside `fence` of the band's camp. `None` where the band has no camp or cohort.
pub(crate) fn read_land(
    world: &World,
    view: &BandView,
    camp: UVec2,
    fence: u32,
) -> Option<LandReading> {
    let cohort = world.get::<PopulationCohort>(view.entity)?;
    let allocation = world.get::<LaborAllocation>(view.entity)?;
    let ladder = world.resource::<LadderConfigHandle>().get();
    let labor = world.resource::<LaborConfigHandle>().get();
    let flora = world.resource::<FloraConfigHandle>().get();
    let fauna = world.resource::<FaunaConfigHandle>().get();
    let sim_config = world.resource::<SimulationConfig>();
    let registry = world.resource::<TileRegistry>();
    let ledger = world.resource::<DiscoveryProgressLedger>();
    let visibility = world.get_resource::<crate::visibility::VisibilityLedger>();
    let sites = world.get_resource::<crate::FoodSiteRegistry>();
    let threshold = ladder.knowledge.completion_threshold;
    let distance = |tile: UVec2| {
        crate::grid_utils::hex_distance_wrapped(
            camp,
            tile,
            registry.width,
            sim_config.map_topology.wrap_horizontal,
        )
    };
    let discovered = |tile: UVec2| {
        !sim_config.fog_enabled
            || visibility.is_some_and(|ledger| ledger.is_discovered(view.faction, tile.x, tile.y))
    };
    let knows_rung = |rung: &RungDef| {
        rung.unlock_discovery_id()
            .is_none_or(|id| knows(ledger, view.faction, id, threshold))
    };
    let mut ceiling = 0.0_f32;

    // The plant web: every patch in reach, at its best counted rung.
    let patch_rungs = ladder.rungs_of(ladder.branch_of_kind(SourceKind::Patch));
    for (tile, patch) in world
        .resource::<crate::forage::ForageRegistry>()
        .patches
        .iter()
    {
        if distance(*tile) > fence || !discovered(*tile) {
            continue;
        }
        let Some(ground) = registry
            .index(tile.x, tile.y)
            .and_then(|entity| world.get::<Tile>(entity))
        else {
            continue;
        };
        if !patch.is_cultivated()
            && crate::forage::wild_ground_refuses_gathering(
                &ladder,
                &labor.forage,
                ground,
                sites.is_some_and(|sites| sites.is_site(*tile)),
            )
        {
            continue;
        }
        let composition = crate::forage::tile_flora_composition(
            &flora,
            &labor.forage,
            ground,
            sim_config.map_seed,
        )
        .into_owned();
        let declared = match allocation
            .build_declaration(&BuildSource::Patch(*tile))
            .map(|entry| &entry.declared)
        {
            Some(BuildJob::Climb(dest)) => Some(*dest),
            _ => None,
        };
        let mut beneath_counts = true;
        let mut best = 0.0_f32;
        for rung in &patch_rungs {
            let counts = rung_counts(
                &ladder,
                rung,
                |rung| patch.standing().holds_at_or_above(rung),
                declared,
                knows_rung(rung)
                    && crate::build_gates::plant_rung_site_refusal(
                        world,
                        view.faction,
                        rung.rung_id(),
                        *tile,
                    )
                    .is_none(),
                beneath_counts,
            ) || ladder
                .root_of(rung.branch)
                .is_some_and(|root| root.rung_id() == rung.rung_id());
            beneath_counts = counts;
            if !counts {
                break;
            }
            best = best.max(crate::forage::rung_payoff(
                patch,
                &composition,
                &labor.forage,
                &flora,
                UNBOOSTED_OUTPUT,
                crate::forage::PlantPayoff::of(rung.trait_set()),
            ));
        }
        ceiling += best;
    }

    // The animal web: every huntable herd in reach.
    let herd_rungs = ladder.rungs_of(ladder.branch_of_kind(SourceKind::Herd));
    for herd in world.resource::<crate::fauna::HerdRegistry>().entries() {
        let herbivore = fauna
            .species_by_display(&herd.species)
            .is_some_and(|def| def.diet == crate::fauna_config::Diet::Herbivore);
        let at = herd.position();
        if !herbivore
            || distance(at) > fence
            || (sim_config.fog_enabled
                && !visibility.is_some_and(|ledger| ledger.is_visible(view.faction, at.x, at.y)))
        {
            continue;
        }
        let per_biomass = crate::fauna::herd_hunt_yield(herd, &fauna).provisions_per_biomass;
        let declared = match allocation
            .build_declaration(&BuildSource::Herd(herd.id.clone()))
            .map(|entry| &entry.declared)
        {
            Some(BuildJob::Climb(dest)) => Some(*dest),
            _ => None,
        };
        let mut beneath_counts = true;
        let mut best = 0.0_f32;
        for rung in &herd_rungs {
            let counts = rung_counts(
                &ladder,
                rung,
                |rung| herd.standing().holds_at_or_above(rung),
                declared,
                knows_rung(rung),
                beneath_counts,
            ) || ladder
                .root_of(rung.branch)
                .is_some_and(|root| root.rung_id() == rung.rung_id());
            beneath_counts = counts;
            if !counts {
                break;
            }
            best = best.max(
                crate::fauna::herd_msy_biomass_at(
                    herd,
                    &fauna,
                    crate::fauna::HerdPayoff::of(rung.trait_set()),
                ) * per_biomass
                    * UNBOOSTED_OUTPUT,
            );
        }
        ceiling += best;
    }

    Some(LandReading {
        ceiling,
        need: cohort.last_food_need,
        mouths: cohort.size,
    })
}
