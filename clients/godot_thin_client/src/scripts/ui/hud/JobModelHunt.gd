class_name JobModelHunt
extends RefCounted

## **What a herd's job says**, data in and a Dictionary out, in `JobModel`'s shape. `gathered`: `facts`
## (`herd_facts`), `take` (`herd_yield`), `strip` (`WorkStrip` model), `crew_words`, `track`
## (`RungLadder.track` rows), `ring` (the pen's next ring row, `{}` with none), `builders` (most builders by
## rung), `preview` (`staffing_line`), `care` (keeping lines), `bands`, `items`, `floor_takes`, `dragging`, `panel` (the
## herd's own panel facts) and `painting`.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
const PREFIX := HudComposeVocab.BARE_FORECAST_PREFIX
## The panel facts' column ids this job carries over.
const PANEL_WORKERS := "workers"
const PANEL_FEED := "pen"


static func herd(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var facts_only: bool = f["row_is_chiefs"]
	var need: bool = f["needs_hunt"]
	var rows := improve_rows(gathered)
	var kit := _kit(gathered)
	var columns: Array = [_hands_column(gathered, facts_only), _stand_column(gathered, facts_only),
		_kit_column(gathered, kit, facts_only)]
	if not need:
		columns.append(JobModel.priority_column(f, facts_only))
	var feed := _panel_column(gathered, PANEL_FEED)
	if not feed.is_empty():
		var column: Dictionary = feed.duplicate()
		column["name"] = J.FEED
		column["align_foot"] = true
		column["width"] = J.PANEL_WIDTHS.get("priority", 0.0)
		columns.append(column)
	columns.append(_improve_column(rows))
	return JobModel.plain({
		"title": String((gathered["panel"] as Dictionary).get("heading", "")),
		"quiet": _quiet(gathered),
		"verbs": _verbs(f),
		"columns": columns,
		"sections": _sections(gathered, rows, kit, facts_only),
	})


static func _panel_column(gathered: Dictionary, id: String) -> Dictionary:
	for column: Dictionary in (gathered["panel"] as Dictionary).get("columns", []):
		if String(column.get("id", "")) == id:
			return column
	return {}


# ---- the take -------------------------------------------------------------------

## The crew-take answer the figures stand on; a need hunt has none to wait for.
static func _answered(f: Dictionary) -> bool:
	if bool(f["needs_hunt"]):
		return false
	if String((f["crew_take_view"] as Dictionary).get("state", "")) != ForecastQuery.STATE_READY:
		return false
	var party: Dictionary = f["party_view"]
	return party.is_empty() or String(party.get("state", "")) == ForecastQuery.STATE_READY


static func _account_word(account: String) -> String:
	if account == SourceForecast.YIELD_ACCOUNT_FOOD or account == SourceForecast.YIELD_ACCOUNT_FODDER:
		return account
	return HudLoadoutVocab.material_label(account).to_lower()


static func _amount(value: float, account: String) -> String:
	return J.TAKE % [SourceForecast.format_magnitude(value), _account_word(account)]


static func _rows_of(gathered: Dictionary) -> Array:
	if not _answered(gathered["facts"]):
		return []
	return (gathered["take"]["home"] as Dictionary).get(DrawerComposeController.YIELD_MODEL_ROWS, [])


static func _work_row(gathered: Dictionary) -> Dictionary:
	return (gathered["strip"] as Dictionary).get(WorkStrip.M_ROW, {})


## A herd already worked states its own row's published rates, the Work tab's; the forecast answers for a
## new hunt and while the floor is being dragged.
static func _states_the_row(gathered: Dictionary) -> bool:
	var f: Dictionary = gathered["facts"]
	return bool(f["is_working"]) and not bool(f["needs_hunt"]) and not bool(gathered.get("dragging", false)) \
		and bool(_work_row(gathered).get("has_yield", false))


static func _has_answer(gathered: Dictionary) -> bool:
	return _states_the_row(gathered) or _answered(gathered["facts"])


## The forecast's caravan brings no food home.
static func _forecast_none_home(gathered: Dictionary) -> bool:
	if not bool((gathered["take"]["home"] as Dictionary).get(DrawerComposeController.YIELD_MODEL_HOME_RATE,
			false)):
		return false
	for row: Dictionary in _rows_of(gathered):
		if String(row.get(SourceForecast.YIELD_ROW_ACCOUNT, "")) == SourceForecast.YIELD_ACCOUNT_FOOD:
			return float(row.get(SourceForecast.YIELD_ROW_VALUE, 0.0)) <= 0.0
	return false


## The goods brought, `[account, value]` in order, only those that bring something.
static func _goods(gathered: Dictionary) -> Array:
	var all: Array = []
	if _states_the_row(gathered):
		var work := _work_row(gathered)
		all.append([SourceForecast.YIELD_ACCOUNT_FOOD, float(work.get("rate", 0.0))])
		all.append([SourceForecast.YIELD_ACCOUNT_FODDER, float(work.get("fodder_rate", 0.0))])
		for material: Dictionary in work.get("material_rows", []):
			all.append([String(material.get(SourceForecast.MATERIAL_PAYOFF_ID_KEY, "")),
				float(material.get(SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY, 0.0))])
	elif not _forecast_none_home(gathered):
		for row: Dictionary in _rows_of(gathered):
			all.append([String(row.get(SourceForecast.YIELD_ROW_ACCOUNT, "")),
				float(row.get(SourceForecast.YIELD_ROW_VALUE, 0.0))])
	return all.filter(func(good: Array) -> bool: return float(good[1]) > 0.0)


static func _no_goods_words(gathered: Dictionary) -> String:
	var f: Dictionary = gathered["facts"]
	var away: bool = _states_the_row(gathered) and (bool(f["past_apron"]) or bool(f["leaves_kill"]))
	return J.NONE_HOME if away or (not _states_the_row(gathered) and _forecast_none_home(gathered)) \
		else J.NOTHING_YET


static func _good_words(good: Array) -> String:
	var value := float(good[1])
	if SourceForecast.format_magnitude(value) == SourceForecast.format_magnitude(0.0):
		return J.HERD_UNDER % _account_word(String(good[0]))
	return _amount(value, String(good[0]))


## The crew's main good: the food, else the first of what it brings.
static func take_text(gathered: Dictionary) -> String:
	if not _has_answer(gathered):
		return ""
	var goods := _goods(gathered)
	if goods.is_empty():
		return _no_goods_words(gathered)
	for good: Array in goods:
		if String(good[0]) == SourceForecast.YIELD_ACCOUNT_FOOD:
			return _good_words(good)
	return _good_words(goods[0])


## Every good the crew brings, `+4.2 food, +0.6 hide`.
static func goods_text(gathered: Dictionary) -> String:
	if not _has_answer(gathered):
		return ""
	var parts := PackedStringArray()
	for good: Array in _goods(gathered):
		parts.append(_good_words(good))
	return _no_goods_words(gathered) if parts.is_empty() else ", ".join(parts)


static func _need_words(gathered: Dictionary) -> String:
	var f: Dictionary = gathered["facts"]
	var out := int(((gathered["strip"] as Dictionary).get(WorkStrip.M_ROW, {}) as Dictionary).get(
		"muster_crew", 0))
	return J.OUT if bool(f["is_working"]) and out > 0 else J.WHEN_NEEDED


# ---- heading ------------------------------------------------------------------

static func _quiet(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var band: Dictionary = f["band"]
	var several: bool = (gathered["bands"] as Array).size() > 1
	var out: Array = [{"text": HudFormat.band_name(band),
		"action": JobModel.action(J.OP_BIG, {"section": J.SECTION_WHO}) if several else {}}]
	var distance := JobModel.distance_of(gathered, band)
	if not bool(f["is_working"]) and distance > 0:
		out.append({"text": JobModel.far_words(distance, {})})
	if bool(f["chief_owned"]):
		out.append({"text": J.LEADER_SENDS % JobModel.leader_says(band, "sends"),
			"tooltip": _hunt_sentence(f, true), "action": JobModel.action(J.OP_ORDER)})
	elif bool(f["is_working"]):
		out.append({"text": J.YOU_SEND})
	if _leaving(f):
		out.append({"text": J.LEAVING})
	for quiet: Dictionary in (gathered["panel"] as Dictionary).get("quiet", []):
		if quiet.get("tone", LookStyle.Tone.QUIET) == LookStyle.Tone.DANGER:
			out.append(quiet)
	if bool(f["migratory"]):
		var on: bool = f["move_camp"]
		out.append({"text": J.MOVE_CAMP, "chosen": on, "tooltip": HudComposeVocab.MOVE_CAMP_HINT,
			"action": {} if bool(f["row_is_chiefs"]) else JobModel.action(J.OP_MOVE_CAMP, {"on": not on})})
	return out


static func _leaving(f: Dictionary) -> bool:
	return bool(f["leaves_kill"])


static func _verbs(f: Dictionary) -> Array:
	var band: Dictionary = f["band"]
	if bool(f["row_is_chiefs"]):
		return [{"word": J.CREW_YOURSELF, "tooltip": _hunt_sentence(f, true),
			"action": JobModel.action(J.OP_RELEASE)}]
	var out: Array = []
	if not (f["order_info"] as Dictionary).is_empty():
		out.append({"word": J.LET_LEADER % HudOrdersVocab.who_lower(band), "tooltip": _hunt_sentence(f, false),
			"action": JobModel.action(J.OP_CLAIM)})
	if bool(f["is_working"]):
		out.append({"word": J.STOP, "action": JobModel.action(J.OP_STOP)})
	else:
		out.append({"word": J.START, "action": JobModel.action(J.OP_START)})
	return out


static func _hunt_sentence(f: Dictionary, chiefs: bool) -> String:
	return BandOrdersSheets.row_sentence(f["band"], String((f["order_info"] as Dictionary).get("kind", "")),
		SourceForecast.LABOR_KIND_HUNT, chiefs)


# ---- panel columns ---------------------------------------------------------------

static func _max_stepper(f: Dictionary) -> Dictionary:
	return JobModel.stepper(f["max"], 0, int((f["band"] as Dictionary).get("working_age", 0)))


static func _hands_tooltip(gathered: Dictionary) -> String:
	var f: Dictionary = gathered["facts"]
	var lines: Array[String] = []
	var preview: Dictionary = gathered["preview"]
	if not preview.is_empty():
		lines.append(String(preview["text"]))
		lines.append(String(preview["tip"]))
	lines.append(String(gathered["crew_words"]))
	lines.append(String(f["gear_short"]))
	lines.append(String(_panel_column(gathered, PANEL_WORKERS).get("tooltip", "")))
	return HudFormat.join_tooltip_lines(lines)


static func _hands_column(gathered: Dictionary, facts_only: bool) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var need: bool = f["needs_hunt"]
	var parts := {"tooltip": _hands_tooltip(gathered)}
	if need:
		var out := int(((gathered["strip"] as Dictionary).get(WorkStrip.M_ROW, {}) as Dictionary).get(
			"muster_crew", 0))
		if bool(f["is_working"]) and out > 0:
			parts["figure"] = str(out)
		parts["side"] = _need_words(gathered)
	else:
		parts["figure"] = str(int(f["staffed_crew"]))
		parts["side"] = take_text(gathered)
		if not facts_only:
			parts["stepper"] = _max_stepper(f)
	var panel := _panel_column(gathered, PANEL_WORKERS)
	# A leader's note says who sends them, which the heading already does.
	for key in ["tail", "tail_tone"] if facts_only else ["tail", "tail_tone", "note", "note_tone"]:
		if panel.has(key):
			parts[key] = panel[key]
	return JobModel.column("hands", _hands_name(f), parts)


static func _hands_name(f: Dictionary) -> String:
	return J.HERDERS if String(f["crew_label"]) == HudComposeVocab.HERD_CREW_LABEL else J.HANDS


static func _now_fraction(f: Dictionary) -> float:
	var herd_row: Dictionary = f["herd"]
	var capacity := float(herd_row.get(PREFIX + SourceForecast.FORECAST_CAPACITY_KEY, 0.0))
	return float(herd_row.get(PREFIX + SourceForecast.FORECAST_BIOMASS_KEY, 0.0)) / capacity \
		if capacity > 0.0 else 0.0


static func _stand_column(gathered: Dictionary, facts_only: bool) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var floor_value: float = f["floor"]
	var now := float((f["chart"] as Dictionary).get("stock_fraction", _now_fraction(f)))
	var parts := {
		"figure": J.LEAVE_PERCENT % SourceForecast.floor_percent(floor_value),
		"side": J.NOW % SourceForecast.floor_percent(now),
		"bar": LandPanelModel.bar(now, 1.0, floor_value),
		"tooltip": HudFormat.floor_hint(floor_value, SourceForecast.LABOR_KIND_HUNT),
	}
	if not facts_only:
		parts["choices"] = JobModel.floor_choices(floor_value, true, gathered["floor_takes"])
		parts["drag"] = JobModel.action(J.OP_FLOOR)
	return JobModel.column("stand", J.STAND, parts)


## The kits this herd can be worked with, the chosen one and how many of the crew it outfits.
static func _kit(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var all := KitRoster.kits_for_job(f["kits"], KitRoster.JOB_HUNT)
	var selected := KitRoster.kit_by_id(all, f["kit_id"])
	var offered: Array = all.filter(func(entry: Dictionary) -> bool:
		return entry == selected or bool(KitRoster.kit_offer(f["kits"], entry, KitRoster.JOB_HUNT,
			f["herd"], PREFIX)[KitRoster.OFFER_OFFERED_KEY]))
	return {
		"all": all, "offered": offered, "selected": selected,
		"cover": KitRoster.coverage(selected, f["band"], KitRoster.JOB_HUNT, f["staffed_crew"],
			f["working_row"]),
		"shortfall": KitRoster.shortfall_line(f["kits"], selected, f["band"], KitRoster.JOB_HUNT,
			f["staffed_crew"], f["working_row"]),
		"name": KitRoster.kit_display_name(selected) if not selected.is_empty() else J.NO_KIT,
	}


static func _kit_column(gathered: Dictionary, kit: Dictionary, facts_only: bool) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var column := JobModel.kit_column(kit, facts_only)
	var gate: Dictionary = f["gate"]
	if not gate.is_empty():
		column["note"] = J.CANNOT_HURT
		column["note_tone"] = LookStyle.Tone.DANGER
		column["tooltip"] = HudFormat.join_tooltip_lines([String(gate["text"]), String(kit["shortfall"])])
	return column


# ---- improve ----------------------------------------------------------------------

## The ladder as `JobModel.improve_rows` rows, the pen's next ring under it.
static func improve_rows(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var herd_row: Dictionary = f["herd"]
	var builders: Dictionary = gathered["builders"]
	var out: Array = []
	var next_found := false
	for row: Dictionary in gathered["track"]:
		var state := String(row.get(RungLadder.ROW_STATE_KEY, ""))
		var verb := String(row.get(RungLadder.ROW_IMPROVEMENT_KEY, ""))
		var current := state == RungLadder.STATE_STANDING
		var building := bool(row.get(RungLadder.ROW_ROUTE_BUILDING_KEY, false))
		var cost := RungLadder.row_face(row)
		if current:
			cost = J.NOW_WORD
		elif state == RungLadder.STATE_BANKED:
			cost = J.DONE_WORD
		var word := ""
		if building:
			word = J.CANCEL
		elif bool(row.get(RungLadder.ROW_SELECTABLE_KEY, false)):
			word = J.BUILD
		var tips: Array[String] = [String(row.get(RungLadder.ROW_TOOLTIP_KEY, ""))]
		if building:
			tips.append(HudWorkVocab.WORK_STRIP_STOP_SUFFIX.strip_edges())
		var asides: Array = []
		for key in [RungLadder.ROW_BUILD_ASIDES_KEY, RungLadder.ROW_HOLD_ASIDES_KEY]:
			for aside: Dictionary in row.get(key, []):
				asides.append({"text": String(aside.get(RungLadder.RUNG_ASIDE_TEXT_KEY, "")),
					"warn": bool(aside.get(RungLadder.RUNG_ASIDE_WARN_KEY, false))})
		var most := int(builders.get(String(row.get(RungLadder.ROW_RUNG_KEY, "")), 0))
		if most > 0 and word != "":
			tips.append(J.MAX_BUILDERS % most)
		var is_next := building or (not next_found and not current and state != RungLadder.STATE_BANKED)
		next_found = next_found or is_next
		out.append({"name": HudWorkVocab.RUNG_TRACK_WILD_NAME if verb == "" \
				else DetailFormat.rung_badge_word(verb, herd_row, PREFIX),
			"current": current, "cost": cost, "verb": verb, "word": word, "building": building,
			"next": is_next, "pays": "",
			"tooltip": HudFormat.join_tooltip_lines(tips), "asides": asides})
	var ring: Dictionary = gathered["ring"]
	if not ring.is_empty():
		var progress := float(ring.get("progress", -1.0))
		var asides: Array = []
		for key in [RungLadder.ROW_BUILD_ASIDES_KEY, RungLadder.ROW_HOLD_ASIDES_KEY]:
			for aside: Dictionary in ring.get(key, []):
				asides.append({"text": String(aside.get(RungLadder.RUNG_ASIDE_TEXT_KEY, "")),
					"warn": bool(aside.get(RungLadder.RUNG_ASIDE_WARN_KEY, false))})
		out.append({"name": J.EXTEND_PEN, "current": false, "verb": "", "building": false,
			"cost": J.RING_PROGRESS % HudFormat.progress_percent(progress) if progress >= 0.0 \
				else RungLadder.row_face(ring),
			"word": J.BUILD if progress < 0.0 else "", "op": J.OP_EXTEND, "next": not next_found,
			"pays": "", "tooltip": String(ring.get("tooltip", "")), "asides": asides})
	return out


static func _improve_column(rows: Array) -> Dictionary:
	for row: Dictionary in rows:
		if not bool(row["next"]):
			continue
		var parts := {"figure": String(row["name"]), "side": String(row["cost"]).get_slice("\n", 0),
			"tooltip": HudFormat.join_tooltip_lines([String(row["pays"]), String(row["tooltip"])])}
		for aside: Dictionary in row["asides"]:
			if bool(aside["warn"]):
				parts["note"] = String(aside["text"])
				parts["note_tone"] = LookStyle.Tone.DANGER
		if String(row["word"]) != "":
			parts["links"] = [{"text": String(row["word"]), "tooltip": String(row["tooltip"]),
				"action": row_action(row)}]
		var column := JobModel.column("improve", J.IMPROVE, parts)
		column["width"] = J.HERD_IMPROVE_WIDTH
		return column
	return JobModel.column("improve", J.IMPROVE, {"side": J.NO_NEXT})


static func row_action(row: Dictionary) -> Dictionary:
	var op := String(row.get("op", J.OP_CANCEL if bool(row["building"]) else J.OP_BUILD))
	return JobModel.action(op, {"verb": row["verb"]})


# ---- the big view -------------------------------------------------------------

## The arrivals the work row publishes, turn by turn; `[]` without a schedule.
static func next_takes(gathered: Dictionary) -> Array:
	if bool(gathered["facts"]["needs_hunt"]):
		return []
	var row: Dictionary = (gathered["strip"] as Dictionary).get(WorkStrip.M_ROW, {})
	var schedule: PackedFloat32Array = row.get("schedule", PackedFloat32Array())
	var out: Array = []
	for value in schedule.slice(0, J.NEXT_TURNS):
		out.append(float(value))
	return out


static func _turns_section(gathered: Dictionary) -> Dictionary:
	var takes := next_takes(gathered)
	var words := goods_text(gathered)
	if words != "" and words != J.NONE_HOME and words != J.NOTHING_YET:
		words = "%s %s" % [words, J.A_TURN]
	if takes.is_empty():
		return {} if words == "" else {J.KIND: J.S_TURNS, J.SIDE: 0, "title": J.NEXT_ONE, "sum": "",
			"values": [], "words": words}
	var total := 0.0
	for value: float in takes:
		total += value
	return {J.KIND: J.S_TURNS, J.SIDE: 0, "title": J.NEXT_TITLE % takes.size(),
		"sum": J.NEXT_SUM_FOOD % JobModel.number(total), "values": takes, "words": words}


static func _sections(gathered: Dictionary, rows: Array, kit: Dictionary, facts_only: bool) -> Array:
	var f: Dictionary = gathered["facts"]
	var need: bool = f["needs_hunt"]
	var chart: Dictionary = f["chart"]
	var out: Array = []
	var peak := LandPanelModel.herd_peak_food(f["herd"], PREFIX)
	out.append({J.KIND: J.S_CHART, J.SIDE: 0, "title": J.STAND,
		"note": J.GROWS % [SourceForecast.format_magnitude(peak), SourceForecast.YIELD_ACCOUNT_FOOD]
			if peak > 0.0 else "",
		"model": chart.duplicate(), "enabled": not facts_only, "value": float(f["floor"]),
		"choices": JobModel.floor_choices(f["floor"], not facts_only, gathered["floor_takes"]),
		"stepper": not facts_only})
	var turns := _turns_section(gathered)
	if not turns.is_empty():
		out.append(turns)
	out.append({J.KIND: J.S_CREW, J.SIDE: 0, "title": _hands_name(f),
		"figure": "" if need else str(int(f["staffed_crew"])),
		"take": _need_words(gathered) if need else take_text(gathered),
		"words": HudComposeVocab.NEED_BLOCK_HINT_FORMAT % int(f["useful"]) if need \
			else String(gathered["crew_words"]),
		"priority": [] if facts_only or need else JobModel.priority_choices(f["priority"]),
		"priority_word": "" if need else String(HudWorkVocab.WORK_PRIORITY_FACES.get(f["priority"], "")),
		"stepper": {} if facts_only or need else _max_stepper(f)})
	out.append({J.KIND: J.S_NOTES, J.SIDE: 0, "lines": _notes(gathered)})
	out.append({J.KIND: J.S_PAINTING, J.SIDE: 1, "painting": gathered["painting"]})
	out.append({J.KIND: J.S_IMPROVE, J.SIDE: 1, "title": J.IMPROVE, "rows": rows})
	var rows_of_kit := JobModel.kit_rows(gathered, {"offered": kit["all"], "selected": kit["selected"]},
		KitRoster.JOB_HUNT, f["herd"], facts_only, PREFIX)
	var gate: Dictionary = f["gate"]
	var short := HudFormat.join_tooltip_lines([String(gate.get("text", "")), String(kit["shortfall"])])
	if not rows_of_kit.is_empty() or short != "":
		out.append({J.KIND: J.S_KIT, J.SIDE: 1, "title": J.KIT, "rows": rows_of_kit, "short": short})
	var party := _party_section(gathered, facts_only)
	if not party.is_empty():
		out.append(party)
	var who := JobModel.who_section(gathered)
	if not who.is_empty():
		out.append(who)
	return out


## What distance costs, and `Carry it home · Leave it` where it is offered; `{}` with neither.
static func _party_section(gathered: Dictionary, facts_only: bool) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var view: Dictionary = f["party_view"]
	var leave: Dictionary = (gathered["take"]["home"] as Dictionary).get(
		DrawerComposeController.YIELD_MODEL_LEAVE_KILL, {})
	var lines: Array = []
	if not view.is_empty() and not bool(f["leaves_kill"]):
		var state := String(view.get("state", ""))
		var answer: Dictionary = view.get("answer", {})
		if state == ForecastQuery.STATE_PENDING:
			lines.append(JobModel.line(HudComposeVocab.WORK_PARTY_PENDING))
		elif state == ForecastQuery.STATE_FAILED:
			lines.append(JobModel.line(HudComposeVocab.FORECAST_FAILED_FORMAT
				% String(view.get("error", "")), true))
		elif bool(answer.get("posts_a_party", false)) and JobModel.distance_of(gathered, f["band"]) > 0:
			lines.append(JobModel.line(JobModel.far_words(JobModel.distance_of(gathered, f["band"]), answer)))
	if bool(leave.get(DrawerComposeController.LEAVE_KILL_ON, false)):
		var text := String(leave.get(DrawerComposeController.LEAVE_KILL_LINE, ""))
		if text != "":
			lines.append(JobModel.line(text))
	if lines.is_empty() and leave.is_empty():
		return {}
	var choices: Array = []
	if not leave.is_empty():
		var on := bool(leave.get(DrawerComposeController.LEAVE_KILL_ON, false))
		for word_on: Array in [[J.CARRY_HOME, false], [J.LEAVE_IT, true]]:
			choices.append({"word": word_on[0], "chosen": on == bool(word_on[1]), "enabled": not facts_only,
				"tooltip": HudComposeVocab.LEAVE_KILL_TOOLTIP if bool(word_on[1]) else "",
				"meta": JobModel.action(J.OP_LEAVE_KILL, {"on": word_on[1]})})
	return {J.KIND: J.S_PARTY, J.SIDE: 1, "title": J.PARTY, "lines": lines, "choices": choices}


static func _capitalised(text: String) -> String:
	return text if text.is_empty() else text[0].to_upper() + text.substr(1)


static func _notes(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var need: bool = f["needs_hunt"]
	var home: Dictionary = gathered["take"]["home"]
	var model: Dictionary = gathered["take"]["model"]
	var strip: Dictionary = gathered["strip"]
	var chart: Dictionary = f["chart"]
	var lines: Array = []
	if not need:
		var view: Dictionary = f["crew_take_view"]
		match String(view.get("state", ForecastQuery.STATE_PENDING)):
			ForecastQuery.STATE_PENDING:
				lines.append(JobModel.line(HudComposeVocab.HUNT_TAKE_PENDING))
			ForecastQuery.STATE_FAILED:
				lines.append(JobModel.line(HudComposeVocab.FORECAST_FAILED_FORMAT
					% String(view.get("error", "")), true))
	if not (f["gate"] as Dictionary).is_empty():
		lines.append(JobModel.line(String(f["gate"]["text"]), true))
	if String(f["gear_short"]) != "":
		lines.append(JobModel.line(String(f["gear_short"]), true))
	if not need:
		if bool(model.get(DrawerComposeController.YIELD_MODEL_OVERDRAW, false)):
			var over := JobModel.line(HudSelectionVocab.WARN_WORD_TAKING_TOO_MUCH)
			over["tone"] = LookStyle.Tone.INK
			lines.append(over)
		# A managed herd's stock is not the forecast's to limit.
		var limit := "" if bool(f["managed"]) \
			else _limit_words(model.get(DrawerComposeController.YIELD_MODEL_LIMIT, {}))
		if limit != "":
			lines.append(JobModel.line(limit))
		for row: Dictionary in _rows_of(gathered):
			if row.has(SourceForecast.YIELD_ROW_AFTER):
				var account := String(row.get(SourceForecast.YIELD_ROW_ACCOUNT, ""))
				lines.append(JobModel.line(J.SETTLES % [SourceForecast.format_magnitude(
					float(row[SourceForecast.YIELD_ROW_AFTER])), _account_word(account)]))
		for note in home.get(DrawerComposeController.YIELD_MODEL_NOTES, []):
			lines.append(JobModel.line(String(note)))
		var rot := String(home.get(DrawerComposeController.YIELD_MODEL_ROT, ""))
		if rot != "":
			lines.append(JobModel.line(rot, true))
	var teaching: Dictionary = chart.get("teaching_note", {})
	if String(teaching.get("text", "")) != "":
		lines.append(JobModel.line(String(teaching["text"])))
	var hint := HudFormat.floor_hint(float(f["floor"]), SourceForecast.LABOR_KIND_HUNT)
	if hint != "":
		lines.append(JobModel.line(hint))
	if bool(f["migratory"]):
		lines.append(JobModel.line(HudComposeVocab.MOVE_CAMP_HINT))
	var preview: Dictionary = gathered["preview"]
	if not preview.is_empty():
		lines.append(JobModel.line(String(preview["text"]), bool(preview["warn"]), String(preview["tip"])))
	var deal: Dictionary = f["deal"]
	if String(deal["payoff"]) != "":
		var label := String(HudComposeVocab.IMPROVEMENT_PAYOFF_ROW_LABELS.get(deal["rung"], deal["rung"]))
		var keeping: Dictionary = deal["keeping"]
		lines.append(JobModel.line(HudFormat.join_tooltip_lines([
			J.ONCE % [_capitalised(label), deal["payoff"]], String(keeping.get("text", ""))])))
	var keepers := int((f["herd"] as Dictionary).get("herders_needed", 0))
	var drift := ""
	for care: String in gathered["care"]:
		if keepers > 0 and care == V.NEEDS_KEEPERS % keepers:
			lines.append(JobModel.line(J.KEEPING_TAKES_ONE if keepers == 1 else J.KEEPING_TAKES % keepers))
		else:
			drift = care
	for warning in strip.get(WorkStrip.M_WARN_LINES, []):
		lines.append(JobModel.line(String(warning), true))
	for key in [WorkStrip.M_INFO_TIP, WorkStrip.M_RUNG_TIP]:
		if String(strip.get(key, "")) != "":
			lines.append(JobModel.line(String(strip[key])))
	if String(strip.get(WorkStrip.M_HANDS_TO_BENCH, "")) != "":
		lines.append(JobModel.line(String(strip[WorkStrip.M_HANDS_TO_BENCH]), true))
	var row: Dictionary = strip.get(WorkStrip.M_ROW, {})
	if String(row.get("foreign_build", "")) != "":
		lines.append(JobModel.line(String(row["foreign_build"]), true))
	if String(row.get("note", "")) != "":
		lines.append(JobModel.line(String(row["note"]), true))
	# The take's likely range goes with the forecast, not with a row's own figure.
	if String(row.get("muted_note", "")) != "" and not _states_the_row(gathered):
		lines.append(JobModel.line(String(row["muted_note"])))
	return _losing_animals(_said_once(lines), drift, int(f["staffed_crew"]) < maxi(keepers, 1))


## The row's three sentences about losing animals as one. A herd's rung is never lost to the grace that
## counts down here (no animal rung's meter decays), so no `is lost` line stands; the penned rung's
## hover says what the ladder and Feed already show.
static func _losing_animals(lines: Array, drift: String, too_few: bool) -> Array:
	var dropped := Array(HudWorkVocab.WORK_ROW_RUNG_PENNED_TOOLTIP.split("\n"))
	var out: Array = []
	var add_herders := false
	var other_cause := false
	for entry: Dictionary in lines:
		var text := String(entry["text"])
		if dropped.has(text) or _is_rung_loss(text):
			continue
		if text == HudWorkVocab.WORK_ROW_UNDER_HERDED_NOTE:
			add_herders = true
			continue
		other_cause = other_cause or _names_another_cause(text)
		out.append(entry)
	var words := drift.trim_suffix(".")
	if words == "" and add_herders:
		words = J.DRIFTING_NOW
	if words != "":
		# More hands answer it only where there are too few: a shortage of tools or goods has its own sentence.
		var ask := too_few and (add_herders or not other_cause)
		out.append(JobModel.line(J.ADD_HERDERS % words if ask else words + ".", true))
	return out


## A pen short of tools or of a good says so in its own sentence.
static func _names_another_cause(text: String) -> bool:
	return text.begins_with(HudSelectionVocab.BUILD_BLOCKED_MATERIAL_SHORT_LEAD) \
		or text == HudWorkVocab.WORK_ROW_UNDER_HERDED_TOOLS_NOTE \
		or text.begins_with(HudWorkVocab.WORK_ROW_UNDER_HERDED_TOOLS_NAMED_FORMAT.get_slice("%s", 0))


static func _is_rung_loss(text: String) -> bool:
	for format: String in [HudWorkVocab.UNDER_KEPT_LOST_FORMAT, HudWorkVocab.UNDER_KEPT_LOST_ONE_TURN,
			HudWorkVocab.UNDER_KEPT_LOST_NOW]:
		var tail := format.get_slice("%s", 1).get_slice("%d", 0)
		if text.contains(tail):
			return true
	return false


## The take's binding limit in the job's words; `""` where it would print a count of nothing.
static func _limit_words(limit: Dictionary) -> String:
	if limit.is_empty():
		return ""
	var kind := String(limit.get(DrawerComposeController.LIMIT_KIND, ""))
	if kind == "":
		return String(limit["text"])
	var animals := float(limit[DrawerComposeController.LIMIT_ANIMALS])
	var quarry := String(limit[DrawerComposeController.LIMIT_QUARRY])
	var tiny := animals < HudComposeVocab.HUNT_ANIMAL_RATE_MIN_SHOWN
	var face := DetailFormat.animal_rate_face(animals)
	if kind == DrawerComposeController.LIMIT_BY_CREW:
		var noun := String(limit[DrawerComposeController.LIMIT_NOUN])
		if tiny:
			return "" if animals <= 0.0 else J.LIMIT_ONE_EVERY % [noun, quarry, roundi(1.0 / animals)]
		return J.LIMIT_CREW % [noun, face, quarry, String(limit[DrawerComposeController.LIMIT_SPREAD])]
	if tiny:
		return ""
	return (J.LIMIT_BREEDS if kind == DrawerComposeController.LIMIT_BY_GROWTH else J.LIMIT_ROOM) % [face, quarry]


## The row and the strip can state one warning each, and a hover's lines run together: each is said once.
static func _said_once(lines: Array) -> Array:
	var said := {}
	var out: Array = []
	for entry: Dictionary in lines:
		for part: String in String(entry["text"]).split("\n", false):
			var text := part.strip_edges().trim_prefix(SourceForecast.COMPONENT_SEPARATOR.strip_edges()).strip_edges()
			if text == "" or said.has(text):
				continue
			said[text] = true
			var one := entry.duplicate()
			one["text"] = text
			out.append(one)
	return out
