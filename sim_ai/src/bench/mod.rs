//! **`sim_ai bench`** — the harness (`docs/plan_ai_driver.md` §8.1 → Bench, §8.3).
//!
//! For each seed: write a scratch config from the shipped one with `map_seed` pinned and the port
//! block moved to a free private base; start the
//! built `server` on it; ask it (`FactionCapacity`) whether the world seats the rivals requested;
//! build the world with `new_game` from an unseated connection; spawn one `sim_ai` per requested
//! seat with `--turns` and `--log-dir`; wait for them all; kill the server. Then read every seat's
//! two measured logs into the measures of §8.2 (`measures.rs`), write `report.json`, and print a
//! table (`ratchet.rs`).
//!
//! **The world is one a player can select** (§8.4): the `earthlike` preset at one of the New Game
//! menu's sizes (`--map-size`, [`MapSize`]; Standard unless told otherwise), the shipped start
//! profile, the shipped separation. A fixture world chosen for speed measures nothing a player
//! will meet.
//!
//! **No host is needed.** Once every occupied seat has submitted, the server resolves the turn
//! itself (`SeatTurnGate` → `TurnWait::Resolve`, `core_sim/src/seats.rs`), auto-submitting the
//! vacant human seat. A bench is exactly a server and N player processes, nothing in-process.
//!
//! **The human seat is held until every rival is seated.** The gate resolves the moment every
//! *occupied* seat has submitted, so a rival that claims and readies before its neighbour has
//! claimed would advance the world alone — and which tick each seat first sees would depend on
//! process scheduling. The bench therefore claims seat 0 itself before spawning the rivals, waits
//! for the server to log each rival's claim, and only then releases it. Nothing is sent on it.
//!
//! The subprocess shape is `core_sim/tests/query_seat_gate.rs` (`start_server`,
//! `write_test_config`, `await_ports_file`); the config rewrite restates `core_sim::apply_port_base`
//! because this crate cannot link the server.

pub mod measures;
pub mod ratchet;

use std::collections::BTreeMap;
use std::fmt;
use std::fs;
use std::io;
use std::net::{IpAddr, Ipv4Addr, SocketAddr, TcpListener};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::str::FromStr;
use std::time::{Duration, Instant};

use clap::Parser;
use sim_runtime::commands::{ArchetypeCount, FactionCapacityQuery, QueryPayload};
use sim_runtime::{CommandPayload, QueryReply};
use tracing::info;

use crate::link::{Endpoints, Link, UnseatedConnection};
use crate::orchestrator::llm_live::replay_file;
use crate::orchestrator::OrchestratorKind;
use crate::BrainKind;
use measures::{measures_for_seat, Labels, Measures};
use ratchet::{BaselinesFile, CheckOutcome, Report, RunLabels, RunMeasures, REPORT_FILE};

// =================================================================================================
// The world
// =================================================================================================

/// **The shipped simulation config, embedded at build time** — the same file the server embeds as
/// `BUILTIN_SIMULATION_CONFIG` (`core_sim/src/resources.rs`). A file include, not a crate link.
const SHIPPED_CONFIG: &str = include_str!("../../../core_sim/src/data/simulation_config.json");

/// **The map sizes the New Game menu offers** — `MapSizes.gd`'s `OPTIONS`
/// (`clients/godot_thin_client/src/scripts/MapSizes.gd`), restated here because this crate cannot
/// read a GDScript registry; the client's is the authority and
/// `the_map_sizes_match_the_clients_registry` holds this table to it. The preset and start
/// profile are the shipped config's (`map_preset_id`, `start_profile_id`), and the separation is
/// left at the shipped value, so the world is exactly one a player opens from the menu.
#[derive(
    Debug,
    Clone,
    Copy,
    PartialEq,
    Eq,
    Default,
    clap::ValueEnum,
    serde::Serialize,
    serde::Deserialize,
)]
#[serde(rename_all = "lowercase")]
#[clap(rename_all = "lowercase")]
pub enum MapSize {
    Tiny,
    Small,
    /// **The bench's default** — the size the project standardises on.
    #[default]
    Standard,
    Large,
    Huge,
}

/// `(size, width, height)`, in the menu's order.
pub const MAP_SIZES: [(MapSize, u32, u32); 5] = [
    (MapSize::Tiny, 56, 36),
    (MapSize::Small, 66, 42),
    (MapSize::Standard, 80, 52),
    (MapSize::Large, 104, 64),
    (MapSize::Huge, 128, 80),
];

impl MapSize {
    /// `(width, height)` in tiles.
    pub fn dimensions(self) -> (u32, u32) {
        MAP_SIZES
            .iter()
            .find(|(size, _, _)| *size == self)
            .map(|(_, width, height)| (*width, *height))
            .expect("every size is in the table")
    }

    /// The menu's key: `tiny`, `small`, `standard`, `large`, `huge`.
    pub fn key(self) -> &'static str {
        match self {
            MapSize::Tiny => "tiny",
            MapSize::Small => "small",
            MapSize::Standard => "standard",
            MapSize::Large => "large",
            MapSize::Huge => "huge",
        }
    }
}

impl fmt::Display for MapSize {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.key())
    }
}

pub const MAP_PRESET: &str = "earthlike";
pub const START_PROFILE: &str = "late_forager_tribe";
/// **The start archetype a bench's rivals are** - the profile's first, the same kind of people as
/// the human seat (`start_profiles.json` `archetypes[0].id`).
pub const RIVAL_ARCHETYPE: &str = "major";
/// The seat the bench holds while the rivals claim theirs (`HudConst.PLAYER_FACTION_ID`).
const HUMAN_SEAT: u32 = 0;
/// **The seeds a bench plays when `--seeds` is not given.** Eight Standard `earthlike` starts
/// chosen off the land reading's `ground.start_kind` at tick 2 in the sixty-seed sweep of this
/// build (1 `stay` / 17 `split_local` / 17 `split_far` / 0 `move_all` / 25 `short`), so the
/// bench holds one seed per kind of start it can and two where it can: 54 the one `stay`; 22
/// and 59 `split_local`; 50 and 20 `split_far`; 18, 3 and 37 `short` (no Standard seed reads
/// `move_all`). The rules are then measured against every start the reading names, not only
/// the ground that feeds a band where it stands.
pub const DEFAULT_SEEDS: &str = "54,18,22,59,50,20,3,37";
/// **The turns a bench plays when `--turns` is not given.** Cultivation costs 50 work units and a
/// crew of a few builders takes ~15–25 turns, so a 30-turn run ends inside the investment's dip
/// and the ratchet's end-of-run population reads the trough.
pub const DEFAULT_TURNS: u64 = 60;

/// The config keys the bench rewrites.
const KEY_MAP_SEED: &str = "map_seed";
/// The keys the bench reads back to hold the world to the shipped one (tests only).
#[cfg(test)]
const KEY_MAP_PRESET: &str = "map_preset_id";
#[cfg(test)]
const KEY_START_PROFILE: &str = "start_profile_id";
/// **The port block's four keys and their offsets.** Restated from `core_sim::apply_port_base`
/// (`core_sim/src/resources.rs`) and `port_alloc.rs`: slot 0 is the reserved base, then command,
/// snapshot_flat, log.
const KEY_PORT_BASE_BIND: &str = "port_base_bind";
const KEY_COMMAND_BIND: &str = "command_bind";
const KEY_SNAPSHOT_FLAT_BIND: &str = "snapshot_flat_bind";
const KEY_LOG_BIND: &str = "log_bind";
const COMMAND_PORT_OFFSET: u16 = 1;
const SNAPSHOT_FLAT_PORT_OFFSET: u16 = 2;
const LOG_PORT_OFFSET: u16 = 3;
/// Where the bench looks for a free block: well above the default 41000 block and the test
/// harnesses' 45xxx bases, stepping by the server's own stride (`port_alloc::PORT_BLOCK_STRIDE`).
const PORT_PROBE_START: u16 = 46000;
const PORT_BLOCK_STRIDE: u16 = 10;
const PORT_PROBE_ATTEMPTS: u16 = 200;
const LOCALHOST: IpAddr = IpAddr::V4(Ipv4Addr::LOCALHOST);

// =================================================================================================
// Files, environment, timing
// =================================================================================================

/// The server's environment (`core_sim/CLAUDE.md` → Environment Overrides).
const ENV_SAVE_DIR: &str = "SIM_SAVE_DIR";
const ENV_CONFIG_PATH: &str = "SIM_CONFIG_PATH";
const ENV_PORTS_FILE: &str = "SIM_PORTS_FILE";
/// An explicit base is honoured exactly and a busy block is fatal; the config's base auto-bumps.
/// Inheriting one from the operator's shell would put the bench on a block someone is using.
const ENV_PORT_BASE: &str = "SIM_PORT_BASE";
const ENV_RUST_LOG: &str = "RUST_LOG";
/// `seat.claimed` is an INFO line; the bench reads it.
const SERVER_LOG_FILTER: &str = "info";
/// The seats' default; an operator's own `RUST_LOG` is passed through instead when set, so a
/// seat can be run at `debug` from the bench.
const SEAT_LOG_FILTER: &str = "info";

const CONFIG_FILE: &str = "simulation_config.json";
const PORTS_FILE: &str = "ports.json";
const SERVER_LOG_FILE: &str = "server.log";
const SAVES_DIR: &str = "saves";
const SEAT_DIR_PREFIX: &str = "seat_";
const SEAT_LOG_FILE: &str = "sim_ai.log";
/// The server binary beside this one, by default.
const SERVER_STEM: &str = "server";
/// The ports file's keys (`.claude/rules/core_sim/ports.md`).
const PORTS_KEY_HOST: &str = "host";
const PORTS_KEY_COMMAND: &str = "command";
const PORTS_KEY_STREAM: &str = "snapshot_flat";
const PORTS_KEY_PID: &str = "pid";
/// The server's claim line and its faction field (`core_sim/src/bin/server.rs`, `seat.claimed`).
const SEAT_CLAIMED_MARKER: &str = "seat.claimed";
const SEAT_CLAIMED_FACTION_FIELD: &str = "faction=";

const SERVER_READY_TIMEOUT: Duration = Duration::from_secs(60);
const CAPACITY_QUERY_TIMEOUT: Duration = Duration::from_secs(10);
const WORLD_BUILD_TIMEOUT: Duration = Duration::from_secs(60);
const SEAT_CLAIM_TIMEOUT: Duration = Duration::from_secs(60);
/// How long the seats get to finish: a fixed allowance for claiming and the first frame, plus
/// this much per turn — generous against a cold debug build, tight against a wedge.
const SEATS_STARTUP_ALLOWANCE: Duration = Duration::from_secs(60);
const PER_TURN_ALLOWANCE: Duration = Duration::from_secs(5);
const POLL: Duration = Duration::from_millis(50);
const LOG_TAIL_LINES: usize = 30;

/// The introducer of an ANSI escape sequence and the byte that ends an SGR one — the server's
/// fmt layer colours its fields, so `faction=1` is not one token until they are stripped.
const ANSI_ESCAPE: char = '\x1b';
const ANSI_SGR_END: char = 'm';

/// The seat spec's separators: `<faction>=<brain>[:<script|profile>][@<difficulty>][~<specialist>]*`.
const SEAT_SPEC_BRAIN_SEPARATOR: char = '=';
const SEAT_SPEC_ARG_SEPARATOR: char = ':';
const SEAT_SPEC_DIFFICULTY_SEPARATOR: char = '@';
const SEAT_SPEC_DISABLE_SEPARATOR: char = '~';
/// Introduces the orchestrator, last in the spec: `…~land+llm`.
const SEAT_SPEC_ORCHESTRATOR_SEPARATOR: char = '+';
const SEAT_SPEC_USAGE: &str =
    "<faction>=<brain>[:<script|profile>][@<difficulty>][~<specialist>]*[+<orchestrator>]";

// =================================================================================================
// Arguments
// =================================================================================================

/// One seat to fill: `<faction>=<brain>[:<script|profile>][@<difficulty>][~<specialist>]*[+<orchestrator>]` —
/// `1=pass`, `2=scripted:orders.txt`, `1=utility:forager`, `1=utility:rover@hard~land`,
/// `1=utility:forager@hard+llm`. The token after `:` is a script for `scripted` and a profile for
/// `utility`; `@` names a difficulty, each `~` a specialist left off the roster, and a trailing
/// `+` the orchestrator (`rules` | `llm`) — all `utility` only.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SeatSpec {
    pub faction: u32,
    pub brain: BrainKind,
    pub script: Option<PathBuf>,
    pub profile: Option<String>,
    pub difficulty: Option<String>,
    pub disabled: Vec<String>,
    /// Who plans: `rules` unless a trailing `+<orchestrator>` says otherwise.
    pub orchestrator: OrchestratorKind,
    /// The spec as given, the key the report and baselines carry.
    text: String,
}

impl FromStr for SeatSpec {
    type Err = String;

    fn from_str(text: &str) -> Result<Self, Self::Err> {
        let (faction, rest) = text
            .split_once(SEAT_SPEC_BRAIN_SEPARATOR)
            .ok_or_else(|| format!("`{text}`: expected {SEAT_SPEC_USAGE}"))?;
        let faction: u32 = faction
            .trim()
            .parse()
            .map_err(|_| format!("`{faction}` is not a faction id"))?;
        // Peel the trailing `+orchestrator`, then the `~specialist` tokens, the `@difficulty`, and
        // the `:arg`. A `+` that does not name an orchestrator stays in the text (a script path
        // may hold one).
        let mut orchestrator = None;
        let mut rest = rest;
        if let Some((head, tail)) = rest.rsplit_once(SEAT_SPEC_ORCHESTRATOR_SEPARATOR) {
            if let Some(kind) = OrchestratorKind::parse(tail.trim()) {
                orchestrator = Some(kind);
                rest = head;
            }
        }
        let mut disabled = Vec::new();
        while let Some((head, tail)) = rest.rsplit_once(SEAT_SPEC_DISABLE_SEPARATOR) {
            disabled.insert(0, tail.trim().to_owned());
            rest = head;
        }
        let (rest, difficulty) = match rest.split_once(SEAT_SPEC_DIFFICULTY_SEPARATOR) {
            Some((head, difficulty)) => (head, Some(difficulty.trim().to_owned())),
            None => (rest, None),
        };
        let (brain, arg) = match rest.split_once(SEAT_SPEC_ARG_SEPARATOR) {
            Some((brain, arg)) => (brain, Some(arg.trim().to_owned())),
            None => (rest, None),
        };
        let brain = match brain.trim() {
            "pass" => BrainKind::Pass,
            "scripted" => BrainKind::Scripted,
            "utility" => BrainKind::Utility,
            other => {
                return Err(format!(
                    "`{other}` is not a brain (pass | scripted | utility)"
                ))
            }
        };
        if brain != BrainKind::Utility
            && (difficulty.is_some() || !disabled.is_empty() || orchestrator.is_some())
        {
            return Err(format!(
                "`{text}`: only utility takes a difficulty, a disabled specialist or an orchestrator"
            ));
        }
        if brain == BrainKind::Pass && arg.is_some() {
            return Err(format!("`{text}`: pass takes no argument"));
        }
        let (script, profile) = match brain {
            BrainKind::Scripted => (
                Some(PathBuf::from(arg.ok_or_else(|| {
                    format!("`{text}`: scripted needs a script (`scripted:<path>`)")
                })?)),
                None,
            ),
            BrainKind::Utility => (None, arg),
            BrainKind::Pass => (None, None),
        };
        Ok(Self {
            faction,
            brain,
            script,
            profile,
            difficulty,
            disabled,
            orchestrator: orchestrator.unwrap_or(OrchestratorKind::Rules),
            text: text.to_owned(),
        })
    }
}

impl fmt::Display for SeatSpec {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.text)
    }
}

#[derive(Parser, Debug)]
#[command(
    name = "sim_ai bench",
    about = "Start a server per seed, seat one sim_ai per --seats, and measure them from their logs."
)]
pub struct BenchArgs {
    /// The server binary (default: `server` beside this executable).
    #[arg(long)]
    pub server: Option<PathBuf>,
    /// A simulation config to start from (default: the shipped one, embedded at build time).
    #[arg(long)]
    pub config: Option<PathBuf>,
    /// The map seeds, comma-separated.
    #[arg(long, value_delimiter = ',', default_value = DEFAULT_SEEDS)]
    pub seeds: Vec<u64>,
    /// Turns each seat plays.
    #[arg(long, default_value_t = DEFAULT_TURNS)]
    pub turns: u64,
    /// The world's size, one of the New Game menu's (`MapSizes.gd`).
    #[arg(long, value_enum, default_value_t = MapSize::default())]
    pub map_size: MapSize,
    /// A seat to fill, `<faction>=<brain>[:<script|profile>][@<difficulty>][~<specialist>]*[+<orchestrator>]`; repeatable.
    #[arg(long = "seats", required = true)]
    pub seats: Vec<SeatSpec>,
    /// Where the run's logs and `report.json` go.
    #[arg(long)]
    pub out: PathBuf,
    /// Another run's `--out` directory: report `this − other` per seat and measure.
    #[arg(long)]
    pub compare: Option<PathBuf>,
    /// A baselines file: fail (exit 1) on any drop beyond tolerance.
    #[arg(long)]
    pub check: Option<PathBuf>,
    /// Regenerate a baselines file from this run.
    #[arg(long)]
    pub write_baselines: Option<PathBuf>,
    /// The model server's base URL for `+llm` seats, replacing `tuning.llm.endpoint`.
    #[arg(long)]
    pub llm_endpoint: Option<String>,
    /// The model tag for `+llm` seats, replacing `tuning.llm.model`.
    #[arg(long)]
    pub llm_model: Option<String>,
    /// A previous bench `--out` directory: each `+llm` seat is answered from that run's
    /// `<seed>/seat_<f>/decisions.jsonl` instead of the network.
    #[arg(long)]
    pub llm_replay: Option<PathBuf>,
    /// A scenario file to load instead of `new_game` (`core_sim/scenarios/*.json`): its world,
    /// seed and peoples are the scenario's, so `--seeds` only names the output directories and
    /// `--map-size` is not read. The seats play the factions the scenario seats.
    #[arg(long)]
    pub scenario: Option<PathBuf>,
}

#[derive(Debug, thiserror::Error)]
pub enum BenchError {
    #[error("no server binary at {0}; pass --server")]
    NoServer(PathBuf),
    #[error("the seat specs name faction {0} twice")]
    DuplicateSeat(u32),
    #[error("--llm-replay and --out are both {0}; the run would erase the records it replays")]
    ReplayIsOut(PathBuf),
    #[error("the seat specs name the human seat {HUMAN_SEAT}; the bench holds it")]
    HumanSeat,
    #[error("no free port block found from {PORT_PROBE_START} upwards")]
    NoFreePorts,
    #[error("could not read the config {path}: {source}")]
    Config {
        path: String,
        #[source]
        source: io::Error,
    },
    #[error("the config is not JSON: {0}")]
    ConfigJson(#[from] serde_json::Error),
    #[error("io at {path}: {source}")]
    Io {
        path: String,
        #[source]
        source: io::Error,
    },
    #[error("seed {seed}: the server exited ({status}) before publishing its ports\n{log}")]
    ServerExited {
        seed: u64,
        status: String,
        log: String,
    },
    #[error("seed {seed}: the server never published its ports file\n{log}")]
    ServerNotReady { seed: u64, log: String },
    #[error(
        "seed {seed}: a {map_size} ({width}x{height}) {MAP_PRESET} world seats at most \
         {max_rivals} rival(s) at the shipped separation, and {requested} were requested"
    )]
    WorldTooSmall {
        seed: u64,
        map_size: MapSize,
        width: u32,
        height: u32,
        requested: u32,
        max_rivals: u32,
    },
    #[error("seed {seed}: the world could not be built: {detail}\n{log}")]
    WorldBuild {
        seed: u64,
        detail: String,
        log: String,
    },
    #[error(
        "seed {seed}: seat {faction} was not claimed within {:?}\n{log}",
        SEAT_CLAIM_TIMEOUT
    )]
    SeatNotClaimed {
        seed: u64,
        faction: u32,
        log: String,
    },
    #[error("seed {seed}: seat {faction} exited {status}\n--- sim_ai ---\n{seat_log}\n--- server ---\n{server_log}")]
    SeatFailed {
        seed: u64,
        faction: u32,
        status: String,
        seat_log: String,
        server_log: String,
    },
    #[error("seed {seed}: seat {faction} did not finish {turns} turns in time\n--- sim_ai ---\n{seat_log}\n--- server ---\n{server_log}")]
    SeatTimedOut {
        seed: u64,
        faction: u32,
        turns: u64,
        seat_log: String,
        server_log: String,
    },
    #[error(transparent)]
    Link(#[from] crate::link::LinkError),
    #[error(transparent)]
    Measure(#[from] measures::MeasureError),
    #[error(transparent)]
    Ratchet(#[from] ratchet::RatchetError),
    #[error("{0} baseline violation(s); see the table above and {REPORT_FILE}")]
    CheckFailed(usize),
}

// =================================================================================================
// The harness
// =================================================================================================

/// A child killed on drop, including on a panic or an early return.
struct Process {
    child: Child,
}

impl Drop for Process {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

/// Run the bench: every seed, then the report. `Ok` only when `--check` (if given) passes.
pub fn run(args: BenchArgs) -> Result<(), BenchError> {
    let server = match &args.server {
        Some(server) => server.clone(),
        None => default_server_path(),
    };
    if !server.is_file() {
        return Err(BenchError::NoServer(server));
    }
    validate_seats(&args.seats)?;
    let base_config: serde_json::Value = match &args.config {
        Some(path) => serde_json::from_str(&fs::read_to_string(path).map_err(|source| {
            BenchError::Config {
                path: path.display().to_string(),
                source,
            }
        })?)?,
        None => serde_json::from_str(SHIPPED_CONFIG)?,
    };
    fs::create_dir_all(&args.out).map_err(|source| io_at(&args.out, source))?;
    if let Some(replay) = &args.llm_replay {
        let same = fs::canonicalize(replay)
            .ok()
            .zip(fs::canonicalize(&args.out).ok())
            .is_some_and(|(replay, out)| replay == out);
        if same {
            return Err(BenchError::ReplayIsOut(args.out.clone()));
        }
    }

    let mut measures: RunMeasures = BTreeMap::new();
    let mut labels: RunLabels = BTreeMap::new();
    let mut wall_seconds = BTreeMap::new();
    for &seed in &args.seeds {
        let started = Instant::now();
        let seed_dir = args.out.join(seed.to_string());
        run_seed(&server, &base_config, seed, &args, &seed_dir)?;
        let mut seats: BTreeMap<String, Measures> = BTreeMap::new();
        let mut seat_labels: BTreeMap<String, Labels> = BTreeMap::new();
        for seat in &args.seats {
            let (seat_measures, seat_labels_read) =
                measures_for_seat(&seat_dir(&seed_dir, seat.faction))?;
            seats.insert(seat.faction.to_string(), seat_measures);
            if !seat_labels_read.is_empty() {
                seat_labels.insert(seat.faction.to_string(), seat_labels_read);
            }
        }
        measures.insert(seed.to_string(), seats);
        if !seat_labels.is_empty() {
            labels.insert(seed.to_string(), seat_labels);
        }
        wall_seconds.insert(seed.to_string(), started.elapsed().as_secs_f64());
        info!(seed, seconds = started.elapsed().as_secs_f64(), "seed done");
    }

    let mut report = Report {
        seeds: args.seeds.clone(),
        turns: args.turns,
        map_size: args.map_size,
        seats: args.seats.iter().map(ToString::to_string).collect(),
        wall_seconds,
        measures,
        labels,
        compare: None,
        check: None,
    };
    if let Some(other_dir) = &args.compare {
        let other = Report::read(&other_dir.join(REPORT_FILE))?;
        report.compare = Some(report.compare(&other)?);
    }
    let mut violations = 0;
    if let Some(baselines_path) = &args.check {
        let baselines = BaselinesFile::read(baselines_path)?;
        let found = report.check(&baselines)?;
        violations = found.len();
        report.check = Some(CheckOutcome {
            baselines: baselines_path.display().to_string(),
            violations: found,
        });
    }
    if let Some(path) = &args.write_baselines {
        // Merged, not replaced: the file holds one entry per seat set — all on one map size.
        let mut file = BaselinesFile::read_or_empty(path, args.map_size)?;
        file.same_map_size(args.map_size, "--write-baselines")?;
        file.upsert(report.as_baselines());
        file.write(path)?;
        info!(path = %path.display(), "baselines written");
    }
    report.write(&args.out.join(REPORT_FILE))?;
    print!("{}", report.table());
    if violations > 0 {
        return Err(BenchError::CheckFailed(violations));
    }
    Ok(())
}

fn default_server_path() -> PathBuf {
    let exe = std::env::current_exe().unwrap_or_default();
    exe.with_file_name(format!("{SERVER_STEM}{}", std::env::consts::EXE_SUFFIX))
}

fn validate_seats(seats: &[SeatSpec]) -> Result<(), BenchError> {
    for (index, seat) in seats.iter().enumerate() {
        if seat.faction == HUMAN_SEAT {
            return Err(BenchError::HumanSeat);
        }
        if seats[..index]
            .iter()
            .any(|other| other.faction == seat.faction)
        {
            return Err(BenchError::DuplicateSeat(seat.faction));
        }
    }
    Ok(())
}

fn io_at(path: &Path, source: io::Error) -> BenchError {
    BenchError::Io {
        path: path.display().to_string(),
        source,
    }
}

fn seat_dir(seed_dir: &Path, faction: u32) -> PathBuf {
    seed_dir.join(format!("{SEAT_DIR_PREFIX}{faction}"))
}

/// One seed: server up, world built, seats played, server down. The logs are left in `seed_dir`.
fn run_seed(
    server: &Path,
    base_config: &serde_json::Value,
    seed: u64,
    args: &BenchArgs,
    seed_dir: &Path,
) -> Result<(), BenchError> {
    let _ = fs::remove_dir_all(seed_dir);
    fs::create_dir_all(seed_dir).map_err(|source| io_at(seed_dir, source))?;
    let saves = seed_dir.join(SAVES_DIR);
    fs::create_dir_all(&saves).map_err(|source| io_at(&saves, source))?;
    let rivals = u32::try_from(args.seats.len()).expect("a handful of seats");
    let config_path = write_config(base_config, seed, seed_dir)?;
    let ports_path = seed_dir.join(PORTS_FILE);
    let server_log = seed_dir.join(SERVER_LOG_FILE);

    let log = fs::File::create(&server_log).map_err(|source| io_at(&server_log, source))?;
    let log_err = log
        .try_clone()
        .map_err(|source| io_at(&server_log, source))?;
    let mut server = Process {
        child: Command::new(server)
            .current_dir(seed_dir)
            .env(ENV_SAVE_DIR, &saves)
            .env(ENV_CONFIG_PATH, &config_path)
            .env(ENV_PORTS_FILE, &ports_path)
            .env(ENV_RUST_LOG, SERVER_LOG_FILTER)
            .env_remove(ENV_PORT_BASE)
            .stdin(Stdio::null())
            .stdout(Stdio::from(log))
            .stderr(Stdio::from(log_err))
            .spawn()
            .map_err(|source| io_at(server, source))?,
    };
    let endpoints = await_ports_file(&mut server, &ports_path, &server_log, seed)?;
    info!(seed, command = %endpoints.command, "server up");

    // The world, from an unseated connection: first the capacity question, so a world that cannot
    // seat the rivals fails by name rather than as a clamped roster and an `unknown_seat` wait;
    // then `new_game`, then a question answered in order behind it.
    {
        let world_build = |err: String| BenchError::WorldBuild {
            seed,
            detail: err,
            log: log_tail(&server_log),
        };
        let mut builder = UnseatedConnection::connect(endpoints.command)
            .map_err(|err| world_build(err.to_string()))?;
        if let Some(scenario) = &args.scenario {
            let path = fs::canonicalize(scenario).map_err(|source| io_at(scenario, source))?;
            match builder
                .load_scenario(path.display().to_string(), WORLD_BUILD_TIMEOUT)
                .map_err(|err| world_build(err.to_string()))?
            {
                QueryReply::ScenarioOp(reply) if reply.ok => {}
                other => {
                    return Err(world_build(format!(
                        "the scenario load was answered with {other:?}"
                    )))
                }
            }
            builder
                .sync(WORLD_BUILD_TIMEOUT)
                .map_err(|err| world_build(err.to_string()))?;
            return run_seats(
                seed,
                args,
                &endpoints,
                &ports_path,
                seed_dir,
                &server_log,
                server,
            );
        }
        let (width, height) = args.map_size.dimensions();
        let capacity = builder
            .ask(
                QueryPayload::FactionCapacity(FactionCapacityQuery {
                    width,
                    height,
                    profile_id: START_PROFILE.to_owned(),
                }),
                CAPACITY_QUERY_TIMEOUT,
            )
            .map_err(|err| world_build(err.to_string()))?;
        // The rivals are the profile's RIVAL archetype; its ceiling is the first archetype's
        // (`site_count - 1`: nothing has been placed ahead of it but the human seat - the
        // `ArchetypeCapacity` contract in `command.proto`).
        let max_rivals = match capacity {
            QueryReply::FactionCapacity(reply) => reply
                .archetypes
                .iter()
                .find(|row| row.id == RIVAL_ARCHETYPE)
                .map_or(0, |row| row.site_count.saturating_sub(1)),
            other => {
                return Err(world_build(format!(
                    "the capacity question was answered with {other:?}"
                )))
            }
        };
        if max_rivals < rivals {
            return Err(BenchError::WorldTooSmall {
                seed,
                map_size: args.map_size,
                width,
                height,
                requested: rivals,
                max_rivals,
            });
        }
        builder
            .send(CommandPayload::NewGame {
                preset_id: MAP_PRESET.to_owned(),
                width,
                height,
                seed,
                profile_id: START_PROFILE.to_owned(),
                archetype_counts: vec![ArchetypeCount {
                    id: RIVAL_ARCHETYPE.to_owned(),
                    count: rivals,
                }],
            })
            .and_then(|()| builder.sync(WORLD_BUILD_TIMEOUT))
            .map_err(|err| world_build(err.to_string()))?;
    }
    run_seats(
        seed,
        args,
        &endpoints,
        &ports_path,
        seed_dir,
        &server_log,
        server,
    )
}

/// Seat the rivals on the built world and wait for every one to play its turns.
fn run_seats(
    seed: u64,
    args: &BenchArgs,
    endpoints: &Endpoints,
    ports_path: &Path,
    seed_dir: &Path,
    server_log: &Path,
    server: Process,
) -> Result<(), BenchError> {
    let endpoints = *endpoints;
    let ports_path = ports_path.to_path_buf();
    let server_log = server_log.to_path_buf();
    // Hold the human seat until every rival has claimed (module docs).
    let human_seat = Link::connect(endpoints, HUMAN_SEAT)?;
    let mut seats = Vec::with_capacity(args.seats.len());
    for seat in &args.seats {
        seats.push((
            seat.faction,
            spawn_seat(seat, &ports_path, seed_dir, args, seed)?,
        ));
    }
    await_claims(&args.seats, &server_log, seed)?;
    drop(human_seat);
    info!(seed, "every rival seated; the human seat is released");

    let deadline = Instant::now()
        + SEATS_STARTUP_ALLOWANCE
        + PER_TURN_ALLOWANCE * u32::try_from(args.turns).unwrap_or(u32::MAX);
    for (faction, mut process) in seats {
        let seat_log = seat_dir(seed_dir, faction).join(SEAT_LOG_FILE);
        loop {
            if let Ok(Some(status)) = process.child.try_wait() {
                if !status.success() {
                    return Err(BenchError::SeatFailed {
                        seed,
                        faction,
                        status: status.to_string(),
                        seat_log: log_tail(&seat_log),
                        server_log: log_tail(&server_log),
                    });
                }
                break;
            }
            if Instant::now() >= deadline {
                return Err(BenchError::SeatTimedOut {
                    seed,
                    faction,
                    turns: args.turns,
                    seat_log: log_tail(&seat_log),
                    server_log: log_tail(&server_log),
                });
            }
            std::thread::sleep(POLL);
        }
    }
    drop(server);
    Ok(())
}

/// The shipped config with the seed pinned and the port block moved to a free base. Nothing else
/// moves: the start separations live in the start profile, so the world is the menu's. The rival
/// count rides the `new_game` command, not this file.
fn write_config(
    base: &serde_json::Value,
    seed: u64,
    seed_dir: &Path,
) -> Result<PathBuf, BenchError> {
    let mut json = base.clone();
    json[KEY_MAP_SEED] = serde_json::Value::from(seed);
    let port_base = free_port_base()?;
    for (key, offset) in [
        (KEY_PORT_BASE_BIND, 0),
        (KEY_COMMAND_BIND, COMMAND_PORT_OFFSET),
        (KEY_SNAPSHOT_FLAT_BIND, SNAPSHOT_FLAT_PORT_OFFSET),
        (KEY_LOG_BIND, LOG_PORT_OFFSET),
    ] {
        json[key] =
            serde_json::Value::String(SocketAddr::new(LOCALHOST, port_base + offset).to_string());
    }
    let path = seed_dir.join(CONFIG_FILE);
    fs::write(&path, serde_json::to_string_pretty(&json)?)
        .map_err(|source| io_at(&path, source))?;
    Ok(path)
}

/// A base whose three used slots bind right now. The server auto-bumps a busy block anyway (its
/// config base is not an explicit `SIM_PORT_BASE`) and the bench reads the block it actually
/// bound from the ports file; the probe just keeps the first try honest.
fn free_port_base() -> Result<u16, BenchError> {
    for attempt in 0..PORT_PROBE_ATTEMPTS {
        let Some(base) = PORT_PROBE_START.checked_add(attempt * PORT_BLOCK_STRIDE) else {
            break;
        };
        let bound: Result<Vec<TcpListener>, _> = [
            COMMAND_PORT_OFFSET,
            SNAPSHOT_FLAT_PORT_OFFSET,
            LOG_PORT_OFFSET,
        ]
        .iter()
        .map(|offset| TcpListener::bind(SocketAddr::new(LOCALHOST, base + offset)))
        .collect();
        if bound.is_ok() {
            return Ok(base);
        }
    }
    Err(BenchError::NoFreePorts)
}

fn await_ports_file(
    server: &mut Process,
    ports_path: &Path,
    server_log: &Path,
    seed: u64,
) -> Result<Endpoints, BenchError> {
    let deadline = Instant::now() + SERVER_READY_TIMEOUT;
    let pid = server.child.id();
    loop {
        if let Ok(Some(status)) = server.child.try_wait() {
            return Err(BenchError::ServerExited {
                seed,
                status: status.to_string(),
                log: log_tail(server_log),
            });
        }
        if let Some(endpoints) = read_ports_file(ports_path, pid) {
            return Ok(endpoints);
        }
        if Instant::now() >= deadline {
            return Err(BenchError::ServerNotReady {
                seed,
                log: log_tail(server_log),
            });
        }
        std::thread::sleep(POLL);
    }
}

/// The handshake file, once it records `pid` as its writer. A half-written file, or one left by
/// another process, reads as "not ready yet".
fn read_ports_file(path: &Path, pid: u32) -> Option<Endpoints> {
    let raw = fs::read_to_string(path).ok()?;
    let json: serde_json::Value = serde_json::from_str(&raw).ok()?;
    if json.get(PORTS_KEY_PID)?.as_u64()? != u64::from(pid) {
        return None;
    }
    let host: IpAddr = json.get(PORTS_KEY_HOST)?.as_str()?.parse().ok()?;
    let port = |key: &str| u16::try_from(json.get(key)?.as_u64()?).ok();
    Some(Endpoints {
        command: SocketAddr::new(host, port(PORTS_KEY_COMMAND)?),
        stream: SocketAddr::new(host, port(PORTS_KEY_STREAM)?),
    })
}

/// Start one `sim_ai` — this executable — on `seat`, logging under `seed_dir/seat_<f>/`.
fn spawn_seat(
    seat: &SeatSpec,
    ports_path: &Path,
    seed_dir: &Path,
    args: &BenchArgs,
    seed: u64,
) -> Result<Process, BenchError> {
    let turns = args.turns;
    let log_dir = seat_dir(seed_dir, seat.faction);
    fs::create_dir_all(&log_dir).map_err(|source| io_at(&log_dir, source))?;
    let log_path = log_dir.join(SEAT_LOG_FILE);
    let log = fs::File::create(&log_path).map_err(|source| io_at(&log_path, source))?;
    let log_err = log.try_clone().map_err(|source| io_at(&log_path, source))?;
    let this = std::env::current_exe().map_err(|source| io_at(Path::new("sim_ai"), source))?;
    let mut command = Command::new(this);
    command
        .current_dir(seed_dir)
        .arg("--ports-file")
        .arg(ports_path)
        .args(["--faction", &seat.faction.to_string()])
        .args(["--turns", &turns.to_string()])
        .arg("--log-dir")
        .arg(&log_dir)
        .env(
            ENV_RUST_LOG,
            std::env::var(ENV_RUST_LOG).unwrap_or_else(|_| SEAT_LOG_FILTER.to_owned()),
        )
        .stdin(Stdio::null())
        .stdout(Stdio::from(log))
        .stderr(Stdio::from(log_err));
    match seat.brain {
        BrainKind::Pass => {
            command.args(["--brain", "pass"]);
        }
        BrainKind::Scripted => {
            let script = seat
                .script
                .as_ref()
                .expect("a scripted spec carries a script");
            // The child runs in the seed directory; the script was named from the operator's.
            let script = std::path::absolute(script).map_err(|source| io_at(script, source))?;
            command
                .args(["--brain", "scripted"])
                .arg("--script")
                .arg(script);
        }
        BrainKind::Utility => {
            command.args(["--brain", "utility"]);
            if let Some(profile) = &seat.profile {
                command.args(["--profile", profile]);
            }
            if let Some(difficulty) = &seat.difficulty {
                command.args(["--difficulty", difficulty]);
            }
            for specialist in &seat.disabled {
                command.args(["--disable", specialist]);
            }
            command.args(["--orchestrator", seat.orchestrator.as_str()]);
            // The model's flags go only to a seat that asks one.
            if seat.orchestrator == OrchestratorKind::Llm {
                if let Some(endpoint) = &args.llm_endpoint {
                    command.args(["--llm-endpoint", endpoint]);
                }
                if let Some(model) = &args.llm_model {
                    command.args(["--llm-model", model]);
                }
                if let Some(replay) = &args.llm_replay {
                    let seat_log = seat_dir(&replay.join(seed.to_string()), seat.faction);
                    let file = std::path::absolute(replay_file(&seat_log))
                        .map_err(|source| io_at(&seat_log, source))?;
                    command.arg("--llm-replay").arg(file);
                }
            }
        }
    }
    Ok(Process {
        child: command.spawn().map_err(|source| io_at(&log_path, source))?,
    })
}

/// Wait until the server has logged `seat.claimed … faction=<f>` for every seat.
fn await_claims(seats: &[SeatSpec], server_log: &Path, seed: u64) -> Result<(), BenchError> {
    let deadline = Instant::now() + SEAT_CLAIM_TIMEOUT;
    loop {
        let text = strip_ansi(&fs::read_to_string(server_log).unwrap_or_default());
        let unclaimed = seats.iter().find(|seat| !claim_logged(&text, seat.faction));
        let Some(seat) = unclaimed else {
            return Ok(());
        };
        if Instant::now() >= deadline {
            return Err(BenchError::SeatNotClaimed {
                seed,
                faction: seat.faction,
                log: log_tail(server_log),
            });
        }
        std::thread::sleep(POLL);
    }
}

fn claim_logged(server_log: &str, faction: u32) -> bool {
    let field = format!("{SEAT_CLAIMED_FACTION_FIELD}{faction}");
    server_log
        .lines()
        .filter(|line| line.contains(SEAT_CLAIMED_MARKER))
        .any(|line| line.split_whitespace().any(|token| token == field))
}

/// `text` without its ANSI colour sequences.
fn strip_ansi(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut in_escape = false;
    for ch in text.chars() {
        if in_escape {
            if ch == ANSI_SGR_END {
                in_escape = false;
            }
        } else if ch == ANSI_ESCAPE {
            in_escape = true;
        } else {
            out.push(ch);
        }
    }
    out
}

fn log_tail(path: &Path) -> String {
    match fs::read_to_string(path) {
        Ok(text) => {
            let lines: Vec<&str> = text.lines().collect();
            lines[lines.len().saturating_sub(LOG_TAIL_LINES)..].join("\n")
        }
        Err(err) => format!("(the log at {} could not be read: {err})", path.display()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_seat_spec_parses_its_three_forms_and_refuses_the_rest() {
        let pass: SeatSpec = "1=pass".parse().expect("pass");
        assert_eq!(pass.faction, 1);
        assert_eq!(pass.brain, BrainKind::Pass);
        assert_eq!(pass.script, None);
        assert_eq!(pass.to_string(), "1=pass");
        let scripted: SeatSpec = "2=scripted:orders.txt".parse().expect("scripted");
        assert_eq!(scripted.brain, BrainKind::Scripted);
        assert_eq!(scripted.script, Some(PathBuf::from("orders.txt")));
        assert!("2=scripted".parse::<SeatSpec>().is_err(), "no script");
        assert!("x=pass".parse::<SeatSpec>().is_err(), "no faction");
        assert!("1".parse::<SeatSpec>().is_err(), "no brain");
        let utility: SeatSpec = "1=utility".parse().expect("the default profile");
        assert_eq!(utility.brain, BrainKind::Utility);
        assert_eq!(
            (utility.profile, utility.difficulty, utility.disabled),
            (None, None, vec![])
        );
        let live: SeatSpec = "1=utility:forager@hard+llm".parse().expect("an llm seat");
        assert_eq!(live.orchestrator, OrchestratorKind::Llm);
        assert_eq!(live.profile.as_deref(), Some("forager"));
        assert_eq!(live.difficulty.as_deref(), Some("hard"));
        let both: SeatSpec = "1=utility@hard~land+rules"
            .parse()
            .expect("with an ablation");
        assert_eq!(both.orchestrator, OrchestratorKind::Rules);
        assert_eq!(both.disabled, vec!["land"]);
        assert_eq!(utility.orchestrator, OrchestratorKind::Rules);
        for refused in ["1=pass+llm", "2=scripted:orders.txt+rules"] {
            assert!(refused.parse::<SeatSpec>().is_err(), "{refused}");
        }
        let path: SeatSpec = "2=scripted:a+b.txt"
            .parse()
            .expect("a plus in a path is a path");
        assert_eq!(path.script, Some(PathBuf::from("a+b.txt")));
        let full: SeatSpec = "1=utility:rover@hard~land~food".parse().expect("full form");
        assert_eq!(full.profile.as_deref(), Some("rover"));
        assert_eq!(full.difficulty.as_deref(), Some("hard"));
        assert_eq!(full.disabled, vec!["land", "food"]);
        assert_eq!(full.to_string(), "1=utility:rover@hard~land~food");
        assert!(
            "1=pass@hard".parse::<SeatSpec>().is_err(),
            "pass has no difficulty"
        );
        assert!(
            "1=pass:x".parse::<SeatSpec>().is_err(),
            "pass takes no argument"
        );
    }

    #[test]
    fn the_human_seat_and_a_duplicate_are_refused() {
        let human: SeatSpec = "0=pass".parse().unwrap();
        assert!(matches!(
            validate_seats(&[human]),
            Err(BenchError::HumanSeat)
        ));
        let one: SeatSpec = "1=pass".parse().unwrap();
        assert!(matches!(
            validate_seats(&[one.clone(), one]),
            Err(BenchError::DuplicateSeat(1))
        ));
    }

    #[test]
    fn the_shipped_config_embeds_and_rewrites_to_a_pinned_world() {
        let base: serde_json::Value = serde_json::from_str(SHIPPED_CONFIG).expect("JSON");
        let dir = std::env::temp_dir().join(format!("sim_ai_bench_config_{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = write_config(&base, 11, &dir).expect("writes");
        let json: serde_json::Value =
            serde_json::from_str(&fs::read_to_string(path).unwrap()).unwrap();
        assert_eq!(json[KEY_MAP_SEED], 11);
        assert_eq!(
            json,
            {
                let mut expected = base.clone();
                for key in [
                    KEY_MAP_SEED,
                    KEY_PORT_BASE_BIND,
                    KEY_COMMAND_BIND,
                    KEY_SNAPSHOT_FLAT_BIND,
                    KEY_LOG_BIND,
                ] {
                    expected[key] = json[key].clone();
                }
                expected
            },
            "nothing but the seed and the port block moves: the world is the shipped one"
        );
        assert_eq!(json[KEY_MAP_PRESET], MAP_PRESET);
        assert_eq!(json[KEY_START_PROFILE], START_PROFILE);
        let base_port: SocketAddr = json[KEY_PORT_BASE_BIND].as_str().unwrap().parse().unwrap();
        let command: SocketAddr = json[KEY_COMMAND_BIND].as_str().unwrap().parse().unwrap();
        assert!(
            base_port.port() >= PORT_PROBE_START,
            "never the default block"
        );
        assert_eq!(command.port(), base_port.port() + COMMAND_PORT_OFFSET);
        let _ = fs::remove_dir_all(&dir);
    }

    /// **`MAP_SIZES` is `MapSizes.gd`'s `OPTIONS`, parsed out of the shipped script** — located
    /// relative to `CARGO_MANIFEST_DIR` so it resolves from any worktree (the
    /// `tuning_manifest_drift.rs` rule). A missing file or a moved block panics: the pin exists to
    /// notice the registry moving, and a silent skip would leave the bench playing a size the
    /// menu no longer offers.
    #[test]
    fn the_map_sizes_match_the_clients_registry() {
        const OPEN: &str = "const OPTIONS := [";
        const CLOSE: &str = "]";
        let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../clients/godot_thin_client/src/scripts/MapSizes.gd");
        let script = fs::read_to_string(&path).unwrap_or_else(|err| {
            panic!("read the client's MapSizes at {}: {err}", path.display())
        });
        let lines: Vec<&str> = script.lines().map(str::trim).collect();
        let open = lines
            .iter()
            .position(|line| *line == OPEN)
            .unwrap_or_else(|| panic!("{} declares no `{OPEN}`", path.display()));
        let close = lines[open..]
            .iter()
            .position(|line| *line == CLOSE)
            .expect("the OPTIONS block closes");
        // `{"key": "tiny", "label": "Tiny", "width": 56, "height": 36},` — one dictionary a line.
        let field = |line: &str, name: &str| -> String {
            let marker = format!("\"{name}\": ");
            let start = line
                .find(&marker)
                .unwrap_or_else(|| panic!("{line}: no {name}"))
                + marker.len();
            let rest = &line[start..];
            let end = rest.find([',', '}']).unwrap_or(rest.len());
            rest[..end].trim().trim_matches('"').to_owned()
        };
        let registry: Vec<(String, u32, u32)> = lines[open + 1..open + close]
            .iter()
            .filter(|line| line.contains("\"key\""))
            .map(|line| {
                (
                    field(line, "key"),
                    field(line, "width").parse().expect("a width"),
                    field(line, "height").parse().expect("a height"),
                )
            })
            .collect();
        let ours: Vec<(String, u32, u32)> = MAP_SIZES
            .iter()
            .map(|(size, width, height)| (size.key().to_owned(), *width, *height))
            .collect();
        assert_eq!(ours, registry, "MAP_SIZES has drifted from MapSizes.gd");
        for (size, width, height) in MAP_SIZES {
            assert_eq!(size.dimensions(), (width, height));
        }
        assert_eq!(MapSize::default(), MapSize::Standard);
        assert_eq!(MapSize::Huge.to_string(), "huge");
    }

    #[test]
    fn a_claim_is_found_by_its_faction_token_after_the_colours_are_stripped() {
        let log = "\x1b[2m2026\x1b[0m INFO shadow_scale::server: seat.claimed \x1b[3mconnection\x1b[0m=2 \x1b[3mfaction\x1b[0m=1\n";
        let text = strip_ansi(log);
        assert!(claim_logged(&text, 1));
        assert!(!claim_logged(&text, 10), "faction=1 is not faction=10");
        assert!(!claim_logged("seat.released faction=1", 1));
    }
}
