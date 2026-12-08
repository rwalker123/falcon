//! **THE CHIEF'S LAND WARNING** (`.claude/rules/core_sim/leadership.md`): advice only, raised when the
//! land inside the fence - improved as far as the band's knowledge reaches - cannot feed the band for
//! `land_shortfall_warn_turns` turns running, and cleared when it can.

use bevy::prelude::{App, Entity, With};
use core_sim::chief_proposals::{refresh_proposals, ChiefProposalBook, LAND_SHORTFALL_KEY};
use core_sim::{
    build_test_app, scalar_from_f32, BandId, BandLeader, BandLeadership, DiscoveryProgressLedger,
    LaborConfigHandle, LadderConfigHandle, LeaderKind, PopulationCohort, ResidentBand,
    SimulationConfig,
};

/// Food a turn the start ground's wild sites cannot give but its known-and-unbuilt rungs can.
const NEED_BETWEEN_WILD_AND_IMPROVED: f32 = 20.0;

fn world() -> (App, Entity, BandId) {
    let mut app = build_test_app();
    app.update();
    app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    let (band, id) = {
        let mut query = app
            .world
            .query_filtered::<(Entity, &BandId), With<ResidentBand>>();
        let (band, id) = query.iter(&app.world).next().expect("a resident band");
        (band, *id)
    };
    app.world.entity_mut(band).insert(BandLeadership {
        leader: Some(BandLeader {
            name: "Ash".to_string(),
            kind: LeaderKind::Chief,
            since_turn: 0,
        }),
        ..Default::default()
    });
    (app, band, id)
}

fn eat(app: &mut App, band: Entity, need: f32) {
    app.world
        .get_mut::<PopulationCohort>(band)
        .expect("cohort")
        .last_food_need = need;
}

fn warn_turns(app: &App) -> u32 {
    app.world
        .resource::<LaborConfigHandle>()
        .get()
        .band_orders
        .land_shortfall_warn_turns
}

/// One turn's proposal pass.
fn pass(app: &mut App) {
    refresh_proposals(&mut app.world, true);
}

fn advice(app: &App, id: BandId) -> Option<sim_schema::ChiefProposalState> {
    app.world
        .resource::<ChiefProposalBook>()
        .bands
        .get(&id)
        .and_then(|state| state.advice.clone())
}

/// What the land feeds of the band, read off the warning once it stands (`None` while there is none).
fn feedable(app: &mut App, id: BandId) -> Option<u32> {
    for _ in 0..warn_turns(app) {
        pass(app);
    }
    advice(app, id).map(|row| row.feedable)
}

#[test]
fn it_warns_when_even_the_improved_land_in_range_falls_short_for_the_configured_turns() {
    let (mut app, band, id) = world();
    // A need no land in reach can meet.
    eat(&mut app, band, 1.0e6);
    let turns = warn_turns(&app);
    for _ in 1..turns {
        pass(&mut app);
        assert!(
            advice(&app, id).is_none(),
            "no warning before {turns} turns"
        );
    }
    pass(&mut app);
    let row = advice(&app, id).expect("the warning stands after the configured turns");
    assert_eq!(row.trigger, "land_shortfall");
    assert_eq!(row.build_key, LAND_SHORTFALL_KEY);
    let mouths = app
        .world
        .get::<PopulationCohort>(band)
        .expect("cohort")
        .size;
    assert_eq!(row.mouths, mouths, "N is the band's people");
    assert!(row.feedable < row.mouths, "F is under N: {row:?}");
    assert!(
        row.text.contains("Our land can't feed us all"),
        "the sentence: {}",
        row.text
    );
    // It is published on the wire path beside the build offer.
    let published = app
        .world
        .resource::<ChiefProposalBook>()
        .published(id)
        .iter()
        .any(|row| row.trigger == "land_shortfall");
    assert!(published, "the warning rides the chief-proposal rows");
}

#[test]
fn it_does_not_warn_when_a_known_unbuilt_working_would_cover_the_need() {
    let (mut app, band, id) = world();
    // A need the wild land in reach cannot cover but the same land improved as far as the lessons go can
    // (found by the pair of assertions below: warned without the lessons, silent with them).
    eat(&mut app, band, NEED_BETWEEN_WILD_AND_IMPROVED);
    assert!(
        feedable(&mut app, id).is_some(),
        "**LIVENESS**: with no lessons learned the wild land falls short"
    );

    // Teach every lesson a rung of the plant and animal ladders waits on. Nothing is built.
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let band_faction = app
        .world
        .get::<PopulationCohort>(band)
        .expect("cohort")
        .faction;
    let completed = scalar_from_f32(ladder.knowledge.completion_threshold + 1.0);
    for rung in &ladder.rungs {
        if let Some(discovery) = rung.unlock_discovery_id() {
            app.world
                .resource_mut::<DiscoveryProgressLedger>()
                .add_progress(band_faction, discovery, completed);
        }
    }
    for _ in 0..(warn_turns(&app) + 2) {
        pass(&mut app);
    }
    assert!(
        advice(&app, id).is_none(),
        "the known rungs would cover the need, so there is no warning (and he proposes the build instead)"
    );
}

#[test]
fn it_clears_when_the_need_is_covered() {
    let (mut app, band, id) = world();
    eat(&mut app, band, 1.0e6);
    assert!(feedable(&mut app, id).is_some(), "the warning stands");
    eat(&mut app, band, 0.0);
    pass(&mut app);
    assert!(advice(&app, id).is_none(), "covered: the warning clears");
    assert_eq!(
        app.world
            .resource::<ChiefProposalBook>()
            .bands
            .get(&id)
            .map(|state| state.land_shortfall_turns),
        Some(0),
        "and the count restarts"
    );
}

#[test]
fn a_dismissed_warning_stays_down_and_the_chief_does_nothing() {
    let (mut app, band, id) = world();
    eat(&mut app, band, 1.0e6);
    assert!(feedable(&mut app, id).is_some());
    let faction = app
        .world
        .get::<PopulationCohort>(band)
        .expect("cohort")
        .faction;
    core_sim::chief_proposals::defer_proposal(&mut app.world, faction, id, LAND_SHORTFALL_KEY)
        .expect("a band of ours");
    assert!(advice(&app, id).is_none(), "'Not now' dismisses it");
}
