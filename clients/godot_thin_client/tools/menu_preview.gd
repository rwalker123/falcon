extends Node

## Dev-only preview harness for the shared MenuShell (landing + pause). Instances the real
## MenuShell scene, renders it in each mode, and dumps a PNG to `ui_preview_out/`. No server,
## no network — the actual render code against the real HudStyle. Run from the repo root:
##
##   godot --headless --path clients/godot_thin_client --import     # if scenes/scripts changed
##   scripts/preview.sh res://tools/menu_preview.tscn                       # NOT --headless
##
## then read ui_preview_out/menu_landing.png and menu_pause.png.

const MENU_SHELL := preload("res://src/ui/MenuShell.tscn")
## **`Main`'s WIRE BUILDER, called rather than restated.** `new_game_line` is a static function, so
## the rule that decides whether the player's count reaches the socket is reachable here without
## standing a client up — the same preload the other harnesses take for `Main`'s constants.
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
## The SHIPPED predicate both polled-input sites ask. Asserted directly rather than restated here —
## a harness that re-spelled the expression would keep passing after the real one drifted.
const TextEntryFocus := preload("res://src/scripts/TextEntryFocus.gd")
## The real landing scene, for the title-state frame: painting, veil and quote only exist there.
const LANDING_SCREEN := preload("res://src/ui/LandingScreen.tscn")
const OUT_DIR := "res://ui_preview_out"
## Window shapes (width/height) the title frame is also rendered at, 32:9 and 21:9.
const ULTRAWIDE_SHAPES := [
	{"aspect": 32.0 / 9.0, "frame": "menu_landing_title_32x9"},
	{"aspect": 21.0 / 9.0, "frame": "menu_landing_title_21x9"},
]

# Window the shell renders into.
const PREVIEW_SIZE := Vector2i(1500, 900)
# Ground behind the landing shell: `HudStyle.GROUND` itself, READ at its use site. It was a
# hand-copied literal of the console palette's value, so these frames kept rendering the retired
# palette's backdrop under every theme — the harness telling the same lie the shipped code was fixed
# for. A mid terrain tone stands in behind the pause scrim so the scrim + card chrome read against
# something non-black; that one is a stand-in for the WORLD, not a palette entry.
const MAP_TONE := Color(0.10, 0.15, 0.16)
# Nav id of the client-settings pane in MenuShell.ITEMS.
const OPTIONS_PANE_ID := "options"
# Nav ids of the two saves panes, driven through the same `_activate_item` the nav rail calls.
const LOAD_PANE_ID := "load"
const SAVE_PANE_ID := "save"
# …and of the setup pane, whose rival-peoples control is fed from the capacity seam below.
const NEW_GAME_PANE_ID := "new_game"
# The setup pane's primary action, matched on rather than retyped at each assertion: the frames below
# claim things about whether it is OFFERED, and a typo would silently assert nothing.
const BEGIN_BUTTON_LABEL := "Begin the trail"

# ---- faction-capacity fixtures --------------------------------------------------------------------
# The answer is ONE ROW PER START ARCHETYPE, in catalog order, each `{id, display_label, site_count,
# default_count}`; the ceiling of a row is NOT in the reply, it is the contract formula
# `max(0, site_count - 1 - sum of the EARLIER rows' counts)` (`FactionCapacity.ceiling_at`). So these
# fixtures state the inputs the server sends and the assertions state the ceilings they imply:
#
#     grid        major sites  default  ceiling | minor sites  default  ceiling (after the default major)
#     Tiny              4         2        3    |      5          1        2
#     Standard          7         4        6    |     10          2        5
#     Huge             18         9       17    |     30          4       20
#     (alone)           1         0        0    |      1          0        0
#
# **They are fixtures for the ROWS' states, not a restatement of the rule** - the client never
# computes the count of starts a grid seats, which is the whole reason the query exists. They are
# written down anyway because this harness ANSWERS THE QUERY ITSELF: a drifted fixture stays perfectly
# green while rendering a state no player can reach. The ids and labels are the shipped catalog's
# (`start_profiles.json`: `major` "Rivals", `minor` "Minor peoples"), but the UI under test names
# neither - it renders whatever the reply carries, in the order it carries it.
## **EVERY ANSWER IS FOR A GRID, so the rows are per grid.** Answering a Tiny map with Standard's
## sites is the same drift as a stale constant and one step harder to see.
const ARCHETYPE_MAJOR := "major"
const ARCHETYPE_MINOR := "minor"
const LABEL_MAJOR := "Rivals"
const LABEL_MINOR := "Minor peoples"
const GRID_TINY := [[ARCHETYPE_MAJOR, LABEL_MAJOR, 4, 2], [ARCHETYPE_MINOR, LABEL_MINOR, 5, 1]]
const GRID_STANDARD := [[ARCHETYPE_MAJOR, LABEL_MAJOR, 7, 4], [ARCHETYPE_MINOR, LABEL_MINOR, 10, 2]]
const GRID_HUGE := [[ARCHETYPE_MAJOR, LABEL_MAJOR, 18, 9], [ARCHETYPE_MINOR, LABEL_MINOR, 30, 4]]
# A genuine 0 ceiling on every row - a grid with no room for a second start - which the rows must
# render as "you will be alone" rather than as a failure. **No offered map size produces it**: the
# smallest, Tiny, still seats 3. So it is answered here rather than reached.
const GRID_ALONE := [[ARCHETYPE_MAJOR, LABEL_MAJOR, 1, 0], [ARCHETYPE_MINOR, LABEL_MINOR, 1, 0]]
# What the player drags the first row to, for the frame that shows a CHOSEN count. Well below the
# Standard offer of 4 and nowhere near the ceiling of 6, so the grabber sits visibly left of where the
# answer put it.
const CAPACITY_PICKED := 1
# The re-clamp legs (Standard grid): the minor row is dragged to its ceiling with the default major
# count in front of it, then the major row is raised so far that the minor row's ceiling falls under
# the pick. Ceilings are the contract formula's, written out: 10 - 1 - 4 = 5, then 10 - 1 - 6 = 3.
const HUGE_MAJOR_CEILING := 17  # 18 sites - the human seat
const MINOR_PICKED_HIGH := 5
const MAJOR_PICKED_HIGH := 6
const MINOR_CEILING_AFTER_HIGH_MAJOR := 3
# The two map sizes the frames switch between, named from the shared registry rather than typed as
# ids: switching size is what re-asks the ceiling, and `MapSizes` is the one list of them.
const SIZE_KEY_SMALLEST := "tiny"
const SIZE_KEY_ROOMIEST := "huge"
const SIZE_KEY_STANDARD := "standard"

# ---- save-channel fixtures ------------------------------------------------------------------------
# The `SaveSlots` seam is fed through its REAL `deliver` path with dicts shaped exactly as
# `bridge/query.rs` composes them, so these frames exercise the actual decode/route/format code with
# no server. `modified_unix_seconds` is expressed as an AGE for the three relative buckets — a fixed
# stamp there would drift into another bucket as the branch aged — and as a FIXED stamp for the
# fourth, which is the one that renders the absolute-date branch.
const AGE_RECENT_SECONDS := 12 * 60
const AGE_HOURS_SECONDS := 5 * 3600
const AGE_DAYS_SECONDS := 3 * 86400
const FIXED_STAMP_UNIX := 1768726920  # 2026-01-18 09:02 UTC, rendered in the machine's local zone
const FIXTURE_SIZE_AUTOSAVE := 1257874   # the measured 160x104 blob
const FIXTURE_SIZE_MIDWINTER := 1198336
const FIXTURE_SIZE_FIRST := 902144
const FIXTURE_SIZE_TINY := 41984         # small enough to render in KB, the other size branch
const FIXTURE_TITLE := "Trail Sovereigns"
const FIXTURE_SLOT_MIDWINTER := "midwinter camp"
const FIXTURE_SLOT_FIRST := "first winter"
const FIXTURE_SLOT_SCRATCH := "scratch_2"
# The name typed into the Save pane's field for the "new slot" frame, and the one that is already on
# disk for the OVERWRITE frame.
const TYPED_NEW_NAME := "before the thaw"
# --- the mid-string edit the caret assertion drives ------------------------------------------------
# A name already in the field, then a character inserted between its first and second letters and a
# second one straight after it. Written out rather than derived, so the expected text is a statement
# about what the player sees and not a restatement of the code under test.
const CARET_BASE_TEXT := "abcd"
const CARET_INSERT_COLUMN := 1
const CARET_FIRST_CHAR := "x"
const CARET_SECOND_CHAR := "y"
const CARET_AFTER_FIRST_TEXT := "axbcd"
const CARET_AFTER_FIRST_COLUMN := 2
const CARET_AFTER_SECOND_TEXT := "axybcd"
# What a player might reasonably type that the whitelist refuses — the reserved slot, which is the
# one refusal the pane exists to make unreachable rather than merely reported.
const TYPED_RESERVED_NAME := "autosave"

# The drift rows, one per (saved -> live) pair the notice words differently, so one frame covers the
# whole vocabulary.
const DRIFT_FIXTURE := [
	{"file_name": "fauna_config.json", "saved": "file", "live": "file"},
	{"file_name": "simulation_config.json", "saved": "builtin", "live": "file"},
	{"file_name": "recipes.json", "saved": "file", "live": "builtin"},
]

# A roster theme that is NOT the one this harness pins as applied, so the Theme row renders its
# CHANGED state — caption in WARN, "Apply now" button present. Any id but `HudPalette.DEFAULT_THEME`
# would do; the frames are named for the state, not for this palette.
const PENDING_THEME := "kiln"

## The run's exit status. **A clean run exits 0 and a run with any `FAIL` in it exits non-zero**, so
## the status and the output agree — a harness that printed an error and still exited 0 was
## indistinguishable from a green one to anything but a human reading stdout.
## The world parameters the wire assertion builds a line from. Any values would do — the claim is
## about the trailing count — so they are the dev default's, which is a line a developer will
## recognise if one is ever printed by a failure.
const WIRE_PRESET := "earthlike"
const WIRE_WIDTH := 80
const WIRE_HEIGHT := 52
const WIRE_SEED := "0"
const WIRE_PROFILE := "late_forager_tribe"

# ---- seed fixtures ------------------------------------------------------------------------------
# **THE SEEDS ARE FROM A REAL PLAYTEST**, not invented widths: the client minted them, reported them,
# and could not take them back. The 12-character cap truncated the first to `618699468282` and a
# signed-`int` hop would have capped the second — it is above 2^63-1, where roughly half of all
# clock-derived seeds live — so both legs below fail on the field's original implementation and on
# the obvious half-fix.
const SEED_TYPED_FULL := "6186994682829664034"        # 19 digits: the LENGTH leg, the one the cap ate
const SEED_TYPED_ABOVE_INT := "16811688588392450970"  # 20 digits, a valid u64, ABOVE a signed int's ceiling
const SEED_TYPED_ABOVE_U64 := "18446744073709551616"  # u64 max + 1: the field must refuse it
const SEED_TYPED_NOT_DIGITS := "6186 994682"          # a space is not a digit, and neither is a sign
## The truncation the 12-character cap produced, asserted against by NAME so a regression reports the
## seed the player actually lost rather than a length.
const SEED_TRUNCATED_TO := "618699468282"

const EXIT_OK := 0
const EXIT_FAILED := 1

var _root: Control
var _bg: ColorRect
var _shell: MenuShell
var _failures := 0
## The save channel, driven with no server: the harness IS the transport. `_last_request_id` is what
## the fake sender captured, and it is what the canned replies correlate against — so the seam's real
## in-flight bookkeeping is exercised rather than bypassed.
var _save_seam: SaveSlots
## The New Game pane's capacity seam, driven the same way and off the same fake sender.
var _capacity_seam: FactionCapacity
var _last_request_id := 0
var _drift_notice: ConfigDriftNotice


func _ready() -> void:
	# ⛔ **THE RUN OWNS THE POINTER** — a pixel harness must open a REAL window, and a
	# real window receives the human's mouse. See `tools/harness_window.gd`.
	HarnessWindow.seal_from_real_mouse(get_window())
	get_window().size = PREVIEW_SIZE
	# PIN THE INTERFACE SCALE, the same determinism source `ui_preview` / `map_preview` /
	# `band_panel_preview` pin: `ClientSettings` is an autoload that has already read the developer's
	# real `user://client_settings.cfg` and `UiScaler` has already pushed it onto the window's
	# `content_scale_factor`. This harness sizes `_root` to a fixed PREVIEW_SIZE, so a moved slider
	# would leave that root larger than the logical viewport and push the Options pane out of frame —
	# in the ONE PNG that exists to show the Options pane. Reading the real config for the row VALUES
	# is deliberate here (see the docstring); rendering at the real config's SCALE is not.
	# Assign the MEMBER, never `set_ui_scale` (the setter `_save`s over that file), then re-emit
	# `changed` so `UiScaler` applies the pin through its own real path.
	ClientSettings.ui_scale = ClientSettings.UI_SCALE_DEFAULT
	ClientSettings.changed.emit()
	# PIN THE PALETTE, the theme half of the same contamination. `ClientSettings` read the developer's
	# real `user://client_settings.cfg` at boot and `HudPalette.apply()` has ALREADY installed whatever
	# theme it found, so a developer running Kiln would re-tint every frame in this set. Re-applying the
	# default here is safe at any point before UI is built: `HudStyle`/`MapView` and the vocabulary
	# modules are all re-derived by `apply`, and nothing on screen has read a colour yet.
	HudPalette.apply(HudPalette.DEFAULT_THEME)
	# …AND THE SAVED PICK, which is a SECOND setting from the same contaminated file. The Theme row
	# compares the saved pick against the applied palette, so pinning only the palette left the row
	# rendering whatever the developer last chose: on a machine saved to any non-default theme every
	# Options frame came out in the row's PENDING state — not-applied caption, Apply button — and the
	# settled state had no frame at all. Same MEMBER assignment, for the same reason: `set_theme`
	# would write the developer's config.
	ClientSettings.theme = HudPalette.DEFAULT_THEME
	ClientSettings.swipe_zooms = ClientSettings.SWIPE_ZOOMS_DEFAULT
	DirAccess.make_dir_absolute(OUT_DIR)

	_root = Control.new()
	_root.position = Vector2.ZERO
	_root.size = Vector2(PREVIEW_SIZE)
	add_child(_root)

	_bg = ColorRect.new()
	_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_bg.color = HudStyle.GROUND
	_root.add_child(_bg)

	_shell = MENU_SHELL.instantiate()
	_root.add_child(_shell)
	await get_tree().process_frame

	# The title state first: the REAL landing scene with no pane open.
	await _run_landing_title_state()

	# Landing: full-bleed over the dark ground, on the New Game pane (the landing itself opens on NO
	# pane now, so the pane this frame is named for is opened the way a click opens it).
	_bg.color = HudStyle.GROUND
	_shell.mode = MenuShell.LANDING
	if _shell.active_pane() != MenuShell.PANE_NONE:
		_fail("landing: the shell should open with no pane, found '%s'" % _shell.active_pane())
	_shell._activate_item(NEW_GAME_PANE_ID)
	await _settle()
	await _save("menu_landing")

	# Pause: centered card over the scrim, mid-tone "map" behind so the scrim reads.
	_bg.color = MAP_TONE
	_shell.mode = MenuShell.PAUSE
	await _settle()
	await _save("menu_pause")

	# Options pane — the client-settings rows (Fog of war toggle + the two speed sliders). Driven
	# through the same `_activate_item` the nav rail calls, so the pane is built exactly as a click
	# builds it. Rendered from the PAUSE mode; the shared ITEMS registry gives the landing menu the
	# identical pane, so one frame covers both.
	_shell._activate_item(OPTIONS_PANE_ID)
	await _settle()
	# The saved pick and the applied palette agree here, so there is nothing to apply and the Theme row
	# must offer nothing to press. This is the settled half of the pair asserted below.
	if _shell._theme_apply != null and _shell._theme_apply.visible:
		_fail("theme row: the Apply now button is showing with no pending pick")
	if _shell._swipe_picker.selected != int(ClientSettings.SWIPE_ZOOMS_DEFAULT):
		_fail("swipe row: the picker does not open on the saved setting")
	await _save("menu_options")

	# The Fog of war switch while the server refuses fog off (another seat shares the world): it must
	# read ON, disabled, with the reason as its tooltip, and the persisted preference must be untouched.
	# Set through the setter on the autoload, which is a session fact and never writes the cfg file.
	var fog_preference: bool = ClientSettings.fog_of_war_enabled
	ClientSettings.set_fog_off_allowed(false)
	await _settle()
	var fog_toggle: CheckButton = _shell._fog_toggle
	if not (fog_toggle.disabled and fog_toggle.button_pressed and fog_toggle.tooltip_text != ""):
		_fail("fog row: locked state is not disabled + ON + explained")
	if ClientSettings.fog_of_war_enabled != fog_preference:
		_fail("fog row: locking the switch rewrote the persisted preference")
	await _save("menu_options_fog_locked")
	ClientSettings.set_fog_off_allowed(true)
	await _settle()
	if fog_toggle.disabled or fog_toggle.button_pressed != fog_preference:
		_fail("fog row: unlocking did not restore the persisted preference")

	# …AND THE THEME DROPDOWN OPEN. Its own frame because a dropdown is TWO surfaces: the popup is a
	# `PopupMenu` on a separate embedded `Window`, which nothing set on the face reaches, so an
	# unstyled one renders Godot's stock light-grey menu over the console and no closed-face frame can
	# show it. It lands in the capture the way `band_panel_preview`'s confirm dialogs do.
	_shell._theme_picker.show_popup()
	await _settle()
	await _save("menu_options_theme_popup")
	_shell._theme_picker.get_popup().hide()

	# …AND THE ROW IN ITS CHANGED STATE — the only state in which the "Apply now" button exists, so
	# it is the only frame that can show it. The pick is made by assigning the MEMBER
	# `ClientSettings.theme` and rebuilding the pane, never by driving `_on_theme_selected`: that path
	# calls `set_theme`, which SAVES over the developer's real `user://client_settings.cfg` — the same
	# contamination the interface-scale pin above exists to avoid, and this one would overwrite the
	# developer's own saved theme. Rendered from PAUSE, where the button is `armed` and says the
	# run will be lost. NOTHING PRESSES IT: applying reloads the current scene, which would tear down
	# the tree this harness is capturing.
	ClientSettings.theme = PENDING_THEME
	_shell._activate_item(OPTIONS_PANE_ID)
	await _settle()
	_assert_apply_visible("pause")
	await _save("menu_options_theme_pending_pause")

	# The same row in LANDING mode, where no run exists: shorter label, `primary` variant, and the
	# caption without the run-loss clause. `set_mode` rebuilds the active pane, so the row re-derives
	# its wording for the new mode rather than keeping the pause one.
	_bg.color = HudStyle.GROUND
	_shell.mode = MenuShell.LANDING
	await _settle()
	_assert_apply_visible("landing")
	await _save("menu_options_theme_pending_landing")

	await _run_saves_states()
	await _run_title_reachability_states()
	await _run_new_game_states()
	# APPENDED LAST so no earlier frame moves (`.claude/rules/client/harness-menu-workbench.md`).
	await _run_manuals_states()

	_finish()


## **THE TITLE STATE** (`menu_landing_title.png`): `LandingScreen` itself, the rail over the painting and
## its veil with the quote bottom-right. Opening a pane must hide the quote and closing it must bring
## it back; the claim is asserted on the node, and the frame is what a human judges legibility from.
func _run_landing_title_state() -> void:
	var landing: Control = LANDING_SCREEN.instantiate()
	_root.add_child(landing)
	await _settle()
	var quote: Control = landing._quote_box
	var landing_shell: MenuShell = landing._shell
	if landing_shell.active_pane() != MenuShell.PANE_NONE:
		_fail("title state: the landing opened on pane '%s', not none" % landing_shell.active_pane())
	if quote == null or not quote.visible:
		_fail("title state: the quote is not shown with no pane open")
	if landing_shell._pane_panel.visible:
		_fail("title state: a pane card is up with no pane open")
	await _save("menu_landing_title")
	# Ultrawide windows swap in the 32:9 painting, anchored right so the star and fire stay in frame.
	# The window is only PREVIEW_SIZE, so the SHAPES are forced (width kept, height shrunk).
	for shape in ULTRAWIDE_SHAPES:
		landing.size = Vector2(PREVIEW_SIZE.x, PREVIEW_SIZE.x / float(shape["aspect"]))
		await _settle()
		if landing._painting.texture != landing.SPLASH_ULTRAWIDE_TEXTURE:
			_fail("title state: a %s window did not get the ultrawide painting" % shape["frame"])
		await _save(String(shape["frame"]))
	landing.size = Vector2(PREVIEW_SIZE)
	await _settle()
	if landing._painting.texture != landing.SPLASH_TEXTURE:
		_fail("title state: a 16:9 window did not go back to the 16:9 painting")
	landing_shell._activate_item(NEW_GAME_PANE_ID)
	await _settle()
	if quote.visible:
		_fail("title state: the quote stayed up over an open pane")
	landing_shell._show_pane(MenuShell.PANE_NONE)
	if not quote.visible:
		_fail("title state: the quote did not return when the pane closed")
	landing.queue_free()
	await _settle()


## **THE TITLE SCREEN HEALS ITSELF.** The landing opens on NO pane, so the capacity ask, the rail
## notice and the retry clock must all work with none open. No PNG: the claims are on the nodes.
func _run_title_reachability_states() -> void:
	var title_shell: MenuShell = MENU_SHELL.instantiate()
	title_shell.mode = MenuShell.LANDING
	_root.add_child(title_shell)
	await _settle()
	var seam := FactionCapacity.new()
	seam.set_sender(_send)
	title_shell.set_notice(MenuShell.NOTICE_NO_SERVER)
	title_shell.set_faction_capacity(seam)
	if title_shell.active_pane() != MenuShell.PANE_NONE:
		_fail("title reachability: the shell opened pane '%s'" % title_shell.active_pane())
	if seam.state != FactionCapacity.STATE_PENDING:
		_fail("title reachability: injection put no ask in flight with no pane open (%s)" % seam.state)
	if title_shell._capacity_retry.is_stopped():
		_fail("title reachability: a handed-in no-server notice left the retry clock stopped")
	seam.deliver([{"request_id": _last_request_id, "ok": false, "error": FactionCapacity.ERROR_TRANSPORT}])
	await _settle()
	if not title_shell._notice_panel.visible:
		_fail("title reachability: a transport failure raised no notice with no pane open")
	if title_shell._notice_label.text != MenuShell.NOTICE_NO_SERVER:
		_fail("title reachability: the notice reads '%s'" % title_shell._notice_label.text)
	if title_shell.active_pane() != MenuShell.PANE_NONE:
		_fail("title reachability: a failed answer opened pane '%s'" % title_shell.active_pane())
	if title_shell._capacity_retry.is_stopped():
		_fail("title reachability: an unreachable server left the title screen's clock stopped")
	seam.retry()
	seam.deliver([{
		"request_id": _last_request_id,
		"ok": true,
		"kind": FactionCapacity.KIND_CAPACITY,
		"archetypes": _archetype_rows(GRID_TINY),
	}])
	await _settle()
	if title_shell._notice_panel.visible:
		_fail("title reachability: a server answer left the notice up (%s)" % title_shell._notice_label.text)
	if title_shell.active_pane() != MenuShell.PANE_NONE:
		_fail("title reachability: an answer opened pane '%s'" % title_shell.active_pane())
	if not title_shell._capacity_retry.is_stopped():
		_fail("title reachability: the clock kept running after a server answered")
	title_shell.queue_free()
	await _settle()


## **THE NEW GAME PANE'S RIVAL COUNT, over the same fake transport.** The seam is real and so is
## every state below; the only thing standing in for a server is `_send`, which records the request id
## and answers nothing until this harness says so. That is what makes the two states no healthy stack
## can reach — a capacity ask that never answers, and a grid with no room for a second people —
## renderable at all.
func _run_new_game_states() -> void:
	_bg.color = HudStyle.GROUND
	_shell.mode = MenuShell.LANDING
	_capacity_seam = FactionCapacity.new()
	_capacity_seam.set_sender(_send)
	_shell.set_faction_capacity(_capacity_seam)
	_shell._activate_item(NEW_GAME_PANE_ID)
	await _settle()

	# --- the ask in flight: no slider, and a caption saying so -----------------------------------
	if _capacity_seam.state != FactionCapacity.STATE_PENDING:
		_fail("rivals: opening the setup pane put no capacity ask in flight (%s)" % _capacity_seam.state)
	_assert_no_rival_slider("pending")
	await _save("menu_new_game_rivals_pending")

	# --- answered: the slider, opened on the server's default ------------------------------------
	_answer_capacity(GRID_STANDARD)
	await _settle()
	_assert_two_rows_named("answered")
	_assert_sent_counts("an answered ask", {ARCHETYPE_MAJOR: 4, ARCHETYPE_MINOR: 2})
	await _save("menu_new_game_rivals")

	# --- the player picks some. The count is what "Begin the trail" would carry. ------------------
	_drag_rival_slider(ARCHETYPE_MAJOR, CAPACITY_PICKED)
	await _settle()
	_assert_sent_counts("a picked major count", {ARCHETYPE_MAJOR: CAPACITY_PICKED, ARCHETYPE_MINOR: 2})
	await _save("menu_new_game_rivals_picked")

	# --- A GRID WITH NO ROOM. Not a failure, and not rendered as one: no slider, and a caption that
	# says the player will be alone. The pick made above is clamped away by the new ceiling, and the
	# re-ask is driven by a real size click.
	_pick_map_size(SIZE_KEY_SMALLEST)
	if _capacity_seam.state != FactionCapacity.STATE_PENDING:
		_fail("rivals: changing the map size did not re-ask the ceiling (%s)" % _capacity_seam.state)
	_answer_capacity(GRID_ALONE)
	await _settle()
	for id in [ARCHETYPE_MAJOR, ARCHETYPE_MINOR]:
		var locked := _find_slider_for(id)
		if locked == null or locked.editable or int(locked.max_value) != 0:
			_fail("rivals (ceiling 0): the %s row offers a range where the grid seats nobody" % id)
	_assert_sent_counts("a 0 ceiling", {ARCHETYPE_MAJOR: 0, ARCHETYPE_MINOR: 0})
	await _save("menu_new_game_rivals_alone")

	# --- A SERVER ANSWERED AND STILL GAVE NO COUNT, and the screen starts a game anyway. The argument
	# is omitted entirely (`NO_COUNT`), which the server answers with its unattended roster — no
	# rivals — rather than with a number this screen guessed. The caption is what tells the player
	# that. **The token matters here**: it is a refusal a SERVER sent (`wrong_answerer`), which is a
	# different fact from nothing answering at all — that state is `_run_server_unreachable_states`
	# below, and collapsing the two is the defect this pair pins.
	_pick_map_size(SIZE_KEY_ROOMIEST)
	_fail_capacity(FactionCapacity.ERROR_WRONG_ANSWERER)
	await _settle()
	_assert_no_rival_slider("failed")
	if not _shell._resolved_archetype_counts().is_empty():
		_fail("rivals: a failed ask put %s on the wire instead of omitting every token"
			% str(_shell._resolved_archetype_counts()))
	_assert_says_none("a server answered without a count")
	_assert_begin_is_offered("a server answered without a count")
	await _save("menu_new_game_rivals_unavailable")

	await _assert_the_shown_count_is_the_count_sent()
	await _assert_a_later_row_follows_an_earlier_one()
	await _run_rivals_reask_states()
	await _assert_row_height_is_stable()
	await _assert_an_answer_survives_leaving_the_pane()
	_assert_capacity_ids_are_disjoint_from_the_save_seam()
	await _run_server_unreachable_states()
	await _run_landing_notice_state()
	await _run_seed_states()


## **NOTHING IS LISTENING — the state the New Game screen used to blame on the rival count.** With no
## server the ask cannot be answered at all, so no world can be built: the caption names the server and
## "Begin the trail" is DISABLED. Three claims a frame cannot make, in the order the states arrive:
##
##   * a merely PENDING ask disables nothing (the normal case for a moment at every startup);
##   * the retry the shell runs on its own clock does not FLICKER the state it is retrying;
##   * a server that comes back unlocks the screen — the caption, the slider and the button all return.
##
## Driven through the shipped paths throughout: a real map-size click puts the ask in flight, and the
## retry goes through `MenuShell._on_capacity_retry_timeout`, which is what the shell's `Timer` calls.
func _run_server_unreachable_states() -> void:
	_bg.color = HudStyle.GROUND
	_shell.mode = MenuShell.LANDING
	_shell._activate_item(NEW_GAME_PANE_ID)
	await _settle()

	# --- an ask in flight over an answered row: still startable. The ⛔ case — a button that blinked
	# disabled on every open would be worse than the bug being fixed.
	_pick_map_size(SIZE_KEY_STANDARD)
	if _capacity_seam.state != FactionCapacity.STATE_PENDING:
		_fail("rivals: the size click did not put an ask in flight (%s)" % _capacity_seam.state)
	await _settle()
	_assert_begin_is_offered("an ask merely in flight")

	# --- …and nothing answers it. The cause on the caption, the run withheld.
	_fail_capacity(FactionCapacity.ERROR_TRANSPORT)
	await _settle()
	_assert_no_rival_slider("no server")
	_assert_says_none("no server")
	_assert_begin_is_withheld("no server")
	_assert_notice_reads("no server", MenuShell.NOTICE_NO_SERVER)
	if _shell._capacity_retry.is_stopped():
		_fail("rivals: an unreachable server left no clock re-asking, so the screen cannot recover")
	await _save("menu_new_game_rivals_no_server")

	# --- THE RETRY IS NOT A STATE CHANGE. It leaves the seam PENDING, and rendering that as "asking…"
	# would put a caption back under the row and unlock the button every `RIVALS_RETRY_SECONDS`. No
	# PNG: the claim is about the frame NOT changing, which is what a second identical picture cannot
	# show.
	_shell._on_capacity_retry_timeout()
	if _capacity_seam.state != FactionCapacity.STATE_PENDING:
		_fail("rivals: the retry clock put no fresh ask in flight (%s)" % _capacity_seam.state)
	await _settle()
	_assert_says_none("a retry of an unreachable server")
	_assert_begin_is_withheld("a retry of an unreachable server")
	_assert_notice_reads("a retry of an unreachable server", MenuShell.NOTICE_NO_SERVER)

	# --- THE SERVER CAME BACK. The unreachable state must not outlive the problem.
	_answer_capacity(GRID_STANDARD)
	await _settle()
	if _shell._rival_caption.text != MenuShell.RIVALS_CAPTION_SHARED:
		_fail("rivals: an answer after an unreachable server left the caption reading %s"
			% _shell._rival_caption.text)
	_assert_begin_is_offered("the server came back")
	_assert_notice_reads("the server came back", "")
	if _find_slider(_shell._rivals_box) == null:
		_fail("rivals: an answer after an unreachable server offered no slider")
	if not _shell._capacity_retry.is_stopped():
		_fail("rivals: the re-ask clock is still running against a server that answered")
	await _save("menu_new_game_rivals_recovered")
	await _assert_a_bounced_sessions_notice_is_retracted_too()


## **THE LINE A FAILED RUN LEFT BEHIND GOES WITH THE SAME EVIDENCE.** `Main` hands the landing screen
## the shell's own `NOTICE_NO_SERVER` after an unanswered seat claim, so a server that comes up while
## the player is still on this screen must clear THAT copy as well — a stale "cannot connect" over a
## working New Game pane is the defect the retry clock exists to prevent. No PNG: the claim is that a
## box is gone, and the `_recovered` still already shows an empty rail.
func _assert_a_bounced_sessions_notice_is_retracted_too() -> void:
	_shell.set_notice(MenuShell.NOTICE_NO_SERVER)
	_pick_map_size(SIZE_KEY_SMALLEST)
	_fail_capacity(FactionCapacity.ERROR_TRANSPORT)
	await _settle()
	_assert_notice_reads("a bounced session, still unreachable", MenuShell.NOTICE_NO_SERVER)
	if _count_notice_boxes(_shell) != 1:
		_fail("landing notice: the shell says the same thing in %d boxes at once"
			% _count_notice_boxes(_shell))
	_capacity_seam.retry()
	_answer_capacity(GRID_TINY)
	await _settle()
	_assert_notice_reads("a bounced session, after the server answered", "")


## **THE OTHER SCREEN THIS PAIR OF DEFECTS OWNS: a run that could not start at all.** `Main` bounces
## back here when the seat claim goes unanswered, and the reason is shown ON THE RAIL beside New Game
## and Load Game rather than centred alone on a black loading overlay with nothing to press. The
## sentence is the shell's own `NOTICE_NO_SERVER`, which is exactly what `Main` hands back for an
## unanswered claim — one constant, so the frame renders what a player reads and the two paths cannot
## stack into two boxes.
##
## Rendered last, and with the capacity ask still failed, because that is the true shape of the session
## it reports: nothing is listening, so the notice and the withheld Begin are on screen together.
func _run_landing_notice_state() -> void:
	_shell._activate_item(NEW_GAME_PANE_ID)
	# A real size click is what re-asks, and nothing answers it — the same shipped pair the state above
	# uses, rather than poking the seam.
	_pick_map_size(SIZE_KEY_ROOMIEST)
	_fail_capacity(FactionCapacity.ERROR_TRANSPORT)
	_shell.set_notice(MenuShell.NOTICE_NO_SERVER)
	await _settle()
	if not _shell._notice_panel.visible:
		_fail("landing notice: a session's failure was handed in and nothing showed it")
	await _save("menu_landing_seat_refused")


## **AN ANSWER CAN LAND ON A PANE THAT IS GONE**, and it must not take the shell with it. No PNG: the
## failure is an error on a freed node, which either aborts the run or prints and leaves a frame that
## looks entirely normal. The pane is left with an ask in flight, swapped away, given a frame for the
## `queue_free`s to land, and only then answered.
func _assert_an_answer_survives_leaving_the_pane() -> void:
	_pick_map_size(SIZE_KEY_SMALLEST)
	_shell._activate_item(OPTIONS_PANE_ID)
	await _settle()
	_answer_capacity(GRID_TINY)
	await _settle()
	if _capacity_seam.state != FactionCapacity.STATE_READY:
		_fail("rivals: an answer delivered after a pane change left the seam in %s" % _capacity_seam.state)
	# …and the pane still builds afterwards, so the shell is not merely quiet but intact.
	_shell._activate_item(NEW_GAME_PANE_ID)
	await _settle()
	if _find_slider(_shell._rivals_box) == null:
		_fail("rivals: reopening the pane after an off-pane answer offered no slider")


## **THE COUNTS ON SCREEN ARE THE COUNTS ON THE WIRE - including the ones nobody touched, PER
## ARCHETYPE.**
##
## Each row opens on the server's map-scaled offer (4 majors and 2 minors on a Standard grid), and a
## player who never drags a slider still SENDS those numbers: `_on_capacity_changed` seeds the picks from
## the answer and nothing downstream re-derives them. Since an omitted id means the archetype's
## UNATTENDED count - usually zero - a break in that chain is the difference between the world the
## screen promised and an empty one, and it would look completely normal in every frame. No PNG for the
## same reason.
##
## The chain is walked at both ends: the shell's own `new_game_requested`, which is what
## `LandingScreen` stashes, and `Main.new_game_line`, which is what actually reaches the socket.
func _assert_the_shown_count_is_the_count_sent() -> void:
	# **THE STATE A SCREEN NOBODY HAS TOUCHED IS IN**, staged explicitly: the frames above dragged the
	# sliders, and a pick is deliberately kept across pane changes and re-asks, so it would otherwise be
	# inherited here and this assertion would be about a player who DID choose.
	_shell._picked = {}
	_shell._counts = {}
	_pick_map_size(SIZE_KEY_STANDARD)
	_answer_capacity(GRID_STANDARD)
	await _settle()
	var shown := {}
	for id in [ARCHETYPE_MAJOR, ARCHETYPE_MINOR]:
		var slider := _find_slider_for(id)
		if slider == null:
			_fail("shown-is-sent: the answered %s row offered no control to read" % id)
			return
		shown[id] = int(slider.value)
	if shown != {ARCHETYPE_MAJOR: 4, ARCHETYPE_MINOR: 2}:
		_fail("shown-is-sent: the rows opened on %s, not the server's offer of major 4 / minor 2" % str(shown))

	# THE SHELL'S OUTPUT. Driven through the handler the Begin button is connected to - the button
	# itself sits below this harness window's fold, and a click that lands on nothing would assert
	# nothing.
	var emitted := _emitted_request()
	if emitted.is_empty():
		_fail("shown-is-sent: Begin emitted no request")
		return
	var carried := {}
	for entry in (emitted["counts"] as Array):
		carried[String(entry["id"])] = int(entry["count"])
	if carried != shown:
		_fail("shown-is-sent: the rows showed %s and the request carried %s" % [str(shown), str(carried)])

	# THE WIRE. `Main` appends one `<id>=<count>` token per archetype, in catalog order.
	var line: String = MAIN_SCRIPT.new_game_line(
		WIRE_PRESET, WIRE_WIDTH, WIRE_HEIGHT, WIRE_SEED, WIRE_PROFILE, emitted["counts"])
	var expected := "new_game %s %d %d %s %s major=4 minor=2" % [
		WIRE_PRESET, WIRE_WIDTH, WIRE_HEIGHT, WIRE_SEED, WIRE_PROFILE]
	if line != expected:
		_fail("shown-is-sent: the new_game line reads %s, not %s" % [line, expected])
	# An explicit 0 is a token (a player who chose none), distinct from an absent one.
	var explicit_zero: String = MAIN_SCRIPT.new_game_line(
		WIRE_PRESET, WIRE_WIDTH, WIRE_HEIGHT, WIRE_SEED, WIRE_PROFILE,
		[{"id": ARCHETYPE_MAJOR, "count": 0}])
	if not explicit_zero.ends_with(" major=0"):
		_fail("shown-is-sent: an explicit 0 vanished from the line (%s)" % explicit_zero)
	# …and the absent case still carries NOTHING, which is a different request from a trailing 0.
	var omitted: String = MAIN_SCRIPT.new_game_line(
		WIRE_PRESET, WIRE_WIDTH, WIRE_HEIGHT, WIRE_SEED, WIRE_PROFILE, [])
	if omitted != "new_game %s %d %d %s %s" % [WIRE_PRESET, WIRE_WIDTH, WIRE_HEIGHT, WIRE_SEED, WIRE_PROFILE]:
		_fail("shown-is-sent: an unanswered ask put something on the line (%s)" % omitted)
	# Left as it was found: untouched, so the next state stages its own starting point.
	_shell._picked = {}


## **A ROW'S CEILING IS THE ROWS BEFORE IT, so moving an earlier row re-clamps every later one.** The
## Standard grid: the minor row is dragged to its ceiling behind the default 4 majors (10 - 1 - 4 = 5),
## then the major row is raised to 6 and the minor row's ceiling becomes 10 - 1 - 6 = 3 - its slider's
## bound, its readout and the count that would be SENT must all follow, in place (the same node).
## Asserted on the rows AND the wire, because a slider that clamps visually while the model keeps 5
## would send a count the screen no longer shows.
func _assert_a_later_row_follows_an_earlier_one() -> void:
	_shell._picked = {}
	_shell._counts = {}
	_pick_map_size(SIZE_KEY_STANDARD)
	_answer_capacity(GRID_STANDARD)
	await _settle()
	var minor := _find_slider_for(ARCHETYPE_MINOR)
	if minor == null:
		_fail("re-clamp: no minor slider to drag")
		return
	var minor_id := minor.get_instance_id()
	_drag_rival_slider(ARCHETYPE_MINOR, MINOR_PICKED_HIGH)
	_assert_sent_counts("a minor pick at its ceiling", {ARCHETYPE_MAJOR: 4, ARCHETYPE_MINOR: MINOR_PICKED_HIGH})
	_drag_rival_slider(ARCHETYPE_MAJOR, MAJOR_PICKED_HIGH)
	await _settle()
	if int(minor.max_value) != MINOR_CEILING_AFTER_HIGH_MAJOR:
		_fail("re-clamp: the minor slider's bound is %d after 6 majors, not %d"
			% [int(minor.max_value), MINOR_CEILING_AFTER_HIGH_MAJOR])
	if int(minor.value) != MINOR_CEILING_AFTER_HIGH_MAJOR:
		_fail("re-clamp: the minor slider still shows %d under a ceiling of %d"
			% [int(minor.value), MINOR_CEILING_AFTER_HIGH_MAJOR])
	if _find_slider_for(ARCHETYPE_MINOR) != minor or minor.get_instance_id() != minor_id:
		_fail("re-clamp: the minor row was rebuilt under the player instead of updated in place")
	_assert_sent_counts("a major raise that squeezes the minor row",
		{ARCHETYPE_MAJOR: MAJOR_PICKED_HIGH, ARCHETYPE_MINOR: MINOR_CEILING_AFTER_HIGH_MAJOR})
	await _save("menu_new_game_archetypes_reclamped")
	_shell._picked = {}
	# Moved off Standard so the next state's click on it is a real re-ask that re-seeds the rows.
	_pick_map_size(SIZE_KEY_ROOMIEST)


## The rows the reply named, each under the server's label and in the reply's order - and nothing in
## the pane names an archetype of its own.
func _assert_two_rows_named(state_name: String) -> void:
	var headings: Array = []
	for child in _shell._rivals_box.get_children():
		if child is Label and child != _shell._rival_caption and not (child as Label).text.is_empty():
			headings.append((child as Label).text)
	var wanted := [LABEL_MAJOR.to_upper(), LABEL_MINOR.to_upper()]
	if headings != wanted:
		_fail("rows (%s): the headings read %s, not the server's labels %s" % [state_name, str(headings), str(wanted)])


## What a Begin pressed now would carry, per archetype, against what the rows should be sending.
func _assert_sent_counts(state_name: String, expected: Dictionary) -> void:
	var actual := {}
	for entry in _shell._resolved_archetype_counts():
		actual[String(entry["id"])] = int(entry["count"])
	if actual != expected:
		_fail("rivals (%s): the wire carries %s, not %s" % [state_name, str(actual), str(expected)])


## **THE SEED THE PLAYER TYPES BACK IN, AND WHETHER IT REACHES THE SOCKET UNCHANGED.** Reported from
## play: the field capped at 12 characters, so a 19-digit seed the client itself had minted came back
## as `618699468282` and replayed a different world — a defect nothing on screen could show, because
## the truncated field looks exactly like a field.
##
## Every leg asserts the COMPOSED `new_game` LINE, never an internal: the seed's whole journey is
## field → `new_game_requested` → the handoff dict → `Main.new_game_line`, and the corruption this
## covers happens in the TYPE that journey is made in. A GDScript `int` is signed 64-bit and the
## server parses a u64, so the top half of the seed range — `SEED_TYPED_ABOVE_INT`, one of the three
## seeds from the session that reported this — cannot survive a numeric hop at all.
##
## The last two legs are the affordance's half of the same contract: a seed the server could not
## parse is refused HERE, with a caption and a locked Begin, rather than sent and left to strand the
## client on a loading overlay that never lifts.
##
## Staged, not inherited: `_run_landing_notice_state` leaves the screen believing nothing is
## listening, which withholds Begin for a reason that has nothing to do with the seed.
func _run_seed_states() -> void:
	_shell._activate_item(NEW_GAME_PANE_ID)
	_pick_map_size(SIZE_KEY_STANDARD)
	_answer_capacity(GRID_STANDARD)
	_shell.set_notice("")
	await _settle()
	_assert_begin_is_offered("a seeded screen with a server answering")

	_assert_the_seed_field_fits_a_full_seed()
	await _assert_a_seed_reaches_the_wire_intact(SEED_TYPED_FULL)
	await _assert_a_seed_reaches_the_wire_intact(SEED_TYPED_ABOVE_INT)
	await _assert_an_empty_field_means_unseeded()
	await _assert_a_seed_is_refused(SEED_TYPED_ABOVE_U64, "above u64 max")
	await _save("menu_new_game_seed_refused")
	await _assert_a_seed_is_refused(SEED_TYPED_NOT_DIGITS, "not digits")

	# Left as it was found, so nothing downstream inherits a refused field.
	_type_seed(MenuShell.SEED_UNSEEDED)
	await _settle()


## **THE CAP IS WIDE ENOUGH FOR A WHOLE u64, AND THE FIELD IS WIDE ENOUGH TO READ ONE.** Two claims,
## because they fail differently: too small a cap eats digits, too narrow a field scrolls them out of
## sight. The width is MEASURED against the field's own font and the padding `HudStyle.apply_line_edit`
## sets, so the constant cannot be left behind by a theme change — and it is measured against the
## CONSTANT rather than the rendered rect, since the field is `SIZE_FILL` inside a pane far wider than
## its minimum and would pass on any value at this window size.
func _assert_the_seed_field_fits_a_full_seed() -> void:
	if MenuShell.SEED_MAX_LENGTH < MenuShell.SEED_MAX_TEXT.length():
		_fail("seed: the field caps at %d characters, so the largest seed (%s, %d digits) cannot be typed"
			% [MenuShell.SEED_MAX_LENGTH, MenuShell.SEED_MAX_TEXT, MenuShell.SEED_MAX_TEXT.length()])
	var field: LineEdit = _shell._seed_edit
	if field == null:
		_fail("seed: the setup pane built no seed field")
		return
	var font := field.get_theme_font("font")
	var font_size := field.get_theme_font_size("font_size")
	var box := field.get_theme_stylebox("normal")
	var needed := font.get_string_size(
		MenuShell.SEED_MAX_TEXT, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	needed += box.content_margin_left + box.content_margin_right
	print("menu_preview: a full seed needs %.1fpx in the field's font; the minimum is %.1fpx"
		% [needed, MenuShell.SEED_FIELD_MIN_WIDTH])
	if MenuShell.SEED_FIELD_MIN_WIDTH < needed:
		_fail("seed: the field's minimum width is %.1fpx and a full seed needs %.1fpx, so it clips"
			% [MenuShell.SEED_FIELD_MIN_WIDTH, needed])


## One typed seed, walked to the wire. The `new_game` line is built by `Main`'s OWN static composer
## from the payload the shell emitted, so nothing between the keystroke and the socket is restated
## here.
func _assert_a_seed_reaches_the_wire_intact(typed: String) -> void:
	_type_seed(typed)
	await _settle()
	if _shell._seed_edit.text != typed:
		_fail("seed: typing %s left the field holding %s%s"
			% [typed, _shell._seed_edit.text,
				" — the truncation this covers" if _shell._seed_edit.text == SEED_TRUNCATED_TO else ""])
	_assert_begin_is_offered("a valid seed of %d digits" % typed.length())
	var line := _line_for_the_emitted_request("seed %s" % typed)
	if line == "":
		return
	if not line.contains(" %s " % typed):
		_fail("seed: %s was typed and the new_game line reads %s" % [typed, line])
	# THE SUMMARY ROW, which is what a player copies the seed down FROM.
	if not _summary_shows(typed):
		_fail("seed: the summary does not show %s (it reads %s)" % [typed, _summary_text()])


## An untouched field is not an error and not a seed: it is `0`, "derive from the run clock", and the
## line must carry that rather than an empty slot that would shift every argument after it.
func _assert_an_empty_field_means_unseeded() -> void:
	_type_seed("")
	await _settle()
	_assert_begin_is_offered("an empty seed field")
	var line := _line_for_the_emitted_request("an empty seed")
	if line == "":
		return
	if not line.contains(" %s %s" % [MenuShell.SEED_UNSEEDED, WIRE_PROFILE]):
		_fail("seed: an empty field composed %s, not the unseeded %s" % [line, MenuShell.SEED_UNSEEDED])


## A seed the server cannot parse. **The refusal is the affordance, not a round trip**: the caption
## under the field says which rule was broken and Begin is LOCKED, because the alternative — sending
## it — leaves the client on a loading overlay forever with nothing to press.
func _assert_a_seed_is_refused(typed: String, state_name: String) -> void:
	_type_seed(typed)
	await _settle()
	_assert_begin_is_withheld("a seed %s" % state_name)
	if _shell._seed_note == null or _shell._seed_note.text == MenuShell.SEED_NOTE_HINT:
		_fail("seed (%s): %s is refused and nothing under the field says so" % [state_name, typed])
	var emitted := _emitted_request()
	if not emitted.is_empty():
		_fail("seed (%s): a seed that cannot be parsed was still sent (%s)"
			% [state_name, MAIN_SCRIPT.new_game_line(WIRE_PRESET, WIRE_WIDTH, WIRE_HEIGHT,
				String(emitted["seed"]), WIRE_PROFILE, emitted["counts"])])


## Type into the REAL field, through the path that enforces its cap. `set_text` does not, so assigning
## would leave this harness green against the 12-character cap that caused the defect;
## `insert_text_at_caret` truncates exactly as a keystroke does. It emits no `text_changed`, so the
## shell's own connection is fired here — the shipped handler, not a copy of it.
func _type_seed(text: String) -> void:
	var field: LineEdit = _shell._seed_edit
	field.clear()
	field.insert_text_at_caret(text)
	field.text_changed.emit(field.text)


## The shell's `new_game_requested` payload for a Begin pressed now, or `{}` if it emitted nothing.
## Driven through the handler the button is connected to: the button sits below this harness window's
## fold, and a click that landed on nothing would assert nothing.
func _emitted_request() -> Dictionary:
	# MUTATED, never reassigned: a GDScript lambda captures a local by value, so `captured = {…}` would
	# rebind the lambda's own copy and this function would report every press as "emitted nothing".
	var captured := {}
	var sink := func(preset: String, w: int, h: int, seed: String, profile: String, counts: Array) -> void:
		captured["preset"] = preset
		captured["width"] = w
		captured["height"] = h
		captured["seed"] = seed
		captured["profile"] = profile
		captured["counts"] = counts
	_shell.new_game_requested.connect(sink)
	_shell._on_begin_pressed()
	_shell.new_game_requested.disconnect(sink)
	return captured


## The `new_game` command line a Begin pressed now would put on the socket — the shell's payload,
## composed by `Main`'s own static builder. `""` (already reported) when nothing was emitted.
func _line_for_the_emitted_request(state_name: String) -> String:
	var emitted := _emitted_request()
	if emitted.is_empty():
		_fail("seed: Begin emitted no request at all with %s in the field" % state_name)
		return ""
	return MAIN_SCRIPT.new_game_line(
		String(emitted["preset"]), int(emitted["width"]), int(emitted["height"]),
		String(emitted["seed"]), String(emitted["profile"]), emitted["counts"])


## Everything the summary row says, in one string — the row is a box of key/value pairs, so the
## assertion reads it the way a player does rather than indexing into it.
func _summary_text() -> String:
	var parts := PackedStringArray()
	for pair in _shell._summary_box.get_children():
		for label in pair.get_children():
			if label is Label:
				parts.append(label.text)
	return " ".join(parts)


func _summary_shows(value: String) -> bool:
	return _summary_text().contains(value)


## **THE MAP-SIZE CLICK, WHICH IS THE ONE THE PLAYER MAKES REPEATEDLY.** A re-ask must not take the
## control away and put it back: the row was destroyed and redrawn on every click, and because the
## pending caption is a different height from the slider row, every row below it jumped — a visible
## flash, reported from a playtest.
##
## The two frames are the ask IN FLIGHT over a previous answer and the new answer landed, so the
## before/after is readable rather than inferred. **The identity check is what a frame cannot show**:
## a torn-down-and-rebuilt row renders identically to a preserved one, so the slider's instance id is
## carried across the click, and its RECT is compared too — the flash was layout, not just identity.
func _run_rivals_reask_states() -> void:
	# Start from a genuinely answered row, with a pick on it. The incoming size is the roomiest (the
	# failed state left it there), and `_on_size_input` ignores a click on the size already selected,
	# so this walk moves standard -> roomiest.
	_pick_map_size(SIZE_KEY_STANDARD)
	_answer_capacity(GRID_STANDARD)
	await _settle()
	_drag_rival_slider(ARCHETYPE_MAJOR, CAPACITY_PICKED)
	await _settle()
	var before := _find_slider_for(ARCHETYPE_MAJOR)
	if before == null:
		_fail("rivals re-ask: no slider to preserve before the size click")
		return
	var before_id := before.get_instance_id()
	var before_rect := before.get_global_rect()
	var before_height := _shell._rivals_box.size.y
	# The summary reads the same resolved count the wire would carry, so it flickers with it.
	var before_summary := str(_shell._resolved_archetype_counts())

	# THE CLICK. The ask is now in flight and the answer has not landed.
	_pick_map_size(SIZE_KEY_ROOMIEST)
	await _settle()
	var during := _find_slider_for(ARCHETYPE_MAJOR)
	if during == null:
		_fail("rivals re-ask: the control vanished while the new ceiling was in flight")
	elif during.get_instance_id() != before_id:
		_fail("rivals re-ask: the control was rebuilt (%d -> %d) rather than left alone"
			% [before_id, during.get_instance_id()])
	elif during.get_global_rect() != before_rect:
		_fail("rivals re-ask: the control moved during the ask (%s -> %s)"
			% [str(before_rect), str(during.get_global_rect())])
	if _shell._rivals_box.size.y != before_height:
		_fail("rivals re-ask: the row changed height during the ask (%f -> %f)"
			% [before_height, _shell._rivals_box.size.y])
	if str(_shell._resolved_archetype_counts()) != before_summary:
		_fail("rivals re-ask: the counts flipped to %s during the ask (were %s)"
			% [str(_shell._resolved_archetype_counts()), before_summary])
	if not _summary_text().contains(LABEL_MAJOR.to_upper()) or not _summary_text().contains(LABEL_MINOR.to_upper()):
		_fail("rivals re-ask: the summary lost the server's labels during the ask (%s)" % _summary_text())
	_assert_sent_counts("a re-ask in flight", {ARCHETYPE_MAJOR: CAPACITY_PICKED, ARCHETYPE_MINOR: 2})
	await _save("menu_new_game_rivals_reask")

	# …and the answer lands, updating the SAME nodes: new ceiling, pick clamped to it. The ROOMIEST
	# grid's own pair — the click above asked about that map, so this is the answer it would get.
	_answer_capacity(GRID_HUGE)
	await _settle()
	var after := _find_slider_for(ARCHETYPE_MAJOR)
	if after == null:
		_fail("rivals re-ask: the answer left no control at all")
	elif after.get_instance_id() != before_id:
		_fail("rivals re-ask: the answer replaced the control instead of updating it")
	elif int(after.max_value) != HUGE_MAJOR_CEILING:
		_fail("rivals re-ask: the control kept the old ceiling %d, not the answered %d"
			% [int(after.max_value), HUGE_MAJOR_CEILING])
	await _save("menu_new_game_rivals_reasked")


## **THE ROW HOLDS ITS HEIGHT WHATEVER STATE IT IS IN**, so the seed field and the actions row below
## it do not move as answers land. No PNG of its own: it is a comparison BETWEEN states, which is
## exactly what a still cannot carry.
func _assert_row_height_is_stable() -> void:
	# Incoming size is the roomiest; each step names a different one so every click really re-asks,
	# and each is answered with ITS OWN grid's numbers.
	_pick_map_size(SIZE_KEY_SMALLEST)
	_answer_capacity(GRID_TINY)
	await _settle()
	var with_slider := _shell._rivals_box.size.y
	_pick_map_size(SIZE_KEY_STANDARD)
	_answer_capacity(GRID_ALONE)
	await _settle()
	var without_slider := _shell._rivals_box.size.y
	if with_slider != without_slider:
		_fail("rivals: the row is %f tall with a slider and %f without, so everything below it jumps"
			% [with_slider, without_slider])


## No slider means no range was invented. Checked rather than eyeballed: a control that quietly
## appeared with a 0..0 range would look like a deliberate layout in the frame.
func _assert_no_rival_slider(state_name: String) -> void:
	if _find_slider(_shell._rivals_box) != null:
		_fail("rivals (%s): a slider is offered with no ceiling to offer it against" % state_name)


## **ONLY AN UNREACHABLE SERVER BLOCKS THE RUN.** Every other unanswered state still owes the player a
## game they can start — a count is simply omitted — so this asserts the button is both THERE and live.
func _assert_begin_is_offered(state_name: String) -> void:
	var begin := _find_button(_shell, BEGIN_BUTTON_LABEL)
	if begin == null:
		_fail("rivals (%s): there is no way to begin the run at all" % state_name)
	elif begin.disabled:
		_fail("rivals (%s): the run is blocked by a state that can still start one" % state_name)


## …and its twin: with nothing listening, the button must be present and LOCKED. Present, because a
## vanished action is a layout the player cannot ask about; locked, because pressing it swapped to a
## `Main` that sat on a black loading screen forever.
func _assert_begin_is_withheld(state_name: String) -> void:
	var begin := _find_button(_shell, BEGIN_BUTTON_LABEL)
	if begin == null:
		_fail("rivals (%s): the primary action vanished instead of locking" % state_name)
	elif not begin.disabled:
		_fail("rivals (%s): a run that cannot work is still offered" % state_name)


## **THE ONE PLACE THIS SCREEN EXPLAINS ITSELF.** A greyed-out "Begin the trail" with nothing saying
## why is the state this notice exists to prevent, and `""` is the assertion that it CLEARS — which is
## the half that pins a stale "cannot connect" cannot outlive the server coming back.
func _assert_notice_reads(state_name: String, expected: String) -> void:
	var panel := _shell._notice_panel
	if panel == null or not is_instance_valid(panel):
		_fail("notice (%s): the rail has no notice box at all" % state_name)
		return
	if expected.is_empty():
		if panel.visible:
			_fail("notice (%s): a notice is still on screen reading %s"
				% [state_name, _shell._notice_label.text])
		return
	if not panel.visible:
		_fail("notice (%s): nothing on screen says why" % state_name)
	elif _shell._notice_label.text != expected:
		_fail("notice (%s): the rail reads %s" % [state_name, _shell._notice_label.text])


## How many VISIBLE boxes carry the notice sentence. One is the contract: the shell's own unreachable
## state and a bounced session's handed-in line are the same fact, and a player must not read it twice.
func _count_notice_boxes(node: Node) -> int:
	var found := 0
	if node is Label and (node as Label).text == MenuShell.NOTICE_NO_SERVER and (node as Label).is_visible_in_tree():
		found += 1
	for child in node.get_children():
		found += _count_notice_boxes(child)
	return found


## **AN UNANSWERED ASK STATES ITS COUNT AND EXPLAINS NOTHING.** Two claims in one, because they are one
## decision: the readout reads `None` — the count the world will actually be built with — and the
## caption is EMPTY, no sentence about servers or capacity queries. Asserted rather than eyeballed
## because a paragraph creeping back under this row looks like a deliberate caption in a frame.
func _assert_says_none(state_name: String) -> void:
	var readout := _find_readout(_shell._rivals_box)
	if readout == null:
		_fail("rivals (%s): the row shows no count at all" % state_name)
	elif readout.text != MenuShell.RIVALS_READOUT_NONE:
		_fail("rivals (%s): the readout reads %s, not the count that will be used"
			% [state_name, readout.text])
	if _shell._rival_caption == null or not is_instance_valid(_shell._rival_caption):
		_fail("rivals (%s): the caption node is gone, so the row's height is not held" % state_name)
	elif _shell._rival_caption.text != "":
		_fail("rivals (%s): an unanswered ask explains itself on screen: %s"
			% [state_name, _shell._rival_caption.text])


## The capacity seam's ids must not be read by the save seam, which shares its drain. Both are built
## in one `_ready` on the landing screen, so the microsecond clock alone cannot separate them — the
## shared allocator's tie-break count is what does, and this is what fails if it goes away.
func _assert_capacity_ids_are_disjoint_from_the_save_seam() -> void:
	var saves := SaveSlots.new()
	saves.set_sender(_send)
	saves.refresh()
	var save_id := _last_request_id
	var capacity := FactionCapacity.new()
	capacity.set_sender(_send)
	var grid: Dictionary = MapSizes.option_for(MapSizes.DEFAULT_KEY)
	capacity.request(int(grid["width"]), int(grid["height"]))
	if _last_request_id == save_id:
		_fail("rivals: the capacity seam spent id %d, which the save seam still has in flight" % save_id)
	# …and the capacity ANSWER must reach nothing on the save seam, which is the consequence.
	saves.deliver([{
		"request_id": _last_request_id,
		"ok": true,
		"kind": FactionCapacity.KIND_CAPACITY,
		"archetypes": _archetype_rows(GRID_STANDARD),
	}])
	if saves.list_state != SaveSlots.LIST_PENDING:
		_fail("rivals: a capacity answer moved the save seam's list to %s" % saves.list_state)


## A grid fixture as the bridge publishes it: `archetypes: [{id, display_label, site_count,
## default_count}]` in catalog order.
func _archetype_rows(grid: Array) -> Array:
	var rows: Array = []
	for entry in grid:
		rows.append({
			"id": entry[0],
			"display_label": entry[1],
			"site_count": entry[2],
			"default_count": entry[3],
		})
	return rows


## Answer the ask the seam has in flight, in the bridge's own reply shape.
func _answer_capacity(grid: Array) -> void:
	_capacity_seam.deliver([{
		"request_id": _last_request_id,
		"ok": true,
		"kind": FactionCapacity.KIND_CAPACITY,
		"archetypes": _archetype_rows(grid),
	}])


func _fail_capacity(token: String) -> void:
	_capacity_seam.deliver([{
		"request_id": _last_request_id,
		"ok": false,
		"error": token,
	}])


## Click a map size, through the shipped `_on_size_input`. **That is what re-asks**: the ceiling is
## about the grid being made, so a new size is a new question — and it is also how a pick made on a
## roomier map meets a smaller one's ceiling.
func _pick_map_size(key: String) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	_shell._on_size_input(click, key)


## Move the slider through its own `value_changed`, so the pick goes down the shipped path.
func _drag_rival_slider(id: String, count: int) -> void:
	var slider := _find_slider_for(id)
	if slider == null:
		_fail("rivals: no %s slider to drag" % id)
		return
	slider.value = count


## The slider of one archetype row, by the id the reply named it with.
func _find_slider_for(id: String) -> HSlider:
	var rows: Dictionary = _shell._rival_rows
	if not rows.has(id):
		return null
	var slider: HSlider = (rows[id] as Dictionary).get("slider", null)
	return slider if slider != null and is_instance_valid(slider) else null


## The first count readout under a node - the one the unanswered row carries.
func _find_readout(node: Node) -> Label:
	if node is Label and (node as Label).custom_minimum_size.x == MenuShell.RIVALS_READOUT_MIN_WIDTH:
		return node as Label
	for child in node.get_children():
		var found := _find_readout(child)
		if found != null:
			return found
	return null


func _find_slider(node: Node) -> HSlider:
	if node == null or not is_instance_valid(node):
		return null
	if node is HSlider:
		return node as HSlider
	for child in node.get_children():
		var found := _find_slider(child)
		if found != null:
			return found
	return null


## **THE LOAD / SAVE PANES, over a fake transport.** The seam is real, its decode and routing are
## real, and every frame below is the shipped builder rendering the seam's actual state — the only
## thing standing in for a server is `_send`, which records the request id and answers nothing until
## this harness says so. That is what lets the failure states (no server, no saves, a refused name)
## be rendered at all: none of them is reachable from a healthy stack.
func _run_saves_states() -> void:
	_save_seam = SaveSlots.new()
	_save_seam.set_sender(_send)
	_shell.set_save_slots(_save_seam)

	# --- LOAD, on the landing screen: the list, from a real `list_saves` answer -------------------
	_bg.color = HudStyle.GROUND
	_shell.mode = MenuShell.LANDING
	_shell._activate_item(LOAD_PANE_ID)
	_answer_list(_slot_fixtures())
	await _settle()
	if _save_seam.list_state != SaveSlots.LIST_READY:
		_fail("load list: a delivered answer left the seam in %s" % _save_seam.list_state)
	await _save("menu_load_list")

	# --- …with a row selected, which is what arms the buttons ------------------------------------
	_select(FIXTURE_SLOT_MIDWINTER)
	await _settle()
	await _save("menu_load_selected")

	# --- …and the DELETE two-step armed. The confirm button carries what it will destroy, which is
	#     this shell's whole confirmation pattern — there is no modal.
	_shell._on_delete_pressed()
	await _settle()
	_assert_confirm_names_the_slot()
	await _save("menu_load_delete_confirm")
	_shell._on_delete_cancelled()

	# --- LOAD from inside a run: the same pane, the destructive wording ---------------------------
	_bg.color = MAP_TONE
	_shell.mode = MenuShell.PAUSE
	_shell._activate_item(LOAD_PANE_ID)
	_answer_list(_slot_fixtures())
	_select(FIXTURE_SLOT_MIDWINTER)
	await _settle()
	await _save("menu_load_in_run")

	# --- SAVE: a NEW slot name typed into the field ----------------------------------------------
	_shell._activate_item(SAVE_PANE_ID)
	_answer_list(_slot_fixtures())
	_type(TYPED_NEW_NAME)
	await _settle()
	await _save("menu_save")

	# --- …the same field naming a slot that EXISTS, which is a different act and says so ----------
	_type(FIXTURE_SLOT_MIDWINTER)
	await _settle()
	await _save("menu_save_overwrite")

	# --- …and the reserved name, refused under the field rather than by a round trip --------------
	_type(TYPED_RESERVED_NAME)
	await _settle()
	if SaveSlots.slot_name_error(TYPED_RESERVED_NAME) == "":
		_fail("slot names: the reserved autosave slot was accepted by the whitelist")
	await _save("menu_save_reserved_name")
	_type("")

	# --- NOTHING SAVED YET. `LIST_READY` with no rows, which is an invitation and not a failure ---
	_shell._activate_item(LOAD_PANE_ID)
	_answer_list([])
	await _settle()
	await _save("menu_load_empty")

	# --- NO SERVER. The landing screen is reachable with none, so this is a first-run state, not an
	#     edge case: it must name the problem and offer the ask again.
	_shell._activate_item(LOAD_PANE_ID)
	_fail_list(SaveSlots.ERROR_TRANSPORT)
	await _settle()
	if _save_seam.list_state != SaveSlots.LIST_FAILED:
		_fail("no-server list: a refusal left the seam in %s" % _save_seam.list_state)
	await _save("menu_load_no_server")

	await _run_scenario_states()
	await _run_long_list_states()

	# --- THE CONFIG-DRIFT NOTICE. Not part of the shell — `Main` raises it over the loaded world —
	#     but it is the other half of this feature's UI and this is the harness that can see it.
	_drift_notice = ConfigDriftNotice.new()
	_root.add_child(_drift_notice)
	_drift_notice.show_drift(DRIFT_FIXTURE)
	await _settle()
	if not _drift_notice.visible:
		_fail("config drift: a non-empty drift list rendered nothing")
	await _save("config_drift")

	await _assert_text_focus_is_handed_back()
	await _assert_caret_survives_a_mid_string_edit()
	_assert_request_ids_do_not_repeat_across_seams()


# ---- scenario-listing fixtures --------------------------------------------------------------------
const SCENARIO_PUBLIC_PATH := "public:tutorial_valley.json"
const SCENARIO_PUBLIC_NAME := "Tutorial Valley"
const SCENARIO_PUBLIC_NOTE := "A gentle start for a first run."
const SCENARIO_DEV_PATH := "scenarios/larder_stress.json"
const SCENARIO_DEV_NAME := "Larder stress"
const SCENARIO_DEV_NOTE := "Fifty hungry workers and a barren hex ring, built to check that the stores run dry exactly when the staffing math says they should, turn after turn."
const SCENARIO_DEV_OTHER_PATH := "scenarios/battle_line.json"
const SCENARIO_DEV_OTHER_NAME := "Battle line"
const SCENARIO_DEV_OTHER_NOTE := "Two armies, one ford."
const SCENARIO_REFUSAL_FIRST := "bands[0].tile: off the map"
const SCENARIO_REFUSAL_SECOND := "herds[2].species: unknown"

var _scenario_seam: ScenarioListing
var _scenario_request_id := 0
var _scenario_asks: Array = []


## **THE SCENARIO GROUPS OF THE LOAD PANE**, over a fake transport, through the seam's real `deliver`.
func _run_scenario_states() -> void:
	_scenario_seam = ScenarioListing.new()
	_scenario_seam.set_sender(_scenario_send)
	_shell.set_scenario_listing(_scenario_seam)
	var loads: Array = []
	_shell.scenario_load_requested.connect(func(path: String, scenario_name: String) -> void:
		loads.append({"path": path, "name": scenario_name}))
	var finished: Array = []
	_scenario_seam.load_finished.connect(func(path: String, ok: bool, transport: bool, refusals: Array) -> void:
		finished.append({"path": path, "ok": ok, "transport": transport, "refusals": refusals}))

	# --- developer entries only: the public group must not be drawn at all ------------------------
	_bg.color = HudStyle.GROUND
	_shell.mode = MenuShell.LANDING
	_shell._activate_item(LOAD_PANE_ID)
	_answer_list(_slot_fixtures())
	_answer_scenarios([_scenario_row(SCENARIO_DEV_PATH, SCENARIO_DEV_NAME, SCENARIO_DEV_NOTE, false),
		_scenario_row(SCENARIO_DEV_OTHER_PATH, SCENARIO_DEV_OTHER_NAME, SCENARIO_DEV_OTHER_NOTE, false)])
	await _settle()
	if _scenario_seam.public_scenarios.size() != 0 or _scenario_seam.developer_scenarios.size() != 2:
		_fail("scenarios: a dev-only listing split into %d public / %d dev" % [
			_scenario_seam.public_scenarios.size(), _scenario_seam.developer_scenarios.size()])
	if _label_with_text(_shell, MenuShell.SCENARIOS_HEADER.to_upper()) != null:
		_fail("scenarios: an empty public group was drawn")
	if _label_with_text(_shell, MenuShell.DEV_SCENARIOS_HEADER.to_upper()) == null:
		_fail("scenarios: the developer group header is missing")
	await _save("menu_load_scenarios_dev")

	# --- both groups, public first, with a scenario selected --------------------------------------
	_shell._activate_item(LOAD_PANE_ID)
	_answer_list(_slot_fixtures())
	_answer_scenarios([_scenario_row(SCENARIO_PUBLIC_PATH, SCENARIO_PUBLIC_NAME, SCENARIO_PUBLIC_NOTE, true),
		_scenario_row(SCENARIO_DEV_PATH, SCENARIO_DEV_NAME, SCENARIO_DEV_NOTE, false)])
	_select(FIXTURE_SLOT_MIDWINTER)
	_click_scenario(SCENARIO_PUBLIC_PATH)
	await _settle()
	if _shell._selected_slot != "":
		_fail("scenarios: selecting a scenario left the save selected")
	var load_button := _find_button(_shell, MenuShell.LOAD_BUTTON_LABEL)
	if load_button == null or load_button.disabled:
		_fail("scenarios: a selected scenario left the Load button unavailable")
	await _save("menu_load_scenarios_both")
	_select(FIXTURE_SLOT_MIDWINTER)
	if _shell._selected_scenario != "":
		_fail("scenarios: selecting a save left the scenario selected")
	_click_scenario(SCENARIO_PUBLIC_PATH)
	_shell._on_load_pressed()
	if loads.size() != 1 or String(loads[0]["path"]) != SCENARIO_PUBLIC_PATH \
			or String(loads[0]["name"]) != SCENARIO_PUBLIC_NAME:
		_fail("scenarios: Load did not emit the listed path and name (%s)" % str(loads))

	# --- in a run, the same pane under the destructive wording ------------------------------------
	_bg.color = MAP_TONE
	_shell.mode = MenuShell.PAUSE
	_shell._activate_item(LOAD_PANE_ID)
	_answer_list(_slot_fixtures())
	_answer_scenarios([_scenario_row(SCENARIO_DEV_PATH, SCENARIO_DEV_NAME, SCENARIO_DEV_NOTE, false)])
	_click_scenario(SCENARIO_DEV_PATH)
	await _settle()
	await _save("menu_load_scenarios_in_run")

	# --- a failed listing shows NO scenario groups ------------------------------------------------
	_shell.mode = MenuShell.LANDING
	_shell._activate_item(LOAD_PANE_ID)
	_scenario_seam.deliver([{"request_id": _scenario_request_id, "ok": false, "error": "transport"}])
	if _scenario_seam.has_any():
		_fail("scenarios: a failed listing left entries behind")
	_answer_list(_slot_fixtures())
	await _settle()
	if _label_with_text(_shell, MenuShell.DEV_SCENARIOS_HEADER.to_upper()) != null:
		_fail("scenarios: a failed listing still drew a group")

	# --- the load ask and its answers --------------------------------------------------------------
	if not _scenario_seam.request_load(SCENARIO_PUBLIC_PATH):
		_fail("scenarios: request_load was refused with no load in flight")
	if String(_scenario_asks.back()["ask"].get("path", "")) != SCENARIO_PUBLIC_PATH \
			or String(_scenario_asks.back()["ask"].get("kind", "")) != ScenarioListing.KIND_LOAD:
		_fail("scenarios: the load ask did not carry the path as listed: %s" % str(_scenario_asks.back()))
	_scenario_seam.deliver([{"request_id": _scenario_request_id, "ok": false, "error": "",
		"refusals": [SCENARIO_REFUSAL_FIRST, SCENARIO_REFUSAL_SECOND]}])
	if finished.size() != 1 or bool(finished[0]["ok"]) or bool(finished[0]["transport"]) \
			or (finished[0]["refusals"] as Array).size() != 2:
		_fail("scenarios: a refusal reply finished as %s" % str(finished))
	_scenario_seam.request_load(SCENARIO_PUBLIC_PATH)
	_scenario_seam.deliver([{"request_id": _scenario_request_id, "ok": false, "error": "transport"}])
	if finished.size() != 2 or not bool(finished[1]["transport"]):
		_fail("scenarios: a transport failure was not reported as one: %s" % str(finished))
	_scenario_seam.request_load(SCENARIO_PUBLIC_PATH)
	_scenario_seam.deliver([{"request_id": _scenario_request_id, "ok": true, "refusals": []}])
	if finished.size() != 3 or not bool(finished[2]["ok"]):
		_fail("scenarios: a success reply finished as %s" % str(finished))


# ---- the long-list states: the pinned actions must survive a list far taller than the window -------
const LONG_SAVE_COUNT := 30
const LONG_SCENARIO_COUNT := 25
const SHORT_WINDOW := Vector2i(1500, 560)
## Which save is selected in the long-list frames — late enough that it starts below the fold, so the
## frame also proves the selected row was scrolled into view.
const LONG_SELECTED_SAVE_INDEX := 24
const LONG_SAVE_TURN_STEP := 3


func _long_saves() -> Array:
	var now := int(Time.get_unix_time_from_system())
	var rows: Array = []
	for i in LONG_SAVE_COUNT:
		rows.append(_slot_row("save %02d" % i, LONG_SAVE_TURN_STEP * (i + 1), "earthlike", 80, 52,
			FIXTURE_SIZE_MIDWINTER, now - AGE_HOURS_SECONDS * (i + 1)))
	return rows


func _long_scenarios() -> Array:
	var rows: Array = []
	for i in LONG_SCENARIO_COUNT:
		rows.append(_scenario_row("scenarios/dev_%02d.json" % i, "Dev scenario %02d" % i,
			SCENARIO_PUBLIC_NOTE, false))
	return rows


func _assert_inside_pane(button_text: String, state_name: String) -> void:
	var button := _find_button(_shell, button_text)
	if button == null:
		_fail("%s: no button reading %s" % [state_name, button_text])
		return
	var pane_rect: Rect2 = _shell._pane_panel.get_global_rect()
	if not pane_rect.encloses(button.get_global_rect()):
		_fail("%s: %s is outside the pane (%s vs %s)" % [state_name, button_text,
			str(button.get_global_rect()), str(pane_rect)])


func _run_long_list_states() -> void:
	# Only the harness root is shortened: resizing the real window rescales the whole UI and would make
	# the frames stop being comparable to every other state.
	_root.size = Vector2(SHORT_WINDOW)
	for in_run in [true, false]:
		var tag := "pause" if in_run else "landing"
		_bg.color = MAP_TONE if in_run else HudStyle.GROUND
		_shell.mode = MenuShell.PAUSE if in_run else MenuShell.LANDING
		_shell._activate_item(LOAD_PANE_ID)
		_answer_list(_long_saves())
		_answer_scenarios(_long_scenarios())
		_select("save %02d" % LONG_SELECTED_SAVE_INDEX)
		await _settle()
		await _settle()
		_assert_inside_pane(MenuShell.LOAD_BUTTON_LABEL_IN_RUN if in_run else MenuShell.LOAD_BUTTON_LABEL,
			"long load (%s)" % tag)
		var row: Control = _shell._selected_row
		var scroll: ScrollContainer = _shell._list_scroll
		if row == null or not scroll.get_global_rect().encloses(row.get_global_rect()):
			_fail("long load (%s): the selected row is not scrolled into view" % tag)
		await _save("menu_load_long_%s" % tag)
		_shell._activate_item(SAVE_PANE_ID)
		_answer_list(_long_saves())
		_type(TYPED_NEW_NAME)
		await _settle()
		await _settle()
		_assert_inside_pane(MenuShell.SAVE_BUTTON_FORMAT % TYPED_NEW_NAME, "long save (%s)" % tag)
		var field: Control = _shell._save_name_edit
		if not _shell._pane_panel.get_global_rect().encloses(field.get_global_rect()):
			_fail("long save (%s): the name field is outside the pane" % tag)
		await _save("menu_save_long_%s" % tag)
	_root.size = Vector2(PREVIEW_SIZE)
	_shell.mode = MenuShell.LANDING
	await _settle()


func _scenario_send(request_id: int, ask: Dictionary) -> bool:
	_scenario_request_id = request_id
	_scenario_asks.append({"id": request_id, "ask": ask})
	return true


func _answer_scenarios(rows: Array) -> void:
	# The listing's own in-flight ask is the one the pane open put there; find it by kind.
	for held in _scenario_asks:
		if String(held["ask"].get("kind", "")) == ScenarioListing.KIND_LIST:
			_scenario_request_id = int(held["id"])
	_scenario_seam.deliver([{"request_id": _scenario_request_id, "ok": true, "listings": rows}])


func _scenario_row(path: String, scenario_name: String, note: String, is_public: bool) -> Dictionary:
	return {"path": path, "name": scenario_name, "note": note, "public": is_public}


func _click_scenario(path: String) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	_shell._on_scenario_row_input(click, path)


func _label_with_text(node: Node, text: String) -> Label:
	if node is Label and (node as Label).text == text:
		return node as Label
	for child in node.get_children():
		var found := _label_with_text(child, text)
		if found != null:
			return found
	return null


## **THE KEYBOARD IS BORROWED, NOT TAKEN** — the behavioural half of `MapView`'s polled-input guard,
## and it takes no PNG because none of it is visible.
##
## Every gameplay key in the client is arbitrated by `KeyboardArbiter`, and one of the two facts that
## arbiter runs on is the ONE predicate this file also asks: `TextEntryFocus.held_in`. (The other is
## whether a modal menu is open.)
##
## That guard's failure in the other direction is worse than the bug it fixes: focus left STUCK after
## the pane is gone kills WASD *and* every panel toggle for the rest of the session, with nothing on
## screen to explain it. So both halves are asserted — the field TAKES focus, and every exit HANDS IT
## BACK.
##
## **WHAT THIS HARNESS CANNOT PROVE**: neither `MapView` nor `Main` is instantiated here, so the
## suppression itself — that a guarded hotkey does not fire — is untested. What IS tested is the
## predicate the arbiter runs on, called directly, against a really focused field. The suppression is
## `tools/hotkey_guard.gd`'s job.
func _assert_text_focus_is_handed_back() -> void:
	if _drift_notice != null:
		_drift_notice.queue_free()
		_drift_notice = null
	await get_tree().process_frame
	_shell.mode = MenuShell.PAUSE
	_shell._activate_item(SAVE_PANE_ID)
	_answer_list(_slot_fixtures())
	_type(TYPED_NEW_NAME)
	await get_tree().process_frame
	if _shell._save_name_edit == null:
		_fail("focus: the Save pane built no name field")
		return
	# Typing is what focuses the field on the shipped path — the pane is rebuilt on every keystroke,
	# so `_on_save_name_changed` re-grabs onto the NEW node. If that ever stopped working the field
	# would drop the caret mid-word, and every check below would be asserting nothing.
	if not _focused_is_text_entry():
		_fail("focus: typing into the Save pane did not leave the name field holding the keyboard")

	_shell.release_text_focus()
	if _focused_is_text_entry():
		_fail("focus: release_text_focus left a text control focused")

	# Leaving the pane hands it back — the path a player takes by clicking any other nav row.
	_shell._save_name_edit.grab_focus()
	await get_tree().process_frame
	if not _focused_is_text_entry():
		_fail("focus: the name field would not take the keyboard back")
	_shell._activate_item(OPTIONS_PANE_ID)
	if _focused_is_text_entry():
		_fail("focus: switching panes left the Save field holding the keyboard")

	# …and so does submitting, which ends the typing act whether it came from the button or from
	# Enter in the field.
	_shell._activate_item(SAVE_PANE_ID)
	_answer_list(_slot_fixtures())
	_type(TYPED_NEW_NAME)
	await get_tree().process_frame
	if not _focused_is_text_entry():
		_fail("focus: the Save pane did not re-take the keyboard before the submit check")
	_shell._on_save_pressed()
	if _focused_is_text_entry():
		_fail("focus: submitting a save left the name field holding the keyboard")
	# Settle the seam so it is not left holding an op nothing will ever answer.
	_answer_save_op(TYPED_NEW_NAME)

	# **THE PREDICATE MUST STAY NARROW.** A focused Button does not consume letters, so widening this
	# to "anything focused" would kill WASD and every panel toggle after each click on a HUD control
	# — a worse bug than the one the guard exists for, and one no PNG would show.
	var probe := Button.new()
	_root.add_child(probe)
	probe.grab_focus()
	await get_tree().process_frame
	if get_viewport().gui_get_focus_owner() != probe:
		_fail("focus: the Button probe would not take focus, so the narrowness check proved nothing")
	elif _focused_is_text_entry():
		_fail("focus: a focused Button counts as text entry — the guard would kill the hotkeys")
	probe.release_focus()
	probe.queue_free()


## **THE CARET SURVIVES THE REBUILD, so editing is not append-only.** No PNG: a caret is one blinking
## pixel column, and what is being asserted is where the NEXT character lands, which no still shows.
##
## The pane is rebuilt whole on every keystroke, so the field being typed into is a new node each
## time. Restoring that node's caret to the end of the string made only tail editing work: `abcd` with
## `x` typed between `a` and `b` correctly became `axbcd` and then put the caret at column 5, so the
## following character landed at the end instead of after the `x`.
##
## Driven by pushing a real unicode key event at the viewport, not by the harness's `_type` and not
## by `insert_text_at_caret`: only `LineEdit.gui_input` both moves the caret AND emits `text_changed`,
## and it is the ORDER of those two — caret first — that makes carrying the reported column correct.
## `insert_text_at_caret` alone moves the caret and emits nothing, so it would prove neither.
func _assert_caret_survives_a_mid_string_edit() -> void:
	_shell.mode = MenuShell.PAUSE
	_shell._activate_item(SAVE_PANE_ID)
	_answer_list(_slot_fixtures())
	_type(CARET_BASE_TEXT)
	await get_tree().process_frame
	var field := _shell._save_name_edit
	if field == null:
		_fail("caret: the Save pane built no name field")
		return
	# STAGE THE REAL CONDITION FIRST — a populated field with the caret parked mid-string. Asserted,
	# because on an empty field or a caret that would not move every check below passes trivially.
	if field.text != CARET_BASE_TEXT:
		_fail("caret: the name field holds %s, not the text this check edits" % field.text)
		return
	field.grab_focus()
	await get_tree().process_frame
	field.caret_column = CARET_INSERT_COLUMN
	if field.caret_column != CARET_INSERT_COLUMN:
		_fail("caret: the caret would not park mid-string, so this check proves nothing")
		return
	if get_viewport().gui_get_focus_owner() != field:
		_fail("caret: the name field does not hold the keyboard, so a key event would go elsewhere")
		return

	_press_character(CARET_FIRST_CHAR)
	await get_tree().process_frame
	if _shell._save_name_text != CARET_AFTER_FIRST_TEXT:
		_fail("caret: a mid-string insert left the shell holding %s, not %s — the edit never reached the handler" \
			% [_shell._save_name_text, CARET_AFTER_FIRST_TEXT])
		return
	var rebuilt := _shell._save_name_edit
	if rebuilt == null or rebuilt == field:
		_fail("caret: the keystroke did not rebuild the pane, so the carried caret was never exercised")
		return
	if rebuilt.caret_column != CARET_AFTER_FIRST_COLUMN:
		_fail("caret: after inserting at column %d the rebuilt field sits at column %d, not %d" \
			% [CARET_INSERT_COLUMN, rebuilt.caret_column, CARET_AFTER_FIRST_COLUMN])

	# …and the consequence a player actually feels: the NEXT character lands where the caret is.
	if get_viewport().gui_get_focus_owner() != rebuilt:
		_fail("caret: the rebuilt field did not take the keyboard back, so the next key went nowhere")
		return
	_press_character(CARET_SECOND_CHAR)
	await get_tree().process_frame
	if _shell._save_name_text != CARET_AFTER_SECOND_TEXT:
		_fail("caret: typing on after a mid-string insert produced %s, not %s" \
			% [_shell._save_name_text, CARET_AFTER_SECOND_TEXT])
	_type("")
	_shell.release_text_focus()


## One typed character, through `Viewport.push_input` — the same dispatch a keyboard reaches the
## focused `LineEdit` by. The unicode is what `LineEdit` reads; there is deliberately no keycode, so
## the event cannot also match a shortcut on its way in.
func _press_character(ch: String) -> void:
	var key := InputEventKey.new()
	key.pressed = true
	key.unicode = ch.unicode_at(0)
	get_viewport().push_input(key)


## **A REQUEST ID IS NEVER REUSED ACROSS A SCENE CHANGE.** Also no PNG — this is the seam's
## bookkeeping, and its failure is a wrong answer rather than a wrong picture.
##
## A load swaps the scene and the new world builds a NEW `SaveSlots`, but the native worker's answer
## channel is process-global and hands the new seam whatever the old one left in flight. Every
## instance starting at `REQUEST_ID_BASE` made the stale `list_saves` answer collide with the id the
## new seam had just spent on `load_game` — and a LIST reply says `ok: true`, so a load that was
## refused was reported as having succeeded.
##
## Both seams are built here, in the order a scene change builds them, and driven through the real
## `deliver`.
func _assert_request_ids_do_not_repeat_across_seams() -> void:
	# The seam the old scene leaves behind, with an ask genuinely unanswered: an id in flight is the
	# only kind that can be mis-delivered, so the collision is staged rather than assumed.
	var outgoing := SaveSlots.new()
	outgoing.set_sender(_send)
	outgoing.refresh()
	var stale_id := _last_request_id
	if outgoing.list_state != SaveSlots.LIST_PENDING:
		_fail("request ids: the outgoing seam left no list ask in flight, so nothing could collide")
		return

	# The seam the loaded world builds, whose FIRST ask is the load itself.
	var incoming := SaveSlots.new()
	incoming.set_sender(_send)
	incoming.request_load(FIXTURE_SLOT_MIDWINTER)
	var load_id := _last_request_id
	if incoming.op_in_flight != SaveSlots.KIND_LOAD:
		_fail("request ids: the incoming seam put no load in flight")
		return
	if load_id == stale_id:
		_fail("request ids: a new seam spent id %d, which the previous seam still has in flight" % load_id)

	var finished: Array = []
	incoming.op_finished.connect(
		func(kind: String, _slot: String, ok: bool, _error: String, _drift: Array) -> void:
			finished.append({"kind": kind, "ok": ok}))

	# THE CONSEQUENCE: the outgoing seam's list answer, arriving after the swap, must reach nothing.
	# It says `ok: true`, so under the collision it finished the load as a success.
	incoming.deliver([{
		"request_id": stale_id,
		"ok": true,
		"kind": SaveSlots.KIND_LIST,
		"slots": _slot_fixtures(),
	}])
	if not finished.is_empty():
		_fail("request ids: the outgoing seam's list answer finished %s on the new seam" % str(finished[0]))
	if incoming.op_in_flight != SaveSlots.KIND_LOAD:
		_fail("request ids: the outgoing seam's list answer cleared a load that is still in flight")

	# …and the load's OWN answer still finishes it, so the check above is not passing on a seam that
	# has simply stopped listening.
	incoming.deliver([{
		"request_id": load_id,
		"ok": true,
		"kind": "save_op",
		"slot": FIXTURE_SLOT_MIDWINTER,
		"error": "",
		"config_drift": [],
	}])
	if finished.size() != 1 or String(finished[0]["kind"]) != SaveSlots.KIND_LOAD:
		_fail("request ids: the load's own answer did not finish the load (%s)" % str(finished))


## **THE SHIPPED PREDICATE, CALLED** — not a restatement of it. `KeyboardArbiter.owner_for` makes
## exactly this call to decide whether text entry owns the keyboard, so a drift in it fails here.
func _focused_is_text_entry() -> bool:
	return TextEntryFocus.held_in(get_viewport())


func _answer_save_op(slot: String) -> void:
	_save_seam.deliver([{
		"request_id": _last_request_id,
		"ok": true,
		"kind": "save_op",
		"slot": slot,
		"error": "",
		"config_drift": [],
	}])


## The canned slot list: the reserved autosave row, two named saves, and one small enough to render
## in the OTHER size unit. Newest first, the order the server answers in.
func _slot_fixtures() -> Array:
	var now := int(Time.get_unix_time_from_system())
	return [
		_slot_row(SaveSlots.AUTOSAVE_SLOT, 47, "earthlike", 80, 52,
			FIXTURE_SIZE_AUTOSAVE, now - AGE_RECENT_SECONDS),
		_slot_row(FIXTURE_SLOT_MIDWINTER, 31, "earthlike", 80, 52,
			FIXTURE_SIZE_MIDWINTER, now - AGE_HOURS_SECONDS),
		_slot_row(FIXTURE_SLOT_FIRST, 12, "polar_contrast", 64, 40,
			FIXTURE_SIZE_FIRST, now - AGE_DAYS_SECONDS),
		_slot_row(FIXTURE_SLOT_SCRATCH, 3, "earthlike", 48, 32,
			FIXTURE_SIZE_TINY, FIXED_STAMP_UNIX),
	]


func _slot_row(slot: String, turn: int, preset: String, width: int, height: int,
		size_bytes: int, modified: int) -> Dictionary:
	return {
		"slot": slot,
		"turn": turn,
		"campaign_title": FIXTURE_TITLE,
		"map_preset_id": preset,
		"width": width,
		"height": height,
		"world_seed": 0,
		"start_profile_id": "late_forager_tribe",
		"size_bytes": size_bytes,
		"modified_unix_seconds": modified,
	}


## The fake transport. Records the id so a reply can correlate, and reports the ask as sent.
func _send(request_id: int, _ask: Dictionary) -> bool:
	_last_request_id = request_id
	return true


## Answer the list query that is in flight, through the seam's real `deliver`.
func _answer_list(rows: Array) -> void:
	_save_seam.deliver([{
		"request_id": _last_request_id,
		"ok": true,
		"kind": SaveSlots.KIND_LIST,
		"slots": rows,
	}])


## …and refuse it, with a token from the server's own vocabulary.
func _fail_list(token: String) -> void:
	_save_seam.deliver([{
		"request_id": _last_request_id,
		"ok": false,
		"error": token,
	}])


## Click a row, through the same handler the row's `gui_input` reaches.
func _select(slot: String) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	_shell._on_slot_row_input(click, slot, _shell._active_pane == SAVE_PANE_ID)


## Type into the Save pane's name field, through the field's own `text_changed` handler.
##
## The FIELD is put in the state a finished piece of typing leaves it in first — the text, and the
## caret after its last character — because the shipped handler now reads the caret off the node that
## reported the edit. Assigning `text` emits nothing, so this is still one synthetic `text_changed`.
func _type(text: String) -> void:
	if is_instance_valid(_shell._save_name_edit):
		_shell._save_name_edit.text = text
		_shell._save_name_edit.caret_column = text.length()
	_shell._on_save_name_changed(text)


## The armed delete button must NAME the slot it will destroy — that label IS the confirmation, so a
## generic "Confirm" would quietly remove the only thing standing between a click and a lost save.
func _assert_confirm_names_the_slot() -> void:
	if not _find_button_containing(_shell, FIXTURE_SLOT_MIDWINTER):
		_fail("delete confirm: no button names the slot it would delete")


func _find_button_containing(node: Node, needle: String) -> bool:
	return _find_button(node, needle) != null


## The same walk, handing the BUTTON back: the rival-count states assert on its `disabled` flag, not
## merely on its existence. One traversal, so the two questions cannot drift apart.
func _find_button(node: Node, needle: String) -> Button:
	if node is Button and (node as Button).text.contains(needle):
		return node as Button
	for child in node.get_children():
		var found := _find_button(child, needle)
		if found != null:
			return found
	return null


## The button is BUILT hidden and shown only while the pick differs from what is on screen, so a
## frame that silently lost it would look like a deliberate layout and pass review. Checked, not eyeballed.
func _assert_apply_visible(mode_name: String) -> void:
	if _shell._theme_apply == null or not _shell._theme_apply.visible:
		_fail("theme row (%s): a pending pick did not surface the Apply now button" % mode_name)


## The ONE failure sink, so `_failures` cannot drift from what was printed. Every caller passes the
## text AFTER the `FAIL` token, which is what the output scanning keys on.
func _fail(message: String) -> void:
	_failures += 1
	push_error("menu_preview: FAIL — %s" % message)


## **THE ONLY WAY OUT OF THIS HARNESS.** Every path that ends the run comes through here, so the
## status is derived from the run's own tally in exactly one place.
func _finish() -> void:
	if _failures > 0:
		print("menu_preview: RUN FAILED — %d failure(s); see the FAIL lines above" % _failures)
	else:
		print("menu_preview: run complete — no failures")
	get_tree().quit(EXIT_FAILED if _failures > 0 else EXIT_OK)


## **THE MANUALS PANE** (`.claude/rules/client/manuals-viewer.md`), landing mode: the grouped document
## list, then the reader on a chapter that carries a table and a list, then the Escape ladder. Rendered
## from whatever `res://manual/` holds, so a thin manual shows a thin list rather than failing; the
## claims are about the SHELL's behaviour (Escape steps out of the reader first), not about prose.
func _run_manuals_states() -> void:
	_bg.color = HudStyle.GROUND
	_shell.mode = MenuShell.LANDING
	_shell._activate_item(MenuShell.PANE_MANUALS)
	await _settle()
	if _shell._manuals == null:
		_fail("manuals: the pane built no ManualsPane")
		return
	await _save("menu_manuals_list")
	if _shell.consume_escape():
		_fail("manuals: Escape on the list was consumed, so it could never resume the menu")
	# The first chapter that has a table and a list is the one worth looking at.
	var chosen := {}
	for doc in ManualLibrary.player_docs():
		var text := ManualLibrary.read_text(String(doc["path"]))
		if text.contains("\n|") and text.contains("\n- "):
			chosen = doc
			break
	if chosen.is_empty():
		var player := ManualLibrary.player_docs()
		if player.is_empty():
			_fail("manuals: no player manual chapters under res://manual")
			return
		chosen = player[0]
	_shell._manuals.open_doc(chosen)
	# Prefer a section that actually holds a table, so the frame shows one.
	for k in _shell._manuals.section_count():
		_shell._manuals.open_section(k)
		if _shell._manuals.current_bbcode().contains("[table="):
			break
	await _settle()
	await _save("menu_manuals_reader")
	if not _shell._manuals.is_reading():
		_fail("manuals: opening a chapter did not enter the reader")
	if not _shell.consume_escape():
		_fail("manuals: Escape in the reader was not consumed")
	if _shell._manuals.is_reading():
		_fail("manuals: Escape left the reader open")
	_bg.color = MAP_TONE
	_shell.mode = MenuShell.PAUSE
	_shell._activate_item(MenuShell.PANE_MANUALS)
	await _settle()
	_shell._manuals.open_doc(chosen)
	await _settle()
	await _save("menu_manuals_reader_pause")
	# The big one: the 171 KB design document must open and turn a page without a visible stall.
	for doc in ManualLibrary.dev_docs():
		if String(doc["title"]) == ManualLibrary.DESIGN_DOC_TITLE:
			var t0 := Time.get_ticks_msec()
			_shell._manuals.open_doc(doc, 3)
			await _settle()
			print("menu_preview: design document opened in %d ms (%d sections)" % [
				Time.get_ticks_msec() - t0, _shell._manuals.section_count()])
			await _save("menu_manuals_reader_design")
			break


func _settle() -> void:
	await get_tree().process_frame
	RenderingServer.force_draw()
	await get_tree().process_frame


func _save(name: String) -> void:
	var image := get_viewport().get_texture().get_image()
	if image == null:
		push_warning("menu_preview: null image (dummy renderer?) — skipping %s.png; run without --headless to capture" % name)
		return
	var err := image.save_png("%s/%s.png" % [OUT_DIR, name])
	if err != OK:
		_fail("failed to save %s (err %d)" % [name, err])
	else:
		print("menu_preview: saved ", name, ".png")
