extends Node2D

const SnapshotLoader = preload("res://src/scripts/SnapshotLoader.gd")
const CommandClient = preload("res://src/scripts/CommandClient.gd")
const ScriptHostManager = preload("res://src/scripts/scripting/ScriptHostManager.gd")
const ServerPortsFile = preload("res://src/scripts/ServerPortsFile.gd")
const HudStyle = preload("res://src/scripts/ui/HudStyle.gd")

@onready var map_view: Node2D = $MapLayer
@onready var hud: CanvasLayer = $HUD
@onready var camera: Camera2D = $Camera2D
@onready var inspector: CanvasLayer = $Inspector
@onready var band_city_panel: CanvasLayer = $BandCityPanel
## The Workbench's host layer. The surface itself is BUILT (not instanced) into it — see
## `_connect_workbench`.
@onready var workbench_layer: CanvasLayer = $Workbench
@onready var event_dock: CanvasLayer = $EventDockPanel
@onready var pause_layer: CanvasLayer = $PauseLayer
## **WHO OWNS THE KEYBOARD** — the registry of every gameplay key and the arbiter that says which
## classes may act. This node reads `CLASS_PANEL_TOGGLE` (polled, in `_process`) and `CLASS_ESCAPE`
## (in `_unhandled_input`), and it PUSHES the modal-menu half of the arbiter's state to `MapView`.
const KeyboardArbiter := preload("res://src/scripts/KeyboardArbiter.gd")

@onready var pause_menu: MenuShell = $PauseLayer/MenuShell

## The designer surface, built into `workbench_layer` at `_connect_workbench` and hidden until `` ` ``.
var workbench: WorkbenchShell = null

var snapshot_loader: SnapshotLoader
var streaming_mode: bool = false
var command_client: CommandClient
var _warned_missing_map_view_method: bool = false
var _camera_initialized: bool = false
# Loading gate: hold the loading overlay until a FULL snapshot for a world NEWER than the baseline
# arrives. The server no longer replays a cached frame on connect, but a client that was ALREADY
# connected when the rebuild started can still be handed a pre-rebuild broadcast, so the gate keeps
# rejecting any frame whose world_epoch is <= the baseline captured at _ready and reveals only on the
# rebuild's higher epoch. See _process's streaming block.
var _world_revealed: bool = false
var _reveal_baseline_epoch: int = 0
# The world_epoch of the last FULL snapshot we applied. A change means the snapshot describes a
# DIFFERENT world, which invalidates every per-world client cache — see _reset_per_world_state.
var _world_epoch_applied: int = 0
var loading_overlay: CanvasLayer = null
var script_host_manager: ScriptHostManager = null
# Per-HUD-method time accumulated during one `_apply_snapshot` fan-out, in microseconds. Filled by
# `_hud_invoke` only while `_hud_profiling` is up (i.e. inside the fan-out block), drained by
# `_record_hud_calls`.
var _hud_call_usec: Dictionary = {}
var _hud_profiling: bool = false
var _victory_analytics_signature: String = ""
# Reserved-edge registry (id → {edge, size}), mirrored from `_apply_reservation` so co-edge
# panels can be STACKED (not just summed): the Band panel is offset inboard by the Σ sizes of
# lower-priority reservers on its edge. The map/HUD inset still uses the per-edge SUM (owned by
# MapView/Hud), which is unchanged — this registry only drives the Band panel's leading offset.
var _reservations: Dictionary = {}
# The save channel (list / save / load / delete). Owned here for the same reason `ForecastQuery`
# is: the seam holds no socket, and the pause menu that drives it must not reach the network.
var save_slots: SaveSlots = null
## `Main`'s end of the Workbench's `scenario_request` / `pick_tile` services — the scenario verbs'
## request table and the one-shot map-pick latch (`WorkbenchScenarioHost`).
var scenario_host: WorkbenchScenarioHost = null
## The Load pane's scenario listing, and the `load_scenario` ask a scenario handoff sends
## (`ScenarioListing`). Shared with the pause menu, which lists through it.
var scenario_listing: ScenarioListing = null
# **THE SEAT.** Claimed once, at boot, on the long-lived command connection — the server takes the
# faction every command acts on from the seat that CONNECTION holds, so without a grant nothing the
# player clicks reaches the world (`.claude/rules/client/command-transport.md`). Owned here because
# `Main` is where the command client is built and where a refusal has to be reported.
var seat_claim: SeatClaim = null
# Whether a seat refusal has been put in front of the player. Held so the RECOVERY can be reported
# too: the link re-claims on reconnect, and a standing "orders will not be obeyed" alert that has
# since become false is worse than the alert never appearing.
var _seat_refusal_reported: bool = false
## **HAS THIS SESSION ALREADY BOUNCED BACK TO THE LANDING SCREEN?** One scene change per `Main`, and the
## latch is what makes that literal: `change_scene_to_file` is deferred to the end of the frame, so a
## second refusal arriving in the same frame (the native link re-claims on every reconnect) would ask
## for the swap twice. See `_return_to_landing`.
var _seat_bounce_taken: bool = false
# Where the snapshot stream will be opened, resolved at _ready but DIALLED only once the seat claim
# is answered — the socket's first bytes are the token that grant carries.
var _stream_host: String = ""
var _stream_port: int = 0
# The token the currently open snapshot stream greeted with, so a re-grant carrying a DIFFERENT one
# is recognised as "this socket is now stale" rather than ignored. `NO_SEAT_TOKEN` = no stream open.
var _stream_seat_token: int = SnapshotStream.NO_SEAT_TOKEN
# The slot this run is being LOADED from ("" = this run generates a world instead). Set from the
# GameLaunch handoff in _build_world_request; it is what makes _try_send_world_request send
# `load_game` rather than `new_game`, through the same retry and the same reveal gate.
var _pending_load_slot: String = ""
# The scenario this run is being built from (`GameLaunch.pending_scenario_path`, "" = none) — sent as
# `load_scenario` through the same latch and reveal gate as a load. Once its world REVEALS the run is
# recorded as attached (see `_try_reveal_world`), so a theme reload re-attaches rather than restarting it.
var _pending_scenario_path: String = ""
# **ATTACHED RUN:** a world is already running that this client did not ask for (a scenario loaded
# from a terminal, `GameLaunch.pending_attach_epoch`). No world request of any kind is sent for it;
# `_try_attach_request` asks for a full frame of it instead, once the stream has greeted.
var _attach_world: bool = false
var _attach_asked: bool = false
# The config files whose tuning moved between writing the save and loading it, held from the load's
# reply until the loaded world REVEALS — the notice belongs over the world it is warning about, and
# the reply lands while the loading overlay is still up.
var _pending_config_drift: Array = []
var _drift_notice: ConfigDriftNotice = null

# Pending world-generation command (built from GameLaunch or the dev default) and a sent-once
# latch. Held so it can be retried in _process if the command socket wasn't ready at _ready.
var _new_game_command: Dictionary = {}
var _new_game_sent: bool = false
# **A NON-TRANSPORT REFUSAL OF `load_game` / `load_scenario` IS STANDING.** The server answered, and its
# answer is about THIS slot or file, so re-asking cannot change it. Held separately from
# `_new_game_sent` because phase 2 of `_tick_new_game_retry` clears that latch after
# `NEW_GAME_ANSWER_TIMEOUT` whenever no world has revealed — which a refusal never produces — and would
# otherwise re-send the refused request every timeout. Set by a refusal; the retry tick skips while set.
var _world_request_refused: bool = false
var _new_game_retry_accum: float = 0.0
var _new_game_elapsed: float = 0.0
# Time since the last ACCEPTED new_game with no world to show for it (see _tick_new_game_retry).
var _new_game_answer_accum: float = 0.0
## Seconds since a `resync` was sent with no full snapshot applied yet; negative means none pending.
var _resync_pending_accum: float = -1.0
## How many `resync` asks have gone out since the last full snapshot landed. Reset by the answer, so
## it counts CONSECUTIVE unanswered asks and never the session's total.
var _resync_unanswered_attempts: int = 0
## The client has stopped asking: `RESYNC_UNANSWERED_ATTEMPT_BUDGET` asks went unanswered, which on a
## reachable server means it holds no world for this seat (see `_abandon_resync`). Latched so the
## conclusion is reported once and nothing re-arms the clock; a full frame — the world coming back —
## is the only thing that clears it.
var _resync_abandoned: bool = false

# Dev-default world when Main.tscn is launched directly (no landing screen handoff): so a bare
# `godot res://src/Main.tscn` still generates a playable map now that the server boots idle.
const DEV_DEFAULT_NEW_GAME := {
    "preset_id": "earthlike",
    "width": 80,
    "height": 52,
    # The seed is TEXT the whole way to the socket — see `new_game_line`.
    "seed": "0",
    "profile_id": "late_forager_tribe",
    # No counts: a direct `Main.tscn` launch never saw the New Game screen, so it has no picks to
    # forward and no `<id>=<count>` token is appended. **The server resolves an omitted archetype to
    # its UNATTENDED count** — the archetype's own `default_count` pin in `start_profiles.json`, else
    # 0. That is still a different REQUEST from an explicit `count: 0`, which names the count whatever
    # the profile pins.
    "archetype_counts": [],
}
## How the boot line reports the counts it asked for. The no-counts case keeps a phrase of its own
## because it is a distinct REQUEST from asking for none — it names no count, and the server answers it
## with its unattended roster.
const PEOPLES_MESSAGE_DEFAULT := "no counts sent (the server's unattended roster)"
const PEOPLES_MESSAGE_NONE := "no other peoples"
## One `<id>=<count>` token of the `new_game` line, and the joiner of the boot line's summary.
const ARCHETYPE_TOKEN_FORMAT := "%s=%d"

const STREAM_HOST = "127.0.0.1"
const STREAM_PORT = 41002

# --- Per-turn client profile (TurnProfile.gd) -------------------------------------------------
# Phase labels for the one `[TurnProfile]` line printed per applied snapshot. Flat and dotted, the
# server's `turn.profile` convention: a parent INCLUDES its children, so `apply` contains all of
# these and `display` contains every `display.*` MapView contributes.
const PROFILE_APPLY := "apply"
const PROFILE_DECODE := "decode"
const PROFILE_DECODE_NATIVE := "decode.native"
const PROFILE_DISPLAY := "display"
const PROFILE_DISPLAY_PREFIX := "display."
const PROFILE_HUD := "hud"
const PROFILE_HUD_PREFIX := "hud."
const PROFILE_INSPECTOR := "inspector"
const PROFILE_SELECTION := "selection"
const PROFILE_SCRIPTING := "scripting"
## Annotates `decode` with how many frames the poll converted and how many of those it then threw
## away — `decode=12.10(x3 discarded 2)`.
const DECODE_NOTE_FORMAT := "x%d discarded %d"
## An individual HUD fan-out call is only worth its own `hud.<method>` entry above this. Below it
## a call is noise against a turn measured in tens of milliseconds, and eighteen such entries would
## bury the line; the `hud` aggregate always reports the whole block regardless.
const HUD_CALL_REPORT_MIN_MSEC := 0.5
## The two base chrome layers, named because four other surfaces are placed RELATIVE to them and were
## reasoning about bare literals to do it (`BandCityPanel.LAYER_INDEX`, `EventDockPanel.LAYER_INDEX`,
## `WORKBENCH_LAYER` below, and `OverlayPicker.POPOVER_CANVAS_LAYER`, which has to clear all of them).
const HUD_LAYER = 101
const INSPECTOR_LAYER = 102
# Loading overlay: a CanvasLayer above HUD (101) and Inspector (102), so it fully covers the blank
# map/HUD until the new world reveals.
const LOADING_OVERLAY_LAYER = 150
## The Workbench sits one layer above the Inspector (102) and well under the loading overlay (150):
## the two dev surfaces are never usefully stacked, and whichever was opened last should be the
## readable one. It stays BELOW the event dock (`EventDockPanel.LAYER_INDEX` = 104) for the reason
## that constant gives — the bar must not be drawn under a surface whose reservation is what pulls
## the bar's own edges in, during the frame that reflow lands.
##
## **It ties with `BandCityPanel.LAYER_INDEX` (103), and the tie is resolved by tree order** — the
## `Workbench` node follows `BandCityPanel` in `Main.tscn`, so the Workbench wins. That is the wanted
## side of the tie (the surface being toggled is the one that should be legible mid-reflow), and the
## two never overlap in steady state anyway: the Band panel offsets past the Workbench's reservation.
const WORKBENCH_LAYER = 103
const WORKBENCH_RESERVER := &"workbench"
## Receipt the command log shows for a Workbench-issued command; `%s` is the command's verb. The verb
## alone, because the argument is a JSON patch that would swamp the feed.
const WORKBENCH_COMMAND_MESSAGE := "Workbench: %s sent."
## Label the Workbench's status lines wear on the event dock's System channel.
const WORKBENCH_LOG_LABEL := "Workbench"
const LOADING_OVERLAY_TEXT = "Generating world…"
## Appended to a refused scenario's first reason when the server gave more than one.
const SCENARIO_REFUSAL_MORE_FORMAT := " (+%d more)"
## What the System channel says when a refused or lost seat comes back — the retraction of
## `SeatClaim.REFUSED_HEADLINE`, and the reason that headline is safe to raise on a transient fault.
const SEAT_RECOVERED_MESSAGE = "Your people's seat is held again — orders are being obeyed."
## Why a `resync` went out that the player did not cause: the snapshot socket was replaced because the
## seat came back under a new token, and the new socket has no baseline to apply deltas onto.
const STREAM_REOPEN_RESYNC_MESSAGE := "resync requested (snapshot stream re-opened for a new seat token)"
## **WHAT THE PLAYER IS TOLD WHEN THE WORLD STOPS ARRIVING** — the report `_abandon_resync` makes,
## once. It says the world is GONE rather than that the client is still trying, because after a
## server restart it genuinely is: the process holding it exited, and the fresh one boots idle.
const RESYNC_ABANDONED_HEADLINE := "The server is no longer running this world."
## `%s` is the silence that was measured, in seconds, so the sentence carries its own evidence. The
## second half is the only thing left to do about it, and both places it can be done from are one
## keypress away — the pause menu this raises loads a save, and Abandon returns to the landing screen
## that owns New Game.
const RESYNC_ABANDONED_DETAIL_FORMAT := "Asked for a fresh copy of the world for %s seconds with no answer, so nothing more is coming and the map on screen is the last frame. Load a save or start a new game to play on."
## The retraction, on the same channel — a full frame after we said the world was gone means it is
## back, and a standing alert that has become false is the fault `SEAT_RECOVERED_MESSAGE` exists for.
## The System-channel line for the `resync` an attached run opens with (it asks for the running world's
## full frame in place of a world request).
const ATTACH_RESYNC_MESSAGE := "attaching to the running world"
## Shown when `F` is pressed to turn fog off while the server will not allow it.
const FOG_OFF_REFUSED_MESSAGE := "Fog stays on while other peoples share the world."
const RESYNC_RECOVERED_MESSAGE := "The world is arriving again — the server is streaming this seat."
const LOADING_OVERLAY_FONT_SIZE = 28
const COMMAND_HOST = "127.0.0.1"
const COMMAND_PORT = 41001
# --- THE SHIPMENT MANIFEST'S SPELLING (arc #527, see `format_send_trade_expedition`) --------------
# **THE COMMAND LINE AND THE FEED NOTE SPELL AN AMOUNT DIFFERENTLY, because they are read by
# different readers.** The note is prose for a person and rounds to one decimal; the LINE is an order
# the server checks against a store, and rounding it is a defect — see `cargo_wire_amount`.
#
# One decimal on the note only: `%s` on a GDScript float prints `4.5000001` for a value the picker
# clamped to a stored pile, and the command feed is read by people.
const TRADE_CARGO_NOTE_AMOUNT_FORMAT := "%.1f"
# **THE SIM'S FIXED-POINT PRECISION**, mirroring `core_sim::Scalar::SCALE` / `sim_runtime::
# FIXED_POINT_SCALE` (10^6). It is the finest amount a store can hold, so it is the finest amount a
# manifest may name; `cargo xtask command-guard` drives a fractional pile through the REAL server
# parser, so a drift from the sim's own scale fails there rather than in play.
const SIM_SCALAR_DECIMALS := 6
# **THE OTHER GRID THE AMOUNT HAS TO SURVIVE, and the coarser of the two above ~8 units.** The
# command line is text: the server parses it back with `parse_f32` and only then quantises it to
# `Scalar`, so the value that reaches the store comparison has been through a 32-bit float twice (the
# parse, and the ×10^6 that follows it). `1.1920929e-7` is that float's relative step — `f32::EPSILON`
# — and a 6-decimal amount at 137 units sits ~40 of them apart from its neighbours, so an amount
# floored onto the fixed-point grid ALONE still lands above the pile about 40% of the time.
const WIRE_FLOAT_EPSILON := 1.1920929e-7
# How many of those steps to back off before emitting: one for the parse, one for the multiply, so
# the reconstructed value cannot land above the pile. The cost is the crumb left behind — at 300 food
# it is 0.0002, four orders of magnitude under the tenth of a unit the readouts render.
const WIRE_FLOAT_BACKOFF_STEPS := 2.0
# The feed note's manifest clause — `12.0 food · 4.0 hide`. The ` · ` is the separator this HUD spends
# on separating accounts everywhere else, and the material terms are NEVER merged into a total.
const TRADE_CARGO_TERM_SEPARATOR := " · "
const TRADE_CARGO_FOOD_TERM_FORMAT := "%s food"
# The HAY clause of that same note (issue #590). A term of its own beside the food one and NEVER
# merged with it: `12.0 food · 6.0 hay` is a list of two accounts, and one figure covering both would
# be the retired trade-goods scalar under a new name. The note says "hay" because that is what the
# player calls it; the command line says `fodder`, which is what the sim calls it.
const TRADE_CARGO_FODDER_TERM_FORMAT := "%s hay"
# What the note reads when the manifest is empty. The line is still SENT — whether an empty shipment
# is legal is the server's question and it answers with a reason — so the note has to say what was
# asked for rather than pretend a cargo was named.
const TRADE_CARGO_EMPTY_TERM := "nothing"
# Startup map zoom applied on each world reveal ("zoom level 2" = MapView zoom_factor 2.0, on the
# continuous 1.0=cover-fit … 4.0 scale). Named so it stays tunable.
const STARTUP_ZOOM_FACTOR := 2.0
# new_game retry: the command bridge connects synchronously, so the _ready send almost always
# lands; these bound the belt-and-suspenders retry so a permanent rejection (e.g. a sim_runtime
# that doesn't yet parse the verb) can't spam the command log every frame.
const NEW_GAME_RETRY_INTERVAL = 0.5
const NEW_GAME_RETRY_DEADLINE = 5.0
# How long a SENT new_game may go unanswered (no full snapshot for a newer world) before we send it
# again. The two failure modes are NOT symmetric, and this constant is biased hard toward one of
# them: interrupting a healthy generation costs the player a DIFFERENT world than the one already
# being built (a `seed 0` re-roll) plus a second full worldgen, and it would happen on every large-map
# start on a slow machine; waiting too long merely means a rare dropped first frame self-heals late.
# So this is ~7x the MEASURED worst case rather than a snug fit — `new_game.begin`→`new_game.completed`
# for the largest offered map (Huge, 128x80) is 4.4s in a DEBUG build, which is what the client runs.
const NEW_GAME_ANSWER_TIMEOUT := 30.0
## How long a SENT `resync` may go unanswered before we send it again.
##
## Retried until ANSWERED, not until sent — the same reasoning as NEW_GAME_ANSWER_TIMEOUT: a client
## with no applicable baseline renders a frozen world and cannot recover on its own, while a
## redundant `resync` costs the server one full encode. Much shorter than the new_game timeout
## because nothing has to be generated — the server already holds the world and only re-encodes it.
const RESYNC_ANSWER_TIMEOUT := 2.0
## **HOW MANY UNANSWERED `resync` ASKS BEFORE THE CLIENT STOPS ASKING.**
##
## The retry above used to be unbounded, which is right for a slow answer and wrong for an ABSENT
## one: a developer who restarts the server mid-session leaves the client talking to a process that
## boots idle, and an idle server answers `resync` by logging `resync.no_world` and sending nothing.
## Retrying that cannot help — nothing changes until somebody starts or loads a game — so the ask
## repeated every two seconds forever, writing a System-channel line each time.
##
## **IT IS A COUNT BECAUSE THE ANSWER IS NOT SPELLED ON THE WIRE.** `resync` is a fire-and-forget
## command; the server's `resync.no_world` is a log line on its side and reaches nothing here, so the
## only evidence available to the client is silence. This budget is what turns silence into a
## conclusion, and it is deliberately far past any legitimate delay: the answer is a re-encode of a
## world the server already holds, so the only thing that can hold one up is the command loop being
## busy inside a turn, and 6 x 2s is well past the heaviest single thing that loop does (a full
## worldgen for the largest offered map, ~4.4s in the debug build — see NEW_GAME_ANSWER_TIMEOUT).
const RESYNC_UNANSWERED_ATTEMPT_BUDGET := 6
## The config-drift notice sits above the HUD and the Inspector but BELOW the pause menu: it is a
## thing to read about the world, not a modal that should outrank ESC.
const DRIFT_NOTICE_LAYER := 150

const SNAPSHOT_DELTA_FIELDS := [
    "influencer_updates",
    "population_updates",
    "tile_updates",
    "influencer_removed",
    "population_removed"
]

func _ready() -> void:
    # Force content scale mode to handle high DPI and ultrawide monitors
    get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
    get_window().content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
    
    # Ensure HUD and Inspector render above the map layer
    if hud != null:
        hud.layer = HUD_LAYER
    if inspector != null:
        inspector.layer = INSPECTOR_LAYER

    # Startup view defaults that must be seated BEFORE the first world renders (the rest — zoom +
    # centre-on-band — need the loaded world and are applied at reveal, see _apply_startup_view):
    #   1. Inspector hidden by default (the player re-opens it with `I`). Done here once so it is
    #      never shown even under the loading overlay, and re-hides on a Main reload (restart).
    if inspector != null and inspector.has_method("set_panel_visible"):
        inspector.call("set_panel_visible", false)
    # (Fog of war is NOT seated here — it is server state now. `MapView._fow_enabled` starts on and
    # is corrected by the first snapshot's `fog_enabled`; see _sync_fog_of_war.)
    ClientSettings.changed.connect(_on_client_settings_changed)

    var ext: Resource = load("res://native/shadow_scale_godot.gdextension")
    if ext == null:
        push_warning("ShadowScale Godot extension not found; streaming disabled.")
    snapshot_loader = SnapshotLoader.new()
    # Loading gate: capture the last-revealed world epoch (persisted across Main.tscn reloads by the
    # GameLaunch autoload) as the reveal baseline, show the loading overlay, and hold the blank
    # map/HUD behind it until a FULL snapshot with a higher epoch (the freshly generated world)
    # arrives — so a pre-rebuild frame of the world we are replacing can never be shown. The client
    # ALWAYS streams — there is no mock playback fallback.
    var launch_node: Node = get_node_or_null("/root/GameLaunch")
    if launch_node != null:
        _reveal_baseline_epoch = int(launch_node.get("last_world_epoch"))
    _world_revealed = false
    _show_loading_overlay()
    _stream_host = _determine_stream_host()
    _stream_port = _determine_stream_port()
    print("[Endpoints] stream=%s:%d" % [_stream_host, _stream_port])
    # **THE STREAM IS NOT OPENED HERE.** It cannot be: the socket's first bytes are the seat token,
    # which only exists once the claim below has been ANSWERED, and the server sends nothing to a
    # connection that greets with no token. So the stream is opened from `_on_seat_seated`; see
    # `_open_snapshot_stream`.
    # The client ALWAYS streams; even before the socket exists we hold the loading overlay rather
    # than degrade to a demo playback.
    streaming_mode = true
    set_process(true)
    var command_host: String = _determine_command_host()
    var command_port: int = _determine_command_port()
    var command_proto_port: int = _determine_command_proto_port()
    print("[Endpoints] command=%s:%d (proto=%d)" % [command_host, command_port, command_proto_port])
    command_client = CommandClient.new()
    command_client.set_proto_port(command_proto_port)
    var command_err: Error = command_client.connect_to_host(command_host, command_port)
    if command_err == OK:
        command_client.poll()  # poll to update status
    if command_err != OK:
        push_warning("Godot client: unable to connect to command port (error %d)." % command_err)
    if inspector != null and inspector.has_method("set_command_client"):
        inspector.call("set_command_client", command_client, command_err == OK)
    if inspector != null and inspector.has_method("set_hud_layer"):
        inspector.call("set_hud_layer", hud)
    # **THE SEAT IS CLAIMED BEFORE THE WORLD IS ASKED FOR**, and that order matters in one direction
    # only: `new_game` names no faction, so it is legal from an unseated connection, but every command
    # the player can issue afterwards is not. Claiming first means the grant is in flight before the
    # first band exists rather than after the player has already clicked something. Faction 0 is always
    # in the roster (`FactionRegistry::with_ai_factions`), so a world rebuild — `new_game`, a load —
    # keeps this claim rather than dropping it.
    seat_claim = SeatClaim.new()
    seat_claim.set_sender(Callable(self, "_claim_seat"))
    seat_claim.seated.connect(_on_seat_seated)
    seat_claim.refused.connect(_on_seat_refused)
    seat_claim.request(HudConst.PLAYER_FACTION_ID)
    # The save channel rides the same command client. Built BEFORE the world request, because the
    # world request may itself be a `load_game` that goes out through this seam.
    save_slots = SaveSlots.new()
    save_slots.set_sender(Callable(self, "_send_query"))
    save_slots.op_finished.connect(_on_save_op_finished)
    scenario_listing = ScenarioListing.new()
    scenario_listing.set_sender(Callable(self, "_send_query"))
    scenario_listing.load_finished.connect(_on_scenario_load_finished)
    scenario_host = WorkbenchScenarioHost.new()
    scenario_host.set_sender(Callable(self, "_send_query"))
    # The server now boots idle and only generates a world on `new_game` (or restores one on
    # `load_game`); build that request from the landing-screen handoff (or a dev default) and fire it
    # (retried in _process if not yet sent).
    _build_world_request()
    _try_send_world_request()
    script_host_manager = ScriptHostManager.new()
    add_child(script_host_manager)
    script_host_manager.setup(command_client)
    if inspector != null and inspector.has_method("attach_script_host"):
        inspector.call("attach_script_host", script_host_manager)

    # Wire HUD reference to MapView for embedded minimap (must happen before first snapshot)
    if map_view != null and map_view.has_method("set_hud_reference") and hud != null:
        map_view.call("set_hud_reference", hud)

    # Deliberately apply NO initial snapshot: the map/HUD stay blank behind the loading overlay
    # until the new world's first full snapshot arrives (see the _process reveal gate).
    if hud != null:
        if hud.has_signal("cancel_order_requested") and not hud.is_connected("cancel_order_requested", Callable(self, "_on_hud_cancel_order")):
            hud.connect("cancel_order_requested", Callable(self, "_on_hud_cancel_order"))
        if hud.has_signal("assign_labor_requested") and not hud.is_connected("assign_labor_requested", Callable(self, "_on_hud_assign_labor")):
            hud.connect("assign_labor_requested", Callable(self, "_on_hud_assign_labor"))
        if hud.has_signal("move_band_requested") and not hud.is_connected("move_band_requested", Callable(self, "_on_hud_move_band")):
            hud.connect("move_band_requested", Callable(self, "_on_hud_move_band"))
        if hud.has_signal("send_expedition_requested") and not hud.is_connected("send_expedition_requested", Callable(self, "_on_hud_send_expedition")):
            hud.connect("send_expedition_requested", Callable(self, "_on_hud_send_expedition"))
        if hud.has_signal("send_denial_raid_requested") and not hud.is_connected("send_denial_raid_requested", Callable(self, "_on_hud_send_denial_raid")):
            hud.connect("send_denial_raid_requested", Callable(self, "_on_hud_send_denial_raid"))
        if hud.has_signal("send_trade_expedition_requested") and not hud.is_connected("send_trade_expedition_requested", Callable(self, "_on_hud_send_trade_expedition")):
            hud.connect("send_trade_expedition_requested", Callable(self, "_on_hud_send_trade_expedition"))
        if hud.has_signal("station_expedition_requested") and not hud.is_connected("station_expedition_requested", Callable(self, "_on_hud_station_expedition")):
            hud.connect("station_expedition_requested", Callable(self, "_on_hud_station_expedition"))
        if hud.has_signal("recall_expedition_requested") and not hud.is_connected("recall_expedition_requested", Callable(self, "_on_hud_recall_expedition")):
            hud.connect("recall_expedition_requested", Callable(self, "_on_hud_recall_expedition"))
        if hud.has_signal("split_band_requested") and not hud.is_connected("split_band_requested", Callable(self, "_on_hud_split_band")):
            hud.connect("split_band_requested", Callable(self, "_on_hud_split_band"))
        if hud.has_signal("extend_pen_requested") and not hud.is_connected("extend_pen_requested", Callable(self, "_on_hud_extend_pen")):
            hud.connect("extend_pen_requested", Callable(self, "_on_hud_extend_pen"))
        if hud.has_signal("band_order_requested") and not hud.is_connected("band_order_requested", Callable(self, "_on_hud_band_order")):
            hud.connect("band_order_requested", Callable(self, "_on_hud_band_order"))
        if hud.has_signal("supply_command_requested") and not hud.is_connected("supply_command_requested", Callable(self, "_on_hud_supply_command")):
            hud.connect("supply_command_requested", Callable(self, "_on_hud_supply_command"))
        if hud.has_signal("leader_command_requested") and not hud.is_connected("leader_command_requested", Callable(self, "_on_hud_leader_command")):
            hud.connect("leader_command_requested", Callable(self, "_on_hud_leader_command"))
        if hud.has_signal("upkeep_mode_requested") and not hud.is_connected("upkeep_mode_requested", Callable(self, "_on_hud_upkeep_mode")):
            hud.connect("upkeep_mode_requested", Callable(self, "_on_hud_upkeep_mode"))
        if hud.has_signal("tribe_scout_requested") and not hud.is_connected("tribe_scout_requested", Callable(self, "_on_hud_tribe_scout")):
            hud.connect("tribe_scout_requested", Callable(self, "_on_hud_tribe_scout"))
        if hud.has_signal("tribe_command_requested") and not hud.is_connected("tribe_command_requested", Callable(self, "_on_hud_tribe_command")):
            hud.connect("tribe_command_requested", Callable(self, "_on_hud_tribe_command"))
        if hud.has_signal("hospitality_requested") and not hud.is_connected("hospitality_requested", Callable(self, "_on_hud_hospitality")):
            hud.connect("hospitality_requested", Callable(self, "_on_hud_hospitality"))
        if hud.has_signal("warrior_settings_requested") and not hud.is_connected("warrior_settings_requested", Callable(self, "_on_hud_warrior_settings")):
            hud.connect("warrior_settings_requested", Callable(self, "_on_hud_warrior_settings"))
        if hud.has_signal("battle_order_requested") and not hud.is_connected("battle_order_requested", Callable(self, "_on_hud_battle_order")):
            hud.connect("battle_order_requested", Callable(self, "_on_hud_battle_order"))
        if hud.has_signal("unit_order_requested") and not hud.is_connected("unit_order_requested", Callable(self, "_on_hud_unit_order")):
            hud.connect("unit_order_requested", Callable(self, "_on_hud_unit_order"))
        if hud.has_signal("camp_story_map_changed") and not hud.is_connected("camp_story_map_changed", Callable(self, "_on_hud_camp_story_map_changed")):
            hud.connect("camp_story_map_changed", Callable(self, "_on_hud_camp_story_map_changed"))
        if hud.has_signal("muster_map_changed") and not hud.is_connected("muster_map_changed", Callable(self, "_on_hud_muster_map_changed")):
            hud.connect("muster_map_changed", Callable(self, "_on_hud_muster_map_changed"))
        if hud.has_signal("command_range_changed") and not hud.is_connected("command_range_changed", Callable(self, "_on_hud_command_range_changed")):
            hud.connect("command_range_changed", Callable(self, "_on_hud_command_range_changed"))
        if hud.has_signal("diplomacy_command_requested") and not hud.is_connected("diplomacy_command_requested", Callable(self, "_on_hud_diplomacy_command")):
            hud.connect("diplomacy_command_requested", Callable(self, "_on_hud_diplomacy_command"))
        if hud.has_signal("improvement_requested") and not hud.is_connected("improvement_requested", Callable(self, "_on_hud_improvement")):
            hud.connect("improvement_requested", Callable(self, "_on_hud_improvement"))
        if hud.has_signal("unqueue_requested") and not hud.is_connected("unqueue_requested", Callable(self, "_on_hud_unqueue")):
            hud.connect("unqueue_requested", Callable(self, "_on_hud_unqueue"))
        if hud.has_signal("abandon_requested") and not hud.is_connected("abandon_requested", Callable(self, "_on_hud_abandon")):
            hud.connect("abandon_requested", Callable(self, "_on_hud_abandon"))
        if hud.has_signal("work_priority_requested") and not hud.is_connected("work_priority_requested", Callable(self, "_on_hud_work_priority")):
            hud.connect("work_priority_requested", Callable(self, "_on_hud_work_priority"))
        if hud.has_signal("stop_labor_requested") and not hud.is_connected("stop_labor_requested", Callable(self, "_on_hud_stop_labor")):
            hud.connect("stop_labor_requested", Callable(self, "_on_hud_stop_labor"))
        if hud.has_signal("bench_enqueue_requested") and not hud.is_connected("bench_enqueue_requested", Callable(self, "_on_hud_bench_enqueue")):
            hud.connect("bench_enqueue_requested", Callable(self, "_on_hud_bench_enqueue"))
        if hud.has_signal("bench_order_count_requested") and not hud.is_connected("bench_order_count_requested", Callable(self, "_on_hud_bench_order_count")):
            hud.connect("bench_order_count_requested", Callable(self, "_on_hud_bench_order_count"))
        if hud.has_signal("bench_remove_requested") and not hud.is_connected("bench_remove_requested", Callable(self, "_on_hud_bench_remove")):
            hud.connect("bench_remove_requested", Callable(self, "_on_hud_bench_remove"))
        if hud.has_signal("bench_raise_requested") and not hud.is_connected("bench_raise_requested", Callable(self, "_on_hud_bench_raise")):
            hud.connect("bench_raise_requested", Callable(self, "_on_hud_bench_raise"))
        if hud.has_signal("bench_priority_requested") and not hud.is_connected("bench_priority_requested", Callable(self, "_on_hud_bench_priority")):
            hud.connect("bench_priority_requested", Callable(self, "_on_hud_bench_priority"))
        if hud.has_signal("bench_auto_requested") and not hud.is_connected("bench_auto_requested", Callable(self, "_on_hud_bench_auto")):
            hud.connect("bench_auto_requested", Callable(self, "_on_hud_bench_auto"))
        if hud.has_signal("bench_auto_skip_requested") and not hud.is_connected("bench_auto_skip_requested", Callable(self, "_on_hud_bench_auto_skip")):
            hud.connect("bench_auto_skip_requested", Callable(self, "_on_hud_bench_auto_skip"))
        if hud.has_signal("bench_enqueue_kit_requested") and not hud.is_connected("bench_enqueue_kit_requested", Callable(self, "_on_hud_bench_enqueue_kit")):
            hud.connect("bench_enqueue_kit_requested", Callable(self, "_on_hud_bench_enqueue_kit"))
        if hud.has_signal("bench_remove_kit_requested") and not hud.is_connected("bench_remove_kit_requested", Callable(self, "_on_hud_bench_remove_kit")):
            hud.connect("bench_remove_kit_requested", Callable(self, "_on_hud_bench_remove_kit"))
        if hud.has_signal("bench_raise_kit_requested") and not hud.is_connected("bench_raise_kit_requested", Callable(self, "_on_hud_bench_raise_kit")):
            hud.connect("bench_raise_kit_requested", Callable(self, "_on_hud_bench_raise_kit"))
        if hud.has_signal("bench_kit_count_requested") and not hud.is_connected("bench_kit_count_requested", Callable(self, "_on_hud_bench_kit_count")):
            hud.connect("bench_kit_count_requested", Callable(self, "_on_hud_bench_kit_count"))
        if hud.has_signal("bench_move_requested") and not hud.is_connected("bench_move_requested", Callable(self, "_on_hud_bench_move")):
            hud.connect("bench_move_requested", Callable(self, "_on_hud_bench_move"))
        if hud.has_signal("set_starting_loadout_requested") and not hud.is_connected("set_starting_loadout_requested", Callable(self, "_on_hud_set_starting_loadout")):
            hud.connect("set_starting_loadout_requested", Callable(self, "_on_hud_set_starting_loadout"))
        if hud.has_signal("answer_fork_requested") and not hud.is_connected("answer_fork_requested", Callable(self, "_on_hud_answer_fork")):
            hud.connect("answer_fork_requested", Callable(self, "_on_hud_answer_fork"))
        if hud.has_signal("chief_proposal_requested") and not hud.is_connected("chief_proposal_requested", Callable(self, "_on_hud_chief_proposal")):
            hud.connect("chief_proposal_requested", Callable(self, "_on_hud_chief_proposal"))
        # **THE FORECAST QUERY'S TRANSPORT, injected rather than reached for.** The HUD composes the
        # question out of what it is already rendering; the socket is `Main`'s. `_process` pumps the
        # answers back the other way — a query triggers NO snapshot, so nothing else ever would.
        if hud.has_method("forecast_query"):
            hud.call("forecast_query").set_sender(Callable(self, "_send_query"))
        if hud.has_signal("next_turn_requested") and not hud.is_connected("next_turn_requested", Callable(self, "_on_hud_next_turn")):
            hud.connect("next_turn_requested", Callable(self, "_on_hud_next_turn"))
        if hud.has_signal("roster_occupant_selected") and not hud.is_connected("roster_occupant_selected", Callable(self, "_on_hud_roster_occupant_selected")):
            hud.connect("roster_occupant_selected", Callable(self, "_on_hud_roster_occupant_selected"))
    if inspector != null and inspector.has_method("set_turn_advance_observer"):
        inspector.call("set_turn_advance_observer", Callable(self, "_on_inspector_turn_advanced"))
    if inspector != null and inspector.has_method("attach_map_view"):
        inspector.call("attach_map_view", map_view)
    if map_view != null and inspector != null and map_view.has_signal("hex_selected") and inspector.has_method("focus_tile_from_map"):
        map_view.connect("hex_selected", Callable(inspector, "focus_tile_from_map"))
    if map_view != null:
        if map_view.has_signal("hex_selected"):
            map_view.connect("hex_selected", Callable(self, "_on_map_hex_for_pick"))
        if map_view.has_signal("unit_selected") and not map_view.is_connected("unit_selected", Callable(self, "_on_map_unit_selected")):
            map_view.connect("unit_selected", Callable(self, "_on_map_unit_selected"))
        if map_view.has_signal("herd_selected") and not map_view.is_connected("herd_selected", Callable(self, "_on_map_herd_selected")):
            map_view.connect("herd_selected", Callable(self, "_on_map_herd_selected"))
        if map_view.has_signal("army_selected") and not map_view.is_connected("army_selected", Callable(self, "_on_map_army_selected")):
            map_view.connect("army_selected", Callable(self, "_on_map_army_selected"))
        if map_view.has_signal("battle_selected") and not map_view.is_connected("battle_selected", Callable(self, "_on_map_battle_selected")):
            map_view.connect("battle_selected", Callable(self, "_on_map_battle_selected"))
        if map_view.has_signal("land_selected") and not map_view.is_connected("land_selected", Callable(self, "_on_map_land_selected")):
            map_view.connect("land_selected", Callable(self, "_on_map_land_selected"))
        if map_view.has_signal("selection_cleared") and not map_view.is_connected("selection_cleared", Callable(self, "_on_map_selection_cleared")):
            map_view.connect("selection_cleared", Callable(self, "_on_map_selection_cleared"))
        if map_view.has_signal("tile_selected"):
            if hud != null and hud.has_method("show_tile_selection") and not map_view.is_connected("tile_selected", Callable(self, "_on_map_tile_selected")):
                map_view.connect("tile_selected", Callable(self, "_on_map_tile_selected"))
        # **A CLICK WHILE A COMMAND IS TARGETING IS THE PICK, NOT A SELECTION** (issue #529): MapView
        # emits `targeting_clicked` INSTEAD of selecting, and the HUD commits the armed verb against it.
        if map_view.has_signal("targeting_clicked") and hud != null and hud.has_method("notify_targeting_click"):
            if not map_view.is_connected("targeting_clicked", Callable(hud, "notify_targeting_click")):
                map_view.connect("targeting_clicked", Callable(hud, "notify_targeting_click"))
        if map_view.has_signal("tile_hovered") and hud != null and hud.has_method("show_tooltip"):
            if not map_view.is_connected("tile_hovered", Callable(hud, "show_tooltip")):
                map_view.connect("tile_hovered", Callable(hud, "show_tooltip"))
        # …and the hex under the pointer feeds an armed Deny pick's banner.
        if map_view.has_signal("tile_hovered") and hud != null and hud.has_method("notify_hex_hovered"):
            if not map_view.is_connected("tile_hovered", Callable(hud, "notify_hex_hovered")):
                map_view.connect("tile_hovered", Callable(hud, "notify_hex_hovered"))
        # Targeting mode: HUD publishes the active target request; the map draws
        # the reticle / valid-target glow, and routes Esc/right-click cancels back.
        if hud != null and hud.has_signal("targeting_changed") and map_view.has_method("set_targeting"):
            if not hud.is_connected("targeting_changed", Callable(map_view, "set_targeting")):
                hud.connect("targeting_changed", Callable(map_view, "set_targeting"))
        if hud != null and map_view.has_signal("targeting_cancel_requested") and hud.has_method("cancel_active_targeting"):
            if not map_view.is_connected("targeting_cancel_requested", Callable(hud, "cancel_active_targeting")):
                map_view.connect("targeting_cancel_requested", Callable(hud, "cancel_active_targeting"))
        if hud != null and hud.has_signal("alert_focus_requested") and map_view.has_method("focus_and_select_tile"):
            if not hud.is_connected("alert_focus_requested", Callable(map_view, "focus_and_select_tile")):
                hud.connect("alert_focus_requested", Callable(map_view, "focus_and_select_tile"))
        if hud != null and hud.has_signal("belief_place_show_requested") and map_view.has_method("show_belief_place"):
            if not hud.is_connected("belief_place_show_requested", Callable(map_view, "show_belief_place")):
                hud.connect("belief_place_show_requested", Callable(map_view, "show_belief_place"))
        # Map-zoom rail (bottom-left nav cluster): the ＋/－/⊡ buttons and the live
        # zoom readout all ride the single MapView._apply_zoom path.
        if hud != null and hud.has_signal("map_zoom_step") and map_view.has_method("zoom_step"):
            if not hud.is_connected("map_zoom_step", Callable(map_view, "zoom_step")):
                hud.connect("map_zoom_step", Callable(map_view, "zoom_step"))
        if hud != null and hud.has_signal("map_zoom_fit") and map_view.has_method("fit_to_view"):
            if not hud.is_connected("map_zoom_fit", Callable(map_view, "fit_to_view")):
                hud.connect("map_zoom_fit", Callable(map_view, "fit_to_view"))
        # The Production overlay: the panels are open exactly while the map's active channel brings them.
        # Closing is the HUD asking and the map clearing, so the picker, the strip's X and Esc are one path.
        if hud != null and hud.has_method("note_overlay_channel") and map_view.has_signal("overlay_legend_changed"):
            if not map_view.is_connected("overlay_legend_changed", Callable(self, "_on_overlay_legend_for_production")):
                map_view.connect("overlay_legend_changed", Callable(self, "_on_overlay_legend_for_production"))
        wire_overlay_pick(map_view, hud)
        if hud != null and hud.has_signal("production_close_requested") and map_view.has_method("set_overlay_channel"):
            if not hud.is_connected("production_close_requested", Callable(self, "_on_production_close_requested")):
                hud.connect("production_close_requested", Callable(self, "_on_production_close_requested"))
        if hud != null and hud.has_signal("production_open_requested") and map_view.has_method("set_overlay_channel"):
            if not hud.is_connected("production_open_requested", Callable(self, "_on_production_open_requested")):
                hud.connect("production_open_requested", Callable(self, "_on_production_open_requested"))
        # The "Shared sites" screen's map view: the HUD emits, `Main` relays, `MapView` holds.
        if hud != null and hud.has_signal("places_view_changed") and map_view.has_method("set_places_view"):
            if not hud.is_connected("places_view_changed", Callable(map_view, "set_places_view")):
                hud.connect("places_view_changed", Callable(map_view, "set_places_view"))
        if hud != null and hud.has_signal("place_tile_requested") and map_view.has_method("select_and_reveal_tile"):
            if not hud.is_connected("place_tile_requested", Callable(map_view, "select_and_reveal_tile")):
                hud.connect("place_tile_requested", Callable(map_view, "select_and_reveal_tile"))
        if hud != null and map_view.has_signal("place_pick_requested") and hud.has_method("pick_place_hex"):
            if not map_view.is_connected("place_pick_requested", Callable(hud, "pick_place_hex")):
                map_view.connect("place_pick_requested", Callable(hud, "pick_place_hex"))
        if hud != null and hud.has_signal("production_focus_changed") and map_view.has_method("set_production_focus"):
            if not hud.is_connected("production_focus_changed", Callable(map_view, "set_production_focus")):
                hud.connect("production_focus_changed", Callable(map_view, "set_production_focus"))
        if hud != null and map_view.has_signal("zoom_changed") and hud.has_method("set_zoom_readout"):
            if not map_view.is_connected("zoom_changed", Callable(hud, "set_zoom_readout")):
                map_view.connect("zoom_changed", Callable(hud, "set_zoom_readout"))
            # Seed the readout once from the current factor (no zoom event has fired yet).
            _hud_invoke("set_zoom_readout", [map_view.zoom_factor])
        if hud != null and hud.has_method("set_terrain_label_lookup") and map_view.has_method("terrain_label_at"):
            hud.call("set_terrain_label_lookup", Callable(map_view, "terrain_label_at"))
        # Optimistic pending-labor: HUD publishes the per-band pending map, MapView draws the
        # dashed-amber pending hexes for the selected band.
        if hud != null and hud.has_signal("labor_pending_changed") and map_view.has_method("set_labor_pending"):
            if not hud.is_connected("labor_pending_changed", Callable(map_view, "set_labor_pending")):
                hud.connect("labor_pending_changed", Callable(map_view, "set_labor_pending"))
        # A remembered band's ghost names itself by the Peoples tab's rule (`ConnectionsRoster.subject_label`),
        # which reads the HUD's roster state; hand the map that same instance.
        if hud != null and hud.has_method("band_labor_state") and map_view.has_method("set_label_roster"):
            map_view.set_label_roster(hud.band_labor_state())
        if hud != null and hud.has_signal("faction_knowledge_changed") and map_view.has_method("set_faction_knowledge"):
            if not hud.is_connected("faction_knowledge_changed", Callable(map_view, "set_faction_knowledge")):
                hud.connect("faction_knowledge_changed", Callable(map_view, "set_faction_knowledge"))
    if inspector != null and inspector.has_method("set_streaming_active"):
        inspector.call("set_streaming_active", streaming_mode)
    # The five panel-toggle bindings come from the REGISTRY, not from five literals here — a second
    # copy of the key roster is how a hotkey ends up governed by a class it is not in.
    KeyboardArbiter.ensure_action_bindings(KeyboardArbiter.CLASS_PANEL_TOGGLE)
    _setup_playtest_report()
    if inspector != null and inspector.has_signal("reserved_width_changed") and not inspector.is_connected("reserved_width_changed", Callable(self, "_on_inspector_reserved_width_changed")):
        inspector.connect("reserved_width_changed", Callable(self, "_on_inspector_reserved_width_changed"))
    if inspector != null and inspector.has_method("reserved_width"):
        _apply_reservation(&"inspector", SIDE_LEFT, float(inspector.call("reserved_width")))
    _connect_workbench()
    _connect_band_city_panel()
    _connect_event_dock()
    _connect_pause_menu()

## A player's pick in the overlay picker reaches the HUD even when the channel did not change.
static func wire_overlay_pick(view: Node, hud_layer: Node) -> void:
    if view == null or hud_layer == null:
        return
    if view.has_signal("overlay_channel_picked") and hud_layer.has_method("note_overlay_channel_picked"):
        var picked := Callable(hud_layer, "note_overlay_channel_picked")
        if not view.is_connected("overlay_channel_picked", picked):
            view.connect("overlay_channel_picked", picked)

## **THE SEAT BELONGS TO THE RUN, SO ENDING THE RUN GIVES IT BACK.** The native command link is
## process-global and outlives this scene, so nothing about being freed closes the socket the server
## reads the seat from: without this call the next run claims on a still-seated connection, is refused
## `already_seated`, and — the half that is not in the message — is left unseated, which means the
## snapshot stream it opens is addressed to nobody and it receives no frames at all.
##
## **`_exit_tree`, NOT the Abandon handler**, because every way a run ends frees `Main`: Abandon, the
## pause menu's "Load — discards this run", Options → "Apply now", `_return_to_landing`, and quitting.
## Hooking the one button would leave the other four stranding the seat.
##
## The next run's claim can race the server's reap of this socket and come back `seat_occupied`. That
## is the one refusal the link already retries (`SEAT_CLAIM_ATTEMPTS` × `SEAT_CLAIM_RETRY_BACKOFF`),
## so it needs nothing here.
func _exit_tree() -> void:
    if command_client != null:
        command_client.release_seat()
    MusicPlayer.leave_run()

## The ESC pause overlay ($PauseLayer): hidden until ESC opens it. Resume hides it, Abandon
## returns to the landing screen, Exit quits. New Game is deliberately absent in pause mode —
## Abandon routes back to the landing screen, which owns the New Game flow.
func _connect_pause_menu() -> void:
    _set_pause_menu_open(false)
    if pause_menu == null:
        return
    pause_menu.mode = MenuShell.PAUSE
    if not pause_menu.resume_requested.is_connected(_hide_pause_menu):
        pause_menu.resume_requested.connect(_hide_pause_menu)
    if not pause_menu.abandon_requested.is_connected(_on_pause_abandon):
        pause_menu.abandon_requested.connect(_on_pause_abandon)
    if not pause_menu.exit_requested.is_connected(_on_pause_exit):
        pause_menu.exit_requested.connect(_on_pause_exit)
    if not pause_menu.apply_theme_requested.is_connected(_on_pause_apply_theme):
        pause_menu.apply_theme_requested.connect(_on_pause_apply_theme)
    if not pause_menu.load_requested.is_connected(_on_pause_load):
        pause_menu.load_requested.connect(_on_pause_load)
    if not pause_menu.scenario_load_requested.is_connected(_on_pause_scenario_load):
        pause_menu.scenario_load_requested.connect(_on_pause_scenario_load)
    pause_menu.set_save_slots(save_slots)
    pause_menu.set_scenario_listing(scenario_listing)

func _show_pause_menu() -> void:
    _set_pause_menu_open(true)

func _hide_pause_menu() -> void:
    # **HIDING A `CanvasLayer` DOES NOT RELEASE FOCUS.** `CanvasLayer` is not a `CanvasItem`, so its
    # `visible` never reaches the Controls under it as a visibility change and a focused field keeps
    # the keyboard after the menu is gone. That is the stuck-focus half of `MapView`'s polled-input
    # guard: WASD would stay dead for the rest of the session with nothing on screen to explain it.
    if pause_menu != null and pause_menu.has_method("release_text_focus"):
        pause_menu.call("release_text_focus")
    _set_pause_menu_open(false)

## **THE ONE WRITER OF `pause_layer.visible`**, because the overlay is now an ARBITER INPUT and not
## just a picture: an open modal menu owns the keyboard, so every other consumer has to learn about
## it the instant it opens. `MapView` cannot see `$PauseLayer` — it is `Main`'s node — so the flag is
## pushed, the same coordinator mediation every other cross-node fact here uses. Routing all three
## call sites through one setter is what keeps the push from being forgotten at one of them.
func _set_pause_menu_open(open: bool) -> void:
    if pause_layer != null:
        pause_layer.visible = open
    if map_view != null and map_view.has_method("set_modal_menu_open"):
        map_view.call("set_modal_menu_open", open)

## **WHO OWNS THE KEYBOARD THIS FRAME**, for this node's polled hotkey block. `pause_layer.visible`
## is read live here — the same expression `escape_claimant` is driven with — rather than mirrored,
## because this is the node the overlay belongs to.
func _keyboard_owner() -> String:
    return KeyboardArbiter.owner_for(get_viewport(), pause_layer != null and pause_layer.visible)

## Abandon ENDS the run, so the parameters it was built from stop being anybody's answer: the landing
## screen owns the next world's, and leaving this run's armed would let a later theme apply there
## rebuild a world the player already walked away from.
func _on_pause_abandon() -> void:
    var launch: Node = get_node_or_null("/root/GameLaunch")
    if launch != null:
        launch.set("active_new_game", null)
        launch.set("active_load_slot", "")
        launch.set("active_attach_epoch", GameLaunch.NO_ATTACH_EPOCH)
    get_tree().change_scene_to_file("res://src/ui/LandingScreen.tscn")

func _on_pause_exit() -> void:
    get_tree().quit()

## The Options pane's "Apply now" — install the picked theme and rebuild the scene so it shows. This
## ENDS the run: the reload re-runs `_ready`, which reconnects and sends `new_game`, so the server
## builds a new world rather than handing this one back. That is what the armed button and its caption
## warn about. Nothing quits and nothing is spawned.
func _on_pause_apply_theme() -> void:
    GameLaunch.apply_theme_now()

## **LOADING FROM INSIDE A RUN DISCARDS THAT RUN**, which is what the pause pane's armed
## "Load — discards this run" button says in its own label. It is performed as a SCENE RELOAD with
## the slot armed, not as a `load_game` sent from here: the reload re-runs `_ready`, which puts the
## loading overlay back up, re-captures the reveal baseline and sends the load through the ordinary
## retry-until-answered path (`.claude/rules/core_sim/world-handoff.md`). Sending it in place would
## leave a live HUD rendering the old world while the server built another one.
func _on_pause_load(slot: String) -> void:
    var launch: Node = get_node_or_null("/root/GameLaunch")
    if launch != null:
        launch.set("pending_load_slot", slot)
        launch.set("pending_new_game", null)
        launch.set("pending_scenario_path", "")
    get_tree().reload_current_scene()

## **A SCENARIO LOADED FROM INSIDE A RUN** discards that run exactly as `_on_pause_load` does: arm the
## fourth handoff slot and reload, so `_ready` puts the loading overlay back up and sends
## `load_scenario` through the ordinary retry-until-revealed path.
func _on_pause_scenario_load(path: String, scenario_name: String) -> void:
    var launch: Node = get_node_or_null("/root/GameLaunch")
    if launch != null:
        launch.set("pending_scenario_path", path)
        launch.set("pending_scenario_name", scenario_name)
        launch.set("pending_load_slot", "")
        launch.set("pending_new_game", null)
    get_tree().reload_current_scene()

## **DECIDE WHICH WORLD THIS RUN IS, AND HOW TO ASK FOR IT.** Either a `load_game <slot>` (the
## `GameLaunch.pending_load_slot` handoff) or a `new_game <preset> <w> <h> <seed> <profile>
## [rivals]` built from `pending_new_game`, or the dev default when the scene was launched directly.
##
## Clears whichever handoff it consumed so a later scene reload starts fresh, and records what it
## RESOLVED to — `GameLaunch.active_new_game` / `active_load_slot`. The handoff slots are empty from
## here on, so that record is the only thing that can tell a later reload (a theme apply) which world
## this run was, rather than sending it to the dev default.
func _build_world_request() -> void:
    var params: Dictionary = DEV_DEFAULT_NEW_GAME
    var launch: Node = get_node_or_null("/root/GameLaunch")
    if _consume_attach_handoff(launch):
        return
    # **A PENDING SCENARIO COMES BEFORE A LOAD** (attach > scenario > load > new game): it names the
    # exact world to stand up, from a file, and the two are never armed together.
    if launch != null:
        _pending_scenario_path = String(launch.get("pending_scenario_path"))
        if _pending_scenario_path != "":
            var scenario_name := String(launch.get("pending_scenario_name"))
            launch.set("pending_scenario_path", "")
            launch.set("pending_scenario_name", "")
            launch.set("pending_load_slot", "")
            launch.set("pending_new_game", null)
            launch.set("active_load_slot", "")
            launch.set("active_new_game", null)
            _new_game_command = {
                "line": "",
                "message": "Loading scenario “%s”." % (scenario_name if scenario_name != "" else _pending_scenario_path),
            }
            return
    # **A PENDING LOAD WINS.** The two slots are never armed together, and a load is the more
    # specific request: it names the exact world to stand up, where new_game only names how to
    # generate one. Consume-and-clear, the same contract `pending_new_game` follows.
    if launch != null:
        _pending_load_slot = String(launch.get("pending_load_slot"))
        if _pending_load_slot != "":
            launch.set("pending_load_slot", "")
            launch.set("pending_new_game", null)
            launch.set("active_load_slot", _pending_load_slot)
            launch.set("active_new_game", null)
            _new_game_command = {
                "line": "",
                "message": "Loading “%s”." % _pending_load_slot,
            }
            return
        launch.set("active_load_slot", "")
    if launch != null and launch.get("pending_new_game") is Dictionary:
        params = launch.get("pending_new_game")
        launch.set("pending_new_game", null)
    var preset := String(params.get("preset_id", DEV_DEFAULT_NEW_GAME["preset_id"]))
    var width := maxi(1, int(params.get("width", DEV_DEFAULT_NEW_GAME["width"])))
    var height := maxi(1, int(params.get("height", DEV_DEFAULT_NEW_GAME["height"])))
    # **THE SEED IS TEXT, AND IS NEVER PUT THROUGH AN `int` HERE.** The server parses it as a u64;
    # a GDScript `int` is signed 64-bit, so the top half of the seed range would be accepted and
    # silently changed, generating a world that is not the one asked for. The one validity rule is
    # the shell's own, asked statically, so this boundary and the New Game field cannot disagree; a
    # seed it refuses falls back to `SEED_UNSEEDED` rather than sending a line the server cannot
    # parse and stranding the client on the loading overlay. That path is reachable only from a
    # caller that is not the New Game screen, which gates the press.
    var seed_text := String(params.get("seed", DEV_DEFAULT_NEW_GAME["seed"]))
    if MenuShell.seed_error(seed_text) != "":
        seed_text = MenuShell.SEED_UNSEEDED
    else:
        seed_text = MenuShell.seed_digits(seed_text)
    var profile := String(params.get("profile_id", DEV_DEFAULT_NEW_GAME["profile_id"]))
    # **HOW MANY PEOPLES OF EACH ARCHETYPE, OR NO ANSWER AT ALL.** The counts are the command's OPTIONAL
    # tail, one `<id>=<count>` token per archetype, and omitting one is not the same request as sending
    # 0: an absent id names no count and the server answers it with that archetype's UNATTENDED count,
    # while 0 is a player who chose none whatever the profile pins. So an empty list (the New Game
    # screen never got an answer to offer a choice from, or the scene was launched directly) appends
    # nothing rather than guessing.
    var counts := _sanitized_archetype_counts(params.get("archetype_counts", []))
    _new_game_command = {
        "line": new_game_line(preset, width, height, seed_text, profile, counts),
        "message": "New game: %s (%dx%d) seed %s, %s." % [preset, width, height, seed_text, _peoples_message(counts)],
    }
    # The POST-fallback, post-clamp values, so a re-armed launch asks for exactly the world this run
    # got — including when the fallback is what supplied them.
    if launch != null:
        launch.set("active_new_game", {
            "preset_id": preset,
            "width": width,
            "height": height,
            "seed": seed_text,
            "profile_id": profile,
            "archetype_counts": counts,
        })

## **ATTACH, NOT REQUEST.** True when this run is taking a world that already exists: the landing
## screen armed `GameLaunch.pending_attach_epoch`, or `Main` was entered directly with the launcher's
## `FALCON_ATTACH_WORLD` flag set (which would otherwise send `DEV_DEFAULT_NEW_GAME` over the scenario).
## Arms `_attach_world` and leaves `_new_game_command` EMPTY, which is what keeps `_try_send_world_request`
## and `_tick_new_game_retry` from ever sending `new_game` / `load_game` for it. The reveal gate is
## lowered to just under the attached epoch so the full frame of that world is accepted; a direct entry
## that never saw an epoch keeps the persisted baseline, which a live world's epoch already exceeds.
func _consume_attach_handoff(launch: Node) -> bool:
    if launch == null:
        return false
    var attach_epoch := int(launch.get("pending_attach_epoch"))
    if attach_epoch == GameLaunch.NO_ATTACH_EPOCH and not (launch.get("pending_new_game") is Dictionary) \
            and String(launch.get("pending_load_slot")) == "" \
            and String(launch.get("pending_scenario_path")) == "" \
            and launch.attach_world_env_set():
        # Entered without a handoff while the launcher says a world is running: attach, epoch unknown.
        launch.set("attach_env_spent", true)
        launch.set("active_attach_epoch", GameLaunch.ATTACH_EPOCH_UNKNOWN)
        _attach_world = true
        return true
    if attach_epoch == GameLaunch.ATTACH_EPOCH_UNKNOWN:
        # A theme reload of a direct-entry attach: re-attach, still no epoch to derive a baseline from.
        launch.set("pending_attach_epoch", GameLaunch.NO_ATTACH_EPOCH)
        launch.set("active_new_game", null)
        launch.set("active_load_slot", "")
        launch.set("pending_new_game", null)
        launch.set("pending_load_slot", "")
        _attach_world = true
        return true
    if attach_epoch == GameLaunch.NO_ATTACH_EPOCH:
        # A run the client asks for itself: a stale attach record must not outlive it.
        launch.set("active_attach_epoch", GameLaunch.NO_ATTACH_EPOCH)
        return false
    _attach_world = true
    _reveal_baseline_epoch = attach_epoch - 1
    launch.set("pending_attach_epoch", GameLaunch.NO_ATTACH_EPOCH)
    launch.set("active_attach_epoch", attach_epoch)
    launch.set("active_new_game", null)
    launch.set("active_load_slot", "")
    launch.set("pending_new_game", null)
    launch.set("pending_load_slot", "")
    launch.set("pending_scenario_path", "")
    launch.set("pending_scenario_name", "")
    return true


## Ask for a full frame of the world this run attached to, once the stream has greeted. The server sends
## a newly greeted client nothing until its next broadcast (`world-handoff.md`), so the client's own
## `resync` is the request — the same one `_tick_resync` already retries until a full frame lands.
func _try_attach_request() -> void:
    if not _attach_world or _attach_asked or _world_revealed:
        return
    if not _snapshot_stream_ready():
        return
    _attach_asked = true
    _ask_for_resync(ATTACH_RESYNC_MESSAGE)


## **THE `new_game` LINE, INCLUDING WHETHER IT CARRIES A COUNT AT ALL.** Static and pure, so the one
## rule that decides between "2 rivals" and "none" is reachable from a harness without standing a
## whole client up — `menu_preview` asserts the counts the screen SHOWS are the counts this appends,
## per archetype, and that the seed reaches this line digit for digit.
##
## **`seed_text` IS THE SEED'S DIGITS, substituted with `%s`.** The command is text and the server
## parses it as a u64, so there is no number to round-trip through: a `%d` over a GDScript `int`
## would cap the top half of the u64 range at 9223372036854775807 and ask for a different world than
## the one named. Callers hand digits a `MenuShell.seed_error` accepts.
static func new_game_line(preset: String, width: int, height: int, seed_text: String,
        profile: String, archetype_counts: Array) -> String:
    var line := "new_game %s %d %d %s %s" % [preset, width, height, seed_text, profile]
    for entry in _sanitized_archetype_counts(archetype_counts):
        line += " " + ARCHETYPE_TOKEN_FORMAT % [String(entry["id"]), int(entry["count"])]
    return line

## **THE ENTRIES THAT CAN BECOME A TOKEN.** The line is whitespace-split and each token is split on `=`,
## so an id that is empty or holds either would corrupt its neighbours; a negative count is
## `FactionCapacity.NO_COUNT`, "not offered a choice", which is the absence of a token. Both are
## dropped rather than sent. Order is kept — the server hands roster ids out in catalog order.
static func _sanitized_archetype_counts(raw) -> Array:
    var out: Array = []
    if not (raw is Array):
        return out
    for entry in (raw as Array):
        if not (entry is Dictionary):
            continue
        var id := String((entry as Dictionary).get("id", ""))
        var count := int((entry as Dictionary).get("count", FactionCapacity.NO_COUNT))
        if id.is_empty() or id.contains("=") or id.contains(" ") or count < 0:
            continue
        out.append({"id": id, "count": count})
    return out

## The boot line's words for the counts it sent — "none" and "nothing named" are different requests.
func _peoples_message(counts: Array) -> String:
    if counts.is_empty():
        return PEOPLES_MESSAGE_DEFAULT
    var parts: PackedStringArray = []
    var total := 0
    for entry in counts:
        parts.append(ARCHETYPE_TOKEN_FORMAT % [String(entry["id"]), int(entry["count"])])
        total += int(entry["count"])
    if total == 0:
        return PEOPLES_MESSAGE_NONE
    return ", ".join(parts)

## Send the pending world request. A `new_game` goes through the SAME transport MapPanel uses for
## map_size (inspector.send_runtime_command → command socket); a `load_game` goes through the save
## seam, because it is answered rather than merely accepted. Retried from _process until it lands, so
## a command socket still connecting at _ready doesn't drop the request.
##
## `_new_game_command` is deliberately KEPT after a successful send — `_tick_new_game_retry`'s answer
## timeout re-sends the very same request, and clearing it here would leave nothing to re-send.
func _try_send_world_request() -> void:
    if _new_game_sent or _new_game_command.is_empty():
        return
    # **THE STREAM GOES FIRST.** The world request's answer IS the new world's first full snapshot, and
    # a socket the snapshot server holds as unseated misses it — the race phase 2 below exists to
    # recover from. Since the stream now waits on the seat claim anyway, holding the request until the
    # token has been presented removes the race instead of recovering from it; the retry keeps this
    # from being a deadlock if the claim is slow.
    if not _snapshot_stream_ready():
        return
    if _pending_scenario_path != "":
        # `load_scenario` is answered on the query channel too, through the scenario seam. Same latch:
        # the reveal gate, not the reply, ends the retry.
        if scenario_listing == null or scenario_listing.is_busy():
            return
        if scenario_listing.request_load(_pending_scenario_path):
            _new_game_sent = true
        return
    if _pending_load_slot != "":
        # A load is not a text command: it carries a request id and is ANSWERED on the query channel
        # (`.claude/rules/core_sim/save-game.md`), so it goes out through the save seam. The latch is
        # set on a successful dispatch exactly as it is for `new_game` — the reveal gate, not the
        # reply, is what ends the retry.
        if save_slots == null or save_slots.is_busy():
            return
        if save_slots.request_load(_pending_load_slot):
            _new_game_sent = true
        return
    if inspector == null or not inspector.has_method("send_runtime_command"):
        return
    var result: Variant = inspector.call("send_runtime_command", _new_game_command["line"], _new_game_command["message"])
    if result is bool and result:
        _new_game_sent = true

## Is the snapshot socket up AND greeted — i.e. does the snapshot server hold this connection as
## seated? The world request and its retry both wait on this; see `_try_send_world_request`.
func _snapshot_stream_ready() -> bool:
    return snapshot_loader != null and snapshot_loader.stream_presented_seat_token()

## Retry the new_game request until it is ANSWERED, not merely SENT. Two phases, in order:
##
##   1. NOT YET SENT — retry the send every NEW_GAME_RETRY_INTERVAL and stop after
##      NEW_GAME_RETRY_DEADLINE, so a permanent rejection (e.g. a sim_runtime that doesn't parse the
##      verb) can't spam the command log every frame. Unchanged.
##   2. SENT, STILL NO WORLD — the transport accepted the command but no full snapshot for a newer
##      world ever came back. Accepting is not answering: the rebuild's broadcast can reach the
##      snapshot server's channel BEFORE the accept thread has added our socket to its client list,
##      and that first frame is then dropped with nothing else coming. After NEW_GAME_ANSWER_TIMEOUT
##      we clear the sent latch so the send path re-fires.
##
## Phase 2 repeats INDEFINITELY (each round re-arms phase 1's own bounded burst) because a
## permanently stuck loading screen is unrecoverable for the player, whereas a re-sent new_game just
## builds another fresh world. The reveal gate below is what makes that safe — it holds until a world
## newer than the baseline arrives, so a duplicate world cannot be shown half-applied.
func _tick_new_game_retry(delta: float) -> void:
    if _world_revealed:
        # The request was answered; there is nothing left to chase.
        return
    if _new_game_command.is_empty():
        return
    if _world_request_refused:
        # The refusal stands on the loading overlay; nothing more is sent for it.
        return
    if _new_game_sent:
        _new_game_answer_accum += delta
        if _new_game_answer_accum < NEW_GAME_ANSWER_TIMEOUT:
            return
        _new_game_answer_accum = 0.0
        push_warning("new_game went unanswered for %.0fs (no world arrived); re-sending." % NEW_GAME_ANSWER_TIMEOUT)
        _new_game_sent = false
        _new_game_elapsed = 0.0
        return
    if not _snapshot_stream_ready():
        # Waiting for the stream to greet is not a rejection, so phase 1's bounded burst must not tick
        # down while it waits. The retry clock still runs, so the send goes out on the first tick after
        # the token lands rather than up to NEW_GAME_RETRY_INTERVAL later.
        _new_game_retry_accum += delta
        return
    _new_game_elapsed += delta
    _new_game_retry_accum += delta
    if _new_game_retry_accum < NEW_GAME_RETRY_INTERVAL:
        return
    _new_game_retry_accum = 0.0
    _try_send_world_request()
    if not _new_game_sent and _new_game_elapsed >= NEW_GAME_RETRY_DEADLINE:
        _new_game_sent = true  # stop retrying this burst; likely a permanent rejection

## Build the fullscreen loading overlay (a CanvasLayer above HUD/Inspector) shown from _ready and
## hidden on world reveal. Dark ground + a centered "Generating world…" label, styled on-brand with
## the dark HUD console look (HudStyle palette). Held until the new world's first full snapshot.
func _show_loading_overlay() -> void:
    if loading_overlay != null:
        loading_overlay.visible = true
        return
    loading_overlay = CanvasLayer.new()
    loading_overlay.layer = LOADING_OVERLAY_LAYER
    var ground := ColorRect.new()
    ground.color = HudStyle.GROUND
    ground.set_anchors_preset(Control.PRESET_FULL_RECT)
    loading_overlay.add_child(ground)
    var label := Label.new()
    label.text = LOADING_OVERLAY_TEXT
    label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
    label.set_anchors_preset(Control.PRESET_FULL_RECT)
    label.add_theme_color_override("font_color", HudStyle.SIGNAL)
    label.add_theme_font_size_override("font_size", LOADING_OVERLAY_FONT_SIZE)
    loading_overlay.add_child(label)
    add_child(loading_overlay)

func _hide_loading_overlay() -> void:
    if loading_overlay != null:
        loading_overlay.visible = false

## Re-word the overlay that is already up. Its only caller is a REFUSED load: the overlay is the one
## surface the player is looking at, and "Generating world…" is a lie once the server has said no.
func _set_loading_overlay_text(text: String) -> void:
    if loading_overlay == null:
        return
    for child in loading_overlay.get_children():
        if child is Label:
            (child as Label).text = text
            return


## **THE CONFIG-DRIFT NOTICE, over the world it is about.** Raised once, on the reveal that follows a
## successful load, and only when the drift list is non-empty — empty is the good case and gets no
## interruption. The sim deliberately does not save config, so a save written before a balance change
## plays under this build's tuning; the notice names the files so the player knows which numbers moved
## (`.claude/rules/core_sim/save-game.md`).
func _show_config_drift_notice() -> void:
    if _pending_config_drift.is_empty():
        return
    var rows: Array = _pending_config_drift
    # Consumed here, so a later world reveal in the same process cannot re-raise the previous load's
    # warning.
    _pending_config_drift = []
    var layer := CanvasLayer.new()
    layer.layer = DRIFT_NOTICE_LAYER
    _drift_notice = ConfigDriftNotice.new()
    layer.add_child(_drift_notice)
    add_child(layer)
    _drift_notice.show_drift(rows)
    _drift_notice.dismissed.connect(func():
        _drift_notice = null
        layer.queue_free())

## Push one decoded snapshot (or delta) through the whole client: map render, HUD fan-out,
## Inspector, selection refresh, script host.
##
## THE PER-TURN PROFILE LIVES HERE because this is the only place that sees all of it. The line is
## emitted at the bottom via `TurnProfile.emit()`; every `profile.begin/end` pair below is inert
## unless the flag is on (see `TurnProfile.ENV_FLAG`).
func _apply_snapshot(snapshot: Dictionary) -> void:
    if snapshot.is_empty():
        return
    var profile := TurnProfile.start()
    var t_apply: int = profile.begin(PROFILE_APPLY)
    _record_decode_phase(profile)
    var is_delta := _snapshot_is_delta(snapshot)
    # WORLD BOUNDARY. A full snapshot carrying a new `world_epoch` describes a DIFFERENT world — a
    # `new_game`, or a `map_size` rebuild, which regenerates in place with no scene reload — and every
    # client cache keyed to the old one is now a lie (a fresh world sends `intensification_knowledge:
    # []`, which MERGES to nothing and leaves the previous game's "⚒ Your people know" strip standing).
    # Reset FIRST, then apply: this same snapshot carries the new world's backfill (the command_events
    # ring, the knowledge rows, the herd list), and resetting after the dispatch would wipe it.
    if not is_delta:
        # A full frame is the answer a pending `resync` was waiting for, whoever caused it.
        _resync_pending_accum = -1.0
        _resync_unanswered_attempts = 0
        if _resync_abandoned:
            _resync_abandoned = false
            _note_system_event(RESYNC_RECOVERED_MESSAGE, "", false, HudEventVocab.KIND_SYSTEM)
    if not is_delta and snapshot.has("world_epoch"):
        var snapshot_epoch := int(snapshot["world_epoch"])
        if snapshot_epoch != _world_epoch_applied:
            _reset_per_world_state()
            _world_epoch_applied = snapshot_epoch
    _sync_fog_of_war(snapshot, is_delta)
    # **STAMP EACH SOURCE'S RUNG QUOTES WITH THE CATALOG'S VERBS BEFORE ANYONE READS THEM** (issue #175):
    # a patch's and a herd's `rung_quotes` carry only a `rung_key`, and every reader asks by verb or by
    # trait, so the join against `ladder_rungs` is done once here, in place, on the dicts the map and
    # the HUD both receive. Only on a frame that changed the sources or the catalog; the cached world
    # is republished whole, so an untouched section keeps the stamp it already has.
    var ladder_catalog: Variant = snapshot.get("ladder_rungs", [])
    if ladder_catalog is Array and not (ladder_catalog as Array).is_empty():
        var catalog_changed := SnapshotSections.changed(snapshot, "ladder_rungs")
        for source_section in ["herds", "forage_patches"]:
            if snapshot.has(source_section) and (catalog_changed \
                    or SnapshotSections.changed(snapshot, source_section)):
                RungQuotes.enrich_sources(snapshot[source_section], ladder_catalog as Array)
    var metrics: Dictionary = {}
    var t_display: int = profile.begin(PROFILE_DISPLAY)
    if map_view != null and map_view.has_method("display_snapshot"):
        var metrics_variant: Variant = map_view.call("display_snapshot", snapshot)
        metrics = metrics_variant if metrics_variant is Dictionary else {}
    elif not _warned_missing_map_view_method:
        push_warning("Map view missing display_snapshot(); skipping map render.")
        _warned_missing_map_view_method = true
    profile.end(PROFILE_DISPLAY, t_display)
    # MapView times its own ingest blocks; splice them in behind `display` as `display.*`.
    if map_view != null:
        profile.absorb(map_view.get("last_display_profile"), PROFILE_DISPLAY_PREFIX)
    var t_hud: int = profile.begin(PROFILE_HUD)
    _hud_profiling = profile.enabled
    # Every call below pairs `snapshot.has(key)` with the change manifest, and needs BOTH.
    #
    # `has()` alone stopped being a change signal when the client began rendering from merged delta
    # frames: the decoder patches its cached world and republishes it whole, so every key is now
    # present on every frame and every one of these fired every turn. It is still the right OUTER
    # guard — an absent key means the frame never carried the section at all, and for the ones whose
    # comments call the guard load-bearing (`pending_forks`) absence must keep meaning "unchanged,
    # do not clear". `SnapshotSections.changed` supplies what `has()` no longer can, and answers
    # `true` for any frame with no manifest, so a full snapshot still fans out everything.
    #
    # `populations` and `herds` move on essentially every turn, so `update_band_alerts` (3.5-13 ms)
    # is not expected to skip; the wins are the quiet sections — `intensification_knowledge`,
    # `discovered_sites`, `faction_inventory`, `food_modules`, `sedentarization`.
    _hud_invoke("update_overlay", [snapshot.get("turn", 0), metrics])
    _last_turn = int(snapshot.get("turn", 0))
    if map_view != null and map_view.has_method("set_current_turn"):
        map_view.set_current_turn(int(snapshot.get("turn", 0)))
    if snapshot.has("server_build"):
        _hud_invoke("update_build_info", [String(snapshot["server_build"])])
    if snapshot.has("sedentarization") and SnapshotSections.changed(snapshot, "sedentarization"):
        _hud_invoke("update_sedentarization", [snapshot["sedentarization"]])
    # Mobility (issue #800): like sedentarization, a delta that omits the key means UNCHANGED — the
    # `has` guard is what keeps the held value, since the ingest replaces wholesale when called.
    if snapshot.has("mobility") and SnapshotSections.changed(snapshot, "mobility"):
        _hud_invoke("update_mobility", [snapshot["mobility"]])
    # The player faction's POLICY row (Hospitality, issue #512) — a campaign-section table that moves
    # on a `set_hospitality` command rather than on a turn. Before `populations` below, like the
    # sedentarization it sits beside, so a frame carrying both renders the faction page once current.
    # Every faction's sim-minted NAME — world-visible, per world. Ingested into the one static store
    # the people-name resolver reads (`FactionNames` / `FactionMark.faction_name`), BEFORE the event
    # dock and the faction page render this frame so both name peoples off the fresh table.
    if snapshot.has("faction_names") and SnapshotSections.changed(snapshot, "faction_names"):
        FactionNames.update(snapshot["faction_names"])
    # The lineage world constants (K and the free-breeding head-count): `insert_always` on a delta, and
    # a stated value replaces the held one, so no `changed` gate.
    LineageWorld.update(snapshot)
    if snapshot.has("faction_policies") and SnapshotSections.changed(snapshot, "faction_policies"):
        _hud_invoke("update_faction_policies", [snapshot["faction_policies"]])
    # **`demographics` IS DISPATCHED NOWHERE — the wire field has no client reader at all** since the
    # top bar's `Pop 100 👶34 🛠16 🧓5` line was retired (issue #450). The faction page's PEOPLE bar
    # answers the same question and answers it from the BANDS, apportioned once across the roster, so
    # a second per-faction total would be a second source of truth for the head count. The sim still
    # publishes the section; it joins `accessibleStockpile` as an unread wire table.
    # **THE LADDER'S KNOWLEDGE ROSTER GOES FIRST**, because the progress list below is read AGAINST
    # it: the roster says what there is to learn and where each knowledge sits, and the row beside it
    # says how far this faction has got. A per-world constant, so a delta restates it only on a world
    # rebuild and the `changed` gate skips it every other turn.
    if snapshot.has("ladder_knowledge") and SnapshotSections.changed(snapshot, "ladder_knowledge"):
        _hud_invoke("update_ladder_knowledge", [snapshot["ladder_knowledge"]])
    # …and the SUBJECT AREAS' display order beside it — the same per-world declaration one level up.
    # The roster says which BRANCH teaches a knowledge; this says which HEADING that branch is
    # gathered under, and in what order the headings are drawn. It rides rather than being inferred
    # from the rows, because areas are peers: first-seen order off the roster would reshuffle the
    # whole screen whenever a rung was added.
    if snapshot.has("ladder_areas") and SnapshotSections.changed(snapshot, "ladder_areas"):
        _hud_invoke("update_ladder_areas", [snapshot["ladder_areas"]])
    # …and the whole LADDER CATALOG beside it (issue #175), another per-world constant: every branch's
    # rungs, road and deposit and plant and animal and tile alike. The HUD splits it by source kind
    # into the road ladder sheet's and the working ladder's views, so a rung or a branch added to
    # `intensification_ladder.json` reaches the player with no client edit.
    if snapshot.has("ladder_rungs") and SnapshotSections.changed(snapshot, "ladder_rungs"):
        _hud_invoke("update_ladder_rungs", [snapshot["ladder_rungs"]])
    if snapshot.has("ladder_branches") and SnapshotSections.changed(snapshot, "ladder_branches"):
        _hud_invoke("update_ladder_branches", [snapshot["ladder_branches"]])
    if snapshot.has("intensification_knowledge") and SnapshotSections.changed(snapshot, "intensification_knowledge"):
        _hud_invoke("update_intensification", [snapshot["intensification_knowledge"]])
    # …and what the player's people is learning by CONTACT, read against that same progress row.
    if snapshot.has("contact_lessons") and SnapshotSections.changed(snapshot, "contact_lessons"):
        _hud_invoke("update_contact_lessons", [snapshot["contact_lessons"]])
    if snapshot.has("discovered_sites") and SnapshotSections.changed(snapshot, "discovered_sites"):
        _hud_invoke("update_discoveries", [snapshot["discovered_sites"]])
    # The viewer's own camp battles: a whole-section replace, so presence is the change signal and an
    # empty list means "no battle now".
    if snapshot.has("battles") and SnapshotSections.changed(snapshot, "battles"):
        _hud_invoke("update_battles", [snapshot["battles"]])
        if map_view != null and map_view.has_method("set_battle_rows"):
            map_view.set_battle_rows(snapshot["battles"])
    # The viewer's own order of battle: a whole-section replace like `battles`.
    if snapshot.has("army") and SnapshotSections.changed(snapshot, "army"):
        _hud_invoke("update_army", [snapshot["army"]])
        if map_view != null and map_view.has_method("set_army_units"):
            map_view.set_army_units(snapshot["army"])
    if snapshot.has("army_learning") and SnapshotSections.changed(snapshot, "army_learning"):
        _hud_invoke("update_army_learning", [snapshot["army_learning"]])
    # The armies of other peoples the viewer's people has sighted: the order of battle's pickers and the
    # event dock's Attack buttons both read it.
    if snapshot.has("sighted_armies") and SnapshotSections.changed(snapshot, "sighted_armies"):
        _hud_invoke("update_sighted_armies", [snapshot["sighted_armies"]])
        if map_view != null and map_view.has_method("set_sighted_armies"):
            map_view.set_sighted_armies(snapshot["sighted_armies"])
        var dock_sighted: Variant = snapshot["sighted_armies"]
        if hud != null and hud.has_method("sighted_with_camps") and dock_sighted is Array:
            dock_sighted = hud.call("sighted_with_camps", dock_sighted)
        _event_dock_invoke("set_sighted_armies", [dock_sighted])
    # The viewer's camps an enemy unit holds, awaiting its victory order (a whole-section replace).
    if snapshot.has("occupations") and SnapshotSections.changed(snapshot, "occupations"):
        _hud_invoke("update_occupations", [snapshot["occupations"]])
    # The turns a unit takes between a guard's member bands (a whole-section replace).
    if snapshot.has("station_walks") and SnapshotSections.changed(snapshot, "station_walks"):
        _hud_invoke("update_station_walks", [snapshot["station_walks"]])
    # The turns each own unit needs to reach each army in sight (a whole-section replace; an estimate).
    if snapshot.has("attack_walks") and SnapshotSections.changed(snapshot, "attack_walks"):
        _hud_invoke("update_attack_walks", [snapshot["attack_walks"]])
    # The viewer's muster points and the turns each own unit needs to reach each (whole-section replaces).
    if snapshot.has("muster_points") and SnapshotSections.changed(snapshot, "muster_points"):
        _hud_invoke("update_muster_points", [snapshot["muster_points"]])
    if snapshot.has("muster_walks") and SnapshotSections.changed(snapshot, "muster_walks"):
        _hud_invoke("update_muster_walks", [snapshot["muster_walks"]])
    if snapshot.has("grid"):
        _hud_invoke("set_grid_dimensions", [snapshot["grid"]])
    if snapshot.has("food_modules") and SnapshotSections.changed(snapshot, "food_modules"):
        # Forward MapView's ingested food sites (each stamped with terrain_id) rather than the raw wire
        # array, so the HUD Forage-row glyph resolves the SAME terrain-aware icon the map marker draws
        # (riverine_delta splits fish↔reeds by terrain — see FoodIcons). display_snapshot ran above.
        var food_sites: Variant = map_view.food_sites if map_view != null else snapshot["food_modules"]
        _hud_invoke("update_food_modules", [food_sites])
    # The per-tile TEMPERATURES the map just ingested (issue #614). Forwarded from `MapView` rather
    # than re-read off `snapshot["tiles"]`, the `food_sites` precedent one line above: the map already
    # holds them keyed by `Vector2i`, and a second decode is a second thing that could disagree with
    # the hex the player is looking at. **No new wire field** — this is the `tiles` section the map
    # has always decoded. The orb needs it to say why a band on freezing ground is shrinking, which
    # reaches none of the food or morale decline reasons.
    if map_view != null and snapshot.has("tiles") and SnapshotSections.changed(snapshot, "tiles"):
        _hud_invoke("update_tile_temperatures", [map_view.tile_temperature])
        _hud_invoke("update_tile_beliefs", [map_view.tile_belief])
        _hud_invoke("update_tile_terrain_tags", [map_view.terrain_tags_overlay, map_view.grid_width,
            map_view.tile_river_edges])
        _hud_invoke("update_tile_habitability", [map_view.tile_habitability])
    if snapshot.has("herds") and SnapshotSections.changed(snapshot, "herds"):
        # The HUD needs the live herd positions (herds migrate) to jump the map to a hunted herd
        # from the band panel's Current-actions rows, and to name it. Same array MapView renders.
        _hud_invoke("update_herds", [snapshot["herds"]])
    # The CONTACT TIES (arc #527). Read by the band page's Peoples tab and by the trade
    # sheet's destination picker — a tie is what gates a shipment. Gated like every other
    # whole section: absence means unchanged, so a quiet turn leaves the ties standing.
    if snapshot.has("connections") and SnapshotSections.changed(snapshot, "connections"):
        _hud_invoke("update_connections", [snapshot["connections"]])
        # …and the map, which draws a ghost marker for every tied band it cannot currently see.
        if map_view != null and map_view.has_method("set_connections"):
            map_view.set_connections(snapshot["connections"])
    # EARLY DIPLOMACY (#233): the pending dealings, trade history, goodwill and treaties -- whole-section
    # replaces, viewer-scoped. Gated like every other whole section; `dealings` in particular moves on a
    # command (an AI's answer recapture) and so may arrive on a frame that moves nothing else.
    if snapshot.has("dealings") and SnapshotSections.changed(snapshot, "dealings"):
        _hud_invoke("update_dealings", [snapshot["dealings"]])
    if snapshot.has("warn_off") and SnapshotSections.changed(snapshot, "warn_off"):
        _hud_invoke("update_warn_off", [snapshot["warn_off"]])
        # …and the map, which outlines every hex another people works in that people's colour.
        if map_view != null and map_view.has_method("set_foreign_workings") and snapshot["warn_off"] is Dictionary:
            map_view.set_foreign_workings(Array(snapshot["warn_off"].get("foreign_workings", [])))
    if snapshot.has("trade_history") and SnapshotSections.changed(snapshot, "trade_history"):
        _hud_invoke("update_trade_history", [snapshot["trade_history"]])
    if snapshot.has("goodwill") and SnapshotSections.changed(snapshot, "goodwill"):
        _hud_invoke("update_goodwill", [snapshot["goodwill"]])
    if snapshot.has("treaties") and SnapshotSections.changed(snapshot, "treaties"):
        _hud_invoke("update_treaties", [snapshot["treaties"]])
    if snapshot.has("kits") and SnapshotSections.changed(snapshot, "kits"):
        # The KIT ROSTER + the FIVE job defaults, forwarded as ONE call: the compose sheets' pickers
        # need the list and the "what does the verb take when I name none" answer together, and a
        # roster ingested without its defaults would open every picker on nothing. Gated on `kits`
        # alone — the defaults are scalars riding the same section and change with it. The scout
        # entry arrived with the expanded roster; the Warrior has no kit and so no default. The EXPEDITION entry arrived with the ranging kit, which is
        # what a provisioned party gathers and hunts on (`KitRoster.JOB_EXPEDITION`).
        _hud_invoke("update_kit_roster", [snapshot["kits"],
            snapshot.get("default_hunt_kit_id", ""), snapshot.get("default_forage_kit_id", ""),
            snapshot.get("default_scout_kit_id", ""),
            snapshot.get("default_expedition_kit_id", ""),
            snapshot.get("default_extract_kit_id", "")])
    # The CRAFTING CATALOGUES, forwarded as ONE call for the reason the kit roster is: they are one
    # fact, and a recipe book ingested without its materials renders a rail with no craft tracks and
    # costs in materials the panel cannot name. **Gated on `craft_knowledge`, not on `materials`** —
    # the other three are per-world constants that ride a delta only on a world rebuild, while a craft
    # is LEARNED, so knowledge is the one of the four that moves in play and therefore the one whose
    # arrival must re-render the panel.
    #
    # The other three are passed as `null` when the frame does not carry them, NOT as `[]`: the
    # ingest ignores a non-Array and lets the last value stand, so absence means unchanged — where an
    # empty array would mean "the world has no materials" and blank the rail.
    if snapshot.has("craft_knowledge") and SnapshotSections.changed(snapshot, "craft_knowledge"):
        _hud_invoke("update_crafting_catalogues", [snapshot.get("materials", null),
            snapshot.get("characteristic_bands", null), snapshot.get("recipes", null),
            snapshot["craft_knowledge"]])
    # The turns of run-out at which a good is marked. Published once per world, so a delta carries it only on a change.
    if snapshot.has("stock_warning") and SnapshotSections.changed(snapshot, "stock_warning"):
        _hud_invoke("update_stock_warning", [snapshot["stock_warning"]])
    # THE WHOLE EFFECTIVE EQUIPMENT CONFIG, and the HUD's one consumer of it is the opening-loadout
    # picker's KIT COLUMN — the roster rides this blob and has no typed wire field of its own. The
    # Workbench parses the same string for its Equipment and Kits pages; two readers of one field
    # rather than a second copy of a list the sim already sends.
    if snapshot.has("equipment_config_json") and SnapshotSections.changed(snapshot, "equipment_config_json"):
        _hud_invoke("update_equipment_config", [snapshot["equipment_config_json"]])
    # THE TURN-ONE OUTFITTING WINDOW (issue #629). Gated like every other whole section: absence means
    # unchanged, which on turn two onward is what keeps a shut window shut without a frame re-stating
    # it. The one change that matters — `open` going false on the first turn advance — DOES ride a
    # delta, because the sim whole-diffs the table.
    if snapshot.has("opening_loadout") and SnapshotSections.changed(snapshot, "opening_loadout"):
        _hud_invoke("update_opening_loadout", [snapshot["opening_loadout"]])
    if snapshot.has("forage_patches") and SnapshotSections.changed(snapshot, "forage_patches"):
        # The HUD needs the forage patches to cap each Current-actions Forage row's worker stepper at
        # the patch's max-useful (the same forecast the compose control reads off tile_info). Same
        # array MapView ingests into `forage_patch_lookup`.
        _hud_invoke("update_forage_patches", [snapshot["forage_patches"]])
    # THE ROADS IN THE GROUND (arc #532). The map ingests the same section into `road_network`; the
    # HUD needs it because a road tile is the only source a route knowledge can be STANDING ON, and
    # the knowledge screen's *"is anything using this"* verdict is asked of the faction's own sources.
    if snapshot.has("routes") and SnapshotSections.changed(snapshot, "routes"):
        _hud_invoke("update_road_network", [snapshot["routes"]])
    # THE LIVE WORKINGS ON THE GROUND (arc #583). The map ingests the same section into its own
    # per-tile lookup for the tile card; the HUD needs it because the Work tab's GROUNDWORK section asks
    # a whole-list question — *which workings does this band hold a row on* — which no per-hex index
    # answers.
    # …and the improvements standing on tile-kind ladder branches (issue #175), the deposits' twin.
    if snapshot.has("tile_improvements") and SnapshotSections.changed(snapshot, "tile_improvements"):
        _hud_invoke("update_tile_improvements", [snapshot["tile_improvements"]])
    if snapshot.has("deposits") and SnapshotSections.changed(snapshot, "deposits"):
        _hud_invoke("update_deposits", [snapshot["deposits"]])
    # The Telling (docs/plan_the_telling.md). The `has()` guard is LOAD-BEARING: a delta carries a
    # field only when it CHANGED, so absence means "unchanged", never "cleared" — clearing the
    # cached forks on absence would drop the end-turn gate every quiet turn.
    if snapshot.has("pending_forks") and SnapshotSections.changed(snapshot, "pending_forks"):
        _hud_invoke("update_pending_forks", [snapshot["pending_forks"]])
    if snapshot.has("stance_axes") and SnapshotSections.changed(snapshot, "stance_axes"):
        _hud_invoke("update_stance_axes", [snapshot["stance_axes"]])
    if snapshot.has("voice_medium") and SnapshotSections.changed(snapshot, "voice_medium"):
        _hud_invoke("update_voice_medium", [snapshot["voice_medium"]])
    # The leaders' rows go first: the band alerts and the command events below read them.
    if snapshot.has("leader_statistics") and SnapshotSections.changed(snapshot, "leader_statistics"):
        _hud_invoke("update_leader_statistics", [snapshot["leader_statistics"]])
    if snapshot.has("leaders") and SnapshotSections.changed(snapshot, "leaders"):
        _hud_invoke("update_leaders", [snapshot["leaders"]])
    if snapshot.has("populations") and SnapshotSections.changed(snapshot, "populations"):
        _hud_invoke("update_band_alerts", [snapshot["populations"]])
    # `command_events` is PER-FRAME HISTORY, never reconstructible: a delta carries only the rows
    # appended since the baseline, a full snapshot carries the whole retained ring.
    #
    # **THERE ARE THREE CONSUMERS AND EACH DEFENDS ITSELF DIFFERENTLY; re-ingesting a full ring is
    # harmless only because every one of them does.** The Telling and the event dock ACCUMULATE and
    # de-duplicate — the Telling deliberately NOT reset on a full frame, keeping its own scrolled-off
    # history and de-duping on a signature rather than on `seq`; the dock resets and de-dupes on `seq`.
    # The THIRD is the turn orb's crew-hand-off producer (`AttentionController.ingest_command_events`),
    # which does neither: it is a WINDOW on one turn, so it filters on the event's own `tick` and
    # de-duplicates on `seq` itself. It went in reading every matching row on the array, which turned a
    # resync's twenty-turn ring into twenty turns of hand-offs all dated today.
    if snapshot.has("command_events") and SnapshotSections.changed(snapshot, "command_events"):
        _hud_invoke("ingest_command_events", [snapshot["command_events"]])
    # The dock's four per-frame steps are one seam, because their ORDER is the contract and stating
    # it in one place is what keeps it stated at all — see `apply_event_dock_frame`.
    apply_event_dock_frame(event_dock, snapshot, is_delta)
    if snapshot.has("victory") and SnapshotSections.changed(snapshot, "victory"):
        var victory_variant: Variant = snapshot["victory"]
        if victory_variant is Dictionary:
            _hud_invoke("update_victory_state", [victory_variant])
            _emit_victory_analytics(victory_variant)
    _hud_invoke("refresh_music")
    _hud_profiling = false
    profile.end(PROFILE_HUD, t_hud)
    _record_hud_calls(profile)
    var t_inspector: int = profile.begin(PROFILE_INSPECTOR)
    if inspector != null:
        if is_delta:
            if inspector.has_method("update_delta"):
                inspector.call("update_delta", snapshot)
        else:
            if inspector.has_method("update_snapshot"):
                inspector.call("update_snapshot", snapshot)
        if snapshot.has("capability_flags"):
            if inspector.has_method("update_capability_flags"):
                inspector.call("update_capability_flags", int(snapshot["capability_flags"]))
        if inspector.has_method("set_streaming_active"):
            inspector.call("set_streaming_active", streaming_mode)
    profile.end(PROFILE_INSPECTOR, t_inspector)
    # The Workbench takes both frame kinds through ONE entry point and gates on its own visibility,
    # so a hidden surface costs a cached reference and nothing else.
    if workbench != null:
        workbench.update_snapshot(snapshot, not is_delta)
    var t_selection: int = profile.begin(PROFILE_SELECTION)
    _refresh_hud_selection()
    profile.end(PROFILE_SELECTION, t_selection)
    # RE-PUSH THE BAND CARD'S LATERAL BOUNDS, here at the end of the fan-out that just moved the HUD
    # columns they measure. The other caller is `_apply_reservation`, and the band panel's reservation
    # is fixed per dock edge — so on its own the bound is sampled on dock/collapse/hide/resize and never
    # again, while the live widths move in ordinary play (the top-bar metrics line grows as its numbers
    # gain digits; `L`/`V`/`R` toggle right-dock cards). A stale bound leaves the card drawn over the
    # readouts, which is the exact failure it exists to prevent. `set_lateral_bounds` early-outs on an
    # unchanged pair, so the per-turn cost is two `maxf`s and a compare — no relayout unless it moved.
    _update_band_panel_lateral_bounds()
    _camera_initialized = true
    var t_scripting: int = profile.begin(PROFILE_SCRIPTING)
    if script_host_manager != null and script_host_manager.has_host():
        if is_delta:
            script_host_manager.handle_delta(snapshot)
        else:
            script_host_manager.handle_snapshot(snapshot)
    profile.end(PROFILE_SCRIPTING, t_scripting)
    profile.end(PROFILE_APPLY, t_apply)
    profile.emit()

## Fold the decode cost of the poll that produced this snapshot into `profile`.
##
## Read off `SnapshotLoader`'s `last_poll_*` fields rather than measured here: the decode happens
## in `poll_stream`, one call up the stack, and both `_apply_snapshot` call sites run immediately
## after a poll that returned a frame — so the fields describe THIS batch's arrival.
##
## Those fields describe the whole BATCH, and a poll can return several frames. `consume_poll_profile`
## makes the cost land on the FIRST frame applied and report nothing for the rest, so the numbers
## still sum to one poll's decode rather than being multiplied by the frame count.
func _record_decode_phase(profile: TurnProfile) -> void:
    if snapshot_loader == null:
        return
    if not snapshot_loader.consume_poll_profile():
        return
    var note: String = DECODE_NOTE_FORMAT % [
        snapshot_loader.last_poll_decoded_frames,
        snapshot_loader.last_poll_discarded_frames,
    ]
    profile.record_ms(PROFILE_DECODE, snapshot_loader.last_poll_decode_msec, note)
    profile.record_ms(PROFILE_DECODE_NATIVE, snapshot_loader.last_poll_native_decode_msec)

## Drain `_hud_call_usec` into `profile`, keeping only the calls worth naming
## (`HUD_CALL_REPORT_MIN_MSEC`). Insertion order is call order, so the entries read as the fan-out ran.
func _record_hud_calls(profile: TurnProfile) -> void:
    for method: String in _hud_call_usec:
        var millis: float = float(_hud_call_usec[method]) / TurnProfile.USEC_PER_MSEC
        if millis >= HUD_CALL_REPORT_MIN_MSEC:
            profile.record_ms(PROFILE_HUD_PREFIX + method, millis)
    _hud_call_usec.clear()

## Drop every client-side cache that belongs to ONE world. The coordinator only decides WHEN — each
## surface owns its own reset and is reached through the same silent `has_method` probe the rest of
## Main uses, so a surface without one simply skips (it merges nothing worth clearing).
func _reset_per_world_state() -> void:
    _hud_invoke("reset_world_state")
    # A new world is a new place to carry the fog preference into: send it once more (#1137).
    _fog_sent_state = FOG_SERVER_STATE_UNKNOWN
    # ...and a new world is not known to be shared until its snapshot says so.
    ClientSettings.set_fog_off_allowed(true)
    # The peoples' names belong to ONE world; the new world's full snapshot restates its own table.
    FactionNames.reset()
    WarnSourceNames.reset()
    LineageWorld.reset()
    # The event dock needs no clear here: a world change always arrives on a FULL snapshot, and the
    # `command_events` dispatch below clears it on every one of those (see the note there — a
    # rollback reuses `seq`, so the full-frame clear is a correctness requirement in its own right).
    if map_view != null and map_view.has_method("reset_world_state"):
        map_view.call("reset_world_state")
    if workbench != null:
        workbench.reset_pages()
    # The victory analytics line prints once per DISTINCT value, so a new world whose winner happens
    # to match the old one's would print nothing at all without this.
    _victory_analytics_signature = ""

func _emit_victory_analytics(data: Dictionary) -> void:
    if data.is_empty():
        return
    var winner_variant: Variant = data.get("winner", {})
    if not (winner_variant is Dictionary):
        return
    var winner: Dictionary = winner_variant
    var mode: String = String(winner.get("mode", "")).strip_edges()
    if mode == "":
        return
    var tick: int = int(winner.get("tick", -1))
    var signature := "%s#%d" % [mode, tick]
    if signature == _victory_analytics_signature:
        return
    _victory_analytics_signature = signature
    var label: String = String(winner.get("label", mode)).strip_edges()
    if label == "":
        label = mode
    var faction: int = int(winner.get("faction", -1))
    print("[analytics] victory mode=\"%s\" label=\"%s\" faction=%d tick=%d" % [mode, label, faction, tick])

## After each snapshot re-renders the map, refresh the HUD selection panel with the
## selected occupant's/tile's fresh data so it stays live across turn advances instead
## of going stale until the user reselects the hex. Routes through `reapply_selection`,
## NOT the click handlers, so it never re-consumes pending forage/scout/hunt/follow.
func _refresh_hud_selection() -> void:
    if map_view == null or hud == null or not map_view.has_method("refresh_selection_payload"):
        return
    var payload_variant: Variant = map_view.call("refresh_selection_payload")
    if not (payload_variant is Dictionary):
        return
    var payload: Dictionary = payload_variant
    _hud_invoke("reapply_selection", [String(payload.get("kind", "none")), payload.get("data", {})])

func _on_map_unit_selected(unit: Dictionary) -> void:
    _hud_invoke("show_unit_selection", [unit])

func _on_map_herd_selected(herd: Dictionary) -> void:
    _hud_invoke("show_herd_selection", [herd])

## The select-then-cycle click reached an ARMY stop of the hex: the HUD lights that people's army row.
func _on_map_army_selected(row: Dictionary) -> void:
    _hud_invoke("show_army_selection", [row])

## The select-then-cycle click reached a BATTLE stop of the hex: the HUD opens that battle's results panel.
func _on_map_battle_selected(id: int) -> void:
    _hud_invoke("show_battle_selection", [id])

## The select-then-cycle click reached the LAND stop of an occupied hex. Distinct from
## `selection_cleared` (an empty hex) because the HUD must record it as a DELIBERATE choice —
## otherwise its fresh-hex auto-pick puts the first band straight back.
func _on_map_land_selected() -> void:
    _hud_invoke("show_land_selection")

## Roster-row selection in the HUD Occupants card drives the map selection ring to
## the chosen band/herd (no hex click).
func _on_hud_roster_occupant_selected(kind: String, id: Variant) -> void:
    if map_view != null and map_view.has_method("select_occupant"):
        map_view.call("select_occupant", kind, id)

# ⛔ **RETIRED: `_on_map_herd_quick_hunt`**, the forward for `MapView.herd_quick_hunt_requested` —
# *"Double-click a herd on the map → the HUD assigns the player band's idle workers to hunt it."*
# The shortcut fired on the INSPECT gesture and committed the band's whole idle pool with no
# confirmation and no useful-crew cap; the signal, this forward, its `connect` above and
# `Hud.quick_assign_hunters` were removed together.

func _on_map_selection_cleared() -> void:
    _hud_invoke("clear_selection")

func _on_map_tile_selected(tile_info: Dictionary) -> void:
    _hud_invoke("show_tile_selection", [tile_info])

# ---- Band-addressed command TEXT -----------------------------------------------------------------
#
# THE BAND HANDLE ON THE WIRE IS `band_id`, NEVER `entity`. `PopulationCohortState.bandId` is the
# sim's durable band identity; ECS entity bits are allocation state a rollback renumbers, so a
# command naming one resolved to nothing when replayed. The server's `resolve_starting_unit_entity`
# now accepts `band_id` alone — and BOTH are `u64`, so sending the wrong one compiles, parses and
# transmits perfectly while every band order silently no-ops. `tools/command_guard.gd` exists
# because of that: it drives the real HUD emit path and hands these lines to the real server-side
# parser (`sim_runtime::command_text`), asserting the number that comes back is the snapshot's
# `band_id` and not its `entity`.
#
# The builders below are PURE statics for the same reason `escape_claimant` is — the emitted text is
# a client→server contract that fails at RUNTIME rather than at build time, so it has to be
# assertable without standing up the whole app scene. Each returns `{line, message}`, or an EMPTY
# dictionary meaning "nothing to send" (an unresolvable band, a missing target). Keep them free of
# node state; every grammar below is quoted from `sim_runtime/src/command_text.rs`'s `usage:`
# strings, which are the authority.

## `cancel_order <faction_id> [band_id] [all|work|roles|travel]` — scope is `all` / `work` / `roles` / `travel`
## (the server rejects anything else as a parse error). `work` clears Forage + Hunt only, leaving standing
## roles, parties and an in-progress move alone; the Work zone's bulk action sends that. `travel` cancels the
## band's move order and nothing else; changing the camp's "Move the band away" answer sends that.
static func format_cancel_order(band: Dictionary, scope: String) -> Dictionary:
    var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var faction := int(band.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "cancel_order %d %d %s" % [faction, band_id, scope],
        "message": "Cancel the band's move." if scope == HudCampStoryVocab.CANCEL_SCOPE_TRAVEL \
            else "Clear labor assignments (%s) for band." % scope,
    }

# THE FLOOR'S WIRE SPELLING — two decimals, which is finer than the slider's own `FLOOR_STEP` (5%)
# and therefore round-trips every value the UI can produce. It is deliberately NOT `str(float)`:
# GDScript renders a float with up to 14 significant digits, so a dial value that is not exactly
# representable would put `0.30000000000000004` on the command line.
const FLOOR_COMMAND_DECIMALS := 2

## The optional floor token, formatted for the command line. Absent/garbage falls back to the sim's
## own default rather than to `0` — "take everything" is the one value that must never be reached by
## a missing field.
static func _format_floor(payload: Dictionary) -> String:
    return String.num(SourceForecast.clamp_floor(
        float(payload.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR))), FLOOR_COMMAND_DECIMALS)

## The same floor for the command-feed NOTE, in the player's units: `50%`. The feed says what the
## player chose, not what the wire carries.
static func _floor_percent_text(payload: Dictionary) -> String:
    return "%d%%" % SourceForecast.floor_percent(
        float(payload.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR)))

## `assign_labor <faction_id> <band> forage <x> <y> [floor] [species] <workers>`
##             | `hunt <herd_id> [floor] <workers>` | `scout <workers>` | `warrior <workers>`
##
## **THE OPTIONAL TOKEN IS A NUMBER, NOT A STANCE WORD.** The four harvest stances are deleted from
## the sim and `sim_runtime::command_text` REJECTS them BY NAME
## (`CommandParseError::RetiredStanceToken`), precisely so a stale emitter fails loudly instead of
## being silently reinterpreted as a crop key. The two optional forage tokens are disjoint by
## construction — a floor only ever parses as a float, a species key never does — so the parser
## tells them apart without the client having to pad the line.
## **THE KIT TOKEN — `kit <id>`, NAMED, SPACE-SEPARATED AND ORDER-INDEPENDENT** (the parser's existing
## `name value` style, as in `queue_espionage_mission … owner 1 target 2`). It is lifted out of the
## tail before any positional form is read, so it may sit anywhere after the role and none of the four
## grammars has to make room for it.
##
## **IT IS OMITTED WHEN THE CHOICE EQUALS THE JOB DEFAULT**, which is also what absent means to the
## parser — so a composition that never touched the picker emits the byte-identical line it emitted
## before the picker existed. `""` on either side
## (a sheet composed before a roster landed, a role with no kit axis) likewise emits nothing.
static func _kit_token(payload: Dictionary) -> String:
    var kit_id := String(payload.get("kit_id", "")).strip_edges()
    var default_id := String(payload.get("default_kit_id", "")).strip_edges()
    if kit_id == "" or kit_id == default_id:
        return ""
    return " kit %s" % kit_id

## **MIGRATION MODE — the bare `follow` token, rendered LAST on a hunt line (after `kit <id>`).**
## The band's camp moves with a migratory herd while the row stands. A statement, not a delta: an
## omitted token means off, so every restate of a followed row must carry it. The server refuses it on
## a herd that stays where it is.
const FOLLOW_TOKEN := " follow"
static func _follow_token(payload: Dictionary) -> String:
    return FOLLOW_TOKEN if bool(payload.get("move_with_herd", false)) else ""

## **THE SELECTIVE-GATHER TOKEN — `take:emmer,flax`, a PREFIX rather than a third positional.** The
## forage tail's two optional tokens are already told apart by shape (a floor parses as a float, a
## species key never does) and a third would be indistinguishable from the commit species, so the
## parser lifts this one out of the tail wherever it sits — exactly like `kit`, and for the same
## reason. One token, comma-separated, because a `flora_config.json` species key is snake_case and
## never contains a comma.
##
## **AN EMPTY SELECTION EMITS NOTHING**, which is what *"take the whole basket"* means to the parser —
## so a composition that never touched the chips produces the byte-identical line it produced before
## this axis existed. That is also why the client must send the FULL selection on every commit: an
## omitted token CLEARS the row's selection sim-side rather than leaving it alone.
const TAKE_SELECTION_PREFIX := " take:"
const TAKE_SELECTION_SEPARATOR := ","
static func _take_species_token(payload: Dictionary) -> String:
    var keys := PackedStringArray()
    for key in payload.get("take_species", []):
        var trimmed := String(key).strip_edges()
        if trimmed != "":
            keys.append(trimmed)
    if keys.is_empty():
        return ""
    return TAKE_SELECTION_PREFIX + TAKE_SELECTION_SEPARATOR.join(keys)

static func format_assign_labor(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var kind := String(payload.get("kind", "")).strip_edges().to_lower()
    var workers: int = max(0, int(payload.get("workers", 0)))
    match kind:
        "forage":
            var fx := int(payload.get("x", -1))
            var fy := int(payload.get("y", -1))
            if fx < 0 or fy < 0:
                return {}
            var ffloor := _format_floor(payload)
            # The crop selection (Flora Roster S1) is the SECOND optional token and the worker count
            # is always last: `forage <x> <y> [floor] [species] <workers>`. It can only ride a line
            # that already carries a floor (the floor comes first), which the client always sends; an
            # empty species is simply omitted, and the sim then commits to the tile's dominant legal
            # plant.
            var fspecies := String(payload.get("species", "")).strip_edges().to_lower()
            var forage_line := ""
            if fspecies == "":
                forage_line = "assign_labor %d %d forage %d %d %s %d" % [faction, band_id, fx, fy, ffloor, workers]
            else:
                forage_line = "assign_labor %d %d forage %d %d %s %s %d" % [faction, band_id, fx, fy, ffloor, fspecies, workers]
            # The kit rides the TAIL as a named pair, so it never has to be disambiguated against the
            # two optional positionals above it (a floor parses as a float, a species key never does,
            # and `kit` is neither).
            forage_line += _kit_token(payload)
            # The selective gather rides the tail too, and for the identical reason: it is lifted out
            # before any positional form is read, so it never has to be disambiguated against the
            # floor or the commit species above it.
            forage_line += _take_species_token(payload)
            return {
                "line": forage_line,
                "message": "Assign %d forager%s to (%d, %d), leaving %s standing." % [
                    workers, "" if workers == 1 else "s", fx, fy, _floor_percent_text(payload)],
            }
        "hunt":
            var herd_id := String(payload.get("herd_id", "")).strip_edges()
            if herd_id == "":
                return {}
            # A HUNT-BY-NEED ROW: `hunt <herd> <floor> 0 … follow` states the standing order with no
            # standing hands (the sim musters a crew on the turns the band needs meat), so the count
            # of 0 is NOT an unassign when `follow` rides it.
            var need_row := workers == 0 and bool(payload.get("move_with_herd", false))
            return {
                "line": "assign_labor %d %d hunt %s %s %d%s%s" % [
                    faction, band_id, herd_id, _format_floor(payload), workers,
                    _kit_token(payload), _follow_token(payload)],
                "message": ("Camp follows %s and hunts it when the band needs meat." % herd_id)
                    if need_row else
                    "Assign %d hunter%s to %s, leaving %s standing." % [
                        workers, "" if workers == 1 else "s", herd_id, _floor_percent_text(payload)],
            }
        "extract":
            # **THE TWO DEPOSIT BRANCHES' TAKE ROW** (`docs/plan_extraction.md` §6, arc #583) —
            # `assign_labor <f> <b> extract <x> <y> <material> [floor] <workers> [kit <id>]`, and `0`
            # unassigns.
            #
            # ⛔ **THE MATERIAL RIDES THE `species` TOKEN, AND IT IS NOT OPTIONAL.** That is where
            # the sim's own `"extract"` arm reads it from — it is the one free-form string this
            # command already carries and it means the same kind of thing on a forage row (*which of
            # the things on this ground are you here for*). One tile can hold two workings, so a line
            # with no material names neither of them and the sim refuses it by name; declining to
            # build a line here is the honest answer rather than emitting a refusal.
            #
            # **THE FLOOR RIDES AFTER THE MATERIAL, AND IT IS FORAGE'S OWN TOKEN** (issue #650) —
            # `extract <x> <y> <material> [floor] <workers>`, a validated NUMBER at
            # `FLOOR_COMMAND_DECIMALS`, never `str(float)`. The four retired stance words are rejected
            # BY NAME at parse, so a stale emitter fails loudly rather than being reinterpreted.
            #
            # ⛔ **AND IT IS SENT ONLY WHERE THE SHEET OFFERED A DIAL** (PR #651 review). A finite
            # working has no dial, so the player named no floor — and the FLOOR KEY IS ABSENT from its
            # payload rather than carrying a stand-in. Sending the sheet's default made
            # `handle_assign_labor` see a floor the player chose, so `server::unnamed_deposit_floor` —
            # the fork that answers `STRIP_IT_BARE` on ground at `NEVER_RENEWS` — could never fire on
            # the shipped path, and the row stored a conservation choice nobody made. **Absence is the
            # only thing a builder can honestly say for a question that was never asked**; what it
            # MEANS is the sim's, and it answers differently per branch.
            #
            # **THE KIT RIDES THE TAIL AS A NAMED PAIR** (issue #663), after the worker count, on
            # `_kit_token`'s own omission rule. The grammar lifts `kit <id>` out of the tail before the
            # positional `[floor] <workers>` is read, so it never competes with the optional floor.
            # The deposit sheet mounts a real picker (the working's offered kits beside `none`), so a
            # selection with no token to ride would be a choice this line silently dropped. An ABSENT
            # token means *the working's own derived kit* to the sim, so the payload's
            # `default_kit_id` is the WORKING's own `default_kit_id` (`Hud._emit_assign_labor` passes
            # the deposit row to `KitRoster.default_kit_for`, the hunt's herd-first precedence) — the
            # token is omitted exactly where the sim would derive the same kit — the one its held rung
            # wants — and `none` on a working whose default is a real kit rides the line.
            var ex := int(payload.get("x", -1))
            var ey := int(payload.get("y", -1))
            var material := String(payload.get("species", "")).strip_edges().to_lower()
            if ex < 0 or ey < 0 or material == "":
                return {}
            var extract_head := "assign_labor %d %d extract %d %d %s" % [
                faction, band_id, ex, ey, material]
            var extract_message := "Assign %d worker%s to the %s working at (%d, %d)." % [
                workers, "" if workers == 1 else "s", material, ex, ey]
            if payload.has("floor"):
                extract_head += " " + _format_floor(payload)
                extract_message = \
                    "Assign %d worker%s to the %s working at (%d, %d), leaving %s standing." % [
                        workers, "" if workers == 1 else "s", material, ex, ey,
                        _floor_percent_text(payload)]
            return {
                "line": "%s %d%s" % [extract_head, workers, _kit_token(payload)],
                "message": extract_message,
            }
        "tile":
            # **A TILE-SOURCED IMPROVEMENT'S CREW ROW** (belief's monument, food stores' pit, ...) --
            # `assign_labor <f> <b> tile <branch> <x> <y> <n>`, and the crew line also PLACES the
            # improvement at the branch's root rung. The BRANCH rides the `species` token (the one
            # free-form string this command carries) and is not optional: a line with no branch names
            # no improvement. The sim refuses a `kit` token on it, so none is built; the player's count
            # is what is sent, with no cap invented here.
            var tx := int(payload.get("x", -1))
            var ty := int(payload.get("y", -1))
            var tbranch := String(payload.get("species", "")).strip_edges().to_lower()
            if tx < 0 or ty < 0 or tbranch == "":
                return {}
            return {
                "line": "assign_labor %d %d tile %s %d %d %d" % [
                    faction, band_id, tbranch, tx, ty, workers],
                "message": "Assign %d worker%s to the %s at (%d, %d)." % [
                    workers, "" if workers == 1 else "s", tbranch, tx, ty],
            }
        "band":
            # **A BAND IMPROVEMENT'S CREW** (a drying rack) -- `assign_labor <f> <b> band <branch> <n>`, the
            # tile row's twin with no tile; the BRANCH rides the `species` token and is not optional.
            var bbranch := String(payload.get("species", "")).strip_edges().to_lower()
            if bbranch == "":
                return {}
            return {
                "line": "assign_labor %d %d band %s %d" % [faction, band_id, bbranch, workers],
                "message": "Assign %d worker%s to the %s." % [
                    workers, "" if workers == 1 else "s", bbranch],
            }
        "scout", "warrior", "roadwork":
            # **A BAND-WIDE ROLE CARRIES THE KIT TOKEN TOO, and it is the only optional token these
            # rows take.** They have no tile, no herd, no floor and no species — the sim ignores
            # every one of those on a role target — and `_kit_token` omits an empty selection, so a
            # player who never opened a role card's picker emits the line they always did.
            #
            # **`roadwork` IS THE ONE BAND-WIDE KEEPING POOL LEFT** (`docs/plan_site_crews.md` §0),
            # in exactly the grammar scout and warrior use. It sends no kit: the sim refuses a `kit`
            # token on it by name, a pool being HOW MANY hands and never what they carry.
            #
            # ⛔ **`agriculture`, `husbandry` AND `quarrywork` ARE RETIRED** with the keeping pools they
            # staffed — a site's own crew keeps it — and the sim refuses the three tokens by name, so
            # this builder answers `{}` for them rather than emitting a refusal.
            return {
                "line": "assign_labor %d %d %s %d%s" % [
                    faction, band_id, kind, workers, _kit_token(payload)],
                "message": "Assign %d worker%s to %s." % [workers, "" if workers == 1 else "s", kind],
            }
    return {}

## `move_band <faction_id> <band> <x> <y>`
static func format_move_band(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var x := int(payload.get("x", -1))
    var y := int(payload.get("y", -1))
    if x < 0 or y < 0:
        return {}
    return {
        "line": "move_band %d %d %d %d" % [faction, band_id, x, y],
        "message": "Move band to (%d, %d)." % [x, y],
    }

## `send_expedition <faction_id> <band_id> <party_workers> <x> <y> [kit <id>]`
##
## **THE KIT IS THE ONE OPTIONAL TAIL**, and it is a named pair rather than a sixth positional: the grammar is otherwise CLOSED at five tokens, so a stray positional is an
## `UnexpectedArgument` parse error. It is omitted when the pick equals the `expedition` job's default
## (`_kit_token`), which is what lets the sim resolve its own default and keeps a composition that
## never touched the picker byte-identical to the pre-picker line.
static func format_send_expedition(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var party_workers := int(payload.get("party_workers", 0))
    var x := int(payload.get("x", -1))
    var y := int(payload.get("y", -1))
    if party_workers <= 0 or x < 0 or y < 0:
        return {}
    var line := "send_expedition %d %d %d %d %d" % [faction, band_id, party_workers, x, y]
    # …and the kit LAST, after the positionals: the parser lifts the pair out of the tail before
    # reading them, but a human reading the log should see the positional grammar unbroken.
    line += _kit_token(payload)
    # **A SCOUT THAT FOLLOWS AN ARMY** (`docs/plan_battles.md`, "Camp under attack"): `follow <enemy_unit>` sits after
    # the kit and before the strangers order and the pack. The server refuses it unless that army is in sight.
    var follow_unit := int(payload.get("follow_unit", 0))
    if follow_unit > 0:
        line += " follow %d" % follow_unit
    # **THEN THE STRANGERS ORDER, THEN THE PACK** (early diplomacy) -- the grammar's own order. Keep is
    # the default and is not spelled, so a scout that never touched the sheet's new rows emits the
    # line it always did. A pack closes the grammar: it is the verb's last words.
    var strangers := String(payload.get("strangers", HudDealingsVocab.STRANGERS_KEEP))
    if strangers != HudDealingsVocab.STRANGERS_KEEP:
        line += " strangers %s" % strangers
    var pack_parts := cargo_manifest(Array(payload.get("pack", [])))
    var pack_tail := String(pack_parts["tail"])
    var message := "Send scouting expedition (%d) to (%d, %d)." % [party_workers, x, y]
    if pack_tail != "":
        line += " pack" + pack_tail
        message = "Send scouting expedition (%d) to (%d, %d) carrying %s." % [
            party_workers, x, y, String(pack_parts["note"])]
    return {
        "line": line,
        "message": message,
    }

## `send_denial_raid <faction_id> <band_id> <party_workers> <fauna_id>` (`docs/plan_denial_raid.md`).
##
## **THE GRAMMAR IS CLOSED AT FOUR TOKENS AND A FIFTH IS A HARD PARSE ERROR** — which is the command
## layer saying what the mission says: denial carries no floor and no fill target, so there is no
## optional trailing token to append and none may be invented. That is also why this is a builder of
## its own rather than a branch of the retired hunting-expedition builder, whose optional tails would be
## rejected here.
static func format_send_denial_raid(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var party_workers := int(payload.get("party_workers", 0))
    var fauna_id := String(payload.get("fauna_id", "")).strip_edges()
    if party_workers <= 0 or fauna_id == "":
        return {}
    # The COMMAND addresses the herd by its database key; the FEED NOTE names the species, the
    # retired hunting-expedition builder's rule — `game_deer_07` must never reach a player-facing line.
    var fauna_label := String(payload.get("fauna_label", "")).strip_edges()
    if fauna_label == "":
        fauna_label = fauna_id
    return {
        # **THE ONE THING THE CLOSED GRAMMAR ADMITS, AND IT IS NOT A NUMBER.** A kit is a property of
        # the PARTY, not of the mission, so it is the only order a raid carrying no floor and no fill
        # target still has to give — and it rides as a named pair rather than as the fifth positional
        # the parser refuses.
        "line": "send_denial_raid %d %d %d %s%s" % [faction, band_id, party_workers, fauna_id,
            _kit_token(payload)],
        # The receipt states the whole order, because the whole order is two things: a herd and a
        # party. There is no third clause to quote and none to omit.
        "message": "Send denial raid (%d) against %s." % [party_workers, fauna_label],
    }

## `station_expedition <faction_id> <band_id> <party_workers> <host_band_id>` (issue #774).
##
## A stationed party posts some of a band's people at a band it holds a LIVE tie with. The grammar
## has an optional `kit <id>` tail, which this client never sends: the server defaults the kit, so
## there is nothing for the player to choose. Its own builder because its own command (the
## `format_send_trade_expedition` precedent) — it names a HOST band and nothing else.
static func format_station_expedition(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var host_band_id := int(payload.get("host_band_id", HudConst.NO_BAND_ID))
    var party_workers := int(payload.get("party_workers", 0))
    if band_id == HudConst.NO_BAND_ID or host_band_id == HudConst.NO_BAND_ID or party_workers <= 0:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var host_label := String(payload.get("host_label", "")).strip_edges()
    var message := "Station %d people with a tied band." % party_workers
    if host_label != "":
        message = "Station %d people with %s." % [party_workers, host_label]
    return {
        "line": "station_expedition %d %d %d %d" % [faction, band_id, party_workers, host_band_id],
        "message": message,
    }

## `send_trade_expedition <faction_id> <band_id> <party_workers> <destination_band_id>`
## `[food <amount>] [material <material_id> <amount>]... [kit <id>]` (arc #527, issue #517).
##
## **THE TAIL IS A NAMED, REPEATED MANIFEST, and that is what makes this its own builder.** A
## shipment has no fixed arity — it is a list of lines — and a positional list could not say which of
## two namespaces an id belongs to (`provisions` is a commodity key, `hide` is a material id, and the
## two tables are authored independently). So each row emits `food <amount>` or
## `material <id> <amount>` in the order the player built it, and the parser refuses any other token
## outright rather than dropping it.
##
## **AN EMPTY MANIFEST IS NOT REFUSED HERE.** It parses, and the SERVER answers whether a shipment
## with nothing in it is legal — that question is about the band and its packs. What this refuses is
## a line it cannot address: no band, no destination, or no party.
##
## **EVERY AMOUNT IS FLOORED, NEVER ROUNDED** — `cargo_wire_amount`, and the reason it is a
## correctness rule rather than a formatting one is written there.
static func format_send_trade_expedition(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var destination_band_id := int(payload.get("destination_band_id", HudConst.NO_BAND_ID))
    if destination_band_id == HudConst.NO_BAND_ID:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var party_workers := int(payload.get("party_workers", 0))
    if party_workers <= 0:
        return {}
    var line := "send_trade_expedition %d %d %d %d" % [
        faction, band_id, party_workers, destination_band_id]
    var manifest_parts := cargo_manifest(Array(payload.get("cargo", [])))
    line += String(manifest_parts["tail"])
    # …and the kit LAST, as a named pair, the `format_send_expedition` convention: the parser
    # lifts it out of the tail, but a human reading the log sees the positional grammar unbroken.
    line += _kit_token(payload)
    # **THE SHIPMENT'S MODE IS THE LAST WORD** (`offer` / `gift`, early diplomacy). A gift is the
    # default and is not spelled, so a shipment that never touched the toggle is byte-identical to
    # the line it was before offers existed.
    var offered := String(payload.get("mode", HudDealingsVocab.TRADE_MODE_GIFT)) \
        == HudDealingsVocab.TRADE_MODE_OFFER
    if offered:
        line += " " + HudDealingsVocab.TRADE_MODE_OFFER
    # The COMMAND addresses the destination by its `BandId`; the FEED NOTE names the people. A raw id
    # is a database key and must never reach a player-facing line — the `fauna_label` rule.
    var destination_label := String(payload.get("destination_label", "")).strip_edges()
    if destination_label == "":
        destination_label = str(destination_band_id)
    return {
        "line": line,
        "message": "%s (%d) to %s carrying %s." % [
            "Offer shipment" if offered else "Send shipment",
            party_workers, destination_label, String(manifest_parts["note"])],
    }

## **THE MANIFEST'S TAIL AND ITS FEED CLAUSE, built once for every verb that carries goods**
## (`send_trade_expedition`, `send_expedition`'s `pack`, `answer_dealing`'s return, `propose_trade`'s two
## legs): `{tail, note}` where `tail` is the repeated ` food <a>` / ` fodder <a>` / ` material <id> <a>`
## the parser reads and `note` is the prose clause (`12.0 food · 6.0 hay`).
##
## **THE TAIL IS A NAMED, REPEATED MANIFEST, and that is what makes it its own function.** A shipment
## has no fixed arity — it is a list of lines — and a positional list could not say which of two
## namespaces an id belongs to (`provisions` is a commodity key, `hide` is a material id, and the two
## tables are authored independently). So each row emits `food <amount>` or `material <id> <amount>` in
## the order the player built it, and the parser refuses any other token outright rather than dropping
## it. **EVERY AMOUNT IS FLOORED, NEVER ROUNDED** — `cargo_wire_amount`, and the reason it is a
## correctness rule rather than a formatting one is written there. An empty manifest yields an empty
## tail and the note `nothing`; whether that is legal is the server's question.
static func cargo_manifest(cargo: Array) -> Dictionary:
    var material_tail := ""
    var food_total := 0.0
    # **THE SECOND COMMODITY TOTAL, SUMMED AND FLOORED APART FROM THE FIRST** (issue #590). Hay is
    # its own store at the destination, so `fodder` is its own token; pouring it into `food_total`
    # would ship a herd's winter feed as somebody's dinner and overspend the food larder besides.
    var fodder_total := 0.0
    var material_terms: Array[String] = []
    for row_variant in cargo:
        if not (row_variant is Dictionary):
            continue
        var row: Dictionary = row_variant
        var amount := float(row.get("amount", 0.0))
        if amount <= 0.0:
            continue
        if bool(row.get("is_material", false)):
            var material_id := String(row.get("id", "")).strip_edges()
            if material_id == "":
                continue
            # Each material row is emitted on its own — the server sums the rows of one id itself —
            # so each is floored on its own, and the sum of floors is still inside the pile.
            var material_amount := cargo_wire_amount(amount)
            if material_amount <= 0.0:
                continue
            material_tail += " material %s %s" % [material_id, cargo_wire_text(material_amount)]
            material_terms.append("%s %s" % [
                TRADE_CARGO_NOTE_AMOUNT_FORMAT % material_amount, material_id])
        elif String(row.get("id", "")).strip_edges() == HudConst.CARGO_ITEM_FODDER:
            # The hay rows, summed on their own account for the same reason the food rows are summed
            # on theirs — and **WHICH COMMODITY A ROW IS, IS ITS `id`**: `is_material` only says the
            # id is a material id, so a plain `else` here would have poured every hay press into the
            # food token, silently, against a larder that does not hold it.
            fodder_total += amount
        else:
            # **THE FOOD LINES ARE SUMMED INTO ONE TOKEN, and only the food lines.** `food` names one
            # commodity, so two rows of it are one quantity; two rows of `hide` are two PILES at two
            # ratings and merging them would rebuild the retired trade scalar out of the vector that
            # replaced it. The sheet composes one food row anyway — this is the guard, not a feature.
            food_total += amount
    # …and each commodity TOTAL is floored once, after its own sum: the server compares the whole
    # `food` token against one larder and the whole `fodder` token against another, so flooring the
    # parts would spend either allowance twice. **Two floors, never one over the pair** — the two
    # larders are checked separately and a shared floor would be an amount neither store was asked for.
    food_total = cargo_wire_amount(food_total)
    # The materials first, then food, then hay: the order this line has always had, so a shipment
    # composed before this function was factored out is byte-identical.
    var tail := material_tail
    if food_total > 0.0:
        tail += " food %s" % cargo_wire_text(food_total)
    fodder_total = cargo_wire_amount(fodder_total)
    if fodder_total > 0.0:
        tail += " fodder %s" % cargo_wire_text(fodder_total)
    var note := TRADE_CARGO_TERM_SEPARATOR.join(
        ([TRADE_CARGO_FOOD_TERM_FORMAT % (TRADE_CARGO_NOTE_AMOUNT_FORMAT % food_total)] if food_total > 0.0 else [])
        + ([TRADE_CARGO_FODDER_TERM_FORMAT % (TRADE_CARGO_NOTE_AMOUNT_FORMAT % fodder_total)] if fodder_total > 0.0 else [])
        + material_terms)
    if note == "":
        note = TRADE_CARGO_EMPTY_TERM
    return {"tail": tail, "note": note}

## **A CARGO AMOUNT AS THE COMMAND LINE MAY NAME IT — FLOORED, NEVER ROUNDED** (arc #527, issue #517).
##
## **Rounding is wrong in one direction, and the direction is fatal.** `resolve_shipment` compares
## STRICTLY (`held < amount` refuses) against a `Scalar` store, and the compose sheet's own `+` clamps
## a press to the pile — `BandPanelController._set_cargo_amount`, whose documented one-press path
## therefore leaves the EXACT fractional held amount on the row (`137.456789` food, a `4.56789` hide
## batch). A `%.1f` there emits `137.5`, and the server answers *"the band holds 137.46 provisions,
## not 137.50"*: the one-press path the sheet teaches is refused. The same rounding can push the
## manifest's mass over the cap AFTER this client's own meter said it fit.
##
## So the emitted amount may never exceed the held one, and this floors it onto **both** grids it has
## to survive:
##
## 1. the sim's fixed-point grid (`SIM_SCALAR_DECIMALS`), the finest quantity a store can hold;
## 2. the 32-bit float the command TEXT is parsed back through (`WIRE_FLOAT_EPSILON` ×
##    `WIRE_FLOAT_BACKOFF_STEPS`), which above ~8 units is the coarser of the two — an amount floored
##    onto the fixed-point grid alone still reconstructs ABOVE the pile roughly 40% of the time,
##    because `parse_f32` and the `×10^6` that follows it each round to nearest.
##
## Answers `0.0` for anything that does not survive as a positive amount, which the caller drops:
## a `food 0.000000` token is a command failure with a reason, not an empty shipment.
static func cargo_wire_amount(amount: float) -> float:
    if amount <= 0.0:
        return 0.0
    var scale := pow(10.0, SIM_SCALAR_DECIMALS)
    var floored := floorf(amount * scale) / scale
    var backoff := floored * WIRE_FLOAT_EPSILON * WIRE_FLOAT_BACKOFF_STEPS
    return maxf(floorf((floored - backoff) * scale) / scale, 0.0)

## …and how it is SPELLED — every digit the sim's fixed point can hold, so the floored value survives
## the trip as text. The digit count is the sim's own precision rather than a literal.
static func cargo_wire_text(amount: float) -> String:
    return ("%%.%df" % SIM_SCALAR_DECIMALS) % amount

## `recall_expedition <faction_id> <expedition_band_id>` — a detached party is a band, addressed by
## the same durable id. Non-optional, unlike the `[band_id]` of `scout` / `cancel_order`.
static func format_recall_expedition(payload: Dictionary) -> Dictionary:
    var expedition_band_id := int(payload.get("expedition_band_id", HudConst.NO_BAND_ID))
    if expedition_band_id == HudConst.NO_BAND_ID:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "recall_expedition %d %d" % [faction, expedition_band_id],
        "message": "Recall expedition.",
    }

## `split_band <faction_id> <band_id> <workers>` — a band divides in two where it stands
## (issue #511). Same handle rule as `recall_expedition` above: the band is named by its durable id,
## never by its ECS entity bits. **The grammar is CLOSED at three positional tokens** — the sim's
## parser rejects a fourth outright, the worker count being the only input a split takes.
static func format_split_band(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var workers := int(payload.get("workers", 0))
    if workers <= 0:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "split_band %d %d %d" % [faction, band_id, workers],
        "message": "Form a new band.",
    }

## `extend_pen <faction> <x> <y>` targets the pen's ANCHOR TILE, so it names no band at all — it is
## here for company, not because it carries a band handle.
##
## ⛔ **THE GRAMMAR IS CLOSED AT THREE TOKENS, and a trailing crew is a PARSE ERROR**
## (`docs/plan_standing_upkeep.md` §2.5). It took a required worker count for one slice, back when a
## ring staffed a per-source build allocation. A ring rides the same `animal:pen` rung as the pen it
## widens and is funded exactly like every other build now: this DECLARES it on the pen, and the
## pen's own crew raises it.
static func format_extend_pen(payload: Dictionary) -> Dictionary:
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var x := int(payload.get("x", -1))
    var y := int(payload.get("y", -1))
    if x < 0 or y < 0:
        return {}
    return {
        "line": "extend_pen %d %d %d" % [faction, x, y],
        "message": "Another ring declared on the pen at (%d, %d)." % [x, y],
    }

## **THE BUILD VERBS' COMMAND SHAPE IS READ OFF THE LADDER CATALOG** (issue #175). The verb's
## `ladder_rungs` row names the `source_kind` of the branch it climbs, and the kind decides the shape:
## `herd` names a HERD id (`build tame <f> <herd>`), `patch` names a TILE, `deposit` a tile AND a
## MATERIAL (one hex can hold two workings), and `road` a tile AND the BAND that will keep it; `tile` a bare tile (its crew is its own site crew, so no band token)
## (a road has no work row for its keeper to be read off, so who holds the tile is said out loud — and
## that token is what the sim records as the keeper). A verb the catalog does not carry — a harness
## that staged none, or a verb the sim has not yet published — is shaped by what the payload itself
## carries (`_source_kind_of_payload`), never by a verb list in this file.
##
## Each sets ONLY the improvement, on whichever bands already work the source — which is why the
## compose sheet sends `assign_labor` FIRST: an improvement verb aimed at an unworked source is
## rejected outright.

## The band a road/tile verb names when the payload carries none. A road really has to be somebody's
## job, so this is a REFUSAL rather than a default — see `format_improvement`.
const IMPROVEMENT_NO_BAND := -1

## The material a deposit verb names when the payload carries none. A working's key is the
## `(tile, material)` PAIR, so this is a REFUSAL rather than a default — see `format_improvement`.
const IMPROVEMENT_NO_MATERIAL := ""

## The source kind a payload is shaped as when the catalog has no row for its verb: a herd id says
## `herd`, a material says `deposit`, a band says `road`, and a bare tile is a `patch`.
## The source kind a build verb names: the ladder's own answer for the verb, else read off the payload.
static func improvement_kind(payload: Dictionary, catalog: Array) -> String:
    var kind := HudRouteVocab.source_kind_of_verb(catalog, String(payload.get("improvement", "")).strip_edges().to_lower())
    return kind if kind != "" else _source_kind_of_payload(payload)

static func _source_kind_of_payload(payload: Dictionary) -> String:
    if String(payload.get("herd_id", "")).strip_edges() != "":
        return HudRouteVocab.SOURCE_KIND_HERD
    if String(payload.get("material", IMPROVEMENT_NO_MATERIAL)).strip_edges() != IMPROVEMENT_NO_MATERIAL:
        return HudRouteVocab.SOURCE_KIND_DEPOSIT
    if int(payload.get("band_id", IMPROVEMENT_NO_BAND)) != IMPROVEMENT_NO_BAND:
        return HudRouteVocab.SOURCE_KIND_ROAD
    return HudRouteVocab.SOURCE_KIND_PATCH

## ⛔ **NONE OF THESE VERBS TAKES A WORKER COUNT, and a trailing one is a PARSE ERROR**
## (`docs/plan_standing_upkeep.md` §2.5). Each carried the build's own crew for one slice; they
## DECLARE now - the verb declares a build on the source, and the site's own crew raises it.
static func format_improvement(payload: Dictionary, catalog: Array = []) -> Dictionary:
    var improvement := String(payload.get("improvement", "")).strip_edges().to_lower()
    if improvement == "":
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var kind := improvement_kind(payload, catalog)
    if kind == HudRouteVocab.SOURCE_KIND_HERD:
        var herd_id := String(payload.get("herd_id", "")).strip_edges()
        if herd_id == "":
            return {}
        return {
            "line": "build %s %d %s" % [improvement, faction, herd_id],
            "message": "%s %s — the site's crew will build it." % [
                improvement.capitalize(), herd_id],
        }
    var x := int(payload.get("x", -1))
    var y := int(payload.get("y", -1))
    if x < 0 or y < 0:
        return {}
    if kind == HudRouteVocab.SOURCE_KIND_ROAD:
        # **NO BAND, NO COMMAND.** The token is the keeper, and a road with nobody on the hook is not
        # a road the sim will accept — so an absent band is refused here rather than guessed at, the
        # way an absent herd id is one branch up.
        var band := int(payload.get("band_id", IMPROVEMENT_NO_BAND))
        if band == IMPROVEMENT_NO_BAND:
            return {}
        return {
            "line": "build %s %d %d %d %d" % [improvement, faction, band, x, y],
            "message": "%s (%d, %d) — this band's road now, built by its crew." % [
                improvement.capitalize(), x, y],
        }
    if kind == HudRouteVocab.SOURCE_KIND_DEPOSIT:
        # ⛔ **NO MATERIAL, NO COMMAND.** The token is half the working's identity, so an absent one is
        # refused here rather than dropped — a three-token `fell` does not merely lose the material, it
        # is a shorter line the parser rejects outright, and guessing one would raise the wrong ladder
        # on a hex holding two workings. The way an absent band is refused one branch up, and an
        # absent herd id one branch above that.
        var material := String(payload.get("material", IMPROVEMENT_NO_MATERIAL)).strip_edges()
        if material == IMPROVEMENT_NO_MATERIAL:
            return {}
        return {
            "line": "build %s %d %d %d %s" % [improvement, faction, x, y, material],
            "message": "%s the %s at (%d, %d) — the site's crew will build it." % [
                improvement.capitalize(), material, x, y],
        }
    return {
        "line": "build %s %d %d %d" % [improvement, faction, x, y],
        "message": "%s (%d, %d) — the site's crew will build it." % [
            improvement.capitalize(), x, y],
    }

## **`unqueue <faction> <x> <y>` | `unqueue <faction> <herd_id>` — THE WITHDRAWAL**
## (`docs/plan_standing_upkeep.md` §2.5). It drops the source's declared build on every band of the
## faction working it and leaves the row, its take crew, its kit and the meter exactly as they are.
##
## **IT NAMES A SOURCE, NOT A RUNG, and that is why it is its own builder rather than a branch of
## `format_improvement`.** A band holds at most one entry per source, so there is nothing for a verb
## argument to disambiguate — and the source's two shapes are told apart the way the sim's parser
## tells them apart: **two integer tokens are a TILE, one token is a HERD id**. A herd id wins when it
## is non-empty, which is the only way a caller can state the herd form unambiguously.
##
## **IT IS THE UNDO FOR A DECLARATION, NEVER FOR A BUILD WITH WORK ON IT.** `abandon` is what puts a
## source with a live meter down, and it has its own builder one block up (`format_abandon`) reached
## from the road ladder's own control.
static func format_unqueue(payload: Dictionary) -> Dictionary:
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var site := site_address(payload)
    if site == "":
        return {}
    # A BAND improvement (a drying rack) is addressed by its band and branch: `<band_id> branch=<id>`.
    if site.begins_with(SITE_ADDRESS_BRANCH_PREFIX):
        var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
        if band_id == HudConst.NO_BAND_ID:
            return {}
        site = "%d %s" % [band_id, site]
    return {
        "line": "unqueue %d %s" % [faction, site],
        "message": "Stop the build on %s." % site_label(payload),
    }

## **`abandon <faction> <x> <y>` | `abandon <faction> <herd_id>` — PUT THE HOLDING DOWN.**
##
## ⛔ **IT IS NOT `unqueue`, AND THE PAIR IS THE WHOLE POINT OF HAVING TWO BUILDERS.** `unqueue` drops a
## source's declared build and leaves the row, its crew, its kit and the meter exactly as they are —
## the undo for a declaration. This releases the HOLDING: the band's grip on the source and, for a road,
## its keeping and its declared build together. Once any work is banked it is the only one of the two
## that does anything, which is why a road handed to the wrong band could not be taken back from the UI
## at all while this had no builder.
##
## ⛔ **THE BARE TILE NAMES A PLACE; `road <x> <y>` NAMES THE ROAD ALONE** (`docs/plan_site_crews.md`
## §2.4). `abandon <f> <x> <y>` drops the faction's labor rows on that tile AND the road's keeping,
## while the road form puts down the road and nothing else — which is what both road `✕`s send
## (`road: true` on their payload), so neither states a consequence for the patch beside it.
##
## **The two source shapes are told apart the way `format_unqueue` tells them apart**, which is the way
## the sim's parser does: two integer tokens are a TILE, one token is a HERD id, and a non-empty herd
## id wins.
##
## **`abandon_improvement` IS A DIFFERENT, RETIRED VERB** — see its epitaph further down: it cleared an
## assignment's STORED improvement, which no longer exists, and the server refuses that form outright.
static func format_abandon(payload: Dictionary) -> Dictionary:
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var herd_id := String(payload.get("herd_id", "")).strip_edges()
    if herd_id != "":
        return {
            "line": "abandon %d %s" % [faction, herd_id],
            "message": "Put down what your people hold on %s." % herd_id,
        }
    var x := int(payload.get("x", -1))
    var y := int(payload.get("y", -1))
    if x < 0 or y < 0:
        return {}
    # ⛔ **A ROAD IS `abandon <f> road <x> <y>`** — the bare tile is the PATCH on that hex now.
    if bool(payload.get("road", false)):
        return {
            "line": "abandon %d %s %d %d" % [faction, SITE_ADDRESS_ROAD_TOKEN, x, y],
            "message": "Put down the road your people keep at (%d, %d)." % [x, y],
        }
    return {
        "line": "abandon %d %d %d" % [faction, x, y],
        "message": "Put down what your people hold at (%d, %d)." % [x, y],
    }

## **`abandon_working <faction> <x> <y> <material>` — PUT ONE WORKING DOWN** (issue #650).
##
## ⛔ **ITS OWN BUILDER BECAUSE IT IS ITS OWN VERB, AND `abandon` MUST NOT BE WIDENED INTO IT.**
## `abandon` names a PLACE: `BuildSourceRef::target` resolves a tile pair to a forage source, which
## `LaborTarget::same_source` never pairs with an `Extract` row — so it does not reach a working at
## all — and it drops every band-of-the-faction's holding on the tile, a forage assignment there
## included. Covering a working with an optional trailing material would make an already destructive
## verb quietly more destructive on exactly the hexes that hold two workings.
##
## ⛔ **THE MATERIAL IS HALF THE SUBJECT AND IS REFUSED WHEN ABSENT, exactly as the tile is.** A
## working's key is the `(tile, material)` PAIR because one hex can hold two, so a three-token line
## does not merely under-specify the order — and it is refused HERE rather than left to the parser,
## because a line missing its trailing token is a shorter line another verb's grammar accepts. The
## `IMPROVEMENT_NO_MATERIAL` refusal one builder up, in the one other place this pair is sent.
##
## **THE TAIL IS CLOSED AND THERE IS NO BAND TOKEN.** It rides the three deposit verbs' own parser arm
## (`sim_runtime::command_text`), so the material sits in the same trailing position; and a working's
## keeper is known from its `Extract` row, exactly as a patch's is from its forage row.
static func format_abandon_working(payload: Dictionary) -> Dictionary:
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var x := int(payload.get("x", -1))
    var y := int(payload.get("y", -1))
    if x < 0 or y < 0:
        return {}
    var material := String(payload.get("material", IMPROVEMENT_NO_MATERIAL)).strip_edges()
    if material == IMPROVEMENT_NO_MATERIAL:
        return {}
    return {
        "line": "abandon_working %d %d %d %s" % [faction, x, y, material],
        "message": "Stop holding the %s working at (%d, %d)." % [material, x, y],
    }

## > ### ⛔ RETIRED — `format_build_kit` / `format_upkeep_kit` (`docs/plan_site_crews.md`)
## >
## > `build_kit` named the kit ONE queued build is raised with and `upkeep_kit` a site's keeping kit.
## > Nothing sim-side read either stored kit — a build's and a site's tools follow from the RUNG — so
## > both verbs are retired end to end and the server's parser refuses them. `command_guard` asserts
## > the client builds no line for either.

## **THE SOURCE A QUEUED BUILD OR A WORK ROW NAMES, IN THE SERVER'S ONE GRAMMAR**
## (`docs/plan_site_crews.md` §2.4) — `<herd_id>` for a herd, `road <x> <y>` for a road build,
## `<x> <y> <material>` for a working, and the bare `<x> <y>` for a patch, which is what an
## undecorated tile always means. `""` when the payload names nothing.
##
## ⛔ **A WORKING IS NEVER ADDRESSED AS THE BARE TILE**: that form is the PATCH on the same hex, so a
## reorder, a withdrawal or a mark sent that way would land on somebody else's source. The payload
## carries `material` for a working and `road: true` for a road, and this one function reads both, so
## every verb addressing a site spells it the same way.
##
## `allow_road` is false for `work_priority`, which the server refuses on a road — a road has no crew
## to rank.
static func site_address(payload: Dictionary, allow_road: bool = true) -> String:
    var herd_id := String(payload.get("herd_id", "")).strip_edges()
    if herd_id != "":
        return herd_id
    var x := int(payload.get("x", -1))
    var y := int(payload.get("y", -1))
    # A BAND improvement (a drying rack) names no tile: `branch=<id>`, the band being the command's own.
    var band_branch := String(payload.get("branch", "")).strip_edges().to_lower()
    if (x < 0 or y < 0) and band_branch != "":
        return SITE_ADDRESS_BRANCH_PREFIX + band_branch
    if x < 0 or y < 0:
        return ""
    # A tile-kind improvement's crew row is addressed by its branch, which leads: `<branch> <x> <y>`.
    var branch := String(payload.get("branch", "")).strip_edges().to_lower()
    if branch != "":
        return "%s %d %d" % [branch, x, y]
    if bool(payload.get("road", false)):
        return ("%s %d %d" % [SITE_ADDRESS_ROAD_TOKEN, x, y]) if allow_road else ""
    var material := String(payload.get("material", "")).strip_edges()
    if material != "":
        return "%d %d %s" % [x, y, material]
    return "%d %d" % [x, y]

## The token that leads a road build's address: the ladder's ROAD BRANCH id (`route` in
## `intensification_ladder.json`), which the server resolves against the loaded ladder.
## The token that names a band improvement's branch in a source address (`branch=camp_stores`).
const SITE_ADDRESS_BRANCH_PREFIX := "branch="

const SITE_ADDRESS_ROAD_TOKEN := HudRouteVocab.ROAD_BRANCH

## **THE SAME SITE, AS THE FEED LINE NAMES IT** — `(x, y)` for a patch, `(x, y) <material>` for a
## working, `the road at (x, y)` for a road, the herd id for a herd. The address above is grammar; this
## is what the player reads beside it.
static func site_label(payload: Dictionary) -> String:
    var herd_id := String(payload.get("herd_id", "")).strip_edges()
    if herd_id != "":
        return herd_id
    if int(payload.get("x", -1)) < 0 and String(payload.get("branch", "")).strip_edges() != "":
        return "the %s" % String(payload.get("branch", "")).strip_edges()
    var tile := "(%d, %d)" % [int(payload.get("x", -1)), int(payload.get("y", -1))]
    if bool(payload.get("road", false)):
        return SITE_LABEL_ROAD_FORMAT % tile
    var material := String(payload.get("material", "")).strip_edges()
    return ("%s %s" % [tile, material]) if material != "" else tile

## A road site's feed-line label.
const SITE_LABEL_ROAD_FORMAT := "the road at %s"

## **`work_priority <faction> <band> <x> <y> <level>` | `work_priority <faction> <band> <herd_id>
## <level>` — THE PLAYER'S OWN RANK ON ONE WORKED ROW** (`docs/plan_standing_upkeep.md` §4.9 item 9b),
## emitted by the work inspector's priority picker.
##
## **THE LEVEL IS A WORD ON THE WIRE AND A WORD HERE.** `SourcePriority` numbers Normal 0 because a
## default costs no FlatBuffers bytes, while the band sheds Low, Normal, High — so the ordinal is not
## the order and this builder never sees one. The token it emits is the very string the decoder handed
## the picker, which is why nothing between the button and the socket can re-spell it.
##
## **IT NAMES A BAND, unlike `unqueue`.** The ordering it feeds is a band's: the shedding walk
## partitions that band's own rows and the pen-feed split serves that band's own stores. The
## source-addressed verbs are the ones whose subject is the ground rather than the holding. The two
## source shapes are told apart the way the sim's own parser does it: a non-empty herd id is the herd
## form, else two integer tokens name a tile.
static func format_work_priority(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var level := String(payload.get("level", "")).strip_edges().to_lower()
    if not HudWorkVocab.WORK_PRIORITY_FACES.has(level):
        return {}
    # The FEED reads the level the way the picker's own face spells it, so the echo and the button
    # the player pressed carry one word between them.
    var face := String(HudWorkVocab.WORK_PRIORITY_FACES[level])
    # **NO ROAD FORM** — a road has no crew to rank, and the server refuses it by name.
    var site := site_address(payload, false)
    if site == "":
        return {}
    return {
        "line": "work_priority %d %d %s %s" % [faction, band_id, site, level],
        "message": "%s is now %s priority for this band." % [site_label(payload), face.to_lower()],
    }

## **`stop_labor <faction> <band> <x> <y> | <herd_id> | <x> <y> <material> | <branch> <x> <y> |
## roadwork` — STOP A STAFFED ROW** (#871), emitted by a source sheet's `Stop working here` and the
## work inspector's `Unassign`. A staffed row's count is the sim's now, so a count of zero is a Max of
## "none" and no longer an unassign; this verb is the only way a staffed row ends.
##
## `work_priority`'s band handle and source addressing (`site_address`) with no trailing level, plus the
## lone token `roadwork` for the Roadwork pool (`payload.roadwork`), which is a pool and not a source.
## No road-build form: a road BUILD has no crew row to stop.
static func format_stop_labor(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    if bool(payload.get("roadwork", false)):
        return {
            "line": "stop_labor %d %d roadwork" % [faction, band_id],
            "message": "Stop the road crew.",
        }
    var site := site_address(payload, false)
    if site == "":
        return {}
    return {
        "line": "stop_labor %d %d %s" % [faction, band_id, site],
        "message": "Stop working %s." % site_label(payload),
    }

## **`bench_enqueue <faction_id> <band_id> recipe <recipe_id> count <n>`** — add an ORDER to the back
## of a band's bench queue (`docs/plan_crafting_and_materials.md` §7 → "The queue"). Onto an empty
## bench it is the job at once.
##
## **EVERY ORDER HAS A COUNT**, so `count` is always sent and never below one: the ledger's Make adds
## one, a suggestion's Queue adds its whole shortfall. **No `workers` token is ever
## sent**: the sim staffs every order each turn, and a client-chosen crew would be a second answer.
##
## It takes `<faction_id> <band_id>` first, like `assign_labor`, and names the band by its DURABLE
## `band_id` — never its ECS entity bits, which a rollback renumbers.
static func format_bench_enqueue(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var recipe_id := String(payload.get("recipe_id", "")).strip_edges()
    var count := int(payload.get("count", 0))
    if recipe_id == "" or count < 1:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "bench_enqueue %d %d recipe %s count %d" % [faction, band_id, recipe_id, count],
        "message": "Queued %d × %s on the bench." % [count, recipe_id],
    }

## **`bench_order_count <faction_id> <band_id> order <i> count <n>`** — change how many one queued
## order asks for. `order` is the order's place in the published `bench.orders`, `0` the head. The
## server refuses `0` and anything at or below what the order has already `made` (that would finish
## it — removing it is `bench_remove`), so this builds no line for a count below one and the queue
## row's `−` is dead at `made + 1`.
static func format_bench_order_count(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var order := int(payload.get("order", -1))
    var count := int(payload.get("count", 0))
    if band_id == HudConst.NO_BAND_ID or order < 0 or count < 1:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "bench_order_count %d %d order %d count %d" % [faction, band_id, order, count],
        "message": "The bench order is now for %d." % count,
    }

## **`bench_remove <faction_id> <band_id> order <i>`** — take one order off the bench's queue. Order
## The bench well's ✕ sends the WORKED order's index — the retired `clear_bench`'s job. **A drawn
## pile is LOST** — a band's store has no representation for a half-worked pile — which is why the
## control that emits this states the pile in its tooltip rather than being guarded by a dialog.
static func format_bench_remove(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var order := int(payload.get("order", -1))
    if band_id == HudConst.NO_BAND_ID or order < 0:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "bench_remove %d %d order %d" % [faction, band_id, order],
        "message": "Took an order off the bench.",
    }

## **`bench_raise <faction_id> <band_id> order <i>`** — move one order up a place. The server accepts
## index `0` (across priorities), so only an unset index builds no line. Raising an order
## over the worked order when it has drawn PAUSES it with its pile and progress intact.
static func format_bench_raise(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var order := int(payload.get("order", -1))
    if band_id == HudConst.NO_BAND_ID or order < 0:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "bench_raise %d %d order %d" % [faction, band_id, order],
        "message": "Moved a bench order up.",
    }

## **`set_starting_loadout <faction_id> <band_id> [kit <kit_id> <n>]... [material <material_id>
## <n>]...`** — compose ONE BAND's outfitting window, the ONE source of a campaign's starting gear
## and material.
##
## **THE BAND IS POSITIONAL AND REQUIRED**, `bench_enqueue`'s shape: every band gets a window of its own
## — the spawned band's grant, and a take on the home band for every splinter a split makes — so
## there is no "the faction's band" to default to. It is the durable `band_id`, never the ECS
## `entity`, for the reason every band-addressed verb here names one (`cargo xtask command-guard`).
##
## **A NAMED TAIL, NOT A POSITIONAL LIST**, and that is the grammar's own shape: a loadout has no
## fixed arity, and kits and materials are two id namespaces sharing one token space, so a bare list
## could not say which a name belongs to.
##
## **THE WHOLE ALLOCATION GOES EVERY TIME, never a diff.** The verb fails CLOSED and WHOLE — one bad
## line rejects the order and changes nothing — so a partial order has no meaning to send.
##
## **AN EMPTY TAIL IS A REAL ORDER**: *spend nothing* — a replacement that empties the loadout. So
## this returns a line for an empty allocation rather than the `{}` that means "nothing to send",
## which is the one place this formatter deliberately departs from its neighbours above.
static func format_set_starting_loadout(payload: Dictionary) -> Dictionary:
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var parts: Array[String] = ["set_starting_loadout %d %d" % [faction, band_id]]
    var kits := 0
    for entry_variant in payload.get("kits", []):
        if not (entry_variant is Dictionary):
            continue
        var entry: Dictionary = entry_variant
        var kit_id := String(entry.get("id", "")).strip_edges()
        var count := int(entry.get("count", 0))
        if kit_id == "" or count <= 0:
            continue
        parts.append("kit %s %d" % [kit_id, count])
        kits += count
    var units := 0
    for entry_variant in payload.get("materials", []):
        if not (entry_variant is Dictionary):
            continue
        var entry: Dictionary = entry_variant
        var material_id := String(entry.get("id", "")).strip_edges()
        var amount := int(entry.get("units", 0))
        if material_id == "" or amount <= 0:
            continue
        parts.append("material %s %d" % [material_id, amount])
        units += amount
    return {
        "line": " ".join(parts),
        "message": "Outfitted the band: %d kits, %d units." % [kits, units],
    }

## **THE CHIEF'S PROPOSAL, ANSWERED**: `approve_proposal <faction> <band>` or
## `defer_proposal <faction> <band> <build_key>` ("Not now"). The build key is the sim's own token
## (`rung` or `rung@x,y`) and is passed through untouched; a defer without one builds nothing.
static func format_chief_proposal(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    # **A TRIBE LEADER'S PROPOSAL carries the tribe flag and goes out as `tribe_proposal`, NEVER as
    # `approve_proposal`**: `tribe_proposal <f> <b> approve|defer <key>`, addressed by the tribe's first member.
    # **A CITY JOIN OFFER'S ONE BUTTON** (#865) goes out as `city_join <f> <b>` - it is no proposal of a chief's.
    if bool(payload.get(HudTribeVocab.ORB_JOIN_FLAG, false)):
        if String(payload.get("action", "")) != HudTribeVocab.ORB_JOIN_ACTION:
            return {}
        return format_tribe_command({"band_id": band_id, "faction": faction,
            HudTribeVocab.ACTION_KEY: HudTribeVocab.COMMAND_CITY_JOIN})
    if bool(payload.get(HudTribeVocab.ORB_PROPOSAL_TRIBE_FLAG, false)):
        var key := String(payload.get("build_key", "")).strip_edges()
        var action := String(payload.get("action", ""))
        if key == "" or (action != HudTribeVocab.ORB_APPROVE and action != HudTribeVocab.ORB_DEFER):
            return {}
        return {"line": "tribe_proposal %d %d %s %s" % [faction, band_id, action, key],
            "message": "Approved the tribe leader's proposal." if action == HudTribeVocab.ORB_APPROVE \
                else "Not now."}
    match String(payload.get("action", "")):
        "approve":
            return {
                "line": "approve_proposal %d %d" % [faction, band_id],
                "message": "Approved the chief's proposal.",
            }
        "defer":
            var build_key := String(payload.get("build_key", "")).strip_edges()
            if build_key == "":
                return {}
            return {
                "line": "defer_proposal %d %d %s" % [faction, band_id, build_key],
                "message": "Not now.",
            }
    return {}

## **`bench_priority <faction_id> <band_id> order <i> high|normal|low` — THE PLAYER'S RANK ON ONE ORDER**
## (#873), emitted by the Production overlay's per-order priority picker. `<i>` is the order's index in
## `bench.orders`, the same index `bench_order_count` / `bench_remove` / `bench_raise` address; the sim
## staffs the highest-ranked order first.
##
## **IT IS A SIBLING VERB OF `work_priority`, NOT A TOKEN OF IT.** `work_priority`'s grammar reads a
## lone trailing token as a herd id. The two share the three VALUE tokens and nothing else — which is
## what lets one picker serve both, echoing back the word the decoder handed it.
static func format_bench_priority(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var order := int(payload.get("order", -1))
    if order < 0:
        return {}
    var level := String(payload.get("level", "")).strip_edges().to_lower()
    if not HudWorkVocab.WORK_PRIORITY_FACES.has(level):
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    # The FEED reads the level the way the picker's own face spells it, so the echo and the button the
    # player pressed carry one word between them — `format_work_priority`'s rule, one verb over.
    var face := String(HudWorkVocab.WORK_PRIORITY_FACES[level])
    return {
        "line": "bench_priority %d %d order %d %s" % [faction, band_id, order, level],
        "message": "That order is now %s priority." % face.to_lower(),
    }

## **`bench_auto <faction_id> <band_id> on|off` - THE BENCH'S AUTO SWITCH** (issue #779). While on, an
## EMPTY queue is refilled from the Make next list with the top suggestion for its whole count. It
## names the band and the state, one bench per band; legal on an idle bench.
static func format_bench_auto(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID or not payload.has("on"):
        return {}
    var on := bool(payload["on"])
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "bench_auto %d %d %s" % [faction, band_id, "on" if on else "off"],
        "message": "The bench now works down Make next." if on else "The bench no longer queues by itself.",
    }

## **`bench_auto_skip <faction_id> <band_id>`** - pass the waiting auto head's item over until it can be
## drawn, and queue the next suggestion instead. Names the band and nothing else.
static func format_bench_auto_skip(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "bench_auto_skip %d %d" % [faction, band_id],
        "message": "Skipping to the next suggestion.",
    }

## **`bench_enqueue_kit <faction_id> <band_id> kit <kit_id> kits <n> recipe <id> [recipe <id> ...]`** (#780)
## — order a COUNT OF KITS as ONE bench order. `recipe_ids` is one recipe per kit item and the sim makes
## every item `kits` times over, so this builds no line for an unnamed kit, a count below one, no recipe
## or a blank one.
static func format_bench_enqueue_kit(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var kit_id := String(payload.get("kit_id", "")).strip_edges()
    var kits := int(payload.get("kits", 0))
    var recipe_ids = payload.get("recipe_ids", [])
    if band_id == HudConst.NO_BAND_ID or kit_id == "" or kits < 1 or not (recipe_ids is Array) \
            or (recipe_ids as Array).is_empty():
        return {}
    var tail := ""
    for recipe in recipe_ids:
        var recipe_id := String(recipe).strip_edges()
        if recipe_id == "":
            return {}
        tail += " recipe %s" % recipe_id
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "bench_enqueue_kit %d %d kit %s kits %d%s" % [faction, band_id, kit_id, kits, tail],
        "message": "Queued %d × %s as one bench order." % [kits, kit_id],
    }

## **`bench_remove_kit <faction_id> <band_id> kit_order <id>`** (#780) — take a whole kit order off the
## bench. Items already made stay in the store; a drawn pile is lost, as removing one order loses it.
static func format_bench_remove_kit(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var kit_order := int(payload.get("kit_order", 0))
    if band_id == HudConst.NO_BAND_ID or kit_order < 1:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "bench_remove_kit %d %d kit_order %d" % [faction, band_id, kit_order],
        "message": "Took a whole kit off the bench.",
    }

## **`bench_raise_kit <faction_id> <band_id> kit_order <id>`** (#780) — move a whole kit order up past the
## unit directly ahead of it. The server refuses it at the head, which the box draws no ↑ for.
static func format_bench_raise_kit(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var kit_order := int(payload.get("kit_order", 0))
    if band_id == HudConst.NO_BAND_ID or kit_order < 1:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "bench_raise_kit %d %d kit_order %d" % [faction, band_id, kit_order],
        "message": "Moved a whole kit up the bench.",
    }

## **`bench_kit_count <faction_id> <band_id> kit_order <id> count <n>`** — change how many whole kits a kit
## order asks for. The kit row's `−` is dead at `kits_made + 1`, so no line is built for a count below one.
static func format_bench_kit_count(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var kit_order := int(payload.get("kit_order", 0))
    var count := int(payload.get("count", 0))
    if band_id == HudConst.NO_BAND_ID or kit_order < 1 or count < 1:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "bench_kit_count %d %d kit_order %d count %d" % [faction, band_id, kit_order, count],
        "message": "The kit order is now for %d." % count,
    }

## **`bench_move <faction_id> <band_id> (order <i> | kit_order <id>) priority <high|normal|low> place <k>`** — drop
## one unit (a single order or a whole kit) into a priority group. `place` is the 0-based position among that
## group's units counted WITHOUT the moved one. `order` is the STORED index, never a displayed position.
static func format_bench_move(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var place := int(payload.get("place", -1))
    var level := String(payload.get("level", "")).strip_edges().to_lower()
    if band_id == HudConst.NO_BAND_ID or place < 0 or not HudWorkVocab.WORK_PRIORITY_FACES.has(level):
        return {}
    var kit_order := int(payload.get("kit_order", 0))
    var order := int(payload.get("order", -1))
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var face := String(HudWorkVocab.WORK_PRIORITY_FACES[level])
    if kit_order >= 1:
        return {
            "line": "bench_move %d %d kit_order %d priority %s place %d" % [faction, band_id, kit_order, level, place],
            "message": "Moved a whole kit to %s priority." % face.to_lower(),
        }
    if order < 0:
        return {}
    return {
        "line": "bench_move %d %d order %d priority %s place %d" % [faction, band_id, order, level, place],
        "message": "Moved that order to %s priority." % face.to_lower(),
    }

## **RETIRED — `abandon_improvement` and its builder** (`docs/plan_standing_upkeep.md` §2.4). It
## existed to clear an assignment's STORED improvement, back when that field was the commitment; the
## build verb is DERIVED from the meter now, so there is no stored authority left to clear and a
## command that cleared a derived value would either do nothing or fight the derivation.
##
## **Walking away is `cultivate <faction> <x> <y> 0`** — the same set verb that started the build,
## with its crew at zero — so `format_improvement` above is the only builder either direction needs.
## Its proto field is reserved and the server's text parser refuses the retired form outright, so a
## stale client gets an error rather than a no-op it would read as success.
##
## **`upkeep_mode <faction> <band_id> spread|priority`** — how one band splits a keeping POOL it
## cannot stretch (`docs/plan_standing_upkeep.md` §2.5).
##
## **IT IS WHAT IS LEFT OF THE RETIRED `maintain`.** Maintenance left the tile: the keeping is two
## band-level standing roles now (`assign_labor … agriculture|husbandry <workers>`), so *where the
## hands go* is no longer a decision — the pool covers the whole web. What remains is what happens
## when the pool falls short of the summed demand, and both answers are defensible.
##
## **THE MODE IS NEVER GUESSED AT.** The sim owns the set of modes and refuses an unknown one by
## name; this builder declines an empty one rather than substituting the default, because sending
## `spread` for a control that failed to state itself would silently re-fund a band the player had
## put on `priority`. The grammar is CLOSED at three positional tokens.
static func format_upkeep_mode(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var mode := String(payload.get("mode", "")).strip_edges().to_lower()
    if mode == "":
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "upkeep_mode %d %d %s" % [faction, band_id, mode],
        "message": HudWorkVocab.UPKEEP_MODE_COMMAND_MESSAGES.get(mode,
            HudWorkVocab.UPKEEP_MODE_COMMAND_MESSAGE_FALLBACK % mode),
    }

## **`tribe_scout <faction> <band_id> <range>`** - a tribe's one scouting range, addressed by any member
## band (#862). The range is REQUIRED in the payload, for `format_upkeep_mode`'s reason.
static func format_tribe_scout(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID or not payload.has("range"):
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "tribe_scout %d %d %d" % [faction, band_id, maxi(int(payload["range"]), 0)],
        "message": HudWorkVocab.SCOUT_CITY_COMMAND_MESSAGE if bool(payload.get("city", false)) \
            else HudWorkVocab.SCOUT_TRIBE_COMMAND_MESSAGE,
    }

## **THE TRIBE'S OWN COMMANDS**, each addressed by the tribe's first member band (`band_id`):
##   `tribe_work <f> <b> <branch> <x> <y> [<rung>] [high|normal|low]` - start or update a shared work, `rung` the
##       catalog's own `<branch>:<rung>` id (omitted keeps what stands);
##   `tribe_work <f> <b> stop <branch> <x> <y>` - put one down;
##   `tribe_levy <f> <b> none|low|normal|high` - the levy ceiling;
##   `tribe_rename <f> <b> <bare name>` - the tribe's (or city's) name.
## Declines on a missing band, branch, tile or unknown level rather than guessing one.
static func format_tribe_command(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    match String(payload.get(HudTribeVocab.ACTION_KEY, "")):
        HudTribeVocab.COMMAND_LEVY:
            var level := String(payload.get("level", "")).strip_edges().to_lower()
            var known := false
            for entry in HudTribeVocab.LEVY_LEVELS:
                known = known or String(entry["token"]) == level
            if not known:
                return {}
            return {"line": "tribe_levy %d %d %s" % [faction, band_id, level],
                "message": "Set the tribe's levy to %s." % level}
        HudTribeVocab.COMMAND_CITY_FOCUS:
            # `city_focus <f> <ward band> none|food|crafts|learning|belief` - the ward's focus (#865).
            var token := String(payload.get("focus", "")).strip_edges().to_lower()
            for focus in HudTribeVocab.WARD_FOCUSES:
                if String(focus["token"]) == token:
                    return {"line": "city_focus %d %d %s" % [faction, band_id, token],
                        "message": "Set the ward's focus to %s." % token}
            return {}
        HudTribeVocab.COMMAND_CITY_JOIN:
            return {"line": "city_join %d %d" % [faction, band_id], "message": "Joined the city."}
        HudTribeVocab.COMMAND_RENAME:
            # `tribe_rename <f> <b> <bare name>` - the name is the rest of the line, so no line break may ride it.
            var new_name := String(payload.get(HudTribeVocab.RENAME_KEY, "")).replace("\n", " ").strip_edges()
            if new_name == "":
                return {}
            return {"line": "tribe_rename %d %d %s" % [faction, band_id, new_name],
                "message": HudTribeVocab.RENAME_COMMAND_MESSAGE}
        HudTribeVocab.COMMAND_STOP, HudTribeVocab.COMMAND_WORK:
            var branch := String(payload.get("branch", "")).strip_edges()
            var x := int(payload.get("x", -1))
            var y := int(payload.get("y", -1))
            if branch == "" or x < 0 or y < 0:
                return {}
            if String(payload[HudTribeVocab.ACTION_KEY]) == HudTribeVocab.COMMAND_STOP:
                return {"line": "tribe_work %d %d stop %s %d %d" % [faction, band_id, branch, x, y],
                    "message": "Stopped the tribe's work at (%d, %d)." % [x, y]}
            var line := "tribe_work %d %d %s %d %d" % [faction, band_id, branch, x, y]
            var rung := String(payload.get("rung", "")).strip_edges()
            if rung != "":
                line += " " + rung
            var priority := String(payload.get("priority", "")).strip_edges().to_lower()
            if priority != "":
                line += " " + priority
            return {"line": line, "message": "Joined the tribe's shared works at (%d, %d)." % [x, y]}
    return {}

## **`band_order <faction> <band_id> <kind> set <target> <priority> | release [<x> <y> | <herd_id>] |
## claim [<x> <y> | <herd_id>]`** -- a band's standing order to its leader (#860). `kind` is `food`,
## `fodder` or a material id; a row address (`x`/`y` or `herd_id`) moves ONE food/fodder row, none moves
## the whole kind. Declines on a missing band, kind or action rather than guessing one.
static func format_band_order(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var kind := String(payload.get("kind", "")).strip_edges().to_lower()
    var action := String(payload.get("action", "")).strip_edges().to_lower()
    if band_id == HudConst.NO_BAND_ID or kind == "":
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var head := "band_order %d %d %s" % [faction, band_id, kind]
    match action:
        HudOrdersVocab.ACTION_SET:
            var level := String(payload.get("priority", "")).strip_edges().to_lower()
            if not HudWorkVocab.WORK_PRIORITY_FACES.has(level):
                return {}
            var target := maxi(int(payload.get("target", 0)), 0)
            return {"line": "%s set %d %s" % [head, target, level],
                "message": HudOrdersVocab.COMMAND_SET_MESSAGE % [HudOrdersVocab.order_name(kind), target]}
        HudOrdersVocab.ACTION_RELEASE, HudOrdersVocab.ACTION_CLAIM:
            var address := ""
            var herd_id := String(payload.get("herd_id", "")).strip_edges()
            if herd_id != "":
                address = " " + herd_id
            elif payload.has("x") and payload.has("y"):
                address = " %d %d" % [int(payload["x"]), int(payload["y"])]
            var message: String = HudOrdersVocab.COMMAND_RELEASE_MESSAGE \
                if action == HudOrdersVocab.ACTION_RELEASE else HudOrdersVocab.COMMAND_CLAIM_MESSAGE
            return {"line": "%s %s%s" % [head, action, address], "message": message}
    return {}

## `assign_leader <faction> <leader> band=<id>|tribe=<id>|unit=<id>|pool [fill=<leader>]` (#956).
static func format_leader_command(payload: Dictionary) -> Dictionary:
    if payload.has(HudLeaderVocab.CMD_POOL):
        var pooled := int(payload.get(HudLeaderVocab.CMD_LEADER, HudLeaderVocab.NO_LEADER))
        if pooled == HudLeaderVocab.NO_LEADER:
            return {}
        return {"line": "%s %d %d %s" % [HudLeaderVocab.CMD_VERB,
            int(payload.get(HudLeaderVocab.CMD_FACTION, HudConst.PLAYER_FACTION_ID)), pooled, HudLeaderVocab.CMD_POOL],
            "message": HudLeaderVocab.CMD_MESSAGE}
    var target_key := HudLeaderVocab.CMD_TRIBE
    if payload.has(HudLeaderVocab.CMD_BAND):
        target_key = HudLeaderVocab.CMD_BAND
    elif payload.has(HudLeaderVocab.CMD_UNIT):
        target_key = HudLeaderVocab.CMD_UNIT
    var leader := int(payload.get(HudLeaderVocab.CMD_LEADER, HudLeaderVocab.NO_LEADER))
    if leader == HudLeaderVocab.NO_LEADER or not payload.has(target_key):
        return {}
    var line := "%s %d %d %s=%d" % [HudLeaderVocab.CMD_VERB,
        int(payload.get(HudLeaderVocab.CMD_FACTION, HudConst.PLAYER_FACTION_ID)), leader, target_key,
        int(payload[target_key])]
    if payload.has(HudLeaderVocab.CMD_FILL):
        line += " %s=%d" % [HudLeaderVocab.CMD_FILL, int(payload[HudLeaderVocab.CMD_FILL])]
    return {"line": line, "message": HudLeaderVocab.CMD_MESSAGE}

## **THE LOGISTICS VERBS** (L1, #1075), one payload shape: `{verb, faction, ...}` --
## `supply_move <f> <from> <to> <good> <amount>`, `supply_fill <f> <to> [<good>]`, `supply_not_now <f> <asker> <good>`,
## `band_goal <f> <band> <good> <value>`. Declines on an unknown verb, a missing id or a
## non-positive move rather than guessing.
static func format_supply_command(payload: Dictionary) -> Dictionary:
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var good := String(payload.get("good", "")).strip_edges()
    match String(payload.get("verb", "")):
        "supply_move":
            var amount := int(payload.get("amount", 0))
            if good == "" or amount <= 0 or not payload.has("from") or not payload.has("to"):
                return {}
            return {"line": "supply_move %d %d %d %s %d" % [faction, int(payload["from"]), int(payload["to"]), good, amount], "message": HudStoresVocab.supply_message(payload)}
        "supply_fill":
            if not payload.has("to"):
                return {}
            var tail := (" " + good) if good != "" else ""
            return {"line": "supply_fill %d %d%s" % [faction, int(payload["to"]), tail], "message": HudStoresVocab.supply_message(payload)}
        "supply_not_now":
            if good == "" or not payload.has("asker"):
                return {}
            return {"line": "supply_not_now %d %d %s" % [faction, int(payload["asker"]), good], "message": HudStoresVocab.supply_message(payload)}
        "band_goal":
            if good == "" or not payload.has("band") or not payload.has("value"):
                return {}
            return {"line": "band_goal %d %d %s %d" % [faction, int(payload["band"]), good, maxi(int(payload["value"]), 0)], "message": HudStoresVocab.supply_message(payload)}
    return {}

## **`warrior_settings <faction> <band> [defence=<0..1>] [militia=<n>] [pursue=on|off] [front=strike_hard|wear_down]`** --
## the band's settings for the next battle at its camp (`docs/plan_battles.md`): `militia` is a head COUNT (the
## militia card's stepper). Only the keys the payload NAMES are sent, so one control sends one setting and leaves
## the others as the sim holds them. Declines on no band, on no setting and on a negative militia.
static func format_warrior_settings(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var line := "warrior_settings %d %d" % [faction, band_id]
    var named := 0
    if payload.has("defence"):
        var share := clampf(float(payload["defence"]), 0.0, 1.0)
        line += " " + HudBattleVocab.SETTING_DEFENCE_FORMAT % String.num(
            share, HudBattleVocab.DEFENCE_SHARE_DECIMALS)
        named += 1
    if payload.has("militia"):
        var militia := int(payload["militia"])
        if militia < 0:
            return {}
        line += " " + HudBattleVocab.SETTING_MILITIA_FORMAT % militia
        named += 1
    if payload.has("pursue"):
        line += " " + HudBattleVocab.SETTING_PURSUE_FORMAT % (
            HudBattleVocab.TOKEN_ON if bool(payload["pursue"]) else HudBattleVocab.TOKEN_OFF)
        named += 1
    if payload.has("front"):
        var front := String(payload["front"]).strip_edges().to_lower()
        if not HudBattleVocab.FRONTS.has(front):
            return {}
        line += " " + HudBattleVocab.SETTING_FRONT_FORMAT % front
        named += 1
    if named == 0:
        return {}
    return {"line": line, "message": HudBattleVocab.WARRIOR_SETTINGS_MESSAGE}

## **`battle_order <faction> <band> army|militia hold|regroup|retreat [pursue=on|off] [front=strike_hard|wear_down]`** -- one group's
## order for the next round of the battle at the band's camp. The pack is never orderable and the
## militia cannot retreat, so those decline here rather than reaching a server that refuses them.
static func format_battle_order(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var group := String(payload.get("group", "")).strip_edges().to_lower()
    var order := String(payload.get("order", "")).strip_edges().to_lower()
    var group_token := group
    if group == HudBattleVocab.GROUP_UNIT:
        var unit_id := int(payload.get("unit_id", HudArmyVocab.NO_UNIT))
        if unit_id == HudArmyVocab.NO_UNIT:
            return {}
        group_token = HudBattleVocab.UNIT_GROUP_TOKEN_FORMAT % unit_id
    elif not HudBattleVocab.GROUPS_ORDERABLE.has(group):
        return {}
    if band_id == HudConst.NO_BAND_ID or not HudBattleVocab.ORDERS.has(order):
        return {}
    if group == HudBattleVocab.GROUP_MILITIA and order == HudBattleVocab.ORDER_RETREAT:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var line := "battle_order %d %d %s %s" % [faction, band_id, group_token, order]
    if payload.has("pursue"):
        line += " " + HudBattleVocab.SETTING_PURSUE_FORMAT % (
            HudBattleVocab.TOKEN_ON if bool(payload["pursue"]) else HudBattleVocab.TOKEN_OFF)
    if payload.has("front"):
        var front := String(payload["front"]).strip_edges().to_lower()
        if not HudBattleVocab.FRONTS.has(front):
            return {}
        line += " " + HudBattleVocab.SETTING_FRONT_FORMAT % front
    return {"line": line, "message": HudBattleVocab.BATTLE_ORDER_MESSAGE_FORMAT % [group.capitalize(), order]}

## **`unit_<verb> <faction> ...`** -- one order-of-battle command (`docs/plan_battles.md`, "The order of battle").
## The payload's `verb` names it: `new` (`unit`, the parent), `war_party` (`band_id`, `warriors`, `target_band` or `target_unit`, optional
## `food`; spelled `war_party <f> <band> <count> <target_band>|unit=<enemy> [food=<n>]`), `resize` (`unit`, `warriors`, 0 allowed),
## `disband` (`unit`), `rename` (`unit`, `name`), `orders` (`unit` and `follow`, or any of `defence` / `front` /
## `pursue`), `request` (`unit`, `item`, and a `count` -- absent means back to the default) and `move`
## (`unit`, `parent`), `station` (`unit`, `band_id`) and `headquarters` (`unit` and one of `band_id`, `with`, or `x` and
## `y`; spelled `unit_headquarters <f> <unit> at=<x>,<y>|band=<id>|with=<unit>`). Declines on an unknown verb, a missing id, or a setting the grammar does not know.
static func format_unit_order(payload: Dictionary) -> Dictionary:
    var verb := String(payload.get(HudArmyVocab.VERB_KEY, ""))
    # The four muster-point verbs name no unit and are not `unit_*` commands.
    if HudMusterVocab.VERBS.has(verb):
        return MusterBook.command_of(payload)
    if not HudArmyVocab.VERBS.has(verb):
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var unit := int(payload.get(HudArmyVocab.PAYLOAD_UNIT, HudArmyVocab.NO_UNIT))
    var head := "unit_%s %d" % [verb if verb != HudArmyVocab.VERB_ORDERS else "orders", faction]
    if verb == HudArmyVocab.VERB_WAR_PARTY:
        var band := int(payload.get(HudArmyVocab.PAYLOAD_BAND, HudConst.NO_BAND_ID))
        var people := int(payload.get(HudArmyVocab.PAYLOAD_WARRIORS, 0))
        var aim := int(payload.get(HudArmyVocab.PAYLOAD_TARGET, HudConst.NO_BAND_ID))
        var aim_unit := int(payload.get(HudArmyVocab.PAYLOAD_TARGET_UNIT, HudArmyVocab.NO_UNIT))
        # Exactly one target: a band, or a sighted army spelled `unit=<id>`.
        var has_band := aim != HudConst.NO_BAND_ID
        var has_unit := aim_unit != HudArmyVocab.NO_UNIT
        if band == HudConst.NO_BAND_ID or people <= 0 or has_band == has_unit:
            return {}
        var party_line := "war_party %d %d %d %s" % [faction, band, people,
            HudArmyVocab.COMMAND_UNIT_FORMAT % aim_unit if has_unit else str(aim)]
        if payload.has(HudArmyVocab.PAYLOAD_SOURCE) and has_band:
            party_line += _source_tail(Dictionary(payload[HudArmyVocab.PAYLOAD_SOURCE]))
        return {"line": party_line, "message": HudArmyVocab.MESSAGE_WAR_PARTY}
    if unit == HudArmyVocab.NO_UNIT:
        return {}
    var base := "%s %d" % [head, unit]
    match verb:
        HudArmyVocab.VERB_MARCH:
            var target := int(payload.get(HudArmyVocab.PAYLOAD_TARGET, HudConst.NO_BAND_ID))
            if target == HudConst.NO_BAND_ID:
                return {}
            var march_line := "%s %d" % [base, target]
            if payload.has(HudArmyVocab.PAYLOAD_SOURCE):
                march_line += _source_tail(Dictionary(payload[HudArmyVocab.PAYLOAD_SOURCE]))
            if MusterBook.order_token(payload) != "":
                march_line += " " + MusterBook.order_token(payload)
            return {"line": march_line, "message": HudArmyVocab.MESSAGE_MARCH}
        HudArmyVocab.VERB_ATTACK:
            var enemy := int(payload.get(HudArmyVocab.PAYLOAD_ENEMY, HudArmyVocab.NO_UNIT))
            if enemy == HudArmyVocab.NO_UNIT:
                return {}
            var attack_line := "%s %d" % [base, enemy]
            if MusterBook.order_token(payload) != "":
                attack_line += " " + MusterBook.order_token(payload)
            return {"line": attack_line, "message": HudArmyVocab.MESSAGE_ATTACK}
        HudArmyVocab.VERB_RECALL:
            return {"line": base, "message": HudArmyVocab.MESSAGE_RECALL}
        HudArmyVocab.VERB_STATION:
            # Band id 0 is a real band, so the key's presence is the test, not a sentinel value.
            if not payload.has(HudArmyVocab.PAYLOAD_BAND):
                return {}
            return {"line": "%s %d" % [base, int(payload[HudArmyVocab.PAYLOAD_BAND])], "message": HudArmyVocab.MESSAGE_STATION}
        HudArmyVocab.VERB_HEADQUARTERS:
            if payload.has(HudArmyVocab.PAYLOAD_BAND):
                return {"line": "%s band=%d" % [base, int(payload[HudArmyVocab.PAYLOAD_BAND])],
                    "message": HudArmyVocab.MESSAGE_HEADQUARTERS}
            var beside := int(payload.get(HudArmyVocab.PAYLOAD_WITH, HudArmyVocab.NO_UNIT))
            if beside != HudArmyVocab.NO_UNIT:
                return {"line": "%s with=%d" % [base, beside], "message": HudArmyVocab.MESSAGE_HEADQUARTERS}
            if not (payload.has(HudArmyVocab.PAYLOAD_X) and payload.has(HudArmyVocab.PAYLOAD_Y)):
                return {}
            return {"line": "%s at=%d,%d" % [base, int(payload[HudArmyVocab.PAYLOAD_X]), int(payload[HudArmyVocab.PAYLOAD_Y])],
                "message": HudArmyVocab.MESSAGE_HEADQUARTERS}
        HudArmyVocab.VERB_VICTORY:
            var victory := String(payload.get(HudArmyVocab.PAYLOAD_VICTORY, "")).strip_edges().to_lower()
            if not HudArmyVocab.VICTORY_ORDERS.has(victory):
                return {}
            return {"line": "%s %s" % [base, victory],
                "message": HudArmyVocab.MESSAGE_VICTORY_FORMAT % victory.capitalize()}
        HudWarnVocab.VERB_SOURCE:
            match String(payload.get(HudArmyVocab.PAYLOAD_SOURCE_ORDER, "")):
                HudWarnVocab.SOURCE_ORDER_RAZE:
                    return {"line": base + " raze", "message": HudWarnVocab.MESSAGE_RAZE}
                HudWarnVocab.SOURCE_ORDER_TAKE:
                    if not payload.has(HudArmyVocab.PAYLOAD_BAND):
                        return {}
                    return {"line": "%s take band=%d" % [base, int(payload[HudArmyVocab.PAYLOAD_BAND])],
                        "message": HudWarnVocab.MESSAGE_TAKE}
            return {}
        HudArmyVocab.VERB_NEW:
            return {"line": base, "message": HudArmyVocab.MESSAGE_NEW}
        HudArmyVocab.VERB_RESIZE:
            var count := int(payload.get(HudArmyVocab.PAYLOAD_WARRIORS, -1))
            if count < 0:
                return {}
            return {"line": "%s %d" % [base, count], "message": HudArmyVocab.MESSAGE_RESIZE}
        HudArmyVocab.VERB_DISBAND:
            return {"line": base, "message": HudArmyVocab.MESSAGE_DISBAND}
        HudArmyVocab.VERB_RENAME:
            return {"line": "%s %s" % [base, String(payload.get(HudArmyVocab.PAYLOAD_NAME, "")).strip_edges()],
                "message": HudArmyVocab.MESSAGE_RENAME}
        HudArmyVocab.VERB_MOVE:
            var parent := int(payload.get(HudArmyVocab.PAYLOAD_PARENT, HudArmyVocab.NO_UNIT))
            if parent == HudArmyVocab.NO_UNIT:
                return {}
            return {"line": "%s %d" % [base, parent], "message": HudArmyVocab.MESSAGE_MOVE}
        HudArmyVocab.VERB_REQUEST:
            var item := String(payload.get(HudArmyVocab.PAYLOAD_ITEM, "")).strip_edges()
            if item == "":
                return {}
            var amount := HudArmyVocab.COMMAND_DEFAULT_WORD
            if payload.has(HudArmyVocab.PAYLOAD_COUNT):
                amount = str(maxi(int(payload[HudArmyVocab.PAYLOAD_COUNT]), 0))
            return {"line": "%s %s %s" % [base, item, amount], "message": HudArmyVocab.MESSAGE_REQUEST}
    # orders: `follow` alone, else one or more settings.
    if bool(payload.get(HudArmyVocab.PAYLOAD_FOLLOW, false)):
        return {"line": "%s %s" % [base, HudArmyVocab.COMMAND_FOLLOW_WORD], "message": HudArmyVocab.MESSAGE_ORDERS}
    var line := base
    var named := 0
    if payload.has(HudArmyVocab.PAYLOAD_DEFENCE):
        line += " " + HudBattleVocab.SETTING_DEFENCE_FORMAT % String.num(
            clampf(float(payload[HudArmyVocab.PAYLOAD_DEFENCE]), 0.0, 1.0), HudArmyVocab.DEFENCE_DECIMALS)
        named += 1
    if payload.has(HudArmyVocab.PAYLOAD_FRONT):
        var front := String(payload[HudArmyVocab.PAYLOAD_FRONT]).strip_edges().to_lower()
        if not HudBattleVocab.FRONTS.has(front):
            return {}
        line += " " + HudBattleVocab.SETTING_FRONT_FORMAT % front
        named += 1
    if payload.has(HudArmyVocab.PAYLOAD_PURSUE):
        line += " " + HudBattleVocab.SETTING_PURSUE_FORMAT % (
            HudBattleVocab.TOKEN_ON if bool(payload[HudArmyVocab.PAYLOAD_PURSUE]) else HudBattleVocab.TOKEN_OFF)
        named += 1
    if named == 0:
        return {}
    return {"line": line, "message": HudArmyVocab.MESSAGE_ORDERS}

## **`set_hospitality <faction> open|closed`** — the player people's Hospitality policy (issue #512,
## `docs/plan_band_fission.md` §Defection): whether another people's leavers and defecting parties may
## join its bands. A faction-wide setting, so it names no band. The state is REQUIRED in the payload —
## a missing `open` declines rather than defaulting, for `format_upkeep_mode`'s reason: sending a
## guessed state would silently flip a policy the player set the other way.
static func format_hospitality(payload: Dictionary) -> Dictionary:
    if not payload.has("open"):
        return {}
    var open := bool(payload["open"])
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "set_hospitality %d %s" % [faction,
            HudWorkVocab.HOSPITALITY_TOKEN_OPEN if open else HudWorkVocab.HOSPITALITY_TOKEN_CLOSED],
        "message": HudWorkVocab.FACTION_HOSPITALITY_COMMAND_MESSAGE_OPEN if open \
            else HudWorkVocab.FACTION_HOSPITALITY_COMMAND_MESSAGE_CLOSED,
    }

## **THE DIPLOMACY COMMANDS** (early diplomacy, issue #233) -- one signal, one handler, one dispatch
## over the three verbs the Dealings tab, the trade sheet's propose mode and the faction page emit.
## `payload["command"]` names the verb; each builder below owns its own grammar and its own refusal
## (`{}` = declined). One dispatch rather than three signals because the three share a reader and no
## payload key, and a fourth verb (C2's treaty proposals) is a fourth arm here, not a fourth relay.
const DIPLOMACY_ANSWER_DEALING := HudDealingsVocab.COMMAND_ANSWER_DEALING
const DIPLOMACY_PROPOSE_TRADE := HudDealingsVocab.COMMAND_PROPOSE_TRADE
const DIPLOMACY_ACCEPT_OWN_GIFTS := HudDealingsVocab.COMMAND_ACCEPT_OWN_GIFTS
const DIPLOMACY_PROPOSE_TREATY := HudDealingsVocab.COMMAND_PROPOSE_TREATY
const DIPLOMACY_SEND_ENVOY := HudDealingsVocab.COMMAND_SEND_ENVOY
const DIPLOMACY_END_TREATY := HudDealingsVocab.COMMAND_END_TREATY
const DIPLOMACY_SET_HOSPITALITY := HudDealingsVocab.COMMAND_SET_HOSPITALITY

static func format_diplomacy_command(payload: Dictionary) -> Dictionary:
    match String(payload.get("command", "")):
        DIPLOMACY_ANSWER_DEALING:
            return format_answer_dealing(payload)
        DIPLOMACY_PROPOSE_TRADE:
            return format_propose_trade(payload)
        DIPLOMACY_ACCEPT_OWN_GIFTS:
            return format_accept_own_gifts(payload)
        DIPLOMACY_PROPOSE_TREATY:
            return format_propose_treaty(payload)
        DIPLOMACY_SEND_ENVOY:
            return format_send_envoy(payload)
        DIPLOMACY_END_TREATY:
            return format_end_treaty(payload)
        DIPLOMACY_SET_HOSPITALITY:
            return format_set_hospitality(payload)
        HudWarnVocab.COMMAND_DEMAND_LEAVE, HudWarnVocab.COMMAND_OFFER_STAY, HudWarnVocab.COMMAND_PROPOSE_PEACE:
            return format_warn_dealing(payload)
    return {}

## `demand_leave|offer_stay <f> <band> <dest_band> tile <x> <y> | herd <id> [turns=<n> pay <goods>] [envoy=<w>]` and
## `propose_peace <f> <band> <dest_band> [envoy=<w>] [give <goods>]` (#844). The dealing's own people are named by
## the destination band; `envoy` is the party size when no standing link carries the word, 0 for the road.
static func format_warn_dealing(payload: Dictionary) -> Dictionary:
    var verb := String(payload.get("command", ""))
    var band := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var dest := int(payload.get("dest_band", HudConst.NO_BAND_ID))
    if band == HudConst.NO_BAND_ID or dest == HudConst.NO_BAND_ID:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var line := "%s %d %d %d" % [verb, faction, band, dest]
    var envoy := int(payload.get("envoy", 0))
    var envoy_token := (" " + HudWarnVocab.ENVOY_TOKEN_FORMAT % envoy) if envoy > 0 else ""
    var message := ""
    if verb == HudWarnVocab.COMMAND_PROPOSE_PEACE:
        line += envoy_token
        var give := cargo_manifest(Array(payload.get("give", [])))
        if String(give["tail"]) != "":
            line += " give" + String(give["tail"])
        return {"line": line, "message": HudWarnVocab.MESSAGE_PEACE_FORMAT % String(payload.get("people", ""))}
    var source := _source_tail(Dictionary(payload.get("source", {})))
    if source == "":
        return {}
    line += source
    if verb == HudWarnVocab.COMMAND_OFFER_STAY:
        var pay := cargo_manifest(Array(payload.get("pay", [])))
        var turns := int(payload.get("turns", 0))
        if turns <= 0 or String(pay["tail"]) == "":
            return {}
        line += " " + HudWarnVocab.TURNS_TOKEN_FORMAT % turns + " pay" + String(pay["tail"])
        message = HudWarnVocab.MESSAGE_STAY_FORMAT % [String(payload.get("people", "")), String(payload.get("source_words", ""))]
    else:
        message = HudWarnVocab.MESSAGE_DEMAND_FORMAT % [String(payload.get("people", "")), String(payload.get("source_words", ""))]
    return {"line": line + envoy_token, "message": message}

## ` tile <x> <y>` / ` herd <id>` -- the grammar's spelling of a wire source; "" for none.
static func _source_tail(source: Dictionary) -> String:
    match int(source.get("kind", HudWarnVocab.SOURCE_NONE)):
        HudWarnVocab.SOURCE_TILE:
            return " tile %d %d" % [int(source.get("x", 0)), int(source.get("y", 0))]
        HudWarnVocab.SOURCE_HERD:
            var herd := String(source.get("herd_id", ""))
            return " herd %s" % herd if herd != "" else ""
    return ""

## `answer_dealing <faction> <dealing_id> accept [goods] | refuse | counter give [goods] ask [goods]`
## (or `counter [road_rights] [hospitality] [bundle give … ask …]…` for a treaty proposal).
##
## **A GOODS LIST IS THE SHIPMENT'S OWN SPELLING** (`cargo_manifest`) -- the same floor, the same three
## accounts -- so an accept's return cannot be rounded over what the band holds. `give` / `ask` are from
## the SHIPPER's point of view whoever is speaking (`DealingState.shipperBand`); the sheet that built
## the payload decides which of its legs is which.
static func format_answer_dealing(payload: Dictionary) -> Dictionary:
    var dealing_id := int(payload.get("dealing_id", 0))
    if dealing_id <= 0:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var line := "answer_dealing %d %d" % [faction, dealing_id]
    # A REPLY (`reply: true`) is answered with a bare `accept` (take the return) or `refuse` (walk home);
    # it names no return of its own, so its receipts are not the offer's.
    var reply := bool(payload.get("reply", false))
    match String(payload.get("answer", "")):
        HudDealingsVocab.ANSWER_REFUSE:
            return {"line": line + " refuse", "message": HudDealingsVocab.ANSWER_MESSAGE_WALK_HOME \
                if reply else HudDealingsVocab.ANSWER_MESSAGE_REFUSE}
        HudDealingsVocab.ANSWER_ACCEPT:
            if reply:
                return {"line": line + " accept", "message": HudDealingsVocab.ANSWER_MESSAGE_TAKE_RETURN}
            var returned := cargo_manifest(Array(payload.get("returned", [])))
            return {
                "line": line + " accept" + String(returned["tail"]),
                "message": HudDealingsVocab.ANSWER_MESSAGE_ACCEPT if String(returned["tail"]) != ""
                    else HudDealingsVocab.ANSWER_MESSAGE_ACCEPT_GIFT,
            }
        HudDealingsVocab.ANSWER_COUNTER:
            if payload.has("pay"):
                # A pay-to-stay counter: `counter turns=<n> pay <goods>` (a demand's Pay to stay, a stay offer's Counter).
                var pay := cargo_manifest(Array(payload.get("pay", [])))
                var stay_turns := int(payload.get("turns", 0))
                if stay_turns <= 0 or String(pay["tail"]) == "":
                    return {}
                return {"line": line + " counter " + HudWarnVocab.TURNS_TOKEN_FORMAT % stay_turns + " pay" + String(pay["tail"]),
                    "message": HudWarnVocab.MESSAGE_COUNTER_STAY}
            if payload.has("terms"):
                return {"line": line + " counter" + _treaty_terms_tail(Dictionary(payload["terms"])),
                    "message": HudDealingsVocab.ANSWER_MESSAGE_COUNTER}
            var give := cargo_manifest(Array(payload.get("give", [])))
            var ask := cargo_manifest(Array(payload.get("ask", [])))
            return {
                "line": line + " counter give" + String(give["tail"]) + " ask" + String(ask["tail"]),
                "message": HudDealingsVocab.ANSWER_MESSAGE_COUNTER,
            }
    return {}

## A treaty's terms as the grammar's tail: ` road_rights hospitality bundle give … ask …`, each bundle
## from the SHIPPING people's point of view, exactly as published.
static func _treaty_terms_tail(terms: Dictionary) -> String:
    var tail := ""
    if bool(terms.get("road_rights", false)):
        tail += " road_rights"
    if bool(terms.get("hospitality", false)):
        tail += " hospitality"
    for bundle_variant in Array(terms.get("bundles", [])):
        if not (bundle_variant is Dictionary):
            continue
        var bundle: Dictionary = bundle_variant
        # A bundle composed on a sheet carries its own rows; a published one (a kept term of a
        # counter) carries decoded goods dicts.
        var sent := cargo_manifest(Array(bundle["give_rows"])) if bundle.has("give_rows") \
            else cargo_manifest(HudDealingsVocab.goods_rows(Dictionary(bundle.get("sent", {}))))
        var returned := cargo_manifest(Array(bundle["ask_rows"])) if bundle.has("ask_rows") \
            else cargo_manifest(HudDealingsVocab.goods_rows(Dictionary(bundle.get("returned", {}))))
        tail += " bundle give" + String(sent["tail"]) + " ask" + String(returned["tail"])
    return tail

## `propose_trade <faction> <band> <party_workers> <destination_band_id> give [goods] ask [goods]` --
## stage 4's haggle over a standing link. Nothing is drawn until the other people accepts.
static func format_propose_trade(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var destination := int(payload.get("destination_band_id", HudConst.NO_BAND_ID))
    var party_workers := int(payload.get("party_workers", 0))
    if band_id == HudConst.NO_BAND_ID or destination == HudConst.NO_BAND_ID or party_workers <= 0:
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var give := cargo_manifest(Array(payload.get("give", [])))
    var ask := cargo_manifest(Array(payload.get("ask", [])))
    var label := String(payload.get("destination_label", "")).strip_edges()
    if label == "":
        label = str(destination)
    return {
        "line": "propose_trade %d %d %d %d give%s ask%s" % [faction, band_id, party_workers,
            destination, String(give["tail"]), String(ask["tail"])],
        "message": HudDealingsVocab.PROPOSE_MESSAGE_FORMAT % [label, String(give["note"]),
            String(ask["note"])],
    }

## `propose_treaty <faction> <band> <destination_band> [road_rights] [hospitality] [bundle give … ask …]…`
## -- the proposal along a published standing link. The terms are REQUIRED to name something: a treaty of
## nothing is refused by the sim, and the builder declines rather than send it.
static func format_propose_treaty(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var destination := int(payload.get("destination_band_id", HudConst.NO_BAND_ID))
    var terms := Dictionary(payload.get("terms", {}))
    if band_id == HudConst.NO_BAND_ID or destination == HudConst.NO_BAND_ID \
            or _treaty_terms_are_empty(terms):
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "propose_treaty %d %d %d%s" % [faction, band_id, destination, _treaty_terms_tail(terms)],
        "message": HudDealingsVocab.TREATY_SENT_MESSAGE_FORMAT % [
            String(payload.get("people_label", payload.get("destination_label", ""))),
            HudDealingsVocab.terms_text(terms)],
    }

## `send_envoy <faction> <band> <party_workers> <destination_band> <terms…>` -- the same proposal carried by a
## party that walks, for a people with no road to them.
static func format_send_envoy(payload: Dictionary) -> Dictionary:
    var band_id := int(payload.get("band_id", HudConst.NO_BAND_ID))
    var destination := int(payload.get("destination_band_id", HudConst.NO_BAND_ID))
    var party_workers := int(payload.get("party_workers", 0))
    var terms := Dictionary(payload.get("terms", {}))
    if band_id == HudConst.NO_BAND_ID or destination == HudConst.NO_BAND_ID or party_workers <= 0 \
            or _treaty_terms_are_empty(terms):
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "send_envoy %d %d %d %d%s" % [faction, band_id, party_workers, destination,
            _treaty_terms_tail(terms)],
        "message": HudDealingsVocab.TREATY_ENVOY_MESSAGE_FORMAT % [
            String(payload.get("people_label", payload.get("destination_label", ""))),
            HudDealingsVocab.terms_text(terms)],
    }

## `end_treaty <faction> <other_faction>`. The other people is REQUIRED (an end with no partner is not a
## thing the sim could read).
static func format_end_treaty(payload: Dictionary) -> Dictionary:
    if not payload.has("other_faction"):
        return {}
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var other := int(payload["other_faction"])
    return {
        "line": "end_treaty %d %d" % [faction, other],
        "message": HudDealingsVocab.TREATY_END_MESSAGE_FORMAT % String(payload.get("people_label", str(other))),
    }

## `set_hospitality <faction> open|closed <other_faction>` -- the per-people form of the hospitality verb: an
## override of the general setting toward one people. Both the state and the people are REQUIRED; the
## general toggle keeps its own builder (`format_hospitality`).
static func format_set_hospitality(payload: Dictionary) -> Dictionary:
    if not payload.has("open") or not payload.has("other_faction"):
        return {}
    var open := bool(payload["open"])
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    var other := int(payload["other_faction"])
    var people := String(payload.get("people_label", str(other)))
    return {
        "line": "set_hospitality %d %s %d" % [faction,
            HudWorkVocab.HOSPITALITY_TOKEN_OPEN if open else HudWorkVocab.HOSPITALITY_TOKEN_CLOSED, other],
        "message": (HudDealingsVocab.HOSPITALITY_MESSAGE_OPEN_FORMAT if open \
            else HudDealingsVocab.HOSPITALITY_MESSAGE_CLOSED_FORMAT) % people,
    }

## Does a terms payload name nothing at all (no road rights, no hospitality, no bundle)?
static func _treaty_terms_are_empty(terms: Dictionary) -> bool:
    return not bool(terms.get("road_rights", false)) and not bool(terms.get("hospitality", false)) \
        and Array(terms.get("bundles", [])).is_empty()

## `set_accept_own_gifts <faction> on|off`. The state is REQUIRED in the payload (a missing one
## declines rather than defaulting), `format_hospitality`' reason: a guessed state would flip a policy
## the player set the other way.
static func format_accept_own_gifts(payload: Dictionary) -> Dictionary:
    if not payload.has("accept"):
        return {}
    var accept := bool(payload["accept"])
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    return {
        "line": "set_accept_own_gifts %d %s" % [faction,
            HudDealingsVocab.ACCEPT_GIFTS_TOKEN_ON if accept else HudDealingsVocab.ACCEPT_GIFTS_TOKEN_OFF],
        "message": HudDealingsVocab.ACCEPT_GIFTS_COMMAND_MESSAGE_ON if accept \
            else HudDealingsVocab.ACCEPT_GIFTS_COMMAND_MESSAGE_OFF,
    }

## Send whatever a `format_*` builder produced, or nothing at all when it declined.
##
## **`false` MEANS THE SERVER DID NOT GET IT — declined by the builder or refused by the transport,
## which are the same fact to a caller holding an optimistic overlay.** See `_send_runtime_command`.
func _send_formatted_command(formatted: Dictionary) -> bool:
    if formatted.is_empty():
        return false
    return _send_runtime_command(String(formatted["line"]), String(formatted["message"]))

## **THE BREAK-PROMISE GATE** (#844) is `PromiseGate`: it classifies a command against the sim's own rule for what
## works a source, asks the HUD whether we promised to leave it, and holds the HUD's optimistic write while the
## question is open. Made on first use so a harness can stand a `Main` up without a scene.
var _gate: PromiseGate = null

func _promise_gate() -> PromiseGate:
    if _gate == null:
        _gate = PromiseGate.new(hud,
            func(source: Dictionary) -> int: return int(_hud_invoke("promised_to", [source])) if hud != null else -1,
            func(formatted: Dictionary) -> bool: return _send_formatted_command(formatted),
            func(method: String, payload: Dictionary) -> void: _hud_invoke(method, [payload]))
    return _gate

func _on_hud_cancel_order(band: Dictionary, scope: String) -> void:
    _send_formatted_command(format_cancel_order(band, scope))

## Early-Game Labor (slice 3b): assign/unassign working-age workers to a source or a
## band-wide role. workers==0 removes/zeroes the assignment; the server clamps totals
## to available working-age. Payload built by the HUD allocation panel / assign controls.
##
## **A SEND THAT DID NOT GO TAKES THE HUD'S OPTIMISTIC WRITE WITH IT.** The pending entry is recorded
## in the HUD before the command is emitted (`Hud._emit_assign_labor`) and the outcome is only known
## here, so the two are joined by handing the payload straight back: it carries `pending_entity`, the
## client-local handle the overlay is filed under, and `drop_pending_assign` drops THAT entry alone.
## Reached by `has_method` like every other HUD call from this script, so a client without the method
## simply keeps the old behaviour rather than erroring.
func _on_hud_assign_labor(payload: Dictionary) -> void:
    if not _promise_gate().send(format_assign_labor(payload), PromiseGate.labor_source(payload),
            "drop_pending_assign", payload):
        _hud_invoke("drop_pending_assign", [payload])

## Early-Game Labor (slice 3b): relocate the band to a destination tile picked on the map.
## Same rollback rule as the labor path above — the destination stops being marked pending the moment
## the command that would have caused it is known not to have gone.
func _on_hud_move_band(payload: Dictionary) -> void:
    if not _send_formatted_command(format_move_band(payload)):
        _hud_invoke("drop_pending_move", [payload])

## Scouting expedition (docs/plan_exploration_and_sites.md §2): outfit a party off a resident
## band and send it to a target tile. The server draws the workers + provisions and spawns the
## detached party (rejects an over-cap party with a feed message).
func _on_hud_send_expedition(payload: Dictionary) -> void:
    _send_formatted_command(format_send_expedition(payload))

## Denial raid (`docs/plan_denial_raid.md`): outfit a party off a resident band and send it to break a
## herd. Its own handler because its own command — see `format_send_denial_raid`.
func _on_hud_send_denial_raid(payload: Dictionary) -> void:
    _promise_gate().send(format_send_denial_raid(payload), PromiseGate.raid_source(payload), PromiseGate.NO_ROLLBACK, payload)

## The player loaded a shipment and sent it to another band. Its own handler because its own command
## — the manifest tail no other party verb has; see `format_send_trade_expedition`.
func _on_hud_send_trade_expedition(payload: Dictionary) -> void:
    _send_formatted_command(format_send_trade_expedition(payload))

## The player posted people at a tied band (issue #774). Its own handler because its own command —
## see `format_station_expedition`.
func _on_hud_station_expedition(payload: Dictionary) -> void:
    _send_formatted_command(format_station_expedition(payload))

## Extend a built pen by one fenced ring (Grazing 2d-γ). The server works the ring off over ~25
## turns (rejecting at max radius / unowned / Herding-unknown with a feed message).
func _on_hud_extend_pen(payload: Dictionary) -> void:
    _send_formatted_command(format_extend_pen(payload))

## DECLARE an improvement on a source the band already works (the second axis, issue #442). It is
## sent ALONE now: the work row's `⌃` is the declaration (`docs/plan_standing_upkeep.md` §4.7a ①),
## and a row exists only for a source the band already works — so the sim's *"an improvement verb
## reaches only bands already working the source"* rule is satisfied by construction and no
## `assign_labor` has to precede it.
##
## **IT NAMES NO CREW** (`docs/plan_standing_upkeep.md` §2.5): the verb declares a build on the
## source and the site's own crew raises it. An EMPTY `improvement` means *there
## is nothing here to state* — `format_improvement` answers `{}` and nothing is sent.
##
## **A SEND THAT DID NOT GO TAKES THE HUD'S OPTIMISTIC WRITE WITH IT**, exactly as the labor path's
## does: `Hud._on_work_row_improvement_requested` records the pending declaration BEFORE emitting,
## the outcome is known only here, and the payload carries `pending_entity` so the drop names that
## one entry. `format_improvement` never reads that key.
func _on_hud_improvement(payload: Dictionary) -> void:
    var catalog: Variant = _hud_invoke("ladder_rungs")
    var rungs: Array = catalog if catalog is Array else []
    var source := PromiseGate.improvement_source(payload, improvement_kind(payload, rungs))
    if not _promise_gate().send(format_improvement(payload, rungs), source, "drop_pending_assign", payload):
        _hud_invoke("drop_pending_assign", [payload])

## WITHDRAW a declaration — the undo for the verb above, and its own handler because its own command
## and its own grammar (it names a SOURCE, not a rung). See `format_unqueue`.
## **A SEND THAT DID NOT GO TAKES THE HUD'S OPTIMISTIC WITHDRAWAL WITH IT**
## (`docs/plan_standing_upkeep.md` §4.7b ④), the same shape `_on_hud_assign_labor` has: the HUD
## records the withdrawal BEFORE emitting, the outcome is known only here, and the payload carries
## `pending_entity` so the drop names that one entry. `format_unqueue` reads neither that key nor
## `kind`.
func _on_hud_unqueue(payload: Dictionary) -> void:
    if not _send_formatted_command(format_unqueue(payload)):
        _hud_invoke("drop_pending_unqueue", [payload])

## PUT A HOLDING DOWN — the undo for a build with work already banked on it, and the road ladder's own
## release. **No rollback**: the HUD writes nothing optimistic for it, a road having no labor row to
## shadow, so there is nothing a refused send would have to take back.
func _on_hud_abandon(payload: Dictionary) -> void:
    _send_formatted_command(format_abandon(payload))


## RANK one worked row against the rest of this band's (`docs/plan_standing_upkeep.md` §4.9 item 9b).
##
## **NO ROLLBACK, because there is no optimistic write to roll back** — the rule of every live-captured row,
## and for the identical reason one field over. `LaborAssignment.priority` is captured LIVE off the
## allocation rather than turn-written, so the new mark arrives on this command's own recapture; a
## client-side copy would be a second statement of one value, which is the drift §4.9 forbids.
func _on_hud_work_priority(payload: Dictionary) -> void:
    _send_formatted_command(format_work_priority(payload))

## Stop a staffed row (#871). **No rollback, for `_on_hud_work_priority`'s reason**: the row is captured
## live and the server restaffs the band at once, so the next snapshot carries the crew without it and
## the client keeps no optimistic copy of a row that is about to go.
func _on_hud_stop_labor(payload: Dictionary) -> void:
    _send_formatted_command(format_stop_labor(payload))

## Say how this band splits a keeping pool it cannot stretch. Sent on its own — the fund mode is a
## standing policy on the band's allocation, not part of any source's commit.
func _on_hud_upkeep_mode(payload: Dictionary) -> void:
    _send_formatted_command(format_upkeep_mode(payload))

## Set a tribe's scouting range. No optimistic write: the next snapshot carries the tribe's range.
func _on_hud_tribe_scout(payload: Dictionary) -> void:
    _send_formatted_command(format_tribe_scout(payload))

## Send a tribe-addressed command. No optimistic write: the next snapshot carries `tribe_works` and the ceiling.
func _on_hud_tribe_command(payload: Dictionary) -> void:
    _promise_gate().send(format_tribe_command(payload), PromiseGate.tribe_source(payload), PromiseGate.NO_ROLLBACK, payload)

func _on_hud_leader_command(payload: Dictionary) -> void:
    _send_formatted_command(format_leader_command(payload))

## Send a logistics verb. No optimistic write: the next snapshot carries the rows, the books and the asks.
func _on_hud_supply_command(payload: Dictionary) -> void:
    _send_formatted_command(format_supply_command(payload))

## Send a band order (set / release / claim). No optimistic write: the server restaffs at once and the
## next snapshot carries the order and its rows.
func _on_hud_band_order(payload: Dictionary) -> void:
    _send_formatted_command(format_band_order(payload))

## Set the player people's Hospitality policy. No optimistic write: the faction page reads the state
## off `faction_policies`, which the server's recapture after this command carries back.
func _on_hud_hospitality(payload: Dictionary) -> void:
    _send_formatted_command(format_hospitality(payload))

## Send one Warrior-card setting. No optimistic write: the settings ride the cohort the server
## recaptures after the command.
func _on_hud_warrior_settings(payload: Dictionary) -> void:
    _send_formatted_command(format_warrior_settings(payload))

## Send one group's order in the battle at the camp. No optimistic write: the group's `order` rides the
## next `battles` section the server sends.
func _on_hud_unit_order(payload: Dictionary) -> void:
    _send_formatted_command(format_unit_order(payload))

func _on_hud_battle_order(payload: Dictionary) -> void:
    _send_formatted_command(format_battle_order(payload))

## The camp-under-attack story's marks (threatened camps, arrows, flags, battlefield marks) go to the map.
func _on_hud_camp_story_map_changed(story: Dictionary) -> void:
    if map_view != null and map_view.has_method("set_camp_story"):
        map_view.set_camp_story(story)

## The muster points' outline model (`{points, visible}`) goes to the map.
func _on_hud_muster_map_changed(model: Dictionary) -> void:
    if map_view != null and map_view.has_method("set_muster_marks"):
        map_view.set_muster_marks(model)

## The selected headquarters' command range (`ArmyMapController`; `{}` draws nothing) goes to the map.
func _on_hud_command_range_changed(model: Dictionary) -> void:
    if map_view != null and map_view.has_method("set_command_range"):
        map_view.set_command_range(model)

## Send one of the diplomacy commands (answer a dealing, propose a trade, the gift toggle). No
## optimistic write: the pending item leaves the next `dealings` section the server sends.
func _on_hud_diplomacy_command(payload: Dictionary) -> void:
    _send_formatted_command(format_diplomacy_command(payload))

## Add an order to the band's bench queue (the Production overlay). The player staffs the bench, so
## this sends the recipe and its count; the sim staffs the order.
func _on_hud_bench_enqueue(payload: Dictionary) -> void:
    _send_formatted_command(format_bench_enqueue(payload))

func _on_hud_chief_proposal(payload: Dictionary) -> void:
    var state: Variant = _hud_invoke("band_labor_state")
    var band: Dictionary = (state as HudBandLaborState).player_band_by_band_id(int(payload.get("band_id", -1))) \
        if state is HudBandLaborState else {}
    _promise_gate().send(format_chief_proposal(payload), PromiseGate.proposal_source(payload, band),
        PromiseGate.NO_ROLLBACK, payload)

## Change how many one queued order asks for.
func _on_hud_bench_order_count(payload: Dictionary) -> void:
    _send_formatted_command(format_bench_order_count(payload))

## Take one order off the queue. A drawn pile is lost, which the control said before it was pressed.
func _on_hud_bench_remove(payload: Dictionary) -> void:
    _send_formatted_command(format_bench_remove(payload))

## Move one order up a place.
func _on_hud_bench_raise(payload: Dictionary) -> void:
    _send_formatted_command(format_bench_raise(payload))

## Rank one bench order against the others. **No optimistic write, so nothing to roll back** —
## the mark is captured live off the bench and lands on this command's own recapture.
func _on_hud_bench_priority(payload: Dictionary) -> void:
    _send_formatted_command(format_bench_priority(payload))

func _on_hud_bench_auto(payload: Dictionary) -> void:
    _send_formatted_command(format_bench_auto(payload))

func _on_hud_bench_auto_skip(payload: Dictionary) -> void:
    _send_formatted_command(format_bench_auto_skip(payload))

## A whole kit as one bench order, and the two edits that move or drop it as one.
func _on_hud_bench_enqueue_kit(payload: Dictionary) -> void:
    _send_formatted_command(format_bench_enqueue_kit(payload))

func _on_hud_bench_remove_kit(payload: Dictionary) -> void:
    _send_formatted_command(format_bench_remove_kit(payload))

func _on_hud_bench_raise_kit(payload: Dictionary) -> void:
    _send_formatted_command(format_bench_raise_kit(payload))

## Drop one bench unit into a priority group.
func _on_hud_bench_move(payload: Dictionary) -> void:
    _send_formatted_command(format_bench_move(payload))

## Change how many whole kits one kit order asks for.
func _on_hud_bench_kit_count(payload: Dictionary) -> void:
    _send_formatted_command(format_bench_kit_count(payload))

## Compose one band's outfitting order — emitted on every stepper press, the card deferring nothing.
##
## **THE OPTIMISTIC WRITE IS THE CARD'S AND THE ROLLBACK IS ITS OWN**, `_on_hud_assign_labor`'s shape:
## the picks are written on the frame the stepper moved, the outcome is only known here, and the
## payload carries the pre-press allocation (`revert_kits` / `revert_materials`, which
## `format_set_starting_loadout` ignores) so a line that did not go takes its write back. Reached by
## `has_method`, so a client without the method simply keeps the number — which is why the emitting
## side, not this one, owns the handle.
##
## (`loadout_window.open` is not an outcome: an accepted order never closes a window, so it reads true
## after a refusal and after a success alike.)
func _on_hud_set_starting_loadout(payload: Dictionary) -> void:
    if not _send_formatted_command(format_set_starting_loadout(payload)):
        _hud_invoke("revert_starting_loadout", [payload])

## Recall an in-flight expedition home (folds workers + provisions back on arrival).
func _on_hud_recall_expedition(payload: Dictionary) -> void:
    _send_formatted_command(format_recall_expedition(payload))

## Split a resident band in two where it stands. The client FORECASTS whether a given worker count
## is viable — the compose sheet disables Send and says why, off the two floors published per-cohort
## — but the SIM's verdict is the authority: a refusal comes back on the `band_founded` event
## channel (`handle_split_band` reports through `CommandEventKind::BandFounded`), not as a reply.
func _on_hud_split_band(payload: Dictionary) -> void:
    _send_formatted_command(format_split_band(payload))

## **END TURN SUBMITS THIS SEAT'S ORDERS; IT DOES NOT RESOLVE THE WORLD.**
##
## It used to send `turn 1` — *"resolve the world now"* — which under seats is the **host's** verb and
## is refused from a seated connection (`SeatRegistry::may_issue_host_verb`): with two players either
## one could end a turn the other was still taking. `order <faction> ready` says only *"I am done"*,
## and the server resolves once every occupied seat has said it, or when
## `seat_turn_timeout_seconds` runs out (`.claude/rules/core_sim/factions.md` → "Waiting is the
## default"). With one player and vacant rivals that is the same instant, so single-player pacing is
## unchanged: vacant seats never hold the turn.
##
## `steps` is unused because a seat cannot submit a BATCH — "I am done" is not a number. The turn orb
## is the only emitter and it always asks for one; advancing several at once stays the Inspector's
## host verb (`Inspector._send_turn`, which keeps `turn N`).
func _on_hud_next_turn(_steps: int) -> void:
    _send_runtime_command(
        "order %d ready" % HudConst.PLAYER_FACTION_ID,
        "Turn submitted."
    )

## The Inspector's dev toolbar / autoplay advanced a turn. That path is deliberately NOT gated on
## a pending narrative fork (docs/plan_the_telling.md §1a) — but it must not be SILENT: note the
## skip in the command feed so a developer sees the question went unanswered.
func _on_inspector_turn_advanced(_steps: int) -> void:
    if hud == null:
        return
    if hud.has_method("has_pending_fork") and hud.call("has_pending_fork"):
        _hud_invoke("note_unanswered_fork")

## The Telling: answer a pending narrative fork. The next snapshot is authoritative; the HUD has
## already dropped the fork from its local cache so the end-turn gate lifts immediately.
func _on_hud_answer_fork(payload: Dictionary) -> void:
    var beat_id := String(payload.get("beat_id", "")).strip_edges()
    var choice_id := String(payload.get("choice_id", "")).strip_edges()
    if beat_id == "" or choice_id == "":
        return
    var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
    _send_runtime_command(
        "answer_fork %d %s %s" % [faction, beat_id, choice_id],
        "Answered the question."
    )

## `message` is the line the player may see on the event dock's System channel, and `ack_kind` says
## what it IS. The default — `KIND_COMMAND_ECHO` — is right for every command the player issued
## through the UI: "Advance 1 turn.", "Answered the question.", "Stop improving (12, 8)" restate an
## action just taken, so the dock ignores them (`HudEventVocab.IGNORED_KINDS`) and only the
## Inspector's debug console keeps them. A caller whose message reports a FAULT the client acted on
## by itself passes `HudEventVocab.KIND_SYSTEM` instead — see `_tick_resync`.
##
## **IT ANSWERS WHETHER THE LINE WENT, and that answer is load-bearing for any caller holding an
## OPTIMISTIC overlay.** It used to warn and return nothing, so a send the transport refused
## (`Inspector.gd`'s `err != OK` branch) left the HUD's pending write standing as fact until the next
## turn reconciled it away — a crew card reading `3` beside a source reading `Nobody is building`. Every
## caller that wrote something on the strength of this call must roll that write back on `false`; the
## rest may ignore it exactly as before.
func _send_runtime_command(line: String, message: String,
        ack_kind: String = HudEventVocab.KIND_COMMAND_ECHO) -> bool:
    if inspector != null and inspector.has_method("send_runtime_command"):
        var result: Variant = inspector.call("send_runtime_command", line, message, ack_kind)
        if result is bool and result:
            return true
        push_warning("Command pending or rejected: %s" % line)
    else:
        push_warning("Inspector unavailable; cannot send command: %s" % line)
    return false

## ESC PRECEDENCE, as data. Which surface claims the key, innermost first:
##   (1) an open pause menu resumes;
##   (1b) the OPENING CARD hands off to the outfitting card — the same thing its button does. It is
##       modal (a scrim over everything), so nothing behind it can be the surface the player means.
##       `opening_card_open` is the trailing parameter and defaults false, so a caller that predates
##       the card asks the chain it always asked;
##   (2) an open COMPOSE SHEET closes — it is the innermost working surface, so it claims ESC ahead
##       of targeting (docs/plan_tile_panel_layout.md §15);
##   (3) active targeting keeps ESC for MapView's targeting-cancel path (we must NOT consume it);
##   (3b) an open band VERB SHEET closes (issue #529) — behind targeting, because the sheet's send is
##       what armed the pick: the first Esc takes the pick down and leaves the sheet, the second closes
##       it. `verb_form_open` is the trailing parameter and defaults false, so a caller that predates
##       the sheet asks the chain it always asked;
##   (4) the Band panel's WORK INSPECTOR dialog closes;
##   (5) the ORDER OF BATTLE's full view closes (issue #981) -- a full-screen modal, so it answers ESC ahead of the
##       pause menu, behind every working surface that can be open above it (a march's map pick, the verb sheet, the
##       work inspector, a compose sheet) and ahead of the knowledge reading, which it covers;
##   (6) an open KNOWLEDGE READING closes;
##   (7) otherwise the pause menu opens.
## Extracted as a pure static so the ORDER can be asserted without standing up the whole app scene
## (ui_preview drives it with the real HUD's own `is_compose_sheet_open` / `is_targeting_active`).
##
## **THE WORK INSPECTOR SITS FOURTH, AND EACH NEIGHBOUR IS A DECISION**
## (`docs/plan_standing_upkeep.md` §4.9 item 12d). It is behind the compose sheet and behind targeting
## because it is the OUTERMOST working surface of the three: the sheet is transient and modal and the
## targeting flow is a question the client has asked and is waiting on, while this dialog is
## PERSISTENT — the one that is still there afterwards, so it is the one that yields. It is ahead of
## the pause menu because a surface with an explicit dismiss must answer ESC before ESC means "leave
## the game"; a persistent card that ignored the key would be the only dismissible surface in the
## client that does.
##
## **THE KNOWLEDGE READING SITS FIFTH, BEHIND THE WORK INSPECTOR AND AHEAD OF THE PAUSE MENU**
## (`docs/plan_knowledge_rows.md` §4). Behind the inspector because the inspector is a DIALOG and this
## is a paragraph inside a card — the outermost of the dismissible surfaces. Ahead of the pause menu
## for the reason the inspector is: a surface with an explicit dismiss (the reading carries a `✕`)
## answers ESC before ESC means "leave the game".
##
## ⛔ **IT CLAIMS THE KEY ONLY WHEN A READING IS OPEN, NEVER MERELY BECAUSE THE SCREEN IS.** With the
## knowledge screen up and nothing selected, ESC still falls through to the pause menu exactly as it
## did before — the plan asks ESC to close the reading and asks nothing about closing the screen.
const ESC_RESUME := "resume"
const ESC_OPENING_CARD := "opening_card"
const ESC_COMPOSE_SHEET := "compose_sheet"
## The Supply sheet (#1075) is a modal like the compose sheet: it answers ESC ahead of a pick or the stage.
const ESC_SUPPLY_SHEET := "supply_sheet"
const ESC_LEADER_SHEET := "leader_sheet"
const ESC_TARGETING := "targeting"
const ESC_VERB_FORM := "verb_form"
const ESC_WORK_INSPECTOR := "work_inspector"
const ESC_ORDER_OF_BATTLE := "order_of_battle"
const ESC_KNOWLEDGE_DETAIL := "knowledge_detail"
## **THE STAGE'S BACK** (`docs/plan_panel_stage.md`): every opened screen and every question the game asked is on the
## stage, and ESC is one step of its Back -- the tab to the left, or on the leftmost one a close (a work screen) or
## "not now" (a question). It sits behind every step above (a compose sheet, a pick, a verb form, the work inspector,
## a knowledge reading are all INSIDE or ABOVE a stage card) and ahead of the pause menu. `ESC_ORDER_OF_BATTLE` is only the
## order of battle's INNER steps (a rename, a chooser, the muster list, a send mode); the view itself leaves by Back.
const ESC_STAGE_BACK := "stage_back"
const ESC_PAUSE := "pause"

static func escape_claimant(pause_open: bool, compose_open: bool, targeting: bool,
        work_inspector_open: bool, knowledge_detail_open: bool, verb_form_open: bool = false,
        opening_card_open: bool = false, stage_open: bool = false, order_of_battle_open: bool = false,
        supply_sheet_open: bool = false, leader_sheet_open: bool = false) -> String:
    if pause_open:
        return ESC_RESUME
    if opening_card_open:
        return ESC_OPENING_CARD
    if compose_open:
        return ESC_COMPOSE_SHEET
    if supply_sheet_open:
        return ESC_SUPPLY_SHEET
    if leader_sheet_open:
        return ESC_LEADER_SHEET
    if targeting:
        return ESC_TARGETING
    if verb_form_open:
        return ESC_VERB_FORM
    if work_inspector_open:
        return ESC_WORK_INSPECTOR
    if order_of_battle_open:
        return ESC_ORDER_OF_BATTLE
    if knowledge_detail_open:
        return ESC_KNOWLEDGE_DETAIL
    if stage_open:
        return ESC_STAGE_BACK
    return ESC_PAUSE

func _unhandled_input(event: InputEvent) -> void:
    if event.is_action_pressed("ui_cancel"):
        # An armed Workbench tile pick is the innermost thing Escape can mean: it cancels the pick and
        # nothing else (no pause menu).
        if scenario_host != null and scenario_host.cancel_pick():
            get_viewport().set_input_as_handled()
            return
        var claimant := escape_claimant(
            pause_layer != null and pause_layer.visible,
            hud != null and hud.has_method("is_compose_sheet_open") and bool(hud.call("is_compose_sheet_open")),
            hud != null and hud.has_method("is_targeting_active") and bool(hud.call("is_targeting_active")),
            hud != null and hud.has_method("is_work_inspector_open") and bool(hud.call("is_work_inspector_open")),
            hud != null and hud.has_method("is_knowledge_detail_open") and bool(hud.call("is_knowledge_detail_open")),
            hud != null and hud.has_method("is_verb_form_open") and bool(hud.call("is_verb_form_open")),
            hud != null and hud.has_method("is_opening_card_open") and bool(hud.call("is_opening_card_open")),
            hud != null and hud.has_method("is_stage_open") and bool(hud.call("is_stage_open")),
            hud != null and hud.has_method("order_of_battle_has_escape_step") and bool(hud.call("order_of_battle_has_escape_step")),
            hud != null and hud.has_method("is_supply_sheet_open") and bool(hud.call("is_supply_sheet_open")),
            hud != null and hud.has_method("is_leader_sheet_open") and bool(hud.call("is_leader_sheet_open")))
        match claimant:
            ESC_RESUME:
                # A nested menu surface (the Manuals reader) closes first; the menu itself only
                # resumes once nothing inside it is open.
                if not (pause_menu != null and pause_menu.has_method("consume_escape")
                        and bool(pause_menu.call("consume_escape"))):
                    _hide_pause_menu()
                get_viewport().set_input_as_handled()
            ESC_OPENING_CARD:
                hud.call("dismiss_opening_card")
                get_viewport().set_input_as_handled()
            ESC_COMPOSE_SHEET:
                hud.call("close_compose_sheet")
                get_viewport().set_input_as_handled()
            ESC_SUPPLY_SHEET:
                hud.call("close_supply_sheet")
                get_viewport().set_input_as_handled()
            ESC_LEADER_SHEET:
                hud.call("close_leader_sheet")
                get_viewport().set_input_as_handled()
            ESC_TARGETING:
                return
            ESC_VERB_FORM:
                hud.call("close_verb_form")
                get_viewport().set_input_as_handled()
            ESC_WORK_INSPECTOR:
                hud.call("close_work_inspector")
                get_viewport().set_input_as_handled()
            ESC_ORDER_OF_BATTLE:
                hud.call("close_order_of_battle")
                get_viewport().set_input_as_handled()
            ESC_KNOWLEDGE_DETAIL:
                hud.call("close_knowledge_detail")
                get_viewport().set_input_as_handled()
            ESC_STAGE_BACK:
                hud.call("stage_back")
                get_viewport().set_input_as_handled()
            _:
                _show_pause_menu()
                get_viewport().set_input_as_handled()

func _on_overlay_legend_for_production(_legend: Dictionary) -> void:
    if hud != null and map_view != null:
        hud.call("note_overlay_channel", String(map_view.get("active_overlay_key")))

func _on_production_open_requested() -> void:
    if map_view != null:
        map_view.call("set_overlay_channel", OverlayChannels.PRODUCTION_KEY)

func _on_production_close_requested() -> void:
    if map_view != null:
        map_view.call("set_overlay_channel", "")

func _toggle_inspector_visibility() -> void:
    if inspector == null:
        return
    if inspector.has_method("toggle_panel_visibility"):
        inspector.call("toggle_panel_visibility")
    elif inspector.has_method("set_panel_visible") and inspector.has_method("is_panel_visible"):
        var current_visible: bool = bool(inspector.call("is_panel_visible"))
        inspector.call("set_panel_visible", not current_visible)
    # The inset update arrives via the inspector's reserved_width_changed signal.
    if _inspector_visible() and workbench != null and workbench.is_panel_visible():
        workbench.set_panel_visible(false)

func _inspector_visible() -> bool:
    if inspector == null or not inspector.has_method("is_panel_visible"):
        return false
    return bool(inspector.call("is_panel_visible"))

## Stable stacking order for co-edge reservers: lower priority sits INBOARD (against the screen
## edge). The Inspector and the Workbench are screen-edge reservers; the Band panel stacks outboard
## of either. The two dev surfaces share a priority because only one of them is ever open — opening
## either closes the other (`_toggle_workbench_visibility`) — so what matters is that the Band panel
## offsets past whichever one is showing.
##
## **The event dock is deliberately absent — but that does not mean it is unmoved.** It reserves
## nothing from any of them (it OVERLAYS the map; see `EventDockPanel`'s header), so it takes no
## space, has no entry in `_reservations` and has no priority to be ranked at. What it DOES have is a
## displacement: it is always the innermost thing on its own edge, so `_update_event_dock_edge_offset`
## pushes it past every reserver already there — the band panel keeps the screen edge and the bar
## sits inboard of it. That is a one-way offset off this table, not a row in it: nothing ever stacks
## against the dock, because the dock occupies nothing. Its perpendicular bound is a third question
## again — `_update_event_dock_insets`, which reads the left/right reservers.
const RESERVER_PRIORITY := {&"inspector": 0, &"workbench": 0, &"band_panel": 1}
const BAND_PANEL_RESERVER := &"band_panel"
## The event dock's id in the HUD's OVERLAY registry — a different registry from `_reservations`
## above, and it must stay that way: this one records pixels covered, not space taken. Named as a
## const for the same reason `BAND_PANEL_RESERVER` is, so the push and any future release name the
## same key.
const EVENT_DOCK_OVERLAY := &"event_dock"

## Reserve space for a docked panel by insetting the game area (map + HUD) from
## the given edge, so the panel shrinks the play space instead of overlapping it.
## Fans a reserver's (edge, size) out to both surfaces. `edge` is a Godot Side
## const (SIDE_LEFT/SIDE_TOP/SIDE_RIGHT/SIDE_BOTTOM); `size <= 0` releases it.
func _apply_reservation(id: StringName, edge: int, size: float) -> void:
    if size <= 0.0:
        _reservations.erase(id)
    else:
        _reservations[id] = {"edge": edge, "size": size}
    # THE MAP is exempted for a HORIZONTAL band dock (issue #377): that dock is a floating CARD over
    # live map now, not a full-bleed bar, so insetting the map would blank the whole strip and leave
    # dead space either side of the card — the very thing the islands removed. THE HUD is exempted on the
    # TOP edge always and on the BOTTOM edge only when the card can pay for it; see
    # `_reserver_overlays_hud` for why the two horizontal edges differ and what the bottom edge buys. The
    # band panel keeps its `_reservations` entry either way, which is what still displaces the event dock
    # past it.
    var map_size: float = 0.0 if _reserver_overlays_map(id, edge) else size
    if map_view != null and map_view.has_method("set_reserved_inset"):
        map_view.call("set_reserved_inset", id, edge, map_size)
    push_hud_strip(hud, id, edge, size, _reserver_overlays_hud(id, edge, size))
    # A card sharing its strip with the HUD must be told what to keep clear of.
    _update_band_panel_lateral_bounds()
    # …and the HUD column that shares the strip's TRAILING corner with the parked chrome must be told
    # to stop above it. The mirror image of the line above: that one moves the CARD off the columns,
    # this one moves ONE column off the chrome.
    _update_right_column_bottom_clearance()
    # Co-edge stacking: push the Band panel's leading offset so it sits just past any inboard
    # reserver on its edge (e.g. the Inspector when both are left) instead of overlapping it.
    _update_band_panel_edge_offset()
    # The PERPENDICULAR axis: pull the horizontal event bar in from whatever is docked left/right.
    # Recomputed on EVERY reservation change, not just the dock's own — the band panel changing edge
    # or collapsing has to move the bar.
    _update_event_dock_insets()
    # The bar's OWN axis: push it past whatever reserves the edge it is DOCKED to, so a co-edge band
    # panel is not drawn over. Same "recompute on every change" reason as the line above.
    _update_event_dock_edge_offset()

## Does this reserver FLOAT over the map rather than push it aside? Only one does, and only on one pair
## of edges: the Band/City panel docked TOP or BOTTOM, which since issue #377 draws a content-width card
## centred in its strip with the HUD's chrome cluster beside it. Two islands over live map — so the map
## must keep rendering underneath, exactly as it does under the tile bar.
##
## A VERTICAL band dock is a full-height 380px strip the card still fills edge to edge, so it reserves
## from the map as it always did. Every other reserver is unaffected.
func _reserver_overlays_map(id: StringName, edge: int) -> bool:
    return id == BAND_PANEL_RESERVER and (edge == SIDE_TOP or edge == SIDE_BOTTOM)

## Does this reserver float over the HUD too? **A TOP band dock always; a BOTTOM one when the card can
## afford the columns it would then have to keep clear of.**
##
## The two horizontal edges are NOT symmetric, and that asymmetry is the whole content of this test.
## Insetting the HUD makes `LayoutRoot` yield the strip — and it yields it on ALL FOUR SIDES, since the
## inset shortens `LayoutRoot` itself, so a bottom reservation costs the HUD's left and right dock
## COLUMNS their full height across the entire window. That is right exactly when the HUD has something
## in that strip the card would otherwise be drawn over:
##
## - **TOP** — the HUD's top-right column (turn, faction totals, the Telling card) lives there, and the
##   card is a CENTRED island with open strip either side of it. Yielding pushed that whole column DOWN
##   below the strip, stranding it in the middle of the map while the space it belongs in sat empty
##   beside the card. It belongs BESIDE the card, which is what it gets when the HUD does not yield.
## - **BOTTOM** — the HUD's bottom bar lives there, so `DockRowController` relocates the minimap and turn
##   orb into the card's own rail and `BottomBar` leaves the row (invisible, zero minimum). The strip is
##   then empty of HUD furniture, and the inset is being charged for a bar that is no longer there: the
##   left column stops at the strip's top edge across the WHOLE window, clipping the tile card mid-content
##   in a region the band card never occupies.
##
## **BUT THE INSET WAS SILENTLY DOING A SECOND JOB, and a bare exemption loses it.** The card only clears
## the lateral columns because those columns are SHORT — with the bounds applied instead, a 1920 bottom
## dock's card span falls 1599 → 895, under `wide_shell_min_width()` (1190), and the dock drops out of the
## wide shell into the tabbed one. So the yield is traded, not removed: the HUD keeps its strip only where
## the card can pay the two bounds and STILL stand in the wide shell. Below that width the status quo is
## exactly preserved — at 1920 and under, this returns `false` on `SIDE_BOTTOM` as it always did.
##
## **THE PREDICATE READS AUTHORED WIDTHS, AND THAT IS WHAT MAKES IT ACYCLIC.**
## `HudLayer.lateral_column_widths()` is `max(authored, live)`, and the live term follows a column's
## rendered extent — whose HEIGHT is what this inset decides. Reading it here would make the answer depend
## on its own output. `left_column_width()` / `right_column_width()` are the scene's authored minimums
## (360 / 344), constants no layout can move; the rail width is DECLARED by the HUD's own chrome
## measurement; `_panel_width_extent()` is the viewport. A function of the window, two constants and a
## declared width has no path back to the inset. (`band_panel_preview`'s
## `_assert_bottom_yield_converges` is the measurement rather than the argument.)
##
## **The exemption is only half the fix** — see `_update_band_panel_lateral_bounds` for the other half,
## without which a busy band's card is simply drawn over the column instead of pushing it away.
##
## A vertical dock reserves a strip the card still fills edge to edge, so it yields as it always did.
func _reserver_overlays_hud(id: StringName, edge: int, size: float) -> bool:
    if id != BAND_PANEL_RESERVER:
        return false
    return band_dock_overlays_hud(edge, size, hud, band_city_panel)

## **THE ONE HOME OF THAT RULE.** `static` and node-free on purpose: the offline harnesses fan a
## reservation out to the HUD by hand (`tools/band_panel_preview.gd` has no `Main` to do it for them), and
## every one of them used to RESTATE the rule as `edge != SIDE_TOP`. A restatement is how a harness ends
## up green while testing the predicate this file used to have — so they call this instead, and moving the
## rule moves it for them too.
##
## Degrades to `false` — i.e. to insetting, the status quo — on a missing collaborator or a stale probe,
## which is the safe direction: the failure mode of a wrong `false` is the clipping this exists to fix,
## while a wrong `true` is a card drawn through the HUD's columns.
static func band_dock_overlays_hud(edge: int, size: float, hud_layer: Node, panel: Node) -> bool:
    if edge == SIDE_TOP:
        return true
    if edge != SIDE_BOTTOM or hud_layer == null or panel == null:
        return false
    if not hud_layer.has_method("bottom_chrome_parks_for") \
            or not hud_layer.has_method("bottom_chrome_rail_width") \
            or not hud_layer.has_method("left_column_ceiling") \
            or not hud_layer.has_method("right_column_ceiling") \
            or not panel.has_method("affords_wide_shell_with_bounds"):
        return false
    # (1) The bar has to have LEFT the strip. Until the chrome parks in the card's rail, `BottomBar` is
    #     still in the row and the card would be drawn straight over the minimap — which is the case for a
    #     collapsed panel (46px), a hidden one, and a window too short to hold the chrome stack.
    if not bool(hud_layer.call("bottom_chrome_parks_for", edge, size)):
        return false
    # (2) …and the card has to be able to pay for the columns it would then have to clear.
    #
    #     **THE CEILINGS, NOT THE RESERVATIONS** (`Hud.right_column_ceiling`). The card is placed
    #     against what the columns OCCUPY (`lateral_column_widths`, `max(authored, live)`), so a bound
    #     here that a live readout can exceed makes this answer "afford" for a card that then cannot —
    #     the HUD keeps its strip and the card collapses to the tabbed shell, i.e. the trade this rule
    #     exists to refuse, taken silently. Measured with the reservations: a 75px band of window
    #     widths (2215-2289) in which every bottom dock did exactly that. A ceiling is the only bound
    #     that is BOTH safe against live content and free of the cycle a live read would reopen.
    return bool(panel.call("affords_wide_shell_with_bounds",
        float(hud_layer.call("left_column_ceiling")),
        float(hud_layer.call("right_column_ceiling")),
        float(hud_layer.call("bottom_chrome_rail_width", edge, size))))

## **ONE RESERVER'S STRIP, PUBLISHED TO THE HUD ACROSS BOTH REGISTRIES — AND THEY ARE COMPLEMENTS.**
## `overlays` is `band_dock_overlays_hud`'s verdict; this is what that verdict MEANS to the HUD, and
## it is a `static` beside it for the same reason that one is: the offline harnesses fan a reservation
## out by hand, and a harness that publishes half of this is a harness that renders a card the live
## client bounds (and vice versa).
##
## - **`set_reserved_inset`** — space TAKEN. `LayoutRoot` shrinks, so the HUD's containers reflow
##   beside the strip and every docked card is drawn under it for free.
## - **`set_overlay_inset`** — pixels COVERED. Withheld from the first registry, the strip is still
##   there: the band card stands in it and the HUD's containers simply draw through it, which is the
##   whole content of the exemption. But a FREE-FLOATING card is not laid out by a container — it
##   places itself by arithmetic against `FloatingRoom` — so it is the one surface that is not drawn
##   underneath, and with neither registry naming the strip it is drawn straight THROUGH the panel.
##   Reported in play: the Production overlay sliced mid-row by a BOTTOM-docked Band/City
##   panel. This is the event bar's case reached from the opposite direction, so it takes the event
##   bar's registry.
##
## Exactly one of the two is ever charged, so a strip can never be counted twice, and the rule stays
## `band_dock_overlays_hud`'s alone. **The published depth is absolute from the screen edge, as the
## overlay registry requires**: only a HORIZONTAL band dock ever reaches the overlay branch, and the
## sole reservers that could displace one inboard (`RESERVER_PRIORITY`) are the two LEFT-edge dev
## surfaces, so a horizontal dock's `_edge_offset` is 0 whenever `size` is published here.
static func push_hud_strip(hud_layer: Node, id: StringName, edge: int, size: float,
        overlays: bool) -> void:
    if hud_layer == null:
        return
    if hud_layer.has_method("set_reserved_inset"):
        hud_layer.call("set_reserved_inset", id, edge, 0.0 if overlays else size)
    if hud_layer.has_method("set_overlay_inset"):
        hud_layer.call("set_overlay_inset", id, edge, size if overlays else 0.0)

## Tell the Band panel which HUD columns its card must keep clear of.
##
## Only an edge where the HUD does NOT yield needs them, so this asks `_reserver_overlays_hud` rather
## than testing the edge itself: where the HUD moves out of the strip the card has the whole row and the
## bounds are 0, and where it stays put the card has to be told that the leftmost `left_column_width()`
## and the rightmost `right_column_width()` are spoken for — otherwise a 34-source band's 1570px card
## lands straight through the readouts in a 1920px strip. A band with NO sources makes a narrow card with
## room to spare, which is exactly why the exemption alone LOOKS complete until you open a busy band.
##
## **The SIZE comes out of `_reservations`, not off the panel**, because that is the number the yield rule
## was evaluated against in `_apply_reservation` — re-deriving it here could answer the question with a
## size Main never published (`band-city-panel.md` → "A size the panel DRAWS but never PUBLISHES").
##
## **The widths are the columns' LIVE extents, not the HUD's authored minimums** — `lateral_column_widths`
## takes the greater of the two deliberately, and that is the OPPOSITE of the rule the event dock's own
## bound follows. The dock bounds an EDGE that must not jitter from turn to turn, so authored is right
## there and a column drawing wider merely overlaps it a little. This bound decides whether a CARD is
## drawn THROUGH the readouts: measured at 1920 they render 419px against a 344px authored minimum
## (the metrics line is longer than the minimum allows for), so an authored bound puts the card straight
## through them.
##
## **`band_dock_overlays_hud` MUST bound this from above, and it does so with a CEILING rather than by
## reading it.** That rule decides whether the HUD keeps its strip; the card is then placed against
## these live widths, so a rule whose bound this can exceed says "afford" for a card that cannot, and
## the shell collapses under a HUD that kept its columns. It cannot simply read this (the live term is
## what the rule's own output moves), so it reads `Hud.right_column_ceiling` — a constant no live
## readout can exceed — which makes it conservative rather than merely different.
##
## Live widths MOVE in ordinary play — the metrics line grows as its numbers gain digits, `L`/`V`/`R`
## toggle right-dock cards — which is why this is re-pushed per snapshot from `_apply_snapshot` as well
## as from `_apply_reservation`: the reservation alone changes only on dock/collapse/hide/resize, and a
## bound sampled only there goes stale while the card keeps being placed against it.
func _update_band_panel_lateral_bounds() -> void:
    if band_city_panel == null or not band_city_panel.has_method("set_lateral_bounds"):
        return
    if hud == null or not hud.has_method("lateral_column_widths"):
        return
    var edge: int = int(band_city_panel.call("get_dock")) if band_city_panel.has_method("get_dock") else SIDE_LEFT
    var reserved: Dictionary = _reservations.get(BAND_PANEL_RESERVER, {})
    var size: float = float(reserved.get("size", 0.0))
    if not _reserver_overlays_hud(BAND_PANEL_RESERVER, edge, size):
        band_city_panel.call("set_lateral_bounds", 0.0, 0.0)
        return
    var bounds: Vector2 = band_panel_lateral_bounds(edge, size, hud)
    band_city_panel.call("set_lateral_bounds", bounds.x, bounds.y)

## **WHAT THE CARD MUST KEEP CLEAR OF, AS `(leading, trailing)`** — the columns' live widths, with the
## LEADING term dropped wherever that column is not actually THERE at the strip's height.
##
## **A `static` beside `band_dock_overlays_hud` for the same reason that one is**: the offline harnesses
## fan a reservation out by hand, and a harness that restates this rule renders a card the live client
## bounds differently (and vice versa).
##
## ⛔ **THE LEADING TERM WAS THE COLUMN'S WIDTH CHARGED AT A HEIGHT THE COLUMN IS EMPTY AT, AND IT COST
## A FEATURE.** `BandCityPanel._rail_split` gates the bottom dock's chrome on
## `viewport − split_span − leading >= wide_shell_min_width()`; with the leading term at its authored
## **360** that needs **2012px**, so a 2000px monitor stacked the minimap and the turn orb at one end and
## the split *did not exist on the hardware it was built for*. What is at the leading end of a bottom
## dock's row is not the left column — it is whatever the left column PAINTS there, and measured on a
## 1920x1080 bottom dock its one card stops at **224** against a strip whose top edge is **662**. The
## region spans the row; the card does not. `Hud.left_column_content_reach` is the drawn-content read,
## and it is the same distinction `348e5c09` got the wrong side of on the trailing column.
##
## **IT IS LIVE, NOT A WORST CASE, AND IT HAS TO BE.** The left column keeps its full height on a bottom
## dock deliberately (`_update_right_column_bottom_clearance` — only the RIGHT column yields), so a tile
## card really may descend into the strip; where it does, the bound comes straight back and the row
## stacks. The threshold is 438px away from the shipped card's reach, so this is a subject-scale change
## and not a flicker.
##
## **ONLY THE BOTTOM EDGE ASKS IT.** On a TOP dock the strip is at the top of the window and the left
## column's content STARTS there, so the column is always in the card's band and the question has one
## answer; asking it there would zero a bound that is genuinely owed.
##
## **THE TRAILING TERM IS NOT TREATED THE SAME WAY HERE, and must not be** — the panel already drops it
## for a bottom dock in `BandCityPanel._trailing_bound_for`, because that column is FORCED clear of the
## strip by `set_right_column_bottom_clearance` rather than merely observed to be. One decision per
## column, each where its reason lives.
static func band_panel_lateral_bounds(edge: int, size: float, hud_layer: Node) -> Vector2:
    if hud_layer == null or not hud_layer.has_method("lateral_column_widths"):
        return Vector2.ZERO
    var columns: Vector2 = hud_layer.call("lateral_column_widths")
    if edge != SIDE_BOTTOM or not hud_layer.has_method("left_column_content_reach"):
        return columns
    var strip_top: float = hud_layer.get_viewport().get_visible_rect().size.y - size
    if float(hud_layer.call("left_column_content_reach")) <= strip_top:
        # Nothing is painted in the column at the strip's height, so there is nothing there to clear.
        return Vector2(0.0, columns.y)
    return columns

## Tell the HUD how far above the window's bottom edge its RIGHT column must stop.
##
## **The other half of the conditional inset, and the half `set_reserved_inset` structurally cannot
## do.** When the HUD keeps a BOTTOM band dock's strip, `DockRowController` has parked the minimap,
## the zoom rail and the turn orb into the card's chrome rail — which is pinned FLUSH to the screen's
## trailing edge, the corner the right dock's own cards occupy. Measured on a 2560×1080 canvas: the
## Telling card at its page cap, the Victory card and an 11-row Terrain Types legend put the right
## dock's content at y 170→1151 against a strip whose top edge is 720, so the legend card alone lands
## 334px inside the parked chrome. It is not a hypothetical future card; `L` and `V` reach it today.
##
## **Only the RIGHT column yields, and that asymmetry is the point.** The LEFT column has nothing in
## that strip — the band card is centred and holds clear of it — and its full height across the whole
## window IS the defect the conditional inset exists to fix, so a bottom inset on `LayoutRoot` (which
## shortens both columns, `Hud.set_reserved_inset`) would undo that fix to close this one.
##
## Same shape as `_update_band_panel_lateral_bounds`: the SIZE comes out of `_reservations`, because
## that is the number the yield rule was evaluated against, and the verdict is asked of
## `_reserver_overlays_hud` rather than restated — a clearance applied where the HUD has already
## yielded would charge the column twice for one strip.
func _update_right_column_bottom_clearance() -> void:
    if hud == null or not hud.has_method("set_right_column_bottom_clearance"):
        return
    var edge: int = SIDE_LEFT
    if band_city_panel != null and band_city_panel.has_method("get_dock"):
        edge = int(band_city_panel.call("get_dock"))
    var reserved: Dictionary = _reservations.get(BAND_PANEL_RESERVER, {})
    var size: float = float(reserved.get("size", 0.0))
    var keeps_the_strip: bool = edge == SIDE_BOTTOM \
        and _reserver_overlays_hud(BAND_PANEL_RESERVER, edge, size)
    hud.call("set_right_column_bottom_clearance", size if keeps_the_strip else 0.0)

## The Band panel's leading offset = Σ sizes of all lower-priority reservers currently on the SAME
## edge as the Band panel (today just the Inspector when both dock left; 0 otherwise). Recomputed
## on every reservation change, so the panel tracks the Inspector's show/hide + live drag-resize.
func _update_band_panel_edge_offset() -> void:
    if band_city_panel == null or not band_city_panel.has_method("set_edge_offset") or not band_city_panel.has_method("get_dock"):
        return
    var band_edge: int = int(band_city_panel.call("get_dock"))
    var band_priority: int = int(RESERVER_PRIORITY.get(BAND_PANEL_RESERVER, 0))
    var offset: float = 0.0
    for other_id in _reservations:
        if other_id == BAND_PANEL_RESERVER:
            continue
        var r: Dictionary = _reservations[other_id]
        if int(r.get("edge", -1)) != band_edge:
            continue
        if int(RESERVER_PRIORITY.get(other_id, 0)) < band_priority:
            offset += float(r.get("size", 0.0))
    band_city_panel.call("set_edge_offset", offset)

## The event dock's counterpart to `_update_band_panel_edge_offset`, on the OTHER axis.
##
## The bar is top/bottom only, so every `SIDE_LEFT` / `SIDE_RIGHT` reserver is a full-height column
## the bar must live BESIDE rather than across: it starts to the right of whatever is docked left and
## finishes to the left of whatever is docked right. Sums the per-edge totals and hands the pair
## over. Every reserver counts — the dock is not one of them, so there is nothing to exclude.
##
## **A RESERVATION IS ONLY HALF THE BOUND.** The HUD's own side columns — the left dock, and on the
## right the dock plus the top-bar readout block — are not reservers, so bounding against
## reservations alone still drew the bar over `Turn N` / `Units` / `Pop`. They live INSIDE whatever
## strip the docks reserved, so the two terms ADD rather than compete: `reservation + column`. Both
## column widths are AUTHORED (`Hud.left_column_width` / `right_column_width` read
## `custom_minimum_size.x` off the scene), so the bar's edges are a function of constants and cannot
## move when the player selects a tile or a metric gains a digit.
##
## **This is not `RESERVER_PRIORITY`.** That orders reservers stacked ALONG one shared edge, and the
## dock is not in it at all — it reserves nothing. This is the cross axis, where there is no stacking
## question — a vertical column simply takes room the horizontal bar may not use. Conflating the two
## is the easy mistake: priority would never have fixed this, because TOP and LEFT are not co-edge and
## `_update_band_panel_edge_offset` correctly ignores each other's edges.
func _update_event_dock_insets() -> void:
    if event_dock == null or not event_dock.has_method("set_perpendicular_insets"):
        return
    var left: float = 0.0
    var right: float = 0.0
    for other_id in _reservations:
        var r: Dictionary = _reservations[other_id]
        match int(r.get("edge", -1)):
            SIDE_LEFT:
                left += float(r.get("size", 0.0))
            SIDE_RIGHT:
                right += float(r.get("size", 0.0))
    if hud != null and hud.has_method("left_column_width"):
        left += float(hud.call("left_column_width"))
    if hud != null and hud.has_method("right_column_width"):
        right += float(hud.call("right_column_width"))
    event_dock.call("set_perpendicular_insets", left, right)

## The event dock's counterpart to `_update_band_panel_edge_offset`, on the bar's OWN axis: Σ sizes of
## every reserver currently on the SAME edge the bar is docked to (in practice the Band panel when
## both are top or both are bottom; 0 otherwise). The bar is then drawn just past them, so the panel
## keeps the screen edge and the strip sits BELOW it on a top dock / ABOVE it on a bottom one.
##
## **EVERY reserver on that edge counts — there is no priority test here, and that is deliberate.**
## `_update_band_panel_edge_offset` needs one because the Band panel is itself a reserver and has to
## know which co-edge reservers sit inboard of it. The dock is not a reserver at all: it occupies no
## strip, so nothing can ever stack against it and it is by construction the INNERMOST thing on its
## edge. Adding it to `RESERVER_PRIORITY` would be the reflex mistake — it would reintroduce the
## full-width reservation that shipped black bars either side of a centre-bounded strip.
##
## Fed from two places, and it needs both: `_apply_reservation` (a co-edge panel arriving, moving,
## collapsing or hiding) and `dock_changed` (the bar itself moving to the other edge, which changes
## which reservers it must clear).
func _update_event_dock_edge_offset() -> void:
    if event_dock == null or not event_dock.has_method("set_edge_offset") or not event_dock.has_method("get_dock"):
        return
    var dock_edge: int = int(event_dock.call("get_dock"))
    var offset: float = 0.0
    for other_id in _reservations:
        var r: Dictionary = _reservations[other_id]
        if int(r.get("edge", -1)) != dock_edge:
            continue
        offset += float(r.get("size", 0.0))
    event_dock.call("set_edge_offset", offset)

func _on_inspector_reserved_width_changed(width: float) -> void:
    _apply_reservation(&"inspector", SIDE_LEFT, width)

## THE WORKBENCH — the designer surface (`.claude/rules/client/workbench.md`), hosted on its own
## CanvasLayer above the Inspector's and hidden at startup exactly like it: a dev surface that opened
## itself on every launch would cost the player half the map to close.
##
## It is BUILT HERE rather than instanced from a scene because `WorkbenchShell` has no `.tscn` — the
## surface assembles its own chrome, which is what lets a page arrive without a scene edit.
func _connect_workbench() -> void:
    if workbench_layer == null or workbench != null:
        return
    workbench_layer.layer = WORKBENCH_LAYER
    workbench = WorkbenchShell.new()
    workbench.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
    workbench.offset_right = WorkbenchVocab.SURFACE_WIDTH
    workbench_layer.add_child(workbench)
    workbench.reserved_width_changed.connect(_on_workbench_reserved_width_changed)
    workbench.set_services(_workbench_services())
    workbench.set_command_connected(command_client != null)
    # Hidden at startup — and the reservation seeded from what a hidden surface reserves (0), so the
    # map starts with the whole viewport rather than a strip it can never reclaim.
    workbench.set_panel_visible(false)
    _apply_reservation(WORKBENCH_RESERVER, SIDE_LEFT, workbench.reserved_width())

## The capabilities the Workbench's pages are lent, by name (`WorkbenchVocab.SERVICE_*`).
##
## **A new page needing a new capability adds a row HERE and reads it by name there** — the shell
## carries this dictionary without reading a single entry, so nothing in between has to change. That
## is the property the whole services indirection exists for; passing these as positional arguments
## is what made the previous version need a shell edit per capability.
func _workbench_services() -> Dictionary:
    return {
        WorkbenchVocab.SERVICE_SEND_COMMAND: Callable(self, "_workbench_send_command"),
        WorkbenchVocab.SERVICE_APPEND_LOG: Callable(self, "_workbench_append_log"),
        WorkbenchVocab.SERVICE_NEW_GAME: Callable(self, "_workbench_new_game"),
        WorkbenchVocab.SERVICE_SCENARIO_REQUEST: Callable(self, "_workbench_scenario_request"),
        WorkbenchVocab.SERVICE_PICK_TILE: Callable(self, "_workbench_pick_tile"),
    }

## `scenario_request(kind, args, on_reply) -> bool` — one scenario verb over the query bridge. The reply
## reaches `on_reply` from `_pump_forecast_queries`; false when there is no server to ask.
func _workbench_scenario_request(kind: String, args: Dictionary, on_reply: Callable) -> bool:
    return scenario_host != null and scenario_host.request(kind, args, on_reply)

## `pick_tile(on_pick, on_cancel) -> bool` — arm the one-shot map pick (`_on_map_hex_for_pick` delivers
## it, Escape cancels it). False when there is no map to click.
func _workbench_pick_tile(on_pick: Callable, on_cancel: Callable = Callable()) -> bool:
    if scenario_host == null or map_view == null:
        return false
    return scenario_host.arm_pick(on_pick, on_cancel)

## A map hex click: delivers an armed Workbench tile pick. The click's normal selection has already run.
func _on_map_hex_for_pick(col: int, row: int, _terrain_id: int) -> void:
    if scenario_host != null:
        scenario_host.offer_hex(col, row)

## Send one Workbench command down the SAME transport every other client command uses. Answers
## whether it went, so a page can tell "sent" from "no server" — `_send_runtime_command` only warns.
func _workbench_send_command(line: String) -> bool:
    if inspector == null or not inspector.has_method("send_runtime_command"):
        return false
    var verb := line.get_slice(" ", 0)
    var result: Variant = inspector.call("send_runtime_command", line,
        WORKBENCH_COMMAND_MESSAGE % verb)
    return result is bool and result

## The surface's status log goes to the EVENT DOCK's System channel (`R`) — the client's existing
## "what just happened" surface, which is where the retired command feed's audience went. It routes
## through `_note_system_event`, so a client without the dock simply drops the line.
##
## **`KIND_SYSTEM`, not the command echo.** An Apply's "3 overrides sent" is not a receipt for a line
## the player typed; it is the surface reporting a state change it made on their behalf, and
## `HudEventVocab.IGNORED_KINDS` would swallow an echo outright. The command RECEIPTS the Workbench
## generates are separate and do take the echo default — see `_workbench_send_command`.
##
## The Workbench's own Logs page is registered but unbuilt; when it is built, this is the one row
## that moves.
func _workbench_append_log(text: String) -> void:
    _note_system_event(WORKBENCH_LOG_LABEL, text, false)

## Re-issue the CURRENT world's `new_game` line — the same preset/size/seed/profile this session
## launched with, so an override applies to a world the designer can compare against the last one.
## The reveal gate is not disturbed: the rebuild arrives as a higher world epoch like any other.
func _workbench_new_game() -> void:
    if _new_game_command.is_empty():
        return
    _send_runtime_command(_new_game_command["line"], _new_game_command["message"])

func _on_workbench_reserved_width_changed(width: float) -> void:
    _apply_reservation(WORKBENCH_RESERVER, SIDE_LEFT, width)

## THE TWO DEV SURFACES ARE MUTUALLY EXCLUSIVE, and it is a correctness rule, not tidiness. Both
## reserve SIDE_LEFT, so an open pair insets the map and HUD by the SUM of their widths (380 + 560)
## while the Workbench — on the higher CanvasLayer — draws only its own 560, leaving a wide strip of
## bare background and an Inspector that is invisible yet still reserving. Opening one closes the
## other, which is also the behaviour the shared reserver priority already assumed.
func _toggle_workbench_visibility() -> void:
    if workbench == null:
        return
    workbench.set_panel_visible(not workbench.is_panel_visible())
    # The inset update arrives via each surface's reserved_width_changed signal.
    if workbench.is_panel_visible() and _inspector_visible():
        inspector.call("set_panel_visible", false)

## Wire the dockable Band/City panel onto the slice-1 reservation fan-out and seed
## its initial reservation (mirrors the inspector: children _ready before us, so the
## panel's own startup emit is missed — we query its current dock + size here).
func _connect_band_city_panel() -> void:
    if band_city_panel == null:
        return
    if band_city_panel.has_signal("reservation_changed") and not band_city_panel.is_connected("reservation_changed", Callable(self, "_on_band_panel_reservation_changed")):
        band_city_panel.connect("reservation_changed", Callable(self, "_on_band_panel_reservation_changed"))
    # Inject the panel into the HUD (band detail relocates into it) and relay the cycler.
    if hud != null and hud.has_method("set_band_city_panel"):
        hud.call("set_band_city_panel", band_city_panel)
    if band_city_panel.has_signal("cycle_requested") and hud != null and hud.has_method("cycle_panel_band") and not band_city_panel.is_connected("cycle_requested", Callable(hud, "cycle_panel_band")):
        band_city_panel.connect("cycle_requested", Callable(hud, "cycle_panel_band"))
    if band_city_panel.has_signal("subject_activated") and hud != null and hud.has_method("focus_panel_band") and not band_city_panel.is_connected("subject_activated", Callable(hud, "focus_panel_band")):
        band_city_panel.connect("subject_activated", Callable(hud, "focus_panel_band"))
    # SECOND listener on the same reservation (issue #324): on a horizontal dock the HUD parks its
    # bottom-bar chrome into the panel's row. Order against `_on_band_panel_reservation_changed` does
    # not matter — the reflow reads only `(edge, size)`.
    if band_city_panel.has_signal("reservation_changed") and hud != null and hud.has_method("reflow_dock_row") and not band_city_panel.is_connected("reservation_changed", Callable(hud, "reflow_dock_row")):
        band_city_panel.connect("reservation_changed", Callable(hud, "reflow_dock_row"))
    if band_city_panel.has_method("get_dock") and band_city_panel.has_method("current_reservation_size"):
        var dock_edge := int(band_city_panel.call("get_dock"))
        var dock_size := float(band_city_panel.call("current_reservation_size"))
        _apply_reservation(&"band_panel", dock_edge, dock_size)
        # Seed the reflow too, so a session that boots already docked bottom reflows immediately
        # rather than waiting for the first dock change.
        if hud != null and hud.has_method("reflow_dock_row"):
            hud.call("reflow_dock_row", dock_edge, dock_size)

func _on_band_panel_reservation_changed(edge: int, size: float) -> void:
    _apply_reservation(&"band_panel", edge, size)

## Wire the event dock's CONTENT inlets — the HUD's own System notes, the HUD's band roster, the
## Inspector's console chatter — and seed the one geometry it does take, its perpendicular insets.
##
## **THERE IS NO RESERVATION TO FAN OUT.** Unlike the Band/City panel, the dock overlays the map and
## reserves nothing: it has no entry in `_reservations`, no row in `RESERVER_PRIORITY` (whose `0` is
## the Inspector's), and publishes neither `reservation_changed` nor `current_reservation_size()`, so
## nothing here touches `_apply_reservation`. What it does publish is `dock_changed` — which is the
## opposite direction and must not be mistaken for a reservation: it says where the bar WENT, so this
## side can re-measure what displaces it there. Both bounds are read FROM the reservers, never
## contributed to them — `_update_event_dock_insets` on the perpendicular axis,
## `_update_event_dock_edge_offset` on the bar's own.
func _connect_event_dock() -> void:
    if event_dock == null:
        return
    # The HUD's own client-side notes (a quick-hunt refusal, a knowledge unlock, an unanswered fork)
    # used to land in the command feed. They are System-channel events now, and the HUD relays them
    # rather than reaching for a panel it does not own.
    if hud != null and hud.has_signal("system_note_requested") and not hud.is_connected(
            "system_note_requested", Callable(self, "_on_system_note_requested")):
        hud.connect("system_note_requested", Callable(self, "_on_system_note_requested"))
    # THE DOCK NAMES A BAND THE WAY THE REST OF THE HUD DOES. An event label is composed sim-side
    # with no roster in reach, so it says `Band <BandId>` and repeats the id in the detail's `band=`
    # token; the display name lives on the cohort, which the HUD owns. So the HUD publishes the
    # id→name map and the dock does the substitution — the sim's label is never changed, and neither
    # surface reaches into the other.
    if hud != null and hud.has_signal("band_labels_changed") and not hud.is_connected(
            "band_labels_changed", Callable(self, "_on_band_labels_changed")):
        hud.connect("band_labels_changed", Callable(self, "_on_band_labels_changed"))
    # The Inspector's console chatter — connection state, a command sent or refused, a rollback.
    # A dropped command socket is something the player must be told, and the debug console is not
    # where they will see it.
    if inspector != null and inspector.has_signal("system_event") and not inspector.is_connected(
            "system_event", Callable(self, "_on_inspector_system_event")):
        inspector.connect("system_event", Callable(self, "_on_inspector_system_event"))
    # A dock chip moves the bar to the other horizontal edge, which changes WHICH reservers it has to
    # clear — so the offset has to be re-measured there. Nothing in `_apply_reservation` can see this:
    # no reservation changed, only the bar's own edge.
    if event_dock.has_signal("dock_changed") and not event_dock.is_connected(
            "dock_changed", Callable(self, "_on_event_dock_dock_changed")):
        event_dock.connect("dock_changed", Callable(self, "_on_event_dock_dock_changed"))
    # …and the OTHER direction on the same axis: how deep the bar is DRAWN, which the HUD hands to
    # its free-floating cards as a bound. Still not a reservation — nothing here calls
    # `_apply_reservation` and the HUD's own layout does not move — see `_on_event_dock_occupancy_changed`.
    if event_dock.has_signal("occupancy_changed") and not event_dock.is_connected(
            "occupancy_changed", Callable(self, "_on_event_dock_occupancy_changed")):
        event_dock.connect("occupancy_changed", Callable(self, "_on_event_dock_occupancy_changed"))
    # The dock's one PER-ROW signal: the `Work tab` link on a cut, dropped or narrowed labor row.
    if event_dock.has_signal("band_work_tab_requested") and not event_dock.is_connected(
            "band_work_tab_requested", Callable(self, "_on_event_dock_band_work_tab_requested")):
        event_dock.connect("band_work_tab_requested",
            Callable(self, "_on_event_dock_band_work_tab_requested"))
    # The army-sighted row's `Attack` button: open the HUD's unit picker for that army.
    if event_dock.has_method("set_place_known"):
        event_dock.call("set_place_known", func(token: String) -> bool: return bool(_hud_invoke("source_place_known", [token])))
    if event_dock.has_signal("source_place_requested") and not event_dock.is_connected(
            "source_place_requested", Callable(self, "_on_event_dock_source_place_requested")):
        event_dock.connect("source_place_requested", Callable(self, "_on_event_dock_source_place_requested"))
    if event_dock.has_signal("army_attack_requested") and not event_dock.is_connected(
            "army_attack_requested", Callable(self, "_on_event_dock_army_attack_requested")):
        event_dock.connect("army_attack_requested", Callable(self, "_on_event_dock_army_attack_requested"))
    # A dead leader's or an overrun headquarters' `Show`.
    if event_dock.has_signal("leader_place_link_requested") and not event_dock.is_connected(
            "leader_place_link_requested", Callable(self, "_on_event_dock_leader_place_link_requested")):
        event_dock.connect("leader_place_link_requested",
            Callable(self, "_on_event_dock_leader_place_link_requested"))
    if event_dock.has_signal("army_event_link_requested") and not event_dock.is_connected(
            "army_event_link_requested", Callable(self, "_on_event_dock_army_event_link_requested")):
        event_dock.connect("army_event_link_requested",
            Callable(self, "_on_event_dock_army_event_link_requested"))
    # Seed BOTH bounds: nothing else will, since the dock never enters `_apply_reservation`'s fan-out.
    # Wiring runs after `_connect_band_city_panel`, so the reservers are already in `_reservations`.
    _update_event_dock_insets()
    _update_event_dock_edge_offset()
    # …and the occupancy, for the same reason ONE step earlier: the dock emits it from its own
    # `_ready`, which runs BEFORE this parent's, so the first emission is gone by the time the
    # connect above happens. Seeded from the panel rather than re-derived here — the depth is its
    # geometry, not ours.
    _push_event_dock_occupancy()

## The bar changed edge; re-measure what displaces it on the new one. The edge is carried on the
## signal for legibility, but `_update_event_dock_edge_offset` re-reads it from the panel — one
## reader of `get_dock()`, so the offset can never be computed against a stale edge.
func _on_event_dock_dock_changed(_edge: int) -> void:
    _update_event_dock_edge_offset()

## **THE BAR COVERS PIXELS; IT STILL TAKES NO SPACE.** The HUD's free-floating cards place
## themselves by arithmetic against a rect rather than by a container, so they are the one kind of
## surface that cannot simply be drawn under the bar — hence `Hud.set_overlay_inset`, which shrinks
## THAT rect and nothing else. It is deliberately not `_apply_reservation`: routing the bar through
## the reservation fan-out would inset the map and the whole HUD layout, which is precisely the
## decision `event-dock.md` records as made the other way.
func _on_event_dock_occupancy_changed(edge: int, extent: float) -> void:
    if hud == null or not hud.has_method("set_overlay_inset"):
        return
    hud.call("set_overlay_inset", EVENT_DOCK_OVERLAY, edge, extent)

func _push_event_dock_occupancy() -> void:
    if event_dock == null or not event_dock.has_method("occupied_extent") \
            or not event_dock.has_method("get_dock"):
        return
    _on_event_dock_occupancy_changed(
        int(event_dock.call("get_dock")), float(event_dock.call("occupied_extent")))

func _on_band_labels_changed(labels: Dictionary) -> void:
    _event_dock_invoke("set_band_labels", [labels])

## The dock's `Go there` link on a source-related warn-off row: the HUD resolves the place (a herd's is where it stands).
func _on_event_dock_source_place_requested(token: String) -> void:
    _hud_invoke("show_source_place", [token])

## The dock's `Attack` button on an army-sighted row: the HUD opens the order of battle in attack mode.
func _on_event_dock_army_attack_requested(enemy_unit: int, near_unit: int, near_band: int) -> void:
    _hud_invoke("show_attack_mode", [enemy_unit, near_unit, near_band])

func _on_event_dock_leader_place_link_requested(post: String, place_id: int, leader_id: int) -> void:
    _hud_invoke("show_leader_place", [post, place_id, leader_id])

func _on_event_dock_army_event_link_requested(unit_id: int, hex: Vector2i) -> void:
    if hex.x >= 0:
        if map_view != null and map_view.has_method("focus_and_select_tile"):
            map_view.focus_and_select_tile(hex.x, hex.y)
        return
    _hud_invoke("show_army_unit", [unit_id])

## The dock's `Work tab` link, relayed to the HUD. **The band arrives as the sim's durable `band_id`**
## — the dock's only handle on a band is an event's `band=` detail token — and the roster join onto
## the client-local entity happens in `HudLayer.show_band_work_tab`, which is where the roster is.
func _on_event_dock_band_work_tab_requested(band_id: int) -> void:
    _hud_invoke("show_band_work_tab", [band_id])

## The HUD's own client-side notes — today only `TurnOrbController`'s unanswered fork. A note on this
## path is a fault or a state change the player is owed, so it states no kind (the `system` default)
## and posts as an ALERT: a routine note sits under the dock's default detail floor and is never
## seen, which is how the fog-off notice read as silent in playtest (#1137).
func _on_system_note_requested(label: String, detail: String) -> void:
    _note_system_event(label, detail, true)

func _on_inspector_system_event(label: String, detail: String, alert: bool, kind: String) -> void:
    _note_system_event(label, detail, alert, kind)

func _note_system_event(label: String, detail: String, alert: bool,
        kind: String = HudEventVocab.KIND_SYSTEM) -> void:
    if event_dock != null and event_dock.has_method("note_system"):
        event_dock.call("note_system", label, detail, alert, kind)

## `R` toggles the event dock — the hotkey the retired left-dock command feed used to own, and the
## persisted `command_feed_suppressed` preference migrates onto the dock's own `suppressed` key.
func _toggle_event_dock_visibility() -> void:
    if event_dock != null and event_dock.has_method("toggle_suppressed"):
        event_dock.call("toggle_suppressed")

func _toggle_victory_visibility() -> void:
    if hud == null:
        return
    if hud.has_method("toggle_victory"):
        _hud_invoke("toggle_victory")

# FOG OF WAR IS SERVER-AUTHORITATIVE. The sim owns `fog_enabled` on its config — it gates BOTH the
# visibility raster and the herd display list, which is the point: with fog off the fauna the filter
# used to drop are now genuinely sent, so the Fauna tab shows them without any client-side special
# case. The client is therefore NOT an authority. One direction only:
#
#     preference (ClientSettings) → `set_fog` command → server → snapshot `fog_enabled` → render
#
# `F` and the Options checkbox are the SAME state because both write only the preference. The client
# never flips its render flag on its own; it waits for the snapshot to say so. Nothing may write
# `ClientSettings` FROM a snapshot — that would close the loop into an echo.

# The last `fog_enabled` the server reported, or UNKNOWN before the first snapshot carries it. This
# is the resend guard: a `set_fog` goes out only when the preference DISAGREES with it, so the
# `ClientSettings.changed` handler and the per-snapshot reconcile can't ping-pong.
const FOG_SERVER_STATE_UNKNOWN := -1
const FOG_SERVER_STATE_OFF := 0
const FOG_SERVER_STATE_ON := 1
var _fog_server_state: int = FOG_SERVER_STATE_UNKNOWN
# The value the last `set_fog` asked for, or UNKNOWN when nothing is outstanding. The second guard: a
# disagreement is SENT ONCE and not re-sent off every snapshot. The server refuses `set_fog off` while
# another seat is occupied and says nothing back (a runtime command has no reply), so a disagreement
# can be permanent — and re-sending on every frame was a loop with the server's republish (#1137).
# Cleared when the server agrees, when the player changes the preference, and at a world boundary, so
# a persisted "fog off" is still carried once into every new world.
var _fog_sent_state: int = FOG_SERVER_STATE_UNKNOWN

## `F` — flip the PREFERENCE, nothing else. `_on_client_settings_changed` turns it into a command.
## The one exception: turning fog OFF while the server has said it will refuse leaves the preference
## alone and tells the player why, so the key is never a silent no-op.
func _toggle_fow_overlay() -> void:
    if ClientSettings.fog_of_war_enabled and not ClientSettings.fog_off_allowed:
        # ALERT, not routine: a routine note sits under the dock's default floor, so the player who
        # pressed F would see nothing at all — the very silence this notice exists to end.
        _note_system_event(FOG_OFF_REFUSED_MESSAGE, "", true, HudEventVocab.KIND_SYSTEM)
        return
    ClientSettings.set_fog_of_war_enabled(not ClientSettings.fog_of_war_enabled)

## The player asked again, so an earlier send no longer stands for this request.
func _on_client_settings_changed() -> void:
    _fog_sent_state = FOG_SERVER_STATE_UNKNOWN
    _push_fog_preference()

## Send `set_fog` iff the preference disagrees with the server's last reported state AND that value
## has not already been asked for. Silent before the first snapshot (nothing to disagree with) and
## silent with no connection — on the landing menu the preference just persists, and the reconcile in
## `_sync_fog_of_war` sends it once a world loads.
func _push_fog_preference() -> void:
    var desired: bool = ClientSettings.fog_of_war_enabled
    if _fog_server_state == FOG_SERVER_STATE_UNKNOWN:
        return
    if desired == (_fog_server_state == FOG_SERVER_STATE_ON):
        _fog_sent_state = FOG_SERVER_STATE_UNKNOWN
        return
    # A known refusal is not worth a send: the server would drop it without a word.
    if not desired and not ClientSettings.fog_off_allowed:
        return
    var desired_state: int = FOG_SERVER_STATE_ON if desired else FOG_SERVER_STATE_OFF
    if _fog_sent_state == desired_state:
        return
    # Marked only once the line LEFT: a send that never reached the socket is retried next snapshot.
    if _send_runtime_command(
        "set_fog %s" % ("on" if desired else "off"),
        "Fog of war %s." % ("enabled" if desired else "disabled")
    ):
        _fog_sent_state = desired_state

## Snapshot → render. The ONLY caller of `set_fow_enabled` in the live client (the offline
## `tools/map_preview` and `tools/blend_probe` harnesses still drive it directly, which is why it
## stays a public setter). A missing key means an older server: assume fog on.
## Then RECONCILE: if the server disagrees with the persisted preference, send `set_fog` once. That
## is what carries "I play with fog off" across `new_game` into a freshly generated world, and it is
## idempotent — the next snapshot agrees and the guard above goes quiet. A send the server REFUSED
## (fog off with a second seat occupied) leaves the disagreement standing, and `_fog_sent_state` is
## what keeps that from becoming one `set_fog` per frame.
## The DELTA guard is defensive, not currently exercised: the native decoder resolves `fog_enabled`
## from its own cached `Option` and so always emits the key. It is here because the failure mode if
## that ever stops holding is nasty and silent — on a delta an absent key means "unchanged", not
## "fog on", and taking the default there would strobe the fog back on every turn.
## `fog_off_allowed` is read first, with the same delta rule (absent = unchanged). When it turns true
## again the send guard is cleared, so a fog-off preference refused while shared is asked once more
## now that the player is alone.
func _sync_fog_of_war(snapshot: Dictionary, is_delta: bool) -> void:
    if not (is_delta and not snapshot.has("fog_off_allowed")):
        var was_allowed: bool = ClientSettings.fog_off_allowed
        ClientSettings.set_fog_off_allowed(bool(snapshot.get("fog_off_allowed", true)))
        if ClientSettings.fog_off_allowed and not was_allowed:
            _fog_sent_state = FOG_SERVER_STATE_UNKNOWN
    if is_delta and not snapshot.has("fog_enabled"):
        return
    var enabled: bool = bool(snapshot.get("fog_enabled", true))
    _fog_server_state = FOG_SERVER_STATE_ON if enabled else FOG_SERVER_STATE_OFF
    if map_view != null and map_view.has_method("set_fow_enabled"):
        map_view.call("set_fow_enabled", enabled)
    _push_fog_preference()

## Put one composed forecast question on the command socket. Injected into the HUD's `ForecastQuery`
## as its sender; `true` means the frame reached the socket, never that it was answered.
func _send_query(request_id: int, ask: Dictionary) -> bool:
    if command_client == null:
        return false
    return command_client.send_query(request_id, ask)

## Put the seat claim on the command connection. Injected into `SeatClaim` as its sender; `true` means
## the ask reached the bridge, never that the seat was granted.
func _claim_seat(faction_id: int, request_id: int) -> bool:
    if command_client == null:
        return false
    return command_client.claim_seat(faction_id, request_id)


## The seat is ours: every faction-bearing command this client sends will now be obeyed. Nothing is
## shown — a working game is the expected state and does not deserve a notification — but it IS logged,
## because a grant that never arrives is otherwise indistinguishable from one that did.
## **…and it is what the snapshot stream needs.** Frames are addressed per seat, so opening the stream
## is part of being seated, not a separate boot step: see `_open_snapshot_stream`.
func _on_seat_seated(faction_id: int, seat_token: int) -> void:
    print("[Seat] faction %d seated on the command connection (token %s)." % [faction_id, SnapshotStream.SEAT_TOKEN_LOG_REDACTION])
    _open_snapshot_stream(seat_token)
    if not _seat_refusal_reported:
        return
    # The link reconnected and got the seat back. The alert that said otherwise is now false, so the
    # same channel that raised it retracts it — and the overlay, if the player is still on it, goes
    # back to saying what is actually happening.
    _seat_refusal_reported = false
    _note_system_event(SEAT_RECOVERED_MESSAGE, "", false, HudEventVocab.KIND_SYSTEM)
    if loading_overlay != null and loading_overlay.visible:
        _set_loading_overlay_text(LOADING_OVERLAY_TEXT)


## **OPEN (OR RE-OPEN) THE SNAPSHOT STREAM FOR THE SEAT WE NOW HOLD.**
##
## The stream's first bytes are `seat_token`, and the server delivers a frame only to the connections
## whose token resolves to the seat that frame was captured for — so this cannot run before the claim
## is answered, and a stream holding a **stale** token is a live socket that receives nothing at all.
##
## **A re-grant with a new token therefore replaces the socket.** The seat belongs to the command
## CONNECTION, so when the seated link reconnects it re-claims and the server mints a new id: the old
## token now names a connection the server has forgotten, and every later frame would be addressed
## past us. Tearing the stream down and greeting again with the new token is the only repair; the same
## call is idempotent when the token has not changed, so a repeated grant costs nothing.
##
## The baseline is then re-asked for, because the socket that comes back has missed whatever was
## published while it was down — `resync` is exactly the "republish a full world" verb `_tick_resync`
## already owns, including its unanswered-retry clock. Pre-reveal there is nothing to resync onto and
## the world request's own retry covers it, so it is only sent once a world has been shown.
func _open_snapshot_stream(seat_token: int) -> void:
    if snapshot_loader == null:
        return
    if seat_token == _stream_seat_token and snapshot_loader.is_streaming():
        return
    var replacing := _stream_seat_token != SnapshotStream.NO_SEAT_TOKEN
    if replacing:
        print("[Seat] snapshot stream token changed (a fresh seat token was granted); reconnecting the stream.")
        snapshot_loader.disable_stream()
    _stream_seat_token = seat_token
    var err: Error = snapshot_loader.enable_stream(_stream_host, _stream_port, seat_token)
    if err != OK:
        # Stay in the loading state — there is no mock fallback. Nothing retries a refused connect,
        # so this is terminal for the session, and saying so is the whole of the handling.
        _stream_seat_token = SnapshotStream.NO_SEAT_TOKEN
        push_warning("Godot client: unable to connect to snapshot stream (error %d); holding loading screen." % err)
        return
    if replacing and _world_revealed:
        _request_stream_baseline()


## Ask the server to republish a full world onto a stream socket that has just been replaced.
##
## Piggybacks on the `resync` bookkeeping rather than adding a second one: arming
## `_resync_pending_accum` is what makes `_tick_resync` chase the answer, and an already-outstanding
## resync needs no second ask. **A session that has already concluded the server holds no world asks
## nothing** — the stream re-opening is not new evidence about the world (see `_abandon_resync`).
func _request_stream_baseline() -> void:
    if _resync_pending_accum >= 0.0 or _resync_abandoned:
        return
    _ask_for_resync(STREAM_REOPEN_RESYNC_MESSAGE)


## **THE SEAT IS NOT OURS, AND THIS IS THE ONE PLACE THE PLAYER LEARNS IT.**
##
## Two surfaces, because the answer can land on either side of the world reveal:
##   * the **event dock's System channel**, as an ALERT — the client's standing surface for a fault the
##     player did not cause (the same channel a dropped command socket and a `resync` report on), and
##     the only one still there once the game is running;
##   * the **loading overlay**, while it is still up, re-worded exactly as a refused load re-words it.
##     "Generating world…" is a lie when the world that appears will not take your orders, and the
##     overlay is what the player is looking at.
##
## Deliberately NOT a modal: the client cannot fix this and neither can the player, and a dialog would
## only take away the one thing left — reading the map of a game they cannot command.
func _on_seat_refused(faction_id: int, error: String) -> void:
    var reason := SeatClaim.error_prose(error)
    push_warning("seat claim for faction %d refused: %s" % [faction_id, error])
    _seat_refusal_reported = true
    # **BEFORE THE REVEAL THERE IS NO RUN TO STAY IN.** The two surfaces below are the right ones for a
    # seat lost mid-game; pre-reveal they amount to one sentence centred on a black rectangle with
    # nothing to press, so the player goes back to the screen that owns starting a run instead.
    if not _world_revealed:
        # **THE UNREACHABLE CASE BORROWS THE SHELL'S OWN SENTENCE** (`MenuShell.NOTICE_NO_SERVER`),
        # because the landing screen raises that same line for itself whenever its capacity ask cannot
        # reach a server: one constant is what makes the player see ONE box rather than two saying the
        # same thing, and it is what lets a server coming up clear both at once. The other refusals are
        # not "could not connect" — a seat held by another player, a server running a different game —
        # so each keeps its own one-sentence prose.
        _return_to_landing(MenuShell.NOTICE_NO_SERVER
            if error == SeatClaim.ERROR_TRANSPORT else reason)
        return
    _note_system_event(SeatClaim.REFUSED_HEADLINE, reason, true, HudEventVocab.KIND_SYSTEM)
    if loading_overlay != null and loading_overlay.visible:
        _set_loading_overlay_text(reason)


## **GO BACK TO THE LANDING SCREEN, CARRYING THE REASON.** For a fault that lands BEFORE a world exists,
## which today is exactly one thing: a seat claim refused or unanswered — the failure that leaves a
## session unable to send a single order.
##
## **DELIBERATELY NOT THE TREATMENT `_abandon_resync` GETS**, and the two differ on both axes that
## matter. There, a world is on screen and the detection is INFERRED from silence, so the response has
## to be undoable: a pause menu opened over the last frame, dismissible with ESC. Here the failure is
## stated on the wire and there is no world at all — nothing is being taken away by leaving, and there
## is nothing to dismiss the menu back onto. One mechanism would have to be wrong at one end.
##
## **WHY THIS CANNOT BOUNCE THE PLAYER IN A LOOP** — three independent reasons, the first sufficient:
##   * the landing screen CLAIMS NO SEAT. It opens a command client for `list_saves` and
##     `faction_capacity` and nothing else, so arriving there cannot reproduce the failure; only a
##     player pressing New Game or Load Game comes back to `Main`.
##   * with nothing listening, neither press is offered: `MenuShell` disables "Begin the trail" while
##     the capacity ask reports an unreachable server, and the saves list reports the same failure in
##     place of rows (`.claude/rules/client/new-game-setup.md`).
##   * `_seat_bounce_taken` allows one swap per `Main`, and the run's armed parameters are cleared on
##     the way out — the same clearing `_on_pause_abandon` performs — so nothing left behind re-launches
##     anything.
func _return_to_landing(notice: String) -> void:
    if _seat_bounce_taken:
        return
    _seat_bounce_taken = true
    var launch: Node = get_node_or_null("/root/GameLaunch")
    if launch != null:
        launch.set("pending_landing_notice", notice)
        # The run is over before it began, so its parameters stop being anybody's answer — otherwise a
        # theme apply on the landing screen would rebuild the world this session failed to start.
        launch.set("active_new_game", null)
        launch.set("active_load_slot", "")
        launch.set("pending_new_game", null)
        launch.set("pending_load_slot", "")
        launch.set("pending_scenario_path", "")
        launch.set("pending_scenario_name", "")
        launch.set("active_attach_epoch", GameLaunch.NO_ATTACH_EPOCH)
        launch.set("pending_attach_epoch", GameLaunch.NO_ATTACH_EPOCH)
    get_tree().change_scene_to_file("res://src/ui/LandingScreen.tscn")


## Drain the forecast answers that landed this frame into the HUD's seam, and let it retire any
## superseded answer whose stale window has closed. **This is the only path an answer takes** — a
## query deliberately triggers no re-capture server-side, so no snapshot will ever carry one.
## **DRAINED ONCE, DELIVERED TO BOTH SEAMS.** `poll_query_replies` is destructive — it empties the
## native queue — so two drains would race, each swallowing answers meant for the other. The two
## seams tell their own replies apart by `request_id`, and their id spaces are disjoint by
## construction (`QueryRequestIds`), so handing each the whole batch is correct.
func _pump_forecast_queries() -> void:
    if command_client == null:
        return
    var replies: Array = command_client.poll_query_replies()
    if save_slots != null:
        save_slots.deliver(replies)
    if scenario_host != null:
        scenario_host.deliver(replies)
    if scenario_listing != null:
        scenario_listing.deliver(replies)
    if seat_claim != null:
        seat_claim.deliver(replies)
    if hud == null or not hud.has_method("forecast_query"):
        return
    var query: ForecastQuery = hud.call("forecast_query")
    query.deliver(replies)
    query.expire_stale()


## A `load_scenario` answer. Mirrors `_on_save_op_finished`: a refusal is put on the loading overlay
## (the first line, `(+N more)` when there are others) and warned in full, and only a transport failure
## clears the retry latch. A refusal sets `_world_request_refused`, which stops the answer-timeout re-send:
## it is about THIS file and re-asking cannot change it.
func _on_scenario_load_finished(path: String, ok: bool, transport: bool, refusals: Array) -> void:
    if ok:
        return
    if transport:
        _new_game_sent = false
        return
    _world_request_refused = true
    push_warning("load_scenario(%s) refused: %s" % [path, "; ".join(PackedStringArray(refusals))])
    var shown := String(refusals[0]) if not refusals.is_empty() else path
    if refusals.size() > 1:
        shown += SCENARIO_REFUSAL_MORE_FORMAT % (refusals.size() - 1)
    _set_loading_overlay_text(shown)


## The save channel's answers that `Main` itself cares about — which is only the LOAD's.
##
## A save or a delete is the pause pane's business and is reported there. A load's `config_drift` is
## nobody else's: the menu shell is about to be gone, and this is the only place that will still be
## standing when the loaded world appears.
func _on_save_op_finished(kind: String, slot: String, ok: bool, error: String, drift: Array) -> void:
    if kind != SaveSlots.KIND_LOAD:
        return
    if not ok:
        # The world we asked for is not coming. Say so where the player is looking — the loading
        # overlay — rather than leaving them on "Generating world…" forever.
        push_warning("load_game(%s) refused: %s" % [slot, error])
        _set_loading_overlay_text(SaveSlots.error_prose(error))
        _world_request_refused = error != SaveSlots.ERROR_TRANSPORT
        # **ONLY A TRANSPORT FAILURE IS RE-ASKED** — the same split `ForecastQuery` makes. A token the
        # server spelled (`no_such_slot`, `unreadable`) is a statement about THIS slot and re-asking
        # cannot change it, so `_world_request_refused` stops the retry tick from re-sending it and the
        # reason stands on the overlay. A dead socket says nothing about the ask and heals on its own,
        # so that one clears the latch and is chased.
        if error == SaveSlots.ERROR_TRANSPORT:
            _new_game_sent = false
        return
    _pending_config_drift = drift

## **PLAYTEST REPORT (issue #1102) - DEBUG BUILDS ONLY.** F1 freezes the frame for markup and writes a
## report folder into the worktree; see `src/scripts/devtools/PlaytestReport.gd`. Built here, once, on a
## layer above everything (the loading overlay is 150), and not at all in a release export.
const PLAYTEST_REPORT_LAYER := 200
var _playtest_report: PlaytestReport = null
var _playtest_report_layer: CanvasLayer = null
var _last_turn: int = -1

func _setup_playtest_report() -> void:
    if not OS.is_debug_build() or _playtest_report != null:
        return
    _playtest_report_layer = CanvasLayer.new()
    _playtest_report_layer.name = "PlaytestReportLayer"
    _playtest_report_layer.layer = PLAYTEST_REPORT_LAYER
    add_child(_playtest_report_layer)
    _playtest_report = PlaytestReport.new()
    _playtest_report.ctx_provider = _playtest_context
    _playtest_report.modal_blocked = func() -> bool: return pause_layer != null and pause_layer.visible
    _playtest_report_layer.add_child(_playtest_report)

func _open_playtest_report() -> void:
    _playtest_report.open(_playtest_context())

func _playtest_context() -> Dictionary:
    return {
        "map_view": map_view,
        "hud": hud,
        "scan_root": self,
        "turn": _last_turn,
        "ports": {
            "command": _determine_command_port(),
            "command_proto": _determine_command_proto_port(),
            "stream": _stream_port,
        },
    }

func _process(delta: float) -> void:
    _pump_forecast_queries()
    # **THE FIVE TOGGLE HOTKEYS ARE POLLED, so a focused text field does not starve them.**
    # `Input.is_action_just_pressed` samples raw device state and never enters the event system: the
    # `r` in a save's name toggled the event dock behind the menu, and `i`/`v`/`f`/`` ` `` did the
    # same for their panels. `exact_match = true` is the other half — polled matching is NON-exact by
    # default, so the bare-`r` binding fired for `Ctrl+R` as well.
    #
    # **THE GUARD IS THIS BLOCK AND NOTHING ELSE.** Every line below it must keep running while the
    # player types: the query pump is what carries the answer to the save they are naming, and the
    # snapshot drain, the connection poll and the world-request retry all have nothing to do with the
    # keyboard. A guard around the whole of `_process` would stall the very socket the save needs.
    if KeyboardArbiter.allows(_keyboard_owner(), KeyboardArbiter.CLASS_PANEL_TOGGLE):
        if Input.is_action_just_pressed("toggle_inspector", true):
            _toggle_inspector_visibility()
        if Input.is_action_just_pressed("toggle_victory", true):
            _toggle_victory_visibility()
        if Input.is_action_just_pressed("toggle_event_dock", true):
            _toggle_event_dock_visibility()
        if Input.is_action_just_pressed("toggle_fow", true):
            _toggle_fow_overlay()
        if Input.is_action_just_pressed("toggle_workbench", true):
            _toggle_workbench_visibility()
        if Input.is_action_just_pressed("toggle_order_of_battle", true):
            _hud_invoke("toggle_order_of_battle")
        if _playtest_report != null and Input.is_action_just_pressed("playtest_report", true):
            _open_playtest_report()
    if command_client != null:
        command_client.poll()
        command_client.ensure_connected()
    _tick_new_game_retry(delta)
    _try_attach_request()
    if streaming_mode:
        _tick_resync(delta)
        # EVERY frame the poll returns is applied, in order. The loader already dropped the ones a
        # later full snapshot superseded; what is left are frames whose content exists nowhere else
        # (see `SnapshotLoader.poll_stream`).
        var streamed_frames: Array[Dictionary] = snapshot_loader.poll_stream(delta)
        if not streamed_frames.is_empty():
            if inspector != null and inspector.has_method("set_streaming_active"):
                inspector.call("set_streaming_active", true)
            for streamed in streamed_frames:
                if _world_revealed:
                    _apply_snapshot(streamed)
                else:
                    _try_reveal_world(streamed)

## Ask the server to republish a full world when the decoder dropped a delta it could not apply, and
## keep asking until one lands — or until `RESYNC_UNANSWERED_ATTEMPT_BUDGET` asks have gone unanswered,
## at which point there is no world to land and `_abandon_resync` says so and stops.
##
## The drop itself is correct and deliberate — merging a delta onto the wrong baseline produces a
## world that is silently wrong rather than visibly broken (`docs/plan_delta_streaming.md` §3.3).
## But dropping alone leaves the client frozen, so the request is the other half of that contract.
##
## **EVERY SEND STATES `KIND_SYSTEM` RATHER THAN TAKING THE ECHO DEFAULT.** A resync is not a receipt
## for anything the player did — the client sent it because a frame could not be applied — so it is a
## fault report, and the System channel is where a fault report belongs.
func _tick_resync(delta: float) -> void:
    if snapshot_loader == null:
        return
    if snapshot_loader.resync_needed:
        # Cleared whatever we do with it: a request that is not going to be made must not leave a
        # flag standing that the next frame would read as a fresh drop.
        snapshot_loader.resync_needed = false
        if _resync_pending_accum < 0.0 and not _resync_abandoned:
            _ask_for_resync("resync requested (unapplicable delta)")
        return
    if _resync_pending_accum < 0.0:
        return
    _resync_pending_accum += delta
    if _resync_pending_accum < RESYNC_ANSWER_TIMEOUT:
        return
    if _resync_unanswered_attempts >= RESYNC_UNANSWERED_ATTEMPT_BUDGET:
        _abandon_resync()
        return
    _resync_pending_accum = 0.0
    _ask_for_resync("resync retry (still no baseline)")


## Put one `resync` on the wire and start the clock on its answer. **The only place that ask is
## made**, so the attempt count cannot drift from the number of asks that actually went out.
func _ask_for_resync(message: String) -> void:
    _send_runtime_command("resync", message, HudEventVocab.KIND_SYSTEM)
    _resync_pending_accum = 0.0
    _resync_unanswered_attempts += 1


## **STOP ASKING: THE SERVER HOLDS NO WORLD FOR THIS SEAT, AND THAT IS AN ANSWER RATHER THAN A FAILED
## ATTEMPT.**
##
## `RESYNC_UNANSWERED_ATTEMPT_BUDGET` asks have gone unanswered on a link that is up — the command
## socket reconnected and the seat was re-granted, or nothing would have re-opened the stream. The one
## thing that produces that is a server with no active world: it boots idle after a restart, and it
## answers `resync` by logging `resync.no_world` and publishing nothing. Nothing will change until a
## human starts or loads a game, so retrying is not patience, it is a spin.
##
## **THE PLAYER IS LEFT WHERE THEY CAN ACT, AND THE RUN IS NOT TAKEN AWAY FROM THEM.** The report goes
## to the event dock's System channel as an ALERT — the standing surface for a fault the player did not
## cause, the same one a refused seat and a dropped command socket use — and the pause menu is opened
## on top of it, because that menu is the only surface holding both moves that resolve this: `Load —
## discards this run`, and `Abandon`, which returns to the landing screen that owns New Game.
##
## **Deliberately NOT a scene change to the landing screen.** The detection is inferred from silence
## rather than read off the wire (see `RESYNC_UNANSWERED_ATTEMPT_BUDGET`), so it can in principle fire
## on a server that was merely wedged for the length of that budget — and being wrong must not cost the
## player a run in progress. An opened menu is dismissible with ESC and leaves the last frame
## on screen behind it; a `change_scene_to_file` is not undoable. If the world does come back, the full
## frame that carries it clears this latch and retracts the alert.
func _abandon_resync() -> void:
    _resync_abandoned = true
    _resync_pending_accum = -1.0
    var silence := RESYNC_ANSWER_TIMEOUT * float(RESYNC_UNANSWERED_ATTEMPT_BUDGET)
    _resync_unanswered_attempts = 0
    push_warning("resync went unanswered %d times over %.0fs; the server holds no world for this seat, so the client has stopped asking." % [
        RESYNC_UNANSWERED_ATTEMPT_BUDGET, silence])
    _note_system_event(RESYNC_ABANDONED_HEADLINE,
        RESYNC_ABANDONED_DETAIL_FORMAT % ("%.0f" % silence), true, HudEventVocab.KIND_SYSTEM)
    _show_pause_menu()

## Loading gate: while the world is not yet revealed, decide whether a streamed snapshot is the
## freshly generated world (reveal + apply) or a pre-rebuild frame of the OLD one (ignore).
##
## The gate holds the loading overlay until a FULL snapshot for a world NEWER than the baseline
## arrives. The server no longer replays a cached frame to a reconnecting client, but a client that
## was ALREADY connected when the rebuild began can still receive a broadcast of the world it is
## replacing, and that frame must NOT be shown. So we reveal only on a FULL snapshot whose
## world_epoch EXCEEDS the baseline captured at _ready:
##   - fresh boot: baseline 0 → reveal on epoch 1;
##   - restart:    baseline N (persisted) → ignore any lingering epoch-N frame → reveal on N+1.
## A delta arriving before that full snapshot is ignored (it has no complete world to reveal).
## Defensive: a snapshot with no world_epoch key (pre-change server) reveals on the first full
## snapshot, so the client can never get stuck on a black loading screen.
func _try_reveal_world(streamed: Dictionary) -> void:
    var is_delta := _snapshot_is_delta(streamed)
    if is_delta:
        return
    var has_epoch := streamed.has("world_epoch")
    var epoch := int(streamed.get("world_epoch", 0))
    if has_epoch and epoch <= _reveal_baseline_epoch:
        # A pre-rebuild frame of the previous world — hold the loading overlay.
        return
    _world_revealed = true
    _hide_loading_overlay()
    var launch_node: Node = get_node_or_null("/root/GameLaunch")
    if launch_node != null:
        launch_node.set("last_world_epoch", epoch)
        if _pending_scenario_path != "":
            # **A REVEALED SCENARIO IS AN ATTACHED RUN.** A theme apply re-arms from `active_*`, and
            # re-arming the path would restart the scenario at turn 1; attaching to this epoch re-joins
            # the world being played instead.
            launch_node.set("active_attach_epoch", epoch)
            launch_node.set("active_load_slot", "")
            launch_node.set("active_new_game", null)
    _apply_snapshot(streamed)
    _apply_startup_view()
    _show_config_drift_notice()

## Per-world-reveal view defaults that need the LOADED world: seat the startup zoom and centre on the
## player's starting band. Called from _try_reveal_world AFTER the reveal snapshot is applied (so the
## band's tile is populated via Hud.update_band_alerts) and the overlay is hidden — so every new world
## (fresh boot or Abandon→New Game restart) opens at zoom 2 centred on the band. Inspector-hidden +
## FoW-on are seated once in _ready (they don't need the world). This fires ONCE per world (deltas
## don't re-reveal), so a player's later zoom/pan/inspector changes persist.
func _apply_startup_view() -> void:
    if map_view == null:
        return
    # ORDER: set the zoom FIRST (so the hex radius is at the target), THEN centre — focus_on_tile
    # centres at the current zoom.
    if map_view.has_method("set_zoom_factor"):
        map_view.call("set_zoom_factor", STARTUP_ZOOM_FACTOR)
    var band_tile := Vector2i(-1, -1)
    if hud != null and hud.has_method("get_player_band_tile"):
        band_tile = hud.call("get_player_band_tile")
    if band_tile.x >= 0 and band_tile.y >= 0 and map_view.has_method("focus_on_tile"):
        map_view.call("focus_on_tile", band_tile.x, band_tile.y)

## Is this frame a delta? Read off `frame_kind`, which the decoder stamps from the envelope's own
## payload discriminant — the authoritative answer, not an inference.
##
## The `SNAPSHOT_DELTA_FIELDS` fallback below is for a native extension built before `frame_kind`
## existed (the same staleness the `has_method` probes elsewhere tolerate). It guesses from the
## delta-only keys and is only correct by accident: the delta codec emits an EMPTY vector rather
## than omitting an untouched section, so `tile_updates` rides every delta including one that
## changed no tile. Misclassifying a delta as a full snapshot resets the command feed and can trip
## the world-epoch reset, so the guess is a fallback, never the contract.
func _snapshot_is_delta(snapshot: Dictionary) -> bool:
    if snapshot.has("frame_kind"):
        return String(snapshot["frame_kind"]) == "delta"
    for field in SNAPSHOT_DELTA_FIELDS:
        if snapshot.has(field):
            return true
    return false

## Everything one snapshot frame owes the event dock, in the ONE order that is correct:
## **RESET → CURRENT TURN → RETENTION → INGEST**. Each arrow is load-bearing.
##
## - **`reset()` first, and on a FULL frame only.** It is a correctness requirement rather than
##   hygiene: `CommandEventLog` is checkpoint state, so a ROLLBACK restores it including its
##   `next_seq` counter and the replayed events reuse sequence numbers the client has already seen.
##   A rollback publishes a full frame, so without the clear the dock suppresses every replayed row
##   as a duplicate `seq` and goes on showing a plausible but stale log, silently. It must still be
##   the FIRST step, because the same frame carries the backfill and clearing after the dispatch
##   would wipe what just landed.
## - **The current turn AFTER the reset.** `reset()` sets `_current_turn = -1` and `set_current_turn`
##   only ever RAISES it, so stamping the turn ahead of the clear is simply erased — after which the
##   dock's "current turn" is whatever the newest INGESTED event's tick happened to be (or `-1` on an
##   empty ring, where `_prune()` then no-ops entirely). A client-side `note_system` posted before the
##   next frame would then be stamped and grouped under a turn that is not the one it happened on.
## - **Retention BEFORE the ingest**: the sim's window is hot-reloadable, so a frame can both narrow
##   it and carry the events that must be trimmed against the NEW value.
## - **The ingest last**, since it is what the other three configure.
##
## `static`, taking the dock, so `tools/ui_preview.gd` can drive this exact sequence against a real
## `EventDockPanel` with no `Main` in the tree — the same named-seam pattern
## `tools/snapshot_alias_guard.gd` uses on `MapView`'s ingests. An assertion that re-typed the order
## in the harness would pass on any order this function chose.
static func apply_event_dock_frame(dock: Node, snapshot: Dictionary, is_delta: bool) -> void:
    if dock == null:
        return
    if not is_delta:
        _dock_invoke(dock, "reset")
    # The turn a client-side System event is stamped with, so it groups with the sim events of the
    # turn it actually happened on.
    _dock_invoke(dock, "set_current_turn", [int(snapshot.get("turn", 0))])
    if snapshot.has("command_events_retention_turns"):
        _dock_invoke(dock, "set_retention_turns", [int(snapshot["command_events_retention_turns"])])
    if snapshot.has("command_events") and SnapshotSections.changed(snapshot, "command_events"):
        _dock_invoke(dock, "ingest_events", [snapshot["command_events"]])

## The event dock's twin of `_hud_invoke` — a silent `has_method` probe, so a client running
## without the panel (a harness, a partial scene) simply does nothing rather than erroring.
func _event_dock_invoke(method: String, args: Array = []) -> void:
    _dock_invoke(event_dock, method, args)

static func _dock_invoke(dock: Node, method: String, args: Array = []) -> void:
    if dock != null and dock.has_method(method):
        dock.callv(method, args)

func _hud_invoke(method: String, args: Array = []) -> Variant:
    var result: Variant = null
    if hud != null and hud.has_method(method):
        # print("[HUD->Main]", method, args)  # Commented out to reduce log spam
        if _hud_profiling:
            # Only inside `_apply_snapshot`'s fan-out, and only while profiling: everything else
            # reaching the HUD through this helper stays on the untimed branch.
            var started: int = Time.get_ticks_usec()
            result = hud.callv(method, args)
            _hud_call_usec[method] = int(_hud_call_usec.get(method, 0)) + (Time.get_ticks_usec() - started)
        else:
            result = hud.callv(method, args)
    return result

# Endpoint resolution order is uniform across stream/command/log:
#   explicit env var -> ports file published by the server -> hardcoded default.
# The env var wins so run_stack.sh (which exports explicit hosts/ports) is
# unaffected; the ports file only covers the packaged build, where the server may
# have had to bind a non-default block because the defaults were busy.
func _determine_stream_host() -> String:
    var env_host: String = OS.get_environment("STREAM_HOST")
    if env_host != "":
        return env_host
    var discovered_host: String = ServerPortsFile.get_host()
    if discovered_host != "":
        return discovered_host
    return STREAM_HOST

func _determine_stream_port() -> int:
    var env_port: String = OS.get_environment("STREAM_PORT")
    if env_port != "":
        var parsed: int = int(env_port)
        if parsed > 0:
            return parsed
    # The stream is the FlatBuffers snapshot socket ("snapshot_flat"). The
    # "snapshot" key it used to be confused with is gone — that socket was
    # retired in #388 and its port slot is now reserved and unbound.
    var discovered_port: int = ServerPortsFile.get_port(ServerPortsFile.KEY_SNAPSHOT_FLAT)
    if discovered_port > 0:
        return discovered_port
    return STREAM_PORT

func _determine_command_host() -> String:
    var env_host: String = OS.get_environment("COMMAND_HOST")
    if env_host != "":
        return env_host
    var discovered_host: String = ServerPortsFile.get_host()
    if discovered_host != "":
        return discovered_host
    return COMMAND_HOST

func _determine_command_port() -> int:
    var env_port: String = OS.get_environment("COMMAND_PORT")
    if env_port != "":
        var parsed: int = int(env_port)
        if parsed > 0:
            return parsed
    var discovered_port: int = ServerPortsFile.get_port(ServerPortsFile.KEY_COMMAND)
    if discovered_port > 0:
        return discovered_port
    return COMMAND_PORT

func _determine_command_proto_port() -> int:
    var env_port: String = OS.get_environment("COMMAND_PROTO_PORT")
    if env_port != "":
        var parsed: int = int(env_port)
        if parsed > 0:
            return parsed
    # No explicit COMMAND_PROTO_PORT override: the command endpoint is a single
    # socket, so the protobuf port must follow the resolved command port (COMMAND_PORT
    # env / default) — NOT a stale hardcoded default. run_stack now exports both
    # COMMAND_PORT and COMMAND_PROTO_PORT, but this fallback keeps any launcher that
    # sets only COMMAND_PORT (or a bare --port-base run) correct: without it a
    # non-default port base would send commands to 41001 while the server binds
    # PORT_BASE+1, giving "connection refused" on every command.
    return _determine_command_port()
