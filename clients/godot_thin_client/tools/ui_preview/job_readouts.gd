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
	if node is CanvasItem and not (node as CanvasItem).visible and not PAGED_NODES.has(String(node.name)):
		return
	var text := ""
	if hovers:
		text = (node as Control).tooltip_text if node is Control else ""
	elif node is Label:
		text = (node as Label).text
		# Page one writes the crew's split a pair to a line.
		if node.name == SPLIT_NODE:
			text = text.replace("\n", J.ABOUT_JOIN_DOT)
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
	var crew := section.find_child("Crew", true, false)
	var figure := null if crew == null else crew.find_child("Figure", true, false)
	if figure == null:
		return NO_HANDS
	var text := (figure.get_child(0) as Label).text
	return int(text) if text.is_valid_int() else NO_HANDS

## The crew section less what is set beside the crew: what stands written of the people themselves.
static func crew_text(view: BigView) -> String:
	var section := view.section(J.S_CREW)
	if section == null:
		return ""
	var left := section.find_child("Left", false, false)
	var results := section.find_child("Results", true, false)
	if left == null or results == null:
		return " ".join(PackedStringArray(Array(lines(section))))
	var settings := left.find_child("Settings", false, false)
	var set_lines: Array = [] if settings == null else lines(settings)
	var out: Array = Array(lines(left)).filter(func(line: String) -> bool: return not set_lines.has(line))
	out.append_array(Array(lines(results)))
	return " ".join(PackedStringArray(out))

## `value` or `under` of the `From` beside the job's go button, `""` where the job has none.
static func from_of(model: Dictionary, key: String) -> String:
	for part: Dictionary in model.get("parts", []):
		if String(part["id"]) == JobParts.FROM:
			return String(part[key])
	return ""


## The visible button of the Improve row for `verb` (`Build` or `Cancel`), `null` where the job offers
## no press on that rung.
static func improve_button(view: BigView, verb: String) -> Button:
	var section := view.section(J.S_IMPROVE)
	if section == null:
		return _build_button(view, verb)
	var spinner := _spinner(section)
	for _stop in SPINNER_STOPS:
		var found := _verb_button(view.section(J.S_IMPROVE), verb)
		if found != null or spinner == null:
			return found
		if not spinner.raise_button().visible:
			break
		spinner.raise_button().pressed.emit()
	return null

## More stops than any ladder has: a walk round the spinner ends by here.
const SPINNER_STOPS := 12

static func _spinner(node: Node) -> RungSpinner:
	for found: Node in node.find_children("*", "VBoxContainer", true, false):
		if found is RungSpinner and (found as RungSpinner).visible:
			return found as RungSpinner
	return null

## The buildings panel this view's HUD holds.
static func panel_of(view: Node) -> BuildingsView:
	for sibling: Node in view.get_parent().get_children():
		if sibling is BuildingsView:
			return sibling as BuildingsView
	return null

## A wild source's rung: the job's `Build` opens the panel on it, whose spinner steps to `verb`; answers
## the panel's live press, `null` where there is none. A crop nobody has picked is picked as `Sim picks`,
## as the player must before the press goes live. Opens nothing where the ladder offers no such rung.
static func _build_button(view: BigView, verb: String) -> Button:
	var panel := panel_of(view)
	if not _offers(view, func(row: Dictionary) -> bool:
			return String(row.get("verb", "")) == verb and String(row.get("word", "")) != "") or not open_build(view):
		return null
	for _stop in SPINNER_STOPS:
		var card: Dictionary = panel.model().get("rung", {})
		if not card.is_empty() and String(card["row"].get("verb", "")) == verb:
			if (card["press"] as Dictionary).has("stop"):
				return panel.find_child("StopBuilding", true, false) as Button
			if String(card["press"].get("reason", "")) == J.NO_CROP_YET:
				panel.pressed.emit(JobModel.action(J.OP_CROP, {"species": RungLadder.CROP_SIM_PICKS}))
			var go := panel.find_child("Go", true, false) as Button
			return go if go != null and not go.disabled else null
		var spinner := _spinner(panel)
		if spinner == null or not spinner.raise_button().visible:
			break
		spinner.raise_button().pressed.emit()
	return null

## Whether the job's ladder has a stop `wanted` answers for; `true` with the panel already up.
static func _offers(view: BigView, wanted: Callable) -> bool:
	var panel := panel_of(view)
	if panel != null and panel.visible:
		return true
	for section: Dictionary in view.model().get("sections", []):
		if String(section.get(J.KIND, "")) == J.S_IMPROVE:
			return RungStops.stops(section["rows"]).any(wanted)
	return false

## A wild source's rung as the buildings panel says it, `""` where the panel does not offer it.
static func _build_row(view: BigView, name: String) -> String:
	if not _offers(view, func(row: Dictionary) -> bool: return String(row.get("name", "")) == name) \
			or not open_build(view):
		return ""
	var panel := panel_of(view)
	for _stop in SPINNER_STOPS:
		var spinner := _spinner(panel)
		var detail := panel.find_child("Detail", true, false)
		if spinner != null and detail != null and String(panel.model()["rung"].get("value", "")) == name:
			return " ".join(PackedStringArray(lines(detail)))
		if spinner == null or not spinner.raise_button().visible:
			break
		spinner.raise_button().pressed.emit()
	return ""

## **The ladder walked stop by stop**, on the big view's spinner or, for a wild source, the panel's:
## the drawn stop for `rung` (a catalog key), `{}` where it is no stop. `button` is the live press while
## the spinner stays on that stop, `null` where the stop is refused.
static func ladder_stop(view: BigView, rung: String) -> Dictionary:
	for stop: Dictionary in ladder_stops(view):
		if stop["rung"] == rung:
			_step_to(view, rung)
			return _drawn_stop(view)
	return {}

## Every stop as drawn, in spinner order.
static func ladder_stops(view: BigView) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen := {}
	for _stop in SPINNER_STOPS:
		var drawn := _drawn_stop(view)
		if drawn.is_empty() or seen.has(drawn["rung"]):
			break
		seen[drawn["rung"]] = true
		out.append(drawn)
		if not _step(view):
			break
	return out

static func _step_to(view: BigView, rung: String) -> void:
	for _stop in SPINNER_STOPS:
		if _drawn_stop(view).get("rung", "") == rung or not _step(view):
			return

static func _ladder_host(view: BigView) -> Node:
	var section := view.section(J.S_IMPROVE)
	if section != null and section.is_visible_in_tree():
		return section
	var panel := panel_of(view)
	return panel if panel != null and panel.visible else null

static func _step(view: BigView) -> bool:
	var host := _ladder_host(view)
	var spinner := null if host == null else _spinner(host)
	if spinner == null or not spinner.raise_button().visible:
		return false
	spinner.raise_button().pressed.emit()
	return true

static func _drawn_stop(view: BigView) -> Dictionary:
	var host := _ladder_host(view)
	if host == null:
		return {}
	if host is BuildingsView:
		var card: Dictionary = (host as BuildingsView).model().get("rung", {})
		var detail := host.find_child("Detail", true, false) as Control
		if card.is_empty() or detail == null:
			return {}
		var go := host.find_child("Go", true, false) as Button
		var why := host.find_child("Why", true, false)
		var figure := detail.find_child("Figure", true, false)
		var price := "" if figure == null else " ".join(PackedStringArray(lines(figure)))
		var refusal := "" if why == null else " ".join(PackedStringArray(lines(why)))
		return {"rung": String(card["row"].get("rung", "")), "state": String(card["row"].get("state", "")),
			"price": price, "face": refusal if refusal != "" else price, "tip": detail.tooltip_text,
			"said": lines(detail) + ([] as Array[String] if why == null else lines(why)),
			"button": null if go == null or go.disabled else go}
	var rows := host.find_child("Rows", true, false)
	if rows == null or rows.get_child_count() == 0:
		return {}
	var line := rows.get_child(0) as Control
	var cost := lines(line.get_child(3))
	var press := line.get_child(4).get_child(0) as Button
	var state := String(line.get_meta(HudWorkVocab.RUNG_TRACK_STATE_META, ""))
	var price := "" if cost.is_empty() else cost[0]
	var face := price
	if state == RungLadder.STATE_LOCKED and press.visible:
		face = press.text
	return {"rung": String(line.get_meta(HudWorkVocab.RUNG_TRACK_RUNG_META, "")), "state": state,
		"price": price, "face": face, "tip": (line.get_child(1) as Control).tooltip_text,
		"said": lines(host), "button": press if press.visible and not press.disabled else null}

## Click `species`'s crop on the buildings panel, turning its pages to reach it; `""` is `Sim picks`.
static func pick_crop(view: BigView, species: String) -> bool:
	var panel := panel_of(view)
	if panel == null or not panel.visible:
		return false
	for _page in SPINNER_STOPS:
		var cell := panel.find_child("Crop_%s" % species, true, false) as Button
		if cell != null:
			cell.pressed.emit()
			await view.get_tree().process_frame
			return true
		var pager := panel.find_child("CropPages", true, false)
		var turned := false
		for button: Button in ([] if pager == null else pager.find_children("*", "Button", true, false)):
			if button.text == LookStyle.NEXT_GLYPH and not button.disabled:
				button.pressed.emit()
				turned = true
		if not turned:
			break
		await view.get_tree().process_frame
		await view.get_tree().process_frame
	return false

## Press the small row's `Build`, as the player does; `false` where the job has none.
static func open_build(view: BigView) -> bool:
	var panel := panel_of(view)
	if panel != null and panel.visible:
		return true
	for part: Dictionary in view.model().get("parts", []):
		if String(part["id"]) == JobParts.BUILD_PART:
			view.action_requested.emit(part["action"], view)
			return true
	return false

static func _verb_button(node: Node, verb: String) -> Button:
	if node is CanvasItem and not (node as CanvasItem).visible and not PAGED_NODES.has(String(node.name)):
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
	if node is CanvasItem and not (node as CanvasItem).visible and not PAGED_NODES.has(String(node.name)):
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
	if section == null:
		return null
	for child in section.find_children("*", "HBoxContainer", true, false):
		# `Leave standing` is a stepper too; the cap's carries the `Max` action.
		if child is LookStyle.LookStepper and (child as CanvasItem).visible \
				and child.get_meta(BigView.ACTION_META, null) is Dictionary \
				and String((child.get_meta(BigView.ACTION_META) as Dictionary).get(J.OP, "")) == J.OP_MAX:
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
	var spinner: RungSpinner = null if section == null else _spinner(section)
	if section == null:
		return _build_row(view, name)
	if spinner == null:
		var rows := null if section == null else section.find_child("Rows", true, false)
		if rows == null:
			return ""
		for row in rows.get_children():
			var cells := lines(row)
			if not cells.is_empty() and cells[0] == name:
				return " ".join(cells)
		return ""
	for _stop in SPINNER_STOPS:
		var card: Dictionary = view.model().get("rung", {})
		if String(card.get("value", "")) == name:
			var rows := view.section(J.S_IMPROVE).find_child("Rows", true, false)
			return " ".join(PackedStringArray([name] + Array(lines(rows))))
		if not spinner.raise_button().visible:
			break
		spinner.raise_button().pressed.emit()
	return ""

## How many steppers stand under `node`.
static func steppers(node: Node) -> int:
	if node == null or (node is CanvasItem and not (node as CanvasItem).visible):
		return 0
	# `Leave standing` sets the floor, a number on its control; it is no crew's stepper.
	var count := 1 if node is LookStyle.LookStepper \
		and typeof(node.get_meta(BigView.ACTION_META, null)) != TYPE_FLOAT else 0
	for child in node.get_children():
		count += steppers(child)
	return count

## What the crew is called (`Hands`, `Herders`), first on its hover; `""` where the job draws no crew.
static func crew_title(view: BigView) -> String:
	var section := view.section(J.S_CREW)
	var people := null if section == null else section.find_child("People", true, false) as Control
	return "" if people == null else people.tooltip_text.get_slice("\n", 0)

## The kits as `{name, disabled, hover}`, one per kit the spinner steps or names on hover; `[]` where the
## job offers none.
static func kit_rows(view: BigView) -> Array:
	var out: Array = []
	if view.section(J.S_KIT) == null:
		return out
	for data: Dictionary in view.model().get("sections", []):
		if String(data[J.KIND]) == J.S_KIT:
			for row: Dictionary in data["rows"]:
				out.append({"name": String(row["name"]), "disabled": not bool(row["enabled"]),
					"hover": String(row["tooltip"])})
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

## The goods a turn the view states (`+0.08 food, +0.03 hide a turn`), `""` where it states none. Page
## one shows the main good with all of them on its hover, and the later section keeps only the others.
static func take_words(view: BigView) -> String:
	var good := _page_one_good(view)
	if good != "":
		return good
	var section := view.section(J.S_TURNS)
	var goods := null if section == null else section.find_child("Goods", true, false) as Label
	return "" if goods == null or not goods.visible else goods.text

static func _page_one_good(view: BigView) -> String:
	var front: Dictionary = view.model().get("front", {})
	return String((front.get("good", {}) as Dictionary).get("tooltip", ""))

## The take section's title (`Next 20 turns`, `Next turn`, `Once running`); where page one says it all,
## the next turn it states.
static func take_title(view: BigView) -> String:
	var section := view.section(J.S_TURNS)
	if section == null:
		if view.settles_words() == J.ONCE_RUNNING.to_lower():
			return J.ONCE_RUNNING
		return "" if _page_one_good(view) == "" else J.NEXT_ONE
	var all := lines(section)
	return "" if all.is_empty() else all[0]

## The figure the take states for `account` (`food`, `hide`), `""` where it states none.
static func take_amount(view: BigView, account: String) -> String:
	for part: String in take_words(view).trim_suffix(" " + J.A_TURN).split(", "):
		if part.begins_with("+") and part.ends_with(" " + account):
			return part.substr(1, part.length() - account.length() - 2)
	return ""

## The notes' lines.
static func notes(view: BigView) -> Array[String]:
	var out := _boxed(view, J.S_NOTES)
	for line: String in [view.settles_words(), view.foot_words()]:
		if line != "":
			out.append(line)
	return out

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
	var line := null if section == null else section.find_child("Short", true, false) as Control
	return Color.TRANSPARENT if line == null else line.get_theme_color("font_color")

static func limit_line(view: BigView) -> String:
	return note_containing(view, CREW_LIMIT_NEEDLE)

static func gear_short_line(view: BigView) -> String:
	return note_containing(view, GEAR_SHORT_NEEDLE)

## The ink of the note reading `text`, transparent where there is none.
static func note_ink(view: BigView, text: String) -> Color:
	if view.foot_words() == text:
		return view.foot_ink()
	var section := view.section(J.S_NOTES)
	for node in [] if section == null else section.find_children("*", "Label", true, false):
		if (node as Label).text == text:
			return (node as Label).get_theme_color("font_color")
	return Color.TRANSPARENT

## The Kit section's short line (what goes without), `""` where nothing does.
static func kit_short(view: BigView) -> String:
	var section := view.section(J.S_KIT)
	var line := null if section == null else section.find_child("Short", true, false) as Control
	return "" if line == null or not line.visible else String(line.get("text"))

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
		var what := line.get_child(1)
		var choices := what.get_child(0) as LookStyle.LookChoices
		var button := choices.get_child(0) as Button
		var action: Dictionary = button.get_meta(LookStyle.CHOICE_META, {})
		out.append({"name": button.text, "species": String(action.get("species", "")), "chosen": choices.chosen_word() == button.text,
			"enabled": not button.disabled, "hover": button.tooltip_text,
			"gives": (what.get_child(1) as Label).text, "share": (line.get_child(2) as Label).text,
			"price": (line.get_child(3) as Label).text, "button": button})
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
		# A wild source's next rung is said on the buildings panel, not in its job.
		if String(column.get("id", "")) == "improve" and (model.get("sections", []) as Array).any(
				func(section: Dictionary) -> bool: return bool(section.get("wild", false))):
			continue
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
		if section == null:
			continue
		# The section that holds the control is named for it too: the row is the one with the stepper.
		for row: Node in section.find_children("RunBy", "HBoxContainer", true, false):
			if (row as CanvasItem).visible and row.get_child_count() > 1 \
					and row.get_child(1) is LookStyle.LookStepper:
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

# ---- the take settings, one spinner ----------------------------------------------

static func _take_word(view: BigView) -> Label:
	var section := view.section(J.S_CREW)
	var take := null if section == null else section.find_child(J.TAKE_LABEL, true, false)
	return null if take == null else take.find_child("Word", true, false) as Label

## What the Take spinner's hover says of `preset`, `""` where it says nothing.
static func preset_hover(view: BigView, preset: String) -> String:
	var word := _take_word(view)
	if word == null:
		return ""
	for block: String in word.tooltip_text.split("\n\n"):
		if block.get_slice("\n", 0) == String(J.FLOOR_WORDS[preset]):
			return block.substr(block.find("\n") + 1)
	return ""

## Whether the Take spinner reads `preset`'s word.
static func preset_chosen(view: BigView, preset: String) -> bool:
	var word := _take_word(view)
	return word != null and word.text == String(J.FLOOR_WORDS[preset])

## Whether the Take spinner can be stepped to `preset`.
static func preset_open(view: BigView, preset: String) -> bool:
	if _take_word(view) == null:
		return false
	for data: Dictionary in view.model().get("sections", []):
		if String(data[J.KIND]) == J.S_CHART:
			for entry: Dictionary in data["choices"]:
				if String(entry["word"]) == String(J.FLOOR_WORDS[preset]):
					return bool(entry.get("enabled", true))
	return false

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

## The page the big view is turned to hides the others; their controls are pressed all the same.
const PAGED_NODES: Array[String] = ["Front", "Left", "Right", "Scroll"]

## Whether `control` is hidden only by the big view being turned to another page.
static func on_a_page(control: Control) -> bool:
	var node: Node = control
	while node != null:
		if node is BigView:
			return true
		if node is CanvasItem and not (node as CanvasItem).visible and not PAGED_NODES.has(String(node.name)):
			return false
		node = node.get_parent()
	return false

static func _carrying(node: Node, action: Dictionary) -> Button:
	if node is CanvasItem and not (node as CanvasItem).visible and not PAGED_NODES.has(String(node.name)):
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

## The controls `view` is drawing that belong to a page it is not turned to, or that its page cut through.
static func strays(view: BigView) -> Array[String]:
	var out: Array[String] = []
	_strays(view, view, view.get_global_rect(), -1, 1.0, out)
	return out

static func _strays(view: BigView, node: Node, clip: Rect2, page: int, alpha: float,
		out: Array[String]) -> void:
	var control := node as Control
	if control != null:
		if not control.visible:
			return
		alpha *= control.modulate.a
		if is_zero_approx(alpha):
			return
		if control.name == "Front":
			page = 0
		elif control.name == "Right" and page == 0 and view.front_pages() > 1:
			page = 1
		elif String(control.name).begins_with("Page") and control.has_meta(BigView.PAGE_META) \
				and not view.cuts_rows():
			page = view.front_pages() + int(control.get_meta(BigView.PAGE_META))
		elif control.name == "Scroll":
			page = view.front_pages()
		var leaf := control is Label or control is Button or control is TextureRect
		if leaf and page >= 0:
			var rect := control.get_global_rect()
			var seen := rect.intersection(clip)
			if seen.size.x > STRAY_SLACK and seen.size.y > STRAY_SLACK:
				var said := String(control.get("text")) if control.get("text") != null else String(control.name)
				if page != view.page() and not (view.cuts_rows() and page >= view.front_pages()):
					out.append("`%s` of page %d on page %d" % [said, page + 1, view.page() + 1])
				elif view.pages() > 1 and clip != view.get_global_rect() \
						and rect.size.y - seen.size.y > STRAY_SLACK:
					out.append("`%s` cut by page %d" % [said, page + 1])
		if control is ScrollContainer:
			clip = clip.intersection(control.get_global_rect())
	for child in node.get_children():
		_strays(view, child, clip, page, alpha, out)

const STRAY_SLACK := 2.0

## The words `view` is drawing on the page it is turned to.
static func drawn(view: BigView) -> Array[String]:
	var out: Array[String] = []
	_drawn(view.get_node("Front"), 1.0, out)
	_drawn(view.get_node("Scroll"), 1.0, out)
	return out

static func _drawn(node: Node, alpha: float, out: Array[String]) -> void:
	var control := node as Control
	if control != null:
		alpha *= control.modulate.a
		if not control.visible or is_zero_approx(alpha):
			return
		if (control is Label or control is Button) and String(control.get("text")) != "":
			out.append(String(control.get("text")))
	for child in node.get_children():
		_drawn(child, alpha, out)

const SPLIT_NODE := "Split"


## The px a big view's glass fades in above it, `0` where it ends hard at the top of its room.
static func big_head(hud: Node) -> float:
	var layout: ScreenLayoutController = hud.screen_layout()
	var pane: ColorRect = layout.glass()._panes.get(ScreenLayoutController.BIG_PANE)
	return 0.0 if pane == null else layout.rect(ScreenLayout.BIG).position.y - pane.position.y


## `""` where the big view's glass is clear at its top edge and solid from the view's own top down, or
## stands hard at the top of its room; else what is wrong.
static func big_fade_fault(hud: Node) -> String:
	var layout: ScreenLayoutController = hud.screen_layout()
	var pane: ColorRect = layout.glass()._panes.get(ScreenLayoutController.BIG_PANE)
	if pane == null or not pane.visible:
		return "no glass"
	var view := layout.rect(ScreenLayout.BIG)
	var top := layout.big_room().position.y
	var head := view.position.y - pane.position.y
	var material := pane.material as ShaderMaterial
	var stops: Vector4 = material.get_shader_parameter("y_stops")
	var alphas: Vector4 = material.get_shader_parameter("y_alphas")
	var said := "view %s pane %s room top %d stops %s alphas %s" % [view, pane.get_rect(), int(top), stops, alphas]
	if pane.position.y < top - 1.0:
		return "above its room: " + said
	if head > 0.5:
		return "" if alphas.x == 0.0 and alphas.y == 1.0 and absf(stops.y * pane.size.y - head) <= 1.0 else said
	return "" if alphas.x == 1.0 and view.position.y <= top + 1.0 else said
