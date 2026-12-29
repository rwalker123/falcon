//! ⛔ **AN AI PEOPLE WARNS OFF A SOURCE, AND IS WARNED OFF IT, OVER THE REAL SOCKETS** (#844, the
//! rival's side, `docs/plan_warn_off.md` section 6).
//!
//! The built `server` loads a scenario written to the scratch directory (the shipped
//! `war_playtest.json` with both peoples' labor rewritten so each works one **shared herd**), the
//! built `sim_ai` plays seat 1, and this test plays the human seat 0 through a connection of its own.
//! Everything asserted is read off the frames the human seat is sent.
//!
//! - **The AI answers a demand.** A weaker AI people works the herd; the human sends `demand_leave`.
//!   The AI's `Dealings` specialist answers it; the outcome is on the human's frame (the demand has
//!   left the book and the AI's people no longer works the herd, or the demand was refused and is in
//!   `refused_demands`).
//! - **The AI warns the human off.** A raiding profile works the herd a weaker human band also works.
//!   The AI sends the human a demand; the human refuses; the AI's soldiers scatter the human's crew and
//!   hold the source (`held_sources` on the human's frame).

mod common;

use std::fs;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use common::ai_process::{log_tail, sim_ai_binary, strip_ansi};
use common::seat_harness::{spawn_sim_ai, start_server, Link, RunningAi, Server};
use serde_json::{json, Value};
use sim_runtime::{
    CommandPayload, DealingReply, DealingSource, FramePayload, OrdersDirective, QueryReply,
    WorldSnapshot,
};

const FILE: &str = include_str!("../scenarios/war_playtest.json");
const HUMAN_SEAT: u32 = 0;
const RIVAL_SEAT: u32 = 1;
const HUMAN_BAND: &str = "home";
const RIVAL_BAND: &str = "rival";
const LOAD_REQUEST_ID: u64 = 10;
const HUMAN_CLAIM_ID: u64 = 100;
const PROBE_CLAIM_ID: u64 = 200;
/// This scenario's port blocks (the other seat scenarios use 45000-45950).
const ANSWER_PORT_BASE: u16 = 46000;
const WARN_PORT_BASE: u16 = 46100;
/// The herd both peoples work, and where it stands: beside the rival camp (17,11), three hexes from the human camp (13,11); the file's own fowl.
const SHARED_HERD: &str = "fowl";
const SHARED_TILE: [u32; 2] = [16, 11];
/// The hands each people puts on the shared herd, and the warriors each camp holds.
const HERD_WORKERS: u32 = 6;
const STRONG_MILITIA: u32 = 16;
const WEAK_MILITIA: u32 = 0;
/// The hands of the human's envoy.
const ENVOY_WORKERS: u32 = 1;
const AI_TURNS: u64 = 200;
/// The people of each small kin camp that makes a people's tribe.
const KIN_SIZE: u32 = 8;
/// Ticks each stage is given before the test gives up and says where the chain stopped.
const MAX_TICKS_PER_STAGE: u64 = 25;
const SEAT_CLAIM_TIMEOUT: Duration = Duration::from_secs(60);
const SEAT_CLAIM_POLL: Duration = Duration::from_millis(50);

/// The shipped war playtest, rewritten: one shared herd; each people's labor is a forage row on its
/// own farm and `HERD_WORKERS` hands on the herd; the militias are as given; the rival plays
/// `profile`.
fn scenario(profile: &str, human_militia: u32, rival_militia: u32) -> Value {
    let mut file: Value = serde_json::from_str(FILE).expect("the shipped scenario parses");
    file["herds"] = json!([{
        "id": SHARED_HERD, "species": "fowl", "at": SHARED_TILE, "stock": 1.0, "origin": "worldgen"
    }]);
    file["rivals"] = json!([{"faction": RIVAL_SEAT, "profile": profile, "difficulty": "hard"}]);
    for faction in file["factions"].as_array_mut().expect("factions") {
        let (band, militia) = if faction["faction"] == HUMAN_SEAT {
            (HUMAN_BAND, human_militia)
        } else {
            (RIVAL_BAND, rival_militia)
        };
        faction["bands"][0]["militia"] = json!(militia);
        give_a_tribe(faction);
        let labor = faction["labor"].as_array_mut().expect("labor");
        labor.retain(|row| row["assign_labor"]["role"] != "hunt");
        labor.push(json!({"assign_labor": {
            "band": band, "role": "hunt", "workers": HERD_WORKERS, "fauna_id": SHARED_HERD,
            "take_species": [], "move_with_herd": false, "leave_kill": false
        }}));
    }
    file
}

/// **Give a people a tribe of its own** (#844: only a people with a tribe may tell another to
/// leave): two small kin camps beside the first band, one with a chief, founded as one tribe. The
/// first band stays a lone band, so its militia is still what it fields.
fn give_a_tribe(faction: &mut Value) {
    let first = faction["bands"][0].clone();
    let at = first["at"].clone();
    let (x, y) = (at[0].as_u64().expect("x"), at[1].as_u64().expect("y"));
    let first_id = first["id"].as_str().expect("a band id").to_owned();
    let ids = [format!("{first_id}_kin_1"), format!("{first_id}_kin_2")];
    let mut kin = Vec::new();
    for (index, dy) in [(1, 1_i64), (2, -1)] {
        let mut band = first.clone();
        band["id"] = json!(ids[index - 1]);
        band["at"] = json!([x, (y as i64 + dy) as u64]);
        band["size"] = json!(KIN_SIZE);
        band["militia"] = json!(0);
        if index == 1 {
            band["leader"] = json!(true);
        }
        kin.push(band);
    }
    faction["bands"].as_array_mut().expect("bands").extend(kin);
    faction["tribes"] = json!([{"bands": ids}]);
}

/// The shipped profiles with `profile`'s `demand_want_share` at `0`: whatever the rival's Food
/// specialist makes of its rows (it moves hands off a thin herd onto richer ground, as it should),
/// a source another people works counts as one it wants, so the scenario is about the demand chain
/// and not about how the AI spreads its hands. The share's own reading is pinned by unit tests.
fn write_profiles(dir: &Path, profile: &str) -> PathBuf {
    let shipped = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../sim_ai/data/ai_profiles.json");
    let raw = fs::read_to_string(&shipped).expect("the shipped AI profiles read");
    let mut json: Value = serde_json::from_str(&raw).expect("the profiles are JSON");
    json["profiles"][profile]["dealings"]["demand_want_share"] = json!(0.0);
    let path = dir.join("ai_profiles.json");
    fs::write(
        &path,
        serde_json::to_string_pretty(&json).expect("serialises"),
    )
    .expect("writes");
    path
}

fn fold(snapshot: &mut WorldSnapshot, frame: FramePayload) {
    match frame {
        FramePayload::Snapshot(full) => *snapshot = full,
        FramePayload::Delta(delta) => snapshot
            .apply_delta(&delta)
            .unwrap_or_else(|err| panic!("a delta did not apply: {err:?}")),
    }
}

fn rival_claims(log_path: &Path) -> usize {
    let log = fs::read_to_string(log_path).unwrap_or_default();
    strip_ansi(&log)
        .lines()
        .filter(|line| {
            line.contains("seat.claimed") && line.contains(&format!("faction={RIVAL_SEAT}"))
        })
        .count()
}

/// The world is up, the human seated, the AI seated and playing. The human's `ready` is the caller's.
struct Play {
    _server: Server,
    human: Link,
    view: WorldSnapshot,
    ai: RunningAi,
    log_dir: PathBuf,
    rival_band: u64,
    human_band: u64,
    readied: Option<u64>,
}

impl Play {
    fn start(case: &str, port_base: u16, profile: &str, militias: (u32, u32)) -> Self {
        let server = start_server(case, port_base, None);
        let sim_ai = sim_ai_binary();
        let path = server.scratch.dir.join("shared_herd.json");
        fs::write(&path, scenario(profile, militias.0, militias.1).to_string())
            .expect("the scenario writes");
        {
            let mut loader = Link::open(server.ports.command, &server.log_path);
            loader.write(
                CommandPayload::LoadScenario {
                    request_id: LOAD_REQUEST_ID,
                    path: path.to_string_lossy().into_owned(),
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
        // The rival's band id, read through its own seat and released for the AI.
        let rival_band = {
            let mut probe = Link::open(server.ports.command, &server.log_path);
            let claim = probe.claim_seat(PROBE_CLAIM_ID, RIVAL_SEAT);
            assert!(claim.ok, "seat {RIVAL_SEAT}: {}", claim.error);
            let frame = probe.full_frame_for(server.ports.stream, claim.seat_token);
            frame
                .populations
                .iter()
                .find(|c| c.faction == RIVAL_SEAT && !c.is_expedition)
                .expect("the rival band")
                .band_id
        };
        let claims_before = rival_claims(&server.log_path);
        let mut human = Link::open(server.ports.command, &server.log_path);
        let claim = human.claim_seat(HUMAN_CLAIM_ID, HUMAN_SEAT);
        assert!(claim.ok, "seat {HUMAN_SEAT}: {}", claim.error);
        let view = human.full_frame_for(server.ports.stream, claim.seat_token);
        let human_band = view
            .populations
            .iter()
            .find(|c| c.faction == HUMAN_SEAT && !c.is_expedition)
            .expect("the human band")
            .band_id;
        let profiles = write_profiles(&server.scratch.dir, profile);
        let profiles_arg = profiles.to_string_lossy().into_owned();
        let log_dir = server.scratch.dir.join("seat_logs");
        let ai = spawn_sim_ai(
            &sim_ai,
            &server,
            RIVAL_SEAT,
            &[
                "--brain",
                "utility",
                "--profile",
                profile,
                "--difficulty",
                "hard",
                "--profiles",
                &profiles_arg,
            ],
            AI_TURNS,
            Some(&log_dir),
        );
        let deadline = Instant::now() + SEAT_CLAIM_TIMEOUT;
        while rival_claims(&server.log_path) <= claims_before {
            assert!(
                Instant::now() < deadline,
                "the AI never claimed seat {RIVAL_SEAT}\n{}",
                log_tail(&ai.log_path)
            );
            std::thread::sleep(SEAT_CLAIM_POLL);
        }
        let mut play = Self {
            _server: server,
            human,
            view,
            ai,
            log_dir,
            rival_band,
            human_band,
            readied: None,
        };
        play.ready();
        play
    }

    fn ready(&mut self) {
        let tick = self.view.header.tick;
        if self.readied.is_none_or(|last| tick > last) {
            self.human.write(
                CommandPayload::Orders {
                    faction_id: HUMAN_SEAT,
                    directive: OrdersDirective::Ready,
                },
                "the human's ready",
            );
            self.readied = Some(tick);
        }
    }

    /// Play turns until `done` holds on the human's view, or fail naming `what` and both logs.
    fn until(&mut self, what: &str, done: impl Fn(&WorldSnapshot) -> bool) {
        let deadline = self.view.header.tick + MAX_TICKS_PER_STAGE;
        loop {
            if done(&self.view) {
                return;
            }
            assert!(
                self.view.header.tick < deadline,
                "{what} (stopped at tick {})\n--- warn_off state ---\n{:#?}\n--- dealings ---\n{:#?}\n--- bands ---\n{}\n--- command events ---\n{}\n--- sim_ai log ---\n{}\n--- decisions ---\n{}\n--- server log ---\n{}",
                self.view.header.tick,
                self.view.warn_off,
                self.view.dealings,
                self.band_notes(),
                self.command_notes(),
                log_tail(&self.ai.log_path),
                self.decisions(),
                self.server_notes()
            );
            let frame = self.human.next_frame();
            fold(&mut self.view, frame);
            self.ready();
        }
    }

    /// Every band and party on the human's frame, as `faction band expedition (x,y) size`.
    fn band_notes(&self) -> String {
        self.view
            .populations
            .iter()
            .map(|c| {
                format!(
                    "f{} b{} exp={} ({},{}) size={}",
                    c.faction, c.band_id, c.is_expedition, c.current_x, c.current_y, c.size
                )
            })
            .collect::<Vec<_>>()
            .join("\n")
    }

    /// The sim's own feed lines to the human about commands, newest last.
    fn command_notes(&self) -> String {
        self.view
            .command_events
            .iter()
            .map(|e| format!("{} {} {} {:?}", e.tick, e.kind, e.label, e.detail))
            .collect::<Vec<_>>()
            .join("\n")
    }

    /// The AI's own log lines for the commands the sim refused it, with the sim's reason.
    fn server_notes(&self) -> String {
        let log = fs::read_to_string(&self.ai.log_path).unwrap_or_default();
        strip_ansi(&log)
            .lines()
            .filter(|l| ["refused", "WARN"].iter().any(|k| l.contains(k)))
            .take(40)
            .collect::<Vec<_>>()
            .join("\n")
    }

    /// The AI's decisions: the turn, intent, outcome, commands and reason.
    fn decisions(&self) -> String {
        common::ai_process::jsonl(&self.log_dir.join("decisions.jsonl"))
            .iter()
            .map(|r| {
                let text = r.to_string();
                text.chars().take(600).collect::<String>()
            })
            .collect::<Vec<_>>()
            .join("\n")
    }
}

/// The dealing of `kind` from `sender` to `receiver` in the human's book.
fn dealing_id(view: &WorldSnapshot, kind: &str, sender: u32, receiver: u32) -> Option<u64> {
    view.dealings
        .iter()
        .find(|d| d.kind == kind && d.sender_faction == sender && d.receiver_faction == receiver)
        .map(|d| d.id)
}

/// The wire id of the shared herd (the scenario's alias is not the id the sim gives it): the herd
/// `RIVAL_SEAT` works on the shared tile, on the human's frame.
fn shared_herd_id(view: &WorldSnapshot) -> Option<String> {
    view.warn_off
        .foreign_workings
        .iter()
        .find(|w| {
            w.faction == RIVAL_SEAT && !w.source.herd_id.is_empty() && [w.x, w.y] == SHARED_TILE
        })
        .map(|w| w.source.herd_id.clone())
}

/// Whether the human's frame shows `RIVAL_SEAT` working herd `id`.
fn rival_works_herd(view: &WorldSnapshot, id: &str) -> bool {
    view.warn_off
        .foreign_workings
        .iter()
        .any(|w| w.faction == RIVAL_SEAT && w.source.herd_id == id)
}

#[test]
fn an_ai_people_answers_a_human_demand_to_leave_a_shared_herd() {
    // The AI people is the weaker: a demand it can neither out-fight nor ignore.
    let mut play = Play::start(
        "ai_warn_off_answer",
        ANSWER_PORT_BASE,
        "forager",
        (STRONG_MILITIA, WEAK_MILITIA),
    );
    // The demand needs the herd in sight and worked by the rival: wait for the foreign working.
    play.until(
        "the rival's working of the herd never reached the human's frame",
        |v| shared_herd_id(v).is_some(),
    );
    let herd = shared_herd_id(&play.view).expect("found above");
    play.human.write(
        CommandPayload::DemandLeave {
            faction_id: HUMAN_SEAT,
            band_id: Some(play.human_band),
            destination_band_id: play.rival_band,
            source: DealingSource::Herd { id: herd.clone() },
            // No kept road runs between the camps, so the demand travels with an envoy.
            envoy_workers: Some(ENVOY_WORKERS),
        },
        "the human's demand",
    );
    play.until("the demand never reached the human's book", |v| {
        dealing_id(v, "demand", HUMAN_SEAT, RIVAL_SEAT).is_some()
            || v.warn_off
                .refused_demands
                .iter()
                .any(|r| r.demander == HUMAN_SEAT)
            || !rival_works_herd(v, &herd)
    });
    // The AI answers: the demand leaves the book, and either the rival no longer works the herd
    // (it left: a promise on the frame) or the demand is on the refused list or met by a counter.
    play.until("the AI never answered the demand", |v| {
        dealing_id(v, "demand", HUMAN_SEAT, RIVAL_SEAT).is_none()
    });
    let left = !rival_works_herd(&play.view, &herd)
        && play
            .view
            .warn_off
            .leave_promises
            .iter()
            .any(|p| p.promiser == RIVAL_SEAT);
    let refused = play
        .view
        .warn_off
        .refused_demands
        .iter()
        .any(|r| r.demander == HUMAN_SEAT && r.refuser == RIVAL_SEAT);
    let countered = dealing_id(&play.view, "stay_offer", RIVAL_SEAT, HUMAN_SEAT).is_some();
    eprintln!(
        "answer outcome: left={left} refused={refused} countered={countered}\n{}",
        play.decisions()
    );
    // The herd is a minor source of the weaker people and the demander is stronger: it leaves.
    assert!(
        left && !refused && !countered,
        "the weaker AI people should leave the minor herd\n{}\n{:#?}",
        play.decisions(),
        play.view.warn_off
    );
    assert!(
        !play.decisions().is_empty(),
        "the AI logged no answer to the demand"
    );
}

#[test]
fn a_raiding_ai_demands_a_weaker_human_off_a_shared_herd_and_scatters_it_on_refusal() {
    let mut play = Play::start(
        "ai_warn_off_scatter",
        WARN_PORT_BASE,
        "garrison",
        (WEAK_MILITIA, STRONG_MILITIA),
    );
    // The AI sends the human a demand to leave the herd.
    play.until("the raiding AI never sent the human a demand", |v| {
        dealing_id(v, "demand", RIVAL_SEAT, HUMAN_SEAT).is_some()
    });
    let demand = dealing_id(&play.view, "demand", RIVAL_SEAT, HUMAN_SEAT).expect("found above");
    // The human refuses.
    play.human.write(
        CommandPayload::AnswerDealing {
            faction: HUMAN_SEAT,
            dealing_id: demand,
            reply: DealingReply::Refuse,
        },
        "the human's refusal",
    );
    play.until("the refusal never reached the refused list", |v| {
        v.warn_off
            .refused_demands
            .iter()
            .any(|r| r.demander == RIVAL_SEAT && r.refuser == HUMAN_SEAT)
    });
    // The AI's soldiers scatter the human's crew and hold the herd.
    play.until("the AI's soldiers never held the herd", |v| {
        v.warn_off
            .held_sources
            .iter()
            .any(|h| h.holder == RIVAL_SEAT && h.against == HUMAN_SEAT)
    });
    let held = &play.view.warn_off.held_sources[0];
    assert!(held.source.herd_id.starts_with("game_fowl"), "{held:?}");
    eprintln!("held: {held:?}\n{}", play.decisions());
}
