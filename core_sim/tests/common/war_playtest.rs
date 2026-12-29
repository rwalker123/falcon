//! **The shared body of the two war playtests** (`war_tribe_playtest.json`, `war_city_playtest.json`,
//! #968): the in-process load of a scenario file, the working-economy and standing-guard readings of
//! the PUBLISHED frame, and the real-sockets run in which a `rover` rival's War specialist marches its
//! guard's Squad at the player's camp. Each scenario's own test file names its file and its numbers.

use std::fs;
use std::time::{Duration, Instant};

use bevy::prelude::*;
use serde_json::Value;
use sim_runtime::{CommandPayload, FramePayload, OrdersDirective, QueryReply, WorldSnapshot};

use super::ai_process::{log_tail, sim_ai_binary, strip_ansi};
use super::seat_harness::{spawn_sim_ai, start_server, Link};
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{build_test_app, EquipmentConfigHandle, SnapshotHistory};

/// The human seat; the scenario files give it faction 0.
pub const HUMAN_SEAT: u32 = 0;
const LOAD_REQUEST_ID: u64 = 10;
const HUMAN_CLAIM_ID: u64 = 100;
const RIVAL_PROBE_CLAIM_ID: u64 = 200;
/// The rival plays far more turns than the scenario needs; it is killed with the test.
const AI_TURNS: u64 = 200;
const SEAT_CLAIM_TIMEOUT: Duration = Duration::from_secs(60);
const SEAT_CLAIM_POLL: Duration = Duration::from_millis(50);
/// The wire token of a unit-led battle (`BattleState::attacker_kind`).
const ATTACKER_KIND_UNIT: &str = "unit";
/// The wire word of the Warrior (levy) row: it has no kit by design (what a soldier fights with is
/// picked at the muster), so the "no bare-handed row" reading leaves it out.
const WARRIOR_ROW_KIND: &str = "warrior";
/// The pass-1 refusals a scenario file draws, as `path: reason` lines.
pub fn refusals_for(file: &Value) -> Vec<String> {
    let app = build_test_app();
    let ctx = ScenarioContext::from_world(&app.world);
    parse_scenario(&file.to_string(), &ctx)
        .err()
        .map(|all| {
            all.into_iter()
                .map(|r| format!("{}: {}", r.path, r.reason))
                .collect()
        })
        .unwrap_or_default()
}

/// The refusals a file draws through pass 1 and the world build, as `path: reason` lines.
pub fn load_refusals(file: &Value) -> Vec<String> {
    let text = file.to_string();
    let context_app = build_test_app();
    let plan = match parse_scenario(&text, &ScenarioContext::from_world(&context_app.world)) {
        Ok(plan) => plan,
        Err(all) => {
            return all
                .into_iter()
                .map(|r| format!("{}: {}", r.path, r.reason))
                .collect()
        }
    };
    plan.with_config_layer(|| {
        let mut app = build_test_app();
        app.world
            .insert_resource(core_sim::EquipmentConfigHandle::default());
        core_sim::scenario::build_scenario_world(&mut app, &plan).map(|_| ())
    })
    .expect("the config layer")
    .err()
    .map(|all| {
        all.into_iter()
            .map(|r| format!("{}: {}", r.path, r.reason))
            .collect()
    })
    .unwrap_or_default()
}

/// A scenario world built the way the server builds it: the whole build inside the file's `config`.
pub fn load_world(text: &str) -> App {
    let context_app = build_test_app();
    let plan = parse_scenario(text, &ScenarioContext::from_world(&context_app.world))
        .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"));
    plan.with_config_layer(|| {
        let mut app = build_test_app();
        app.world.insert_resource(EquipmentConfigHandle::default());
        build_scenario_world(&mut app, &plan).map(|_| app)
    })
    .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"))
    .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"))
}

/// **The frame a client would be sent**: the live world recaptured, encoded and decoded.
pub fn published(app: &mut App) -> WorldSnapshot {
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame")
}

/// What a frame says about the economy of `faction`'s bands: one line per fault. A band with an idle
/// hand, a food income under its need, a shortfall, a bare-handed row (the Warrior row excepted) or a
/// short kit is a fault.
pub fn economy_faults(frame: &WorldSnapshot, faction: u32, bands: usize) -> Vec<String> {
    let own: Vec<_> = frame
        .populations
        .iter()
        .filter(|band| band.faction == faction && !band.is_expedition)
        .collect();
    let mut faults = Vec::new();
    if own.len() != bands {
        faults.push(format!(
            "{} bands of faction {faction} published",
            own.len()
        ));
    }
    for band in own {
        let who = format!("{} ({}, {})", band.name, band.current_x, band.current_y);
        if band.idle_workers != 0 {
            faults.push(format!("{who}: {} idle workers", band.idle_workers));
        }
        if band.food_income < band.food_need {
            faults.push(format!(
                "{who}: food income {:.1} under need {:.1}",
                band.food_income, band.food_need
            ));
        }
        if band.food_shortfall > 0.0 {
            faults.push(format!("{who}: food shortfall {:.1}", band.food_shortfall));
        }
        for row in &band.labor_assignments {
            if row.bare_staffed > 0 && row.kind != WARRIOR_ROW_KIND {
                faults.push(format!(
                    "{who}: {} row at ({}, {}) has {} bare hands",
                    row.kind, row.target_x, row.target_y, row.bare_staffed
                ));
            }
        }
        for kit in &band.kit_needs {
            let short: u32 = kit.items.iter().map(|item| item.short).sum();
            if short > 0 {
                faults.push(format!("{who}: kit {} is {short} short", kit.kit_id));
            }
        }
    }
    faults
}

/// The prefix a scenario herd's id carries on the wire.
const SCENARIO_HERD_PREFIX: &str = "scenario_";
/// The lowest `penFedFraction` that reads as fully fed (the wire's `f32` can sit an ulp under 1).
const FULLY_FED: f32 = 0.999;
/// The most hay a turn a pen may publish as short and still read as fed by its grass.
const HAY_SHORT_ROUNDING: f32 = 0.01;

/// What a frame says about the corrals the viewer holds: each fed from its fenced grass and, once a
/// turn has stamped the keepers (`keeping_judged`), kept.
pub fn pen_faults(frame: &WorldSnapshot, pens: usize, keeping_judged: bool) -> Vec<String> {
    let held: Vec<_> = frame
        .herds
        .iter()
        .filter(|herd| herd.id.starts_with(SCENARIO_HERD_PREFIX) && herd.owner.is_some())
        .collect();
    let mut faults = Vec::new();
    if held.len() != pens {
        faults.push(format!(
            "{} corrals held, the file holds {pens}",
            held.len()
        ));
    }
    for herd in held {
        let who = format!("{} ({})", herd.id, herd.species);
        if herd.pen_fed_fraction < FULLY_FED {
            faults.push(format!("{who}: fed {:.2}", herd.pen_fed_fraction));
        }
        if herd.pen_fodder_shortfall > HAY_SHORT_ROUNDING {
            faults.push(format!(
                "{who}: short {:.2} hay a turn",
                herd.pen_fodder_shortfall
            ));
        }
        if keeping_judged && herd.upkeep_shortfall > 0.0 {
            faults.push(format!(
                "{who}: keeping short by {:.3}",
                herd.upkeep_shortfall
            ));
        }
    }
    faults
}

/// The soldiers a faction's file asks for: the sum of its bands' `soldiers`.
pub fn soldiers_asked(file: &Value, faction: u64) -> u32 {
    file["factions"]
        .as_array()
        .expect("factions")
        .iter()
        .filter(|entry| entry["faction"].as_u64() == Some(faction))
        .flat_map(|entry| entry["bands"].as_array().expect("bands").iter())
        .filter_map(|band| band["soldiers"].as_u64())
        .map(|n| u32::try_from(n).expect("u32"))
        .sum()
}

/// What a frame says about the viewer's standing guard (a Squad, or a size-0 guard that is its own
/// Squad, holds soldiers itself; a bigger guard only aggregates them): its Squads hold `asked` soldiers in all,
/// every one of them wanted, and the band that levies them reads the same heads.
pub fn guard_faults(frame: &WorldSnapshot, asked: u32) -> Vec<String> {
    let mut faults = Vec::new();
    let held: u32 = frame
        .army
        .iter()
        .filter(|unit| unit.kind == "squad" || (unit.kind == "guard" && unit.level == 0))
        .map(|unit| unit.warriors)
        .sum();
    let wanted: u32 = frame
        .army
        .iter()
        .filter(|unit| unit.kind == "squad" || (unit.kind == "guard" && unit.level == 0))
        .map(|unit| unit.soldiers_want)
        .sum();
    if held != asked {
        faults.push(format!(
            "the Squads stand {held} soldiers, the file asks {asked}"
        ));
    }
    if wanted != asked {
        faults.push(format!(
            "the Squads want {wanted} soldiers, the file asks {asked}"
        ));
    }
    let levied: u32 = frame
        .populations
        .iter()
        .filter(|band| band.faction == HUMAN_SEAT)
        .map(|band| band.levied_soldiers)
        .sum();
    if levied != asked {
        faults.push(format!(
            "the bands levy {levied} soldiers, the file asks {asked}"
        ));
    }
    faults
}

/// Fold one frame of the stream into the viewer's world: a full frame replaces it, a delta applies.
pub fn fold(snapshot: &mut WorldSnapshot, frame: FramePayload) {
    match frame {
        FramePayload::Snapshot(full) => *snapshot = full,
        FramePayload::Delta(delta) => snapshot
            .apply_delta(&delta)
            .unwrap_or_else(|err| panic!("a delta did not apply: {err:?}")),
    }
}

/// How many times the server's log says `faction`'s seat was claimed.
pub fn rival_claims(log_path: &std::path::Path, faction: u32) -> usize {
    let log = fs::read_to_string(log_path).unwrap_or_default();
    strip_ansi(&log)
        .lines()
        .filter(|line| {
            line.contains("seat.claimed") && line.contains(&format!("faction={faction}"))
        })
        .count()
}

/// One real-sockets run: the built `server` loads `file_path`, the built `sim_ai` plays the file's
/// first `rivals` entry, and this test plays seat 0, submitting `ready` and nothing else.
pub struct Run<'a> {
    pub case: &'a str,
    pub file_text: &'a str,
    pub file_path: &'a str,
    pub port_base: u16,
    /// The player's bands in the file.
    pub human_bands: usize,
    /// The rival's bands in the file.
    pub rival_bands: usize,
    /// The most ticks after the load a rival unit may take to open a battle at a human camp.
    pub max_ticks_to_battle: u64,
}

impl Run<'_> {
    /// Plays the run and returns the tick the first battle opened at a human camp (as a count of
    /// ticks after the load).
    pub fn play(&self) -> u64 {
        let file: Value = serde_json::from_str(self.file_text).expect("the scenario parses");
        let rival = file["rivals"][0].clone();
        let rival_faction =
            u32::try_from(rival["faction"].as_u64().expect("faction")).expect("u32");
        let profile = rival["profile"].as_str().expect("profile").to_owned();
        let difficulty = rival["difficulty"].as_str().expect("difficulty").to_owned();
        let human_soldiers = soldiers_asked(&file, u64::from(HUMAN_SEAT));
        let rival_soldiers = soldiers_asked(&file, u64::from(rival_faction));

        let server = start_server(self.case, self.port_base, None);
        let sim_ai = sim_ai_binary();
        {
            let mut loader = Link::open(server.ports.command, &server.log_path);
            loader.write(
                CommandPayload::LoadScenario {
                    request_id: LOAD_REQUEST_ID,
                    path: self.file_path.to_owned(),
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
        let faults = economy_faults(&view, HUMAN_SEAT, self.human_bands);
        assert!(
            faults.is_empty(),
            "the human economy on the wire:\n{}",
            faults.join("\n")
        );
        let faults = guard_faults(&view, human_soldiers);
        assert!(
            faults.is_empty(),
            "the human guard on the wire:\n{}",
            faults.join("\n")
        );
        let human_camps: Vec<u64> = view
            .populations
            .iter()
            .filter(|c| c.faction == HUMAN_SEAT && !c.is_expedition)
            .map(|c| c.band_id)
            .collect();

        // The rival's own seat, read once and released for the AI: a working economy and a standing
        // guard too (a raid is a choice, not a way out of hunger).
        {
            let mut probe = Link::open(server.ports.command, &server.log_path);
            let claim = probe.claim_seat(RIVAL_PROBE_CLAIM_ID, rival_faction);
            assert!(claim.ok, "seat {rival_faction}: {}", claim.error);
            let frame = probe.full_frame_for(server.ports.stream, claim.seat_token);
            let faults = economy_faults(&frame, rival_faction, self.rival_bands);
            assert!(
                faults.is_empty(),
                "the rival economy on the wire:\n{}",
                faults.join("\n")
            );
            let held: u32 = frame
                .army
                .iter()
                .filter(|unit| unit.kind == "squad" || (unit.kind == "guard" && unit.level == 0))
                .map(|unit| unit.warriors)
                .sum();
            assert_eq!(
                held, rival_soldiers,
                "the rival's Squads stand the file's soldiers"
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
        while view.header.tick < start_tick + self.max_ticks_to_battle {
            let frame = human.next_frame();
            fold(&mut view, frame);
            ready(&mut human, &view);
            for band in view
                .populations
                .iter()
                .filter(|c| human_camps.contains(&c.band_id) && !c.is_expedition)
            {
                if band.turns_of_food <= 0.0 && starved_at.is_none() {
                    starved_at = Some(view.header.tick);
                }
            }
            if view.battles.iter().any(|b| {
                human_camps.contains(&b.camp)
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
                "no unit battle of faction {rival_faction} opened at a human camp within {} \
                 ticks\n--- sim_ai log ---\n{}\n--- server log ---\n{}",
                self.max_ticks_to_battle,
                log_tail(&ai.log_path),
                log_tail(&server.log_path)
            )
        });
        eprintln!(
            "{}: battle opened at tick {opened_at} (loaded at {start_tick})",
            self.case
        );
        assert!(
            starved_at.is_none(),
            "a human band ran out of food at tick {starved_at:?}"
        );
        opened_at - start_tick
    }
}
