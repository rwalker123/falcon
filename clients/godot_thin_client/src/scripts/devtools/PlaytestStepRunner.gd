class_name PlaytestStepRunner
extends Node

## **THE GAME PERFORMS A STEP SCRIPT** (issue #1102). Claude cannot send player commands itself, and the
## developer wants to see the real UI being used, so Claude writes `NNN-claude-steps.json` and the game
## executes it - as REAL INPUT. Every click is a synthesized `InputEventMouseMotion` + button down/up at the
## target's screen position through `Input.parse_input_event`, and every key a synthesized `InputEventKey`,
## so each goes through exactly the code a human's would, KeyboardArbiter included.
##
## Nothing here decides WHEN to run: the developer presses Run steps. A run stops at the first step it cannot
## perform (`not_found`) or when asked (`stopped`).

const KeyboardArbiter := preload("res://src/scripts/KeyboardArbiter.gd")

const STEP_PAUSE_SECONDS := 0.8
const GLIDE_SECONDS := 0.45
## How long the highlight ring shows on a target before the click lands.
const RING_LEAD_SECONDS := 0.3
const CLICK_HOLD_SECONDS := 0.06
const DOUBLE_CLICK_GAP_SECONDS := 0.08
const SCROLL_SETTLE_FRAMES := 2
const FOCUS_SETTLE_FRAMES := 3
const WAIT_TURN_TIMEOUT_SECONDS := 90.0
const WAIT_POLL_SECONDS := 0.1
## A hex must sit this far inside the viewport edge to be clicked.
const HEX_EDGE_MARGIN := 24.0

const DO_CLICK := "click"
const DO_CLICK_HEX := "click_hex"
const DO_DOUBLE_CLICK_HEX := "double_click_hex"
const DO_KEY := "key"
const DO_TYPE := "type"
const DO_CENTER_HEX := "center_hex"
const DO_WAIT := "wait"
const DO_WAIT_TURN := "wait_turn"
const DO_DESCRIBE_UI := "describe_ui"

const STATUS_OK := "ok"
const STATUS_NOT_FOUND := "not_found"
const STATUS_STOPPED := "stopped"
const STATUS_FAILED := "failed"

const OUTCOME_FINISHED := "finished"

signal step_started(index: int, step: Dictionary)

## Set by `PlaytestReport` before `run`: `root` (control lookup + describe_ui), `skip` (subtree to ignore),
## `map_view`, `turn` (Callable -> int), `ghost` (PlaytestGhost).
var ctx: Dictionary = {}
var _stop := false
## `describe_ui` snapshots in step order, for the caller to write.
var ui_snapshots: Array = []

func request_stop() -> void:
	_stop = true

## Run `steps`; returns `{outcome, results}`. A coroutine - `await` it.
func run(steps: Array) -> Dictionary:
	_stop = false
	ui_snapshots = []
	var results: Array = []
	var outcome := OUTCOME_FINISHED
	for i in range(steps.size()):
		var step: Dictionary = steps[i] if steps[i] is Dictionary else {}
		if _stop:
			outcome = STATUS_STOPPED
			break
		step_started.emit(i, step)
		var result := await _do_step(step)
		result["index"] = i + 1
		result["do"] = String(step.get("do", ""))
		result["label"] = String(step.get("label", ""))
		if _stop and result["status"] == STATUS_OK and i < steps.size() - 1:
			outcome = STATUS_STOPPED
		results.append(result)
		if result["status"] != STATUS_OK:
			outcome = String(result["status"])
			break
		if outcome != OUTCOME_FINISHED:
			break
		await _sleep(STEP_PAUSE_SECONDS)
	_ghost().clear()
	return {"outcome": outcome, "results": results}

func _do_step(step: Dictionary) -> Dictionary:
	var caption := String(step.get("label", ""))
	match String(step.get("do", "")):
		DO_CLICK:
			var control := PlaytestControlLookup.find(ctx.get("root"), String(step.get("control", "")), ctx.get("skip"))
			if control == null:
				return _not_found("control '%s'" % String(step.get("control", "")))
			await _reveal(control)
			return await _click_at(control.get_global_rect().get_center(), control.get_global_rect(),
				PackedVector2Array(), caption, MOUSE_BUTTON_LEFT, false)
		DO_CLICK_HEX, DO_DOUBLE_CLICK_HEX:
			return await _hex_click(step, caption)
		DO_CENTER_HEX:
			return await _center_hex(step, caption)
		DO_KEY:
			return await _key(step, caption)
		DO_TYPE:
			return await _type(step, caption)
		DO_WAIT:
			_ghost().caption = caption
			await _sleep(float(step.get("seconds", 1.0)))
			return _ok()
		DO_WAIT_TURN:
			return await _wait_turn(caption)
		DO_DESCRIBE_UI:
			_ghost().caption = caption
			ui_snapshots.append(describe_ui())
			return {"status": STATUS_OK, "detail": "ui snapshot %d" % ui_snapshots.size(),
				"ui_snapshot": ui_snapshots.size()}
	return {"status": STATUS_FAILED, "detail": "unknown step '%s'" % String(step.get("do", ""))}

# ---- pieces --------------------------------------------------------------------------------------------

func _ok() -> Dictionary:
	return {"status": STATUS_OK, "detail": ""}

func _not_found(what: String) -> Dictionary:
	return {"status": STATUS_NOT_FOUND, "detail": "%s not found or not visible" % what}

func _ghost() -> PlaytestGhost:
	return ctx["ghost"]

func _sleep(seconds: float) -> void:
	var waited := 0.0
	while waited < seconds and not _stop:
		var slice := minf(WAIT_POLL_SECONDS, seconds - waited)
		await get_tree().create_timer(slice).timeout
		waited += slice

func _frames(count: int) -> void:
	for _i in range(count):
		await get_tree().process_frame

## Scroll any ScrollContainer above the control so the control is on screen.
func _reveal(control: Control) -> void:
	var cursor: Node = control.get_parent()
	while cursor != null:
		var scroll := cursor as ScrollContainer
		if scroll != null:
			scroll.ensure_control_visible(control)
			await _frames(SCROLL_SETTLE_FRAMES)
		cursor = cursor.get_parent()

## Glide to `pos`, ring the target, and send a real click. `ring_rect` / `ring_poly` is the target outline.
func _click_at(pos: Vector2, ring_rect: Rect2, ring_poly: PackedVector2Array, caption: String,
		button: MouseButton, double: bool) -> Dictionary:
	var ghost := _ghost()
	ghost.ring_rect = ring_rect
	ghost.ring_poly = ring_poly
	ghost.caption = caption
	ghost.caption_anchor = pos
	var tween := ghost.glide_to(pos, GLIDE_SECONDS)
	await tween.finished
	await _sleep(RING_LEAD_SECONDS)
	if _stop:
		return {"status": STATUS_STOPPED, "detail": "stopped before the click"}
	_motion(pos)
	await _frames(1)
	await _press_release(pos, button, false)
	if double:
		await _sleep(DOUBLE_CLICK_GAP_SECONDS)
		await _press_release(pos, button, true)
	return _ok()

func _press_release(pos: Vector2, button: MouseButton, double: bool) -> void:
	var win := _to_window(pos)
	var mask := 1 << (button - 1)
	var down := InputEventMouseButton.new()
	down.position = win
	down.global_position = win
	down.button_index = button
	down.pressed = true
	down.button_mask = mask
	down.double_click = double
	Input.parse_input_event(down)
	await _sleep(CLICK_HOLD_SECONDS)
	var up := InputEventMouseButton.new()
	up.position = win
	up.global_position = win
	up.button_index = button
	up.pressed = false
	up.button_mask = 0
	Input.parse_input_event(up)
	await _frames(1)

func _motion(pos: Vector2) -> void:
	var win := _to_window(pos)
	var move := InputEventMouseMotion.new()
	move.position = win
	move.global_position = win
	Input.parse_input_event(move)

## Viewport (canvas) coordinates -> the window pixels real OS events arrive in; the viewport divides the
## content-scale transform back out, so feeding it viewport units would land in the wrong place.
func _to_window(viewport_pos: Vector2) -> Vector2:
	return get_viewport().get_final_transform() * viewport_pos

func _map() -> Node:
	return ctx.get("map_view", null)

func _hex_of(step: Dictionary) -> Vector2i:
	var raw: Variant = step.get("hex", [])
	if raw is Array and raw.size() == 2:
		return Vector2i(int(raw[0]), int(raw[1]))
	return Vector2i(-1, -1)

## The hex centre on screen, centring the map first when it is off-screen. `{}` when it cannot be shown.
func _hex_on_screen(hex: Vector2i) -> Dictionary:
	var map := _map()
	if map == null or hex.x < 0 or hex.y < 0:
		return {}
	var view := get_viewport().get_visible_rect().grow(-HEX_EDGE_MARGIN)
	var state: Dictionary = map.report_view_state()
	var center: Vector2 = map.report_hex_center(state, hex)
	if not view.has_point(center):
		map.focus_on_tile(hex.x, hex.y)
		await _frames(FOCUS_SETTLE_FRAMES)
		state = map.report_view_state()
		center = map.report_hex_center(state, hex)
		if not view.has_point(center):
			return {}
	return {"center": center, "ring": map.report_hex_ring(state, hex)}

func _hex_click(step: Dictionary, caption: String) -> Dictionary:
	var hex := _hex_of(step)
	var shown: Dictionary = await _hex_on_screen(hex)
	if shown.is_empty():
		return _not_found("hex %d,%d" % [hex.x, hex.y])
	var button := MOUSE_BUTTON_RIGHT if String(step.get("button", "left")) == "right" else MOUSE_BUTTON_LEFT
	return await _click_at(shown["center"], Rect2(), shown["ring"], caption, button,
		String(step["do"]) == DO_DOUBLE_CLICK_HEX)

func _center_hex(step: Dictionary, caption: String) -> Dictionary:
	var hex := _hex_of(step)
	var map := _map()
	if map == null or hex.x < 0:
		return _not_found("hex %d,%d" % [hex.x, hex.y])
	map.focus_on_tile(hex.x, hex.y)
	await _frames(FOCUS_SETTLE_FRAMES)
	var state: Dictionary = map.report_view_state()
	var ghost := _ghost()
	ghost.ring_poly = map.report_hex_ring(state, hex)
	ghost.caption = caption
	ghost.caption_anchor = map.report_hex_center(state, hex)
	await _sleep(RING_LEAD_SECONDS)
	return _ok()

func _key(step: Dictionary, caption: String) -> Dictionary:
	var name := String(step.get("key", ""))
	var code := KeyboardArbiter.key_named(name)
	if code == KEY_NONE:
		return {"status": STATUS_FAILED, "detail": "unknown key '%s'" % name}
	_ghost().caption = caption
	_ghost().caption_anchor = get_viewport().get_visible_rect().size * 0.5
	await _sleep(RING_LEAD_SECONDS)
	Input.parse_input_event(KeyboardArbiter.synth_key_event(code, true))
	await _sleep(CLICK_HOLD_SECONDS)
	Input.parse_input_event(KeyboardArbiter.synth_key_event(code, false))
	await _frames(1)
	return _ok()

func _type(step: Dictionary, caption: String) -> Dictionary:
	var control := PlaytestControlLookup.find(ctx.get("root"), String(step.get("control", "")), ctx.get("skip"))
	if control == null or not (control is LineEdit or control is TextEdit):
		return _not_found("text field '%s'" % String(step.get("control", "")))
	await _reveal(control)
	var rect := control.get_global_rect()
	var tween := _ghost().glide_to(rect.get_center(), GLIDE_SECONDS)
	_ghost().ring_rect = rect
	_ghost().caption = caption
	_ghost().caption_anchor = rect.get_center()
	await tween.finished
	await _sleep(RING_LEAD_SECONDS)
	if _stop:
		return {"status": STATUS_STOPPED, "detail": "stopped before typing"}
	control.grab_focus()
	var text := String(step.get("text", ""))
	if control is LineEdit:
		(control as LineEdit).text = text
		(control as LineEdit).caret_column = text.length()
		(control as LineEdit).text_changed.emit(text)
	else:
		(control as TextEdit).text = text
		(control as TextEdit).text_changed.emit()
	await _frames(1)
	return _ok()

func _wait_turn(caption: String) -> Dictionary:
	var turn_of: Callable = ctx.get("turn", Callable())
	if not turn_of.is_valid():
		return {"status": STATUS_FAILED, "detail": "no turn source"}
	_ghost().caption = caption
	var start := int(turn_of.call())
	var waited := 0.0
	while not _stop and int(turn_of.call()) == start:
		if waited >= WAIT_TURN_TIMEOUT_SECONDS:
			return {"status": STATUS_FAILED, "detail": "turn %d did not resolve in %.0fs" % [start, WAIT_TURN_TIMEOUT_SECONDS]}
		await get_tree().create_timer(WAIT_POLL_SECONDS).timeout
		waited += WAIT_POLL_SECONDS
	if _stop:
		return {"status": STATUS_STOPPED, "detail": "stopped while waiting for the turn"}
	return {"status": STATUS_OK, "detail": "turn %d -> %d" % [start, int(turn_of.call())]}

## The visible game controls a script could target: path, class, text, rect - interactive ones only.
func describe_ui() -> Array:
	var window := get_viewport().get_visible_rect().size
	var out: Array = []
	for entry in PlaytestControlLookup.catalogue(ctx.get("root"), window, Vector2.ONE, ctx.get("skip")):
		var rect: Rect2 = entry["rect"]
		out.append({"path": entry["path"], "class": entry["class"], "text": entry["text"],
			"chain": PlaytestControlLookup.CHAIN_SEPARATOR.join(PackedStringArray(entry["chain"] + [entry["name"]])),
			"rect": [rect.position.x, rect.position.y, rect.size.x, rect.size.y]})
	return out
