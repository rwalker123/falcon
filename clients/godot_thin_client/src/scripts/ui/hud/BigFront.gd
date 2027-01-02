class_name BigFront
extends HBoxContainer

## **Page one of a job's big view.** Left, what is set; right, what you get: the chart, then the people,
## then what they bring, each line its number first and its pictures after. With nothing to set, or in one
## column, what you get stands under the settings on the left. It draws the model of `JobBigFront` or `JobPlaceFront` and reports presses; it
## reads no game state. Where there is no room for two columns the two halves are two pages.

signal reported(action: Dictionary, source: Control)

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")

## The left and right halves.
var left: VBoxContainer = null
var right: VBoxContainer = null
## Where `BigView` fills the right half's sections: over the chart, and under it.
var extra: VBoxContainer = null
var below: VBoxContainer = null
## Section kind to the node that says it here.
var roots: Dictionary = {}
## The chart is kept across snapshots, so a drag on it lives.
var _chart_root: VBoxContainer = null
var _chart_node: JobFloorChart = null
## What the counts here are counted for, so a held `−` or `+` is not carried to another job.
var subject := ""
## What is drawn, so an unchanged snapshot touches nothing.
var _drawn: Array = []
## The sizes this opening's blocks have been, which none goes back under; and the blocks drawn now.
var _slots: HeldSlots = null
var _blocks: Dictionary = {}
var _compact := false
var _cap_beside := false
## Where what is got is drawn: `_results` in the right column, else the left.
var _got: Container = null
var _results: VBoxContainer = null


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
	_chart_node = JobFloorChart.new()
	_chart_node.name = "Chart"
	_chart_node.set_meta(BigView.CHART_META, true)
	_chart_node.floor_changed.connect(func(next: float, committed: bool) -> void:
		reported.emit(JobModel.action(J.OP_FLOOR, {"value": next, "committed": committed}), _chart_node))
	_chart_root.add_child(_chart_node)
	_results = FormParts.stack(J.FRONT_GAP)
	_results.name = "Results"
	right.add_child(_results)
	below = FormParts.stack(J.FRONT_GAP)
	right.add_child(below)


## Draw `data` in columns of `column` px, both at once where `two`. Answers false where nothing changed.
func show_front(data: Dictionary, column: float, two: bool, slots: HeldSlots, compact: bool) -> bool:
	_slots = slots
	var wanted := [data.hash(), column, two, compact]
	if wanted == _drawn:
		return false
	_drawn = wanted
	_blocks.clear()
	var focused := _focus_at()
	roots.clear()
	_clear(left)
	_clear(extra)
	_clear(below)
	_clear(_results)
	left.custom_minimum_size.x = column
	right.custom_minimum_size.x = column
	var chart: Dictionary = data["chart"]
	# In one column, or a short room, page one holds both groups in less height.
	_compact = compact
	# Beside the chart only a full-width column has room for the cap on Take's line.
	_cap_beside = compact and (not two or column >= J.COLUMN_WIDTH)
	left.add_theme_constant_override("separation", J.ROW_GAP if _compact else int(J.FRONT_GAP))
	_settings(data, chart, column)
	# Beside the settings where there are two columns; a store or a road leads with itself, a job with
	# its people.
	_got = _results if two and left.get_child_count() > 0 else left
	_results.add_theme_constant_override("separation", J.ROW_GAP if _compact else int(J.FRONT_GAP))
	# With no chart, what you get starts at the top of its column.
	right.move_child(_results, 0 if chart.is_empty() else 2)
	if bool(data.get("good_first", false)):
		_good(data)
		_crew(data)
	else:
		_crew(data)
		_good(data)
	_held(data)
	extra.visible = not (data.get("right", []) as Array).is_empty()
	below.visible = not (data.get("below", []) as Array).is_empty()
	_chart_root.visible = not chart.is_empty()
	if not chart.is_empty():
		# Where the chart is on a later page, opening at Take stays beside Take.
		roots[J.S_CHART] = _chart_root if two else left
		_chart(chart, column)
	if focused >= 0:
		var buttons := find_children("*", "Button", true, false)
		if focused < buttons.size():
			FocusShown.grab.call_deferred(buttons[focused] as Control)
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
	_clear(extra)
	_clear(below)
	_clear(_results)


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
	row.custom_minimum_size.y = J.SPIN_TALL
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
	root.name = "Crew"
	# The whole page answers for the crew: what is set about them stands left, they may stand right.
	roots[J.S_CREW] = self
	if crew.is_empty():
		return
	_got.add_child(root)
	var arts: Array = crew["arts"]
	var people := FormParts.line(0.0)
	var drawn := mini(int(crew["count"]), arts.size())
	# The words and the crew after them fit the column: wide people stand shorter.
	var room := left.custom_minimum_size.x - J.GOT_SLOT - J.FRONT_BESIDE
	var art := J.COMPACT_CREW_ART if _compact else J.FRONT_CREW_ART
	# Room for the most people the job draws, so fewer leave it at the right.
	var all: Array = crew.get("all", arts)
	var wide := 0.0
	for index in mini(HudObjectVocab.CREW_MOST, all.size()):
		wide += ObjectPicture.width_for(String(all[index]), art, HudFormVocab.ART_MOST)
	var tall := art if wide <= room else floorf(art * room / wide)
	for index in drawn:
		var picture := FormParts.picture(String(arts[index]), tall)
		picture.missing = index >= int(crew["lit"])
		people.add_child(picture)
	people.name = "People"
	people.custom_minimum_size = Vector2(minf(wide, room), tall)
	# What the crew is called stands first on hover: hands, or herders.
	people.tooltip_text = String(data["crew_title"])
	people.mouse_filter = Control.MOUSE_FILTER_PASS
	var side := FormParts.stack(2.0)
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	side.custom_minimum_size.x = J.GOT_SLOT
	root.add_child(side)
	root.add_child(people)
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
		split.custom_minimum_size.x = J.GOT_SLOT
		side.add_child(split)
	if String(crew.get("warn", "")) != "":
		var warn := FormParts.words(String(crew["warn"]),
			LookStyle.Tone.DANGER if bool(crew.get("danger", false)) else LookStyle.Tone.INK)
		warn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		warn.custom_minimum_size.x = J.GOT_SLOT
		side.add_child(warn)
	_keep("crew/side", side)
	_keep("crew", root)


func _good(data: Dictionary) -> void:
	var good: Dictionary = data["good"]
	if good.is_empty():
		return
	var root := FormParts.line(J.FRONT_BESIDE)
	root.name = "Good"
	var picture := FormParts.picture(String(good["art"]), J.COMPACT_GOOD_ART if _compact else J.FRONT_GOOD_ART)
	picture.name = "Picture"
	picture.missing = bool(good.get("grey", false))
	picture.faded = bool(good.get("faded", false))
	var side := FormParts.stack(2.0)
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	side.custom_minimum_size.x = J.GOT_SLOT
	root.add_child(side)
	root.add_child(picture)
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
	# Of nothing there is nothing to say when it starts.
	if String(data["settles"]) != "" and not bool(good.get("grey", false)):
		side.add_child(FormParts.words(String(data["settles"])))
	# How the store fares, or what is wrong with the thing pictured.
	if String(good.get("note", "")) != "":
		var note := FormParts.words(String(good["note"]), good.get("note_tone", LookStyle.Tone.INK))
		note.name = "Note"
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.custom_minimum_size.x = J.GOT_SLOT
		side.add_child(note)
	root.tooltip_text = String(good.get("tooltip", ""))
	root.mouse_filter = Control.MOUSE_FILTER_PASS
	_got.add_child(root)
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
	_got.add_child(flow)
	_keep("held", flow)


## Take and what it leaves, then the kit and the priority, then the cap: each a title over its value.
## A reason nobody would go stands under the control it is about.
func _settings(data: Dictionary, chart: Dictionary, column: float) -> void:
	var box := FormParts.stack(J.ROW_GAP)
	box.name = "Settings"
	var takes := _take_row(chart)
	var takers := _kit_row(data)
	var room := bool(data.get("reason_room", false))
	# The second column starts at one x in every row, whatever is picked.
	var first := minf(J.COMPACT_FIRST_WIDTH if _cap_beside else J.SET_FIRST_WIDTH, column)
	var beside := float(J.ROW_GAP) if _cap_beside else J.FRONT_BESIDE
	for row: Array in [takes, takers]:
		if row.size() > 1:
			first = maxf(first, (row[0] as Control).get_combined_minimum_size().x)
	for row: Array in [takes, takers]:
		if row.is_empty():
			continue
		var line := FormParts.line(beside)
		(row[0] as Control).custom_minimum_size.x = first
		for cell: Control in row:
			cell.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			line.add_child(cell)
		box.add_child(line)
		var about: Array = [JobReason.TAKE] if row == takes else [JobReason.PRIORITY, JobReason.KIT]
		# Compact, the cap stands on Take's line where there is width for it.
		if row == takes and _cap_beside:
			_most(data, line)
		if room:
			box.add_child(_reason(data.get("reason", {}), about, column,
				J.REASON_TALL if row == takes else J.REASON_LINE_TALL))
	if not _cap_beside or takes.is_empty():
		_most(data, box)
	if box.get_child_count() == 0:
		box.free()
		return
	left.add_child(box)
	_keep("settings", box)


func _reason(reason: Dictionary, about: Array, width: float, tall: float) -> Control:
	var box := FormParts.stack(0.0)
	box.custom_minimum_size.y = tall
	if reason.is_empty() or not about.has(reason["control"]):
		return box
	box.name = "Reason"
	var said := FormParts.words(String(reason["text"]), LookStyle.Tone.INK)
	said.name = "Why"
	said.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	said.custom_minimum_size.x = width
	box.add_child(said)
	if String(reason["word"]) != "":
		var press := LookStyle.link(String(reason["word"]))
		press.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		press.set_meta(BigView.ACTION_META, reason["action"])
		press.pressed.connect(func() -> void: reported.emit(reason["action"], press))
		box.add_child(press)
	return box


func _most(data: Dictionary, into: Container) -> void:
	var most: Dictionary = data["most"]
	if most.is_empty():
		return
	var cell := FormParts.stack(2.0)
	cell.add_child(FormParts.words(J.FRONT_AT_MOST))
	var stepper := _stepper([J.ANY_MAX, J.FIGURE_WIDEST])
	stepper.custom_minimum_size.y = J.SPIN_TALL
	stepper.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	stepper.lower_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	stepper.set_meta(BigView.ACTION_META, most["action"])
	var value := int(most["value"])
	stepper.set_value(str(value) if value > 0 else J.ANY_MAX)
	stepper.set_bounds(bool(most["can_lower"]), bool(most["can_raise"]), V.LOWER_WHY, V.RAISE_WHY)
	var action: Dictionary = most["action"]
	StepControl.bind(stepper.lower_button, stepper.raise_button, {"key": "max:" + subject, "value": value,
		"least": action.get("floor", -INF), "most": action.get("upper", INF), "shows": stepper.value_label,
		"format": func(shown: float) -> String: return str(int(shown)) if shown > 0.0 else J.ANY_MAX,
		"stepped": func(amount: float) -> void:
			reported.emit(action.merged({"direction": int(amount)}, true), stepper)})
	cell.add_child(stepper)
	into.add_child(cell)
	_keep("most", cell)


## The kit with its picture, and the priority: the cells of one row, `[]` with neither.
func _kit_row(data: Dictionary) -> Array:
	var kit: Dictionary = data["kit"]
	var priority: Array = data["priority"]
	var out: Array = []
	if not kit.is_empty():
		var root := FormParts.line(J.ROW_GAP if _compact else J.FRONT_BESIDE)
		var art := J.COMPACT_KIT_ART if _compact else J.FRONT_KIT_ART
		root.set_meta(KitRoster.KIT_PICKER_META, true)
		roots[J.S_KIT] = root
		# The picture's place is kept for a kit with none, so the spin stays under the mouse.
		var place := Control.new()
		place.mouse_filter = Control.MOUSE_FILTER_IGNORE
		place.custom_minimum_size = Vector2.ONE * art
		if String(kit["lead"]) != "":
			var lead := FormParts.picture(HudFormVocab.ART_ITEM_PREFIX + String(kit["lead"]), art)
			place.custom_minimum_size.x = maxf(art, lead.custom_minimum_size.x)
			place.add_child(lead)
		_keep("kit/picture", place)
		root.add_child(place)
		var side := FormParts.stack(2.0)
		side.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		# As wide as its shortfall line, so one appearing moves nothing beside it.
		side.custom_minimum_size.x = J.FRONT_WARN_WIDTH
		if String(kit["name"]) != "":
			side.add_child(_spin(J.KIT, String(kit["name"]), String(kit["tooltip"]), kit["previous"], kit["next"],
				kit.get("widest", [])))
		if String(kit["short"]) != "":
			var press: Dictionary = kit.get("short_action", {})
			var tone := LookStyle.Tone.DANGER if bool(kit.get("blocked", false)) else LookStyle.Tone.QUIET
			var short: Control = FormParts.words(String(kit["short"]), tone)
			if not press.is_empty():
				var link := LookStyle.link(String(kit["short"]))
				link.pressed.connect(func() -> void: reported.emit(press, link))
				link.add_theme_color_override("font_color", LookStyle.color_of(tone))
				short = link
			short.name = "Short"
			short.set("autowrap_mode", TextServer.AUTOWRAP_WORD_SMART)
			short.custom_minimum_size.x = J.FRONT_WARN_WIDTH
			short.set_meta(KitRoster.KIT_HINT_META, true)
			side.add_child(short)
		root.add_child(side)
		_keep("kit", root)
		out.append(root)
	if not priority.is_empty():
		out.append(_choice_spin(J.PRIORITY, priority, String(data["priority_word"])))
	elif String(data["priority_word"]) != "":
		out.append(_spin(J.PRIORITY, String(data["priority_word"]), "", {}, {}))
	return out


## The leave-standing dial counts in whole percents. `stepped` is given the new floor.
static func bind_floor(stepper: LookStyle.LookStepper, subject_key: String, value: float, stepped: Callable) -> void:
	var percent := SourceForecast.floor_percent(value)
	StepControl.bind(stepper.lower_button, stepper.raise_button, {"key": "floor:" + subject_key, "value": percent,
		"least": SourceForecast.floor_percent(SourceForecast.FLOOR_MIN),
		"most": SourceForecast.floor_percent(SourceForecast.FLOOR_MAX), "shows": stepper.value_label,
		"format": func(shown: float) -> String: return J.LEAVE_PERCENT % int(shown),
		"stepped": func(amount: float) -> void:
			stepped.call(SourceForecast.clamp_floor(float(percent + int(amount))
				/ float(SourceForecast.FLOOR_PERCENT_SCALE)))})


## Take, with the stepper for what it leaves where the job has one.
func _take_row(data: Dictionary) -> Array:
	if data.is_empty():
		return []
	var value := float(data["value"])
	var out: Array = [_choice_spin(J.TAKE_LABEL, data["choices"], J.TAKE_OWN, true)]
	if not bool(data["stepper"]):
		return out
	var leave := FormParts.stack(2.0)
	leave.add_child(FormParts.words(J.LEAVE_TITLE))
	var stepper := _stepper([J.LEAVE_PERCENT % 100])
	stepper.custom_minimum_size.y = J.SPIN_TALL
	stepper.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	stepper.lower_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	stepper.set_meta(BigView.ACTION_META, value)
	stepper.set_value(J.LEAVE_PERCENT % SourceForecast.floor_percent(value))
	stepper.set_bounds(value > SourceForecast.FLOOR_MIN, value < SourceForecast.FLOOR_MAX)
	bind_floor(stepper, subject, value, func(next: float) -> void:
		reported.emit(JobModel.action(J.OP_FLOOR, {"value": next, "committed": true}), stepper))
	leave.add_child(stepper)
	out.append(leave)
	return out


func _chart(data: Dictionary, width: float) -> void:
	var value := float(data["value"])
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
