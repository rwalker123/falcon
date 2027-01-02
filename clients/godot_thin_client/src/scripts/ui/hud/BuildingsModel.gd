class_name BuildingsModel
extends RefCounted

## **What the buildings panel says**, data in and a Dictionary out. `lists` is
## `LandPanelController.hex_buildings`. An entry is `{id, subject, name, art, …}`, `subject` being the job
## it opens; `gathered` and `model` are that job's, `{}` until it is the one open.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")


## `lists` as the panel's two sides, the buildings in trouble first.
static func sides(lists: Dictionary) -> Dictionary:
	var troubled: Array = []
	var well: Array = []
	for entry: Dictionary in lists.get("standing", []):
		(troubled if String(entry["warn"]) != "" else well).append(entry)
	return {J.SIDE_STANDING: troubled + well, J.SIDE_BUILD: (lists.get("choices", []) as Array).duplicate()}


static func entry_of(entries: Array, id: String) -> Dictionary:
	for entry: Dictionary in entries:
		if String(entry["id"]) == id:
			return entry
	return {}


static func panel(both: Dictionary, side: String, pick: String, gathered: Dictionary,
		model: Dictionary, ground: String) -> Dictionary:
	var entries: Array = both[side]
	var standing := side == J.SIDE_STANDING
	var count := (both[J.SIDE_STANDING] as Array).size()
	var title := String(J.SIDE_WORDS[J.SIDE_BUILD]) if not standing \
		else (J.ONE_BUILDING if count == 1 else J.N_BUILDINGS % count)
	var cells: Array = []
	for entry: Dictionary in entries:
		cells.append({"id": entry["id"], "name": entry["name"], "art": entry["art"],
			"hands": str(entry["crew"]) if standing and int(entry["crew"]) > 0 else "",
			"warn": String(entry.get("warn", "")), "danger": bool(entry.get("danger", false)),
			"dim": String(entry.get("refused", "")) != ""})
	var offered: Array = [J.SIDE_STANDING, J.SIDE_BUILD].filter(
		func(id: String) -> bool: return not (both[id] as Array).is_empty())
	var out := {"title": title, "ground": ground, "side": side, "sides": offered if offered.size() > 1 else [],
		"cells": cells, "pick": pick, "detail": {}, "go": {}}
	var entry := entry_of(entries, pick)
	if entry.is_empty():
		return out
	if String(entry.get("refused", "")) != "":
		out["detail"] = {"art": entry["art"], "name": entry["name"], "note": entry["blocker"],
			"note_danger": true, "tooltip": entry["refused"]}
		out["go"] = {"word": J.BUILD, "enabled": false, "reason": entry["refused"], "said": entry["blocker"]}
		return out
	var facts: Dictionary = gathered.get("facts", {})
	if facts.is_empty():
		return out
	if standing:
		_standing(out, entry, gathered, model)
	else:
		_build(out, entry, gathered, model)
	return out


static func _column(model: Dictionary, id: String) -> Dictionary:
	for column: Dictionary in model.get("columns", []):
		if String(column.get("id", "")) == id:
			return column
	return {}


static func _standing(out: Dictionary, entry: Dictionary, gathered: Dictionary, model: Dictionary) -> void:
	var facts: Dictionary = gathered["facts"]
	if not bool(facts.get("standing", false)):
		return
	var holds := _column(model, "holds")
	var workers := int(facts["workers"])
	var wants := int(facts["wants"])
	var note := String(entry["warn"])
	if note == "":
		note = String(facts["state"])
	var detail := {"art": entry["art"], "name": String(facts["name"]), "link": true,
		"figure": String(holds.get("figure", "")), "side": String(holds.get("side", "")),
		"bar": holds.get("bar", {}), "note": note,
		"note_danger": bool(entry["danger"]) or bool(facts["state_warn"]),
		"keepers": {"words": (J.LOOKS_AFTER_ONE if workers == 1 else J.LOOK_AFTER_MANY) % workers,
			"short": J.IT_NEEDS % wants if workers < wants else ""}}
	for row: Dictionary in gathered.get("rows", []):
		if not bool(row.get("next", false)) or String(row["verb"]) == "" or bool(row.get("current", false)):
			continue
		detail["next"] = {"art": JobParts.rung_art(row), "name": String(row["name"]),
			"cost": String(row["cost"]).get_slice("\n", 0), "tooltip": String(row["tooltip"])}
		# A rung being raised says how far once, here: the line under the store would say it again.
		var improvement: Dictionary = facts.get("improvement", {})
		var fraction := float(improvement.get("build_fraction", HudStorageVocab.NO_BUILD_FRACTION))
		if bool(improvement.get("is_queued", false)) and fraction >= 0.0 and not HudWorkVocab.is_falling(improvement) \
				and not SourceForecast.build_is_repair(improvement, SourceForecast.BARE_SOURCE_PREFIX):
			detail["next"]["cost"] = HudHexCardVocab.BUILT_FORMAT % HudFormat.progress_percent(fraction)
			if String(entry["warn"]) == "":
				detail["note"] = ""
		# The button only where the rung can be built now.
		if String(row["word"]) == J.BUILD:
			out["go"] = {"word": J.IMPROVE_GO, "enabled": true, "action": JobModel.row_action(row)}
		break
	out["detail"] = detail


static func _build(out: Dictionary, entry: Dictionary, gathered: Dictionary, model: Dictionary) -> void:
	var facts: Dictionary = gathered["facts"]
	if bool(facts.get("standing", false)):
		return
	var needs := _column(model, "needs")
	var materials: Array = []
	var pile := HudDepositVocab.catalog_material_pile(facts["entry"])
	if not pile.is_empty():
		var good := String(pile[SourceForecast.MATERIAL_PAYOFF_ID_KEY])
		materials.append({"art": HudObjectVocab.goods(good), "name": good.capitalize(),
			"count": DetailFormat.format_trimmed(float(pile[SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY]), 1)})
	var danger: bool = needs.get("note_tone", LookStyle.Tone.INK) == LookStyle.Tone.DANGER
	var detail := {"art": entry["art"], "name": String(facts["name"]),
		"figure": String(needs.get("figure", "")), "side": String(needs.get("side", "")),
		"materials": materials, "tooltip": String(needs.get("tooltip", "")),
		# The pictures say what it takes; a warning is still said in words.
		"note": String(needs.get("note", "")) if danger or materials.is_empty() else "", "note_danger": danger}
	var who: Array = facts["who"]
	var at := -1
	for index in who.size():
		if bool(who[index]["chosen"]):
			at = index
	var row: Dictionary = who[at] if at >= 0 else {}
	var under: Array[String] = []
	if not row.is_empty():
		under.append(J.IDLE_COUNT % int(row["idle"]))
		var distance := int(row.get("distance", -1))
		if distance >= 0:
			under.append(J.HERE if distance == 0 else JobModel.distance_words(distance))
	var spinner := {"word": String(facts["who_name"]), "under": J.ABOUT_JOIN_DOT.join(PackedStringArray(under)),
		"previous": {}, "next": {}, "fold": facts["fold"]}
	if who.size() > 1:
		spinner["previous"] = who[posmod(at - 1 if at >= 0 else -1, who.size())]["action"]
		spinner["next"] = who[posmod(at + 1, who.size())]["action"]
	detail["who"] = spinner
	var verbs: Array = model.get("verbs", [])
	if bool(facts.get("sent", false)):
		for word: Dictionary in model.get("quiet", []).slice(1):
			detail["note"] = String(word["text"])
	elif not verbs.is_empty():
		var go: Dictionary = verbs[0]
		var enabled := bool(go.get("enabled", true))
		out["go"] = {"word": go["word"], "enabled": enabled, "action": go["action"],
			"reason": go.get("reason", ""), "said": "" if enabled else String(needs.get("note", ""))}
		if not enabled:
			detail["note"] = ""
	out["detail"] = detail
