extends Control

## Boot main-scene: a full-screen dark ground with the shared MenuShell in `landing` mode.
## "New Game" stashes the chosen world parameters in the GameLaunch autoload and swaps to
## Main.tscn (which consumes them into its `new_game` command); "Exit" quits.
##
## **IT ALSO HOLDS A COMMAND CLIENT, for the two questions this screen can ask with no world
## running.** `list_saves` is answered from disk before the server's `world_active` gate precisely so
## the load menu works here (`.claude/rules/core_sim/save-game.md`), and `faction_capacity` is
## answered idle for the same reason: the New Game pane has to know how many rivals a grid can seat
## BEFORE the command that would generate it. So this screen owns a `CommandClient`, a `SaveSlots`
## seam and a `FactionCapacity` seam, injects both into the shell, and pumps the replies once a frame
## — the same coordinator-mediation arrangement `Main` has for `ForecastQuery`. Loading is still a handoff: the
## slot goes into `GameLaunch` and `Main` sends `load_game` itself, so the reveal gate governs it
## exactly as it governs `new_game` (`.claude/rules/core_sim/world-handoff.md`).

@onready var _shell: MenuShell = $MenuShell
## The full-bleed backdrop. Its colour is set HERE, not in `LandingScreen.tscn`: a scene file's
## `color = Color(...)` is a baked literal that no theme can reach, and this one was console `GROUND`
## — so the landing screen stayed slate-blue under every palette while the shell on top of it turned
## warm. A scene may hold the NODE; the palette holds its colour.
@onready var _ground: ColorRect = $Ground

var _command_client: CommandClient = null
var _save_slots: SaveSlots = null
var _scenario_listing: ScenarioListing = null
var _faction_capacity: FactionCapacity = null
## Polls whether a world is already running under this menu and attaches to it (`WorldStatusPoll`).
var _world_status: WorldStatusPoll = null


func _ready() -> void:
	_ground.color = HudStyle.GROUND
	_shell.mode = MenuShell.LANDING
	_shell.new_game_requested.connect(_on_new_game_requested)
	_shell.exit_requested.connect(_on_exit_requested)
	_shell.apply_theme_requested.connect(_on_apply_theme_requested)
	_shell.load_requested.connect(_on_load_requested)
	_shell.scenario_load_requested.connect(_on_scenario_load_requested)
	_show_pending_notice()
	_setup_query_seams()
	# Load the narrator's model while the player is in the menu (process-wide, a no-op under harnesses).
	_warm_narrator.call_deferred()


func _warm_narrator() -> void:
	NarratorController.warm_up(get_tree())


## **READ THE ONE MESSAGE A FAILED SESSION LEFT BEHIND, AND CLEAR IT.** `Main` bounces back here when a
## run cannot start at all — the seat claim was refused or went unanswered — and the reason travels in
## the `GameLaunch` handoff, the same channel the launch parameters take the other way. It is shown on
## the shell's rail, beside the two rows that resolve it, rather than centred alone on a black screen
## with nothing to do.
##
## **Cleared as it is read**, which is also what stops the message outliving the problem: the next
## arrival here (Abandon, a theme apply, a second run) carries nothing unless something wrote a fresh
## one. Nothing on this screen re-claims a seat, so being here cannot regenerate the failure either.
func _show_pending_notice() -> void:
	_shell.set_notice(GameLaunch.pending_landing_notice)
	GameLaunch.pending_landing_notice = ""


## Stand the query seams up. **A failure here is not fatal and must not be**: the landing screen is
## reachable with no server running at all, and the shell renders that state as a line the player can
## read — a "Try again" in the saves panes, and in the New Game pane a caption saying the world will
## be built with no rivals in it. The seams are injected either way, so nothing about
## either pane depends on whether the connect succeeded.
func _setup_query_seams() -> void:
	_command_client = CommandClient.new()
	_command_client.set_proto_port(CommandClient.resolve_proto_port())
	var err: Error = _command_client.connect_to_host(
		CommandClient.resolve_host(), CommandClient.resolve_port())
	if err != OK:
		push_warning("LandingScreen: no command bridge (error %d); the saves list will report it." % err)
	_save_slots = SaveSlots.new()
	_save_slots.set_sender(_send_query)
	_shell.set_save_slots(_save_slots)
	_scenario_listing = ScenarioListing.new()
	_scenario_listing.set_sender(_send_query)
	_shell.set_scenario_listing(_scenario_listing)
	_faction_capacity = FactionCapacity.new()
	_faction_capacity.set_sender(_send_query)
	# Injection is what puts the first ask in flight — the setup pane is already up by now, and its
	# rival control has nothing to offer until this answers.
	_shell.set_faction_capacity(_faction_capacity)
	_world_status = WorldStatusPoll.new()
	_world_status.attach_any = GameLaunch.attach_world_env_set()
	_world_status.set_sender(_send_query)
	_world_status.attach_requested.connect(_on_attach_requested)


## The one hop from the native query worker onto the main thread — the same once-a-frame drain
## `Main._pump_forecast_queries` performs. A query triggers no snapshot, so this is the ONLY path an
## answer takes.
## **DRAINED ONCE, DELIVERED TO BOTH SEAMS.** `poll_query_replies` empties the native queue, so two
## drains would race and each swallow the other's answers. The seams tell their own replies apart by
## `request_id` and their id blocks are disjoint by construction (`QueryRequestIds`), so handing each
## the whole batch is correct — the same arrangement `Main._pump_forecast_queries` uses.
func _process(delta: float) -> void:
	if _command_client == null:
		return
	if _world_status != null:
		_world_status.tick(delta)
	var replies: Array = _command_client.poll_query_replies()
	if _save_slots != null:
		_save_slots.deliver(replies)
	if _scenario_listing != null:
		_scenario_listing.deliver(replies)
	if _faction_capacity != null:
		_faction_capacity.deliver(replies)
	if _world_status != null:
		_world_status.deliver(replies)


func _send_query(request_id: int, ask: Dictionary) -> bool:
	if _command_client == null:
		return false
	return _command_client.send_query(request_id, ask)


## `seed` arrives as the DIGITS of a u64 and is stashed unchanged. It is not converted to an `int`
## anywhere on this path: a GDScript `int` is signed 64-bit and cannot hold the top half of the range
## the server mints seeds from, so a conversion here would silently rebuild a different world
## (`.claude/rules/client/new-game-setup.md`).
func _on_new_game_requested(preset_id: String, width: int, height: int, seed: String, profile_id: String, archetype_counts: Array) -> void:
	GameLaunch.pending_new_game = {
		"preset_id": preset_id,
		"width": width,
		"height": height,
		"seed": seed,
		"profile_id": profile_id,
		# `{id, count}` per archetype in catalog order. EMPTY means the shell never got an answer to offer
		# a choice from; `Main` appends no tokens for it, which is not the same request as `count: 0`.
		"archetype_counts": archetype_counts,
	}
	GameLaunch.pending_load_slot = ""
	_clear_pending_scenario()
	get_tree().change_scene_to_file("res://src/Main.tscn")


## **THE LOAD IS A HANDOFF, NOT A SEND.** Arming the slot and swapping scenes puts the load through
## the identical path `new_game` takes — `Main` sends it, retries it until a world reveals, and holds
## the loading overlay until the epoch gate says the frame belongs to the loaded world. Sending
## `load_game` from here would leave this screen holding a reply about a world it is not going to show.
func _on_load_requested(slot: String) -> void:
	GameLaunch.pending_load_slot = slot
	GameLaunch.pending_new_game = null
	_clear_pending_scenario()
	get_tree().change_scene_to_file("res://src/Main.tscn")


## **A SCENARIO IS A HANDOFF TOO** — the fourth slot. `path` is armed exactly as the server listed it
## and `Main` sends `load_scenario` itself, through the same retry latch and reveal gate as a load.
func _on_scenario_load_requested(path: String, scenario_name: String) -> void:
	GameLaunch.pending_scenario_path = path
	GameLaunch.pending_scenario_name = scenario_name
	GameLaunch.pending_load_slot = ""
	GameLaunch.pending_new_game = null
	get_tree().change_scene_to_file("res://src/Main.tscn")


func _clear_pending_scenario() -> void:
	GameLaunch.pending_scenario_path = ""
	GameLaunch.pending_scenario_name = ""


## **A WORLD IS ALREADY RUNNING, AND THE MENU TAKES IT.** The epoch goes into `GameLaunch` and the scene
## swaps exactly as New Game and Load do, but `Main` sends no world request for it — it asks for a full
## frame of the running world instead and reveals it (`.claude/rules/core_sim/world-handoff.md`).
func _on_attach_requested(epoch: int) -> void:
	GameLaunch.attach_env_spent = true
	GameLaunch.pending_attach_epoch = epoch
	GameLaunch.pending_new_game = null
	GameLaunch.pending_load_slot = ""
	_clear_pending_scenario()
	get_tree().change_scene_to_file("res://src/Main.tscn")


func _on_exit_requested() -> void:
	get_tree().quit()


## The Options pane's "Apply now" — install the picked theme and rebuild this scene so it shows.
## Nothing quits and nothing is spawned: the landing screen simply comes back in the new palette.
func _on_apply_theme_requested() -> void:
	GameLaunch.apply_theme_now()
