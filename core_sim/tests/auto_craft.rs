//! **Auto-craft — the bench keeps an empty queue filled from the ranked suggestions** (#779,
//! `.claude/rules/core_sim/crafting.md` → "Auto-craft").
//!
//! The fixture stages the settled tool lines a turn would have left on the band's allocation (the
//! way `bench_queue.rs` does), so the suggestion list is exactly the one the panel reads. Items are
//! chosen so their materials separate cleanly: `clubs` need bone, `baskets` need only fibre and
//! hide, so a band holding no bone is short on clubs and can still make baskets.

use bevy::ecs::system::RunSystemOnce;
use bevy::prelude::{App, Entity, UVec2, With};

use core_sim::auto_craft::{
    advance_auto_craft, advance_auto_craft_after_bench, auto_craft_fill, auto_craft_skip,
    set_auto_craft, AutoSkipRefusal,
};
use core_sim::{
    advance_crafting, build_test_app, scalar_from_f32, BandBench, BandEquipment, BenchOrder,
    BenchQueueError, BuildSource, DiscoveryProgressLedger, DrawnInputs, DrawnMaterial,
    ItemInFlight, KeepingIssue, LaborAllocation, LadderConfigHandle, LeaderKind, MaterialDraw,
    MaterialsConfigHandle, PopulationCohort, RecipesConfigHandle, ResidentBand, Scalar,
};
use std::collections::BTreeMap;

const CLUBS: &str = "clubs";
const BASKETS: &str = "baskets";
/// A bench tool whose recipe requires crafts nobody knows on turn one.
const TANNING_FRAME: &str = "tanning_frame";
const HOES: &str = "hoes";
const BONE: &str = "bone";
const HIDE: &str = "hide";
const FIBRE: &str = "fibre";
/// Material enough for several passes of any recipe used here.
const PLENTY: f32 = 40.0;
/// A crew that finishes any recipe used here in one bare-handed turn.
const CREW: u32 = 16;
/// The crew a fixture stands at the bench to check auto-craft never moves it.
const STANDING_CREW: u32 = 5;
/// Two keepers' sites; nothing walks to either.
const FIRST_SITE: UVec2 = UVec2::new(2, 3);
const SECOND_SITE: UVec2 = UVec2::new(5, 6);

fn world() -> (App, Entity) {
    let mut app = build_test_app();
    app.update();
    let band = app
        .world
        .query_filtered::<Entity, With<ResidentBand>>()
        .iter(&app.world)
        .next()
        .expect("the headless world spawns a resident band");
    (app, band)
}

/// Settle a keeping line: `item` required `required` units at `site`, issued none.
fn short_of(app: &mut App, band: Entity, lines: &[(UVec2, &str, f32)]) {
    let mut allocation = app
        .world
        .get_mut::<LaborAllocation>(band)
        .expect("a spawned band carries an allocation");
    allocation.last_pool_toe.clear();
    allocation.last_keeping_issued = lines
        .iter()
        .map(|(site, item, required)| KeepingIssue {
            source: BuildSource::Patch(*site),
            item: (*item).to_string(),
            units: 0.0,
            required: *required,
        })
        .collect();
}

fn bank(app: &mut App, band: Entity, material: &str, amount: f32, axes: &[(&str, f32)]) {
    let materials = app.world.resource::<MaterialsConfigHandle>().get();
    let readings: BTreeMap<String, f32> = axes
        .iter()
        .map(|(axis, value)| ((*axis).to_string(), *value))
        .collect();
    let key = materials
        .band_key(material, &readings)
        .expect("the shipped table carries this material");
    app.world
        .get_mut::<PopulationCohort>(band)
        .expect("the band has a cohort")
        .stores
        .deposit_material(material, key, scalar_from_f32(amount), &readings);
}

fn bank_hide_and_fibre(app: &mut App, band: Entity) {
    bank(
        app,
        band,
        HIDE,
        PLENTY,
        &[("toughness", 0.6), ("suppleness", 0.5)],
    );
    bank(
        app,
        band,
        FIBRE,
        PLENTY,
        &[("fineness", 0.5), ("strength", 0.5)],
    );
}

fn bank_bone(app: &mut App, band: Entity) {
    bank(
        app,
        band,
        BONE,
        PLENTY,
        &[("density", 0.5), ("length", 0.5)],
    );
}

/// A band holding NO tools and no materials, standing `crew` at an auto bench with an empty queue.
fn auto_bench(app: &mut App, band: Entity, crew: u32) {
    *app.world
        .get_mut::<BandEquipment>(band)
        .expect("a spawned band carries an equipment ledger") = BandEquipment::default();
    app.world
        .get_mut::<PopulationCohort>(band)
        .expect("the band has a cohort")
        .stores
        .clear_materials();
    let mut bench = app
        .world
        .get_mut::<BandBench>(band)
        .expect("a spawned band carries a bench");
    bench.orders.clear();
    bench.auto_skipped.clear();
    // The fixture's band is bare of tools, and a militia would want clubs (#1077): the militia
    // fixtures below set theirs after this.
    app.world
        .get_mut::<LaborAllocation>(band)
        .expect("a spawned band carries an allocation")
        .militia = 0;
    let _ = crew;
}

fn bench(app: &App, band: Entity) -> &BandBench {
    app.world
        .get::<BandBench>(band)
        .expect("a spawned band carries a bench")
}

/// The equipment item a recipe makes.
fn item_of(app: &App, recipe_id: &str) -> String {
    app.world
        .resource::<RecipesConfigHandle>()
        .get()
        .recipe(recipe_id)
        .and_then(|recipe| recipe.output_equipment_id().map(str::to_string))
        .expect("an equipment recipe")
}

/// The items on the queue, head first, by the equipment they make.
fn queued_items(app: &App, band: Entity) -> Vec<String> {
    bench(app, band)
        .orders
        .iter()
        .map(|order| item_of(app, &order.recipe_id))
        .collect()
}

/// One turn's bench path, in the schedule's order: fill, work, fill.
fn turn(app: &mut App) {
    advance_auto_craft(&mut app.world);
    app.world.run_system_once(advance_crafting);
    advance_auto_craft_after_bench(&mut app.world);
}

/// Clubs (needs bone) are the top suggestion; baskets (fibre and hide) are behind them. No bone is
/// banked, so the top is short while the second could be made.
fn clubs_short_baskets_makeable(app: &mut App, band: Entity) {
    auto_bench(app, band, STANDING_CREW);
    short_of(
        app,
        band,
        &[(FIRST_SITE, CLUBS, 4.0), (SECOND_SITE, BASKETS, 2.0)],
    );
    bank_hide_and_fibre(app, band);
}

/// The state three tests below start from: the baskets running as an auto order while the clubs sit
/// in `auto_skipped`.
fn baskets_running_with_the_clubs_skipped(app: &mut App, band: Entity) {
    clubs_short_baskets_makeable(app, band);
    app.world
        .get_mut::<BandBench>(band)
        .expect("bench")
        .auto_skipped
        .insert(CLUBS.to_string());
    set_auto_craft(&mut app.world, band, true);
}

/// **A PLAYER-QUEUED ORDER MEANS AUTO ADDS NOTHING.**
#[test]
fn a_player_order_on_the_queue_means_auto_adds_nothing() {
    let (mut app, band) = world();
    clubs_short_baskets_makeable(&mut app, band);
    app.world
        .get_mut::<BandBench>(band)
        .expect("bench")
        .enqueue(BASKETS_RECIPE_ID, 1);
    set_auto_craft(&mut app.world, band, true);
    turn(&mut app);

    let bench = bench(&app, band);
    assert!(bench.auto, "LIVENESS: auto is on");
    assert!(
        bench.orders.iter().all(|order| !order.auto),
        "no auto order joined the player's"
    );
    assert!(
        !auto_craft_fill(&mut app.world, band),
        "and a direct fill agrees"
    );
}

/// The shipped baskets recipe.
const BASKETS_RECIPE_ID: &str = "baskets";
const CLUBS_RECIPE_ID: &str = "clubs";

/// **TURNING AUTO OFF CLEARS THE SKIPPED SET AND LEAVES THE ORDERS ALONE.**
#[test]
fn toggling_off_clears_the_skips_and_keeps_every_order() {
    let (mut app, band) = world();
    baskets_running_with_the_clubs_skipped(&mut app, band);
    assert!(
        !bench(&app, band).auto_skipped.is_empty(),
        "LIVENESS: something was skipped"
    );

    set_auto_craft(&mut app.world, band, false);

    let bench = bench(&app, band);
    assert!(!bench.auto, "off");
    assert!(bench.auto_skipped.is_empty(), "the skips are forgotten");
    assert_eq!(bench.orders.len(), 1, "the queue is left alone");
    assert!(
        bench.orders[0].auto,
        "an auto order stays what it was; the player can now edit it"
    );
    turn(&mut app);
    assert_eq!(
        queued_items(&app, band).len(),
        1,
        "and an off bench queues nothing further"
    );
}

/// **A SUGGESTION FOR A CRAFT THE PEOPLE HAVE NOT LEARNED IS PASSED OVER.** The tanning frame needs
/// crafts nobody knows on turn one; the queue would refuse it, so auto goes to the next suggestion.
#[test]
fn an_unlearned_craft_is_passed_over() {
    let (mut app, band) = world();
    auto_bench(&mut app, band, STANDING_CREW);
    short_of(
        &mut app,
        band,
        &[(FIRST_SITE, TANNING_FRAME, 5.0), (SECOND_SITE, HOES, 2.0)],
    );
    bank_hide_and_fibre(&mut app, band);
    bank_bone(&mut app, band);

    set_auto_craft(&mut app.world, band, true);

    assert_eq!(
        queued_items(&app, band),
        vec![HOES.to_string()],
        "the top suggestion needs an unlearned craft, so the next queueable one is queued"
    );
}

/// Credit the band's people with a craft, past the ladder's completion threshold.
fn learn(app: &mut App, band: Entity, craft: &str) {
    let threshold = app
        .world
        .resource::<LadderConfigHandle>()
        .get()
        .knowledge
        .completion_threshold;
    let faction = app
        .world
        .get::<PopulationCohort>(band)
        .expect("the band has a cohort")
        .faction;
    let id = core_sim::crafting::craft_discovery_id(craft).expect("a shipped craft");
    app.world
        .resource_mut::<DiscoveryProgressLedger>()
        .add_progress(faction, id, scalar_from_f32(threshold));
}

/// **A BENCH TOOL THAT PAYS FOR ITSELF IS AUTO-CRAFTED FIRST, AND A LITTLE WORK DOES NOT GET ONE.**
/// Sleds queued behind no hide are blocked, so the bench can progress nothing and auto fills it. With
/// three sleds (24 hide work, 36 turns saved against 24 to build) the frame is queued; with one sled
/// the list is empty and nothing is. Tanning is known, and the frame's wood, fibre and bone are in
/// the store.
#[test]
fn a_tool_that_pays_for_itself_is_auto_crafted_and_a_little_work_gets_none() {
    for (sleds, expected) in [(3, vec![TANNING_FRAME.to_string()]), (1, Vec::new())] {
        let (mut app, band) = world();
        auto_bench(&mut app, band, STANDING_CREW);
        short_of(&mut app, band, &[]);
        learn(&mut app, band, "tanning");
        bank(
            &mut app,
            band,
            FIBRE,
            PLENTY,
            &[("fineness", 0.5), ("strength", 0.5)],
        );
        bank_bone(&mut app, band);
        bank(
            &mut app,
            band,
            "wood",
            PLENTY,
            &[("hardness", 0.5), ("pliancy", 0.5)],
        );
        app.world
            .get_mut::<BandBench>(band)
            .expect("bench")
            .enqueue("sled", sleds);

        set_auto_craft(&mut app.world, band, true);

        let queued: Vec<String> = queued_items(&app, band)
            .into_iter()
            .filter(|item| item != "sled")
            .collect();
        assert_eq!(queued, expected, "{sleds} sled(s) of blocked hide work");
    }
}

/// **THE BENCH'S AUTO STATE AND AN ORDER'S `auto` TAG SURVIVE A SAVE AND A LOAD.**
#[test]
fn the_auto_state_survives_a_save_round_trip() {
    let (mut app, band) = world();
    baskets_running_with_the_clubs_skipped(&mut app, band);
    let band_id = *app.world.get::<core_sim::BandId>(band).expect("band id");
    let before: BandBench = bench(&app, band).clone();
    assert!(
        before.auto && !before.auto_skipped.is_empty() && before.orders[0].auto,
        "LIVENESS: there is auto state to lose"
    );

    let blob = core_sim::save::encode_save(&app.world).expect("the world encodes");
    let (mut loaded, _) = core_sim::save::load_save(&blob).expect("the save loads");
    let mut restored = loaded
        .world
        .query::<(&core_sim::BandId, &core_sim::BandBench)>();
    let (_, after) = restored
        .iter(&loaded.world)
        .find(|(id, _)| **id == band_id)
        .expect("the band came back");
    assert_eq!(after.auto, before.auto);
    assert_eq!(after.auto_skipped, before.auto_skipped);
    assert_eq!(
        after.orders.iter().map(|o| o.auto).collect::<Vec<_>>(),
        before.orders.iter().map(|o| o.auto).collect::<Vec<_>>()
    );
}

/// **A SKIPPED ITEM NOBODY IS GOING WITHOUT ANY MORE LEAVES `auto_skipped`** at the next fill of an
/// empty queue - there is nothing left to skip.
#[test]
fn a_skipped_item_no_longer_needed_leaves_the_skipped_set() {
    let (mut app, band) = world();
    baskets_running_with_the_clubs_skipped(&mut app, band);
    assert!(bench(&app, band).auto_skipped.contains(CLUBS));

    // The need is covered: no line is short of clubs any more. Empty the queue and fill.
    short_of(&mut app, band, &[(SECOND_SITE, BASKETS, 2.0)]);
    app.world
        .get_mut::<BandBench>(band)
        .expect("bench")
        .orders
        .clear();
    auto_craft_fill(&mut app.world, band);

    assert!(
        bench(&app, band).auto_skipped.is_empty(),
        "the clubs are not suggested, so the stale skip is dropped"
    );
}

/// **AUTO-CRAFT CRAFTS FOR A QUEUED BUILD BEFORE IT REACHES THE HEAD.** Nothing is short now; the
/// second job in the build queue will want hoes. The top suggestion is those hoes, so an auto bench
/// queues them at the job's count ahead of time.
#[test]
fn auto_crafts_the_tools_a_queued_build_will_need() {
    let (mut app, band) = world();
    auto_bench(&mut app, band, STANDING_CREW);
    {
        let mut allocation = app
            .world
            .get_mut::<LaborAllocation>(band)
            .expect("a spawned band carries an allocation");
        allocation.last_pool_toe.clear();
        allocation.last_keeping_issued.clear();
        allocation.last_build_toe = vec![core_sim::BuildToeLine {
            source: BuildSource::Patch(FIRST_SITE),
            item: HOES.to_string(),
            required: 2.0,
            filled: 0.0,
        }];
    }
    bank_hide_and_fibre(&mut app, band);
    bank_bone(&mut app, band);

    set_auto_craft(&mut app.world, band, true);

    let queued = bench(&app, band);
    assert_eq!(queued_items(&app, band), vec![HOES.to_string()]);
    assert!(queued.orders[0].auto);
    assert_eq!(queued.orders[0].count, 2, "the whole count the job needs");
}

/// **NO CHURN: A SUGGESTION ALREADY QUEUED - BLOCKED OR NOT - IS NEVER QUEUED AGAIN.** A pen short
/// of hurdles suggests hurdles; a blocked hurdles order is already on the bench, so auto adds none.
#[test]
fn a_suggestion_already_queued_is_not_queued_twice() {
    let (mut app, band) = world();
    auto_bench(&mut app, band, CREW);
    short_of(&mut app, band, &[(FIRST_SITE, BASKETS, 2.0)]);
    bank(
        &mut app,
        band,
        FIBRE,
        PLENTY,
        &[("fineness", 0.5), ("strength", 0.5)],
    );
    {
        let mut bench = app.world.get_mut::<BandBench>(band).expect("bench");
        bench.auto = true;
        // The player already queued baskets, short of hide: blocked, and the same row as the
        // suggestion.
        bench.enqueue(BASKETS_RECIPE_ID, 2);
    }
    for _ in 0..3 {
        advance_auto_craft(&mut app.world);
    }
    let baskets = bench(&app, band)
        .orders
        .iter()
        .filter(|order| order.recipe_id == BASKETS_RECIPE_ID)
        .count();
    assert_eq!(
        baskets, 1,
        "a blocked baskets order already stands for the suggestion"
    );
}

/// A recipe id the book does not carry, so an order for it is never workable.
const ABSENT_RECIPE: &str = "recipe_missing_from_the_book";
/// How much hide one in-flight item has set aside in the skip tests.
const SET_ASIDE: f32 = 3.0;

/// Stage an auto head order for a recipe absent from the book, holding `set_aside` hide (none when
/// zero) in one item in flight, with the store otherwise holding only `PLENTY` of hide.
fn skippable_head_holding(app: &mut App, band: Entity, set_aside: f32) {
    auto_bench(app, band, STANDING_CREW);
    bank(
        app,
        band,
        HIDE,
        PLENTY,
        &[("toughness", 0.6), ("suppleness", 0.5)],
    );
    let readings: BTreeMap<String, f32> = [("toughness", 0.6), ("suppleness", 0.5)]
        .iter()
        .map(|(axis, value)| ((*axis).to_string(), *value))
        .collect();
    let key = app
        .world
        .resource::<MaterialsConfigHandle>()
        .get()
        .band_key(HIDE, &readings)
        .expect("the shipped table carries hide");
    let mut order = BenchOrder::new(ABSENT_RECIPE, 1);
    order.auto = true;
    if set_aside > 0.0 {
        let amount: Scalar = scalar_from_f32(set_aside);
        order.items.push(ItemInFlight {
            progress: scalar_from_f32(0.0),
            drawn: DrawnInputs {
                reading: None,
                grade: None,
                withdrawn: vec![DrawnMaterial {
                    material: HIDE.to_string(),
                    amount,
                    batches: vec![MaterialDraw {
                        band: key,
                        amount,
                        characteristics: readings,
                    }],
                }],
                at_tool: false,
                quality_ceiling: 0.0,
            },
        });
    }
    let mut bench = app.world.get_mut::<BandBench>(band).expect("bench");
    bench.auto = true;
    bench.orders.push(order);
}

fn hide_total(app: &App, band: Entity) -> Scalar {
    app.world
        .get::<PopulationCohort>(band)
        .expect("the band has a cohort")
        .stores
        .material_total(HIDE)
}

/// **SKIPPING AN AUTO HEAD THAT IS NOT WORKABLE RETURNS ITS SET-ASIDE.** An order with items in
/// flight whose recipe is gone from the book is not workable, so it can be skipped; the batches it
/// set aside go back to the store rather than vanishing with the order.
#[test]
fn skipping_an_unworkable_auto_head_returns_what_it_set_aside() {
    let (mut app, band) = world();
    skippable_head_holding(&mut app, band, SET_ASIDE);
    let before = hide_total(&app, band);
    let skipped = auto_craft_skip(&mut app.world, band).expect("the unworkable auto head skips");
    assert_eq!(skipped, ABSENT_RECIPE);
    assert!(bench(&app, band).orders.is_empty());
    assert_eq!(
        hide_total(&app, band),
        before + scalar_from_f32(SET_ASIDE),
        "the skipped order's set-aside hide is back in the store"
    );
}

/// Control: nothing set aside, so the skip leaves the store as it was.
#[test]
fn skipping_an_auto_head_with_nothing_set_aside_leaves_the_store_unchanged() {
    let (mut app, band) = world();
    skippable_head_holding(&mut app, band, 0.0);
    let before = hide_total(&app, band);
    auto_craft_skip(&mut app.world, band).expect("the unworkable auto head skips");
    assert_eq!(hide_total(&app, band), before);
}

/// **A CHIEF'S ORDER AT THE HEAD REFUSES A SKIP BEFORE ANYTHING CHANGES**: the order stays, and the
/// item is not parked in `auto_skipped`.
#[test]
fn skipping_a_chiefs_head_is_refused_and_changes_nothing() {
    let (mut app, band) = world();
    skippable_head_holding(&mut app, band, SET_ASIDE);
    app.world.get_mut::<BandBench>(band).expect("bench").orders[0].by_chief = true;
    let before = bench(&app, band).clone();
    let hide = hide_total(&app, band);
    assert_eq!(
        auto_craft_skip(&mut app.world, band),
        Err(AutoSkipRefusal::HeadIsChiefs)
    );
    let after = bench(&app, band).clone();
    assert_eq!(after.orders.len(), 1);
    assert!(after.auto_skipped.is_empty());
    assert_eq!(after, before);
    assert_eq!(hide_total(&app, band), hide);
}

/// **A BUILD'S GEAR IS QUEUED EVEN WHILE ANOTHER AUTO ORDER WAITS FOR CRAFTERS**: an auto baskets order
/// stands below its crew cap with nobody on it (so the bench has no room for an ordinary pick), and a
/// declared build whose builders lack hoes still gets its hoes order - the order the kit step crews
/// ahead of every bare hold head. Without a build's claim the same bench queues nothing.
#[test]
fn a_builds_gear_is_queued_while_another_auto_order_waits_for_crafters() {
    let (mut app, band) = world();
    // The build's gear is the chief's job: a band with no leader queues none (`BenchRoom::BuildGearOnly`).
    core_sim::give_band_leader(&mut app.world, band, Some("Orrin"), LeaderKind::Chief, 1);
    auto_bench(&mut app, band, STANDING_CREW);
    {
        let mut allocation = app
            .world
            .get_mut::<LaborAllocation>(band)
            .expect("a spawned band carries an allocation");
        allocation.last_pool_toe.clear();
        allocation.last_keeping_issued.clear();
        allocation.last_build_toe.clear();
    }
    // A keeping line short of clubs: an ordinary pick an empty bench would queue.
    short_of(&mut app, band, &[(SECOND_SITE, CLUBS, 4.0)]);
    bank_hide_and_fibre(&mut app, band);
    bank_bone(&mut app, band);
    app.world
        .get_mut::<BandBench>(band)
        .expect("bench")
        .enqueue_auto(BASKETS_RECIPE_ID, 3);
    app.world.get_mut::<BandBench>(band).expect("bench").auto = true;
    // The staffing's own statement: the order is workable and holds nobody, below its cap.
    app.world.get_mut::<BandBench>(band).expect("bench").orders[0].crew_cap = CREW;
    assert!(
        !auto_craft_fill(&mut app.world, band),
        "no build claims gear: the uncrewed baskets keep the bench full against the clubs"
    );
    assert_eq!(queued_items(&app, band), vec![BASKETS.to_string()]);

    app.world
        .get_mut::<LaborAllocation>(band)
        .expect("allocation")
        .last_build_toe = vec![core_sim::BuildToeLine {
        source: BuildSource::Patch(FIRST_SITE),
        item: HOES.to_string(),
        required: 3.0,
        filled: 0.0,
    }];
    assert!(
        auto_craft_fill(&mut app.world, band),
        "LIVENESS: the build's hoes are queued"
    );
    assert_eq!(
        queued_items(&app, band),
        vec![BASKETS.to_string(), HOES.to_string()]
    );
}

// ---- Who queued an order: the chief, the Auto switch or the player (`BenchOrder::by_chief`) ----

/// Gear units the chief's fixture orders ask for, and a smaller lack the resize cases cut to.
const CHIEF_LACK: u32 = 4;
const CHIEF_LACK_AFTER: u32 = 2;

/// The chief asks the bench for `lack` baskets, the way `queue_chief_gear_orders` does for one item.
fn chief_orders_baskets(app: &mut App, band: Entity, lack: u32) -> bool {
    let recipes = app.world.resource::<RecipesConfigHandle>().get();
    let row = recipes
        .recipe(BASKETS_RECIPE_ID)
        .and_then(|recipe| recipe.row_key().map(str::to_string))
        .expect("baskets make a row");
    let mut bench = app.world.get_mut::<BandBench>(band).expect("bench");
    core_sim::auto_craft::ensure_gear_order(
        &mut bench,
        &recipes,
        &row,
        BASKETS_RECIPE_ID,
        core_sim::staffing::GearSizing {
            need: lack,
            ..Default::default()
        },
    )
}

/// **THE CHIEF'S GEAR ORDER IS AUTO AND BY THE CHIEF, WITH THE BAND'S SWITCH OFF.**
#[test]
fn a_chiefs_gear_order_is_auto_and_by_chief_with_the_switch_off() {
    let (mut app, band) = world();
    auto_bench(&mut app, band, STANDING_CREW);
    assert!(
        !bench(&app, band).auto,
        "LIVENESS: the band's switch is off"
    );
    assert!(chief_orders_baskets(&mut app, band, CHIEF_LACK));
    let order = &bench(&app, band).orders[0];
    assert!(order.auto && order.by_chief);
}

/// **AN AUTO-SWITCH ORDER IS AUTO, NOT THE CHIEF'S; A PLAYER'S ORDER IS NEITHER.**
#[test]
fn the_fills_order_is_not_the_chiefs_and_the_players_is_neither() {
    let (mut app, band) = world();
    clubs_short_baskets_makeable(&mut app, band);
    set_auto_craft(&mut app.world, band, true);
    turn(&mut app);
    let orders = &bench(&app, band).orders;
    assert!(!orders.is_empty(), "LIVENESS: the fill queued something");
    assert!(orders.iter().all(|o| o.auto && !o.by_chief));
    let player = BenchOrder::new(CLUBS, 1);
    assert!(!player.auto && !player.by_chief);
}

/// **AN ORDER KEEPS THE ORIGIN IT WAS CREATED WITH**, through the other's resize and the fill's top-up.
#[test]
fn an_order_keeps_its_origin_through_resize_and_fill() {
    let (mut app, band) = world();
    clubs_short_baskets_makeable(&mut app, band);
    // The chief's order, then resized smaller by the chief: still his.
    assert!(chief_orders_baskets(&mut app, band, CHIEF_LACK));
    assert!(chief_orders_baskets(&mut app, band, CHIEF_LACK_AFTER));
    assert_eq!(bench(&app, band).orders[0].count, CHIEF_LACK_AFTER);
    // The Auto fill runs over it (top-up or a new order): his stays his.
    set_auto_craft(&mut app.world, band, true);
    turn(&mut app);
    assert!(bench(&app, band).orders[0].by_chief);
    // An order the fill created, resized by the chief: still the fill's.
    let mut fills = bench(&app, band).clone();
    fills.orders.clear();
    fills.enqueue_auto(BASKETS_RECIPE_ID, CHIEF_LACK);
    *app.world.get_mut::<BandBench>(band).expect("bench") = fills;
    assert!(chief_orders_baskets(&mut app, band, CHIEF_LACK_AFTER));
    let order = &bench(&app, band).orders[0];
    assert_eq!(
        order.count, CHIEF_LACK_AFTER,
        "LIVENESS: the chief resized it"
    );
    assert!(order.auto && !order.by_chief);
}

/// **THE CHIEF'S ORDER IS HIS TO SIZE**: the player can neither change its count nor remove it, and can do both to an
/// order of their own for the same recipe.
#[test]
fn the_player_cannot_count_or_remove_the_chiefs_order() {
    let (mut app, band) = world();
    assert!(chief_orders_baskets(&mut app, band, CHIEF_LACK));
    let mut live = bench(&app, band).clone();
    live.enqueue(BASKETS_RECIPE_ID, CHIEF_LACK);
    assert_eq!(live.orders.len(), 2, "LIVENESS: the two stand apart");
    let before = live.clone();
    assert_eq!(
        live.set_order_count(0, CHIEF_LACK + 1),
        Err(BenchQueueError::ChiefsOrder)
    );
    assert_eq!(live.remove_order(0), Err(BenchQueueError::ChiefsOrder));
    assert_eq!(live, before, "a refused edit changes nothing");
    assert_eq!(live.set_order_count(1, CHIEF_LACK + 1), Ok(()));
    assert!(live.remove_order(1).is_ok());
    // The Auto fill's order: its count is the band's too, but it can be removed.
    live.enqueue_auto(BASKETS_RECIPE_ID, CHIEF_LACK);
    assert_eq!(
        live.set_order_count(1, CHIEF_LACK + 1),
        Err(BenchQueueError::AutoOrder)
    );
    assert!(live.remove_order(1).is_ok());
}

/// **A PLAYER'S ORDER FOR THE SAME GEAR NEVER FREEZES THE CHIEF'S**, whichever stands first in the queue.
#[test]
fn the_chief_sizes_his_own_order_behind_a_players_for_the_same_item() {
    let (mut app, band) = world();
    assert!(chief_orders_baskets(&mut app, band, CHIEF_LACK));
    {
        let mut live = app.world.get_mut::<BandBench>(band).expect("bench");
        live.enqueue(BASKETS_RECIPE_ID, CHIEF_LACK);
        live.queue_player_orders_first();
    }
    assert!(
        !bench(&app, band).orders[0].by_chief,
        "LIVENESS: the player's stands first"
    );
    assert!(chief_orders_baskets(&mut app, band, CHIEF_LACK_AFTER));
    let orders = &bench(&app, band).orders;
    assert_eq!(orders.len(), 2);
    assert_eq!(orders[0].count, CHIEF_LACK, "the player's is untouched");
    assert_eq!(orders[1].count, CHIEF_LACK_AFTER);
}

/// **`by_chief` SURVIVES A SAVE AND A LOAD, AND REACHES THE PUBLISHED SNAPSHOT.**
#[test]
fn by_chief_survives_a_save_and_reaches_the_snapshot() {
    let (mut app, band) = world();
    auto_bench(&mut app, band, STANDING_CREW);
    assert!(chief_orders_baskets(&mut app, band, CHIEF_LACK));
    app.world
        .get_mut::<BandBench>(band)
        .expect("bench")
        .enqueue_auto(CLUBS_RECIPE_ID, 1);
    let band_id = *app.world.get::<core_sim::BandId>(band).expect("band id");
    let blob = core_sim::save::encode_save(&app.world).expect("the world encodes");
    let (mut loaded, _) = core_sim::save::load_save(&blob).expect("the save loads");
    let mut restored = loaded
        .world
        .query::<(&core_sim::BandId, &core_sim::BandBench)>();
    let (_, after) = restored
        .iter(&loaded.world)
        .find(|(id, _)| **id == band_id)
        .expect("the band came back");
    assert_eq!(
        after.orders.iter().map(|o| o.by_chief).collect::<Vec<_>>(),
        vec![true, false]
    );

    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let published: Vec<bool> = snapshot
        .populations
        .iter()
        .flat_map(|cohort| cohort.bench.orders.iter())
        .map(|order| order.by_chief)
        .collect();
    assert_eq!(published, vec![true, false]);
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let decoded = sim_schema::decode_snapshot_flatbuffer(&bytes).expect("decodes");
    let wire: Vec<bool> = decoded
        .populations
        .iter()
        .flat_map(|cohort| cohort.bench.orders.iter())
        .map(|order| order.by_chief)
        .collect();
    assert_eq!(wire, vec![true, false]);
}

// ---- A kit order's count is the whole kit's (`BandBench::set_kit_count`) ----

const KIT_COUNT_START: u32 = 5;
const KIT_COUNT_LOWERED: u32 = 3;
const KIT_COUNT_RAISED: u32 = 9;
/// What the kit's first part had made when the count is lowered to finish it.
const KIT_PART_MADE: u32 = 3;

/// A band with a two-part kit order (baskets, clubs) of `KIT_COUNT_START`, the baskets part holding one
/// item in flight with `SET_ASIDE` hide drawn.
fn kit_bench(app: &mut App, band: Entity) -> u32 {
    skippable_head_holding(app, band, SET_ASIDE);
    let held = {
        let mut bench = app.world.get_mut::<BandBench>(band).expect("bench");
        let pile = bench.orders.pop().expect("the staged head").items;
        bench.auto = false;
        let id = bench
            .enqueue_kit(
                "big_game",
                KIT_COUNT_START,
                vec![
                    (BASKETS_RECIPE_ID.to_string(), KIT_COUNT_START),
                    (CLUBS_RECIPE_ID.to_string(), KIT_COUNT_START),
                ],
            )
            .expect("a kit order queues");
        bench.orders[0].items = pile;
        bench.orders[0].made = KIT_PART_MADE;
        id
    };
    held
}

/// **LOWERING THE COUNT FINISHES A PART AND ITS SET-ASIDE GOES BACK EXACTLY; RAISING IT PUTS THE PART
/// BACK WITH ITS MADE.**
#[test]
fn a_kit_count_finishes_a_part_returning_its_pile_and_raising_requeues_it() {
    let (mut app, band) = world();
    let id = kit_bench(&mut app, band);
    let before = hide_total(&app, band);
    let finished = app
        .world
        .get_mut::<BandBench>(band)
        .expect("bench")
        .set_kit_count(id, KIT_COUNT_LOWERED)
        .expect("the clubs part has made nothing");
    assert_eq!(finished.len(), 1, "LIVENESS: the baskets part finished");
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(band).expect("cohort");
        for mut order in finished {
            order.return_set_aside(&mut cohort.stores);
        }
    }
    assert_eq!(
        hide_total(&app, band),
        before + scalar_from_f32(SET_ASIDE),
        "exactly the set-aside hide came back"
    );
    assert_eq!(
        queued_items(&app, band).len(),
        1,
        "only the clubs part is left"
    );
    app.world
        .get_mut::<BandBench>(band)
        .expect("bench")
        .set_kit_count(id, KIT_COUNT_RAISED)
        .expect("raised");
    let bench = bench(&app, band);
    assert_eq!(
        bench
            .orders
            .iter()
            .map(|o| (o.recipe_id.as_str(), o.count, o.made, o.kit_order))
            .collect::<Vec<_>>(),
        vec![
            (BASKETS_RECIPE_ID, KIT_COUNT_RAISED, KIT_PART_MADE, id),
            (CLUBS_RECIPE_ID, KIT_COUNT_RAISED, 0, id)
        ],
        "back first in the kit's part order, made carried, counted once"
    );
}

/// **THE PARTS AND `kits_made` SURVIVE A SAVE, AND `kitsMade` REACHES THE WIRE.**
#[test]
fn kit_parts_survive_a_save_and_kits_made_reaches_the_wire() {
    let (mut app, band) = world();
    let id = kit_bench(&mut app, band);
    app.world
        .get_mut::<BandBench>(band)
        .expect("bench")
        .set_kit_count(id, KIT_COUNT_LOWERED)
        .expect("lowered");
    let band_id = *app.world.get::<core_sim::BandId>(band).expect("band id");
    let before = bench(&app, band).clone();
    assert_eq!(before.kit_orders[0].parts[0].finished_made, KIT_PART_MADE);

    let blob = core_sim::save::encode_save(&app.world).expect("the world encodes");
    let (mut loaded, _) = core_sim::save::load_save(&blob).expect("the save loads");
    let mut restored = loaded
        .world
        .query::<(&core_sim::BandId, &core_sim::BandBench)>();
    let (_, after) = restored
        .iter(&loaded.world)
        .find(|(id, _)| **id == band_id)
        .expect("the band came back");
    assert_eq!(after.kit_orders, before.kit_orders);

    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let decoded = sim_schema::decode_snapshot_flatbuffer(&bytes).expect("decodes");
    let kit = decoded
        .populations
        .iter()
        .flat_map(|cohort| cohort.bench.kit_orders.iter())
        .next()
        .expect("the kit order is published");
    assert_eq!(
        (kit.kits, kit.done, kit.kits_made),
        (KIT_COUNT_LOWERED, KIT_PART_MADE, 0)
    );
}

/// Militiamen the militia fixtures call; no weapon in the band arms any of them.
const MILITIA: u32 = 5;
/// The weapons a fixture band holds against its militia.
const SOME_CLUBS: u32 = 2;
/// The tier a fresh club is made at.
const CLUB_TIER: &str = "plain";

/// The headless band with `MILITIA` militiamen and nothing in its shelf or on its bench.
fn militia_world(clubs: u32) -> (App, Entity) {
    let (mut app, band) = world();
    auto_bench(&mut app, band, STANDING_CREW);
    short_of(&mut app, band, &[]);
    {
        let mut allocation = app
            .world
            .get_mut::<LaborAllocation>(band)
            .expect("allocation");
        allocation.militia = MILITIA;
    }
    app.world
        .get_mut::<BandEquipment>(band)
        .expect("ledger")
        .stock(CLUBS, clubs, CLUB_TIER, None);
    (app, band)
}

fn militia_need(app: &App, band: Entity) -> core_sim::battle::MilitiaNeed {
    let equipment = app
        .world
        .resource::<core_sim::EquipmentConfigHandle>()
        .get();
    let wear = app
        .world
        .get::<BandEquipment>(band)
        .expect("ledger")
        .clone();
    core_sim::logistics_pass::world_militia_need(&app.world, band, &equipment, &wear)
}

/// **AN UNARMED MILITIA IS SUGGESTED CLUBS, AND AUTO QUEUES THEM AT LOW** (#1077): the order is the
/// militia's, crewed as any Low order (not spare-hands-only), and it is sized to the militiamen no
/// weapon arms, the clubs the militia already draw left out.
#[test]
fn an_unarmed_militia_is_suggested_clubs_and_auto_queues_them_at_low() {
    let (mut app, band) = militia_world(SOME_CLUBS);
    bank_bone(&mut app, band);
    bank_hide_and_fibre(&mut app, band);
    learn(&mut app, band, "bone_working");
    let need = militia_need(&app, band);
    assert_eq!(
        (need.short, need.draw.get(CLUBS).copied()),
        (MILITIA - SOME_CLUBS, Some(SOME_CLUBS)),
        "LIVENESS: the clubs arm some of the militia and the rest are short"
    );
    set_auto_craft(&mut app.world, band, true);
    turn(&mut app);
    let order = &bench(&app, band).orders[0];
    assert_eq!(item_of(&app, &order.recipe_id), CLUBS);
    assert_eq!(order.purpose, core_sim::ChiefOrderPurpose::Militia);
    assert_eq!(order.priority, core_sim::SourcePriority::Low);
    assert!(
        order.is_spare_hands_only(),
        "made by spare hands only while it stays at Low"
    );
}

/// **MILITIA 0 IS NO NEED**, and a band whose clubs equal its militia is short of none.
#[test]
fn a_militia_of_none_or_fully_armed_asks_for_nothing() {
    let (mut app, band) = militia_world(MILITIA);
    let need = militia_need(&app, band);
    assert_eq!(
        (need.short, need.draw.get(CLUBS).copied()),
        (0, Some(MILITIA))
    );
    app.world
        .get_mut::<LaborAllocation>(band)
        .expect("allocation")
        .militia = 0;
    let need = militia_need(&app, band);
    assert!(
        need.is_none(),
        "lowering the militia frees the weapons: {need:?}"
    );
    bank_bone(&mut app, band);
    bank_hide_and_fibre(&mut app, band);
    learn(&mut app, band, "bone_working");
    set_auto_craft(&mut app.world, band, true);
    turn(&mut app);
    assert!(bench(&app, band).orders.is_empty(), "nothing to make");
}

/// **A WORK-GEAR LACK IS MADE FIRST**: with baskets short for work and clubs only for the militia,
/// Auto's first order is the baskets.
#[test]
fn a_work_gear_lack_is_made_before_the_militias_clubs() {
    let (mut app, band) = militia_world(0);
    short_of(&mut app, band, &[(SECOND_SITE, BASKETS, 2.0)]);
    bank_bone(&mut app, band);
    bank_hide_and_fibre(&mut app, band);
    learn(&mut app, band, "bone_working");
    assert!(
        militia_need(&app, band).short > 0,
        "LIVENESS: the militia is short of clubs too"
    );
    set_auto_craft(&mut app.world, band, true);
    turn(&mut app);
    assert_eq!(
        queued_items(&app, band).first().map(String::as_str),
        Some(BASKETS)
    );
}

/// **A CHIEF'S BAND QUEUES THE MILITIA'S CLUBS AT LOW**, sized from the militia's short alone, and
/// the order takes no hand a Normal order is owed.
#[test]
fn a_chiefs_militia_clubs_open_at_low_and_are_made_by_spare_hands_only() {
    let sizing = core_sim::staffing::GearSizing {
        militia: MILITIA,
        ..Default::default()
    };
    assert_eq!(sizing.units(), MILITIA);
    assert_eq!(sizing.purpose(), core_sim::ChiefOrderPurpose::Militia);
    assert_eq!(
        core_sim::staffing::opening_priority(sizing.purpose()),
        core_sim::SourcePriority::Low
    );
    let (mut app, band) = militia_world(0);
    let recipes = app.world.resource::<RecipesConfigHandle>().get();
    let recipe_id = recipes
        .recipes()
        .find(|(_, recipe)| recipe.row_key() == Some(CLUBS))
        .map(|(id, _)| id.to_string())
        .expect("a clubs recipe");
    let mut bench = app.world.get_mut::<BandBench>(band).expect("bench");
    assert!(core_sim::auto_craft::ensure_gear_order(
        &mut bench, &recipes, CLUBS, &recipe_id, sizing,
    ));
    let order = &bench.orders[0];
    assert!(order.by_chief && order.count == MILITIA);
    assert_eq!(order.priority, core_sim::SourcePriority::Low);
    assert!(order.is_spare_hands_only());
    // A player who raises it gets it crewed like any order.
    bench.orders[0].priority = core_sim::SourcePriority::Normal;
    assert!(!bench.orders[0].is_spare_hands_only());
}

const SPEARS: &str = "spears";

/// **THE MILITIA'S SHORT IS THE PUBLISHED `militiaShort`** for a band with no garrison, on the frame
/// a client decodes.
#[test]
fn the_militia_short_is_the_published_militia_short() {
    let (mut app, band) = militia_world(SOME_CLUBS);
    let id = *app.world.get::<core_sim::BandId>(band).expect("id");
    let need = militia_need(&app, band);
    assert!(need.short > 0, "LIVENESS: some of the militia is unarmed");
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let frame = sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame");
    let cohort = frame
        .populations
        .iter()
        .find(|cohort| cohort.band_id == id.0)
        .expect("the band");
    assert_eq!(cohort.militia_short, need.short as f32);
    assert!(
        cohort
            .craft_suggestions
            .iter()
            .any(|suggestion| suggestion.item_id == CLUBS
                && suggestion.sources.iter().any(|line| line.kind == "militia")),
        "the clubs are suggested on a militia line"
    );
}

/// **A WEAPON THE WORK ALSO USES ARMS BOTH, AND IS NOT COUNTED TWICE** (#1077): the hunters' spears
/// in camp arm the militia, and the hands for them are the larger of the two, never the sum.
#[test]
fn hunters_spears_in_camp_arm_the_militia_and_are_not_counted_twice() {
    let (mut app, band) = militia_world(0);
    app.world
        .get_mut::<BandEquipment>(band)
        .expect("ledger")
        .stock(SPEARS, MILITIA, "flint", None);
    short_of(&mut app, band, &[(FIRST_SITE, SPEARS, MILITIA as f32)]);
    let need = militia_need(&app, band);
    assert_eq!(need.short, 0, "the spears arm the whole militia");
    assert_eq!(need.draw.get(SPEARS).copied(), Some(MILITIA));
    let equipment = app
        .world
        .resource::<core_sim::EquipmentConfigHandle>()
        .get();
    let hands = core_sim::logistics_pass::world_hands(&app.world, band, &equipment);
    assert_eq!(
        hands.hands.get(SPEARS).copied(),
        Some(MILITIA as f32),
        "work and militia want the same spears: one set, not two"
    );
    assert!(
        hands.hands.get(CLUBS).copied().unwrap_or(0.0) == 0.0,
        "no clubs are wanted: {:?}",
        hands.hands
    );
    assert!(
        hands.issued.get(SPEARS).copied().unwrap_or(0) <= MILITIA,
        "issued holds no militia weapon beyond the work's own line"
    );
}
