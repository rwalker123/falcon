extends RefCounted

## Readers over the RENDERED herd job (its big view), the job's twin of `readouts.gd`. Only what is
## on screen counts: the view pools its nodes, so a hidden one can hold an old line.

const J := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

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
