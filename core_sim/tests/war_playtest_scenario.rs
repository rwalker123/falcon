//! ⛔ **THE WAR PLAYTEST, OVER THE REAL SOCKETS** (#850, `core_sim/scenarios/war_playtest.json`).
//!
//! The built `server` loads the shipped scenario; the built `sim_ai` plays the file's `rivals`
//! entry (faction 1, the `rover` profile) while this test plays the human seat 0 through a
//! connection of its own, submitting `ready` and nothing else. The rival's `War` specialist
//! drafts a unit from its home guard, marches it at the human camp, and a battle opens there with
//! the rival's unit as the attacker. Everything asserted is read off the frames the human seat is
//! sent, and the numbers come from the file (the rival entry, the bands).
//!
//! A second group of tests holds the `rivals` section's refusals in the loader (no sockets).

mod common;

use std::fs;
use std::time::{Duration, Instant};

use common::ai_process::{log_tail, sim_ai_binary, strip_ansi};
use common::seat_harness::{spawn_sim_ai, start_server, Link};
use core_sim::build_test_app;
use core_sim::scenario::{parse_scenario, ScenarioContext};
use serde_json::{json, Value};
use sim_runtime::{CommandPayload, FramePayload, OrdersDirective, QueryReply, WorldSnapshot};

const FILE: &str = include_str!("../scenarios/war_playtest.json");
const FILE_PATH: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/scenarios/war_playtest.json");
const HUMAN_SEAT: u32 = 0;
/// This scenario's port block (`ai_seat_scenario.rs` 45300/45500, `ai_record_import.rs` 45400,
/// `ai_dealings_scenario.rs` 45600).
const TEST_PORT_BASE: u16 = 45700;
const LOAD_REQUEST_ID: u64 = 10;
const HUMAN_CLAIM_ID: u64 = 100;
const RIVAL_PROBE_CLAIM_ID: u64 = 200;
/// The rival plays far more turns than the scenario needs; it is killed with the test.
const AI_TURNS: u64 = 200;
/// Ticks the rival is given to draft, march and open the battle (the file's rival is three to
/// four hexes away; observed opening tick plus margin).
const MAX_TICKS_TO_BATTLE: u64 = 15;
const SEAT_CLAIM_TIMEOUT: Duration = Duration::from_secs(60);
const SEAT_CLAIM_POLL: Duration = Duration::from_millis(50);
/// The wire token of a unit-led battle (`BattleState::attacker_kind`).
const ATTACKER_KIND_UNIT: &str = "unit";

fn file() -> Value {
    serde_json::from_str(FILE).expect("the scenario parses")
}

fn rival_entry() -> Value {
    file()["rivals"][0].clone()
}

fn fold(snapshot: &mut WorldSnapshot, frame: FramePayload) {
    match frame {
        FramePayload::Snapshot(full) => *snapshot = full,
        FramePayload::Delta(delta) => snapshot
            .apply_delta(&delta)
            .unwrap_or_else(|err| panic!("a delta did not apply: {err:?}")),
    }
}

fn rival_claims(log_path: &std::path::Path, faction: u32) -> usize {
    let log = fs::read_to_string(log_path).unwrap_or_default();
    strip_ansi(&log)
        .lines()
        .filter(|line| {
            line.contains("seat.claimed") && line.contains(&format!("faction={faction}"))
        })
        .count()
}

#[test]
fn a_rover_rival_drafts_marches_and_opens_a_battle_at_the_human_camp() {
    let rival = rival_entry();
    let rival_faction = u32::try_from(rival["faction"].as_u64().expect("faction")).expect("u32");
    let profile = rival["profile"].as_str().expect("profile").to_owned();
    let difficulty = rival["difficulty"].as_str().expect("difficulty").to_owned();

    let server = start_server("war_playtest_scenario", TEST_PORT_BASE, None);
    let sim_ai = sim_ai_binary();

    // Load the shipped file through the server's own verb.
    {
        let mut loader = Link::open(server.ports.command, &server.log_path);
        loader.write(
            CommandPayload::LoadScenario {
                request_id: LOAD_REQUEST_ID,
                path: FILE_PATH.to_owned(),
            },
            "the scenario load",
        );
        match loader.read_reply(LOAD_REQUEST_ID, "the scenario load") {
            QueryReply::ScenarioOp(reply) => {
                assert!(reply.ok, "the scenario was refused: {:?}", reply.refusals)
            }
            other => loader.fail(&format!("the load was answered with {other:?}")),
        }
    }

    // The human's seat, held for the whole run: the turn waits for its `ready`.
    let mut human = Link::open(server.ports.command, &server.log_path);
    let claim = human.claim_seat(HUMAN_CLAIM_ID, HUMAN_SEAT);
    assert!(claim.ok, "seat {HUMAN_SEAT}: {}", claim.error);
    let mut view = human.full_frame_for(server.ports.stream, claim.seat_token);
    let home = view
        .populations
        .iter()
        .find(|c| c.faction == HUMAN_SEAT && !c.is_expedition)
        .expect("the human band");
    let home_band = home.band_id;
    assert_eq!(
        home.idle_workers, 0,
        "the human band opens with no idle hand"
    );
    assert!(
        home.food_income >= home.food_consumption,
        "the human band opens fed: income {} vs need {}",
        home.food_income,
        home.food_consumption
    );

    // The rival's own camp, read through its own seat and then released for the AI: it opens as
    // a working economy too (a raid is a choice, not a way out of hunger).
    {
        let mut probe = Link::open(server.ports.command, &server.log_path);
        let claim = probe.claim_seat(RIVAL_PROBE_CLAIM_ID, rival_faction);
        assert!(claim.ok, "seat {rival_faction}: {}", claim.error);
        let frame = probe.full_frame_for(server.ports.stream, claim.seat_token);
        let camp = frame
            .populations
            .iter()
            .find(|c| c.faction == rival_faction && !c.is_expedition)
            .expect("the rival band");
        assert_eq!(
            camp.idle_workers, 0,
            "the rival band opens with no idle hand: size {} working {} income {} need {}",
            camp.size, camp.working_age, camp.food_income, camp.food_consumption
        );
        assert!(
            camp.food_income >= camp.food_consumption,
            "the rival band opens fed: income {} vs need {}",
            camp.food_income,
            camp.food_consumption
        );
    }

    let log_dir = server.scratch.dir.join("seat_logs");
    let ai = spawn_sim_ai(
        &sim_ai,
        &server,
        rival_faction,
        &[
            "--brain",
            "utility",
            "--profile",
            &profile,
            "--difficulty",
            &difficulty,
        ],
        AI_TURNS,
        Some(&log_dir),
    );
    let deadline = Instant::now() + SEAT_CLAIM_TIMEOUT;
    while rival_claims(&server.log_path, rival_faction) == 0 {
        assert!(
            Instant::now() < deadline,
            "the AI never claimed seat {rival_faction}\n{}",
            log_tail(&ai.log_path)
        );
        std::thread::sleep(SEAT_CLAIM_POLL);
    }

    let mut readied: Option<u64> = None;
    let start_tick = view.header.tick;
    let mut opened_at = None;
    let mut starved_at = None;
    let mut ready = |human: &mut Link, view: &WorldSnapshot| {
        let tick = view.header.tick;
        if readied.is_none_or(|last| tick > last) {
            human.write(
                CommandPayload::Orders {
                    faction_id: HUMAN_SEAT,
                    directive: OrdersDirective::Ready,
                },
                "the human's ready",
            );
            readied = Some(tick);
        }
    };
    ready(&mut human, &view);
    while view.header.tick < start_tick + MAX_TICKS_TO_BATTLE {
        let frame = human.next_frame();
        fold(&mut view, frame);
        ready(&mut human, &view);
        if let Some(band) = view
            .populations
            .iter()
            .find(|c| c.band_id == home_band && !c.is_expedition)
        {
            if band.turns_of_food <= 0.0 && starved_at.is_none() {
                starved_at = Some(view.header.tick);
            }
        }
        if view.battles.iter().any(|b| {
            b.camp == home_band
                && b.attacker_kind == ATTACKER_KIND_UNIT
                && b.has_attacker_faction
                && b.attacker_faction == rival_faction
        }) {
            opened_at = Some(view.header.tick);
            break;
        }
    }
    let opened_at = opened_at.unwrap_or_else(|| {
        panic!(
            "no unit battle of faction {rival_faction} opened at the human camp within \
             {MAX_TICKS_TO_BATTLE} ticks\n--- sim_ai log ---\n{}\n--- server log ---\n{}",
            log_tail(&ai.log_path),
            log_tail(&server.log_path)
        )
    });
    eprintln!("war_playtest: battle opened at tick {opened_at} (loaded at {start_tick})");
    assert!(
        starved_at.is_none(),
        "the human band ran out of food at tick {starved_at:?}"
    );
}

// =================================================================================================
// The loader's refusals for the `rivals` section
// =================================================================================================

fn refusals_for(rivals: Value) -> Vec<String> {
    let mut file = file();
    file["rivals"] = rivals;
    let app = build_test_app();
    let ctx = ScenarioContext::from_world(&app.world);
    parse_scenario(&file.to_string(), &ctx)
        .err()
        .map(|all| {
            all.into_iter()
                .filter(|r| r.path.starts_with("rivals"))
                .map(|r| format!("{}: {}", r.path, r.reason))
                .collect()
        })
        .unwrap_or_default()
}

#[test]
fn the_shipped_rivals_entry_is_accepted() {
    assert!(refusals_for(file()["rivals"].clone()).is_empty());
    assert!(refusals_for(json!([])).is_empty());
}

#[test]
fn rivals_refusals_are_collected_for_the_human_an_unseated_faction_and_a_repeat() {
    let entry =
        |faction: u32| json!({"faction": faction, "profile": "rover", "difficulty": "hard"});
    let refusals = refusals_for(json!([entry(0), entry(7), entry(1), entry(1)]));
    let paths: Vec<&str> = refusals
        .iter()
        .map(|r| r.split(':').next().unwrap())
        .collect();
    assert_eq!(
        paths,
        vec![
            "rivals[0].faction",
            "rivals[1].faction",
            "rivals[3].faction"
        ],
        "{refusals:?}"
    );
    assert!(refusals[0].contains("human"), "{}", refusals[0]);
    assert!(refusals[1].contains("not a faction"), "{}", refusals[1]);
    assert!(refusals[2].contains("rivals[2]"), "{}", refusals[2]);
}
