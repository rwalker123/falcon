class_name JobPlaceFront
extends RefCounted

## **Page one of a whole order's, a store's and a road's big view**, in `JobBigFront`'s shape: the people
## and the thing as pictures on the left, what stands beside them on the right, and in `grid` what is left
## for the later pages. A model: a Dictionary out, no nodes and no px.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
const HANDS := "hands"


static func front(model: Dictionary, gathered: Dictionary, type: String) -> Dictionary:
	match type:
		JobParts.TYPE_KIND:
			return _kind(model, gathered)
		JobParts.TYPE_ROAD:
			return _road(model, gathered)
	var facts: Dictionary = gathered["facts"]
	return _store(model, gathered) if bool(facts.get("standing", false)) else _first_build(model, gathered)


# ---- a whole order ----------------------------------------------------------------

static func _kind(model: Dictionary, gathered: Dictionary) -> Dictionary:
	var facts: Dictionary = gathered["facts"]
	var kind_id := String(facts["kind"])
	var out := _blank(model)
	var arts: Array = HudObjectVocab.GATHER_CREW
	if kind_id == V.MATERIAL_WOOD:
		arts = HudObjectVocab.WOOD_CREW
	elif kind_id == V.MATERIAL_STONE:
		arts = HudObjectVocab.STONE_CREW
	out["crew"] = _crew(JobModelKind.hands(gathered), arts, J.AT_WORK)
	var take := float((facts["order"] as Dictionary).get("take", 0.0))
	var state := JobModelKind.state(facts)
	var good := {"art": HudObjectVocab.goods(kind_id),
		"figure": J.TAKE_FIGURE % SourceForecast.format_magnitude(take) if take > 0.0 else "0",
		"side": "%s %s" % [JobModel.account_word(kind_id), J.A_TURN], "grey": take <= 0.0, "tooltip": ""}
	if not state.is_empty():
		good["note"] = state["text"]
		good["note_tone"] = LookStyle.Tone.DANGER if bool(state["warn"]) else LookStyle.Tone.INK
		good["tooltip"] = state["tip"]
	out["good"] = good
	var current := String((facts["order"] as Dictionary).get("priority", HudOrdersVocab.PRIORITY_NORMAL))
	out["priority"] = JobModel.priority_choices(current)
	out["priority_word"] = String(HudWorkVocab.WORK_PRIORITY_FACES.get(current, ""))
	var sections := _by_kind(model)
	for kind: String in [J.S_KEEP, J.S_RUN_BY]:
		if sections.has(kind):
			(out["right"] as Array).append(sections[kind])
	for kind: String in [J.S_PLACES, J.S_EATS, J.S_NOTES]:
		var data: Dictionary = sections.get(kind, {})
		if not data.is_empty() and not (kind == J.S_NOTES and (data["lines"] as Array).is_empty()):
			(out["grid"] as Array).append(data.merged({J.SIDE: 0 if kind == J.S_PLACES else 1}, true))
	return out


# ---- a store that stands ------------------------------------------------------------

static func _store(model: Dictionary, gathered: Dictionary) -> Dictionary:
	var facts: Dictionary = gathered["facts"]
	var out := _blank(model)
	out["good_first"] = true
	var branch := String(facts["branch"])
	var improvement: Dictionary = facts.get("improvement", {})
	var rung := HudStorageVocab.pictured_rung(improvement, gathered.get("ladder", []))
	var rungs: Array = HudObjectVocab.RUNG_IDS.get(branch, [""])
	var holds := _column(model, "holds")
	out["good"] = {"art": HudObjectVocab.rung(branch, rung if rungs.has(rung) else String(rungs[0])),
		"figure": String(holds.get("figure", "")), "side": String(holds.get("side", "")),
		"bar": holds.get("bar", {}), "grey": false, "faded": HudStorageVocab.raising_rung(improvement, gathered.get("ladder", [])) != "",
		"tooltip": String(holds.get("tooltip", ""))}
	var workers := int(facts["workers"])
	var wants := int(facts["wants"])
	var split := HudStorageVocab.hands_split(improvement, int(facts["keeping"]))
	out["crew"] = _crew(workers, HudObjectVocab.STORE_CREW, J.AT_WORK)
	if not split.is_empty():
		out["crew"]["figure"] = split["figure"]
		out["crew"]["side"] = split["side"]
	if int(split.get("building", workers)) < wants:
		out["crew"]["warn"] = J.IT_NEEDS % wants
	var sections := _by_kind(model)
	# Who keeps it is something the player sets, so it stands on page one over the painting.
	if sections.has(J.S_WHO):
		(out["right"] as Array).append(sections[J.S_WHO])
	var goods: Dictionary = sections.get(J.S_GOODS, {})
	if not goods.is_empty():
		goods = _goods_said(goods, out, bool(facts["goods_store"]))
	if not goods.is_empty():
		(out["grid"] as Array).append(goods)
	if sections.has(J.S_PAINTING):
		(out["right"] as Array).append(sections[J.S_PAINTING])
	_add_ladder(out["grid"], sections, 0)
	if sections.has(J.S_NOTES):
		(out["grid"] as Array).append((sections[J.S_NOTES] as Dictionary).merged({J.SIDE: 1}, true))
	# Who keeps it where there is no choice to list.
	for data: Dictionary in model.get("sections", []):
		var id := String(data.get(J.ID, ""))
		if id == J.ABOUT_COLUMN_ID % "who" or id == J.ABOUT_COLUMN_ID % "keeper":
			(out["grid"] as Array).append(data.merged({J.SIDE: 1}, true))
	return out


## The goods' rows less the amounts page one says, their pictures put there. `{}` where the rows would
## then say nothing and set nothing.
static func _goods_said(goods: Dictionary, out: Dictionary, many: bool) -> Dictionary:
	var held: Array = []
	var rows: Array = []
	var sets := false
	for row: Dictionary in goods["rows"]:
		sets = sets or String(row["control"]) != ""
		# A food store's one good is the figure under its picture.
		if many and int(row["held"]) > 0:
			held.append({"art": HudObjectVocab.goods(String(row["good"])), "count": HudArmyVocab.grouped(
				int(row["held"])), "name": row["name"]})
		rows.append(row if many and int(row["held"]) <= 0 else row.merged({"count": ""}, true))
	out["held"] = held
	if not sets and String(goods["hint"]) == "" and String(goods["sheltered"]) == "":
		return {}
	return goods.merged({"rows": rows}, true)


# ---- nothing stands yet -------------------------------------------------------------

static func _first_build(model: Dictionary, gathered: Dictionary) -> Dictionary:
	var facts: Dictionary = gathered["facts"]
	var out := _blank(model)
	var needs := _column(model, "needs")
	var art := HudObjectVocab.rung_of_verb(String(facts.get("verb", "")))
	if not needs.is_empty():
		var good := {"art": art, "figure": String(needs.get("figure", "")),
			"side": String(needs.get("side", "")), "grey": false, "tooltip": String(needs.get("tooltip", ""))}
		# A refusal is the foot's to say, beside the button it shuts.
		if JobModelStore.refusal_of(facts) == "":
			good["note"] = String(needs.get("note", ""))
			good["note_tone"] = needs.get("note_tone", LookStyle.Tone.INK)
		out["good"] = good
	var sections := _by_kind(model)
	if sections.has(J.S_WHO):
		(out["right"] as Array).append(sections[J.S_WHO])
	for data: Dictionary in model.get("sections", []):
		if String(data.get(J.ID, "")) == J.ABOUT_COLUMN_ID % "keeper":
			(out["right"] as Array).append(data)
	if sections.has(J.S_PAINTING):
		(out["right"] as Array).append(sections[J.S_PAINTING])
	var ladder: Dictionary = sections.get(J.S_IMPROVE, {})
	if not ladder.is_empty():
		var rows: Array = (ladder["rows"] as Array).filter(_is_rung)
		# The one rung `Build` raises is already pictured and priced above it, unless it asks more
		# than the one thing said there.
		if rows.any(func(row: Dictionary) -> bool:
				return String(row["verb"]) != String(facts["verb"]) or (row["asides"] as Array).size() > 1):
			(out["grid"] as Array).append(ladder.merged({"rows": rows, J.SIDE: 0}, true))
	return out


## The bare ground under a ladder is no rung: nothing to picture and nothing to press.
static func _is_rung(row: Dictionary) -> bool:
	return String(row["verb"]) != "" or JobParts.rung_art(row) != ""


## A standing store's ladder, while it has a rung besides the one pictured on page one.
static func _add_ladder(grid: Array, sections: Dictionary, side: int) -> void:
	var ladder: Dictionary = sections.get(J.S_IMPROVE, {})
	if ladder.is_empty() or bool(ladder.get("wild", false)):
		return
	var rows: Array = (ladder["rows"] as Array).filter(_is_rung)
	if rows.all(func(row: Dictionary) -> bool: return bool(row.get("current", false))):
		return
	grid.append(ladder.merged({"rows": rows, J.SIDE: side}, true))


# ---- a road -------------------------------------------------------------------------

static func _road(model: Dictionary, gathered: Dictionary) -> Dictionary:
	var out := _blank(model)
	out["good_first"] = true
	var sections := _by_kind(model)
	var ladder: Dictionary = sections.get(J.S_IMPROVE, {})
	var rows: Array = ladder.get("rows", [])
	var current: Dictionary = {}
	for row: Dictionary in rows:
		if bool(row.get("current", false)) and JobParts.rung_art(row) != "":
			current = row
	var said := PackedStringArray()
	var condition := _column(model, "condition")
	if not condition.is_empty():
		said.append(" ".join(PackedStringArray([String(condition.get("figure", "")),
			String(condition.get("side", ""))])).strip_edges())
		if String(condition.get("note", "")) != "":
			said.append(String(condition["note"]))
	if not current.is_empty():
		# The rung the road is at is its picture.
		out["good"] = {"art": JobParts.rung_art(current), "figure": "", "side": "", "grey": false,
			"tooltip": HudFormat.join_tooltip_lines([String(current.get("tooltip", "")),
				String(condition.get("tooltip", ""))] as Array[String]), "note": "\n".join(said),
			"note_tone": LookStyle.Tone.INK if condition.is_empty() else LookStyle.Tone.DANGER}
	var hands := _column(model, HANDS)
	if not hands.is_empty():
		var crew := _crew(int(hands.get("count", 0)), HudObjectVocab.ROAD_CREW, String(hands.get("side", "")))
		crew["warn"] = String(hands.get("note", ""))
		crew["danger"] = hands.get("note_tone", LookStyle.Tone.INK) == LookStyle.Tone.DANGER
		out["crew"] = crew
	if not rows.is_empty() and not bool(ladder.get("wild", false)):
		(out["right"] as Array).append(ladder.merged({"rows": rows}, true))
	if sections.has(J.S_WHO):
		(out["right"] as Array).append(sections[J.S_WHO])
	var notes := _road_notes(sections, int(hands.get("count", 0)))
	if not notes.is_empty():
		(out["grid"] as Array).append(notes)
	for data: Dictionary in model.get("sections", []):
		if String(data.get(J.ID, "")) == J.ABOUT_COLUMN_ID % "keeper":
			(out["grid"] as Array).append(data.merged({J.SIDE: 1}, true))
	if sections.has(J.S_PAINTING):
		(out["grid"] as Array).append((sections[J.S_PAINTING] as Dictionary).merged({J.SIDE: 1}, true))
	return out


## The road's notes, less the hands that keep it: page one pictures them.
static func _road_notes(sections: Dictionary, keepers: int) -> Dictionary:
	var notes: Dictionary = sections.get(J.S_NOTES, {})
	if notes.is_empty():
		return {}
	var said := J.HANDS_COUNT % keepers
	var lines: Array = (notes["lines"] as Array).filter(func(line: Dictionary) -> bool:
		var text := String(line["text"])
		return not (text.begins_with(said) and text.ends_with(J.TO_KEEP)))
	return {} if lines.is_empty() else notes.merged({"lines": lines, J.SIDE: 0}, true)


# ---- shared -------------------------------------------------------------------------

static func _blank(model: Dictionary) -> Dictionary:
	return {"crew": {}, "crew_section": {}, "crew_title": J.HANDS, "crew_words": "", "most": {}, "good": {},
		"kit": {}, "priority": [], "priority_word": "", "chart": {}, "settles": "", "right": [], "below": [],
		"held": [], "grid": [], "quiet": model.get("quiet", [])}


static func _crew(count: int, arts: Array, side: String) -> Dictionary:
	var shown := clampi(count, 1, arts.size())
	return {"arts": arts.slice(shown - 1, shown) if shown == 1 else arts.slice(0, shown), "count": shown,
		"lit": mini(count, shown), "figure": HudArmyVocab.grouped(count), "side": side, "warn": "",
		"danger": false}


static func _column(model: Dictionary, id: String) -> Dictionary:
	for column: Dictionary in model.get("columns", []):
		if String(column.get("id", "")) == id:
			return column
	return {}


static func _by_kind(model: Dictionary) -> Dictionary:
	var out := {}
	for data: Dictionary in model.get("sections", []):
		out[String(data[J.KIND])] = data
	return out
