class_name RungStops
extends RefCounted

## **The Build rule, read off the ladder**: a rung that costs upkeep is built; once it stands, what comes
## above it improves it. A job's ladder rows become one card, on the stop the player has stepped to; the
## stops are the rungs above what stands that an order can name. Data in, a Dictionary out.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")


## Whether the rung `row` stands on costs upkeep to hold, off the catalog. A rung the catalog prices no
## upkeep for either way is answered by its verb: the first rung ordered is the first one kept.
static func is_upkept(catalog: Array, row: Dictionary) -> bool:
	var rung := String(row.get("rung", ""))
	for entry: Dictionary in catalog:
		if HudDepositVocab.catalog_rung_key(entry) == rung and entry.has(HudDepositVocab.RUNG_CATALOG_UPKEEP):
			return HudDepositVocab.catalog_upkeep(entry) > 0.0
	return String(row.get("verb", "")) != ""


## A thing of ours: what stands here is upkept, or something is being raised. Else the source is wild.
static func is_thing(rows: Array, catalog: Array) -> bool:
	for row: Dictionary in rows:
		if bool(row.get("building", false)):
			return true
		if bool(row.get("current", false)) and is_upkept(catalog, row):
			return true
	return false


static func key_of(row: Dictionary) -> String:
	var verb := String(row.get("verb", ""))
	return verb if verb != "" else String(row.get("op", ""))


static func stops(rows: Array) -> Array:
	var out: Array = []
	for row: Dictionary in rows:
		var state := String(row.get("state", ""))
		var stands := bool(row.get("current", false)) or String(row.get("cost", "")) == J.DONE_WORD \
			or state == RungLadder.STATE_BANKED or state == RungLadder.STATE_STANDING
		if not stands and key_of(row) != "":
			out.append(row)
	return out


## The card on the stop `picked` (a key), else the first; `{}` with no stop. `thing` is `is_thing`.
static func card(rows: Array, picked: String, thing: bool) -> Dictionary:
	var open := stops(rows)
	if open.is_empty():
		return {}
	var at := 0
	for index in open.size():
		if key_of(open[index]) == picked:
			at = index
	var row: Dictionary = open[at]
	var step := func(direction: int) -> Dictionary:
		if open.size() < 2:
			return {}
		return JobModel.action(J.OP_RUNG, {"key": key_of(open[posmod(at + direction, open.size())])})
	var building := bool(row.get("building", false))
	var enabled := String(row.get("word", "")) != ""
	var go := J.IMPROVE_GO if thing else J.BUILD
	var press := {"word": go, "enabled": enabled,
		"action": JobModel.row_action(row) if enabled else {},
		"reason": "" if enabled else String(row.get("gate", "") if String(row.get("gate", "")) != "" \
			else row.get("cost", ""))}
	if building:
		# What was ordered is not undone by the same press again: stopping it is a word of its own.
		press = {"word": go, "enabled": false, "action": {}, "reason": J.ORDERED_BUILT,
			"stop": {"word": J.STOP_BUILDING, "action": JobModel.row_action(row),
				"tooltip": String(row.get("tooltip", ""))}}
	return {"label": J.IMPROVE_TO if thing else J.BUILD_TO, "value": String(row["name"]),
		"widest": open.map(func(stop: Dictionary) -> String: return String(stop["name"])),
		"prev": step.call(-1), "next": step.call(1), "key": key_of(row), "row": row, "press": press,
		"art": JobParts.rung_art(row), "also": waiting(rows, "cost"), "also_tip": waiting(rows, "tooltip")}


## What is rising on its own, said beside the stops: a rung nobody orders is no stop.
static func waiting(rows: Array, field: String) -> String:
	var said := PackedStringArray()
	for row: Dictionary in rows:
		if String(row.get("state", "")) == RungLadder.STATE_UNORDERED and not bool(row.get("current", false)):
			said.append("%s: %s" % [row["name"], row[field]])
	return "\n".join(said)


## **A job's model under the rule**: its card on `model["rung"]` and its ladder section. A wild source's
## ladder leaves the big view and its small row says `Build`; a thing's small row steps its next rung,
## until something is being raised, which it says as `Next` does.
static func shape(model: Dictionary, gathered: Dictionary, type: String, catalog: Array, picked: String,
		chosen_crop: String, subject: String) -> void:
	var section := {}
	for data: Dictionary in model.get("sections", []):
		if String(data.get(J.KIND, "")) == J.S_IMPROVE:
			section = data
	if section.is_empty():
		return
	var rows: Array = section["rows"]
	var thing := is_thing(rows, catalog)
	var farm := type == JobParts.TYPE_PATCH and JobModelGather.is_new_farm(gathered["facts"])
	# Ground that can only be farmed is farmed: the rung below it is no order there.
	if farm:
		var offsite := String(gathered["facts"]["offsite_verb"])
		rows = rows.filter(func(row: Dictionary) -> bool: return String(row["verb"]) == offsite)
		model["columns"] = (model.get("columns", []) as Array).filter(
			func(column: Dictionary) -> bool: return String(column.get("id", "")) != "improve")
	var made := card(rows, picked, thing)
	if made.is_empty():
		section["wild"] = not thing
		return
	if type == JobParts.TYPE_PATCH:
		_with_crops(made, gathered, farm, chosen_crop)
	elif type == JobParts.TYPE_HERD:
		var herd: Dictionary = gathered["facts"]["herd"]
		made["art"] = JobParts.rung_art(made["row"], String(herd.get("species", herd.get("label", ""))))
	if (made["press"] as Dictionary).has("stop"):
		var turns := JobParts.building_turns(made["row"], model)
		if turns != "":
			made["press"]["reason"] = J.ORDERED_BUILT_TURNS % turns
	var starts := _starts_too(model, gathered, type)
	if starts != "" and bool(made["press"].get("enabled", false)) and not made["press"].has("stop"):
		made["press"] = (made["press"] as Dictionary).merged({"starts": starts})
	model["rung"] = made
	# What it will bring is known of the next rung alone, so it is said at that stop only.
	if not farm and not bool(made["row"].get("next", false)):
		section["foot"] = ""
	made["foot"] = String(section.get("foot", ""))
	section["card"] = made
	section["title"] = ""
	if type == JobParts.TYPE_STORE and not bool(gathered["facts"].get("standing", false)):
		return
	var building := rows.any(func(row: Dictionary) -> bool: return bool(row.get("building", false)))
	var parts: Array = model.get("parts", [])
	var at := -1
	for index in parts.size():
		if String(parts[index]["id"]) == JobParts.NEXT:
			at = index
	if building:
		return
	if at >= 0:
		parts.remove_at(at)
	else:
		at = parts.size()
		for index in parts.size():
			if String(parts[index]["id"]) in [JobParts.FROM, JobParts.GO]:
				at = mini(at, index)
	if not thing:
		section["wild"] = true
		parts.insert(at, {JobParts.PART: JobParts.NEXT, "id": JobParts.BUILD_PART, "art": "", "label": "",
			"name": J.BUILD, "tooltip": "",
			"action": JobModel.action(J.OP_BUILD_PANEL, {"subject": subject})})
	else:
		parts.insert(at, {JobParts.PART: JobParts.RUNG, "id": JobParts.RUNG, "card": _row_card(made, farm),
			"tooltip": ""})
	# A road's order has one press in the row: its rung's, or the `Build` that opens the panel.
	if type == JobParts.TYPE_ROAD:
		for index in range(parts.size() - 1, -1, -1):
			if String(parts[index]["id"]) == JobParts.GO:
				parts.remove_at(index)


## What the order does besides building, on a source nobody works: the crew starts work there too, as the
## build line is refused without one. `""` where the order starts nothing.
static func _starts_too(model: Dictionary, gathered: Dictionary, type: String) -> String:
	var facts: Dictionary = gathered["facts"]
	if bool(facts.get("is_working", true)):
		return ""
	var does := ""
	match type:
		JobParts.TYPE_HERD:
			does = JobParts.herd_verb(gathered)
		JobParts.TYPE_PATCH:
			does = J.DOES_GATHER
		JobParts.TYPE_DEPOSIT:
			does = J.DOES_CUT if String(facts["material"]) == HudLandPanelVocab.MATERIAL_WOOD else J.DOES_DIG
		_:
			return ""
	var count := 0
	for column: Dictionary in model.get("columns", []):
		if String(column.get("id", "")) == "hands":
			count = int(column.get("count", 0))
	if count <= 0:
		return ""
	return J.STARTS_TOO_ONE % does if count == 1 \
		else J.STARTS_TOO % [count, J.DOES_PLURAL.get(does, does.trim_suffix("s"))]


## The small row shows no crops, so a stop still asking for one keeps a live press that opens them.
static func _row_card(made: Dictionary, farm: bool) -> Dictionary:
	var press: Dictionary = made["press"]
	if String(press.get("reason", "")) != J.NO_CROP_YET:
		return made
	return made.merged({"press": {"word": press["word"], "enabled": true, "reason": "",
		"action": JobModel.action(J.OP_BIG, {"section": J.SECTION_CROP}) if farm
			else JobModel.row_action(made["row"])}}, true)


## A stop that commits a plant: which, and the press that names it. Nothing named yet shuts the press.
static func _with_crops(made: Dictionary, gathered: Dictionary, farm: bool, chosen: String) -> void:
	var verb := String(made["row"].get("verb", ""))
	var press: Dictionary = made["press"]
	var crops: Array = []
	if verb != "" and not bool(made["row"].get("building", false)):
		crops = JobModelGather.crop_rows(gathered.merged({"declaring": verb}, true), false)
	if crops.is_empty():
		return
	var picked := chosen
	if picked == J.NO_CROP_CHOSEN:
		# What the patch is already committed to stands chosen.
		for row: Dictionary in crops:
			if bool(row.get("chosen", false)):
				picked = String(row["species"])
	var named := crops.any(func(row: Dictionary) -> bool:
		return String(row["species"]) == picked and bool(row["enabled"]))
	made["crops"] = crops
	made["crop"] = picked if named else J.NO_CROP_CHOSEN
	if not bool(press["enabled"]) and not farm:
		return
	press["enabled"] = named
	press["reason"] = "" if named else J.NO_CROP_YET
	press["action"] = JobModel.action(J.OP_FARM if farm else J.OP_CROP_DECLARE,
		{"verb": verb, "species": picked}) if named else {}
