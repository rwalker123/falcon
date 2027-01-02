class_name TribePage
extends RefCounted

## **THE TRIBE'S PAGE — the Band panel's subject one scale up from a band** (`.claude/rules/client/tribe-panel.md`).
## It builds three zones into the same `BandCityPanel`: `band` (the totalled People bar, the Food vital, the
## tribe's one scouting range), `work` (one collapsed line per member band, then the tribe's shared works) and
## `army`, the Military tab (the Guard box with the levy ceiling, then the Defence boxes). A fresh instance is built per render; every act it offers is a Callable the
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
## `Callable(x, y, branch) -> Dictionary`: the store page's view of a shared work (`{}` where nothing stands or is being built, and for
## a road), and `Callable(x, y, branch)`: opens that page. A work with a page wears an `Open` button, and its `✕ Stop` the page's hover.
var work_page: Callable = Callable()
var on_open_page: Callable = Callable()
## `Callable(work: Dictionary)` — a press on a shared work's row, outside its buttons: go to its hex and select it, nothing more.
var on_go_to_work: Callable = Callable()
## `Callable(work: Dictionary)` — the `Open` button of a work that has a crew sheet but no store page: go to its hex and open the sheet.
var on_open_work: Callable = Callable()
## `Callable(x, y, branch) -> Dictionary`: `{name, state}` of a shared work that is a store (the thing itself and where it stands),
## `{}` for any other work.
var store_lines: Callable = Callable()
## `Callable(x, y, branch) -> int`: the workers a shared work wants now (the build's cap while it builds, else the
## upkeep's `upkeepWorkersNeeded`); `0` where the wire carries no such figure.
var work_wants: Callable = Callable()
## `Callable() -> Array[Control]` — this government's leader block and NEXT LEADER bar (#956).
var leader_blocks: Callable = Callable()
## `Callable(band) -> Control` — the band's rows exactly as the Band panel builds them.
var build_rows: Callable = Callable()
## `Callable(branch) -> String`, `Callable(x, y, branch, target_rung) -> String`.
var branch_label: Callable = Callable()
var rung_line: Callable = Callable()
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
## `Callable(unit_id)` — the Guard box's link: open the order of battle on that unit.
var on_guard: Callable = Callable()
## The army section's units (`Hud.army_units`), for the guard's whereabouts and each camp's stationed soldiers.
var army_units: Array = []
## The width of the Tribe, Work and Military zones, as the panel reports them (0 until it has settled, which reads as
## the side dock's zone). The box grids take their column count from it.
## **THE BOTTOM DOCK FLOWS BLOCKS COLUMN-MAJOR, SO A BOX MAY BE SPLIT**; the side dock never splits anything. True on the
## wide shell: an opened band's rows and the chief's orders card are then loose blocks drawn as pieces of their box.
var split_blocks: bool = false
var military_zone_width: float = 0.0
var work_zone_width: float = 0.0
## `Callable(band, token: String)` — set a ward's focus.
var on_focus: Callable = Callable()
## **FACTION MODE**: the page is the faction's Work zone (`BandPanelController.render_faction`), `members` is EVERY player band
## and the Work zone is the Bands list alone, headed `WORK`. Each band's crew split reads the works of its OWN tribe
## (`works_of`), folds key on `HudTribeVocab.FACTION_FOLD_KEY_PREFIX`, and a box carries the orb's flag in the band's worst
## attention severity (`severity_of`). No focus row, no shared works, no Tribe zone.
var faction_mode: bool = false
## `Callable(band) -> Array` — the shared works the band's own tribe holds (`[]` for a band in none).
var works_of: Callable = Callable()
## `Callable(band) -> String` — the worst attention severity on the band (`""` for none).
var severity_of: Callable = Callable()
## The faction page's lead blocks (HANDS, NEEDS YOU, BUILDING NOW), drawn above the WORK head.
var lead_blocks: Array[Control] = []
## `HudFactionWorkVocab.MODE_BY_BAND` / `MODE_BY_WORK`, and `Callable(mode: StringName)` the switch reports a press through.
var work_mode: StringName = HudFactionWorkVocab.MODE_BY_BAND
var on_mode: Callable = Callable()
## **THE HIERARCHY** (faction mode): the top-level list is one box per government (`TribeRoster.faction_units`), and opening a city
## or a tribe draws the level below it with THIS class's own code. `build_group` is `Callable(unit: Dictionary, zone_width: float)
## -> Control`, the controller's nested `TribePage` (city mode over the wards, or the tribe's bands) as a column of blocks;
## `on_open_group` is `Callable(unit)`, the group name's link (the city's / tribe's own page).
var build_group: Callable = Callable()
var on_open_group: Callable = Callable()
## **A NESTED PAGE** is the one the faction page builds for an opened city (`SUBJECT_CITY`) or tribe (`SUBJECT_TRIBE`): its
## member boxes fold on keys of their own level (`fc<city>:<band>` / `ft<tribe>:<band>`), never the city page's or a lone band's.
var nested_kind: String = ""
## `Callable() -> Array` - the By work list's blocks (sections and rows), built by the controller from the band tab's row builders.
var build_by_work: Callable = Callable()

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

## **THE TRIBE ZONE, AS BLOCKS.** The returned column's top-level children are the zone's blocks, in order; the panel flows
## them (bottom dock) or stacks them in the page's one scroll (side dock). A head carries keep-with-next so it is never
## left at the foot of a column, and a list is never one block: each box row is its own child.
func build_band_zone() -> VBoxContainer:
	var col := HudWidgets.make_zone_column()
	col.set_meta(HudTribeVocab.CITY_PAGE_META if city_mode else HudTribeVocab.TRIBE_PAGE_META, tribe_id)
	if city_mode:
		var failing := _build_failing_line()
		if failing != null:
			col.add_child(failing)
	if leader_blocks.is_valid():
		var blocks: Array[Control] = leader_blocks.call()
		if not blocks.is_empty():
			FlowColumns.keep_with_next(blocks[0])
		for block in blocks:
			col.add_child(block)
	var toward := build_settlement_block(
		TribeRoster.address_band(members).get(HudTribeVocab.KEY_SETTLEMENT_PROGRESS, {}))
	if toward != null:
		col.add_child(toward)
	col.add_child(_build_food_label())
	var people := _build_people_block()
	if people != null:
		col.add_child(people)
	col.add_child(_build_scout_block())
	return col

# ---- the military zone ---------------------------------------------------------------------------------

## **THE MILITARY ZONE, AS BLOCKS** (the Military tab): the Guard box, then the Defence boxes.
func build_military_zone() -> VBoxContainer:
	var col := HudWidgets.make_zone_column()
	for block in _build_guard_blocks():
		col.add_child(block)
	for block in _build_defence_blocks():
		col.add_child(block)
	return col

## How many member camps' Defence boxes carry the `short of weapons` alert: the Military tab's badge.
func camps_short_of_weapons() -> int:
	var short := 0
	for band in members:
		if _unarmed_of(band) > 0:
			short += 1
	return short

## The band's militia who go without a weapon.
static func _unarmed_of(band: Dictionary) -> int:
	return mini(MilitiaCard.short_of(band), MilitiaCard.militia_of(band))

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
	HudWidgets.add_range_stepper(stepper, "range:%s" % anchor.get("band_id", HudConst.NO_BAND_ID), tiles,
		HudBandLaborState.scouting_range_max(anchor),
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

# ---- the box grid (shared by Defence and Bands) --------------------------------------------------------

## How many boxes a row of `zone_width` holds: `floor((zone + sep) / (BOX_MIN_WIDTH + sep))`, never under one.
## `min_width` is the narrowest a box may draw (`BOX_MIN_WIDTH`, or wider when its content needs it - `_bands_min_width`).
static func box_columns(zone_width: float, min_width: float = HudTribeVocab.BOX_MIN_WIDTH) -> int:
	var sep := float(HudTribeVocab.BOX_SEPARATION)
	return maxi(1, int(floor((zone_width + sep) / (min_width + sep))))

## The width one box takes when `columns` share `zone_width`.
static func box_width(zone_width: float, columns: int) -> float:
	return (zone_width - float(HudTribeVocab.BOX_SEPARATION) * float(columns - 1)) / float(columns)

## **THE ONE BOX GRID.** `entries` is `[{"box": Control, "full": bool}]` in order. Boxes flow `box_columns(zone_width)` to a
## row, each taking an equal share; a short row is padded with empty spacers so every box in a section is one width. A
## `full` entry (an opened band) flushes the row it would join and sits alone in a row of its own. Each row carries
## `BOX_ROW_META` = the number of boxes in it.
static func build_box_rows(entries: Array, zone_width: float,
		min_width: float = HudTribeVocab.BOX_MIN_WIDTH) -> Array[HBoxContainer]:
	var columns := box_columns(zone_width, min_width)
	var grid: Array[HBoxContainer] = []
	var pending: Array = []
	for entry_variant in entries:
		var entry: Dictionary = entry_variant
		if bool(entry["full"]):
			_flush_box_row(grid, pending, columns)
			pending = []
			_flush_box_row(grid, [entry["box"]], 1)
			continue
		pending.append(entry["box"])
		if pending.size() == columns:
			_flush_box_row(grid, pending, columns)
			pending = []
	_flush_box_row(grid, pending, columns)
	return grid

static func _flush_box_row(grid: Array[HBoxContainer], boxes: Array, columns: int) -> void:
	if boxes.is_empty():
		return
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", HudTribeVocab.BOX_SEPARATION)
	row.set_meta(HudTribeVocab.BOX_ROW_META, boxes.size())
	row.set_meta(HudTribeVocab.BOX_GRID_META, columns)
	for box in boxes:
		(box as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(box as Control)
	for _i in range(columns - boxes.size()):
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(spacer)
	grid.append(row)

## One box: the bordered card every box in this page shares, and the column its rows stack in. `[box, column]`.
static func _make_box(meta_key: String, meta_value: Variant) -> Array:
	var box := PanelContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_stylebox_override("panel", HudStyle.role_card_stylebox())
	box.set_meta(meta_key, meta_value)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", HudTribeVocab.BOX_ROW_SEPARATION)
	box.add_child(column)
	return [box, column]

static func _sub_label(text: String, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
	label.add_theme_color_override("font_color", color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label

## What a box's content is wide, inside the border and padding, for a box `box_w` wide.
static func _box_inner_width(box_w: float) -> float:
	return box_w - 2.0 * float(HudStyle.ROLE_CARD_PADDING) - HudTribeVocab.BOX_INNER_SLACK

func _zone_width_of(reported: float) -> float:
	return reported if reported > 0.0 else HudTribeVocab.FALLBACK_ZONE_WIDTH

func _word_for(band: Dictionary) -> String:
	var band_name := String(name_of.call(band))
	return HudTribeVocab.WARD_NAME_FORMAT % band_name if city_mode else band_name

## The band's underlined name as the line draws it - a link that drills in. It is clipped to `avail` pixels (the room its
## box leaves it), so a name never widens the box or the stack.
func _name_link(band: Dictionary, avail: float, meta_key: String = HudTribeVocab.NAME_LINK_META) -> Button:
	return _link_button(_word_for(band), avail, meta_key, func() -> void: on_open_band.call(band),
		HudTribeVocab.OPEN_BAND_TIP % _word_for(band))

func _link_button(band_name: String, avail: float, meta_key: String, on_press: Callable, tip: String) -> Button:
	var shown := clipped_name(band_name)
	var link := HudWidgets.build_inline_link(shown, HudStyle.INK, on_press)
	link.add_theme_font_size_override("font_size", HudTribeVocab.BAND_LINE_FONT_SIZE)
	link.alignment = HORIZONTAL_ALIGNMENT_LEFT
	link.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	link.clip_text = true
	link.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var text_w := ThemeDB.fallback_font.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1,
		HudTribeVocab.BAND_LINE_FONT_SIZE).x + HudTribeVocab.NAME_LINK_SLACK
	link.custom_minimum_size.x = minf(text_w, maxf(avail, 0.0))
	link.tooltip_text = tip
	link.set_meta(meta_key, band_name)
	var underline := StyleBoxFlat.new()
	underline.draw_center = false
	underline.border_width_bottom = HudTribeVocab.NAME_UNDERLINE_WIDTH
	underline.border_color = HudStyle.INK_FAINT
	underline.content_margin_left = 0.0
	underline.content_margin_right = 0.0
	underline.content_margin_top = 0.0
	underline.content_margin_bottom = HudTribeVocab.NAME_UNDERLINE_GAP
	link.add_theme_stylebox_override("normal", underline)
	return link

# ---- the GUARD box -------------------------------------------------------------------------------------

func _band_by_id(band_id: int) -> Dictionary:
	for band in members:
		if int((band as Dictionary).get("band_id", -1)) == band_id:
			return band
	return {}

## The units that stand for the guard's Squad: the unit its link opens on, then the guard itself, then every Squad under it.
func _guard_units() -> Array:
	var out: Array = []
	if guard.is_empty():
		return out
	for unit in army_units:
		if ArmyTree.id_of(unit) == guard_target:
			out.append(unit)
	out.append(guard)
	out.append_array(ArmyTree.squads_under(army_units, ArmyTree.id_of(guard)))
	return out

## `{where: String, away: bool}`: the guard's whereabouts. A unit away reads its status line (amber); otherwise where its
## soldiers STAND (`ArmyStation.where_of`, issue #983): `at <band or ward>` or `at <n> bands`, nothing when none is stationed.
func _guard_whereabouts() -> Dictionary:
	for unit in _guard_units():
		if HudArmyVocab.is_away(unit) and ArmyTree.holds_soldiers(unit):
			return {"where": HudArmyVocab.status_line(unit), "away": true}
	if guard.is_empty():
		return {"where": "", "away": false}
	var labels: Dictionary = {}
	for band in members:
		labels[int(band.get("band_id", -1))] = {"label": _word_for(band)}
	var id := ArmyTree.id_of(guard)
	var detail := ArmyStation.detail_where(army_units, id, labels)
	# One unit walking reads `→ <band>` on a chart box; here the amber line below says so, and this stays where it stands.
	return {"where": HudBattleVocab.GUARD_AT_FORMAT % detail if detail != "" else "", "away": false}

## **THE GUARD BOX**: the tribe's (or city's) full-time soldiers, where they stand, and the levy that raises them.
func _build_guard_blocks() -> Array[Control]:
	var guard_head := HudWidgets.zone_head(HudBattleVocab.GUARD_HEAD, "")
	FlowColumns.keep_with_next(guard_head)
	var made := _make_box(HudTribeVocab.GUARD_BOX_META, tribe_id)
	var box: PanelContainer = made[0]
	var column: VBoxContainer = made[1]
	box.name = HudTribeVocab.GUARD_BOX_NODE
	box.tooltip_text = HudBattleVocab.GUARD_BOX_TIP_CITY if city_mode else HudBattleVocab.GUARD_BOX_TIP_TRIBE
	var standing := int(guard.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	if not guard.is_empty():
		var head := HBoxContainer.new()
		head.add_theme_constant_override("separation", HudTribeVocab.BAND_LINE_SEPARATION)
		var title := Label.new()
		title.text = String(guard.get(HudArmyVocab.UNIT_NAME_KEY, ""))
		title.add_theme_font_size_override("font_size", HudTribeVocab.BAND_LINE_FONT_SIZE)
		title.add_theme_color_override("font_color", HudStyle.INK)
		title.clip_text = true
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(title)
		if on_guard.is_valid():
			var link := Button.new()
			link.name = HudTribeVocab.GUARD_LINK_NODE
			link.text = HudBattleVocab.GUARD_LINE_LINK
			link.tooltip_text = HudBattleVocab.GUARD_LINE_TOOLTIP
			link.focus_mode = Control.FOCUS_NONE
			link.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			link.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
			HudStyle.apply_button(link, "ghost")
			link.pressed.connect(func() -> void: on_guard.call(guard_target))
			head.add_child(link)
		column.add_child(head)
		var stand := HFlowContainer.new()
		stand.add_theme_constant_override("h_separation", 0)
		var count_text := ArmyTree.warriors_text(standing)
		if guard_want > standing:
			count_text = HudBattleVocab.GUARD_SOLDIERS_WANT_FORMAT % [standing, guard_want]
		var unit_count := ArmyTree.squads_under(army_units, ArmyTree.id_of(guard)).size()
		if unit_count > 1:
			count_text += HudArmyVocab.GUARD_IN_UNITS_FORMAT % unit_count
		var where := _guard_whereabouts()
		var count := _sub_label(count_text, HudStyle.INK)
		count.autowrap_mode = TextServer.AUTOWRAP_OFF
		count.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		stand.add_child(count)
		if String(where["where"]) != "":
			var tail := _sub_label(HudBattleVocab.GUARD_WHERE_SEPARATOR + String(where["where"]),
				HudStyle.WARN if bool(where["away"]) else HudStyle.INK_DIM)
			tail.autowrap_mode = TextServer.AUTOWRAP_OFF
			tail.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			stand.add_child(tail)
		column.add_child(stand)
		var walking := ArmyStation.walking_count(army_units, ArmyTree.id_of(guard))
		if walking > 0:
			var walking_line := _sub_label(HudArmyVocab.GUARD_WALKING_ONE if walking == 1
				else HudArmyVocab.GUARD_WALKING_MANY_FORMAT % walking, HudStyle.WARN)
			walking_line.name = HudTribeVocab.GUARD_WALKING_NODE
			column.add_child(walking_line)
	column.add_child(_build_levy_row())
	var workers := 0
	for band in members:
		workers += MilitiaCard.working_age_of(band)
	column.add_child(_sub_label(
		HudBattleVocab.GUARD_SERVE_ONE_FORMAT % workers if standing == 1
			else HudBattleVocab.GUARD_SERVE_FORMAT % [standing, workers], HudStyle.INK_DIM))
	var out: Array[Control] = [guard_head, box]
	return out

## `Levy  [Normal v]`: the levy ceiling, a four-way option picker, beside its key.
func _build_levy_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudTribeVocab.BAND_LINE_SEPARATION)
	var key := Label.new()
	key.text = HudTribeVocab.LEVY_HEAD
	key.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
	key.add_theme_color_override("font_color", HudStyle.INK_DIM)
	row.add_child(key)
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
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(picker)
	return row

# ---- the DEFENCE block ---------------------------------------------------------------------------------

## **THE DEFENCE BLOCK**: one box per member camp - who holds it (the guard's soldiers stationed there, the militia the
## band answers with) - and the militia stepper that used to ride the band line.
func _build_defence_blocks() -> Array[Control]:
	var count := members.size()
	var readout := (HudBattleVocab.DEFENCE_WARDS_ONE if count == 1 else HudBattleVocab.DEFENCE_WARDS_FORMAT % count) \
		if city_mode else (HudBattleVocab.DEFENCE_CAMPS_ONE if count == 1 else HudBattleVocab.DEFENCE_CAMPS_FORMAT % count)
	var head := HudWidgets.zone_head(HudBattleVocab.DEFENCE_HEAD, readout)
	FlowColumns.keep_with_next(head)
	var key := _build_defence_key()
	FlowColumns.keep_with_next(key)
	var out: Array[Control] = [head, key]
	var zone_w := _zone_width_of(military_zone_width)
	var columns := box_columns(zone_w)
	var box_w := box_width(zone_w, columns)
	var scale_total := 0
	for band in members:
		scale_total = maxi(scale_total, _stationed_in(band) + MilitiaCard.militia_of(band))
	var entries: Array = []
	for band in members:
		entries.append({"box": _build_defence_box(band, box_w, scale_total), "full": false})
	for row in build_box_rows(entries, zone_w):
		out.append(row)
	return out

func _build_defence_key() -> HFlowContainer:
	var key := HFlowContainer.new()
	key.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	key.add_theme_constant_override("h_separation", HudTribeVocab.DEFENCE_KEY_GAP)
	for part in [[HudBattleVocab.DEFENCE_KEY_SOLDIERS, HudStyle.INK], [HudBattleVocab.DEFENCE_KEY_MILITIA, HudStyle.INK_DIM],
			[HudBattleVocab.DEFENCE_KEY_UNARMED, HudStyle.WARN]]:
		var chip := HBoxContainer.new()
		chip.add_theme_constant_override("separation", HudTribeVocab.DEFENCE_KEY_SEPARATION)
		var swatch := ColorRect.new()
		swatch.color = part[1]
		swatch.custom_minimum_size = HudTribeVocab.DEFENCE_KEY_SWATCH
		swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_child(swatch)
		var word := _sub_label(String(part[0]), HudStyle.INK_DIM)
		word.autowrap_mode = TextServer.AUTOWRAP_OFF
		chip.add_child(word)
		key.add_child(chip)
	return key

## The fighting soldiers standing in the band's camp, whatever their home band (the cohort's `stationed_soldiers`).
func _stationed_in(band: Dictionary) -> int:
	return int(band.get(HudBattleVocab.STATIONED_SOLDIERS_KEY, 0))

## The unit walking to `band_id` that arrives first, or `{}`.
func _nearest_walker_to(band_id: int) -> Dictionary:
	var best: Dictionary = {}
	for unit_variant in army_units:
		var unit: Dictionary = unit_variant
		if not ArmyTree.holds_soldiers(unit) or not ArmyStation.is_walking(unit) \
				or int(unit.get(HudArmyVocab.UNIT_WALKING_TO_KEY, -1)) != band_id:
			continue
		if best.is_empty() or int(unit.get(HudArmyVocab.UNIT_WALK_TURNS_KEY, 0)) < int(best.get(HudArmyVocab.UNIT_WALK_TURNS_KEY, 0)):
			best = unit
	return best

func _build_defence_box(band: Dictionary, box_w: float, scale_total: int) -> PanelContainer:
	var band_id := int(band.get("band_id", -1))
	var soldiers := _stationed_in(band)
	var militia := MilitiaCard.militia_of(band)
	var unarmed := _unarmed_of(band)
	var made := _make_box(HudTribeVocab.DEFENCE_BOX_META, band_id)
	var box: PanelContainer = made[0]
	var column: VBoxContainer = made[1]
	var band_name := _word_for(band)
	box.tooltip_text = HudBattleVocab.DEFENCE_TIP_HELD_FORMAT % [band_name, soldiers, militia] if soldiers > 0 \
		else HudBattleVocab.DEFENCE_TIP_ALONE_FORMAT % [band_name, militia]
	var name_row := HBoxContainer.new()
	name_row.add_child(_name_link(band, _box_inner_width(box_w), HudTribeVocab.DEFENCE_NAME_META))
	column.add_child(name_row)
	# Soldiers stationed here; else say whether the guard is out or there is none.
	var soldier_text := ArmyTree.warriors_text(soldiers)
	var soldier_color := HudStyle.INK
	if soldiers <= 0:
		soldier_color = HudStyle.WARN
		soldier_text = HudBattleVocab.DEFENCE_NO_SOLDIERS
		for squad in ArmyTree.squads_of_band(army_units, band_id):
			if HudArmyVocab.is_away(squad):
				soldier_text = HudBattleVocab.DEFENCE_GUARD_AWAY
				break
		# A unit walking here says so in place of `no soldiers`.
		var coming := _nearest_walker_to(band_id)
		if not coming.is_empty():
			soldier_text = HudBattleVocab.DEFENCE_ON_THE_WAY_FORMAT % [String(coming.get(HudArmyVocab.UNIT_NAME_KEY, "")),
				ArmyStation.turns_text(int(coming.get(HudArmyVocab.UNIT_WALK_TURNS_KEY, 0)))]
	var soldier_label := _sub_label(soldier_text, soldier_color)
	soldier_label.set_meta(HudTribeVocab.DEFENCE_SOLDIERS_META, soldier_text)
	column.add_child(soldier_label)
	column.add_child(_sub_label(HudBattleVocab.DEFENCE_MILITIA_ARMED_FORMAT % [militia - unarmed, militia] if unarmed > 0
		else HudBattleVocab.DEFENCE_MILITIA_FORMAT % militia, HudStyle.INK_DIM))
	column.add_child(_build_defence_bar(soldiers, militia - unarmed, unarmed, scale_total))
	if on_militia.is_valid():
		column.add_child(_build_militia_row(band))
	if unarmed > 0 and on_militia_alert.is_valid():
		column.add_child(_build_militia_alert(band, unarmed))
	return box

## The thin bar: soldiers, armed militia, unarmed militia, then the empty remainder, all on the scale of the largest camp.
func _build_defence_bar(soldiers: int, armed: int, unarmed: int, scale_total: int) -> HBoxContainer:
	var bar := HBoxContainer.new()
	bar.custom_minimum_size = Vector2(0.0, HudWidgets.COMPOSITION_BAR_HEIGHT)
	bar.add_theme_constant_override("separation", 0)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.set_meta(HudTribeVocab.DEFENCE_BAR_META, {"soldiers": soldiers, "armed": armed, "unarmed": unarmed,
		"scale": scale_total})
	var remainder := scale_total - soldiers - armed - unarmed
	for part in [[soldiers, HudStyle.INK], [armed, HudStyle.INK_DIM], [unarmed, HudStyle.WARN],
			[remainder if scale_total > 0 else 1, HudStyle.LINE_SOFT]]:
		if int(part[0]) <= 0:
			continue
		var cell := ColorRect.new()
		cell.color = part[1]
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cell.size_flags_stretch_ratio = float(part[0])
		cell.custom_minimum_size = Vector2(0.0, HudWidgets.COMPOSITION_BAR_HEIGHT)
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.add_child(cell)
	return bar

## A member band's militia stepper (`− 2 +`). It carries no key word of its own: the `N militia` line above it names the
## count, and a key beside three buttons is wider than the narrowest box.
func _build_militia_row(band: Dictionary) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = HudTribeVocab.MILITIA_ROW_NODE
	row.add_theme_constant_override("separation", HudTribeVocab.BAND_LINE_SEPARATION)
	var count := MilitiaCard.militia_of(band)
	var cap := MilitiaCard.working_age_of(band)
	var value := HudWidgets.add_stepper_controls(row, "militia:%s" % band.get("band_id", HudConst.NO_BAND_ID),
		count, cap, func(n: int) -> void: on_militia.call(band, clampi(n, 0, cap)), true, {},
		HudWorkVocab.STEPPER_NO_IDLE_REASON)
	HudWidgets.set_label_tooltip(value, HudBattleVocab.MILITIA_COUNT_TOOLTIP)
	return row

## `⚠ 3 short of weapons`, amber, opening the band's militia equipment grid.
func _build_militia_alert(band: Dictionary, short: int) -> Button:
	var alert := Button.new()
	alert.name = HudTribeVocab.MILITIA_ALERT_NODE
	alert.text = HudBattleVocab.MILITIA_SHORT_FORMAT % short
	alert.tooltip_text = HudBattleVocab.MILITIA_SHORT_TOOLTIP
	alert.focus_mode = Control.FOCUS_NONE
	alert.alignment = HORIZONTAL_ALIGNMENT_LEFT
	alert.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	alert.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	alert.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
	HudStyle.apply_link_button(alert, HudStyle.WARN)
	alert.pressed.connect(func() -> void: on_militia_alert.call(band))
	return alert

# ---- the work zone -----------------------------------------------------------------------------------

## **THE WORK ZONE, AS BLOCKS**: the Bands head, one block per box row (an opened band is its own row, its rows following it
## one block each), then the Shared works head and a block per work.
func build_work_zone() -> VBoxContainer:
	var col := HudWidgets.make_zone_column()
	col.add_theme_constant_override("separation", HudWorkVocab.ZONE_BLOCK_SEPARATION)
	if faction_mode:
		for block in lead_blocks:
			col.add_child(block)
		var by_work := work_mode == HudFactionWorkVocab.MODE_BY_WORK and build_by_work.is_valid()
		for block in ([_faction_head()] if by_work else []) + (build_by_work.call() if by_work else _build_bands_blocks()):
			col.add_child(block)
		return col
	for block in _build_bands_blocks():
		col.add_child(block)
	for block in _build_works_blocks():
		col.add_child(block)
	return col

## The shared works that count toward `band`'s crew split: the tribe's on a tribe page, the band's own tribe's on the faction page.
func _works_for(band: Dictionary) -> Array:
	return works_of.call(band) if faction_mode and works_of.is_valid() else TribeRoster.works(members)

func _severity_of(band: Dictionary) -> String:
	return String(severity_of.call(band)) if severity_of.is_valid() else ""

## The worst severity across a group's members: a critical one is never hidden behind a warn one.
func _worst_of(group_members: Array) -> String:
	var entries: Array = []
	for band in group_members:
		entries.append({"severity": _severity_of(band)})
	return FactionRollup.worst_severity(entries)

## The top-level list: on the faction page one unit per government, on any other page one lone-band unit per member.
func _units() -> Array[Dictionary]:
	if faction_mode:
		return TribeRoster.faction_units(members)
	var out: Array[Dictionary] = []
	for band in members:
		out.append({TribeRoster.SUBJECT_KIND: TribeRoster.SUBJECT_BAND, TribeRoster.SUBJECT_BAND_DICT: band,
			TribeRoster.SUBJECT_MEMBERS: [band]})
	return out

static func is_group(unit: Dictionary) -> bool:
	return String(unit[TribeRoster.SUBJECT_KIND]) != TribeRoster.SUBJECT_BAND

## The fold key of a group box, one prefix per kind.
static func group_fold_key(unit: Dictionary) -> String:
	var prefix := HudFactionWorkVocab.GROUP_FOLD_PREFIX_CITY if String(unit[TribeRoster.SUBJECT_KIND]) == TribeRoster.SUBJECT_CITY \
		else HudFactionWorkVocab.GROUP_FOLD_PREFIX_TRIBE
	return "%s%d" % [prefix, int(unit[TribeRoster.UNIT_ID])]

## The fold key of a member box inside an opened group (`kind` is `TribeRoster.SUBJECT_CITY` / `SUBJECT_TRIBE`).
static func member_fold_key(kind: String, group_id: int, band_id: int) -> String:
	var prefix := HudFactionWorkVocab.MEMBER_FOLD_PREFIX_CITY if kind == TribeRoster.SUBJECT_CITY \
		else HudFactionWorkVocab.MEMBER_FOLD_PREFIX_TRIBE
	return "%s%d:%d" % [prefix, group_id, band_id]

## **EVERY FOLD KEY THAT HAS TO BE OPEN FOR `band`'S ROWS TO SHOW**, outermost first: its city or tribe, then its own box.
static func fold_chain(band: Dictionary) -> Array[String]:
	var band_id := int(band.get("band_id", -1))
	if TribeRoster.is_ward(band):
		var city_id := TribeRoster.city_id_of(band)
		return [group_fold_key({TribeRoster.SUBJECT_KIND: TribeRoster.SUBJECT_CITY, TribeRoster.UNIT_ID: city_id}),
			member_fold_key(TribeRoster.SUBJECT_CITY, city_id, band_id)]
	if TribeRoster.is_member(band):
		var tribe_id := TribeRoster.tribe_id_of(band)
		return [group_fold_key({TribeRoster.SUBJECT_KIND: TribeRoster.SUBJECT_TRIBE, TribeRoster.UNIT_ID: tribe_id}),
			member_fold_key(TribeRoster.SUBJECT_TRIBE, tribe_id, band_id)]
	return ["%s%d:%d" % [HudTribeVocab.FACTION_FOLD_KEY_PREFIX, HudTribeVocab.NO_TRIBE, band_id]]

## The faction page's `WORK` head: the top-level unit count, or `N of M` in amber when some band wants attention.
func _faction_head() -> Control:
	var units := _units()
	var flagged := 0
	for unit in units:
		if _worst_of(unit[TribeRoster.SUBJECT_MEMBERS]) != "":
			flagged += 1
	var head := HudWidgets.zone_head(HudWorkVocab.ZONE_HEADER_WORK,
		HudWorkVocab.FACTION_FLAGGED_FORMAT % [flagged, units.size()] if flagged > 0 else str(units.size()),
		null, HudStyle.WARN if flagged > 0 else HudStyle.INK_DIM)
	head.add_child(_build_mode_toggle())
	FlowColumns.keep_with_next(head)
	return head

## The `By band | By work` switch on the WORK head: two buttons, the active one in the primary face.
func _build_mode_toggle() -> HBoxContainer:
	var toggle := HBoxContainer.new()
	toggle.add_theme_constant_override("separation", HudFactionWorkVocab.MODE_TOGGLE_SEPARATION)
	toggle.tooltip_text = HudFactionWorkVocab.MODE_TOGGLE_TIP
	toggle.set_meta(HudFactionWorkVocab.MODE_TOGGLE_META, work_mode)
	for spec in [[HudFactionWorkVocab.MODE_BY_BAND, HudFactionWorkVocab.MODE_BY_BAND_LABEL],
			[HudFactionWorkVocab.MODE_BY_WORK, HudFactionWorkVocab.MODE_BY_WORK_LABEL]]:
		var mode: StringName = spec[0]
		var button := Button.new()
		button.text = String(spec[1])
		button.focus_mode = Control.FOCUS_NONE
		HudStyle.apply_button(button, "primary" if mode == work_mode else "ghost")
		HudWidgets.compact(button, HudFactionWorkVocab.MODE_TOGGLE_FONT_SIZE, HudFactionWorkVocab.MODE_TOGGLE_PADDING_V)
		button.set_meta(HudFactionWorkVocab.MODE_TOGGLE_META, mode)
		button.pressed.connect(func() -> void:
			if mode != work_mode and on_mode.is_valid():
				on_mode.call(mode))
		toggle.add_child(button)
	return toggle

func _fold_key(band: Dictionary) -> String:
	if nested_kind != "":
		return member_fold_key(nested_kind, tribe_id, int(band.get("band_id", -1)))
	var prefix := HudTribeVocab.CITY_FOLD_KEY_PREFIX if city_mode else (
		HudTribeVocab.FACTION_FOLD_KEY_PREFIX if faction_mode else "")
	return "%s%d:%d" % [prefix, tribe_id, int(band.get("band_id", -1))]

func _build_bands_blocks() -> Array[Control]:
	var head: Control = _faction_head() if faction_mode else HudWidgets.zone_head(
		HudTribeVocab.WARDS_HEAD if city_mode else HudTribeVocab.BANDS_HEAD, str(members.size()))
	FlowColumns.keep_with_next(head)
	var out: Array[Control] = [head]
	var zone_w := _zone_width_of(work_zone_width)
	var min_w := _bands_min_width()
	var box_w := box_width(zone_w, box_columns(zone_w, min_w))
	# Boxes are batched into rows; an opened box flushes the batch and is a row of its own, its rows after it.
	var pending: Array = []
	for unit in _units():
		var group := is_group(unit)
		var band: Dictionary = {} if group else unit[TribeRoster.SUBJECT_BAND_DICT]
		var is_open := open_folds.has(group_fold_key(unit) if group else _fold_key(band))
		if not is_open:
			pending.append({"box": _build_group_box(unit, box_w, false) if group else _build_band_box(band, box_w, false),
				"full": false})
			continue
		for row in build_box_rows(pending, zone_w, min_w):
			out.append(row)
		pending = []
		out.append_array(_open_group_blocks(unit, zone_w) if group else _open_band_blocks(band, zone_w))
	for row in build_box_rows(pending, zone_w, min_w):
		out.append(row)
	return out

## **A FOLDED BOX IS NEVER NARROWER THAN ITS LONGEST NAME NEEDS**: the fold, the faction page's flag and the whole (clipped-at-
## `BAND_NAME_MAX_CHARS`) name, inside the box's padding. A grid column count taken from `BOX_MIN_WIDTH` alone drew three 133px
## boxes on the side dock and cut a ten-letter name to `Brackwa...`; a wider minimum makes the grid hold fewer, wider boxes.
func _bands_min_width() -> float:
	var widest := 0.0
	for unit in _units():
		var word := String(unit[TribeRoster.SUBJECT_NAME]) if is_group(unit) \
			else _word_for(unit[TribeRoster.SUBJECT_BAND_DICT])
		widest = maxf(widest, ThemeDB.fallback_font.get_string_size(clipped_name(word),
			HORIZONTAL_ALIGNMENT_LEFT, -1, HudTribeVocab.BAND_LINE_FONT_SIZE).x)
	var chrome := HudTribeVocab.FOLD_BUTTON_WIDTH + float(HudTribeVocab.BAND_LINE_SEPARATION) \
		+ HudTribeVocab.NAME_LINK_SLACK + 2.0 * float(HudStyle.ROLE_CARD_PADDING) + HudTribeVocab.BOX_INNER_SLACK
	if severity_of.is_valid():
		chrome += _flag_width()
	return maxf(HudTribeVocab.BOX_MIN_WIDTH, widest + chrome)

## What the faction page's flag glyph takes on a box head (its width and the separator after it).
func _flag_width() -> float:
	return ThemeDB.fallback_font.get_string_size(HudWorkVocab.FACTION_FLAG_GLYPH, HORIZONTAL_ALIGNMENT_LEFT, -1,
		HudTribeVocab.BAND_LINE_FONT_SIZE).x + float(HudTribeVocab.BAND_LINE_SEPARATION)

## **AN OPENED BAND: ITS BOX WITH ITS ROWS.** The side dock never splits a block, so the rows sit inside the box's own
## column, under the crew bar, and the box keeps its whole outline. The bottom dock flows blocks column-major, so the rows
## are loose blocks and the box is drawn as a run of pieces (`HudWidgets.box_pieces`): every piece wears the box's side
## borders, the first the top border, the last the bottom border, so a box that runs past a column's end reads as the same
## box continuing in the next.
func _open_band_blocks(band: Dictionary, zone_w: float) -> Array[Control]:
	return _open_box_blocks(_build_band_box(band, zone_w, true), build_rows.call(band) if build_rows.is_valid() else null, zone_w)

## **AN OPENED CITY OR TRIBE**: its box, then the level below it - the page the controller builds for it (`build_group`), so the
## wards (Focus pickers, `for the city`, the city's shared works) and the tribe's bands are the city page's and the tribe
## page's own.
func _open_group_blocks(unit: Dictionary, zone_w: float) -> Array[Control]:
	var body: Variant = build_group.call(unit, _box_inner_width(zone_w)) if build_group.is_valid() else null
	return _open_box_blocks(_build_group_box(unit, zone_w, true), body, zone_w)

func _open_box_blocks(box: PanelContainer, body: Variant, zone_w: float) -> Array[Control]:
	var rows: Array[Control] = []
	if body is Control:
		if not split_blocks:
			(box.get_child(0) as VBoxContainer).add_child(body as Control)
		else:
			for item in (body as Control).get_children():
				(body as Control).remove_child(item)
				rows.append(item as Control)
	var out: Array[Control] = []
	if not split_blocks:
		out.append_array(build_box_rows([{"box": box, "full": true}], zone_w))
		return out
	var pieces: Array[Control] = [box]
	pieces.append_array(rows)
	pieces = HudWidgets.box_pieces(pieces, HudStyle.role_card_stylebox(), true)
	var head_row := build_box_rows([{"box": pieces[0], "full": true}], zone_w)[0]
	if pieces.size() > 1:
		FlowColumns.keep_with_next(head_row)
	out.append(head_row)
	out.append_array(pieces.slice(1))
	return out

## One band as a box: the fold, the underlined name (which drills in) and the crew number; the sub-line; and the crew bar
## across the box. An opened band takes a row of its own and its rows render under the bar.
func _build_band_box(band: Dictionary, box_w: float, is_open: bool) -> PanelContainer:
	var split := TribeRoster.crew_split(labor, band, _works_for(band))
	var made := _make_box(HudTribeVocab.BAND_LINE_META, int(band.get("band_id", -1)))
	var box: PanelContainer = made[0]
	var column: VBoxContainer = made[1]
	var key := _fold_key(band)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudTribeVocab.BAND_LINE_SEPARATION)
	head.add_child(build_fold_button(is_open,
		HudTribeVocab.FOLD_CLOSED_TIP if is_open else HudTribeVocab.FOLD_OPEN_TIP, func() -> void:
			if open_folds.has(key):
				open_folds.erase(key)
			else:
				open_folds[key] = true
			on_changed.call()))
	var crew_total := int(split["home"]) + int(split["tribe"]) + int(split["idle"])
	# The header is the fold and the name alone, so the name gets every pixel the fold leaves it.
	var avail := _box_inner_width(box_w) - HudTribeVocab.FOLD_BUTTON_WIDTH - float(HudTribeVocab.BAND_LINE_SEPARATION)
	var severity := _severity_of(band)
	if severity != "":
		var flag := Label.new()
		flag.text = HudWorkVocab.FACTION_FLAG_GLYPH
		flag.add_theme_font_size_override("font_size", HudTribeVocab.BAND_LINE_FONT_SIZE)
		flag.add_theme_color_override("font_color", FactionRollup.severity_color(severity))
		flag.set_meta(HudTribeVocab.FACTION_BOX_FLAG_META, severity)
		head.add_child(flag)
		avail -= _flag_width()
	head.add_child(_name_link(band, avail))
	column.add_child(head)
	var sub_text := sub_line(split, city_mode)
	var sub := _sub_label(sub_text, HudStyle.INK_DIM)
	sub.set_meta(HudTribeVocab.SUB_LINE_META, sub_text)
	column.add_child(sub)
	if city_mode:
		column.add_child(_build_focus_row(band))
	var crew_row := HBoxContainer.new()
	crew_row.add_theme_constant_override("separation", HudTribeVocab.BAND_LINE_SEPARATION)
	var crew_bar := _build_crew_bar(_word_for(band), split)
	crew_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	crew_row.add_child(crew_bar)
	var number := HudWidgets.build_crew_number(crew_total)
	number.custom_minimum_size.x = 0.0
	number.size_flags_horizontal = Control.SIZE_SHRINK_END
	number.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
	crew_row.add_child(number)
	column.add_child(crew_row)
	return box

## **A CITY OR TRIBE AS A BOX** (faction page): the fold, the flag of its members' worst attention, the underlined name (which
## opens its own page), `City · 4 wards` / `Tribe · 3 bands`, and the members' crew bar and number summed.
func _build_group_box(unit: Dictionary, box_w: float, is_open: bool) -> PanelContainer:
	var kind := String(unit[TribeRoster.SUBJECT_KIND])
	var is_city := kind == TribeRoster.SUBJECT_CITY
	var group_members: Array = unit[TribeRoster.SUBJECT_MEMBERS]
	var group_name := String(unit[TribeRoster.SUBJECT_NAME])
	var made := _make_box(HudFactionWorkVocab.GROUP_BOX_META, "%s:%d" % [kind, int(unit[TribeRoster.UNIT_ID])])
	var box: PanelContainer = made[0]
	var column: VBoxContainer = made[1]
	var key := group_fold_key(unit)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudTribeVocab.BAND_LINE_SEPARATION)
	head.add_child(build_fold_button(is_open,
		(HudFactionWorkVocab.GROUP_FOLD_CLOSED_CITY_TIP if is_city else HudFactionWorkVocab.GROUP_FOLD_CLOSED_TRIBE_TIP) if is_open
		else (HudFactionWorkVocab.GROUP_FOLD_OPEN_CITY_TIP if is_city else HudFactionWorkVocab.GROUP_FOLD_OPEN_TRIBE_TIP),
		func() -> void:
			if open_folds.has(key):
				open_folds.erase(key)
			else:
				open_folds[key] = true
			on_changed.call()))
	var avail := _box_inner_width(box_w) - HudTribeVocab.FOLD_BUTTON_WIDTH - float(HudTribeVocab.BAND_LINE_SEPARATION)
	var severity := _worst_of(group_members)
	if severity != "":
		var flag := Label.new()
		flag.text = HudWorkVocab.FACTION_FLAG_GLYPH
		flag.add_theme_font_size_override("font_size", HudTribeVocab.BAND_LINE_FONT_SIZE)
		flag.add_theme_color_override("font_color", FactionRollup.severity_color(severity))
		flag.set_meta(HudTribeVocab.FACTION_BOX_FLAG_META, severity)
		head.add_child(flag)
		avail -= _flag_width()
	head.add_child(_link_button(group_name, avail, HudTribeVocab.NAME_LINK_META,
		func() -> void: if on_open_group.is_valid(): on_open_group.call(unit),
		(HudFactionWorkVocab.GROUP_OPEN_CITY_TIP if is_city else HudFactionWorkVocab.GROUP_OPEN_TRIBE_TIP) % group_name))
	column.add_child(head)
	var count := group_members.size()
	var sub_text: String
	if is_city:
		sub_text = HudTribeVocab.CITY_SUBTITLE_ONE if count == 1 else HudTribeVocab.CITY_SUBTITLE_FORMAT % count
	else:
		sub_text = HudTribeVocab.SUBTITLE_ONE if count == 1 else HudTribeVocab.SUBTITLE_FORMAT % count
	var sub := _sub_label(sub_text, HudStyle.INK_DIM)
	sub.set_meta(HudTribeVocab.SUB_LINE_META, sub_text)
	column.add_child(sub)
	var total := {"home": 0, "tribe": 0, "idle": 0}
	for band in group_members:
		var split := TribeRoster.crew_split(labor, band, _works_for(band))
		for part in total:
			total[part] = int(total[part]) + int(split[part])
	var crew_row := HBoxContainer.new()
	crew_row.add_theme_constant_override("separation", HudTribeVocab.BAND_LINE_SEPARATION)
	var crew_bar := _build_crew_bar(group_name, total, is_city)
	crew_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	crew_row.add_child(crew_bar)
	var number := HudWidgets.build_crew_number(int(total["home"]) + int(total["tribe"]) + int(total["idle"]))
	number.custom_minimum_size.x = 0.0
	number.size_flags_horizontal = Control.SIZE_SHRINK_END
	number.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
	crew_row.add_child(number)
	column.add_child(crew_row)
	return box

## A ward's focus selector: `Focus  [None v]`, one of the five tokens `city_focus` takes, then the amber mark while the
## focus needs idle workers and the ward has none.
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
	if HudTribeVocab.WARD_FOCUS_NOBODY_TIPS.has(current) and labor.effective_idle(band) <= 0:
		var tip := String(HudTribeVocab.WARD_FOCUS_NOBODY_TIPS[current])
		var mark := HudWidgets.build_warn_flag(HudStyle.WARN, tip, HudTribeVocab.SUB_LINE_FONT_SIZE)
		mark.set_meta(HudTribeVocab.WARD_FOCUS_NOBODY_META, tip)
		row.add_child(mark)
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

## The three-way crew bar across the box: at home | for the tribe | idle.
func _build_crew_bar(band_name: String, split: Dictionary, city: bool = city_mode) -> HBoxContainer:
	var home := int(split["home"])
	var tribe := int(split["tribe"])
	var idle := int(split["idle"])
	var sentence := (HudTribeVocab.CITY_CREW_TIP_FORMAT if city else HudTribeVocab.CREW_TIP_FORMAT) \
		% [band_name, home, tribe, idle]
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
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.tooltip_text = sentence
	bar.set_meta(HudTribeVocab.CREW_BAR_META, sentence)
	return bar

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

func _build_works_blocks() -> Array[Control]:
	var shared := TribeRoster.works(members)
	var head := HudWidgets.zone_head(HudTribeVocab.WORKS_HEAD, str(shared.size()) if not shared.is_empty() else "")
	var out: Array[Control] = [head]
	if shared.is_empty():
		out.append(HudWidgets.alloc_hint_label(HudTribeVocab.NO_WORKS_LINE))
		FlowColumns.keep_with_next(head)
		return out
	FlowColumns.keep_with_next(head)
	var names := TribeRoster.names_by_band_id(members, name_of)
	for work_variant in shared:
		if work_variant is Dictionary:
			out.append(_build_work_row(work_variant, names))
	return out

## Who sends a shared work its workers: `[[band name, workers], ...]` in the work's own band order (nearest first),
## each count read off that member's own `for_tribe` labor row on the work's tile (a `route` work is a `roadwork` row,
## any other a `tile` row on its branch). Bands with no workers on it are left out.
static func senders_of(work: Dictionary, members: Array, names: Dictionary) -> Array:
	var x := int(work.get(HudTribeVocab.WORK_X, -1))
	var y := int(work.get(HudTribeVocab.WORK_Y, -1))
	var branch := String(work.get(HudTribeVocab.WORK_BRANCH, ""))
	var row_kind := HudConst.LABOR_KIND_ROADWORK if branch == HudTribeVocab.ROAD_BRANCH else HudConst.LABOR_KIND_TILE
	var out: Array = []
	for band_id in work.get(HudTribeVocab.WORK_BANDS, []):
		for member in members:
			if int((member as Dictionary).get("band_id", HudConst.NO_BAND_ID)) != int(band_id):
				continue
			var count := 0
			for row_variant in HudBandLaborState.labor_assignments_of(member):
				var row: Dictionary = row_variant
				if not bool(row.get(HudTribeVocab.ROW_FOR_TRIBE, false)) \
						or String(row.get(HudTribeVocab.ROW_KIND, "")).to_lower() != row_kind \
						or int(row.get("target_x", -1)) != x or int(row.get("target_y", -1)) != y:
					continue
				if row_kind == HudConst.LABOR_KIND_TILE and String(row.get("branch", "")) != branch:
					continue
				count += HudBandLaborState.staffed_total(row)
			if count > 0:
				out.append([String(names.get(int(band_id), "")), count])
	return out

func _build_work_row(work: Dictionary, names: Dictionary) -> PanelContainer:
	var x := int(work.get(HudTribeVocab.WORK_X, -1))
	var y := int(work.get(HudTribeVocab.WORK_Y, -1))
	var branch := String(work.get(HudTribeVocab.WORK_BRANCH, ""))
	var row := PanelContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_stylebox_override("panel", HudStyle.work_row_stylebox(false))
	row.set_meta(HudTribeVocab.WORK_ROW_META, "%d,%d:%s" % [x, y, branch])
	# The whole row only GOES TO its hex (centre and select, so the tile card shows); it opens nothing, `Open` does. The buttons stop
	# their own press, and the labels let it through.
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	row.tooltip_text = HudTribeVocab.WORK_ROW_TIP
	row.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed \
				and on_go_to_work.is_valid():
			on_go_to_work.call(work))
	var store: Dictionary = store_lines.call(x, y, branch) if store_lines.is_valid() else {}
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudTribeVocab.BAND_LINE_SEPARATION)
	row.add_child(line)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", HudTribeVocab.WORK_ROW_SEPARATION)
	line.add_child(col)
	var title := Label.new()
	title.text = HudTribeVocab.WORK_NAME_FORMAT % [
		String(store.get("name", "")) if not store.is_empty() else String(branch_label.call(branch)), x, y]
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.add_theme_font_size_override("font_size", HudTribeVocab.BAND_LINE_FONT_SIZE)
	title.add_theme_color_override("font_color", HudStyle.INK)
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(title)
	var rung := Label.new()
	rung.text = String(store.get("state", "")) if not store.is_empty() \
		else String(rung_line.call(x, y, branch, String(work.get(HudTribeVocab.WORK_TARGET_RUNG, ""))))
	rung.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rung.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
	rung.add_theme_color_override("font_color", HudStyle.INK_DIM)
	col.add_child(rung)
	var hands := Label.new()
	var workers := int(work.get(HudTribeVocab.WORK_WORKERS, 0))
	var count := HudTribeVocab.WORKERS_ONE if workers == 1 else HudTribeVocab.WORKERS_FORMAT % workers
	var wants := int(work_wants.call(x, y, branch)) if work_wants.is_valid() else 0
	if wants > 0:
		count = HudTribeVocab.WORKERS_OF_FORMAT % [workers, wants]
	hands.text = count
	var senders: Array[String] = []
	for sender in senders_of(work, members, names):
		senders.append(HudTribeVocab.WORK_SENDERS_FORMAT % [sender[0], sender[1]])
	hands.tooltip_text = HudTribeVocab.WORK_SENDERS_SEPARATOR.join(senders)
	hands.add_theme_font_size_override("font_size", HudTribeVocab.SUB_LINE_FONT_SIZE)
	hands.add_theme_color_override("font_color", HudStyle.INK_DIM)
	hands.clip_text = true
	hands.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	# PASS, not IGNORE: the hover names who sends the workers, and a press still reaches the row.
	hands.mouse_filter = Control.MOUSE_FILTER_PASS
	col.add_child(hands)
	var page: Dictionary = work_page.call(x, y, branch) if work_page.is_valid() and branch != HudTribeVocab.ROAD_BRANCH else {}
	if not page.is_empty() and on_open_page.is_valid():
		var open := Button.new()
		open.text = HudStoresVocab.STORE_PAGE_OPEN
		open.tooltip_text = HudStoresVocab.STORE_PAGE_OPEN_TIP
		open.focus_mode = Control.FOCUS_NONE
		open.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		HudStyle.apply_button(open, "ghost")
		open.set_meta("tribe_work_open", "%d,%d:%s" % [x, y, branch])
		open.pressed.connect(func() -> void: on_open_page.call(x, y, branch))
		line.add_child(open)
	elif branch != HudTribeVocab.ROAD_BRANCH and on_open_work.is_valid():
		# No page, but a crew sheet: `Open` is the one way into it. A road has neither.
		var open_sheet := Button.new()
		open_sheet.text = HudStoresVocab.STORE_PAGE_OPEN
		open_sheet.tooltip_text = HudTribeVocab.WORK_OPEN_SHEET_TIP
		open_sheet.focus_mode = Control.FOCUS_NONE
		open_sheet.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		HudStyle.apply_button(open_sheet, "ghost")
		open_sheet.set_meta("tribe_work_open_sheet", "%d,%d:%s" % [x, y, branch])
		open_sheet.pressed.connect(func() -> void: on_open_work.call(work))
		line.add_child(open_sheet)
	var stop := Button.new()
	stop.text = HudTribeVocab.STOP_LABEL
	stop.tooltip_text = String(page.get("stop_tip", HudTribeVocab.STOP_TIP)) if not page.is_empty() else HudTribeVocab.STOP_TIP
	stop.focus_mode = Control.FOCUS_NONE
	stop.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	HudStyle.apply_button(stop, "ghost")
	stop.add_theme_color_override("font_color", HudStyle.DANGER)
	stop.pressed.connect(func() -> void: on_stop.call(work))
	line.add_child(stop)
	return row
