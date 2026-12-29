//! **THE WARN-OFF PLAYTEST** (#844, `core_sim/scenarios/warn_off_playtest.json`): the player is a
//! tribe with a standing guard; beside it live a weaker peaceful people (`forager`) and a stronger
//! raiding one (`garrison`), both played by the built `sim_ai` with the SHIPPED profiles and levers.
//!
//! * the player's economy and guard read as a working one on the load frame and on turns 1, 3 and 8
//!   (the rivals' on their own seats' load frames, in every real-sockets run below);
//! * every claim the file's `note` makes is walked over the real sockets (`server` + two `sim_ai`,
//!   this test as seat 0, sending only what a player has): the weaker people answers a demand with
//!   an offer to pay to stay or by leaving, the player refuses or accepts, the guard scatters the
//!   crew and holds, then razes or takes; the garrison's own demand and each answer to it;
//! * the `note` names each band by its real name and tile, and those are the names on the wire.
//!
//! **Port blocks**: 46200 and up, ten apart (`ai_warn_off_scenario.rs` holds 46000-46100).

mod common;

use common::war_playtest::{economy_faults, guard_faults, load_world, pen_faults, published};
use common::warn_off_play::Play;
use core_sim::run_turn;
use serde_json::Value;
use sim_runtime::{
    CommandPayload, DealingReply, DealingSource, TradeCargoItem, UnitOrderAction, WorldSnapshot,
    WARN_SOURCE_TILE,
};

const FILE: &str = include_str!("../scenarios/warn_off_playtest.json");
const FILE_PATH: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/scenarios/warn_off_playtest.json"
);

const PLAYER: u32 = 0;
const WEAK: u32 = 1;
const RAIDER: u32 = 2;
const PLAYER_BANDS: usize = 3;
/// Snowreach's camps: the raiders' own and the small one beside it that makes it a tribe.
const RAIDER_BANDS: usize = 3;
/// Turns the two tribes are watched to still stand after the load (a scenario tribe that is not
/// kept by the game's own closeness rule dissolves on the first turn).
const TRIBES_HOLD_TURNS: u32 = 3;
/// The corrals the file holds: an aurochs and a boar pen for each of the player's three bands.
const PEN_COUNT: usize = 6;
/// The turns whose published frame is checked for the economy and the guard.
const CHECKED_TURNS: [u32; 3] = [1, 3, 8];

/// Port blocks, ten apart.
const PORT_TAKE: u16 = 46200;
const PORT_RAZE: u16 = 46210;
const PORT_ACCEPT: u16 = 46220;
const PORT_MINOR: u16 = 46230;
const PORT_PEACE: u16 = 46270;
const PORT_QUIET: u16 = 46280;
/// How long the quiet run is watched, in turns after the load.
const QUIET_TURNS: u64 = 40;
const PORT_REFUSE_RAIDER: u16 = 46240;
const PORT_LEAVE_RAIDER: u16 = 46250;
const PORT_PAY_RAIDER: u16 = 46260;

/// The places, as the file's `note` names them.
const WEST_CAMP: (u32, u32) = (10, 11);
const HOME_CAMP: (u32, u32) = (13, 11);
const EAST_CAMP: (u32, u32) = (16, 11);
const WEAK_CAMP: (u32, u32) = (7, 11);
const RAIDER_CAMP: (u32, u32) = (20, 11);
/// The weaker people's farm that is a real share of its food (the one it offers to pay to stay on).
const MAJOR_FARM: (u32, u32) = (8, 10);
/// Its farm that is a small share of its food (the one it leaves when told to).
const MINOR_FARM: (u32, u32) = (7, 9);
/// The patch the raiding people and the player's `east` band both work.
const SHARED_PATCH: (u32, u32) = (18, 12);

/// The names the note uses, and the ones the wire gives the bands and peoples.
const NAMES: [(&str, (u32, u32), u32); 5] = [
    ("Rushford", HOME_CAMP, PLAYER),
    ("Millstone", EAST_CAMP, PLAYER),
    ("Duskmere", WEST_CAMP, PLAYER),
    ("Rookhollow", WEAK_CAMP, WEAK),
    ("Snowreach", RAIDER_CAMP, RAIDER),
];

/// Ticks each stage is given before the test gives up and says where the chain stopped.
const TICKS_DEMAND_ANSWERED: u64 = 8;
const TICKS_ONE_STEP: u64 = 12;
const TICKS_PEACE: u64 = 16;
const TICKS_MARCH_AND_HOLD: u64 = 20;
const TICKS_RAIDER_DEMANDS: u64 = 8;
const TICKS_RAIDER_SCATTERS: u64 = 20;
const TICKS_CONTRACT_RUNS: u64 = 12;
/// How long the player's guard may be watched after a leave or a deal, to see the raiders stay home.
const TICKS_WATCHED_QUIET: u64 = 14;
/// The turns the pay-to-stay offers run for (`stay.default_turns`, echoed on the wire).
const STAY_TURNS: u32 = 20;
/// What the player offers the raiding people to stay: each good, in units.
const PAY_UNITS: f32 = 20.0;
const PAY_GOODS: [&str; 3] = ["stone", "wood", "hide"];
/// The envoy of a demand: one pair of hands.
const ENVOY_WORKERS: u32 = 1;
/// Turns after the farm is the player's within which Duskmere has hands on it, with no help.
const TICKS_TAKEN_FARM_WORKED: u64 = 3;

fn file() -> Value {
    serde_json::from_str(FILE).expect("the scenario parses")
}

fn tile(t: (u32, u32)) -> DealingSource {
    DealingSource::Tile { x: t.0, y: t.1 }
}

fn band_at(view: &WorldSnapshot, faction: u32, at: (u32, u32)) -> u64 {
    view.populations
        .iter()
        .find(|b| b.faction == faction && !b.is_expedition && (b.current_x, b.current_y) == at)
        .unwrap_or_else(|| panic!("no band of faction {faction} at {at:?}"))
        .band_id
}

fn works(view: &WorldSnapshot, faction: u32, at: (u32, u32)) -> bool {
    view.warn_off
        .foreign_workings
        .iter()
        .any(|w| w.faction == faction && w.source.kind == WARN_SOURCE_TILE && (w.x, w.y) == at)
}

fn dealing(view: &WorldSnapshot, kind: &str, from: u32, to: u32) -> Option<u64> {
    view.dealings
        .iter()
        .find(|d| d.kind == kind && d.sender_faction == from && d.receiver_faction == to)
        .map(|d| d.id)
}

fn refused(view: &WorldSnapshot, demander: u32, refuser: u32, at: (u32, u32)) -> bool {
    view.warn_off
        .refused_demands
        .iter()
        .any(|r| r.demander == demander && r.refuser == refuser && (r.source.x, r.source.y) == at)
}

fn promised(view: &WorldSnapshot, promiser: u32, to: u32, at: (u32, u32)) -> bool {
    view.warn_off
        .leave_promises
        .iter()
        .any(|p| p.promiser == promiser && p.to == to && (p.source.x, p.source.y) == at)
}

fn held_by(view: &WorldSnapshot, holder: u32, against: u32, at: (u32, u32)) -> bool {
    view.warn_off
        .held_sources
        .iter()
        .any(|h| h.holder == holder && h.against == against && (h.source.x, h.source.y) == at)
}

fn contract_running(view: &WorldSnapshot, payer: u32, demander: u32, at: (u32, u32)) -> bool {
    view.warn_off.stay_contracts.iter().any(|c| {
        c.payer == payer
            && c.demander == demander
            && (c.source.x, c.source.y) == at
            && c.state == sim_runtime::STAY_STATE_RUNNING
    })
}

fn patch_owner(view: &WorldSnapshot, at: (u32, u32)) -> Option<Option<u32>> {
    view.forage_patches
        .iter()
        .find(|p| (p.x, p.y) == at)
        .map(|p| p.owner)
}

fn player_row_on(view: &WorldSnapshot, camp: (u32, u32), at: (u32, u32)) -> u32 {
    view.populations
        .iter()
        .filter(|b| b.faction == PLAYER && !b.is_expedition && (b.current_x, b.current_y) == camp)
        .flat_map(|b| b.labor_assignments.iter())
        .filter(|row| row.kind == "forage" && (row.target_x, row.target_y) == at)
        .map(|row| row.workers)
        .sum()
}

/// The player's standing guard: the unit that holds the soldiers at home.
fn guard_id(view: &WorldSnapshot) -> u64 {
    view.army
        .iter()
        .find(|u| (u.kind == "squad" || (u.kind == "guard" && u.level == 0)) && u.status == "home")
        .expect("the guard stands at home")
        .id
}

fn cargo(units: f32) -> Vec<TradeCargoItem> {
    PAY_GOODS
        .iter()
        .map(|id| TradeCargoItem {
            id: (*id).to_owned(),
            is_material: true,
            amount: units,
        })
        .collect()
}

/// Every rival's economy on its own seat's load frame is a working one.
fn assert_rivals_open_working(play: &Play) {
    for rival in &play.rivals {
        assert!(
            rival.load_faults.is_empty(),
            "faction {}'s load frame:\n{}",
            rival.faction,
            rival.load_faults.join("\n")
        );
    }
}

/// The player sees the demand the weaker people can be told to leave: both farms in sight.
fn start_with_weak_people_in_sight(case: &str, port: u16) -> Play {
    let mut play = Play::start(case, port, FILE, FILE_PATH);
    assert_rivals_open_working(&play);
    play.until(
        "both of the weaker people's farms are in sight",
        TICKS_ONE_STEP,
        |v| works(v, WEAK, MAJOR_FARM) && works(v, WEAK, MINOR_FARM),
    );
    play
}

/// Tell the weaker people to leave `farm`, from `Duskmere`; returns the ticks since the load.
fn tell_weak_people_to_leave(play: &mut Play, farm: (u32, u32)) {
    let west = band_at(&play.view, PLAYER, WEST_CAMP);
    let weak = band_at(&play.view, WEAK, WEAK_CAMP);
    play.send(
        CommandPayload::DemandLeave {
            faction_id: PLAYER,
            band_id: Some(west),
            destination_band_id: weak,
            source: tile(farm),
            envoy_workers: Some(ENVOY_WORKERS),
        },
        "the player's demand",
    );
}

/// Walk the chain to the point the guard holds the weaker people's major farm, then `finish`.
fn scatter_and_hold(case: &str, port: u16) -> (Play, Vec<(&'static str, u64)>) {
    let mut play = start_with_weak_people_in_sight(case, port);
    let mut stages = Vec::new();
    assert!(
        patch_owner(&play.view, MAJOR_FARM) == Some(Some(WEAK)),
        "the farm is the weaker people's"
    );
    tell_weak_people_to_leave(&mut play, MAJOR_FARM);
    let (_, t) = play.until(
        "the weaker people answers with an offer to pay to stay",
        TICKS_DEMAND_ANSWERED,
        |v| dealing(v, "stay_offer", WEAK, PLAYER).is_some(),
    );
    stages.push(("stay offer arrives", t));
    let offer = dealing(&play.view, "stay_offer", WEAK, PLAYER).expect("found above");
    assert!(
        play.view
            .dealings
            .iter()
            .any(|d| d.id == offer && d.answers_demand && d.stay_turns == STAY_TURNS),
        "the offer answers the demand and runs the default turns"
    );
    play.send(
        CommandPayload::AnswerDealing {
            faction: PLAYER,
            dealing_id: offer,
            reply: DealingReply::Refuse,
        },
        "the player turns the offer down",
    );
    let (_, t) = play.until("the demand stands refused", TICKS_ONE_STEP, |v| {
        refused(v, PLAYER, WEAK, MAJOR_FARM)
    });
    stages.push(("demand refused", t));
    let guard = guard_id(&play.view);
    let weak = band_at(&play.view, WEAK, WEAK_CAMP);
    play.send(
        CommandPayload::UnitOrder {
            faction_id: PLAYER,
            action: UnitOrderAction::March {
                unit: guard,
                target_band: weak,
                food_turns: None,
                muster: None,
                source: Some(tile(MAJOR_FARM)),
            },
        },
        "the guard marches at the farm",
    );
    let (_, t) = play.until("the guard holds the farm", TICKS_MARCH_AND_HOLD, |v| {
        held_by(v, PLAYER, WEAK, MAJOR_FARM)
    });
    stages.push(("guard holds", t));
    assert!(
        play.view
            .command_events
            .iter()
            .any(|e| e.kind == "source_scattered"
                && e.detail
                    .as_deref()
                    .is_some_and(|d| d.contains("status=scattered"))),
        "the crew was scattered off the farm\n{}",
        play.dump()
    );
    (play, stages)
}

fn report(case: &str, stages: &[(&str, u64)]) {
    let line = stages
        .iter()
        .map(|(what, t)| format!("{what}: {t}"))
        .collect::<Vec<_>>()
        .join(", ");
    eprintln!("STAGES {case} (ticks after the load): {line}");
}

#[test]
fn the_player_opens_a_working_economy_with_its_guard_standing() {
    let asked = common::war_playtest::soldiers_asked(&file(), u64::from(PLAYER));
    assert!(asked > 0, "the file seeds soldiers");
    let mut app = load_world(FILE);
    let frame = published(&mut app);
    for faults in [
        economy_faults(&frame, PLAYER, PLAYER_BANDS),
        pen_faults(&frame, PEN_COUNT, false),
        guard_faults(&frame, asked),
    ] {
        assert!(faults.is_empty(), "load:\n{}", faults.join("\n"));
    }
    for turn in 1..=*CHECKED_TURNS.last().unwrap() {
        run_turn(&mut app);
        if CHECKED_TURNS.contains(&turn) {
            let frame = published(&mut app);
            for faults in [
                economy_faults(&frame, PLAYER, PLAYER_BANDS),
                pen_faults(&frame, PEN_COUNT, true),
                guard_faults(&frame, asked),
            ] {
                assert!(faults.is_empty(), "turn {turn}:\n{}", faults.join("\n"));
            }
        }
    }
}

/// **Each step of the note starts from a place the new rules allow** (#844): the player's tribe asks
/// about farms Duskmere works too; Snowreach has a tribe and works the patch it asks about;
/// Rookhollow is a lone band that can only answer. Read off the loaded world, not the wire.
#[test]
fn each_steps_precondition_holds_on_load() {
    use core_sim::{works_source, FactionId, SourceRef};
    let mut app = load_world(FILE);
    let has_tribe =
        |app: &bevy::app::App, faction: u32| core_sim::has_tribe(&app.world, FactionId(faction));
    assert!(has_tribe(&app, PLAYER), "the player's people has its tribe");
    assert!(has_tribe(&app, RAIDER), "Snowreach has a tribe");
    assert!(
        !has_tribe(&app, WEAK),
        "Rookhollow is a lone band: it can only answer"
    );
    let source = |at: (u32, u32)| SourceRef::tile(bevy::math::UVec2::new(at.0, at.1));
    for farm in [MAJOR_FARM, MINOR_FARM] {
        assert!(
            works_source(&mut app.world, FactionId(PLAYER), &source(farm)),
            "Duskmere works {farm:?} too"
        );
        assert!(
            works_source(&mut app.world, FactionId(WEAK), &source(farm)),
            "Rookhollow works {farm:?}"
        );
    }
    assert!(
        works_source(&mut app.world, FactionId(RAIDER), &source(SHARED_PATCH)),
        "Snowreach works the patch it asks about"
    );
    assert!(
        works_source(&mut app.world, FactionId(PLAYER), &source(SHARED_PATCH)),
        "Millstone works the patch Snowreach asks about"
    );
    for _ in 0..TRIBES_HOLD_TURNS {
        run_turn(&mut app);
    }
    assert!(has_tribe(&app, PLAYER), "the player's tribe holds");
    assert!(has_tribe(&app, RAIDER), "Snowreach's tribe holds");
    let frame = published(&mut app);
    let faults = economy_faults(&frame, RAIDER, RAIDER_BANDS);
    assert!(
        faults.is_empty(),
        "Snowreach's camps:\n{}",
        faults.join("\n")
    );
}

#[test]
fn the_note_names_the_bands_where_the_wire_puts_them() {
    let mut app = load_world(FILE);
    let frame = published(&mut app);
    let note = file()["note"].as_str().expect("a note").to_owned();
    for (name, at, faction) in NAMES {
        assert!(note.contains(name), "the note names {name}");
        let tile_text = format!("({}, {})", at.0, at.1);
        assert!(note.contains(&tile_text), "the note gives {tile_text}");
        if faction == PLAYER {
            let band = frame
                .populations
                .iter()
                .find(|b| b.name == name)
                .unwrap_or_else(|| panic!("{name} is on the frame"));
            assert_eq!(
                (band.current_x, band.current_y),
                at,
                "{name} stands where the note says"
            );
        }
    }
}

#[test]
fn a_demand_on_the_weaker_peoples_big_farm_is_met_with_an_offer_to_pay_and_a_refusal_ends_in_a_take(
) {
    let (mut play, mut stages) = scatter_and_hold("warn_off_take", PORT_TAKE);
    let west = band_at(&play.view, PLAYER, WEST_CAMP);
    let guard = play
        .view
        .army
        .iter()
        .find(|u| u.status == "holding")
        .expect("a holding unit")
        .id;
    play.send(
        CommandPayload::UnitOrder {
            faction_id: PLAYER,
            action: UnitOrderAction::Source {
                unit: guard,
                order: "take".into(),
                band: Some(west),
            },
        },
        "the guard takes the farm",
    );
    let (_, t) = play.until("the farm is the player's", TICKS_ONE_STEP, |v| {
        patch_owner(v, MAJOR_FARM) == Some(Some(PLAYER))
    });
    play.until(
        "Duskmere works the farm it took",
        TICKS_TAKEN_FARM_WORKED,
        |v| player_row_on(v, WEST_CAMP, MAJOR_FARM) > 0,
    );
    stages.push(("take", t));
    report("take", &stages);
}

#[test]
fn a_demand_on_the_weaker_peoples_big_farm_and_a_refusal_can_end_in_a_raze() {
    let (mut play, mut stages) = scatter_and_hold("warn_off_raze", PORT_RAZE);
    let guard = play
        .view
        .army
        .iter()
        .find(|u| u.status == "holding")
        .expect("a holding unit")
        .id;
    play.send(
        CommandPayload::UnitOrder {
            faction_id: PLAYER,
            action: UnitOrderAction::Source {
                unit: guard,
                order: "raze".into(),
                band: None,
            },
        },
        "the guard razes the farm",
    );
    let (_, t) = play.until("the farm is wild ground again", TICKS_ONE_STEP, |v| {
        patch_owner(v, MAJOR_FARM) == Some(None)
    });
    stages.push(("raze", t));
    report("raze", &stages);
}

/// Whether the viewer's people is at war with `other` (the wire lists a hostility to each of its
/// two peoples, naming the other).
fn at_war(view: &WorldSnapshot, other: u32) -> bool {
    view.warn_off
        .hostilities
        .iter()
        .any(|h| h.other_faction == other)
}

#[test]
fn proposing_peace_after_the_guard_holds_the_farm_ends_the_hostility_and_sends_the_guard_home() {
    let (mut play, mut stages) = scatter_and_hold("warn_off_peace", PORT_PEACE);
    assert!(at_war(&play.view, WEAK), "the scatter opened a hostility");
    let west = band_at(&play.view, PLAYER, WEST_CAMP);
    let weak = band_at(&play.view, WEAK, WEAK_CAMP);
    let guard = play
        .view
        .army
        .iter()
        .find(|u| u.status == "holding")
        .expect("a holding unit")
        .id;
    play.send(
        CommandPayload::ProposePeace {
            faction_id: PLAYER,
            band_id: Some(west),
            destination_band_id: weak,
            envoy_workers: Some(ENVOY_WORKERS),
            give: Vec::new(),
        },
        "the player proposes peace",
    );
    let (_, t) = play.until(
        "the hostility ends and nobody holds the farm",
        TICKS_PEACE,
        |v| !at_war(v, WEAK) && !held_by(v, PLAYER, WEAK, MAJOR_FARM),
    );
    // The guard that held the farm is heading home or already home: never still holding or
    // marching on the source.
    let status = play
        .view
        .army
        .iter()
        .find(|u| u.id == guard)
        .map(|u| u.status.clone())
        .expect("the guard is on the frame");
    assert!(
        status == "returning" || status == "home",
        "the guard heads home once peace is made, not {status}"
    );
    stages.push(("peace", t));
    report("peace", &stages);
}

#[test]
fn accepting_the_weaker_peoples_offer_starts_a_stay_contract_and_its_crew_stays() {
    let mut play = start_with_weak_people_in_sight("warn_off_accept", PORT_ACCEPT);
    tell_weak_people_to_leave(&mut play, MAJOR_FARM);
    let (_, t0) = play.until("the offer arrives", TICKS_DEMAND_ANSWERED, |v| {
        dealing(v, "stay_offer", WEAK, PLAYER).is_some()
    });
    let offer = dealing(&play.view, "stay_offer", WEAK, PLAYER).expect("found above");
    play.send(
        CommandPayload::AnswerDealing {
            faction: PLAYER,
            dealing_id: offer,
            reply: DealingReply::Accept {
                returned: Vec::new(),
            },
        },
        "the player takes the deal",
    );
    let (_, t1) = play.until("the stay contract runs", TICKS_CONTRACT_RUNS, |v| {
        contract_running(v, WEAK, PLAYER, MAJOR_FARM)
    });
    assert!(
        works(&play.view, WEAK, MAJOR_FARM),
        "the weaker people still works the farm"
    );
    assert!(
        !refused(&play.view, PLAYER, WEAK, MAJOR_FARM),
        "the demand is not left refused"
    );
    report(
        "accept",
        &[("stay offer arrives", t0), ("contract runs", t1)],
    );
}

#[test]
fn the_weaker_people_leaves_its_small_farm_when_told_to() {
    let mut play = start_with_weak_people_in_sight("warn_off_minor", PORT_MINOR);
    tell_weak_people_to_leave(&mut play, MINOR_FARM);
    let (_, t) = play.until(
        "the weaker people promises to leave the small farm",
        TICKS_DEMAND_ANSWERED,
        |v| promised(v, WEAK, PLAYER, MINOR_FARM),
    );
    assert!(
        !works(&play.view, WEAK, MINOR_FARM),
        "nobody of theirs works it now"
    );
    assert!(works(&play.view, WEAK, MAJOR_FARM), "the other farms stand");
    report("minor", &[("leaves", t)]);
}

/// Wait for the raiding people's own demand to reach the player.
fn raider_demands(case: &str, port: u16) -> (Play, u64, u64) {
    let mut play = Play::start(case, port, FILE, FILE_PATH);
    assert_rivals_open_working(&play);
    let (_, t) = play.until(
        "the raiding people tells the player to leave the shared patch",
        TICKS_RAIDER_DEMANDS,
        |v| dealing(v, "demand", RAIDER, PLAYER).is_some(),
    );
    let id = dealing(&play.view, "demand", RAIDER, PLAYER).expect("found above");
    (play, id, t)
}

#[test]
fn the_raiding_people_demands_unprompted_and_its_soldiers_hold_the_patch_after_a_refusal() {
    let (mut play, demand, t0) = raider_demands("warn_off_raider_refused", PORT_REFUSE_RAIDER);
    assert!(play
        .view
        .dealings
        .iter()
        .any(|d| d.id == demand && (d.source.x, d.source.y) == SHARED_PATCH));
    assert!(
        player_row_on(&play.view, EAST_CAMP, SHARED_PATCH) > 0,
        "Millstone works the patch"
    );
    play.send(
        CommandPayload::AnswerDealing {
            faction: PLAYER,
            dealing_id: demand,
            reply: DealingReply::Refuse,
        },
        "the player refuses",
    );
    let (_, t1) = play.until("the refusal stands", TICKS_ONE_STEP, |v| {
        refused(v, RAIDER, PLAYER, SHARED_PATCH)
    });
    let (_, t2) = play.until(
        "the raiders' soldiers hold the patch",
        TICKS_RAIDER_SCATTERS,
        |v| held_by(v, RAIDER, PLAYER, SHARED_PATCH),
    );
    assert_eq!(
        player_row_on(&play.view, EAST_CAMP, SHARED_PATCH),
        0,
        "Millstone's crew was scattered"
    );
    report(
        "raider refused",
        &[
            ("demand arrives", t0),
            ("refusal stands", t1),
            ("soldiers hold", t2),
        ],
    );
}

#[test]
fn leaving_when_the_raiding_people_demands_keeps_its_soldiers_home() {
    let (mut play, demand, t0) = raider_demands("warn_off_raider_leaves", PORT_LEAVE_RAIDER);
    play.send(
        CommandPayload::AnswerDealing {
            faction: PLAYER,
            dealing_id: demand,
            reply: DealingReply::Accept {
                returned: Vec::new(),
            },
        },
        "the player leaves",
    );
    let (_, t1) = play.until(
        "the player has promised to leave the patch",
        TICKS_ONE_STEP,
        |v| promised(v, PLAYER, RAIDER, SHARED_PATCH),
    );
    assert_eq!(
        player_row_on(&play.view, EAST_CAMP, SHARED_PATCH),
        0,
        "Millstone's crew is off it"
    );
    let until = play.since_load() + TICKS_WATCHED_QUIET;
    while play.since_load() < until {
        play.step();
        assert!(
            play.view.warn_off.held_sources.is_empty(),
            "nobody holds anything\n{}",
            play.dump()
        );
        assert!(
            play.view.warn_off.hostilities.is_empty(),
            "no hostility opens\n{}",
            play.dump()
        );
    }
    report(
        "raider leaves",
        &[("demand arrives", t0), ("promise stands", t1)],
    );
}

#[test]
fn the_two_rivals_leave_each_other_and_the_player_alone_for_forty_turns_once_the_demand_is_met() {
    let (mut play, demand, _) = raider_demands("warn_off_quiet", PORT_QUIET);
    play.send(
        CommandPayload::AnswerDealing {
            faction: PLAYER,
            dealing_id: demand,
            reply: DealingReply::Accept {
                returned: Vec::new(),
            },
        },
        "the player leaves",
    );
    let start = play
        .view
        .populations
        .iter()
        .filter(|b| b.faction == PLAYER && !b.is_expedition)
        .map(|b| b.size)
        .sum::<u32>();
    while play.since_load() < QUIET_TURNS {
        play.step();
        assert!(
            play.view.warn_off.hostilities.is_empty(),
            "a hostility opened\n{}",
            play.dump()
        );
        assert!(
            play.view.warn_off.held_sources.is_empty(),
            "a source is held\n{}",
            play.dump()
        );
        assert!(
            play.view.battles.is_empty(),
            "a battle opened\n{}",
            play.dump()
        );
    }
    let end = play
        .view
        .populations
        .iter()
        .filter(|b| b.faction == PLAYER && !b.is_expedition)
        .map(|b| b.size)
        .sum::<u32>();
    assert!(
        end >= start,
        "the player's people did not shrink: {start} -> {end}"
    );
    report("quiet", &[("forty turns held", play.since_load())]);
}

#[test]
fn paying_the_raiding_people_to_stay_starts_a_contract_and_its_soldiers_stay_home() {
    let (mut play, demand, t0) = raider_demands("warn_off_raider_pays", PORT_PAY_RAIDER);
    play.send(
        CommandPayload::AnswerDealing {
            faction: PLAYER,
            dealing_id: demand,
            reply: DealingReply::CounterStay {
                turns: STAY_TURNS,
                pay: cargo(PAY_UNITS),
            },
        },
        "the player offers to pay to stay",
    );
    let (_, t1) = play.until("the stay contract runs", TICKS_CONTRACT_RUNS, |v| {
        contract_running(v, PLAYER, RAIDER, SHARED_PATCH)
    });
    let until = play.since_load() + TICKS_WATCHED_QUIET;
    while play.since_load() < until {
        play.step();
        assert!(
            play.view.warn_off.held_sources.is_empty(),
            "nobody holds anything\n{}",
            play.dump()
        );
        assert!(
            play.view.warn_off.hostilities.is_empty(),
            "no hostility opens\n{}",
            play.dump()
        );
    }
    assert!(
        contract_running(&play.view, PLAYER, RAIDER, SHARED_PATCH),
        "the contract still runs"
    );
    report(
        "raider paid",
        &[("demand arrives", t0), ("contract runs", t1)],
    );
}
