//! A detached party on the paths every mission shares: it fights bloodier than a resident band, an
//! orphaned party folds back where it stands, and every cohort publishes the forecast horizon.

use bevy::app::App;
use bevy::ecs::system::RunSystemOnce;
use bevy::math::UVec2;

use core_sim::{
    advance_band_movement, advance_expeditions, advance_herds, build_test_app,
    recapture_snapshot_in_place, scalar_from_f32, scalar_one, scalar_zero, BandEquipment, BandId,
    Expedition, ExpeditionMission, ExpeditionPhase, FactionId, FaunaConfigHandle, GenerationId,
    LaborAllocation, LaborConfigHandle, LocalStore, MoraleCause, PopulationCohort, ResidentBand,
    SnapshotHistory, StartingUnit, TileRegistry,
};

/// Party size used by every fixture: 4 workers.
const PARTY_WORKERS: u32 = 4;

fn tile_at(app: &App, pos: UVec2) -> bevy::prelude::Entity {
    app.world
        .resource::<TileRegistry>()
        .index(pos.x, pos.y)
        .expect("tile resolves")
}

fn cohort(tile: bevy::prelude::Entity, working: u32) -> PopulationCohort {
    PopulationCohort {
        home: tile,
        current_tile: tile,
        size: 30,
        children: scalar_zero(),
        working: scalar_from_f32(working as f32),
        elders: scalar_zero(),
        stores: LocalStore::new(),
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
    }
}

/// The `BandId` every fixture band in this file carries. One id is enough: no test here fields two
/// resident bands at once, and a named constant beats a literal threaded through four spawn helpers.
const FIXTURE_BAND_ID: u64 = 1;

/// A home band far from the herd (so no comm flush interferes).
fn spawn_home_band(app: &mut App, herd_pos: UVec2) -> bevy::prelude::Entity {
    let width = app.world.resource::<TileRegistry>().width;
    let height = app.world.resource::<TileRegistry>().height;
    let far = UVec2::new(
        (herd_pos.x + width / 3) % width,
        (herd_pos.y + height / 3) % height,
    );
    let tile = tile_at(app, far);
    app.world
        .spawn((
            cohort(tile, 10),
            ResidentBand,
            // Addressable + kitted, like every real band.
            BandId(FIXTURE_BAND_ID),
            BandEquipment::start_stocked(&core_sim::EquipmentConfig::builtin()),
        ))
        .id()
}

/// A tile well inside the map, for a party to stand on.
fn somewhere_out(app: &App) -> UVec2 {
    let registry = app.world.resource::<TileRegistry>();
    UVec2::new(registry.width / 2, registry.height / 2)
}

/// A `PARTY_WORKERS`-strong scouting party at `pos`, on its way home.
fn spawn_returning_scout(
    app: &mut App,
    home_band: bevy::prelude::Entity,
    pos: UVec2,
) -> bevy::prelude::Entity {
    let tile = tile_at(app, pos);
    app.world
        .spawn((
            cohort(tile, PARTY_WORKERS),
            LaborAllocation::default(),
            StartingUnit::new("expedition".to_string(), Vec::new()),
            Expedition {
                home_band,
                mission: ExpeditionMission::Scout,
                phase: ExpeditionPhase::Returning,
                announced: false,
                pending_reveal: Vec::new(),
                pending_contacts: Default::default(),
                kit: core_sim::EquipmentConfig::builtin().default_kit(core_sim::KitJob::Expedition),
                cargo: core_sim::LocalStore::new(),
                defection_pull: core_sim::Scalar::zero(),
                station_reports: Vec::new(),
                goodwill_news: Default::default(),
                exchange_return: Default::default(),
                unpaid_return: Default::default(),
                launch_tile: None,
                scout_pack: Default::default(),
                aim: None,
            },
        ))
        .id()
}

/// [`build_headless_app`] with the whole roster's `combat.wariness` held at `0`. See
/// [`FaunaConfig::without_retreat`].
fn deterministic_headless_app() -> App {
    let mut app = build_test_app();
    app.world
        .resource_mut::<FaunaConfigHandle>()
        .hold_wariness_at_zero();
    app
}

/// The shipped `person` row's `combat.durability` (`creatures.json`) and the mammoth's
/// (`fauna_config.json`) — how much damage each body soaks before it goes down
/// (`docs/plan_hunt_through_combat.md` §4.2). Restated so the hand-built fights below field the
/// roster's creatures rather than neutral stand-ins.
const PERSON_DURABILITY: f32 = 20.0;
const MAMMOTH_DURABILITY: f32 = 500.0;

/// The `expedition_danger_multiplier` makes the fight bloodier — a direct `resolve_fight` comparison
/// (same payload, two tunings) loses strictly more at `> 1` than at `1`.
#[test]
fn the_expedition_danger_multiplier_scales_losses() {
    use core_sim::{
        resolve_fight, CombatStats, CombatTuning, Contingent, ContingentId, FightPayload, Force,
        ForceId, Posture, RangeBand,
    };

    let payload = FightPayload {
        sides: vec![
            Force {
                id: ForceId(0),
                posture: Posture::Aggressor,
                contingents: vec![Contingent::new(
                    ContingentId::from("person"),
                    4.0,
                    CombatStats {
                        attack: 1.0,
                        defense: 1.0,
                        durability: PERSON_DURABILITY,
                        range: RangeBand::Melee,
                        wariness: 0.0,
                        full_strength: 1.0,
                        crowd_falloff: 0.0,
                        body_mass: 0.0,
                    },
                )],
            },
            Force {
                id: ForceId(1),
                posture: Posture::Defender,
                contingents: vec![Contingent::new(
                    ContingentId::from("mammoth"),
                    1.0,
                    CombatStats {
                        attack: 8.0,
                        defense: 12.0,
                        durability: MAMMOTH_DURABILITY,
                        range: RangeBand::Melee,
                        wariness: 0.0,
                        full_strength: 1.0,
                        crowd_falloff: 0.0,
                        body_mass: 0.0,
                    },
                )],
            },
        ],
        terrain: vec![],
        seed: 0,
    };

    // Only `lethality` differs — the point of the assertion — so both start from the shipped tuning.
    // The roll's expectation, so one swing is not a coin toss the assertion rides on.
    let expected = CombatTuning {
        draw: core_sim::StrikeDraw::Quantile {
            sigmas: core_sim::EXPECTED_STRIKES,
        },
        ..CombatTuning::default()
    };
    let local = CombatTuning {
        lethality: 1.0,
        ..expected
    };
    let expedition = CombatTuning {
        lethality: 1.5,
        ..expected
    };
    let band_losses = |tuning: &CombatTuning| -> f32 {
        let out = resolve_fight(&payload, tuning);
        out.results
            .iter()
            .find(|r| r.force == ForceId(0))
            .map(|r| r.killed + r.wounded)
            .unwrap_or(0.0)
    };
    assert!(
        band_losses(&expedition) > band_losses(&local),
        "a bloodier (>1) expedition multiplier must cost strictly more than a local hunt"
    );
}

/// Run one real turn of the three systems, in pipeline order (Logistics regrow → Population
/// move → Population expedition step).
fn drive_expedition_turn(app: &mut App) {
    app.world.run_system_once(advance_herds);
    app.world.run_system_once(advance_band_movement);
    app.world.run_system_once(advance_expeditions);
}

/// **A returning party whose home band cannot be resolved folds back where it stands, instead of
/// haunting the map forever.**
///
/// The `Returning` arm branched on `near_home` alone, and `near_home` is `false` whenever the home
/// band's live tile cannot be read — so an orphaned party failed the fold-back test **and** the
/// `else if let Some(home)` retarget below it, leaving a live cohort parked on its tile for the rest
/// of the game with its workers, pack and pelts held out of the economy. This is the exact shape a
/// playtester reported: a recalled party that never folded back and whose marker never moved.
///
/// The arm's own comment already said what should happen — "no home band left to receive them means
/// the haul is simply lost, exactly as the carried food is" — it was merely unreachable. `near_home`
/// asks *"am I close enough to hand things over?"*; whether there is anyone to hand them **to** is a
/// different question and now has its own answer.
#[test]
fn a_returning_party_with_no_home_band_left_does_not_haunt_the_map() {
    /// Long enough that any plausible walk home would have finished — a party that is still here is
    /// stuck, not travelling.
    const TURNS_A_WALK_HOME_COULD_NEED: u32 = 12;

    let mut app = deterministic_headless_app();
    app.update();
    let out_there = somewhere_out(&app);
    // A home band that is not a band at all: the party's `home_band` resolves to nothing, which is
    // what makes both `home_pos` and `near_home` unanswerable.
    let orphaned_home = app.world.spawn_empty().id();
    let party = spawn_returning_scout(&mut app, orphaned_home, out_there);

    for _ in 0..TURNS_A_WALK_HOME_COULD_NEED {
        drive_expedition_turn(&mut app);
        if !app.world.entities().contains(party) {
            return;
        }
    }
    panic!(
        "an orphaned Returning party is still on the map after {TURNS_A_WALK_HOME_COULD_NEED} \
         turns — it has no home to walk to, so it must fold back where it stands"
    );
}

/// The published horizon must be the lever the finish forecast is run over, and it must be
/// **positive**: a `0` on the wire would let the client render *"more than 0 turns"*, which is the
/// exact failure this field exists to prevent.
///
/// Asserted on the **exported snapshot** — a field that never reached the codec still satisfies an
/// in-process assertion on `WorldSnapshot`.
#[test]
fn every_cohort_publishes_the_forecast_horizon_on_the_wire() {
    use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

    let mut app = deterministic_headless_app();
    app.update();

    let out_there = somewhere_out(&app);
    let home = spawn_home_band(&mut app, out_there);
    // A party as well as a resident band: the lever rides EVERY cohort, because the outfit UI is
    // read off the resident band.
    spawn_returning_scout(&mut app, home, out_there);

    let horizon = app
        .world
        .resource::<LaborConfigHandle>()
        .get()
        .finish_forecast_horizon_turns;
    assert!(
        horizon > 0,
        "`LaborConfig::validate` pins the horizon above zero — a zero here would make the \
         assertion below vacuous"
    );

    recapture_snapshot_in_place(&mut app.world);
    let bytes = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .encode_flat();
    let envelope =
        fb::root_as_envelope(bytes.as_ref()).expect("the snapshot encodes to a valid envelope");
    let cohorts = envelope
        .payload_as_snapshot()
        .expect("the envelope carries a snapshot")
        .population()
        .and_then(|section| section.populations())
        .expect("the snapshot carries a population section");

    assert!(
        !cohorts.is_empty(),
        "the fixture published cohorts — otherwise this test proves nothing"
    );
    for cohort in cohorts.iter() {
        assert_eq!(
            cohort.expeditionForecastHorizonTurns(),
            horizon,
            "cohort {} published horizon {} on the wire, but the finish forecast runs over {horizon}",
            cohort.entity(),
            cohort.expeditionForecastHorizonTurns()
        );
    }
}
