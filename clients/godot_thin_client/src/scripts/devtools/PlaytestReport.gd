class_name PlaytestReport
extends Control

## **IN-GAME PLAYTEST REPORT** (issue #1102) — a developer tool, built only when `OS.is_debug_build()`.
##
## F1 freezes the frame, the developer circles things with a red pen and types a note, Send appends a
## message to a THREAD folder in the game's own git worktree (`PlaytestThread`), and a Claude Code session
## watching that folder answers into the same folder. A non-modal chat panel (`PlaytestChatPanel`) shows the
## thread; this node polls it for replies, and badges a reply that lands while the panel is closed. This
## node is the controller and the markup overlay; the addressing of strokes is `PlaytestStrokeAddress`.
##
## **NOT A HUD FEATURE.** `Main` instantiates it once, on a `CanvasLayer` above everything else, and hands
## it the few nodes it reads (`open(ctx)`); it adds nothing to `HudLayer`.
##
## **THE FRAME IS GRABBED BEFORE THE OVERLAY EXISTS.** `open` takes the viewport image and every fact the
## strokes will later be addressed with (control rects, the map layout, the selection) in one synchronous
## call, so the overlay is never in `clean.png` and a snapshot streaming in while the developer writes
## cannot move what a stroke points at.

const KeyboardArbiter := preload("res://src/scripts/KeyboardArbiter.gd")
const ClientBuild := preload("res://src/scripts/ClientBuild.gd")

## The stroke, in canvas units (so it reads the same under any interface scale; the image gets it times the
## capture scale).
const PEN_WIDTH := 4.0
## A strong, unmistakable red. `HudStyle.DANGER` is a soft salmon that vanishes against terrain.
const PEN_COLOR := Color(1.0, 0.1, 0.1, 1.0)
const BAR_MARGIN := 12
## The note bar under the frozen frame spans the window up to this width, centred (ultrawide screens).
const BAR_MAX_WIDTH := 1100.0
const BAR_GAP := 10
const NOTE_MIN_HEIGHT := 84.0
const BUTTON_MIN_WIDTH := 96.0
const NOTE_FONT_SIZE := 15
const HINT_FONT_SIZE := 12
const TOAST_FONT_SIZE := 15
const TOAST_SECONDS := 2.5
const TOAST_TOP := 14.0
## Dims the frozen frame slightly so the overlay reads as a mode.
const FRAME_DIM := Color(0.92, 0.92, 0.92, 1.0)

const HINT_TEXT := "Left-drag: circle  |  Right-click: undo last stroke  |  Ctrl/Cmd+Enter: send  |  Esc: cancel"
const TOAST_TEXT := "Report sent"
const TOAST_FAIL_TEXT := "Report FAILED - see the console"

## How often the open (or most recent) thread is checked for a new Claude reply.
const POLL_SECONDS := 1.0
## The top-right button is up whenever the panel is closed, so the thread can always be reopened without
## starting a new message; it reads `BADGE_IDLE_TEXT`, or `BADGE_TEXT` while a reply is unseen.
const BADGE_TEXT := "Claude replied - click to open"
const BADGE_IDLE_TEXT := "Claude"
const BADGE_MARGIN := 12.0
const BADGE_FONT_SIZE := 13

const HEADLESS_DISPLAY := "headless"
const RUN_CAPTION_STOP := "Stop"
const STOP_TOP := 14.0
## "Ran steps 1-5 of 7; step 6 not found: ..." messages.
const RUN_ALL_TEXT := "Ran all %d steps."
const RUN_STOPPED_TEXT := "Stopped by the developer after step %d of %d."
const RUN_PARTIAL_TEXT := "Ran steps 1-%d of %d; step %d %s: %s"

signal report_sent(path: String)
signal report_cancelled

## One drawing surface for the strokes. Points are in its own local space.
class StrokeCanvas extends Control:
	signal strokes_changed
	var strokes: Array = []
	var _drawing := false

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_CROSS
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	func _gui_input(event: InputEvent) -> void:
		var button := event as InputEventMouseButton
		if button != null:
			if button.button_index == MOUSE_BUTTON_LEFT:
				if button.pressed:
					strokes.append(PackedVector2Array([button.position]))
					_drawing = true
				else:
					_drawing = false
				queue_redraw()
				strokes_changed.emit()
			elif button.button_index == MOUSE_BUTTON_RIGHT and button.pressed:
				if not strokes.is_empty():
					strokes.pop_back()
				queue_redraw()
				strokes_changed.emit()
			accept_event()
			return
		var motion := event as InputEventMouseMotion
		if motion != null and _drawing and not strokes.is_empty():
			var current: PackedVector2Array = strokes[strokes.size() - 1]
			current.append(motion.position)
			strokes[strokes.size() - 1] = current
			queue_redraw()
			accept_event()

	func _draw() -> void:
		for stroke in strokes:
			var points: PackedVector2Array = stroke
			if points.size() == 1:
				draw_circle(points[0], PEN_WIDTH * 0.5, PEN_COLOR)
			elif points.size() > 1:
				draw_polyline(points, PEN_COLOR, PEN_WIDTH, true)

var _ctx: Dictionary = {}
var _open := false
var _image: Image = null
var _facts: Dictionary = {}
var _controls: Array = []
var _map_state: Dictionary = {}
## Image pixels per canvas unit, fixed at capture (the interface scale and window size both fold in here).
var _scale := Vector2.ONE
## Where `_send` writes. Empty means "resolve the worktree". A harness overrides it.
var reports_dir_override := ""

## The open thread folder ("" = the next send starts a new one) and the panel / badge / timer around it.
const NEW_THREAD_TITLE := "New thread"
const NEW_SIDE_TITLE := "New side issue"
const SIDE_TITLE_FORMAT := "Side issue · %s"
var _thread_dir := ""
## The next thread to be created is a side issue (set by the panel's "Side issue", cleared by "New").
var _pending_side := false
var _panel: PlaytestChatPanel = null
var _badge: Button = null
var _poll_timer: Timer = null
var _ghost: PlaytestGhost = null
var _stop_button: Button = null
var _runner: PlaytestStepRunner = null
var _running := false
## Per thread folder: the highest Claude reply seq the developer has been shown (or that predates this run).
var _seen_claude: Dictionary = {}
var _thread_signature := ""
## Truthy while a modal surface (the pause menu) owns the keyboard; set by `Main`.
var modal_blocked: Callable = Callable()
## Returns a fresh `open` context; used when F1 is pressed inside the chat field.
var ctx_provider: Callable = Callable()

var _overlay: Control = null
var _frame: TextureRect = null
var _canvas: StrokeCanvas = null
var _note: TextEdit = null

func _init() -> void:
	name = "PlaytestReport"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func is_open() -> bool:
	return _open

func is_panel_open() -> bool:
	return _panel != null and _panel.visible

func thread_dir() -> String:
	return _thread_dir

func _ready() -> void:
	_panel = PlaytestChatPanel.new()
	_panel.visible = false
	_panel.text_submitted.connect(_on_text_submitted)
	_panel.new_requested.connect(_on_new_requested)
	_panel.side_requested.connect(_on_side_requested)
	_panel.close_requested.connect(close_panel)
	_panel.run_requested.connect(run_steps)
	add_child(_panel)
	_ghost = PlaytestGhost.new()
	add_child(_ghost)
	_stop_button = Button.new()
	_stop_button.name = "StopRun"
	_stop_button.text = RUN_CAPTION_STOP
	_stop_button.visible = false
	_stop_button.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_stop_button.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_stop_button.offset_top = STOP_TOP
	_stop_button.pressed.connect(func() -> void: _runner.request_stop())
	add_child(_stop_button)
	_runner = PlaytestStepRunner.new()
	add_child(_runner)
	_badge = Button.new()
	_badge.name = "ReplyBadge"
	_badge.text = BADGE_IDLE_TEXT
	_badge.visible = true
	_badge.add_theme_font_size_override("font_size", BADGE_FONT_SIZE)
	_badge.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_badge.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_badge.offset_top = BADGE_MARGIN
	_badge.offset_right = -BADGE_MARGIN
	_badge.pressed.connect(open_panel)
	add_child(_badge)
	_poll_timer = Timer.new()
	_poll_timer.wait_time = POLL_SECONDS
	_poll_timer.timeout.connect(poll)
	add_child(_poll_timer)
	_poll_timer.start()
	poll()

# ---- thread, panel, poll -------------------------------------------------------------------------------

func _reports_dir() -> String:
	return reports_dir_override if reports_dir_override != "" else PlaytestReportWriter.resolve_reports_dir()

## The thread being watched: the open one, else the newest on disk.
func _watched_thread() -> String:
	return _thread_dir if _thread_dir != "" else PlaytestThread.latest_thread(_reports_dir())

func open_panel() -> void:
	if _thread_dir == "":
		_thread_dir = PlaytestThread.latest_thread(_reports_dir())
	_badge.visible = false
	_panel.visible = true
	_refresh_panel(true)
	_panel.focus_input()

func close_panel() -> void:
	_panel.visible = false
	_note_seen()
	_show_badge(false)

## Up whenever the panel is closed; `unseen` picks the reply wording.
func _show_badge(unseen: bool) -> void:
	_badge.text = BADGE_TEXT if unseen else BADGE_IDLE_TEXT
	_badge.visible = true

func _note_seen() -> void:
	var dir := _watched_thread()
	if dir != "":
		_seen_claude[dir] = PlaytestThread.highest_claude_seq(dir)

func _refresh_panel(force: bool = false) -> void:
	var rows: Array = PlaytestThread.messages(_thread_dir) if _thread_dir != "" else []
	var signature := "%s|%d" % [_thread_dir, rows.size()]
	if not force and signature == _thread_signature:
		return
	_thread_signature = signature
	_panel.show_messages(_panel_title(), rows)

func _panel_title() -> String:
	if _thread_dir == "":
		return NEW_SIDE_TITLE if _pending_side else NEW_THREAD_TITLE
	var name := _thread_dir.get_file()
	return SIDE_TITLE_FORMAT % name if PlaytestThread.is_side(_thread_dir) else name

## One poll tick. Panel open: re-render when the thread changed. Closed: badge a Claude reply the developer
## has not been shown. A thread seen for the first time (a previous run's) is taken as already read.
func poll() -> void:
	var dir := _watched_thread()
	if dir == "":
		return
	var highest := PlaytestThread.highest_claude_seq(dir)
	if not _seen_claude.has(dir):
		_seen_claude[dir] = highest
	if _panel.visible:
		_refresh_panel()
		_seen_claude[dir] = highest
	elif highest > int(_seen_claude[dir]):
		_show_badge(true)

## Run a step script the developer asked for. Writes `NNN-run.json`, `NNN-run-end.png`, any `NNN-ui.json`, then
## an automatic developer message so the watching session wakes with the outcome.
func run_steps(steps_path: String) -> void:
	if _running or _thread_dir == "":
		return
	var parsed: Variant = JSON.parse_string(PlaytestThread.read_text(steps_path))
	var steps: Array = parsed.get("steps", []) if parsed is Dictionary else []
	if steps.is_empty():
		return
	_running = true
	_panel.set_running(true)
	# Synthesized clicks must reach the game, so the panel stops taking the mouse for the run. Stop lives
	# on its own button above the panel.
	_panel.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	_stop_button.visible = true
	var ctx: Dictionary = ctx_provider.call() if ctx_provider.is_valid() else _ctx
	_runner.ctx = {
		"root": ctx.get("scan_root", null), "skip": self, "map_view": ctx.get("map_view", null),
		"ghost": _ghost,
		"turn": func() -> int: return int(ctx_provider.call().get("turn", -1)) if ctx_provider.is_valid() else -1,
	}
	var on_step := func(index: int, _step: Dictionary) -> void: _panel.set_active_step(steps_path, index)
	_runner.step_started.connect(on_step)
	var result: Dictionary = await _runner.run(steps)
	_runner.step_started.disconnect(on_step)
	_stop_button.visible = false
	_panel.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_INHERITED
	_panel.set_running(false)
	await _finish_run(steps_path, steps.size(), result)
	_running = false

func _finish_run(steps_path: String, total: int, result: Dictionary) -> void:
	var seq := PlaytestThread.seq_of_path(steps_path)
	var results: Array = result["results"]
	var snapshot_index := 0
	for snapshot in _runner.ui_snapshots:
		snapshot_index += 1
		var suffix := PlaytestThread.UI_SUFFIX if snapshot_index == 1 \
				else "-ui-%d.json" % snapshot_index
		PlaytestThread.write_attachment(_thread_dir, seq, suffix, JSON.stringify(snapshot, "  "))
	await get_tree().process_frame
	# A headless run has the dummy renderer and no viewport texture to read back.
	var shot: Image = null if DisplayServer.get_name() == HEADLESS_DISPLAY else get_viewport().get_texture().get_image()
	if shot != null and not shot.is_empty():
		PlaytestThread.write_image_attachment(_thread_dir, seq, PlaytestThread.RUN_END_SUFFIX, shot)
	PlaytestThread.write_attachment(_thread_dir, seq, PlaytestThread.RUN_SUFFIX,
		JSON.stringify({"steps_file": steps_path.get_file(), "total_steps": total,
			"outcome": result["outcome"], "results": results}, "  "))
	var message := RUN_ALL_TEXT % total
	if result["outcome"] != PlaytestStepRunner.OUTCOME_FINISHED:
		var last: Dictionary = results[results.size() - 1] if not results.is_empty() else {"index": 1, "detail": ""}
		var status := String(last.get("status", result["outcome"]))
		if status == PlaytestStepRunner.STATUS_OK:
			message = RUN_STOPPED_TEXT % [int(last["index"]), total]
		else:
			var verdict := "not found" if status == PlaytestStepRunner.STATUS_NOT_FOUND else status
			message = RUN_PARTIAL_TEXT % [maxi(int(last["index"]) - 1, 0), total, int(last["index"]), verdict,
				String(last.get("detail", ""))]
	_append(message, null, null, {})

func _on_new_requested() -> void:
	_pending_side = false
	_thread_dir = ""
	_refresh_panel(true)

func _on_side_requested() -> void:
	_pending_side = true
	_thread_dir = ""
	_refresh_panel(true)

func _on_text_submitted(text: String) -> void:
	_append(text, null, null, {})

## Append one developer message to the open thread (starting a new thread if none is open).
func _append(text: String, clean: Image, marked: Image, facts: Dictionary) -> String:
	if _thread_dir == "":
		_thread_dir = PlaytestThread.new_thread(_reports_dir(), PlaytestReportWriter.timestamp(), _pending_side)
		_pending_side = false
	if _thread_dir == "":
		push_warning("[PlaytestReport] cannot create a thread folder under %s" % _reports_dir())
		return ""
	var path := PlaytestThread.append_ray(_thread_dir, text, clean, marked, facts)
	if path == "":
		push_warning("[PlaytestReport] cannot write a message under %s" % _thread_dir)
		return ""
	print("[PlaytestReport] sent: ", path)
	_refresh_panel(true)
	return path

## Open the markup overlay. `ctx` keys (all optional): `map_view`, `hud`, `scan_root` (the node whose
## subtree's controls are catalogued), `turn` (int), `ports` (Dictionary).
func open(ctx: Dictionary) -> void:
	if _open:
		return
	# FIRST, before any node is added: the frame must not contain the overlay.
	open_with_image(ctx, get_viewport().get_texture().get_image())

## `open` over a given frame: the seam a harness without a renderer drives (a dummy renderer has no
## viewport texture to read back).
func open_with_image(ctx: Dictionary, image: Image) -> void:
	if _open or _running:
		return
	_image = image
	_ctx = ctx
	var visible_size := get_viewport().get_visible_rect().size
	_scale = Vector2(_image.get_width(), _image.get_height()) / visible_size
	_controls = _catalogue_controls(ctx.get("scan_root", null))
	_facts = _gather_facts()
	_open = true
	_build_overlay()
	_note.call_deferred("grab_focus")

func cancel() -> void:
	if not _open:
		return
	_close()
	report_cancelled.emit()

## Everything below `open` runs against the captured state.
func send() -> String:
	if not _open:
		return ""
	var strokes_px: Array = []
	for stroke in _canvas.strokes:
		var scaled := PackedVector2Array()
		for p in (stroke as PackedVector2Array):
			scaled.append(p * _stroke_to_image())
		strokes_px.append(scaled)
	return _finish(strokes_px, _note.text)

## Stroke canvas units -> image pixels. The canvas is the overlay's size, not necessarily the viewport's
## visible rect, so it is derived from the canvas itself.
func _stroke_to_image() -> Vector2:
	return Vector2(_image.get_width(), _image.get_height()) / _canvas.size

## The synchronous tail of a markup send, split out so a harness can drive it with strokes in IMAGE pixels.
func _finish(strokes_px: Array, note: String) -> String:
	var report := _facts.duplicate(true)
	var view := _map_view_callables()
	var addressed: Array = []
	for stroke in strokes_px:
		addressed.append(PlaytestStrokeAddress.address_for(stroke, _controls, view))
	report["strokes"] = addressed
	var marked := PlaytestReportWriter.compose_marked(_image, strokes_px, PEN_WIDTH * _scale.x, PEN_COLOR)
	var path := _append(note, _image, marked, report)
	_close()
	if path == "":
		_toast(TOAST_FAIL_TEXT)
		return ""
	_toast(TOAST_TEXT)
	open_panel()
	report_sent.emit(path)
	return path

# ---- input ---------------------------------------------------------------------------------------------

## `_input` runs before every `_unhandled_input` (Main's `ui_cancel` chain, MapView's keys), so Escape and the
## submit chord are claimed here, first, while the overlay is open.
func _input(event: InputEvent) -> void:
	if _running and KeyboardArbiter.is_escape_key(event):
		_runner.request_stop()
		get_viewport().set_input_as_handled()
		return
	if _open:
		if KeyboardArbiter.is_escape_key(event):
			cancel()
			get_viewport().set_input_as_handled()
		elif KeyboardArbiter.is_submit_chord(event):
			send()
			get_viewport().set_input_as_handled()
		return
	if not is_panel_open():
		return
	if KeyboardArbiter.is_escape_key(event):
		close_panel()
		get_viewport().set_input_as_handled()
	elif _panel.input_has_focus():
		if KeyboardArbiter.is_submit_chord(event):
			_panel.submit()
			get_viewport().set_input_as_handled()
		elif KeyboardArbiter.is_bare_key(event, KEY_F1):
			# `Main` polls F1 behind the keyboard arbiter, which a focused text field closes; the chat
			# field is the one text field F1 must reach, so it is read here instead.
			if ctx_provider.is_valid() and not (modal_blocked.is_valid() and bool(modal_blocked.call())):
				open(ctx_provider.call())
			get_viewport().set_input_as_handled()

# ---- overlay -------------------------------------------------------------------------------------------

func _build_overlay() -> void:
	_overlay = Control.new()
	_overlay.name = "PlaytestOverlay"
	_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_overlay)

	_frame = TextureRect.new()
	_frame.texture = ImageTexture.create_from_image(_image)
	_frame.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_frame.stretch_mode = TextureRect.STRETCH_SCALE
	_frame.modulate = FRAME_DIM
	_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.add_child(_frame)

	_canvas = StrokeCanvas.new()
	_overlay.add_child(_canvas)

	var bar := PanelContainer.new()
	bar.name = "Bar"
	bar.mouse_filter = Control.MOUSE_FILTER_STOP
	bar.add_theme_stylebox_override("panel", HudStyle.card_stylebox())
	bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	bar.anchor_left = 0.5
	bar.anchor_right = 0.5
	var half_width := minf(_overlay.get_viewport_rect().size.x * 0.5 - BAR_MARGIN, BAR_MAX_WIDTH * 0.5)
	bar.offset_left = -half_width
	bar.offset_right = half_width
	bar.offset_bottom = -BAR_MARGIN
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_overlay.add_child(bar)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", BAR_GAP)
	bar.add_child(column)

	var hint := Label.new()
	hint.text = HINT_TEXT
	hint.add_theme_font_size_override("font_size", HINT_FONT_SIZE)
	hint.add_theme_color_override("font_color", HudStyle.INK_DIM)
	column.add_child(hint)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", BAR_GAP)
	column.add_child(row)

	_note = TextEdit.new()
	_note.name = "Note"
	_note.placeholder_text = "What are you seeing? (circle it, then describe it)"
	_note.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_note.custom_minimum_size = Vector2(0.0, NOTE_MIN_HEIGHT)
	_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_note.add_theme_font_size_override("font_size", NOTE_FONT_SIZE)
	row.add_child(_note)

	var buttons := VBoxContainer.new()
	buttons.add_theme_constant_override("separation", BAR_GAP)
	row.add_child(buttons)
	var send_button := Button.new()
	send_button.name = "Send"
	send_button.text = "Send"
	send_button.custom_minimum_size = Vector2(BUTTON_MIN_WIDTH, 0.0)
	send_button.pressed.connect(send)
	buttons.add_child(send_button)
	var cancel_button := Button.new()
	cancel_button.name = "Cancel"
	cancel_button.text = "Cancel"
	cancel_button.custom_minimum_size = Vector2(BUTTON_MIN_WIDTH, 0.0)
	cancel_button.pressed.connect(cancel)
	buttons.add_child(cancel_button)

func _close() -> void:
	_open = false
	if _overlay != null:
		_overlay.queue_free()
		_overlay = null
	_canvas = null
	_note = null
	_frame = null

func _toast(text: String) -> void:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", TOAST_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.INK)
	label.add_theme_stylebox_override("normal", HudStyle.card_stylebox())
	label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	label.offset_top = TOAST_TOP
	label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	add_child(label)
	var tween := create_tween()
	tween.tween_interval(TOAST_SECONDS)
	tween.tween_callback(label.queue_free)

# ---- capture -------------------------------------------------------------------------------------------

## Every visible, pickable, non-full-window control, rects already in IMAGE pixels (`PlaytestControlLookup`).
func _catalogue_controls(root: Node) -> Array:
	return PlaytestControlLookup.catalogue(root, get_viewport().get_visible_rect().size, _scale, self)

func _gather_facts() -> Dictionary:
	var map_view: Node = _ctx.get("map_view", null)
	var hud: Node = _ctx.get("hud", null)
	var facts := {
		"created": Time.get_datetime_string_from_system(true) + "Z",
		"client_build": ClientBuild.current(),
		"server_ports": _ctx.get("ports", {}),
		"turn": int(_ctx.get("turn", -1)),
		"selected": _selected_fact(hud),
		"hovered_hex": {},
		"open_panels": _open_panels(_ctx.get("scan_root", null)),
		"camera": {},
		"image_size": [_image.get_width(), _image.get_height()],
	}
	if map_view != null and map_view.has_method("report_view_state"):
		_map_state = map_view.report_view_state()
		facts["camera"] = map_view.report_camera(_map_state)
		var hover: Vector2i = map_view.hovered_tile()
		if hover.x >= 0 and hover.y >= 0:
			var labor: HudBandLaborState = hud.band_labor_state() if hud != null and hud.has_method("band_labor_state") else null
			var described: Dictionary = map_view.report_describe_hex(hover, labor)
			described["hex"] = "%d,%d" % [hover.x, hover.y]
			facts["hovered_hex"] = described
	return facts

func _selected_fact(hud: Node) -> Dictionary:
	if hud == null or not hud.has_method("selection_state"):
		return {}
	var selection: HudSelectionState = hud.selection_state()
	var tile := selection.tile_info()
	var hex := "%d,%d" % [int(tile.get("x", -1)), int(tile.get("y", -1))] if not tile.is_empty() else ""
	match selection.subject():
		HudSelectionState.SUBJECT_UNIT:
			var unit := selection.unit()
			return {"kind": "unit", "id": str(unit.get("entity", "")), "name": String(unit.get("id", "")), "hex": hex}
		HudSelectionState.SUBJECT_HERD:
			var herd := selection.herd()
			return {"kind": "herd", "id": str(herd.get("id", "")), "name": String(herd.get("label", herd.get("id", ""))), "hex": hex}
		HudSelectionState.SUBJECT_ARMY:
			var army := selection.army()
			return {"kind": "army", "id": str(army.get("id", "")), "name": String(army.get("name", "")), "hex": hex}
		HudSelectionState.SUBJECT_BATTLE:
			var battle := selection.battle()
			return {"kind": "battle", "id": str(battle.get("id", "")), "name": String(battle.get("title", "")), "hex": hex}
	if hex == "":
		return {}
	return {"kind": "land", "id": "", "name": String(tile.get("terrain_label", "")), "hex": hex}

## The visible direct Control children of every visible CanvasLayer, as `Layer/Child`.
func _open_panels(root: Node) -> Array:
	var names: Array = []
	if root == null:
		return names
	_collect_panels(root, names)
	return names

func _collect_panels(node: Node, names: Array) -> void:
	if node == self:
		return
	var layer := node as CanvasLayer
	if layer != null:
		if not layer.visible:
			return
		for child in layer.get_children():
			var control := child as Control
			if control != null and control.visible:
				names.append("%s/%s" % [layer.name, control.name])
	for child in node.get_children():
		_collect_panels(child, names)

## The map resolution callables over the frozen layout, in IMAGE pixels; `{}` with no map.
func _map_view_callables() -> Dictionary:
	var map_view: Node = _ctx.get("map_view", null)
	if map_view == null or _map_state.is_empty():
		return {}
	var hud: Node = _ctx.get("hud", null)
	var labor: HudBandLaborState = hud.band_labor_state() if hud != null and hud.has_method("band_labor_state") else null
	var scale := _scale
	var state := _map_state
	return {
		"hex_at": func(p: Vector2) -> Vector2i: return map_view.report_hex_at(state, p / scale),
		"hex_center": func(hex: Vector2i) -> Vector2: return map_view.report_hex_center(state, hex) * scale,
		"describe": func(hex: Vector2i) -> Dictionary: return map_view.report_describe_hex(hex, labor),
	}
