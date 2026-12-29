//! **A BUILD SAYS WHERE IT IS TAKING THE LAND, NOT ONLY THAT IT IS MOVING.**
//!
//! A take is held above `floor_fraction × K`, and a rung **raises `K`** — the plant web through
//! `cultivation.field_capacity_gain`, the animal web through the per-species `pastoral_density` /
//! `pen_density`, all of them interpolated on the source's ladder position. So while a build runs the
//! escapement floor climbs every turn underneath the player and their take falls. With only the live
//! `carryingCapacity` on the wire the client can mark that the floor is *moving* and nothing more, so
//! a reduced take reads as the source being poor rather than as the player's own investment arriving.
//!
//! `buildDestinationCapacity` is where it is going: **the capacity the source will have at the rung
//! its build is heading for**. Not next turn's — next turn's position depends on work nobody has
//! banked yet — but the destination's, which is exact, because the queue entry already names the rung
//! its climb ends on.
//!
//! # WHAT THESE TESTS PIN
//!
//! 1. **The advertised destination is the delivered capacity**, on both webs, driven through a **real
//!    build** run to its destination rather than by calling the formula twice. That is what makes the
//!    field a promise instead of an estimate.
//! 2. **A source with no build in flight publishes the does-not-apply reading**, and it is
//!    distinguishable from a real capacity of zero — asserted against a source that has a build *and*
//!    a genuinely zero destination capacity, in the same test, so the two readings are compared
//!    rather than merely described.
//! 3. **The advertised figure is strictly above the live one while a capacity-raising build runs** —
//!    with the rung's own gain asserted as a **precondition**, because a `Cultivate` raises no `K`
//!    and a fixture built on one would compare two equal numbers and pass with the field wired to
//!    anything at all.
//! 4. **A `Corral` quotes the fenced land, not the roam range with a density on it** — the one leg
//!    on which the advertised figure sits *below* the live one, and the arm that pins the footprint
//!    half of the reading.
//!
//! **Read off the ENCODED buffer**, the discipline `build_turns_on_the_wire.rs` follows: a field can
//! be right in the capture and wrong in the envelope, and the schema/codec path is what a client
//! actually sees.
//!
//! **The land is held still in both build fixtures, deliberately.** The destination figure is struck
//! over the land as it stands *today*, exactly as the live capacity is — the rung moves, the land does
//! not — so a fixture whose ground drifted underneath it would be measuring the weather rather than
//! the promise. Each fixture therefore pins the thing its web's capacity is summed from (a tile's own
//! terrain is already fixed; a herd's range is held at full graze and the herd is held on one hex).

mod pen_materials_support;

use bevy::app::App;
use bevy::math::UVec2;
use core_sim::shipped;

use core_sim::{
    build_test_app, recapture_snapshot_in_place, run_turn, scalar_from_f32, scalar_one,
    scalar_zero, FactionId, FaunaConfigHandle, ForageRegistry, GenerationId, GrazeRegistry,
    HerdRegistry, LaborAllocation, LaborAssignment, LaborTarget, LadderConfigHandle, LocalStore,
    MoraleCause, PopulationCohort, ResidentBand, RungId, SnapshotHistory, SourcePriority,
    StartingUnit, TakeSelection, TileRegistry, VerbId, DEFAULT_ESCAPEMENT_FLOOR,
};
use sim_schema::NO_BUILD_DESTINATION_CAPACITY;

/// f32 slack for two readings that are the **same expression** evaluated twice — they differ only by
/// the order the multiplications landed in, never by a term.
const SAME_NUMBER: f32 = 1e-3;

/// **Stock well above the escapement floor**, so the crew is genuinely working the source and the
/// rung's own gate is about the staffing rather than about an empty patch.
const STOCKED_STANDING_CROP: f32 = 0.8;

/// A build pool that lays the plant rung's work units over a **handful** of turns — these tests are
/// about the number a build advertises, not about its pace, but the advertised figure has to be read
/// on more than one frame for its *stability* to be asserted at all.
///
/// **It came down from 30 when a Sow started being priced by what it replaces**
/// (`docs/plan_standing_upkeep.md` §4.15): the fixture commits the patch to the tile's *dominant*
/// legal crop, which weeds to a share high enough to put the job on its cost floor — and 30 hands
/// laid the whole of that in one turn, leaving the loop with no queued frame to read.
const A_LARGE_BUILD_POOL: u32 = 8;

/// One gatherer beside the build, so the patch is a worked source.
const A_GATHERER: u32 = 1;

/// **Food enough that nobody in the fixture band goes hungry** — the fixtures run longer than a
/// starting larder lasts, and a famine would trim the very crews under measurement.
const A_FULL_LARDER: f32 = 10_000.0;

/// **A band with room for every crew it staffs**, restated each turn for the same reason.
const A_BAND_THAT_AFFORDS_ITS_CREWS: u32 = 40;

/// **A crew that will not finish a plant rung in one turn** — the arm that reads a *standing* entry
/// needs the entry to still be standing when the row is captured.
const A_SLOW_BUILD_POOL: u32 = 2;

/// **A build crew that takes several turns over the animal rung**, so the advertised figure is read
/// on more than one frame and its *stability* is actually asserted. A pool that landed a `Tame` in
/// one turn would leave that assertion dead.
const A_STEADY_BUILD_POOL: u32 = 8;

/// The turns a fixture waits for its build to land before calling it stuck. Generous: the point of
/// the bound is to fail with a message rather than to hang.
const BUILD_HORIZON: u32 = 60;

// ---------------------------------------------------------------------------------------------
// The plant web
// ---------------------------------------------------------------------------------------------

/// **A watered gathering site whose basket can climb to `plant:farm`** — every conjunct of the Sow
/// gate but the staffing, so a refusal cannot be mistaken for the number under test. The same scan
/// `build_turns_on_the_wire.rs` runs, in a totally-ordered `(y, x)` pass rather than map iteration
/// order.
fn a_sowable_site(app: &mut App) -> UVec2 {
    let labor = app.world.resource::<core_sim::LaborConfigHandle>().get();
    let flora = app.world.resource::<core_sim::FloraConfigHandle>().get();
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let config = app.world.resource::<core_sim::SimulationConfig>();
    let map_seed = config.map_seed;
    let wrap = config.map_topology.wrap_horizontal;
    let (width, height) = {
        let registry = app.world.resource::<TileRegistry>();
        (registry.width, registry.height)
    };
    let tiles: std::collections::HashMap<UVec2, core_sim::Tile> = {
        let mut query = app.world.query::<&core_sim::Tile>();
        query
            .iter(&app.world)
            .map(|tile| (tile.position, tile.clone()))
            .collect()
    };
    for y in 0..height {
        for x in 0..width {
            let coord = UVec2::new(x, y);
            let Some(ground) = tiles.get(&coord) else {
                continue;
            };
            if app
                .world
                .resource::<ForageRegistry>()
                .patch(coord)
                .is_none()
            {
                continue;
            }
            let fresh_water =
                core_sim::tile_is_fresh_watered(ground, width, height, wrap, |neighbor| {
                    tiles.get(&neighbor).map(|tile| tile.terrain_tags)
                });
            let refusal = core_sim::rung_site_refusal(
                ladder.rung(shipped::plant_farm()),
                ground,
                &labor.forage,
                app.world
                    .resource::<core_sim::FoodSiteRegistry>()
                    .is_site(coord),
                fresh_water,
                core_sim::NO_DEPOSIT_FLOOR,
                core_sim::NO_BELIEF,
                &|_| false,
            );
            if refusal.is_some() {
                continue;
            }
            let composition =
                core_sim::tile_flora_composition(&flora, &labor.forage, ground, map_seed);
            if core_sim::default_species_for_rung(
                &composition,
                &flora,
                shipped::ladder(),
                shipped::plant_farm(),
            )
            .is_some()
            {
                return coord;
            }
        }
    }
    panic!("the shipped map must carry sowable ground — rung 3 is unreachable without it");
}

/// A headless world whose `source` tile carries a **tended** patch with a staffed `Sow` queued on it:
/// the position is seated at the Field rung's own base, so the whole of
/// `cultivation.field_capacity_gain` is still ahead of it and the advertised figure has somewhere to
/// travel from.
fn world_with_a_sow_in_flight() -> (App, UVec2) {
    // At the **foot of the Field rung** — the Cultivate leg is paid, so the entry's remaining climb
    // is exactly the one rung that raises `K`, and the whole gain is still ahead of it.
    let seat = |ladder: &core_sim::LadderConfig| {
        core_sim::plant_rung_span(shipped::plant_farm(), ladder).0
    };
    world_with_a_plant_build(
        shipped::sow(),
        shipped::plant_farm(),
        A_LARGE_BUILD_POOL,
        &seat,
    )
}

/// [`world_with_a_sow_in_flight`]'s rung-2 twin: the same ground, a meter **half-way up the tended
/// rung**, and a `Cultivate` in the queue — a destination the patch has not arrived at, so the entry
/// stands and the row quotes it.
fn world_with_a_cultivate_in_flight() -> (App, UVec2) {
    let seat = |ladder: &core_sim::LadderConfig| {
        let (base, width) = core_sim::plant_rung_span(shipped::plant_tended(), ladder);
        base + width * HALF_BUILT
    };
    // **A crew small enough that the rung does NOT land in the fixture's one turn** — the entry
    // has to still be standing when the row is read, or the arm measures the unqueued case.
    world_with_a_plant_build(
        shipped::cultivate(),
        shipped::plant_tended(),
        A_SLOW_BUILD_POOL,
        &seat,
    )
}

/// **Half-way up the rung under measurement** — genuinely mid-build, so the entry is a running climb
/// rather than a projection.
const HALF_BUILT: f32 = 0.5;

/// The shared plant fixture: a staffed build on sowable ground, seated wherever `seat` says and
/// committed to a crop that can climb `crop_rung`.
fn world_with_a_plant_build(
    declared: VerbId,
    crop_rung: RungId,
    builders: u32,
    seat: &dyn Fn(&core_sim::LadderConfig) -> f32,
) -> (App, UVec2) {
    let mut app = build_test_app();
    app.update();
    let source = a_sowable_site(&mut app);
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(source.x, source.y)
        .expect("the fixture tile resolves");
    for knowledge in [
        core_sim::CULTIVATION_DISCOVERY_ID,
        core_sim::SEED_SELECTION_DISCOVERY_ID,
    ] {
        app.world
            .resource_mut::<core_sim::DiscoveryProgressLedger>()
            .add_progress(FactionId(0), knowledge, scalar_one());
    }
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let position = seat(&ladder);
    let crop = {
        let labor = app.world.resource::<core_sim::LaborConfigHandle>().get();
        let flora = app.world.resource::<core_sim::FloraConfigHandle>().get();
        let map_seed = app.world.resource::<core_sim::SimulationConfig>().map_seed;
        let mut query = app.world.query::<&core_sim::Tile>();
        let ground = query
            .iter(&app.world)
            .find(|tile| tile.position == source)
            .expect("the source tile exists")
            .clone();
        let composition =
            core_sim::tile_flora_composition(&flora, &labor.forage, &ground, map_seed);
        core_sim::default_species_for_rung(&composition, &flora, shipped::ladder(), crop_rung)
            .expect("the site was chosen for having one")
    };
    {
        let mut registry = app.world.resource_mut::<ForageRegistry>();
        let patch = registry
            .patch_mut(source)
            .expect("the site carries a patch");
        patch.set_ladder_position(position, &core_sim::LadderConfig::builtin());
        patch.owner = Some(FactionId(0));
        patch.biomass = patch.carrying_capacity * STOCKED_STANDING_CROP;
        patch.species = Some(crop);
    }
    spawn_the_farming_band(&mut app, tile, source, A_GATHERER, builders, declared);
    (app, source)
}

/// A resident band gathering `source`, holding it, and standing a `builders` pool on a queued `Sow`.
fn spawn_the_farming_band(
    app: &mut App,
    tile: bevy::prelude::Entity,
    source: UVec2,
    gatherers: u32,
    builders: u32,
    declared: VerbId,
) {
    // **The keeping is staffed generously**, because an unkept plant meter *rots* — this fixture is
    // about where the build is going, not about whether it survives neglect.
    let keepers = 8;
    // **A FED BAND**: the staffing feeds a band that would miss a meal before it builds
    // (`labor_config.food_first_window_turns`), which is not what this fixture measures.
    let mut stores = LocalStore::new();
    stores.reset_food("dry", scalar_from_f32(A_FULL_LARDER));
    app.world.spawn((
        PopulationCohort {
            home: tile,
            current_tile: tile,
            size: 60,
            children: scalar_zero(),
            working: scalar_from_f32((gatherers + builders + keepers) as f32),
            elders: scalar_zero(),
            stores,
            morale: scalar_one(),
            last_food_consumption: 0.0,
            last_food_need: 0.0,
            fed_party_workers: Default::default(),
            last_food_spoiled: 0.0,
            last_food_into_store: 0.0,
            last_food_miscounted: 0.0,
            last_food_from_store: 0.0,
            last_food_kept: 0.0,
            last_turn_food_transfers: Default::default(),
            last_turn_fodder_transfers: Default::default(),
            last_turn_transfer_crossings: Vec::new(),
            last_morale_delta: scalar_zero(),
            last_morale_cause: MoraleCause::None,
            last_morale_contributions: Default::default(),
            last_fertility_factors: Default::default(),
            last_breeding: Default::default(),
            discontent_fraction: scalar_zero(),
            grievance: scalar_zero(),
            last_emigrated: 0,
            last_immigrated: 0,
            age_turns: 0,
            generation: 0 as GenerationId,
            faction: FactionId(0),
            knowledge: Vec::new(),
            founding_lines: core_sim::FoundingLines::founded(
                core_sim::BandId(0),
                core_sim::MIN_BAND_LINES,
            ),
            belief_anchor: None,
            last_belief_relay_hops: 0,
            predators_kept_off: 0,
            last_cohesion: Default::default(),
            pending_war_shock: Default::default(),
            last_camp_battle: None,
            wounds: Default::default(),
            last_leadership: Default::default(),
        },
        StartingUnit {
            kind: "BandForager".to_string(),
            tags: Vec::new(),
        },
        ResidentBand,
        core_sim::BandId(BUILDER_BAND_ID),
        LaborAllocation {
            assignments: vec![LaborAssignment {
                party: None,
                muster_crew: 0,
                planned_crew: 0,
                scouting_range: 0,
                scouting_reach: 0,
                for_tribe: None,
                scouting_stretch: 1.0,
                max_workers: Some(gatherers + keepers),
                staffing: Default::default(),
                target: LaborTarget::Forage {
                    tile: source,
                    floor: DEFAULT_ESCAPEMENT_FLOOR,
                    species: None,
                    take_species: TakeSelection::EVERYTHING,
                },
                workers: gatherers + keepers,
                kit: None,
                priority: SourcePriority::default(),
            }],
            builds: vec![core_sim::BuildDeclaration {
                source: core_sim::BuildSource::Patch(source),
                declared: core_sim::BuildJob::Climb(core_sim::shipped::rung_of_verb(declared)),
            }],
            ..Default::default()
        },
    ));
}

/// **One field of a patch's row, read out of the ENCODED buffer** — the artifact a client parses.
fn published_patch_field<T>(
    app: &App,
    source: UVec2,
    read: impl Fn(&shadow_scale_flatbuffers::generated::shadow_scale::sim::ForagePatchState<'_>) -> T,
) -> T {
    use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope =
        fb::root_as_envelope(bytes.as_ref()).expect("the snapshot encodes to a valid envelope");
    let row = envelope
        .payload_as_snapshot()
        .expect("the envelope carries a snapshot")
        .subsistence()
        .and_then(|section| section.foragePatches())
        .expect("the subsistence section carries the patch list")
        .iter()
        .find(|patch| patch.x() == source.x && patch.y() == source.y)
        .expect("the fixture patch is on the wire");
    read(&row)
}

/// The pair this file is about, off one encoded patch row: `(live, destination)`.
fn published_patch_capacities(app: &App, source: UVec2) -> (f32, f32) {
    published_patch_field(app, source, |patch| {
        (patch.carryingCapacity(), patch.buildDestinationCapacity())
    })
}

fn patch_live_capacity(app: &App, source: UVec2) -> f32 {
    app.world
        .resource::<ForageRegistry>()
        .patch(source)
        .expect("the fixture patch survives")
        .carrying_capacity
}

/// ⛔ **THE FIELD A SOW ADVERTISES IS THE FIELD THE SOW DELIVERS.**
///
/// A real `Sow` is run to its destination and the capacity the patch then carries is compared against
/// the number that was being advertised while it built. Two derived numbers agreeing proves nothing
/// on its own — this arc has already shipped an equality that passed under sabotage because both
/// sides were zero — so the delivered capacity is also required to be **strictly above** the one the
/// patch started with, and the advertised figure to have stood **strictly above the live one** for
/// the whole climb.
///
/// The precondition is stated first and by name: only rung 3 raises `K` on this web, so a fixture
/// built on a `Cultivate` would compare a number with itself.
#[test]
fn a_sown_field_delivers_the_capacity_its_build_advertised() {
    let (mut app, source) = world_with_a_sow_in_flight();
    let gain = app
        .world
        .resource::<core_sim::LaborConfigHandle>()
        .get()
        .forage
        .cultivation
        .field_capacity_gain;
    assert!(
        gain > 1.0,
        "PRECONDITION: rung 3 must actually raise `K` ({gain}), or this test compares a number \
         with itself and passes with the field wired to anything"
    );

    let capacity_before = patch_live_capacity(&app, source);
    let mut advertised: Option<f32> = None;
    let mut turns = 0;
    // **Read the frame, THEN advance.** The entry retires on the turn its climb arrives, so a loop
    // that advanced first would only ever see the row after the destination had gone.
    loop {
        let (live, destination) = published_patch_capacities(&app, source);
        if destination != NO_BUILD_DESTINATION_CAPACITY {
            assert!(
                destination > live,
                "while a capacity-raising build runs the destination must stand ABOVE the live \
                 capacity — got destination {destination} against live {live} on turn {turns}"
            );
            if let Some(previous) = advertised {
                assert!(
                    (previous - destination).abs() < SAME_NUMBER,
                    "the destination is the DESTINATION's capacity, not next turn's: it moved \
                     from {previous} to {destination} on ground that did not move"
                );
            }
            advertised = Some(destination);
        }
        if app
            .world
            .resource::<ForageRegistry>()
            .patch(source)
            .expect("the fixture patch survives")
            .is_field()
        {
            break;
        }
        assert!(
            turns < BUILD_HORIZON,
            "fixture: the staffed Sow must land inside {BUILD_HORIZON} turns"
        );
        run_turn(&mut app);
        recapture_snapshot_in_place(&mut app.world);
        turns += 1;
    }

    let advertised = advertised.expect("the build was queued for at least one published frame");
    assert!(
        turns > 1,
        "fixture: the climb must span several turns, or the stability assertion above never runs"
    );
    // One more turn, because the rung lands in the Population stage and the capacity it buys is
    // written by the next Logistics pass.
    run_turn(&mut app);
    let delivered = patch_live_capacity(&app, source);
    assert!(
        delivered > capacity_before + SAME_NUMBER,
        "LIVENESS: the Field must actually have raised the patch's capacity — {capacity_before} \
         to {delivered}"
    );
    assert!(
        (delivered - advertised).abs() < SAME_NUMBER,
        "the capacity advertised while the Sow ran ({advertised}) must be the capacity the Field \
         delivers ({delivered})"
    );
}

/// **A `Cultivate` DESTINATION QUOTES THE CAPACITY THE PATCH ALREADY HAS — and that is the honest
/// answer, not a stale one.**
///
/// Rung 2 buys the ground a faster curve, not a denser one, so its destination capacity is the live
/// one. It is asserted because it is the arm that pins the reading to the **destination rung** rather
/// than to the top of the branch: a quote that reached for `plant:farm` whatever the entry named
/// would publish `field_capacity_gain ×` here and be wrong by the whole gain.
/// The durable id the fixture's building band carries, so the wire's `builderBand` has one to name.
const BUILDER_BAND_ID: u64 = 777;

/// **A foreign build is named by BAND**: one Cultivate turn up, the patch's row carries the band whose
/// work advanced the meter, beside its owner; a patch nobody has touched carries none.
#[test]
fn a_patch_one_cultivate_turn_up_names_the_band_building_it() {
    let (mut app, source) = world_with_a_cultivate_in_flight();
    recapture_snapshot_in_place(&mut app.world);
    assert_eq!(
        published_patch_field(&app, source, |patch| patch.builderBand()),
        0,
        "an untouched patch names no builder"
    );
    run_turn(&mut app);
    recapture_snapshot_in_place(&mut app.world);
    assert!(
        published_patch_field(&app, source, |patch| patch.hasOwner()),
        "fixture: the Cultivate turn took ownership"
    );
    assert_eq!(
        published_patch_field(&app, source, |patch| patch.builderBand()),
        BUILDER_BAND_ID
    );
}

/// **A herd one Tame turn up names the band taming it**, beside its owner.
#[test]
fn a_herd_one_tame_turn_up_names_the_band_taming_it() {
    let (mut app, id) = world_with_a_tame_in_flight();
    assert!(
        app.world
            .resource::<HerdRegistry>()
            .find(&id)
            .expect("the herd")
            .builder_band
            .is_none(),
        "an untouched herd names no builder"
    );
    refill_the_range(&mut app);
    seat_the_keeping(&mut app, &id);
    keep_the_band_alive(&mut app);
    run_turn(&mut app);
    recapture_snapshot_in_place(&mut app.world);
    assert!(
        published_herd_field(&app, &id, |herd| herd.hasOwner()),
        "fixture: the Tame turn took ownership"
    );
    assert_eq!(
        published_herd_field(&app, &id, |herd| herd.builderBand()),
        BUILDER_BAND_ID
    );
}

#[test]
fn a_cultivate_destination_quotes_the_capacity_rung_two_actually_buys() {
    let (mut app, source) = world_with_a_cultivate_in_flight();
    run_turn(&mut app);
    recapture_snapshot_in_place(&mut app.world);

    let rung = published_patch_field(&app, source, |patch| {
        patch.buildDestinationRung().unwrap_or_default().to_string()
    });
    assert_eq!(
        rung,
        shipped::plant_tended().wire_key(),
        "fixture: the entry must be aimed at the tended rung"
    );
    let (live, destination) = published_patch_capacities(&app, source);
    assert!(
        (destination - live).abs() < SAME_NUMBER,
        "a Cultivate raises no `K`, so its destination capacity is the live one — got \
         {destination} against {live}"
    );
    assert_ne!(
        destination, NO_BUILD_DESTINATION_CAPACITY,
        "an equal reading is still a REAL reading: a queued source must never publish the \
         no-destination sentinel"
    );
}

/// ⛔ **A PATCH NOBODY HAS QUEUED PUBLISHES "NO DESTINATION", NOT A CAPACITY.**
///
/// The sentinel has to live outside the range a real answer lives in, because **zero is a real
/// capacity** — barren ground, an overgrazed range, a rock pen — and a `0` here would tell the player
/// that building the thing would leave them with nothing.
#[test]
fn an_unqueued_patch_publishes_no_destination_rather_than_a_capacity() {
    let (mut app, source) = world_with_a_sow_in_flight();
    // A patch on the same map that no band has queued anything on.
    let idle = app
        .world
        .resource::<ForageRegistry>()
        .patches
        .keys()
        .copied()
        .find(|tile| *tile != source)
        .expect("the map carries more than one patch");
    run_turn(&mut app);
    recapture_snapshot_in_place(&mut app.world);

    let (live, destination) = published_patch_capacities(&app, idle);
    assert_eq!(
        destination, NO_BUILD_DESTINATION_CAPACITY,
        "an unqueued patch has no destination to quote"
    );
    assert!(
        destination < 0.0 && live >= 0.0,
        "the no-destination reading must sit OUTSIDE the range a capacity lives in — sentinel \
         {destination} against a real capacity {live}"
    );
    assert!(
        published_patch_field(&app, idle, |patch| patch
            .buildDestinationRung()
            .unwrap_or_default()
            .is_empty()),
        "fixture: the idle patch must genuinely be in nobody's queue"
    );
}

// ---------------------------------------------------------------------------------------------
// The animal web
// ---------------------------------------------------------------------------------------------

/// **The species the herd fixture is reshaped into** — a roster row that will actually tame and that
/// declares a `pastoral_density` above 1, which is the whole quantity under test. The same row
/// `neglect_countdown_on_the_wire.rs` pins.
const PASTORAL_SPECIES: &str = "Wild Boar";

/// A headless world whose one game herd is a [`PASTORAL_SPECIES`] flock with a staffed `Tame` queued
/// on it, standing still on a range held at full graze.
fn world_with_a_tame_in_flight() -> (App, String) {
    world_with_an_animal_build(shipped::tame(), ALREADY_TAMED_NO)
}

/// [`world_with_a_tame_in_flight`]'s rung-3 twin: the same flock, **already tamed**, knowing Penning,
/// with a `Corral` in the queue.
fn world_with_a_corral_in_flight() -> (App, String) {
    world_with_an_animal_build(shipped::corral(), ALREADY_TAMED_YES)
}

/// Whether the fixture hands the band a herd it has already tamed — rung 3's precondition, and the
/// flag is named rather than a bare bool at the call sites.
const ALREADY_TAMED_YES: bool = true;
const ALREADY_TAMED_NO: bool = false;

/// The shared animal fixture.
fn world_with_an_animal_build(declared: VerbId, already_tamed: bool) -> (App, String) {
    let mut app = build_test_app();
    app.update();

    let id = {
        let registry = app.world.resource::<HerdRegistry>();
        registry
            .herds
            .iter()
            .find(|herd| herd.id.starts_with("game_"))
            .map(|herd| herd.id.clone())
            .expect("the map seeded short-range game")
    };
    let (body_mass, ceiling, taming_cost) = {
        let fauna = app.world.resource::<FaunaConfigHandle>().get();
        let species = fauna
            .species_by_display(PASTORAL_SPECIES)
            .expect("the shipped roster carries the fixture species");
        (
            species.body_mass,
            species.husbandry_ceiling,
            fauna.taming_cost_multiplier_for(PASTORAL_SPECIES),
        )
    };
    app.world
        .resource_mut::<core_sim::DiscoveryProgressLedger>()
        .add_progress(FactionId(0), core_sim::HERDING_DISCOVERY_ID, scalar_one());

    let pos = {
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        let herd = registry
            .herds
            .iter_mut()
            .find(|herd| herd.id == id)
            .expect("the herd the id came from");
        herd.species = PASTORAL_SPECIES.to_string();
        herd.body_mass = body_mass;
        herd.husbandry_ceiling = ceiling;
        herd.taming_cost_multiplier = taming_cost;
        herd.biomass = herd.carrying_capacity;
        // **HELD ON ONE HEX** — a single-anchor route is the roam's own "stays put" case
        // (`advance_herd_roam`), so the range the capacity is summed over is the same range every
        // turn. A herd that wandered would change the land under both readings and the equality
        // would be measuring the walk.
        herd.route = vec![herd.current_pos];
        herd.step_index = 0;
        herd.current_pos
    };
    if already_tamed {
        app.world
            .resource_mut::<core_sim::DiscoveryProgressLedger>()
            .add_progress(FactionId(0), core_sim::PENNING_DISCOVERY_ID, scalar_one());
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        let herd = registry
            .herds
            .iter_mut()
            .find(|herd| herd.id == id)
            .expect("the fixture herd survives");
        assert!(
            herd.tame_outright(FactionId(0), &core_sim::LadderConfig::builtin()),
            "fixture: the species must actually tame, or the Corral's rung-below gate refuses"
        );
    }
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(pos.x, pos.y)
        .expect("the herd's tile resolves");
    spawn_the_herding_band(&mut app, tile, &id, declared);
    (app, id)
}

/// A resident band hunting the herd (so the source is worked), keeping it, and standing a `builders`
/// pool on a queued `Tame`. Camped **on the herd's own tile**, so the drift a tamed herd gets is a
/// step it has already taken.
fn spawn_the_herding_band(
    app: &mut App,
    tile: bevy::prelude::Entity,
    herd_id: &str,
    declared: VerbId,
) {
    let hunters = 2;
    let keepers = 12;
    app.world.spawn((
        PopulationCohort {
            home: tile,
            current_tile: tile,
            size: 80,
            children: scalar_zero(),
            working: scalar_from_f32((hunters + A_STEADY_BUILD_POOL + keepers) as f32),
            elders: scalar_zero(),
            stores: pen_materials_support::stocked_with_pen_materials(),
            morale: scalar_one(),
            last_food_consumption: 0.0,
            last_food_need: 0.0,
            fed_party_workers: Default::default(),
            last_food_spoiled: 0.0,
            last_food_into_store: 0.0,
            last_food_miscounted: 0.0,
            last_food_from_store: 0.0,
            last_food_kept: 0.0,
            last_turn_food_transfers: Default::default(),
            last_turn_fodder_transfers: Default::default(),
            last_turn_transfer_crossings: Vec::new(),
            last_morale_delta: scalar_zero(),
            last_morale_cause: MoraleCause::None,
            last_morale_contributions: Default::default(),
            last_fertility_factors: Default::default(),
            last_breeding: Default::default(),
            discontent_fraction: scalar_zero(),
            grievance: scalar_zero(),
            last_emigrated: 0,
            last_immigrated: 0,
            age_turns: 0,
            generation: 0 as GenerationId,
            faction: FactionId(0),
            knowledge: Vec::new(),
            founding_lines: core_sim::FoundingLines::founded(
                core_sim::BandId(0),
                core_sim::MIN_BAND_LINES,
            ),
            belief_anchor: None,
            last_belief_relay_hops: 0,
            predators_kept_off: 0,
            last_cohesion: Default::default(),
            pending_war_shock: Default::default(),
            last_camp_battle: None,
            wounds: Default::default(),
            last_leadership: Default::default(),
        },
        StartingUnit {
            kind: "BandHunter".to_string(),
            tags: Vec::new(),
        },
        ResidentBand,
        core_sim::BandId(BUILDER_BAND_ID),
        LaborAllocation {
            assignments: vec![LaborAssignment {
                party: None,
                muster_crew: 0,
                planned_crew: 0,
                scouting_range: 0,
                scouting_reach: 0,
                for_tribe: None,
                scouting_stretch: 1.0,
                max_workers: Some(hunters + keepers),
                staffing: Default::default(),
                // **The food-peak floor, not the shipped default** — a `Tame` needs stock
                // standing *above* the hunters' floor to accrue (`crew_is_working_the_source`),
                // and the default floor sits high enough on this flock that the hunt holds it
                // flat against the line and the build stalls forever. Every husbandry fixture in
                // the suite hunts at the peak for the same reason.
                target: LaborTarget::Hunt {
                    fauna_id: herd_id.to_string(),
                    floor: core_sim::MSY_BIOMASS_FRACTION,
                    move_with_herd: false,
                    leave_kill: false,
                },
                workers: hunters + keepers,
                kit: None,
                priority: SourcePriority::default(),
            }],
            builds: vec![core_sim::BuildDeclaration {
                source: core_sim::BuildSource::Herd(herd_id.to_string()),
                declared: core_sim::BuildJob::Climb(core_sim::shipped::rung_of_verb(declared)),
            }],
            ..Default::default()
        },
    ));
}

/// **Keep the fixture band fed and staffed.** A build long enough to *be* a climb outlives the
/// larder the band spawned with: unfed, it loses people every turn, `LaborAllocation::normalize`
/// trims the tail — the keeping role first, then the builders — and the fixture ends up measuring a
/// famine. Neither the food economy nor the trim is what this file is about, so the band is topped up
/// each turn and its crews restated.
fn keep_the_band_alive(app: &mut App) {
    let mut query = app
        .world
        .query::<(&mut PopulationCohort, &LaborAllocation)>();
    for (mut cohort, allocation) in query.iter_mut(&mut app.world) {
        let staffed: u32 = allocation
            .assignments
            .iter()
            .map(|assignment| assignment.workers)
            .sum();
        if staffed == 0 {
            continue;
        }
        cohort
            .stores
            .reset_food("dry", scalar_from_f32(A_FULL_LARDER));
        cohort.morale = scalar_one();
        cohort.size = cohort.size.max(A_BAND_THAT_AFFORDS_ITS_CREWS);
        cohort.working = scalar_from_f32(A_BAND_THAT_AFFORDS_ITS_CREWS as f32);
    }
}

/// **Seat this herd's keeping at exactly what it owes**, the way
/// `neglect_countdown_on_the_wire.rs` does. `advance_husbandry` clears `upkeep_supplied` after
/// reading it (the Population→Logistics carry the labor arm writes across), so a herd meant to stay
/// kept has to be re-seated every turn.
///
/// **Without it this fixture measures a shed, not a promise**: an unkept flock loses animals, the
/// hunters' escapement floor closes over what is left, and the `Tame`'s own gate stalls the build at
/// the two-thirds mark — three mechanics, none of them the one under test.
fn seat_the_keeping(app: &mut App, id: &str) {
    let supplied = {
        let fauna = app.world.resource::<FaunaConfigHandle>().get();
        let ladder = app.world.resource::<LadderConfigHandle>().get();
        let registry = app.world.resource::<HerdRegistry>();
        let herd = registry.find(id).expect("the fixture herd survives");
        core_sim::herd_upkeep_demand(herd, &fauna, &ladder)
    };
    let mut registry = app.world.resource_mut::<HerdRegistry>();
    registry
        .herds
        .iter_mut()
        .find(|herd| herd.id == id)
        .expect("the fixture herd survives")
        .upkeep_supplied = supplied;
}

/// **Hold the land still.** Every graze patch is put back to its own capacity, so the sustainable flow
/// the herd's `K` is summed from is the same flow every turn. It is the animal web's equivalent of a
/// tile's terrain not moving, and without it the equality under test would be competing with the
/// pasture's own economy.
fn refill_the_range(app: &mut App) {
    let mut graze = app.world.resource_mut::<GrazeRegistry>();
    for patch in graze.patches.values_mut() {
        patch.biomass = patch.carrying_capacity;
    }
}

/// **One field of a herd's row, read out of the ENCODED buffer.**
fn published_herd_field<T>(
    app: &App,
    id: &str,
    read: impl Fn(&shadow_scale_flatbuffers::generated::shadow_scale::sim::HerdTelemetryState<'_>) -> T,
) -> T {
    use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope =
        fb::root_as_envelope(bytes.as_ref()).expect("the snapshot encodes to a valid envelope");
    let row = envelope
        .payload_as_snapshot()
        .expect("the envelope carries a snapshot")
        .subsistence()
        .and_then(|section| section.herds())
        .expect("the subsistence section carries the herd list")
        .iter()
        .find(|herd| herd.id().unwrap_or_default() == id)
        .expect("the fixture herd is on the wire");
    read(&row)
}

fn published_herd_capacities(app: &App, id: &str) -> (f32, f32) {
    published_herd_field(app, id, |herd| {
        (herd.carryingCapacity(), herd.buildDestinationCapacity())
    })
}

fn herd_live_capacity(app: &App, id: &str) -> f32 {
    app.world
        .resource::<HerdRegistry>()
        .find(id)
        .expect("the fixture herd survives")
        .carrying_capacity
}

/// ⛔ **THE PASTURE A TAME ADVERTISES IS THE PASTURE THE TAME DELIVERS.**
///
/// The animal half of the promise, run through a real `Tame` on a herd whose range is held still. The
/// same three guards: the rung's own density gain asserted as a **precondition**, the advertised
/// figure required to stand strictly above the live one for the whole climb, and the delivered
/// capacity required to have actually risen — because an equality between two derived numbers that
/// are both zero is not an equality worth having.
#[test]
fn a_tamed_herd_delivers_the_capacity_its_build_advertised() {
    let (mut app, id) = world_with_a_tame_in_flight();
    let density = app
        .world
        .resource::<FaunaConfigHandle>()
        .get()
        .pastoral_density_for(PASTORAL_SPECIES);
    assert!(
        density > 1.0,
        "PRECONDITION: the fixture species' pastoral rung must actually raise `K` ({density}), or \
         this test compares a number with itself"
    );

    refill_the_range(&mut app);
    seat_the_keeping(&mut app, &id);
    keep_the_band_alive(&mut app);
    run_turn(&mut app);
    recapture_snapshot_in_place(&mut app.world);
    let capacity_before = herd_live_capacity(&app, &id);
    let anchor = app
        .world
        .resource::<HerdRegistry>()
        .find(&id)
        .expect("the fixture herd survives")
        .position();

    let mut advertised: Option<f32> = None;
    let mut turns = 0;
    // **Read the frame, THEN advance** — see the plant twin: the entry retires on the turn it
    // arrives, so a loop that advanced first would never see the row while it still had a
    // destination.
    loop {
        assert_eq!(
            app.world
                .resource::<HerdRegistry>()
                .find(&id)
                .expect("the fixture herd survives")
                .position(),
            anchor,
            "fixture: the herd must stand still, or the land moved under both readings"
        );
        let (live, destination) = published_herd_capacities(&app, &id);
        if destination != NO_BUILD_DESTINATION_CAPACITY {
            assert!(
                destination > live,
                "while a capacity-raising build runs the destination must stand ABOVE the live \
                 capacity — got destination {destination} against live {live} on turn {turns}"
            );
            if let Some(previous) = advertised {
                assert!(
                    (previous - destination).abs() < SAME_NUMBER,
                    "the destination is the DESTINATION's capacity, not next turn's: it moved \
                     from {previous} to {destination} on a range that was held still"
                );
            }
            advertised = Some(destination);
        }
        if app
            .world
            .resource::<HerdRegistry>()
            .find(&id)
            .expect("the fixture herd survives")
            .is_domesticated()
        {
            break;
        }
        assert!(
            turns < BUILD_HORIZON,
            "fixture: the staffed Tame must land inside {BUILD_HORIZON} turns"
        );
        refill_the_range(&mut app);
        seat_the_keeping(&mut app, &id);
        keep_the_band_alive(&mut app);
        run_turn(&mut app);
        recapture_snapshot_in_place(&mut app.world);
        turns += 1;
    }

    let advertised = advertised.expect("the build was queued for at least one published frame");
    assert!(
        turns > 1,
        "fixture: the climb must span several turns, or the stability assertion above never runs"
    );
    refill_the_range(&mut app);
    seat_the_keeping(&mut app, &id);
    keep_the_band_alive(&mut app);
    run_turn(&mut app);
    let delivered = herd_live_capacity(&app, &id);
    assert!(
        delivered > capacity_before + SAME_NUMBER,
        "LIVENESS: taming must actually have raised the herd's capacity — {capacity_before} to \
         {delivered}"
    );
    assert!(
        (delivered - advertised).abs() < SAME_NUMBER,
        "the capacity advertised while the Tame ran ({advertised}) must be the capacity the \
         pastoral rung delivers ({delivered})"
    );
}

/// ⛔ **A CORRAL QUOTES THE FENCED LAND, NOT THE ROAM RANGE WITH A DENSITY ON IT.**
///
/// A pen is not the range multiplied by `pen_density` — it is a **different piece of land**: the
/// `penRadius` disk the herd is standing on, which `corral_at` anchors where the flock stands when
/// the build lands. Quoting rung 3 over the range the herd walks today would overstate it by the
/// whole ratio between the two footprints, which `pen_density` only partly gives back.
///
/// So this is the arm that pins the **footprint** half of the destination reading, and it is the one
/// case where the advertised figure sits *below* the live one — a fence is a smaller, denser place.
/// The promise is unchanged: run the real `Corral` to its destination and the pen holds what the
/// build said it would.
#[test]
fn a_penned_herd_delivers_the_capacity_its_fence_advertised() {
    let (mut app, id) = world_with_a_corral_in_flight();
    refill_the_range(&mut app);
    seat_the_keeping(&mut app, &id);
    keep_the_band_alive(&mut app);
    run_turn(&mut app);
    recapture_snapshot_in_place(&mut app.world);

    let mut advertised: Option<f32> = None;
    let mut range_capacity: Option<f32> = None;
    let mut turns = 0;
    loop {
        let (live, destination) = published_herd_capacities(&app, &id);
        if destination != NO_BUILD_DESTINATION_CAPACITY {
            assert!(
                (destination - live).abs() > SAME_NUMBER,
                "LIVENESS: the fence must actually change what the land holds — the pen quote \
                 {destination} is the roam range's own {live}, so nothing about the footprint or \
                 the density reached this number"
            );
            if let Some(previous) = advertised {
                assert!(
                    (previous - destination).abs() < SAME_NUMBER,
                    "the destination is the DESTINATION's capacity, not next turn's: it moved \
                     from {previous} to {destination} on a range that was held still"
                );
            }
            advertised = Some(destination);
            range_capacity = Some(live);
        }
        if app
            .world
            .resource::<HerdRegistry>()
            .find(&id)
            .expect("the fixture herd survives")
            .is_corralled()
        {
            break;
        }
        assert!(
            turns < BUILD_HORIZON,
            "fixture: the staffed Corral must land inside {BUILD_HORIZON} turns"
        );
        refill_the_range(&mut app);
        seat_the_keeping(&mut app, &id);
        keep_the_band_alive(&mut app);
        run_turn(&mut app);
        recapture_snapshot_in_place(&mut app.world);
        turns += 1;
    }

    let advertised = advertised.expect("the build was queued for at least one published frame");
    let range_capacity = range_capacity.expect("the same frame carried the live range capacity");
    assert!(
        turns > 1,
        "fixture: the climb must span several turns, or the stability assertion above never runs"
    );
    refill_the_range(&mut app);
    seat_the_keeping(&mut app, &id);
    keep_the_band_alive(&mut app);
    run_turn(&mut app);
    let delivered = herd_live_capacity(&app, &id);
    assert!(
        (delivered - range_capacity).abs() > SAME_NUMBER,
        "LIVENESS: penning must actually have moved the herd's capacity off the range's — \
         {range_capacity} to {delivered}"
    );
    assert!(
        (delivered - advertised).abs() < SAME_NUMBER,
        "the capacity advertised while the Corral ran ({advertised}) must be the capacity the pen \
         delivers ({delivered})"
    );
}

/// ⛔ **"NO DESTINATION" AND "A DESTINATION WORTH NOTHING" ARE TWO READINGS, AND THIS IS WHERE THEY
/// ARE COMPARED.**
///
/// The same herd is read three ways in one test: queued over a living range (a real, positive
/// capacity), queued over a range with nothing standing on it (a real capacity of **zero**, still
/// queued), and unqueued (the sentinel). Only the third is the absent reading, and a `0` sentinel
/// would collapse the middle state into it.
///
/// The barren arm is staged by emptying the graze and **re-capturing**, never by running a turn: it
/// is the published reading under test, and starving the world would be measuring the fauna
/// pipeline's response instead.
#[test]
fn a_zero_destination_capacity_is_not_the_no_destination_reading() {
    let (mut app, id) = world_with_a_tame_in_flight();
    refill_the_range(&mut app);
    seat_the_keeping(&mut app, &id);
    keep_the_band_alive(&mut app);
    run_turn(&mut app);
    recapture_snapshot_in_place(&mut app.world);

    let (_, living_range) = published_herd_capacities(&app, &id);
    assert!(
        living_range > 0.0,
        "fixture: a queued herd on a living range must quote a real, positive destination — got \
         {living_range}"
    );

    // **Nothing standing on the range** — the flow the destination is summed from is zero, so the
    // destination capacity is honestly zero while the entry is still in the queue.
    {
        let mut graze = app.world.resource_mut::<GrazeRegistry>();
        for patch in graze.patches.values_mut() {
            patch.biomass = 0.0;
        }
    }
    recapture_snapshot_in_place(&mut app.world);
    let barren = published_herd_field(&app, &id, |herd| herd.buildDestinationCapacity());
    let still_queued = published_herd_field(&app, &id, |herd| {
        herd.buildDestinationRung().unwrap_or_default().to_string()
    });
    assert!(
        !still_queued.is_empty(),
        "fixture: the barren arm must still be a queued build, or it is measuring the unqueued case"
    );
    assert_eq!(
        barren, 0.0,
        "a range with nothing on it holds nothing — the honest destination capacity is zero"
    );
    assert_ne!(
        barren, NO_BUILD_DESTINATION_CAPACITY,
        "a real capacity of zero must NOT read as the absent answer — that ambiguity is the whole \
         reason the sentinel is negative"
    );

    // **And an unqueued herd is the absent answer.** Same herd, entry withdrawn.
    {
        let mut query = app.world.query::<&mut LaborAllocation>();
        for mut allocation in query.iter_mut(&mut app.world) {
            allocation.builds.clear();
        }
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        for herd in registry.herds.iter_mut() {
            herd.build_destination = None;
        }
    }
    recapture_snapshot_in_place(&mut app.world);
    assert_eq!(
        published_herd_field(&app, &id, |herd| herd.buildDestinationCapacity()),
        NO_BUILD_DESTINATION_CAPACITY,
        "a herd in nobody's queue has no destination to quote"
    );
}

// ---------------------------------------------------------------------------------------------
// WHERE THE PEN GOES: the best-grazing tile in the keeping band's range, not where the herd stands
// ---------------------------------------------------------------------------------------------
//
// A Corral picks its site when it is queued (`fauna::choose_pen_site`, stamped as `Herd::pen_site`),
// scored through the one `K` seam over a one-tile footprint. These arms drive the real build to its
// end and read the encoded buffer, because the claims are about where a pen lands and what a client
// is told about it.

/// The graze capacity of ground nobody would pick.
const POOR_GRAZE: f32 = 20.0;
/// The best ground in the keeping band's range.
const RICH_GRAZE: f32 = 400.0;
/// The next best, for the arm that takes the best away.
const SECOND_GRAZE: f32 = 300.0;
/// Richer than all of it, but beyond the band's reach.
const OUT_OF_RANGE_GRAZE: f32 = 4_000.0;
/// How far from the herd the pasture fixture lays its poor ground, so every candidate and the
/// out-of-range tile are all inside it.
const PASTURE_RADIUS: u32 = 6;
/// Hex distance of the best tile from the band (and the herd).
const RICH_DISTANCE: u32 = 2;
/// Hex distance of the second best.
const SECOND_DISTANCE: u32 = 1;

/// The pasture laid out around a herd.
struct Pasture {
    herd_tile: UVec2,
    rich: UVec2,
    second: UVec2,
    out_of_range: UVec2,
}

fn land_tiles_around(app: &mut App, center: UVec2, radius: u32) -> Vec<UVec2> {
    let (width, height) = {
        let tiles = app.world.resource::<TileRegistry>();
        (tiles.width, tiles.height)
    };
    let wrap = app
        .world
        .resource::<core_sim::SimulationConfig>()
        .map_topology
        .wrap_horizontal;
    let mut land: Vec<UVec2> =
        core_sim::grid_utils::hex_range_tiles(center, radius, width, height, wrap)
            .into_iter()
            .filter(|position| {
                let entity = app
                    .world
                    .resource::<TileRegistry>()
                    .index(position.x, position.y);
                entity
                    .and_then(|entity| app.world.get::<core_sim::Tile>(entity))
                    .is_some_and(|tile| {
                        !tile.terrain_tags.contains(sim_runtime::TerrainTags::WATER)
                    })
            })
            .collect();
    land.sort_by_key(|tile| (tile.y, tile.x));
    land
}

fn hex_steps(app: &App, a: UVec2, b: UVec2) -> u32 {
    let width = app.world.resource::<TileRegistry>().width;
    let wrap = app
        .world
        .resource::<core_sim::SimulationConfig>()
        .map_topology
        .wrap_horizontal;
    core_sim::grid_utils::hex_distance_wrapped(a, b, width, wrap)
}

/// **Lay the pasture out around the herd**: every land tile near it poor, one tile at
/// [`RICH_DISTANCE`] rich, one at [`SECOND_DISTANCE`] second best, and one beyond the band's work
/// range richest of all. The herd's own tile stays poor.
fn lay_out_the_pasture(app: &mut App, id: &str) -> Pasture {
    let herd_tile = app
        .world
        .resource::<HerdRegistry>()
        .find(id)
        .expect("the fixture herd")
        .current_pos;
    let work_range = app
        .world
        .resource::<core_sim::LaborConfigHandle>()
        .get()
        .band_work_range;
    assert!(
        work_range >= RICH_DISTANCE && SECOND_DISTANCE < RICH_DISTANCE,
        "fixture: the rich tile must be inside the band's work range"
    );
    let around = land_tiles_around(app, herd_tile, PASTURE_RADIUS);
    let pick = |app: &App, distance: u32, not: &[UVec2]| -> UVec2 {
        around
            .iter()
            .copied()
            .find(|tile| hex_steps(app, herd_tile, *tile) == distance && !not.contains(tile))
            .unwrap_or_else(|| panic!("fixture: no land tile {distance} steps from the herd"))
    };
    let rich = pick(app, RICH_DISTANCE, &[]);
    let second = pick(app, SECOND_DISTANCE, &[rich]);
    let out_of_range = pick(app, work_range + RICH_DISTANCE, &[rich, second]);
    let mut graze = app.world.resource_mut::<GrazeRegistry>();
    for tile in &around {
        graze
            .patches
            .insert(*tile, core_sim::GrazePatch::new(*tile, POOR_GRAZE));
    }
    for (tile, capacity) in [
        (rich, RICH_GRAZE),
        (second, SECOND_GRAZE),
        (out_of_range, OUT_OF_RANGE_GRAZE),
    ] {
        graze
            .patches
            .insert(tile, core_sim::GrazePatch::new(tile, capacity));
    }
    Pasture {
        herd_tile,
        rich,
        second,
        out_of_range,
    }
}

fn corralled_at(app: &App, id: &str) -> Option<UVec2> {
    app.world
        .resource::<HerdRegistry>()
        .find(id)
        .and_then(|herd| herd.corralled_at)
}

fn published_pen_site(app: &App, id: &str) -> (i32, i32) {
    published_herd_field(app, id, |herd| (herd.penSiteX(), herd.penSiteY()))
}

/// One fixture turn with everything kept fed, so the arms measure the site and not a famine.
fn run_a_kept_turn(app: &mut App, kept: &[&str]) {
    refill_the_range(app);
    for id in kept {
        seat_the_keeping(app, id);
    }
    keep_the_band_alive(app);
    run_turn(app);
    recapture_snapshot_in_place(&mut app.world);
}

/// Run the fixture's Corral until the pen is up.
fn run_the_corral_to_completion(app: &mut App, id: &str, kept: &[&str]) {
    let mut turns = 0;
    while corralled_at(app, id).is_none() {
        run_a_kept_turn(app, kept);
        turns += 1;
        assert!(
            turns < BUILD_HORIZON,
            "fixture: the staffed Corral must land inside {BUILD_HORIZON} turns"
        );
    }
}

/// ⛔ **A NEW PEN GOES ON THE BEST-GRAZING TILE IN THE BAND'S RANGE, NOT WHERE THE HERD STANDS.**
///
/// The herd stands on poor ground with a rich tile two steps away and a richer one beyond the band's
/// reach. The pen must land on the rich in-range tile; the encoded row announces that tile while the
/// Corral runs and reads `-1` once the pen is up, and the herd's published position is the pen.
#[test]
fn a_new_pen_goes_on_the_best_grazing_tile_in_range() {
    let (mut app, id) = world_with_a_corral_in_flight();
    let pasture = lay_out_the_pasture(&mut app, &id);
    assert_ne!(
        pasture.rich, pasture.herd_tile,
        "fixture: the pen must have to move"
    );

    let mut announced: Option<(i32, i32)> = None;
    let mut turns = 0;
    while corralled_at(&app, &id).is_none() {
        run_a_kept_turn(&mut app, &[id.as_str()]);
        turns += 1;
        assert!(turns < BUILD_HORIZON, "fixture: the Corral must land");
        if corralled_at(&app, &id).is_none() {
            announced = Some(published_pen_site(&app, &id));
        }
    }

    assert_eq!(
        corralled_at(&app, &id),
        Some(pasture.rich),
        "the pen goes on the best-grazing tile within the band's work range"
    );
    assert_ne!(corralled_at(&app, &id), Some(pasture.herd_tile));
    assert_ne!(
        corralled_at(&app, &id),
        Some(pasture.out_of_range),
        "a tile beyond the band's work range is never chosen, however rich"
    );
    assert_eq!(
        announced,
        Some((pasture.rich.x as i32, pasture.rich.y as i32)),
        "LIVENESS: while the Corral ran, the encoded row announced the tile the pen will go on"
    );
    assert_eq!(
        published_pen_site(&app, &id),
        (-1, -1),
        "a pen that is up has no site left to announce"
    );
    let (x, y) = published_herd_field(&app, &id, |herd| (herd.x(), herd.y()));
    assert_eq!(
        (x, y),
        (pasture.rich.x, pasture.rich.y),
        "the penned herd's published position is the pen"
    );
}

/// ⛔ **A TILE THAT ALREADY HOLDS ANOTHER HERD'S PEN IS SKIPPED.**
///
/// The best tile is taken by a pen already standing, so the Corral takes the next best.
#[test]
fn a_tile_already_holding_a_pen_is_skipped() {
    let (mut app, id) = world_with_a_corral_in_flight();
    let pasture = lay_out_the_pasture(&mut app, &id);

    let other_id = "game_the_pen_already_there".to_string();
    {
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        let mut other = registry.find(&id).expect("the fixture herd").clone();
        other.id = other_id.clone();
        other.label = other_id.clone();
        other.route = vec![pasture.rich];
        other.current_pos = pasture.rich;
        assert!(other.corral_at(pasture.rich, &core_sim::LadderConfig::builtin()));
        registry.herds.push(other);
    }

    run_the_corral_to_completion(&mut app, &id, &[id.as_str(), other_id.as_str()]);
    assert_eq!(
        corralled_at(&app, &other_id),
        Some(pasture.rich),
        "fixture: the first pen is still standing"
    );
    assert_eq!(
        corralled_at(&app, &id),
        Some(pasture.second),
        "the best tile is taken, so the pen goes on the next best one in range"
    );
}

/// ⛔ **THE QUOTE BEFORE THE PEN IS THE CAPACITY AFTER IT**, with the pen moved off the herd's own
/// tile - so a quote struck over the tile the herd stands on would be a different number.
#[test]
fn the_quote_names_the_capacity_of_the_tile_the_pen_lands_on() {
    let (mut app, id) = world_with_a_corral_in_flight();
    let pasture = lay_out_the_pasture(&mut app, &id);
    run_a_kept_turn(&mut app, &[id.as_str()]);
    let (live, advertised) = published_herd_capacities(&app, &id);
    assert_ne!(
        advertised, NO_BUILD_DESTINATION_CAPACITY,
        "fixture: the Corral is queued"
    );
    assert!(live > 0.0, "fixture: the range holds the herd");

    run_the_corral_to_completion(&mut app, &id, &[id.as_str()]);
    assert_eq!(corralled_at(&app, &id), Some(pasture.rich));
    run_a_kept_turn(&mut app, &[id.as_str()]);
    let delivered = herd_live_capacity(&app, &id);
    assert!(
        (delivered - advertised).abs() < SAME_NUMBER,
        "the capacity quoted for the queued pen ({advertised}) is what the pen on the best tile \
         delivers ({delivered})"
    );
}

/// ⛔ **THE SITE GOES WITH THE ENTRY.** An unqueued Corral takes its chosen site with it; the encoded
/// row says so.
#[test]
fn unqueueing_the_corral_clears_the_site() {
    let (mut app, id) = world_with_a_corral_in_flight();
    let pasture = lay_out_the_pasture(&mut app, &id);
    let band = {
        let mut query = app
            .world
            .query_filtered::<(bevy::prelude::Entity, &LaborAllocation), bevy::prelude::With<ResidentBand>>();
        query
            .iter(&app.world)
            .find(|(_, allocation)| !allocation.builds.is_empty())
            .map(|(entity, _)| entity)
            .expect("the fixture band holds the queued Corral")
    };
    let chosen = {
        let herd = app
            .world
            .resource::<HerdRegistry>()
            .find(&id)
            .expect("the fixture herd")
            .clone();
        core_sim::pen_site_in_world(&app.world, &herd, pasture.herd_tile)
    };
    assert_eq!(
        chosen,
        Some(pasture.rich),
        "the chooser picks the best in-range tile"
    );
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .find(|herd| herd.id == id)
        .expect("the fixture herd")
        .pen_site = chosen;
    recapture_snapshot_in_place(&mut app.world);
    assert_eq!(
        published_pen_site(&app, &id),
        (pasture.rich.x as i32, pasture.rich.y as i32),
        "LIVENESS: the stamped site reaches the wire"
    );

    assert!(core_sim::unqueue_build_and_cancel_ring(
        &mut app.world,
        band,
        &core_sim::BuildSource::Herd(id.clone()),
    ));
    recapture_snapshot_in_place(&mut app.world);
    assert_eq!(
        published_pen_site(&app, &id),
        (-1, -1),
        "a Corral that left the queue announces no site"
    );
}

/// The refusal key a herd's rung quote publishes while another band holds its Corral.
const PEN_TAKEN: &str = "pen_taken";

/// **One rung's `siteRefusal`, read out of the ENCODED buffer.**
fn published_site_refusal(app: &App, id: &str, rung_key: &str) -> String {
    published_herd_field(app, id, |herd| {
        herd.rungQuotes()
            .expect("every herd publishes its quotes")
            .iter()
            .find(|quote| quote.rungKey().unwrap_or_default() == rung_key)
            .map(|quote| quote.siteRefusal().unwrap_or_default().to_string())
            .expect("the herd quotes the rung")
    })
}

/// ⛔ **THE PEN RUNG SAYS IT IS TAKEN WHILE A BAND HOLDS THE CORRAL - BEFORE ANYONE CLICKS.**
///
/// The refusal rides the pen rung's quote only: the pastoral rung beside it stays open, and the quote
/// goes back to open the moment the holder unqueues.
#[test]
fn the_pen_quote_says_taken_while_a_band_holds_the_corral() {
    let (mut app, id) = world_with_a_corral_in_flight();
    lay_out_the_pasture(&mut app, &id);
    run_a_kept_turn(&mut app, &[id.as_str()]);

    let pen = shipped::animal_pen().wire_key();
    let pastoral = shipped::animal_pastoral().wire_key();
    assert_eq!(
        published_site_refusal(&app, &id, &pen),
        PEN_TAKEN,
        "the queued Corral is announced on the pen rung's quote"
    );
    assert_eq!(
        published_site_refusal(&app, &id, &pastoral),
        "",
        "the pastoral rung is not the Corral and stays open"
    );

    let band = {
        let mut query = app
            .world
            .query_filtered::<(bevy::prelude::Entity, &LaborAllocation), bevy::prelude::With<ResidentBand>>();
        query
            .iter(&app.world)
            .find(|(_, allocation)| !allocation.builds.is_empty())
            .map(|(entity, _)| entity)
            .expect("the fixture band holds the queued Corral")
    };
    assert!(core_sim::unqueue_build_and_cancel_ring(
        &mut app.world,
        band,
        &core_sim::BuildSource::Herd(id.clone()),
    ));
    recapture_snapshot_in_place(&mut app.world);
    assert_eq!(
        published_site_refusal(&app, &id, &pen),
        "",
        "with the Corral withdrawn the pen rung quotes open again"
    );
}

/// A second herd cloned from the fixture herd, standing nowhere near a pen.
fn a_second_herd(app: &mut App, id: &str, other_id: &str) -> core_sim::Herd {
    let registry = app.world.resource::<HerdRegistry>();
    let mut other = registry.find(id).expect("the fixture herd").clone();
    other.id = other_id.to_string();
    other.label = other_id.to_string();
    other
}

/// ⛔ **A TILE INSIDE ANOTHER HERD'S FENCE IS TAKEN, NOT JUST ITS CENTRE.**
///
/// A two-ring Ranch is nineteen tiles. The rich tile lies inside its outer ring but is not its centre;
/// the chooser must not put a second pen there.
#[test]
fn a_tile_inside_a_ranchs_fence_is_never_chosen() {
    let (mut app, id) = world_with_a_corral_in_flight();
    let pasture = lay_out_the_pasture(&mut app, &id);
    let centre = land_tiles_around(&mut app, pasture.rich, 1)
        .into_iter()
        .find(|tile| hex_steps(&app, pasture.rich, *tile) == 1)
        .expect("fixture: a land tile beside the rich one");
    let mut ranch = a_second_herd(&mut app, &id, "game_the_ranch");
    ranch.route = vec![centre];
    ranch.current_pos = centre;
    assert!(ranch.corral_at(centre, &core_sim::LadderConfig::builtin()));
    ranch.pen_radius = 2;
    let (width, height) = {
        let tiles = app.world.resource::<TileRegistry>();
        (tiles.width, tiles.height)
    };
    let wrap = app
        .world
        .resource::<core_sim::SimulationConfig>()
        .map_topology
        .wrap_horizontal;
    let fence = core_sim::grid_utils::hex_range_tiles(centre, 2, width, height, wrap);
    assert!(
        fence.contains(&pasture.rich) && centre != pasture.rich,
        "fixture: the rich tile is inside the Ranch's fence and is not its centre"
    );
    app.world.resource_mut::<HerdRegistry>().herds.push(ranch);

    let herd = app
        .world
        .resource::<HerdRegistry>()
        .find(&id)
        .expect("the fixture herd")
        .clone();
    let chosen = core_sim::pen_site_in_world(&app.world, &herd, pasture.herd_tile)
        .expect("something in range is open");
    assert!(
        !fence.contains(&chosen),
        "the chosen site {chosen:?} lies inside the Ranch's fence"
    );
}

/// ⛔ **TWO HERDS QUEUED IN ONE RANGE GET DIFFERENT SITES** - a queued Corral's stamped site is taken
/// for the next herd's pick.
#[test]
fn two_herds_queued_in_one_range_get_different_sites() {
    let (mut app, id) = world_with_a_corral_in_flight();
    lay_out_the_pasture(&mut app, &id);
    let other = a_second_herd(&mut app, &id, "game_the_second_queue");
    let other_id = other.id.clone();
    let band_tile = other.current_pos;
    app.world.resource_mut::<HerdRegistry>().herds.push(other);

    let pick = |app: &App, which: &str| {
        let herd = app
            .world
            .resource::<HerdRegistry>()
            .find(which)
            .expect("the herd")
            .clone();
        core_sim::pen_site_in_world(&app.world, &herd, band_tile)
    };
    let first = pick(&app, &id).expect("a site for the first herd");
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .find(|herd| herd.id == id)
        .expect("the fixture herd")
        .pen_site = Some(first);
    let second = pick(&app, &other_id).expect("a site for the second herd");
    assert_ne!(
        first, second,
        "the second herd must not take the first's site"
    );
}

/// ⛔ **A RIVAL'S QUEUED PEN SITE IS NOT THE VIEWER'S TO READ.**
///
/// The herd is visible (fog off) and carries a stamped site, but the Corral is queued by faction 0's
/// band: faction 0 reads the site, faction 1 reads `-1`.
#[test]
fn a_rivals_queued_pen_site_is_withheld_from_the_viewer() {
    let (mut app, id) = world_with_a_corral_in_flight();
    let pasture = lay_out_the_pasture(&mut app, &id);
    app.world
        .resource_mut::<core_sim::SimulationConfig>()
        .fog_enabled = false;
    let herd = app
        .world
        .resource::<HerdRegistry>()
        .find(&id)
        .expect("the fixture herd")
        .clone();
    let chosen = core_sim::pen_site_in_world(&app.world, &herd, pasture.herd_tile);
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .find(|herd| herd.id == id)
        .expect("the fixture herd")
        .pen_site = chosen;
    recapture_snapshot_in_place(&mut app.world);
    let site = chosen.expect("fixture: a site was chosen");
    assert_eq!(
        published_pen_site(&app, &id),
        (site.x as i32, site.y as i32),
        "LIVENESS: the builder's own frame carries the site"
    );

    app.world
        .insert_resource(core_sim::ViewerFaction(FactionId(1)));
    recapture_snapshot_in_place(&mut app.world);
    assert_eq!(
        published_pen_site(&app, &id),
        (-1, -1),
        "a rival's frame publishes no pen site for a Corral it did not queue"
    );
}
