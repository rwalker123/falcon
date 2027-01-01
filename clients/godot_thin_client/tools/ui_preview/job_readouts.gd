extends RefCounted

## Readers over the RENDERED herd job (its big view), the job's twin of `readouts.gd`. Only what is
## on screen counts: the view pools its nodes, so a hidden one can hold an old line.

const J := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

## The one word every hunt refusal carries (`SourceForecast.HUNT_GATE_BLOCKED_*`).
const GATE_NEEDLE := "cannot hurt"
## …and the take's binding-limit sentence while the crew is what binds (`J.LIMIT_CREW`).
const CREW_LIMIT_NEEDLE := "bring down"
## …and the gear-short sentence's (`HudComposeVocab.HUNT_GEAR_SHORT_FORMAT`).
const GEAR_SHORT_NEEDLE := "stay home"

## `hands` where the job states no figure.
const NO_HANDS := -1

## Every visible line: label and button faces, top to bottom.
static func lines(root: Node) -> Array[String]:
	var out: Array[String] = []
	_collect(root, out, false)
	return out

## Every visible hover.
static func tooltips(root: Node) -> Array[String]:
	var out: Array[String] = []
	_collect(root, out, true)
	return out

static func _collect(node: Node, out: Array[String], hovers: bool) -> void:
	if node is CanvasItem and not (node as CanvasItem).visible:
		return
	var text := ""
	if hovers:
		text = (node as Control).tooltip_text if node is Control else ""
	elif node is Label:
		text = (node as Label).text
	elif node is RichTextLabel:
		text = (node as RichTextLabel).text
	elif node is Button:
		text = (node as Button).text
	if text != "":
		out.append(text)
	for child in node.get_children():
		_collect(child, out, hovers)

## The first visible line containing `text`, whole; `""` when none does.
static func line_containing(root: Node, text: String) -> String:
	for line: String in lines(root):
		if line.contains(text):
			return line
	return ""

static func has_text(root: Node, text: String) -> bool:
	return line_containing(root, text) != ""

static func tooltip_containing(root: Node, text: String) -> String:
	for hover: String in tooltips(root):
		if hover.contains(text):
			return hover
	return ""

## The crew section's big number, `NO_HANDS` where the job states none.
static func hands(view: BigView) -> int:
	var section := view.section(J.S_CREW)
	if section == null:
		return NO_HANDS
	var figure := section.find_child("Figure", true, false)
	if figure == null:
		return NO_HANDS
	var text := (figure.get_child(0) as Label).text
	return int(text) if text.is_valid_int() else NO_HANDS

## The visible button of the Improve row for `verb` (`Build` or `Cancel`), `null` where the job offers
## no press on that rung.
static func improve_button(view: BigView, verb: String) -> Button:
	var section := view.section(J.S_IMPROVE)
	return null if section == null else _verb_button(section, verb)

static func _verb_button(node: Node, verb: String) -> Button:
	if node is CanvasItem and not (node as CanvasItem).visible:
		return null
	if node is Button and String((node.get_meta(BigView.ACTION_META, {}) as Dictionary).get("verb", "")) == verb:
		return node as Button
	for child in node.get_children():
		var found := _verb_button(child, verb)
		if found != null:
			return found
	return null

## The visible button faced `word` (a verb, a heading switch, a note's link), `null` where there is none.
static func button(node: Node, word: String) -> Button:
	if node is CanvasItem and not (node as CanvasItem).visible:
		return null
	if node is Button and (node as Button).text == word:
		return node as Button
	for child in node.get_children():
		var found := button(child, word)
		if found != null:
			return found
	return null

## Press it as the player would; `false` where it is missing or dead.
static func press(node: Node, word: String) -> bool:
	var found := button(node, word)
	if found == null or found.disabled:
		return false
	found.pressed.emit()
	return true

## The crew section's Max stepper, `null` where the job offers none.
static func max_stepper(view: BigView) -> LookStyle.LookStepper:
	var section := view.section(J.S_CREW)
	var figure := null if section == null else section.find_child("Figure", true, false)
	if figure == null:
		return null
	for child in figure.get_children():
		if child is LookStyle.LookStepper and (child as CanvasItem).visible:
			return child as LookStyle.LookStepper
	return null

## Every visible line of the big view's section of `kind`, joined; `""` where it draws none.
static func section_text(view: BigView, kind: String) -> String:
	var section := view.section(kind)
	return "" if section == null or not section.visible else " ".join(lines(section))

## The Improve row named `name` (name, pays, cost and what else it asks, press), joined; `""` where the
## ladder draws no such rung.
static func improve_row(view: BigView, name: String) -> String:
	var section := view.section(J.S_IMPROVE)
	var rows := null if section == null else section.find_child("Rows", true, false)
	if rows == null:
		return ""
	for row in rows.get_children():
		var cells := lines(row)
		if not cells.is_empty() and cells[0] == name:
			return " ".join(cells)
	return ""

## How many steppers stand under `node`.
static func steppers(node: Node) -> int:
	if node == null or (node is CanvasItem and not (node as CanvasItem).visible):
		return 0
	var count := 1 if node is LookStyle.LookStepper else 0
	for child in node.get_children():
		count += steppers(child)
	return count

## The crew section's heading (`Hands`, `Herders`), `""` where the job draws no crew.
static func crew_title(view: BigView) -> String:
	var section := view.section(J.S_CREW)
	var figure := null if section == null else section.find_child("Figure", true, false)
	return "" if figure == null else (figure.get_parent().get_child(0) as Label).text

## The Kit section's rows as `{name, disabled, hover}`, one per kit listed; `[]` where it draws none.
static func kit_rows(view: BigView) -> Array:
	var section := view.section(J.S_KIT)
	var rows := null if section == null else section.find_child("Rows", true, false)
	var out: Array = []
	if rows == null:
		return out
	for row in rows.get_children():
		var button := row.get_child(0).get_child(0) as Button
		out.append({"name": button.text, "disabled": button.disabled, "hover": button.tooltip_text})
	return out

## The one row whose kit name begins with `name`, `{}` where the job does not list it.
static func kit_row(view: BigView, name: String) -> Dictionary:
	for row: Dictionary in kit_rows(view):
		if String(row["name"]).begins_with(name):
			return row
	return {}

## The `Once tended` / `Once sown` line under the ladder, `""` where nothing is quoted.
static func improve_foot(view: BigView) -> String:
	var section := view.section(J.S_IMPROVE)
	var foot := null if section == null else section.find_child("Foot", true, false) as Label
	return "" if foot == null or not foot.visible else foot.text

# ---- the take, the notes and the party ------------------------------------------

## The goods the take section states (`+0.08 food, +0.03 hide a turn`), `""` where it states none.
static func take_words(view: BigView) -> String:
	var section := view.section(J.S_TURNS)
	var goods := null if section == null else section.find_child("Goods", true, false) as Label
	return "" if goods == null or not goods.visible else goods.text

## The take section's title (`Next 20 turns`, `Next turn`, `Once running`).
static func take_title(view: BigView) -> String:
	var section := view.section(J.S_TURNS)
	var all: Array[String] = [] if section == null else lines(section)
	return "" if all.is_empty() else all[0]

## The figure the take states for `account` (`food`, `hide`), `""` where it states none.
static func take_amount(view: BigView, account: String) -> String:
	for part: String in take_words(view).trim_suffix(" " + J.A_TURN).split(", "):
		if part.begins_with("+") and part.ends_with(" " + account):
			return part.substr(1, part.length() - account.length() - 2)
	return ""

## The notes' lines.
static func notes(view: BigView) -> Array[String]:
	return _boxed(view, J.S_NOTES)

## The party section's lines; `[]` where the job draws none.
static func party_lines(view: BigView) -> Array[String]:
	return _boxed(view, J.S_PARTY)

static func _boxed(view: BigView, kind: String) -> Array[String]:
	var section := view.section(kind)
	var box := null if section == null else section.find_child("Lines", true, false)
	var out: Array[String] = []
	if box != null:
		_collect(box, out, false)
	return out

## The first note containing `text`, whole; `""` when none does.
static func note_containing(view: BigView, text: String) -> String:
	for line: String in notes(view):
		if line.contains(text):
			return line
	return ""

## The refusal that hands or a kit cannot hurt this animal, said once and under Kit.
static func gate_line(view: BigView) -> String:
	for line in kit_short(view).split("\n"):
		if line.contains(GATE_NEEDLE):
			return line
	return ""

static func kit_short_ink(view: BigView) -> Color:
	var section := view.section(J.S_KIT)
	var line := null if section == null else section.find_child("Short", true, false) as Label
	return Color.TRANSPARENT if line == null else line.get_theme_color("font_color")

static func limit_line(view: BigView) -> String:
	return note_containing(view, CREW_LIMIT_NEEDLE)

static func gear_short_line(view: BigView) -> String:
	return note_containing(view, GEAR_SHORT_NEEDLE)

## The ink of the note reading `text`, transparent where there is none.
static func note_ink(view: BigView, text: String) -> Color:
	var section := view.section(J.S_NOTES)
	for node in [] if section == null else section.find_children("*", "Label", true, false):
		if (node as Label).text == text:
			return (node as Label).get_theme_color("font_color")
	return Color.TRANSPARENT

## The Kit section's short line (what goes without), `""` where nothing does.
static func kit_short(view: BigView) -> String:
	var section := view.section(J.S_KIT)
	var line := null if section == null else section.find_child("Short", true, false) as Label
	return "" if line == null or not line.visible else line.text

## The floor chart, `null` where the job draws none.
static func chart(view: BigView) -> JobFloorChart:
	var section := view.section(J.S_CHART)
	var found := null if section == null else section.find_child("Chart", true, false) as JobFloorChart
	return found if found != null and found.visible else null

## The Max stepper's face, `""` where the job offers none.
static func max_face(view: BigView) -> String:
	var stepper := max_stepper(view)
	return "" if stepper == null else stepper.value_label.text

## The `Who` section's button for the band named `name`, `null` where it lists none.
static func who_button(view: BigView, name: String) -> Button:
	var section := view.section(J.S_WHO)
	return null if section == null else button(section, name)

## The bands `Who` lists, top to bottom.
static func who_names(view: BigView) -> Array:
	var section := view.section(J.S_WHO)
	var rows := null if section == null else section.find_child("Rows", true, false)
	var out: Array = []
	if rows != null:
		for row in rows.get_children():
			out.append((row.get_child(0).get_child(0) as Button).text)
	return out

## The band the job composes for: the `Who` row inked as chosen, else the only band, named in the heading.
static func band_name(view: BigView) -> String:
	var section := view.section(J.S_WHO)
	if section == null:
		var quiet: Array = view.model().get("quiet", [])
		return "" if quiet.is_empty() else String((quiet[0] as Dictionary)["text"])
	var rows := section.find_child("Rows", true, false)
	for row in rows.get_children():
		var button := row.get_child(0).get_child(0) as Button
		if button.get_theme_color("font_color") == LookStyle.INK:
			return button.text
	return ""

# ---- plants ---------------------------------------------------------------------

## The plant lines of a `Carry home` or `Crop` section as `{name, chosen, enabled, hover, gives, share,
## price, button}`; `[]` where the job draws none.
static func plant_rows(view: BigView, kind: String) -> Array:
	var section := view.section(kind)
	var box := null if section == null else section.find_child("Rows", true, false)
	var out: Array = []
	if box == null:
		return out
	for line in box.get_children():
		if line.is_queued_for_deletion():
			continue
		var what := line.get_child(0)
		var choices := what.get_child(0) as LookStyle.LookChoices
		var button := choices.get_child(0) as Button
		var action: Dictionary = button.get_meta(LookStyle.CHOICE_META, {})
		out.append({"name": button.text, "species": String(action.get("species", "")), "chosen": choices.chosen_word() == button.text,
			"enabled": not button.disabled, "hover": button.tooltip_text,
			"gives": (what.get_child(1) as Label).text, "share": (line.get_child(1) as Label).text,
			"price": (line.get_child(2) as Label).text, "button": button})
	return out

## The one plant line faced `name`, `{}` where the job does not list it.
static func plant_row(view: BigView, kind: String, name: String) -> Dictionary:
	for row: Dictionary in plant_rows(view, kind):
		if String(row["name"]) == name:
			return row
	return {}

## The panel's column figures the big view does not say, as `column: figure`. The panel may never say
## something its big view leaves out.
static func unwritten(model: Dictionary, view: BigView) -> Array[String]:
	var said := "\n".join(PackedStringArray(lines(view))).to_lower()
	var out: Array[String] = []
	for column: Dictionary in model.get("columns", []):
		var figure := String(column.get("figure", "")).strip_edges()
		# What is left standing is drawn, on the chart's own line.
		if String(column.get("id", "")) == "stand" and view.section(J.S_CHART) != null:
			continue
		if figure != "" and not said.contains(figure.to_lower()):
			out.append("%s: %s" % [column.get("id", ""), figure])
	return out

# ---- run by ----------------------------------------------------------------------

## The big view's `Run by` control, `null` where the job offers none.
static func run_by(view: BigView) -> LookStyle.LookStepper:
	for kind: String in [J.S_CREW, J.S_RUN_BY]:
		var section := view.section(kind)
		var row := null if section == null else section.find_child("RunBy", true, false) as CanvasItem
		if row != null and row.visible:
			return row.get_child(1) as LookStyle.LookStepper
	return null

## Who `Run by` names, `""` with no control.
static func run_by_value(view: BigView) -> String:
	var control := run_by(view)
	return "" if control == null else control.value_label.text

## Step `Run by` as the player would; `false` where it is missing or cannot step.
static func press_run_by(view: BigView) -> bool:
	var control := run_by(view)
	if control == null or control.raise_button.disabled:
		return false
	control.raise_button.pressed.emit()
	return true

# ---- a press, on the big view's own control --------------------------------------

## Press the big view's control for `action`, as the player would: the floor chart or its words, the Max
## stepper, else the word or button carrying the action. `false` where no live control offers it.
static func press_action(view: BigView, action: Dictionary) -> bool:
	var op := String(action.get(J.OP, ""))
	if op == J.OP_MAX:
		var stepper := max_stepper(view)
		if stepper == null:
			return false
		var arrow: Button = stepper.raise_button if int(action["direction"]) > 0 else stepper.lower_button
		if arrow.disabled:
			return false
		arrow.pressed.emit()
		return true
	var button := _carrying(view, action)
	if button != null:
		button.pressed.emit()
		return true
	if op == J.OP_FLOOR:
		var drawn := chart(view)
		if drawn == null or drawn.mouse_filter == Control.MOUSE_FILTER_IGNORE:
			return false
		drawn.floor_changed.emit(float(action["value"]), bool(action["committed"]))
		return true
	return false

static func _carrying(node: Node, action: Dictionary) -> Button:
	if node is CanvasItem and not (node as CanvasItem).visible:
		return null
	if node is Button and not (node as Button).disabled:
		for meta: StringName in [LookStyle.CHOICE_META, BigView.ACTION_META]:
			var held: Variant = node.get_meta(meta) if node.has_meta(meta) else null
			if held is Dictionary and held == action:
				return node as Button
	for child in node.get_children():
		var found := _carrying(child, action)
		if found != null:
			return found
	return null
