class_name BigFront
extends HBoxContainer

## **Page one of a job's big view**: what is set. Left, the people and what they bring, as pictures, with
## the kit and the priority; right, what is taken and left standing over the chart, or the sections that
## stand there instead. It draws the model of `JobBigFront` or `JobPlaceFront` and reports presses; it
## reads no game state. Where there is no room for two columns the two halves are two pages.

signal reported(action: Dictionary, source: Control)

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")

## The left and right halves.
var left: VBoxContainer = null
var right: VBoxContainer = null
## Where `BigView` fills the right half's sections: over the chart, and under its settings.
var extra: VBoxContainer = null
var below: VBoxContainer = null
## Section kind to the node that says it here.
var roots: Dictionary = {}
## Over the chart; the chart is kept across snapshots, so a drag on it lives.
var _head: VBoxContainer = null
var _chart_root: VBoxContainer = null
var _chart_node: JobFloorChart = null
## What is drawn, so an unchanged snapshot touches nothing.
var _drawn: Array = []
## The sizes this opening's blocks have been, which none goes back under; and the blocks drawn now.
var _slots: HeldSlots = null
var _blocks: Dictionary = {}


func _init() -> void:
	name = "Front"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", int(J.COLUMN_GAP))
	left = FormParts.stack(J.FRONT_GAP)
	left.name = "Left"
	right = FormParts.stack(J.FRONT_GAP)
	right.name = "Right"
	add_child(left)
	add_child(right)
	extra = FormParts.stack(J.ROW_GAP)
	right.add_child(extra)
	_chart_root = FormParts.stack(J.ROW_GAP)
	right.add_child(_chart_root)
	_head = FormParts.stack(J.ROW_GAP)
	_chart_root.add_child(_head)
	_chart_node = JobFloorChart.new()
	_chart_node.name = "Chart"
	_chart_node.set_meta(BigView.CHART_META, true)
	_chart_node.floor_changed.connect(func(next: float, committed: bool) -> void:
		reported.emit(JobModel.action(J.OP_FLOOR, {"value": next, "committed": committed}), _chart_node))
	_chart_root.add_child(_chart_node)
	below = FormParts.stack(J.FRONT_GAP)
	right.add_child(below)


## Draw `data` in columns of `column` px, both at once where `two`. Answers false where nothing changed.
func show_front(data: Dictionary, column: float, two: bool, slots: HeldSlots) -> bool:
	_slots = slots
	var wanted := [data.hash(), column, two]
	if wanted == _drawn:
		return false
	_drawn = wanted
	_blocks.clear()
	var focused := _focus_at()
	roots.clear()
	_clear(left)
	_clear(_head)
	_clear(extra)
	_clear(below)
	left.custom_minimum_size.x = column
	right.custom_minimum_size.x = column
	# A store or a road leads with itself, a job with its people.
	if bool(data.get("good_first", false)):
		_good(data)
		_crew(data)
	else:
		_crew(data)
		_good(data)
	_held(data)
	_kit(data)
	var chart: Dictionary = data["chart"]
	extra.visible = not (data.get("right", []) as Array).is_empty()
	below.visible = not (data.get("below", []) as Array).is_empty()
	_chart_root.visible = not chart.is_empty()
	if not chart.is_empty():
		roots[J.S_CHART] = _chart_root
		_chart(chart, column)
	if not chart.is_empty():
		_keep("chart/head", _head)
	if focused >= 0:
		var buttons := find_children("*", "Button", true, false)
		if focused < buttons.size():
			(buttons[focused] as Control).grab_focus.call_deferred()
	return true


## `block` stands at least as large as it has been since the panel was opened.
func _keep(id: String, block: Control) -> void:
	_blocks[id] = block
	block.custom_minimum_size = block.custom_minimum_size.max(Vector2(_slots.at(id + "/x"), _slots.at(id + "/y")))


## Remember the size of every block, once its words have been laid out.
func hold() -> void:
	for id: String in _blocks:
		var block: Control = _blocks[id]
		if not is_instance_valid(block) or not block.visible:
			continue
		var taken := block.get_combined_minimum_size()
		block.custom_minimum_size = Vector2(_slots.most(id + "/x", taken.x), _slots.most(id + "/y", taken.y))


## The px the widest of `words` takes as a spin's word.
static func _widest(words: Array) -> float:
	var out := 0.0
	for word: Variant in words:
		out = maxf(out, ceilf(LookStyle.text_font().get_string_size(String(word), HORIZONTAL_ALIGNMENT_LEFT,
			-1.0, LookStyle.NAME_SIZE).x))
	return out


## Which of the front's buttons holds the keyboard, -1 for none.
func _focus_at() -> int:
	if not is_inside_tree():
		return -1
	return find_children("*", "Button", true, false).find(get_viewport().gui_get_focus_owner())


## Nothing of the last job is left behind.
func clear() -> void:
	_drawn = []
	roots.clear()
	_clear(left)
	_clear(_head)
	_clear(extra)
	_clear(below)


## Show one half (`0` left, `1` right), or both with `-1`.
func show_half(half: int) -> void:
	left.visible = half != 1
	right.visible = half != 0


static func _clear(box: Container) -> void:
	for child: Node in box.get_children():
		box.remove_child(child)
		child.queue_free()


## A stepper whose value may be any of `words` without its arrows moving.
static func _stepper(words: Array) -> LookStyle.LookStepper:
	var stepper := LookStyle.stepper()
	var wide := stepper.value_label.custom_minimum_size.x
	for word: String in words:
		wide = maxf(wide, ceilf(LookStyle.strong_font().get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
			LookStyle.NAME_SIZE).x))
	stepper.value_label.custom_minimum_size.x = wide
	return stepper


func _button(mark: String, node_name: String, action: Dictionary, reason: String = "") -> Button:
	var button := FormParts.glyph(mark, node_name, not action.is_empty(), reason)
	button.focus_mode = Control.FOCUS_ALL
	button.set_meta(BigView.ACTION_META, action)
	button.pressed.connect(func() -> void: reported.emit(action, button))
	return button


## `title` over `‹ word ›`.
func _spin(title: String, word: String, tooltip: String, previous: Dictionary, next: Dictionary,
		words: Array = []) -> VBoxContainer:
	var box := FormParts.stack(2.0)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if title != "":
		box.add_child(FormParts.words(title))
	var row := FormParts.spinner(_button(LookStyle.PREV_GLYPH, "Previous", previous), word, tooltip,
		_button(LookStyle.NEXT_GLYPH, "Next", next))
	# Room for the widest word, so the arrows stay under the mouse.
	var said := row.get_child(1) as Control
	said.custom_minimum_size.x = _widest(words + [word])
	box.add_child(row)
	return box


## `‹ word ›` over `choices` (`{word, chosen, enabled, meta, tooltip}`), stepping round them. With `every`
## its hover says what each of them does, a block apiece under its word.
func _choice_spin(title: String, choices: Array, fallback: String, every: bool = false) -> Control:
	var open: Array = choices.filter(func(entry: Dictionary) -> bool:
		return bool(entry.get("enabled", true)) or bool(entry.get("chosen", false)))
	var at := -1
	for index in open.size():
		if bool(open[index].get("chosen", false)):
			at = index
	var word := fallback if at < 0 else String(open[at]["word"])
	var previous := {}
	var next := {}
	if open.size() > 1 and (at < 0 or bool(open[at].get("enabled", true))):
		previous = open[posmod(at - 1 if at >= 0 else -1, open.size())]["meta"]
		next = open[posmod(at + 1, open.size())]["meta"]
	var hover := "" if at < 0 else String(open[at].get("tooltip", ""))
	if every:
		var blocks := PackedStringArray()
		for entry: Dictionary in choices:
			if String(entry.get("tooltip", "")) != "":
				blocks.append("%s\n%s" % [entry["word"], entry["tooltip"]])
		hover = "\n\n".join(blocks)
	var box := _spin(title, word, hover, previous, next,
		choices.map(func(entry: Dictionary) -> String: return String(entry["word"])) + [fallback])
	box.name = title
	for button: Node in box.find_children("*", "Button", true, false):
		button.set_meta(LookStyle.CHOICE_META, button.get_meta(BigView.ACTION_META))
	return box


func _crew(data: Dictionary) -> void:
	var crew: Dictionary = data["crew"]
	var root := FormParts.line(J.FRONT_BESIDE)
	# The whole column answers for the crew: who runs the job stands at its foot.
	roots[J.S_CREW] = left
	if crew.is_empty():
		return
	left.add_child(root)
	var arts: Array = crew["arts"]
	var people := FormParts.line(0.0)
	var drawn := mini(int(crew["count"]), arts.size())
	# The crew and the words beside it fit the column: wide people stand shorter.
	var room := left.custom_minimum_size.x - J.FRONT_CREW_WORDS - J.FRONT_BESIDE
	# Room for the most people the job draws; fewer stand at its right, against the figure.
	var all: Array = crew.get("all", arts)
	var wide := 0.0
	for index in mini(HudObjectVocab.CREW_MOST, all.size()):
		wide += ObjectPicture.width_for(String(all[index]), J.FRONT_CREW_ART, HudFormVocab.ART_MOST)
	var tall := J.FRONT_CREW_ART if wide <= room else floorf(J.FRONT_CREW_ART * room / wide)
	for index in drawn:
		var picture := FormParts.picture(String(arts[index]), tall)
		picture.missing = index >= int(crew["lit"])
		people.add_child(picture)
	people.name = "People"
	people.alignment = BoxContainer.ALIGNMENT_END
	people.custom_minimum_size = Vector2(minf(wide, room), tall)
	# What the crew is called stands first on hover: hands, or herders.
	people.tooltip_text = String(data["crew_title"])
	people.mouse_filter = Control.MOUSE_FILTER_PASS
	root.add_child(people)
	var side := FormParts.stack(2.0)
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	root.add_child(side)
	var said := FormParts.line(J.ROW_GAP)
	said.name = "Figure"
	if String(crew["figure"]) != "":
		var figure := LookStyle.figure(String(crew["figure"]))
		figure.add_theme_font_size_override("font_size", J.FRONT_FIGURE_FONT)
		said.add_child(figure)
	var word := FormParts.words(String(crew["side"]))
	word.size_flags_vertical = Control.SIZE_SHRINK_END
	said.add_child(word)
	side.add_child(said)
	# The crew split by what it does (`2 harvesting · 3 building`), or where the hands come from.
	# A job nobody has started has no split to state: what it asks to build is the `Building` part's.
	if String(data["crew_words"]) != "" and String(crew["side"]) != J.WILL_GO:
		var split := FormParts.words(String(data["crew_words"]))
		split.name = "Split"
		split.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		split.custom_minimum_size.x = J.FRONT_CREW_WORDS
		side.add_child(split)
	if String(crew.get("warn", "")) != "":
		side.add_child(FormParts.words(String(crew["warn"]),
			LookStyle.Tone.DANGER if bool(crew.get("danger", false)) else LookStyle.Tone.INK))
	_keep("crew/side", side)
	_keep("crew", root)
	var most: Dictionary = data["most"]
	if most.is_empty():
		return
	side.add_child(FormParts.words(J.FRONT_AT_MOST))
	var stepper := _stepper([J.ANY_MAX, J.FIGURE_WIDEST])
	stepper.lower_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	stepper.set_meta(BigView.ACTION_META, most["action"])
	var value := int(most["value"])
	stepper.set_value(str(value) if value > 0 else J.ANY_MAX)
	stepper.set_bounds(bool(most["can_lower"]), bool(most["can_raise"]), V.LOWER_WHY, V.RAISE_WHY)
	var press := func(direction: int) -> void:
		var action: Dictionary = (most["action"] as Dictionary).merged({"direction": direction}, true)
		reported.emit(action, stepper)
	stepper.lowered.connect(press.bind(-1))
	stepper.raised.connect(press.bind(1))
	side.add_child(stepper)
	_keep("crew/side", side)
	_keep("crew", root)


func _good(data: Dictionary) -> void:
	var good: Dictionary = data["good"]
	if good.is_empty():
		return
	var root := FormParts.line(J.FRONT_BESIDE)
	root.name = "Good"
	var picture := FormParts.picture(String(good["art"]), J.FRONT_GOOD_ART)
	picture.name = "Picture"
	picture.missing = bool(good.get("grey", false))
	root.add_child(picture)
	var side := FormParts.stack(2.0)
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var said := FormParts.line(J.ROW_GAP)
	said.name = "Figure"
	if String(good["figure"]) != "":
		var figure := LookStyle.figure(String(good["figure"]))
		said.add_child(figure)
	var word := FormParts.words(String(good["side"]))
	word.size_flags_vertical = Control.SIZE_SHRINK_END
	said.add_child(word)
	side.add_child(said)
	var bar: Dictionary = good.get("bar", {})
	if not bar.is_empty():
		var shown := LookStyle.bar(float(bar["value"]), float(bar["max"]))
		shown.custom_minimum_size = Vector2(J.FRONT_BAR_WIDTH, LookStyle.BAR_MARK_SIZE.y)
		shown.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		side.add_child(shown)
	if String(data["settles"]) != "":
		side.add_child(FormParts.words(String(data["settles"])))
	# How the store fares, or what is wrong with the thing pictured.
	if String(good.get("note", "")) != "":
		var note := FormParts.words(String(good["note"]), good.get("note_tone", LookStyle.Tone.INK))
		note.name = "Note"
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.custom_minimum_size.x = maxf(left.custom_minimum_size.x - J.FRONT_GOOD_ART * 2.0
			- J.FRONT_BESIDE, J.FRONT_WARN_WIDTH)
		side.add_child(note)
	root.tooltip_text = String(good.get("tooltip", ""))
	root.mouse_filter = Control.MOUSE_FILTER_PASS
	root.add_child(side)
	left.add_child(root)
	_keep("good/side", side)
	_keep("good", root)


## The goods a store holds, each a picture over its amount.
func _held(data: Dictionary) -> void:
	var held: Array = data.get("held", [])
	if held.is_empty():
		return
	var flow := HFlowContainer.new()
	flow.name = "Held"
	flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flow.add_theme_constant_override("h_separation", int(J.FRONT_BESIDE))
	flow.add_theme_constant_override("v_separation", J.ROW_GAP)
	for entry: Dictionary in held:
		var cell := FormParts.stack(0.0)
		cell.tooltip_text = String(entry["name"])
		cell.mouse_filter = Control.MOUSE_FILTER_PASS
		var picture := FormParts.picture(String(entry["art"]), J.FRONT_HELD_ART)
		picture.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		cell.add_child(picture)
		var count := FormParts.words(String(entry["count"]))
		count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		count.size_flags_horizontal = Control.SIZE_FILL
		cell.add_child(count)
		flow.add_child(cell)
	left.add_child(flow)
	_keep("held", flow)


func _kit(data: Dictionary) -> void:
	var kit: Dictionary = data["kit"]
	var priority: Array = data["priority"]
	var row := FormParts.line(J.FRONT_BESIDE)
	if not kit.is_empty():
		var root := FormParts.line(J.FRONT_BESIDE)
		root.set_meta(KitRoster.KIT_PICKER_META, true)
		roots[J.S_KIT] = root
		# The picture's place is kept for a kit with none, so the spin stays under the mouse.
		var place := Control.new()
		place.mouse_filter = Control.MOUSE_FILTER_IGNORE
		place.custom_minimum_size = Vector2.ONE * J.FRONT_KIT_ART
		if String(kit["lead"]) != "":
			var lead := FormParts.picture(HudFormVocab.ART_ITEM_PREFIX + String(kit["lead"]), J.FRONT_KIT_ART)
			place.custom_minimum_size.x = maxf(J.FRONT_KIT_ART, lead.custom_minimum_size.x)
			place.add_child(lead)
		_keep("kit/picture", place)
		root.add_child(place)
		var side := FormParts.stack(2.0)
		side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if String(kit["name"]) != "":
			side.add_child(_spin("", String(kit["name"]), String(kit["tooltip"]), kit["previous"], kit["next"],
				kit.get("widest", [])))
		if String(kit["short"]) != "":
			var short := FormParts.words(String(kit["short"]), LookStyle.Tone.DANGER)
			short.name = "Short"
			short.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			short.custom_minimum_size.x = J.FRONT_WARN_WIDTH
			short.set_meta(KitRoster.KIT_HINT_META, true)
			side.add_child(short)
		root.add_child(side)
		row.add_child(root)
		_keep("kit", root)
	if not priority.is_empty():
		row.add_child(_choice_spin(J.PRIORITY, priority, String(data["priority_word"])))
	elif String(data["priority_word"]) != "":
		row.add_child(_spin(J.PRIORITY, String(data["priority_word"]), "", {}, {}))
	left.add_child(row)
	_keep("settings", row)


func _chart(data: Dictionary, width: float) -> void:
	var value := float(data["value"])
	var head := FormParts.line(J.ROW_GAP)
	var take := _choice_spin(J.TAKE_LABEL, data["choices"], J.TAKE_OWN, true)
	take.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(take)
	if bool(data["stepper"]):
		var leave := FormParts.stack(2.0)
		# Label and stepper end where the chart under them does.
		var title := FormParts.words(J.LEAVE_TITLE)
		title.size_flags_horizontal = Control.SIZE_SHRINK_END
		leave.add_child(title)
		var stepper := _stepper([J.LEAVE_PERCENT % 100])
		stepper.size_flags_horizontal = Control.SIZE_SHRINK_END
		stepper.raise_button.alignment = HORIZONTAL_ALIGNMENT_RIGHT
		stepper.set_meta(BigView.ACTION_META, value)
		stepper.set_value(J.LEAVE_PERCENT % SourceForecast.floor_percent(value))
		stepper.set_bounds(value > SourceForecast.FLOOR_MIN, value < SourceForecast.FLOOR_MAX)
		var press := func(direction: int) -> void:
			var next := SourceForecast.clamp_floor(value + direction * SourceForecast.FLOOR_STEP)
			reported.emit(JobModel.action(J.OP_FLOOR, {"value": next, "committed": true}), stepper)
		stepper.lowered.connect(press.bind(-1))
		stepper.raised.connect(press.bind(1))
		leave.add_child(stepper)
		head.add_child(leave)
	_head.add_child(head)
	_chart_node.custom_minimum_size = Vector2(minf(J.CHART_SIZE.x, width), J.CHART_SIZE.y)
	var enabled := bool(data["enabled"])
	_chart_node.mouse_filter = Control.MOUSE_FILTER_STOP if enabled else Control.MOUSE_FILTER_PASS
	_chart_node.focus_mode = Control.FOCUS_ALL if enabled else Control.FOCUS_NONE
	_chart_node.set_model((data["model"] as Dictionary).duplicate())
	_chart_node.tooltip_text = J.LEAVES_STANDING % (J.LEAVE_PERCENT % SourceForecast.floor_percent(value))
	if String(data["note"]) != "":
		_chart_node.tooltip_text = J.CLAUSE_JOIN.join(
			PackedStringArray([_chart_node.tooltip_text, String(data["note"])]))
	_chart_node.visible = bool((data["model"] as Dictionary).get("known", true))
