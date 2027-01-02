class_name JobModelGather
extends RefCounted

## **What a patch's job says**, data in and a Dictionary out, in `JobModel`'s shape. `gathered`: `facts`
## (`patch_facts`), `take` (`patch_yield`), `strip` (`WorkStrip` model), `crew_words`, `track`
## (`RungLadder.track` rows), `builders`, `preview` (`staffing_line`), `bands`, `items`, `floor_takes`,
## `dragging`, `painting`, `name` (the land panel's words for this ground), `ground` (the hex's),
## `column` (the land panel's column for it) and `declaring` (the rung a crop is being picked for, or `""`).

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
const PREFIX := HudComposeVocab.FORAGE_FORECAST_PREFIX


static func patch(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var facts_only: bool = f["row_is_chiefs"]
	var rows := improve_rows(gathered)
	var kit := _kit(gathered)
	var columns: Array = [_hands_column(gathered, facts_only), _stand_column(gathered, facts_only),
		JobModel.kit_column(kit, facts_only), JobModel.priority_column(f, facts_only)]
	var crop := _crop_column(gathered, facts_only)
	if not crop.is_empty():
		# What a new farm grows is its first question, so it stays on the first page of a narrow panel.
		columns.insert(0 if is_new_farm(f) else columns.size(), crop)
	var improve := JobModel.ladder_column(rows)
	var deal := _deal_words(f)
	if deal != "":
		improve["tooltip"] = HudFormat.join_tooltip_lines([deal, String(improve.get("tooltip", ""))])
	columns.append(improve)
	return JobModel.plain({
		"title": _title(gathered),
		"quiet": _quiet(gathered),
		"verbs": _verbs(f),
		"columns": columns,
		"sections": _sections(gathered, rows, kit, facts_only),
	})


static func _title(gathered: Dictionary) -> String:
	var f: Dictionary = gathered["facts"]
	if is_new_farm(f):
		return J.NEW_PLACE % DetailFormat.offsite_crop_label(f["tile_info"])
	return String(gathered["name"])


## Ground off the gathering sites, not worked yet: `Start` raises the farm itself.
static func is_new_farm(f: Dictionary) -> bool:
	return String(f["offsite_verb"]) != "" and not bool(f["is_working"])


## Whose hands a new row would take. The sim's dry run prices plain gathering and is told no crop, so a
## new farm has no answer from it.
static func _preview(gathered: Dictionary) -> Dictionary:
	return {} if is_new_farm(gathered["facts"]) else gathered["preview"]


static func _crew_count(gathered: Dictionary) -> int:
	var f: Dictionary = gathered["facts"]
	return 0 if is_new_farm(f) else JobModel.site_count(f, gathered["strip"])


static func _crew_hands(gathered: Dictionary) -> int:
	return V.NO_HANDS if is_new_farm(gathered["facts"]) else _crew_count(gathered)


static func _crew_figure(gathered: Dictionary) -> String:
	return "" if is_new_farm(gathered["facts"]) else str(_crew_count(gathered))


# ---- the take -----------------------------------------------------------------

static func _work_row(gathered: Dictionary) -> Dictionary:
	return (gathered["strip"] as Dictionary).get(WorkStrip.M_ROW, {})


## A patch already worked states its own row's published rates, the Work tab's; the forecast answers
## for a new job and while the floor is being dragged.
static func _states_the_row(gathered: Dictionary) -> bool:
	return bool(gathered["facts"]["is_working"]) and not bool(gathered.get("dragging", false)) \
		and bool(_work_row(gathered).get("has_yield", false))


static func has_answer(gathered: Dictionary) -> bool:
	if _states_the_row(gathered):
		return true
	var f: Dictionary = gathered["facts"]
	var party: Dictionary = f["party_view"]
	if not party.is_empty() and String(party.get("state", "")) != ForecastQuery.STATE_READY:
		return false
	var home: Dictionary = gathered["take"]["home"]
	if (home.get(JobReads.YIELD_MODEL_ROWS, []) as Array).is_empty():
		# A curve still in flight states a note and no rows.
		return (home.get(JobReads.YIELD_MODEL_NOTES, []) as Array).is_empty() \
			and bool((f["chart"] as Dictionary).get("known", false))
	return true


static func goods_of(gathered: Dictionary) -> Array:
	var all: Array = []
	var home: Dictionary = gathered["take"]["home"]
	if _states_the_row(gathered):
		all = JobModel.row_goods(_work_row(gathered))
	elif not JobModel.forecast_none_home(home):
		all = JobModel.model_goods(home.get(JobReads.YIELD_MODEL_ROWS, []))
	return JobModel.bringing(all)


static func no_goods_words(gathered: Dictionary) -> String:
	var away: bool = bool(gathered["facts"]["past_apron"]) if _states_the_row(gathered) \
		else JobModel.forecast_none_home(gathered["take"]["home"])
	return J.NONE_HOME if away else J.NOTHING_YET


## False once the forecast says the crew brings nothing home.
static func _arrives(gathered: Dictionary) -> bool:
	return not (has_answer(gathered) and goods_of(gathered).is_empty())


static func take_text(gathered: Dictionary) -> String:
	if is_new_farm(gathered["facts"]):
		return J.HANDS_LATER
	if not has_answer(gathered):
		return ""
	var goods := goods_of(gathered)
	return no_goods_words(gathered) if goods.is_empty() else JobModel.main_good_words(goods)


static func goods_text(gathered: Dictionary) -> String:
	if is_new_farm(gathered["facts"]) or not has_answer(gathered):
		return ""
	var goods := goods_of(gathered)
	return no_goods_words(gathered) if goods.is_empty() else JobModel.goods_words(goods)


static func _deal_words(f: Dictionary) -> String:
	var deal: Dictionary = f["deal"]
	if String(deal["payoff"]) == "":
		return ""
	var label := String(HudComposeVocab.IMPROVEMENT_PAYOFF_ROW_LABELS.get(deal["rung"], deal["rung"]))
	var keeping: Dictionary = deal["keeping"]
	return HudFormat.join_tooltip_lines([J.ONCE % [JobModel.capitalised(label), J.WITH_THESE % _bringing_words(deal["payoff"])],
		String(keeping.get("text", ""))])


## A deal's payoff less the goods that bring nothing.
static func _bringing_words(payoff: String) -> String:
	var none := SourceForecast.format_magnitude(0.0) + " "
	var parts := Array(payoff.split(SourceForecast.COMPONENT_SEPARATOR, false)).filter(
		func(part: String) -> bool: return not part.begins_with(none))
	return SourceForecast.COMPONENT_SEPARATOR.join(PackedStringArray(parts))


# ---- the plants ---------------------------------------------------------------

## A plant's place is taken by the crop once a rung is being built or raised, or the ground is committed.
static func _single_pick(f: Dictionary) -> bool:
	return String(f["improvement"]) != SourceForecast.IMPROVEMENT_NONE or String(f["offsite_verb"]) != "" \
		or bool(f["is_committed"])


static func _taken(f: Dictionary, species: String) -> bool:
	var selection: PackedStringArray = f["take_selection"]
	return selection.is_empty() or selection.has(species)


static func _named(f: Dictionary) -> Array:
	return (f["basket"] as Array).filter(func(entry: Dictionary) -> bool:
		return String(entry.get("species", "")) != "")


static func _display_name(f: Dictionary, species: String) -> String:
	for entry: Dictionary in f["basket"]:
		if String(entry.get("species", "")) == species:
			return String(entry.get("display_name", species))
	return species


## `only flax` / `3 of 5 plants`, `""` while all are taken or the crop has taken their place.
static func take_words(f: Dictionary) -> String:
	if _single_pick(f):
		return ""
	var named := _named(f)
	var taken := named.filter(func(entry: Dictionary) -> bool: return _taken(f, String(entry["species"])))
	if taken.size() == named.size():
		return ""
	if taken.size() == 1:
		return J.ONLY_PLANT % String(taken[0].get("display_name", "")).to_lower()
	return J.SOME_PLANTS % [taken.size(), named.size()]


## What each account of this plant weighs per unit of the stand: `account -> share x rate`.
static func _weights(entry: Dictionary) -> Dictionary:
	var share := maxf(float(entry.get("share", 0.0)), 0.0)
	var out := {
		SourceForecast.YIELD_ACCOUNT_FOOD: share * float(entry.get("provisions_per_biomass", 0.0)),
		SourceForecast.YIELD_ACCOUNT_FODDER: share * float(entry.get("fodder_per_biomass", 0.0)),
	}
	for row: Dictionary in entry.get("material_per_biomass", []):
		out[String(row.get(SourceForecast.MATERIAL_PAYOFF_ID_KEY, ""))] = share \
			* float(row.get(SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY, 0.0))
	return out


## A line a plant: its share, its part of the take the job states, and on or off.
static func carry_rows(gathered: Dictionary, facts_only: bool) -> Array:
	var f: Dictionary = gathered["facts"]
	var named := _named(f)
	var goods := goods_of(gathered) if has_answer(gathered) else []
	var sums := {}
	var on_count := 0
	for entry: Dictionary in named:
		if not _taken(f, String(entry["species"])):
			continue
		on_count += 1
		var weights := _weights(entry)
		for account: String in weights:
			sums[account] = float(sums.get(account, 0.0)) + float(weights[account])
	var rows: Array = []
	for entry: Dictionary in named:
		var species := String(entry["species"])
		var on := _taken(f, species)
		var weights := _weights(entry)
		var gives := weights.values().any(func(value: float) -> bool: return value > 0.0)
		var part: Array = []
		if on:
			for one: Dictionary in goods:
				var id := String(one["id"])
				var sum := float(sums.get(id, 0.0))
				if sum > 0.0 and float(weights.get(id, 0.0)) > 0.0:
					part.append(JobModel.good(id, float(one["amount"]) * float(weights[id]) / sum))
		var words := J.PLANT_NOTHING if not gives else J.PLANT_OFF if not on \
			else J.NOTHING_YET if part.is_empty() else "%s %s" % [JobModel.goods_words(part), J.A_TURN]
		var last: bool = on and on_count <= 1
		rows.append({"name": String(entry.get("display_name", species)), "species": species,
			"share": J.SHARE % int(entry.get("percent", 0)), "gives": words, "quiet": not gives or not on,
			"price": "", "chosen": on, "enabled": not facts_only and not last,
			"reason": J.LAST_PLANT if last and not facts_only else "",
			"action": JobModel.action(J.OP_TAKE, {"species": species})})
	return rows


# ---- the crop -----------------------------------------------------------------

## The rung the crop rows are for: the one being declared, else the sheet's.
static func _crop_rung(gathered: Dictionary) -> String:
	var declaring := String(gathered["declaring"])
	return declaring if declaring != "" else String(gathered["facts"]["crop_rung"])


## A line a plant for the rung: what it pays and costs; one that cannot climb says why. While a rung is
## being declared, `Sim picks` closes the list as it does on the rung card.
static func crop_rows(gathered: Dictionary, facts_only: bool) -> Array:
	var f: Dictionary = gathered["facts"]
	var rung := _crop_rung(gathered)
	var declaring := String(gathered["declaring"]) != ""
	var quote := RungQuotes.quote_of_verb(f["tile_info"], PREFIX, rung)
	if quote.is_empty() or not RungQuotes.requires_crop(quote):
		return []
	var sown := RungQuotes.places_source(quote)
	var rows: Array = []
	var first := ""
	for entry: Dictionary in _named(f):
		var species := String(entry["species"])
		var entry_quote := RungQuotes.entry_quote(entry, rung)
		var can := bool(entry_quote.get(RungQuotes.KEY_CAN_CLIMB, false)) \
			and not (sown and float(entry_quote.get(RungQuotes.KEY_WORK_COST, 0.0)) <= 0.0)
		var goods: Array = []
		var price := ""
		if can:
			if first == "":
				first = String(entry.get("display_name", species))
			goods = [JobModel.good(SourceForecast.YIELD_ACCOUNT_FOOD, float(entry_quote.get(RungQuotes.KEY_FOOD_PAYOFF, 0.0))),
				JobModel.good(SourceForecast.YIELD_ACCOUNT_FODDER, float(entry_quote.get(RungQuotes.KEY_FODDER_PAYOFF, 0.0)))]
			for row: Dictionary in SourceForecast.material_payoff_rows(
					entry_quote.get(RungQuotes.KEY_MATERIAL_PAYOFF, [])):
				goods.append(JobModel.good(String(row.get(SourceForecast.MATERIAL_PAYOFF_ID_KEY, "")),
					float(row.get(SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY, 0.0))))
			goods = JobModel.bringing(goods)
			if sown:
				price = (HudFloraVocab.FLORA_CROP_WORK_CLAUSE_FORMAT % DetailFormat.format_work_units(
					float(entry_quote.get(RungQuotes.KEY_WORK_COST, 0.0)))).trim_prefix(
						HudFloraVocab.FLORA_CROP_CLAUSE_LEAD)
		var taken := "" if goods.is_empty() else "%s %s" % [JobModel.goods_words(goods), J.A_TURN]
		var words := (J.CANNOT_SOW if sown else J.CANNOT_TEND) if not can \
			else J.NOTHING_YET if goods.is_empty() else taken
		var one := "" if goods.is_empty() else JobModel.goods_words([goods[0]])
		var ratio := float(entry_quote.get(RungQuotes.KEY_YIELD_RATIO, SourceForecast.FLORA_CROP_RATIO_NONE))
		if can and not goods.is_empty() and ratio > SourceForecast.FLORA_CROP_RATIO_NONE:
			words = J.CROP_AGAINST_WILD % [words, ratio]
		rows.append({"name": String(entry.get("display_name", species)), "species": species,
			"share": J.SHARE % int(entry.get("percent", 0)), "gives": words, "takes": taken, "quiet": not can, "one": one,
			"price": price,
			# A crop the patch is already committed to stands chosen.
			"chosen": species == String(f["committed_species"]) if bool(f["is_committed"]) \
				else not declaring and species == String(f["species"]),
			"enabled": can and not facts_only, "reason": "" if can else words,
			"action": JobModel.action(J.OP_CROP_DECLARE if declaring else J.OP_CROP,
				{"species": species, "verb": rung})})
	if declaring and first != "":
		rows.append({"name": HudWorkVocab.RUNG_CROP_SIM_PICKS_LABEL, "species": RungLadder.CROP_SIM_PICKS,
			"one": "",
			"share": "", "gives": J.SIM_PICKS_NAMED % first, "quiet": true, "price": "", "chosen": false,
			"enabled": not facts_only, "reason": "",
			"action": JobModel.action(J.OP_CROP_DECLARE, {"species": RungLadder.CROP_SIM_PICKS, "verb": rung})})
	return rows


static func _crop_column(gathered: Dictionary, facts_only: bool) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	if not _single_pick(f):
		return {}
	if bool(f["is_committed"]):
		return JobModel.column("crop", J.CROP,
			{"side": String((f["tile_info"] as Dictionary).get("patch_committed_display_name", ""))})
	var species := String(f["species"])
	var name := _display_name(f, species)
	if facts_only or species == "":
		return JobModel.column("crop", J.CROP, {"side": name})
	var legal: Array = crop_rows(gathered, facts_only).filter(func(row: Dictionary) -> bool:
		return bool(row["enabled"]) and String(row["species"]) != "")
	var ids: Array = legal.map(func(row: Dictionary) -> String: return String(row["species"]))
	var index := ids.find(species)
	var step := func(direction: int) -> Dictionary:
		if ids.is_empty():
			return {}
		return JobModel.action(J.OP_CROP, {"species": ids[posmod(index + direction, ids.size())]})
	var parts := {"pick": {"label": name, "can_step": ids.size() > 1,
		"can_open": true, "prev": step.call(-1), "next": step.call(1),
		"labels": ids.map(func(id: String) -> String: return _display_name(f, id)),
		"open": JobModel.action(J.OP_BIG, {"section": J.SECTION_CROP}), "tooltip": ""}}
	if not is_new_farm(f):
		return JobModel.column("crop", J.CROP, parts)
	# A new farm has no hands to price yet, so what the crop gives stands over the pick.
	for row: Dictionary in legal:
		if String(row["species"]) == species:
			parts["side"] = String(row["takes"])
	var column := JobModel.column("crop", J.CROP, parts)
	column[V.FORM] = V.FORM_NEW_CROP
	return column


static func _crop_note(f: Dictionary) -> String:
	var species := String(f["species"])
	if species == "" or bool(f["is_committed"]):
		return ""
	var name := _display_name(f, species)
	if String(f["offsite_verb"]) != "":
		return HudFloraVocab.OFFSITE_CREW_LINE_FORMAT % [DetailFormat.offsite_crop_label(f["tile_info"]), name]
	if bool(f["crop_is_default"]):
		return HudFloraVocab.TAKE_NOTE_CULTIVATE_DEFAULT_FORMAT % name
	var rung := String(f["improvement"])
	return HudFloraVocab.TAKE_NOTE_CULTIVATE_NARROWED_FORMAT % String(
		HudComposeVocab.IMPROVEMENT_RUNNING_LABELS.get(rung, rung))


# ---- heading ------------------------------------------------------------------

static func _quiet(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var band: Dictionary = f["band"]
	var several: bool = (gathered["bands"] as Array).size() > 1
	var out: Array = [{"text": String(gathered["ground"]), "action": JobModel.action(J.OP_BACK)},
		{"text": HudFormat.band_name(band), "from": true,
			"action": JobModel.action(J.OP_BIG, {"section": J.SECTION_WHO}) if several else {}}]
	out.append_array(JobModel.far_quiet(gathered,
		JobModel.action(J.OP_BIG, {"section": J.SECTION_PARTY}) if bool(f["past_apron"]) else {},
		_arrives(gathered)))
	if bool(f["chief_owned"]):
		out.append({"text": J.LEADER_SENDS % JobModel.leader_says(band, "sends"),
			"tooltip": _sentence(f, true), "action": JobModel.action(J.OP_ORDER)})
	elif bool(f["is_working"]):
		out.append({"text": J.YOU_SEND})
	var taking := take_words(f)
	if taking != "":
		out.append({"text": taking, "action": JobModel.action(J.OP_BIG, {"section": J.SECTION_CARRY})})
	return out


static func _verbs(f: Dictionary) -> Array:
	var band: Dictionary = f["band"]
	if bool(f["row_is_chiefs"]):
		return [{"word": J.CREW_YOURSELF, "tooltip": _sentence(f, true),
			"action": JobModel.action(J.OP_RELEASE)}]
	var out: Array = []
	if not (f["order_info"] as Dictionary).is_empty():
		out.append({"word": J.LET_LEADER % HudOrdersVocab.who_lower(band), "tooltip": _sentence(f, false),
			"action": JobModel.action(J.OP_CLAIM)})
	if bool(f["is_working"]):
		out.append({"word": J.STOP, "action": JobModel.action(J.OP_STOP)})
		return out
	var start := {"word": J.START, "action": JobModel.action(J.OP_START)}
	# Off the gathering sites a crew with no crop to name is a refused command.
	if String(f["offsite_verb"]) != "" and String(f["species"]) == "":
		start.merge({"enabled": false, "reason": HudFloraVocab.OFFSITE_NEEDS_CROP_HINT,
			"tooltip": HudFloraVocab.OFFSITE_NEEDS_CROP_HINT}, true)
	out.append(start)
	return out


static func _sentence(f: Dictionary, chiefs: bool) -> String:
	return BandOrdersSheets.row_sentence(f["band"], String((f["order_info"] as Dictionary).get("kind", "")),
		SourceForecast.LABOR_KIND_FORAGE, chiefs)


# ---- panel columns ------------------------------------------------------------

static func _hands_column(gathered: Dictionary, facts_only: bool) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var lines: Array[String] = []
	var preview := _preview(gathered)
	if not preview.is_empty():
		lines.append(String(preview["text"]))
		lines.append(String(preview["tip"]))
	lines.append(String(gathered["crew_words"]))
	var danger := _losing_line(gathered)
	lines.append(danger)
	var parts := {"count": _crew_count(gathered), "hands": _crew_hands(gathered), "figure": _crew_figure(gathered), "side": take_text(gathered),
		"tooltip": HudFormat.join_tooltip_lines(lines)}
	if not facts_only:
		parts["stepper"] = JobModel.stepper(f["max"], 0, int((f["band"] as Dictionary).get("working_age", 0)))
	var land: Dictionary = gathered["column"]
	if land.get("tail_tone", LookStyle.Tone.INK) == LookStyle.Tone.DANGER:
		parts["tail"] = land["tail"]
		parts["tail_tone"] = land["tail_tone"]
	return JobModel.column("hands", J.HANDS, parts)


static func _stand_column(gathered: Dictionary, facts_only: bool) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var floor_value: float = f["floor"]
	var tile: Dictionary = f["tile_info"]
	var capacity := float(tile.get("patch_carrying_capacity", 0.0))
	var now := float((f["chart"] as Dictionary).get("stock_fraction",
		float(tile.get("patch_biomass", 0.0)) / capacity if capacity > 0.0 else 0.0))
	var parts := {
		"figure": J.LEAVE_PERCENT % SourceForecast.floor_percent(floor_value),
		"side": J.NOW % SourceForecast.floor_percent(now),
		"bar": LandPanelModel.bar(now, 1.0, floor_value),
		"tooltip": HudFormat.floor_hint(floor_value, SourceForecast.LABOR_KIND_FORAGE),
	}
	if not facts_only:
		parts["choices"] = JobModel.floor_choices(floor_value, true, gathered["floor_takes"])
		parts["drag"] = JobModel.action(J.OP_FLOOR)
	return JobModel.column("stand", J.STAND, parts)


static func _kit(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var offered := KitRoster.kits_for_job(f["kits"], KitRoster.JOB_FORAGE)
	var selected := KitRoster.kit_by_id(offered, f["kit_id"])
	return {
		"offered": offered, "selected": selected,
		"cover": KitRoster.coverage(selected, f["band"], KitRoster.JOB_FORAGE, f["staffed_crew"],
			f["working_row"]),
		"shortfall": KitRoster.shortfall_line(f["kits"], selected, f["band"], KitRoster.JOB_FORAGE,
			f["staffed_crew"], f["working_row"]),
		"name": KitRoster.kit_display_name(selected) if not selected.is_empty() else J.NO_KIT,
	}


# ---- improve ------------------------------------------------------------------

## The ladder as rows. Off the gathering sites `Start` raises the rung, so it offers no press of its own.
static func improve_rows(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var strip: Dictionary = gathered["strip"]
	var out := JobModel.ladder_rows(gathered["track"], f["tile_info"], PREFIX, gathered["builders"],
		JobModel.in_flight_verb(strip), String(strip.get(WorkStrip.M_LADDER_TIP, "")),
		int(f["staffed_crew"]) > 0)
	# On a new farm `Start` is the offsite rung's own order: that rung is the next one and has no Build.
	if is_new_farm(f):
		for row: Dictionary in out:
			var placing := String(row["verb"]) == String(f["offsite_verb"])
			row["next"] = placing
			# The server takes no other order on this ground, so nothing else offers Build.
			row["word"] = ""
	return out


# ---- the big view -------------------------------------------------------------

static func _turns_section(gathered: Dictionary) -> Dictionary:
	var schedule: PackedFloat32Array = _work_row(gathered).get("schedule", PackedFloat32Array())
	var takes: Array = []
	for value in schedule.slice(0, J.NEXT_TURNS):
		takes.append(float(value))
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
	var chart: Dictionary = f["chart"]
	var out: Array = []
	var take_tile: Dictionary = f["take_tile"]
	var samples := SourceForecast.regrowth_samples(take_tile, PREFIX)
	var peak := 0.0
	if SourceForecast.has_growth_curve(samples):
		peak = maxf(SourceForecast.regrowth_at(samples, SourceForecast.FLOOR_FOOD_PEAK), 0.0) \
			* float(take_tile.get(PREFIX + SourceForecast.FORECAST_PROVISIONS_PER_BIOMASS_KEY, 0.0))
	var new_farm := is_new_farm(f)
	var drawn := chart.duplicate()
	# The curve is the wild stand's, which the farm replaces: only the settings stand.
	if new_farm:
		drawn["known"] = false
	out.append({J.KIND: J.S_CHART, J.SIDE: 0, "title": J.STAND,
		"note": J.GROWS % [SourceForecast.format_magnitude(peak), SourceForecast.YIELD_ACCOUNT_FOOD]
			if peak > 0.0 and not new_farm \
				and not SourceForecast.improvement_is_done(f["tile_info"], PREFIX, HudConst.LABOR_POLICY_SOW) else "",
		"model": drawn, "enabled": not facts_only, "value": float(f["floor"]),
		"choices": JobModel.floor_choices(f["floor"], not facts_only, gathered["floor_takes"]),
		"stepper": not facts_only})
	var turns := _turns_section(gathered)
	if not turns.is_empty():
		out.append(turns)
	out.append({J.KIND: J.S_CREW, J.SIDE: 0, "title": J.HANDS, "figure": _crew_figure(gathered),
		"hands": _crew_hands(gathered), "take": take_text(gathered), "words": String(gathered["crew_words"]),
		"clauses": gathered["crew_clauses"],
		"priority": [] if facts_only else JobModel.priority_choices(f["priority"]),
		"priority_word": String(HudWorkVocab.WORK_PRIORITY_FACES.get(f["priority"], "")),
		"stepper": {} if facts_only else JobModel.stepper(f["max"], 0,
			int((f["band"] as Dictionary).get("working_age", 0)))})
	out.append({J.KIND: J.S_NOTES, J.SIDE: 0, "lines": _notes(gathered)})
	out.append({J.KIND: J.S_PAINTING, J.SIDE: 1, "painting": gathered["painting"]})
	var declaring := String(gathered["declaring"]) != ""
	if declaring or (_single_pick(f) and not bool(f["is_committed"])):
		var crops := crop_rows(gathered, facts_only)
		if not crops.is_empty():
			var section := {J.KIND: J.S_CROP, J.SIDE: 1, "title": J.CROP, "rows": crops,
				"note": "" if declaring else _crop_note(f)}
			if new_farm:
				section[J.SIDE] = 0
				out.push_front(section)
			else:
				out.append(section)
	elif not _single_pick(f) and not _named(f).is_empty():
		out.append({J.KIND: J.S_CARRY, J.SIDE: 1, "title": J.CARRY, "rows": carry_rows(gathered, facts_only),
			"note": ""})
	out.append({J.KIND: J.S_IMPROVE, J.SIDE: 1, "title": J.IMPROVE, "rows": rows, "foot": _deal_words(f)})
	var rows_of_kit := JobModel.kit_rows(gathered, kit, KitRoster.JOB_FORAGE, f["tile_info"], facts_only, PREFIX)
	if not rows_of_kit.is_empty() or String(kit["shortfall"]) != "":
		out.append({J.KIND: J.S_KIT, J.SIDE: 1, "title": J.KIT, "rows": rows_of_kit,
			"short": String(kit["shortfall"])})
	var party := _party_lines(gathered)
	if not party.is_empty():
		out.append({J.KIND: J.S_PARTY, J.SIDE: 1, "title": J.PARTY, "lines": party})
	var who := JobModel.who_section(gathered)
	if not who.is_empty():
		out.append(who)
	return out


static func _party_lines(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var view: Dictionary = f["party_view"]
	var out: Array = []
	if view.is_empty():
		return out
	var state := String(view.get("state", ""))
	if state == ForecastQuery.STATE_PENDING:
		return [JobModel.line(HudComposeVocab.WORK_PARTY_PENDING)]
	if state == ForecastQuery.STATE_FAILED:
		return [JobModel.line(HudComposeVocab.FORECAST_FAILED_FORMAT % String(view.get("error", "")), true)]
	var answer: Dictionary = view.get("answer", {})
	if not bool(answer.get("posts_a_party", false)):
		return out
	var distance := JobModel.distance_of(gathered, f["band"])
	if distance > 0:
		out.append(JobModel.line(JobModel.far_words(distance, answer, _arrives(gathered))))
	var rot := String((gathered["take"]["home"] as Dictionary).get(JobReads.YIELD_MODEL_ROT, ""))
	if rot != "":
		out.append(JobModel.line(rot, true))
	return out


## The one line for ground being lost: what goes and what stops it, `""` while it is safe.
static func _losing_line(gathered: Dictionary) -> String:
	var strip: Dictionary = gathered["strip"]
	var texts: Array = []
	for warning in strip.get(WorkStrip.M_WARN_LINES, []):
		texts.append(String(warning))
	texts.append(String(_work_row(gathered).get("note", "")))
	var lost := ""
	var tools := ""
	var hands := false
	for text: String in texts:
		for part: String in text.split("\n", false):
			if JobModel.is_rung_loss(part):
				lost = part.trim_suffix(".")
			elif part == HudWorkVocab.WORK_ROW_UNDER_KEPT_NOTE:
				hands = true
			elif _is_tools_note(part):
				tools = JobModel.capitalised(part.get_slice(" — ", 1))
	if lost == "" and not hands and tools == "":
		return ""
	var head := J.SLIPPING_NOW if lost == "" else lost
	var f: Dictionary = gathered["facts"]
	var needed := int((f["tile_info"] as Dictionary).get("patch_upkeep_workers_needed", 0))
	if tools != "":
		return J.TOOLS_LOSS % [head, tools]
	if hands and int(f["staffed_crew"]) < maxi(needed, 1):
		return J.ADD_HANDS_LOSS % head
	return head + "."


static func _is_tools_note(text: String) -> bool:
	return text == HudWorkVocab.WORK_ROW_UNDER_KEPT_TOOLS_NOTE \
		or text.begins_with(HudWorkVocab.WORK_ROW_UNDER_KEPT_TOOLS_NAMED_FORMAT.get_slice("%s", 0))


## Every other sentence about losing the ground is folded into `_losing_line`.
static func _is_losing_sentence(text: String) -> bool:
	return JobModel.is_rung_loss(text) or text == HudWorkVocab.WORK_ROW_UNDER_KEPT_NOTE or _is_tools_note(text)


static func _notes(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var home: Dictionary = gathered["take"]["home"]
	var model: Dictionary = gathered["take"]["model"]
	var strip: Dictionary = gathered["strip"]
	var chart: Dictionary = f["chart"]
	var lines: Array = []
	for note in home.get(JobReads.YIELD_MODEL_NOTES, []):
		lines.append(JobModel.line(String(note)))
	var overdraw := bool(model.get(JobReads.YIELD_MODEL_OVERDRAW, false))
	if overdraw:
		var over := JobModel.line(HudSelectionVocab.WARN_WORD_TAKING_TOO_MUCH)
		over["tone"] = LookStyle.Tone.INK
		lines.append(over)
	for row: Dictionary in model.get(JobReads.YIELD_MODEL_ROWS, []):
		if row.has(SourceForecast.YIELD_ROW_AFTER):
			lines.append(JobModel.settles(float(row[SourceForecast.YIELD_ROW_AFTER]),
				JobModel.account_word(String(row.get(SourceForecast.YIELD_ROW_ACCOUNT, "")))))
	# The party section carries the rot of a far job.
	var rot := String(home.get(JobReads.YIELD_MODEL_ROT, ""))
	if rot != "" and _party_lines(gathered).is_empty():
		lines.append(JobModel.line(rot, true))
	var teaching: Dictionary = chart.get("teaching_note", {})
	if String(teaching.get("text", "")) != "":
		lines.append(JobModel.line(String(teaching["text"])))
	var preview := _preview(gathered)
	if not preview.is_empty():
		lines.append(JobModel.line(String(preview["text"]), bool(preview["warn"]), String(preview["tip"])))
	for warning in strip.get(WorkStrip.M_WARN_LINES, []):
		if not (overdraw and String(warning) == HudWorkVocab.WORK_WARN_OVERDRAW_LINE):
			lines.append(JobModel.warn_line(String(warning), strip))
	for key in [WorkStrip.M_INFO_TIP, WorkStrip.M_RUNG_TIP]:
		if String(strip.get(key, "")) != "":
			lines.append(JobModel.line(String(strip[key])))
	if String(strip.get(WorkStrip.M_HANDS_TO_BENCH, "")) != "":
		lines.append(JobModel.line(String(strip[WorkStrip.M_HANDS_TO_BENCH]), true))
	var row := _work_row(gathered)
	if String(row.get("foreign_build", "")) != "":
		lines.append(JobModel.foreign_line(row))
	if String(row.get("note", "")) != "":
		lines.append(JobModel.line(String(row["note"]), true))
	# The take's likely range goes with the forecast, not with a row's own figure.
	if String(row.get("muted_note", "")) != "" and not _states_the_row(gathered):
		lines.append(JobModel.line(String(row["muted_note"])))
	var out := JobModel.said_once(lines).filter(func(entry: Dictionary) -> bool:
		return not _is_losing_sentence(String(entry["text"])))
	var losing := _losing_line(gathered)
	if losing != "":
		out.append(JobModel.line(losing, true))
	return out
