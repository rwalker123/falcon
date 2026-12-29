//! **The real-sockets harness of the warn-off playtest** (#844, `core_sim/scenarios/
//! warn_off_playtest.json`): the built `server` loads the file, the built `sim_ai` plays EVERY seat
//! the file's `rivals` names with the SHIPPED profiles (no `--profiles` override), and the test is
//! the human seat 0, sending only the commands a player has and `ready`.
//!
//! [`Play::start`] reads each rival seat once through a probe (a working economy on the wire, its
//! band ids), seats the human, starts the AIs and waits for their claims. [`Play::until`] plays
//! turns until a reading of the human's frame holds, within a tick budget, and on failure dumps
//! what the human's frame, both AIs' logs and decisions and the server say.

use std::fs;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use serde_json::Value;
use sim_runtime::{CommandPayload, OrdersDirective, QueryReply, WorldSnapshot};

use super::ai_process::{jsonl, log_tail, sim_ai_binary, strip_ansi};
use super::seat_harness::{spawn_sim_ai, start_server, Link, RunningAi, Server};
use super::war_playtest::{economy_faults, fold, rival_claims, HUMAN_SEAT};

const LOAD_REQUEST_ID: u64 = 10;
const HUMAN_CLAIM_ID: u64 = 100;
/// The probe seats' claim ids: the rival's faction number added to this.
const PROBE_CLAIM_BASE_ID: u64 = 200;
/// The rivals play far more turns than a scenario needs; they are killed with the test.
const AI_TURNS: u64 = 400;
const SEAT_CLAIM_TIMEOUT: Duration = Duration::from_secs(60);
const SEAT_CLAIM_POLL: Duration = Duration::from_millis(50);
/// Lines of a decision log a failure dump carries per seat.
const DECISION_LINES_DUMPED: usize = 400;
/// Characters of one decision a failure dump carries.
const DECISION_CHARS_DUMPED: usize = 700;

/// One rival seat of the file.
pub struct Rival {
    pub faction: u32,
    pub profile: String,
    pub difficulty: String,
    /// Its bands in the file (a probe's economy check wants the count).
    pub bands: usize,
    pub log_dir: PathBuf,
    pub ai: RunningAi,
    /// What its own seat saw on the load frame.
    pub load_frame: WorldSnapshot,
    /// What the economy reading said of that frame (empty: a working economy).
    pub load_faults: Vec<String>,
}

pub struct Play {
    pub server: Server,
    pub human: Link,
    pub view: WorldSnapshot,
    pub rivals: Vec<Rival>,
    /// The tick the human first saw.
    pub start_tick: u64,
    readied: Option<u64>,
}

/// The bands the file gives faction `faction`.
pub fn bands_in_file(file: &Value, faction: u64) -> usize {
    file["factions"]
        .as_array()
        .expect("factions")
        .iter()
        .filter(|entry| entry["faction"].as_u64() == Some(faction))
        .map(|entry| entry["bands"].as_array().expect("bands").len())
        .sum()
}

impl Play {
    /// Start the world and every seat. `check_economy` is run on every rival's load frame and its
    /// faults are returned as `Err` so a test can name them.
    pub fn start(case: &str, port_base: u16, file_text: &str, file_path: &str) -> Self {
        Self::start_with(case, port_base, file_text, file_path, &[])
    }

    /// As [`Self::start`], but no AI is started for the factions in `unplayed` (a test that plays
    /// that seat itself).
    pub fn start_with(
        case: &str,
        port_base: u16,
        file_text: &str,
        file_path: &str,
        unplayed: &[u32],
    ) -> Self {
        let file: Value = serde_json::from_str(file_text).expect("the scenario parses");
        let server = start_server(case, port_base, None);
        let sim_ai = sim_ai_binary();
        {
            let mut loader = Link::open(server.ports.command, &server.log_path);
            loader.write(
                CommandPayload::LoadScenario {
                    request_id: LOAD_REQUEST_ID,
                    path: file_path.to_owned(),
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
        // Each rival's own seat, read once and released for its AI.
        let mut seats = Vec::new();
        for entry in file["rivals"].as_array().expect("rivals") {
            let faction = u32::try_from(entry["faction"].as_u64().expect("faction")).expect("u32");
            let mut probe = Link::open(server.ports.command, &server.log_path);
            let claim = probe.claim_seat(PROBE_CLAIM_BASE_ID + u64::from(faction), faction);
            assert!(claim.ok, "seat {faction}: {}", claim.error);
            let frame = probe.full_frame_for(server.ports.stream, claim.seat_token);
            let bands = bands_in_file(&file, u64::from(faction));
            let faults = economy_faults(&frame, faction, bands);
            seats.push((
                faction,
                entry["profile"].as_str().expect("profile").to_owned(),
                entry["difficulty"].as_str().expect("difficulty").to_owned(),
                bands,
                frame,
                faults,
            ));
        }
        // The human's seat, held for the whole run: the turn waits for its `ready`.
        let mut human = Link::open(server.ports.command, &server.log_path);
        let claim = human.claim_seat(HUMAN_CLAIM_ID, HUMAN_SEAT);
        assert!(claim.ok, "seat {HUMAN_SEAT}: {}", claim.error);
        let view = human.full_frame_for(server.ports.stream, claim.seat_token);
        let mut rivals = Vec::new();
        for (faction, profile, difficulty, bands, load_frame, load_faults) in seats {
            if unplayed.contains(&faction) {
                continue;
            }
            let log_dir = server.scratch.dir.join(format!("seat_logs_{faction}"));
            let ai = spawn_sim_ai(
                &sim_ai,
                &server,
                faction,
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
            // The probe's own claim is in the log already: wait for the AI's, the one after it.
            while rival_claims(&server.log_path, faction) < 2 {
                assert!(
                    Instant::now() < deadline,
                    "the AI never claimed seat {faction}\n{}",
                    log_tail(&ai.log_path)
                );
                std::thread::sleep(SEAT_CLAIM_POLL);
            }
            rivals.push(Rival {
                faction,
                profile,
                difficulty,
                bands,
                log_dir,
                ai,
                load_frame,
                load_faults,
            });
        }
        let start_tick = view.header.tick;
        let mut play = Self {
            server,
            human,
            view,
            rivals,
            start_tick,
            readied: None,
        };
        play.ready();
        play
    }

    /// Submit the human's `ready` once for the tick on the view.
    pub fn ready(&mut self) {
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

    /// Send one command as the human.
    pub fn send(&mut self, payload: CommandPayload, label: &str) {
        self.human.write(payload, label);
    }

    /// The ticks since the load.
    pub fn since_load(&self) -> u64 {
        self.view.header.tick - self.start_tick
    }

    /// Play one turn forward on the human's view.
    pub fn step(&mut self) {
        let frame = self.human.next_frame();
        fold(&mut self.view, frame);
        self.ready();
    }

    /// **Play turns until `done` holds on the human's view**, at most `budget` ticks from now;
    /// returns the tick it landed on (ticks since the load too). On a miss, fails with `what` and
    /// everything a person needs to see where the chain stopped.
    pub fn until(
        &mut self,
        what: &str,
        budget: u64,
        done: impl Fn(&WorldSnapshot) -> bool,
    ) -> (u64, u64) {
        let deadline = self.view.header.tick + budget;
        loop {
            if done(&self.view) {
                eprintln!(
                    "stage landed: {what} - tick {} ({} after the load)",
                    self.view.header.tick,
                    self.since_load()
                );
                return (self.view.header.tick, self.since_load());
            }
            assert!(
                self.view.header.tick < deadline,
                "NOT REACHED: {what} (stopped at tick {}, {budget} ticks given)\n{}",
                self.view.header.tick,
                self.dump()
            );
            self.step();
        }
    }

    /// Every band and party on the human's frame, as `faction band expedition (x,y) size`.
    pub fn band_notes(&self) -> String {
        self.view
            .populations
            .iter()
            .map(|c| {
                format!(
                    "f{} {} b{} exp={} ({},{}) size={}",
                    c.faction, c.name, c.band_id, c.is_expedition, c.current_x, c.current_y, c.size
                )
            })
            .collect::<Vec<_>>()
            .join("\n")
    }

    /// The AIs' decisions, each seat's, trimmed: the turn, intent, outcome, commands and reason.
    pub fn decisions(&self, faction: u32) -> String {
        let Some(rival) = self.rivals.iter().find(|r| r.faction == faction) else {
            return String::new();
        };
        let path = rival.log_dir.join("decisions.jsonl");
        if !path.is_file() {
            return String::new();
        }
        let rows = jsonl(&path);
        let skip = rows.len().saturating_sub(DECISION_LINES_DUMPED);
        rows.iter()
            .skip(skip)
            .map(|r| {
                r.to_string()
                    .chars()
                    .take(DECISION_CHARS_DUMPED)
                    .collect::<String>()
            })
            .collect::<Vec<_>>()
            .join("\n")
    }

    /// The commands a seat sent that the sim refused, from its own log.
    pub fn refusals(&self, faction: u32) -> String {
        let Some(rival) = self.rivals.iter().find(|r| r.faction == faction) else {
            return String::new();
        };
        let log = fs::read_to_string(&rival.ai.log_path).unwrap_or_default();
        strip_ansi(&log)
            .lines()
            .filter(|l| ["refused", "WARN"].iter().any(|k| l.contains(k)))
            .take(60)
            .collect::<Vec<_>>()
            .join("\n")
    }

    /// What a failure shows: the human's warn-off books, dealings, army and bands; the sim's feed
    /// lines to the human; each AI's refused commands and decisions; the server's log tail.
    pub fn dump(&self) -> String {
        let mut out = format!(
            "--- warn_off state ---\n{:#?}\n--- dealings ---\n{:#?}\n--- army ---\n{}\n--- bands ---\n{}\n--- command events ---\n{}\n",
            self.view.warn_off,
            self.view.dealings,
            self.view
                .army
                .iter()
                .map(|u| format!(
                    "unit {} {} {} warriors={} status={} ({},{}) target_band={} home={}",
                    u.id, u.kind, u.name, u.warriors, u.status, u.x, u.y, u.target_band, u.home_band
                ))
                .collect::<Vec<_>>()
                .join("\n"),
            self.band_notes(),
            self.view
                .command_events
                .iter()
                .map(|e| format!("{} {} {} {:?}", e.tick, e.kind, e.label, e.detail))
                .collect::<Vec<_>>()
                .join("\n"),
        );
        for rival in &self.rivals {
            out.push_str(&format!(
                "--- faction {} ({}) refused/warned ---\n{}\n--- faction {} decisions ---\n{}\n",
                rival.faction,
                rival.profile,
                self.refusals(rival.faction),
                rival.faction,
                self.decisions(rival.faction)
            ));
        }
        out.push_str(&format!(
            "--- server log ---\n{}",
            log_tail(&self.server.log_path)
        ));
        out
    }

    /// The scratch path of a rival's seat log directory.
    pub fn log_dir(&self, faction: u32) -> &Path {
        &self
            .rivals
            .iter()
            .find(|r| r.faction == faction)
            .expect("a rival seat")
            .log_dir
    }
}
