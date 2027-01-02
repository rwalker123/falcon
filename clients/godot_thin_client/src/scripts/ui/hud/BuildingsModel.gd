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
	# What is still being built is listed and not counted: the title says what stands.
	var count := (both[J.SIDE_STANDING] as Array).filter(
		func(entry: Dictionary) -> bool: return not bool(entry.get("unbuilt", false))).size()
	var title := String(J.SIDE_WORDS[J.SIDE_BUILD]) if not standing \
		else (J.ONE_BUILDING if count == 1 else J.N_BUILDINGS % count)
	var cells: Array = []
	for entry: Dictionary in entries:
		cells.append({"id": entry["id"], "name": entry["name"], "art": entry["art"],
			"hands": str(entry["crew"]) if standing and int(entry["crew"]) > 0 else "",
			"warn": String(entry.get("warn", "")), "danger": bool(entry.get("danger", false)),
			"dim": String(entry.get("refused", "")) != "" or bool(entry.get("dim", false))})
	var offered: Array = [J.SIDE_STANDING, J.SIDE_BUILD].filter(
		func(id: String) -> bool: return not (both[id] as Array).is_empty())
	var out := {"title": title, "ground": ground, "side": side, "sides": offered if offered.size() > 1 else [],
		"cells": cells, "pick": pick, "detail": {}, "go": {}, "from": {}, "rung": {}, "crops": [], "crop": J.NO_CROP_CHOSEN}
	var entry := entry_of(entries, pick)
	if entry.is_empty():
		return out
	if String(entry.get("refused", "")) != "":
		out["detail"] = {"art": entry["art"], "name": entry["name"], "note": entry["blocker"],
			"note_danger": false, "tooltip": entry["refused"]}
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
	var card: Dictionary = model.get("rung", {})
	var holds := _column(model, "holds")
	var workers := int(facts["workers"])
	var wants := int(facts["wants"])
	var split := HudStorageVocab.hands_split(facts.get("improvement", {}), int(facts["keeping"]))
	var note := String(entry["warn"])
	if note == "":
		note = String(facts["state"])
	var detail := {"art": entry["art"], "name": String(facts["name"]), "link": true,
		"figure": String(holds.get("figure", "")), "side": String(holds.get("side", "")),
		"bar": holds.get("bar", {}), "note": note, "dim": bool(entry.get("dim", false)),
		"note_danger": bool(entry["danger"]) or bool(facts["state_warn"]),
		"keepers": {"words": (J.LOOKS_AFTER_ONE if workers == 1 else J.LOOK_AFTER_MANY) % workers
				if split.is_empty() else String(split["words"]),
			"short": J.IT_NEEDS % wants if int(split.get("building", workers)) < wants else ""}}
	if bool(entry.get("unbuilt", false)):
		out["detail"] = _being_built(detail, String(entry["warn"]), card)
		return
	if not card.is_empty():
		out["rung"] = card
		var row: Dictionary = card["row"]
		detail["next"] = {"art": card["art"], "name": "", "cost": String(row["cost"]).get_slice("\n", 0),
			"tooltip": String(row["tooltip"])}
		# A rung being raised says how far once, here: the line under the store would say it again.
		var improvement: Dictionary = facts.get("improvement", {})
		var fraction := float(improvement.get("build_fraction", HudStorageVocab.NO_BUILD_FRACTION))
		if bool(improvement.get("is_queued", false)) and fraction >= 0.0 and not HudWorkVocab.is_falling(improvement) \
				and not SourceForecast.build_is_repair(improvement, SourceForecast.BARE_SOURCE_PREFIX):
			detail["next"]["cost"] = HudHexCardVocab.BUILT_FORMAT % HudFormat.progress_percent(fraction)
			if String(entry["warn"]) == "":
				detail["note"] = ""
		var press: Dictionary = card["press"]
		out["go"] = {"word": press["word"], "enabled": press["enabled"], "action": press["action"],
			"reason": press["reason"]}
		if press.has("stop"):
			detail["stop"] = press["stop"]
			out["go"]["said"] = press["reason"]
	out["detail"] = detail


## `detail` of a thing not yet built: how long it has to go and the way to stop, with no rung above it.
static func _being_built(detail: Dictionary, warn: String, card: Dictionary) -> Dictionary:
	var press: Dictionary = card.get("press", {})
	var out := detail.duplicate()
	for key: String in ["figure", "side", "bar"]:
		out.erase(key)
	var said := String(press.get("reason", "")) if press.has("stop") else ""
	if warn == "":
		var note := said if said != "" else J.BEING_BUILT
		out["note"] = note.left(1).to_lower() + note.substr(1)
		out["note_danger"] = false
	if press.has("stop"):
		out["stop"] = press["stop"]
	return out


static func _build(out: Dictionary, entry: Dictionary, gathered: Dictionary, model: Dictionary) -> void:
	var facts: Dictionary = gathered["facts"]
	if bool(facts.get("standing", false)):
		return
	var card: Dictionary = model.get("rung", {})
	out["rung"] = card
	# A tile's first rung is ordered as its job orders it, hands and all.
	var first := not bool(entry.get("wild", false)) and (card.is_empty()
		or String(card["row"].get("verb", "")) == String(facts.get("verb", "")))
	if first:
		_first_build(out, entry, gathered, model)
	elif not card.is_empty():
		_stop(out, entry, gathered, card)


## A stop of a ladder above the tile's own first build: a wild thing's rung, or one further up.
static func _stop(out: Dictionary, entry: Dictionary, gathered: Dictionary, card: Dictionary) -> void:
	var row: Dictionary = card["row"]
	var costs := String(row["cost"]).split("\n")
	var said := PackedStringArray()
	for index in range(1, costs.size()):
		said.append(costs[index])
	for aside: Dictionary in row.get("asides", []):
		said.append(String(aside["text"]))
	for line: String in [String(row.get("pays", "")), String(card.get("also", "")), String(card.get("foot", ""))]:
		if line != "" and not said.has(line):
			said.append(line)
	var art := String(card["art"])
	if String(entry.get("animal", "")) != "":
		art = JobParts.rung_art(row, String(entry["animal"]))
	var press: Dictionary = card["press"]
	out["detail"] = {"art": art if art != "" else String(entry["art"]), "name": String(card["value"]),
		# A refused stop still says its price; its reason stands at the press.
		"figure": "", "side": costs[0] if costs[0] != String(press["reason"]) else "",
		"materials": [], "tooltip": HudFormat.join_tooltip_lines([String(row.get("tooltip", "")), String(card.get("also_tip", ""))]),
		"note": "\n".join(said),
		"note_danger": false}
	var word := String(press["word"])
	if press.has("stop"):
		out["detail"]["stop"] = press["stop"]
		# The press just made keeps its own word while it stands shut.
		if bool(entry.get("wild", false)):
			word = J.BUILD
	out["crops"] = card.get("crops", [])
	out["crop"] = card.get("crop", J.NO_CROP_CHOSEN)
	if not bool((gathered["facts"] as Dictionary).get("is_working", false)):
		out["from"] = JobModel.from_of(gathered)
	out["go"] = {"word": word, "enabled": press["enabled"], "action": press["action"],
		"reason": press["reason"],
		"said": String(press.get("starts", "")) if bool(press["enabled"]) else String(press["reason"])}


static func _first_build(out: Dictionary, entry: Dictionary, gathered: Dictionary, model: Dictionary) -> void:
	var facts: Dictionary = gathered["facts"]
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
	# Who goes stands beside the button, as in every job.
	var from := JobModel.from_of(gathered)
	var verbs: Array = model.get("verbs", [])
	if bool(facts.get("sent", false)):
		for word: Dictionary in model.get("quiet", []).slice(1):
			detail["note"] = String(word["text"])
		# The order just sent keeps its press, shut, until the snapshot has it.
		out["go"] = {"word": J.BUILD, "enabled": false, "action": {}, "reason": J.ORDERED_BUILT,
			"said": J.ORDERED_BUILT}
	elif not verbs.is_empty():
		var go: Dictionary = verbs[0]
		var enabled := bool(go.get("enabled", true))
		out["from"] = from
		out["go"] = {"word": go["word"], "enabled": enabled, "action": go["action"],
			"reason": go.get("reason", ""), "said": "" if enabled else String(needs.get("note", ""))}
		if not enabled:
			detail["note"] = ""
	out["detail"] = detail
