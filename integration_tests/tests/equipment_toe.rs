//! **The minimal TOE — three kits, one job each, one cliff apiece**
//! (`docs/plan_hunt_through_combat.md` §4.8, `docs/plan_early_game_labor.md` → "Equipment / TOE").
//!
//! Pinned against **real turns through the real systems and the real snapshot export**, because the
//! three halves of this slice have deliberately different shapes and must not be allowed to hide in
//! one aggregate:
//!
//! - **Spears decide whether a take happens at all.** The kill resolves through
//!   `combat::resolve_fight`, so `max(0, attack − defense)` is the gate: a spear-armed band takes Red
//!   Deer and a bare-handed one takes **nothing** from them, at any headcount.
//! - **The sled decides how much of the kill comes home.** `hunt.per_worker_biomass_capacity` is live
//!   in every hunt take, so a sledless party genuinely hauls less — and, on a big enough body, leaves
//!   meat on the range as `wasted`.
//! - **Baskets decide how much a gatherer gathers.** Before §4.8's "one kit, one job" correction the
//!   forage web had no kit at all: the kit called *baskets* raised the *hunt's* haul, which is a
//!   physical nonsense (you drag a carcass; you do not put it in a container).
//!
//! **Every ordering assertion here is paired with a liveness assertion** on *both* sides of the tier,
//! never just "the equipped one is bigger". And the split itself is pinned by two cross-checks —
//! baskets must not touch the hunt, the sled must not touch foraging — because that is exactly the
//! confusion this slice corrects.

use bevy::{math::UVec2, prelude::Entity};
use core_sim::shipped;
use core_sim::TakeSelection;
use core_sim::{
    available_workers, build_test_app, run_turn, BandEquipment, CreaturesConfig, EffectTier,
    EquipmentConfig, EquipmentStat, FaunaConfigHandle, ForageRegistry, Herd, HerdRegistry,
    LaborAllocation, LaborAssignment, LaborConfig, LaborTarget, MaterialsConfig, PopulationCohort,
    RecipesConfig, SimulationConfig, SizeClass, SnapshotHistory, SourcePriority, Tile,
};
use sim_schema::state::PopulationCohortState;

/// The shipped default `map_seed` is `0` ("seed from entropy"), so a test must pin its own. Same
/// seed as the other food-ledger integration tests, for no reason beyond reproducibility.
const SEED: u64 = 119_304_647;
/// **Red Deer** — a herbivore with `ferocity 0.15`, so the Phase-0 hunt-danger fight genuinely fires
/// without the aurochs-scale casualties that would churn the working-age bracket between turns.
const DEER: &str = "Red Deer";
const HERD_ID: &str = "toe_deer";
/// Standing stock far above anything a band can take, so the **escapement** never binds and the take
/// is decided by the crew — which is where the carry tier lives.
const HERD_BIOMASS: f32 = 6_000.0;
/// `Red Deer` body mass (`fauna_config.json`), the quantum the take is rounded to.
const DEER_BODY_MASS: f32 = 15.0;
const DEER_REGROWTH: f32 = 0.1;
const DEER_FODDER_PER_BIOMASS: f32 = 0.05;
/// **Wild Horses** — the *sled* half's quarry, and it has to be a different animal since slice 4.
///
/// §4.6's per-hunter-turn ceiling is `min(engage_rate, (attack − defense) / durability) × body_mass`,
/// and the sled tier only decides a take when that ceiling sits **above** the sledless rate (12) and
/// **below** the kitted one (40) — otherwise one bound or the other binds on both tiers and the two
/// hauls are identical. A Red Deer's ceiling is `min(1, 0.76) × 15 = 11.4`, under *both* rates; a
/// Wild Horse's is `min(0.5, 0.514) × 40 = 20.0`, squarely between them. That is the regime the sled
/// is a lever in, so that is where it is measured.
const HORSE: &str = "Wild Horses";
/// `Wild Horses` body mass (`fauna_config.json`).
const HORSE_BODY_MASS: f32 = 40.0;

/// **A body one small party can bring down but whose pack cannot seat it** —
/// `workers × per_worker_carry < body_mass`, the regime `quantise_animal_take`'s `max(1, carryable)`
/// still bounds a *posted* kill by. With [`WASTE_CREW`] hunters: kitted seats `2 × 40 = 80 ≥ 50`;
/// sledless seats `2 × 12 = 24 < 50`. A camp kill keeps the whole body either way.
///
/// Seated on the `Red Deer` fight dials (the herd carries its own `body_mass`), so the *fight* is the
/// same on both sides and the only thing that varies is the haul.
const WASTE_BODY_MASS: f32 = 50.0;
/// Small enough that the sledless crew cannot seat one body, big enough that the fight still puts one
/// down (`2 hunters × (20 − 1) = 38` damage against a 25-durability body).
const WASTE_CREW: u32 = 2;

/// The herd stands on the camp itself — a camp kill.
const ON_THE_CAMP: u32 = 0;
/// One hex past `band_work_range` (2): the row posts a work party and the kill is hauled.
const BEYOND_THE_APRON: u32 = 3;

/// A shallow floor: the hunt is allowed to draw the herd down, so nothing about escapement is under
/// test here.
const SHALLOW_FLOOR: f32 = 0.05;
/// **Strip the patch** — the gather's floor, chosen so the *crew* is the binding term on both basket
/// tiers rather than the escapement ceiling, which is what makes the two tiers comparable.
const STRIP_THE_PATCH: f32 = 0.0;
/// Enough turns for wear to accumulate visibly, few enough that the herd cannot roam past the leash.
const RUN_TURNS: u32 = 4;
/// One turn is enough for every gather assertion here: the patch is drawn down as it is worked, so a
/// longer run measures regrowth rather than the crew's throughput.
const GATHER_TURNS: u32 = 1;
/// Exported floats are `f32` sums of `Scalar`-quantized takes; a few ULPs of slack, no more.
const EPSILON: f32 = 1e-3;
/// How small a safe quarry's chance to land on a person is, next to the party's chance on it.
const SAFE_QUARRY_SHARE: f32 = 0.5;

// ---------------------------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------------------------

/// A booted world with its one resident band hunting a fat deer herd standing on its camp.
/// `kit` is the band's starting wear, which is the only thing these tests vary.
fn hunting_world(kit: BandEquipment) -> (bevy::prelude::App, Entity) {
    hunting_world_of(DEER, DEER_BODY_MASS, None, kit)
}

/// [`hunting_world`] with the herd past `band_work_range`, so the sled is in play.
fn posted_hunting_world(kit: BandEquipment) -> (bevy::prelude::App, Entity) {
    posted_hunting_world_of(DEER, DEER_BODY_MASS, None, kit)
}

/// [`hunting_world`] against a named quarry — the fight's dials are resolved off the species
/// (`FaunaConfig::quarry_fight_for`), so a test about which *bound* binds has to say which animal it
/// means. `crew` overrides the head-count where the binding term is `workers × per_worker_carry`.
fn hunting_world_of(
    species: &str,
    body_mass: f32,
    crew: Option<u32>,
    kit: BandEquipment,
) -> (bevy::prelude::App, Entity) {
    hunting_world_at(species, body_mass, crew, kit, ON_THE_CAMP)
}

/// **A herd past `band_work_range` posts a work party**, whose porters ferry the kill home — the one
/// shape in which the SLED is in play. A kill inside the range is a camp kill: nothing is hauled, so
/// it wears no sled and the carry tier bounds neither its count nor its yield.
fn posted_hunting_world_of(
    species: &str,
    body_mass: f32,
    crew: Option<u32>,
    kit: BandEquipment,
) -> (bevy::prelude::App, Entity) {
    hunting_world_at(species, body_mass, crew, kit, BEYOND_THE_APRON)
}

/// [`hunting_world_of`] with the herd seated `distance` hexes east of the camp.
fn hunting_world_at(
    species: &str,
    body_mass: f32,
    crew: Option<u32>,
    kit: BandEquipment,
    distance: u32,
) -> (bevy::prelude::App, Entity) {
    let (mut app, band, workers, band_pos) = booted_band();
    seat_quarry(
        &mut app,
        UVec2::new(band_pos.x + distance, band_pos.y),
        species,
        body_mass,
    );
    app.world.entity_mut(band).insert((
        LaborAllocation {
            assignments: vec![LaborAssignment {
                party: None,
                muster_crew: 0,
                planned_crew: 0,
                scouting_range: 0,
                scouting_reach: 0,
                for_tribe: None,
                scouting_stretch: 1.0,
                max_workers: Some(crew.unwrap_or(workers).max(1)),
                staffing: Default::default(),
                target: LaborTarget::Hunt {
                    fauna_id: HERD_ID.to_string(),
                    floor: SHALLOW_FLOOR,
                    move_with_herd: false,
                    leave_kill: false,
                },
                workers: crew.unwrap_or(workers).max(1),
                kit: None,
                priority: SourcePriority::default(),
            }],
            ..Default::default()
        },
        kit,
    ));
    (app, band)
}

/// The same world with the band staffing **Forage** on a patch it is standing on or beside — the
/// basket kit's half of the split. No herd is seated at all, so nothing on this path can wear a sled.
fn gathering_world(kit: BandEquipment) -> (bevy::prelude::App, Entity) {
    gathering_world_of(kit, None)
}

/// [`gathering_world`] with the row's **Max** stated: the sim staffs a forage row up to it (#871), so
/// a comparison that needs the same crew in every arm names the crew all of them fill.
fn gathering_world_of(kit: BandEquipment, crew: Option<u32>) -> (bevy::prelude::App, Entity) {
    let (mut app, band, workers, band_pos) = booted_band();
    let workers = crew.unwrap_or(workers);
    let patch = app
        .world
        .resource::<ForageRegistry>()
        .patches
        .keys()
        .copied()
        .filter(|p| p.x.abs_diff(band_pos.x).max(p.y.abs_diff(band_pos.y)) <= 1)
        .min_by_key(|p| (p.y, p.x))
        .expect("the starting band must sit on or beside a forage patch");
    // Wild gathering is site-bound: the staged tile is a gathering site, so its crew takes something.
    core_sim::mark_gathering_site(&mut app.world, patch);
    app.world.entity_mut(band).insert((
        LaborAllocation {
            assignments: vec![LaborAssignment {
                party: None,
                muster_crew: 0,
                planned_crew: 0,
                scouting_range: 0,
                scouting_reach: 0,
                for_tribe: None,
                scouting_stretch: 1.0,
                max_workers: Some(workers.max(1)),
                staffing: Default::default(),
                target: LaborTarget::Forage {
                    tile: patch,
                    floor: STRIP_THE_PATCH,
                    species: None,
                    take_species: TakeSelection::EVERYTHING,
                },
                workers: workers.max(1),
                kit: None,
                priority: SourcePriority::default(),
            }],
            ..Default::default()
        },
        kit,
    ));
    (app, band)
}

/// The scouting range (tiles past the local range) the scouting fixture asks for; the sim staffs the
/// scouts that reach it.
const SCOUTING_RANGE: u32 = 6;

/// The same world with the band staffing **Scout** — it works every turn and marches, and neither
/// kills nor gathers. The control for "wear is charged for use, not for turns elapsed".
fn scouting_world(kit: BandEquipment) -> (bevy::prelude::App, Entity) {
    let (mut app, band) = hunting_world(kit);
    let workers = available_workers(app.world.get::<PopulationCohort>(band).unwrap().working);
    app.world.entity_mut(band).insert(LaborAllocation {
        assignments: vec![LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: SCOUTING_RANGE,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: None,
            staffing: Default::default(),
            target: LaborTarget::Scout,
            workers: workers.max(1),
            kit: None,
            priority: SourcePriority::default(),
        }],
        ..Default::default()
    });
    (app, band)
}

/// `(app, band, available workers, band tile position)` — the shared opening of every fixture above.
fn booted_band() -> (bevy::prelude::App, Entity, u32, UVec2) {
    let mut app = build_test_app();
    app.world.resource_mut::<SimulationConfig>().map_seed = SEED;
    // **Idle gear does not weather here**: this suite asserts that wear tracks USE, and spare units
    // wearing out in the open (#1077, `weathering.rs`) would read as wear no work caused.
    core_sim::make_weatherproof(&mut app);
    // **This suite pins the KIT, so the retreat stage is held at its identity.** Its hunt cases
    // compare two worlds that differ only in equipment; slice 7's authored `combat.wariness`
    // (`docs/plan_hunt_through_combat.md` §3.1) makes each world draw its own retreat, and a
    // "sledless hauls strictly less" ordering then turns on which side drew better. See
    // `FaunaConfig::without_retreat`.
    app.world
        .resource_mut::<FaunaConfigHandle>()
        .hold_wariness_at_zero();
    app.update();

    let (band, tile_entity, workers) = {
        let mut q = app.world.query::<(Entity, &PopulationCohort)>();
        let (e, c) = q.iter(&app.world).next().expect("a starting band");
        (e, c.current_tile, available_workers(c.working))
    };
    let band_pos = app
        .world
        .get::<Tile>(tile_entity)
        .expect("band tile")
        .position;
    // ⛔ **THE FIXTURE RE-DECLARES ITS STOCK, BECAUSE THE SIM HAS JUST OUTFITTED THE BAND.**
    // `build_test_app` installs `for_a_stocked_fixture` and worldgen stocks the band from it — and
    // then `starting_loadout::outfit_opening_bands` commits that band's default outfit, which is an
    // ordinary *replacement* (`.claude/rules/core_sim/starting-loadout.md` → "A default is applied,
    // never suggested") and rebuilds the ledger from the profile's three default kits alone. This
    // suite's subject **is** `start_stock_fraction`, so it says so out loud rather than inheriting
    // whatever the opening happens to buy — `equipment.md` → "A FIXTURE DECLARES THE GEAR IT NEEDS".
    let stocked = BandEquipment::start_stocked_owned(
        &EquipmentConfig::for_a_stocked_fixture(),
        &RecipesConfig::builtin(),
        &MaterialsConfig::builtin(),
        workers as f32,
    );
    app.world.entity_mut(band).insert(stocked);
    (app, band, workers, band_pos)
}

fn seat_quarry(app: &mut bevy::prelude::App, pos: UVec2, species: &str, body_mass: f32) {
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .push(Herd::new(
            HERD_ID.to_string(),
            species.to_string(),
            SizeClass::Big,
            vec![pos],
            HERD_BIOMASS,
            HERD_BIOMASS,
            DEER_FODDER_PER_BIOMASS,
            DEER_REGROWTH,
            body_mass,
            shipped::root_standing(shipped::animal()),
        ));
}

/// The band's row of the **exported snapshot** — the numbers the client actually reads.
fn exported(app: &bevy::prelude::App, band: Entity) -> PopulationCohortState {
    app.world
        .resource::<SnapshotHistory>()
        .last_snapshot()
        .clone()
        .expect("a snapshot was captured")
        .populations
        .iter()
        .find(|c| c.entity == band.to_bits())
        .expect("the resident band is exported")
        .clone()
}

/// The exported `wasted_yield` of the band's one assignment — always `0` for a hunt (every hunt keeps
/// its whole kill), stock left standing for a gather.
fn exported_waste(app: &bevy::prelude::App, band: Entity) -> f32 {
    exported(app, band)
        .labor_assignments
        .first()
        .expect("the band has exactly one assignment")
        .wasted_yield
}

fn herd_biomass(app: &bevy::prelude::App) -> f32 {
    app.world
        .resource::<HerdRegistry>()
        .find(HERD_ID)
        .expect("the seeded herd")
        .biomass
}

/// Run `turns` and sum the exported `food_income` of each — a posted party's food lands over its
/// walk, so a single turn's row is not what the crew brought home.
fn income_over(app: &mut bevy::prelude::App, band: Entity, turns: u32) -> f32 {
    let mut total = 0.0;
    for _ in 0..turns {
        run_turn(app);
        total += exported(app, band).food_income;
    }
    total
}

fn kit_of(app: &bevy::prelude::App, band: Entity) -> BandEquipment {
    app.world
        .get::<BandEquipment>(band)
        .expect("band kit")
        .clone()
}

/// The shipped item ids. The sim resolves stats and quanta and never spells an item; a *test* has to
/// name one to drive it dry, so the names live here in one place.
const SPEARS: &str = "spears";
const SLED: &str = "sled";
const BASKETS: &str = "baskets";
/// The scouting TOE — the one item a band that neither hunts nor gathers can still spend.
const WAYFINDING: &str = "wayfinding";
/// The warrior TOE.
const CLUBS: &str = "clubs";
/// The animal web's handling and build gear — a long staff, halters, a butchering stone. It replaced
/// `hurdles`, which became a **material** the `animal:pen` rung eats
/// (`docs/plan_standing_upkeep.md` §4.9 item 12): a fence panel stays in the ground, so it is spent
/// rather than carried to the next job.
const CROOK: &str = "crook";
/// The passive device — snares, nets, weirs, one item.
const THE_PASSIVE_DEVICE: &str = "traps";

/// **How many workers every fixture ledger in this file is outfitted for.**
///
/// A spawn stocks a *party's worth* of each item (`equipment.md` → "the partly-equipped party"), and
/// a fixture that stocked one unit would hand its band one armed hunter and the rest bare hands —
/// which is a test about running short of units, not about the tier it means to measure. Comfortably
/// above the largest crew any world here staffs, so coverage always reaches the whole party.
const OUTFITTED_PARTY_WORKERS: f32 = 64.0;

/// **A fully outfitted ledger** — what "the band is kitted" means in this file.
fn outfitted() -> BandEquipment {
    BandEquipment::start_stocked_for(&equipment(), OUTFITTED_PARTY_WORKERS)
}

/// **An outfitted ledger holding only `units` of `item`** — a band short of exactly one thing, which
/// is the state `EquipmentConfig::coverage` divides a crew over.
fn short_of(item: &str, units: u32) -> BandEquipment {
    let config = equipment();
    let mut ledger = outfitted();
    ledger.restore_batches(item, Vec::new());
    let tier = config
        .item(item)
        .unwrap_or_else(|| panic!("the shipped roster must carry '{item}'"))
        .default_tier()
        .id
        .clone();
    ledger.stock(item, units, &tier, None);
    ledger
}

/// An outfitted ledger with one item **used up** — the first spent state, reached the only way
/// the sim reaches it: by charging the item's own quantum until nothing is left.
fn dry(item: &str) -> BandEquipment {
    let config = equipment();
    let mut ledger = outfitted();
    run_dry(&mut ledger, &config, item);
    ledger
}

/// **Run an item out, by USING it.** Charges the item's own use quantum a batch at a time until the
/// band owns no unit of it with condition left.
fn run_dry(ledger: &mut BandEquipment, config: &EquipmentConfig, item: &str) {
    let def = config
        .item(item)
        .unwrap_or_else(|| panic!("the shipped roster must carry '{item}'"));
    let uses = def.default_tier().starting_durability / def.headline_wear().amount;
    while ledger.remaining(item, config) > 0.0 {
        ledger.wear_item(
            config,
            item,
            config
                .item(item)
                .expect("the fixture names a roster item")
                .headline_wear()
                .per,
            uses,
        );
    }
}

fn equipment() -> std::sync::Arc<EquipmentConfig> {
    std::sync::Arc::new(EquipmentConfig::for_a_stocked_fixture())
}

fn dry_sled() -> BandEquipment {
    dry(SLED)
}

fn dry_baskets() -> BandEquipment {
    dry(BASKETS)
}

fn dry_hunting() -> BandEquipment {
    dry(SPEARS)
}

// ---------------------------------------------------------------------------------------------
// The band starts stocked
// ---------------------------------------------------------------------------------------------

/// **Start-stocked, and the wire says so.** A freshly generated band carries a full kit on all three
/// roles and reports the *equipped* tier on all three axes — which is the shipped opening, unchanged
/// by this slice.
#[test]
fn a_fresh_band_is_kitted_and_publishes_all_three_equipped_tiers() {
    let (mut app, band, workers, _) = booted_band();
    // The component is really there — `spawn_profile_population` must insert it, or every band's
    // wear would be silently discarded and the durability model would be inert.
    // **`start_stocked_owned`, not `start_stocked`** — a spawn stamps each batch with the grade a
    // bare-handed craft of that item comes out at, so the ledger names a quality rather than leaving
    // a blank the panel cannot tell from a missing chip. Counts, tiers and wear are the shipped
    // opening's, unchanged; only the label is new.
    //
    // **Sized to the band's own workers.** A spawn stocks `ceil(workers × start_stock_fraction)`
    // units of each item, so the ledger is only reproducible from the head count the band actually
    // has — which is also what the coverage assertion below turns on.
    assert_eq!(
        app.world.get::<BandEquipment>(band).cloned(),
        Some(BandEquipment::start_stocked_owned(
            &EquipmentConfig::for_a_stocked_fixture(),
            &RecipesConfig::builtin(),
            &MaterialsConfig::builtin(),
            workers as f32,
        )),
        "a spawned band starts with an UNWORN kit"
    );

    run_turn(&mut app);
    let cohort = exported(&app, band);
    let equipment = equipment();

    assert_eq!(
        published_condition(&cohort, SPEARS),
        equipment
            .item(SPEARS)
            .expect("spears")
            .default_tier()
            .starting_durability
    );
    assert_eq!(
        published_condition(&cohort, SLED),
        equipment
            .item(SLED)
            .expect("sled")
            .default_tier()
            .starting_durability
    );
    assert_eq!(
        published_condition(&cohort, BASKETS),
        equipment
            .item(BASKETS)
            .expect("baskets")
            .default_tier()
            .starting_durability
    );
    assert_eq!(
        cohort.hunter_attack,
        equipped_attack(&equipment),
        "a kitted hunter fights at the spear tier"
    );
    assert_eq!(
        cohort.hunt_carry_per_worker_biomass,
        equipped_carry(&equipment, SLED),
        "a sledded crew hauls at the sled tier's own rate"
    );
    assert_eq!(
        cohort.forage_carry_per_worker_biomass,
        equipped_carry(&equipment, BASKETS),
        "a basket-carrying crew gathers at the baskets' own tier"
    );
}

/// **A SPAWNED BAND IS ARMED TO ITS LAST WORKER, AND HAS A RESERVE BEHIND THEM** (issue #520).
///
/// A unit of an item arms `workers_per_unit` people, so a spawn that stocked one unit would send the
/// shipped band out as **one** armed hunter and sixteen bare hands. The stock is
/// `ceil(workers × start_stock_fraction)` per item, and this asserts both halves of what that buys:
/// coverage is **uniform** at the band's full head count (nobody is short), and the surplus over the
/// head count is the opening reserve — what the first break spends instead of disarming someone.
#[test]
fn a_spawned_band_arms_every_worker_and_keeps_a_reserve() {
    let (app, band, workers, _) = booted_band();
    let equipment = equipment();
    let ledger = app
        .world
        .get::<BandEquipment>(band)
        .expect("a spawned band carries an equipment ledger");

    assert!(workers > 1, "the shipped band is a party, not one person");
    for kit in equipment.kits() {
        let choice = equipment
            .kit(&kit.id)
            .expect("the roster resolves its own entry");
        let coverage = equipment.coverage(&choice, workers as f32, ledger);
        assert!(
            coverage.is_uniform(),
            "every worker on the `{}` kit holds the same thing at spawn: {coverage:?}",
            kit.id
        );
        for item in choice.uses() {
            assert_eq!(
                coverage.workers_holding(item),
                workers as f32,
                "`{item}` must reach all {workers} of the band's workers"
            );
        }
    }
    // The RESERVE — strictly more units than people, which is what `start_stock_fraction`'s
    // half-again buys: the first retirement comes out of stock rather than out of the line.
    assert!(
        ledger.live_units(SPEARS, &equipment) > workers,
        "a spawn stocks a reserve above the head count ({} units for {workers} workers)",
        ledger.live_units(SPEARS, &equipment)
    );
}

// ---------------------------------------------------------------------------------------------
// The sled — the HUNT's carry
// ---------------------------------------------------------------------------------------------

/// **Both hunt-carry tiers are reachable AND productive, and the sledless one hauls less.** The
/// liveness half matters as much as the ordering: a sledless band must still hunt (you can always
/// drag *something*), so a zero take on either side would pass a naive "equipped > dry" check while
/// meaning the model broke.
#[test]
fn both_hunt_carry_tiers_are_live_and_a_sledless_party_hauls_less() {
    // **Posted**: the sled hauls only what a work party carries home; a camp kill is kept whole.
    // **A Max both arms fill** (#871): the sim sends a sledless crew more hands to haul what a sledded
    // one carries in fewer, which would hide the carry tier behind the crew - so the hunters are
    // held to a crew both arms want in full.
    const A_CREW_BOTH_ARMS_FILL: u32 = 2;
    let (mut kitted, kitted_band) = posted_hunting_world_of(
        HORSE,
        HORSE_BODY_MASS,
        Some(A_CREW_BOTH_ARMS_FILL),
        outfitted(),
    );
    let (mut dry, dry_band) = posted_hunting_world_of(
        HORSE,
        HORSE_BODY_MASS,
        Some(A_CREW_BOTH_ARMS_FILL),
        dry_sled(),
    );

    let kitted_income = income_over(&mut kitted, kitted_band, RUN_TURNS);
    let dry_income = income_over(&mut dry, dry_band, RUN_TURNS);

    let kitted_row = exported(&kitted, kitted_band);
    let dry_row = exported(&dry, dry_band);
    // **The biomass actually hauled home**, read off the sled's own wear — `sled_wear` is charged
    // exactly `wear_per_biomass_hauled × carried`, so it inverts to the haul with no arithmetic of
    // our own. (The herd's raw biomass delta cannot be used: its ecological `K` is recomputed from
    // the range every turn, so most of the movement is the clamp, not the hunt.)
    //
    // **The trick works on the KITTED arm only, and that is a property of the model rather than of
    // the fixture.** Since kit selection, wear is gated on the *same* effective predicate that chose
    // the tier (`equipment.md` → "Wear rides the SAME predicate"), so a band whose sled is spent is
    // dragging by hand and is charged nothing more: its `sled_wear` sits at the limit forever. The
    // dry arm's haul is therefore read off `food_income`, which is `carried × provisions_per_biomass
    // × output_multiplier` — strictly monotone in the haul, so the ordering below is the same claim.
    let per_biomass = equipment().item(SLED).expect("sled").headline_wear().amount;
    let kitted_haul = kit_of(&kitted, kitted_band).wear_of(SLED) / per_biomass;

    assert!(
        kitted_haul > 0.0 && kitted_income > 0.0,
        "the equipped tier must actually bring game home (haul={kitted_haul}, income={kitted_income})"
    );
    assert!(
        dry_income > 0.0,
        "the UNEQUIPPED tier must STILL bring game home — a sledless band is a worse hauler, not a \
         non-hunter (income={dry_income})"
    );
    assert_eq!(
        kit_of(&dry, dry_band).wear_of(SLED),
        dry_sled().wear_of(SLED),
        "a spent sled is not dragged, so it is not charged either — the wear gate is the same \
         predicate that put this band on the unequipped tier"
    );
    assert!(
        dry_income < kitted_income,
        "a sledless party hauls strictly less, and the player sees it as less food: dry={dry_income} \
         vs kitted={kitted_income}"
    );

    // ...and the wire carries both tiers explicitly, so the client never re-derives them.
    let equipment = equipment();
    assert_eq!(
        kitted_row.hunt_carry_per_worker_biomass,
        equipped_carry(&equipment, SLED)
    );
    assert_eq!(
        dry_row.hunt_carry_per_worker_biomass,
        unequipped_carry(&equipment, SLED)
    );
    assert!(published_condition(&kitted_row, SLED) > 0.0);
    assert_eq!(
        published_condition(&dry_row, SLED),
        0.0,
        "a spent kit reads exactly 0 remaining, never negative"
    );
}

/// **A sledless party keeps the WHOLE kill it cannot seat** — every hunt does. A body one small party
/// brings down but whose pack cannot seat it (`workers × per_worker_carry < body_mass`) is kept
/// whole on a camp kill, which hauls nothing, so the sled changes neither what is kept nor what is
/// wasted.
///
/// Asserted on **both** sides: the sledded and the sledless party each kill the same body and each
/// bring all of it home with nothing wasted. Both must still have killed, or "wasted 0" would be the
/// trivial truth about a party that never engaged.
#[test]
fn a_sledless_party_keeps_the_whole_kill_it_cannot_seat() {
    let (mut kitted, kitted_band) =
        hunting_world_of(DEER, WASTE_BODY_MASS, Some(WASTE_CREW), outfitted());
    let (mut dry, dry_band) = hunting_world_of(DEER, WASTE_BODY_MASS, Some(WASTE_CREW), dry_sled());

    run_turn(&mut kitted);
    run_turn(&mut dry);

    // Liveness on both sides: each party actually put a body on the ground this turn. Read off the
    // hunting kit, which is charged per animal killed.
    assert!(
        kit_of(&kitted, kitted_band).wear_of(SPEARS) > 0.0,
        "the equipped party must have killed, or 'it wasted nothing' is vacuous"
    );
    assert!(
        kit_of(&dry, dry_band).wear_of(SPEARS) > 0.0,
        "the sledless party must have killed, or its waste is not a haul failure"
    );

    for (label, app, band) in [
        ("sledded", &kitted, kitted_band),
        ("sledless", &dry, dry_band),
    ] {
        assert_eq!(
            exported_waste(app, band),
            0.0,
            "every hunt keeps its whole kill, so the {label} party wastes nothing"
        );
    }
    let kitted_income = exported(&kitted, kitted_band).food_income;
    let dry_income = exported(&dry, dry_band).food_income;
    assert!(
        kitted_income > 0.0 && (kitted_income - dry_income).abs() < EPSILON,
        "a camp kill is kept whole whatever the sled: sledded={kitted_income} sledless={dry_income}"
    );
}

/// **A CAMP KILL HAS NO CARRY CAP ON ITS COUNT** — within `band_work_range` nothing is hauled, so
/// the pack bounds nothing and only the fight and what the herd can spare decide the kill. Two
/// hunters on 50-biomass deer bring down two; a sledless crew's pack seats
/// `ceil(36 / 50) = 1`, a sledded one's `ceil(120 / 50) = 3`, so a carry kill-stop would split the two
/// crews. On a camp kill they kill the same number and keep the same food.
#[test]
fn a_camp_kill_is_not_capped_by_the_sled() {
    /// Hunters whose fight puts two bodies down while the sledless pack seats one. The row's **Max**
    /// since the sim staffs the crew (#871): the sledless arm would otherwise be sent a third hand to
    /// carry what a camp kill never carries, so the two arms are held to the crew both can field.
    const FIELDABLE_HUNTERS: u32 = 2;
    /// What a sledless pack seats of 50-biomass deer: `ceil(36 / 50)` bodies. The fight is an
    /// expectation, so the kills are fractional and the liveness bar is "more than the pack seats".
    const SLEDLESS_PACK_SEATS: f32 = 1.0;
    let (mut kitted, kitted_band) =
        hunting_world_of(DEER, WASTE_BODY_MASS, Some(FIELDABLE_HUNTERS), outfitted());
    let (mut dry, dry_band) =
        hunting_world_of(DEER, WASTE_BODY_MASS, Some(FIELDABLE_HUNTERS), dry_sled());
    run_turn(&mut kitted);
    run_turn(&mut dry);

    let per_kill = equipment()
        .item(SPEARS)
        .expect("spears")
        .headline_wear()
        .amount;
    let kitted_kills = kit_of(&kitted, kitted_band).wear_of(SPEARS) / per_kill;
    let dry_kills = kit_of(&dry, dry_band).wear_of(SPEARS) / per_kill;
    assert!(
        kitted_kills > SLEDLESS_PACK_SEATS,
        "liveness: the fight must put more bodies down than the sledless pack seats, or a carry \
         cap is invisible ({kitted_kills} kills)"
    );
    assert!(
        (kitted_kills - dry_kills).abs() < EPSILON,
        "the sled tier must not change a camp kill's count: sledded {kitted_kills} vs sledless \
         {dry_kills}"
    );
    let kitted_income = exported(&kitted, kitted_band).food_income;
    let dry_income = exported(&dry, dry_band).food_income;
    assert!(
        kitted_income > 0.0 && (kitted_income - dry_income).abs() < EPSILON,
        "…nor what it keeps: sledded {kitted_income} vs sledless {dry_income}"
    );
    assert_eq!(
        kit_of(&kitted, kitted_band).wear_of(SLED),
        outfitted().wear_of(SLED),
        "…and a camp kill hauls nothing, so it wears no sled"
    );
}

// ---------------------------------------------------------------------------------------------
// Baskets — the FORAGE web's carry
// ---------------------------------------------------------------------------------------------

/// **Both gather tiers are reachable AND productive, and bare hands gather far less.** The forage
/// web's twin of the sled test above, and the half that did not exist before §4.8: `baskets` used to
/// raise the hunt's haul while `forage.per_worker_biomass_capacity` sat untouched by any kit.
#[test]
fn both_gather_tiers_are_live_and_bare_hands_gather_less() {
    let (mut kitted, kitted_band) = gathering_world(outfitted());
    let (mut bare, bare_band) = gathering_world(dry_baskets());

    for _ in 0..GATHER_TURNS {
        run_turn(&mut kitted);
        run_turn(&mut bare);
    }

    let kitted_row = exported(&kitted, kitted_band);
    let bare_row = exported(&bare, bare_band);
    // The biomass actually gathered, inverted from the basket kit's own wear — the same trick the
    // sled test uses, with the same restriction to the kitted arm and for the same reason: a crew
    // with no baskets left is gathering by hand and is charged nothing more.
    let per_biomass = equipment()
        .item(BASKETS)
        .expect("baskets")
        .headline_wear()
        .amount;
    let kitted_take = kit_of(&kitted, kitted_band).wear_of(BASKETS) / per_biomass;

    assert!(
        kitted_take > 0.0 && kitted_row.food_income > 0.0,
        "the equipped tier must actually bring food home (take={kitted_take}, income={})",
        kitted_row.food_income
    );
    assert!(
        bare_row.food_income > 0.0,
        "the UNEQUIPPED tier must STILL gather — bare hands is a handful, not nothing (income={})",
        bare_row.food_income
    );
    assert_eq!(
        kit_of(&bare, bare_band).wear_of(BASKETS),
        dry_baskets().wear_of(BASKETS),
        "spent baskets are not carried, so they are not charged either"
    );
    assert!(
        bare_row.food_income < kitted_row.food_income,
        "a bare-handed crew gathers strictly less, and the player sees it as less food: bare={} vs \
         kitted={}",
        bare_row.food_income,
        kitted_row.food_income
    );

    // ...and the wire carries the forage tier as its OWN field. A client that read the hunt's number
    // here would be repeating the very defect §4.8 corrected.
    let equipment = equipment();
    assert_eq!(
        kitted_row.forage_carry_per_worker_biomass,
        equipped_carry(&equipment, BASKETS)
    );
    assert_eq!(
        bare_row.forage_carry_per_worker_biomass,
        unequipped_carry(&equipment, BASKETS)
    );
    assert!(published_condition(&kitted_row, BASKETS) > 0.0);
    assert_eq!(
        published_condition(&bare_row, BASKETS),
        0.0,
        "a spent kit reads exactly 0 remaining, never negative"
    );
}

/// **A BAND SHORT OF BASKETS GATHERS WITH THE BASKETS IT HAS** (issue #520) — strictly more than
/// bare hands and strictly less than a fully-basketed crew.
///
/// The plant web's half of *"gear covers people, not jobs"*: `advance_labor_allocation` divides the
/// gatherers by the baskets the band holds (`EquipmentConfig::coverage`) and pays the crew-weighted
/// mean of the two tiers, exactly as the hunt does with sleds. Before this, five baskets across
/// sixteen gatherers paid sixteen basketfuls.
#[test]
fn a_band_short_of_baskets_gathers_between_the_bare_and_the_basketed() {
    // Few enough that most of the shipped band's gatherers go without, so the middle reading cannot
    // round into either end.
    const BASKETS_OWNED: u32 = 1;

    // **The crew every arm fills** (#871): the sim sends a basketless crew more hands to gather what a
    // basketed one carries in fewer, which would erase the middle reading.
    const GATHERERS: u32 = 2;
    let (mut kitted, kitted_band) = gathering_world_of(outfitted(), Some(GATHERERS));
    let (mut partly, partly_band) =
        gathering_world_of(short_of(BASKETS, BASKETS_OWNED), Some(GATHERERS));
    let (mut bare, bare_band) = gathering_world_of(dry_baskets(), Some(GATHERERS));

    for _ in 0..GATHER_TURNS {
        run_turn(&mut kitted);
        run_turn(&mut partly);
        run_turn(&mut bare);
    }

    let kitted_income = exported(&kitted, kitted_band).food_income;
    let partly_income = exported(&partly, partly_band).food_income;
    let bare_income = exported(&bare, bare_band).food_income;

    assert!(
        bare_income > 0.0,
        "bare hands are a handful, not nothing — or every ordering below is about zero"
    );
    assert!(
        bare_income < partly_income,
        "one basket must beat none: bare={bare_income} vs partly={partly_income}"
    );
    assert!(
        partly_income < kitted_income,
        "...and one basket must not gather like a full set: partly={partly_income} vs \
         kitted={kitted_income}"
    );
}

// ---------------------------------------------------------------------------------------------
// One kit, one job — the cross-checks
// ---------------------------------------------------------------------------------------------

/// **Baskets do not touch the hunt.** The cross-check that would have caught the original defect: a
/// band whose baskets are gone must hunt *exactly* as a fully-kitted one, because dragging a carcass
/// is a transport problem and no container helps.
///
/// Liveness on both sides: the shared take is non-zero (or "identical" is a statement about two
/// zeros), and the basket tier really is live on the wire in the same frame — so this cannot pass by
/// the basket kit having quietly stopped working altogether.
#[test]
fn baskets_do_not_touch_the_hunt() {
    let (mut kitted, kitted_band) = hunting_world_of(HORSE, HORSE_BODY_MASS, None, outfitted());
    let (mut basketless, basketless_band) =
        hunting_world_of(HORSE, HORSE_BODY_MASS, None, dry_baskets());

    run_turn(&mut kitted);
    run_turn(&mut basketless);

    let kitted_row = exported(&kitted, kitted_band);
    let basketless_row = exported(&basketless, basketless_band);
    assert!(
        kitted_row.food_income > 0.0,
        "the hunt must pay for this comparison to mean anything"
    );
    assert!(
        basketless_row.forage_carry_per_worker_biomass < kitted_row.forage_carry_per_worker_biomass,
        "the basketless band must really be on the lower GATHER tier in this same frame, or the \
         equality below is vacuous"
    );
    assert_eq!(
        basketless_row.hunt_carry_per_worker_biomass, kitted_row.hunt_carry_per_worker_biomass,
        "a dry basket must not move the hunt's haul rate"
    );
    assert!(
        (basketless_row.food_income - kitted_row.food_income).abs() < EPSILON,
        "a dry basket must not change what a hunt brings home: {} vs {}",
        basketless_row.food_income,
        kitted_row.food_income
    );
    assert_eq!(
        kit_of(&basketless, basketless_band).wear_of(BASKETS),
        dry_baskets().wear_of(BASKETS),
        "a hunting turn gathers nothing, so it charges no basket wear at all"
    );
}

/// **The sled does not touch foraging.** The mirror of the test above: a band with no sled must gather
/// exactly as a fully-kitted one, because a drag harness does not help you hold more berries.
#[test]
fn the_sled_does_not_touch_foraging() {
    let (mut kitted, kitted_band) = gathering_world(outfitted());
    let (mut sledless, sledless_band) = gathering_world(dry_sled());

    for _ in 0..GATHER_TURNS {
        run_turn(&mut kitted);
        run_turn(&mut sledless);
    }

    let kitted_row = exported(&kitted, kitted_band);
    let sledless_row = exported(&sledless, sledless_band);
    assert!(
        kitted_row.food_income > 0.0,
        "the gather must pay for this comparison to mean anything"
    );
    assert!(
        sledless_row.hunt_carry_per_worker_biomass < kitted_row.hunt_carry_per_worker_biomass,
        "the sledless band must really be on the lower HUNT tier in this same frame, or the \
         equality below is vacuous"
    );
    assert_eq!(
        sledless_row.forage_carry_per_worker_biomass, kitted_row.forage_carry_per_worker_biomass,
        "a dry sled must not move the gather rate"
    );
    assert!(
        (sledless_row.food_income - kitted_row.food_income).abs() < EPSILON,
        "a dry sled must not change what a gather brings home: {} vs {}",
        sledless_row.food_income,
        kitted_row.food_income
    );
    assert_eq!(
        kit_of(&sledless, sledless_band).wear_of(SLED),
        dry_sled().wear_of(SLED),
        "a gathering turn hauls no carcass, so it charges no sled wear at all"
    );
}

/// **Each kit wears on its OWN quantum, and only on it** (`.claude/rules/core_sim/equipment.md` — wear
/// tracks USE). A band that hunts but does not gather must finish the run with whole baskets, and one
/// that gathers but does not hunt with a whole sled. Both directions, with the used kit's wear
/// asserted positive so the untouched one is a real absence rather than a dead system.
#[test]
fn the_sled_and_the_baskets_wear_on_different_quanta() {
    // The hunt is posted (a herd past `band_work_range`), because only a hauled kill wears the sled.
    let (mut hunting, hunting_band) = posted_hunting_world(outfitted());
    let (mut gathering, gathering_band) = gathering_world(outfitted());
    for _ in 0..RUN_TURNS {
        run_turn(&mut hunting);
    }
    for _ in 0..GATHER_TURNS {
        run_turn(&mut gathering);
    }

    let hunted = kit_of(&hunting, hunting_band);
    let gathered = kit_of(&gathering, gathering_band);
    assert!(
        hunted.wear_of(SLED) > 0.0,
        "a hunting band drags carcasses home, so its sled must wear: {hunted:?}"
    );
    assert_eq!(
        hunted.wear_of(BASKETS),
        0.0,
        "...and it gathered nothing, so its baskets are untouched: {hunted:?}"
    );
    assert!(
        gathered.wear_of(BASKETS) > 0.0,
        "a gathering band fills baskets, so they must wear: {gathered:?}"
    );
    assert_eq!(
        gathered.wear_of(SLED),
        0.0,
        "...and it hauled no carcass, so its sled is untouched: {gathered:?}"
    );
    assert_eq!(
        gathered.wear_of(SPEARS),
        0.0,
        "a gathering band killed nothing, so its spears are untouched: {gathered:?}"
    );
}

// ---------------------------------------------------------------------------------------------
// The cliff, per kit
// ---------------------------------------------------------------------------------------------

/// **The cliff is a CLIFF, on every kit independently.** Performance is *flat* right up to expiry and
/// then steps down — a gradual taper would pass a "kit matters" test and is the wrong model
/// (durability and performance are orthogonal axes). Asserted on the **exported** tiers across a wear
/// sweep, on all three kits at once.
#[test]
fn the_durability_cliff_is_a_step_not_a_taper() {
    let equipment = equipment();
    let hunting_limit = equipment
        .item(SPEARS)
        .expect("spears")
        .default_tier()
        .starting_durability;
    let sled_limit = equipment
        .item(SLED)
        .expect("sled")
        .default_tier()
        .starting_durability;
    let basket_limit = equipment
        .item(BASKETS)
        .expect("baskets")
        .default_tier()
        .starting_durability;
    // Fractions of each kit's life, from brand new to one hair short of spent.
    let almost_spent = [0.0, 0.25, 0.5, 0.75, 0.999];

    let mut hunt_rates = Vec::new();
    let mut gather_rates = Vec::new();
    let mut attacks = Vec::new();
    for fraction in almost_spent {
        // **A SCOUTING band, deliberately.** The sweep is about the *shape* of the tier function, so
        // the turn must not itself add wear — a working turn at the 0.999 sample would tip a kit over
        // its limit and the sweep would measure the cliff instead of the flat.
        let (mut app, band) = scouting_world(worn(&[
            (SPEARS, hunting_limit * fraction),
            (SLED, sled_limit * fraction),
            (BASKETS, basket_limit * fraction),
        ]));
        run_turn(&mut app);
        let row = exported(&app, band);
        hunt_rates.push(row.hunt_carry_per_worker_biomass);
        gather_rates.push(row.forage_carry_per_worker_biomass);
        attacks.push(row.hunter_attack);
    }
    // Flat — every reading below expiry is the SAME number, not a decreasing series.
    for (i, fraction) in almost_spent.iter().enumerate() {
        assert_eq!(
            hunt_rates[i], hunt_rates[0],
            "the hunt's carry must be flat until expiry (wear fraction {fraction})"
        );
        assert_eq!(
            gather_rates[i], gather_rates[0],
            "the gather's carry must be flat until expiry (wear fraction {fraction})"
        );
        assert_eq!(
            attacks[i], attacks[0],
            "attack must be flat until expiry (wear fraction {fraction})"
        );
    }

    // ...then one step down at the limit, on all three axes.
    let (mut spent_app, spent_band) = scouting_world(worn(&[
        (SPEARS, hunting_limit),
        (SLED, sled_limit),
        (BASKETS, basket_limit),
    ]));
    run_turn(&mut spent_app);
    let spent = exported(&spent_app, spent_band);
    assert!(
        spent.hunt_carry_per_worker_biomass < hunt_rates[0],
        "the hunt's carry must STEP DOWN at expiry: {} -> {}",
        hunt_rates[0],
        spent.hunt_carry_per_worker_biomass
    );
    assert!(
        spent.forage_carry_per_worker_biomass < gather_rates[0],
        "the gather's carry must STEP DOWN at expiry: {} -> {}",
        gather_rates[0],
        spent.forage_carry_per_worker_biomass
    );
    assert!(
        spent.hunter_attack < attacks[0],
        "the hunting role must STEP DOWN at expiry: {} -> {}",
        attacks[0],
        spent.hunter_attack
    );
    assert_eq!(
        spent.hunter_attack,
        CreaturesConfig::builtin().person().attack,
        "the step lands exactly on the BARE-HANDED tier, not on some interpolated value"
    );
    assert_eq!(
        spent.hunt_carry_per_worker_biomass,
        unequipped_carry(&equipment, SLED),
        "the step lands exactly on the sledless tier"
    );
    assert_eq!(
        spent.forage_carry_per_worker_biomass,
        unequipped_carry(&equipment, BASKETS),
        "the step lands exactly on the bare-handed gather tier"
    );
}

// ---------------------------------------------------------------------------------------------
// Wear is charged for USE, never for turns
// ---------------------------------------------------------------------------------------------

/// **A party that swings at nothing loses no durability, however long it works.**
/// The wear rule depends on this: a turn-based clock would charge an idle march the same
/// as a slaughter. Same world, same turn count, different *work*.
#[test]
fn wear_is_charged_for_work_not_for_turns_elapsed() {
    // Posted, so the hunt hauls and its sled is in play beside its spears.
    let (mut hunting, hunting_band) = posted_hunting_world(outfitted());
    let (mut scouting, scouting_band) = scouting_world(outfitted());
    for _ in 0..RUN_TURNS {
        run_turn(&mut hunting);
        run_turn(&mut scouting);
    }

    let hunted = kit_of(&hunting, hunting_band);
    let scouted = kit_of(&scouting, scouting_band);

    // Liveness: the hunting band really did wear its kit down over the same span.
    assert!(
        hunted.wear_of(SPEARS) > 0.0 && hunted.wear_of(SLED) > 0.0,
        "a hunting band must wear its spears AND its sled over {RUN_TURNS} turns (got {hunted:?})"
    );
    // The discriminating half: identical turn count, zero kills, zero wear on every item whose
    // quantum is a KILL or a BIOMASS.
    //
    // **It is no longer `outfitted()`, and what changed is honest rather than a
    // loosening.** A scouting band now carries wayfinding gear, whose quantum is *ground revealed
    // for the first time* — so a band that is out scouting really is using something up, and a
    // ledger that stayed empty would mean the scouting kit was inert. What §1.2 forbids is a TURN
    // clock, and this asserts exactly that: the three items a hunt and a gather wear are untouched
    // over the same span, and the one item that moved moved on work that was actually done.
    for item in [SPEARS, SLED, BASKETS] {
        assert_eq!(
            scouted.wear_of(item),
            0.0,
            "a band that killed and gathered nothing for {RUN_TURNS} turns must not wear {item} \
             (got {scouted:?})"
        );
    }
    assert!(
        scouted.wear_of(WAYFINDING) > 0.0,
        "...and its wayfinding gear must actually be paying for the ground it uncovered, or the \
         scouting kit is inert and the clause above asserts nothing (got {scouted:?})"
    );

    // ...and the hunting kit's wear is an exact whole number of kills, never a per-turn drip.
    let per_kill = equipment()
        .item(SPEARS)
        .expect("spears")
        .headline_wear()
        .amount;
    let kills = hunted.wear_of(SPEARS) / per_kill;
    // The fight is held at its expectation, so the bodies down in a turn are fractional and the
    // wear is no longer a whole multiple of the per-kill charge; the scouting half above is what
    // pins that it is charged per body and never per turn.
    assert!(
        kills >= 1.0,
        "the run has to have killed something for this to mean anything (got {kills})"
    );
}

/// **Running dry drops the role and it STAYS dropped** — there is no replenishment path in this
/// slice, so wear is monotonically non-decreasing and the unequipped tier is absorbing.
#[test]
fn a_kit_run_dry_stays_dry() {
    let equipment = equipment();
    let sled_limit = equipment
        .item(SLED)
        .expect("sled")
        .default_tier()
        .starting_durability;
    // One deer's worth of sled life left: this run crosses the cliff mid-flight.
    let almost =
        sled_limit - equipment.item(SLED).expect("sled").headline_wear().amount * DEER_BODY_MASS;
    // Posted: only a hauled kill wears the sled across its cliff.
    let (mut app, band) = posted_hunting_world(worn(&[(SLED, almost)]));

    let mut wear_series = Vec::new();
    let mut rate_series = Vec::new();
    for _ in 0..RUN_TURNS * 2 {
        run_turn(&mut app);
        wear_series.push(kit_of(&app, band).wear_of(SLED));
        rate_series.push(exported(&app, band).hunt_carry_per_worker_biomass);
    }

    // Monotonic: nothing in this slice ever gives condition back. **The one step down is the last
    // batch retiring** (its wear leaves the ledger with it and reads `0`), which a posted party
    // reaches a turn or more into the run; after it the reading stays `0`, never climbs back.
    let spent_at = wear_series.iter().position(|wear| *wear == 0.0);
    let before_retirement = &wear_series[..spent_at.unwrap_or(wear_series.len())];
    for pair in before_retirement.windows(2) {
        assert!(
            pair[1] >= pair[0],
            "wear must never decrease (no replenishment exists): {pair:?}"
        );
    }
    if let Some(spent_at) = spent_at {
        assert!(
            wear_series[spent_at..].iter().all(|wear| *wear == 0.0),
            "once the last batch retires nothing wears back in: {wear_series:?}"
        );
    }
    // The cliff was actually crossed (liveness), and once crossed it is absorbing.
    let unequipped = unequipped_carry(&equipment, SLED);
    let first_dry = rate_series
        .iter()
        .position(|rate| *rate == unequipped)
        .expect("the run must actually cross the cliff — otherwise this test proves nothing");
    assert!(
        rate_series[first_dry..]
            .iter()
            .all(|rate| *rate == unequipped),
        "once dry the role stays on the unequipped tier: {rate_series:?}"
    );
    assert_eq!(
        wear_series.last().copied().unwrap_or_default(),
        0.0,
        "the kit ends the run spent — the last batch is gone, so there is no condition left to read"
    );
    let _ = sled_limit;
}

/// The basket twin of [`a_kit_run_dry_stays_dry`] — the gather's cliff is crossed by *gathering*, on
/// its own quantum, and is absorbing in the same way.
#[test]
fn baskets_run_dry_on_their_own_quantum_and_stay_dry() {
    let equipment = equipment();
    let basket_limit = equipment
        .item(BASKETS)
        .expect("baskets")
        .default_tier()
        .starting_durability;
    // A single turn's gathering is enough to tip this over: the crew's throughput is
    // `workers × 8`, and one unit of biomass costs `wear_per_biomass_gathered`.
    let almost = basket_limit
        - equipment
            .item(BASKETS)
            .expect("baskets")
            .headline_wear()
            .amount;
    let (mut app, band) = gathering_world(worn(&[(BASKETS, almost)]));

    let mut wear_series = Vec::new();
    let mut rate_series = Vec::new();
    for _ in 0..RUN_TURNS {
        run_turn(&mut app);
        wear_series.push(kit_of(&app, band).wear_of(BASKETS));
        rate_series.push(exported(&app, band).forage_carry_per_worker_biomass);
    }

    for pair in wear_series.windows(2) {
        assert!(
            pair[1] >= pair[0],
            "wear must never decrease (no replenishment exists): {pair:?}"
        );
    }
    let unequipped = unequipped_carry(&equipment, BASKETS);
    let first_dry = rate_series
        .iter()
        .position(|rate| *rate == unequipped)
        .expect("the run must actually cross the cliff — otherwise this test proves nothing");
    assert!(
        rate_series[first_dry..]
            .iter()
            .all(|rate| *rate == unequipped),
        "once dry the role stays on the unequipped tier: {rate_series:?}"
    );
    assert_eq!(
        wear_series.last().copied().unwrap_or_default(),
        0.0,
        "the kit ends the run spent — the last batch is gone, so there is no condition left to read"
    );
    let _ = basket_limit;
}

// ---------------------------------------------------------------------------------------------
// The attack half — a provable identity
// ---------------------------------------------------------------------------------------------

/// **The attack half DECIDES the take** (`docs/plan_hunt_through_combat.md` §4, slice 4) — the
/// inversion of what this test asserted one slice ago, when nothing read a hunter's `attack` and the
/// two tiers were a provable identity.
///
/// The kill is now `combat::resolve_fight`'s enemy losses, so §4.2's gate `max(0, attack − defense)`
/// runs the whole hunt: against a Red Deer's `defense 1` a spear-armed hunter deals `19` and brings
/// down `19/25` of a body a turn, while a bare-handed one deals **exactly zero** — so the kitted band
/// eats and the dry band takes **nothing at all**. That is §4.8 in one number: *"everything from a
/// gazelle upward is untouchable"* without spears, and *"without kit you are a trapper, not a
/// hunter"*.
///
/// **Both halves are asserted.** A bare-handed take of zero is only meaningful beside a kitted take
/// that is real, or the fixture could be measuring a herd nobody hunted.
#[test]
fn the_attack_tier_decides_the_take() {
    let (mut kitted, kitted_band) = hunting_world(outfitted());
    let (mut bare, bare_band) = hunting_world(dry_hunting());

    for _ in 0..RUN_TURNS {
        run_turn(&mut kitted);
        run_turn(&mut bare);
    }

    let kitted_row = exported(&kitted, kitted_band);
    let bare_row = exported(&bare, bare_band);

    // **The kitted band really hunted** — the liveness half, without which the zeros below prove
    // nothing.
    assert!(
        kitted_row.food_income > 0.0,
        "a spear-armed band must bring deer home (income={})",
        kitted_row.food_income
    );
    assert!(
        kit_of(&kitted, kitted_band).wear_of(SPEARS) > 0.0,
        "the hunting kit is charged per animal killed, so a real take must have worn it"
    );

    // **The bare-handed band took nothing** — `attack 1` against `defense 1` is `max(0, 0)`, the hard
    // gate, so no animal ever went down however long the band hunted.
    assert_eq!(
        bare_row.food_income, 0.0,
        "a bare-handed band cannot take a Red Deer at all — the gate is exact, not merely small"
    );
    assert_eq!(
        kit_of(&bare, bare_band).wear_of(SPEARS),
        dry_hunting().wear_of(SPEARS),
        "no kills, so no hunting-kit wear beyond what the band started spent"
    );
    assert_eq!(
        kit_of(&bare, bare_band).wear_of(SLED),
        0.0,
        "nothing was hauled, so the sled is untouched — wear tracks USE"
    );

    // The herd shows it from the other side: the kitted band drew it down, the bare one did not.
    assert!(
        herd_biomass(&kitted) < herd_biomass(&bare),
        "the take depends on the hunting kit: kitted left {} standing, bare left {}",
        herd_biomass(&kitted),
        herd_biomass(&bare)
    );

    // The tiers really are different on the wire, which is the number the gate is resolved through.
    let equipment = equipment();
    assert_eq!(kitted_row.hunter_attack, equipped_attack(&equipment));
    assert_eq!(
        bare_row.hunter_attack,
        CreaturesConfig::builtin().person().attack
    );
    assert!(
        bare_row.hunter_attack < kitted_row.hunter_attack,
        "the spear must be the larger number, or the gate opens the wrong way"
    );
    // **And the gate cuts BOTH ways** — a property worth pinning here because it was not true one
    // slice ago. A Red Deer swings at `attack 0.8 × ferocity 0.15 = 0.12`, which does not clear a
    // human's `defense 1`, so it costs the party *nothing* — where the retired power-ratio model gave
    // every positive attack some casualties. Deer are now safe to hunt, and only the roster's three
    // real fighters (mammoth, aurochs, wolf) clear a person's defense at all.
    // The roll gives a deer's blow a chance to land - a small one. Nothing here claims it is zero;
    // the claim is that a deer is a safe quarry next to a spear-armed party's own chances.
    let fauna = core_sim::FaunaConfig::builtin();
    let deer = fauna
        .species_by_display(DEER)
        .expect("the roster carries deer");
    let person = CreaturesConfig::builtin().person();
    let deer_lands = core_sim::landing_chance(
        deer.combat.attack * deer.ferocity,
        person.defense,
        core_sim::NEUTRAL_LANDING,
    );
    let spear_lands = core_sim::landing_chance(
        equipped_attack(&equipment),
        deer.combat.defense,
        core_sim::NEUTRAL_LANDING,
    );
    assert!(
        deer_lands < spear_lands * SAFE_QUARRY_SHARE,
        "a Red Deer lands on a person with chance {deer_lands}, against the party's {spear_lands} \
         on it: a safe quarry, though no longer a zero"
    );
}

/// The **equipped** `attack` spears grant — read off the item's effect list rather than a named
/// config field, so the test follows the model instead of restating it.
fn equipped_attack(config: &EquipmentConfig) -> f32 {
    match config.item(SPEARS).and_then(|item| {
        item.default_tier()
            .effects
            .iter()
            .find(|effect| effect.stat == EquipmentStat::Attack)
            .map(|effect| effect.tier)
    }) {
        Some(EffectTier::Equipped(value)) => value,
        other => panic!("spears must declare an equipped attack, got {other:?}"),
    }
}

/// The **equipped** carry rate an item's default tier declares — what the material bought.
fn equipped_carry(config: &EquipmentConfig, item: &str) -> f32 {
    // A sled's lift is its own `hunt_carry`; a basket's is its gather `forage_carry`.
    let stat = if item == SLED {
        EquipmentStat::HuntCarry
    } else {
        EquipmentStat::ForageCarry
    };
    config
        .item(item)
        .unwrap_or_else(|| panic!("the shipped roster must carry '{item}'"))
        .default_tier()
        .effects
        .iter()
        .find(|effect| effect.stat == stat)
        .map(|effect| effect.tier.value())
        .unwrap_or_else(|| panic!("'{item}' must declare an equipped {stat:?} on its tier"))
}

/// The bare haul: the carrier table's porter lift.
fn bare_haul() -> f32 {
    core_sim::carry::per_worker_carry(&core_sim::ExpeditionConfig::builtin().carry)
}

/// The **no-equipment** carry rate — the tier a party without the item falls back to. Since quality
/// tiers landed it lives in `labor_config.json`, because the *item's* tier declares the equipped
/// side; reading it off the item would find the number a kitted band gets.
fn unequipped_carry(_config: &EquipmentConfig, item: &str) -> f32 {
    let labor = core_sim::LaborConfig::builtin();
    if item == SLED {
        bare_haul()
    } else {
        labor.forage.per_worker_biomass_capacity
    }
}

/// The **unequipped** value an item declares for a NAMED stat, on its SHARED effects — the pen's and
/// the vantage's side, whose equipped value lives elsewhere. Panics if the item declares the other
/// side, so a test cannot silently assert against the wrong side of a cliff.
fn unequipped_of(config: &EquipmentConfig, item: &str, stat: EquipmentStat) -> f32 {
    match config.item(item).and_then(|def| {
        def.effects
            .iter()
            .find(|effect| effect.stat == stat)
            .map(|effect| effect.tier)
    }) {
        Some(EffectTier::Unequipped(value)) => value,
        other => panic!("'{item}' must declare an unequipped {stat:?}, got {other:?}"),
    }
}

/// **One item's published remaining condition**, pulled out of the cohort's `kit_item_conditions`
/// list by id.
///
/// The wire used to carry three fixed floats (`huntingKitDurability` and friends); it now carries a
/// row per item, because the item table is config and a fixed field set could not have carried the
/// trapping kit's `traps`. A missing row is a **failure**, not a zero — a zero reads as *dry*, which
/// is a real and very different state from *the server never published this item*.
fn published_condition(cohort: &PopulationCohortState, item: &str) -> f32 {
    cohort
        .kit_item_conditions
        .iter()
        .find(|row| row.item_id == item)
        .unwrap_or_else(|| {
            panic!("the wire must publish a condition row for '{item}'; a missing row would read as dry")
        })
        .remaining
}

/// A start-stocked ledger with the given condition already **spent** on each named item — the
/// fixture's way of standing a band at an arbitrary point on its durability curve, reached the only
/// way the sim reaches it: by charging the item's own quantum.
fn worn(entries: &[(&str, f32)]) -> BandEquipment {
    let config = equipment();
    let mut ledger = outfitted();
    for (item, wear) in entries {
        let def = config
            .item(item)
            .unwrap_or_else(|| panic!("the shipped roster must carry '{item}'"));
        // **Down to the LAST unit first.** A spawn stocks a party's worth, so a wear figure that
        // means *"this band is about to lose its sled"* has to spend the reserve before it can say
        // so — otherwise it names the condition of one unit among two dozen fresh ones.
        let uses_per_unit = def.default_tier().starting_durability / def.headline_wear().amount;
        while ledger.count_of(item) > 1 {
            ledger.wear_item(&config, item, def.headline_wear().per, uses_per_unit);
        }
        ledger.wear_item(
            &config,
            item,
            def.headline_wear().per,
            wear / def.headline_wear().amount,
        );
    }
    ledger
}

// ---------------------------------------------------------------------------------------------
// The expanded roster: scouting, warrior and husbandry (issue #492)
// ---------------------------------------------------------------------------------------------

/// **THE WAYFINDING KIT WEARS ON GROUND, NOT ON TURNS — and this is the half that proves the
/// quantum is not a clock in disguise.**
///
/// A band's own centre and its worked sources reveal fog too, and a parked band re-sees the same
/// ring every single turn. If `WearQuantum::TileRevealed` had been charged for *tiles seen* — or for
/// any reveal rather than a scout vantage's — a camp that never staffed a scout would still spend
/// wayfinding gear simply by existing, which is exactly the "an idle march costs the same as a
/// slaughter" failure `.claude/rules/core_sim/equipment.md` forbids.
///
/// So: same world, same turn count, same fog being revealed by the band itself — **the difference is
/// solely whether anyone is staffing Scout**. Paired with the liveness half in
/// `wear_is_charged_for_work_not_for_turns_elapsed`, which asserts the scouting band's gear really
/// does run down, so this is not the trivial truth about a dead feature.
#[test]
fn only_a_staffed_scout_wears_the_wayfinding_kit() {
    let (mut scouting, scouting_band) = scouting_world(outfitted());
    // The hunting fixture staffs Hunt and nothing else, so its Scout head-count is zero and no
    // vantage is ever posted — while its band centre and its worked herd tile reveal fog every turn.
    let (mut unscouted, unscouted_band) = hunting_world(outfitted());
    for _ in 0..RUN_TURNS {
        run_turn(&mut scouting);
        run_turn(&mut unscouted);
    }

    assert!(
        kit_of(&scouting, scouting_band).wear_of(WAYFINDING) > 0.0,
        "liveness: a band staffing Scout must actually spend its wayfinding gear over {RUN_TURNS} turns"
    );
    assert_eq!(
        kit_of(&unscouted, unscouted_band).wear_of(WAYFINDING),
        0.0,
        "a band with nobody on Scout reveals fog from its own centre and its worked sources for \
         {RUN_TURNS} turns and must still spend NO wayfinding gear — the quantum is a scout's \
         first sightings, not a turn"
    );
}

/// **THE SCOUTING KIT DECIDES WHAT A VANTAGE MAKES OUT**, and running it dry steps the band down to
/// the item's own unequipped tier rather than blinding it.
///
/// The two tiers are `labor_config.json`'s `scout.vantage_range` (equipped — the shipped game has
/// always run kitted, so that number keeps its one home) and `wayfinding`'s declared unequipped
/// value. Asserted through the resolver rather than against literals, so a retune of either moves
/// the test with it; the ordering and the liveness of both sides are what is actually pinned.
#[test]
fn the_wayfinding_tier_steps_down_when_the_kit_runs_dry() {
    let equipment = equipment();
    let equipped_range = LaborConfig::builtin().scout.vantage_range as f32;
    let kit = equipment
        .kit("wayfinding")
        .expect("the shipped roster carries the wayfinding kit");

    let fresh = equipment.scout_vantage_range(equipped_range, &kit, &outfitted());
    let spent = equipment.scout_vantage_range(
        equipped_range,
        &kit,
        &worn(&[(
            WAYFINDING,
            equipment
                .item(WAYFINDING)
                .unwrap()
                .default_tier()
                .starting_durability,
        )]),
    );

    assert_eq!(
        fresh, equipped_range,
        "a fresh wayfinding kit posts vantages at labor_config's own range, which is where that \
         number lives"
    );
    assert_eq!(
        spent,
        unequipped_of(&equipment, WAYFINDING, EquipmentStat::ScoutVantageRange),
        "a dry wayfinding kit steps exactly onto the item's declared unequipped range"
    );
    assert!(
        spent < fresh,
        "...and that is a step DOWN: {spent} must be under {fresh}, or the kit buys nothing"
    );
    assert!(
        spent > 0.0,
        "...but never to blindness — a scout with no gear still sees their own tile's ring"
    );
}

/// **CARRY IS CARRY — A PEN IS COLLECTED ON THE BAND'S OWN HUNT HAUL** (issue #543).
///
/// What one worker can carry is a fact about the people and their gear, asked once from the band's
/// kit and blind to what they are standing on. There is therefore **one** carry rate on the animal
/// web and this pins it: the pen and the range read the same
/// `hunt_per_worker_biomass_capacity`, and the discrimination that survives is *sledded vs
/// sledless*, not *penned vs wild*.
///
/// ⛔ **A SECOND STAT, `PenCarry`, USED TO FORK THEM AND IS DELETED.** Its *unequipped* side lived on
/// the `hurdles` item, so a drag-harness crew collected the bare rate at a pen where handling gear
/// collected the sledded one — a real distinction between two tools. The material half of the
/// standing upkeep made hurdles a **material** (`docs/plan_standing_upkeep.md` §4.9 item 12) and both
/// sides of the pair landed on the sled, which already owned the equipped side. The discriminating
/// item was gone and only the two names survived it.
///
/// ⛔ **AND THE `husbandry` KIT IS GONE ENTIRELY** (`docs/plan_standing_upkeep.md` §4.9 item 12b): a
/// pen resolves the ordinary fight now, so a weaponless hunt bundle is the wrong thing to send to
/// one. `big_game` is a strict superset of what it granted — spears *plus* the same sled — which is
/// why a penned herd's default kit resolves there unchanged, and is what this test's first
/// assertion pins.
#[test]
fn a_pen_and_a_range_are_collected_on_the_one_band_carry_rate() {
    let equipment = equipment();
    // The **no-equipment baseline** a sledless crew drags at, penned or wild — read off config
    // rather than restated, because it is the number `rate_tier` falls back to.
    let baseline_rate = bare_haul();
    let carry = core_sim::ExpeditionConfig::builtin().carry.clone();
    let fresh = outfitted();

    let big_game = equipment
        .kit("big_game")
        .expect("the shipped roster carries the big-game kit");

    assert_eq!(
        equipment.default_kit(core_sim::KitJob::Hunt).id(),
        "big_game",
        "the pen's take resolves the HUNT job's default, so deleting the `husbandry` kit must leave \
         a penned herd's crew on the stalking kit rather than on nothing"
    );
    assert_eq!(
        equipment
            .kit_supplying_lift(
                core_sim::KitJob::Hunt,
                &core_sim::ExpeditionConfig::builtin().carry,
            )
            .expect("some hunt kit holds a carrier item")
            .id(),
        "big_game",
        "…and a penned herd's DERIVED default (`fauna::herd_default_hunt_kit`) resolves there too — \
         a pen has no fight stage, so the one axis left to score it on is the carry"
    );

    // **ONE FUNCTION, BOTH GROUNDS.** There is no pen-side resolver to disagree with this one.
    assert_eq!(
        equipment.hunt_per_worker_biomass_capacity(&carry, &big_game, &fresh),
        equipped_carry(&equipment, SLED),
        "a crew that brought spears AND A SLED hauls at the sled's own tier — at a pen exactly as \
         on the range, because the gear is the same gear"
    );
    // **The bare rate belongs to a crew with no sled**, which is where the tiers still part.
    let gathering = equipment
        .kit("gathering")
        .expect("the shipped roster carries the gathering kit");
    assert_eq!(
        equipment.hunt_per_worker_biomass_capacity(&carry, &gathering, &fresh),
        baseline_rate,
        "…and a crew that brought only baskets carries at the no-equipment baseline, wherever it is \
         standing"
    );
    assert!(
        baseline_rate < equipped_carry(&equipment, SLED),
        "liveness: the sledless rate must actually be lower, or both branches assert the same thing"
    );
}

/// **A CREW SHORT OF SLEDS CARRIES AT THE MIX OF THE TWO TIERS** (issue #520) — the twin of the
/// basket test above, on the haul.
///
/// A sled covers a carrier one unit at a time exactly as a spear covers a hunter, so
/// `advance_labor_allocation` and the assign-time seed both price a herd row through
/// `coverage(...).weighted_rate(...)`. This asserts that very expression, because the file carries no
/// live corralled-herd world to run a pen through; the collection cap it feeds is `keepers × this`.
#[test]
fn a_crew_short_of_sleds_carries_between_the_bare_and_the_geared() {
    const KEEPERS: f32 = 8.0;
    const GEAR_OWNED: u32 = 2;

    let equipment = equipment();
    let baseline_rate = bare_haul();
    let carry = core_sim::ExpeditionConfig::builtin().carry.clone();
    let pen_kit = equipment
        .kit("big_game")
        .expect("the shipped roster carries the big-game kit");

    let pen_rate = |wear: &BandEquipment| {
        equipment
            .coverage(&pen_kit, KEEPERS, wear)
            .weighted_rate(|kit| equipment.hunt_per_worker_biomass_capacity(&carry, kit, wear))
    };

    let geared = pen_rate(&outfitted());
    // **The SLED is the item a carrying crew runs short of**, penned or wild, and the coverage mix
    // this test measures is over that.
    let partly = pen_rate(&short_of(SLED, GEAR_OWNED));
    let bare = pen_rate(&dry(SLED));

    assert_eq!(
        geared,
        equipped_carry(&equipment, SLED),
        "a fully sledded crew carries exactly what the sled's tier buys"
    );
    assert_eq!(
        bare, baseline_rate,
        "and a crew with none of it carries at the no-equipment baseline"
    );
    assert!(
        bare < partly && partly < geared,
        "two sleds across {KEEPERS} keepers must land strictly between: \
         bare={bare} partly={partly} geared={geared}"
    );
    // The mix is the CREW-WEIGHTED mean, not an average of the two tiers — two keepers geared and
    // six not is a quarter of the way up, and that is what makes the cap `keepers × rate` correct.
    let expected =
        (GEAR_OWNED as f32 / KEEPERS) * geared + (1.0 - GEAR_OWNED as f32 / KEEPERS) * bare;
    assert!(
        (partly - expected).abs() < EPSILON,
        "the mix must be weighted by the crews' share: {partly} vs {expected}"
    );
}

/// **THE ARMY IS ARMED BY A WEAPON'S `wield` BLOCK, not by a kit.** The Warrior row carries no kit
/// (the `warrior` kit is gone); a battle arms each fighter from the shelf, and what a club is worth in
/// a warrior's hands is the item's own declaration, above the bare hand's `person` attack.
#[test]
fn clubs_arm_the_army_through_their_wield_block() {
    let equipment = equipment();
    let bare = CreaturesConfig::builtin().person();
    assert!(
        equipment.kit("warrior").is_none(),
        "the Warrior row has no kit"
    );
    let tier = equipment.item(CLUBS).unwrap().default_tier().id.clone();
    let wielded = equipment
        .wield_profile(CLUBS, &tier, core_sim::KitJob::Warrior)
        .expect("clubs declare a warrior wield");
    assert!(
        wielded.attack > bare.attack,
        "clubs must beat the bare hand's {} (got {})",
        bare.attack,
        wielded.attack
    );
    assert_eq!(equipment.army_weapon.as_deref(), Some(CLUBS));
}

/// **EVERY KIT CARRIES A QUANTUM THAT IS NOT A TURN**, and a JOB's gear is never charged on another
/// job's use.
///
/// The type already forbids a `turn` variant, so what this pins is the thing a config edit can still
/// get wrong: gear charged on a use its owner never made, which would let a band that only scouts
/// blunt a sled it never took out. Read off the shipped config, so authoring a kit onto the wrong
/// quantum fails here rather than in play.
///
/// > **A WEAPON SHARES ONE QUANTUM WITH EVERY OTHER WEAPON, deliberately.** `Kill` and `Fight`
/// > collapsed into `Strike` — what wears a spear and what wears a club is the same event, a blow
/// > landed — so the clubs are asserted *equal* to the spears here rather than distinct. **The kit
/// > mask is what keeps them apart**: `wear_kit` charges only items the crew's kit carries, and no
/// > kit carries both, so a hunt cannot blunt the camp's clubs. That is the guarantee this test
/// > used to get from distinct quanta and now gets from the mask.
#[test]
fn each_kit_wears_on_a_use_quantum_of_its_own_job() {
    let equipment = equipment();
    let quantum = |item: &str| {
        equipment
            .item(item)
            .unwrap_or_else(|| panic!("the shipped roster must carry '{item}'"))
            .headline_wear()
            .per
    };
    assert_eq!(quantum(WAYFINDING), core_sim::WearQuantum::TileRevealed);
    // **The crook's headline is the BUILD**, because the butchering quantum went to the sled when the
    // hurdles became a material — the crook does no butchering.
    assert_eq!(quantum(CROOK), core_sim::WearQuantum::BuildProgress);
    // …and the SLED is the item on two quanta now, leading with the haul because its second entry was
    // APPENDED: no shipped item's gauge changed units.
    assert_eq!(quantum(SLED), core_sim::WearQuantum::BiomassHauled);
    // Every weapon, and only a weapon, is charged per blow landed.
    for weapon in [SPEARS, THE_PASSIVE_DEVICE, CLUBS] {
        assert_eq!(
            quantum(weapon),
            core_sim::WearQuantum::Strike,
            "'{weapon}' is swung, so it wears per landed strike"
        );
    }
    // ...and no CARRY or non-weapon kit shares a quantum with any other job's.
    for (a, b) in [
        (SPEARS, SLED),
        (SPEARS, BASKETS),
        (SLED, BASKETS),
        (SLED, WAYFINDING),
        (SLED, CROOK),
        (BASKETS, WAYFINDING),
        (BASKETS, CROOK),
        (WAYFINDING, CROOK),
    ] {
        assert_ne!(
            quantum(a),
            quantum(b),
            "'{b}' must not be charged on '{a}'s quantum — a band that only scouts would blunt \
             gear it never took out"
        );
    }
    // **The clubs cannot be reached from a hunt kit, which is what makes the shared quantum safe.**
    for kit_id in [
        "big_game",
        "trapping",
        "gathering",
        "hurdling",
        "tillage",
        "wayfinding",
        "none",
    ] {
        let kit = equipment
            .kit(kit_id)
            .unwrap_or_else(|| panic!("the shipped roster carries '{kit_id}'"));
        assert!(
            !kit.uses().any(|item| item == CLUBS),
            "'{kit_id}' must not carry clubs, or a hunt would charge the camp's weapons"
        );
    }
}

// ---------------------------------------------------------------------------------------------
// COUNTS AND TIERS (the equipment-count slice)
// ---------------------------------------------------------------------------------------------

/// The OPENING tier every shipped item carries, and the one `tiers[0]` declares as the default.
const PLAIN_TIER: &str = "plain";

/// **AN ABSENT ENTRY IS NOT OWNED — the invariant this slice inverted.**
///
/// It used to read as a *full* item, which was correct for exactly as long as nothing could make a
/// second spear: crafting can introduce an item a band has never had, and the old reading made that
/// state unrepresentable. So an empty ledger now resolves every **unequipped** tier, and a band that
/// owns nothing fights and hauls exactly as one carrying no kit does.
///
/// **Paired with the start-stocked reading**, because "an empty ledger is bare" passes just as well
/// on a sim that stopped resolving equipment at all.
#[test]
fn a_band_with_no_entry_for_an_item_resolves_the_unequipped_tier() {
    let equipment = equipment();
    let labor = LaborConfig::builtin();
    let intrinsic = CreaturesConfig::builtin().person();
    let owns_nothing = BandEquipment::default();
    let start_stocked = BandEquipment::start_stocked(&equipment);
    let big_game = equipment
        .kit("big_game")
        .expect("the roster ships big_game");
    let gathering = equipment
        .kit("gathering")
        .expect("the roster ships gathering");

    assert_eq!(
        equipment
            .hunter_profile_unbounded(intrinsic, &big_game, &owns_nothing)
            .attack,
        intrinsic.attack,
        "a band that owns no spears fights bare-handed, whatever kit it names"
    );
    assert_eq!(
        equipment.hunt_per_worker_biomass_capacity(
            &core_sim::ExpeditionConfig::builtin().carry,
            &big_game,
            &owns_nothing
        ),
        bare_haul(),
        "a band that owns no sled drags at the no-equipment baseline"
    );
    assert_eq!(
        equipment.forage_per_worker_biomass_capacity(
            labor.forage.per_worker_biomass_capacity,
            &gathering,
            &owns_nothing
        ),
        labor.forage.per_worker_biomass_capacity,
        "a band that owns no baskets gathers at the no-equipment baseline"
    );
    assert_eq!(
        owns_nothing.remaining(SPEARS, &equipment),
        0.0,
        "the wire reads NOT OWNED as no condition, never as a fresh item"
    );

    // ...and the same three readings on a start-stocked band are the equipped ones, or the above is
    // a statement about a sim that resolves nothing.
    assert_eq!(
        equipment
            .hunter_profile_unbounded(intrinsic, &big_game, &start_stocked)
            .attack,
        equipped_attack(&equipment)
    );
    assert_eq!(
        equipment.hunt_per_worker_biomass_capacity(
            &core_sim::ExpeditionConfig::builtin().carry,
            &big_game,
            &start_stocked
        ),
        equipped_carry(&equipment, SLED)
    );
    assert_eq!(
        equipment.forage_per_worker_biomass_capacity(
            labor.forage.per_worker_biomass_capacity,
            &gathering,
            &start_stocked
        ),
        equipped_carry(&equipment, BASKETS)
    );
}

/// **THE REFERENCE LEDGER IS ONE UNIT, AND ONE UNIT IS THE SHIPPED LIFE.**
///
/// `BandEquipment::start_stocked` is the fresh *reference* ledger every quarry-scoring and
/// roster-quoting surface prices against, where only liveness is read — so it stocks one unit and
/// gains no head count. **A SPAWN is the other seam and stocks a party's worth**
/// (`start_stocked_owned`, sized by `start_stock_fraction`); that half is
/// `a_spawned_band_arms_every_worker_and_keeps_a_reserve`.
///
/// One unit is one item's `starting_durability` — the life the game has always had — asserted
/// against the literal use counts `equipment.md` records, so a retune of either dial fails here
/// rather than in play.
#[test]
fn the_reference_ledger_is_one_unit_and_the_shipped_lives_are_unchanged() {
    let equipment = equipment();
    let stocked = BandEquipment::start_stocked(&equipment);
    for item in [
        SPEARS,
        SLED,
        BASKETS,
        THE_PASSIVE_DEVICE,
        CROOK,
        WAYFINDING,
        CLUBS,
    ] {
        assert_eq!(
            stocked.count_of(item),
            1,
            "the reference ledger holds exactly one '{item}' — it states liveness, not stock"
        );
        let def = equipment
            .item(item)
            .unwrap_or_else(|| panic!("the shipped roster must carry '{item}'"));
        assert_eq!(
            stocked.remaining(item, &equipment),
            def.default_tier().starting_durability,
            "and it is unworn"
        );
    }

    // **The recorded lives, in the item's own quantum** (`equipment.md` → "Config files"). A batch
    // holds `count × starting_durability` of life, so stocking two would double every figure here.
    let uses = |item: &str| {
        let def = equipment
            .item(item)
            .unwrap_or_else(|| panic!("the shipped roster must carry '{item}'"));
        def.default_tier().starting_durability / def.headline_wear().amount
    };
    assert_eq!(uses(SPEARS), 250.0, "250 kills of spears");
    assert_eq!(uses(SLED), 5000.0, "5000 biomass hauled");
    assert_eq!(uses(BASKETS), 2500.0, "2500 biomass gathered");
    assert_eq!(uses(THE_PASSIVE_DEVICE), 500.0, "500 kills of traps");
    // **The crook's headline is the BUILD**, so its life reads in work units — 625, i.e. 12.5 of the
    // ladder's reference gardens, exactly what the hoes beside it buy. The `2500 biomass butchered`
    // this row used to state belonged to the retired `hurdles` item, and that quantum went to the
    // **sled** when the hurdles became a material (`docs/plan_standing_upkeep.md` §4.9 item 12) — appended, so
    // the sled's own headline life above is unmoved.
    assert_eq!(uses(CROOK), 625.0, "625 work units built");
    assert_eq!(uses(WAYFINDING), 2000.0, "2000 first sightings");
    assert_eq!(uses(CLUBS), 50.0, "50 raids fought");
}

/// **THE STOCK RUNS OUT ONE BATCH AT A TIME, and idle stock does not rot.**
///
/// Wear charges the most-worn LIVE batch first, so a band holding a half-spent unit and a fresh one
/// finishes the half-spent one before it touches the other — which is what makes a *"turns left"*
/// readout a real number instead of an average. And nothing at all charges a batch that did not go
/// out: the fresh unit's condition is untouched until the worn one is gone.
#[test]
fn wear_runs_the_stock_out_one_batch_at_a_time_and_idle_stock_does_not_rot() {
    let equipment = equipment();
    let def = equipment.item(SPEARS).expect("spears");
    let durability = def.default_tier().starting_durability;
    let uses_per_unit = durability / def.headline_wear().amount;

    let mut ledger = BandEquipment::start_stocked(&equipment);
    // Spend most of the spawned unit, then take delivery of a second batch of two.
    ledger.wear_item(
        &equipment,
        SPEARS,
        core_sim::WearQuantum::Strike,
        uses_per_unit * 0.8,
    );
    ledger.stock(SPEARS, 2, PLAIN_TIER, None);
    assert_eq!(
        ledger.count_of(SPEARS),
        3,
        "one part-spent unit and two fresh"
    );
    let worn_remaining = ledger.remaining(SPEARS, &equipment);
    assert!(
        worn_remaining < durability,
        "the spawned unit is the worn one: {worn_remaining}"
    );

    // A charge that finishes the worn unit must not spill onto the fresh batch.
    ledger.wear_item(
        &equipment,
        SPEARS,
        core_sim::WearQuantum::Strike,
        uses_per_unit * 0.2,
    );
    assert_eq!(
        ledger.count_of(SPEARS),
        2,
        "the worn unit is gone, one batch at a time"
    );
    assert_eq!(
        ledger.remaining(SPEARS, &equipment),
        durability,
        "**IDLE STOCK DOES NOT ROT** — the fresh batch is untouched, so stockpiling ahead of a hard \
         season is a real strategy rather than a slow loss"
    );

    // And the fresh batch is really two items' worth of life, not one.
    ledger.wear_item(
        &equipment,
        SPEARS,
        core_sim::WearQuantum::Strike,
        uses_per_unit,
    );
    assert_eq!(ledger.count_of(SPEARS), 1, "one of the two is spent");
    ledger.wear_item(
        &equipment,
        SPEARS,
        core_sim::WearQuantum::Strike,
        uses_per_unit,
    );
    assert_eq!(ledger.count_of(SPEARS), 0, "and then the band is dry");
    assert_eq!(ledger.remaining(SPEARS, &equipment), 0.0);
}

/// **A TIER SWITCHES WHAT THE MATERIAL BOUGHT AND NOTHING ELSE.**
///
/// The shipped roster carries one tier per item on purpose — an unreachable tier is dead content the
/// Workbench publishes — so the switching is exercised by a **fixture**, exactly as the materials
/// table's `varieties` are. A bronze spear hits harder; it is still a thrown weapon with the same
/// `dispersion` and the same `exposure`, because those are the item's.
#[test]
fn a_tier_switches_an_items_attack_without_touching_its_shared_effects() {
    let mut json: serde_json::Value = serde_json::from_str(core_sim::BUILTIN_EQUIPMENT_CONFIG)
        .expect("the shipped table is json");
    // A second tier, gated on a craft the materials table declares, after the item's default.
    json["items"][SPEARS]["tiers"]
        .as_array_mut()
        .expect("spears declare a tier list")
        .push(serde_json::json!({
            "id": "bronze",
            "requires_knowledge": "bone_working",
            "starting_durability": 180.0,
            "effects": [{ "stat": "attack", "equipped": 34.0 }]
        }));
    let config =
        EquipmentConfig::from_json_str(&json.to_string()).expect("a second tier is a valid table");
    let def = config.item(SPEARS).expect("spears");

    let plain = def.default_tier();
    let bronze = def.tier("bronze").expect("the fixture added bronze");
    assert_eq!(plain.id, PLAIN_TIER, "the FIRST tier is the default");
    assert_ne!(
        tier_attack(bronze),
        tier_attack(plain),
        "the tier is what the material bought"
    );
    assert_ne!(bronze.starting_durability, plain.starting_durability);

    // The shared effects are the ITEM's, so a band holding either tier resolves the same ones.
    let big_game = config.kit("big_game").expect("the roster ships big_game");
    let stocked = BandEquipment::start_stocked(&config);
    for tier in [PLAIN_TIER, "bronze"] {
        let mut ledger = BandEquipment::default();
        ledger.stock(SPEARS, 1, tier, None);
        assert_eq!(
            config.dispersion(&big_game, &ledger),
            config.dispersion(&big_game, &stocked),
            "'{tier}' spears scare the herd exactly as much — dispersion is the item's"
        );
        assert_eq!(config.exposure(&big_game, &ledger), 1.0);
    }

    // ...and the attack a party resolves follows the batch's tier.
    let intrinsic = CreaturesConfig::builtin().person();
    let attack_at = |tier: &str| {
        let mut ledger = BandEquipment::default();
        ledger.stock(SPEARS, 1, tier, None);
        config
            .hunter_profile_unbounded(intrinsic, &big_game, &ledger)
            .attack
    };
    assert_eq!(attack_at(PLAIN_TIER), tier_attack(plain));
    assert_eq!(attack_at("bronze"), tier_attack(bronze));
}

/// The `attack` a tier declares — panics if it declares none, so a fixture cannot assert against a
/// silently absent effect.
fn tier_attack(tier: &core_sim::EquipmentTier) -> f32 {
    tier.effects
        .iter()
        .find(|effect| effect.stat == EquipmentStat::Attack)
        .map(|effect| effect.tier.value())
        .expect("the tier must declare an attack")
}

// ---------------------------------------------------------------------------------------------
// MEASUREMENT — what the strike quantum costs, for issue #495's retune
// ---------------------------------------------------------------------------------------------

/// **REPORT-ONLY: how fast the shipped opening spends its spears, per landed blow.**
///
/// `WearQuantum::Strike` replaced `Kill`, and **strikes outnumber kills** — the shipped roster's
/// `wear.amount` was tuned against kills and is deliberately **not** retuned here (issue #495 owns
/// the balance pass). This harness is the input to that pass: it runs the shipped ~17-worker band on
/// Red Deer through real turns and reports the two numbers a retune needs — **charged strikes per
/// turn** and **turns per spear UNIT** — measured rather than derived, because the charge is
/// `strikes × absorbed/dealt` and the absorbed share depends on how much of the party's damage the
/// standing herd can take.
///
/// Asserts no bound, deliberately (the `fauna_migratory_representation` precedent): a floor on a
/// number the arc is still moving fails on a retune rather than on a regression. Run it with
/// `cargo test -p integration_tests --test equipment_toe -- --ignored --nocapture`.
#[test]
#[ignore = "report-only measurement for issue #495"]
fn report_the_strike_wear_the_shipped_opening_pays() {
    // Long enough to average the retreat's draw, short enough that no unit retires mid-run (a unit
    // is 250 strikes and the band lands at most one per hunter per turn), so the wear delta is a
    // clean strike count.
    const MEASURED_TURNS: u32 = 10;

    // **The SHIPPED opening, not this suite's calm one.** Every other fixture here holds the
    // roster's `wariness` at zero so the retreat cannot make a comparison turn on a draw; this one
    // must not, because the retreat is exactly what decides how much of the party's blow lands in a
    // body — and the band keeps its **own** spawn stock rather than the outsized fixture ledger.
    let mut app = build_test_app();
    app.world.resource_mut::<SimulationConfig>().map_seed = SEED;
    app.update();
    let (band, tile_entity, workers) = {
        let mut q = app.world.query::<(Entity, &PopulationCohort)>();
        let (e, c) = q.iter(&app.world).next().expect("a starting band");
        (e, c.current_tile, available_workers(c.working))
    };
    let band_pos = app
        .world
        .get::<Tile>(tile_entity)
        .expect("band tile")
        .position;
    seat_quarry(&mut app, band_pos, DEER, DEER_BODY_MASS);
    app.world.entity_mut(band).insert(LaborAllocation {
        assignments: vec![LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: Some(workers.max(1)),
            staffing: Default::default(),
            target: LaborTarget::Hunt {
                fauna_id: HERD_ID.to_string(),
                // The shipped default — the band holds the herd at its most productive biomass, so
                // the run measures a steady hunt rather than a herd being stripped to nothing.
                floor: core_sim::MSY_BIOMASS_FRACTION,
                move_with_herd: false,
                leave_kill: false,
            },
            workers: workers.max(1),
            kit: None,
            priority: SourcePriority::default(),
        }],
        ..Default::default()
    });

    let equipment = equipment();
    let spears = equipment.item(SPEARS).expect("spears ship");
    let per_strike = spears.headline_wear().amount;
    let unit_durability = spears.default_tier().starting_durability;

    let mut previous = kit_of(&app, band).wear_of(SPEARS);
    let mut strikes_per_turn = Vec::new();
    for _ in 0..MEASURED_TURNS {
        run_turn(&mut app);
        let now = kit_of(&app, band).wear_of(SPEARS);
        strikes_per_turn.push((now - previous) / per_strike);
        previous = now;
    }

    let total: f32 = strikes_per_turn.iter().sum();
    let mean = total / MEASURED_TURNS as f32;
    let strikes_per_unit = unit_durability / per_strike;
    println!("--- strike wear, shipped opening vs Red Deer ---");
    println!("per-turn charged strikes: {strikes_per_turn:?}");
    println!("mean charged strikes/turn: {mean:.2}");
    println!("strikes per spear unit:    {strikes_per_unit:.0}");
    println!(
        "turns per spear unit:      {:.1}",
        strikes_per_unit / mean.max(f32::EPSILON)
    );
    println!(
        "units the band holds:      {}",
        kit_of(&app, band).live_units(SPEARS, &equipment)
    );
    assert!(
        total > 0.0,
        "the band must actually be landing blows, or the report is about a dead sim"
    );
}

// ---------------------------------------------------------------------------------------------
// Carry is carry — the pen and the range on one rate (issue #543)
// ---------------------------------------------------------------------------------------------

/// **A PENNABLE species**, so the same fixture can be run fenced and loose. The herd carries its own
/// [`WASTE_BODY_MASS`], so the *body* is the same on both grounds and only the ground differs.
const PENNABLE: &str = "Wild Boar";

/// **Enough hands that the CARRY is what binds a sledless crew on both grounds.** A sledless crew
/// collects `crew × 12`; at four that is `48`, just under the `50`-unit body it puts down, so the
/// haul — not the kill and not the room — is the term deciding what comes home. At two the range's
/// kill has not yet reached a whole body and both arms read zero, which would make the equality
/// below the trivial truth about two hunts that took nothing.
const PEN_AND_RANGE_CREW: u32 = 4;

/// **`husbandry.pen_is_a_larder`, stated by this fixture** — see
/// [`a_pen_is_not_carry_bound_while_a_posted_hunt_still_is`], which is the pair it decides.
const PINNED_PEN_IS_A_LARDER: bool = true;

/// **[`hunting_world_of`] with the herd FENCED before the turn runs** — the same band, the same
/// crew, the same body, the same floor; the only difference is the ground.
fn penned_world_of(crew: u32, kit: BandEquipment) -> (bevy::prelude::App, Entity) {
    let (mut app, band) = hunting_world_of(PENNABLE, WASTE_BODY_MASS, Some(crew), kit);
    // **THE ONE DIAL THIS PAIR TURNS ON, STATED RATHER THAN INHERITED.** Whether a pen carries a
    // haul bound at all is `husbandry.pen_is_a_larder`, and a fixture that reads its tuning out of
    // shipped config is one balance pass away from failing for a reason that is not about it —
    // `equipment.md` → "A FIXTURE DECLARES THE GEAR IT NEEDS" is the same rule one config over.
    {
        let mut fauna = (*app.world.resource::<core_sim::FaunaConfigHandle>().get()).clone();
        fauna.husbandry.pen_is_a_larder = PINNED_PEN_IS_A_LARDER;
        app.world
            .resource_mut::<core_sim::FaunaConfigHandle>()
            .replace(std::sync::Arc::new(fauna));
    }
    {
        let ladder = core_sim::LadderConfig::builtin();
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        let herd = registry
            .herds
            .iter_mut()
            .find(|herd| herd.id == HERD_ID)
            .expect("the fixture herd is in the registry");
        let anchor = herd.current_pos;
        assert!(
            herd.corral_at(anchor, &ladder),
            "fixture: {PENNABLE} must be pennable, or there is no pen to work"
        );
    }
    (app, band)
}

/// **A PEN IS NOT COLLECTED AT A CARRY RATE AT ALL — IT IS A LARDER ON THE HOOF** (supersedes
/// issue #543's pen half; `husbandry.pen_is_a_larder`).
///
/// # ⛔ WHAT THIS SUPERSEDES, AND WHAT OF IT SURVIVES UNCHANGED
///
/// #543 read: *"No source may participate in deciding carry capacity, at any rung, on either food
/// web. What one worker can carry is a fact about the people and their gear, asked once, answered
/// from the band's kit, and completely blind to what it is standing on."* It was written against a
/// real defect — a second stat, `EquipmentStat::PenCarry`, gave a pen its own rate, so a drag-harness
/// crew collected the bare number at a pen where handling gear collected the sledded one.
///
/// **That sentence is still true and is still asserted here, verbatim, at the bottom of this test.**
/// A keeper's *published* carry is the sled's own tier and a sledless keeper's is the baseline: there
/// is no pen rate, and no readout may name one.
///
/// **What is superseded is the consequence this test used to draw from it** — that a pen and a range
/// therefore *collect the same amount*. `pen_is_a_larder` removed carry as a **bound** on a pen
/// entirely, and that was a design decision rather than a regression: a carry bound says *you had to
/// take it all at once and haul it home*, and behind a fence you never do. What is not butchered this
/// turn is not wasted meat — it is next turn's stock, still breeding. So a pen has no haul ceiling and
/// **no carry waste**, and the take is decided by the herd's production and the keepers' handling
/// instead. Out on the range a **posted** party still has to carry what it kills home, so its pack
/// is the kill-stop and its porters' loads are the haul; what a porter cannot shoulder waits in the
/// load for the next one, and nothing is wasted.
///
/// The four arms now assert the *asymmetry*, which is a stronger fixture than the equality was —
/// an equality passes on a sim that collects nothing anywhere, whereas this cannot:
///
/// 1. **liveness** — all four arms brought something home;
/// 2. **the pen is blind to the sled** — sledded and sledless collect the same, and neither wastes;
/// 3. **a posted hunt is not** — sledded out-collects sledless, and neither wastes a thing;
/// 4. **#543's surviving half** — the published per-worker rate is the band's one number on both.
#[test]
fn a_pen_is_not_carry_bound_while_a_posted_hunt_still_is() {
    let (mut penned_sledded, penned_sledded_band) =
        penned_world_of(PEN_AND_RANGE_CREW, outfitted());
    let (mut penned_sledless, penned_sledless_band) =
        penned_world_of(PEN_AND_RANGE_CREW, dry_sled());
    let (mut wild_sledded, wild_sledded_band) = posted_hunting_world_of(
        PENNABLE,
        WASTE_BODY_MASS,
        Some(PEN_AND_RANGE_CREW),
        outfitted(),
    );
    let (mut wild_sledless, wild_sledless_band) = posted_hunting_world_of(
        PENNABLE,
        WASTE_BODY_MASS,
        Some(PEN_AND_RANGE_CREW),
        dry_sled(),
    );

    run_turn(&mut penned_sledded);
    run_turn(&mut penned_sledless);
    // A posted party's food lands over its walk, so the wild arms are summed over the run.
    let wild_sledded_income = income_over(&mut wild_sledded, wild_sledded_band, RUN_TURNS);
    let wild_sledless_income = income_over(&mut wild_sledless, wild_sledless_band, RUN_TURNS);

    let penned_sledded_row = exported(&penned_sledded, penned_sledded_band);
    let penned_sledless_row = exported(&penned_sledless, penned_sledless_band);

    // 1. LIVENESS, first: four hunts that all took nothing agree perfectly and prove nothing.
    for (label, income) in [
        ("penned, sledded", penned_sledded_row.food_income),
        ("penned, sledless", penned_sledless_row.food_income),
        ("wild, sledded", wild_sledded_income),
        ("wild, sledless", wild_sledless_income),
    ] {
        assert!(
            income > 0.0,
            "the {label} arm brought nothing home, so every comparison below is vacuous"
        );
    }

    // 2. **THE PEN IS BLIND TO THE SLED**, because carry is not a term of its take.
    assert!(
        (penned_sledded_row.food_income - penned_sledless_row.food_income).abs() < EPSILON,
        "a pen is a larder: what the keepers can carry decides nothing, so a sledded crew and a \
         sledless one must collect the SAME — sledded={} sledless={}",
        penned_sledded_row.food_income,
        penned_sledless_row.food_income
    );
    for (label, app, band) in [
        ("sledded", &penned_sledded, penned_sledded_band),
        ("sledless", &penned_sledless, penned_sledless_band),
    ] {
        assert_eq!(
            exported_waste(app, band),
            0.0,
            "…and neither wastes a thing at a pen ({label}): meat a keeper does not carry out is \
             not spoiled, it is an animal still standing in the pen"
        );
    }

    // 3. **THE RANGE STILL IS CARRY-BOUND**, which is what keeps the claim above about the FENCE
    //    rather than about a carry model that has stopped working anywhere.
    assert!(
        wild_sledded_income > wild_sledless_income,
        "out on the range a posted party's porters haul what it kills, so a sledded crew must \
         out-collect a sledless one: {wild_sledded_income} vs {wild_sledless_income}"
    );
    assert_eq!(
        exported_waste(&wild_sledless, wild_sledless_band),
        0.0,
        "…and it wastes nothing: the load a porter cannot seat waits for the next one"
    );

    // 4. **#543'S SURVIVING HALF, UNCHANGED**: the published rate is the band's one number. No
    //    source participates in deciding carry capacity — a pen simply does not *apply* it.
    let equipment = equipment();
    assert_eq!(
        penned_sledded_row.hunt_carry_per_worker_biomass,
        equipped_carry(&equipment, SLED),
        "a keeper's published carry is the sled's own tier — there is no pen field beside it"
    );
    assert_eq!(
        penned_sledless_row.hunt_carry_per_worker_biomass,
        bare_haul(),
        "…and a sledless keeper's is the no-equipment baseline, exactly as a sledless stalker's is"
    );
}
