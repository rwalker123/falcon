class_name JobModelRoad
extends RefCounted

## **What a road's job says** (`road:<x>,<y>:<index>`). Data in and a Dictionary out, in `JobModel`'s
## shape. `gathered`: `facts` (`road_facts`), `rows` (the ladder's rows), `ground`, `painting`.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const LandVocab = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")


static func road(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var columns: Array = []
	if not (gathered["rows"] as Array).is_empty():
		columns.append(_improve_column(f, gathered["rows"]))
	var hands := _hands_column(f)
	if not hands.is_empty():
		columns.append(hands)
	if String(f["who_name"]) != "":
		columns.append(JobModelStore.who_column(f, J.KEPT_BY if _picked_keeps(f) else J.WHO, "keeper"))
	var condition := _condition_column(f)
	if not condition.is_empty():
		columns.append(condition)
	return JobModel.plain({
		"title": title_of(f["road"]), "quiet": _quiet(gathered), "verbs": _verbs(f), "columns": columns,
		"sections": JobModel.written_columns(columns,
			["hands", "condition"] + ([] if JobModelStore.has_choice(f) else ["keeper"])) + _sections(gathered),
	})


## Ground no road has been built or worn into is a road still to come.
static func title_of(road_row: Dictionary) -> String:
	var rung := HudRouteVocab.rung_of(road_row)
	if rung == "" or rung == HudRouteVocab.RUNG_KEY_PATH:
		return J.NEW_ROAD
	return HudRouteVocab.rung_label(rung)


## The ladder under the catalog's names, in sentence case: each rung's price, turns, gate and `Build`.
static func ladder_rows(track: Array, builders_by_rung: Dictionary, builders: int, sent: String) -> Array:
	var out := JobModel.ladder_rows(track, {}, "", builders_by_rung)
	for index in out.size():
		var step: Dictionary = track[index]
		var row: Dictionary = out[index]
		row["name"] = LandPanelModel.sentence_case(String(step.get(RungLadder.ROW_NAME_KEY, "")))
		var state := String(step.get(RungLadder.ROW_STATE_KEY, ""))
		row["rung"] = String(step.get(RungLadder.ROW_RUNG_KEY, ""))
		row["state"] = state
		if bool(row["current"]) or state == RungLadder.STATE_BANKED:
			continue
		var price := String(step.get(RungLadder.ROW_PRICE_KEY, ""))
		var clause := DetailFormat.build_turns_clause(
			int(step.get(RungLadder.ROW_TURNS_KEY, SourceForecast.BUILD_TURNS_NO_ESTIMATE)), builders)
		var asides: Array = row["asides"]
		var cap := int(builders_by_rung.get(String(step.get(RungLadder.ROW_RUNG_KEY, "")), 0))
		if cap > 0 and String(row["word"]) == "":
			row["tooltip"] = HudFormat.join_tooltip_lines([String(row["tooltip"]), J.MAX_BUILDERS % cap])
		var verb := String(row["verb"])
		if bool(step.get(RungLadder.ROW_ROUTE_BUILDING_KEY, false)) or (sent != "" and verb == sent):
			# A rung being raised is only followed: there is nothing to press on it.
			row["building"] = true
			row["word"] = ""
			if bool(step.get(RungLadder.ROW_ROUTE_BUILDING_KEY, false)) and state != RungLadder.STATE_LOCKED:
				row["cost"] = RungLadder.row_face(step).replace(HudRouteVocab.ROAD_CLAUSE_SEPARATOR,
					J.CLAUSE_JOIN)
		if not bool(row["building"]) and clause != "":
			row["turns"] = clause
			asides.push_front({"text": clause, "warn": false})
		if state == RungLadder.STATE_LOCKED:
			row["cost"] = price
			row["gate"] = JobModel.locked_words(step, builders > 0)
			if String(row["gate"]) != "":
				asides.push_front({"text": row["gate"], "warn": false, "press": String(row["word"]) == ""})
		elif state == RungLadder.STATE_UNORDERED:
			row["cost"] = RungLadder.row_face(step).replace(HudRouteVocab.ROAD_CLAUSE_SEPARATOR, J.CLAUSE_JOIN)
	return out


static func _improve_column(f: Dictionary, rows: Array) -> Dictionary:
	for row: Dictionary in rows:
		if not bool(row["next"]):
			continue
		# The column holds the work and the turns; what keeping it costs is on the hover.
		var cost := String(JobModel.plain(String(row["cost"])))
		var side := cost.get_slice(J.THEN_JOIN, 0)
		if String(row.get("turns", "")) != "":
			side = J.CLAUSE_JOIN.join(PackedStringArray([side, String(row["turns"])]))
		var tips: Array[String] = [cost if cost.contains(J.THEN_JOIN) else "", String(row["tooltip"])]
		var parts := {"figure": String(row["name"]), "side": side}
		for aside: Dictionary in row["asides"]:
			if not bool(aside["warn"]):
				continue
			tips.append(String(aside["text"]))
			if String(aside["text"]) != HudRouteVocab.ROAD_LADDER_NO_BUILDERS_ASIDE:
				parts["note"] = J.ROAD_STORE_SHORT
				parts["note_tone"] = LookStyle.Tone.DANGER
		if String(row.get("gate", "")) != "":
			parts["note"] = String(row["gate"])
		if String(row["word"]) != "" and not parts.has("note"):
			parts["links"] = [{"text": String(row["word"]), "tooltip": HudFormat.join_tooltip_lines(tips),
				"action": JobModel.row_action(row)}]
		elif String(row["word"]) != "":
			# A column has one line under its figure: a short store is said there, and `Build` on the figure.
			parts["name_action"] = JobModel.row_action(row)
		parts["tooltip"] = HudFormat.join_tooltip_lines(tips)
		var out := JobModel.column("improve", J.IMPROVE, parts)
		out[LandVocab.FORM] = LandVocab.FORM_LADDER
		return out
	return JobModel.column("improve", J.IMPROVE, {"side": J.NO_NEXT})


## The hands building the rung ordered, else those its upkeep wants; `{}` where there is neither.
static func _hands_column(f: Dictionary) -> Dictionary:
	var road_row: Dictionary = f["road"]
	var wants := HudRouteVocab.upkeep_workers_needed_of(road_row) if HudRouteVocab.owes_keeping(road_row) else 0
	var bill := HudRouteVocab.upkeep_tooltip(road_row, String(f["material_id"]))
	if bool(f["declared"]):
		var builders := int(f["builders"])
		var parts := {"count": builders, "figure": str(builders), "side": J.BUILDING, "tooltip": bill}
		if builders <= SourceForecast.BUILD_CREW_NONE:
			parts["note"] = J.NOBODY_BUILDING
			parts["note_tone"] = LookStyle.Tone.DANGER
			parts["tooltip"] = HudFormat.join_tooltip_lines([HudRouteVocab.ROAD_LADDER_NO_BUILDERS_ASIDE, bill])
		elif wants > 0:
			parts["note"] = J.TO_KEEP_COUNT % wants
		return JobModel.column("hands", J.HANDS, parts)
	if wants <= 0:
		return {}
	return JobModel.column("hands", J.HANDS, {"count": wants, "figure": str(wants), "side": J.TO_KEEP, "tooltip": bill})


## What a road short of its upkeep lacks, and when it reverts; `{}` while the bill is met.
static func _condition_column(f: Dictionary) -> Dictionary:
	var road_row: Dictionary = f["road"]
	if not HudRouteVocab.is_keeping_short(road_row):
		return {}
	var parts := {"figure": J.ROAD_SHORT,
		"tooltip": HudRouteVocab.upkeep_tooltip(road_row, String(f["material_id"]))}
	if HudRouteVocab.is_at_risk(road_row):
		var left := HudRouteVocab.neglect_grace_remaining_of(road_row)
		parts["figure"] = J.REVERTS
		if left <= HudRouteVocab.ROAD_REVERTING_IMMINENT:
			parts["side"] = J.REVERTS_NOW
		else:
			parts["side"] = J.REVERTS_NEXT if left == 1 else J.REVERTS_IN % left
	var lacks := shortage_words(f)
	if lacks != "":
		parts["note"] = lacks
		parts["note_tone"] = LookStyle.Tone.DANGER
	return JobModel.column("condition", J.CONDITION, parts)


## `short 2 hands, 0.1 stone`.
static func shortage_words(f: Dictionary) -> String:
	var road_row: Dictionary = f["road"]
	var lacks := PackedStringArray()
	if HudRouteVocab.is_short(road_row):
		var hands := HudRouteVocab.workers_short_of(road_row, float(f["per_worker_turn"]))
		if hands > SourceForecast.BUILD_CREW_NONE:
			lacks.append(J.ONE_HAND if hands == 1 else J.MANY_HANDS % hands)
	var material := String(f["material_id"])
	if HudRouteVocab.is_material_upkeep_short(road_row) and material != HudRouteVocab.ROAD_MATERIAL_NO_ID:
		lacks.append(J.SHORT_GOOD % [DetailFormat.format_trimmed(
			HudRouteVocab.upkeep_material_shortfall_of(road_row),
			HudWorkVocab.RUNG_TRACK_MATERIAL_DECIMALS), material])
	return "" if lacks.is_empty() else J.SHORT_OF % J.CLAUSE_JOIN.join(lacks)


## Is the band or tribe picked the one that keeps the road, or would be the first to?
static func _picked_keeps(f: Dictionary) -> bool:
	var road_row: Dictionary = f["road"]
	if not HudRouteVocab.has_keeper(road_row):
		return false
	return int((f["band"] as Dictionary).get("band_id", HudConst.NO_BAND_ID)) \
		== HudRouteVocab.keeper_band_id_of(road_row)


static func keeper_words(f: Dictionary) -> String:
	if not HudRouteVocab.has_keeper(f["road"]):
		return J.NOBODY_KEEPS
	var label := String(f["keeper_label"])
	return J.KEEPS_IT % (label if label != "" else HudRouteVocab.ROAD_KEEPER_FOREIGN)


static func _quiet(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var keeper := {"text": keeper_words(f)}
	if (f["who"] as Array).size() > 1:
		keeper["action"] = JobModel.action(J.OP_BIG, {"section": J.SECTION_WHO})
	var out: Array = [{"text": String(gathered["ground"]), "action": JobModel.action(J.OP_BACK)}, keeper]
	if HudRouteVocab.is_keeping_short(f["road"]):
		out.append({"text": HudRouteVocab.ROAD_UNDER_KEPT_WORD, "tone": LookStyle.Tone.DANGER})
	elif bool(f["declared"]):
		out.append({"text": J.BEING_BUILT, "building": true})
	return out


static func _verbs(f: Dictionary) -> Array:
	if (f["keeper"] as Dictionary).is_empty() or bool(f["stop_sent"]):
		return []
	var out: Array = []
	if bool(f["declared"]):
		out.append({"word": J.STOP_BUILDING, "action": JobModel.action(J.OP_CANCEL)})
	out.append({"word": J.STOP_KEEPING, "tooltip": HudRouteVocab.ROAD_LADDER_ABANDON_TOOLTIP,
		"action": JobModel.action(J.OP_STOP)})
	return out


static func _sections(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var out: Array = []
	if not (gathered["rows"] as Array).is_empty():
		out.append({J.KIND: J.S_IMPROVE, J.SIDE: 0, "title": J.IMPROVE, "rows": gathered["rows"]})
	var lines := _notes(f)
	if not lines.is_empty():
		out.append({J.KIND: J.S_NOTES, J.SIDE: 0, "lines": lines})
	out.append({J.KIND: J.S_PAINTING, J.SIDE: 1, "painting": gathered["painting"]})
	var who := JobModelStore.who_section(f, 1)
	if not who.is_empty():
		out.append(who)
	return out


## What the road gives, what it costs to keep and what nobody is doing about it.
static func _notes(f: Dictionary) -> Array:
	var road_row: Dictionary = f["road"]
	var lines: Array = []
	for text: String in [HudRouteVocab.bonus_tooltip(road_row),
			HudRouteVocab.upkeep_tooltip(road_row, String(f["material_id"]))]:
		for clause: String in text.split(HudRouteVocab.ROAD_CLAUSE_SEPARATOR, false):
			lines.append(JobModel.line(clause.left(1).to_upper() + clause.substr(1)))
	if HudRouteVocab.owes_keeping(road_row) and not HudRouteVocab.has_keeper(road_row):
		lines.append(JobModel.line(J.GRADE_AGAIN, true))
	if bool(f["declared"]) and int(f["builders"]) <= SourceForecast.BUILD_CREW_NONE:
		lines.append(JobModel.line(HudRouteVocab.ROAD_LADDER_NO_BUILDERS_ASIDE, true))
	return lines
