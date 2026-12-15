class_name VitalsIssues

## **THE VITALS ROWS' ISSUE MODEL** (#1008). A vitals row (Food, Fodder, Upkeep, Morale, Beliefs, Growth)
## is ONE line; what is wrong with it is an ISSUE, shown as a small severity mark after the row's label
## and as a card at the top of the row's click-to-open popover. Each producer here reads only published
## band fields and the helpers that already judge them (`DetailFormat.*_is_concerning`, `BandFoodStatus`,
## `HudStorageVocab`, `HudBooksVocab`) and derives nothing new.
##
## An issue is `{tone, title, figure, count, bar, factors, pips, chips, actions}` (keys in
## `HudVitalsVocab`); `VitalsIssueCard` draws it. All-static, stateless.

# ---- tone helpers ----------------------------------------------------------------------------------
static func tone_color(tone: String) -> Color:
	match tone:
		HudVitalsVocab.TONE_DANGER:
			return HudStyle.DANGER
		HudVitalsVocab.TONE_WARN:
			return HudStyle.WARN
	return HudStyle.INFO

static func tone_hex(tone: String) -> String:
	match tone:
		HudVitalsVocab.TONE_DANGER:
			return HudStyle.DANGER_HEX
		HudVitalsVocab.TONE_WARN:
			return HudStyle.WARN_HEX
	return HudStyle.INFO_HEX

## The sprite key a tone's mark wears: the shared hazard triangle for warn and danger, the circled `i`.
static func tone_symbol(tone: String) -> String:
	return SymbolSprites.KEY_INFO if tone == HudVitalsVocab.TONE_INFO else SymbolSprites.KEY_WARN

static func tone_rank(tone: String) -> int:
	return int(HudVitalsVocab.TONE_RANK.get(tone, 0))

static func worst_tone(issues: Array) -> String:
	var worst := HudVitalsVocab.TONE_INFO
	for issue in issues:
		var tone := String((issue as Dictionary).get(HudVitalsVocab.KEY_TONE, HudVitalsVocab.TONE_INFO))
		if tone_rank(tone) > tone_rank(worst):
			worst = tone
	return worst

## A row's mark for its issues: the worst tone and the count (shown only above one). `{}` for none.
static func mark_of(issues: Array) -> Dictionary:
	if issues.is_empty():
		return {}
	var count := 0
	for issue in issues:
		count += int((issue as Dictionary).get(HudVitalsVocab.KEY_COUNT, HudVitalsVocab.ISSUE_DEFAULT_COUNT))
	return mark(worst_tone(issues), count, count > 1)

static func mark(tone: String, count: int, show_count: bool) -> Dictionary:
	return {HudVitalsVocab.MARK_TONE: tone, HudVitalsVocab.MARK_COUNT: count,
		HudVitalsVocab.MARK_SHOW_COUNT: show_count}

## The BBCode of one mark: the tinted art, then the count when shown, small and in the tone's ink. (A danger
## mark is NOT wrapped in `[pulse]`: measured, that effect animates glyphs and leaves an `[img]` still.)
static func mark_bbcode(mark_state: Dictionary) -> String:
	var tone := String(mark_state.get(HudVitalsVocab.MARK_TONE, HudVitalsVocab.TONE_INFO))
	var img := SymbolSprites.bbcode(tone_symbol(tone), SymbolSprites.INLINE_PX, tone_color(tone))
	if img == "":
		img = SymbolSprites.swap_glyph_hex(HudSelectionVocab.RUNG_HAZARD_GLYPH, tone_hex(tone))
	if bool(mark_state.get(HudVitalsVocab.MARK_SHOW_COUNT, false)):
		img += "[font_size=%d][color=#%s]%d[/color][/font_size]" % [HudVitalsVocab.MARK_COUNT_FONT_SIZE,
			tone_hex(tone), int(mark_state.get(HudVitalsVocab.MARK_COUNT, 0))]
	return img

# ---- builders ---------------------------------------------------------------------------------------
static func _issue(tone: String, title: String, figure: String) -> Dictionary:
	return {HudVitalsVocab.KEY_TONE: tone, HudVitalsVocab.KEY_TITLE: title, HudVitalsVocab.KEY_FIGURE: figure,
		HudVitalsVocab.KEY_COUNT: HudVitalsVocab.ISSUE_DEFAULT_COUNT,
		HudVitalsVocab.KEY_BAR: [], HudVitalsVocab.KEY_FACTORS: [], HudVitalsVocab.KEY_PIPS: {},
		HudVitalsVocab.KEY_CHIPS: [], HudVitalsVocab.KEY_ACTIONS: []}

static func _segment(share: float, color: Color, label: String, hatch: bool = false) -> Dictionary:
	return {HudVitalsVocab.KEY_SHARE: share, HudVitalsVocab.KEY_COLOR: color,
		HudVitalsVocab.KEY_LABEL: label, HudVitalsVocab.KEY_HATCH: hatch}

static func _chip(text: String, color: Color) -> Dictionary:
	return {HudVitalsVocab.KEY_TEXT: text, HudVitalsVocab.KEY_COLOR: color}

static func _action(label: String, action: StringName, primary: bool) -> Dictionary:
	return {HudVitalsVocab.KEY_LABEL: label, HudVitalsVocab.KEY_ACTION: action,
		HudVitalsVocab.KEY_PRIMARY: primary}

static func muted_green() -> Color:
	return HudStyle.HEALTHY.darkened(HudVitalsVocab.MUTED_GREEN_DARKEN)

## Segments whose raw amounts are normalised to shares of their sum; segments under `floor` are dropped.
static func _bar(parts: Array, floor_value: float) -> Array:
	var total := 0.0
	for part in parts:
		if float(part[0]) >= floor_value:
			total += float(part[0])
	var out: Array = []
	if total <= 0.0:
		return out
	for part in parts:
		if float(part[0]) >= floor_value:
			out.append(_segment(float(part[0]) / total, part[1], part[2], bool(part[3])))
	return out

static func _capitalized(text: String) -> String:
	return text.substr(0, 1).to_upper() + text.substr(1)

# ---- Food ---------------------------------------------------------------------------------------------
## `books` is the faction's sedentarization entry (the books are faction-wide); `{}` when none.
static func food_issues(band: Dictionary, catalog: Array, books: Dictionary = {}) -> Array:
	var issues: Array = []
	var turns := float(band.get("turns_of_food", BandFoodStatus.UNLIMITED_TURNS))
	var hands := _action(HudVitalsVocab.ACTION_MORE_HANDS, HudVitalsVocab.ACTION_WORK_TAB, false)
	if DetailFormat.band_is_starving(band):
		var short := DetailFormat.band_food_shortfall(band)
		var issue := _issue(HudVitalsVocab.TONE_DANGER, HudVitalsVocab.TITLE_WENT_HUNGRY,
			HudVitalsVocab.FIGURE_SHORT_FORMAT % SourceForecast.format_magnitude(short))
		var need := DetailFormat.band_food_need(band)
		var eaten := maxf(need - short, 0.0)
		issue[HudVitalsVocab.KEY_BAR] = _bar([
			[eaten, muted_green(), "%s %s" % [HudVitalsVocab.LEGEND_EATEN, SourceForecast.format_magnitude(eaten)], false],
			[short, HudStyle.DANGER, "%s %s" % [HudVitalsVocab.LEGEND_SHORT, SourceForecast.format_magnitude(short)], true],
		], 0.0)
		issue[HudVitalsVocab.KEY_ACTIONS] = [hands]
		issues.append(issue)
	elif DetailFormat.food_is_concerning(band):
		var tone := HudVitalsVocab.TONE_DANGER if BandFoodStatus.is_critical(turns) else HudVitalsVocab.TONE_WARN
		var issue := _issue(tone, HudVitalsVocab.TITLE_RUNNING_LOW, DetailFormat.food_turns_text(turns))
		issue[HudVitalsVocab.KEY_ACTIONS] = [hands]
		issues.append(issue)
	var spoil := HudStorageVocab.spoil_total(band)
	if spoil >= HudStorageVocab.FOOD_EPSILON:
		issues.append(_spoil_issue(band, catalog, spoil))
	if HudBooksVocab.is_over_room(books):
		var kept := int(books.get(HudBooksVocab.KEPT_KEY, 0))
		var room := int(books.get(HudBooksVocab.ROOM_KEY, 0))
		var issue := _issue(HudVitalsVocab.TONE_WARN, HudVitalsVocab.TITLE_LOSING_COUNT,
			HudVitalsVocab.FIGURE_GOES_MISSING_FORMAT % HudBooksVocab.miscount_percent(books))
		issue[HudVitalsVocab.KEY_PIPS] = {HudVitalsVocab.KEY_FILLED: room, HudVitalsVocab.KEY_OVER: kept - room,
			HudVitalsVocab.KEY_TOTAL: kept, HudVitalsVocab.KEY_LABEL: HudVitalsVocab.PIPS_BOOKS_FORMAT % [kept, room]}
		issue[HudVitalsVocab.KEY_ACTIONS] = [_action(HudVitalsVocab.ACTION_LEARN_WRITING,
			HudVitalsVocab.ACTION_KNOWLEDGE, false)]
		issues.append(issue)
	return issues

static func _spoil_issue(band: Dictionary, catalog: Array, spoil: float) -> Dictionary:
	var income := DetailFormat.band_food_income(band)
	var surplus := income > float(band.get(HudStorageVocab.FOOD_NEED_KEY, 0.0))
	var issue := _issue(HudVitalsVocab.TONE_INFO if surplus else HudVitalsVocab.TONE_WARN,
		HudVitalsVocab.TITLE_SPOILING, HudVitalsVocab.FIGURE_PER_TURN_FORMAT % HudStorageVocab.format_food(spoil))
	var eaten := float(band.get("food_consumption", 0.0))
	var kept := maxf(income - eaten - spoil, 0.0)
	var f := HudStorageVocab.format_food
	issue[HudVitalsVocab.KEY_BAR] = _bar([
		[eaten, muted_green(), "%s %s" % [HudVitalsVocab.LEGEND_EATEN, f.call(eaten)], false],
		[kept, HudStyle.SIGNAL, "%s %s" % [HudVitalsVocab.LEGEND_KEPT, f.call(kept)], false],
		[spoil, HudStyle.WARN, "%s %s" % [HudVitalsVocab.LEGEND_ROTS, f.call(spoil)], true],
	], HudStorageVocab.FOOD_EPSILON)
	var chips: Array = []
	for row_variant in band.get(HudStorageVocab.SPOIL_AHEAD_KEY, []):
		if not (row_variant is Dictionary):
			continue
		var amount := float((row_variant as Dictionary).get(HudStorageVocab.FOOD_KEY, 0.0))
		if amount >= HudStorageVocab.FOOD_EPSILON:
			chips.append(_chip(HudVitalsVocab.CHIP_KEEPING_FORMAT % [HudStorageVocab.keeping_word(
				String((row_variant as Dictionary).get(HudStorageVocab.KEEPING_KEY, ""))), f.call(amount)],
				HudStyle.INK_DIM))
	var actions: Array = []
	var best := HudStorageVocab.best_save_row(band)
	if not best.is_empty():
		var rack := _capitalized(HudStorageVocab.rung_name(catalog, String(best.get(HudStorageVocab.RUNG_KEY, ""))))
		if bool(best.get(HudStorageVocab.DECLARED_KEY, false)):
			chips.append(_chip(HudVitalsVocab.CHIP_BEING_BUILT_FORMAT % rack, HudStyle.SIGNAL))
		elif not bool(best.get(HudStorageVocab.LESSON_KNOWN_KEY, false)):
			chips.append(_chip(HudVitalsVocab.CHIP_NEEDS_STORAGE, HudStyle.INK_DIM))
		else:
			actions.append(_action(HudVitalsVocab.ACTION_SAVES_FORMAT % [rack,
				HudStorageVocab.saves_text(band, best)], HudVitalsVocab.ACTION_WORK_TAB_GROUNDWORK, true))
	if surplus:
		var chief := HudOrdersVocab.is_chief_owned(HudOrdersVocab.order_of(band, HudOrdersVocab.KIND_FOOD))
		actions.append(_action(HudVitalsVocab.ACTION_LOWER_FOOD_TARGET if chief
			else HudVitalsVocab.ACTION_FEWER_ON_FOOD, HudVitalsVocab.ACTION_WORK_TAB, false))
	issue[HudVitalsVocab.KEY_CHIPS] = chips
	issue[HudVitalsVocab.KEY_ACTIONS] = actions
	return issue

# ---- Fodder / Upkeep ----------------------------------------------------------------------------------
static func _runway_issue(turns: float) -> Dictionary:
	var tone := HudVitalsVocab.TONE_DANGER if BandFoodStatus.is_critical(turns) else HudVitalsVocab.TONE_WARN
	return _issue(tone, HudVitalsVocab.TITLE_RUNNING_LOW, DetailFormat.food_turns_text(turns))

static func fodder_issues(band: Dictionary) -> Array:
	if not DetailFormat.fodder_is_concerning(band):
		return []
	return [_runway_issue(float(band.get("turns_of_fodder", BandFoodStatus.UNLIMITED_TURNS)))]

static func upkeep_issues(band: Dictionary) -> Array:
	if not DetailFormat.material_upkeep_is_concerning(band):
		return []
	var worst := DetailFormat.band_material_worst(band)
	return [_runway_issue(float(worst.get(DetailFormat.MATERIAL_BILL_RUNWAY_KEY, BandFoodStatus.UNLIMITED_TURNS)))]

# ---- Morale -------------------------------------------------------------------------------------------
static func morale_issues(band: Dictionary, terrain_label: String, terrain_rating: String) -> Array:
	var morale := float(band.get("morale", 1.0))
	var delta := float(band.get("morale_delta", 0.0))
	if delta > -DetailFormat.MORALE_TREND_EPSILON or morale >= BandFoodStatus.warn_morale():
		return []
	var cause := int(band.get("morale_cause", DetailFormat.MORALE_CAUSE_NONE))
	var label := DetailFormat.morale_cause_label(cause, terrain_rating)
	if label == "":
		return []
	var tone := HudVitalsVocab.TONE_DANGER if morale < BandFoodStatus.critical_morale() else HudVitalsVocab.TONE_WARN
	var issue := _issue(tone, _capitalized(label),
		HudVitalsVocab.FIGURE_MORALE_FORMAT % (absf(delta) * HudVitalsVocab.PERCENT_SCALE))
	if cause == DetailFormat.MORALE_CAUSE_TERRAIN and terrain_label != "":
		issue[HudVitalsVocab.KEY_CHIPS] = [_chip(terrain_label, HudStyle.INK_DIM)]
	match cause:
		DetailFormat.MORALE_CAUSE_COHESION:
			issue[HudVitalsVocab.KEY_ACTIONS] = [_action(HudVitalsVocab.ACTION_SPLIT_LABEL,
				HudVitalsVocab.ACTION_SPLIT, false)]
		DetailFormat.MORALE_CAUSE_TERRAIN, DetailFormat.MORALE_CAUSE_COLD:
			if terrain_rating != TileHabitability.RATING_HOSPITABLE:
				issue[HudVitalsVocab.KEY_ACTIONS] = [_action(HudVitalsVocab.ACTION_MOVE_LABEL,
					HudVitalsVocab.ACTION_MOVE, false)]
		DetailFormat.MORALE_CAUSE_CULTURE:
			issue[HudVitalsVocab.KEY_ACTIONS] = [_action(HudVitalsVocab.ACTION_MOVE_LABEL,
				HudVitalsVocab.ACTION_MOVE, false)]
	return [issue]

# ---- Beliefs ------------------------------------------------------------------------------------------
## One issue per culture-pressure row of phase >= pulled, at most `CULTURE_PRESSURE_MAX_LINES`; the hidden
## remainder rides as a `+N more` chip on the last card.
static func beliefs_issues(band: Dictionary) -> Array:
	var issues: Array = []
	var hidden := 0
	for raw in Array(band.get(HudDisclosureVocab.CULTURE_PRESSURE_KEY, [])):
		var row: Dictionary = raw
		var phase := int(row.get("phase", 0))
		if phase < HudDisclosureVocab.CULTURE_PRESSURE_PHASE_PULLED:
			continue
		if issues.size() >= HudDisclosureVocab.CULTURE_PRESSURE_MAX_LINES:
			hidden += 1
			continue
		issues.append(_pressure_issue(row, phase))
	if hidden > 0 and not issues.is_empty():
		var last: Dictionary = issues[issues.size() - 1]
		(last[HudVitalsVocab.KEY_CHIPS] as Array).append(
			_chip(HudDisclosureVocab.CULTURE_PRESSURE_MORE_FORMAT % hidden, HudStyle.INK_DIM))
		# The mark counts every pull, the hidden ones too: the last card stands for itself plus the rest.
		last[HudVitalsVocab.KEY_COUNT] = int(last[HudVitalsVocab.KEY_COUNT]) + hidden
	return issues

static func _pressure_issue(row: Dictionary, phase: int) -> Dictionary:
	var people := FactionMark.faction_name(int(row.get("faction", HudConst.NO_FACTION_ID)))
	var figure := HudVitalsVocab.FIGURE_FACTOR_FORMAT % float(row.get("pressure", 0.0))
	var turns := int(row.get("turns_to_next", 0))
	var clock := HudDisclosureVocab.CULTURE_PRESSURE_TURNS_ONE if turns == 1 \
		else HudDisclosureVocab.CULTURE_PRESSURE_TURNS_FORMAT % turns
	var issue: Dictionary
	if phase >= HudDisclosureVocab.CULTURE_PRESSURE_PHASE_FORCED:
		return _issue(HudVitalsVocab.TONE_DANGER, HudVitalsVocab.TITLE_FORCED_FORMAT % people, figure)
	if phase == HudDisclosureVocab.CULTURE_PRESSURE_PHASE_ASKED:
		issue = _issue(HudVitalsVocab.TONE_WARN, HudVitalsVocab.TITLE_WANTS_FORMAT % people, figure)
		if turns > 0:
			issue[HudVitalsVocab.KEY_PIPS] = _clock_pips(turns, HudVitalsVocab.PIPS_FORCED_FORMAT % clock)
		return issue
	issue = _issue(HudVitalsVocab.TONE_INFO, HudVitalsVocab.TITLE_PULLED_FORMAT % people, figure)
	if not bool(row.get("close", false)):
		issue[HudVitalsVocab.KEY_CHIPS] = [_chip(HudVitalsVocab.CHIP_TOO_DIFFERENT, HudStyle.INK_DIM)]
	elif turns > 0:
		issue[HudVitalsVocab.KEY_PIPS] = _clock_pips(turns, HudVitalsVocab.PIPS_ASKS_FORMAT % clock)
	else:
		issue[HudVitalsVocab.KEY_CHIPS] = [_chip(HudVitalsVocab.CHIP_TOO_WEAK, HudStyle.INK_DIM)]
	return issue

static func _clock_pips(turns: int, label: String) -> Dictionary:
	return {HudVitalsVocab.KEY_FILLED: turns, HudVitalsVocab.KEY_OVER: 0, HudVitalsVocab.KEY_TOTAL: turns,
		HudVitalsVocab.KEY_LABEL: label}

# ---- Growth -------------------------------------------------------------------------------------------
static func growth_issues(band: Dictionary) -> Array:
	if not DetailFormat.growth_is_concerning(band):
		return []
	var stopped := DetailFormat.growth_is_stopped(band)
	var issue := _issue(HudVitalsVocab.TONE_DANGER if stopped else HudVitalsVocab.TONE_WARN,
		HudVitalsVocab.TITLE_BIRTHS_STOPPED if stopped else HudVitalsVocab.TITLE_BIRTHS_HELD,
		HudVitalsVocab.FIGURE_PERCENT_FORMAT % roundi(DetailFormat.band_fertility(band) * HudVitalsVocab.PERCENT_SCALE))
	var trend := float(band.get("fertility_trend", BandFoodStatus.FERTILITY_NEUTRAL))
	var factors := [
		[float(band.get("fertility_hunger", BandFoodStatus.FERTILITY_NEUTRAL)), DetailFormat.FERTILITY_LABEL_HUNGER],
		[float(band.get("fertility_reserve", BandFoodStatus.FERTILITY_NEUTRAL)), DetailFormat.FERTILITY_LABEL_RESERVE],
		[trend, DetailFormat.FERTILITY_LABEL_TREND_SHRINKING],
		[HudLineageVocab.ceiling_factor(band), DetailFormat.FERTILITY_LABEL_CEILING],
	]
	var epsilon := BandFoodStatus.fertility_breakdown_epsilon()
	var out: Array = []
	for entry in factors:
		var factor: float = entry[0]
		if factor < BandFoodStatus.FERTILITY_NEUTRAL - epsilon:
			out.append({HudVitalsVocab.KEY_LABEL: entry[1], HudVitalsVocab.KEY_SHARE: clampf(factor, 0.0, 1.0),
				HudVitalsVocab.KEY_VALUE_TEXT: HudVitalsVocab.FACTOR_VALUE_FORMAT % factor})
	issue[HudVitalsVocab.KEY_FACTORS] = out
	return [issue]
