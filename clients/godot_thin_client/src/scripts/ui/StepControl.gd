class_name StepControl
extends RefCounted

## **THE ONE `−` AND `+` OF A COUNT.** A place makes its two buttons (and its own number) and binds them here: how far a
## press steps, what Shift does to it, the repeat while it is held and the hover that says so are all decided in this
## file, so a new modifier is one row of `STEPS`.
##
## A hold moves only the shown number; the owner is told once, when it ends, with the signed `amount` from the value it
## last bound. `‹ ›` over choices are not counts and do not come here.

## A press with all of a row's `modifiers` held steps `step` units. The row holding the most of them wins.
const STEPS := [
	{"modifiers": 0, "step": 1},
	{"modifiers": KEY_MASK_SHIFT, "step": 10},
]
## A held press: the first step on the press, then from each `after` seconds held, `per_second` steps. The first row's
## `after` is also the wait before anything repeats.
const PACES := [
	{"after": 0.4, "per_second": 6.0},
	{"after": 1.5, "per_second": 15.0},
	{"after": 3.0, "per_second": 40.0},
]
const MODIFIER_WORDS := {KEY_MASK_CTRL: "Ctrl", KEY_MASK_SHIFT: "Shift", KEY_MASK_ALT: "Alt", KEY_MASK_META: "Cmd"}
const HINT_FORMAT := "%s: %d"
const HINT_JOIN := " · "
const HINT_MODIFIER_JOIN := "+"
## Keeps a repeat that falls exactly on a frame's time from being lost to float error.
const REPEAT_EPSILON := 0.000001
## Frames a redrawn place may take to bind its new buttons before a hold is given up.
const REDRAW_FRAMES := 2
const ACCEPT_ACTION := &"ui_accept"
## The figure a count with no nearer end keeps room for.
const WIDEST_UNBOUNDED := 999.0
const META := &"step_control"
const SWALLOW_META := &"step_control_swallow"
const HINT_META := &"step_control_hint"
const LOWER := -1
const RAISE := 1

static var steps: Array = STEPS.duplicate(true)
static var _hold: Hold = null
static var _ticker: Ticker = null
## The newest binding of each key: where a hold goes on when its place is redrawn under it. Weakly held: a
## static that kept one would keep this script alive past the engine's teardown.
static var _latest: Dictionary = {}
## The button and press whose release is still to come.
static var _down: Button = null
static var _down_event: InputEvent = null

var lower: Button = null
var raise: Button = null
## What is counted. A redraw binding the same key carries a hold on; another key ends it.
var key := ""
var value := 0.0
var least := -INF
var most := INF
var unit := 1.0
## The number's own node (`Label` or `LineEdit`), or null.
var shows: Control = null
## `(value) -> String`.
var format := Callable()
## `(value at the press, signed amount) -> value`, where stepping is not plain addition.
var next := Callable()
## `(signed amount)`, once for each press or hold.
var on_stepped := Callable()
## `()`, run as a press starts and before the value is read: where a typed amount is taken first. It may redraw.
var before := Callable()


class Hold:
	var binding: StepControl = null
	var side := 1
	var step := 1
	var start := 0.0
	var amount := 0.0
	var shown := 0.0
	var seconds := 0.0
	var mouse := false
	var missing := 0


## Sees every event and frame while a hold runs, wherever its button has got to.
class Ticker:
	extends Node

	func _init() -> void:
		name = "StepControlTicker"
		process_mode = Node.PROCESS_MODE_ALWAYS

	func _input(event: InputEvent) -> void:
		StepControl._watch(event)

	func _process(delta: float) -> void:
		StepControl.advance(delta)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			StepControl.release()


## Make `lower_button` and `raise_button` the two presses of one count. Call after the buttons' own state and hovers are
## set, and again on every redraw that reuses them. `spec` is `{key, value, stepped, least, most, unit, shows, format,
## next, before, reserve}`; the first three are required. A `Label` in `shows` is given room for its widest value
## unless `reserve` is false, so nothing beside it moves while a hold runs.
static func bind(lower_button: Button, raise_button: Button, spec: Dictionary) -> StepControl:
	var made: StepControl = lower_button.get_meta(META) if lower_button.has_meta(META) else null
	if made == null or made.raise != raise_button:
		made = StepControl.new()
		made.lower = lower_button
		made.raise = raise_button
		for side: int in [LOWER, RAISE]:
			var button := made._button(side)
			if not button.has_meta(META):
				button.gui_input.connect(StepControl._on_input.bind(button, side))
				button.pressed.connect(StepControl._on_pressed.bind(button, side))
			button.set_meta(META, made)
	made.key = String(spec["key"])
	made.value = float(spec["value"])
	made.on_stepped = spec["stepped"]
	made.least = float(spec.get("least", -INF))
	made.most = float(spec.get("most", INF))
	made.unit = float(spec.get("unit", 1.0))
	made.shows = spec.get("shows")
	made.format = spec.get("format", Callable())
	made.next = spec.get("next", Callable())
	made.before = spec.get("before", Callable())
	if made.shows is Label and made.format.is_valid() and bool(spec.get("reserve", true)):
		# A font is the theme's, known once the number is in the tree.
		if made.shows.is_inside_tree():
			_reserve(made)
		else:
			_reserve.call_deferred(made)
	_latest[made.key] = weakref(made)
	for button: Button in [lower_button, raise_button]:
		_hint_on(button)
	if _hold != null:
		if _hold.binding.key == made.key:
			_hold.binding = made
			_paint()
		elif _hold.binding.lower == lower_button:
			_drop()
	return made


static func _reserve(binding: StepControl) -> void:
	# A later redraw of the same buttons may have left the count with no label.
	if not is_instance_valid(binding.shows) or not binding.shows is Label:
		return
	var label := binding.shows as Label
	var font := label.get_theme_font("font")
	var size_px := label.get_theme_font_size("font_size")
	var ends := [binding.least if is_finite(binding.least) else 0.0,
		minf(binding.most, maxf(binding.value, WIDEST_UNBOUNDED))]
	for end: float in ends:
		var said := String(binding.format.call(end))
		label.custom_minimum_size.x = maxf(label.custom_minimum_size.x,
			ceilf(font.get_string_size(said, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size_px).x))


static func bound(button: Button) -> bool:
	return button.has_meta(META)


static func step_for(modifiers: int) -> int:
	var step := 1
	var most_held := -1
	for row: Dictionary in steps:
		var wanted := int(row["modifiers"])
		var count := _modifiers_in(wanted).size()
		if modifiers & wanted == wanted and count > most_held:
			most_held = count
			step = int(row["step"])
	return step


## `Shift: 10`, every row that asks for a modifier.
static func hint() -> String:
	var said := PackedStringArray()
	for row: Dictionary in steps:
		var names := PackedStringArray()
		for mask: int in _modifiers_in(int(row["modifiers"])):
			names.append(String(MODIFIER_WORDS[mask]))
		if not names.is_empty():
			said.append(HINT_FORMAT % [HINT_MODIFIER_JOIN.join(names), int(row["step"])])
	return HINT_JOIN.join(said)


## How many repeats a press held `seconds` has earned, the first step on the press not counted.
static func repeats_by(seconds: float) -> int:
	var first := float(PACES[0]["after"])
	if seconds + REPEAT_EPSILON < first:
		return 0
	var earned := 0.0
	for index in PACES.size():
		var from := float(PACES[index]["after"])
		var to := float(PACES[index + 1]["after"]) if index + 1 < PACES.size() else INF
		earned += float(PACES[index]["per_second"]) * maxf(minf(seconds, to) - from, 0.0)
	return 1 + int(floorf(earned + REPEAT_EPSILON))


static func holding() -> bool:
	return _hold != null


## The number a running hold shows.
static func held_value() -> float:
	return _hold.shown if _hold != null else 0.0


## The ticker's frame, and a check's simulated time.
static func advance(delta: float) -> void:
	if _hold == null:
		return
	if not _alive(_hold.binding):
		var newer := _newest(_hold.binding.key)
		if newer != null and _alive(newer):
			_hold.binding = newer
		else:
			_hold.missing += 1
			if _hold.missing > REDRAW_FRAMES:
				_drop()
			return
	_hold.missing = 0
	# Dimmed by its place, not by reaching an end.
	if _hold.binding._button(_hold.side).disabled and _can(_hold.side):
		release()
		return
	_hold.seconds += delta
	_step_to(1 + repeats_by(_hold.seconds))


## End the hold and tell the owner what it came to.
static func release() -> void:
	if _hold == null:
		return
	var held := _hold
	_hold = null
	var binding := held.binding
	var amount := held.amount if binding.next.is_valid() else held.shown - binding.value
	if not is_zero_approx(amount) and binding.on_stepped.is_valid():
		binding.on_stepped.call(amount)


## End the hold and send nothing: its place is gone or counts something else now.
static func _drop() -> void:
	_hold = null


static func _newest(wanted: String) -> StepControl:
	var held: WeakRef = _latest.get(wanted)
	return held.get_ref() as StepControl if held != null else null


static func _modifiers_in(mask: int) -> Array:
	return MODIFIER_WORDS.keys().filter(func(one: int) -> bool: return mask & one == one)


static func _alive(binding: StepControl) -> bool:
	for button: Variant in [binding.lower, binding.raise]:
		if not is_instance_valid(button) or (button as Button).is_queued_for_deletion():
			return false
	return binding.lower.is_visible_in_tree() or binding.raise.is_visible_in_tree()


func _button(side: int) -> Button:
	return lower if side == LOWER else raise


func _value_for(start: float, amount: float) -> float:
	if next.is_valid():
		return float(next.call(start, amount))
	# A step past the end goes to the end, and never back the other way.
	if amount > 0.0:
		return maxf(start, minf(most, start + amount))
	if amount < 0.0:
		return minf(start, maxf(least, start + amount))
	return start


static func _can(side: int) -> bool:
	var binding := _hold.binding
	var one := float(side) * binding.unit
	if binding.next.is_valid():
		return not is_equal_approx(binding._value_for(_hold.start, _hold.amount + one), _hold.shown)
	return not is_equal_approx(binding._value_for(_hold.shown, one), _hold.shown)


static func _step_to(count: int) -> void:
	var amount := float(_hold.side * _hold.step * count) * _hold.binding.unit
	var shown := _hold.binding._value_for(_hold.start, amount)
	if is_equal_approx(shown, _hold.shown):
		return
	_hold.amount = amount
	_hold.shown = shown
	_paint()


static func _paint() -> void:
	var binding := _hold.binding
	if not is_instance_valid(binding.lower) or not is_instance_valid(binding.raise):
		return
	if binding.shows != null and binding.format.is_valid():
		binding.shows.set("text", String(binding.format.call(_hold.shown)))
	if not is_equal_approx(_hold.shown, _hold.start):
		binding.lower.disabled = not _can(LOWER)
		binding.raise.disabled = not _can(RAISE)


static func _hint_on(button: Button) -> void:
	var base := button.tooltip_text
	var before := String(button.get_meta(HINT_META, ""))
	if before != "" and base.ends_with(before):
		base = base.left(base.length() - before.length()).trim_suffix("\n")
	var said := "" if button.disabled else hint()
	button.set_meta(HINT_META, said)
	button.tooltip_text = base if said == "" else (said if base == "" else base + "\n" + said)


static func _on_input(event: InputEvent, button: Button, side: int) -> void:
	if button.disabled:
		return
	# A focused button's own activation, scoped by the GUI pass: a left press, the accept action, a pad's A.
	var starts := false
	if event is InputEventMouseButton:
		starts = (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT and event.is_pressed()
	elif event is InputEventKey or event is InputEventJoypadButton:
		starts = event.is_pressed() and not event.is_echo() and (event.is_action(ACCEPT_ACTION)
			or (event is InputEventJoypadButton and (event as InputEventJoypadButton).button_index == JOY_BUTTON_A))
	if not starts:
		return
	release()
	var modifiers := 0
	if event is InputEventWithModifiers:
		modifiers = (event as InputEventWithModifiers).get_modifiers_mask()
	button.set_meta(SWALLOW_META, true)
	_down = button
	_down_event = event
	_ensure_ticker(button)
	var binding := _begin(button)
	_hold = Hold.new()
	_hold.binding = binding
	_hold.side = side
	_hold.step = step_for(modifiers)
	_hold.start = binding.value
	_hold.shown = binding.value
	_hold.mouse = event is InputEventMouseButton
	_step_to(1)


## A press no event came with (code pressing the button) is one step of one.
static func _on_pressed(button: Button, side: int) -> void:
	if bool(button.get_meta(SWALLOW_META, false)):
		return
	var binding := _begin(button)
	var amount := float(side * step_for(0)) * binding.unit
	if not binding.next.is_valid():
		amount = binding._value_for(binding.value, amount) - binding.value
	if not is_zero_approx(amount) and binding.on_stepped.is_valid():
		binding.on_stepped.call(amount)


## The binding a press on `button` starts from, once what was typed is taken.
static func _begin(button: Button) -> StepControl:
	var binding: StepControl = button.get_meta(META)
	if not binding.before.is_valid():
		return binding
	binding.before.call()
	var newer := _newest(binding.key)
	return newer if newer != null else binding


static func _ensure_ticker(from: Node) -> void:
	if _ticker == null or not is_instance_valid(_ticker):
		_ticker = Ticker.new()
		from.get_tree().root.add_child(_ticker)


static func _watch(event: InputEvent) -> void:
	if _down_event != null and not event.is_pressed() and event.is_match(_down_event, false):
		if is_instance_valid(_down):
			_end_swallow.call_deferred(_down)
		_down = null
		_down_event = null
		release()
	elif event is InputEventMouseMotion and _hold != null and _hold.mouse and _alive(_hold.binding):
		var button := _hold.binding._button(_hold.side)
		var at := (button.make_input_local(event) as InputEventMouseMotion).position
		if button.size != Vector2.ZERO and not Rect2(Vector2.ZERO, button.size).has_point(at):
			release()


## The button's own `pressed` follows the release, so its swallow is lifted after it.
static func _end_swallow(button: Button) -> void:
	if is_instance_valid(button):
		button.set_meta(SWALLOW_META, false)
