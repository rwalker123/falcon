class_name JobModel
extends RefCounted

## **What one job says**, data in and a Dictionary out: no nodes. `gathered` is what `JobController`
## read; the answer is `{title, quiet, verbs, columns, sections}`. `columns` are `LandPanelModel` columns;
## `sections` is the big view, each `{kind, side, ...}` with `side` 0 the left column and 1 the right.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")


static func action(op: String, extra: Dictionary = {}) -> Dictionary:
	var out := {V.ACTION: V.ACT_JOB, J.OP: op}
	out.merge(extra)
	return out


## `gathered`: `facts` (`deposit_facts`), `take` (`deposit_yield`), `strip` (`WorkStrip` model), `track`
## (`RungLadder.deposit_track` rows), `deal` (the next rung's take, `""` for none), `preview`, `bands`,
## `items` (item display names), `ground`, `ladder_name`.
static func deposit(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var deposit: Dictionary = f["deposit"]
	var material: String = f["material"]
	var band: Dictionary = f["band"]
	var facts_only: bool = f["row_is_chiefs"]
	var chart: Dictionary = f["chart"]
	var take := take_of(gathered["take"], material, f["party_view"])
	var kit := _kit(gathered)
	var columns := [
		_hands_column(gathered, take, facts_only),
		_stand_column(f, chart, facts_only),
		kit_column(kit, facts_only),
		priority_column(f, facts_only),
		_improve_column(gathered),
	]
	return plain({
		"title": material.capitalize(),
		"quiet": _quiet(gathered),
		"verbs": _verbs(f),
		"columns": columns,
		"sections": _sections(gathered, take, kit, facts_only),
	})


## A job says `a turn` and `about`, never `/turn` or `≈`: every string of a model, reworded.
static func plain(value: Variant) -> Variant:
	if value is String:
		var said := value as String
		if said.ends_with(J.UPKEEP_TAIL):
			said = said.trim_suffix(J.UPKEEP_TAIL).replace(J.PRICE_JOIN, J.THEN_JOIN) + J.PER_TURN
		return said.replace(J.ABOUT_GLYPH + " ", J.ABOUT).replace(J.ABOUT_GLYPH, J.ABOUT) \
			.replace(" " + J.PER_TURN, " " + J.A_TURN).replace(J.PER_TURN, " " + J.A_TURN)
	if value is Dictionary:
		var table: Dictionary = (value as Dictionary).duplicate()
		for key in table:
			table[key] = plain(table[key])
		return table
	if value is Array:
		var list: Array = (value as Array).duplicate()
		for index in list.size():
			list[index] = plain(list[index])
		return list
	return value


static func number(value: float) -> String:
	return DetailFormat.format_trimmed(value, HudDepositVocab.CARD_STOCK_DECIMALS)


## The take a turn as `{text, value, note}`; `note` says why there is none.
## Past the band's reach the figure is what reaches home; nothing is said until that is answered.
static func take_of(take: Dictionary, material: String, party_view: Dictionary) -> Dictionary:
	var home: Dictionary = take["home"]
	if not party_view.is_empty() and String(party_view.get("state", "")) != ForecastQuery.STATE_READY:
		return {"text": "", "value": -1.0, "note": "", "overdraw": false}
	for row_variant in home.get(JobReads.YIELD_MODEL_ROWS, []):
		var row: Dictionary = row_variant
		if String(row.get(SourceForecast.YIELD_ROW_ACCOUNT, "")) == material:
			var value := float(row.get(SourceForecast.YIELD_ROW_VALUE, 0.0))
			var text := J.TAKE % [SourceForecast.format_magnitude(value), material]
			if bool(home.get(JobReads.YIELD_MODEL_HOME_RATE, false)):
				if value <= 0.0:
					text = J.NONE_HOME
				elif SourceForecast.format_magnitude(value) == SourceForecast.format_magnitude(0.0):
					text = J.UNDER_TAKE % material
			return {"text": text, "value": value,
				"note": "", "overdraw": bool(home.get(JobReads.YIELD_MODEL_OVERDRAW, false))}
	var notes: Array = home.get(JobReads.YIELD_MODEL_NOTES, [])
	return {"text": "", "value": -1.0, "note": "" if notes.is_empty() else String(notes[0]),
		"overdraw": false}


# ---- the goods ----------------------------------------------------------------

static func account_word(account: String) -> String:
	if account == SourceForecast.YIELD_ACCOUNT_FOOD or account == SourceForecast.YIELD_ACCOUNT_FODDER:
		return account
	return HudLoadoutVocab.material_label(account).to_lower()


## One good a crew brings: `{id, name, amount}`.
static func good(id: String, amount: float) -> Dictionary:
	return {"id": id, "name": account_word(id), "amount": amount}


## A work row's published rates as goods.
static func row_goods(work: Dictionary) -> Array:
	var out: Array = [good(SourceForecast.YIELD_ACCOUNT_FOOD, float(work.get("rate", 0.0))),
		good(SourceForecast.YIELD_ACCOUNT_FODDER, float(work.get("fodder_rate", 0.0)))]
	for material: Dictionary in work.get("material_rows", []):
		out.append(good(String(material.get(SourceForecast.MATERIAL_PAYOFF_ID_KEY, "")),
			float(material.get(SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY, 0.0))))
	return out


## A forecast's yield rows as goods.
static func model_goods(rows: Array) -> Array:
	return rows.map(func(row: Dictionary) -> Dictionary:
		return good(String(row.get(SourceForecast.YIELD_ROW_ACCOUNT, "")),
			float(row.get(SourceForecast.YIELD_ROW_VALUE, 0.0))))


static func bringing(goods: Array) -> Array:
	return goods.filter(func(one: Dictionary) -> bool: return float(one["amount"]) > 0.0)


## How much of a good, without its name.
static func good_figure(one: Dictionary) -> String:
	var value := float(one["amount"])
	if SourceForecast.format_magnitude(value) == SourceForecast.format_magnitude(0.0):
		return J.UNDER_FIGURE
	return J.TAKE_FIGURE % SourceForecast.format_magnitude(value)


static func good_words(one: Dictionary) -> String:
	return "%s %s" % [good_figure(one), one["name"]]


static func main_good_words(goods: Array) -> String:
	for one: Dictionary in goods:
		if String(one["id"]) == SourceForecast.YIELD_ACCOUNT_FOOD:
			return good_words(one)
	return good_words(goods[0])


static func goods_words(goods: Array) -> String:
	return ", ".join(PackedStringArray(goods.map(func(one: Dictionary) -> String: return good_words(one))))


## The forecast's caravan brings no food home.
static func forecast_none_home(home: Dictionary) -> bool:
	if not bool(home.get(JobReads.YIELD_MODEL_HOME_RATE, false)):
		return false
	for row: Dictionary in home.get(JobReads.YIELD_MODEL_ROWS, []):
		if String(row.get(SourceForecast.YIELD_ROW_ACCOUNT, "")) == SourceForecast.YIELD_ACCOUNT_FOOD:
			return float(row.get(SourceForecast.YIELD_ROW_VALUE, 0.0)) <= 0.0
	return false


static func capitalised(text: String) -> String:
	return text if text.is_empty() else text[0].to_upper() + text.substr(1)


## Two producers can state one warning each, and a hover's lines run together: each is said once.
static func said_once(lines: Array) -> Array:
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


# ---- a source's ladder ----------------------------------------------------------

## `RungLadder.track` rows of a herd or a patch as `{name, current, cost, verb, word, building, next,
## pays, tooltip, asides}`.
## `in_flight` is the verb being built, which that rung offers to cancel; `build_tip` is its hover's
## builders and turns.
static func ladder_rows(track: Array, source: Dictionary, prefix: String, builders: Dictionary,
		in_flight: String = "", build_tip: String = "", hands: bool = false) -> Array:
	var out: Array = []
	var next_found := false
	for row: Dictionary in track:
		var state := String(row.get(RungLadder.ROW_STATE_KEY, ""))
		var verb := String(row.get(RungLadder.ROW_IMPROVEMENT_KEY, ""))
		var current := state == RungLadder.STATE_STANDING
		var building := bool(row.get(RungLadder.ROW_ROUTE_BUILDING_KEY, false)) \
				or (in_flight != "" and verb == in_flight and not current)
		var cost := RungLadder.row_face(row)
		if current:
			cost = J.NOW_WORD
		elif state == RungLadder.STATE_BANKED:
			cost = J.DONE_WORD
		elif state == RungLadder.STATE_LOCKED:
			cost = locked_words(row, hands)
		var word := ""
		if building:
			word = J.CANCEL
		elif bool(row.get(RungLadder.ROW_SELECTABLE_KEY, false)):
			word = J.BUILD
		var tips: Array[String] = [String(row.get(RungLadder.ROW_TOOLTIP_KEY, ""))]
		if building:
			tips.append(build_tip)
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
				else rung_name(verb, source, prefix),
			"current": current, "cost": cost, "verb": verb, "word": word, "building": building,
			"next": is_next, "pays": "", "state": state, "rung": String(row.get(RungLadder.ROW_RUNG_KEY, "")),
			"never": bool(row.get(RungLadder.ROW_NEVER_KEY, false)),
			"tooltip": HudFormat.join_tooltip_lines(tips), "asides": asides})
	return out


## A locked ladder row's reason as it is said beside a shut button.
static func locked_words(row: Dictionary, hands: bool) -> String:
	var short := String(row.get(RungLadder.ROW_BLOCKER_KEY, ""))
	var said := blocker_words(short, hands)
	return String(row.get(RungLadder.ROW_WHY_KEY, short)) if said == short else said


## A locked rung's bare reason, with no lock mark. The crew gate says nothing where hands are on the job.
static func blocker_words(words: String, hands: bool) -> String:
	if words != HudTileVocab.GATE_SHORT_NO_CREW and words != HudDepositVocab.DEPOSIT_IDLE_WORD:
		return words
	return "" if hands else J.NEEDS_HANDS


## A rung under its own published name, which every surface of the panel and the job says.
static func rung_name(verb: String, source: Dictionary, prefix: String) -> String:
	var quote := RungQuotes.quote_of_verb(source, prefix, verb)
	return DetailFormat.rung_badge_word(verb, source, prefix) if quote.is_empty() else RungQuotes.name_of(quote)


## A chart of nothing but 0 is not drawn.
static func takes_something(takes: Array) -> bool:
	return takes.any(func(value: float) -> bool: return value > 0.0)


## The verb of the work row's build, else of the build declared on a source nobody works.
static func in_flight_verb(strip: Dictionary) -> String:
	var verb := String((strip.get(WorkStrip.M_ROW, {}) as Dictionary).get("improvement", ""))
	var declared := bool(strip.get(WorkStrip.M_LADDER_DECLARED, false)) and String(
		strip.get(WorkStrip.M_LADDER_KIND, "")) in [WorkStrip.LADDER_BUILDING, WorkStrip.LADDER_STALLED]
	return verb if verb != "" or not declared else String(strip.get(WorkStrip.M_LADDER_MARK, ""))


## A site's crew figure: everyone on a source the band works, builders too, as the Work tab counts it.
static func site_count(f: Dictionary, strip: Dictionary) -> int:
	var row: Dictionary = strip.get(WorkStrip.M_ROW, {})
	var builders := int(row.get(WorkStrip.ROW_BUILDERS_KEY, 0)) if bool(f["is_working"]) else 0
	return HudWorkVocab.site_crew(int(f["staffed_crew"]), builders)


static func ladder_column(rows: Array) -> Dictionary:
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
		# A countdown that does not fit beside the name drops its hedge rather than take a line.
		if String(parts["side"]).begins_with(J.ESTIMATE_GLYPH):
			parts["side_short"] = String(parts["side"]).trim_prefix(J.ESTIMATE_GLYPH)
		var out := column("improve", J.IMPROVE, parts)
		out[V.FORM] = V.FORM_LADDER
		return out
	return column("improve", J.IMPROVE, {"side": J.NO_NEXT})


static func row_action(row: Dictionary) -> Dictionary:
	var op := String(row.get("op", J.OP_CANCEL if bool(row["building"]) else J.OP_BUILD))
	return action(op, {"verb": row["verb"]})


## A countdown line: `Tended patch is lost in 3 turns.`
static func is_rung_loss(text: String) -> bool:
	for format: String in [HudWorkVocab.UNDER_KEPT_LOST_FORMAT, HudWorkVocab.UNDER_KEPT_LOST_ONE_TURN,
			HudWorkVocab.UNDER_KEPT_LOST_NOW]:
		var tail := format.get_slice("%s", 1).get_slice("%d", 0)
		if text.contains(tail):
			return true
	return false


## False once the forecast says a working's crew brings none of its material home.
static func deposit_arrives(gathered: Dictionary) -> bool:
	var f: Dictionary = gathered["facts"]
	return take_of(gathered["take"], String(f.get("material", "")), f.get("party_view", {}))["value"] != 0.0


# ---- who goes -----------------------------------------------------------------

## `From ‹ band ›` beside the button that starts a job: `{value, under, prev, next, open, widest}`.
## The bands closest first, ties by name, then the tribes; the arrows step through them and wrap.
static func from_of(gathered: Dictionary) -> Dictionary:
	var facts: Dictionary = gathered["facts"]
	var chosen_entity := int((facts.get("band", {}) as Dictionary).get("entity", -1))
	var rows: Array = []
	if facts.has("who"):
		rows = (facts["who"] as Array).duplicate()
	else:
		for row: Dictionary in gathered.get("bands", []):
			rows.append(row.merged({"chosen": int(row["entity"]) == chosen_entity,
				"action": action(J.OP_BAND, {"entity": row["entity"]})}))
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var first := _from_rank(a)
		var second := _from_rank(b)
		return String(a["name"]) < String(b["name"]) if first == second else first < second)
	var at := -1
	for index in rows.size():
		if bool(rows[index]["chosen"]):
			at = index
	var value := String(facts.get("who_name", ""))
	if value == "":
		value = String(rows[at]["name"]).strip_edges() if at >= 0 else HudFormat.band_name(facts.get("band", {}))
	var under := PackedStringArray()
	if at >= 0:
		var taken := String((gathered.get("preview", {}) as Dictionary).get("short", ""))
		var takes := taken != "" and int(rows[at]["idle"]) <= 0
		under.append(taken if takes else J.FREE % int(rows[at]["idle"]))
		var distance := int(rows[at].get("distance", -1))
		if distance >= 0:
			var far := J.HERE if distance == 0 else J.FAR % distance_words(distance)
			# How far stands ahead of what is taken: after it, it reads as where the work is.
			under.insert(0 if takes else under.size(), far)
	var several := rows.size() > 1
	return {"value": value, "under": J.CLAUSE_JOIN.join(under),
		"prev": rows[posmod(at - 1 if at >= 0 else -1, rows.size())]["action"] if several else {},
		"next": rows[posmod(at + 1, rows.size())]["action"] if several else {},
		"open": action(J.OP_BIG, {"section": J.SECTION_WHO}) if several else {},
		"widest": rows.map(func(row: Dictionary) -> String: return String(row["name"]).strip_edges()) + [value]}


## Bands by distance, one whose distance nobody knows after them, and tribes last.
static func _from_rank(row: Dictionary) -> int:
	if String((row["action"] as Dictionary).get(J.OP, "")) == J.OP_TRIBE:
		return J.FROM_TRIBE_RANK
	var distance := int(row.get("distance", -1))
	return distance if distance >= 0 else J.FROM_UNKNOWN_RANK


# ---- heading ------------------------------------------------------------------

static func _quiet(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var band: Dictionary = f["band"]
	var out: Array = [{"text": String(gathered["ground"]), "action": action(J.OP_BACK)}]
	var several: bool = (gathered["bands"] as Array).size() > 1
	out.append({"text": HudFormat.band_name(band), "from": true,
		"action": action(J.OP_BIG, {"section": J.SECTION_WHO}) if several else {}})
	out.append_array(far_quiet(gathered, {}, deposit_arrives(gathered)))
	if bool(f["chief_owned"]):
		var chiefs := bool(f["row_is_chiefs"])
		out.append({"text": J.LEADER_SENDS % leader_says(band, "sends") if chiefs \
			else J.LEADER_KEEPS % [leader_says(band, "keeps"), f["material"]],
			"tooltip": _stand_sentence(f, true) if chiefs else "",
			"action": action(J.OP_ORDER)})
	elif bool(f["is_working"]):
		out.append({"text": J.YOU_SEND})
	return out


## "the elders send" mid-line; a chief keeps the capital of their name.
static func leader_says(band: Dictionary, verb: String) -> String:
	var words := HudOrdersVocab.who_verb(band, verb)
	return LandPanelModel.lower_first(words) if HudOrdersVocab.is_council(band) else words


static func _verbs(f: Dictionary) -> Array:
	var band: Dictionary = f["band"]
	if bool(f["row_is_chiefs"]):
		return [{"word": J.CREW_YOURSELF, "tooltip": _stand_sentence(f, true), "action": action(J.OP_RELEASE)}]
	var out: Array = []
	if bool(f["chief_owned"]) and bool(f["has_row"]):
		out.append({"word": J.LET_LEADER % HudOrdersVocab.who_lower(band), "tooltip": _stand_sentence(f, false),
			"action": action(J.OP_CLAIM)})
	if bool(f["is_working"]):
		out.append({"word": J.STOP, "action": action(J.OP_STOP)})
	else:
		out.append({"word": J.START, "action": action(J.OP_START)})
	return out


## A working's order is the material's.
static func _stand_sentence(f: Dictionary, chiefs: bool) -> String:
	return BandOrdersSheets.row_sentence(f["band"], String(f["material"]), HudConst.LABOR_KIND_EXTRACT, chiefs)


# ---- panel columns ---------------------------------------------------------------

static func column(id: String, name: String, parts: Dictionary) -> Dictionary:
	parts["align_foot"] = true
	parts[V.FORM] = id
	return LandPanelModel.column(id, name, parts)


static func max_stepper(f: Dictionary) -> Dictionary:
	return stepper(f["max"], 0 if bool(f["offers_floor"]) else HudDepositVocab.DIG_CREW_MIN,
		int((f["band"] as Dictionary).get("working_age", 0)))


static func stepper(value: int, floor_workers: int, upper: int) -> Dictionary:
	return {"value": value, "can_lower": value > floor_workers, "can_raise": value < upper,
		"action": action(J.OP_MAX, {"value": value, "floor": floor_workers, "upper": upper})}


static func _hands_column(gathered: Dictionary, take: Dictionary, facts_only: bool) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var strip: Dictionary = gathered["strip"]
	var preview: Dictionary = gathered["preview"]
	var tips: Array[String] = [HudDepositVocab.CARD_CREW_HINT]
	# The staffing preview is a sentence: the big view's note, and here only on hover.
	if not preview.is_empty():
		tips.append(String(preview["text"]))
		tips.append(String(preview["tip"]))
	var words := String(gathered["crew_words"])
	if words != "":
		tips.append(words)
	if String(take["note"]) != "":
		tips.append(String(take["note"]))
	var count := site_count(f, gathered["strip"])
	var parts := {"count": count, "hands": count, "figure": str(count), "side": String(take["text"]),
		"tooltip": HudFormat.join_tooltip_lines(tips)}
	if not facts_only:
		parts["stepper"] = max_stepper(f)
	return column("hands", J.HANDS, parts)


static func floor_choices(floor_value: float, enabled: bool, takes: Dictionary = {}) -> Array:
	var out: Array = []
	for preset_variant in SourceForecast.FLOOR_PRESETS:
		var preset := String(preset_variant)
		var value := SourceForecast.floor_for_preset(preset)
		out.append({"word": J.FLOOR_WORDS.get(preset, preset.capitalize()),
			"chosen": SourceForecast.floor_percent(value) == SourceForecast.floor_percent(floor_value),
			"enabled": enabled, "tooltip": String(takes.get(preset, "")),
			"meta": action(J.OP_FLOOR, {"value": value, "committed": true})})
	return out


static func _stand_column(f: Dictionary, chart: Dictionary, facts_only: bool) -> Dictionary:
	var deposit: Dictionary = f["deposit"]
	var capacity := HudDepositVocab.capacity_of(deposit)
	if not bool(f["offers_floor"]):
		var reachable := HudDepositVocab.reachable_of(deposit)
		var runway := HudDepositVocab.runway_aside(deposit, f["working_row"])
		return column("stand", J.LEFT, {
			"figure": number(HudDepositVocab.stock_of(deposit)), "side": J.STOCK_OF % number(capacity),
			"bar": LandPanelModel.bar(reachable, capacity), "note": "",
			"tooltip": HudFormat.join_tooltip_lines([J.IN_REACH % number(reachable), runway]),
		})
	var floor_value: float = f["floor"]
	var now := HudDepositVocab.stock_of(deposit) / capacity if capacity > 0.0 else 0.0
	var parts := {
		"figure": J.LEAVE_PERCENT % SourceForecast.floor_percent(floor_value),
		"side": J.NOW % SourceForecast.floor_percent(now),
		"bar": LandPanelModel.bar(now, 1.0, floor_value),
		"tooltip": HudFormat.join_tooltip_lines([String(_step_limit(f).get("words", "")),
			HudFormat.floor_hint(floor_value, HudConst.LABOR_KIND_EXTRACT, f["material"])]),
	}
	if not facts_only:
		parts["choices"] = floor_choices(floor_value, true)
		parts["drag"] = action(J.OP_FLOOR)
	return column("stand", J.STAND, parts)


## Where the standing step cannot reach as deep as the player's setting: `{floor, words}`, else `{}`.
static func _step_limit(f: Dictionary) -> Dictionary:
	if not bool(f["offers_floor"]):
		return {}
	var deposit: Dictionary = f["deposit"]
	var setting: float = f["floor"]
	var limit := HudDepositVocab.composed_floor(deposit, setting)
	if SourceForecast.floor_percent(limit) <= SourceForecast.floor_percent(setting):
		return {}
	var step := HudDepositVocab.catalog_display_name(HudDepositVocab.ladder_entry_of(f["ladder"],
		HudDepositVocab.rung_of(deposit)))
	return {"floor": limit, "words": J.LIMIT % [LandPanelModel.lower_first(step), SourceForecast.floor_percent(limit)]}


## The chart's model at the player's own setting, with the step's limit beside it.
static func _dial_model(f: Dictionary) -> Dictionary:
	var model: Dictionary = (f["chart"] as Dictionary).duplicate()
	model["floor"] = f["floor"]
	var limit := _step_limit(f)
	if not limit.is_empty():
		model[JobFloorChart.LIMIT_FLOOR] = limit["floor"]
		model[JobFloorChart.LIMIT_WORDS] = limit["words"]
	return model


## The chosen kit and how many of the crew it outfits.
static func _kit(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var offered := KitRoster.kits_for_job(f["kits"], KitRoster.JOB_EXTRACT)
	var selected := KitRoster.kit_by_id(offered, f["kit_id"])
	var cover := KitRoster.coverage(selected, f["band"], KitRoster.JOB_EXTRACT, f["staffed_crew"],
		f["working_row"])
	return {
		"offered": offered, "selected": selected, "cover": cover,
		"shortfall": KitRoster.shortfall_line(f["kits"], selected, f["band"], KitRoster.JOB_EXTRACT,
			f["staffed_crew"], f["working_row"]),
		"name": KitRoster.kit_display_name(selected) if not selected.is_empty() else J.NO_KIT,
	}


## `kit` is `{offered, selected, cover, shortfall, name}`.
static func kit_column(kit: Dictionary, facts_only: bool) -> Dictionary:
	var offered: Array = kit["offered"]
	var cover: Dictionary = kit["cover"]
	var parts := {"tooltip": String(kit["shortfall"])}
	if not cover.is_empty():
		var held := int(cover[KitRoster.COVERAGE_HELD])
		var crew := int(cover[KitRoster.COVERAGE_CREW])
		parts["figure"] = str(held)
		parts["side"] = J.EQUIPPED % crew
		if held < crew:
			parts["figure_tone"] = LookStyle.Tone.DANGER
			parts["side_tone"] = LookStyle.Tone.DANGER
	if facts_only:
		if not parts.has("figure"):
			parts["side"] = String(kit["name"])
	else:
		var index := offered.find(kit["selected"])
		var ids: Array = []
		for entry_variant in offered:
			ids.append(String((entry_variant as Dictionary).get(KitRoster.KIT_ID_KEY, "")))
		# The column is already titled Kit; `No kit` keeps its words.
		var label := String(kit["name"])
		if label != J.NO_KIT:
			label = label.trim_suffix(J.KIT_SUFFIX)
		parts["pick"] = {"label": label, "can_step": offered.size() > 1, "can_open": true,
			"prev": action(J.OP_KIT_STEP, {"ids": ids, "index": index, "direction": -1}),
			"next": action(J.OP_KIT_STEP, {"ids": ids, "index": index, "direction": 1}),
			"open": action(J.OP_BIG), "tooltip": String(kit["shortfall"])}
	return column("kit", J.KIT, parts)


## The panel columns named by `ids`, written out at the head of a big view that says them nowhere else.
static func written_columns(columns: Array, ids: Array) -> Array:
	var out: Array = []
	for panel_column: Dictionary in columns:
		if not ids.has(panel_column["id"]):
			continue
		var said := panel_column.duplicate()
		said["tooltip"] = ""
		said["links"] = []
		said["name_action"] = {}
		var section := JobModelAbout.section_of(said)
		section[J.SIDE] = 0
		out.append(section)
	return out


static func priority_choices(current: String) -> Array:
	var out: Array = []
	for level: String in J.PRIORITY_ORDER:
		out.append({"word": HudWorkVocab.WORK_PRIORITY_FACES[level], "chosen": level == current,
			"enabled": true, "tooltip": HudWorkVocab.WORK_PRIORITY_HINT,
			"meta": action(J.OP_PRIORITY, {"level": level})})
	return out


static func priority_column(f: Dictionary, facts_only: bool) -> Dictionary:
	var parts := {"tooltip": HudWorkVocab.WORK_PRIORITY_HINT}
	if facts_only:
		parts["side"] = String(HudWorkVocab.WORK_PRIORITY_FACES.get(f["priority"], ""))
	else:
		parts["choices"] = priority_choices(f["priority"])
	return column("priority", J.PRIORITY, parts)


## A working's rows where nothing is composed on it yet: its ladder alone.
static func deposit_rows(track: Array) -> Array:
	return improve_rows({"facts": {"next_entry": {}, "staffed_crew": HudTileVocab.CREW_DEFAULT},
		"track": track, "deal": ""})


## The track as `{name, current, pays, cost, verb, word, tooltip, asides}` rows.
static func improve_rows(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var next_rung := HudDepositVocab.catalog_rung_key(f["next_entry"]) if not (f["next_entry"] as Dictionary).is_empty() else ""
	var out: Array = []
	for row_variant in gathered["track"]:
		var row: Dictionary = row_variant
		var state := String(row.get(RungLadder.ROW_STATE_KEY, ""))
		var current := state == RungLadder.STATE_STANDING
		var building := bool(row.get(RungLadder.ROW_ROUTE_BUILDING_KEY, false))
		var open := bool(row.get(RungLadder.ROW_SELECTABLE_KEY, false))
		var cost := String(row.get(RungLadder.ROW_FACE_KEY, ""))
		if current:
			cost = J.NOW_WORD
		elif state == RungLadder.STATE_BANKED:
			cost = J.DONE_WORD
		elif state == RungLadder.STATE_LOCKED:
			cost = locked_words(row, int(f["staffed_crew"]) > 0)
		var word := ""
		if building:
			word = J.CANCEL
		elif open:
			word = J.BUILD
		var tips: Array[String] = [String(row.get(RungLadder.ROW_TOOLTIP_KEY, ""))]
		if String(row.get(RungLadder.ROW_RUNG_KEY, "")) == next_rung and String(gathered["deal"]) != "":
			tips.append(HudDepositVocab.deal_label(f["next_entry"]))
		var asides: Array = []
		for key in [RungLadder.ROW_BUILD_ASIDES_KEY, RungLadder.ROW_HOLD_ASIDES_KEY]:
			for aside_variant in row.get(key, []):
				var aside: Dictionary = aside_variant
				asides.append({"text": String(aside.get(RungLadder.RUNG_ASIDE_TEXT_KEY, "")),
					"warn": bool(aside.get(RungLadder.RUNG_ASIDE_WARN_KEY, false))})
		out.append({"name": String(row.get(RungLadder.ROW_NAME_KEY, "")), "current": current,
			"pays": String(gathered["deal"]) if String(row.get(RungLadder.ROW_RUNG_KEY, "")) == next_rung else "",
			"cost": cost, "verb": String(row.get(RungLadder.ROW_IMPROVEMENT_KEY, "")), "word": word,
			"building": building, "next": String(row.get(RungLadder.ROW_RUNG_KEY, "")) == next_rung,
			"state": state, "rung": String(row.get(RungLadder.ROW_RUNG_KEY, "")),
			"tooltip": HudFormat.join_tooltip_lines(tips), "asides": asides})
	return out


static func _improve_column(gathered: Dictionary) -> Dictionary:
	var rows := improve_rows(gathered)
	for row: Dictionary in rows:
		if not bool(row["next"]):
			continue
		var parts := {"figure": String(row["name"]), "side": String(row["cost"]),
			"tooltip": HudFormat.join_tooltip_lines([String(row["pays"]), String(row["tooltip"])])}
		for aside: Dictionary in row["asides"]:
			if bool(aside["warn"]):
				parts["note"] = String(aside["text"])
				parts["note_tone"] = LookStyle.Tone.DANGER
		if bool(row.get("pays_nothing", false)) and not parts.has("note"):
			parts["note"] = J.PEN_PAYS_NOTHING
			parts["note_tone"] = LookStyle.Tone.QUIET
		if String(row["word"]) != "":
			var op := J.OP_CANCEL if bool(row["building"]) else J.OP_BUILD
			parts["links"] = [{"text": String(row["word"]), "tooltip": String(row["tooltip"]),
				"action": action(op, {"verb": row["verb"]})}]
		return column("improve", J.IMPROVE, parts)
	return column("improve", J.IMPROVE, {"side": J.NO_NEXT})


# ---- the big view -------------------------------------------------------------

## One of the row's warnings, marked where it is the row's shortage of gear.
static func warn_line(warning: String, strip: Dictionary) -> Dictionary:
	var out := line(warning, true)
	if warning == String((strip.get(WorkStrip.M_ROW, {}) as Dictionary).get(WorkStrip.ROW_KIT_NOTE_KEY, "")):
		out["gear"] = true
	return out


static func line(text: String, warn: bool = false, tooltip: String = "", link: Dictionary = {}) -> Dictionary:
	return {"text": text, "tone": LookStyle.Tone.DANGER if warn else LookStyle.Tone.QUIET,
		"tooltip": tooltip, "link": link}


## Another band is building here: its name leads to it.
static func foreign_line(row: Dictionary) -> Dictionary:
	var id := int(row.get("foreign_band_id", HudConst.NO_BAND_ID))
	var link := {} if id == HudConst.NO_BAND_ID else {"word": String(row.get("foreign_band_name", "")),
		"action": action(J.OP_BUILDER, {"band_id": id})}
	return line(String(row["foreign_build"]), true, "", link)


## The note on the rate a take falls to; the big view says it under the rate.
static func settles(value: float, word: String) -> Dictionary:
	var out := line(J.SETTLES % [SourceForecast.format_magnitude(value), word])
	out["settles"] = J.SETTLES_SHORT % SourceForecast.format_magnitude(value)
	return out


## What the ground takes each of the next turns at this crew, `[]` without a crew curve.
static func next_takes(f: Dictionary) -> Array:
	if not bool(f["curve_ready"]):
		return []
	var deposit: Dictionary = f["deposit"]
	var per_turn := HudDepositVocab.curve_take_at(f["curve_reply"], f["staffed_crew"])
	var out: Array = []
	if bool(f["offers_floor"]):
		var chart: Dictionary = f["chart"]
		var src := HudDepositVocab.forecast_source(deposit)
		var walk := SourceForecast.project_stock(
			SourceForecast.regrowth_samples(src, HudComposeVocab.BARE_FORECAST_PREFIX),
			HudDepositVocab.stock_of(deposit), HudDepositVocab.capacity_of(deposit),
			float(chart.get("floor", 0.0)), SourceForecast.ENGAGEMENT_UNBOUNDED, per_turn)
		for take in (walk["takes"] as PackedFloat32Array).slice(0, J.NEXT_TURNS):
			out.append(float(take))
		return out
	var left := HudDepositVocab.reachable_of(deposit)
	for turn in J.NEXT_TURNS:
		var take := minf(per_turn, left)
		left -= take
		out.append(take)
	return out


static func _sections(gathered: Dictionary, take: Dictionary, kit: Dictionary, facts_only: bool) -> Array:
	var f: Dictionary = gathered["facts"]
	var deposit: Dictionary = f["deposit"]
	var material: String = f["material"]
	var chart: Dictionary = f["chart"]
	var strip: Dictionary = gathered["strip"]
	var out: Array = []
	var capacity := HudDepositVocab.capacity_of(deposit)
	var floor_value: float = f["floor"]
	if bool(f["offers_floor"]) and bool(chart.get("known", false)):
		var peak := 0.0
		for sample in chart.get("samples", PackedFloat32Array()):
			peak = maxf(peak, float(sample))
		out.append({J.KIND: J.S_CHART, J.SIDE: 0, "title": J.STAND, "note": J.GROWS % [number(peak), material],
			"model": _dial_model(f), "enabled": not facts_only, "value": floor_value,
			"choices": floor_choices(floor_value, not facts_only, gathered["floor_takes"]),
			"stepper": not facts_only})
	elif not bool(f["offers_floor"]):
		var reachable := HudDepositVocab.reachable_of(deposit)
		var stock := HudDepositVocab.stock_of(deposit)
		out.append({J.KIND: J.S_LEFT, J.SIDE: 0, "title": J.LEFT, "value": number(stock),
			"of": J.STOCK_OF % number(capacity), "stock": stock, "capacity": capacity,
			"reachable": reachable, "note": J.IN_REACH % number(reachable)})
	var takes := next_takes(f)
	if takes_something(takes):
		var total := 0.0
		for value: float in takes:
			total += value
		out.append({J.KIND: J.S_TURNS, J.SIDE: 0,
			"title": J.NEXT_ONE if takes.size() == 1 else J.NEXT_TITLE % takes.size(),
			"sum": (J.NEXT_SUM_CUT_THERE if bool((gathered["take"]["home"] as Dictionary).get(
				JobReads.YIELD_MODEL_HOME_RATE, false)) else J.NEXT_SUM)
				% [number(total), material], "values": takes})
	var crew: Dictionary = {J.KIND: J.S_CREW, J.SIDE: 0, "figure": str(site_count(f, gathered["strip"])),
		"hands": site_count(f, gathered["strip"]),
		"take": String(take["text"]), "words": String(gathered["crew_words"]),
		"clauses": gathered["crew_clauses"],
		"priority": [] if facts_only else priority_choices(f["priority"]),
		"priority_word": String(HudWorkVocab.WORK_PRIORITY_FACES.get(f["priority"], "")),
		"stepper": {} if facts_only else max_stepper(f)}
	out.append(crew)
	out.append({J.KIND: J.S_NOTES, J.SIDE: 0, "lines": _notes(gathered, take, facts_only)})
	out.append({J.KIND: J.S_PAINTING, J.SIDE: 1, "painting": gathered["painting"]})
	out.append({J.KIND: J.S_IMPROVE, J.SIDE: 1, "title": J.IMPROVE, "rows": improve_rows(gathered)})
	var rows_of_kit := kit_rows(gathered, kit, KitRoster.JOB_EXTRACT, deposit, facts_only)
	if not rows_of_kit.is_empty() or String(kit["shortfall"]) != "":
		out.append({J.KIND: J.S_KIT, J.SIDE: 1, "title": J.KIT, "rows": rows_of_kit,
			"short": String(kit["shortfall"])})
	var party := _party_lines(gathered)
	if not party.is_empty():
		out.append({J.KIND: J.S_PARTY, J.SIDE: 1, "title": J.PARTY, "lines": party})
	var who := who_section(gathered)
	if not who.is_empty():
		out.append(who)
	return out


## `source` is what the job is worked on (a deposit or a herd): its default kit and what each kit can do to it.
static func kit_rows(gathered: Dictionary, kit: Dictionary, job: String, source: Dictionary,
		facts_only: bool, prefix: String = "") -> Array:
	var f: Dictionary = gathered["facts"]
	var band: Dictionary = f["band"]
	var names: Dictionary = gathered["items"]
	var selected: Dictionary = kit["selected"]
	var out: Array = []
	for entry_variant in kit["offered"]:
		var entry: Dictionary = entry_variant
		var id := String(entry.get(KitRoster.KIT_ID_KEY, ""))
		var items: Array = []
		var cover := KitRoster.item_coverage(entry, band, job, f["staffed_crew"], f["working_row"])
		# A working's list is already the kits it offers; a herd's carries the ones that cannot work it.
		var offer: Dictionary = KitRoster.kit_offer(f["kits"], entry, job, source, prefix) \
			if job == KitRoster.JOB_HUNT else {}
		var offered := bool(offer.get(KitRoster.OFFER_OFFERED_KEY, true))
		var counts: Dictionary = cover.get(KitRoster.COVERAGE_ITEMS, {})
		var carried := KitRoster.kit_item_ids(entry)
		var lead := "" if carried.is_empty() else String(carried[0])
		if carried.has(DetailFormat.KIT_DURABILITY_KEY_WAYFINDING):
			lead = DetailFormat.KIT_DURABILITY_KEY_WAYFINDING
		for item: String in counts:
			var crew := int(cover[KitRoster.COVERAGE_CREW])
			var held := int(counts[item])
			items.append({"text": J.OF_ITEMS % [held, crew, items_word(String(names.get(item, item)), crew)],
				"held": held, "crew": crew})
		out.append({"name": KitRoster.kit_display_name(entry), "chosen": entry == selected, "items": items,
			"id": id, "lead": lead, "tooltip": String(offer.get(KitRoster.OFFER_REASON_KEY, "")) if not offered else (J.DEFAULT_KIT \
				if id == KitRoster.default_kit_for(job, source, String(f["default_kit"])) else ""),
			"enabled": offered and not facts_only, "action": action(J.OP_KIT, {"id": id})})
	return out


static func items_word(name: String, count: int) -> String:
	var word := name.to_lower()
	return word if count == 1 or word.ends_with(J.PLURAL_SUFFIX) else word + J.PLURAL_SUFFIX


## Hexes in a straight line, the one measure of how far a band is from the work.
static func distance_words(distance: int) -> String:
	return J.ONE_AWAY if distance == 1 else J.AWAY % distance


static func distance_of(gathered: Dictionary, band: Dictionary) -> int:
	for row: Dictionary in gathered["bands"]:
		if int(row["entity"]) == int(band.get("entity", -1)):
			return int(row["distance"])
	return -1


## The bands that could send hands, `{}` with only one.
static func who_section(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var bands: Array = gathered["bands"]
	if bands.size() < 2:
		return {}
	var rows: Array = []
	for row: Dictionary in bands:
		var distance := int(row["distance"])
		rows.append({"name": String(row["name"]), "idle": J.IDLE_HANDS % int(row["idle"]),
			"distance": "" if distance < 0 else (J.HERE if distance == 0 else distance_words(distance)),
			"chosen": int(row["entity"]) == int((f["band"] as Dictionary).get("entity", -1)),
			"action": action(J.OP_BAND, {"entity": row["entity"]})})
	return {J.KIND: J.S_WHO, J.SIDE: 1, "title": J.WHO, "rows": rows}


static func _party_lines(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var view: Dictionary = f["party_view"]
	var out: Array = []
	if view.is_empty():
		return out
	var state := String(view.get("state", ""))
	if state == ForecastQuery.STATE_PENDING:
		out.append(line(HudComposeVocab.WORK_PARTY_PENDING))
		return out
	if state == ForecastQuery.STATE_FAILED:
		out.append(line(HudComposeVocab.FORECAST_FAILED_FORMAT % String(view.get("error", "")), true))
		return out
	var answer: Dictionary = view.get("answer", {})
	if not bool(answer.get("posts_a_party", false)):
		return out
	var distance := distance_of(gathered, f["band"])
	if distance <= 0:
		return out
	out.append(line(far_words(distance, answer, deposit_arrives(gathered))))
	return out


## Hands the tribe (a ward's city) levied rather than the band set, as one quiet line; `[]` for the band's own.
static func levied(band: Dictionary, assignment: Dictionary) -> Array:
	if not bool(assignment.get(HudTribeVocab.ROW_FOR_TRIBE, false)):
		return []
	var ward := TribeRoster.is_ward(band)
	return [{"text": HudTribeVocab.CITY_FOR_MARK if ward else HudTribeVocab.FOR_TRIBE_MARK,
		"tooltip": HudTribeVocab.CITY_FOR_TOOLTIP if ward else HudTribeVocab.FOR_TRIBE_TOOLTIP}]


## What the sim says of the hands this row has away: the posted party, who is walking home or back, and
## what arrives. `[]` for a row at camp.
static func out_there(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var row: Dictionary = f.get("working_row", {})
	var kind := String(row.get("kind", "")).to_lower()
	var target := HudWorkVocab.WORK_ROW_PARTY_WALK_TARGET_PATCH
	var noun := J.HANDS.to_lower()
	match kind:
		SourceForecast.LABOR_KIND_HUNT:
			target = HudWorkVocab.WORK_ROW_PARTY_WALK_TARGET_HERD
			noun = HudComposeVocab.HUNT_CREW_LABEL.to_lower()
		HudConst.LABOR_KIND_EXTRACT:
			target = HudWorkVocab.WORK_ROW_PARTY_WALK_TARGET_WORKING
		HudConst.LABOR_KIND_TILE:
			target = HudWorkVocab.WORK_ROW_PARTY_WALK_TARGET_TILE
	var party := SourceForecast.party_readout(row)
	var texts: Array[String] = HudWorkVocab.party_block_lines(party, noun, target)
	for said: String in [HudWorkVocab.row_homeward_line(row), HudWorkVocab.row_rejoining_line(row)]:
		if said != "":
			texts.append(said)
	if SourceForecast.party_is_posted(party) and kind != HudConst.LABOR_KIND_TILE:
		var brought := String(row.get("material", ""))
		texts.append(HudWorkVocab.WORK_ROW_PARTY_RATE_HOME_FORMAT % [
			SourceForecast.format_signed(float(party[SourceForecast.ASSIGNMENT_NET_RATE_HOME_KEY])),
			brought if brought != "" else HudOrdersVocab.KIND_FOOD])
	var strip: Dictionary = (gathered.get("strip", {}) as Dictionary).get(WorkStrip.M_ROW, {})
	if bool(strip.get("kill_left", false)):
		texts.append(SourceForecast.KILL_LEFT_TEXT)
	# A hunt by need says when it goes out; out, who it came from, else how far the herd is ahead.
	var need := bool(strip.get("need_row", false))
	var after := "need_from" if need and int(strip.get("muster_crew", 0)) > 0 else "follow_line"
	for key: String in (["need_primary", after] if need else [after]):
		if String(strip.get(key, "")) != "":
			texts.append(String(strip[key]))
	return texts.map(func(said: String) -> Dictionary: return {"text": said})


## How far the site is, in the quiet words: `[]` at camp. Where nothing reaches home yet it says why,
## and `short` is the distance alone.
static func far_quiet(gathered: Dictionary, opens: Dictionary, arrives: bool = true) -> Array:
	var f: Dictionary = gathered["facts"]
	var out: Array = []
	var lent := int((f.get("working_row", {}) as Dictionary).get("lent_to_hunt", 0))
	if lent > 0:
		out.append({"text": J.LENT % lent})
	out.append_array(levied(f["band"], f.get("working_row", {})))
	out.append_array(out_there(gathered))
	var distance := distance_of(gathered, f["band"])
	if distance <= 0:
		return out
	var far := J.FAR % distance_words(distance)
	var entry := {"text": far, "action": opens, "from": true}
	var view: Dictionary = f.get("party_view", {})
	if String(view.get("state", "")) != ForecastQuery.STATE_READY:
		return out + [entry]
	var answer: Dictionary = view.get("answer", {})
	if not bool(answer.get("posts_a_party", false)):
		return out + [entry]
	var first_load := int(answer.get("first_load_turn", 0))
	var why := ""
	if first_load > 0:
		if not arrives:
			return [entry]
		why = J.FIRST_LOAD_IN % (HudComposeVocab.WORK_PARTY_TURNS_ONE \
			if first_load == HudComposeVocab.WORK_PARTY_COUNT_SINGULAR \
			else HudComposeVocab.WORK_PARTY_TURNS_FORMAT % first_load)
	else:
		why = J.TOO_FAR
	entry["text"] = J.CLAUSE_JOIN.join(PackedStringArray([far, why]))
	# What stays in the heading once `From` says the distance.
	entry["from_why"] = why
	entry["short"] = far
	return out + [entry]


## `12 hexes away · first load home in 4 turns`.
static func far_words(distance: int, answer: Dictionary, arrives: bool = true) -> String:
	# No first load is promised where nothing arrives.
	if not arrives and int(answer.get("first_load_turn", 0)) > 0:
		return J.FAR % distance_words(distance)
	var text := J.FAR % distance_words(distance)
	var first_load := int(answer.get("first_load_turn", 0))
	if first_load > 0:
		text += HudComposeVocab.WORK_PARTY_FIRST_LOAD_CLAUSE_FORMAT % (HudComposeVocab.WORK_PARTY_TURNS_ONE \
			if first_load == HudComposeVocab.WORK_PARTY_COUNT_SINGULAR \
			else HudComposeVocab.WORK_PARTY_TURNS_FORMAT % first_load)
	return text


static func _notes(gathered: Dictionary, take: Dictionary, facts_only: bool) -> Array:
	var f: Dictionary = gathered["facts"]
	var deposit: Dictionary = f["deposit"]
	var material: String = f["material"]
	var band: Dictionary = f["band"]
	var chart: Dictionary = f["chart"]
	var strip: Dictionary = gathered["strip"]
	var lines: Array = []
	if String(take["note"]) != "":
		lines.append(line(String(take["note"])))
	if bool(take["overdraw"]):
		lines.append(line(LandPanelModel.sentence_case(HudComposeVocab.LOCAL_EXTRACT_OVERDRAW_NOTE), true,
			String(HudDepositVocab.deposit_verdict(deposit, f["ladder"], f["working_row"])["text"])))
	for row_variant in gathered["take"]["model"].get(JobReads.YIELD_MODEL_ROWS, []):
		var settled: Dictionary = row_variant
		if settled.has(SourceForecast.YIELD_ROW_AFTER) \
				and String(settled.get(SourceForecast.YIELD_ROW_ACCOUNT, "")) == material:
			lines.append(settles(float(settled[SourceForecast.YIELD_ROW_AFTER]), material))
	var home: Dictionary = gathered["take"]["home"]
	if bool(home.get(JobReads.YIELD_MODEL_HOME_RATE, false)):
		for row_variant in gathered["take"]["model"].get(JobReads.YIELD_MODEL_ROWS, []):
			var row: Dictionary = row_variant
			if String(row.get(SourceForecast.YIELD_ROW_ACCOUNT, "")) == material:
				lines.append(line(HudDepositVocab.DEPOSIT_TAKE_AT_SOURCE_FORMAT % [
					SourceForecast.format_magnitude(float(row.get(SourceForecast.YIELD_ROW_VALUE, 0.0))), material]))
	if bool(chart.get("known", false)):
		lines.append(line(HudFormat.floor_hint(float(chart.get("floor", 0.0)), HudConst.LABOR_KIND_EXTRACT,
			material)))
		var teaching: Dictionary = chart.get("teaching_note", {})
		if String(teaching.get("text", "")) != "":
			lines.append(line(String(teaching["text"])))
	else:
		var verdict := HudDepositVocab.deposit_verdict(deposit, f["ladder"], f["working_row"])
		lines.append(line(String(verdict["text"])))
		var runway := HudDepositVocab.runway_aside(deposit, f["working_row"])
		if runway != "":
			lines.append(line(runway))
	if String(f["cap_note"]) != "":
		lines.append(line(String(f["cap_note"])))
	var preview: Dictionary = gathered["preview"]
	if not preview.is_empty():
		lines.append(line(String(preview["text"]), bool(preview["warn"]), String(preview["tip"])))
	var dig := HudWorkVocab.dig_load_line(f["working_row"], material) if bool(f["is_working"]) else ""
	if dig != "":
		lines.append(line(dig))
	for warning in strip.get(WorkStrip.M_WARN_LINES, []):
		lines.append(warn_line(String(warning), strip))
	if String(strip.get(WorkStrip.M_INFO_TIP, "")) != "":
		lines.append(line(String(strip[WorkStrip.M_INFO_TIP])))
	if String(strip.get(WorkStrip.M_HANDS_TO_BENCH, "")) != "":
		lines.append(line(String(strip[WorkStrip.M_HANDS_TO_BENCH]), true))
	var row: Dictionary = strip.get(WorkStrip.M_ROW, {})
	if String(row.get("foreign_build", "")) != "":
		lines.append(foreign_line(row))
	if String(row.get("note", "")) != "":
		lines.append(line(String(row["note"]), true))
	if String(row.get("muted_note", "")) != "":
		lines.append(line(String(row["muted_note"])))
	# A leader's order for this material: the offer to hand it back, or that hand work counts toward it.
	if bool(f["has_orders"]) and not facts_only:
		if not bool(f["chief_owned"]):
			lines.append(line(HudOrdersVocab.OFFER_MATERIAL_FORMAT % [HudOrdersVocab.who(band), material],
				false, "", {"word": J.HAND_IT % HudOrdersVocab.who_lower(band),
				"action": action(J.OP_CLAIM, {"whole": true})}))
		elif not bool(f["has_row"]):
			lines.append(line(BandOrdersSheets.no_row_words(band, material)))
	return lines
