//! **The command socket's SECOND direction** — the forecast query round trip.
//!
//! Every other payload the client puts on this socket is an *order*: it is written, the world
//! changes, and the client learns what happened from the next snapshot. A `QueryCommand` is the one
//! payload the server *answers*, writing a `QueryReplyEnvelope` back on the same TCP stream
//! (`sim_runtime/proto/command.proto` → "THE QUERY CHANNEL").
//!
//! ## Two channels, split by whether the QUESTION names a faction
//!
//! A query must **hold a connection open** until the answer arrives, because that is where the
//! answer is written, and it must not ride the ordinary command *thread* — a query that waits on the
//! sim would put every queued order behind it.
//!
//! Which connection it holds open is decided by [`names_a_faction`]:
//!
//! - **The faction-bearing questions** (`DenialRaidForecast`, `HuntCrewTake`, `WorkPartyForecast`,
//!   `DepositCrewTake`, `ForageCrewTake`) go out on the **seated command link**
//!   (`bridge/command_link.rs`). Each names a `faction_id` and is answered with that faction's private
//!   state — a band's live equipment wear, its idle workers, its take curve — so asking from an
//!   unseated connection is the same disclosure
//!   the seat gate closes on commands, one channel over. The link writes it and reads the answer back
//!   asynchronously, so nothing about this queues a seat's orders behind a forecast.
//! - **The two that name no faction** (`ListSaves`, `FactionCapacity`) and the three save verbs keep
//!   a connection **per round trip**, on this module's worker. They are asked from `LandingScreen`
//!   before `Main` exists and therefore before any seat is claimed, and the server answers them ahead
//!   of its `world_active` gate so the load menu opens with no world — putting them on the link would
//!   make the load menu depend on the seat machinery to answer a question no gate will ever apply to.
//!
//! **The split cannot drift silently**: [`names_a_faction`] matches [`QueryPayload`] exhaustively
//! with no wildcard arm, so a new question is a compile error until it says which channel it takes.
//!
//! ## **A QUERY TRIGGERS NO SNAPSHOT, so nothing else will arrive to render off**
//!
//! The server deliberately skips its re-capture for a query (it changed nothing, and that re-capture
//! is the expensive half of a turn). The reply IS the render input. A client that treated a query as
//! a command and waited for a frame would wait forever, which is why the answer comes back through
//! [`poll_replies`] rather than being inferred from the stream.
//!
//! ## Threading
//!
//! Godot forbids touching the scene tree off the main thread, so this deliberately does **not** emit
//! a signal from the worker. The worker pushes finished answers onto an `mpsc` queue and the main
//! thread DRAINS it once a frame through `CommandBridge.poll_query_replies`; the GDScript seam
//! (`ForecastQuery.gd`) turns each drained answer into the signal its consumers subscribe to. One
//! hop, on the thread that is allowed to make it.

use godot::prelude::*;
use sim_runtime::{
    CommandEncodeError, CommandEnvelope, CommandPayload, CommandRangeQuery,
    DenialRaidForecastQuery, DepositCrewTakeQuery, FactionCapacityQuery, ForageCrewTakeQuery,
    HuntCrewTakeQuery, QueryPayload, QueryReply, QueryReplyEnvelope, StaffingPreviewQuery,
    WorkPartyForecastQuery, WorkPartySource, MAX_PROTO_FRAME,
};
use std::io::{Read, Write};
use std::net::TcpStream;
use std::sync::mpsc::{self, Receiver, Sender};
use std::sync::{Mutex, OnceLock};
use std::thread;
use std::time::Duration;

use crate::bridge::command_link;

// The framing bound is `sim_runtime::MAX_PROTO_FRAME`, imported above and never restated. Both
// directions of this socket are framed as a 4-byte little-endian length followed by the encoded
// protobuf, and both ends refuse an oversized frame rather than trying to read it — so the two
// numbers must agree or one side drops a connection the other believes is healthy. It lives in
// `sim_runtime` because that is the crate that owns the protobuf contract, which both ends already
// depend on; a restated copy here could only ever drift from it.

/// **How long the worker waits for one answer before giving up on that connection.**
///
/// The round trip is local and the sim answers between turns, so a healthy reply lands in well under
/// a frame. This is not a latency budget — it is the bound on a socket that will never answer (the
/// server died mid-question, or a build that predates the query channel accepted the frame and said
/// nothing), so it is generous enough that a busy turn cannot trip it and short enough that the
/// worker is not wedged for a whole play session.
const QUERY_REPLY_TIMEOUT: Duration = Duration::from_secs(5);

/// **The same bound for the SAVE channel, sized off what a save actually costs.**
///
/// A forecast is arithmetic over a world that is already in memory; a save verb touches the disk and
/// rebuilds a world. Measured at 160x104: 118 ms to encode a save, 63 ms to decode one, and a load
/// then stands a whole Bevy app back up — and every one of those queues behind whatever turn the sim
/// is already resolving. Five seconds is a snug fit for that, and firing early here does not merely
/// lose an answer: the player is told their save failed while it is in fact being written. So the
/// save channel gets its own, generous bound, and it is still a bound — a server that died mid-write
/// must not wedge the worker for the session.
const SAVE_REPLY_TIMEOUT: Duration = Duration::from_secs(60);
/// A scenario write or load runs a whole world build (the trial build, or the real one), which is
/// slower than a save header read, so it is given twice the save channel's patience.
const SCENARIO_REPLY_TIMEOUT: Duration = Duration::from_secs(120);

/// The questions, spelled as the GDScript seam spells them. They are matched on rather than
/// compared to literals at the call site so a typo cannot become a silently unsent query.
pub(crate) const QUERY_KIND_DENIAL_RAID: &str = "denial_raid_forecast";
/// The **resident** crew's take curve — the Assign Herders panel's question, and NOT the trip
/// sheet's: a resident band fights at the base tuning where an expedition is priced at
/// `combat_config.expedition_danger_multiplier`, so the two replies may never borrow each other's
/// rows.
pub(crate) const QUERY_KIND_HUNT_CREW_TAKE: &str = "hunt_crew_take";
/// **The work party's question** — *"what does this crew bring HOME per turn off this source, and how
/// far does it walk?"* — asked by the ordinary hunt, forage and deposit compose sheets past the
/// band's apron (`core_sim::forecast_query::answer_work_party_forecast`). One kind for every web; the
/// ask's `source_kind` says which, and the answer comes back under this same kind.
pub(crate) const QUERY_KIND_WORK_PARTY: &str = "work_party_forecast";
/// **The deposit compose sheet's question** (#663) — *"what does a crew of each size, carrying this
/// kit, cut off this working this turn, how many whole kits does it hold, and what would
/// they cut once the working stands one rung up?"* One row per crew `1..=max_workers`, so the whole
/// stepper is answered by one round trip, exactly as the hunt curve is. The working is keyed by its
/// tile AND its material, because one hex can hold two.
pub(crate) const QUERY_KIND_DEPOSIT_CREW_TAKE: &str = "deposit_crew_take";
/// **The patch compose sheet's question** — *"what does a crew of each size take off this patch
/// next turn, after keeping it?"* One row per crew `1..=max_workers`, the hunt and deposit curves'
/// shape: each row's take is struck on the hands the patch's keeping leaves, and names them.
pub(crate) const QUERY_KIND_FORAGE_CREW_TAKE: &str = "forage_crew_take";
/// The three values of a work-party ask's `source_kind`, spelled as `ForecastQuery.gd` spells them.
/// An ask naming none of them is REFUSED rather than defaulted to one web: a forecast for the wrong
/// source is worse than no forecast.
///
/// `extract` is a deposit, keyed by its tile AND its material (one tile can hold wood and stone). A
/// deposit holding none of that material is refused server-side as `unknown_deposit`, which reaches
/// the sheet through the ordinary `error` field exactly as `unknown_patch` does — neither token is
/// special-cased here.
/// **The compose sheets' dry run of the real staffing** — *"what crew would this row be given, and
/// which rows lose hands?"* Same source addressing as the work-party ask.
pub(crate) const QUERY_KIND_STAFFING_PREVIEW: &str = "staffing_preview";
/// **What a unit's headquarters would reach from a hex** (`faction_id`, `unit`, `leader` with 0 =
/// its own, `x`, `y`).
pub(crate) const QUERY_KIND_COMMAND_RANGE: &str = "command_range";
pub(crate) const WORK_PARTY_SOURCE_HUNT: &str = "hunt";
pub(crate) const WORK_PARTY_SOURCE_FORAGE: &str = "forage";
pub(crate) const WORK_PARTY_SOURCE_EXTRACT: &str = "extract";
/// **The save channel's four asks and its two answer kinds**, spelled as `SaveSlots.gd` spells them.
///
/// `list_saves` is a genuine `QueryPayload`; the other three are `CommandPayload`s that *answer on
/// this envelope*, because a client that cannot tell whether its save landed has not saved. They
/// ride this worker rather than `send_line` for the one reason a query does: the answer is written
/// back on the connection that asked, so the connection has to stay open to read it.
pub(crate) const QUERY_KIND_LIST_SAVES: &str = "list_saves";
pub(crate) const QUERY_KIND_SAVE_GAME: &str = "save_game";
pub(crate) const QUERY_KIND_LOAD_GAME: &str = "load_game";
pub(crate) const QUERY_KIND_DELETE_SAVE: &str = "delete_save";
/// The `SaveOpReply` answer kind — what a save, load or delete comes back as.
pub(crate) const QUERY_KIND_SAVE_OP: &str = "save_op";
/// **"How many peoples of each start archetype may I ask for on a grid this size?"** — the New Game
/// screen's ask, answered from the sim's own ceiling rule so the control's bounds are never restated
/// in GDScript. Both directions use this one kind: the ask carries `width`/`height`/`profile_id`, the
/// answer carries `archetypes: [{id, display_label, site_count, default_count}]` in catalog order.
pub(crate) const QUERY_KIND_FACTION_CAPACITY: &str = "faction_capacity";
/// **"Is a world running, and which one?"** — the landing screen's poll, so a world built outside
/// the menu (a scenario loaded from a terminal) can be attached to. Faction-free, answered before
/// the server's `world_active` gate. The answer carries `world_active` and `world_epoch`.
pub(crate) const QUERY_KIND_WORLD_STATUS: &str = "world_status";
/// **The scenario editor's four asks and their one answer kind.** All four are commands that answer
/// on `ScenarioOpReply` (the Workbench's Scenario page, `.claude/rules/client/workbench.md`):
/// `list_scenarios` (files + schema), `read_scenario` (`path` -> `text`), `write_scenario`
/// (`path` + `text`, written only if a trial build would load it) and `load_scenario` (`path`, swaps
/// the live world). They ride this worker for the reason the save verbs do — the answer is written
/// back on the connection that asked.
pub(crate) const QUERY_KIND_LIST_SCENARIOS: &str = "list_scenarios";
pub(crate) const QUERY_KIND_READ_SCENARIO: &str = "read_scenario";
pub(crate) const QUERY_KIND_WRITE_SCENARIO: &str = "write_scenario";
pub(crate) const QUERY_KIND_LOAD_SCENARIO: &str = "load_scenario";
/// The `ScenarioOpReply` answer kind.
pub(crate) const QUERY_KIND_SCENARIO_OP: &str = "scenario_op";
/// **The seat claim's answer kind** — *"do I drive this faction?"*. A `ClaimSeatCommand` is a command
/// that answers on this envelope, exactly as the save verbs do — but it is the one answer this module
/// does not READ: the claim goes out on the seated command link, which owns that socket for the
/// session and hands the decoded answer here through [`deliver_reply`] (`bridge/command_link.rs`).
pub(crate) const QUERY_KIND_SEAT_CLAIM: &str = "seat_claim";

/// **The transport's OWN failure token**, and it is deliberately in the same vocabulary as the
/// server's `query_error` tokens rather than a free-text string: the seam renders one failure line
/// whatever went wrong, and a caller must not have to tell a refusal apart from a dead socket by
/// pattern-matching prose. Nothing else in the client may raise it.
pub(crate) const QUERY_ERROR_TRANSPORT: &str = "transport";

/// One round trip the worker owes an answer for.
///
/// It carries a whole [`CommandPayload`] rather than a [`QueryPayload`] because the save verbs are
/// commands that reply here; `timeout` rides along for the same reason — a forecast and a world
/// rebuild do not deserve the same patience.
struct QueryRequest {
    host: String,
    port: u16,
    request_id: u64,
    payload: CommandPayload,
    timeout: Duration,
}

/// One finished round trip, as the main thread will read it.
struct QueryAnswer {
    request_id: u64,
    reply: Result<QueryReply, String>,
}

static QUERY_SENDER: OnceLock<Sender<QueryRequest>> = OnceLock::new();
static QUERY_ANSWERS: OnceLock<Mutex<Receiver<QueryAnswer>>> = OnceLock::new();
/// **The write end of the drain, kept so a SECOND worker can put an answer on it.**
///
/// The forecast worker owns one clone of this sender outright; the seated command link
/// ([`crate::bridge::command_link`]) reads replies off a socket this module never opened, and its
/// answers have to reach the same once-a-frame drain — a seat claim is answered on the command
/// connection, not on a query round trip. `Mutex` rather than a bare `Sender` because an `mpsc`
/// sender is `Send` but not `Sync`, and this is a `static`.
static ANSWER_SENDER: OnceLock<Mutex<Sender<QueryAnswer>>> = OnceLock::new();

/// Encode a query from the Dictionary the GDScript seam composes, and hand it to the worker.
///
/// Returns immediately: the answer arrives later through [`poll_replies`]. A malformed ask (an
/// unknown `kind`) is refused HERE rather than being turned into a plausible default query, because
/// a query answered for something other than what the sheet composed is worse than no answer.
pub(crate) fn dispatch(
    host: &str,
    port: u16,
    request_id: u64,
    ask: &VarDictionary,
) -> Result<(), String> {
    let kind = ask
        .get("kind")
        .map(|value| value.to::<GString>().to_string())
        .unwrap_or_default();
    // The save verbs are COMMANDS that answer here; they are matched first and return early, so the
    // forecast arm below stays a pure `QueryPayload` match.
    match kind.as_str() {
        QUERY_KIND_SAVE_GAME => {
            return send(
                host,
                port,
                request_id,
                CommandPayload::SaveGame {
                    request_id,
                    slot: dict_string(ask, "slot"),
                },
                SAVE_REPLY_TIMEOUT,
            )
        }
        QUERY_KIND_LOAD_GAME => {
            return send(
                host,
                port,
                request_id,
                CommandPayload::LoadGame {
                    request_id,
                    slot: dict_string(ask, "slot"),
                },
                SAVE_REPLY_TIMEOUT,
            )
        }
        QUERY_KIND_DELETE_SAVE => {
            return send(
                host,
                port,
                request_id,
                CommandPayload::DeleteSave {
                    request_id,
                    slot: dict_string(ask, "slot"),
                },
                SAVE_REPLY_TIMEOUT,
            )
        }
        QUERY_KIND_LIST_SCENARIOS => {
            return send(
                host,
                port,
                request_id,
                CommandPayload::ListScenarios { request_id },
                SCENARIO_REPLY_TIMEOUT,
            )
        }
        QUERY_KIND_READ_SCENARIO => {
            return send(
                host,
                port,
                request_id,
                CommandPayload::ReadScenario {
                    request_id,
                    path: dict_string(ask, "path"),
                },
                SCENARIO_REPLY_TIMEOUT,
            )
        }
        QUERY_KIND_WRITE_SCENARIO => {
            return send(
                host,
                port,
                request_id,
                CommandPayload::WriteScenario {
                    request_id,
                    path: dict_string(ask, "path"),
                    text: dict_string(ask, "text"),
                },
                SCENARIO_REPLY_TIMEOUT,
            )
        }
        QUERY_KIND_LOAD_SCENARIO => {
            return send(
                host,
                port,
                request_id,
                CommandPayload::LoadScenario {
                    request_id,
                    path: dict_string(ask, "path"),
                },
                SCENARIO_REPLY_TIMEOUT,
            )
        }
        _ => {}
    }
    let query = match kind.as_str() {
        QUERY_KIND_DENIAL_RAID => QueryPayload::DenialRaidForecast(DenialRaidForecastQuery {
            faction_id: dict_u32(ask, "faction_id"),
            band_id: dict_u64(ask, "band_id"),
            herd_id: dict_string(ask, "herd_id"),
            kit_id: dict_string(ask, "kit_id"),
            party_workers: dict_u32(ask, "party_workers"),
            max_party_workers: dict_u32(ask, "max_party_workers"),
        }),
        QUERY_KIND_HUNT_CREW_TAKE => QueryPayload::HuntCrewTake(HuntCrewTakeQuery {
            faction_id: dict_u32(ask, "faction_id"),
            band_id: dict_u64(ask, "band_id"),
            herd_id: dict_string(ask, "herd_id"),
            kit_id: dict_string(ask, "kit_id"),
            floor: dict_f32(ask, "floor"),
            max_workers: dict_u32(ask, "max_workers"),
            follow: dict_bool(ask, "follow"),
            assume_kit_held: false,
        }),
        QUERY_KIND_DEPOSIT_CREW_TAKE => QueryPayload::DepositCrewTake(DepositCrewTakeQuery {
            faction_id: dict_u32(ask, "faction_id"),
            band_id: dict_u64(ask, "band_id"),
            x: dict_u32(ask, "x"),
            y: dict_u32(ask, "y"),
            material: dict_string(ask, "material"),
            kit_id: dict_string(ask, "kit_id"),
            floor: dict_f32(ask, "floor"),
            max_workers: dict_u32(ask, "max_workers"),
        }),
        QUERY_KIND_FORAGE_CREW_TAKE => QueryPayload::ForageCrewTake(ForageCrewTakeQuery {
            faction_id: dict_u32(ask, "faction_id"),
            band_id: dict_u64(ask, "band_id"),
            x: dict_u32(ask, "x"),
            y: dict_u32(ask, "y"),
            take_species: dict_string_array(ask, "take_species"),
            kit_id: dict_string(ask, "kit_id"),
            floor: dict_f32(ask, "floor"),
            max_workers: dict_u32(ask, "max_workers"),
            crop: dict_string(ask, "crop"),
        }),
        QUERY_KIND_WORK_PARTY => {
            let source = work_party_source(ask)?;
            QueryPayload::WorkPartyForecast(WorkPartyForecastQuery {
                faction_id: dict_u32(ask, "faction_id"),
                band_id: dict_u64(ask, "band_id"),
                source,
                kit_id: dict_string(ask, "kit_id"),
                workers: dict_u32(ask, "workers"),
                floor: dict_f32(ask, "floor"),
            })
        }
        QUERY_KIND_COMMAND_RANGE => QueryPayload::CommandRange(CommandRangeQuery {
            faction_id: dict_u32(ask, "faction_id"),
            unit_id: dict_u64(ask, "unit"),
            leader_id: dict_u64(ask, "leader"),
            x: dict_u32(ask, "x"),
            y: dict_u32(ask, "y"),
        }),
        QUERY_KIND_STAFFING_PREVIEW => QueryPayload::StaffingPreview(StaffingPreviewQuery {
            faction_id: dict_u32(ask, "faction_id"),
            band_id: dict_u64(ask, "band_id"),
            source: work_party_source(ask)?,
            kit_id: dict_string(ask, "kit_id"),
            floor: dict_f32(ask, "floor"),
            priority: dict_string(ask, "priority"),
            max_workers: dict_u32(ask, "max_workers"),
        }),
        // Listing reads save HEADERS off disk and is answered before the world gate, but it still
        // queues behind the sim's current turn, so it takes the save channel's patience rather than
        // the forecast one's.
        QUERY_KIND_LIST_SAVES => {
            return send(
                host,
                port,
                request_id,
                CommandPayload::Query {
                    request_id,
                    query: QueryPayload::ListSaves,
                },
                SAVE_REPLY_TIMEOUT,
            )
        }
        // Polled from the landing screen with no world and no seat; answered before the world gate,
        // so it takes the same patient timeout as the other idle-time asks.
        QUERY_KIND_WORLD_STATUS => {
            return send(
                host,
                port,
                request_id,
                CommandPayload::Query {
                    request_id,
                    query: QueryPayload::WorldStatus,
                },
                SAVE_REPLY_TIMEOUT,
            )
        }
        // Asked from the New Game screen, where there is no world — answered before the server's
        // world gate, exactly as the slot list is, and given the same patient timeout for the same
        // reason: it still queues behind whatever turn the sim is resolving.
        QUERY_KIND_FACTION_CAPACITY => {
            return send(
                host,
                port,
                request_id,
                CommandPayload::Query {
                    request_id,
                    query: QueryPayload::FactionCapacity(FactionCapacityQuery {
                        width: dict_u32(ask, "width"),
                        height: dict_u32(ask, "height"),
                        profile_id: dict_string(ask, "profile_id"),
                    }),
                },
                SAVE_REPLY_TIMEOUT,
            )
        }
        other => return Err(format!("unknown query kind {other:?}")),
    };
    send(
        host,
        port,
        request_id,
        CommandPayload::Query { request_id, query },
        QUERY_REPLY_TIMEOUT,
    )
}

/// The work-party source an ask names (`source_kind` plus its address keys), shared by the forecast
/// and the staffing preview because both address a row the same way.
fn work_party_source(ask: &VarDictionary) -> Result<WorkPartySource, String> {
    Ok(match dict_string(ask, "source_kind").as_str() {
        WORK_PARTY_SOURCE_HUNT => WorkPartySource::Hunt {
            herd_id: dict_string(ask, "herd_id"),
        },
        WORK_PARTY_SOURCE_FORAGE => WorkPartySource::Forage {
            x: dict_u32(ask, "x"),
            y: dict_u32(ask, "y"),
            take_species: dict_string_array(ask, "take_species"),
        },
        WORK_PARTY_SOURCE_EXTRACT => WorkPartySource::Extract {
            x: dict_u32(ask, "x"),
            y: dict_u32(ask, "y"),
            material: dict_string(ask, "material"),
        },
        other => return Err(format!("unknown work-party source kind {other:?}")),
    })
}

/// **Does this question name a faction whose private state answers it?**
///
/// The one place the channel split is decided, and it is deliberately an **exhaustive match with no
/// wildcard arm**: a question added to [`QueryPayload`] is a compile error here until someone says
/// which channel it takes. That matters because the failure it prevents is invisible — a
/// faction-bearing question asked from an unseated connection compiles, runs, and answers, and only
/// leaks in a game with a second player.
fn names_a_faction(query: &QueryPayload) -> bool {
    match query {
        // Each carries a client-supplied `faction_id` and is answered with that faction's private
        // state: a named band's live equipment wear, its idle workers, its take curve.
        QueryPayload::DenialRaidForecast(_)
        | QueryPayload::HuntCrewTake(_)
        | QueryPayload::WorkPartyForecast(_)
        | QueryPayload::DepositCrewTake(_)
        | QueryPayload::ForageCrewTake(_)
        | QueryPayload::StaffingPreview(_)
        | QueryPayload::CommandRange(_) => true,
        // The save headers on disk and the roster ceiling for a grid size. Neither reads a faction's
        // state, and both are asked before a world — and therefore before a seat — exists.
        // Whether a world is running names no faction and is asked before any seat exists.
        QueryPayload::ListSaves | QueryPayload::FactionCapacity(_) | QueryPayload::WorldStatus => {
            false
        }
    }
}

/// Which socket a composed payload takes. Only a [`CommandPayload::Query`] can be faction-bearing;
/// the save verbs that answer on this envelope name a slot, never a faction, so they stay on the
/// per-round-trip worker with the patience a disk write needs.
fn routes_over_seated_link(payload: &CommandPayload) -> bool {
    match payload {
        CommandPayload::Query { query, .. } => names_a_faction(query),
        _ => false,
    }
}

/// Hand one composed round trip to the channel it belongs on. The single place a `QueryRequest` is
/// built, so every ask carries a timeout chosen for it rather than a default nobody revisited — and
/// the seated link is handed that same timeout, since the bound on an unanswered question is a
/// property of the question, not of the socket.
fn send(
    host: &str,
    port: u16,
    request_id: u64,
    payload: CommandPayload,
    timeout: Duration,
) -> Result<(), String> {
    if routes_over_seated_link(&payload) {
        return command_link::send_query(
            host,
            port,
            request_id,
            CommandEnvelope {
                payload,
                correlation_id: None,
            },
            timeout,
        );
    }
    query_sender()
        .send(QueryRequest {
            host: host.to_string(),
            port,
            request_id,
            payload,
            timeout,
        })
        .map_err(|err| format!("query dispatch error: {err}"))
}

/// Drain every answer that has landed since the last call, as Dictionaries the seam can read.
///
/// **Non-blocking by construction.** It is called once a frame from `_process`; an empty array is
/// the ordinary answer and costs one `try_recv`.
pub(crate) fn poll_replies() -> VarArray {
    let mut out = VarArray::new();
    let receiver = query_answers().lock();
    let Ok(receiver) = receiver else {
        return out;
    };
    // A disconnected channel ends the drain exactly as an empty one does: the worker owns the
    // sender for the life of the process, so `Disconnected` means the worker died and no further
    // answer is coming — there is nothing different to do about it here.
    while let Ok(answer) = receiver.try_recv() {
        out.push(&answer_to_dict(&answer).to_variant());
    }
    out
}

/// **Put an answer this module did not ask for onto the same drain.**
///
/// The seated command link reads its socket's reply direction itself — that socket carries a seat
/// claim's answer, and it stays open for the session rather than for one round trip — so it needs a
/// way onto the one hop the main thread already drains once a frame
/// (`CommandBridge.poll_query_replies`). Correlation is unchanged: every seam matches an answer by
/// `request_id` against its own reserved block (`QueryRequestIds`), so where the answer was READ
/// makes no difference to who it belongs to.
pub(crate) fn deliver_reply(request_id: u64, reply: Result<QueryReply, String>) {
    // Standing the query sender up is what creates the channel, exactly as `query_answers` does it:
    // a claim answered before the first forecast would otherwise find nothing to send on.
    let _ = query_sender();
    let Some(sender) = ANSWER_SENDER.get() else {
        return;
    };
    let Ok(sender) = sender.lock() else {
        return;
    };
    let _ = sender.send(QueryAnswer { request_id, reply });
}

fn query_worker(requests: Receiver<QueryRequest>, answers: Sender<QueryAnswer>) {
    for request in requests {
        let reply = round_trip(&request);
        let _ = answers.send(QueryAnswer {
            request_id: request.request_id,
            reply,
        });
    }
}

/// Write the question and read the one answer to it, on ONE connection.
///
/// The reply is correlated by `request_id` at the seam, not here: the server may answer questions
/// from other connections in between, but never on *this* socket, which carries exactly the replies
/// to what was asked on it.
fn round_trip(request: &QueryRequest) -> Result<QueryReply, String> {
    let envelope = CommandEnvelope {
        payload: request.payload.clone(),
        correlation_id: None,
    };
    let bytes = envelope
        .encode_to_vec()
        .map_err(|CommandEncodeError::Encode(err)| format!("encode error: {err}"))?;
    if bytes.len() > MAX_PROTO_FRAME {
        return Err(format!(
            "query frame {} exceeds the {MAX_PROTO_FRAME}-byte bound",
            bytes.len()
        ));
    }
    let addr = format!("{}:{}", request.host, request.port);
    let mut stream = TcpStream::connect(&addr).map_err(|err| format!("connect error: {err}"))?;
    let _ = stream.set_nodelay(true);
    // The bound applies to WAITING, not to the whole exchange: a read that returns some bytes
    // restarts it, which is what makes a long turn safe and a dead socket bounded.
    stream
        .set_read_timeout(Some(request.timeout))
        .map_err(|err| format!("timeout error: {err}"))?;
    stream
        .write_all(&(bytes.len() as u32).to_le_bytes())
        .map_err(|err| format!("length write error: {err}"))?;
    stream
        .write_all(&bytes)
        .map_err(|err| format!("payload write error: {err}"))?;
    stream
        .flush()
        .map_err(|err| format!("flush error: {err}"))?;

    let mut len_buf = [0u8; 4];
    stream
        .read_exact(&mut len_buf)
        .map_err(|err| format!("reply length read error: {err}"))?;
    let frame_len = u32::from_le_bytes(len_buf) as usize;
    // Refused, not read: the server bounds its own writes by the same number, so a frame past it is
    // a desynchronised stream rather than a big answer, and reading it would consume the next one.
    if frame_len > MAX_PROTO_FRAME {
        return Err(format!(
            "reply frame {frame_len} exceeds the {MAX_PROTO_FRAME}-byte bound"
        ));
    }
    let mut payload = vec![0u8; frame_len];
    stream
        .read_exact(&mut payload)
        .map_err(|err| format!("reply read error: {err}"))?;
    let reply =
        QueryReplyEnvelope::decode(&payload).map_err(|err| format!("reply decode error: {err}"))?;
    // The server echoes the id it was given. A mismatch means this connection was answered something
    // it did not ask, which is a desynchronised stream and not a recoverable answer.
    if reply.request_id != request.request_id {
        return Err(format!(
            "reply correlates to request {}, not {}",
            reply.request_id, request.request_id
        ));
    }
    Ok(reply.reply)
}

/// One answer, in the shape the seam reads: `{request_id, ok, error, …payload}`.
///
/// **A server REFUSAL and a transport failure land in the same `error` field, carrying tokens from
/// the same vocabulary** (`sim_runtime::query_error`, plus [`QUERY_ERROR_TRANSPORT`]). The seam
/// renders one honest failure line either way; splitting them would only invite per-token prose for
/// states the sheet is supposed to make unreachable.
fn answer_to_dict(answer: &QueryAnswer) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let _ = dict.insert("request_id", answer.request_id as i64);
    match &answer.reply {
        Ok(QueryReply::DenialRaidForecast(reply)) => {
            let _ = dict.insert("ok", true);
            let _ = dict.insert("kind", QUERY_KIND_DENIAL_RAID);
            let _ = dict.insert("at_composed", &denial_row_to_dict(&reply.at_composed));
            let _ = dict.insert("party_needed", i64::from(reply.party_needed));
        }
        Ok(QueryReply::HuntCrewTake(reply)) => {
            let _ = dict.insert("ok", true);
            let _ = dict.insert("kind", QUERY_KIND_HUNT_CREW_TAKE);
            let mut per_crew = VarArray::new();
            for row in &reply.per_crew {
                per_crew.push(&crew_row_to_dict(row).to_variant());
            }
            let _ = dict.insert("per_crew", &per_crew);
            // WHY THE CURVE STOPPED RISING, forwarded beside the rows because the rows cannot say:
            // a plateau is either the herd's room or the band's weapons, and only `armed_crew`
            // equalling that plateau distinguishes them (`SourceForecast.MAX_USEFUL_NOTE_GEAR_FORMAT`).
            // The weapon's id comes with it because the kit roster says what a kit CARRIES and never
            // what each item is FOR, so the sheet cannot name the missing gear on its own.
            let _ = dict.insert("armed_crew", i64::from(reply.armed_crew));
            let _ = dict.insert("weapon_item_id", reply.weapon_item_id.as_str());
        }
        Ok(QueryReply::DepositCrewTake(reply)) => {
            let _ = dict.insert("ok", true);
            let _ = dict.insert("kind", QUERY_KIND_DEPOSIT_CREW_TAKE);
            let mut per_crew = VarArray::new();
            for row in &reply.per_crew {
                per_crew.push(&deposit_crew_row_to_dict(row).to_variant());
            }
            let _ = dict.insert("per_crew", &per_crew);
            // The two rung keys ride beside the rows because the rows cannot say them: `next_rung`
            // empty is the top of the branch, where the sheet states no "once raised" figure at all.
            let _ = dict.insert("held_rung", reply.held_rung.as_str());
            let _ = dict.insert("next_rung", reply.next_rung.as_str());
            // `false` past the band's work range: the turn abandons that row, so every take is `0`
            // and the sheet states the reason rather than a zero.
            let _ = dict.insert("in_range", reply.in_range);
        }
        Ok(QueryReply::ForageCrewTake(reply)) => {
            let _ = dict.insert("ok", true);
            let _ = dict.insert("kind", QUERY_KIND_FORAGE_CREW_TAKE);
            let mut per_crew = VarArray::new();
            for row in &reply.per_crew {
                per_crew.push(&forage_crew_row_to_dict(row).to_variant());
            }
            let _ = dict.insert("per_crew", &per_crew);
        }
        Ok(QueryReply::WorkPartyForecast(reply)) => {
            let _ = dict.insert("ok", true);
            let _ = dict.insert("kind", QUERY_KIND_WORK_PARTY);
            // Next turn's take AT THE SOURCE by the asked crew, after keeping, and the hands it
            // spends keeping — what a sheet previews a crew of `workers` with.
            let _ = dict.insert("take_next_turn", f64::from(reply.take_next_turn));
            let _ = dict.insert("keep_hands", f64::from(reply.keep_hands));
            // `false` inside the apron: no party, every walk field `0`, and `rate_home` is the
            // ordinary local row's steady rate.
            let _ = dict.insert("posts_a_party", reply.posts_a_party);
            // NET of transit rot (#706); `spoiled_rate_home` is what the walk loses per turn and
            // `transit_keeps_turns` the shelf life that loses it — both `0` when nothing rots.
            let _ = dict.insert("rate_home", f64::from(reply.rate_home));
            let _ = dict.insert("spoiled_rate_home", f64::from(reply.spoiled_rate_home));
            // The share of `rate_home` the home band can eat before it spoils (1 = all of it).
            let _ = dict.insert("eaten_fraction", f64::from(reply.eaten_fraction));
            let _ = dict.insert("transit_keeps_turns", f64::from(reply.transit_keeps_turns));
            // What else the packs carry home per turn (#706) — a far forage row's fodder and its
            // materials, at the rates the committed row will publish as `fodderRateHome` /
            // `materialsRateHome`. `0` / empty on a hunt, a deposit and inside the apron.
            let _ = dict.insert("fodder_rate_home", f64::from(reply.fodder_rate_home));
            let _ = dict.insert(
                "materials_rate_home",
                &material_payoffs_to_array(&reply.materials_rate_home),
            );
            let _ = dict.insert("walk_tiles", i64::from(reply.walk_tiles));
            let _ = dict.insert("walk_turns", i64::from(reply.walk_turns));
            // A MEAN over the horizon, so fractional — the sheet rounds it for the sentence.
            let _ = dict.insert("hunters_on_the_road", f64::from(reply.hunters_on_the_road));
            // 1-based; `0` = no load lands within the forecast's horizon.
            let _ = dict.insert("first_load_turn", i64::from(reply.first_load_turn));
        }
        Ok(QueryReply::StaffingPreview(reply)) => {
            let _ = dict.insert("ok", true);
            let _ = dict.insert("kind", QUERY_KIND_STAFFING_PREVIEW);
            let _ = dict.insert("workers", i64::from(reply.workers));
            let _ = dict.insert("keepers", i64::from(reply.keepers));
            let _ = dict.insert("kitted", i64::from(reply.kitted));
            let _ = dict.insert("bare", i64::from(reply.bare));
            let _ = dict.insert("idle_before", i64::from(reply.idle_before));
            let _ = dict.insert("idle_after", i64::from(reply.idle_after));
            let mut losses = VarArray::new();
            for loss in &reply.losses {
                let mut row = VarDictionary::new();
                let _ = row.insert("kind", loss.kind.as_str());
                let _ = row.insert("x", i64::from(loss.x));
                let _ = row.insert("y", i64::from(loss.y));
                let _ = row.insert("herd_id", loss.herd_id.as_str());
                let _ = row.insert("material", loss.material.as_str());
                let _ = row.insert("branch", loss.branch.as_str());
                let _ = row.insert("before", i64::from(loss.before));
                let _ = row.insert("after", i64::from(loss.after));
                let _ = row.insert("order_name", loss.order_name.as_str());
                losses.push(&row.to_variant());
            }
            let _ = dict.insert("losses", &losses);
        }
        Ok(QueryReply::ListSaves(slots)) => {
            let _ = dict.insert("ok", true);
            let _ = dict.insert("kind", QUERY_KIND_LIST_SAVES);
            let mut rows = VarArray::new();
            for slot in slots {
                let mut row = VarDictionary::new();
                let _ = row.insert("slot", slot.slot.as_str());
                let _ = row.insert("turn", slot.turn as i64);
                let _ = row.insert("campaign_title", slot.campaign_title.as_str());
                let _ = row.insert("map_preset_id", slot.map_preset_id.as_str());
                let _ = row.insert("width", i64::from(slot.width));
                let _ = row.insert("height", i64::from(slot.height));
                let _ = row.insert("world_seed", slot.world_seed as i64);
                let _ = row.insert("start_profile_id", slot.start_profile_id.as_str());
                let _ = row.insert("size_bytes", slot.size_bytes as i64);
                let _ = row.insert("modified_unix_seconds", slot.modified_unix_seconds as i64);
                rows.push(&row.to_variant());
            }
            let _ = dict.insert("slots", &rows);
        }
        Ok(QueryReply::SaveOp(reply)) => {
            let _ = dict.insert("ok", reply.ok);
            let _ = dict.insert("kind", QUERY_KIND_SAVE_OP);
            let _ = dict.insert("slot", reply.slot.as_str());
            let _ = dict.insert("error", reply.error.as_str());
            // The config files whose tuning moved between writing the save and loading it. Empty is
            // the good case; each row names ONE file, because "config changed" is not actionable.
            let mut drift = VarArray::new();
            for entry in &reply.config_drift {
                let mut row = VarDictionary::new();
                let _ = row.insert("file_name", entry.file_name.as_str());
                let _ = row.insert("saved", config_digest_kind_name(entry.saved));
                let _ = row.insert("live", config_digest_kind_name(entry.live));
                drift.push(&row.to_variant());
            }
            let _ = dict.insert("config_drift", &drift);
        }
        Ok(QueryReply::FactionCapacity(reply)) => {
            let _ = dict.insert("ok", true);
            let _ = dict.insert("kind", QUERY_KIND_FACTION_CAPACITY);
            let mut archetypes = VarArray::new();
            for archetype in &reply.archetypes {
                let mut row = VarDictionary::new();
                let _ = row.insert("id", archetype.id.as_str());
                let _ = row.insert("display_label", archetype.display_label.as_str());
                let _ = row.insert("site_count", i64::from(archetype.site_count));
                let _ = row.insert("default_count", i64::from(archetype.default_count));
                archetypes.push(&row.to_variant());
            }
            let _ = dict.insert("archetypes", &archetypes);
        }
        Ok(QueryReply::CommandRange(reply)) => {
            let _ = dict.insert("ok", true);
            let _ = dict.insert("kind", QUERY_KIND_COMMAND_RANGE);
            let _ = dict.insert("range", i64::from(reply.range));
            let hexes = |list: &[(u32, u32)]| {
                let mut out = VarArray::new();
                for (x, y) in list {
                    let hex = Vector2i::new(*x as i32, *y as i32);
                    out.push(&hex.to_variant());
                }
                out
            };
            let ids = |list: &[u64]| {
                let mut out = VarArray::new();
                for id in list {
                    out.push(&(*id as i64).to_variant());
                }
                out
            };
            let _ = dict.insert("full", &hexes(&reply.full));
            let _ = dict.insert("fading", &hexes(&reply.fading));
            let _ = dict.insert("units_in", &ids(&reply.units_in));
            let _ = dict.insert("units_fading", &ids(&reply.units_fading));
            let _ = dict.insert("units_out", &ids(&reply.units_out));
            let _ = dict.insert("has_enemy", reply.enemy_distance.is_some());
            let _ = dict.insert(
                "enemy_distance",
                i64::from(reply.enemy_distance.unwrap_or_default()),
            );
            let _ = dict.insert("help_percent", f64::from(reply.help_percent));
            let _ = dict.insert("turns_away", i64::from(reply.turns_away));
            let _ = dict.insert("units_limit", i64::from(reply.units_limit));
        }
        Ok(QueryReply::WorldStatus(reply)) => {
            let _ = dict.insert("ok", true);
            let _ = dict.insert("kind", QUERY_KIND_WORLD_STATUS);
            let _ = dict.insert("world_active", reply.world_active);
            let _ = dict.insert("world_epoch", i64::from(reply.world_epoch));
        }
        Ok(QueryReply::ScenarioOp(reply)) => {
            let _ = dict.insert("ok", reply.ok);
            let _ = dict.insert("kind", QUERY_KIND_SCENARIO_OP);
            let _ = dict.insert("path", reply.path.as_str());
            let mut refusals = VarArray::new();
            for line in &reply.refusals {
                refusals.push(&line.to_variant());
            }
            let _ = dict.insert("refusals", &refusals);
            let _ = dict.insert("error", "");
            let mut files = VarArray::new();
            for file in &reply.files {
                files.push(&file.to_variant());
            }
            let _ = dict.insert("files", &files);
            let mut listings = VarArray::new();
            for listing in &reply.listings {
                let mut entry = VarDictionary::new();
                let _ = entry.insert("path", listing.path.as_str());
                let _ = entry.insert("name", listing.name.as_str());
                let _ = entry.insert("note", listing.note.as_str());
                let _ = entry.insert("public", listing.public);
                listings.push(&entry.to_variant());
            }
            let _ = dict.insert("listings", &listings);
            let _ = dict.insert("text", reply.text.as_str());
            let _ = dict.insert("schema", reply.schema.as_str());
        }
        // Shaped like `save_op`'s: a command's answer riding the query channel, with `ok` from the
        // reply itself and the server's refusal token (`sim_runtime::commands::seat_error`) in
        // `error`. `seat_token` is the per-claim `core_sim::SeatToken` the STREAM socket presents to
        // be sent this seat's frames — minted fresh from a CSPRNG on every grant, so it is a bearer
        // SECRET and not the sending connection's identity. It is carried up as an `i64` because that
        // is the widest integer a Godot Variant holds: the bits are the `u64` reinterpreted, and only
        // `encode_s64` on the GDScript side writes a high-bit token back out unchanged. Nothing on
        // either side may LOG the value (`SnapshotStream.SEAT_TOKEN_LOG_REDACTION`).
        Ok(QueryReply::SeatClaim(reply)) => {
            let _ = dict.insert("ok", reply.ok);
            let _ = dict.insert("kind", QUERY_KIND_SEAT_CLAIM);
            let _ = dict.insert("faction_id", i64::from(reply.faction_id));
            let _ = dict.insert("error", reply.error.as_str());
            let _ = dict.insert("seat_token", reply.seat_token as i64);
        }
        Ok(QueryReply::Error(reason)) => {
            let _ = dict.insert("ok", false);
            let _ = dict.insert("error", reason.as_str());
        }
        Err(detail) => {
            let _ = dict.insert("ok", false);
            let _ = dict.insert("error", QUERY_ERROR_TRANSPORT);
            // The token is what the UI renders; this is for the log, and it is the only place the
            // socket's own words survive.
            let _ = dict.insert("detail", detail.as_str());
        }
    }
    dict
}

/// The wire token for a config digest kind. `builtin` and `file` are a real difference — the
/// shipped file appearing or vanishing changes what the sim runs on just as an edit does.
fn config_digest_kind_name(kind: sim_runtime::commands::ConfigDigestKind) -> &'static str {
    use sim_runtime::commands::ConfigDigestKind;
    match kind {
        ConfigDigestKind::Absent => "absent",
        ConfigDigestKind::Builtin => "builtin",
        ConfigDigestKind::File => "file",
    }
}

/// One crew size's take, **whole-crew and per turn**, with engagement, escapement, retreat and the
/// fight already resolved by the sim.
///
/// **IT IS NOT A PER-HUNTER RATE — never multiply it by `workers`.** The take is not linear in crew
/// size (on Wild Boar the per-hunter take spans 6× across crews of 1..6), which is the whole reason
/// a curve is published rather than a scalar. The band travels per row because its spread is
/// `O(√w)`: it *shrinks per hunter* as the crew grows, so it cannot be reconstructed from one row.
fn crew_row_to_dict(row: &sim_runtime::HuntCrewTakeRow) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let _ = dict.insert("workers", i64::from(row.workers));
    let _ = dict.insert("animals_low", f64::from(row.animals_low));
    let _ = dict.insert("animals_likely", f64::from(row.animals_likely));
    let _ = dict.insert("animals_high", f64::from(row.animals_high));
    // The same crew's likely take once the next rung stands, animals a turn, its keeping netted —
    // the sheet's `ONCE TAMED` / `ONCE CORRALLED` figure. `0` where no rung is left to climb.
    let _ = dict.insert(
        "next_rung_animals_likely",
        f64::from(row.next_rung_animals_likely),
    );
    let _ = dict.insert("next_rung_keep_hands", f64::from(row.next_rung_keep_hands));
    // The hands this crew spends keeping the herd, fractional — the sheet's crew-split marks.
    let _ = dict.insert("keep_hands", f64::from(row.keep_hands));
    // What this crew LANDS at home, animals a turn (the caravan forecast; equals `animals_likely`
    // inside the apron), and the turn its first pack lands (`0` inside the apron).
    let _ = dict.insert("home_animals_likely", f64::from(row.home_animals_likely));
    // The same figure as the home band can eat it before it spoils (what a seat that values the herd reads).
    let _ = dict.insert(
        "home_eaten_animals_likely",
        f64::from(row.home_eaten_animals_likely),
    );
    let _ = dict.insert("home_first_load_turn", i64::from(row.home_first_load_turn));
    dict
}

/// One crew size on the deposit sheet — **whole-crew figures, never per-worker rates**. `take` is this
/// turn's cut at the working's standing rung (capped by the crew's carry and by the reach at the
/// floor); `armed_workers` is how many of the crew hold the WHOLE kit — the scarcest of its items, the
/// same count a committed row publishes as `kitWorkersHolding` — fractional because the band-wide
/// settlement divides a tier proportionally; `next_rung_take` is the cut once the working stands one rung up, before the reach.
fn deposit_crew_row_to_dict(row: &sim_runtime::DepositCrewTakeRow) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let _ = dict.insert("workers", i64::from(row.workers));
    let _ = dict.insert("take", f64::from(row.take));
    let _ = dict.insert("armed_workers", f64::from(row.armed_workers));
    // The hands this crew spends keeping the working, fractional — the sheet's crew-split marks.
    let _ = dict.insert("keep_hands", f64::from(row.keep_hands));
    let _ = dict.insert("next_rung_take", f64::from(row.next_rung_take));
    dict
}

/// One crew size on the patch sheet — **whole-crew figures**. `take` is next turn's take, in
/// provisions, by the hands the patch's keeping leaves; `keep_hands` is how many of the crew keep
/// it, fractional (`workers - keep_hands` gather).
fn forage_crew_row_to_dict(row: &sim_runtime::ForageCrewTakeRow) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let _ = dict.insert("workers", i64::from(row.workers));
    let _ = dict.insert("take", f64::from(row.take));
    let _ = dict.insert("keep_hands", f64::from(row.keep_hands));
    // The same crew on the finished rung — the sheet's `ONCE SOWN` / `ONCE TENDED` figure, its
    // keeping netted at that rung's bill. `0` at the top of the branch.
    let _ = dict.insert("next_rung_take", f64::from(row.next_rung_take));
    let _ = dict.insert("next_rung_keep_hands", f64::from(row.next_rung_keep_hands));
    // That take's FODDER, credited (`0` where the sim refuses the credit), and its MATERIALS as an
    // ARRAY of `{ material_id, amount }` dicts — EMPTY means "no row", and never summed.
    let _ = dict.insert("next_rung_fodder", f64::from(row.next_rung_fodder));
    let _ = dict.insert(
        "next_rung_materials",
        &material_payoffs_to_array(&row.next_rung_materials),
    );
    dict
}

/// `{ material_id, amount }` per row, in wire order.
fn material_payoffs_to_array(rows: &[sim_runtime::commands::MaterialPayoff]) -> VarArray {
    let mut materials = VarArray::new();
    for payoff in rows {
        let mut entry = VarDictionary::new();
        let _ = entry.insert("material_id", payoff.material_id.as_str());
        let _ = entry.insert("amount", f64::from(payoff.amount));
        materials.push(&entry.to_variant());
    }
    materials
}

fn denial_row_to_dict(row: &sim_runtime::DenialRow) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let _ = dict.insert("party_workers", i64::from(row.party_workers));
    let _ = dict.insert("turns_to_collapse", i64::from(row.turns_to_collapse));
    let _ = dict.insert(
        "turns_to_collapse_low",
        i64::from(row.turns_to_collapse_low),
    );
    let _ = dict.insert(
        "turns_to_collapse_high",
        i64::from(row.turns_to_collapse_high),
    );
    let _ = dict.insert("outcome", row.outcome.as_str());
    let _ = dict.insert("animals_killed", i64::from(row.animals_killed));
    let _ = dict.insert("delivered_food", f64::from(row.delivered_food));
    let _ = dict.insert("wasted_food", f64::from(row.wasted_food));
    // WHAT THE RAID LANDS, PER MATERIAL (arc #527) — the same haul `delivered_food` converts, and on
    // an inedible quarry the whole of it. An ARRAY of `{ material_id, amount }` dicts; EMPTY means
    // "no row", never "zero". Its WASTE twin does not exist by decision — the waste is already
    // legible as a percentage — so do not synthesize one.
    let mut materials = VarArray::new();
    for payoff in &row.delivered_material {
        let mut entry = VarDictionary::new();
        let _ = entry.insert("material_id", payoff.material_id.as_str());
        let _ = entry.insert("amount", f64::from(payoff.amount));
        materials.push(&entry.to_variant());
    }
    let _ = dict.insert("delivered_material", &materials);
    dict
}

fn dict_string(dict: &VarDictionary, key: &str) -> String {
    dict.get(key)
        .map(|value| value.to::<GString>().to_string())
        .unwrap_or_default()
}

fn dict_u32(dict: &VarDictionary, key: &str) -> u32 {
    dict.get(key)
        .and_then(|value| value.try_to::<i64>().ok())
        .unwrap_or_default()
        .clamp(0, i64::from(u32::MAX)) as u32
}

fn dict_u64(dict: &VarDictionary, key: &str) -> u64 {
    // A `BandId` is a u64 on the wire but arrives through GDScript's signed 64-bit int, so the top
    // bit round-trips as a negative. Reinterpret rather than clamp: clamping would silently address
    // a different band.
    dict.get(key)
        .and_then(|value| value.try_to::<i64>().ok())
        .unwrap_or_default() as u64
}

fn dict_f32(dict: &VarDictionary, key: &str) -> f32 {
    dict.get(key)
        .and_then(|value| value.try_to::<f64>().ok())
        .unwrap_or_default() as f32
}

fn dict_bool(dict: &VarDictionary, key: &str) -> bool {
    dict.get(key)
        .and_then(|value| value.try_to::<bool>().ok())
        .unwrap_or_default()
}

fn dict_string_array(dict: &VarDictionary, key: &str) -> Vec<String> {
    let Some(value) = dict.get(key) else {
        return Vec::new();
    };
    let Ok(array) = value.try_to::<VarArray>() else {
        return Vec::new();
    };
    array
        .iter_shared()
        .filter_map(|entry| entry.try_to::<GString>().ok())
        .map(|entry| entry.to_string())
        .collect()
}

fn query_sender() -> Sender<QueryRequest> {
    QUERY_SENDER
        .get_or_init(|| {
            let (requests_tx, requests_rx) = mpsc::channel::<QueryRequest>();
            let (answers_tx, answers_rx) = mpsc::channel::<QueryAnswer>();
            let _ = QUERY_ANSWERS.set(Mutex::new(answers_rx));
            let _ = ANSWER_SENDER.set(Mutex::new(answers_tx.clone()));
            thread::Builder::new()
                .name("forecast-query-worker".into())
                .spawn(move || query_worker(requests_rx, answers_tx))
                .expect("failed to spawn forecast query worker thread");
            requests_tx
        })
        .clone()
}

fn query_answers() -> &'static Mutex<Receiver<QueryAnswer>> {
    // Standing the sender up is what creates the answer channel, so ask for it first — otherwise a
    // poll before the first query would find nothing to lock and silently drop every later answer.
    let _ = query_sender();
    QUERY_ANSWERS
        .get()
        .expect("query answer channel is created with the sender")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_faction_bearing_questions_take_the_seated_link() {
        // Each is answered with a NAMED faction's private state, so it has to be asked from the
        // connection that holds that faction's seat — the same disclosure the seat gate closes on
        // commands.
        for query in [
            QueryPayload::DenialRaidForecast(DenialRaidForecastQuery {
                faction_id: 0,
                band_id: 1,
                herd_id: String::new(),
                kit_id: String::new(),
                party_workers: 0,
                max_party_workers: 0,
            }),
            QueryPayload::HuntCrewTake(HuntCrewTakeQuery {
                faction_id: 0,
                band_id: 1,
                herd_id: String::new(),
                kit_id: String::new(),
                floor: 0.0,
                max_workers: 0,
                follow: false,
                assume_kit_held: false,
            }),
            QueryPayload::WorkPartyForecast(WorkPartyForecastQuery {
                faction_id: 0,
                band_id: 1,
                source: WorkPartySource::Hunt {
                    herd_id: String::new(),
                },
                kit_id: String::new(),
                workers: 0,
                floor: 0.0,
            }),
            QueryPayload::DepositCrewTake(DepositCrewTakeQuery {
                faction_id: 0,
                band_id: 1,
                x: 0,
                y: 0,
                material: String::new(),
                kit_id: String::new(),
                floor: 0.0,
                max_workers: 0,
            }),
            QueryPayload::ForageCrewTake(ForageCrewTakeQuery {
                faction_id: 0,
                band_id: 1,
                x: 0,
                y: 0,
                take_species: Vec::new(),
                kit_id: String::new(),
                floor: 0.0,
                max_workers: 0,
                crop: String::new(),
            }),
            QueryPayload::StaffingPreview(StaffingPreviewQuery {
                faction_id: 0,
                band_id: 1,
                source: WorkPartySource::Hunt {
                    herd_id: String::new(),
                },
                kit_id: String::new(),
                floor: 0.0,
                priority: String::new(),
                max_workers: 0,
            }),
        ] {
            assert!(names_a_faction(&query));
        }
    }

    #[test]
    fn the_landing_screens_questions_keep_their_own_connection() {
        // Asked before `Main` exists and therefore before any seat is claimed. Routing either onto
        // the seated link would make the load menu and the New Game screen wait on the seat.
        assert!(!names_a_faction(&QueryPayload::ListSaves));
        assert!(!names_a_faction(&QueryPayload::FactionCapacity(
            FactionCapacityQuery {
                width: 1,
                height: 1,
                profile_id: String::new(),
            }
        )));
    }

    #[test]
    fn a_save_verb_is_not_routed_by_the_faction_split() {
        // The save channel's verbs are commands that answer on the query envelope. They name a slot,
        // never a faction, and carry the patience a disk write needs.
        assert!(!routes_over_seated_link(&CommandPayload::SaveGame {
            request_id: 1,
            slot: "a".to_string(),
        }));
        assert!(!routes_over_seated_link(&CommandPayload::Query {
            request_id: 1,
            query: QueryPayload::ListSaves,
        }));
    }
}
