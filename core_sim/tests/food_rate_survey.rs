//! **FLORA VS FAUNA, FOOD PER WORKER, RUNG BY RUNG** — a printing probe, not a balance test.
//!
//! ```text
//! cargo test -p core_sim --test food_rate_survey -- --ignored --nocapture
//! ```
//!
//! It answers one comparative question: where do the two food webs' per-worker curves sit today, as
//! **rung pairs** — wild hunt vs forage, tame vs tended, pen vs field — for a band that owns its kit?
//! Every cell is a **settled** rate: the source is seated at the operating point the shipped floor
//! leaves it at (`floor · K`), driven through the sim's own take path for [`WARMUP_TURNS`], and then
//! averaged over [`MEASURED_TURNS`] more, so neither the whole-animal quantum nor the wound ledger's
//! carry shows as a lump.
//!
//! - **The animal web** is settled on the shipped projection's own step (`HuntProjection`, which
//!   `project_realized_hunt` loops), Logistics regrowth first, the shipped order — the take's
//!   expectation, each turn's kill averaged over the retreat's outcomes. Its binding-stage column is
//!   read off `hunt_take` itself, drawn at the live take's own seed. See `settle_hunt`.
//! - **The plant web** is driven through `project_realized_forage`, whose loop body is the one
//!   `forage_take` the turn pays through; a gather is continuous, so the projection *is* the take.
//!
//! **Every improved-rung cell is printed twice: the shipped config, and "was" — commit
//! [`WAS_COMMIT`]** ([`was_fauna`], [`was_labor`]), rebuilt in-process by putting the trial's levers
//! back on a clone, so the comparison survives the JSON moving. Wild forage has no lever in the trial,
//! so its rows carry one reading.
//!
//! **The band is STOCKED** — `EquipmentConfig::for_a_stocked_fixture`, one party's worth of every item
//! plus the half-again reserve — because a shipped spawn owns nothing (`start_stock_fraction 0.0`).
//! **Every worker is local** (inside the apron): no caravan, no walk.

use core_sim::shipped;
use std::sync::Arc;

use bevy::math::UVec2;
use core_sim::{
    build_work_per_worker_turn, forage_provisions, herd_default_hunt_kit, herd_density_gain,
    herd_destination_capacity, herd_ecology, herd_space_capacity, herd_standing_provisions,
    herd_upkeep_demand, hunt_take, patch_carrying_capacity, patch_composition, patch_ecology,
    patch_provisions_per_biomass_taking, patch_upkeep_demand, project_realized_forage,
    regrow_biomass, retreat_seed, selected_biomass_share, sustainable_yield, BandEquipment,
    CombatConfig, CreaturesConfig, DemographicsConfig, EquipmentConfig, FactionId, FaunaConfig,
    FloraConfig, FloraShare, ForagePatch, GrazePatch, GrazeRegistry, Herd, HuntDraw,
    HuntProjection, HuntTakeBound, HuntingParty, KitChoice, KitCoverage, LaborConfig, LadderConfig,
    PartyResolution, PreyDatum, ProjectionStart, Quarry, RungId, SpeciesDef, TakeSelection,
    DEFAULT_ESCAPEMENT_FLOOR, NO_BUILD_GEAR,
};
use sim_runtime::TerrainType;

mod common;
/// The pinned realization seed and tile — the same pin every plant harness quotes against.
use common::reference_basket as basket;

// ---------------------------------------------------------------------------------------------
// Measurement choices — none of these is a gameplay lever.
// ---------------------------------------------------------------------------------------------

/// Turns driven before anything is counted, so the seated stock and the wound ledger settle.
const WARMUP_TURNS: u32 = 100;
/// Turns averaged after the warm-up.
const MEASURED_TURNS: u32 = 300;
/// The crews the wild rung is priced at.
const CREWS: [u32; 3] = [1, 3, 5];
/// The crews the improved rungs are priced at.
const RUNG_CREWS: [u32; 2] = [3, 5];
/// The crew whose binding stage a row names.
const BOUND_CREW: u32 = 3;
/// Neutral band productivity, so every row is the source's own figure.
const UNIT_OUTPUT_MULTIPLIER: f32 = 1.0;
/// A full growing season.
const FULL_SEASONAL_WEIGHT: f32 = 1.0;
/// The faction that owns every improvement this probe seats.
const SURVEY_FACTION: FactionId = FactionId(0);
/// A herd fixture's route: one tile, because nothing here moves.
const FIXTURE_TILES: [UVec2; 1] = [UVec2::new(1, 1)];
/// The synthetic map a footprint disk is counted on — big enough that nothing clips.
const FIXTURE_MAP: u32 = 64;
/// The fixture map does not wrap.
const FIXTURE_WRAP: bool = false;
/// A footprint is anchored well inside [`FIXTURE_MAP`].
const FIXTURE_ANCHOR: UVec2 = UVec2::new(32, 32);
/// A plant patch is one tile — the unit `capacity_by_biome` is authored in.
const PATCH_TILES: usize = 1;
/// A resident band banks its whole take — `hunt_take`'s own contract for the band arm.
const NO_CARRY_LIMIT: f32 = f32::INFINITY;
/// The Stalking kit's roster id.
const STALKING_KIT: &str = "big_game";
/// The Trapping kit's roster id.
const TRAPPING_KIT: &str = "trapping";
/// The Harvesting kit's roster id — the gatherers' baskets.
const HARVESTING_KIT: &str = "gathering";
/// A single worker, for the uncapped per-worker rate.
const ONE_WORKER: u32 = 1;
/// How far a "fat" patch's `K` is inflated to read one gatherer's UNCAPPED rate.
const FAT_SOURCE_SCALE: f32 = 1_000.0;
/// A take "reaches the line" once its total is within this share of the source's sustainable line.
const LINE_SHARE: f32 = 0.95;
/// The largest crew the line sweep tries.
const MAX_SWEEP_CREW: u32 = 200;
/// Every crew up to here is swept one at a time; above it, in [`SWEEP_COARSE_STEP`]s.
const SWEEP_FINE_UNTIL: u32 = 40;
/// The step the sweep takes above [`SWEEP_FINE_UNTIL`].
const SWEEP_COARSE_STEP: usize = 10;
/// A kept herd committing its whole standing stock to milk / eggs / wool.
const FULL_STANDING_COMMITMENT: f32 = 1.0;
/// How many forage terrains the wild table prints in full; the rest is one tail line.
const FORAGE_ROWS_SHOWN: usize = 12;
/// A carry-bound row delivers this share of one worker's uncapped rate or more; below it, the stand
/// is what binds.
const CARRY_BOUND_SHARE: f32 = 0.99;

// ---------------------------------------------------------------------------------------------
// The baseline ("was")
// ---------------------------------------------------------------------------------------------

/// The commit "was" is measured at.
const WAS_COMMIT: &str = "942c893a";
/// `engage_rate` at [`WAS_COMMIT`], for every species this trial moves.
const WAS_ENGAGE_RATE: [(&str, f32); 5] = [
    ("deer", 1.0),
    ("wild_sheep", 1.5),
    ("crag_goat", 1.5),
    ("alpine_ibex", 1.0),
    ("gazelle", 2.0),
];
/// The species' own `pen_engage_gain` at [`WAS_COMMIT`], for every species this trial moves.
const WAS_PEN_ENGAGE_GAIN: [(&str, f32); 2] = [("wild_sheep", 8.5), ("crag_goat", 7.9)];

/// **The fauna config as it stood at [`WAS_COMMIT`]** — the shipped config with this trial's levers
/// put back, so "was" stays the baseline whatever the JSON says today.
fn was_fauna(now: &FaunaConfig) -> FaunaConfig {
    let mut was = now.clone();
    for (key, rate) in WAS_ENGAGE_RATE {
        was.species
            .get_mut(key)
            .unwrap_or_else(|| panic!("the shipped roster carries `{key}`"))
            .engage_rate = rate;
    }
    for (key, gain) in WAS_PEN_ENGAGE_GAIN {
        was.species
            .get_mut(key)
            .unwrap_or_else(|| panic!("the shipped roster carries `{key}`"))
            .pen_engage_gain = Some(gain);
    }
    was
}

/// **The labor config as it stood at [`WAS_COMMIT`]** — the plant half of [`was_fauna`]. No plant
/// lever moves in this trial, so it is the shipped config; it stays a seam so the next one can.
fn was_labor(now: &LaborConfig) -> LaborConfig {
    now.clone()
}

// ---------------------------------------------------------------------------------------------
// The shipped configs, and the stocked band
// ---------------------------------------------------------------------------------------------

#[derive(Clone)]
struct Shipped {
    labor: Arc<LaborConfig>,
    flora: Arc<FloraConfig>,
    now: Arc<FaunaConfig>,
    was: FaunaConfig,
    ladder: Arc<LadderConfig>,
    combat: Arc<CombatConfig>,
    /// The stocked fixture roster, so an armed column reads armed.
    equipment: Arc<EquipmentConfig>,
    creatures: Arc<CreaturesConfig>,
    /// `demographics.consumption.per_capita_draw` — the "× upkeep" denominator.
    per_capita_draw: f32,
    /// The labor config at [`WAS_COMMIT`] — read only through [`Shipped::as_was_plants`].
    labor_was: Arc<LaborConfig>,
    /// The shipped carry table — a far party's pack is its porter's lift times the gear's lift.
    carry: core_sim::carry::CarryConfig,
}

impl Shipped {
    fn load() -> Self {
        let now = FaunaConfig::builtin();
        let was = was_fauna(&now);
        let labor = LaborConfig::builtin();
        let labor_was = Arc::new(was_labor(&labor));
        Self {
            labor,
            labor_was,
            flora: FloraConfig::builtin(),
            now,
            was,
            ladder: LadderConfig::builtin(),
            combat: CombatConfig::builtin(),
            equipment: Arc::new(EquipmentConfig::for_a_stocked_fixture()),
            creatures: CreaturesConfig::builtin(),
            per_capita_draw: DemographicsConfig::builtin().consumption.per_capita_draw,
            carry: core_sim::ExpeditionConfig::builtin().carry.clone(),
        }
    }

    /// The same survey with the plant web read at [`WAS_COMMIT`], so every plant helper answers "was"
    /// through its ordinary `s.labor` read.
    fn as_was_plants(&self) -> Self {
        Self {
            labor: self.labor_was.clone(),
            ..self.clone()
        }
    }

    /// `food (× upkeep)`.
    fn cell(&self, food: f32) -> String {
        format!("{food:.3} ({:.2}x)", food / self.per_capita_draw)
    }

    /// `food (× upkeep) ← was`.
    fn pair(&self, now: f32, was: f32) -> String {
        format!("{} ← {was:.3}", self.cell(now))
    }

    fn kit(&self, id: &str) -> KitChoice {
        self.equipment
            .kit(id)
            .unwrap_or_else(|| panic!("the shipped roster carries a `{id}` kit"))
    }
}

/// What a crew carries, and how that gear divides its people.
struct Gear {
    wear: BandEquipment,
    coverage: KitCoverage,
}

fn gear(kit: KitChoice, workers: u32, s: &Shipped) -> Gear {
    let wear = BandEquipment::start_stocked_for(&s.equipment, workers as f32);
    let coverage = s.equipment.coverage(&kit, workers as f32, &wear);
    Gear { wear, coverage }
}

fn forage_carry(g: &Gear, s: &Shipped) -> f32 {
    g.coverage.weighted_rate(|kit| {
        s.equipment.forage_per_worker_biomass_capacity(
            s.labor.forage.per_worker_biomass_capacity,
            kit,
            &g.wear,
        )
    })
}

/// One gatherer's far pack: a held basket's `forage_hold`, else the porter's lift.
fn forage_hold(g: &Gear, s: &Shipped) -> f32 {
    g.coverage.weighted_rate(|kit| {
        s.equipment
            .forage_pack_per_worker_biomass(&s.carry, kit, &g.wear)
    })
}

/// One worker's carrier lift: the porter's, or a held sled's or basket's. Both the haul rate and the pack.
fn hunt_carry(g: &Gear, s: &Shipped) -> f32 {
    g.coverage.weighted_rate(|kit| {
        s.equipment
            .hunt_per_worker_biomass_capacity(&s.carry, kit, &g.wear)
    })
}

fn hunt_party(g: &Gear, body_mass: f32, s: &Shipped) -> HuntingParty {
    PartyResolution {
        equipment: &s.equipment,
        coverage: &g.coverage,
        wear: &g.wear,
        intrinsic: s.creatures.person(),
        tuning: s.combat.tuning(),
        hunt_injury_damage_per_animal: s.combat.hunt_injury_damage_per_animal,
        drives_known: false,
    }
    .party_against(Quarry::Mass(body_mass))
}

/// Keeper-turns a rung's standing upkeep owes, at bare hands — workers too, and NOT in the take crew
/// the food column divides by.
fn keepers_owed(upkeep_work_per_turn: f32) -> f32 {
    upkeep_work_per_turn / build_work_per_worker_turn(NO_BUILD_GEAR)
}

/// Food per worker once the keepers are counted in the denominator.
fn with_keepers(food_per_worker: f32, crew: u32, keepers: f32) -> f32 {
    food_per_worker * crew as f32 / (crew as f32 + keepers)
}

/// The crews the line sweep settles.
fn sweep_crews() -> Vec<u32> {
    (1..=SWEEP_FINE_UNTIL)
        .chain(
            (SWEEP_FINE_UNTIL + SWEEP_COARSE_STEP as u32..=MAX_SWEEP_CREW)
                .step_by(SWEEP_COARSE_STEP),
        )
        .collect()
}

/// **The first crew whose settled total reaches [`LINE_SHARE`] of `line`**, or `never (best N%)`.
fn crew_to_line(line: f32, total_at: impl Fn(u32) -> f32) -> String {
    if line <= 0.0 {
        return "—".to_string();
    }
    let mut best = 0.0_f32;
    for crew in sweep_crews() {
        let total = total_at(crew);
        best = best.max(total);
        if total >= line * LINE_SHARE {
            return crew.to_string();
        }
    }
    format!("never (best {:.0}%)", best / line * PERCENT)
}

// ---------------------------------------------------------------------------------------------
// The plant web
// ---------------------------------------------------------------------------------------------

/// A patch on `terrain`, committed to `crop` and seated on `rung` when one is named, at `floor · K`.
fn seated_patch(
    terrain: TerrainType,
    crop: Option<(&str, RungId)>,
    capacity_scale: f32,
    s: &Shipped,
) -> ForagePatch {
    let tile_capacity = s.labor.forage.capacity_for(terrain) * capacity_scale;
    let mut patch = ForagePatch::new(
        basket::TILE,
        tile_capacity,
        shipped::root_standing(shipped::plant()),
    );
    if let Some((species, rung)) = crop {
        patch.species = Some(species.to_string());
        // **The precondition is FORCED** — the ladder position moves to the top of the rung through
        // the fixture mutator; no knowledge and no build is run.
        let seated = match rung {
            matched_ if matched_ == shipped::plant_farm() => {
                patch.complete_field(SURVEY_FACTION, &s.ladder)
            }
            _ => patch.complete_cultivation(SURVEY_FACTION, &s.ladder),
        };
        assert!(
            seated,
            "{terrain:?} must be able to seat {species} on {rung:?}"
        );
    }
    patch.carrying_capacity = patch_carrying_capacity(tile_capacity, &patch, &s.labor.forage);
    patch.biomass = patch.carrying_capacity * DEFAULT_ESCAPEMENT_FLOOR;
    patch.biomass_before_regrowth = patch.biomass;
    patch
}

/// Settled food per worker per turn off a patch — turns `WARMUP..WARMUP + MEASURED`, as the
/// difference of two deterministic projections from the same start.
fn settle_forage(
    patch: &ForagePatch,
    composition: &[FloraShare],
    workers: u32,
    carry: f32,
    s: &Shipped,
) -> f32 {
    let project = |horizon: u32| {
        project_realized_forage(
            patch,
            composition,
            &s.labor.forage,
            &s.flora,
            carry,
            FULL_SEASONAL_WEIGHT,
            UNIT_OUTPUT_MULTIPLIER,
            workers as f32,
            DEFAULT_ESCAPEMENT_FLOOR,
            &TakeSelection::EVERYTHING,
            horizon,
            ProjectionStart::BeforeRegrowth,
        ) * horizon as f32
    };
    let total = project(WARMUP_TURNS + MEASURED_TURNS) - project(WARMUP_TURNS);
    total / MEASURED_TURNS as f32 / workers as f32
}

/// The stand's own sustainable line, in food/turn.
fn patch_line(patch: &ForagePatch, composition: &[FloraShare], s: &Shipped) -> f32 {
    let take = TakeSelection::EVERYTHING;
    let per_biomass =
        patch_provisions_per_biomass_taking(patch, composition, &s.flora, &s.labor.forage, &take);
    let selected = selected_biomass_share(
        &patch_composition(patch, composition, &s.flora, &s.labor.forage),
        &take,
    );
    forage_provisions(
        sustainable_yield(
            patch.biomass * selected,
            patch.carrying_capacity * selected,
            &patch_ecology(patch, &s.labor.forage),
        ),
        per_biomass,
        UNIT_OUTPUT_MULTIPLIER,
    )
}

fn forage_terrains(s: &Shipped) -> Vec<TerrainType> {
    let mut terrains: Vec<TerrainType> = s
        .labor
        .forage
        .capacity_by_biome
        .iter()
        .filter(|(_, capacity)| **capacity > 0.0)
        .map(|(terrain, _)| *terrain)
        .collect();
    terrains.sort_by_key(|terrain| format!("{terrain:?}"));
    terrains
}

fn basket_on(terrain: TerrainType, s: &Shipped) -> Vec<FloraShare> {
    s.flora
        .realized_composition(terrain, basket::TILE, basket::SEED)
}

/// The best food crop in this basket that `rung` admits — the crop a player chasing food commits.
fn best_crop(composition: &[FloraShare], rung: RungId, s: &Shipped) -> Option<String> {
    composition
        .iter()
        .filter_map(|share| {
            let def = s.flora.species.get(&share.species)?;
            let admits = match rung {
                matched_ if matched_ == shipped::plant_farm() => {
                    def.cultivation_ceiling == Some(shipped::plant_farm())
                }
                _ => def.cultivation_ceiling != Some(shipped::plant_wild()),
            };
            (admits && def.yield_.provisions_per_biomass > 0.0)
                .then_some((share.species.clone(), def.yield_.provisions_per_biomass))
        })
        .max_by(|a, b| a.1.total_cmp(&b.1).then_with(|| b.0.cmp(&a.0)))
        .map(|(species, _)| species)
}

/// Everything one plant row prints.
struct PlantRow {
    per_worker: Vec<f32>,
    line: f32,
    crew_to_line: String,
    binds: &'static str,
}

/// Measure one patch at `crews` with the Harvesting kit, plus its line and binding term.
fn plant_row(
    terrain: TerrainType,
    crop: Option<(&str, RungId)>,
    crews: &[u32],
    s: &Shipped,
) -> PlantRow {
    let composition = basket_on(terrain, s);
    let patch = seated_patch(terrain, crop, 1.0, s);
    let fat = seated_patch(terrain, crop, FAT_SOURCE_SCALE, s);
    let basket_kit = s.kit(HARVESTING_KIT);
    let carry_at = |workers: u32| forage_carry(&gear(basket_kit.clone(), workers, s), s);
    let per_worker: Vec<f32> = crews
        .iter()
        .map(|workers| settle_forage(&patch, &composition, *workers, carry_at(*workers), s))
        .collect();
    let line = patch_line(&patch, &composition, s);
    let uncapped = settle_forage(&fat, &composition, ONE_WORKER, carry_at(ONE_WORKER), s);
    let at_bound = settle_forage(&patch, &composition, BOUND_CREW, carry_at(BOUND_CREW), s);
    let binds = if at_bound >= uncapped * CARRY_BOUND_SHARE {
        "carry (basket)"
    } else {
        "stand (K × r)"
    };
    PlantRow {
        per_worker,
        line,
        crew_to_line: crew_to_line(line, |crew| {
            settle_forage(&patch, &composition, crew, carry_at(crew), s) * crew as f32
        }),
        binds,
    }
}

// ---------------------------------------------------------------------------------------------
// The animal web
// ---------------------------------------------------------------------------------------------

/// A herd seated on `rung` the way the sim seats it, under `fauna` — the `food_economy_table` fixture.
fn seated_herd(
    key: &str,
    def: &SpeciesDef,
    rung: RungId,
    fauna: &FaunaConfig,
    s: &Shipped,
) -> Option<Herd> {
    let allowed = match rung {
        matched_ if matched_ == shipped::animal_wild() => true,
        matched_ if matched_ == shipped::animal_pastoral() => {
            def.husbandry_ceiling != Some(shipped::animal_wild())
        }
        matched_ if matched_ == shipped::animal_pen() => {
            def.husbandry_ceiling == Some(shipped::animal_pen())
        }
        _ => false,
    };
    if !allowed {
        return None;
    }
    let range_capacity = def.biomass[1];
    let mut herd = Herd::new(
        format!("survey_{key}"),
        def.display_name.clone(),
        def.size_class,
        FIXTURE_TILES.to_vec(),
        range_capacity,
        range_capacity,
        def.fodder_per_biomass,
        def.regrowth_rate.unwrap_or(fauna.ecology.regrowth_rate),
        def.body_mass,
        shipped::root_standing(shipped::animal()),
    );
    herd.husbandry_ceiling = def.husbandry_ceiling;
    herd.taming_cost_multiplier = fauna.taming_cost_multiplier_for(&herd.species);
    let seated = match rung {
        matched_ if matched_ == shipped::animal_wild() => true,
        matched_ if matched_ == shipped::animal_pastoral() => {
            herd.tame_outright(SURVEY_FACTION, &s.ladder)
        }
        _ => {
            herd.tame_outright(SURVEY_FACTION, &s.ladder)
                && herd.corral_at(FIXTURE_TILES[0], &s.ladder)
        }
    };
    assert!(seated, "{key} must be able to stand on {rung:?}");
    herd.carrying_capacity =
        (range_capacity * herd_density_gain(&herd.standing(), &herd, fauna)).min(
            herd_space_capacity(footprint_tiles(&herd, def), herd.body_mass, fauna),
        );
    herd.biomass = herd.carrying_capacity * DEFAULT_ESCAPEMENT_FLOOR;
    herd.biomass_before_regrowth = herd.biomass;
    // A managed herd whose keeping went unmet would be measuring neglect, not the rung.
    herd.upkeep_supplied = herd_upkeep_demand(&herd, fauna, &s.ladder);
    herd.refresh_ecology_phase(fauna);
    Some(herd)
}

/// **The tiles a herd's footprint covers** — the fenced disk once penned, the roam disk otherwise,
/// counted by the sim's own `hex_range_tiles`.
fn footprint_tiles(herd: &Herd, def: &SpeciesDef) -> usize {
    let radius = if herd.is_corralled() {
        herd.pen_radius
    } else {
        herd.graze_range_radius(Some(def))
    };
    core_sim::grid_utils::hex_range_tiles(
        FIXTURE_ANCHOR,
        radius,
        FIXTURE_MAP,
        FIXTURE_MAP,
        FIXTURE_WRAP,
    )
    .len()
}

/// A settled hunt.
struct SettledHunt {
    food_per_worker: f32,
    modal_bound: Option<HuntTakeBound>,
    /// The herd's average stock over the measured window, as a fraction of its `K`.
    stock_over_k: f32,
}

/// The map seed the live take's retreat is drawn from when the survey reads which stage binds.
const SURVEY_MAP_SEED: u64 = 7;

/// **Settle a hunt over `WARMUP + MEASURED` turns under `fauna` and average the measured window.**
///
/// **The food and the stock are the take's EXPECTATION, off the shipped projection**
/// ([`HuntProjection`], the step `project_realized_hunt` loops): each turn's kill is averaged over
/// the retreat's outcomes and banked into whole bodies on the quarry's wounds. Driving
/// `hunt_take` at `HuntDraw::EXPECTED` instead handed the fight the retreat's MEAN head count, and
/// the fight's per-turn clamp to the bodies standing is concave, so every row the fight and the
/// retreat both bind over-read.
///
/// **Which stage binds is a live-take reading**, so it is tallied off `hunt_take` itself, drawn at
/// the live take's own per-event seed over the same window.
fn settle_hunt(
    herd: &Herd,
    party: &HuntingParty,
    workers: u32,
    carry: f32,
    fauna: &FaunaConfig,
) -> SettledHunt {
    let capacity = herd.carrying_capacity;
    let mut projection = HuntProjection::new(herd, fauna);
    let mut food = 0.0_f32;
    let mut stock = 0.0_f32;
    for turn in 0..WARMUP_TURNS + MEASURED_TURNS {
        let Some(projected) = projection.step(
            fauna,
            carry,
            party,
            UNIT_OUTPUT_MULTIPLIER,
            workers as f32,
            DEFAULT_ESCAPEMENT_FLOOR,
        ) else {
            break;
        };
        if turn >= WARMUP_TURNS {
            food += projected.yields.provisions;
            stock += projection.herd().biomass;
        }
    }

    let mut quarry = herd.clone();
    let ecology = herd_ecology(&quarry, fauna);
    let mut tally: Vec<(HuntTakeBound, u32)> = Vec::new();
    for turn in 0..WARMUP_TURNS + MEASURED_TURNS {
        regrow_biomass(&mut quarry, fauna);
        if quarry.biomass <= ecology.extinction_floor * capacity {
            break;
        }
        let seed = retreat_seed(SURVEY_MAP_SEED, u64::from(turn), &quarry.id, workers);
        let outcome = hunt_take(
            &mut quarry,
            workers as f32,
            DEFAULT_ESCAPEMENT_FLOOR,
            carry,
            party,
            fauna,
            NO_CARRY_LIMIT,
            HuntDraw::Seeded(seed),
        );
        if turn >= WARMUP_TURNS {
            match tally.iter_mut().find(|(bound, _)| *bound == outcome.bound) {
                Some((_, count)) => *count += 1,
                None => tally.push((outcome.bound, 1)),
            }
        }
    }
    tally.sort_by_key(|(_, count)| std::cmp::Reverse(*count));
    SettledHunt {
        food_per_worker: food / MEASURED_TURNS as f32 / workers as f32,
        modal_bound: tally.first().map(|(bound, _)| *bound),
        stock_over_k: stock / MEASURED_TURNS as f32 / capacity,
    }
}

fn hunt_with(
    herd: &Herd,
    kit: &KitChoice,
    workers: u32,
    fauna: &FaunaConfig,
    s: &Shipped,
) -> SettledHunt {
    let g = gear(kit.clone(), workers, s);
    let carry = hunt_carry(&g, s);
    let party = hunt_party(&g, herd.body_mass, s);
    settle_hunt(herd, &party, workers, carry, fauna)
}

/// The herd's own sustainable line, in food/turn, under `fauna`.
fn herd_line(herd: &Herd, fauna: &FaunaConfig) -> f32 {
    sustainable_yield(
        herd.biomass,
        herd.carrying_capacity,
        &herd_ecology(herd, fauna),
    ) * fauna.hunt_yield_for(&herd.species).provisions_per_biomass
}

/// **Milk / eggs at a full standing commitment**, food/turn averaged over the measured window: the
/// herd is taken from not at all (`f = 1`), so it rides up to `K` and its standing yield is what
/// comes in.
fn standing_at_full(herd: &Herd, fauna: &FaunaConfig) -> f32 {
    let mut kept = herd.clone();
    kept.standing_output_fraction = FULL_STANDING_COMMITMENT;
    let mut total = 0.0_f32;
    for turn in 0..WARMUP_TURNS + MEASURED_TURNS {
        regrow_biomass(&mut kept, fauna);
        if turn >= WARMUP_TURNS {
            total += herd_standing_provisions(&kept, fauna);
        }
    }
    total / MEASURED_TURNS as f32
}

fn sorted_species(s: &Shipped) -> Vec<(&String, &SpeciesDef)> {
    let mut rows: Vec<(&String, &SpeciesDef)> = s.now.species.iter().collect();
    rows.sort_by(|a, b| a.0.cmp(b.0));
    rows
}

fn bound_name(bound: Option<HuntTakeBound>) -> &'static str {
    bound.map_or("-", |bound| bound.as_str())
}

fn upkeep_work_per_turn(rung: RungId, s: &Shipped) -> f32 {
    s.ladder
        .rung(rung)
        .upkeep
        .as_ref()
        .map_or(0.0, |upkeep| upkeep.work_per_turn)
}

/// One managed-herd row: the numbers under `now` and under `was`.
struct HerdRow {
    per_worker: Vec<(f32, f32)>,
    keepers: (f32, f32),
    with_keepers: Vec<(f32, f32)>,
    standing: (f32, f32),
    line: (f32, f32),
    crew_to_line: (String, String),
    tiles: usize,
    binds: &'static str,
}

fn managed_row(
    key: &str,
    def: &SpeciesDef,
    rung: RungId,
    corralled: bool,
    s: &Shipped,
) -> Option<HerdRow> {
    let now_herd = seated_herd(key, def, rung, &s.now, s)?;
    let was_herd = seated_herd(key, def, rung, &s.was, s)?;
    let kit = herd_default_hunt_kit(&s.equipment, s.creatures.person(), def, corralled, &s.carry);
    let keepers_now = keepers_owed(herd_upkeep_demand(&now_herd, &s.now, &s.ladder));
    let keepers_was = keepers_owed(herd_upkeep_demand(&was_herd, &s.was, &s.ladder));
    let mut per_worker = Vec::new();
    let mut with = Vec::new();
    for workers in RUNG_CREWS {
        let now = hunt_with(&now_herd, &kit, workers, &s.now, s).food_per_worker;
        let was = hunt_with(&was_herd, &kit, workers, &s.was, s).food_per_worker;
        per_worker.push((now, was));
        with.push((
            with_keepers(now, workers, keepers_now),
            with_keepers(was, workers, keepers_was),
        ));
    }
    let line_now = herd_line(&now_herd, &s.now);
    let line_was = herd_line(&was_herd, &s.was);
    Some(HerdRow {
        per_worker,
        keepers: (keepers_now, keepers_was),
        with_keepers: with,
        standing: (
            standing_at_full(&now_herd, &s.now),
            standing_at_full(&was_herd, &s.was),
        ),
        line: (line_now, line_was),
        crew_to_line: (
            crew_to_line(line_now, |crew| {
                hunt_with(&now_herd, &kit, crew, &s.now, s).food_per_worker * crew as f32
            }),
            crew_to_line(line_was, |crew| {
                hunt_with(&was_herd, &kit, crew, &s.was, s).food_per_worker * crew as f32
            }),
        ),
        tiles: footprint_tiles(&now_herd, def),
        binds: bound_name(hunt_with(&now_herd, &kit, BOUND_CREW, &s.now, s).modal_bound),
    })
}

// ---------------------------------------------------------------------------------------------
// The survey
// ---------------------------------------------------------------------------------------------

#[test]
#[ignore = "a printing probe: run with --ignored --nocapture"]
fn food_rate_survey() {
    let s = Shipped::load();
    let mut every_cell: Vec<f32> = Vec::new();
    println!(
        "\nFOOD RATE SURVEY — rung pairs, settled over turns {WARMUP_TURNS}..{} ({MEASURED_TURNS} averaged); \
         cell = food/worker-turn (x upkeep, upkeep = per_capita_draw {:.2}) ← was; stocked band; floor {:.2}",
        WARMUP_TURNS + MEASURED_TURNS,
        s.per_capita_draw,
        DEFAULT_ESCAPEMENT_FLOOR,
    );

    // ================================ RUNG 1 — WILD ================================
    let stalking = s.kit(STALKING_KIT);
    let trapping = s.kit(TRAPPING_KIT);
    let bare = s.equipment.no_kit();
    println!("\n## RUNG 1 — WILD: hunt (every species, Stalking and Trapping on every one)\n");
    println!("| species | Stalking 1 | Stalking 3 | Stalking 5 | Trapping 1 | Trapping 3 | Trapping 5 | bare 3 (info) |");
    println!("|---|---|---|---|---|---|---|---|");
    for (key, def) in sorted_species(&s) {
        let now = seated_herd(key, def, shipped::animal_wild(), &s.now, &s).expect("wild rung");
        let was = seated_herd(key, def, shipped::animal_wild(), &s.was, &s).expect("wild rung");
        let mut cells = Vec::new();
        for kit in [&stalking, &trapping] {
            for workers in CREWS {
                let n = hunt_with(&now, kit, workers, &s.now, &s).food_per_worker;
                let w = hunt_with(&was, kit, workers, &s.was, &s).food_per_worker;
                every_cell.push(n);
                cells.push(s.pair(n, w));
            }
        }
        let bare_now = hunt_with(&now, &bare, BOUND_CREW, &s.now, &s).food_per_worker;
        println!(
            "| {} | {} | {} |",
            def.display_name,
            cells.join(" | "),
            s.cell(bare_now)
        );
    }
    println!(
        "\n### Rung 1 hunt — scaling limits (one typical herd, K = roster full-group biomass)\n"
    );
    println!("| species | range tiles | line food/turn | line per tile | Stalking crew → 95% of line | Trapping crew → 95% of line | binds @3 (Stalking) | settled B/K @ best Stalking crew |");
    println!("|---|---|---|---|---|---|---|---|");
    for (key, def) in sorted_species(&s) {
        let now = seated_herd(key, def, shipped::animal_wild(), &s.now, &s).expect("wild rung");
        let was = seated_herd(key, def, shipped::animal_wild(), &s.was, &s).expect("wild rung");
        let line = herd_line(&now, &s.now);
        let line_was = herd_line(&was, &s.was);
        let tiles = footprint_tiles(&now, def);
        let crew_for = |kit: &KitChoice| {
            crew_to_line(line, |crew| {
                hunt_with(&now, kit, crew, &s.now, &s).food_per_worker * crew as f32
            })
        };
        let best_stock = sweep_crews()
            .into_iter()
            .map(|crew| hunt_with(&now, &stalking, crew, &s.now, &s))
            .max_by(|a, b| a.food_per_worker.total_cmp(&b.food_per_worker))
            .map_or(0.0, |settled| settled.stock_over_k);
        println!(
            "| {} | {tiles} | {line:.3} ← {line_was:.3} | {:.3} | {} | {} | {} | {best_stock:.2} |",
            def.display_name,
            line / tiles as f32,
            crew_for(&stalking),
            crew_for(&trapping),
            bound_name(hunt_with(&now, &stalking, BOUND_CREW, &s.now, &s).modal_bound),
        );
    }

    println!("\n## RUNG 1 — WILD: forage (whole realized basket; no trial lever reaches it, so no \"was\")\n");
    println!("| terrain | K | bare 1 | bare 3 | bare 5 | basket 1 | basket 3 | basket 5 | line food/turn (1 tile) | basket crew → 95% of line | binds @3 |");
    println!("|---|---|---|---|---|---|---|---|---|---|---|");
    let mut forage_rows: Vec<(TerrainType, f32, Vec<f32>, PlantRow)> = forage_terrains(&s)
        .into_iter()
        .map(|terrain| {
            let composition = basket_on(terrain, &s);
            let patch = seated_patch(terrain, None, 1.0, &s);
            let bare_food: Vec<f32> = CREWS
                .iter()
                .map(|workers| {
                    let carry = forage_carry(&gear(bare.clone(), *workers, &s), &s);
                    settle_forage(&patch, &composition, *workers, carry, &s)
                })
                .collect();
            (
                terrain,
                patch.carrying_capacity,
                bare_food,
                plant_row(terrain, None, &CREWS, &s),
            )
        })
        .collect();
    forage_rows.sort_by(|a, b| b.3.per_worker[0].total_cmp(&a.3.per_worker[0]));
    for (terrain, k, bare_food, row) in forage_rows.iter().take(FORAGE_ROWS_SHOWN) {
        every_cell.extend(row.per_worker.iter().copied());
        let bare_cells: Vec<String> = bare_food.iter().map(|food| s.cell(*food)).collect();
        let basket_cells: Vec<String> = row.per_worker.iter().map(|food| s.cell(*food)).collect();
        println!(
            "| {terrain:?} | {k:.0} | {} | {} | {:.3} | {} | {} |",
            bare_cells.join(" | "),
            basket_cells.join(" | "),
            row.line,
            row.crew_to_line,
            row.binds,
        );
    }
    let tail = &forage_rows[FORAGE_ROWS_SHOWN.min(forage_rows.len())..];
    if !tail.is_empty() {
        let low = tail
            .iter()
            .map(|row| row.3.per_worker[0])
            .fold(f32::INFINITY, f32::min);
        let high = tail
            .iter()
            .map(|row| row.3.per_worker[0])
            .fold(0.0, f32::max);
        let k_low = tail.iter().map(|row| row.1).fold(f32::INFINITY, f32::min);
        let k_high = tail.iter().map(|row| row.1).fold(0.0, f32::max);
        println!(
            "\nTail — {} more terrains, K {k_low:.0}–{k_high:.0}: basket 1 worker {low:.3}–{high:.3} ({:.2}x–{:.2}x); all stand-bound past 1 worker.",
            tail.len(),
            low / s.per_capita_draw,
            high / s.per_capita_draw,
        );
    }

    // ================================ RUNG 2 — TAME vs TENDED ================================
    let pastoral_upkeep = upkeep_work_per_turn(shipped::animal_pastoral(), &s);
    println!("\n## RUNG 2 — TAME (pastoral, the herd's own default kit, keeping fully supplied)\n");
    println!("| species | 3 workers | 5 workers | keepers owed | 3 + keepers | 5 + keepers | milk @ f=1 food/turn (per keeper) | line food/turn | crew → 95% of line | range tiles | line per tile | binds @3 | multipliers over wild |");
    println!("|---|---|---|---|---|---|---|---|---|---|---|---|---|");
    for (key, def) in sorted_species(&s) {
        let Some(row) = managed_row(key, def, shipped::animal_pastoral(), false, &s) else {
            continue;
        };
        print_herd_row(def, &row, &s, &mut every_cell, |display| {
            format!(
                "r×{:.2} ← {:.2} (`husbandry.pastoral_gain`) · K×{:.2} (`pastoral_density`) · reach×{:.2} (`pastoral_engage_gain`) · retreat×{:.2} (`pastoral_wariness`) · fight×{:.2} (`pastoral_resistance`) · aph {:.0} ← {:.0} · upkeep {:.2}/load",
                s.now.husbandry.pastoral_gain,
                s.was.husbandry.pastoral_gain,
                s.now.pastoral_density_for(display),
                s.now.pastoral_engage_gain_for(display),
                s.now.husbandry.pastoral_wariness,
                s.now.pastoral_resistance_for(display),
                s.now.animals_per_herder_for(display),
                s.was.animals_per_herder_for(display),
                pastoral_upkeep,
            )
        });
    }
    let tended_upkeep = upkeep_work_per_turn(shipped::plant_tended(), &s);
    let cultivation = &s.labor.forage.cultivation;
    println!("\n## RUNG 2 — TENDED (Harvesting kit, rung FORCED, best food crop in the basket committed)\n");
    println!("| terrain | crop | K | 3 workers | 5 workers | keepers owed | 3 + keepers | 5 + keepers | line food/turn (1 tile) | crew → 95% of line | binds @3 |");
    println!("|---|---|---|---|---|---|---|---|---|---|---|");
    for terrain in forage_terrains(&s) {
        print_plant_rung(terrain, shipped::plant_tended(), &s, &mut every_cell);
    }
    println!(
        "\nTended multipliers over wild: r×{:.2} ← {:.2} (`cultivation.tended_regrowth_gain`) · committed-crop share ×{:.2} (`tended_weeding_gain`) · conversion ×{:.2} (`tended_conversion_gain`) · K unchanged · upkeep {:.2} work/turn per `capacity_per_tender` {:.0} (`plant:tended` upkeep)",
        cultivation.tended_regrowth_gain,
        s.labor_was.forage.cultivation.tended_regrowth_gain,
        cultivation.tended_weeding_gain,
        cultivation.tended_conversion_gain,
        tended_upkeep,
        cultivation.capacity_per_tender,
    );

    // ================================ RUNG 3 — PEN vs FIELD ================================
    let pen_upkeep = upkeep_work_per_turn(shipped::animal_pen(), &s);
    println!("\n## RUNG 3 — PEN (the herd's own default kit, keeping supplied, pen assumed fed)\n");
    println!("| species | 3 workers | 5 workers | keepers owed | 3 + keepers | 5 + keepers | milk/eggs @ f=1 food/turn (per keeper) | line food/turn | crew → 95% of line | pen tiles | line per tile | binds @3 | multipliers over pastoral |");
    println!("|---|---|---|---|---|---|---|---|---|---|---|---|---|");
    for (key, def) in sorted_species(&s) {
        let Some(row) = managed_row(key, def, shipped::animal_pen(), true, &s) else {
            continue;
        };
        print_herd_row(def, &row, &s, &mut every_cell, |display| {
            format!(
                "r×{:.2} ← {:.2} (`husbandry.pen_gain`) · K×{:.2} (`pen_density`) · reach×{:.2} (`pen_engage_gain`) · retreat×{:.2} (`pen_wariness`) · no fight · carry unbounded (`pen_is_a_larder` {}) · aph {:.0} ← {:.0} · upkeep {:.2}/load",
                s.now.husbandry.pen_gain,
                s.was.husbandry.pen_gain,
                s.now.pen_density_for(display),
                s.now.pen_engage_gain_for(display),
                s.now.husbandry.pen_wariness,
                s.now.husbandry.pen_is_a_larder,
                s.now.animals_per_herder_for(display),
                s.was.animals_per_herder_for(display),
                pen_upkeep,
            )
        });
    }
    let field_upkeep = upkeep_work_per_turn(shipped::plant_farm(), &s);
    println!("\n## RUNG 3 — FIELD (Harvesting kit, rung FORCED, best field crop in the basket committed)\n");
    println!("| terrain | crop | K | 3 workers | 5 workers | keepers owed | 3 + keepers | 5 + keepers | line food/turn (1 tile) | crew → 95% of line | binds @3 |");
    println!("|---|---|---|---|---|---|---|---|---|---|---|");
    for terrain in forage_terrains(&s) {
        print_plant_rung(terrain, shipped::plant_farm(), &s, &mut every_cell);
    }
    println!(
        "\nField multipliers over tended: K×{:.2} (`field_capacity_gain`) · r×{:.2} (`field_regrowth_gain`) · conversion ×{:.2} (`field_conversion_gain`) · upkeep {:.2} work/turn per `capacity_per_tender` (`plant:farm` upkeep)",
        cultivation.field_capacity_gain,
        cultivation.field_regrowth_gain,
        cultivation.field_conversion_gain,
        field_upkeep,
    );
    println!(
        "\nMeat conversion (every animal row): `hunt.provisions_per_biomass` {:.3} ← {:.3}. Regrowth cap `husbandry_regrowth_cap` {:.2}. \"was\" = {WAS_COMMIT}.",
        s.now.hunt.provisions_per_biomass,
        s.was.hunt.provisions_per_biomass,
        s.now.husbandry.husbandry_regrowth_cap,
    );

    print_milk_table(&s, &mut every_cell);
    print_ground_pens(&s, &mut every_cell);
    print_band_land_test(&s, &mut every_cell);

    // Liveness: a table of zeros that exits 0 would say nothing.
    assert!(
        every_cell.iter().all(|food| food.is_finite()),
        "every cell must be finite"
    );
    assert!(
        every_cell.iter().any(|food| *food > 0.0),
        "the survey must measure something positive"
    );
}

/// Print one managed-herd row.
fn print_herd_row(
    def: &SpeciesDef,
    row: &HerdRow,
    s: &Shipped,
    every_cell: &mut Vec<f32>,
    multipliers: impl Fn(&str) -> String,
) {
    let food: Vec<String> = row
        .per_worker
        .iter()
        .map(|(now, was)| {
            every_cell.push(*now);
            s.pair(*now, *was)
        })
        .collect();
    let keeping: Vec<String> = row
        .with_keepers
        .iter()
        .map(|(now, was)| s.pair(*now, *was))
        .collect();
    let per_keeper = |standing: f32, keepers: f32| {
        if keepers > 0.0 {
            standing / keepers
        } else {
            0.0
        }
    };
    println!(
        "| {} | {} | {:.2} ← {:.2} | {} | {:.3} ({:.3}) ← {:.3} ({:.3}) | {:.3} ← {:.3} | {} ← {} | {} | {:.3} | {} | {} |",
        def.display_name,
        food.join(" | "),
        row.keepers.0,
        row.keepers.1,
        keeping.join(" | "),
        row.standing.0,
        per_keeper(row.standing.0, row.keepers.0),
        row.standing.1,
        per_keeper(row.standing.1, row.keepers.1),
        row.line.0,
        row.line.1,
        row.crew_to_line.0,
        row.crew_to_line.1,
        row.tiles,
        row.line.0 / row.tiles as f32,
        row.binds,
        multipliers(&def.display_name),
    );
}

/// Print one plant rung row for `terrain`, when its basket carries a crop the rung admits.
fn print_plant_rung(terrain: TerrainType, rung: RungId, s: &Shipped, every_cell: &mut Vec<f32>) {
    let composition = basket_on(terrain, s);
    let Some(crop) = best_crop(&composition, rung, s) else {
        return;
    };
    let patch = seated_patch(terrain, Some((&crop, rung)), 1.0, s);
    let keepers = keepers_owed(patch_upkeep_demand(
        &patch,
        &s.ladder,
        s.labor.forage.capacity_for(terrain),
        &s.labor.forage,
    ));
    let row = plant_row(terrain, Some((&crop, rung)), &RUNG_CREWS, s);
    let was = plant_row(
        terrain,
        Some((&crop, rung)),
        &RUNG_CREWS,
        &s.as_was_plants(),
    );
    every_cell.extend(row.per_worker.iter().copied());
    let food: Vec<String> = row
        .per_worker
        .iter()
        .zip(&was.per_worker)
        .map(|(now, was)| s.pair(*now, *was))
        .collect();
    let with: Vec<String> = row
        .per_worker
        .iter()
        .zip(&was.per_worker)
        .zip(RUNG_CREWS)
        .map(|((now, was), crew)| {
            s.pair(
                with_keepers(*now, crew, keepers),
                with_keepers(*was, crew, keepers),
            )
        })
        .collect();
    println!(
        "| {terrain:?} | {crop} | {:.0} | {} | {keepers:.2} | {} | {:.3} ← {:.3} ({:.3}/tile) | {} ← {} | {} |",
        patch.carrying_capacity,
        food.join(" | "),
        with.join(" | "),
        row.line,
        was.line,
        row.line / PATCH_TILES as f32,
        row.crew_to_line,
        was.crew_to_line,
        row.binds,
    );
}

// ---------------------------------------------------------------------------------------------
// Milk against meat — the same kept herd, settled two ways
// ---------------------------------------------------------------------------------------------

/// A kept herd worked wholly for meat — nothing committed to its standing output.
const NO_STANDING_COMMITMENT: f32 = 0.0;
/// The shares of full-meat food that full milk is solved to pay, for the `provisions_per_head` a
/// species would need. Information only; nothing is applied.
const MILK_TARGETS: [f32; 2] = [0.5, 0.65];
/// The rungs a kept herd can be milked at.
fn milked_rungs() -> [RungId; 2] {
    [shipped::animal_pastoral(), shipped::animal_pen()]
}

/// A source settled one way, for the whole source.
struct SettledSource {
    /// Food/turn off the whole source, averaged over the measured window.
    total: f32,
    /// The take crew that total was reached at — `0` for milk, which no take crew collects.
    crew: u32,
    /// The herd's average stock over the measured window, as a fraction of its `K`.
    stock_over_k: f32,
    /// Keeper-turns the herd owes at that settled stock — keepers follow head count.
    keepers: f32,
}

impl SettledSource {
    /// Food per worker with the keepers counted in the denominator.
    fn per_worker(&self) -> f32 {
        let workers = self.crew as f32 + self.keepers;
        if workers > 0.0 {
            self.total / workers
        } else {
            0.0
        }
    }
}

/// Keeper-turns `herd` owes standing at `stock_over_k` of its own `K`.
fn keepers_at(herd: &Herd, stock_over_k: f32, fauna: &FaunaConfig, s: &Shipped) -> f32 {
    let mut standing = herd.clone();
    standing.biomass = herd.carrying_capacity * stock_over_k;
    keepers_owed(herd_upkeep_demand(&standing, fauna, &s.ladder))
}

/// **The herd worked wholly for meat** (`f = 0`) at the SMALLEST crew that takes [`LINE_SHARE`] of
/// the most any swept crew takes — past that point extra hands add almost nothing and only dilute the
/// per-worker figure.
fn settle_meat(herd: &Herd, kit: &KitChoice, fauna: &FaunaConfig, s: &Shipped) -> SettledSource {
    let mut meat = herd.clone();
    meat.standing_output_fraction = NO_STANDING_COMMITMENT;
    let swept: Vec<(u32, SettledHunt)> = sweep_crews()
        .into_iter()
        .map(|crew| (crew, hunt_with(&meat, kit, crew, fauna, s)))
        .collect();
    let total_of = |entry: &(u32, SettledHunt)| entry.1.food_per_worker * entry.0 as f32;
    let most = swept.iter().map(total_of).fold(0.0, f32::max);
    let (crew, settled) = swept
        .into_iter()
        .find(|entry| total_of(entry) >= most * LINE_SHARE)
        .expect("the sweep tries at least one crew");
    SettledSource {
        total: settled.food_per_worker * crew as f32,
        crew,
        stock_over_k: settled.stock_over_k,
        keepers: keepers_at(&meat, settled.stock_over_k, fauna, s),
    }
}

/// **The herd committed wholly to its standing output** (`f = 1`): nothing is culled, so it rides
/// up toward `K` and settles where it settles, and its milk / eggs are what come in.
fn settle_milk(herd: &Herd, fauna: &FaunaConfig, s: &Shipped) -> SettledSource {
    let mut kept = herd.clone();
    kept.standing_output_fraction = FULL_STANDING_COMMITMENT;
    let (mut total, mut stock) = (0.0_f32, 0.0_f32);
    for turn in 0..WARMUP_TURNS + MEASURED_TURNS {
        regrow_biomass(&mut kept, fauna);
        if turn >= WARMUP_TURNS {
            total += herd_standing_provisions(&kept, fauna);
            stock += kept.biomass;
        }
    }
    let stock_over_k = stock / MEASURED_TURNS as f32 / kept.carrying_capacity;
    SettledSource {
        total: total / MEASURED_TURNS as f32,
        crew: 0,
        stock_over_k,
        keepers: keepers_at(&kept, stock_over_k, fauna, s),
    }
}

/// `milk ÷ meat`, or `0` for a herd that pays no meat.
fn milk_ratio(milk: &SettledSource, meat: &SettledSource) -> f32 {
    if meat.total > 0.0 {
        milk.total / meat.total
    } else {
        0.0
    }
}

fn print_milk_table(s: &Shipped, every_cell: &mut Vec<f32>) {
    println!(
        "\n## MILK vs MEAT — every species with a standing food yield, rungs 2 and 3, the whole source (← {WAS_COMMIT})\n"
    );
    println!("Meat: f = 0 at the smallest crew taking 95% of the most any crew takes. Milk: f = 1, nothing culled, no take crew — the keepers are the only workers. Keepers follow the settled head count under each.\n");
    println!("| species | rung | meat food/turn (crew) | meat B/K | meat keepers | meat per worker + keepers | milk food/turn | milk B/K | milk keepers | milk per keeper | milk ÷ meat | per_head now | per_head for 0.5× | per_head for 0.65× |");
    println!("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|");
    for (key, def) in sorted_species(s) {
        let per_head = s
            .now
            .standing_yield_for(&def.display_name)
            .provisions_per_head;
        if per_head <= 0.0 {
            continue;
        }
        for rung in milked_rungs() {
            let (Some(now_herd), Some(was_herd)) = (
                seated_herd(key, def, rung, &s.now, s),
                seated_herd(key, def, rung, &s.was, s),
            ) else {
                continue;
            };
            let kit = herd_default_hunt_kit(
                &s.equipment,
                s.creatures.person(),
                def,
                rung == shipped::animal_pen(),
                &s.carry,
            );
            let meat = settle_meat(&now_herd, &kit, &s.now, s);
            let meat_was = settle_meat(&was_herd, &kit, &s.was, s);
            let milk = settle_milk(&now_herd, &s.now, s);
            let milk_was = settle_milk(&was_herd, &s.was, s);
            every_cell.extend([meat.total, milk.total]);
            let needed: Vec<String> = MILK_TARGETS
                .iter()
                .map(|target| {
                    if milk.total > 0.0 {
                        format!("{:.5}", per_head * target * meat.total / milk.total)
                    } else {
                        "-".to_string()
                    }
                })
                .collect();
            println!(
                "| {} | {rung:?} | {:.3} ({}) ← {:.3} ({}) | {:.2} ← {:.2} | {:.2} ← {:.2} | {:.3} ← {:.3} | {:.3} ← {:.3} | {:.2} ← {:.2} | {:.2} ← {:.2} | {:.3} ← {:.3} | {:.2} ← {:.2} | {per_head:.5} | {} |",
                def.display_name,
                meat.total,
                meat.crew,
                meat_was.total,
                meat_was.crew,
                meat.stock_over_k,
                meat_was.stock_over_k,
                meat.keepers,
                meat_was.keepers,
                meat.per_worker(),
                meat_was.per_worker(),
                milk.total,
                milk_was.total,
                milk.stock_over_k,
                milk_was.stock_over_k,
                milk.keepers,
                milk_was.keepers,
                milk.per_worker(),
                milk_was.per_worker(),
                milk_ratio(&milk, &meat),
                milk_ratio(&milk_was, &meat_was),
                needed.join(" | "),
            );
        }
    }
}

// ---------------------------------------------------------------------------------------------
// The per-band land test — does land limit pens against fields?
// ---------------------------------------------------------------------------------------------

/// The band the land test staffs.
const BAND_WORKERS: u32 = 30;
/// The apron's ground: the Field's reference cropland, and the reference pasture for contrast.
const LAND_TEST_TERRAINS: [TerrainType; 2] =
    [TerrainType::AlluvialPlain, TerrainType::PrairieSteppe];
/// The pens the land test fills the apron with.
const LAND_TEST_PENS: [&str; 2] = ["aurochs", "wild_sheep"];
/// No carnivore feeds on the fixture's herds.
const NO_PREY: [PreyDatum; 0] = [];

/// One kind of source a band can put on its apron, staffed at any crew up to [`BAND_WORKERS`].
struct SourceCurve {
    /// Keeper-turns one such source owes, beside its take crew.
    keepers: f32,
    /// Food/turn off one such source at a take crew of `index + 1`.
    totals: Vec<f32>,
}

/// One allocation of the band: how many of each source, at what take crew each.
#[derive(Clone, Copy, Default)]
struct Plan {
    fields: u32,
    field_crew: u32,
    pens: u32,
    pen_crew: u32,
    food: f32,
    workers: f32,
}

fn field_curve(terrain: TerrainType, s: &Shipped) -> Option<(String, SourceCurve)> {
    let composition = basket_on(terrain, s);
    let crop = best_crop(&composition, shipped::plant_farm(), s)?;
    let patch = seated_patch(terrain, Some((&crop, shipped::plant_farm())), 1.0, s);
    let keepers = keepers_owed(patch_upkeep_demand(
        &patch,
        &s.ladder,
        s.labor.forage.capacity_for(terrain),
        &s.labor.forage,
    ));
    let basket_kit = s.kit(HARVESTING_KIT);
    let totals = (1..=BAND_WORKERS)
        .map(|crew| {
            let carry = forage_carry(&gear(basket_kit.clone(), crew, s), s);
            settle_forage(&patch, &composition, crew, carry, s) * crew as f32
        })
        .collect();
    Some((crop, SourceCurve { keepers, totals }))
}

/// **A fresh pen on `terrain`** — its `K` struck by the sim's own capacity seam over a footprint of
/// that ground's graze (full pasture, no hay), rather than the roster's range biomass the rung tables
/// use. Returns the curve plus `(K from the ground, K from the roster)`.
fn pen_curve(key: &str, terrain: TerrainType, s: &Shipped) -> Option<(SourceCurve, f32, f32)> {
    let (herd, kit, roster_k) = ground_pen(key, terrain, FRESH_PEN_RADIUS, s)?;
    let keepers = keepers_owed(herd_upkeep_demand(&herd, &s.now, &s.ladder));
    let totals = (1..=BAND_WORKERS)
        .map(|crew| hunt_with(&herd, &kit, crew, &s.now, s).food_per_worker * crew as f32)
        .collect();
    Some((
        SourceCurve { keepers, totals },
        herd.carrying_capacity,
        roster_k,
    ))
}

/// A single-tile fence — the radius a fresh Corral puts up.
const FRESH_PEN_RADIUS: u32 = 0;

/// **A pen of `key` fenced at `radius` on `terrain`, seated at the K the SIM gives it** — the
/// footprint seam (`ecological_carrying_capacity`, through `herd_destination_capacity`) over that
/// ground's full pasture, no hay — rather than the roster's range biomass. Returns the seated herd,
/// its default kit, and the roster K it replaced.
fn ground_pen(
    key: &str,
    terrain: TerrainType,
    radius: u32,
    s: &Shipped,
) -> Option<(Herd, KitChoice, f32)> {
    let def = s.now.species.get(key)?;
    let mut herd = seated_herd(key, def, shipped::animal_pen(), &s.now, s)?;
    herd.pen_radius = radius;
    let roster_k = herd.carrying_capacity;
    // **Fenced mid-map**, so a radius-2 disk is not clipped by the fixture map's edge — the same
    // anchor [`footprint_tiles`] counts from.
    let anchor = FIXTURE_ANCHOR;
    herd.corralled_at = Some(anchor);
    herd.current_pos = anchor;
    let mut graze = GrazeRegistry::default();
    for tile in core_sim::grid_utils::hex_range_tiles(
        anchor,
        herd.pen_radius,
        FIXTURE_MAP,
        FIXTURE_MAP,
        FIXTURE_WRAP,
    ) {
        graze.patches.insert(
            tile,
            GrazePatch::new(tile, s.now.graze.capacity_for(terrain)),
        );
    }
    herd.build_destination = Some(shipped::animal_pen());
    let ground_k = herd_destination_capacity(
        &herd,
        Some(def),
        &graze,
        &NO_PREY,
        &s.now,
        &core_sim::LadderConfig::builtin(),
        FIXTURE_MAP,
        FIXTURE_MAP,
        FIXTURE_WRAP,
        &[],
    )
    .expect("a queued pen quotes its destination capacity");
    herd.build_destination = None;
    herd.carrying_capacity = ground_k;
    herd.biomass = ground_k * DEFAULT_ESCAPEMENT_FLOOR;
    herd.biomass_before_regrowth = herd.biomass;
    herd.upkeep_supplied = herd_upkeep_demand(&herd, &s.now, &s.ladder);
    herd.refresh_ecology_phase(&s.now);
    let kit = herd_default_hunt_kit(&s.equipment, s.creatures.person(), def, true, &s.carry);
    Some((herd, kit, roster_k))
}

/// **The smallest crew whose settled take reaches [`LINE_SHARE`] of `line`**, and that take — or the
/// best swept crew when none does.
fn crew_at_line(line: f32, total_at: impl Fn(u32) -> f32) -> (u32, f32) {
    let mut best = (0, 0.0_f32);
    for crew in sweep_crews() {
        let total = total_at(crew);
        if total >= line * LINE_SHARE {
            return (crew, total);
        }
        if total > best.1 {
            best = (crew, total);
        }
    }
    best
}

/// `crew`, or `crew (never: best N%)` when the swept crews never reach [`LINE_SHARE`] of `line`.
fn line_crew_cell(crew: u32, total: f32, line: f32) -> String {
    if total >= line * LINE_SHARE {
        crew.to_string()
    } else {
        format!("{crew} (never: best {:.0}%)", total / line * PERCENT)
    }
}

/// A fraction printed as a percentage.
const PERCENT: f32 = 100.0;

/// The radii a pen is priced at — a fresh fence out to `husbandry.pen_radius_max`.
fn pen_radii(s: &Shipped) -> std::ops::RangeInclusive<u32> {
    FRESH_PEN_RADIUS..=s.now.husbandry.pen_radius_max
}

fn print_ground_pens(s: &Shipped, every_cell: &mut Vec<f32>) {
    println!("\n## RUNG 3 ON THE SIM'S OWN PEN K — the footprint seam over full pasture, no hay\n");
    println!("Per worker = take at the smallest crew reaching 95% of the line ÷ (that crew + keepers). Field rows beside each ground, same measure.\n");
    println!("| ground | source | radius | footprint tiles | K (roster K) | line food/turn | line per tile | crew → 95% | keepers | per worker + keepers |");
    println!("|---|---|---|---|---|---|---|---|---|---|");
    for terrain in LAND_TEST_TERRAINS {
        let composition = basket_on(terrain, s);
        if let Some(crop) = best_crop(&composition, shipped::plant_farm(), s) {
            let patch = seated_patch(terrain, Some((&crop, shipped::plant_farm())), 1.0, s);
            let keepers = keepers_owed(patch_upkeep_demand(
                &patch,
                &s.ladder,
                s.labor.forage.capacity_for(terrain),
                &s.labor.forage,
            ));
            let line = patch_line(&patch, &composition, s);
            let basket_kit = s.kit(HARVESTING_KIT);
            let (crew, total) = crew_at_line(line, |crew| {
                let carry = forage_carry(&gear(basket_kit.clone(), crew, s), s);
                settle_forage(&patch, &composition, crew, carry, s) * crew as f32
            });
            every_cell.push(line);
            println!(
                "| {terrain:?} | Field ({crop}) | - | {PATCH_TILES} | {:.0} | {line:.3} | {:.3} | {} | {keepers:.2} | {:.3} |",
                patch.carrying_capacity,
                line / PATCH_TILES as f32,
                line_crew_cell(crew, total, line),
                total / (crew as f32 + keepers),
            );
        }
        for (key, def) in sorted_species(s) {
            if def.husbandry_ceiling != Some(shipped::animal_pen()) {
                continue;
            }
            for radius in pen_radii(s) {
                let Some((herd, kit, roster_k)) = ground_pen(key, terrain, radius, s) else {
                    continue;
                };
                let tiles = footprint_tiles(&herd, def);
                let line = herd_line(&herd, &s.now);
                let keepers = keepers_owed(herd_upkeep_demand(&herd, &s.now, &s.ladder));
                let (crew, total) = crew_at_line(line, |crew| {
                    hunt_with(&herd, &kit, crew, &s.now, s).food_per_worker * crew as f32
                });
                every_cell.push(line);
                println!(
                    "| {terrain:?} | Pen ({}) | {radius} | {tiles} | {:.0} ({roster_k:.0}) | {line:.3} | {:.3} | {} | {keepers:.2} | {:.3} |",
                    def.display_name,
                    herd.carrying_capacity,
                    line / tiles as f32,
                    line_crew_cell(crew, total, line),
                    total / (crew as f32 + keepers),
                );
            }
        }
    }
}

/// Every `(count, crew, workers, food)` a band could put on one kind of source, `(0, 0, 0, 0)`
/// included, at a uniform crew per source.
fn options(curve: Option<&SourceCurve>, slots: usize) -> Vec<(u32, u32, f32, f32)> {
    let mut out = vec![(0, 0, 0.0, 0.0)];
    let Some(curve) = curve else {
        return out;
    };
    for count in 1..=slots as u32 {
        for crew in 1..=BAND_WORKERS {
            let workers = count as f32 * (crew as f32 + curve.keepers);
            if workers <= BAND_WORKERS as f32 {
                let food = count as f32 * curve.totals[crew as usize - 1];
                out.push((count, crew, workers, food));
            }
        }
    }
    out
}

/// The most food the band's [`BAND_WORKERS`] can take off fields and pens together.
fn best_plan(field: Option<&SourceCurve>, pen: Option<&SourceCurve>, slots: usize) -> Plan {
    let mut best = Plan::default();
    let pen_options = options(pen, slots);
    for (fields, field_crew, field_workers, field_food) in options(field, slots) {
        for (pens, pen_crew, pen_workers, pen_food) in &pen_options {
            let workers = field_workers + pen_workers;
            let food = field_food + pen_food;
            if workers <= BAND_WORKERS as f32 && food > best.food {
                best = Plan {
                    fields,
                    field_crew,
                    pens: *pens,
                    pen_crew: *pen_crew,
                    food,
                    workers,
                };
            }
        }
    }
    best
}

fn plan_cell(plan: &Plan) -> String {
    format!(
        "{:.2} food/turn ({:.3}/worker) — {} field(s) × {} crew, {} pen(s) × {} crew, {:.1} workers",
        plan.food,
        plan.food / BAND_WORKERS as f32,
        plan.fields,
        plan.field_crew,
        plan.pens,
        plan.pen_crew,
        plan.workers,
    )
}

fn print_band_land_test(s: &Shipped, every_cell: &mut Vec<f32>) {
    let apron = core_sim::grid_utils::hex_range_tiles(
        FIXTURE_ANCHOR,
        s.labor.band_work_range,
        FIXTURE_MAP,
        FIXTURE_MAP,
        FIXTURE_WRAP,
    )
    .len();
    println!(
        "\n## PER-BAND LAND TEST — {BAND_WORKERS} workers, an apron of {apron} tiles (`band_work_range` {}), every tile one ground\n",
        s.labor.band_work_range
    );
    println!("Fields and pens on the SAME apron: the forage layer and the graze layer are separate stocks on each tile, so both counts are bounded by the apron separately. Each pen is a single-tile fence (radius 0) whose K is the sim's own footprint seam over that ground's full pasture, no hay. Uniform crew per source; keepers counted as workers; food is net — a pen's feed is its footprint's grass, not food.\n");
    println!("| ground | source | keepers each | K ground (roster) | best all-fields | best all-pens | best mix |");
    println!("|---|---|---|---|---|---|---|");
    for terrain in LAND_TEST_TERRAINS {
        let field = field_curve(terrain, s);
        let all_fields = best_plan(field.as_ref().map(|(_, c)| c), None, apron);
        every_cell.push(all_fields.food);
        if let Some((crop, curve)) = &field {
            println!(
                "| {terrain:?} | Field ({crop}) | {:.2} | - | {} | - | - |",
                curve.keepers,
                plan_cell(&all_fields),
            );
        }
        for key in LAND_TEST_PENS {
            let Some((pen, ground_k, roster_k)) = pen_curve(key, terrain, s) else {
                continue;
            };
            let all_pens = best_plan(None, Some(&pen), apron);
            let mix = best_plan(field.as_ref().map(|(_, c)| c), Some(&pen), apron);
            every_cell.push(all_pens.food);
            println!(
                "| {terrain:?} | Pen ({key}) | {:.2} | {ground_k:.0} ({roster_k:.0}) | {} | {} | {} |",
                pen.keepers,
                plan_cell(&all_fields),
                plan_cell(&all_pens),
                plan_cell(&mix),
            );
        }
    }
}

// ---------------------------------------------------------------------------------------------
// THE PER-WORKER FOOD TABLE — one table, every source, every step of both ladders
// ---------------------------------------------------------------------------------------------
//
//   cargo test -p core_sim --test food_rate_survey food_per_worker_table -- --ignored --nocapture
//
// Food per worker per turn on the shipped path (the settled projection the survey uses, with the
// stocked kit), at ONE worker and at the crew that takes the source's sustained yield ("line crew").
// "net" divides by the keepers the rung owes as well as the takers. A plant is read as a stand of
// that one species on its richest host biome (the whole tile as that plant), so plant rows are a
// species' own capability, not a tile's mixed basket.

/// The shares of a build the table prices a rung at.
const BUILD_SHARES: [f32; 3] = [0.0, 0.5, 1.0];

/// Where an animal source stands on its ladder.
#[derive(Clone, Copy)]
enum AnimalStep {
    Wild,
    /// A `Tame` this share built.
    Tame(f32),
    /// A pen this share built (the herd is fully tamed).
    Pen(f32),
}

impl AnimalStep {
    fn label(self) -> String {
        match self {
            AnimalStep::Wild => "wild".to_string(),
            AnimalStep::Tame(f) => format!("tame {:>3.0}%", f * PERCENT),
            AnimalStep::Pen(f) => format!("pen  {:>3.0}%", f * PERCENT),
        }
    }
}

/// A herd standing at `step` on the animal ladder, seated at `floor · K` like every survey herd.
fn herd_at_step(key: &str, def: &SpeciesDef, step: AnimalStep, s: &Shipped) -> Option<Herd> {
    let fauna: &FaunaConfig = &s.now;
    let ceiling = def.husbandry_ceiling;
    match step {
        AnimalStep::Wild => {}
        AnimalStep::Tame(_) if ceiling == Some(shipped::animal_wild()) => return None,
        AnimalStep::Pen(_) if ceiling != Some(shipped::animal_pen()) => return None,
        _ => {}
    }
    let range_capacity = def.biomass[1];
    let mut herd = Herd::new(
        format!("table_{key}"),
        def.display_name.clone(),
        def.size_class,
        FIXTURE_TILES.to_vec(),
        range_capacity,
        range_capacity,
        def.fodder_per_biomass,
        def.regrowth_rate.unwrap_or(fauna.ecology.regrowth_rate),
        def.body_mass,
        shipped::root_standing(shipped::animal()),
    );
    herd.husbandry_ceiling = def.husbandry_ceiling;
    herd.taming_cost_multiplier = fauna.taming_cost_multiplier_for(&herd.species);
    let tame_width = herd.rung_cost(shipped::animal_pastoral(), &s.ladder);
    let pen_width = herd.rung_cost(shipped::animal_pen(), &s.ladder);
    match step {
        AnimalStep::Wild => {}
        AnimalStep::Tame(share) => {
            assert!(herd.tame_outright(SURVEY_FACTION, &s.ladder));
            herd.set_ladder_position(share * tame_width, &s.ladder);
        }
        AnimalStep::Pen(share) => {
            assert!(herd.tame_outright(SURVEY_FACTION, &s.ladder));
            if share >= 1.0 {
                assert!(herd.corral_at(FIXTURE_TILES[0], &s.ladder));
            } else {
                herd.set_ladder_position(tame_width + share * pen_width, &s.ladder);
            }
        }
    }
    herd.carrying_capacity =
        (range_capacity * herd_density_gain(&herd.standing(), &herd, fauna)).min(
            herd_space_capacity(footprint_tiles(&herd, def), herd.body_mass, fauna),
        );
    herd.biomass = herd.carrying_capacity * DEFAULT_ESCAPEMENT_FLOOR;
    herd.biomass_before_regrowth = herd.biomass;
    herd.upkeep_supplied = herd_upkeep_demand(&herd, fauna, &s.ladder);
    herd.refresh_ecology_phase(fauna);
    Some(herd)
}

/// One table cell group.
#[derive(Clone, Copy, Default)]
struct TableRow {
    one_raw: f32,
    one_net: f32,
    line_crew: u32,
    line_raw: f32,
    line_net: f32,
    line: f32,
    keepers: f32,
}

impl TableRow {
    fn print(&self, label: &str) {
        println!(
            "    {label:<10} 1w {:>6.3} (net {:>6.3}) | line {:>6.3}/turn crew {:>3} -> {:>6.3} (net {:>6.3}) | keepers {:.2}",
            self.one_raw,
            self.one_net,
            self.line,
            self.line_crew,
            self.line_raw,
            self.line_net,
            self.keepers
        );
    }
}

fn animal_table_row(herd: &Herd, def: &SpeciesDef, corralled: bool, s: &Shipped) -> TableRow {
    let kit = herd_default_hunt_kit(&s.equipment, s.creatures.person(), def, corralled, &s.carry);
    let keepers = keepers_owed(herd_upkeep_demand(herd, &s.now, &s.ladder));
    let one_raw = hunt_with(herd, &kit, ONE_WORKER, &s.now, s).food_per_worker;
    let line = herd_line(herd, &s.now);
    let (crew, total) = crew_at_line(line, |crew| {
        hunt_with(herd, &kit, crew, &s.now, s).food_per_worker * crew as f32
    });
    let line_raw = if crew == 0 { 0.0 } else { total / crew as f32 };
    TableRow {
        one_raw,
        one_net: with_keepers(one_raw, ONE_WORKER, keepers),
        line_crew: crew,
        line_raw,
        line_net: if crew == 0 {
            0.0
        } else {
            with_keepers(line_raw, crew, keepers)
        },
        line,
        keepers,
    }
}

/// The best host biome of a plant: the one with the most forage capacity (ties by name).
fn richest_host(def: &core_sim::FloraDef, s: &Shipped) -> Option<TerrainType> {
    let mut hosts: Vec<(TerrainType, f32)> = def
        .host_biomes
        .keys()
        .map(|terrain| (*terrain, s.labor.forage.capacity_for(*terrain)))
        .filter(|(_, capacity)| *capacity > 0.0)
        .collect();
    hosts.sort_by(|a, b| {
        b.1.total_cmp(&a.1)
            .then_with(|| format!("{:?}", a.0).cmp(&format!("{:?}", b.0)))
    });
    hosts.first().map(|(terrain, _)| *terrain)
}

#[derive(Clone, Copy)]
enum PlantStep {
    Wild,
    Tended(f32),
    Field(f32),
}

impl PlantStep {
    fn label(self) -> String {
        match self {
            PlantStep::Wild => "wild".to_string(),
            PlantStep::Tended(f) => format!("tend {:>3.0}%", f * PERCENT),
            PlantStep::Field(f) => format!("field{:>3.0}%", f * PERCENT),
        }
    }
}

fn plant_table_row(
    species: &str,
    def: &core_sim::FloraDef,
    terrain: TerrainType,
    step: PlantStep,
    s: &Shipped,
) -> Option<TableRow> {
    match step {
        PlantStep::Tended(_) if def.cultivation_ceiling == Some(shipped::plant_wild()) => {
            return None
        }
        PlantStep::Field(_) if def.cultivation_ceiling != Some(shipped::plant_farm()) => {
            return None
        }
        _ => {}
    }
    let composition = vec![FloraShare {
        species: species.to_string(),
        share: 1.0,
    }];
    let tile_capacity = s.labor.forage.capacity_for(terrain);
    let mut patch = ForagePatch::new(
        basket::TILE,
        tile_capacity,
        shipped::root_standing(shipped::plant()),
    );
    if !matches!(step, PlantStep::Wild) {
        patch.owner = Some(SURVEY_FACTION);
        patch.species = Some(species.to_string());
        let tended_width = core_sim::patch_rung_span(&patch, shipped::plant_tended(), &s.ladder).1;
        let field_width = core_sim::patch_rung_span(&patch, shipped::plant_farm(), &s.ladder).1;
        let position = match step {
            PlantStep::Wild => 0.0,
            PlantStep::Tended(share) => share * tended_width,
            PlantStep::Field(share) => tended_width + share * field_width,
        };
        patch.set_ladder_position(position, &s.ladder);
    }
    patch.carrying_capacity = patch_carrying_capacity(tile_capacity, &patch, &s.labor.forage);
    patch.biomass = patch.carrying_capacity * DEFAULT_ESCAPEMENT_FLOOR;
    patch.biomass_before_regrowth = patch.biomass;
    let keepers = keepers_owed(patch_upkeep_demand(
        &patch,
        &s.ladder,
        tile_capacity,
        &s.labor.forage,
    ));
    let basket_kit = s.kit(HARVESTING_KIT);
    let carry_at = |workers: u32| forage_carry(&gear(basket_kit.clone(), workers, s), s);
    let one_raw = settle_forage(&patch, &composition, ONE_WORKER, carry_at(ONE_WORKER), s);
    let line = patch_line(&patch, &composition, s);
    let (crew, total) = crew_at_line(line, |crew| {
        settle_forage(&patch, &composition, crew, carry_at(crew), s) * crew as f32
    });
    let line_raw = if crew == 0 { 0.0 } else { total / crew as f32 };
    Some(TableRow {
        one_raw,
        one_net: with_keepers(one_raw, ONE_WORKER, keepers),
        line_crew: crew,
        line_raw,
        line_net: if crew == 0 {
            0.0
        } else {
            with_keepers(line_raw, crew, keepers)
        },
        line,
        keepers,
    })
}

fn median(values: &mut [f32]) -> f32 {
    values.sort_by(|a, b| a.total_cmp(b));
    if values.is_empty() {
        0.0
    } else {
        values[values.len() / 2]
    }
}

type Rows = Vec<(String, Vec<Option<TableRow>>)>;

/// `min / median / max` of one pick over the roster at one step.
fn column(rows: &Rows, index: usize, pick: fn(&TableRow) -> f32) -> String {
    let mut values: Vec<f32> = rows
        .iter()
        .filter_map(|(_, line)| line.get(index).copied().flatten())
        .map(|row| pick(&row))
        .collect();
    if values.is_empty() {
        return "n/a".to_string();
    }
    let min = values.iter().copied().fold(f32::INFINITY, f32::min);
    let max = values.iter().copied().fold(0.0_f32, f32::max);
    format!("{min:.3} / {:.3} / {max:.3}", median(&mut values))
}

#[test]
#[ignore = "a printing probe: run with --ignored --nocapture"]
fn food_per_worker_table() {
    let s = Shipped::load();
    println!(
        "\nFOOD PER WORKER PER TURN — one table. 1w = a single worker; line = the stock's sustained \
         yield, crew = fewest workers reaching {:.0}% of it; net = per worker counting the keepers the \
         rung owes. Stocked band, floor {:.2}, settled turns {WARMUP_TURNS}..{}.",
        LINE_SHARE * PERCENT,
        DEFAULT_ESCAPEMENT_FLOOR,
        WARMUP_TURNS + MEASURED_TURNS
    );

    let animal_steps: Vec<AnimalStep> = std::iter::once(AnimalStep::Wild)
        .chain(BUILD_SHARES.iter().map(|f| AnimalStep::Tame(*f)))
        .chain(BUILD_SHARES.iter().map(|f| AnimalStep::Pen(*f)))
        .collect();
    let mut animals: Rows = Vec::new();
    println!("\n== ANIMALS (hunt, a stocked band; tame/pen rows owe keepers) ==");
    for (key, def) in sorted_species(&s) {
        let mut line = Vec::new();
        let mut any = false;
        println!("  {key} ({})", def.display_name);
        for step in &animal_steps {
            let corralled = matches!(step, AnimalStep::Pen(f) if *f >= 1.0);
            let row = herd_at_step(key, def, *step, &s)
                .map(|herd| animal_table_row(&herd, def, corralled, &s));
            if let Some(row) = &row {
                row.print(&step.label());
                any = true;
            }
            line.push(row);
        }
        if any {
            animals.push((key.clone(), line));
        }
    }

    let plant_steps: Vec<PlantStep> = std::iter::once(PlantStep::Wild)
        .chain(BUILD_SHARES.iter().map(|f| PlantStep::Tended(*f)))
        .chain(BUILD_SHARES.iter().map(|f| PlantStep::Field(*f)))
        .collect();
    let mut plants: Rows = Vec::new();
    println!(
        "\n== PLANTS (gather; a stand of that species on its richest host biome; farm == field) =="
    );
    let mut roster: Vec<(&String, &core_sim::FloraDef)> = s.flora.species.iter().collect();
    roster.sort_by(|a, b| a.0.cmp(b.0));
    for (key, def) in roster {
        if def.yield_.provisions_per_biomass <= 0.0 {
            continue;
        }
        let Some(terrain) = richest_host(def, &s) else {
            continue;
        };
        println!("  {key} on {terrain:?}");
        let mut line = Vec::new();
        for step in &plant_steps {
            let row = plant_table_row(key, def, terrain, *step, &s);
            if let Some(row) = &row {
                row.print(&step.label());
            }
            line.push(row);
        }
        plants.push((key.clone(), line));
    }

    print_landed_column(&s);

    let pairs: [(&str, usize); 7] = [
        ("wild hunt  vs wild gather    ", 0),
        ("tame   0%  vs tended   0%    ", 1),
        ("tame  50%  vs tended  50%    ", 2),
        ("tame 100%  vs tended 100%    ", 3),
        ("pen    0%  vs field    0%    ", 4),
        ("pen   50%  vs field   50%    ", 5),
        ("pen  100%  vs field 100%/farm", 6),
    ];
    println!("\n== STEP PAIRS — 1-worker NET food/turn (min / median / max over the roster) ==");
    for (label, index) in pairs {
        println!(
            "  {label}  animals {}  |  plants {}",
            column(&animals, index, |r| r.one_net),
            column(&plants, index, |r| r.one_net)
        );
    }
    println!("\n== STEP PAIRS — LINE-CREW NET food/turn per worker ==");
    for (label, index) in pairs {
        println!(
            "  {label}  animals {}  |  plants {}",
            column(&animals, index, |r| r.line_net),
            column(&plants, index, |r| r.line_net)
        );
    }
}

// ---------------------------------------------------------------------------------------------
// FOOD LANDED HOME AND EATEN - the column the per-worker table above does not state
// ---------------------------------------------------------------------------------------------
//
// The rows above are the take AT THE SOURCE. Past the work range a source is a party: it walks out,
// porters ferry packs home, and flesh rots on the walk; and a kill the band cannot eat within its
// shelf life rots in the larder. This column strikes both for ONE worker on a wild source with its
// equipped kit (the stalking / trapping kit a herd is hunted under, the basket for a plant), at a
// typical far distance, so the per-hand comparison between a hunter and a gatherer is the one the
// larder sees.

/// A typical far source's hex distance from camp - past the work range (2), so a party posts.
const FAR_DISTANCE_HEXES: u32 = 5;

/// A typical band's people, whose hunting meal sets what a kill can be eaten of before it spoils.
const TYPICAL_BAND_PEOPLE: f32 = 30.0;

/// What one worker lands home, and the part of it that is eaten.
#[derive(Clone, Copy, Default)]
struct Landed {
    /// Food per worker-turn arriving home and keeping, net of the walk out, the porters and the
    /// transit rot (`work_party::forecast_*_caravan`'s `rate_home`).
    home: f32,
    /// `home` less the share of each kill the band cannot eat within its keeping class's shelf life
    /// (a plant keeps, so it is `home`).
    eaten: f32,
    /// The food one animal lands and the food a band of [`TYPICAL_BAND_PEOPLE`] eats within the
    /// class's shelf life; `0` for a plant.
    kill: f32,
    meal: f32,
}

fn far_party(workers: u32, s: &Shipped) -> core_sim::WorkParty {
    let walk = FAR_DISTANCE_HEXES.saturating_sub(s.labor.band_work_range);
    let mut party = core_sim::WorkParty::posted(FIXTURE_TILES[0], walk, walk);
    party.restamp(FIXTURE_TILES[0], workers, walk, walk);
    party
}

fn animal_landed(herd: &Herd, def: &SpeciesDef, workers: u32, s: &Shipped) -> Landed {
    let kit = herd_default_hunt_kit(&s.equipment, s.creatures.person(), def, false, &s.carry);
    let g = gear(kit, workers, s);
    let demographics = DemographicsConfig::builtin();
    let forecast = core_sim::work_party::forecast_hunt_caravan(
        &far_party(workers, s),
        herd,
        &s.now,
        hunt_carry(&g, s),
        hunt_carry(&g, s),
        &hunt_party(&g, herd.body_mass, s),
        UNIT_OUTPUT_MULTIPLIER,
        DEFAULT_ESCAPEMENT_FLOOR,
        0.0,
        false,
        s.labor.yield_average_horizon_turns,
        &demographics.keeping,
        // What the typical band eats a turn: a pack that lands aged by its walk keeps only the
        // meals it has left at that rate.
        TYPICAL_BAND_PEOPLE * s.per_capita_draw,
        &core_sim::MaterialsConfig::builtin(),
    );
    // What the band can eat: the row's own figure is the walk's rot alone.
    let home = forecast.rate_home * forecast.eaten_fraction / workers as f32;
    let class = s
        .now
        .keeping_for(&herd.species)
        .unwrap_or(&demographics.keeping.kill_fallback_class);
    let shelf =
        core_sim::spoilage::base_shelf_life(&demographics.keeping, class).unwrap_or(f32::INFINITY);
    let kill = herd.body_mass * s.now.hunt_yield_for(&herd.species).provisions_per_biomass;
    let meal = TYPICAL_BAND_PEOPLE * s.per_capita_draw * shelf;
    let kept = if kill > 0.0 {
        (meal / kill).min(1.0)
    } else {
        1.0
    };
    Landed {
        home,
        eaten: home * kept,
        kill,
        meal,
    }
}

fn plant_landed(species: &str, terrain: TerrainType, s: &Shipped) -> Landed {
    let composition = vec![FloraShare {
        species: species.to_string(),
        share: 1.0,
    }];
    let tile_capacity = s.labor.forage.capacity_for(terrain);
    let mut patch = ForagePatch::new(
        basket::TILE,
        tile_capacity,
        shipped::root_standing(shipped::plant()),
    );
    patch.carrying_capacity = patch_carrying_capacity(tile_capacity, &patch, &s.labor.forage);
    patch.biomass = patch.carrying_capacity * DEFAULT_ESCAPEMENT_FLOOR;
    patch.biomass_before_regrowth = patch.biomass;
    let g = gear(s.kit(HARVESTING_KIT), ONE_WORKER, s);
    let forecast = core_sim::work_party::forecast_forage_caravan(
        &far_party(ONE_WORKER, s),
        &patch,
        &composition,
        &s.labor.forage,
        &s.flora,
        forage_carry(&g, s),
        forage_hold(&g, s),
        FULL_SEASONAL_WEIGHT,
        UNIT_OUTPUT_MULTIPLIER,
        DEFAULT_ESCAPEMENT_FLOOR,
        &TakeSelection::EVERYTHING,
        0.0,
        false,
        s.labor.yield_average_horizon_turns,
        &DemographicsConfig::builtin().keeping,
    );
    Landed {
        home: forecast.rate_home,
        eaten: forecast.rate_home,
        ..Landed::default()
    }
}

fn print_landed_column(s: &Shipped) {
    println!(
        "\n== FOOD LANDED HOME AND EATEN, ONE WORKER, WILD, EQUIPPED KIT, {FAR_DISTANCE_HEXES} HEXES OUT ==\n\
         at source = the row above; home = net of the walk out, the porters and the transit rot; \
         eaten = home less the share of a kill a band of {TYPICAL_BAND_PEOPLE:.0} cannot eat within \
         its keeping class's shelf life (kill / meal food)."
    );
    println!("  ANIMALS");
    for (key, def) in sorted_species(s) {
        let Some(herd) = herd_at_step(key, def, AnimalStep::Wild, s) else {
            continue;
        };
        let source = animal_table_row(&herd, def, false, s).one_raw;
        let landed = animal_landed(&herd, def, ONE_WORKER, s);
        println!(
            "    {key:<14} at source {source:>6.3} | home {:>6.3} | eaten {:>6.3}   (kill {:.2}, meal {:.1})",
            landed.home, landed.eaten, landed.kill, landed.meal
        );
    }
    println!("  PLANTS (basket)");
    let mut roster: Vec<(&String, &core_sim::FloraDef)> = s.flora.species.iter().collect();
    roster.sort_by(|a, b| a.0.cmp(b.0));
    for (key, def) in roster {
        if def.yield_.provisions_per_biomass <= 0.0 {
            continue;
        }
        let Some(terrain) = richest_host(def, s) else {
            continue;
        };
        let Some(row) = plant_table_row(key, def, terrain, PlantStep::Wild, s) else {
            continue;
        };
        let landed = plant_landed(key, terrain, s);
        println!(
            "    {key:<14} at source {:>6.3} | home {:>6.3} | eaten {:>6.3}",
            row.one_raw, landed.home, landed.eaten
        );
    }
}

// ---------------------------------------------------------------------------------------------
// The ladder's orderings, asserted on the same rows the table prints.
// ---------------------------------------------------------------------------------------------

/// Small game that pens, and the boar: the animals whose one-worker net must climb every step.
const PENNED_SMALL_GAME_AND_BOAR: [&str; 4] = ["boar", "fowl", "rabbit", "snow_hare"];

/// The berry stand every wild level is read against.
const BERRY_STAND: &str = "berry_scrub";

/// How far a small game's wild one-worker net may sit from the berry stand's, as a share of it.
const BERRY_BAND: f32 = 0.10;

/// The wild grains, which sit below the berry stand and below small game.
const WILD_GRAINS: [&str; 2] = ["wild_emmer", "wild_rice"];

fn animal_rows(key: &str, s: &Shipped) -> Vec<(AnimalStep, TableRow)> {
    let def = s.now.species.get(key).expect("a shipped species");
    let steps = std::iter::once(AnimalStep::Wild)
        .chain(BUILD_SHARES.iter().map(|f| AnimalStep::Tame(*f)))
        .chain(BUILD_SHARES.iter().map(|f| AnimalStep::Pen(*f)));
    steps
        .filter_map(|step| {
            let corralled = matches!(step, AnimalStep::Pen(f) if f >= 1.0);
            herd_at_step(key, def, step, s)
                .map(|herd| (step, animal_table_row(&herd, def, corralled, s)))
        })
        .collect()
}

fn plant_row_at(key: &str, step: PlantStep, s: &Shipped) -> Option<TableRow> {
    let def = s.flora.species.get(key).expect("a shipped plant");
    let terrain = richest_host(def, s)?;
    plant_table_row(key, def, terrain, step, s)
}

/// How far a step's one-worker net may sit under the step before it, as a share of it. The lone
/// hunter's take is the fight's expectation (`E[min(damage, bodies standing)]`), which is nearly
/// flat across a build step for a quarry the fight already binds; what moves is the keepers' bill
/// by a hair, so the climb is asserted to a tenth of a percent rather than to the last float bit.
const STEP_NET_SLACK: f32 = 0.001;

/// **A lone worker never loses by finishing the Tame or the pen.** Net of keepers, one worker earns
/// no less at each step than the one before: wild, tame 50%, tame 100%, pen 50%, pen 100% - for the
/// boar and every small game that pens.
#[test]
fn a_lone_workers_net_climbs_every_animal_step() {
    let s = Shipped::load();
    for key in PENNED_SMALL_GAME_AND_BOAR {
        let nets: Vec<(String, f32)> = animal_rows(key, &s)
            .into_iter()
            .filter(
                |(step, _)| !matches!(step, AnimalStep::Tame(f) | AnimalStep::Pen(f) if *f == 0.0),
            )
            .map(|(step, row)| (step.label(), row.one_net))
            .collect();
        assert_eq!(nets.len(), 5, "{key}: wild, tame 50/100, pen 50/100");
        for pair in nets.windows(2) {
            assert!(
                pair[0].1 <= pair[1].1 * (1.0 + STEP_NET_SLACK),
                "{key}: {} nets {} but {} nets {}",
                pair[0].0,
                pair[0].1,
                pair[1].0,
                pair[1].1
            );
        }
    }
}

/// **Tending and sowing break even for one worker.** For every plant with those rungs, one worker's
/// net of keepers at tended 50%, tended 100%, field 50% and field 100% is at least the wild gather,
/// and the line crew's net never falls from wild to tended to field.
#[test]
fn tending_and_sowing_pay_a_lone_worker_at_least_the_wild_gather() {
    let s = Shipped::load();
    let mut checked_fields = 0;
    for key in s.flora.species.keys() {
        let Some(wild) = plant_row_at(key, PlantStep::Wild, &s) else {
            continue;
        };
        let Some(tended) = plant_row_at(key, PlantStep::Tended(1.0), &s) else {
            continue;
        };
        for step in [PlantStep::Tended(0.5), PlantStep::Tended(1.0)] {
            let row = plant_row_at(key, step, &s).expect("a tendable plant");
            assert!(
                row.one_net >= wild.one_net,
                "{key} {}: nets {} below its wild {}",
                step.label(),
                row.one_net,
                wild.one_net
            );
        }
        assert!(tended.line_net >= wild.line_net, "{key}: tended line crew");
        if let Some(field) = plant_row_at(key, PlantStep::Field(1.0), &s) {
            checked_fields += 1;
            for step in [PlantStep::Field(0.5), PlantStep::Field(1.0)] {
                let row = plant_row_at(key, step, &s).expect("a sowable plant");
                assert!(
                    row.one_net >= wild.one_net,
                    "{key} {}: nets {} below its wild {}",
                    step.label(),
                    row.one_net,
                    wild.one_net
                );
            }
            assert!(field.line_net >= tended.line_net, "{key}: field line crew");
        }
    }
    assert!(checked_fields > 0, "liveness: some plant reaches a field");
}

/// **Small game stands level with the berries, and the wild grains sit below both.**
#[test]
fn small_game_is_level_with_berries_and_wild_grain_is_below() {
    let s = Shipped::load();
    let berries = plant_row_at(BERRY_STAND, PlantStep::Wild, &s)
        .expect("berries are shipped")
        .one_net;
    let mut lowest_small_game = f32::MAX;
    for key in ["fowl", "rabbit", "snow_hare"] {
        let wild = animal_rows(key, &s)[0].1.one_net;
        lowest_small_game = lowest_small_game.min(wild);
        assert!(
            (wild - berries).abs() <= berries * BERRY_BAND,
            "{key}: wild nets {wild} against berries {berries}"
        );
    }
    for key in WILD_GRAINS {
        let wild = plant_row_at(key, PlantStep::Wild, &s)
            .expect("a shipped grain")
            .one_net;
        assert!(
            wild < berries && wild < lowest_small_game,
            "{key}: wild grain nets {wild}, berries {berries}, lowest small game {lowest_small_game}"
        );
    }
}

// ---------------------------------------------------------------------------------------------
// What a pen pays against what the same herd pays wild
// ---------------------------------------------------------------------------------------------

/// The `husbandry.pen_gain` the survey is first priced at, to put the before beside the shipped value.
const PEN_GAIN_BEFORE: f32 = 1.5;
/// The `pen_gain` under consideration, priced beside the shipped one.
const PEN_GAIN_PROPOSED: f32 = 2.7;

/// **EVERY SPECIES A PEN REACHES: the wild steady-state line against the pen's** (a printing probe,
/// `cargo test -p core_sim --test food_rate_survey pen_against_wild -- --ignored --nocapture`).
///
/// Both lines are the herd's own sustainable yield (MSY, food/turn): the wild one at the roster's
/// range `K` and wild `r`, the penned one at the pen's `K` (the range `K` times the pen density,
/// bounded by the fenced footprint's space) and `r = min(cap, wild r × pen_gain)`, at the herd's
/// default fence. It prints at `pen_gain` [`PEN_GAIN_BEFORE`] and [`PEN_GAIN_PROPOSED`], and puts the
/// pen's food per footprint tile beside a reference Farm's food per tile (the median Field line over
/// the land-test grounds). It tunes nothing: it states which term (the regrowth cap, the pen's `K`
/// against the range `K`) moves a ratio off the gain.
#[test]
#[ignore = "a printing probe: run with --ignored --nocapture"]
fn pen_against_wild() {
    let s = Shipped::load();
    let mut farm_per_tile: Vec<f32> = LAND_TEST_TERRAINS
        .iter()
        .filter_map(|terrain| {
            let composition = basket_on(*terrain, &s);
            let crop = best_crop(&composition, shipped::plant_farm(), &s)?;
            let patch = seated_patch(*terrain, Some((&crop, shipped::plant_farm())), 1.0, &s);
            Some(patch_line(&patch, &composition, &s) / PATCH_TILES as f32)
        })
        .collect();
    let farm_per_tile = median(&mut farm_per_tile);
    println!("\n## PEN AGAINST WILD, per species the pen reaches\n");
    println!("Reference Farm food per tile (median Field over the land-test grounds): {farm_per_tile:.3}\n");
    println!("| species | pen_gain | wild r | pen r | wild K | pen K | wild food/turn | pen food/turn | pen / wild | footprint tiles | pen food per tile | per tile / Farm |");
    println!("|---|---|---|---|---|---|---|---|---|---|---|---|");
    for gain in [PEN_GAIN_BEFORE, PEN_GAIN_PROPOSED] {
        let mut fauna = (*s.now).clone();
        fauna.husbandry.pen_gain = gain;
        for (key, def) in sorted_species(&s) {
            if def.husbandry_ceiling != Some(shipped::animal_pen()) {
                continue;
            }
            let (Some(wild), Some(pen)) = (
                seated_herd(key, def, shipped::animal_wild(), &fauna, &s),
                seated_herd(key, def, shipped::animal_pen(), &fauna, &s),
            ) else {
                continue;
            };
            let wild_line = herd_line(&wild, &fauna);
            let pen_line = herd_line(&pen, &fauna);
            let tiles = footprint_tiles(&pen, def);
            let per_tile = pen_line / tiles as f32;
            println!(
                "| {} | {gain:.1} | {:.3} | {:.3} | {:.0} | {:.0} | {wild_line:.3} | {pen_line:.3} | {:.2} | {tiles} | {per_tile:.3} | {:.2} |",
                def.display_name,
                herd_ecology(&wild, &fauna).regrowth_rate,
                herd_ecology(&pen, &fauna).regrowth_rate,
                wild.carrying_capacity,
                pen.carrying_capacity,
                pen_line / wild_line.max(f32::EPSILON),
                per_tile / farm_per_tile.max(f32::EPSILON),
            );
        }
    }
}
