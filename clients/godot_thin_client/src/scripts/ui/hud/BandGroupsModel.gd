class_name BandGroupsModel
extends RefCounted

## **What our own band's panel says**: one group per kind of work `WorkOverlayModel.build_kinds` lists, in
## its order, and the band's food and morale. Data only: counts as numbers beside their words, picture
## keys, and what a press does.

const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")


## `{id, count, wanted, short, figure, falling, word, art, tooltip, pinned, action}` for each of `kinds`.
static func groups(kinds: Array, pinned: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for kind: Dictionary in kinds:
		var id := String(kind[WorkOverlayModel.KIND_ID])
		var count := int(kind[WorkOverlayModel.KIND_HANDS])
		var wanted := int(kind[WorkOverlayModel.KIND_WANTED])
		var short := bool(kind[WorkOverlayModel.KIND_HAS_WANTED]) and wanted > count
		var figure := String(kind.get(WorkOverlayModel.KIND_HANDS_TEXT, ""))
		if figure == "":
			# The hands at it; that it is short is the red, and how short is said by the list.
			figure = HudArmyVocab.grouped(count)
		var jobs: Array = kind.get(WorkOverlayModel.KIND_JOBS, [])
		var idle := id == HudWorkTrailsVocab.KIND_IDLE
		# Nobody idle is not drawn.
		if idle and count <= 0:
			continue
		out.append({"id": id, "count": count, "wanted": wanted, "short": short, "figure": figure,
			"falling": bool(kind.get(WorkOverlayModel.KIND_RATE_WARN, false)),
			"word": _word(id, jobs, String(kind[WorkOverlayModel.KIND_LABEL])), "art": _art(id, jobs),
			"tooltip": String(kind[WorkOverlayModel.KIND_TOOLTIP]), "pinned": id == pinned,
			"action": {V.ACTION: V.ACT_KIND, "kind": id}, "last": idle})
	# The idle stand last, on every page.
	var at_end := out.filter(func(group: Dictionary) -> bool: return group["last"])
	var rest := out.filter(func(group: Dictionary) -> bool: return not group["last"])
	rest.append_array(at_end)
	return rest


## The one job every food row does, `""` where they differ.
static func _food_job(jobs: Array) -> String:
	return String(jobs[0]) if jobs.size() == 1 else ""


static func _word(id: String, jobs: Array, label: String) -> String:
	if id == HudWorkTrailsVocab.KIND_FOOD:
		return String(V.FOOD_JOB_WORDS.get(_food_job(jobs), V.FOOD_WORD))
	return String(V.CREW_WORDS.get(id, label.to_lower()))


static func _art(id: String, jobs: Array) -> String:
	if id == HudWorkTrailsVocab.KIND_FOOD:
		return HudObjectVocab.PERSON_HUNT if _food_job(jobs) == SourceForecast.LABOR_KIND_HUNT \
			else HudObjectVocab.PERSON_GATHER
	return String(HudObjectVocab.KIND_PERSONS.get(id, HudObjectVocab.PERSON_GATHER))


## The band's stores of food in turns, and its morale: numbers, their words and whether either is danger.
static func stats(unit: Dictionary) -> Dictionary:
	var turns := float(unit.get("turns_of_food", BandFoodStatus.UNLIMITED_TURNS))
	var morale := float(unit.get("morale", 1.0))
	var delta := float(unit.get("morale_delta", 0.0))
	var trend := ""
	if absf(delta) > DetailFormat.MORALE_TREND_EPSILON:
		trend = V.RISING if delta > 0.0 else V.FALLING
	return {
		"food": {"turns": turns, "critical": BandFoodStatus.is_critical(turns),
			"words": DetailFormat.food_turns_text(turns) if BandFoodStatus.is_limited(turns) else V.FOOD_PLENTY},
		"morale": {"value": morale, "critical": morale < BandFoodStatus.critical_morale(), "trend": trend,
			"words": V.PERCENT % roundi(morale * 100.0)},
	}
