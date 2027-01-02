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
		column[V.FORM] = "priority"
		columns.append(column)
	var improve := JobModel.ladder_column(rows)
	# A pen has a column more than a herd, and its ladder's names are short: the plain improve column keeps it on page one.
	if RungQuotes.is_enclosed(f["herd"], PREFIX):
		improve[V.FORM] = "improve"
		# The narrow column has no line for the price under the name and still its press: hover says it.
		improve["tooltip"] = HudFormat.join_tooltip_lines([String(improve["side"]), String(improve["tooltip"])])
		improve["side"] = ""
		improve.erase("side_short")
	columns.append(improve)
	return JobModel.plain({
		"title": String((gathered["panel"] as Dictionary).get("heading", "")),
		"quiet": _quiet(gathered),
		"verbs": _verbs(f),
		"columns": columns,
		# The picked herd's own facts that no part of the job says.
		"sections": JobModel.written_columns(columns, ["pen"]) \
			+ JobModel.written_columns((gathered["panel"] as Dictionary).get("columns", []), ["herd", "fights"]) \
			+ _sections(gathered, rows, kit, facts_only),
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


static func _rows_of(gathered: Dictionary) -> Array:
	if not _answered(gathered["facts"]):
		return []
	return (gathered["take"]["home"] as Dictionary).get(JobReads.YIELD_MODEL_ROWS, [])


static func _work_row(gathered: Dictionary) -> Dictionary:
	return (gathered["strip"] as Dictionary).get(WorkStrip.M_ROW, {})


## A herd already worked states its own row's published rates, the Work tab's; the forecast answers for a
## new hunt and while the floor is being dragged.
static func _states_the_row(gathered: Dictionary) -> bool:
	var f: Dictionary = gathered["facts"]
	return bool(f["is_working"]) and not bool(f["needs_hunt"]) and not bool(gathered.get("dragging", false)) \
		and bool(_work_row(gathered).get("has_yield", false))


static func has_answer(gathered: Dictionary) -> bool:
	return _states_the_row(gathered) or _answered(gathered["facts"])


## The forecast's caravan brings no food home.
static func _forecast_none_home(gathered: Dictionary) -> bool:
	return JobModel.forecast_none_home(gathered["take"]["home"])


## The goods brought, `[account, value]` in order, only those that bring something.
static func goods_of(gathered: Dictionary) -> Array:
	var all: Array = []
	if _states_the_row(gathered):
		all = JobModel.row_goods(_work_row(gathered))
	elif not _forecast_none_home(gathered):
		all = JobModel.model_goods(_rows_of(gathered))
	return JobModel.bringing(all)


static func no_goods_words(gathered: Dictionary) -> String:
	var f: Dictionary = gathered["facts"]
	var away: bool = _states_the_row(gathered) and (bool(f["past_apron"]) or bool(f["leaves_kill"]))
	return J.NONE_HOME if away or (not _states_the_row(gathered) and _forecast_none_home(gathered)) \
		else J.NOTHING_YET


## False once the forecast says the crew brings nothing home.
static func _arrives(gathered: Dictionary) -> bool:
	return not (has_answer(gathered) and goods_of(gathered).is_empty())


## The crew's main good: the food, else the first of what it brings.
static func take_text(gathered: Dictionary) -> String:
	if not has_answer(gathered):
		return ""
	var goods := goods_of(gathered)
	return no_goods_words(gathered) if goods.is_empty() else JobModel.main_good_words(goods)


## Every good the crew brings, `+4.2 food, +0.6 hide`.
static func goods_text(gathered: Dictionary) -> String:
	if not has_answer(gathered):
		return ""
	var goods := goods_of(gathered)
	return no_goods_words(gathered) if goods.is_empty() else JobModel.goods_words(goods)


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
	var out: Array = [{"text": HudFormat.band_name(band), "from": true,
		"action": JobModel.action(J.OP_BIG, {"section": J.SECTION_WHO}) if several else {}}]
	out.append_array(JobModel.far_quiet(gathered, {}, _arrives(gathered)))
	if bool(f["chief_owned"]):
		out.append({"text": J.LEADER_SENDS % JobModel.leader_says(band, "sends"),
			"tooltip": _hunt_sentence(f, true), "action": JobModel.action(J.OP_ORDER)})
	elif bool(f["is_working"]):
		out.append({"text": J.YOU_SEND})
	if _leaving(f):
		out.append({"text": J.LEAVING})
	for quiet: Dictionary in (gathered["panel"] as Dictionary).get("quiet", []):
		# Dangers, and another people's name, which opens what is known of them.
		if quiet.get("tone", LookStyle.Tone.QUIET) == LookStyle.Tone.DANGER or quiet.has("color"):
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
		var start := {"word": J.START, "action": JobModel.action(J.OP_START)}
		# Nobody idle, and the forecast takes no hand from other work: the order would staff nobody.
		if not bool(f["needs_hunt"]) and int(f["assignable"]) <= 0 and int(f["staffed_crew"]) <= 0:
			start.merge({"enabled": false, "reason": J.NOBODY_FREE, "tooltip": J.NOBODY_FREE}, true)
		out.append(start)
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
			parts["count"] = out
			parts["hands"] = out
			parts["figure"] = str(out)
		parts["side"] = _need_words(gathered)
	else:
		parts["count"] = JobModel.site_count(f, gathered["strip"])
		parts["hands"] = parts["count"]
		parts["figure"] = str(parts["count"])
		parts["side"] = take_text(gathered)
		if not facts_only:
			parts["stepper"] = _max_stepper(f)
	var panel := _panel_column(gathered, PANEL_WORKERS)
	# A leader's note says who sends them, which the heading already does.
	for key in ["tail", "tail_tone", "state"] if facts_only else ["tail", "tail_tone", "state", "note", "note_tone"]:
		if panel.has(key):
			parts[key] = panel[key]
	return JobModel.column("hands", hands_name(f), parts)


static func hands_name(f: Dictionary) -> String:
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
		# On the figure's line, so the kit picker under it stays on screen.
		column.erase("figure")
		column["side"] = J.CANNOT_HURT
		column["side_tone"] = LookStyle.Tone.DANGER
		column["tooltip"] = HudFormat.join_tooltip_lines([String(gate["text"]), String(kit["shortfall"])])
	return column


# ---- improve ----------------------------------------------------------------------

## What the next rung would bring these hands. The Build panel says it at that rung's stop.
static func _deal_words(f: Dictionary) -> String:
	var deal: Dictionary = f["deal"]
	if String(deal["payoff"]) == "":
		return ""
	var label := String(HudComposeVocab.IMPROVEMENT_PAYOFF_ROW_LABELS.get(deal["rung"], deal["rung"]))
	var keeping: Dictionary = deal["keeping"]
	return HudFormat.join_tooltip_lines([
		J.ONCE % [JobModel.capitalised(label), J.WITH_THESE % deal["payoff"]], String(keeping.get("text", ""))])


## The ladder as rows, the pen's next ring under it.
static func improve_rows(gathered: Dictionary) -> Array:
	var herd_row: Dictionary = gathered["facts"]["herd"]
	var strip: Dictionary = gathered["strip"]
	var out := JobModel.ladder_rows(gathered["track"], herd_row, PREFIX, gathered["builders"],
		JobModel.in_flight_verb(strip), String(strip.get(WorkStrip.M_LADDER_TIP, "")),
		int(gathered["facts"]["staffed_crew"]) > 0)
	# A pen that would feed nobody says so before it is ordered.
	for row: Dictionary in out:
		if String(row["verb"]) == SourceForecast.IMPROVEMENT_CORRAL and not bool(row["current"]) \
				and WorkListReads.pen_pays_nothing(herd_row, float(gathered["facts"]["floor"]),
					gathered["facts"]["band"], PREFIX):
			(row["asides"] as Array).append({"text": J.PEN_PAYS_NOTHING, "warn": false})
			row["pays_nothing"] = true
	var next_found := out.any(func(row: Dictionary) -> bool: return bool(row["next"]))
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
	if not JobModel.takes_something(takes):
		var new_posting := not _states_the_row(gathered) and bool((gathered["take"]["home"] as Dictionary).get(
			JobReads.YIELD_MODEL_HOME_RATE, false))
		return {} if words == "" else {J.KIND: J.S_TURNS, J.SIDE: 0,
			"title": J.ONCE_RUNNING if new_posting else J.NEXT_ONE, "sum": "", "values": [], "words": words}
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
	var enclosed := RungQuotes.is_enclosed(f["herd"], PREFIX)
	# A pen with no curve draws no chart, and still says what stands in it.
	var pen_now := J.NOW % SourceForecast.floor_percent(float(chart.get("stock_fraction", _now_fraction(f)))) \
		if enclosed and not bool(chart.get("known", false)) else ""
	out.append({J.KIND: J.S_CHART, J.SIDE: 0, "title": J.STAND,
		"note": J.GROWS % [SourceForecast.format_magnitude(peak), SourceForecast.YIELD_ACCOUNT_FOOD]
			if peak > 0.0 and not enclosed else pen_now,
		"model": chart.duplicate(), "enabled": not facts_only, "value": float(f["floor"]),
		"choices": JobModel.floor_choices(f["floor"], not facts_only, gathered["floor_takes"]),
		"stepper": not facts_only})
	var turns := _turns_section(gathered)
	if not turns.is_empty():
		out.append(turns)
	out.append({J.KIND: J.S_CREW, J.SIDE: 0, "title": hands_name(f),
		"figure": "" if need else str(JobModel.site_count(f, gathered["strip"])),
		"hands": V.NO_HANDS if need else JobModel.site_count(f, gathered["strip"]),
		"take": _need_words(gathered) if need else take_text(gathered),
		"words": HudComposeVocab.NEED_BLOCK_HINT_FORMAT % int(f["useful"]) if need \
			else String(gathered["crew_words"]),
		"clauses": [HudComposeVocab.NEED_BLOCK_HINT_FORMAT % int(f["useful"])] if need \
			else gathered["crew_clauses"],
		"priority": [] if facts_only or need else JobModel.priority_choices(f["priority"]),
		"priority_word": "" if need else String(HudWorkVocab.WORK_PRIORITY_FACES.get(f["priority"], "")),
		"stepper": {} if facts_only or need else _max_stepper(f)})
	out.append({J.KIND: J.S_NOTES, J.SIDE: 0, "lines": _notes(gathered)})
	out.append({J.KIND: J.S_PAINTING, J.SIDE: 1, "painting": gathered["painting"]})
	out.append({J.KIND: J.S_IMPROVE, J.SIDE: 1, "title": J.IMPROVE, "rows": rows, "foot": _deal_words(f)})
	var rows_of_kit := JobModel.kit_rows(gathered, {"offered": kit["all"], "selected": kit["selected"]},
		KitRoster.JOB_HUNT, f["herd"], facts_only, PREFIX)
	var gate: Dictionary = f["gate"]
	var short := HudFormat.join_tooltip_lines([String(gate.get("text", "")), String(kit["shortfall"])])
	if not rows_of_kit.is_empty() or short != "":
		out.append({J.KIND: J.S_KIT, J.SIDE: 1, "title": J.KIT, "rows": rows_of_kit, "short": short,
			# A quarry these hands cannot hurt is danger; kit short of the crew is a note.
			"blocked": not gate.is_empty()})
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
		JobReads.YIELD_MODEL_LEAVE_KILL, {})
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
			lines.append(JobModel.line(JobModel.far_words(JobModel.distance_of(gathered, f["band"]), answer,
				_arrives(gathered))))
	if bool(leave.get(JobReads.LEAVE_KILL_ON, false)):
		var text := String(leave.get(JobReads.LEAVE_KILL_LINE, ""))
		if text != "":
			lines.append(JobModel.line(text))
	if lines.is_empty() and leave.is_empty():
		return {}
	var choices: Array = []
	if not leave.is_empty():
		var on := bool(leave.get(JobReads.LEAVE_KILL_ON, false))
		for word_on: Array in [[J.CARRY_HOME, false], [J.LEAVE_IT, true]]:
			choices.append({"word": word_on[0], "chosen": on == bool(word_on[1]), "enabled": not facts_only,
				"tooltip": HudComposeVocab.LEAVE_KILL_TOOLTIP if bool(word_on[1]) else "",
				"meta": JobModel.action(J.OP_LEAVE_KILL, {"on": word_on[1]})})
	return {J.KIND: J.S_PARTY, J.SIDE: 1, "title": J.PARTY, "lines": lines, "choices": choices}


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
	if String(f["gear_short"]) != "":
		lines.append(JobModel.line(String(f["gear_short"]), true).merged({"gear": true}))
	if not need:
		if bool(model.get(JobReads.YIELD_MODEL_OVERDRAW, false)):
			var over := JobModel.line(HudSelectionVocab.WARN_WORD_TAKING_TOO_MUCH)
			over["tone"] = LookStyle.Tone.INK
			lines.append(over)
		# A managed herd's stock is not the forecast's to limit.
		var limit := "" if bool(f["managed"]) \
			else _limit_words(model.get(JobReads.YIELD_MODEL_LIMIT, {}))
		if limit != "":
			lines.append(JobModel.line(limit))
		for row: Dictionary in _rows_of(gathered):
			if row.has(SourceForecast.YIELD_ROW_AFTER):
				var account := String(row.get(SourceForecast.YIELD_ROW_ACCOUNT, ""))
				lines.append(JobModel.settles(float(row[SourceForecast.YIELD_ROW_AFTER]),
					JobModel.account_word(account)))
		for note in home.get(JobReads.YIELD_MODEL_NOTES, []):
			lines.append(JobModel.line(String(note)))
		var rot := String(home.get(JobReads.YIELD_MODEL_ROT, ""))
		if rot != "":
			lines.append(JobModel.line(rot, true))
	var teaching: Dictionary = chart.get("teaching_note", {})
	if String(teaching.get("text", "")) != "":
		lines.append(JobModel.line(String(teaching["text"])))
	if bool(f["migratory"]):
		lines.append(JobModel.line(HudComposeVocab.MOVE_CAMP_HINT))
	var preview: Dictionary = gathered["preview"]
	if not preview.is_empty():
		lines.append(JobModel.line(String(preview["text"]), bool(preview["warn"]), String(preview["tip"])))
	var keepers := int((f["herd"] as Dictionary).get("herders_needed", 0))
	var drift := ""
	for care: String in gathered["care"]:
		if keepers > 0 and care == V.NEEDS_KEEPERS % keepers:
			lines.append(JobModel.line(J.KEEPING_TAKES_ONE if keepers == 1 else J.KEEPING_TAKES % keepers))
		else:
			drift = care
	for warning in strip.get(WorkStrip.M_WARN_LINES, []):
		lines.append(JobModel.warn_line(String(warning), strip))
	for key in [WorkStrip.M_INFO_TIP, WorkStrip.M_RUNG_TIP]:
		if String(strip.get(key, "")) != "":
			lines.append(JobModel.line(String(strip[key])))
	if String(strip.get(WorkStrip.M_HANDS_TO_BENCH, "")) != "":
		lines.append(JobModel.line(String(strip[WorkStrip.M_HANDS_TO_BENCH]), true))
	var row: Dictionary = strip.get(WorkStrip.M_ROW, {})
	if String(row.get("foreign_build", "")) != "":
		lines.append(JobModel.foreign_line(row))
	if String(row.get("note", "")) != "":
		lines.append(JobModel.line(String(row["note"]), true))
	# The take's likely range goes with the forecast, not with a row's own figure.
	if String(row.get("muted_note", "")) != "" and not _states_the_row(gathered):
		lines.append(JobModel.line(String(row["muted_note"])))
	return _losing_animals(JobModel.said_once(lines), drift, int(f["staffed_crew"]) < maxi(keepers, 1))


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
		if dropped.has(text) or JobModel.is_rung_loss(text):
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


## The take's binding limit in the job's words; `""` where it would print a count of nothing.
static func _limit_words(limit: Dictionary) -> String:
	if limit.is_empty():
		return ""
	var kind := String(limit.get(JobReadsHunt.LIMIT_KIND, ""))
	if kind == "":
		return String(limit["text"])
	var animals := float(limit[JobReadsHunt.LIMIT_ANIMALS])
	var quarry := String(limit[JobReadsHunt.LIMIT_QUARRY])
	var tiny := animals < HudComposeVocab.HUNT_ANIMAL_RATE_MIN_SHOWN
	var face := DetailFormat.animal_rate_face(animals)
	if kind == JobReadsHunt.LIMIT_BY_CREW:
		var noun := String(limit[JobReadsHunt.LIMIT_NOUN])
		if tiny:
			return "" if animals <= 0.0 else J.LIMIT_ONE_EVERY % [noun, quarry, roundi(1.0 / animals)]
		return J.LIMIT_CREW % [noun, face, quarry, String(limit[JobReadsHunt.LIMIT_SPREAD])]
	if tiny:
		return ""
	return (J.LIMIT_BREEDS if kind == JobReadsHunt.LIMIT_BY_GROWTH else J.LIMIT_ROOM) % [face, quarry]
