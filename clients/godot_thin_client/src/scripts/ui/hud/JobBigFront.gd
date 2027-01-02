class_name JobBigFront
extends RefCounted

## **What page one of a source's big view says, and what is left for the later pages.** Composed from the
## parts the small panel shows and the sections the job's model wrote, so no figure is worked out twice.
## A model: a Dictionary out, no nodes and no px. `BigFront` draws it; `BigView` draws `grid` after it.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
## The sections page one says whole, so the later pages do not.
const ON_PAGE_ONE: Array[String] = [J.S_CHART, J.S_CREW, J.S_KIT, J.S_LEFT, J.S_PAINTING, J.S_NOTES,
	J.S_RUN_BY]


static func front(model: Dictionary, gathered: Dictionary, type: String) -> Dictionary:
	var facts: Dictionary = gathered["facts"]
	var sections := _by_kind(model)
	var crew := _part(model, JobParts.CREW)
	var section_crew: Dictionary = sections.get(J.S_CREW, {})
	var out := {"crew": crew, "good": _part(model, JobParts.YIELD), "crew_section": section_crew,
		"most": section_crew.get("stepper", {}), "priority": section_crew.get("priority", []),
		"priority_word": String(section_crew.get("priority_word", "")),
		"crew_title": String(section_crew.get("title", J.HANDS)),
		# One pair a line: `3 harvesting`, then `3 building`.
		"crew_words": "\n".join(String(section_crew.get("words", "")).split(J.ABOUT_JOIN_DOT, false)),
		"kit": _kit(sections.get(J.S_KIT, {})), "chart": sections.get(J.S_CHART, {}),
		"right": [], "below": [], "settles": "", "reason": gathered.get("reason", {}),
		"reason_room": bool(gathered.get("reason_room", false))}
	# A split that only repeats the figure over it is not said.
	var row: Dictionary = (gathered.get("strip", {}) as Dictionary).get(WorkStrip.M_ROW, {})
	var workers := int(row.get("workers", 0))
	var builders := int(row.get(WorkStrip.ROW_BUILDERS_KEY, 0))
	if String(section_crew.get("words", "")) == String(gathered.get("crew_words", "")) \
			and (workers <= 0 or builders <= 0) and str(workers + builders) == String(section_crew.get("figure", "")):
		out["crew_words"] = ""
	# A shortage of gear is said once, by the kit.
	var gear_said := not (out["kit"] as Dictionary).is_empty() and String(out["kit"]["short"]) != ""
	if gear_said and crew.has("side_plain"):
		out["crew"] = crew.merged({"side": crew["side_plain"], "link": false}, true)
		crew = out["crew"]
	# The kit's own line would say the reason a second time.
	if String((out["reason"] as Dictionary).get("control", "")) == JobReason.KIT \
			and not (out["kit"] as Dictionary).is_empty():
		out["kit"] = (out["kit"] as Dictionary).merged({"short": ""}, true)
	var lines: Array = []
	for line: Dictionary in (sections.get(J.S_NOTES, {}) as Dictionary).get("lines", []):
		if gear_said and (bool(line.get("gear", false)) or String(line["text"]) == String(out["kit"]["short"])):
			continue
		if String(out["settles"]) == "" and line.has("settles"):
			out["settles"] = line["settles"]
		elif String(line["text"]) != "" or not (line.get("link", {}) as Dictionary).is_empty():
			lines.append(line)
	# A new farm takes no start without a crop, so its crops are picked on page one.
	var crop: Dictionary = sections.get(J.S_CROP, {})
	var picked: bool = type == JobParts.TYPE_PATCH and JobModelGather.is_new_farm(facts)
	var left: Dictionary = sections.get(J.S_LEFT, {})
	for data: Dictionary in ([crop] if picked else []) + [left]:
		if not data.is_empty():
			(out["right"] as Array).append(data)
	var losses := _drift_lines(gathered, type, lines)
	var go := _part(model, JobParts.GO)
	_one_tending_line(gathered, lines)
	out["blocking"] = _blocking(go, lines)
	# What starting takes from other work is said beside the button that starts it.
	if (out["blocking"] as Dictionary).is_empty() and not go.is_empty() and bool(go.get("enabled", true)):
		out["blocking"] = _takes(gathered, lines)
	if bool(crew.get("danger", false)) and String(crew.get("warn", "")) != "":
		losses.append(String(crew["warn"]))
		# Page one says it only where the foot has nothing to say.
		if not go.is_empty() or not (out["blocking"] as Dictionary).is_empty():
			out["crew"] = crew.merged({"warn": "", "danger": false}, true)
	var grid: Array = []
	for data: Dictionary in model.get("sections", []):
		var kind := String(data[J.KIND])
		if ON_PAGE_ONE.has(kind) or (kind == J.S_CROP and picked):
			continue
		var copy := data.duplicate()
		# A wild source has no ladder here: what can be built on it is on the buildings panel.
		if kind == J.S_IMPROVE and bool(data.get("wild", false)):
			continue
		if kind == J.S_IMPROVE:
			copy["rows"] = _warned(_pictured(data["rows"], facts, type), losses)
		elif kind == J.S_TURNS:
			copy = _new_to_the_reader(copy, out["good"])
			if copy.is_empty():
				# That these are not this turn's goods is still said, under them.
				if String(data["title"]) == J.ONCE_RUNNING and String(out["settles"]) == "":
					out["settles"] = J.ONCE_RUNNING.to_lower()
				continue
		# The band pick comes first on the left, then the ladder and what is known of the source under it;
		# the rest stands beside them.
		copy[J.SIDE] = 0 if kind == J.S_WHO or kind == J.S_IMPROVE or kind == J.S_FACTS else 1
		if kind == J.S_WHO:
			grid.push_front(copy)
		else:
			grid.append(copy)
	grid = _without_repeats(grid)
	# With no curve to draw, the herd's own figures stand where it would.
	var chart: Dictionary = out["chart"]
	if type == JobParts.TYPE_HERD and not chart.is_empty() \
			and not bool((chart["model"] as Dictionary).get("known", true)):
		for id: String in [J.ABOUT_COLUMN_ID % "herd", J.ABOUT_COLUMN_ID % JobModelHunt.PANEL_FEED]:
			for data: Dictionary in grid.duplicate():
				if String(data.get(J.ID, "")) == id:
					(out["below"] as Array).append(data)
					grid.erase(data)
	if not lines.is_empty():
		# Under the ladder, which leaves its column the room.
		grid.append({J.KIND: J.S_NOTES, J.SIDE: 0, "lines": lines})
	out["grid"] = grid
	out["quiet"] = _quiet(model, facts, type)
	return out


## `grid` less a figure of its own that a row of the facts already says.
static func _without_repeats(grid: Array) -> Array:
	var said := {}
	for data: Dictionary in grid:
		if String(data[J.KIND]) == J.S_FACTS:
			for row: Dictionary in data["rows"]:
				said[String(row["name"]).to_lower()] = true
	return grid.filter(func(data: Dictionary) -> bool:
		return String(data[J.KIND]) != J.S_COLUMN or not said.has(String(data.get("title", "")).to_lower()))


static func _by_kind(model: Dictionary) -> Dictionary:
	var out := {}
	for data: Dictionary in model.get("sections", []):
		out[String(data[J.KIND])] = data
	return out


static func _part(model: Dictionary, id: String) -> Dictionary:
	for part: Dictionary in model.get("parts", []):
		if String(part["id"]) == id:
			return part
	return {}


## The kit in hand, and the kits either side of it that may be taken. `{}` where the job offers none.
static func _kit(section: Dictionary) -> Dictionary:
	var rows: Array = section.get("rows", [])
	var chosen: Dictionary = {}
	var open: Array = []
	var why := PackedStringArray()
	for row: Dictionary in rows:
		if bool(row["chosen"]):
			chosen = row
		if bool(row["enabled"]) or bool(row["chosen"]):
			open.append(row)
		elif String(row["tooltip"]) != "":
			why.append("%s: %s" % [row["name"], row["tooltip"]])
	var short := String(section.get("short", ""))
	if chosen.is_empty():
		return {} if short == "" else {"name": "", "lead": "", "short": short, "tooltip": "",
			"short_action": JobModel.action(J.OP_BENCH),
			"previous": {}, "next": {}, "blocked": bool(section.get("blocked", false))}
	var tips := PackedStringArray()
	if String(chosen["tooltip"]) != "":
		tips.append(String(chosen["tooltip"]))
	var least := -1
	var held := 0
	var crew := 0
	for item: Dictionary in chosen["items"]:
		tips.append(String(item["text"]))
		if int(item["held"]) < int(item["crew"]) and (least < 0 or int(item["held"]) < least):
			least = int(item["held"])
			held = int(item["held"])
			crew = int(item["crew"])
	tips.append_array(why)
	var previous := {}
	var next := {}
	if open.size() > 1 and bool(chosen["enabled"]):
		var at := open.find(chosen)
		previous = (open[posmod(at - 1, open.size())] as Dictionary)["action"]
		next = (open[posmod(at + 1, open.size())] as Dictionary)["action"]
	return {"blocked": bool(section.get("blocked", false)), "name": chosen["name"], "lead": chosen["lead"],
		"widest": rows.map(func(row: Dictionary) -> String: return String(row["name"])),
		"short": HudFormVocab.KIT_READY % [held, crew] if short == "" and least >= 0 else short,
		"short_action": JobModel.action(J.OP_BENCH) if short != "" else {},
		"tooltip": "\n".join(tips), "previous": previous, "next": next}


## The one line saying what is wrong or in the way, taken off `lines`: the button's own reason, else the
## most serious note.
static func _blocking(go: Dictionary, lines: Array) -> Dictionary:
	if not go.is_empty() and not bool(go.get("enabled", true)) and String(go.get("reason", "")) != "":
		return {}
	for index in lines.size():
		var line: Dictionary = lines[index]
		if line.get("tone", LookStyle.Tone.QUIET) == LookStyle.Tone.DANGER \
				and (line.get("link", {}) as Dictionary).is_empty():
			lines.remove_at(index)
			return line
	return {}


## A herd's countdown to losing animals, taken off `lines`: it stands under the rung it is about.
static func _drift_lines(gathered: Dictionary, type: String, lines: Array) -> Array:
	var out: Array = []
	if type != JobParts.TYPE_HERD:
		return out
	var keepers := int((gathered["facts"]["herd"] as Dictionary).get("herders_needed", 0))
	for care: String in gathered.get("care", []):
		if keepers > 0 and care == HudLandPanelVocab.NEEDS_KEEPERS % keepers:
			continue
		for index in range(lines.size() - 1, -1, -1):
			if String(lines[index]["text"]).begins_with(care.trim_suffix(".")):
				out.append(String(lines[index]["text"]))
				lines.remove_at(index)
	return out


## `rows` with `losses` written under the rung now held.
static func _warned(rows: Array, losses: Array) -> Array:
	return rows.map(func(row: Dictionary) -> Dictionary:
		if not bool(row.get("current", false)) or losses.is_empty():
			return row
		var asides: Array = (row.get("asides", []) as Array).duplicate()
		for words: String in losses:
			asides.append({"text": words, "warn": true})
		return row.merged({"asides": asides}, true))


## A short crew and what tending needs are one line: `Tending needs 2 hands, 1 there now` where fewer
## are there than it needs, else the line that says what it needs.
static func _one_tending_line(gathered: Dictionary, lines: Array) -> void:
	var row: Dictionary = (gathered.get("strip", {}) as Dictionary).get(WorkStrip.M_ROW, {})
	var need := int((row.get("tending", {}) as Dictionary).get(J.TENDING_NEEDED, 0))
	if need <= 0:
		return
	var needed := HudWorkVocab.tending_workers(need)
	var short := JobNotes.line(HudWorkVocab.TENDING_SHORT_FORMAT % needed)
	var now := JobNotes.line(HudWorkVocab.TENDING_NOW_FORMAT % needed)
	if not lines.any(func(line: Dictionary) -> bool: return String(line["text"]).split("\n").has(short)):
		return
	var there := int(row.get("workers", 0))
	var said := short
	if there > 0 and there < need:
		said = J.TENDING_THERE % [JobNotes.line(needed), there]
	for index in range(lines.size() - 1, -1, -1):
		var kept := PackedStringArray()
		for part: String in String(lines[index]["text"]).split("\n"):
			if part != now:
				kept.append(said if part == short else part)
		if kept.is_empty():
			lines.remove_at(index)
		else:
			lines[index] = (lines[index] as Dictionary).merged({"text": "\n".join(kept)}, true)


## Whose hands starting would take, taken off `lines`.
static func _takes(gathered: Dictionary, lines: Array) -> Dictionary:
	var preview: Dictionary = gathered.get("preview", {})
	if preview.is_empty() or bool(preview.get("warn", false)):
		return {}
	var words := JobNotes.line(String(preview["text"]))
	for index in lines.size():
		if String(lines[index]["text"]) == words:
			return lines.pop_at(index)
	return {}


## The next turns less what page one already says: only a good it does not show, and no section with
## nothing left to draw.
static func _new_to_the_reader(turns: Dictionary, good: Dictionary) -> Dictionary:
	if good.is_empty():
		return turns
	var rest: Array = good.get("rest", [])
	turns["words"] = "" if rest.is_empty() else "%s %s" % [JobModel.goods_words(rest), J.A_TURN]
	if String(turns["words"]) == "" and (turns["values"] as Array).is_empty():
		return {}
	return turns


## The rungs with the picture each is drawn as.
static func _pictured(rows: Array, facts: Dictionary, type: String) -> Array:
	var source := _source_art(facts, type)
	return rows.map(func(row: Dictionary) -> Dictionary:
		var species := "" if type != JobParts.TYPE_HERD else _species(facts)
		var art := JobParts.rung_art(row, species)
		# In the ladder a tamed herd is its herder, not the same animal as the wild one beside it.
		if species != "" and art == HudObjectVocab.animal(species):
			art = HudObjectVocab.PERSON_HERD
		return row.merged({"art": art if art != "" else source}))


static func _source_art(facts: Dictionary, type: String) -> String:
	match type:
		JobParts.TYPE_HERD:
			return HudObjectVocab.animal(_species(facts))
		JobParts.TYPE_DEPOSIT:
			return HudObjectVocab.deposit(String(facts["material"]))
	for entry: Dictionary in facts.get("basket", []):
		if String(entry.get("species", "")) != "":
			return HudObjectVocab.plant(String(entry["species"]))
	return HudObjectVocab.plant("")


static func _species(facts: Dictionary) -> String:
	var herd: Dictionary = facts["herd"]
	return String(herd.get("species", herd.get("label", "")))


## One quiet line: the band, what stands there, and what is dangerous or in the way.
static func _quiet(model: Dictionary, facts: Dictionary, type: String) -> Array:
	var out: Array = (model.get("quiet", []) as Array).duplicate()
	var stock := _stock(facts, type)
	if stock != "":
		out.insert(mini(1, out.size()), {"text": stock})
	return out


static func _stock(facts: Dictionary, type: String) -> String:
	match type:
		JobParts.TYPE_HERD:
			var herd: Dictionary = facts["herd"]
			var head := LandPanelController.herd_head_count(herd)
			var ceiling := SourceForecast.animal_count(float(herd.get("carrying_capacity", 0.0)),
				float(herd.get("body_mass", 0.0)))
			if head <= 0 or ceiling <= 0:
				return ""
			return J.STOCK_HERE % [HudArmyVocab.grouped(head), HudArmyVocab.grouped(ceiling)]
		JobParts.TYPE_PATCH:
			var tile: Dictionary = facts["take_tile"]
			var patch := HudComposeVocab.FORAGE_FORECAST_PREFIX
			var capacity := float(tile.get(patch + SourceForecast.FORECAST_CAPACITY_KEY, 0.0))
			if capacity <= 0.0:
				return ""
			return J.STOCK_STANDING % [JobModel.number(float(tile.get(
				patch + SourceForecast.FORECAST_BIOMASS_KEY, 0.0))), JobModel.number(capacity)]
	var deposit: Dictionary = facts["deposit"]
	var most := HudDepositVocab.capacity_of(deposit)
	if most <= 0.0 or not bool(facts.get("offers_floor", false)):
		return ""
	return J.STOCK_HERE % [JobModel.number(HudDepositVocab.stock_of(deposit)), JobModel.number(most)]
