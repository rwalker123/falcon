class_name JobRow
extends Control

## **A job's one row of parts**: its people, what they bring, up to two spins, the next improvement and the
## one go button at the right end. Parts that do not fit leave in `JobParts.DROP_ORDER`; all of them are in
## the big view. Nodes are patched in place; the row decides nothing and reports the press.

signal pressed(action: Dictionary, source: Control)

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
## Marks a button of this row the keyboard may stand on.
const KEYS_META := &"job_row_keys"

## By part id.
## The parts that give up their pictures where the row is too narrow, in the order they do.
const BARE_STEPS: Array[Array] = [[JobParts.CREW], [JobParts.YIELD, JobParts.NEXT]]

var _parts: Dictionary = {}
## Where each part stands and how wide, decided once per job.
var _slots := HeldSlots.new()
var _go_id := ""
## The parts the last layout left out, and those among them it must now hold.
var _left_out: Array = []
var _insisted: Array = []
## What the parts above were decided for.
var _asked: Array = []
var _shown: Array = []


func _init() -> void:
	name = "JobRow"
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## The px the row's slots take at their usual gap.
func parts_width() -> float:
	var total := 0.0
	var ids: Array = _slots.keep("order", []) + ([_go_id] if _go_id != "" else [])
	for id: String in ids:
		total += _slots.at(id)
	return total + J.PARTS_GAP * maxi(ids.size() - 1, 0)


## The px the row's slots take with the parts drawn as close as they go.
func narrowest_width() -> float:
	var count: int = (_slots.keep("order", []) as Array).size() + (1 if _go_id != "" else 0)
	return parts_width() - (J.PARTS_GAP - J.PARTS_GAP_MIN) * maxi(count - 1, 0)


## The selection was let go: what it was measured as goes with it.
func forget() -> void:
	_slots.begin(null)


## The parts drawn, left to right.
func shown_parts() -> Array:
	return _shown.duplicate()


func part(id: String) -> Part:
	var found: Part = _parts.get(id)
	return found if found != null and found.visible else null


## What of a job's parts makes it another job to lay out: the word its one button says, `""` once it runs.
static func state_of(parts: Array) -> String:
	for data: Dictionary in parts:
		if String(data["id"]) == JobParts.GO:
			return String(data["word"])
	return ""


## Draw `parts`. The layout is decided when `key`, the row's width or `From`'s band names are new: every part at the full heights
## where they fit, else the pictures shrink, and only then do parts leave, the least needed first. After
## that each part keeps its place, whatever its words come to say.
func show_parts(parts: Array, width: float, key: Array = []) -> void:
	size = Vector2(width, J.PARTS_HEIGHT)
	var small := width < V.THINGS_WIDE_FROM
	# The band names `From` can show are part of what was measured.
	var names: Array = []
	for data: Dictionary in parts:
		if String(data["id"]) == JobParts.FROM:
			names = data.get("widest", [])
	# A job opened to send hands is laid out anew for its count.
	var counted := parts.any(func(data: Dictionary) -> bool: return String(data["id"]) == JobParts.MOST)
	var asked := [key, width, names, counted]
	if asked != _asked:
		_asked = asked.duplicate(true)
		_left_out = []
		_insisted = []
	# A part that must be said, left out while it said less, has the layout decided again.
	for data: Dictionary in parts:
		var id := String(data["id"])
		if bool(data.get(JobParts.HELD, false)) and _left_out.has(id) and not _insisted.has(id):
			_insisted.append(id)
	var fresh := _slots.begin([asked, _insisted.duplicate()])
	var made: Array[Part] = []
	var by_data: Dictionary = {}
	for data: Dictionary in parts:
		var id := String(data["id"])
		var node: Part = _parts.get(id)
		if node == null:
			node = _make(String(data[JobParts.PART]))
			node.name = "Part_%s" % id.validate_node_name()
			node.reported.connect(func(action: Dictionary, source: Control) -> void:
				pressed.emit(action, source))
			add_child(node)
			_parts[id] = node
			for control: Node in [node] + node.find_children("*", "Control", true, false):
				HoverAbove.attach(control as Control, self)
		node.id = id
		by_data[id] = data
		made.append(node)
	for id: String in _parts:
		(_parts[id] as Part).visible = false
	if fresh:
		_decide(made, by_data, small, width)
	var scale: float = _slots.keep("scale", J.PART_SCALES[0])
	var order: Array = _slots.keep("order", [])
	var dropped: Array = _slots.keep("dropped", [])
	var go: Part = null
	for node in made:
		if node.id == JobParts.GO:
			go = node
		if dropped.has(node.id):
			continue
		node.slots = _slots
		_lay_line(node, _line_top(node.id, _slots.keep("over", "")) if _slots.keep("stacked", false) else -1.0)
		node.visible = true
		var data: Dictionary = by_data[node.id]
		if (_slots.keep("bare", []) as Array).has(node.id):
			data = data.merged({"bare": true}, true)
		if node.id == JobParts.FROM or (_slots.keep("stacked", false) and node.id == _slots.keep("over", "")):
			data = data.merged({"cap": _slots.keep("cap", 0.0)}, true)
		node.show_part(data, small, scale)
		_slots.most(node.id, node.size.x)
	if go != null:
		_go_id = go.id
	var gap: float = _slots.keep("gap", J.PARTS_GAP)
	# One that became true since takes free room before the button, or none.
	for node in made:
		if node.id == JobParts.GO or order.has(node.id) or dropped.has(node.id):
			continue
		var end := 0.0
		for id: String in order:
			end += _slots.at(id) + gap
		if end + _slots.at(node.id) + gap + _slots.at(_go_id) <= width:
			order.append(node.id)
		else:
			dropped.append(node.id)
			node.visible = false
	_left_out = dropped
	var at := 0.0
	var keys: Array[Control] = []
	var stacked: bool = _slots.keep("stacked", false)
	var under: String = _slots.keep("over", "")
	_shown = []
	for id: String in order:
		var node := self.part(id)
		if node != null:
			node.position = Vector2(at, _line_top(id, under) if stacked else 0.0)
			node.position.y = maxf(node.position.y, 0.0)
			_shown.append(id)
			keys.append_array(node.keys())
		if not (stacked and id == under):
			at += (maxf(_slots.at(id), _slots.at(under)) if stacked and id == JobParts.FROM
				else _slots.at(id)) + gap
	if go != null and go.visible:
		go.position = Vector2(width - go.size.x, 0.0)
		var free := go.position.x - maxf(at - gap, 0.0)
		# `From` stands against the button, so the button's reason goes over it.
		var from := self.part(JobParts.FROM)
		if from != null:
			var column := _slots.at(JobParts.FROM)
			var take := self.part(under) if stacked else null
			if take != null:
				column = maxf(column, _slots.at(take.id))
			from.position.x = maxf(from.position.x, go.position.x - gap - column)
			if take != null:
				take.position.x = from.position.x
			free = 0.0
		(go as Go).place_reason(free)
		_shown.append(go.id)
		keys.append_array(go.keys())
	var said := PackedStringArray()
	for id: String in _shown:
		said.append((_parts[id] as Part).said())
	for id: String in _shown:
		(_parts[id] as Part).drop_said_hover(" ".join(said))
	for index in keys.size():
		var button := keys[index]
		button.set_meta(KEYS_META, true)
		button.focus_mode = Control.FOCUS_ALL
		button.focus_neighbor_left = button.get_path_to(keys[maxi(index - 1, 0)])
		button.focus_neighbor_right = button.get_path_to(keys[mini(index + 1, keys.size() - 1)])


## The scale, which parts are drawn, their order and the gap between them, from the widest each can say.
## Before a part leaves, `From` is tried stacked under another spin; before the take's figure leaves, the
## pictures are given up, then the band's name is said smaller.
func _decide(made: Array[Part], by_data: Dictionary, small: bool, width: float) -> void:
	var fitting: Array[Part] = made.duplicate()
	var dropped: Array = []
	var droppables: Array[String] = [""]
	droppables.append_array(JobParts.DROP_ORDER)
	var layout := {}
	var bare: Array = []
	for droppable: String in droppables:
		if droppable == JobParts.YIELD:
			layout = _without_pictures(fitting, by_data, bare, _best(fitting, by_data, small, width), small, width)
			if bool(layout["fits"]):
				break
			var cut := _trimmed(_best(fitting, by_data, small, width), by_data, small, width)
			if bool(cut["fits"]):
				layout = cut
				break
		for index in range(fitting.size() - 1, -1, -1):
			var id: String = fitting[index].id
			if droppable != "" and (id == droppable or id.begins_with("%s:" % droppable)) \
					and not bool((by_data[id] as Dictionary).get(JobParts.HELD, false)):
				dropped.append(id)
				fitting.remove_at(index)
		layout = _best(fitting, by_data, small, width)
		if bool(layout["fits"]):
			break
	# Still too wide: the band's name gives up what is missing, so both arrows and the button show.
	if not bool(layout["fits"]):
		layout = _trimmed(layout, by_data, small, width)
	# Held parts alone too wide: they give up their pictures, and their figures and words stay.
	layout = _without_pictures(fitting, by_data, bare, layout, small, width)
	if not bool(layout["fits"]):
		layout = _trimmed(layout, by_data, small, width)
	_slots.keep("bare", bare)
	# The parts are left measured as the chosen layout.
	var stacked: bool = layout["stacked"]
	var total: float = layout["total"]
	_slots.keep("cap", layout.get("cap", 0.0))
	_slots.keep("over", layout["over"])
	_slots.keep("stacked", stacked)
	_slots.keep("scale", layout["scale"])
	_slots.keep("dropped", dropped)
	_slots.keep("gap", clampf((width - total) / float(layout["between"]), J.PARTS_GAP_MIN, J.PARTS_GAP))
	var order: Array = fitting.filter(func(node: Part) -> bool: return node.id != JobParts.GO).map(
		func(node: Part) -> String: return node.id)
	# The spin `From` stacks under shares its column, so the two are placed one after the other.
	if stacked and order.has(layout["over"]) and order.has(JobParts.FROM):
		order.erase(layout["over"])
		order.insert(order.find(JobParts.FROM), layout["over"])
	_slots.keep("order", order)
	_go_id = ""


## `layout` again with the pictures of `BARE_STEPS` given up, a step at a time, until `fitting` fits. The parts
## that gave theirs up are added to `bare` and marked in `by_data`.
func _without_pictures(fitting: Array[Part], by_data: Dictionary, bare: Array, layout: Dictionary, small: bool,
		width: float) -> Dictionary:
	for step: Array in BARE_STEPS:
		if bool(layout["fits"]):
			break
		for id: String in step:
			if by_data.has(id) and not bare.has(id):
				by_data[id] = (by_data[id] as Dictionary).merged({"bare": true}, true)
				bare.append(id)
		layout = _best(fitting, by_data, small, width)
	return layout


## The widest-pictured layout of `fitting` that holds them all: side by side, else `From` stacked; the
## last one tried where neither does. `{fits, stacked, over, scale, total, between}`.
func _best(fitting: Array[Part], by_data: Dictionary, small: bool, width: float) -> Dictionary:
	var ids: Array = fitting.map(func(node: Part) -> String: return node.id)
	var take := _over_from(ids)
	var layout := {}
	for stacked: bool in [false, true]:
		if stacked and (take == "" or not ids.has(JobParts.FROM)):
			break
		for scale: float in J.PART_SCALES:
			layout = _measured(fitting, by_data, small, scale, take, stacked)
			layout["fits"] = float(layout["total"]) + J.PARTS_GAP_MIN * int(layout["between"]) <= width
			if bool(layout["fits"]):
				return layout
	return layout


## `fitting` drawn at `scale`, and the width they take without their gaps.
func _measured(fitting: Array[Part], by_data: Dictionary, small: bool, scale: float, take: String,
		stacked: bool) -> Dictionary:
	var widths := {}
	for node in fitting:
		node.slots = HeldSlots.new()
		_lay_line(node, _line_top(node.id, take) if stacked else -1.0)
		node.show_part(by_data[node.id], small, scale)
		widths[node.id] = node.size.x
	var total := _width_of(fitting, 0.0)
	var between := maxi(fitting.size() - 1, 1)
	if stacked:
		total -= minf(widths[take], widths[JobParts.FROM])
		between = maxi(between - 1, 1)
	return {"stacked": stacked, "over": take, "scale": scale, "total": total, "between": between}


## `layout` with `From`'s column cut by what is missing: the band's name, and the spin it shares it with.
func _trimmed(layout: Dictionary, by_data: Dictionary, small: bool, width: float) -> Dictionary:
	var over: float = float(layout["total"]) + J.PARTS_GAP_MIN * int(layout["between"]) - width
	if over <= 0.0 or not _parts.has(JobParts.FROM) or not by_data.has(JobParts.FROM):
		return layout
	var ids: Array[String] = [JobParts.FROM]
	if bool(layout["stacked"]):
		ids.append(String(layout["over"]))
	var column := 0.0
	for id: String in ids:
		column = maxf(column, (_parts[id] as Part).size.x)
	var cap := column - over
	var cut := 0.0
	for id: String in ids:
		var node: Part = _parts[id]
		node.slots = HeldSlots.new()
		node.show_part((by_data[id] as Dictionary).merged({"cap": cap}, true), small, layout["scale"])
		cut = maxf(cut, node.size.x)
	var out := layout.duplicate()
	out["cap"] = cap
	out["total"] = float(layout["total"]) - (column - cut)
	out["fits"] = float(out["total"]) + J.PARTS_GAP_MIN * int(out["between"]) <= width
	return out


## The spin `From` may stack under: the first of `JobParts.OVER_FROM` that `ids` has, else `""`.
static func _over_from(ids: Array) -> String:
	for id: String in JobParts.OVER_FROM:
		if ids.has(id):
			return id
	return ""


## The line a spin stands on where `From` is stacked under `over`, -1 for every other part.
static func _line_top(id: String, over: String) -> float:
	if id == JobParts.FROM:
		return J.STACKED_FROM_TOP
	return J.STACKED_TAKE_TOP if id == over else -1.0


static func _lay_line(node: Part, top: float) -> void:
	if node is Spin:
		(node as Spin).line_top = top


static func _width_of(made: Array[Part], gap: float) -> float:
	var total := 0.0
	for node in made:
		total += node.size.x
	return total + gap * maxi(made.size() - 1, 0)


static func _make(kind: String) -> Part:
	match kind:
		JobParts.CREW:
			return Crew.new()
		JobParts.YIELD:
			return Yield.new()
		JobParts.SPIN:
			return Spin.new()
		JobParts.NEXT:
			return Next.new()
		JobParts.RUNG:
			return Rung.new()
		JobParts.WORDS:
			return Words.new()
	return Go.new()


## A flat button that keeps the keyboard only when the keyboard put it there.
static func plain_button() -> Button:
	var button := Button.new()
	LookStyle.dress_button(button, LookStyle.text_font(), LookStyle.SIDE_SIZE)
	button.set_meta(KEYS_META, true)
	var by_mouse := [false]
	button.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			by_mouse[0] = true
		elif event is InputEventKey or event is InputEventJoypadButton or event is InputEventAction:
			by_mouse[0] = false)
	button.pressed.connect(func() -> void:
		if by_mouse[0]:
			button.release_focus())
	return button


class Part:
	extends Control

	signal reported(action: Dictionary, source: Control)

	var id := ""
	var data: Dictionary = {}
	## What this part's pieces have been as wide as.
	var slots: HeldSlots = null

	## The px kept for `piece`: at least `wanted`, and what any of `words` would take.
	func _held(piece: String, wanted: float, words: Array = [], font: Font = null, size_px: int = 0) -> float:
		for said_word: Variant in words:
			wanted = maxf(wanted, LookStyle.text_width(String(said_word), font, size_px))
		return slots.most("%s/%s" % [id, piece], wanted)

	## Every word this part shows.
	func said() -> String:
		var out := PackedStringArray()
		for child: Node in get_children():
			if child is Label and (child as Label).visible:
				out.append((child as Label).text)
			elif child is Button and (child as Button).visible:
				out.append((child as Button).text)
		return " ".join(out)

	## A hover says nothing the row already shows.
	func drop_said_hover(shown: String) -> void:
		tooltip_text = HoverAbove.unsaid(String(data.get("tooltip", "")), shown)
		for child: Node in find_children("*", "Button", true, false):
			var button := child as Button
			if button.tooltip_text != "":
				button.tooltip_text = HoverAbove.unsaid(button.tooltip_text, shown)

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_PASS

	## The buttons the keyboard walks, left to right.
	func keys() -> Array[Control]:
		var out: Array[Control] = []
		return out

	func show_part(new_data: Dictionary, _small: bool, _scale: float) -> void:
		data = new_data
		tooltip_text = String(data.get("tooltip", ""))

	func _label(size_px: int, tone: LookStyle.Tone = LookStyle.Tone.INK, strong: bool = false) -> Label:
		var label := LookStyle.text(size_px, tone)
		if strong:
			label.add_theme_font_override("font", LookStyle.strong_font())
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(label)
		return label

	## `label` on the line `top` with `text`, at `x`; answers its width.
	static func _put(label: Label, text: String, x: float, top: float) -> float:
		label.text = text
		label.visible = text != ""
		if text == "":
			return 0.0
		label.reset_size()
		label.position = Vector2(x, top)
		return label.get_minimum_size().x

	static func _tint(label: Label, danger: bool) -> void:
		label.add_theme_color_override("font_color", LookStyle.DANGER if danger else LookStyle.INK)

	## The minimum first: a part laid again at a smaller height must be free to shrink.
	func _fit(box: Vector2) -> void:
		custom_minimum_size = box
		size = box

	func _send(action: Dictionary, source: Control) -> void:
		if not action.is_empty():
			reported.emit(action, source)


## A press over the whole part, where it has one.
class Pressable:
	extends Part

	var button: Button = null

	func _init() -> void:
		super()
		button = JobRow.plain_button()
		button.pressed.connect(func() -> void: _send(data.get("action", {}), button))
		add_child(button)

	func keys() -> Array[Control]:
		var out: Array[Control] = []
		if not button.disabled:
			out.append(button)
		return out

	func _dress(box: Vector2, said: String) -> void:
		custom_minimum_size = box
		size = box
		button.position = Vector2.ZERO
		button.size = box
		var open := not (data.get("action", {}) as Dictionary).is_empty()
		button.disabled = not open
		button.focus_mode = Control.FOCUS_ALL if open else Control.FOCUS_NONE
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if open else Control.CURSOR_ARROW
		button.tooltip_text = tooltip_text
		button.accessibility_name = said
		move_child(button, get_child_count() - 1)


class Crew:
	extends Pressable

	var pictures: Array[ObjectPicture] = []
	var _figure: Label = null
	var _side: Label = null
	var _warn: Label = null
	var _rule: ColorRect = null

	func _init() -> void:
		super()
		for index in HudObjectVocab.CREW_MOST:
			var picture := ObjectPicture.new()
			add_child(picture)
			pictures.append(picture)
		_figure = _label(J.PART_FIGURE_SIZE, LookStyle.Tone.INK, true)
		_side = _label(J.PART_WORD_SIZE)
		_warn = _label(J.PART_WARN_SIZE)
		_rule = ColorRect.new()
		_rule.color = LookStyle.UNDERLINE
		_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_rule)

	func show_part(new_data: Dictionary, small: bool, scale: float) -> void:
		super(new_data, small, scale)
		var arts: Array = data["arts"]
		var count := int(data["count"])
		# Room for the most people the job draws; fewer stand at its right, against the figure.
		var bare := bool(data.get("bare", false))
		var room := 0.0 if bare else _held("people",
			maxf(_people_width(data.get("all", arts), HudObjectVocab.CREW_MOST, scale),
			_people_width(arts, count, scale)))
		var at := room - _people_width(arts, count, scale)
		for index in pictures.size():
			var picture := pictures[index]
			picture.visible = not bare and index < count and index < arts.size()
			if not picture.visible:
				continue
			var art := String(arts[index])
			var tall := J.PART_ART_HEIGHT * scale * HudObjectVocab.height_factor(art)
			var wide := ObjectPicture.width_for(art, tall, J.CREW_ART_MOST * scale)
			picture.missing = index >= int(data["lit"])
			picture.position = Vector2(at, J.PART_ART_HEIGHT - tall)
			picture.show_art(art, Vector2(wide, tall))
			at += wide - J.CREW_OVERLAP * scale
		var x := 0.0 if bare else room + J.PART_BESIDE_GAP
		var figure := _put(_figure, String(data["figure"]), x, J.BESIDE_TOP)
		# With no figure the words stand where it would, level with the people.
		var under := J.BESIDE_TOP + (J.BESIDE_FIGURE if figure > 0.0 else J.BESIDE_FIGURE * 0.5)
		var side := _put(_side, String(data["side"]), x, under)
		var warn := _put(_warn, String(data.get("warn", "")), x, under + J.PART_LINE)
		_tint(_warn, bool(data.get("danger", false)))
		var underlined := bool(data.get("link", false))
		_rule.visible = underlined
		_rule.position = Vector2(x, under + J.PART_LINE - 1.0)
		_rule.size = Vector2(side, 1.0)
		var said := "%s %s" % [data["figure"], data["side"]]
		if _warn.visible:
			said += ", %s" % data["warn"]
		var words := maxf(maxf(figure, side), warn)
		# A `snug` part is only as wide as what it says.
		if not bool(data.get("snug", false)):
			words = _held("words", words, [J.AT_WORK, J.WILL_GO, J.BUILDING, J.CAME], LookStyle.text_font(),
				J.PART_WORD_SIZE)
			words = _held("words", words, [J.FIGURE_WIDEST], LookStyle.strong_font(), J.PART_FIGURE_SIZE)
		words = _held("words", words)
		_dress(Vector2(x + words, J.PARTS_HEIGHT), said.strip_edges())

	## The px the first `count` of `arts` take side by side.
	static func _people_width(arts: Array, count: int, scale: float) -> float:
		var total := 0.0
		for index in mini(count, arts.size()):
			var art := String(arts[index])
			total += ObjectPicture.width_for(art, J.PART_ART_HEIGHT * scale * HudObjectVocab.height_factor(art),
				J.CREW_ART_MOST * scale) - J.CREW_OVERLAP * scale
		return total + J.CREW_OVERLAP * scale if total > 0.0 else 0.0


class Yield:
	extends Part

	var picture: ObjectPicture = null
	var _figure: Label = null
	var _side: Label = null
	var _warn: Label = null

	func _init() -> void:
		super()
		picture = ObjectPicture.new()
		add_child(picture)
		_figure = _label(J.PART_FIGURE_SIZE, LookStyle.Tone.INK, true)
		_side = _label(J.PART_WORD_SIZE)
		_warn = _label(J.PART_WARN_SIZE)

	func show_part(new_data: Dictionary, small: bool, scale: float) -> void:
		super(new_data, small, scale)
		var art := String(data["art"])
		var tall := J.PART_GOODS_HEIGHT * scale
		var art_width := ObjectPicture.width_for(art, tall, V.THING_ART_MOST * scale)
		var bare := bool(data.get("bare", false))
		var room := 0.0 if bare else _held("art", art_width)
		var x := 0.0 if bare else room + J.PART_BESIDE_GAP
		picture.visible = not bare
		var figure := _put(_figure, String(data["figure"]), x, J.BESIDE_TOP)
		var under := J.BESIDE_TOP + (J.BESIDE_FIGURE if figure > 0.0 else J.BESIDE_FIGURE * 0.5)
		var side := _put(_side, String(data["side"]), x, under)
		_tint(_side, bool(data.get("danger_side", false)))
		var warn := _put(_warn, String(data.get("warn", "")), x, under + J.PART_LINE)
		_tint(_warn, bool(data.get("danger", false)))
		picture.missing = bool(data.get("grey", false))
		picture.faded = bool(data.get("faded", false))
		picture.position = Vector2(room - art_width, J.PART_ART_HEIGHT - tall)
		picture.show_art(art, Vector2(art_width, tall))
		var words := maxf(maxf(figure, side), warn)
		if not bool(data.get("snug", false)):
			words = _held("words", words, [J.NOTHING_YET, J.YIELD_NONE_HOME % HudObjectVocab.FOOD_ACCOUNT],
				LookStyle.text_font(), J.PART_WORD_SIZE)
			words = _held("words", words, [J.YIELD_FIGURE_WIDEST], LookStyle.strong_font(), J.PART_FIGURE_SIZE)
		words = _held("words", words)
		_fit(Vector2(x + words, J.PARTS_HEIGHT))


## `label` over `‹ value ›`.
class Spin:
	extends Part

	var lower: Button = null
	var raise: Button = null
	var value_label: Label = null
	var _title: Label = null
	var _open: Button = null
	var _under: Label = null
	## Where the part is one line with its label beside it, that line's top; -1 with the label above.
	var line_top := -1.0

	func _init() -> void:
		super()
		_title = _label(J.PART_LABEL_SIZE, LookStyle.Tone.QUIET)
		lower = _arrow(LookStyle.PREV_GLYPH, "prev")
		_open = JobRow.plain_button()
		_open.pressed.connect(func() -> void: _send(data.get("open", {}), _open))
		add_child(_open)
		raise = _arrow(LookStyle.NEXT_GLYPH, "next")
		value_label = _label(J.SPIN_VALUE_SIZE, LookStyle.Tone.INK, true)

	func _arrow(glyph: String, side: String) -> Button:
		var arrow := JobRow.plain_button()
		arrow.text = glyph
		arrow.add_theme_font_size_override("font_size", LookStyle.STEPPER_GLYPH_SIZE)
		arrow.custom_minimum_size = LookStyle.STEPPER_HIT
		arrow.pressed.connect(func() -> void:
			if not data.has("count") or (data["count"] as Dictionary).is_empty():
				_send(data.get(side, {}), arrow))
		add_child(arrow)
		return arrow

	func keys() -> Array[Control]:
		var out: Array[Control] = []
		for arrow: Button in [lower, _open, raise]:
			if arrow.visible and not arrow.disabled:
				out.append(arrow)
		return out

	func show_part(new_data: Dictionary, small: bool, scale: float) -> void:
		super(new_data, small, scale)
		var glyphs: Array = data.get("glyphs", [LookStyle.PREV_GLYPH, LookStyle.NEXT_GLYPH])
		var prev: Dictionary = data.get("prev", {})
		var next: Dictionary = data.get("next", {})
		var steps := not (prev.is_empty() and next.is_empty())
		var value := String(data["value"])
		# Room for the widest value, so the arrows stay under the mouse.
		var wide := _held("value", LookStyle.text_width(value, LookStyle.strong_font(), J.SPIN_VALUE_SIZE),
			data.get("widest", []), LookStyle.strong_font(), J.SPIN_VALUE_SIZE) + V.PICK_AIR
		var hit := LookStyle.STEPPER_HIT
		var inline := line_top >= 0.0
		var cap: float = data.get("cap", 0.0)
		var full := value
		var size_px := J.SPIN_VALUE_SIZE
		if cap > 0.0:
			# What is left for the name once the label and both arrows have theirs.
			var room := cap - (2.0 * hit.x if steps else 0.0) - (LookStyle.text_width(String(data["label"]),
				LookStyle.text_font(), J.PART_LABEL_SIZE) + J.PART_BESIDE_GAP if inline else 0.0)
			# A name is said whole: smaller before it is ever cut.
			if wide > room:
				size_px = LookStyle.NAME_SIZE
				wide = 0.0
				for word: Variant in [value] + (data.get("widest", []) as Array):
					wide = maxf(wide, LookStyle.text_width(String(word), LookStyle.strong_font(), size_px) + V.PICK_AIR)
			wide = minf(wide, maxf(room, J.NAME_LEAST_WIDTH))
			while value.length() > 1 and LookStyle.text_width(value, LookStyle.strong_font(), size_px) > wide:
				value = value.trim_suffix(J.TRIMMED).left(-1).strip_edges(false) + J.TRIMMED
			if value != full:
				data = data.merged({"tooltip": full}, true)
				tooltip_text = full
		var row_top := 0.0 if inline else J.SPIN_ROW_TOP
		var title := _put(_title, String(data["label"]), 0.0, J.SPIN_LABEL_TOP)
		var lead := 0.0
		if inline:
			_title.position.y = (hit.y - _title.get_minimum_size().y) * 0.5
			lead = title + J.PART_BESIDE_GAP
		# The `‹` glyph's own left edge stands under the label's, its press reaching a little further.
		var inset := maxf((hit.x - LookStyle.text_width(String(glyphs[0]), LookStyle.text_font(),
			LookStyle.STEPPER_GLYPH_SIZE)) * 0.5, 0.0)
		var index := 0
		for arrow: Button in [lower, raise]:
			var action: Dictionary = prev if index == 0 else next
			arrow.text = String(glyphs[index])
			arrow.visible = steps
			arrow.disabled = action.is_empty()
			arrow.tooltip_text = tooltip_text
			arrow.accessibility_name = "%s %s, %s" % [data["label"], full, "previous" if index == 0 else "next"]
			arrow.size = hit
			index += 1
		var count: Dictionary = data.get("count", {})
		if not count.is_empty():
			_bind_count(count)
		var left: float = lead + (hit.x - inset if steps else 0.0)
		lower.position = Vector2(lead - inset, row_top)
		value_label.add_theme_font_size_override("font_size", size_px)
		value_label.text = value
		value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if steps else HORIZONTAL_ALIGNMENT_LEFT
		value_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		value_label.position = Vector2(left, row_top)
		value_label.size = Vector2(wide, hit.y)
		var opens := not (data.get("open", {}) as Dictionary).is_empty()
		_open.visible = opens
		_open.disabled = not opens
		_open.position = value_label.position
		_open.size = value_label.size
		_open.accessibility_name = "%s %s" % [data["label"], full]
		_open.tooltip_text = full if value != full else tooltip_text
		raise.position = Vector2(left + wide, row_top)
		var under := String(data.get("under", ""))
		if _under == null and under != "":
			_under = _label(J.PART_WARN_SIZE, LookStyle.Tone.QUIET)
		var second := 0.0
		if _under != null:
			second = _held("under", lead + _put(_under, under, lead, row_top + hit.y))
		var total := _held("all", maxf(maxf(left + wide + (hit.x if steps else 0.0), title), second))
		var tall := J.PARTS_HEIGHT
		if inline:
			# Only its own line, so neither spin lies over the other's arrows.
			tall = hit.y + (_under.get_minimum_size().y if _under != null and under != "" else 0.0)
		_fit(Vector2(total, tall))

	## A spin over a count, whose arrows are its `−` and `+`.
	func _bind_count(count: Dictionary) -> void:
		var action: Dictionary = count["action"]
		StepControl.bind(lower, raise, {"key": count["key"], "value": count["value"], "least": count["least"],
			# The spin holds its own room for the widest value.
			"shows": value_label, "format": count["format"], "reserve": false,
			"stepped": func(amount: float) -> void:
				_send(action.merged({"direction": int(amount)}, true), raise if amount > 0.0 else lower)})


class Next:
	extends Pressable

	var picture: ObjectPicture = null
	var _top: Label = null
	var _name: Label = null
	var _rule: ColorRect = null

	func _init() -> void:
		super()
		picture = ObjectPicture.new()
		add_child(picture)
		_top = _label(J.PART_LABEL_SIZE, LookStyle.Tone.QUIET)
		_name = _label(J.PART_NAME_SIZE)
		_rule = ColorRect.new()
		_rule.color = LookStyle.UNDERLINE
		_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_rule)

	func show_part(new_data: Dictionary, small: bool, scale: float) -> void:
		super(new_data, small, scale)
		var art := "" if bool(data.get("bare", false)) else String(data["art"])
		var tall := J.PART_NEXT_HEIGHT * scale
		var art_width := 0.0 if art == "" else ObjectPicture.width_for(art, tall, V.THING_ART_MOST * scale)
		picture.visible = art != ""
		picture.position = Vector2(0.0, J.PART_ART_HEIGHT - tall)
		picture.show_art(art, Vector2(art_width, tall))
		var x := art_width + J.PART_BESIDE_GAP if art != "" else 0.0
		var top := _put(_top, String(data["label"]), x, J.SPIN_LABEL_TOP)
		var named := _put(_name, String(data["name"]), x, J.SPIN_ROW_TOP)
		_rule.position = Vector2(x, J.SPIN_ROW_TOP + _name.get_minimum_size().y - 1.0)
		_rule.size = Vector2(named, 1.0)
		_dress(Vector2(_held("all", x + maxf(top, named)), J.PARTS_HEIGHT),
			"%s %s" % [data["label"], data["name"]])


## A thing's next rung: the ladder spinner over its press.
class Rung:
	extends Part

	var spinner: RungSpinner = null
	var press: Button = null
	var _starts: Label = null

	func _init() -> void:
		super()
		spinner = RungSpinner.new()
		spinner.reported.connect(func(action: Dictionary) -> void: _send(action, spinner))
		add_child(spinner)
		press = JobRow.plain_button()
		press.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		press.pressed.connect(func() -> void: _send((data["card"]["press"] as Dictionary)["action"], press))
		add_child(press)
		_starts = _label(J.PART_WARN_SIZE, LookStyle.Tone.QUIET)

	func keys() -> Array[Control]:
		var out: Array[Control] = []
		if press.visible:
			out.append(press)
		return out

	func said() -> String:
		var card: Dictionary = data["card"]
		return "%s %s %s %s" % [card["label"], card["value"], press.text, _starts.text]

	func show_part(new_data: Dictionary, small: bool, scale: float) -> void:
		super(new_data, small, scale)
		var card: Dictionary = data["card"]
		spinner.show_card(card)
		var go: Dictionary = card["press"]
		var starts := String(go.get("starts", ""))
		var top := J.RUNG_PART_TOP if starts == "" else J.RUNG_PART_TOP_SAYING
		spinner.position = Vector2(0.0, top)
		spinner.size = spinner.get_combined_minimum_size()
		press.text = String(go["word"]) if bool(go["enabled"]) else String(go["reason"])
		press.disabled = not bool(go["enabled"])
		press.position = Vector2(0.0, top + spinner.size.y)
		var said := _put(_starts, starts, 0.0, press.position.y + LookStyle.HIT_HEIGHT - J.RUNG_SAYS_LAP)
		var wide := _held("all", maxf(maxf(spinner.size.x, J.RUNG_PART_WIDTH), said))
		press.custom_minimum_size.x = wide
		press.size = Vector2(wide, LookStyle.HIT_HEIGHT)
		_fit(Vector2(wide, J.PARTS_HEIGHT))


## A fact with no picture: a small label over its figure.
class Words:
	extends Pressable

	var _top: Label = null
	var _figure: Label = null
	var _under: Label = null

	func _init() -> void:
		super()
		_top = _label(J.PART_LABEL_SIZE, LookStyle.Tone.QUIET)
		_figure = _label(J.PART_FIGURE_SIZE, LookStyle.Tone.INK, true)
		_under = _label(J.PART_WARN_SIZE)

	func show_part(new_data: Dictionary, small: bool, scale: float) -> void:
		super(new_data, small, scale)
		var top := _put(_top, String(data["label"]), 0.0, J.SPIN_LABEL_TOP)
		var figure := _put(_figure, String(data["figure"]), 0.0, J.SPIN_ROW_TOP - J.WORDS_FIGURE_LIFT)
		var under := _put(_under, String(data.get("under", "")), 0.0,
			J.SPIN_ROW_TOP - J.WORDS_FIGURE_LIFT + (J.BESIDE_FIGURE if figure > 0.0 else 0.0))
		_tint(_figure, bool(data.get("danger", false)) and _under.text == "")
		_tint(_under, bool(data.get("danger", false)))
		_dress(Vector2(_held("all", maxf(maxf(top, figure), under)), J.PARTS_HEIGHT),
			"%s %s %s" % [data["label"], data["figure"], data.get("under", "")])


## The one thing to do: a square straw button.
class Go:
	extends Part

	var button: Button = null
	## Why the button is dim, in words beside it.
	var why: Label = null
	var _why_wide := 0.0

	func _init() -> void:
		super()
		why = _label(J.PART_WARN_SIZE, LookStyle.Tone.QUIET)
		why.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		why.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		button = JobRow.plain_button()
		button.name = "Go"
		button.pressed.connect(func() -> void: _send(data.get("action", {}), button))
		add_child(button)

	func keys() -> Array[Control]:
		var out: Array[Control] = []
		if not button.disabled:
			out.append(button)
		return out

	func show_part(new_data: Dictionary, small: bool, scale: float) -> void:
		super(new_data, small, scale)
		var size_px := J.GO_SIZE_SMALL if small else J.GO_SIZE
		button.text = String(data["word"])
		button.add_theme_font_override("font", LookStyle.heading_font())
		button.add_theme_font_size_override("font_size", size_px)
		for colour in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color",
				"font_hover_pressed_color", "font_disabled_color"]:
			button.add_theme_color_override(colour, J.GO_INK)
		for state: String in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
			var box := StyleBoxFlat.new()
			box.bg_color = J.GO_STRAW.lightened(0.12) if state == "hover" else J.GO_STRAW
			if state == "disabled":
				box.bg_color = Color(J.GO_STRAW, J.GO_DISABLED_ALPHA)
			box.content_margin_left = J.GO_PAD
			box.content_margin_right = J.GO_PAD
			button.add_theme_stylebox_override(state, box)
		var enabled := bool(data.get("enabled", true))
		button.disabled = not enabled
		button.focus_mode = Control.FOCUS_ALL if enabled else Control.FOCUS_NONE
		button.tooltip_text = String(data.get("reason", "")) if not enabled else tooltip_text
		button.accessibility_name = button.text
		var wide := _held("button", maxf(J.GO_MIN_WIDTH_SMALL if small else J.GO_MIN_WIDTH,
			LookStyle.text_width(button.text, LookStyle.heading_font(), size_px) + J.GO_PAD * 2.0))
		var tall := J.GO_HEIGHT_SMALL if small else J.GO_HEIGHT
		var reason := "" if enabled else String(data.get("reason", ""))
		why.visible = reason != ""
		why.text = reason
		why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		# The button is the part; its reason stands outside it, so the button never moves for it.
		_why_wide = J.GO_REASON_WIDTH_SMALL if small else J.GO_REASON_WIDTH
		button.position = Vector2(0.0, J.PART_ART_HEIGHT - J.GO_LIFT - tall)
		button.size = Vector2(wide, tall)
		_fit(Vector2(wide, J.PARTS_HEIGHT))

	## Stand the reason left of the button where `free` px allow it, else over the button.
	func place_reason(free: float) -> void:
		if not why.visible:
			return
		var room := minf(_why_wide, free - J.PART_BESIDE_GAP * 2)
		var beside := room >= J.GO_REASON_LEAST
		var wide := room if beside else size.x
		why.custom_minimum_size.x = wide
		why.position = Vector2(-wide - J.PART_BESIDE_GAP, 0.0) if beside else Vector2(0.0, -button.position.y)
		why.size = Vector2(wide, J.PARTS_HEIGHT if beside else button.position.y * 2.0)
