class_name TribePage
extends RefCounted

## **THE TRIBE'S PAGE — the Band panel's subject one scale up from a band** (`.claude/rules/client/tribe-panel.md`).
## It builds two zones into the same `BandCityPanel`: `band` (the totalled People bar, the Food vital, the
## tribe's one scouting range, the levy ceiling) and `work` (one collapsed line per member band, then the
## tribe's shared works). A fresh instance is built per render; every act it offers is a Callable the
## controller handed in, so this file reads state and emits nothing.

## Collaborators.
var labor: HudBandLaborState = null
var members: Array = []
var tribe_id: int = HudTribeVocab.NO_TRIBE
var tribe_name: String = ""
## `Callable(band) -> String` — the client's one band-naming rule.
var name_of: Callable = Callable()
## The fold state, shared by reference with the controller: `"<tribe_id>:<band_id>" -> true` when open.
var open_folds: Dictionary = {}
var on_changed: Callable = Callable()
## `Callable(band)` — open a member band's own panel.
var on_open_band: Callable = Callable()
## `Callable(tiles: int)` — state the tribe's range.
var on_scout: Callable = Callable()
## `Callable(token: String)` — set the levy ceiling.
var on_levy: Callable = Callable()
## `Callable(work: Dictionary)` — stop one shared work.
var on_stop: Callable = Callable()
## `Callable(band) -> Control` — the band's rows exactly as the Band panel builds them.
var build_rows: Callable = Callable()
## `Callable(branch) -> String`, `Callable(x, y, branch, target_rung) -> String`.
var branch_label: Callable = Callable()
var rung_line: Callable = Callable()
## `Callable() -> ScrollContainer` (or null) — the sanctioned scroll host for a zone's stack.
var make_scroll: Callable = Callable()
## **CITY MODE** (#865): the page is a city's, `tribe_id` carries the city id, the Bands section is the Wards list (each
## row with its focus selector) and the Tribe zone opens on the failing line while the city is short.
var city_mode: bool = false
## `Callable(band, militia: int)` — set a member band's militia count (`warrior_settings militia=<n>`).
var on_militia: Callable = Callable()
## `Callable(band)` — a band's `⚠ N short of weapons` was pressed (opens its militia equipment grid).
var on_militia_alert: Callable = Callable()
## The guard unit (`ArmyTree.guard_unit`, `{}` in a sub-turn gap), the soldiers it is asked to hold and the unit its
## link opens the order of battle on, all set by the controller from the army section.
var guard: Dictionary = {}
var guard_want: int = 0
var guard_target: int = 0
## `Callable()` — the guard line's link: open the order of battle.
var on_guard: Callable = Callable()
## `Callable(band, token: String)` — set a ward's focus.
var on_focus: Callable = Callable()

# ---- "Toward <stage>" ------------------------------------------------------------------------------------

## **THE NEXT SETTLEMENT STAGE AND WHAT IT STILL ASKS**, off a cohort's `settlement_progress`: a header (the stage's
## sprite, else its emoji, then `Toward City`) and one short bar per criterion the stage asks. `null` when the block
## is empty (`stage_id == ""`: the top stage, a standing city's ward, a foreign band). Static, so the tribe page and
## the band page (a band in no tribe) build the one readout.
static func build_settlement_block(progress: Dictionary) -> VBoxContainer:
	var stage_id := String(progress.get(HudTribeVocab.SP_STAGE_ID, ""))
	if stage_id == "":
		return null
	var block := VBoxContainer.new()
	block.set_meta(HudTribeVocab.SETTLEMENT_BLOCK_META, stage_id)
	block.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	block.add_theme_constant_override("separation", HudTribeVocab.SETTLEMENT_BLOCK_SEPARATION)
	var head := HBoxContainer.new()
	head.add_child(HudWidgets.build_marker_icon(StageSprites.for_stage(stage_id),
		String(progress.get(HudTribeVocab.SP_STAGE_ICON, "")), HudTribeVocab.SETTLEMENT_ICON_BOX,
		HudTribeVocab.SETTLEMENT_ICON_FONT_SIZE))
	var title := Label.new()
	title.text = HudTribeVocab.SETTLEMENT_HEADER_FORMAT % String(progress.get(HudTribeVocab.SP_STAGE_LABEL, stage_id))
	title.add_theme_color_override("font_color", HudStyle.INK)
	head.add_child(title)
	block.add_child(head)
	var people_need := int(progress.get(HudTribeVocab.SP_PEOPLE_NEED, 0))
	if people_need > 0:
		var linked := int(progress.get(HudTribeVocab.SP_PEOPLE_LINKED, 0))
		var total := int(progress.get(HudTribeVocab.SP_PEOPLE, linked))
		var note := HudTribeVocab.SETTLEMENT_UNLINKED_FORMAT % (total - linked) if linked < total else ""
		block.add_child(_settlement_row(HudTribeVocab.SETTLEMENT_ROW_PEOPLE, HudTribeVocab.SETTLEMENT_PEOPLE_LABEL,
			float(linked), float(people_need), note))
	_add_store_row(block, progress)
	var food_need := float(progress.get(HudTribeVocab.SP_FOOD_NEED, 0.0))
	if food_need > 0.0:
		block.add_child(_settlement_row(HudTribeVocab.SETTLEMENT_ROW_FOOD, HudTribeVocab.SETTLEMENT_FOOD_LABEL,
			float(progress.get(HudTribeVocab.SP_FOOD, 0.0)), food_need, ""))
	var belief_need := float(progress.get(HudTribeVocab.SP_BELIEF_NEED, 0.0))
	if belief_need > 0.0:
		block.add_child(_settlement_row(HudTribeVocab.SETTLEMENT_ROW_BELIEF, HudTribeVocab.SETTLEMENT_BELIEF_LABEL,
			float(progress.get(HudTribeVocab.SP_BELIEF, 0.0)), belief_need, ""))
	return block

## The store criterion: a met store is a done mark alone; one being built carries a bar at its fraction; otherwise the
## amber need and, when the band holds a lesser store, what it has.
static func _add_store_row(block: VBoxContainer, progress: Dictionary) -> void:
	var need_label := String(progress.get(HudTribeVocab.SP_STORE_NEED_LABEL, ""))
	if need_label == "" and String(progress.get(HudTribeVocab.SP_STORE_NEED_RUNG, "")) == "":
		return
	var row := _settlement_row_shell(HudTribeVocab.SETTLEMENT_ROW_STORE)
	var fraction := clampf(float(progress.get(HudTribeVocab.SP_STORE_BUILD_FRACTION, 0.0)), 0.0, 1.0)
	if bool(progress.get(HudTribeVocab.SP_STORE_MET, false)):
		row.add_child(_settlement_head(HudTribeVocab.SETTLEMENT_STORE_MET_FORMAT % need_label, "", true))
	elif fraction > 0.0:
		row.add_child(_settlement_head(HudTribeVocab.SETTLEMENT_STORE_BUILDING_FORMAT % need_label, "", false))
		row.add_child(_settlement_bar(fraction, false))
	else:
		var needs := Label.new()
		needs.text = HudTribeVocab.SETTLEMENT_STORE_NEEDED_FORMAT % need_label.to_lower()
		needs.add_theme_color_override("font_color", HudStyle.WARN)
		row.add_child(needs)
		var have := String(progress.get(HudTribeVocab.SP_STORE_HAVE_LABEL, ""))
		if have != "":
			row.add_child(_settlement_note(HudTribeVocab.SETTLEMENT_STORE_HAS_FORMAT % have))
	block.add_child(row)

static func _settlement_row_shell(row_id: String) -> VBoxContainer:
	var row := VBoxContainer.new()
	row.set_meta(HudTribeVocab.SETTLEMENT_ROW_META, row_id)
	row.add_theme_constant_override("separation", HudTribeVocab.SETTLEMENT_ROW_SEPARATION)
	return row

## One bar row: `label ........ have / need`, the bar, and an optional quiet note. Met reads full, HEALTHY, with the mark.
static func _settlement_row(row_id: String, label: String, have: float, need: float, note: String) -> VBoxContainer:
	var row := _settlement_row_shell(row_id)
	var met := have >= need
	row.add_child(_settlement_head(label, HudTribeVocab.SETTLEMENT_FIGURE_FORMAT % [int(floor(have)), int(round(need))], met))
	row.add_child(_settlement_bar(clampf(have / need, 0.0, 1.0), met))
	if note != "":
		row.add_child(_settlement_note(note))
	return row

static func _settlement_head(label: String, figure: String, met: bool) -> HBoxContainer:
	var head := HBoxContainer.new()
	var key := Label.new()
	key.text = label
	key.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	key.add_theme_color_override("font_color", HudStyle.HEALTHY if met else HudStyle.INK)
	head.add_child(key)
	if figure != "":
		var value := Label.new()
		value.text = figure
		value.add_theme_color_override("font_color", HudStyle.INK_DIM)
		head.add_child(value)
	if met:
		var mark := Label.new()
		mark.text = HudTribeVocab.SETTLEMENT_DONE_MARK
		mark.set_meta(HudTribeVocab.SETTLEMENT_MARK_META, true)
		mark.add_theme_color_override("font_color", HudStyle.HEALTHY)
		head.add_child(mark)
	return head

static func _settlement_bar(fraction: float, met: bool) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.value = fraction
	bar.custom_minimum_size = Vector2(0.0, HudTribeVocab.SETTLEMENT_BAR_HEIGHT)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_theme_stylebox_override("background", _settlement_box(HudStyle.LINE_SOFT))
	bar.add_theme_stylebox_override("fill", _settlement_box(HudStyle.HEALTHY if met else HudStyle.SIGNAL))
	bar.set_meta(HudTribeVocab.SETTLEMENT_BAR_META, fraction)
	return bar

static func _settlement_box(color: Color) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = color
	box.set_corner_radius_all(HudTribeVocab.SETTLEMENT_BAR_RADIUS)
	return box

static func _settlement_note(text: String) -> Label:
	var note := Label.new()
	note.text = text
	note.set_meta(HudTribeVocab.SETTLEMENT_NOTE_META, true)
	note.add_theme_font_size_override("font_size", HudTribeVocab.SETTLEMENT_NOTE_FONT_SIZE)
	note.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	return note

# ---- the band zone -----------------------------------------------------------------------------------

func build_band_zone() -> VBoxContainer:
	var col := HudWidgets.make_zone_column()
	col.set_meta(HudTribeVocab.CITY_PAGE_META if city_mode else HudTribeVocab.TRIBE_PAGE_META, tribe_id)
	var stack := col
	var scroll: Variant = make_scroll.call(HudTribeVocab.BAND_SCROLL_NAME) if make_scroll.is_valid() else null
	if scroll is ScrollContainer:
		col.add_child(scroll)
		stack = HudWidgets.make_zone_column()
		stack.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		(scroll as ScrollContainer).add_child(stack)
	if city_mode:
		var failing := _build_failing_line()
		if failing != null:
			stack.add_child(failing)
	var toward := build_settlement_block(
		TribeRoster.address_band(members).get(HudTribeVocab.KEY_SETTLEMENT_PROGRESS, {}))
	if toward != null:
		stack.add_child(toward)
	stack.add_child(_build_food_label())
	var people := _build_people_block()
	if people != null:
		stack.add_child(people)
	stack.add_child(_build_scout_block())
	stack.add_child(_build_levy_block())
	return col

## `Failing: short of a granary · 14 turns left`, amber, while the city's decay clock runs; `null` otherwise.
func _build_failing_line() -> Label:
	var text := failing_text(TribeRoster.address_band(members))
	if text == "":
		return null
	var label := HudWidgets.alloc_hint_label(text)
	label.add_theme_color_override("font_color", HudStyle.WARN)
	label.set_meta(HudTribeVocab.CITY_FAILING_META, text)
	HudWidgets.set_label_tooltip(label, HudTribeVocab.CITY_FAILING_TOOLTIP)
	return label

## The failing sentence off one ward's city block, `""` while the city holds (`city_failing_turns` 0). What it is short
## of is the `city_short_of` bits, named in the row's own order and joined `A, B and C`; the turns left are the grace
## less the turns already failed, never below 1.
static func failing_text(ward: Dictionary) -> String:
	var failed := int(ward.get(HudTribeVocab.KEY_CITY_FAILING_TURNS, 0))
	if failed <= 0:
		return ""
	var bits := int(ward.get(HudTribeVocab.KEY_CITY_SHORT_OF, 0))
	var parts: Array[String] = []
	for part in HudTribeVocab.SHORT_OF_PARTS:
		if bits & int(part["bit"]) != 0:
			parts.append(String(part["phrase"]))
	var short_of := ""
	if parts.size() == 1:
		short_of = parts[0]
	elif parts.size() > 1:
		short_of = HudTribeVocab.SHORT_OF_JOIN.join(parts.slice(0, parts.size() - 1)) \
			+ HudTribeVocab.SHORT_OF_LAST_JOIN + parts[parts.size() - 1]
	var left := maxi(int(ward.get(HudTribeVocab.KEY_CITY_GRACE_TURNS, 0)) - failed, 1)
	return HudTribeVocab.CITY_FAILING_ONE_TURN % short_of if left == 1 \
		else HudTribeVocab.CITY_FAILING_FORMAT % [short_of, left]

## The Food vital, summed across the members: the stock is the sum, the net is the sum, and the runway
## is the summed stock over the summed meal (`food_need`) — a band's own page reads the sim's runway, and
## a tribe has no sim runway to read.
func _build_food_label() -> RichTextLabel:
	var stock := 0.0
	var net := 0.0
	var need := 0.0
	for band in members:
		stock += DetailFormat.band_provisions(band)
		net += DetailFormat.band_net_food(band)
		need += DetailFormat.band_food_need(band)
	var turns := BandFoodStatus.UNLIMITED_TURNS
	if need >= SourceForecast.FOOD_FLOW_MIN:
		turns = stock / need
	var ctx := DetailFormat.Context.new()
	ctx.food_turns = turns
	var line := HudTribeVocab.FOOD_ROW_FORMAT % [int(round(stock)), DetailFormat.food_turns_text(turns)]
	line += HudTribeVocab.FOOD_NET_FORMAT % [
		HudStyle.HEALTHY_HEX if net >= 0.0 else HudStyle.DANGER_HEX, SourceForecast.format_yield(net)]
	var label := RichTextLabel.new()
	label.bbcode_enabled = true
	label.fit_content = true
	label.scroll_active = false
	label.autowrap_mode = TextServer.AUTOWRAP_WORD
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.set_meta(HudTribeVocab.FOOD_LABEL_META, true)
	label.text = DetailFormat.detail_bbcode([line], ctx)
	return label

## The one People bar, totalled across the members.
func _build_people_block() -> VBoxContainer:
	var children := 0
	var working := 0
	var idle := 0
	var elders := 0
	var total := 0
	var away := 0
	var parts: Dictionary = {}
	for band in members:
		children += int(band.get("children", 0))
		elders += int(band.get("elders", 0))
		total += int(band.get("size", 0))
		var split := labor.people_split(band)
		working += int(split["working"])
		idle += int(split["idle"])
		away += labor.band_party_workers(band)
		var band_parts := labor.working_breakdown(band)
		for label in band_parts:
			parts[label] = int(parts.get(label, 0)) + int(band_parts[label])
	if total <= 0:
		return null
	var segments := HudWidgets.people_segments(children, working, idle, elders, parts,
		HudWorkVocab.IDLE_CARD_NUMBER_FACTION_FORMAT % idle)
	var block := HudWidgets.make_zone_block()
	block.add_child(HudWidgets.zone_head(HudWorkVocab.ZONE_HEADER_PEOPLE,
		HudWidgets.people_head_readout(total, away), null, HudStyle.INK_DIM,
		HudWorkVocab.PEOPLE_AWAY_TOOLTIP_FORMAT % away if away > 0 else ""))
	block.add_child(HudWidgets.build_composition_bar(segments))
	var chip := Label.new()
	chip.text = (HudTribeVocab.CITY_WARDS_CHIP_FORMAT if city_mode else HudTribeVocab.BANDS_CHIP_FORMAT) % members.size()
	chip.add_theme_font_size_override("font_size", HudWorkVocab.COMPOSITION_KEY_FONT_SIZE)
	chip.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	block.add_child(HudWidgets.build_composition_key(segments, chip))
	return block

## The tribe's one scouting range: the stepper, then one line saying how the edge is covered.
func _build_scout_block() -> VBoxContainer:
	var block := HudWidgets.make_zone_block()
	block.add_child(HudWidgets.zone_head(HudTribeVocab.SCOUT_HEAD, ""))
	var anchor := TribeRoster.address_band(members)
	var tiles := int(anchor.get(HudTribeVocab.KEY_SCOUTING_RANGE, 0))
	var stepper := HBoxContainer.new()
	stepper.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
	HudWidgets.add_range_stepper(stepper, tiles, HudBandLaborState.scouting_range_max(anchor),
		func(n: int) -> void: on_scout.call(n))
	block.add_child(stepper)
	var line := scout_edge_line(tiles)
	if line.text != "":
		var label := HudWidgets.alloc_hint_label(line.text)
		label.set_meta(HudTribeVocab.SCOUT_LINE_META, line.text)
		if String(line.tooltip) != "":
			HudWidgets.set_label_tooltip(label, String(line.tooltip))
		if line.short:
			label.add_theme_color_override("font_color", HudStyle.WARN)
		block.add_child(label)
	return block

## `{text, short, tooltip}`: "N scouts out, all +T tiles watched" when every member's side is watched (the tooltip
## names who is covering whose side, when anyone is), else the first member whose side is still short:
## "Not enough scouts: X's side sees only +R of +T tiles", or "... X's side is unwatched" at reach 0.
## `scouting_stretch` is a FRACTION (the member's share of the tribe's edge), so it is compared as a float: truncating
## it to an int read every share below 1 as 0. A member with a share of 0 has no side and is ignored. A row's
## `workers` already counts the heads it lent to others, and `scouting_reach` the heads lent to it, so the total is
## the sum of `workers` and nothing is added to it.
func scout_edge_line(tiles: int) -> Dictionary:
	if tiles <= 0:
		return {"text": "", "short": false, "tooltip": ""}
	var scouts := 0
	var short_name := ""
	var short_reach := 0
	var lenders: Array[String] = []
	var borrowers: Array[String] = []
	for band in members:
		var row := _scout_row(band)
		if row.is_empty() or float(row.get(HudTribeVocab.ROW_SCOUTING_STRETCH, 0.0)) <= 0.0:
			continue
		scouts += int(row.get("workers", 0))
		var band_name := String(name_of.call(band))
		var reach := int(row.get(HudTribeVocab.ROW_SCOUTING_REACH, 0))
		if reach < tiles and short_name == "":
			short_name = band_name
			short_reach = reach
		if int(row.get(HudTribeVocab.ROW_SCOUTS_LENT, 0)) > 0:
			lenders.append(band_name)
		if int(row.get(HudTribeVocab.ROW_SCOUTS_BORROWED, 0)) > 0:
			borrowers.append(band_name)
	if short_name != "":
		var text := HudTribeVocab.SCOUT_UNWATCHED_FORMAT % short_name if short_reach <= 0 \
			else HudTribeVocab.SCOUT_PARTIAL_FORMAT % [short_name, short_reach, tiles]
		return {"text": text, "short": true, "tooltip": ""}
	var tooltip := ""
	if not lenders.is_empty() and not borrowers.is_empty():
		tooltip = (HudTribeVocab.SCOUT_COVER_FORMAT if lenders.size() == 1 else HudTribeVocab.SCOUT_COVER_MANY_FORMAT) \
			% [_join_names(lenders), _join_names(borrowers)]
	return {"text": HudTribeVocab.SCOUT_EDGE_ONE % tiles if scouts == 1 \
		else HudTribeVocab.SCOUT_EDGE_FORMAT % [scouts, tiles], "short": false, "tooltip": tooltip}

## `A`, `A and B`, `A, B and C`.
static func _join_names(names: Array[String]) -> String:
	if names.size() <= 1:
		return names[0] if names.size() == 1 else ""
	return HudTribeVocab.SCOUT_NAME_JOIN.join(names.slice(0, names.size() - 1)) \
		+ HudTribeVocab.SCOUT_NAME_LAST_JOIN + names[names.size() - 1]

static func _scout_row(band: Dictionary) -> Dictionary:
	for row_variant in HudBandLaborState.labor_assignments_of(band):
		if row_variant is Dictionary and String((row_variant as Dictionary).get(
				HudTribeVocab.ROW_KIND, "")).to_lower() == HudConst.LABOR_KIND_SCOUT:
			return row_variant
	return {}

## The levy ceiling, a four-way option picker.
func _build_levy_block() -> VBoxContainer:
	var block := HudWidgets.make_zone_block()
	block.add_child(HudWidgets.zone_head(HudTribeVocab.LEVY_HEAD, ""))
	var ceiling := TribeRoster.levy_ceiling(members)
	var entries: Array = []
	var selected := HudWidgets.NO_ENTRY_SELECTED
	for i in range(HudTribeVocab.LEVY_LEVELS.size()):
		var level: Dictionary = HudTribeVocab.LEVY_LEVELS[i]
		if int(level["ceiling"]) == ceiling:
			selected = i
		var token := String(level["token"])
		entries.append({"label": String(level["label"]), "on_pick": func() -> void: on_levy.call(token)})
	var face := String(HudTribeVocab.LEVY_LEVELS[selected]["label"]) if selected >= 0 else ""
	var picker := HudWidgets.build_option_picker(entries, selected, face, HudTribeVocab.LEVY_TOOLTIP)
	picker.set_meta(HudTribeVocab.LEVY_PICKER_META, ceiling)
	block.add_child(picker)
	block.add_child(_build_guard_line())
	return block

## `Kestrel Guard · 12 soldiers` (`· 4 of 8 soldiers` while it wants more than stand) with the link that opens the order of
## battle, beside the levy ceiling that sets how many the tribe asks of its bands. The guard always exists, 0 soldiers
## included; with no guard unit in the army section (a sub-turn gap) there is no line at all.
func _build_guard_line() -> HBoxContainer:
	var line := HBoxContainer.new()
	line.name = "GuardLine"
	if guard.is_empty():
		return line
	line.add_theme_constant_override("separation", HudTribeVocab.BAND_LINE_SEPARATION)
	var standing := int(guard.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	var guard_name := String(guard.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	var text := HudBattleVocab.GUARD_LINE_FORMAT % [guard_name, ArmyTree.warriors_text(standing)]
	if guard_want > standing:
		text = HudBattleVocab.GUARD_LINE_WANT_FORMAT % [guard_name, standing, guard_want]
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.INK_DIM)
	line.add_child(label)
	if on_guard.is_valid():
		var link := HudWidgets.build_inline_link(HudBattleVocab.GUARD_LINE_LINK, HudStyle.INK,
			func() -> void: on_guard.call(guard_target))
		link.name = "GuardLink"
		link.tooltip_text = HudBattleVocab.GUARD_LINE_TOOLTIP
		line.add_child(link)
	return line

## A member band's militia: `Militia  − 2 +` and, when its weapons fall short, the amber alert that opens its grid.
func _build_militia_row(band: Dictionary) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "MilitiaRow"
	row.add_theme_constant_override("separation", HudTribeVocab.BAND_LINE_SEPARATION)
	var key := Label.new()
	key.text = HudBattleVocab.MILITIA_CARD_TITLE
	key.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
	key.add_theme_color_override("font_color", HudStyle.INK_DIM)
	row.add_child(key)
	var count := MilitiaCard.militia_of(band)
	var cap := MilitiaCard.working_age_of(band)
	HudWidgets.add_stepper_controls(row, count, count < cap,
		func(n: int) -> void: on_militia.call(band, clampi(n, 0, cap)), true, {}, HudWorkVocab.STEPPER_NO_IDLE_REASON)
	var short := MilitiaCard.short_of(band)
	if short > 0:
		var alert := Button.new()
		alert.name = "MilitiaShortAlert"
		alert.text = HudBattleVocab.MILITIA_SHORT_FORMAT % short
		alert.tooltip_text = HudBattleVocab.MILITIA_SHORT_TOOLTIP
		alert.focus_mode = Control.FOCUS_NONE
		alert.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
		HudStyle.apply_link_button(alert, HudStyle.WARN)
		alert.pressed.connect(func() -> void: on_militia_alert.call(band))
		row.add_child(alert)
	return row

# ---- the work zone -----------------------------------------------------------------------------------

func build_work_zone() -> VBoxContainer:
	var col := HudWidgets.make_zone_column()
	col.add_theme_constant_override("separation", HudWorkVocab.ZONE_BLOCK_SEPARATION)
	var stack := col
	var scroll: Variant = make_scroll.call(HudTribeVocab.WORK_SCROLL_NAME) if make_scroll.is_valid() else null
	if scroll is ScrollContainer:
		col.add_child(scroll)
		stack = HudWidgets.make_zone_column()
		stack.add_theme_constant_override("separation", HudWorkVocab.ZONE_BLOCK_SEPARATION)
		stack.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		(scroll as ScrollContainer).add_child(stack)
	stack.add_child(_build_bands_section())
	stack.add_child(_build_works_section())
	return col

func _fold_key(band: Dictionary) -> String:
	var prefix := HudTribeVocab.CITY_FOLD_KEY_PREFIX if city_mode else ""
	return "%s%d:%d" % [prefix, tribe_id, int(band.get("band_id", -1))]

func _build_bands_section() -> VBoxContainer:
	var block := HudWidgets.make_zone_block()
	block.add_child(HudWidgets.zone_head(HudTribeVocab.WARDS_HEAD if city_mode else HudTribeVocab.BANDS_HEAD,
		str(members.size())))
	for band in members:
		block.add_child(_build_band_line(band))
		if open_folds.has(_fold_key(band)):
			var rows := MarginContainer.new()
			rows.add_theme_constant_override("margin_left", HudTribeVocab.BAND_ROWS_INDENT)
			rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			if build_rows.is_valid():
				var body: Variant = build_rows.call(band)
				if body is Control:
					rows.add_child(body as Control)
			block.add_child(rows)
	return block

## One collapsed line: the fold, the band's underlined name (which drills in), the sub-line, and the crew.
func _build_band_line(band: Dictionary) -> HBoxContainer:
	var split := TribeRoster.crew_split(labor, band, TribeRoster.works(members))
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudTribeVocab.BAND_LINE_SEPARATION)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.set_meta(HudTribeVocab.BAND_LINE_META, int(band.get("band_id", -1)))
	var key := _fold_key(band)
	var is_open := open_folds.has(key)
	line.add_child(build_fold_button(is_open,
		HudTribeVocab.FOLD_CLOSED_TIP if is_open else HudTribeVocab.FOLD_OPEN_TIP, func() -> void:
			if open_folds.has(key):
				open_folds.erase(key)
			else:
				open_folds[key] = true
			on_changed.call()))
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override("separation", 0)
	var band_name := String(name_of.call(band))
	if city_mode:
		band_name = HudTribeVocab.WARD_NAME_FORMAT % band_name
	var link := HudWidgets.build_inline_link(clipped_name(band_name), HudStyle.INK,
		func() -> void: on_open_band.call(band))
	link.add_theme_font_size_override("font_size", HudTribeVocab.BAND_LINE_FONT_SIZE)
	link.alignment = HORIZONTAL_ALIGNMENT_LEFT
	link.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	link.tooltip_text = HudTribeVocab.OPEN_BAND_TIP % band_name
	link.set_meta(HudTribeVocab.NAME_LINK_META, band_name)
	var underline := StyleBoxFlat.new()
	underline.draw_center = false
	underline.border_width_bottom = HudTribeVocab.NAME_UNDERLINE_WIDTH
	underline.border_color = HudStyle.INK_FAINT
	underline.content_margin_left = 0.0
	underline.content_margin_right = 0.0
	underline.content_margin_top = 0.0
	underline.content_margin_bottom = HudTribeVocab.NAME_UNDERLINE_GAP
	link.add_theme_stylebox_override("normal", underline)
	text.add_child(link)
	var sub := Label.new()
	var sub_text := sub_line(split, city_mode)
	sub.text = sub_text
	sub.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
	sub.add_theme_color_override("font_color", HudStyle.INK_DIM)
	sub.clip_text = true
	sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	sub.set_meta(HudTribeVocab.SUB_LINE_META, sub_text)
	text.add_child(sub)
	if on_militia.is_valid():
		text.add_child(_build_militia_row(band))
	if city_mode:
		text.add_child(_build_focus_row(band))
	line.add_child(text)
	line.add_child(_build_crew(band_name, split))
	return line

## A ward's focus selector: `Focus  [None v]`, one of the five tokens `city_focus` takes.
func _build_focus_row(band: Dictionary) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
	var key := Label.new()
	key.text = HudTribeVocab.WARD_FOCUS_HEAD
	key.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
	key.add_theme_color_override("font_color", HudStyle.INK_DIM)
	row.add_child(key)
	var current := int(band.get(HudTribeVocab.KEY_WARD_FOCUS, HudTribeVocab.WARD_FOCUS_NONE))
	var entries: Array = []
	var selected := HudWidgets.NO_ENTRY_SELECTED
	for i in range(HudTribeVocab.WARD_FOCUSES.size()):
		var focus: Dictionary = HudTribeVocab.WARD_FOCUSES[i]
		if int(focus["focus"]) == current:
			selected = i
		var token := String(focus["token"])
		entries.append({"label": String(focus["label"]), "on_pick": func() -> void: on_focus.call(band, token)})
	var face := String(HudTribeVocab.WARD_FOCUSES[selected]["label"]) if selected >= 0 else ""
	var picker := HudWidgets.build_option_picker(entries, selected, face, HudTribeVocab.WARD_FOCUS_TOOLTIP)
	picker.set_meta(HudTribeVocab.WARD_FOCUS_PICKER_META, current)
	row.add_child(picker)
	return row

## A band's name as the line draws it: a name past `BAND_NAME_MAX_CHARS` is cut and ends in an ellipsis. The name is a
## button that shrinks to its text, so an unclipped long name is the line's - and the whole Work zone's - minimum
## width; the full name stays on the button's tooltip.
static func clipped_name(band_name: String) -> String:
	if band_name.length() <= HudTribeVocab.BAND_NAME_MAX_CHARS:
		return band_name
	return band_name.substr(0, HudTribeVocab.BAND_NAME_MAX_CHARS - 1) + HudTribeVocab.NAME_ELLIPSIS

## `N jobs · N for the tribe · N idle`, zero parts dropped.
static func sub_line(split: Dictionary, city: bool = false) -> String:
	var parts: Array[String] = []
	var jobs := int(split["jobs"])
	if jobs > 0:
		parts.append(HudTribeVocab.JOBS_ONE if jobs == 1 else HudTribeVocab.JOBS_FORMAT % jobs)
	if int(split["tribe_rows"]) > 0:
		parts.append((HudTribeVocab.CITY_FOR_FORMAT if city else HudTribeVocab.FOR_TRIBE_FORMAT) % int(split["tribe_rows"]))
	if int(split["idle"]) > 0:
		parts.append(HudTribeVocab.IDLE_FORMAT % int(split["idle"]))
	return HudTribeVocab.SUB_LINE_SEPARATOR.join(parts) if not parts.is_empty() else HudTribeVocab.NO_JOBS_LINE

## The crew number over the three-way crew bar: at home | for the tribe | idle.
func _build_crew(band_name: String, split: Dictionary) -> VBoxContainer:
	var home := int(split["home"])
	var tribe := int(split["tribe"])
	var idle := int(split["idle"])
	var sentence := (HudTribeVocab.CITY_CREW_TIP_FORMAT if city_mode else HudTribeVocab.CREW_TIP_FORMAT) \
		% [band_name, home, tribe, idle]
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	column.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var number := HudWidgets.build_crew_number(home + tribe + idle)
	number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	number.size_flags_horizontal = Control.SIZE_SHRINK_END
	column.add_child(number)
	var segments: Array = []
	if home > 0:
		segments.append({"count": home, "color": HudStyle.INK_DIM, "tooltip": sentence})
	if tribe > 0:
		segments.append({"count": tribe, "color": HudStyle.SIGNAL, "tooltip": sentence})
	if idle > 0:
		segments.append({"count": idle, "color": HudStyle.WARN, "tooltip": sentence})
	if segments.is_empty():
		segments.append({"count": 1, "color": HudStyle.LINE, "tooltip": sentence})
	var bar := HudWidgets.build_composition_bar(segments)
	bar.custom_minimum_size.x = HudTribeVocab.CREW_BAR_WIDTH
	bar.size_flags_horizontal = Control.SIZE_SHRINK_END
	bar.tooltip_text = sentence
	bar.set_meta(HudTribeVocab.CREW_BAR_META, sentence)
	column.add_child(bar)
	return column

## The fold button the Work zone's section chevrons use: a drawn triangle laid over a flat button.
static func build_fold_button(expanded: bool, tooltip: String, on_press: Callable) -> Button:
	var button := Button.new()
	button.tooltip_text = tooltip
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.custom_minimum_size = Vector2(HudTribeVocab.FOLD_BUTTON_WIDTH, HudTribeVocab.FOLD_BUTTON_HEIGHT)
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	HudStyle.apply_button(button, "ghost")
	var triangle := DisclosureTriangle.new()
	triangle.side = HudTribeVocab.FOLD_TRIANGLE_SIDE
	triangle.expanded = expanded
	triangle.color = HudStyle.INK_DIM
	triangle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	button.add_child(triangle)
	button.set_meta(HudTribeVocab.FOLD_META, expanded)
	button.pressed.connect(func() -> void: on_press.call())
	return button

func _build_works_section() -> VBoxContainer:
	var block := HudWidgets.make_zone_block()
	var shared := TribeRoster.works(members)
	block.add_child(HudWidgets.zone_head(HudTribeVocab.WORKS_HEAD, str(shared.size()) if not shared.is_empty() else ""))
	if shared.is_empty():
		block.add_child(HudWidgets.alloc_hint_label(HudTribeVocab.NO_WORKS_LINE))
		return block
	var names := TribeRoster.names_by_band_id(members, name_of)
	for work_variant in shared:
		if work_variant is Dictionary:
			block.add_child(_build_work_row(work_variant, names))
	return block

## "handed to Greyfen" / "handed to Greyfen, then Pinewold", named off `bands` (nearest first).
static func handed_to(work: Dictionary, names: Dictionary) -> String:
	var who: Array[String] = []
	for band_id in work.get(HudTribeVocab.WORK_BANDS, []):
		who.append(String(names.get(int(band_id), "")))
	if who.is_empty():
		return ""
	return HudTribeVocab.HANDED_ONE_FORMAT % HudTribeVocab.HANDED_MANY_SEPARATOR.join(who)

func _build_work_row(work: Dictionary, names: Dictionary) -> PanelContainer:
	var x := int(work.get(HudTribeVocab.WORK_X, -1))
	var y := int(work.get(HudTribeVocab.WORK_Y, -1))
	var branch := String(work.get(HudTribeVocab.WORK_BRANCH, ""))
	var row := PanelContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_stylebox_override("panel", HudStyle.work_row_stylebox(false))
	row.set_meta(HudTribeVocab.WORK_ROW_META, "%d,%d:%s" % [x, y, branch])
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudTribeVocab.BAND_LINE_SEPARATION)
	row.add_child(line)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", HudTribeVocab.WORK_ROW_SEPARATION)
	line.add_child(col)
	var title := Label.new()
	title.text = HudTribeVocab.WORK_NAME_FORMAT % [String(branch_label.call(branch)), x, y]
	title.add_theme_font_size_override("font_size", HudTribeVocab.BAND_LINE_FONT_SIZE)
	title.add_theme_color_override("font_color", HudStyle.INK)
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(title)
	var rung := Label.new()
	rung.text = String(rung_line.call(x, y, branch, String(work.get(HudTribeVocab.WORK_TARGET_RUNG, ""))))
	rung.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
	rung.add_theme_color_override("font_color", HudStyle.INK_DIM)
	col.add_child(rung)
	var hands := Label.new()
	var workers := int(work.get(HudTribeVocab.WORK_WORKERS, 0))
	var count := HudTribeVocab.WORKERS_ONE if workers == 1 else HudTribeVocab.WORKERS_FORMAT % workers
	var handed := handed_to(work, names)
	hands.text = count if handed == "" else HudTribeVocab.SUB_LINE_SEPARATOR.join(
		PackedStringArray([handed, count]))
	hands.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
	hands.add_theme_color_override("font_color", HudStyle.INK_DIM)
	hands.clip_text = true
	hands.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(hands)
	var stop := Button.new()
	stop.text = HudTribeVocab.STOP_LABEL
	stop.tooltip_text = HudTribeVocab.STOP_TIP
	stop.focus_mode = Control.FOCUS_NONE
	stop.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	HudStyle.apply_button(stop, "ghost")
	stop.add_theme_color_override("font_color", HudStyle.DANGER)
	stop.pressed.connect(func() -> void: on_stop.call(work))
	line.add_child(stop)
	return row
