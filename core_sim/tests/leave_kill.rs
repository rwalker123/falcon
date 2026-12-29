//! **LEAVE THE KILL** (`.claude/rules/core_sim/work-party.md`): a hunt row at floor `0` on a herd
//! beyond the band's work range kills without stopping at a full pack, brings nothing home, and ends
//! when the herd is past recovery. A band camped on the harness map's `(1, 1)` hunts a boar herd
//! seated a stated number of hexes along the same row.

use bevy::app::App;
use bevy::ecs::system::RunSystemOnce;
use bevy::math::UVec2;
use bevy::prelude::Entity;
use core_sim::shipped;

use core_sim::command_seam::{apply_assign_labor, apply_work_priority, AssignLaborOrder};
use core_sim::labor_commands::BuildSourceRef;
use core_sim::{
    advance_labor_allocation, build_test_app, herd_capacity, herd_ecology, herd_past_recovery,
    next_turns_quarry, scalar_from_f32, scalar_one, scalar_zero, BandEquipment, BandId,
    CommandEventLog, EquipmentConfig, FactionId, FaunaConfigHandle, GenerationId, Herd,
    HerdRegistry, KitChoice, LaborAllocation, LaborAssignment, LaborTarget, LocalStore,
    MoraleCause, PopulationCohort, ResidentBand, SizeClass, SourcePriority, TileRegistry, FOOD,
};
use sim_runtime::commands::{
    QueryPayload, QueryReply, WorkPartyForecastQuery, WorkPartyForecastReply, WorkPartySource,
};

const BOAR: &str = "Wild Boar";
const HERD_ID: &str = "leave_kill_probe";
const BAND: u64 = 23;
const FACTION: FactionId = FactionId(0);
const CAMP: UVec2 = UVec2::new(1, 1);
const CREW: u32 = 6;
/// Past the band's work range: a party is posted.
const FAR: u32 = 5;
/// Inside it: nothing is hauled.
const NEAR: u32 = 1;
/// The floor of a hunt that takes everything.
const EVERYTHING: f32 = 0.0;
/// A herd too large to finish in the turns a comparison runs.
const BIG_STOCK: f32 = 5_000.0;
/// A herd the crew finishes well inside the forecast horizon.
const SMALL_STOCK: f32 = 900.0;
/// A guard against hanging, not a prediction.
const TURN_LIMIT: u32 = 80;

fn hunt(leave_kill: bool) -> LaborTarget {
    LaborTarget::Hunt {
        fauna_id: HERD_ID.to_string(),
        floor: EVERYTHING,
        move_with_herd: false,
        leave_kill,
    }
}

fn hunt_harmlessly(app: &mut App) {
    let shipped = app.world.resource::<core_sim::CombatConfigHandle>().get();
    let mut config = (*shipped).clone();
    config.hunt_injury_damage_per_animal = 0.0;
    app.world
        .resource_mut::<core_sim::CombatConfigHandle>()
        .replace(std::sync::Arc::new(config));
    // ...and against a quarry that cannot hurt them back: the boar's retaliation is a casualty too.
    let fauna = app.world.resource::<FaunaConfigHandle>().get();
    let mut harmless = (*fauna).clone();
    for def in harmless.species.values_mut() {
        def.combat.attack = 0.0;
    }
    app.world
        .resource_mut::<FaunaConfigHandle>()
        .replace(std::sync::Arc::new(harmless));
}

/// **The fixture band, camped on [`CAMP`] with [`CREW`] hands on one row** — `target`, carrying
/// `kit` (`None` = the job's default).
fn spawn_camp_band(app: &mut App, target: LaborTarget, kit: Option<KitChoice>) -> Entity {
    spawn_band_camped_at(app, CAMP, target, kit)
}

/// [`spawn_camp_band`], camped on `at` rather than [`CAMP`].
fn spawn_band_camped_at(
    app: &mut App,
    at: UVec2,
    target: LaborTarget,
    kit: Option<KitChoice>,
) -> Entity {
    let camp = app
        .world
        .resource::<TileRegistry>()
        .index(at.x, at.y)
        .expect("the harness map carries the camp tile");
    // **An empty larder, on purpose**: a party is fed by its band's ordinary consumption, so nothing
    // about the posting may depend on what the band has put by.
    let stores = LocalStore::new();
    app.world
        .spawn((
            ResidentBand,
            BandId(BAND),
            BandEquipment::start_stocked_for(
                &EquipmentConfig::for_a_stocked_fixture(),
                CREW as f32,
            ),
            PopulationCohort {
                home: camp,
                current_tile: camp,
                size: 30,
                children: scalar_zero(),
                working: scalar_from_f32(CREW as f32),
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
                faction: FACTION,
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
            LaborAllocation {
                assignments: vec![LaborAssignment {
                    party: None,
                    muster_crew: 0,
                    planned_crew: 0,
                    scouting_range: 0,
                    scouting_reach: 0,
                    for_tribe: None,
                    scouting_stretch: 1.0,
                    max_workers: Some(CREW),
                    staffing: Default::default(),
                    target,
                    workers: CREW,
                    kit,
                    priority: SourcePriority::default(),
                }],
                ..Default::default()
            },
        ))
        .id()
}

fn world(distance: u32, stock: f32, leave_kill: bool) -> (App, Entity) {
    let mut app = build_test_app();
    app.update();
    hunt_harmlessly(&mut app);
    let herd = {
        let fauna = app.world.resource::<FaunaConfigHandle>().get();
        let def = fauna.species_by_display(BOAR).expect("a shipped species");
        Herd::new(
            HERD_ID.to_string(),
            BOAR.to_string(),
            SizeClass::Big,
            vec![UVec2::new(CAMP.x + distance, CAMP.y)],
            stock,
            stock,
            def.fodder_per_biomass,
            def.regrowth_rate.unwrap_or(0.1),
            def.body_mass,
            shipped::root_standing(shipped::animal()),
        )
    };
    {
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        registry.clear();
        registry.herds.push(herd);
    }
    // The quarry's retreat is a roll; held at zero, the forecast and the live turns differ only by
    // the blows' own rolls.
    app.world
        .resource_mut::<FaunaConfigHandle>()
        .hold_wariness_at_zero();
    let band = spawn_camp_band(&mut app, hunt(leave_kill), None);
    app.world
        .entity_mut(band)
        .insert(core_sim::StartingUnit::new("band".to_string(), Vec::new()));
    (app, band)
}

/// One turn's herd regrowth, then the labor pass - the order Logistics and Population run in.
fn resolve_a_turn(app: &mut App) {
    let fauna = app.world.resource::<FaunaConfigHandle>().get();
    {
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        for herd in registry.herds.iter_mut() {
            *herd = next_turns_quarry(herd, &fauna);
        }
    }
    app.world.run_system_once(advance_labor_allocation);
}

fn allocation(app: &App, band: Entity) -> &LaborAllocation {
    app.world.get::<LaborAllocation>(band).expect("the band")
}

fn stored_food(app: &App, band: Entity) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .expect("the band")
        .stores
        .get(FOOD)
        .to_f32()
}

fn biomass(app: &App) -> f32 {
    app.world.resource::<HerdRegistry>().herds[0].biomass
}

fn past_recovery(app: &App) -> bool {
    let fauna = app.world.resource::<FaunaConfigHandle>().get();
    let herd = &app.world.resource::<HerdRegistry>().herds[0];
    herd_past_recovery(
        herd.biomass,
        herd_capacity(herd, &fauna),
        &herd_ecology(herd, &fauna),
    )
}

fn feed(app: &App) -> Vec<String> {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .map(|entry| entry.label.clone())
        .collect()
}

#[test]
fn a_far_herds_kill_is_left_where_it_falls() {
    const TURNS: u32 = 12;
    let (mut leaving, band) = world(FAR, BIG_STOCK, true);
    let (mut hauling, _) = world(FAR, BIG_STOCK, false);
    let mut killed_and_left = 0.0;
    for _ in 0..TURNS {
        resolve_a_turn(&mut leaving);
        resolve_a_turn(&mut hauling);
        let row = &allocation(&leaving, band).assignments[0];
        let party = row.party.as_ref().expect("a far row has a party");
        assert!(party.on_the_road.is_empty(), "no porter ever leaves");
        assert_eq!(party.load_cargo(), 0.0, "nothing is loaded");
        assert_eq!(party.load_bulk(), 0.0, "nothing is loaded");
        let paid = &allocation(&leaving, band).last_yields[0];
        assert_eq!(paid.actual, 0.0);
        assert_eq!(paid.meat, 0.0);
        assert_eq!(paid.realized, 0.0);
        assert!(paid.materials.is_empty());
        assert!(paid.arrivals.iter().all(|landing| *landing == 0.0));
        killed_and_left += paid.wasted;
    }
    assert_eq!(stored_food(&leaving, band), 0.0);
    assert!(killed_and_left > 0.0, "the kill is reported as wasted");
    assert!(
        biomass(&leaving) < biomass(&hauling),
        "leaving the kill draws the herd down faster: {} against {}",
        biomass(&leaving),
        biomass(&hauling)
    );
    assert!(
        feed(&leaving)
            .iter()
            .any(|line| line.contains("left where it fell")),
        "the hunt's own line says so"
    );
}

#[test]
fn the_row_ends_when_the_herd_is_finished_and_every_hunter_comes_home() {
    let (mut app, band) = world(FAR, SMALL_STOCK, true);
    let mut turns = 0;
    while !allocation(&app, band).assignments.is_empty() {
        resolve_a_turn(&mut app);
        turns += 1;
        assert!(turns < TURN_LIMIT, "the herd is never finished");
    }
    assert!(past_recovery(&app));
    assert!(
        feed(&app).iter().any(|line| line
            == "The Wild Boar are finished. The hunters are coming home."
            || line.ends_with("are finished. The hunters are coming home.")),
        "{:?}",
        feed(&app)
    );
    for _ in 0..TURN_LIMIT {
        resolve_a_turn(&mut app);
    }
    assert_eq!(allocation(&app, band).walking_home(), 0);
    assert!(allocation(&app, band).assignments.is_empty());
}

#[test]
fn a_herd_inside_the_work_range_brings_its_kill_home() {
    let (mut app, band) = world(NEAR, BIG_STOCK, true);
    resolve_a_turn(&mut app);
    assert!(allocation(&app, band).assignments[0].party.is_none());
    assert!(allocation(&app, band).last_yields[0].actual > 0.0);
    assert!(stored_food(&app, band) > 0.0);
}

fn ask_the_finish(app: &mut App, leave_kill: bool) -> WorkPartyForecastReply {
    let reply = core_sim::forecast_query::answer_forecast_query(
        &mut app.world,
        &QueryPayload::WorkPartyForecast(WorkPartyForecastQuery {
            faction_id: FACTION.0,
            band_id: BAND,
            source: WorkPartySource::Hunt {
                herd_id: HERD_ID.to_string(),
                leave_kill,
            },
            kit_id: EquipmentConfig::builtin()
                .default_kit(core_sim::KitJob::Hunt)
                .id()
                .to_string(),
            workers: CREW,
            floor: EVERYTHING,
        }),
    );
    match reply {
        QueryReply::WorkPartyForecast(answer) => answer,
        other => panic!("expected a forecast, got {other:?}"),
    }
}

#[test]
fn the_forecast_finish_holds_against_the_live_turns() {
    let (mut app, band) = world(FAR, SMALL_STOCK, true);
    let asked = ask_the_finish(&mut app, true);
    assert_eq!(asked.finish_outcome, "past_recovery");
    assert_eq!(asked.rate_home, 0.0);
    assert!(asked.walk_turns > 0);
    assert!(asked.finish_turns_low <= asked.finish_turns_likely);
    // `0` on the pessimistic end reads "never inside the horizon".
    let high = match asked.finish_turns_high {
        0 => u32::MAX,
        turns => turns,
    };
    assert!(asked.finish_turns_likely <= high);
    let mut turns = 0;
    while !allocation(&app, band).assignments.is_empty() {
        resolve_a_turn(&mut app);
        turns += 1;
        assert!(turns < TURN_LIMIT, "the herd is never finished");
    }
    assert!(
        (asked.finish_turns_low..=high).contains(&turns),
        "the live hunt finished in {turns} turns; the forecast said {}..{} (likely {})",
        asked.finish_turns_low,
        asked.finish_turns_high,
        asked.finish_turns_likely
    );
}

fn order(floor: f32, leave_kill: bool) -> AssignLaborOrder {
    AssignLaborOrder {
        role: "hunt".to_string(),
        workers: CREW,
        target_x: None,
        target_y: None,
        fauna_id: Some(HERD_ID.to_string()),
        species: None,
        floor: Some(floor),
        kit_id: None,
        take_species: Vec::new(),
        move_with_herd: false,
        leave_kill,
    }
}

#[test]
fn the_command_refuses_leave_kill_above_floor_zero_and_the_flag_survives_save_and_export() {
    let (mut app, band) = world(FAR, BIG_STOCK, false);
    assert!(
        apply_assign_labor(&mut app.world, FACTION, Some(BAND), order(0.5, true)).is_err(),
        "a floor above zero is refused"
    );
    assert_eq!(allocation(&app, band).assignments[0].target, hunt(false));

    apply_assign_labor(&mut app.world, FACTION, Some(BAND), order(EVERYTHING, true))
        .expect("an Everything hunt may leave its kill");
    assert_eq!(allocation(&app, band).assignments[0].target, hunt(true));

    let blob = core_sim::save::encode_save(&app.world).expect("the world encodes");
    let (mut loaded, _) = core_sim::save::load_save(&blob).expect("the save loads");
    let mut rows = loaded.world.query::<&LaborAllocation>();
    assert!(rows
        .iter(&loaded.world)
        .flat_map(|allocation| allocation.assignments.iter())
        .any(|row| row.target == hunt(true)));

    let exported = core_sim::scenario::export_scenario(&mut app.world, "leave_kill").file;
    let text = serde_json::to_string(&exported).expect("the export serializes");
    assert!(text.contains("\"leave_kill\":true"), "{text}");
}

#[test]
fn the_deal_gives_a_high_leave_kill_row_its_hunters_although_it_pays_nothing() {
    let (mut app, band) = world(FAR, BIG_STOCK, true);
    apply_assign_labor(&mut app.world, FACTION, Some(BAND), order(EVERYTHING, true))
        .expect("assigned");
    apply_work_priority(
        &mut app.world,
        FACTION,
        BAND,
        BuildSourceRef {
            target_x: None,
            target_y: None,
            herd_id: Some(HERD_ID.to_string()),
            material: None,
            branch: None,
        },
        "high".to_string(),
    )
    .expect("ranked");
    let row = &allocation(&app, band).assignments[0];
    assert_eq!(row.priority, SourcePriority::High);
    assert!(row.workers > 0, "the row is crewed");
    resolve_a_turn(&mut app);
    resolve_a_turn(&mut app);
    let row = &allocation(&app, band).assignments[0];
    assert!(row.workers > 0, "and stays crewed");
    assert!(allocation(&app, band).last_yields[0].workers_needed > 0);
}

/// A band with far more hands than the hunt can use.
const MANY_HANDS: u32 = 40;
/// A herd whose standing stock takes more porters to carry than the fight can use hunters, or fewer:
/// either way a pack-bound crew and the crew struck on the kill are different numbers.
const HAULING_STOCK: f32 = 72.0;

/// What the three readings of one row's crew size say.
#[derive(Debug, PartialEq, Eq)]
struct CrewReadings {
    dealt: u32,
    workers_needed: u32,
    previewed: u32,
}

/// The crew of one everything-hunt on the herd `distance` hexes out, with `MANY_HANDS` to spare:
/// what the deal puts on the row, what the turn publishes as needed and what the compose sheet's
/// preview says.
fn crew_readings(distance: u32, leave_kill: bool, led: bool) -> CrewReadings {
    let (mut app, band) = world(distance, HAULING_STOCK, leave_kill);
    {
        let mut cohort = app
            .world
            .get_mut::<PopulationCohort>(band)
            .expect("the band");
        cohort.working = scalar_from_f32(MANY_HANDS as f32);
        cohort.size = MANY_HANDS;
    }
    app.world
        .entity_mut(band)
        .insert(BandEquipment::start_stocked_for(
            &EquipmentConfig::for_a_stocked_fixture(),
            MANY_HANDS as f32,
        ));
    if led {
        app.world.entity_mut(band).insert(core_sim::BandLeadership {
            leader: Some(core_sim::BandLeader {
                id: core_sim::LeaderId(1),
                name: "Aro".to_string(),
                kind: core_sim::LeaderKind::Chief,
                since_turn: 0,
            }),
            ..Default::default()
        });
    }
    let mut ask = order(EVERYTHING, leave_kill);
    ask.workers = MANY_HANDS;
    apply_assign_labor(&mut app.world, FACTION, Some(BAND), ask).expect("assigned");
    let dealt = allocation(&app, band).assignments[0].workers;
    let previewed = match core_sim::forecast_query::answer_forecast_query(
        &mut app.world,
        &QueryPayload::StaffingPreview(sim_runtime::commands::StaffingPreviewQuery {
            faction_id: FACTION.0,
            band_id: BAND,
            source: WorkPartySource::Hunt {
                herd_id: HERD_ID.to_string(),
                leave_kill,
            },
            kit_id: String::new(),
            floor: EVERYTHING,
            priority: String::new(),
            max_workers: MANY_HANDS,
        }),
    ) {
        QueryReply::StaffingPreview(reply) => reply.workers,
        other => panic!("expected a preview, got {other:?}"),
    };
    resolve_a_turn(&mut app);
    CrewReadings {
        dealt,
        workers_needed: allocation(&app, band).last_yields[0].workers_needed,
        previewed,
    }
}

/// **A KILL-LEAVING ROW IS CREWED ON THE KILL** - no pack, no walk, no porters. A camp kill hauls
/// nothing by construction, so the far row must read the crew the same herd reads inside the work
/// range, and that crew is not the number it would take to carry the kill.
#[test]
fn a_far_leave_kill_row_is_crewed_on_the_kill_and_not_on_the_haul() {
    let (app, _) = world(FAR, HAULING_STOCK, true);
    let body_mass = app
        .world
        .resource::<HerdRegistry>()
        .herds
        .first()
        .expect("the herd")
        .body_mass;
    let porter = core_sim::per_worker_carry(&core_sim::ExpeditionConfig::builtin().carry);
    let haulers = core_sim::hunt_haul_workers(HAULING_STOCK, body_mass, porter);
    // The same herd inside the work range, leaderless: a camp kill, which no chief's food order
    // touches in this reading.
    let camp = crew_readings(NEAR, true, false);
    for led in [false, true] {
        let far = crew_readings(FAR, true, led);
        assert!(far.dealt > 0, "led={led}: the row is crewed: {far:?}");
        assert_eq!(far.dealt, far.workers_needed, "led={led}: {far:?}");
        assert_eq!(far.dealt, far.previewed, "led={led}: {far:?}");
        assert_eq!(
            far, camp,
            "led={led}: nothing about the walk sizes the crew"
        );
        assert_ne!(
            far.dealt,
            haulers.min(MANY_HANDS),
            "led={led}: the fixture must separate the two crews ({haulers} haulers)"
        );
    }
}

/// The box is not part of what makes a followed herd followed: a `move_with_herd` hunt with it
/// ticked is still the band's need row.
#[test]
fn a_followed_herd_stays_followed_with_the_box_ticked() {
    let mut followed = hunt(true);
    if let LaborTarget::Hunt { move_with_herd, .. } = &mut followed {
        *move_with_herd = true;
    }
    assert!(followed.is_need_row());
}
