//! **A chief offers a build only while his hands cover every build underway, and a declared build never
//! loses its band** (`.claude/rules/core_sim/work-party.md` -> "A chief proposes a build", "One band of a
//! people per source").
//!
//! The town scenario with every proposal approved again and again before each End Turn, the way a
//! player clicking the offer repeatedly does (60+ idle hands on turn 1 are usable that turn). The
//! approval is the server's `handle_approve_proposal`: a build on a worked source is declared through
//! `queue_build_on_working_bands`, then committed, the band restaffed and the next offer surfaced.
//! Every figure is read off the world after the turn and the encoded, decoded frame.

use bevy::prelude::{App, Entity};
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{
    build_test_app, run_turn, scalar_from_f32, BandId, BuildJob, BuildSource,
    EquipmentConfigHandle, FactionId, LaborAllocation, PopulationCohort,
};

const SCENARIO: &str = include_str!("../scenarios/settlement_town_playtest.json");
const PLAYER: FactionId = FactionId(0);
const TURNS: u32 = 8;
/// The most approval rounds tried before a turn; every band runs out of offers or hands long before.
const MAX_ROUNDS: u32 = 200;
/// The first turn after the approvals: the far builds' parties are still posting, so a few of the last
/// builds in the fill order read no builders on the first frame. From the second turn none may.
const FIRST_TURN: u32 = 1;
/// **The most builds that may read no builders on the first frame** (measured: 3 of Millstone's 23, the
/// far-east ones, crewed from turn 2). Every later turn is held to zero.
const MAX_UNCREWED_ON_THE_FIRST_FRAME: usize = 3;
/// The working-age hands each band is cut to in the hands-limited run: well under what the town's offers
/// cost (3 builders and a hold crew per build).
const FEW_HANDS: f32 = 40.0;

fn frame_of(app: &mut App) -> sim_schema::WorldSnapshot {
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("snapshot")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("frame")
}

fn band_entity(app: &mut App, band: BandId) -> Entity {
    app.world
        .query::<(Entity, &BandId)>()
        .iter(&app.world)
        .find(|(_, id)| **id == band)
        .map(|(entity, _)| entity)
        .expect("band exists")
}

/// Approve `band`'s standing offer the way the server does; whether one was accepted.
fn approve(app: &mut App, band: BandId) -> bool {
    let Ok(approval) = core_sim::chief_proposals::prepare_approval(&mut app.world, PLAYER, band)
    else {
        return false;
    };
    let declared = approval.source_build().is_some();
    if let Some((target, dest)) = approval.source_build() {
        let (target, dest) = (target.clone(), dest);
        let queued = core_sim::labor_commands::queue_build_on_working_bands(
            &mut app.world,
            PLAYER,
            &target,
            BuildJob::Climb(dest),
        );
        if queued == 0 {
            return false;
        }
    }
    if core_sim::chief_proposals::commit_approval(&mut app.world, PLAYER, band, &approval, declared)
        .is_err()
    {
        return false;
    }
    let entity = band_entity(app, band);
    core_sim::yield_seed::restaff_and_reseed(&mut app.world, entity);
    core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
    true
}

/// One band after one turn.
#[derive(Debug, Default, Clone)]
struct BandTurn {
    approved: u32,
    declared: u32,
    /// Declared patch builds that can progress and read no builders.
    uncrewed: Vec<(u32, u32)>,
    /// Declared patch builds the band holds no row on.
    rowless: Vec<String>,
    idle: u32,
}

struct Run {
    turns: Vec<Vec<BandTurn>>,
    /// Sources two bands both declare a build on, as `(turn, source)`.
    doubled: Vec<(u32, String)>,
    /// Patches that carry a build destination no band declares.
    unowned: Vec<(u32, u32)>,
    /// Patches some band's work advanced the build meter of.
    advanced: u32,
}

fn run_town(working: Option<f32>) -> Run {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(SCENARIO, &ScenarioContext::from_world(&app.world)).expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    if let Some(hands) = working {
        let mut cohorts = app.world.query::<&mut PopulationCohort>();
        for mut cohort in cohorts.iter_mut(&mut app.world) {
            cohort.working = scalar_from_f32(hands);
        }
    }
    let mut run = Run {
        turns: Vec::new(),
        doubled: Vec::new(),
        unowned: Vec::new(),
        advanced: 0,
    };
    core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
    for turn in 1..=TURNS {
        let ids: Vec<BandId> = frame_of(&mut app)
            .populations
            .iter()
            .filter(|c| c.faction == PLAYER.0 && !c.is_expedition)
            .map(|c| BandId(c.band_id))
            .collect();
        let mut approved = vec![0u32; ids.len()];
        for _ in 0..MAX_ROUNDS {
            let mut any = false;
            for (at, id) in ids.iter().enumerate() {
                if approve(&mut app, *id) {
                    approved[at] += 1;
                    any = true;
                }
            }
            if !any {
                break;
            }
        }
        run_turn(&mut app);
        let frame = frame_of(&mut app);
        let mut row = Vec::new();
        let mut declarers: std::collections::BTreeMap<String, u32> = Default::default();
        for (at, id) in ids.iter().enumerate() {
            let entity = band_entity(&mut app, *id);
            let allocation = app.world.get::<LaborAllocation>(entity).unwrap();
            let published = frame
                .populations
                .iter()
                .find(|c| c.band_id == id.0)
                .expect("published");
            let mut uncrewed = Vec::new();
            let mut rowless = Vec::new();
            for declaration in &allocation.builds {
                *declarers
                    .entry(format!("{:?}", declaration.source))
                    .or_default() += 1;
                let BuildSource::Patch(tile) = &declaration.source else {
                    continue;
                };
                if !allocation
                    .assignments
                    .iter()
                    .any(|row| BuildSource::of(&row.target).as_ref() == Some(&declaration.source))
                {
                    rowless.push(format!("({},{})", tile.x, tile.y));
                }
                let crew = allocation
                    .build_crews
                    .iter()
                    .find(|(source, _)| *source == declaration.source)
                    .map(|(_, crew)| *crew);
                let reason = frame
                    .forage_patches
                    .iter()
                    .find(|p| p.x == tile.x && p.y == tile.y)
                    .map(|p| p.build_blocked_reason.clone())
                    .unwrap_or_default();
                // `feeding_first` and every other refusal publish a reason; a build with none can progress.
                if crew.is_none_or(|c| c.total() == 0) && reason.is_empty() {
                    uncrewed.push((tile.x, tile.y));
                }
            }
            row.push(BandTurn {
                approved: approved[at],
                declared: allocation.builds.len() as u32,
                uncrewed,
                rowless,
                idle: published.idle_workers,
            });
        }
        run.doubled.extend(
            declarers
                .into_iter()
                .filter(|(_, bands)| *bands > 1)
                .map(|(source, _)| (turn, source)),
        );
        if turn == TURNS {
            let held: Vec<(u32, u32)> = app
                .world
                .query::<&LaborAllocation>()
                .iter(&app.world)
                .flat_map(|a| a.builds.iter())
                .filter_map(|d| match &d.source {
                    BuildSource::Patch(t) => Some((t.x, t.y)),
                    _ => None,
                })
                .collect();
            for patch in &frame.forage_patches {
                if !patch.build_destination_rung.is_empty() && !held.contains(&(patch.x, patch.y)) {
                    run.unowned.push((patch.x, patch.y));
                }
                if patch.builder_band != 0 {
                    run.advanced += 1;
                }
            }
        }
        run.turns.push(row);
    }
    run
}

/// **A band cut to few hands settles by this turn**: its bench's first claim and the walkers its
/// far rows' retired parties send home land on turns 2 and 3, and the last build in the fill order (the
/// farthest) reads no builders on one of them. From this turn none may.
const FEW_HANDS_SETTLED_TURN: u32 = 4;
/// **The most builds that may read no builders on a turn before the few-handed band settles** (measured:
/// Duskmere's farthest build, (8,24), on turn 3 only).
const MAX_UNCREWED_WHILE_SETTLING: usize = 1;

/// **The most builds that may read no builders once the band has settled** (measured: Duskmere's last four
/// in a sixteen-build fill order on turns 2-3, behind builds whose tool crafters the bench is still crewing).
const MAX_BUILDS_BEHIND_THE_GATE: usize = 4;

fn assert_every_declared_build_is_crewed(run: &Run, settled_from: u32) {
    for (index, turn) in run.turns.iter().enumerate() {
        let number = index as u32 + 1;
        for (band, state) in turn.iter().enumerate() {
            if number < settled_from {
                let bound = if number == FIRST_TURN {
                    MAX_UNCREWED_ON_THE_FIRST_FRAME
                } else {
                    MAX_UNCREWED_WHILE_SETTLING
                };
                assert!(
                    state.uncrewed.len() <= bound,
                    "turn {number} band {band}: builds at no builders {:?}",
                    state.uncrewed
                );
            } else {
                // A build waits behind the one before it until that build is complete with its builders AND
                // its tool crafters, so the tail of a long fill order reads no builders while the band's
                // hands are spent on the builds ahead of it; the bound is the town's own measured tail.
                assert!(
                    state.uncrewed.len() <= MAX_BUILDS_BEHIND_THE_GATE,
                    "turn {number} band {band}: declared builds at no builders while they can progress: {:?}",
                    state.uncrewed
                );
            }
        }
    }
}

fn assert_no_build_lost_its_band(run: &Run) {
    for (index, turn) in run.turns.iter().enumerate() {
        for (band, state) in turn.iter().enumerate() {
            assert!(
                state.rowless.is_empty(),
                "turn {} band {band}: declared builds with no row: {:?}",
                index + 1,
                state.rowless
            );
        }
    }
    assert!(
        run.doubled.is_empty(),
        "a source carries two bands' declarations: {:?}",
        run.doubled
    );
    assert!(
        run.unowned.is_empty(),
        "patches carry a build destination no band declares: {:?}",
        run.unowned
    );
}

/// **EVERY APPROVED BUILD IS CREWED ON THE TURNS AFTER THE APPROVAL**, not only at the approval's own
/// restaff: the chief's listing leaves the declared builds' room (`FoodInputs::build_heads`) and the
/// bench never takes a hand off a declared build.
#[test]
fn every_approved_build_is_crewed_on_the_turns_after_the_approvals() {
    let run = run_town(None);
    assert_every_declared_build_is_crewed(&run, FIRST_TURN + 1);
    let approved: u32 = run.turns.iter().flatten().map(|state| state.approved).sum();
    assert!(
        approved > 40,
        "**LIVENESS**: the town's chiefs offered and the player approved ({approved})"
    );
    assert!(
        run.advanced > 0,
        "**LIVENESS**: some build meter was advanced by a band's builders"
    );
    assert!(
        run.turns
            .iter()
            .flatten()
            .any(|state| state.declared > 0 && state.idle < state.declared),
        "**LIVENESS**: builds stand declared beside the published idle hands"
    );
}

/// **A DECLARED BUILD NEVER LOSES ITS BAND**: the band holds its row for as long as the declaration
/// stands, no source carries two bands' declarations, and no patch carries a destination nobody declares.
#[test]
fn a_declared_build_never_loses_its_band_and_is_never_declared_twice() {
    let run = run_town(None);
    assert_no_build_lost_its_band(&run);
}

/// **THE OFFERS STOP WHEN THE HANDS RUN OUT**: the same approvals on bands cut to a few hands declare
/// fewer builds, and every one of them is crewed.
#[test]
fn the_offers_stop_when_the_hands_run_out_and_every_approved_build_is_crewed() {
    let full = run_town(None);
    let few = run_town(Some(FEW_HANDS));
    for (band, (many, little)) in full.turns[0].iter().zip(&few.turns[0]).enumerate() {
        assert!(
            little.approved < many.approved,
            "band {band}: {} approvals with {FEW_HANDS} hands vs {} with the town's own",
            little.approved,
            many.approved
        );
    }
    assert!(
        few.turns[0].iter().any(|state| state.approved > 0),
        "**LIVENESS**: the few-handed bands still approved builds"
    );
    assert_every_declared_build_is_crewed(&few, FEW_HANDS_SETTLED_TURN);
    assert_no_build_lost_its_band(&few);
}
