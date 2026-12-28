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

## ---- THE TITLE PAINTING'S OWN COLOURS --------------------------------------------------------------
## These belong to the PAINTING (its veil and the quote lit by its rock), not to the HUD palette, so
## they are deliberately not `HudStyle` and do not change with the theme. `HudStyle` stays the palette
## authority for every themed surface; the backdrop is art and keeps its own ink.
const SPLASH_TEXTURE := preload("res://assets/branding/splash_background.jpg")
## The same painting outpainted to 32:9 for ultrawide windows: the original scene is its right half,
## extended leftward with open land and sky, so the star and the fire stay at the right edge.
const SPLASH_ULTRAWIDE_TEXTURE := preload("res://assets/branding/splash_background_ultrawide.jpg")
const VEIL_COLOR := Color("05070F")
const VEIL_ALPHA_EDGE := 0.88
const VEIL_ALPHA_MID := 0.35
const VEIL_ALPHA_CLEAR := 0.0
## Where along the width the veil reaches MID and then CLEAR (fractions of the screen width).
const VEIL_OFFSET_MID := 0.42
const VEIL_OFFSET_CLEAR := 0.60
## Past this window aspect (width/height) the 16:9 painting would cover-crop away the star and the
## fire, so the ultrawide painting is shown instead.
const MAX_COVER_ASPECT := 2.0
const QUOTE_COLOR := Color("EADFC9")
const QUOTE_CREDIT_COLOR := Color("B9AE9A")
const QUOTE_SHADOW_COLOR := Color(0.0, 0.0, 0.0, 0.6)
const QUOTE_SHADOW_OFFSET := Vector2i(0, 2)
const QUOTE_SHADOW_OUTLINE := 4
## Serif faces for the painting's text (the title face's sibling; not themed, like the colours above).
const QUOTE_FONT := preload("res://assets/fonts/fraunces/Fraunces-Italic.ttf")
const QUOTE_FONT_WEIGHT := 400
const QUOTE_WEIGHT_AXIS := "wght"
## Extra pixels between the credit line's glyphs.
const CREDIT_SPACING := 1
const QUOTE_SIZE := 19
const QUOTE_CREDIT_SIZE := 13
const QUOTE_MAX_WIDTH := 460.0
const QUOTE_INSET_RIGHT := 72.0
const QUOTE_INSET_BOTTOM := 56.0
const QUOTE_GAP := 10
const QUOTE_TEXT := "“A planet is the cradle of the mind, but one cannot live in the cradle forever.”"
const QUOTE_CREDIT_TEXT := "KONSTANTIN TSIOLKOVSKY, 1911"

## Bottom-right quote; shown only while the shell has no pane open (the title state).
var _quote_box: VBoxContainer = null
var _painting: TextureRect = null

var _command_client: CommandClient = null
var _save_slots: SaveSlots = null
var _scenario_listing: ScenarioListing = null
var _faction_capacity: FactionCapacity = null
## Polls whether a world is already running under this menu and attaches to it (`WorldStatusPoll`).
var _world_status: WorldStatusPoll = null


func _ready() -> void:
	# The ground stays UNDER the painting as its fallback: a missing/failed texture then shows the
	# palette's backdrop instead of a bare clear colour.
	_ground.color = HudStyle.GROUND
	_build_backdrop()
	resized.connect(_layout_backdrop)
	_layout_backdrop()
	_shell.mode = MenuShell.LANDING
	_shell.new_game_requested.connect(_on_new_game_requested)
	_shell.exit_requested.connect(_on_exit_requested)
	_shell.apply_theme_requested.connect(_on_apply_theme_requested)
	_shell.load_requested.connect(_on_load_requested)
	_shell.pane_changed.connect(_on_pane_changed)
	_on_pane_changed(_shell.active_pane())
	_shell.scenario_load_requested.connect(_on_scenario_load_requested)
	_show_pending_notice()
	_setup_query_seams()
	# Load the narrator's model while the player is in the menu (process-wide, a no-op under harnesses).
	_warm_narrator.call_deferred()
	# Deferred for the same reason: this scene becomes `current_scene` only after its `_ready`.
	MusicPlayer.play_title.call_deferred()


## Every way off this screen (new game, load, scenario, attach) passes here, so the fade does too.
func _exit_tree() -> void:
	MusicPlayer.leave_title()


## Painting, veil and quote, back to front, all between `Ground` and `MenuShell`.
func _build_backdrop() -> void:
	var painting := TextureRect.new()
	painting.texture = SPLASH_TEXTURE
	painting.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	painting.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	painting.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_painting = painting
	add_child(painting)

	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, VEIL_OFFSET_MID, VEIL_OFFSET_CLEAR])
	gradient.colors = PackedColorArray([
		Color(VEIL_COLOR, VEIL_ALPHA_EDGE),
		Color(VEIL_COLOR, VEIL_ALPHA_MID),
		Color(VEIL_COLOR, VEIL_ALPHA_CLEAR),
	])
	var veil_texture := GradientTexture2D.new()
	veil_texture.gradient = gradient
	veil_texture.fill_from = Vector2(0.0, 0.0)
	veil_texture.fill_to = Vector2(1.0, 0.0)
	var veil := TextureRect.new()
	veil.texture = veil_texture
	veil.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	veil.stretch_mode = TextureRect.STRETCH_SCALE
	veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(veil)

	_quote_box = VBoxContainer.new()
	_quote_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_quote_box.add_theme_constant_override("separation", QUOTE_GAP)
	_quote_box.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_quote_box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_quote_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_quote_box.offset_right = -QUOTE_INSET_RIGHT
	_quote_box.offset_bottom = -QUOTE_INSET_BOTTOM
	_quote_box.offset_left = -(QUOTE_INSET_RIGHT + QUOTE_MAX_WIDTH)
	_quote_box.offset_top = -QUOTE_INSET_BOTTOM
	var quote_font := FontVariation.new()
	quote_font.base_font = QUOTE_FONT
	quote_font.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag(QUOTE_WEIGHT_AXIS): QUOTE_FONT_WEIGHT}
	var credit_font := FontVariation.new()
	credit_font.spacing_glyph = CREDIT_SPACING
	_quote_box.add_child(_quote_label(QUOTE_TEXT, QUOTE_SIZE, QUOTE_COLOR, quote_font))
	_quote_box.add_child(_quote_label(QUOTE_CREDIT_TEXT, QUOTE_CREDIT_SIZE, QUOTE_CREDIT_COLOR, credit_font))
	add_child(_quote_box)

	# Everything above must sit BEHIND the menu: after Ground, before MenuShell.
	move_child(painting, _ground.get_index() + 1)
	move_child(veil, painting.get_index() + 1)
	move_child(_quote_box, veil.get_index() + 1)


## Up to `MAX_COVER_ASPECT` the 16:9 painting covers the window, centred. Wider, the ultrawide painting
## covers it ANCHORED RIGHT, so whatever is cropped comes off its open left side and never the star or
## the fire. Runs on every resize; the quote stays bottom-right in both.
func _layout_backdrop() -> void:
	if _painting == null or size.y <= 0.0:
		return
	if size.x / size.y <= MAX_COVER_ASPECT:
		_painting.texture = SPLASH_TEXTURE
		_painting.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		_painting.position = Vector2.ZERO
		_painting.size = size
		return
	_painting.texture = SPLASH_ULTRAWIDE_TEXTURE
	var texture_size := SPLASH_ULTRAWIDE_TEXTURE.get_size()
	var cover := maxf(size.x / texture_size.x, size.y / texture_size.y)
	var drawn := texture_size * cover
	_painting.stretch_mode = TextureRect.STRETCH_SCALE
	_painting.position = Vector2(size.x - drawn.x, (size.y - drawn.y) * 0.5)
	_painting.size = drawn


func _quote_label(text: String, font_size: int, color: Color, font: Font) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", QUOTE_SHADOW_COLOR)
	label.add_theme_constant_override("shadow_offset_x", QUOTE_SHADOW_OFFSET.x)
	label.add_theme_constant_override("shadow_offset_y", QUOTE_SHADOW_OFFSET.y)
	label.add_theme_constant_override("shadow_outline_size", QUOTE_SHADOW_OUTLINE)
	return label


## The quote is the title state's: it would collide with an open pane's card, so it hides while
## any pane is up and returns when the shell is back to none.
func _on_pane_changed(pane_id: String) -> void:
	if _quote_box != null:
		_quote_box.visible = pane_id == MenuShell.PANE_NONE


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
	# Injection is what puts the first ask in flight in landing mode, whatever pane is open (the
	# landing opens on none): the rail's "cannot connect" notice and its retry clock depend on it,
	# and the setup pane's rival control has nothing to offer until this answers.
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
