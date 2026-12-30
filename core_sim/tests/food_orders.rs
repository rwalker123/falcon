//! The chief's food and fodder orders (#860 step 3, `.claude/rules/core_sim/work-party.md` -> "A chief
//! keeps an ordered material on hand" and "The food and fodder orders"). The band under test has a
//! chief; the larder and the band's per-turn need are set directly so the order's turns are exact.

mod common;

use bevy::prelude::{App, Entity, With};
use core_sim::food_orders::OrderReadings;
use core_sim::keep_on_hand::{release_row, source_key};
use core_sim::{
    build_test_app, scalar_from_f32, BandLeader, BandLeadership, BandOrder, LaborAllocation,
    LaborConfigHandle, LaborTarget, LeaderKind, OrderOwner, PopulationCohort, ResidentBand,
    SimulationConfig, SourcePriority, TakeSelection, DEFAULT_ESCAPEMENT_FLOOR,
};

/// A carnivore's display name: the chief's food order never hunts one.
const CARNIVORE_SPECIES: &str = "Grey Wolf Pack";
const FOOD: &str = "food";
const FODDER: &str = "fodder";
/// The per-turn need the fixture sets: well above zero so a draw exists.
const NEED: f32 = 4.0;
/// A larder that covers far more than any target.
const MANY_TURNS_OF_FOOD: f32 = NEED * 200.0;

/// Hands enough that the chief's head budget never limits the listing: the fixtures that want a
/// spread of rows get one by being this big.
const MANY_HANDS: f32 = 400.0;

/// Set the band's working-age head count (children and elders untouched).
fn set_hands(app: &mut App, band: Entity, hands: f32) {
    app.world.get_mut::<PopulationCohort>(band).unwrap().working = scalar_from_f32(hands);
}

/// A world whose band has a chief, only the food and fodder orders listed, and EVERY patch a gathering
/// site: foraging is site-bound, and these fixtures are about how the chief spreads his hands over
/// many gatherable sources, so they stand on ground where every patch is gatherable.
fn world() -> (App, Entity) {
    world_with_sites(true)
}

/// [`world`], with every patch made a gathering site only when `every_patch_a_site`; otherwise the
/// world's own curated sites stand and most patches are off them.
fn world_with_sites(every_patch_a_site: bool) -> (App, Entity) {
    let mut app = build_test_app();
    app.update();
    if every_patch_a_site {
        let template = app
            .world
            .resource::<core_sim::FoodSiteRegistry>()
            .sites()
            .first()
            .cloned()
            .expect("the world carries a gathering site");
        let mut sites: Vec<core_sim::FoodSiteEntry> = app
            .world
            .resource::<core_sim::FoodSiteRegistry>()
            .sites()
            .to_vec();
        let patches: Vec<bevy::prelude::UVec2> = app
            .world
            .resource::<core_sim::ForageRegistry>()
            .patches
            .keys()
            .copied()
            .collect();
        for position in patches {
            if !sites.iter().any(|site| site.position == position) {
                let mut site = template.clone();
                site.position = position;
                sites.push(site);
            }
        }
        app.world
            .resource_mut::<core_sim::FoodSiteRegistry>()
            .set_sites(sites);
    }
    app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    {
        let mut handle = app.world.resource_mut::<LaborConfigHandle>();
        let mut config = (*handle.0).clone();
        config.band_orders.ordered_kinds = vec![FOOD.to_string(), FODDER.to_string()];
        handle.0 = std::sync::Arc::new(config);
    }
    let band = {
        let mut query = app.world.query_filtered::<Entity, With<ResidentBand>>();
        query.iter(&app.world).next().expect("a resident band")
    };
    core_sim::give_band_leader(&mut app.world, band, Some("Ash"), LeaderKind::Chief, 0);
    (app, band)
}

/// Set what the band holds of food and what it eats a turn, then run the managing pass and staffing.
fn set_larder(app: &mut App, band: Entity, stock: f32) {
    set_larder_with_hands(app, band, stock, MANY_HANDS);
}

/// [`set_larder`] for a band of `hands` working-age people.
fn set_larder_with_hands(app: &mut App, band: Entity, stock: f32, hands: f32) {
    set_hands(app, band, hands);
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
        cohort.last_food_need = NEED;
        cohort
            .stores
            .reset_food("fresh_plant", scalar_from_f32(stock));
    }
    core_sim::staffing::restaff_band(&mut app.world, band);
}

fn set_target(app: &mut App, band: Entity, kind: &str, target: u32) {
    let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
    allocation.orders.insert(
        kind.to_string(),
        BandOrder {
            target,
            priority: SourcePriority::Normal,
            owner: OrderOwner::Chief,
        },
    );
}

/// The steady crews (`reach_crew`) of every row the chief lists under `kind`, summed.
fn listed_heads(app: &App, band: Entity, kind: &str) -> u32 {
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    allocation
        .assignments
        .iter()
        .filter(|row| {
            source_key(&row.target).is_some_and(|key| {
                allocation.order_rows.get(&key).map(String::as_str) == Some(kind)
            })
        })
        .map(|row| row.staffing.reach_crew)
        .sum()
}

/// `(key, floor, whole basket, crew)` of every row the chief lists under `kind`.
fn chief_rows(app: &App, band: Entity, kind: &str) -> Vec<(String, f32, bool, u32)> {
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    allocation
        .assignments
        .iter()
        .filter_map(|row| {
            let key = source_key(&row.target)?;
            (allocation.order_rows.get(&key).map(String::as_str) == Some(kind)).then(|| {
                let (floor, basket) = match &row.target {
                    LaborTarget::Forage {
                        floor,
                        take_species,
                        ..
                    } => (*floor, *take_species == TakeSelection::EVERYTHING),
                    LaborTarget::Hunt { floor, .. } => (*floor, true),
                    _ => unreachable!("only forage and hunt rows are listed"),
                };
                (key, floor, basket, row.staffing.total())
            })
        })
        .collect()
}

#[test]
fn below_the_target_the_chief_works_sources_best_first_at_the_best_floor_and_carries_every_plant() {
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let rows = chief_rows(&app, band, FOOD);
    assert!(
        !rows.is_empty(),
        "**LIVENESS**: a short larder puts the chief on food sources"
    );
    for (key, floor, basket, _) in &rows {
        assert_eq!(
            *floor, DEFAULT_ESCAPEMENT_FLOOR,
            "{key} is worked at Best below the target"
        );
        assert!(*basket, "{key} carries the whole basket");
    }
    assert!(
        rows.iter().map(|row| row.3).sum::<u32>() > 0,
        "**LIVENESS**: hands are sent"
    );
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert!(allocation.keep_sustainable[FOOD] > 0.0);
}

#[test]
fn at_the_target_the_chief_eases_to_the_learning_floor_and_keeps_the_keep_up_crew() {
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 5);
    set_larder(&mut app, band, MANY_TURNS_OF_FOOD);
    let learning = app
        .world
        .resource::<LaborConfigHandle>()
        .get()
        .band_orders
        .learning_floor;
    let rows = chief_rows(&app, band, FOOD);
    assert!(
        !rows.is_empty(),
        "**LIVENESS**: the band eats every turn, so the chief still works food at target"
    );
    for (key, floor, _, _) in &rows {
        assert_eq!(*floor, learning, "{key} eases to Learning at the target");
        assert!(*floor >= DEFAULT_ESCAPEMENT_FLOOR, "never below Best");
    }
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert!(
        allocation
            .keep_shares
            .iter()
            .any(|(kind, share)| kind == FOOD && share.take > 0.0),
        "the keep-up share is the draw, not zero"
    );
}

#[test]
fn a_row_the_player_released_is_left_alone_counted_and_handed_back_by_a_claim() {
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let (key, floor, _, crew) = chief_rows(&app, band, FOOD)
        .into_iter()
        .next()
        .expect("a chief row");
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        release_row(&mut allocation, &key);
        assert!(!allocation.order_rows.contains_key(&key));
        let max = allocation
            .assignments
            .iter()
            .find(|row| source_key(&row.target).as_deref() == Some(key.as_str()))
            .and_then(|row| row.max_workers);
        assert_eq!(max, Some(crew.max(1)), "the Max is the crew it had");
    }
    // Even at a target the chief would ease to Learning, the released row keeps its own floor.
    set_target(&mut app, band, FOOD, 5);
    set_larder(&mut app, band, MANY_TURNS_OF_FOOD);
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    let row = allocation
        .assignments
        .iter()
        .find(|row| source_key(&row.target).as_deref() == Some(key.as_str()))
        .expect("the released row is never retired by the chief");
    assert!(row.max_workers.is_some(), "the chief never clears its Max");
    match &row.target {
        LaborTarget::Forage { floor: held, .. } | LaborTarget::Hunt { floor: held, .. } => {
            assert_eq!(*held, floor, "the chief never touches its floor")
        }
        _ => unreachable!(),
    }
    assert!(allocation.row_order(&row.target).is_none());

    // Hand it back: the chief lists it again and clears the Max.
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        core_sim::keep_on_hand::claim_row(&mut allocation, &key, FOOD);
    }
    core_sim::staffing::restaff_band(&mut app.world, band);
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert_eq!(
        allocation.order_rows.get(&key).map(String::as_str),
        Some(FOOD)
    );
}

#[test]
fn a_herd_that_is_gone_loses_its_row_and_an_improvement_row_is_never_retired() {
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let rows = chief_rows(&app, band, FOOD);
    let mut hunts = rows.iter().filter(|row| row.0.starts_with("h:")).cloned();
    let (key, ..) = hunts.next().expect("**LIVENESS**: the chief hunts");
    let (pinned, ..) = hunts.next().expect("a second herd to pin");
    // Cargo is walking home from the second herd: its row is pinned and must stay.
    let target = app
        .world
        .get::<LaborAllocation>(band)
        .unwrap()
        .assignments
        .iter()
        .find(|row| source_key(&row.target).as_deref() == Some(pinned.as_str()))
        .map(|row| row.target.clone())
        .unwrap();
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .homeward
        .push(core_sim::work_party::HomewardWalk {
            target,
            workers: 1,
            turns_left: 2,
            walk_turns: 2,
            cargo: 5.0,
            aged: Default::default(),
            goods: Default::default(),
            rejoins_row: false,
        });
    for gone in [&key, &pinned] {
        let id = gone.trim_start_matches("h:").to_string();
        app.world
            .resource_mut::<core_sim::HerdRegistry>()
            .herds
            .retain(|herd| herd.id != id);
    }
    core_sim::staffing::restaff_band(&mut app.world, band);
    let after = chief_rows(&app, band, FOOD);
    assert!(
        !after.iter().any(|row| row.0 == key),
        "a herd that is gone loses its row"
    );
    assert!(
        after.iter().any(|row| row.0 == pinned),
        "a row with cargo out is pinned and stays"
    );
    // An improved patch's row stays even when the want no longer needs it.
    let forage: Vec<String> = chief_rows(&app, band, FOOD)
        .into_iter()
        .map(|row| row.0)
        .filter(|key| key.starts_with("f:"))
        .collect();
    assert!(!forage.is_empty(), "**LIVENESS**: the chief gathers");
    let keep = forage.last().cloned().unwrap();
    let tile = {
        let coords: Vec<u32> = keep
            .trim_start_matches("f:")
            .split(',')
            .map(|part| part.parse().unwrap())
            .collect();
        bevy::prelude::UVec2::new(coords[0], coords[1])
    };
    {
        let ladder = app.world.resource::<core_sim::LadderConfigHandle>().get();
        let mut forage = app.world.resource_mut::<core_sim::ForageRegistry>();
        let patch = forage.patches.get_mut(&tile).expect("the patch");
        let position = patch.ladder_position() + 1.0;
        patch.set_ladder_position(position, &ladder);
    }
    // A tiny need: one source covers it, so the improved row falls out of the set.
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
        cohort.last_food_need = 0.05;
    }
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert!(
        chief_rows(&app, band, FOOD).iter().any(|row| row.0 == keep),
        "an improvement row keeps existing even at a zero share"
    );
}

#[test]
fn with_no_penned_herd_the_fodder_order_wants_nothing_and_runs_no_rows() {
    let (mut app, band) = world();
    set_target(&mut app, band, FODDER, 10);
    set_larder(&mut app, band, NEED);
    assert!(chief_rows(&app, band, FODDER).is_empty());
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert_eq!(allocation.last_fodder_need, 0.0);
    let readings = OrderReadings::default();
    assert_eq!(readings.turns(FODDER, allocation), 0.0);
}

// ---------------------------------------------------------------------------------------------
// Fodder: hay Fields, the hay draw of a pen, and the by-product rule (#860 step 3 follow-up).
// ---------------------------------------------------------------------------------------------

use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

/// The hay crop `flora_config.json` ships (the one fodder species).
const HAY: &str = "hay_grass";
/// What the pens need beyond their pasture, per turn.
const HAY_NEED: f32 = 1.0;
/// A position past the top of the plant ladder: a sown Field.
const A_FIELD: f32 = 1000.0;

/// The chief's `n` nearest gathering tiles, found by letting the food order pick them first.
fn gathering_tiles(app: &mut App, band: Entity, n: usize) -> Vec<bevy::prelude::UVec2> {
    set_target(app, band, FOOD, 1000);
    set_larder(app, band, NEED);
    let mut tiles: Vec<bevy::prelude::UVec2> = chief_rows(app, band, FOOD)
        .into_iter()
        .filter_map(|row| {
            let coords = row.0.strip_prefix("f:")?;
            let (x, y) = coords.split_once(',')?;
            Some(bevy::prelude::UVec2::new(x.parse().ok()?, y.parse().ok()?))
        })
        .collect();
    tiles.truncate(n);
    assert_eq!(
        tiles.len(),
        n,
        "**LIVENESS**: enough gathering land in reach"
    );
    // Start clean: no rows, no roster, so the converted Fields meet the managing pass fresh.
    let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
    allocation.assignments.clear();
    allocation.last_yields.clear();
    allocation.order_rows.clear();
    allocation.keep_shares.clear();
    tiles
}

/// Sow `tile` to hay: a committed Field whose basket yields fodder and no food.
fn sow_hay(app: &mut App, tile: bevy::prelude::UVec2) {
    let ladder = app.world.resource::<core_sim::LadderConfigHandle>().get();
    let mut forage = app.world.resource_mut::<core_sim::ForageRegistry>();
    let patch = forage.patches.get_mut(&tile).expect("the patch");
    patch.species = Some(HAY.to_string());
    patch.set_ladder_position(A_FIELD, &ladder);
}

fn pens(app: &mut App, band: Entity, need: f32) {
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .last_fodder_need = need;
}

/// The fodder order's total take across its shares, in biomass.
fn fodder_take(app: &App, band: Entity) -> f32 {
    app.world
        .get::<LaborAllocation>(band)
        .unwrap()
        .keep_shares
        .iter()
        .filter(|(kind, _)| kind == FODDER)
        .map(|(_, share)| share.take)
        .sum()
}

/// The `bandOrders` row for `kind` as the encoded frame publishes it: `(hasConsumers, onHand, draw,
/// target)`.
fn published_order(app: &mut App, kind: &str) -> (bool, f32, f32, u32) {
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let section = envelope
        .payload_as_snapshot()
        .expect("a snapshot")
        .population()
        .expect("the population section");
    for row in section.populations().expect("populations").iter() {
        for order in row.bandOrders().into_iter().flatten() {
            if order.kind() == Some(kind) {
                return (
                    order.hasConsumers(),
                    order.onHand(),
                    order.draw(),
                    order.target(),
                );
            }
        }
    }
    panic!("no {kind} order on the wire");
}

#[test]
fn the_fodder_order_fills_hay_fields_at_best_and_publishes_whether_anything_eats_hay() {
    let (mut app, band) = world();
    core_sim::run_turn(&mut app);
    let tiles = gathering_tiles(&mut app, band, 1);
    sow_hay(&mut app, tiles[0]);
    set_target(&mut app, band, FODDER, 10);
    set_target(&mut app, band, FOOD, 1);

    // No pen eats hay: nothing is wanted, nothing runs, and the wire says there is no consumer.
    set_larder(&mut app, band, MANY_TURNS_OF_FOOD);
    assert!(chief_rows(&app, band, FODDER).is_empty());
    let (consumers, ..) = published_order(&mut app, FODDER);
    assert!(!consumers, "no pen, no Fodder line");

    // A pen whose pasture covers only part of its need.
    pens(&mut app, band, HAY_NEED);
    set_larder(&mut app, band, MANY_TURNS_OF_FOOD);
    pens(&mut app, band, HAY_NEED);
    core_sim::staffing::restaff_band(&mut app.world, band);
    let rows = chief_rows(&app, band, FODDER);
    assert_eq!(
        rows.len(),
        1,
        "the hay Field is the fodder order's: {rows:?}"
    );
    assert_eq!(
        rows[0].1, DEFAULT_ESCAPEMENT_FLOOR,
        "worked at Best below the target"
    );
    assert!(rows[0].3 > 0, "**LIVENESS**: hands are sent to the hay");
    assert!(fodder_take(&app, band) > 0.0);
    assert!(
        chief_rows(&app, band, FOOD)
            .iter()
            .all(|row| row.0 != format!("f:{},{}", tiles[0].x, tiles[0].y)),
        "a hay Field gives more fodder than food, so it is not listed under food"
    );
    let (consumers, turns, draw, target) = published_order(&mut app, FODDER);
    assert!(consumers, "a pen eats hay");
    assert_eq!(draw, HAY_NEED, "the draw is the hay need, units a turn");
    assert_eq!(target, 10, "the target is in turns");
    assert_eq!(turns, 0.0, "no hay on hand: zero turns");
}

#[test]
fn what_the_other_rows_brought_in_last_turn_reduces_the_want_and_a_row_staffed_to_nobody_does_not()
{
    let (mut app, band) = world();
    core_sim::run_turn(&mut app);
    let tiles = gathering_tiles(&mut app, band, 2);
    sow_hay(&mut app, tiles[0]);
    // The second patch stays wild: it gives food, so the FOOD order really holds it (a patch that gave
    // more hay than food would be re-filed under the fodder order every pass).
    set_target(&mut app, band, FODDER, 10);
    set_target(&mut app, band, FOOD, 1);

    let run = |app: &mut App, brought_in: Option<f32>| -> f32 {
        {
            let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
            allocation.assignments.clear();
            allocation.last_yields.clear();
            allocation.order_rows.clear();
            allocation.keep_shares.clear();
            if let Some(fodder) = brought_in {
                // The second patch is a food patch the FOOD order lists; it yielded `fodder` hay
                // last turn.
                allocation.set_staffed_row(
                    LaborTarget::Forage {
                        tile: tiles[1],
                        floor: DEFAULT_ESCAPEMENT_FLOOR,
                        species: None,
                        take_species: TakeSelection::EVERYTHING,
                    },
                    None,
                    None,
                );
                allocation
                    .order_rows
                    .insert(format!("f:{},{}", tiles[1].x, tiles[1].y), FOOD.to_string());
                let last = allocation.assignments.len() - 1;
                allocation.last_yields[last].fodder = fodder;
            }
        }
        set_larder(app, band, MANY_TURNS_OF_FOOD);
        pens(app, band, HAY_NEED);
        core_sim::staffing::restaff_band(&mut app.world, band);
        fodder_take(app, band)
    };
    // The want is the draw plus a tenth of ten turns' deficit: two units a turn.
    let alone = run(&mut app, None);
    assert!(alone > 0.0, "**LIVENESS**: the hay Field is worked");
    let staffed_to_nobody = run(&mut app, Some(0.0));
    assert!(
        (staffed_to_nobody - alone).abs() < 1e-4,
        "a row that brought in nothing does not reduce the want: {staffed_to_nobody} vs {alone}"
    );
    let brought_in = run(&mut app, Some(1.5));
    assert!(
        brought_in < alone * 0.5,
        "a row that brought in 1.5 of the 2 wanted leaves a quarter of it: {brought_in} vs {alone}"
    );
}

#[test]
fn the_shipped_learning_floor_is_the_clients_learning_preset() {
    let config = core_sim::LaborConfig::builtin();
    let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../clients/godot_thin_client/src/scripts/ui/hud/SourceForecast.gd");
    let text = std::fs::read_to_string(path).expect("the client's SourceForecast.gd");
    let learn: f32 = text
        .lines()
        .find_map(|line| {
            line.trim()
                .strip_prefix("FLOOR_PRESET_LEARN:")
                .map(|rest| rest.trim_start())
        })
        .and_then(|rest| rest.split([',', ' ', '#']).next())
        .and_then(|number| number.parse().ok())
        .expect("a FLOOR_PRESET_LEARN entry in FLOOR_PRESET_VALUES");
    assert_eq!(config.band_orders.learning_floor, learn);
}

// ---------------------------------------------------------------------------------------------
// The arrival line: materials as amounts, food and fodder as turns, fodder only with pens.
// ---------------------------------------------------------------------------------------------

#[test]
fn the_arrival_line_reads_food_and_fodder_as_turns_and_materials_as_amounts() {
    use core_sim::keep_on_hand::{takeover_line, Keeper};
    let taken = |kinds: &[(&str, u32)]| -> Vec<(String, u32)> {
        kinds
            .iter()
            .map(|(kind, target)| (kind.to_string(), *target))
            .collect()
    };
    let chief = |kind: LeaderKind| {
        Keeper::of(
            Some(&BandLeadership {
                leader: Some(BandLeader {
                    id: core_sim::LeaderId(1),
                    name: "Orrin".to_string(),
                    kind,
                    since_turn: 0,
                }),
                ..Default::default()
            }),
            "Bitterbrook",
        )
        .unwrap()
    };
    assert_eq!(
        takeover_line(
            &chief(LeaderKind::Chief),
            "Bitterbrook",
            &taken(&[("stone", 30), ("wood", 30), ("food", 20)])
        ),
        "Orrin is chief of Bitterbrook \u{2014} he takes over the band's work: he keeps 20 turns of food, 30 stone and 30 wood on hand."
    );
    assert_eq!(
        takeover_line(
            &chief(LeaderKind::Chief),
            "Bitterbrook",
            &taken(&[("stone", 30), ("wood", 30), ("food", 20), ("fodder", 10)])
        ),
        "Orrin is chief of Bitterbrook \u{2014} he takes over the band's work: he keeps 20 turns of food, 10 turns of fodder, 30 stone and 30 wood on hand."
    );
    assert_eq!(
        takeover_line(
            &chief(LeaderKind::ElderCouncil),
            "Bitterbrook",
            &taken(&[("food", 20), ("stone", 30)])
        ),
        "Bitterbrook's elders take over the band's work: they keep 20 turns of food and 30 stone on hand."
    );
}

#[test]
fn the_feed_leaves_fodder_out_of_the_arrival_line_while_no_pen_eats_hay() {
    let (mut app, _band) = world();
    for _ in 0..2 {
        core_sim::run_turn(&mut app);
    }
    let lines: Vec<String> = app
        .world
        .resource::<core_sim::CommandEventLog>()
        .iter()
        .filter(|entry| entry.label.contains("takes over the band's work"))
        .map(|entry| entry.label.clone())
        .collect();
    assert_eq!(lines.len(), 1, "{lines:?}");
    assert!(lines[0].contains("20 turns of food"), "{lines:?}");
    assert!(!lines[0].contains("fodder"), "{lines:?}");
}

/// The `bandOrders` row for `kind` as the encoded frame publishes it: `(holdHeads, holdWanted)`.
fn published_hold(app: &mut App, kind: &str) -> (u32, u32) {
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let section = envelope
        .payload_as_snapshot()
        .expect("a snapshot")
        .population()
        .expect("the population section");
    for row in section.populations().expect("populations").iter() {
        for order in row.bandOrders().into_iter().flatten() {
            if order.kind() == Some(kind) {
                return (order.holdHeads(), order.holdWanted());
            }
        }
    }
    panic!("no {kind} order on the wire");
}

/// **THE FOOD ORDER'S KEEP-UP CREW IS NEVER TAKEN BY ANOTHER ORDER'S KITTED REFILL**: a chief's band
/// with sleds and no gathering kit, a High stone order and a Normal food order, and hands for the
/// food order's hold crew and a few over. The food order's published `holdHeads` is its
/// `holdWanted`; handed to the player, the stone order's kitted reach takes the hands first.
#[test]
fn a_short_bands_food_keep_up_crew_is_filled_before_a_stone_orders_kitted_refill() {
    use bevy::prelude::UVec2;
    use core_sim::{BandEquipment, Tile, TileRegistry};

    let (mut app, band) = world();
    {
        let mut handle = app.world.resource_mut::<LaborConfigHandle>();
        let mut config = (*handle.0).clone();
        config.band_orders.ordered_kinds = vec![FOOD.to_string(), "stone".to_string()];
        handle.0 = std::sync::Arc::new(config);
    }
    // Rock under the camp for the stone order, and a stock of sleds with no gathering kit.
    let camp: UVec2 = {
        let tile = app
            .world
            .get::<PopulationCohort>(band)
            .unwrap()
            .current_tile;
        app.world.get::<Tile>(tile).unwrap().position
    };
    let rock = app
        .world
        .resource::<TileRegistry>()
        .index(camp.x, camp.y)
        .unwrap();
    app.world.get_mut::<Tile>(rock).unwrap().terrain = sim_schema::TerrainType::AlpineMountain;
    {
        let mut equipment = app.world.get_mut::<BandEquipment>(band).unwrap();
        *equipment = BandEquipment::default();
        equipment.stock("sled", 30, "plain", None);
    }
    for (kind, priority) in [
        (FOOD, SourcePriority::Normal),
        ("stone", SourcePriority::High),
    ] {
        app.world
            .get_mut::<LaborAllocation>(band)
            .unwrap()
            .orders
            .insert(
                kind.to_string(),
                BandOrder {
                    target: 1000,
                    priority,
                    owner: OrderOwner::Chief,
                },
            );
    }
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .last_material_need
        .insert("stone".to_string(), NEED);
    set_larder(&mut app, band, NEED);

    // Plenty of hands: learn the food order's hold crew.
    let (_, wanted) = published_hold(&mut app, FOOD);
    assert!(
        wanted > 0,
        "**LIVENESS**: the food order wants a keep-up crew"
    );
    let (stone_heads, stone_wanted, ..) = app
        .world
        .get::<LaborAllocation>(band)
        .unwrap()
        .order_crew("stone");
    assert!(
        stone_heads > 0 && stone_wanted > 0,
        "**LIVENESS**: the stone order digs"
    );

    // Hands for the stone order's kitted keep-up (pass 1b), the food hold crew and two over, which
    // the sleds' kitted refill would take.
    let working = stone_wanted + wanted + 2;
    app.world.get_mut::<PopulationCohort>(band).unwrap().working = scalar_from_f32(working as f32);
    // Twice: the chief's food budget deducts the dig rows' LAST staffing, and the first restaff on
    // the smaller crew still reads the one the plenty of hands gave them (the stone order's refill
    // now spreads over the stock above the stand's floor, so that last crew is a large one).
    core_sim::staffing::restaff_band(&mut app.world, band);
    core_sim::staffing::restaff_band(&mut app.world, band);
    let (held, wanted) = published_hold(&mut app, FOOD);
    // The published `holdWanted` counts every listed row at its full hold crew, the crossing row included: the one row
    // the deal held partly (the last job reached, which takes the leftover hands). Only that row may be short.
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    let short_rows: Vec<(String, u32)> = allocation
        .assignments
        .iter()
        .filter_map(|row| {
            let key = core_sim::keep_on_hand::source_key(&row.target)?;
            (allocation.order_rows.get(&key).map(String::as_str) == Some(FOOD)
                && row.staffing.total() < row.staffing.hold_crew)
                .then(|| (key, row.staffing.hold_crew - row.staffing.total()))
        })
        .collect();
    let free_hands = core_sim::BandWorkforce::resolve(
        app.world.get::<PopulationCohort>(band),
        Some(allocation),
        app.world.get::<core_sim::BandBench>(band),
    )
    .idle();
    assert!(
        short_rows.is_empty() || free_hands == 0,
        "a band with a partly staffed row has no free hands: {short_rows:?}, {free_hands} free"
    );
    let missing: u32 = short_rows.iter().map(|(_, missing)| missing).sum();
    assert_eq!(
        held + missing,
        wanted,
        "the chief's food keep-up crew is full but for the crossing row: {held} of {wanted}, {missing} missing"
    );
}

/// A band with few hands: the chief's head budget.
const FEW_HANDS: f32 = 12.0;

#[test]
fn a_chief_lists_only_as_many_sources_as_his_hands_cover_so_the_best_one_gets_a_crew() {
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let spread = chief_rows(&app, band, FOOD);
    let spread_wanted = app
        .world
        .get::<LaborAllocation>(band)
        .unwrap()
        .order_crew(FOOD)
        .3;
    assert!(
        spread.len() > FEW_HANDS as usize,
        "**LIVENESS**: with many hands the short larder lists more sources than the few-handed band has hands ({})",
        spread.len()
    );

    // The same band down to a few hands, from a clean slate.
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        allocation.assignments.clear();
        allocation.last_yields.clear();
        allocation.order_rows.clear();
        allocation.keep_shares.clear();
    }
    set_larder_with_hands(&mut app, band, NEED, FEW_HANDS);
    let few = chief_rows(&app, band, FOOD);
    assert!(
        !few.is_empty(),
        "**LIVENESS**: the chief still lists sources"
    );
    assert!(
        few.len() < spread.len(),
        "fewer hands list fewer sources: {} vs {}",
        few.len(),
        spread.len()
    );
    let crews: Vec<u32> = few.iter().map(|row| row.3).collect();
    assert!(
        crews.iter().sum::<u32>() <= FEW_HANDS as u32,
        "no more heads than hands: {crews:?}"
    );
    // **Gear first**: with no baskets on the shelf the bench's gear order is dealt before any steady crew and takes
    // the hands, so no row is staffed this turn. The premise this test used to state (a bare hand on the best source)
    // is gone; what the listing still states is the steady crew each listed source is sized to.
    let listed: Vec<u32> = {
        let allocation = app.world.get::<LaborAllocation>(band).unwrap();
        allocation
            .assignments
            .iter()
            .filter(|row| {
                source_key(&row.target).is_some_and(|key| {
                    allocation.order_rows.get(&key).map(String::as_str) == Some(FOOD)
                })
            })
            .map(|row| row.staffing.reach_crew)
            .collect()
    };
    assert!(
        listed.iter().any(|crew| *crew > 1),
        "the best source is listed at a steady crew of more than one head: {listed:?} (staffed {crews:?})"
    );
    assert!(
        few.iter()
            .all(|row| spread.iter().any(|kept| kept.0 == row.0)),
        "the sources listed are the best ones of the longer listing"
    );
    // The shortfall still reads the whole want.
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert!(allocation.keep_unlisted_heads[FOOD] > 0);
    let wanted = allocation.order_crew(FOOD).3 + allocation.keep_unlisted_heads[FOOD];
    assert!(
        wanted >= spread_wanted.min(FEW_HANDS as u32),
        "the order still asks for the full want: {wanted}"
    );
}

/// The hands the bench claims in the test below.
const BENCH_CLAIM: u32 = 12;

/// **THE CHIEF'S HEAD BUDGET LEAVES THE HANDS A BUILD-TOOL ORDER CLAIMS** (an order for the chief's own row
/// gear is priced per listed source instead, `each_listed_source_pays_the_crafters_of_the_gear_its_harvesters_lack`):
/// with the bench's crew dealt out of the pool (`crew_dealt`, the staffing's own figure) he lists fewer sources than the same band lists
/// with no bench, and fewer heads (the source that crosses the budget is still listed, so the sum may
/// overshoot the hands left by that one source). **Heads are the listed steady crews** (`reach_crew`), not the heads
/// staffed this turn: with gear first the bench's crew is dealt ahead of every steady crew, so a beside-the-bench row can
/// stand at fewer staffed heads or more depending on the turn, while the crews the listing sizes are what the budget fixes.
#[test]
fn the_chiefs_head_budget_leaves_the_hands_a_build_tool_order_claims() {
    const HANDS: f32 = FEW_HANDS * 2.0;
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 1000);
    set_larder_with_hands(&mut app, band, NEED, HANDS);
    let without_bench = chief_rows(&app, band, FOOD);
    let without_bench_heads = listed_heads(&app, band, FOOD);
    assert!(
        without_bench.len() > 2,
        "**LIVENESS**: the chief lists sources with no bench ({})",
        without_bench.len()
    );
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        allocation.assignments.clear();
        allocation.last_yields.clear();
        allocation.order_rows.clear();
        allocation.keep_shares.clear();
    }
    let mut bench = core_sim::BandBench::default();
    let mut order = core_sim::BenchOrder::new("hoes", 1);
    order.crew = core_sim::BenchCrew {
        at_tool: 0,
        by_hand: BENCH_CLAIM,
    };
    bench.orders.push(order);
    app.world.entity_mut(band).insert(bench);
    set_larder_with_hands(&mut app, band, NEED, HANDS);
    let with_bench = chief_rows(&app, band, FOOD);
    assert!(
        !with_bench.is_empty(),
        "**LIVENESS**: the chief still lists sources beside a bench"
    );
    assert!(
        with_bench.len() < without_bench.len(),
        "the bench's claim shrinks the roster: {} vs {}",
        with_bench.len(),
        without_bench.len()
    );
    let with_bench_heads = listed_heads(&app, band, FOOD);
    assert!(
        with_bench_heads < without_bench_heads,
        "the listed crews are smaller beside a bench: {with_bench_heads} vs {without_bench_heads}"
    );
}

/// The builders the declared builds ask for in the test below.
const BUILD_ASK: u32 = 12;

/// **THE CHIEF'S HEAD BUDGET LEAVES THE BUILDERS THE DECLARED BUILDS ASK FOR** (`FoodInputs::build_heads`,
/// the published caps, read before the turn's staffing clears the crews): the same band lists fewer
/// sources beside builds that ask for hands.
#[test]
fn the_chiefs_head_budget_leaves_the_builders_the_declared_builds_ask_for() {
    const HANDS: f32 = FEW_HANDS * 2.0;
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 1000);
    set_larder_with_hands(&mut app, band, NEED, HANDS);
    let without_builds = chief_rows(&app, band, FOOD);
    assert!(
        without_builds.len() > 2,
        "**LIVENESS**: the chief lists sources with no build ({})",
        without_builds.len()
    );
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        allocation.assignments.clear();
        allocation.last_yields.clear();
        allocation.order_rows.clear();
        allocation.keep_shares.clear();
        allocation.build_crews.push((
            core_sim::BuildSource::Patch(bevy::prelude::UVec2::new(0, 0)),
            core_sim::BuildCrew {
                cap: BUILD_ASK,
                ..core_sim::BuildCrew::default()
            },
        ));
    }
    set_larder_with_hands(&mut app, band, NEED, HANDS);
    let with_builds = chief_rows(&app, band, FOOD);
    assert!(
        !with_builds.is_empty(),
        "**LIVENESS**: the chief still lists sources beside the builds"
    );
    assert!(
        with_builds.len() < without_builds.len(),
        "the builds' ask shrinks the roster: {} vs {}",
        with_builds.len(),
        without_builds.len()
    );
}

/// The `bandOrders` row for `kind` as the capture publishes it, through the encoded frame.
fn published_order_state(app: &mut App, kind: &str) -> sim_schema::BandOrderState {
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let decoded = sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame");
    decoded
        .populations
        .iter()
        .flat_map(|cohort| cohort.band_orders.iter())
        .find(|order| order.kind == kind)
        .cloned()
        .unwrap_or_else(|| panic!("no {kind} order on the wire"))
}

/// How far into the stock above the floor the want in the test below reaches. Every known source
/// is a candidate and a far one needs many porters per unit brought home, so a want near the whole
/// reach would need more hands than the band has; a small share stays within them.
const SHARE_OF_THE_STOCK_ABOVE_THE_FLOOR: f32 = 0.1;

/// **A FULL PATCH IS ASKED FOR ITS STOCK ABOVE THE FLOOR, NOT ONLY ITS REGROWTH**: what every patch
/// near camp can be asked (the order's reach) is above what they regrow at the floor (the published
/// `sustainable`, which keeps meaning regrowth only), and a want between the two is not land-bound.
#[test]
fn a_full_patch_above_its_floor_is_asked_for_more_than_its_regrowth() {
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 100_000);
    set_larder(&mut app, band, NEED);
    let (regrowth, asked) = {
        let allocation = app.world.get::<LaborAllocation>(band).unwrap();
        (
            allocation.keep_sustainable[FOOD],
            allocation.keep_reach[FOOD]
                .gives
                .expect("food sources are bounded"),
        )
    };
    assert!(
        asked > regrowth * 1.2,
        "**LIVENESS**: the stock above the floor adds to what the patches can be asked: {asked} vs {regrowth}"
    );

    // A want between what the patches regrow and what they can be asked: refill over ten turns.
    let between = regrowth + (asked - regrowth) * SHARE_OF_THE_STOCK_ABOVE_THE_FLOOR;
    let target = ((between - NEED) * 10.0 / NEED).ceil() as u32 + 1;
    set_target(&mut app, band, FOOD, target);
    set_larder(&mut app, band, NEED);
    let reach = app.world.get::<LaborAllocation>(band).unwrap().keep_reach[FOOD];
    assert!(
        reach.want > regrowth,
        "**LIVENESS**: the want is past the regrowth: {} vs {regrowth}",
        reach.want
    );
    let order = published_order_state(&mut app, FOOD);
    assert!(
        reach.gives.expect("food sources are bounded") > reach.want,
        "the patches can be asked for the want, so the land is not what holds it up"
    );
    assert!(
        (order.sustainable - regrowth).abs() < 1e-3,
        "sustainable stays regrowth only"
    );
}

/// **THIN LAND IS SAID TO BE THIN**: a want far past what every patch near camp can be asked
/// publishes `limit = "land"`, never more hands wanted than the band has, and what the sites give.
#[test]
fn a_want_past_what_the_land_gives_publishes_land_capped_at_the_pool() {
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 1_000_000);
    set_larder_with_hands(&mut app, band, NEED, FEW_HANDS);
    let order = published_order_state(&mut app, FOOD);
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    let reach = allocation.keep_reach[FOOD];
    assert_eq!(order.limit, "land");
    assert!(
        order.refill_wanted <= allocation.order_pool,
        "the hands wanted ({}) never exceed the band's staffable pool ({})",
        order.refill_wanted,
        allocation.order_pool
    );
    assert!(order.refill_wanted > 0, "**LIVENESS**: hands are wanted");
    let gives = reach.gives.expect("food sources are bounded");
    assert!(gives > 0.0, "**LIVENESS**: the land gives something");
    assert!(
        (order.land_gives - gives).abs() < 1e-3,
        "land_gives is the sum of the sites' caps: {} vs {gives}",
        order.land_gives
    );
    assert!(reach.want > gives, "the want is past what the land gives");
}

/// **A ROW THE PLAYER HANDS TO THE CHIEF IS NEVER DELETED BY HIS MANAGING PASS** (#904): a hunt row
/// whose herd is no candidate (the herd's species is made a carnivore, which the chief never hunts)
/// stays listed under the order for several passes, then a release returns it.
#[test]
fn a_hunt_row_handed_over_that_is_no_candidate_stays_listed_in_reserve() {
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let (key, ..) = chief_rows(&app, band, FOOD)
        .into_iter()
        .find(|row| row.0.starts_with("h:"))
        .expect("**LIVENESS**: the chief hunts");
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        release_row(&mut allocation, &key);
        assert!(!allocation.handed_rows.contains(&key));
    }
    {
        let id = key.trim_start_matches("h:").to_string();
        let mut registry = app.world.resource_mut::<core_sim::HerdRegistry>();
        let herd = registry
            .herds
            .iter_mut()
            .find(|herd| herd.id == id)
            .expect("the herd");
        herd.species = CARNIVORE_SPECIES.to_string();
    }
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        core_sim::keep_on_hand::claim_row(&mut allocation, &key, FOOD);
    }
    for _ in 0..3 {
        core_sim::staffing::restaff_band(&mut app.world, band);
        let allocation = app.world.get::<LaborAllocation>(band).unwrap();
        assert!(
            allocation
                .assignments
                .iter()
                .any(|row| source_key(&row.target).as_deref() == Some(key.as_str())),
            "the handed row survives the chief's pass"
        );
        assert_eq!(
            allocation.order_rows.get(&key).map(String::as_str),
            Some(FOOD),
            "and stays listed under the order"
        );
        assert!(allocation.handed_rows.contains(&key));
    }
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    let row = allocation
        .assignments
        .iter()
        .find(|row| source_key(&row.target).as_deref() == Some(key.as_str()))
        .unwrap();
    assert_eq!(row.staffing.total(), 0, "in reserve: nobody is sent");
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        release_row(&mut allocation, &key);
        assert!(!allocation.handed_rows.contains(&key));
        assert!(!allocation.order_rows.contains_key(&key));
    }
}

// ---------------------------------------------------------------------------------------------
// A pasture-fed pen's float-dust hay need is NO need (the dust tolerance at the one seam).
// ---------------------------------------------------------------------------------------------

/// One penned herd's demand for fodder, per biomass, per turn.
const PEN_FODDER_RATE: f32 = 0.10;
/// The seated pen's biomass: demand is `PEN_FODDER_RATE x PEN_BIOMASS`.
const PEN_BIOMASS: f32 = 200.0;
const PEN_CAPACITY: f32 = 4000.0;
const PEN_WILD_R: f32 = 0.35;
const PEN_BODY_MASS: f32 = 2.0;
/// The hay in the store while the order is read: a finite stock either way.
const HAY_ON_HAND: f32 = 40.0;
/// Hands tending the pen.
const PEN_KEEPERS: u32 = 4;
/// The pasture's intake short of the pen's demand by half the dust tolerance: the need left is dust.
const HALF_DUST_FACTOR: f32 = 0.5;

/// Seat one corralled, tamed herd on the band's own tile, a hunt row tending it, the pasture
/// feeding it `intake`, run the real labor pass, and return the fodder order as the encoded frame
/// publishes it: `(hasConsumers, onHand, draw)`.
fn pen_order_on_the_wire(intake_short_by: f32) -> (bool, f32, f32) {
    let (mut app, band) = world();
    let tile = {
        let current = app
            .world
            .get::<PopulationCohort>(band)
            .unwrap()
            .current_tile;
        app.world.get::<core_sim::Tile>(current).unwrap().position
    };
    let demand = PEN_FODDER_RATE * PEN_BIOMASS;
    {
        let ladder = core_sim::LadderConfig::builtin();
        let mut herd = core_sim::Herd::new(
            "pen_dust".to_string(),
            "Pen".to_string(),
            core_sim::SizeClass::Small,
            vec![tile],
            PEN_BIOMASS,
            PEN_CAPACITY,
            PEN_FODDER_RATE,
            PEN_WILD_R,
            PEN_BODY_MASS,
            core_sim::shipped::root_standing(core_sim::shipped::animal()),
        );
        let faction = app.world.get::<PopulationCohort>(band).unwrap().faction;
        herd.tame_outright(faction, &ladder);
        assert!(herd.corral_at(tile, &ladder), "the species can be penned");
        herd.footprint_intake = demand - intake_short_by;
        let mut registry = app.world.resource_mut::<core_sim::HerdRegistry>();
        registry.herds.clear();
        registry.herds.push(herd);
    }
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
        cohort.working = scalar_from_f32(MANY_HANDS);
        cohort
            .stores
            .set(core_sim::FODDER, scalar_from_f32(HAY_ON_HAND));
    }
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        allocation.assignments.clear();
        allocation.assignments.push(core_sim::LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: Some(PEN_KEEPERS),
            staffing: Default::default(),
            target: LaborTarget::Hunt {
                fauna_id: "pen_dust".to_string(),
                floor: DEFAULT_ESCAPEMENT_FLOOR,
                move_with_herd: false,
                leave_kill: false,
            },
            workers: PEN_KEEPERS,
            kit: None,
            priority: SourcePriority::Normal,
        });
    }
    set_target(&mut app, band, FODDER, 10);
    bevy::ecs::system::RunSystemOnce::run_system_once(
        &mut app.world,
        core_sim::advance_labor_allocation,
    );
    let (consumers, on_hand, draw, _) = published_order(&mut app, FODDER);
    (consumers, on_hand, draw)
}

/// **A band whose pens are wholly pasture-fed has no hay consumer, and its fodder order does not
/// publish millions of turns of cover off float dust.** Control: a pen that really draws hay
/// publishes a consumer, its draw, and a finite turns figure.
#[test]
fn a_pasture_fed_pen_publishes_no_hay_consumer_and_no_absurd_cover() {
    let dust = core_sim::MATERIAL_DUST_UNITS * HALF_DUST_FACTOR;
    let (consumers, on_hand, draw) = pen_order_on_the_wire(dust);
    assert!(!consumers, "a dust need is no consumer");
    assert_eq!(draw, 0.0, "a dust need is no draw");
    assert_eq!(on_hand, 0.0, "and no turns of cover are read off it");

    let (consumers, on_hand, draw) = pen_order_on_the_wire(PEN_FODDER_RATE * PEN_BIOMASS);
    assert!(
        consumers,
        "**LIVENESS**: a pen that draws hay is a consumer"
    );
    assert!(draw > 0.0);
    assert!(
        on_hand > 0.0 && on_hand.is_finite() && on_hand <= HAY_ON_HAND / draw * 1.01,
        "a finite turns figure, got {on_hand} over a draw of {draw}"
    );
}

/// **THE CHIEF LISTS ONLY PATCHES HIS CREW WOULD TAKE SOMETHING FROM.** Foraging is site-bound, so a
/// patch still at the wild rung on ground that is not a gathering site yields nothing and is no
/// candidate; a gathering site still is. The control is a patch off the sites inside the apron: it
/// is there (the precondition) and never listed.
#[test]
fn the_chief_lists_no_off_site_wild_patch_and_still_lists_a_gathering_site() {
    let (mut app, band) = world_with_sites(false);
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let camp = {
        let cohort = app.world.get::<PopulationCohort>(band).unwrap();
        app.world
            .get::<core_sim::Tile>(cohort.current_tile)
            .unwrap()
            .position
    };
    let (width, wrap) = {
        let registry = app.world.resource::<core_sim::TileRegistry>();
        (
            registry.width,
            app.world
                .resource::<SimulationConfig>()
                .map_topology
                .wrap_horizontal,
        )
    };
    let range = app
        .world
        .resource::<LaborConfigHandle>()
        .get()
        .band_work_range;
    let sites = app.world.resource::<core_sim::FoodSiteRegistry>();
    let in_reach: Vec<bevy::prelude::UVec2> = app
        .world
        .resource::<core_sim::ForageRegistry>()
        .patches
        .keys()
        .copied()
        .filter(|tile| {
            core_sim::grid_utils::hex_distance_wrapped(camp, *tile, width, wrap) <= range
        })
        .collect();
    let off_site = in_reach
        .iter()
        .filter(|tile| !sites.is_site(**tile))
        .count();
    let on_site = in_reach.iter().filter(|tile| sites.is_site(**tile)).count();
    assert!(
        off_site > 0 && on_site > 0,
        "precondition: the camp has both kinds of patch in reach ({off_site} off-site, {on_site} on)"
    );
    let listed: Vec<bevy::prelude::UVec2> = chief_rows(&app, band, FOOD)
        .into_iter()
        .filter_map(|row| {
            let (x, y) = row.0.strip_prefix("f:")?.split_once(',')?;
            Some(bevy::prelude::UVec2::new(x.parse().ok()?, y.parse().ok()?))
        })
        .collect();
    assert!(
        !listed.is_empty(),
        "**LIVENESS**: the chief still lists a gathering site"
    );
    let sites = app.world.resource::<core_sim::FoodSiteRegistry>();
    for tile in &listed {
        assert!(
            sites.is_site(*tile),
            "the chief lists an off-site wild patch at {tile:?}"
        );
    }
}

// ---------------------------------------------------------------------------------------------
// A band shaped like Saltmarsh: a thin larder, a declared build on off-site wild ground, a chief's
// forage rows on sites.
// ---------------------------------------------------------------------------------------------

/// The hands the band fields: every one of them is spoken for in the live case.
const SALTMARSH_HANDS: f32 = 32.0;
/// A larder a turn or two deep, so the food order is falling and food-first fires.
const THIN_LARDER: f32 = NEED * 2.0;
/// The chief's food target, in turns: far above the larder.
const SALTMARSH_TARGET: u32 = 20;

/// One forage row as the encoded frame carries it.
#[derive(Debug)]
struct FrameRow {
    x: u32,
    y: u32,
    workers: u32,
    hold: u32,
    useful: u32,
    reach: u32,
    order_kind: String,
}

/// What the encoded frame says about the band's forage rows, patches and food order.
#[derive(Debug)]
struct Frame {
    rows: Vec<FrameRow>,
    /// `(x, y, build_blocked_reason)` per patch row.
    patches: Vec<(u32, u32, String)>,
    /// The food order's published `(holdHeads, refillHeads)`.
    food_heads: (u32, u32),
    /// The hands staffed on every row (any kind) the food order lists.
    food_staffed: u32,
}

fn encoded_frame(app: &mut App) -> Frame {
    use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let snap = envelope.payload_as_snapshot().expect("a snapshot");
    let cohorts = snap
        .population()
        .and_then(|section| section.populations())
        .expect("the cohort list");
    let mut rows = Vec::new();
    let mut food_heads = (0, 0);
    let mut food_staffed = 0;
    for cohort in cohorts.iter() {
        for order in cohort.bandOrders().into_iter().flatten() {
            if order.kind() == Some(FOOD) {
                food_heads = (order.holdHeads(), order.refillHeads());
            }
        }
        for row in cohort.laborAssignments().into_iter().flatten() {
            if row.orderKind() == Some(FOOD) {
                food_staffed += row.workers();
            }
            if row.kind().unwrap_or_default() == "forage" {
                rows.push(FrameRow {
                    x: row.targetX(),
                    y: row.targetY(),
                    workers: row.workers(),
                    hold: row.holdCrew(),
                    useful: row.usefulCrew(),
                    reach: row.reachCrew(),
                    order_kind: row.orderKind().unwrap_or_default().to_string(),
                });
            }
        }
    }
    let patches = snap
        .subsistence()
        .and_then(|section| section.foragePatches())
        .map(|list| {
            list.iter()
                .map(|patch| {
                    (
                        patch.x(),
                        patch.y(),
                        patch.buildBlockedReason().unwrap_or_default().to_string(),
                    )
                })
                .collect()
        })
        .unwrap_or_default();
    Frame {
        rows,
        patches,
        food_heads,
        food_staffed,
    }
}

/// Stage the Saltmarsh shape and return `(app, band, the off-site patch)`.
fn saltmarsh() -> (App, Entity, bevy::prelude::UVec2) {
    let (mut app, band) = world_with_sites(false);
    let (band_tile, faction) = {
        let cohort = app.world.get::<PopulationCohort>(band).unwrap();
        (
            app.world
                .get::<core_sim::Tile>(cohort.current_tile)
                .unwrap()
                .position,
            cohort.faction,
        )
    };
    let work_range = app
        .world
        .resource::<LaborConfigHandle>()
        .get()
        .band_work_range;
    let (width, wrap) = {
        let config = app.world.resource::<SimulationConfig>();
        (config.grid_size.x, config.map_topology.wrap_horizontal)
    };
    let mut nearby: Vec<bevy::prelude::UVec2> = app
        .world
        .resource::<core_sim::ForageRegistry>()
        .patches
        .keys()
        .copied()
        .filter(|tile| {
            core_sim::grid_utils::hex_distance_wrapped(band_tile, *tile, width, wrap) <= work_range
        })
        .collect();
    nearby.sort_by_key(|tile| (tile.y, tile.x));
    let off_site = *nearby.first().expect("a patch in range");
    // Every other patch in range is a site; the staged one is not.
    let mut sites: Vec<core_sim::FoodSiteEntry> = app
        .world
        .resource::<core_sim::FoodSiteRegistry>()
        .sites()
        .iter()
        .filter(|site| site.position != off_site)
        .cloned()
        .collect();
    let template = sites.first().cloned().expect("a site");
    for tile in nearby.iter().filter(|tile| **tile != off_site) {
        if !sites.iter().any(|site| site.position == *tile) {
            let mut site = template.clone();
            site.position = *tile;
            sites.push(site);
        }
    }
    app.world
        .resource_mut::<core_sim::FoodSiteRegistry>()
        .set_sites(sites);
    {
        let mut ledger = app
            .world
            .resource_mut::<core_sim::DiscoveryProgressLedger>();
        for id in [
            core_sim::CULTIVATION_DISCOVERY_ID,
            core_sim::SEED_SELECTION_DISCOVERY_ID,
            core_sim::WORKED_LAND_DISCOVERY_ID,
        ] {
            ledger.add_progress(faction, id, core_sim::scalar_one());
        }
    }
    set_target(&mut app, band, FOOD, SALTMARSH_TARGET);
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        allocation.assignments.push(core_sim::LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: None,
            staffing: Default::default(),
            target: LaborTarget::Forage {
                tile: off_site,
                floor: DEFAULT_ESCAPEMENT_FLOOR,
                species: None,
                take_species: TakeSelection::EVERYTHING,
            },
            workers: 0,
            kit: None,
            priority: SourcePriority::Normal,
        });
        assert!(allocation.declare_build(
            core_sim::BuildSource::Patch(off_site),
            core_sim::BuildJob::Climb(core_sim::shipped::plant_tended()),
        ));
    }
    set_larder_with_hands(&mut app, band, THIN_LARDER, SALTMARSH_HANDS);
    (app, band, off_site)
}

/// **A FORAGE ROW ON GROUND THAT REFUSES GATHERING IS DEALT NO GATHERERS**, on the encoded frame: a
/// band shaped like Saltmarsh (32 hands, a thin larder, the chief's food order falling) holds a player
/// row and a declared Tended build on an off-site wild patch. The row's hold, reach and useful crews
/// read nothing (they read 12 / 12 / 12 before the staffing read the gather seam), and the chief's
/// rows on the sites around it are still dealt hands.
#[test]
fn a_forage_row_on_ground_that_refuses_gathering_is_dealt_no_gatherers() {
    let (mut app, _band, off_site) = saltmarsh();
    let frame = encoded_frame(&mut app);
    let off = frame
        .rows
        .iter()
        .find(|row| row.x == off_site.x && row.y == off_site.y)
        .expect("the player's row on the off-site patch is on the wire");
    assert_eq!(
        (off.workers, off.hold, off.reach, off.useful),
        (0, 0, 0, 0),
        "off-site wild ground takes nothing, so it is dealt no gatherers: {off:?}"
    );
    let on_sites: u32 = frame
        .rows
        .iter()
        .filter(|row| row.order_kind == FOOD)
        .map(|row| row.workers)
        .sum();
    assert_eq!(
        frame.food_heads.0 + frame.food_heads.1,
        frame.food_staffed,
        "the food order's heads (hold + refill) are the hands its rows are staffed: {frame:?}"
    );
    for row in frame.rows.iter().filter(|row| row.order_kind == FOOD) {
        assert!(
            row.useful >= row.workers,
            "a chief row's published useful crew covers the hands it is dealt: {row:?}"
        );
    }
    assert!(
        on_sites > 0,
        "**LIVENESS**: the chief's rows on the gathering sites are staffed: {:?}",
        frame.rows
    );
    assert!(
        frame
            .patches
            .iter()
            .any(|(x, y, _)| (*x, *y) == (off_site.x, off_site.y)),
        "the off-site patch is published"
    );
}

// ---------------------------------------------------------------------------------------------
// The chief's food ranking: net per hand after the walk, then what the source gives, then key.
// ---------------------------------------------------------------------------------------------

/// Hexes past the apron the far patch stands: the walk is priced, never refused.
const FAR_PAST_THE_APRON: u32 = 2;
/// Flesh keeps this many turns (`demographics_config.json` -> `keeping.classes`); a walk this long
/// lands none of it.
const FLESH_SHELF_TURNS: u32 = 4;

type Distance = Box<dyn Fn(bevy::prelude::UVec2) -> u32>;

/// How far the staged band's local range reaches in the tests that put the chief's food past the apron.
/// The chief only picks sites inside the band's local range (`supply_network_config.reach_tiles`), so a
/// fixture that wants him walking to far ground gives the band the range to reach it.
const A_WIDE_LOCAL_RANGE: u32 = 12;

/// Widen the band's local range (all three tiers, which validation keeps ordered) to
/// [`A_WIDE_LOCAL_RANGE`].
fn widen_the_local_range(app: &mut App) {
    let mut handle = app
        .world
        .resource_mut::<core_sim::SupplyNetworkConfigHandle>();
    let mut config = (*handle.0).clone();
    config.reach_tiles = A_WIDE_LOCAL_RANGE;
    config.reach_tiles_with_messengers = A_WIDE_LOCAL_RANGE;
    config.reach_tiles_in_tribe = A_WIDE_LOCAL_RANGE;
    handle.0 = std::sync::Arc::new(config);
}

/// The camp's hex distance function over the world's wrap, and the apron.
fn distance_and_range(app: &App, band: Entity) -> (Distance, u32) {
    let camp = {
        let cohort = app.world.get::<PopulationCohort>(band).unwrap();
        app.world
            .get::<core_sim::Tile>(cohort.current_tile)
            .unwrap()
            .position
    };
    let (width, wrap) = {
        let registry = app.world.resource::<core_sim::TileRegistry>();
        (
            registry.width,
            app.world
                .resource::<SimulationConfig>()
                .map_topology
                .wrap_horizontal,
        )
    };
    let range = app
        .world
        .resource::<LaborConfigHandle>()
        .get()
        .band_work_range;
    (
        Box::new(move |tile| core_sim::grid_utils::hex_distance_wrapped(camp, tile, width, wrap)),
        range,
    )
}

/// **THE APRON IS NO GATE**: a band whose only food sources stand past `band_work_range` still gets
/// a chief row on them (the walk lowers their net per hand, it does not remove them).
#[test]
fn a_band_whose_only_food_is_past_the_apron_gets_a_chief_row_on_it() {
    let (mut app, band) = world();
    widen_the_local_range(&mut app);
    let (distance, range) = distance_and_range(&app, band);
    app.world
        .resource_mut::<core_sim::HerdRegistry>()
        .herds
        .clear();
    let far_patches = {
        let mut forage = app.world.resource_mut::<core_sim::ForageRegistry>();
        forage
            .patches
            .retain(|tile, _| distance(*tile) >= range + FAR_PAST_THE_APRON);
        forage.patches.len()
    };
    assert!(
        far_patches > 0,
        "**LIVENESS**: the world has patches past the apron"
    );
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    assert!(
        !chief_rows(&app, band, FOOD).is_empty(),
        "the chief lists a row on ground past the apron"
    );
}

/// **THE WALK LOWERS NET PER HAND**: two identical patches, one inside the apron and one past it;
/// the near one is the head of the chief's ranking.
#[test]
fn a_near_source_is_ranked_over_an_equally_productive_far_one() {
    use bevy::prelude::UVec2;
    let (mut app, band) = world();
    let (distance, range) = distance_and_range(&app, band);
    app.world
        .resource_mut::<core_sim::HerdRegistry>()
        .herds
        .clear();
    let (near, far) = {
        let mut forage = app.world.resource_mut::<core_sim::ForageRegistry>();
        let mut tiles: Vec<UVec2> = forage.patches.keys().copied().collect();
        tiles.sort_by_key(|tile| (distance(*tile), tile.y, tile.x));
        let near = *tiles
            .iter()
            .find(|tile| distance(**tile) <= range)
            .expect("**LIVENESS**: a patch inside the apron");
        let far = *tiles
            .iter()
            .rev()
            .find(|tile| distance(**tile) >= range + FAR_PAST_THE_APRON)
            .expect("**LIVENESS**: a patch past the apron");
        let template = forage.patches.get(&near).unwrap().clone();
        forage.patches.insert(far, template);
        forage
            .patches
            .retain(|tile, _| *tile == near || *tile == far);
        (near, far)
    };
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let shares: Vec<UVec2> = app
        .world
        .get::<LaborAllocation>(band)
        .unwrap()
        .keep_shares
        .iter()
        .filter(|(kind, _)| kind == FOOD)
        .map(|(_, share)| share.tile)
        .collect();
    assert_eq!(
        shares.first(),
        Some(&near),
        "the near patch ranks first (far {far:?}): {shares:?}"
    );
}

/// **A SOURCE THE FOOD WOULD ROT ON THE WAY FROM IS NO CANDIDATE**: the one herd the chief hunts is
/// stood past the apron. A walk shorter than flesh's shelf life lands its packs (it is listed); a walk
/// of the shelf life lands none of it (it is not). No distance lever is involved: spoilage is the bound.
#[test]
fn a_flesh_herd_whose_walk_outlasts_the_shelf_life_is_no_candidate() {
    use bevy::prelude::UVec2;
    let (mut app, band) = world();
    widen_the_local_range(&mut app);
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let (key, ..) = chief_rows(&app, band, FOOD)
        .into_iter()
        .find(|row| row.0.starts_with("h:"))
        .expect("**LIVENESS**: the chief hunts a herd");
    let id = key.trim_start_matches("h:").to_string();
    // Flat ground at a hex a turn: the walk past the apron is one turn a hex.
    common::flatten_land(&mut app.world);
    common::set_foot_pace(&mut app.world, 1);
    let (distance, range) = distance_and_range(&app, band);
    let (width, height) = {
        let registry = app.world.resource::<core_sim::TileRegistry>();
        (registry.width, registry.height)
    };
    let tile_at = |walk_turns: u32| -> UVec2 {
        (0..height)
            .flat_map(|y| (0..width).map(move |x| UVec2::new(x, y)))
            .find(|tile| distance(*tile) == range + walk_turns)
            .expect("a tile at that distance")
    };
    let listed_at = |app: &mut App, walk_turns: u32| -> bool {
        let at = tile_at(walk_turns);
        {
            let mut herds = app.world.resource_mut::<core_sim::HerdRegistry>();
            let mut kept: Vec<_> = herds
                .herds
                .iter()
                .filter(|herd| herd.id == id)
                .cloned()
                .collect();
            kept[0].current_pos = at;
            herds.herds = kept;
        }
        app.world
            .resource_mut::<core_sim::ForageRegistry>()
            .patches
            .clear();
        set_larder(app, band, NEED);
        chief_rows(app, band, FOOD).iter().any(|row| row.0 == key)
    };
    assert!(
        listed_at(&mut app, FLESH_SHELF_TURNS - 1),
        "**LIVENESS**: past the apron, with a walk flesh survives, the herd is listed"
    );
    assert!(
        !listed_at(&mut app, FLESH_SHELF_TURNS),
        "a walk as long as flesh keeps lands nothing, so the herd is no candidate"
    );
}

// ---------------------------------------------------------------------------------------------
// The food a band can reach in its own stores counts toward the food order
// ---------------------------------------------------------------------------------------------

/// The shipped storage pit's branch.
fn pit_branch() -> core_sim::BranchId {
    core_sim::BranchId::new("food_stores")
}

/// Dig a finished pit owned by `band` on `tile` and hold `turns` of the band's need in it as dry food.
fn pit_holding_turns(app: &mut App, band: Entity, tile: bevy::prelude::UVec2, turns: f32) {
    let ladder = app.world.resource::<core_sim::LadderConfigHandle>().get();
    let faction = app.world.get::<PopulationCohort>(band).unwrap().faction;
    let owner = *app.world.get::<core_sim::BandId>(band).unwrap();
    let rung = core_sim::RungId::new(pit_branch(), "storage_pit");
    let (base, width) = core_sim::tile_rung_span(rung, &ladder);
    let mut registry = app
        .world
        .resource_mut::<core_sim::TileImprovementRegistry>();
    let pit = registry.place_owned(
        tile,
        pit_branch(),
        faction,
        Some(core_sim::tile_improvement::StoreOwner::Band(owner)),
        &ladder,
    );
    pit.set_position(base + width, &ladder);
    registry
        .get_mut(tile, pit_branch())
        .expect("the pit stands")
        .contents
        .add_aged("dry", scalar_from_f32(turns * NEED), 10);
}

/// The tile the band stands on.
fn band_tile(app: &App, band: Entity) -> bevy::prelude::UVec2 {
    let at = app
        .world
        .get::<PopulationCohort>(band)
        .unwrap()
        .current_tile;
    app.world.get::<core_sim::Tile>(at).unwrap().position
}

/// A tile past the supply reach from the band, still on the map.
fn tile_out_of_reach(app: &App, band: Entity) -> bevy::prelude::UVec2 {
    let reach = app
        .world
        .resource::<core_sim::SupplyNetworkConfigHandle>()
        .get()
        .reach_tiles;
    let here = band_tile(app, band);
    bevy::prelude::UVec2::new(here.x + reach + 1, here.y)
}

/// A food order of `target` turns, a larder of `larder_turns`, and a pit of `pit_turns` (none when
/// zero; out of the band's reach when `out_of_reach`), as the encoded frame publishes the order.
fn food_order_with(
    larder_turns: f32,
    pit_turns: f32,
    target: u32,
    out_of_reach: bool,
) -> sim_schema::BandOrderState {
    let (mut app, band) = world();
    app.update();
    set_target(&mut app, band, FOOD, target);
    set_larder(&mut app, band, larder_turns * NEED);
    if pit_turns > 0.0 {
        let at = if out_of_reach {
            tile_out_of_reach(&app, band)
        } else {
            band_tile(&app, band)
        };
        pit_holding_turns(&mut app, band, at, pit_turns);
    }
    core_sim::staffing::restaff_band(&mut app.world, band);
    published_order_state(&mut app, FOOD)
}

const A_TARGET: u32 = 40;
const LARDER_TURNS: f32 = 21.0;
const PIT_TURNS: f32 = 15.0;

/// **THE PIT IS THE BAND'S FOOD**: the wire's on-hand reads larder plus the pit in reach, in turns.
#[test]
fn a_pit_in_reach_counts_toward_the_food_orders_turns_on_hand() {
    let without = food_order_with(LARDER_TURNS, 0.0, A_TARGET, false);
    let with = food_order_with(LARDER_TURNS, PIT_TURNS, A_TARGET, false);
    assert!(
        (without.on_hand - LARDER_TURNS).abs() < 0.05,
        "liveness: the larder alone reads its turns ({})",
        without.on_hand
    );
    assert!(
        (with.on_hand - (LARDER_TURNS + PIT_TURNS)).abs() < 0.05,
        "larder + pit read together ({})",
        with.on_hand
    );
}

/// A pit the band cannot reach is not its food.
#[test]
fn a_pit_out_of_reach_is_not_counted() {
    let near = food_order_with(LARDER_TURNS, PIT_TURNS, A_TARGET, false);
    let far = food_order_with(LARDER_TURNS, PIT_TURNS, A_TARGET, true);
    assert!(
        near.on_hand > far.on_hand + 1.0,
        "liveness: in reach counts"
    );
    assert!(
        (far.on_hand - LARDER_TURNS).abs() < 0.05,
        "out of reach reads the larder alone ({})",
        far.on_hand
    );
}

/// With larder + pit at the target the chief stops refilling: the steady crew the order wants falls against the
/// same band with an empty pit. **The premise this test used to state is gone**: a listed row's steady crew is its whole
/// share (`reach_crew == hold_crew`), so the published refill part is nothing below the target as well, and what falls at
/// the target is the steady crew itself (the want is the draw alone, no deficit on top).
#[test]
fn with_larder_and_pit_at_the_target_the_chief_stops_refilling() {
    let empty = food_order_with(LARDER_TURNS, 0.0, A_TARGET, false);
    let full = food_order_with(
        LARDER_TURNS,
        A_TARGET as f32 - LARDER_TURNS,
        A_TARGET,
        false,
    );
    assert!(
        empty.hold_wanted > 0,
        "liveness: the band below its target wants a steady crew"
    );
    assert_eq!(
        empty.refill_wanted + full.refill_wanted,
        0,
        "the steady crew is the whole share: no refill part is published"
    );
    assert!(
        full.hold_wanted < empty.hold_wanted,
        "at the target the want is the draw alone, so the steady crew falls ({} vs {})",
        full.hold_wanted,
        empty.hold_wanted
    );
    assert!(full.hold_wanted > 0, "the keep-up crew still works");
}

/// Fodder is unchanged by a pit of food.
#[test]
fn fodder_on_hand_ignores_the_food_in_a_pit() {
    let fodder_on_hand = |pit: bool| {
        let (mut app, band) = world();
        app.update();
        pens(&mut app, band, NEED);
        set_larder(&mut app, band, LARDER_TURNS * NEED);
        if pit {
            let at = band_tile(&app, band);
            pit_holding_turns(&mut app, band, at, PIT_TURNS);
        }
        core_sim::staffing::restaff_band(&mut app.world, band);
        published_order_state(&mut app, FODDER).on_hand
    };
    assert_eq!(fodder_on_hand(false), fodder_on_hand(true));
}

/// Leadership counts the food order as met when larder + pit reach the target and not on the larder
/// alone; the proposal trigger's falling reading shares the figure.
#[test]
fn leadership_counts_the_food_order_met_when_larder_and_pit_reach_the_target() {
    let (mut app, band) = world();
    app.update();
    set_target(&mut app, band, FOOD, A_TARGET);
    set_larder(&mut app, band, LARDER_TURNS * NEED);
    let wellbeing = app
        .world
        .resource::<core_sim::WellbeingConfigHandle>()
        .get();
    let cohort = app.world.get::<PopulationCohort>(band).unwrap();
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    let pit_food = (A_TARGET as f32 - LARDER_TURNS) * NEED;
    let met = |stored: f32| {
        core_sim::judge_leader(
            &wellbeing.leadership,
            Some(allocation),
            cohort,
            None,
            0.0,
            0,
            stored,
        )
        .reading
        .met_orders
    };
    assert_eq!(met(0.0), 0, "the larder alone is under the target");
    assert_eq!(met(pit_food), 1, "larder + pit meet it");
    let falling =
        |stored: f32| core_sim::food_orders::food_order_is_falling(cohort, allocation, stored);
    assert!(
        falling(0.0) || allocation.order_take(FOOD) >= NEED,
        "liveness: below target with no take reads falling"
    );
    assert!(!falling(pit_food), "at the target it is not falling");
}

// ---------------------------------------------------------------------------------------------
// One site at a time: the order a source belongs to is re-read, and a build site is filled first
// ---------------------------------------------------------------------------------------------

const A_BUILD: &str = "plant:tended";

fn forage_target(tile: bevy::prelude::UVec2) -> LaborTarget {
    LaborTarget::Forage {
        tile,
        floor: DEFAULT_ESCAPEMENT_FLOOR,
        species: None,
        take_species: TakeSelection::EVERYTHING,
    }
}

fn site_key(tile: bevy::prelude::UVec2) -> String {
    format!("f:{},{}", tile.x, tile.y)
}

fn crew_on(app: &App, band: Entity, tile: bevy::prelude::UVec2) -> u32 {
    app.world
        .get::<LaborAllocation>(band)
        .unwrap()
        .assignments
        .iter()
        .find(|row| source_key(&row.target).as_deref() == Some(site_key(tile).as_str()))
        .map_or(0, |row| row.staffing.total())
}

/// **A ROW FILED UNDER THE OTHER ORDER IS RE-FILED BY WHAT THE LAND GIVES** (the live Duskmere defect: a
/// tile giving food 0.13 a biomass against hay 0.003 was stamped fodder once and kept its one head).
#[test]
fn a_row_filed_under_fodder_whose_land_gives_food_is_refiled_and_its_crew_follows_the_land() {
    let (mut app, band) = world();
    let tiles = gathering_tiles(&mut app, band, 1);
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        allocation.set_staffed_row(forage_target(tiles[0]), None, None);
        allocation
            .order_rows
            .insert(site_key(tiles[0]), FODDER.to_string());
    }
    set_target(&mut app, band, FODDER, 10);
    set_larder(&mut app, band, NEED);
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert_eq!(
        allocation
            .order_rows
            .get(&site_key(tiles[0]))
            .map(String::as_str),
        Some(FOOD),
        "the order a source belongs to is re-read every pass"
    );
    assert!(
        crew_on(&app, band, tiles[0]) > 1,
        "**LIVENESS**: the crew follows what the land gives, not the fodder order's one head"
    );
}

/// **A BAND WITH NO HAY EATERS KEEPS NO STAFFED FODDER ROWS**: a sown hay Field gives more fodder than
/// food, and with nothing drawing on hay the fodder order lists nothing.
#[test]
fn a_band_with_no_fodder_consumers_lists_no_fodder_rows() {
    let (mut app, band) = world();
    let tiles = gathering_tiles(&mut app, band, 1);
    sow_hay(&mut app, tiles[0]);
    set_target(&mut app, band, FODDER, 10);
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    assert!(
        chief_rows(&app, band, FODDER).is_empty(),
        "no pens, no hay need, no fodder rows: {:?}",
        chief_rows(&app, band, FODDER)
    );
}

/// **A SITE WHERE NOTHING CAN BE GATHERED GETS BUILDERS AND NO HARVEST ROW** (B2).
#[test]
fn a_site_nothing_can_be_gathered_from_has_no_harvest_row() {
    let (mut app, band) = world_with_sites(false);
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let sites: Vec<bevy::prelude::UVec2> = app
        .world
        .resource::<core_sim::FoodSiteRegistry>()
        .sites()
        .iter()
        .map(|site| site.position)
        .collect();
    let off_site = {
        let forage = app.world.resource::<core_sim::ForageRegistry>();
        forage
            .patches
            .iter()
            .filter(|(tile, patch)| !sites.contains(tile) && !patch.is_cultivated())
            .map(|(tile, _)| *tile)
            .min_by_key(|tile| (tile.y, tile.x))
            .expect("an off-site wild patch")
    };
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .declare_build(
            core_sim::BuildSource::Patch(off_site),
            core_sim::BuildJob::Climb(A_BUILD.parse::<core_sim::RungId>().unwrap()),
        );
    set_larder(&mut app, band, NEED);
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert!(
        !allocation
            .keep_build_sites
            .contains_key(&site_key(off_site)),
        "a site nothing can be gathered from states no harvest crew"
    );
    assert!(
        !allocation.order_rows.contains_key(&site_key(off_site)),
        "and the chief lists no harvest row there"
    );
}

/// **NO BIG BANG**: the full harvest crew of a build site never draws the patch below its floor.
#[test]
fn a_build_sites_harvest_crew_never_draws_the_patch_below_its_floor() {
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let tile = chief_rows(&app, band, FOOD)
        .into_iter()
        .filter_map(|row| {
            let (x, y) = row.0.strip_prefix("f:")?.split_once(',')?;
            Some(bevy::prelude::UVec2::new(x.parse().ok()?, y.parse().ok()?))
        })
        .next()
        .expect("a chief row");
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .declare_build(
            core_sim::BuildSource::Patch(tile),
            core_sim::BuildJob::Climb(A_BUILD.parse::<core_sim::RungId>().unwrap()),
        );
    for _ in 0..8 {
        set_larder(&mut app, band, NEED);
        core_sim::run_turn(&mut app);
        let patch = app
            .world
            .resource::<core_sim::ForageRegistry>()
            .patch(tile)
            .cloned()
            .expect("the patch");
        assert!(
            patch.biomass + 1e-3 >= DEFAULT_ESCAPEMENT_FLOOR * patch.carrying_capacity,
            "the floor holds: {} of {}",
            patch.biomass,
            patch.carrying_capacity
        );
    }
}

/// A band of one hand: the build site's row takes it and the build is left short of its builders.
const ONE_HAND: f32 = 1.0;

/// **THE NEXT BUILD IS PROPOSED ONLY WHEN EVERY BUILD UNDERWAY HAS ITS BUILDERS AND, ON A FORAGEABLE SITE,
/// ITS FULL HARVEST CREW** (B4): with the site's harvest crew stated and unmet no proposal stands;
/// once it is met (here by dropping the statement) one does.
#[test]
fn no_further_build_is_proposed_while_a_build_sites_harvest_crew_is_short() {
    let (mut app, band) = world();
    app.world
        .resource_mut::<core_sim::DiscoveryProgressLedger>()
        .add_progress(
            core_sim::FactionId(0),
            core_sim::CULTIVATION_DISCOVERY_ID,
            core_sim::scalar_one(),
        );
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let id = *app.world.get::<core_sim::BandId>(band).unwrap();
    core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
    let offered_before = app
        .world
        .resource::<core_sim::chief_proposals::ChiefProposalBook>()
        .current(id)
        .is_some();
    assert!(
        offered_before,
        "**LIVENESS**: a falling chief with new ground to cultivate proposes it"
    );
    // A build underway on a forageable site whose harvest crew the band cannot field: no hands.
    let tile = chief_rows(&app, band, FOOD)
        .into_iter()
        .filter_map(|row| {
            let (x, y) = row.0.strip_prefix("f:")?.split_once(',')?;
            Some(bevy::prelude::UVec2::new(x.parse().ok()?, y.parse().ok()?))
        })
        .next()
        .expect("a chief row");
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .declare_build(
            core_sim::BuildSource::Patch(tile),
            core_sim::BuildJob::Climb(A_BUILD.parse::<core_sim::RungId>().unwrap()),
        );
    set_larder_with_hands(&mut app, band, NEED, ONE_HAND);
    core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    let short = allocation
        .build_crews
        .iter()
        .any(|(_, crew)| crew.total() < crew.cap);
    assert!(
        short,
        "liveness: the build underway is short of what it can take: {:?}",
        allocation.build_crews
    );
    assert!(
        app.world
            .resource::<core_sim::chief_proposals::ChiefProposalBook>()
            .current(id)
            .is_none(),
        "no second build while the first site is short of its harvest crew"
    );
}

/// The tile of the first chief food row, and the crew it holds.
fn first_food_site(app: &App, band: Entity) -> bevy::prelude::UVec2 {
    chief_rows(app, band, FOOD)
        .into_iter()
        .filter_map(|row| {
            let (x, y) = row.0.strip_prefix("f:")?.split_once(',')?;
            Some(bevy::prelude::UVec2::new(x.parse().ok()?, y.parse().ok()?))
        })
        .next()
        .expect("a chief row")
}

/// The crew the published frame holds on the forage row at `tile` for the band.
fn published_crew(app: &mut App, tile: bevy::prelude::UVec2) -> u32 {
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let decoded = sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame");
    decoded
        .populations
        .iter()
        .flat_map(|cohort| cohort.labor_assignments.iter())
        .find(|row| row.kind == "forage" && row.target_x == tile.x && row.target_y == tile.y)
        .map_or(0, |row| row.workers)
}

/// **B3: WHEN THE IMPROVEMENT COMPLETES THE SITE'S HARVEST CREW STAYS FULL** - the crew the build site
/// held while it was under construction is still on the improved tile the passes after it completes
/// (the improved site ranks first on what a hand brings home), read off the published frame.
#[test]
fn a_completed_build_sites_harvest_crew_does_not_fall_back_to_the_wants_one_head() {
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let tile = first_food_site(&app, band);
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .declare_build(
            core_sim::BuildSource::Patch(tile),
            core_sim::BuildJob::Climb(A_BUILD.parse::<core_sim::RungId>().unwrap()),
        );
    set_larder(&mut app, band, NEED);
    let building = published_crew(&mut app, tile);
    assert!(
        building > 1,
        "**LIVENESS**: a full crew works the site: {building}"
    );
    // The build completes: the patch stands at the rung and the declaration is gone.
    {
        let ladder = app.world.resource::<core_sim::LadderConfigHandle>().get();
        let mut forage = app.world.resource_mut::<core_sim::ForageRegistry>();
        let patch = forage.patches.get_mut(&tile).expect("the patch");
        patch.set_ladder_position(A_FIELD, &ladder);
    }
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .builds
        .clear();
    for _ in 0..2 {
        set_larder(&mut app, band, NEED);
    }
    let finished = published_crew(&mut app, tile);
    assert!(
        finished >= building,
        "the improved site's crew rises or holds, never falls back: {building} -> {finished}"
    );
}

/// The grid width of the test map.
const WIDTH: u32 = 80;
/// Hexes out at which a fresh-plant pack (shelf life 8 turns) walked from past the 2-tile apron lands
/// nothing: 2 + 8.
const FAR_ENOUGH_TO_ROT: u32 = 10;

/// **A BUILD SITE WHOSE TAKE ROTS ON THE WALK IS NO CANDIDATE**, so it is given no harvest crew ahead of the
/// ranking (`food_orders::candidate_of_site` drops a source whose `net_units_per_hand` is not above zero,
/// and only candidates are marked `build_site`).
#[test]
fn a_build_site_whose_take_rots_on_the_walk_gets_no_harvest_crew() {
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let camp = {
        let cohort = app.world.get::<PopulationCohort>(band).unwrap();
        app.world
            .get::<core_sim::Tile>(cohort.current_tile)
            .unwrap()
            .position
    };
    // The farthest patch: far enough that a pack of fresh plant (8 turns) lands nothing.
    let far = app
        .world
        .resource::<core_sim::ForageRegistry>()
        .patches
        .keys()
        .copied()
        .max_by_key(|tile| core_sim::grid_utils::hex_distance_wrapped(camp, *tile, WIDTH, true))
        .expect("a patch");
    // The premise: the walk outlasts a fresh plant's shelf life (8 turns past the 2-tile apron).
    assert!(
        core_sim::grid_utils::hex_distance_wrapped(camp, far, WIDTH, true) >= FAR_ENOUGH_TO_ROT,
        "**LIVENESS**: the farthest patch is past the point its basket rots on the walk"
    );
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .declare_build(
            core_sim::BuildSource::Patch(far),
            core_sim::BuildJob::Climb(A_BUILD.parse::<core_sim::RungId>().unwrap()),
        );
    set_larder(&mut app, band, NEED);
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    // Liveness of the premise: the chief lists nothing there (the source lands nothing).
    assert!(
        !allocation.order_rows.contains_key(&site_key(far)),
        "a far site that lands nothing is no candidate"
    );
    assert!(
        !allocation.keep_build_sites.contains_key(&site_key(far)),
        "and states no harvest crew"
    );
}

/// Strip the band's shelf of `item`, then (when `units > 0`) stock `units` of it.
fn set_shelf(app: &mut App, band: Entity, item: &str, units: u32) {
    let mut kit = app.world.get_mut::<core_sim::BandEquipment>(band).unwrap();
    let held = kit.count_of(item);
    kit.take_units(item, held);
    if units > 0 {
        kit.stock(item, units, "plain", None);
    }
}

/// The gear a chief's foragers lack in the tests below.
const BASKETS: &str = "baskets";
/// Baskets on the shelf enough to arm every hand a fixture deals.
const BASKETS_FOR_EVERY_HAND: u32 = 400;

/// **A LISTED ROW'S STEADY CREW IS ITS WHOLE SHARE, BUILD SITE OR NOT** (`KeepShare::hold` is the full share on every
/// listed row, struck with every head armed): the order's draw no longer splits a plain row's crew into a hold part
/// and a refill part. This test used to pin the opposite on its control (the draw capped a plain row's hold); that
/// premise is gone with the steady-crew rule.
#[test]
fn a_listed_rows_steady_crew_is_its_whole_share_a_build_site_or_not() {
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    // The patch listed last: the rows before it have used the draw.
    let tile = chief_rows(&app, band, FOOD)
        .into_iter()
        .filter_map(|row| {
            let (x, y) = row.0.strip_prefix("f:")?.split_once(',')?;
            Some(bevy::prelude::UVec2::new(x.parse().ok()?, y.parse().ok()?))
        })
        .next_back()
        .expect("a chief row");
    let share = |app: &App| {
        app.world
            .get::<LaborAllocation>(band)
            .unwrap()
            .keep_shares
            .iter()
            .find(|(kind, share)| kind == FOOD && share.tile == tile)
            .map(|(_, share)| share.clone())
            .expect("the patch is listed")
    };
    let plain = share(&app);
    assert!(
        plain.take > 0.0,
        "**LIVENESS**: the plain row is listed with a share"
    );
    assert!(
        (plain.hold - plain.take).abs() < 1e-3,
        "a plain row holds its whole share ({} of {})",
        plain.hold,
        plain.take
    );
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .declare_build(
            core_sim::BuildSource::Patch(tile),
            core_sim::BuildJob::Climb(A_BUILD.parse::<core_sim::RungId>().unwrap()),
        );
    set_larder(&mut app, band, NEED);
    let site = share(&app);
    assert!(
        (site.hold - site.take).abs() < 1e-3,
        "a build site holds its full share: {} of {}",
        site.hold,
        site.take
    );
}

/// **THE WANTED HARVEST CREW IS CAPPED AT WHAT THE DEAL CAN SEAT**: the staffing's apply limits
/// `keep_build_sites` to the row's reach crew, and a site with no staffed row keeps its ask.
#[test]
fn the_wanted_site_crew_is_capped_at_the_crew_the_deal_seats() {
    let (mut app, band) = world();
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let tile = first_food_site(&app, band);
    let absent = site_key(bevy::prelude::UVec2::new(u32::MAX - 1, u32::MAX - 1));
    const SEATS: u32 = 2;
    const ASK: u32 = SEATS + 3;
    let mut allocation = app.world.get::<LaborAllocation>(band).unwrap().clone();
    let row = allocation
        .assignments
        .iter_mut()
        .find(|row| source_key(&row.target) == Some(site_key(tile)))
        .expect("the listed row");
    row.staffing.reach_crew = SEATS;
    allocation.keep_build_sites.insert(site_key(tile), ASK);
    allocation.keep_build_sites.insert(absent.clone(), ASK);
    allocation.cap_keep_build_sites();
    assert_eq!(allocation.keep_build_sites[&site_key(tile)], SEATS);
    assert_eq!(
        allocation.keep_build_sites[&absent], ASK,
        "**CONTROL**: a site with no staffed row keeps its ask"
    );
}

/// The sources the chief lists under the food order with `HANDS` hands, a bench order for `recipe`
/// claiming `claim` crafters (none when `claim` is 0), and `baskets` baskets on the shelf.
fn roster_with(recipe: &str, claim: u32, baskets: u32) -> Vec<(String, f32, bool, u32)> {
    const HANDS: f32 = FEW_HANDS * 2.0;
    let (mut app, band) = world();
    set_shelf(&mut app, band, BASKETS, baskets);
    set_target(&mut app, band, FOOD, 1000);
    {
        let mut bench = core_sim::BandBench::default();
        if claim > 0 {
            let mut order = core_sim::BenchOrder::new(recipe, 1);
            order.crew = core_sim::BenchCrew {
                at_tool: 0,
                by_hand: claim,
            };
            // An order seats the crafters it claims (one short of its inputs seats nobody and is priced in full).
            order.crew_cap = claim;
            bench.orders.push(order);
        }
        app.world.entity_mut(band).insert(bench);
    }
    set_larder_with_hands(&mut app, band, NEED, HANDS);
    chief_rows(&app, band, FOOD)
}

/// **EACH LISTED SOURCE PAYS THE CRAFTERS OF THE GEAR ITS HARVESTERS LACK**: with the shelf bare of
/// baskets the same hands list fewer patches than with every hand armed.
#[test]
fn each_listed_source_pays_the_crafters_of_the_gear_its_harvesters_lack() {
    let armed = roster_with(BASKETS, 0, BASKETS_FOR_EVERY_HAND);
    let bare = roster_with(BASKETS, 0, 0);
    assert!(
        armed.len() > 2,
        "**LIVENESS**: the chief lists sources with every hand armed ({})",
        armed.len()
    );
    assert!(
        bare.len() < armed.len(),
        "the unarmed harvesters' crafters come off the budget: {} listed bare, {} armed",
        bare.len(),
        armed.len()
    );
    assert!(!bare.is_empty(), "the best source is still listed");
}

/// **AN ORDER FOR THE ROW GEAR IS NOT NETTED OFF THE POOL A SECOND TIME**: a basket order claiming
/// crafters beside armed harvesters (nothing to craft) leaves the roster as it is with no order, and
/// beside bare ones it is not charged again (the order's seated crafters cover the
/// listing's own bill, so the roster is no smaller than with no order). The control is a build-tool order (hoes), whose claim shrinks the roster.
#[test]
fn a_row_gear_order_is_priced_by_the_listing_and_a_build_tool_order_is_netted_off_the_pool() {
    let none = roster_with(BASKETS, 0, BASKETS_FOR_EVERY_HAND);
    let row_gear = roster_with(BASKETS, BENCH_CLAIM, BASKETS_FOR_EVERY_HAND);
    assert_eq!(
        row_gear.len(),
        none.len(),
        "a basket order's claim does not shrink the roster of armed harvesters"
    );
    let build_tool = roster_with("hoes", BENCH_CLAIM, BASKETS_FOR_EVERY_HAND);
    assert!(
        build_tool.len() < none.len(),
        "**CONTROL**: a hoe order's claim comes off the pool ({} vs {})",
        build_tool.len(),
        none.len()
    );
    let bare = roster_with(BASKETS, 0, 0);
    let bare_with_order = roster_with(BASKETS, BENCH_CLAIM, 0);
    assert!(
        bare_with_order.len() >= bare.len(),
        "an order already making the gear is not charged a second time: {} with the order, {} without",
        bare_with_order.len(),
        bare.len()
    );
    assert!(
        bare_with_order.len() <= none.len(),
        "the unarmed harvesters still cost what the armed ones do not: {} with the order, {} armed",
        bare_with_order.len(),
        none.len()
    );
}

/// **SHORT OF FOOD HAS NOTHING TO DO WITH WHO OWNS IT**: a led band whose player released the food order
/// is still short of food, so its food rows are crewed before a closer stone order's rows take the hands.
#[test]
fn a_released_food_order_still_reads_short_and_its_rows_are_crewed_before_stone() {
    use bevy::prelude::UVec2;
    use core_sim::keep_on_hand::release_order;
    use core_sim::{BandEquipment, Tile, TileRegistry};

    let (mut app, band) = world();
    {
        let mut handle = app.world.resource_mut::<LaborConfigHandle>();
        let mut config = (*handle.0).clone();
        config.band_orders.ordered_kinds = vec![FOOD.to_string(), "stone".to_string()];
        handle.0 = std::sync::Arc::new(config);
    }
    let camp: UVec2 = {
        let tile = app
            .world
            .get::<PopulationCohort>(band)
            .unwrap()
            .current_tile;
        app.world.get::<Tile>(tile).unwrap().position
    };
    let rock = app
        .world
        .resource::<TileRegistry>()
        .index(camp.x, camp.y)
        .unwrap();
    app.world.get_mut::<Tile>(rock).unwrap().terrain = sim_schema::TerrainType::AlpineMountain;
    {
        let mut equipment = app.world.get_mut::<BandEquipment>(band).unwrap();
        *equipment = BandEquipment::default();
        equipment.stock("sled", 30, "plain", None);
    }
    for (kind, priority) in [
        (FOOD, SourcePriority::Normal),
        ("stone", SourcePriority::Normal),
    ] {
        app.world
            .get_mut::<LaborAllocation>(band)
            .unwrap()
            .orders
            .insert(
                kind.to_string(),
                BandOrder {
                    target: 1000,
                    priority,
                    owner: OrderOwner::Chief,
                },
            );
    }
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .last_material_need
        .insert("stone".to_string(), NEED);
    // A larder well below the target, and nothing coming in.
    set_larder(&mut app, band, NEED);
    let food_rows = chief_rows(&app, band, FOOD);
    assert!(
        !food_rows.is_empty(),
        "**LIVENESS**: the chief lists food sites"
    );
    let (_, stone_wanted, ..) = app
        .world
        .get::<LaborAllocation>(band)
        .unwrap()
        .order_crew("stone");
    assert!(
        stone_wanted > 0,
        "**LIVENESS**: the stone order wants hands"
    );

    // Both orders sit in one priority group, so the tiers alone decide who is dealt first.
    // The player releases the food order: its rows become his, the stone order stays the chief's.
    release_order(
        &mut app.world.get_mut::<LaborAllocation>(band).unwrap(),
        FOOD,
    );
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        allocation.last_yields.clear();
    }
    // Hands for the released rows' crews only, so stone takes them all unless food is read as short.
    let released_crew: u32 = food_rows.iter().map(|row| row.3).sum::<u32>().max(1);
    set_hands(&mut app, band, released_crew as f32);
    core_sim::staffing::restaff_band(&mut app.world, band);
    core_sim::staffing::restaff_band(&mut app.world, band);

    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert!(
        allocation.food_short,
        "a band short of food reads short whoever owns the order"
    );
    let food_heads: u32 = allocation
        .assignments
        .iter()
        .filter(|row| {
            source_key(&row.target).is_some_and(|key| food_rows.iter().any(|f| f.0 == key))
        })
        .map(|row| row.staffing.total())
        .sum();
    assert!(
        food_heads > 0,
        "the released food rows are crewed before stone takes the hands (got {food_heads} of {released_crew})"
    );
}

// ---------------------------------------------------------------------------------------------
// The food order is judged on the steady income, not on last turn's landing
// ---------------------------------------------------------------------------------------------

/// Turns the far-posting band is watched: long enough for its parties to walk out and for loads to
/// come home more than once.
const DELIVERY_CYCLE_TURNS: u32 = 30;
/// A food-order target no fixture reaches, so the verdict turns on income against draw.
const UNREACHABLE_TARGET: u32 = 1000;
/// The share of the steady income the fixtures set the draw at: income clearly above the draw.
const DRAW_UNDER_THE_STEADY_INCOME: f32 = 0.5;

fn food_verdict_falls(app: &App, band: Entity) -> bool {
    core_sim::food_orders::food_order_is_falling(
        app.world.get::<PopulationCohort>(band).unwrap(),
        app.world.get::<LaborAllocation>(band).unwrap(),
        0.0,
    )
}

/// A band fed by far patches alone, whose food comes home in loads.
#[test]
fn a_delivery_in_loads_never_reads_falling() {
    let (mut app, band) = world();
    widen_the_local_range(&mut app);
    let (distance, range) = distance_and_range(&app, band);
    app.world
        .resource_mut::<core_sim::HerdRegistry>()
        .herds
        .clear();
    app.world
        .resource_mut::<core_sim::ForageRegistry>()
        .patches
        .retain(|tile, _| distance(*tile) >= range + FAR_PAST_THE_APRON);
    set_target(&mut app, band, FOOD, UNREACHABLE_TARGET);
    set_larder(&mut app, band, NEED);

    let mut turns_judged = 0;
    let mut landings_under_the_draw = 0;
    for turn in 0..DELIVERY_CYCLE_TURNS {
        set_larder(&mut app, band, MANY_HANDS);
        core_sim::run_turn(&mut app);
        let allocation = app.world.get::<LaborAllocation>(band).unwrap();
        let listed: Vec<usize> = (0..allocation.assignments.len())
            .filter(|index| {
                allocation.row_order(&allocation.assignments[*index].target) == Some(FOOD)
            })
            .collect();
        let steady: f32 = listed
            .iter()
            .map(|index| allocation.last_yields[*index].eaten_realized())
            .sum();
        let landed: f32 = listed
            .iter()
            .map(|index| allocation.last_yields[*index].actual)
            .sum();
        if steady <= 0.0 {
            continue;
        }
        let draw = steady * DRAW_UNDER_THE_STEADY_INCOME;
        {
            let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
            cohort.last_food_need = draw;
            cohort
                .stores
                .reset_food("fresh_plant", scalar_from_f32(draw));
        }
        turns_judged += 1;
        landings_under_the_draw += u32::from(landed < draw);
        assert!(
            !food_verdict_falls(&app, band),
            "turn {turn}: steady {steady} over a draw of {draw} (landed {landed}) is not falling"
        );
    }
    assert!(turns_judged > 0, "**LIVENESS**: the far rows pay");
    assert!(
        landings_under_the_draw > 0,
        "**LIVENESS**: some turns land less than the draw ({turns_judged} judged)"
    );
}

/// The yield row of a source that brings in `realized` a turn and landed `actual` last turn.
fn paying(realized: f32, actual: f32) -> core_sim::SourceYield {
    core_sim::SourceYield {
        realized,
        actual,
        eaten_fraction: 1.0,
        ..core_sim::SourceYield::ZERO
    }
}

/// Make the band's whole allocation one row the player's food order holds: `target`, `heads` on it,
/// paying `yields`.
fn one_food_row(
    app: &mut App,
    band: Entity,
    target: LaborTarget,
    heads: u32,
    yields: core_sim::SourceYield,
) {
    let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
    allocation.assignments.clear();
    allocation.last_yields.clear();
    allocation.order_rows.clear();
    // A need row is not a staffed row, so it is raised as a forage row and retargeted.
    allocation.set_staffed_row(forage_target(bevy::prelude::UVec2::ZERO), None, None);
    allocation.assignments[0].target = target.clone();
    allocation.assignments[0].workers = heads;
    allocation.assignments[0].staffing.kitted = heads;
    allocation
        .order_rows
        .insert(source_key(&target).expect("a source"), FOOD.to_string());
    allocation.orders.insert(
        FOOD.to_string(),
        BandOrder {
            target: UNREACHABLE_TARGET,
            priority: SourcePriority::Normal,
            owner: OrderOwner::Player,
        },
    );
    allocation.last_yields[0] = yields;
}

fn draw_of(app: &mut App, band: Entity, draw: f32) {
    let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
    cohort.last_food_need = draw;
    cohort
        .stores
        .reset_food("fresh_plant", scalar_from_f32(draw));
}

fn order_take_and_verdict(app: &App, band: Entity) -> (f32, bool) {
    let take = app
        .world
        .get::<LaborAllocation>(band)
        .unwrap()
        .order_take(FOOD);
    (take, food_verdict_falls(app, band))
}

#[test]
fn a_steady_income_under_the_draw_reads_falling() {
    let (mut app, band) = world();
    app.update();
    let tile = band_tile(&app, band);
    draw_of(&mut app, band, NEED);
    // A load bigger than the draw landed last turn; the rate it averages to is under the draw.
    one_food_row(
        &mut app,
        band,
        forage_target(tile),
        1,
        paying(NEED * 0.5, NEED * 3.0),
    );
    assert_eq!(order_take_and_verdict(&app, band), (NEED * 0.5, true));
}

/// A row stood down this turn keeps its caravan's forecast in `realized`; a kept herd nobody works
/// still pays its milk and eggs.
#[test]
fn an_uncrewed_row_adds_only_its_standing_food() {
    let (mut app, band) = world();
    app.update();
    let tile = band_tile(&app, band);
    draw_of(&mut app, band, NEED);
    one_food_row(
        &mut app,
        band,
        forage_target(tile),
        0,
        paying(NEED * 3.0, NEED * 3.0),
    );
    assert_eq!(order_take_and_verdict(&app, band), (0.0, true));

    let standing = NEED * 0.25;
    let herd = LaborTarget::Hunt {
        fauna_id: "kept".to_string(),
        floor: DEFAULT_ESCAPEMENT_FLOOR,
        move_with_herd: false,
        leave_kill: false,
    };
    let mut milk = paying(NEED * 3.0, standing);
    milk.standing = standing;
    one_food_row(&mut app, band, herd, 0, milk);
    assert_eq!(order_take_and_verdict(&app, band), (standing, true));
}

/// Between hunts a follow-the-herd row holds no hands and landed nothing: it counts at its herd's
/// long-run rate, in the verdict and in the short-of-food reading.
#[test]
fn a_need_fed_band_between_hunts_does_not_read_falling() {
    let (mut app, band) = world();
    app.update();
    let need_row = LaborTarget::Hunt {
        fauna_id: "followed".to_string(),
        floor: DEFAULT_ESCAPEMENT_FLOOR,
        move_with_herd: true,
        leave_kill: false,
    };
    let fed = |sustainable: f32| core_sim::SourceYield {
        sustainable,
        ..core_sim::SourceYield::ZERO
    };
    // Well over the draw plus the refill's share of the deficit.
    let plenty = NEED * UNREACHABLE_TARGET as f32;
    for (sustainable, falling) in [(plenty, false), (0.0, true)] {
        draw_of(&mut app, band, NEED);
        one_food_row(&mut app, band, need_row.clone(), 0, fed(sustainable));
        assert_eq!(order_take_and_verdict(&app, band), (sustainable, falling));
        core_sim::staffing::restaff_band(&mut app.world, band);
        assert_eq!(
            app.world.get::<LaborAllocation>(band).unwrap().food_short,
            falling,
            "sustainable {sustainable}"
        );
    }
}

/// The draw is the whole band's, so a hunt the player crews themself (listed by no order) counts in
/// the food order's take.
#[test]
fn a_player_crewed_food_row_counts_in_the_food_orders_take() {
    let (mut app, band) = world();
    app.update();
    let tile = band_tile(&app, band);
    draw_of(&mut app, band, NEED);
    let own = NEED * 0.5;
    one_food_row(&mut app, band, forage_target(tile), 1, paying(own, own));
    assert_eq!(order_take_and_verdict(&app, band), (own, true));

    let hunt = LaborTarget::Hunt {
        fauna_id: "players".to_string(),
        floor: DEFAULT_ESCAPEMENT_FLOOR,
        move_with_herd: false,
        leave_kill: false,
    };
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        allocation.set_staffed_row(hunt.clone(), None, None);
        allocation.assignments[1].workers = 1;
        allocation.assignments[1].staffing.kitted = 1;
        allocation.last_yields[1] = paying(NEED, NEED);
        assert_eq!(allocation.order_of_row(&hunt), None, "the player's row");
    }
    assert_eq!(order_take_and_verdict(&app, band), (own + NEED, false));
}

/// Hay brought in by a row the food order lists counts in the fodder order's take.
#[test]
fn hay_from_a_food_listed_row_counts_in_the_fodder_orders_take() {
    let (mut app, band) = world();
    app.update();
    let tile = band_tile(&app, band);
    let mut yields = paying(NEED, NEED);
    yields.fodder = HAY_NEED;
    one_food_row(&mut app, band, forage_target(tile), 1, yields);
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert_eq!(allocation.order_take(FODDER), HAY_NEED);
}

#[test]
fn the_published_food_take_is_the_steady_income() {
    let (mut app, band) = world();
    app.update();
    let tile = band_tile(&app, band);
    let mut yields = paying(NEED * 2.0, NEED * 7.0);
    yields.eaten_fraction = 0.5;
    one_food_row(&mut app, band, forage_target(tile), 2, yields);
    assert_eq!(published_order_state(&mut app, FOOD).take, NEED);
}

// ---------------------------------------------------------------------------------------------
// The chief stays with the patch he is already working among equally close ones.
// ---------------------------------------------------------------------------------------------

/// Equally near, equally rich patches the stickiness fixture lays down.
const EQUAL_PATCHES: usize = 4;
/// Real turns a steady food order is run for.
const STEADY_TURNS: usize = 8;
/// The biomass and capacity of each fixture patch: rich enough that one patch's cap covers a want.
const RICH_PATCH_STOCK: f32 = 100_000.0;
/// Working-age hands of the fixture band: few enough that its need is a want one patch covers.
const A_SMALL_BAND: f32 = 4.0;
/// The food order's target, in turns of the band's need: a want one rich patch covers.
const A_SMALL_FOOD_TARGET: u32 = 3;

/// The tiles the chief's food order has shares on this turn, in rank order.
fn food_share_tiles(app: &App, band: Entity) -> Vec<bevy::prelude::UVec2> {
    app.world
        .get::<LaborAllocation>(band)
        .unwrap()
        .keep_shares
        .iter()
        .filter(|(kind, _)| kind == FOOD)
        .map(|(_, share)| share.tile)
        .collect()
}

/// A world whose only food is [`EQUAL_PATCHES`] clones of one rich patch, all at one distance from
/// camp, with a small food order set.
fn equal_patch_world() -> (App, Entity, Vec<bevy::prelude::UVec2>, Vec<Vec<String>>) {
    use bevy::prelude::UVec2;
    let (mut app, band) = world();
    let (distance, _) = distance_and_range(&app, band);
    app.world
        .resource_mut::<core_sim::HerdRegistry>()
        .herds
        .clear();
    let tiles: Vec<UVec2> = {
        let mut forage = app.world.resource_mut::<core_sim::ForageRegistry>();
        let mut by_distance: std::collections::BTreeMap<u32, Vec<UVec2>> = Default::default();
        for tile in forage.patches.keys() {
            by_distance.entry(distance(*tile)).or_default().push(*tile);
        }
        let mut ring = by_distance
            .into_values()
            .find(|tiles| tiles.len() >= EQUAL_PATCHES)
            .expect("**LIVENESS**: the world has equally near patches");
        ring.sort_by_key(|tile| (tile.y, tile.x));
        ring.truncate(EQUAL_PATCHES);
        let mut template = forage.patches.get(&ring[0]).unwrap().clone();
        template.biomass = RICH_PATCH_STOCK;
        template.carrying_capacity = RICH_PATCH_STOCK;
        for tile in &ring {
            forage.patches.insert(*tile, template.clone());
        }
        forage.patches.retain(|tile, _| ring.contains(tile));
        ring
    };
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
        cohort.children = scalar_from_f32(0.0);
        cohort.elders = scalar_from_f32(0.0);
    }
    // The same ground and the same flora under every patch, so what one hand brings home is the same.
    let entities: Vec<Entity> = tiles
        .iter()
        .map(|at| {
            app.world
                .resource::<core_sim::TileRegistry>()
                .index(at.x, at.y)
                .expect("on the map")
        })
        .collect();
    let flora_of = |app: &App, entity: Entity| -> Vec<String> {
        let tile = app.world.get::<core_sim::Tile>(entity).unwrap();
        let flora = app.world.resource::<core_sim::FloraConfigHandle>().get();
        let labor = app.world.resource::<LaborConfigHandle>().get();
        let seed = app.world.resource::<SimulationConfig>().map_seed;
        core_sim::tile_flora_composition(&flora, &labor.forage, tile, seed)
            .iter()
            .map(|share| share.species.clone())
            .collect()
    };
    let originals: Vec<Vec<String>> = entities.iter().map(|e| flora_of(&app, *e)).collect();
    let (terrain, species): (_, Vec<String>) = {
        let tile = app.world.get::<core_sim::Tile>(entities[0]).unwrap();
        let flora = app.world.resource::<core_sim::FloraConfigHandle>().get();
        let labor = app.world.resource::<LaborConfigHandle>().get();
        let seed = app.world.resource::<SimulationConfig>().map_seed;
        (
            tile.terrain,
            core_sim::tile_flora_composition(&flora, &labor.forage, tile, seed)
                .iter()
                .map(|share| share.species.clone())
                .collect(),
        )
    };
    for entity in entities {
        let mut ground = app.world.get_mut::<core_sim::Tile>(entity).unwrap();
        ground.terrain = terrain;
        ground.flora_override = Some(species.clone());
    }
    // One gathering site, cloned under every patch.
    let template = app
        .world
        .resource::<core_sim::FoodSiteRegistry>()
        .sites()
        .iter()
        .find(|site| site.position == tiles[0])
        .cloned()
        .expect("**LIVENESS**: the first patch is a gathering site");
    let sites = tiles
        .iter()
        .map(|tile| {
            let mut site = template.clone();
            site.position = *tile;
            site
        })
        .collect();
    app.world
        .resource_mut::<core_sim::FoodSiteRegistry>()
        .set_sites(sites);
    set_target(&mut app, band, FOOD, A_SMALL_FOOD_TARGET);
    set_larder_with_hands(
        &mut app,
        band,
        NEED * A_SMALL_FOOD_TARGET as f32,
        A_SMALL_BAND,
    );
    (app, band, tiles, originals)
}

/// **EQUAL, RICH PATCHES AT ONE DISTANCE, A WANT ONE COVERS: THE SAME PATCH EVERY TURN.** A patch's
/// cap falls as a turn's take draws it down, so on the cap alone the chief hopped between patches.
#[test]
fn a_chief_keeps_gathering_the_patch_he_works_among_equally_close_ones() {
    let (mut app, band, _tiles, _) = equal_patch_world();
    let mut seen = Vec::new();
    for _ in 0..STEADY_TURNS {
        core_sim::run_turn(&mut app);
        let shares = food_share_tiles(&app, band);
        assert_eq!(shares.len(), 1, "one patch covers the want: {shares:?}");
        seen.push(shares[0]);
    }
    assert!(
        seen.iter().all(|tile| *tile == seen[0]),
        "the chief hopped between patches: {seen:?}"
    );
}

/// **A CLOSER PATCH STILL WINS OVER THE ONE HE WORKS.**
#[test]
fn a_closer_patch_still_wins_over_the_one_he_works_for_food() {
    let (mut app, band, tiles, _) = equal_patch_world();
    for _ in 0..3 {
        core_sim::run_turn(&mut app);
    }
    let worked = food_share_tiles(&app, band)[0];
    let (distance, _) = distance_and_range(&app, band);
    let closer = {
        let mut forage = app.world.resource_mut::<core_sim::ForageRegistry>();
        let template = forage.patches.get(&worked).unwrap().clone();
        let candidates: Vec<bevy::prelude::UVec2> = (0..64u32)
            .flat_map(|y| (0..64u32).map(move |x| bevy::prelude::UVec2::new(x, y)))
            .filter(|tile| distance(*tile) < distance(worked) && !tiles.contains(tile))
            .collect();
        let near = *candidates
            .iter()
            .min_by_key(|tile| (distance(**tile), tile.y, tile.x))
            .expect("**LIVENESS**: a nearer tile");
        forage.patches.insert(near, template);
        near
    };
    let mut sites: Vec<core_sim::FoodSiteEntry> = app
        .world
        .resource::<core_sim::FoodSiteRegistry>()
        .sites()
        .to_vec();
    let mut site = sites[0].clone();
    site.position = closer;
    sites.push(site);
    app.world
        .resource_mut::<core_sim::FoodSiteRegistry>()
        .set_sites(sites);
    core_sim::run_turn(&mut app);
    assert_eq!(
        food_share_tiles(&app, band).first(),
        Some(&closer),
        "the nearer patch is ranked ahead of the worked one"
    );
}

/// **AN EQUALLY CLOSE PATCH WITH A BETTER NET PER HAND STILL WINS.** Net per hand stays ahead of the
/// worked rank: some other patch's own flora, given to a patch he is not working, is taken up.
#[test]
fn an_equally_close_patch_with_a_better_net_per_hand_still_wins_for_food() {
    let (_, _, _, originals) = equal_patch_world();
    let mut every_species: Vec<String> = originals.concat();
    every_species.sort();
    every_species.dedup();
    let singles: Vec<Vec<String>> = every_species.iter().map(|one| vec![one.clone()]).collect();
    let mut moved = 0;
    for flora in originals.iter().chain(singles.iter()) {
        let (mut app, band, tiles, _) = equal_patch_world();
        for _ in 0..3 {
            core_sim::run_turn(&mut app);
        }
        let worked = food_share_tiles(&app, band)[0];
        let other = *tiles.iter().find(|tile| **tile != worked).unwrap();
        let entity = app
            .world
            .resource::<core_sim::TileRegistry>()
            .index(other.x, other.y)
            .unwrap();
        app.world
            .get_mut::<core_sim::Tile>(entity)
            .unwrap()
            .flora_override = Some(flora.clone());
        core_sim::run_turn(&mut app);
        moved += usize::from(food_share_tiles(&app, band).first() == Some(&other));
    }
    assert!(
        moved > 0,
        "**LIVENESS**: a patch with a better basket is taken up over the worked one"
    );
}

// ---------------------------------------------------------------------------------------------
// A store's keeping row is no food row
// ---------------------------------------------------------------------------------------------

/// **A STORE ROW THE CHIEF LISTS UNDER HIS FOOD ORDER MAY BE STOPPED; A FOOD ROW MAY NOT.** A rival
/// seat's `drop_store` sends `stop_labor` on the pit's row; it was refused every turn as "the chief
/// keeps food on hand". The stop is accepted, and the chief's managing pass does not bring the row back.
#[test]
fn a_store_row_listed_under_the_food_order_can_be_stopped_and_stays_stopped() {
    let (mut app, band) = world();
    app.update();
    set_target(&mut app, band, FOOD, 1000);
    set_larder(&mut app, band, NEED);
    let at = band_tile(&app, band);
    pit_holding_turns(&mut app, band, at, PIT_TURNS);
    let store = LaborTarget::Tile {
        tile: at,
        branch: pit_branch(),
    };
    let store_key = source_key(&store).expect("a store row has a key");
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        assert!(allocation.set_staffed_row(store.clone(), None, None));
        allocation
            .order_rows
            .insert(store_key.clone(), FOOD.to_string());
    }
    core_sim::staffing::restaff_band(&mut app.world, band);
    let selected = core_sim::labor_commands::selected_band(&app.world, band);

    // A listed food row is still refused: the chief keeps food on hand.
    let food_row = {
        let allocation = app.world.get::<LaborAllocation>(band).unwrap();
        allocation
            .assignments
            .iter()
            .map(|row| row.target.clone())
            .find(|target| {
                source_key(target).is_some_and(|key| {
                    key.starts_with("f:") && allocation.order_rows.contains_key(&key)
                })
            })
            .expect("**LIVENESS**: the chief lists a forage row")
    };
    assert!(
        core_sim::labor_commands::kept_on_hand_refusal(&app.world, &selected, &food_row).is_some(),
        "a listed food row is still refused"
    );
    // The store row is not.
    assert!(
        core_sim::labor_commands::kept_on_hand_refusal(&app.world, &selected, &store).is_none(),
        "a store's keeping row is no food row"
    );
    assert!(core_sim::drop_holding_and_cancel_ring(
        &mut app.world,
        band,
        &store
    ));
    core_sim::staffing::restaff_band(&mut app.world, band);
    for _ in 0..3 {
        app.update();
        let allocation = app.world.get::<LaborAllocation>(band).unwrap();
        assert!(
            !allocation
                .assignments
                .iter()
                .any(|row| row.target.same_source(&store)),
            "the chief's managing pass does not bring the store row back"
        );
        assert!(!allocation.order_rows.contains_key(&store_key));
    }
}
