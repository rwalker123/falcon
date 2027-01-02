extends RefCounted

## The land panel (`LandPanelController` / `LandPanel`): what stands for each kind of subject, on a full
## and a small canvas; the names line; its presses, its sheet, and what takes the mouse.
##
## One chapter of the `ui_preview` state walk, appended LAST in `CHAPTERS` so no earlier frame moves. It
## closes the detail card the walk otherwise keeps open.

const TUNDRA_ID := 20
const PERIGLACIAL_ID := 21
const SNOWFIELD_ID := 23
const TERRAIN_CONFIG := "res://assets/terrain/terrain_config.json"
## The grounds whose picture is not filed under the terrain's own name.
const FILE_OF_TERRAIN := {"deep_ocean": "sea", "inland_sea": "lakeside", "freshwater_marsh": "marsh",
	"prairie_steppe": "steppe", "mixed_woodland": "forest", "boreal_taiga": "taiga",
	"hot_desert_erg": "desert", "glacier": "snow", "alpine_mountain": "mountain",
	"active_volcano_slope": "volcanic"}
## From the client project's folder.
const FAUNA_CONFIG := "../../core_sim/src/data/fauna_config.json"
const STORES_CHAPTER := preload("res://tools/ui_preview/chapters/logistics_stores.gd")
const NARROW_COLUMN := 120.0
## A 1280x720 window's canvas scale.
const SHRUNK_SCALE := 0.9
const PARTY_ENTITY := 9301
const PARTY_HOME := "Rushford"
const PARTY_BOUND := "Shepherd's Fold"
const PARTY_FOOD := 24.0
const PARTY_TURNS := 6.0
const PARTY_CARGO_FOOD := 13.6
## More goods than the row draws one by one.
const PARTY_LOAD := [["hide", 11.0], ["fibre", 19.0], ["bone", 4.0], ["stone", 3.0], ["wood", 2.0], ["tea", 1.5],
	["grape", 1.4], ["leather", 1.3], ["timber", 1.2], ["cordage", 1.1]]
const EXPECTED_CHECKPOINTS := 578
## More presses than the fixture's kinds can ever make pages.
const PAGE_PRESSES := 6

const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const JobReadouts := preload("res://tools/ui_preview/job_readouts.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const HudJobVocab := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

const FULL_CANVAS := Vector2i(1920, 1080)
const SMALL_CANVAS := Vector2i(1280, 800)
const SHORT_CANVAS := Vector2i(1280, 720)
## Settles for a pressed verb to open its form and the card to scroll to it.
const SCROLL_FILLER_HEIGHT := 600.0
const FORM_SETTLES := 3
const PIXEL := 1.0
const HEX := Vector2i(66, 10)
const OWN_BAND := 909
const FORAGERS := 4
const BAND_COUNT := 5
const OTHER_PEOPLE := 2
const RIVAL_UNIT := 811
const RIVAL_LOW := 8
const RIVAL_HIGH := 24
const RIVAL_CERTAINTY := 0.2
const PARTY_PEOPLE := 6
const LOST_TURNS := 2
## Where the two probe presses fall, as a share of the panel's width from its left.
const PRESS_SHARE := 0.5
## A press this far past the last heading word is on the empty line.
const PRESS_GAP := 24.0
## Down the detail card from its top, on its heading.
const CARD_HEADER_DEPTH := 30.0
## A press this far under the panel's top is on the painting.
const PAINTING_DEPTH := 30.0

var h
var _sent: Array = []

func run(harness) -> void:
	h = harness
	h._hud.stage().reset()
	h._hud.release_selection()
	h._hud.close_detail_card()
	h._hud.assign_labor_requested.connect(_record)
	# The game's own size rule, so a window of 1280x800 really is a canvas of 1280x800.
	UiScaler.fit_in_harness = true
	UiScaler.apply()
	for canvas: Vector2i in [FULL_CANVAS, SMALL_CANVAS]:
		h._canvas_size = canvas
		await h._settle()
		var tag := "%dx%d" % [canvas.x, canvas.y]
		await _land(tag)
		await _remembered(tag)
		await _unexplored(tag)
		await _herd(tag)
		await _band(tag)
		await _crowded(tag)
	h._canvas_size = FULL_CANVAS
	await h._settle()
	await _foreign()
	await _party()
	await _party_kinds()
	await _rival_army()
	_own_army_and_battle()
	_danger_first()
	await _stepper()
	await _mouse()
	await _sheet()
	await _stage()
	await _closing()
	await _herd_workers()
	await _held_rows()
	await _type_and_rows()
	_kit_words()
	await _need_hunt()
	await _food_words()
	await _deadly_climate()
	await _rival_force()
	await _people_link()
	await _verb_forms()
	await _ground_paintings()
	await _words_take_the_mouse()
	await _no_focus()
	await _card_wheel()
	await _card_marks()
	await _words_and_numbers()
	await _map_word()
	await _short_room()
	_paintings_by_kind()
	await _stale_under_a_stage()
	await _one_pass_a_snapshot()
	await _nothing_overlaps()
	await _new_world()
	h._hud.assign_labor_requested.disconnect(_record)
	h._set_world_herds([])
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()
	UiScaler.fit_in_harness = false
	UiScaler.apply()
	await h._settle()

func _record(payload: Dictionary) -> void:
	_sent.append(payload)

# ---- reading the panel ---------------------------------------------------------------------------------

func _controller() -> LandPanelController:
	return h._hud._landpanel

func _panel() -> LandPanel:
	return _controller().view

func _model() -> Dictionary:
	return _panel().model()

## What the big view about the picked ground writes, every line and hover of it.
func _about_text() -> String:
	var heading: Dictionary = _model().get("heading_action", {})
	_controller()._on_action(heading, _panel())
	await h._settle()
	var jobs: JobController = h._hud._jobs
	var all: Array[String] = JobReadouts.lines(jobs.view)
	all.append_array(JobReadouts.tooltips(jobs.view))
	_controller()._on_action(heading, _panel())
	await h._settle()
	return "\n".join(PackedStringArray(all)).to_lower()

## The quiet facts of the hex, said by the panel or not.
func _facts_quiet() -> Array:
	return (_controller().facts().get("quiet", []) as Array).map(func(q: Dictionary) -> String:
		return String(q.get("text", "")))

## The facts written as columns: what the panel's things are made from and what the big view says.
func _columns() -> Array:
	# A job's columns are the job's model: the panel draws them as parts.
	if String(_model().get(HudLandPanelVocab.LAYOUT, "")) == HudLandPanelVocab.LAYOUT_JOB:
		return h._hud._jobs.model().get("columns", [])
	if not [HudLandPanelVocab.LAYOUT_THINGS, HudLandPanelVocab.LAYOUT_CREW].has(
			String(_model().get(HudLandPanelVocab.LAYOUT, ""))):
		return _model().get("columns", [])
	var written := _controller().facts().duplicate()
	written.erase(HudLandPanelVocab.LAYOUT)
	return LandPanelModel.build(written, (written.get("columns", []) as Array).size()).get("columns", [])

## The thing on the panel made from column `id`, `null` where none stands.
func _thing(id: String) -> ThingsRow.Thing:
	for thing: ThingsRow.Thing in _panel().things_row().things():
		if String(thing.item.get("id", "")) == id:
			return thing
	return null

func _column(id: String) -> Dictionary:
	for column: Dictionary in _columns():
		if String(column.get("id", "")) == id:
			return column
	return {}

func _words(list_key: String, word_key: String) -> Array:
	var out: Array = []
	for entry: Dictionary in _model().get(list_key, []):
		out.append(String(entry.get(word_key, "")))
	return out

func _ranks_in_order() -> bool:
	var last := HudLandPanelVocab.RANK_DANGER
	for column: Dictionary in _columns():
		var rank := int(column.get("rank", HudLandPanelVocab.RANK_PLAIN))
		if rank < last:
			return false
		last = rank
	return true

## The panel and every column it shows lie inside the window, and no column overlaps its neighbour.
func _assert_fits(what: String) -> void:
	var window: Rect2 = h.get_viewport().get_visible_rect()
	var outside: Array = []
	var overlaps: Array = []
	var last_end := -INF
	for column: Dictionary in _columns():
		var control := _panel().column_control(String(column["id"]))
		if control == null:
			continue
		var rect := control.get_global_rect()
		if not window.grow(PIXEL).encloses(rect):
			outside.append("%s %s" % [column["id"], rect])
		if rect.position.x < last_end - PIXEL:
			overlaps.append(String(column["id"]))
		last_end = rect.end.x
	if String(_model().get(HudLandPanelVocab.LAYOUT, "")) == HudLandPanelVocab.LAYOUT_CREW:
		last_end = -INF
		var row := _panel().band_row()
		for thing in row.group_buttons() + row.stat_figures():
			var rect: Rect2 = thing.get_global_rect()
			var label := String(thing.item.get("id", ""))
			if not window.grow(PIXEL).encloses(rect):
				outside.append("%s %s" % [label, rect])
			if rect.position.x < last_end - PIXEL:
				overlaps.append(label)
			last_end = rect.end.x
	if _is_job():
		# Two spins may share a column, one over the other: no part lies on any other.
		var placed: Array[Rect2] = []
		for id: String in _panel().job_row().shown_parts():
			var rect := _panel().job_row().part(id).get_global_rect()
			if not window.grow(PIXEL).encloses(rect):
				outside.append("%s %s" % [id, rect])
			for other: Rect2 in placed:
				if rect.grow(-PIXEL).intersects(other):
					overlaps.append(id)
			placed.append(rect)
	h._assert_hud("%s: every column is on screen %s" % [what, outside], outside.is_empty())
	h._assert_hud("%s: no column stands on its neighbour %s" % [what, overlaps], overlaps.is_empty())

func _is_job() -> bool:
	return String(_model().get(HudLandPanelVocab.LAYOUT, "")) == HudLandPanelVocab.LAYOUT_JOB

## What the job panel's part `id` draws, `{}` where it draws none.
func _part(id: String) -> Dictionary:
	var part := _panel().job_row().part(id)
	return part.data if _is_job() and part != null else {}

## The herd's head as the job's heading says it, `{}` with none.
func _head_word() -> Dictionary:
	for entry: Dictionary in _model().get("quiet", []):
		if String(entry["text"]).ends_with(HudLandPanelVocab.HERD_HERE.trim_prefix("%s")):
			return entry
	return {}

func _written(id: String) -> bool:
	return (h._hud._jobs.model().get("sections", []) as Array).any(func(section: Dictionary) -> bool:
		return String(section.get(HudJobVocab.ID, "")) == "%s:%s" % [HudJobVocab.S_COLUMN, id])

func _show(tile: Dictionary) -> void:
	h._hud.release_selection()
	h._show_tile(tile)
	await h._settle()

# ---- the subjects --------------------------------------------------------------------------------------

func _land(tag: String) -> void:
	h._hud.update_band_alerts([])
	await _show(BaseFx.food_tile_fixture())
	h._assert_hud("%s land: the panel is up and the detail card is not" % tag,
		h._hud.is_land_panel_open() and not h._hud.is_detail_card_open() and not h._hud.tile_panel.visible)
	h._assert_hud("%s land: the heading is the terrain (%s)" % [tag, _model().get("heading")],
		String(_model().get("heading", "")) == "Prairie steppe")
	var facts_said := _facts_quiet()
	var about := await _about_text()
	var unsaid: Array = facts_said.filter(func(text: String) -> bool: return not about.contains(text.to_lower()))
	var on_panel: Array = _words("quiet", "text")
	h._assert_hud("%s land: the site and habitability are said quietly, in the big view %s (unsaid %s, panel %s)"
			% [tag, facts_said, unsaid, on_panel], facts_said.size() >= 2 and unsaid.is_empty()
		and not facts_said.any(func(text: String) -> bool: return on_panel.has(text)))
	h._assert_hud("%s land: the plants have a column" % tag, not _column("forage").is_empty())
	h._assert_hud("%s land: danger, worked, buildable, plain in that order" % tag, _ranks_in_order())
	_assert_fits("%s land" % tag)
	await h._save("land_panel_land_%s" % tag)

func _remembered(tag: String) -> void:
	var tile := BaseFx.food_tile_fixture()
	tile["visibility_state"] = HudConst.VISIBILITY_DISCOVERED
	await _show(tile)
	h._assert_hud("%s remembered: the quiet words say so %s" % [tag, _words("quiet", "text")],
		_words("quiet", "text").has(HudLandPanelVocab.REMEMBERED))
	var column := _column("forage")
	h._assert_hud("%s remembered: plants read `up to`, with no stepper (%s)" % [tag, column.get("figure")],
		String(column.get("figure", "")).begins_with(HudLandPanelVocab.UP_TO.trim_suffix("%s"))
		and (column.get("stepper", {}) as Dictionary).is_empty())
	await h._save("land_panel_remembered_%s" % tag)

func _unexplored(tag: String) -> void:
	var tile := BaseFx.food_tile_fixture()
	tile["visibility_state"] = HudConst.VISIBILITY_UNEXPLORED
	await _show(tile)
	h._assert_hud("%s unexplored: the one word, and nothing else" % tag,
		String(_model().get("heading", "")) == HudLandPanelVocab.UNEXPLORED and _columns().is_empty()
		and _words("quiet", "text").is_empty() and _words("verbs", "word").is_empty())
	h._assert_hud("%s unexplored: no painting" % tag, (_model().get("painting", {}) as Dictionary).is_empty())
	await h._save("land_panel_unexplored_%s" % tag)

func _herd(tag: String) -> void:
	h._hud.update_band_alerts([BandFx.hunt_preview_local_band()])
	h._hud.release_selection()
	var herd := HerdFx.herd_fixture()
	h._set_world_herds([herd])
	herd["tile_info"] = HerdFx.plain_herd_tile_info()
	h._show_herd(herd)
	await h._settle()
	h._assert_hud("%s herd: the heading is the species (%s)" % [tag, _model().get("heading")],
		String(_model().get("heading", "")) == "Red Deer")
	var head := _head_word()
	h._assert_hud("%s herd: its head is said against what the land feeds, and in the big view (%s, %s)"
			% [tag, head.get("text"), head.get("tooltip")],
		String(head.get("tooltip", "")).contains("this land feeds") and _written("herd"))
	h._assert_hud("%s herd: a herd we may hunt opens as its job, with no `%s` beside the heading %s"
			% [tag, HudLandPanelVocab.HUNT, _words("verbs", "word")],
		_is_job() and not _part(JobParts.CREW).is_empty() and not _words("verbs", "word").has(HudLandPanelVocab.HUNT))
	_assert_fits("%s herd" % tag)
	await h._save("land_panel_herd_%s" % tag)

func _working_band() -> Dictionary:
	var band: Dictionary = BandFx.forage_range_bands()[0]
	band["entity"] = OWN_BAND
	band["faction"] = 0
	band["current_x"] = HEX.x
	band["current_y"] = HEX.y
	band["pos"] = [HEX.x, HEX.y]
	band["working_age"] = 16
	band["labor_assignments"] = [{"kind": "forage", "workers": FORAGERS, "target_x": HEX.x,
		"target_y": HEX.y, "floor": 0.5, "actual_yield": 0.96, "sustainable_yield": 0.96,
		"overdraws": false}]
	return band

func _band(tag: String) -> void:
	var band := _working_band()
	h._hud.update_band_alerts([band])
	var tile := BaseFx.food_tile_fixture()
	tile["units"] = [band]
	await _show(tile)
	h._assert_hud("%s band: the verbs are Move, Scout, Trade, Split %s" % [tag, _words("verbs", "word")],
		_words("verbs", "word").size() == 4)
	h._assert_hud("%s band: the hex names the band and the ground %s" % [tag, _words("names", "text")],
		_words("names", "text").size() == 2)
	var reasonless: Array = []
	for verb: Dictionary in _model().get("verbs", []):
		if not bool(verb.get("enabled", true)) and String(verb.get("reason", "")) == "":
			reasonless.append(verb.get("word"))
	h._assert_hud("%s band: no dim verb is without its reason %s" % [tag, reasonless], reasonless.is_empty())
	_assert_fits("%s band" % tag)
	await h._save("land_panel_band_%s" % tag)

func _crowded(tag: String) -> void:
	var tile := BaseFx.food_tile_fixture()
	var units: Array = []
	for index in range(BAND_COUNT):
		var band := _working_band()
		band["entity"] = OWN_BAND + index
		band["id"] = "Longreach Fen Band %d" % (index + 1)
		band["name"] = band["id"]
		units.append(band)
	tile["units"] = units
	tile["herds"] = [HerdFx.herd_fixture()]
	h._hud.update_band_alerts(units)
	await _show(tile)
	h._assert_hud("%s crowded: every occupant and the ground is named in the model (%d)"
			% [tag, _words("names", "text").size()], _words("names", "text").size() == BAND_COUNT + 2)
	var shown: Array = []
	var right := 0.0
	for node: Node in _panel().find_children("*", "Button", true, false):
		var button := node as Button
		if button.is_visible_in_tree() and button.text != "":
			shown.append(button.text)
			right = maxf(right, button.get_global_rect().end.x)
	h._assert_hud("%s crowded: the names that do not fit go behind `more` %s" % [tag, shown],
		shown.any(func(text: String) -> bool: return text.ends_with("more")))
	h._assert_hud("%s crowded: nothing on the line leaves the window (%.0f)" % [tag, right],
		right <= h.get_viewport().get_visible_rect().end.x + PIXEL)
	await h._save("land_panel_crowded_%s" % tag)

func _foreign() -> void:
	var band := _working_band()
	band["faction"] = OTHER_PEOPLE
	band["size"] = PARTY_PEOPLE
	var tile := BaseFx.food_tile_fixture()
	tile["units"] = [band]
	h._hud.update_band_alerts([])
	await _show(tile)
	h._assert_hud("another people's band: what is seen of it, and no order %s" % [_words("verbs", "word")],
		String(_model().get("kind", "")) == HudLandPanelVocab.KIND_FOREIGN and _columns().size() == 1
		and _words("verbs", "word").is_empty())
	_assert_rows_pulled("another people's card")

func _party() -> void:
	var party := _working_band()
	party["is_expedition"] = true
	party["expedition_mission"] = HudExpeditionVocab.EXPEDITION_MISSION_SCOUT
	party["expedition_phase"] = HudExpeditionVocab.EXPEDITION_PHASE_RETURNING
	party["size"] = PARTY_PEOPLE
	var tile := BaseFx.food_tile_fixture()
	tile["units"] = [party]
	h._hud.update_band_alerts([party])
	await _show(tile)
	h._assert_hud("a party: its own heading, its people and its food %s" % [_part_ids()],
		String(_model().get("kind", "")) == HudLandPanelVocab.KIND_PARTY
		and String(_model().get("heading", "")) == "Scouting party"
		and _part_ids().has(PartyPanelModel.PEOPLE) and _part_ids().has(PartyPanelModel.FOOD))
	var dim: Array = []
	for verb: Dictionary in _model().get("verbs", []):
		if not bool(verb.get("enabled", true)):
			dim.append(String(verb.get("reason", "")))
	h._assert_hud("a returning party's recall is dim and says why %s" % [dim],
		dim == [HudExpeditionVocab.EXPEDITION_RETURNING_TOOLTIP])
	_assert_rows_pulled("a party's card")

func row_shown() -> bool:
	var row := _panel().job_row()
	return row.is_visible_in_tree() and row.get_global_rect().end.y <= h.get_viewport().get_visible_rect().end.y

## The parts of the row that are drawn, by id.
func _part_ids() -> Array:
	return _panel().job_row().shown_parts()

func _part_data(id: String) -> Dictionary:
	var found := _panel().job_row().part(id)
	return found.data if found != null else {}

func _quiet_words() -> Array:
	return _words("quiet", "text")

func _shown_painting() -> String:
	return String((_model().get("painting", {}) as Dictionary).get(HudPaintingVocab.PATH, "")).get_file()

func _show_party(mission: String, extra: Dictionary) -> void:
	var home := _working_band()
	home["name"] = PARTY_HOME
	var party := _working_band()
	party["entity"] = PARTY_ENTITY
	party["band_id"] = PARTY_ENTITY
	party["name"] = PARTY_HOME
	party["home_band_entity"] = OWN_BAND
	party["is_expedition"] = true
	party["expedition_mission"] = mission
	party["expedition_phase"] = HudExpeditionVocab.EXPEDITION_PHASE_OUTBOUND
	party["expedition_destination_name"] = PARTY_BOUND
	party["size"] = PARTY_PEOPLE
	party["turns_of_food"] = PARTY_TURNS
	party["stores"] = {HudConst.STORE_ITEM_PROVISIONS: PARTY_FOOD}
	party.merge(extra, true)
	var tile := BaseFx.food_tile_fixture()
	tile["units"] = [party]
	h._hud.update_band_alerts([home, party])
	h._hud.release_selection()
	await _show(tile)

## Each kind of party: its heading, whether it takes Move, its painting and its row of pictures.
func _party_kinds() -> void:
	var loads: Array = []
	for good: Array in PARTY_LOAD:
		loads.append({"material_id": good[0], "amount": good[1]})
	await _show_party(HudExpeditionVocab.EXPEDITION_MISSION_TRADE,
		{"expedition_cargo_food": PARTY_CARGO_FOOD, "expedition_cargo_materials": loads})
	h._assert_hud("a trade party is headed by what it is, from its home %s %s" % [_words("names", "text"), _quiet_words()],
		String(_model().get("heading", "")) == "Trade party" and _words("names", "text").has("Trade party")
		and _quiet_words().has("from %s" % PARTY_HOME))
	h._assert_hud("a party's row stands over its painting, the panel at its full height",
		_panel()._has_painting_room() and row_shown())
	h._assert_hud("a trade party takes no Move, and keeps the recall %s" % [_words("verbs", "word")],
		not _words("verbs", "word").has(HudLandPanelVocab.MOVE) and _words("verbs", "word").size() == 1)
	h._assert_hud("a trade party has its own painting (%s)" % _shown_painting(), _shown_painting() == "trade_party.webp")
	var ids := _part_ids()
	h._assert_hud("people, where to, food, then the goods most first %s" % [ids],
		ids.slice(0, 4) == [PartyPanelModel.PEOPLE, PartyPanelModel.BOUND, PartyPanelModel.FOOD,
			PartyPanelModel.GOOD_PREFIX + "fibre"] and String(_part_data(PartyPanelModel.BOUND).get("side", "")) == "to %s" % PARTY_BOUND)
	var drawn: Array = ids.filter(func(id: String) -> bool: return id.begins_with(PartyPanelModel.GOOD_PREFIX))
	var more := _part_data(PartyPanelModel.MORE)
	var listed := String(more.get("tooltip", "")).split("\n", false).size()
	h._assert_hud("every good is drawn or named under N more (%d drawn, %d more)" % [drawn.size(), listed],
		drawn.size() + listed == PARTY_LOAD.size() + 1 and listed > 0
		and String(more.get("figure", "")) == "%d more" % listed)
	h._assert_hud("each good says its name, and food to hand over says so",
		String(_part_data(PartyPanelModel.GOOD_PREFIX + "fibre").get("side", "")) == "fibre"
		and String(_part_data(PartyPanelModel.GOOD_PREFIX + "food").get("side", "")) == "food to trade")
	h._assert_hud("a party's food says it is food, and for how long (%s)" % _part_data(PartyPanelModel.FOOD).get("side"),
		String(_part_data(PartyPanelModel.FOOD).get("side", ""))
			== "food, %s" % DetailFormat.food_turns_text(PARTY_TURNS))
	var row := _panel().job_row()
	var far := 0.0
	for id: String in ids:
		far = maxf(far, row.part(id).position.x + row.part(id).size.x)
	h._assert_hud("the party's row stands inside the words' width (%.0f of %.0f)" % [far, row.size.x],
		far <= row.size.x + PIXEL)
	await h._save("land_panel_party_trade")
	await _show_party(HudExpeditionVocab.EXPEDITION_MISSION_TRADE,
		{"expedition_phase": HudExpeditionVocab.EXPEDITION_PHASE_RETURNING})
	h._assert_hud("on the way home the part says where it is from (%s)" % _part_data(PartyPanelModel.BOUND).get("side"),
		String(_part_data(PartyPanelModel.BOUND).get("side", "")) == "from %s" % PARTY_BOUND)
	await _show_party(HudExpeditionVocab.EXPEDITION_MISSION_TRADE,
		{"expedition_cargo_food": PARTY_CARGO_FOOD, "expedition_cargo_materials": loads.slice(0, 2)})
	h._assert_hud("three goods that fit are all drawn %s" % [_part_ids()],
		not _part_ids().has(PartyPanelModel.MORE) and _part_ids().size() == 6)
	await _show_party(HudExpeditionVocab.EXPEDITION_MISSION_SCOUT, {})
	h._assert_hud("a scouting party keeps Move, and has its own painting %s %s" % [_words("verbs", "word"), _shown_painting()],
		_words("verbs", "word").has(HudLandPanelVocab.MOVE) and _shown_painting() == "scouting_party.webp")
	await h._save("land_panel_party_scout")
	await _show_party(HudExpeditionVocab.EXPEDITION_MISSION_ENVOY, {})
	h._assert_hud("an envoy takes no Move, and the scouts' painting %s" % [_words("verbs", "word")],
		String(_model().get("heading", "")) == "Envoy" and not _words("verbs", "word").has(HudLandPanelVocab.MOVE)
		and _shown_painting() == "scouting_party.webp")
	await h._save("land_panel_party_envoy")
	await _show_party(HudExpeditionVocab.EXPEDITION_MISSION_STATION, {})
	h._assert_hud("stationed people follow their host: no Move, no food of their own %s" % [_part_ids()],
		not _words("verbs", "word").has(HudLandPanelVocab.MOVE) and not _part_ids().has(PartyPanelModel.FOOD))
	await _show_party(HudExpeditionVocab.EXPEDITION_MISSION_SCOUT, {HudExpeditionVocab.PARTY_FOLLOW_KEY: 1,
		"turns_of_food": 1.0})
	h._assert_hud("recon follows its army by itself: no Move %s" % [_quiet_words()],
		not _words("verbs", "word").has(HudLandPanelVocab.MOVE))
	var food := _panel().job_row().part(PartyPanelModel.FOOD) as JobRow.Yield
	h._assert_hud("food about to run out is in the danger ink",
		food != null and food._side.get_theme_color("font_color") == LookStyle.DANGER)

func _rival_army() -> void:
	var army := {HudArmyVocab.SIGHTED_UNIT_KEY: RIVAL_UNIT, "faction": OTHER_PEOPLE,
		HudArmyVocab.SIGHTED_NAME_KEY: "Riverfolk Spears", "x": HEX.x, "y": HEX.y, "in_sight": true,
		"size_low": RIVAL_LOW, "size_high": RIVAL_HIGH, "certainty": RIVAL_CERTAINTY, "kind": "army",
		"level": 1, "status": "marching"}
	h._hud.update_band_alerts([])
	h._hud.update_sighted_armies([army])
	await _show(BaseFx.food_tile_fixture())
	h._hud.show_sighted_army(army)
	await h._settle()
	h._assert_hud("a rival army: its name, Attack, and Strength unknown (%s)" % _column("strength").get("side"),
		String(_model().get("kind", "")) == HudLandPanelVocab.KIND_RIVAL
		and _words("verbs", "word").has(HudLandPanelVocab.ATTACK)
		and String(_column("strength").get("side", "")) == HudLandPanelVocab.UNKNOWN
		and not _column("soldiers").is_empty() and not _column("sure").is_empty())
	h._hud.update_sighted_armies([])
	await h._settle()

## A herd short of keeping sheds, which is not a loss: `drifting`, in main ink; a plant says what is lost
## instead. A take past the regrowth is said before hands past what the take needs.
func _warn_words() -> void:
	var controller := _controller()
	var prefix := HudComposeVocab.BARE_FORECAST_PREFIX
	var short := {}
	for pair: Array in [[SourceForecast.FORECAST_UPKEEP_CREW_KEY, HUNTERS],
			[SourceForecast.FORECAST_UPKEEP_DEMAND_KEY, float(HUNTERS)],
			[SourceForecast.FORECAST_UPKEEP_SHORTFALL_KEY, float(HUNTERS)],
			[SourceForecast.FORECAST_UPKEEP_NEGLECTED_KEY, true],
			[SourceForecast.FORECAST_NEGLECT_GRACE_FLAG_KEY, true],
			[SourceForecast.FORECAST_NEGLECT_GRACE_KEY, LOST_TURNS]]:
		short[prefix + String(pair[0])] = pair[1]
	var calm := {"overdraws": false, "wasted": false}
	var herd_word: String = controller._warn_word(short, prefix, calm, SourceForecast.SOURCE_KIND_HERD)
	var plant_word: String = controller._warn_word(short, prefix, calm)
	h._assert_hud("a herd short of keeping is `drifting` while a plant says what is lost (%s / %s)"
			% [herd_word, plant_word],
		herd_word == HudSelectionVocab.RUNG_UNDER_KEPT_ANIMAL_WORD and plant_word == "")
	var herd := HerdFx.herd_fixture()
	herd.merge(short, true)
	var rows := {"chief": "", "kit_short": "", "stepper": {}, "overdraws": false, "wasted": false}
	var column: Dictionary = controller._herd_workers(herd, String(herd.get("id", "")), HUNTERS, rows)
	h._assert_hud("…its hands read `drifting` in main ink, the turns in the hover (%s)" % _line_of(column),
		_line_of(column).ends_with(HudSelectionVocab.RUNG_UNDER_KEPT_ANIMAL_WORD)
		and column["tail_tone"] == LookStyle.Tone.INK
		and column["rank"] != HudLandPanelVocab.RANK_DANGER
		and String(column["tooltip"]).contains(HudLandPanelVocab.DRIFTS_IN % LOST_TURNS))
	var both: String = controller._warn_word({}, prefix, {"overdraws": true, "wasted": true})
	h._assert_hud("a take past the regrowth is said over hands past the need (%s)" % both,
		both == HudSelectionVocab.WARN_WORD_TAKING_TOO_MUCH)

## The key cells of an occupant's rows are pulled back onto the title's edge.
func _assert_rows_pulled(what: String) -> void:
	var markup: String = h._hud.occupant_detail.text
	h._assert_hud("%s: its rows start on the title's edge (%s)" % [what, markup.left(90).replace("\n", " ")],
		not markup.contains("[table") or markup.contains("[cell padding=-"))

## The two subjects whose own screens open on a press, read off the facts alone.
func _own_army_and_battle() -> void:
	var own := LandPanelModel.build(_controller()._army_facts({"side": HudArmyVocab.SIDE_OWN,
		"name": "City Guard", "warriors": PARTY_PEOPLE, "count": LOST_TURNS}), HudLandPanelVocab.MAX_COLUMNS)
	h._assert_hud("my army: its name, soldiers and units",
		String(own.get("heading", "")) == "City Guard" and (own.get("columns", []) as Array).size() == 2)
	var battle := LandPanelModel.build(_controller()._battle_facts({"id": 1, "title": "Battle at the ford"}),
		HudLandPanelVocab.MAX_COLUMNS)
	var verbs: Array = battle.get("verbs", [])
	h._assert_hud("a battle: its title and the way into it",
		String(battle.get("heading", "")) == "Battle at the ford" and verbs.size() == 1
		and String(verbs[0]["word"]) == HudLandPanelVocab.SEE_BATTLE)

func _danger_first() -> void:
	var calm := LandPanelModel.job_column({"id": "calm", "name": "Calm", "crew": PARTY_PEOPLE})
	var lost := LandPanelModel.job_column({"id": "lost", "name": "Lost", "crew": 0, "lost": LOST_TURNS})
	var built := LandPanelModel.build({"kind": HudLandPanelVocab.KIND_LAND, "columns": [calm, lost]},
		HudLandPanelVocab.MAX_COLUMNS)
	var first: Dictionary = (built.get("columns", []) as Array)[0]
	h._assert_hud("a job in danger stands first and says when it is lost (%s)" % _line_of(first),
		String(first["id"]) == "lost" and first["tail_tone"] == LookStyle.Tone.DANGER
		and _line_of(first) == "0 hands, " + LandPanelModel.lost_words(LOST_TURNS))

# ---- presses -------------------------------------------------------------------------------------------

func _stepper() -> void:
	var band := _working_band()
	h._hud.update_band_alerts([band])
	await _show(BaseFx.food_tile_fixture())
	var stepper: Dictionary = _column("forage").get("stepper", {})
	h._assert_hud("a job one of our bands works carries a stepper %s" % [stepper], not stepper.is_empty())
	var thing := _thing("forage")
	h._hud.update_band_alerts([band])
	await h._settle()
	h._assert_hud("a snapshot under the pointer keeps the thing's own node",
		thing != null and _thing("forage") == thing)
	thing.pressed.emit()
	await h._settle()
	h._hud._jobs.open_big()
	await h._settle()
	_sent.clear()
	var max_stepper := JobReadouts.max_stepper(h._hud._jobs.view)
	if max_stepper != null:
		max_stepper.raise_button.pressed.emit()
	await h._settle()
	h._hud._jobs.close_big()
	h._hud._jobs.close()
	await h._settle()
	h._assert_hud("raising the stepper sends one labor order for the forage row %s" % [_sent],
		_sent.size() == 1 and String(_sent[0].get("kind", "")) == SourceForecast.LABOR_KIND_FORAGE)
	h._assert_hud("…and the figure follows the pending order (%s)" % [_column("forage").get("stepper", {}).get("value")],
		int((_column("forage").get("stepper", {}) as Dictionary).get("value", 0))
			== int(stepper.get("value", 0)) + HudConst.WORKER_STEP)
	h._hud._band_labor._pending_labor.clear()

## A press at canvas point `at`, run through the real dispatch: GUI picking first, then the unhandled
## input the map picks hexes from.
func _press_reaches_map(at: Vector2) -> bool:
	h._unhandled_press_seen = false
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = at
		h.get_viewport().push_input(event, true)
	await h.get_tree().process_frame
	return h._unhandled_press_seen

func _mouse() -> void:
	h._hud.update_band_alerts([])
	await _show(BaseFx.food_tile_fixture())
	var layout: ScreenLayoutController = h._hud.screen_layout()
	var panel := layout.rect(ScreenLayout.PANEL)
	var text := layout.rect(ScreenLayout.PANEL_TEXT)
	var x := panel.position.x + panel.size.x * PRESS_SHARE
	h._assert_hud("a press on the painting reaches the map",
		await _press_reaches_map(Vector2(x, panel.position.y + PAINTING_DEPTH)))
	h._assert_hud("a press on the words does not",
		not await _press_reaches_map(Vector2(x, text.end.y - PIXEL)))

func _sheet() -> void:
	var band := _working_band()
	h._hud.update_band_alerts([band])
	await _show(BaseFx.food_tile_fixture())
	var thing := _thing("forage")
	var door: Dictionary = _column("forage").get("name_action", {})
	h._assert_hud("the plants' thing opens their job", not door.is_empty() and thing != null and thing.openable)
	thing.pressed.emit()
	await h._settle()
	await h._settle()
	h._assert_hud("…in the panel, with no sheet", h._hud._jobs.is_open())
	h._hud._jobs.close()
	await h._settle()

func _stage() -> void:
	await _show(BaseFx.food_tile_fixture())
	h._hud.set_detail_card_open(true)
	await h._settle()
	h._hud.open_knowledge_panel()
	await h._settle()
	h._assert_hud("a stage screen hides the panel and the detail card",
		not _panel().visible and not h._hud.tile_panel.visible)
	h._hud.close_knowledge_panel()
	await h._settle()
	h._assert_hud("…and both come back when it closes",
		_panel().visible and h._hud.is_detail_card_open())
	h._hud.close_detail_card()
	await h._settle()

func _claim(card: bool, panel: bool) -> String:
	return MAIN_SCRIPT.escape_claimant(false, false, false, false, false, false, false, false, false,
		card, panel)

func _closing() -> void:
	await _show(BaseFx.food_tile_fixture())
	var left: float = h._hud.left_column_width()
	var heading: Dictionary = _model().get("heading_action", {})
	_controller()._on_action(heading, _panel())
	await h._settle()
	var jobs: JobController = h._hud._jobs
	h._assert_hud("the heading opens the big view of what is picked, not the card",
		jobs.is_about() and jobs.view.visible and not h._hud.is_detail_card_open())
	var titles := [String(jobs.model().get("title", "")), String(_controller().facts().get("heading", ""))]
	h._assert_hud("…headed as the panel is, by the picked thing's own name %s" % [titles],
		titles[0] != "" and titles[0] == titles[1])
	h._assert_hud("…and pushes nothing aside", h._hud.left_column_width() == left and left == 0.0)
	await h._save("land_panel_detail_card")
	h._assert_hud("Esc takes the card first", _claim(true, true) == MAIN_SCRIPT.ESC_DETAIL_CARD)
	h._assert_hud("…then the panel", _claim(false, true) == MAIN_SCRIPT.ESC_LAND_PANEL)
	h._assert_hud("…and only then opens the pause menu", _claim(false, false) == MAIN_SCRIPT.ESC_PAUSE)
	_controller()._on_action(heading, _panel())
	await h._settle()
	h._assert_hud("the heading again closes it and leaves the panel",
		not jobs.is_about() and not jobs.view.visible and h._hud.is_land_panel_open())
	var released := [false]
	var sink := func() -> void: released[0] = true
	h._hud.selection_release_requested.connect(sink)
	_panel().closed.emit()
	await h._settle()
	h._assert_hud("the close mark takes the panel away and lets go of the hex",
		not _panel().visible and released[0] and h._hud._selection.tile_info().is_empty())
	h._hud.selection_release_requested.disconnect(sink)

# ---- people on a herd ------------------------------------------------------------------------------------

const HERD_ID := "game_deer_07"
const HUNTERS := 3
const OTHER_TERRAIN := "Alpine Tundra"
const LETHAL_TEMPERATURE := -10.0
const UNDER_A_TURN := 0.5
const SECOND_RIVAL := 812
const HALF := 0.5
const SLIVER := 0.001
const FIGURE_GAP := 6.0
const DOCKS := [-1, SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]
## More kinds of work than one page of a small panel holds.
const MANY_KINDS := 12
const LAYOUT_CANVASES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(1280, 800),
	Vector2i(1920, 1080), Vector2i(3840, 1050)]
const EVENT_DOCK_SCENE := preload("res://src/ui/EventDockPanel.tscn")
const WorldFx := preload("res://tools/ui_preview/fixtures_world.gd")

func _hunting_band(extra: Dictionary = {}, workers: int = HUNTERS) -> Dictionary:
	var band := _working_band()
	var row := {"kind": "hunt", "workers": workers, "fauna_id": HERD_ID, "target_x": HEX.x, "target_y": HEX.y,
		"floor": 0.5, "actual_yield": 0.4, "sustainable_yield": 0.4}
	row.merge(extra, true)
	band["labor_assignments"] = [row]
	return band

func _show_herd(herd: Dictionary, bands: Array) -> void:
	# An earlier chapter's unanswered orders and stamped builders would stand on this herd; this walk
	# counts hunters.
	h._hud._band_labor._pending_labor.clear()
	var staffed: int = BandFx.CrewFx.staffed
	BandFx.CrewFx.staffed = 0
	h._hud.update_band_alerts(bands)
	h._hud.release_selection()
	h._set_world_herds([herd])
	herd[HudComposeVocab.BARE_FORECAST_PREFIX + SourceForecast.FORECAST_BUILDERS_STAFFED_KEY] = 0
	var shown := herd.duplicate(true)
	shown["tile_info"] = HerdFx.plain_herd_tile_info()
	h._show_herd(shown)
	await h._settle()
	BandFx.CrewFx.staffed = staffed

func _herd_workers() -> void:
	await _show_herd(HerdFx.herd_fixture(), [_hunting_band()])
	var crew := _part(JobParts.CREW)
	h._assert_hud("a worked herd says how many hunt it (%s %s)" % [crew.get("figure"), crew.get("side")],
		String(crew.get("figure", "")) == str(HUNTERS) and String(crew.get("side", "")) == HudJobVocab.AT_WORK)
	h._assert_hud("…with the stepper under the hands, not under the animals",
		not (_column("hands").get("stepper", {}) as Dictionary).is_empty() and _column("herd").is_empty())
	var door: Button = (_panel().job_row().part(JobParts.CREW) as JobRow.Crew).button
	door.pressed.emit()
	await h._settle()
	h._assert_hud("…its people open the big view, and the heading line offers no `%s` %s" % [HudLandPanelVocab.HUNT,
			_words("verbs", "word")],
		h._hud._jobs.is_big_open() and not _words("verbs", "word").has(HudLandPanelVocab.HUNT))
	h._hud.close_job_big()
	await h._settle()
	await h._save("land_panel_herd_worked")
	await _show_herd(HerdFx.herd_fixture(), [_working_band()])
	h._assert_hud("an unworked herd's job says who will go and offers `%s` (%s, %s)" % [HudJobVocab.START,
			_part(JobParts.CREW).get("side"), _part(JobParts.GO).get("word")],
		String(_part(JobParts.CREW).get("side", "")) == HudJobVocab.WILL_GO
			and String(_part(JobParts.GO).get("word", "")) == HudJobVocab.START
			and not _words("verbs", "word").has(HudJobVocab.STOP))
	var raising := HerdFx.herd_fixture()
	var built := raising.duplicate(true)
	h._hud.update_band_alerts([_working_band()])
	h._hud.release_selection()
	h._set_world_herds([built])
	built[HudComposeVocab.BARE_FORECAST_PREFIX + SourceForecast.FORECAST_BUILDERS_STAFFED_KEY] = HUNTERS
	var shown_built := built.duplicate(true)
	shown_built["tile_info"] = HerdFx.plain_herd_tile_info()
	h._show_herd(shown_built)
	await h._settle()
	h._assert_hud("a job nobody has started reads who will go, drawn as hunters (%s %s, %s)" % [
			_part(JobParts.CREW).get("figure"), _part(JobParts.CREW).get("side"),
			_part(JobParts.NEXT).get("label")],
		String(_part(JobParts.CREW).get("side", "")) == HudJobVocab.WILL_GO
			and HudObjectVocab.HUNT_CREW.has((_part(JobParts.CREW).get("arts", [""]) as Array)[0]))
	var pen := HerdFx.starving_pen_herd_fixture()
	pen["id"] = HERD_ID
	await _show_herd(pen, [_hunting_band()])
	var feed := _column("pen")
	h._assert_hud("a pen's feed reads as how well fed and where from (%s %s / %s)" % [feed.get("figure"),
			feed.get("side"), feed.get("note")],
		String(feed.get("side", "")) == HudLandPanelVocab.FED and String(feed.get("figure", "")).ends_with("%")
		and String(feed.get("note", "")) == HudLandPanelVocab.FROM_BOTH % [40, 7])
	h._assert_hud("…and the big view writes the feed (%s)" % _column("hands").get("name"), _written("pen"))
	h._assert_hud("…and its hands are the herders (%s)" % _column("hands").get("name"),
		String(_column("hands").get("name", "")) == HudJobVocab.HERDERS)
	await h._save("land_panel_pen_worked")

func _kit_words() -> void:
	var names := {"axe": "Axes", "sled": "Sled"}
	var words := {"axe": {HudStoresVocab.COUNT_NAME_ONE: "Axe", HudStoresVocab.COUNT_NAME_MANY: "Axes"},
		"sled": {HudStoresVocab.COUNT_NAME_ONE: "Sled", HudStoresVocab.COUNT_NAME_MANY: "Sleds"}}
	var held := HudOrdersVocab._item_words.duplicate()
	HudOrdersVocab.set_item_words(names, words)
	var one := HudOrdersVocab.kit_items_text({"axes": 1})
	var three := HudOrdersVocab.kit_items_text({"sled": 3})
	h._assert_hud("kit shortfalls count in the singular and the plural (%s; %s)" % [one, three],
		one == "1 axe" and three == "3 sleds")
	HudOrdersVocab._item_words = held

func _need_hunt() -> void:
	# Only a herd that moves can be hunted by need.
	var moving := HerdFx.herd_fixture()
	moving["size_class"] = HudComposeVocab.SIZE_CLASS_MIGRATORY
	await _show_herd(moving, [_hunting_band({"move_with_herd": true, "muster_crew": 0}, 0)])
	var crew := _part(JobParts.CREW)
	h._assert_hud("a hunt by need has no stepper and says what the sheet says (%s)" % crew.get("side"),
		String(crew.get("side", "")) == HudLandPanelVocab.NEED_WAITING
		and (_column("hands").get("stepper", {}) as Dictionary).is_empty())
	await h._save("land_panel_need_hunt")

# ---- words -----------------------------------------------------------------------------------------------

func _food_words() -> void:
	for case: Array in [[UNDER_A_TURN, DetailFormat.food_turns_text(UNDER_A_TURN)],
			[BandFoodStatus.UNLIMITED_TURNS, HudLandPanelVocab.FOOD_PLENTY]]:
		var band := _working_band()
		band["turns_of_food"] = case[0]
		h._hud.update_band_alerts([band])
		var tile := BaseFx.food_tile_fixture()
		tile["units"] = [band]
		await _show(tile)
		h._assert_hud("a band with %s turns of food reads `%s` (%s)" % [case[0], case[1],
				_column("food").get("figure")], String(_column("food").get("figure", "")) == String(case[1]))

## The quiet words as drawn on the heading line.
func _heading_texts() -> Array:
	var out: Array = []
	for node: Node in _panel()._heading_row.get_children():
		out.append((node as Button).text.trim_suffix(","))
	return out

## A line with room for the picked name and both danger words only: the other names and "N more" give way,
## and the climate drops its reading.
func _tight_heading() -> void:
	var view := _panel()
	var held := view.model()
	var model := held.duplicate(true)
	model["names"] = [{"text": "Snow Hare Warren", "lit": true}, {"text": "Tundra"}, {"text": "Rushford"}]
	var climate := {"text": "polar, -7.8 °C", "short": "polar", "tone": LookStyle.Tone.DANGER}
	var eaten := {"text": "grey wolves are eating them", "tone": LookStyle.Tone.DANGER}
	model["quiet"] = [climate, eaten]
	var width := 0.0
	for part: Array in [["Snow Hare Warren", true], ["polar", false], [eaten["text"], false]]:
		width += view._heading_width({"text": part[0], "big": part[1]}) + HudLandPanelVocab.HEADING_GAP
	view._model = model
	view._set_heading(width + HudLandPanelVocab.HEADING_GAP)
	var said := _heading_texts()
	h._assert_hud("a tight heading keeps every danger word %s" % [said],
		said == ["Snow Hare Warren", "polar", eaten["text"]])
	view._model = held
	view._set_heading(view.size.x)

func _deadly_climate() -> void:
	var band := _working_band()
	var tile := BaseFx.food_tile_fixture()
	tile["temperature"] = LETHAL_TEMPERATURE
	for units: Array in [[], [band]]:
		tile["units"] = units
		h._hud.update_band_alerts(units)
		await _show(tile)
		var quiet: Array = _model().get("quiet", [])
		var first: Dictionary = quiet[0] if not quiet.is_empty() else {}
		h._assert_hud("a killing climate is the first word, in danger ink, %s (%s)"
				% ["over a band" if not units.is_empty() else "over the land", first.get("text")],
			first.get("tone", -1) == LookStyle.Tone.DANGER and _heading_texts().has(String(first.get("text", ""))))
	var herd := HerdFx.herd_fixture()
	h._set_world_herds([herd])
	var shown_herd := herd.duplicate(true)
	shown_herd["tile_info"] = tile.duplicate(true)
	h._hud.release_selection()
	h._show_herd(shown_herd)
	await h._settle()
	_assert_deadly("a herd")
	var other := _working_band()
	other["faction"] = OTHER_PEOPLE
	tile["units"] = [other]
	h._hud.update_band_alerts([])
	await _show(tile)
	_assert_deadly("another people's band")
	var army := _rival(RIVAL_UNIT, "Reed Spears", RIVAL_HIGH)
	tile["units"] = []
	h._hud.update_sighted_armies([army])
	await _show(tile)
	h._hud.show_sighted_army(army)
	await h._settle()
	_assert_deadly("a rival army")
	h._hud.update_sighted_armies([])
	await h._settle()
	var on_battle := _controller()._deadly_climate(tile, _controller()._battle_facts({"id": 1, "title": "Ford"}))
	h._assert_hud("a killing climate is said over a battle too (%s)" % on_battle.get("text"),
		on_battle.get("tone", -1) == LookStyle.Tone.DANGER)

func _assert_deadly(what: String) -> void:
	var quiet: Array = _model().get("quiet", [])
	var first: Dictionary = quiet[0] if not quiet.is_empty() else {}
	h._assert_hud("a killing climate is said over %s (%s, %s)" % [what, _model().get("kind"), first.get("text")],
		first.get("tone", -1) == LookStyle.Tone.DANGER and _heading_texts().has(String(first.get("text", ""))))

## A row is ours at no hands, and a hand order not yet answered counts.
func _held_rows() -> void:
	await _show_herd(HerdFx.herd_fixture(), [_hunting_band({}, 0)])
	h._assert_hud("a herd row held at no hands keeps its people on the panel (%s)" % _part(JobParts.CREW).get("figure"),
		String(_part(JobParts.CREW).get("figure", "")) == "0")
	await _show_herd(HerdFx.herd_fixture(), [_working_band()])
	h._hud._band_labor.record_pending_assign(OWN_BAND, SourceForecast.LABOR_KIND_HUNT, HUNTERS, HEX.x, HEX.y,
		HERD_ID, 0.5)
	h._hud._band_labor.changed.emit(&"pending")
	await h._settle()
	var ordered := _column("hands")
	h._assert_hud("a hunt ordered and not yet answered stands at the order (%s)"
			% [ordered.get("stepper", {}).get("value")],
		int((ordered.get("stepper", {}) as Dictionary).get("value", 0)) == HUNTERS)
	h._hud._band_labor._pending_labor.clear()


func _rival(unit: int, name: String, high: int) -> Dictionary:
	return {HudArmyVocab.SIGHTED_UNIT_KEY: unit, "faction": OTHER_PEOPLE, HudArmyVocab.SIGHTED_NAME_KEY: name,
		"x": HEX.x, "y": HEX.y, "in_sight": true, "size_low": RIVAL_LOW, "size_high": high,
		"certainty": RIVAL_CERTAINTY, "kind": "army", "level": 1, "status": "marching"}

## A press and release at the middle of `control`, through the real dispatch.
func _click(control: Control) -> void:
	await _press_reaches_map(control.get_global_rect().get_center())
	await h._settle()

func _heading_button(text: String) -> Button:
	for node: Node in _panel()._heading_row.get_children():
		if (node as Button).text == text:
			return node as Button
	return null

func _lit_names() -> Array:
	var out: Array = []
	for entry: Dictionary in _model().get("names", []):
		if bool(entry.get("lit", false)):
			out.append(String(entry["text"]))
	return out

func _rival_force() -> void:
	var spears := _rival(RIVAL_UNIT, "Reed Spears", RIVAL_HIGH)
	var bows := _rival(SECOND_RIVAL, "Reed Bows", RIVAL_LOW + 1)
	h._hud.update_band_alerts([])
	h._hud.update_sighted_armies([spears, bows])
	await _show(BaseFx.food_tile_fixture())
	h._hud.show_sighted_army(spears)
	await h._settle()
	var title := ArmyTree.force_title([spears, bows])
	var names := _words("names", "text")
	h._assert_hud("a force shows its own title first and lit (%s)" % [names],
		not names.is_empty() and names[0] == title and _lit_names() == [title])
	var button := _heading_button(title)
	if button != null:
		await _click(button)
	h._assert_hud("…and pressing it opens the big view", h._hud._jobs.is_about())
	h._hud.close_job_big()
	await h._settle()
	button = _heading_button("Reed Bows")
	if button != null:
		await _click(button)
	names = _words("names", "text")
	h._assert_hud("one opened unit is lit by its own name, not its people's (%s)" % [_lit_names()],
		_lit_names() == ["Reed Bows"])
	h._assert_hud("…with the force and its other unit still in reach %s" % [names],
		names.has(title) and names.has("Reed Spears"))
	button = _heading_button(title)
	if button != null:
		await _click(button)
	h._assert_hud("…and the force's title lights the force again (%s)" % [_lit_names()], _lit_names() == [title])
	h._hud.update_sighted_armies([])
	await h._settle()

func _people_link() -> void:
	var band := _working_band()
	band["faction"] = OTHER_PEOPLE
	var tile := BaseFx.food_tile_fixture()
	tile["units"] = [band]
	h._hud.update_band_alerts([])
	await _show(tile)
	var quiet: Array = _model().get("quiet", [])
	h._assert_hud("another people's name with nothing to open behind it is plain words",
		not quiet.is_empty() and (quiet[0].get("action", {}) as Dictionary).is_empty())

func _verb_button(word: String) -> Button:
	for node: Node in _panel()._verb_row.get_children():
		if (node as Button).text == word:
			return node as Button
	return null

## The column pager's words, `""` where there is none.
func _page_words() -> String:
	var pager: Control = _panel()._pager
	return (pager.get_child(1) as Label).text if pager != null and pager.visible else ""


func _group_ids() -> Array:
	return _panel().band_row().group_buttons().map(
		func(thing: ThingsRow.Thing) -> String: return String(thing.item["id"]))


## Hand the band's panel `count` kinds of work, as the map would.
func _give_groups(count: int) -> void:
	var kinds: Array = []
	for index in count:
		kinds.append({WorkOverlayModel.KIND_ID: "kind%d" % index, WorkOverlayModel.KIND_LABEL: "Kind %d" % index,
			WorkOverlayModel.KIND_HANDS: HUNTERS, WorkOverlayModel.KIND_WANTED: HUNTERS,
			WorkOverlayModel.KIND_HAS_WANTED: false, WorkOverlayModel.KIND_TOOLTIP: ""})
	_panel().set_work_groups({"band": OWN_BAND, "kinds": kinds, "pinned": ""})


func _verb_band() -> void:
	var band := _working_band()
	h._hud.update_band_alerts([band])
	var tile := BaseFx.food_tile_fixture()
	tile["units"] = [band]
	await _show(tile)

func _form_verbs() -> Array:
	var out: Array = []
	for verb: Dictionary in _model().get("verbs", []):
		var action: Dictionary = verb.get("action", {})
		if bool(verb.get("enabled", true)) and String(action.get("mission", "")) != HudComposeVocab.VERB_MISSION_MOVE:
			out.append(String(verb.get("word", "")))
	return out

func _verb_forms() -> void:
	await _verb_band()
	var words := _form_verbs()
	h._assert_hud("the band has two verbs with a form to press %s" % [words], words.size() >= 2)
	if words.size() < 2:
		return
	var forms: BandFormController = h._hud._jobs.forms
	await _click(_verb_button(words[0]))
	h._assert_hud("a verb opens its form in the big view, the card shut",
		forms.is_open() and forms.view.visible and not h._hud.is_detail_card_open()
		and _controller()._bandpanel.has_pending_verb())
	await _click(forms.view.find_child("Close", true, false) as Button)
	h._assert_hud("the form's ✕ closes it with nothing pending",
		not forms.is_open() and not _controller()._bandpanel.has_pending_verb())
	await _verb_band()
	await _click(_verb_button(words[0]))
	h._hud._bandpanel.dispatch_verb(String(_model()["verbs"].filter(
		func(verb: Dictionary) -> bool: return String(verb["word"]) == words[1])[0]["action"]["mission"]),
		_controller()._bandpanel.verb_band())
	await h._settle()
	h._hud.close_verb_form()
	await h._settle()
	h._assert_hud("a second verb's form closes the same way, and no card is left",
		not forms.is_open() and not h._hud.is_detail_card_open())

# ---- paintings -------------------------------------------------------------------------------------------

## A label naming no species there is a picture for.
const UNPAINTED_SPECIES := "Wild Yaks"

## A herd, party or army with no painting of its own stands on the ground's.
func _ground_paintings() -> void:
	var terrain: int = HudPaintingVocab.TERRAIN.keys()[0]
	var tile := BaseFx.food_tile_fixture()
	tile["terrain_id"] = terrain
	await _show(tile)
	var ground := String((_model().get("painting", {}) as Dictionary).get(HudPaintingVocab.PATH, ""))
	var herd := HerdFx.herd_fixture()
	herd["label"] = UNPAINTED_SPECIES
	herd["species"] = UNPAINTED_SPECIES
	h._hud.update_band_alerts([_working_band()])
	h._hud.release_selection()
	h._set_world_herds([herd])
	var shown_herd := herd.duplicate(true)
	shown_herd["tile_info"] = HerdFx.plain_herd_tile_info()
	shown_herd["tile_info"]["terrain_id"] = terrain
	h._show_herd(shown_herd)
	await h._settle()
	var shown := String((_model().get("painting", {}) as Dictionary).get(HudPaintingVocab.PATH, ""))
	var plain := String(LandPanelModel.land_painting(terrain, false, false).get(HudPaintingVocab.PATH, ""))
	h._assert_hud("a herd with no painting shows its ground's (%s)" % shown.get_file(), shown != "" and shown == plain)
	var party := _working_band()
	party["is_expedition"] = true
	party["expedition_mission"] = HudExpeditionVocab.EXPEDITION_MISSION_SCOUT
	party["expedition_phase"] = HudExpeditionVocab.EXPEDITION_PHASE_RETURNING
	h._hud.update_band_alerts([party])
	h._hud.release_selection()
	var under := BaseFx.food_tile_fixture()
	under["terrain_id"] = terrain
	under["units"] = [party]
	await _show(under)
	shown = String((_model().get("painting", {}) as Dictionary).get(HudPaintingVocab.PATH, ""))
	h._assert_hud("a party shows its own painting before its ground's (%s)" % shown.get_file(),
		shown != ground and shown.get_file() == "scouting_party.webp")

# ---- the mouse and the keyboard --------------------------------------------------------------------------

## Whether a left press, a wheel notch or a right press at `at` reaches the map.
func _any_reaches_map(at: Vector2) -> Array:
	var out: Array = []
	# The wheel and the right press go first: a left press may open something over the point.
	for index: MouseButton in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_LEFT]:
		h._unhandled_press_seen = false
		for pressed: bool in [true, false]:
			var event := InputEventMouseButton.new()
			event.button_index = index
			event.pressed = pressed
			event.position = at
			event.global_position = at
			event.factor = 1.0
			h.get_viewport().push_input(event, true)
		await h.get_tree().process_frame
		if h._unhandled_press_seen:
			out.append(index)
	return out

func _words_take_the_mouse() -> void:
	await _show_herd(HerdFx.herd_fixture(), [_hunting_band()])
	var row := _panel().job_row()
	var crew := row.part(JobParts.CREW) as JobRow.Crew
	var brought := row.part(JobParts.YIELD) as JobRow.Yield
	var take := row.part("take") as JobRow.Spin
	h._assert_hud("the probes have their parts", crew != null and brought != null and take != null)
	if crew == null or brought == null or take == null:
		return
	var heading: Control = _panel()._heading_row
	var last := heading.get_child(heading.get_child_count() - 1) as Control
	var targets := {
		"a figure": crew._figure.get_global_rect().get_center(),
		"side words": brought._side.get_global_rect().get_center(),
		"a picture": brought.picture.get_global_rect().get_center(),
		"the spin's value": take.value_label.get_global_rect().get_center(),
		"a spin's label": take._title.get_global_rect().get_center(),
		"empty heading line": Vector2(last.get_global_rect().end.x + PRESS_GAP, last.get_global_rect().get_center().y),
	}
	for name: String in targets:
		var reached: Array = await _any_reaches_map(targets[name])
		h._assert_hud("%s on the panel takes click, wheel and right press (%s)" % [name, reached], reached.is_empty())
		# A press on a part may open the big view, which would stand over the next point.
		h._hud.close_job_big()
		await h._settle()
	var panel: Rect2 = h._hud.screen_layout().rect(ScreenLayout.PANEL)
	var painting: Array = await _any_reaches_map(Vector2(panel.position.x + panel.size.x * PRESS_SHARE,
		panel.position.y + PAINTING_DEPTH))
	h._assert_hud("the painting above them lets all three through (%s)" % [painting], painting.size() == 3)
	h._hud.set_detail_card_open(true)
	await h._settle()
	var card: Rect2 = h._hud.tile_panel.get_global_rect()
	for share: float in [CARD_HEADER_DEPTH, card.size.y * PRESS_SHARE]:
		var reached: Array = await _any_reaches_map(Vector2(card.get_center().x, card.position.y + share))
		h._assert_hud("the detail card takes all three (%s)" % [reached], reached.is_empty())
	h._hud.close_detail_card()
	# No map in this walk, so the small map's own box is empty: the zoom button beside it stands for the pair.
	var zoom := h._hud.nav_backing.find_child("ZoomInButton", true, false) as Control
	if zoom != null and zoom.is_visible_in_tree():
		var on_zoom: Array = await _any_reaches_map(zoom.get_global_rect().get_center())
		h._assert_hud("the zoom rail takes all three (%s)" % [on_zoom], on_zoom.is_empty())
	var orb: Control = h._hud.turn_orb
	var on_orb: Array = await _any_reaches_map(orb.get_global_rect().get_center())
	h._assert_hud("the orb takes all three (%s)" % [on_orb], on_orb.is_empty())
	h._hud.turn_orb._close_popover()
	await h._settle()

func _no_focus() -> void:
	await _show_herd(HerdFx.herd_fixture(), [_hunting_band()])
	var takers: Array = []
	for node: Node in _panel().find_children("*", "BaseButton", true, false):
		# The pictures of a hex and the parts of a job take the keyboard; their own walk is below.
		if node is ThingsRow.Thing or node.has_meta(JobRow.KEYS_META):
			continue
		if (node as BaseButton).focus_mode != Control.FOCUS_NONE:
			takers.append((node as Button).text)
	h._assert_hud("no button on the panel takes the keyboard %s" % [takers], takers.is_empty())

## One wheel notch or trackpad pan at `at`; true when the map got it.
func _scroll_at(at: Vector2, down: bool, pan: bool) -> bool:
	h._unhandled_press_seen = false
	if pan:
		var swipe := InputEventPanGesture.new()
		swipe.delta = Vector2(0.0, 1.0 if down else -1.0)
		swipe.position = at
		h.get_viewport().push_input(swipe, true)
	else:
		for pressed: bool in [true, false]:
			var event := InputEventMouseButton.new()
			event.button_index = MOUSE_BUTTON_WHEEL_DOWN if down else MOUSE_BUTTON_WHEEL_UP
			event.pressed = pressed
			event.position = at
			event.global_position = at
			event.factor = 1.0
			h.get_viewport().push_input(event, true)
	await h.get_tree().process_frame
	return h._unhandled_press_seen

## A card taller than its room: the wheel over any part of it scrolls it, and the map never gets it.
func _card_wheel() -> void:
	h._canvas_size = SMALL_CANVAS
	await h._settle()
	await _verb_band()
	h._hud.set_detail_card_open(true)
	await h._settle()
	# Rows enough that the card cannot fit, whatever the hex holds.
	var more := Control.new()
	more.custom_minimum_size.y = float(FULL_CANVAS.y)
	more.mouse_filter = Control.MOUSE_FILTER_PASS
	h._hud.tile_detail.get_parent().add_child(more)
	await h._settle()
	await h._settle()
	var card: Control = h._hud.tile_panel
	var scroll := DetailCardLook._scroll_above(card)
	var takers: Array = []
	for node: Node in card.find_children("*", "BaseButton", true, false):
		if (node as BaseButton).is_visible_in_tree() and (node as BaseButton).focus_mode != Control.FOCUS_NONE:
			takers.append((node as Button).text)
	h._assert_hud("no press on the detail card takes the keyboard %s" % [takers], takers.is_empty())
	var inner := card.find_child("SubjectScroll", true, false) as ScrollContainer
	var scrolls: Array[ScrollContainer] = [scroll, inner]
	var taller := scrolls.any(func(at: ScrollContainer) -> bool:
		return at.get_v_scroll_bar().max_value > at.get_v_scroll_bar().page)
	h._assert_hud("the probe card is taller than its room", taller)
	var drawn := _card_drawn_rect()
	for share: float in [CARD_HEADER_DEPTH / drawn.size.y, PRESS_SHARE, 1.0 - CARD_HEADER_DEPTH / drawn.size.y]:
		var at := Vector2(drawn.get_center().x, drawn.position.y + drawn.size.y * share)
		for pan: bool in [false, true]:
			scroll.scroll_vertical = 0
			inner.scroll_vertical = 0
			await h.get_tree().process_frame
			var reached := await _scroll_at(at, true, pan)
			var moved := scroll.scroll_vertical + inner.scroll_vertical
			h._assert_hud("a %s %.0f%% down the card scrolls it (%d), not the map (%s)" % ["pan" if pan else "wheel",
				share * 100.0, moved, reached], moved > 0 and not reached)
	scroll.scroll_vertical = 0
	inner.scroll_vertical = 0
	var at_end := await _scroll_at(drawn.get_center(), false, false)
	h._assert_hud("a wheel past the card's end still does not reach the map", not at_end)
	more.queue_free()
	h._hud.close_detail_card()
	h._canvas_size = FULL_CANVAS
	await h._settle()

## Every word the card draws.
func _card_words() -> String:
	var out: Array[String] = []
	for node: Node in h._hud.tile_panel.find_children("*", "Control", true, false):
		var control := node as Control
		if not control.is_visible_in_tree():
			continue
		if control is Label:
			out.append((control as Label).text)
		elif control is Button:
			out.append((control as Button).text)
		elif control is RichTextLabel:
			out.append((control as RichTextLabel).text)
	return "\n".join(out)

## What of the old card is still drawn: its marks, the lines the panel says, and its verbs.
func _card_leftovers() -> Array:
	var found: Array = []
	var words := _card_words()
	for gone: String in [HudSelectionVocab.RUNG_HAZARD_GLYPH, DetailFormat.BREAKDOWN_CARET_CLOSED,
			HudFormat.CHIEF_BAR_FILLED_GLYPH, HudFormat.CHIEF_BAR_EMPTY_GLYPH, DetailFormat.BREAKDOWN_DIVIDER_GLYPH,
			HudSelectionVocab.POSITION_ROW, HudSelectionVocab.BAND_PANEL_POINTER_TEXT, " (1)",
			SymbolSprites.SPRITE_PATHS[SymbolSprites.KEY_WARN]]:
		if words.contains(gone):
			found.append(gone)
	for node: Node in h._hud.tile_panel.find_children("*", "Control", true, false):
		var control := node as Control
		if not control.is_visible_in_tree():
			continue
		if control is WarnHexMark:
			found.append("hexagon")
		for mark: String in ["dot", "row_icon", "glyph_label"]:
			if control.has_meta(mark) and control.get_meta(mark) is Control \
					and (control.get_meta(mark) as Control).is_visible_in_tree():
				found.append(mark)
	return found

## The card carries no mark of the old look and nothing the panel already says.
func _card_marks() -> void:
	# The game's path: the Band panel holds the band's detail, so the card is given one.
	var band_panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(band_panel)
	await h.get_tree().process_frame
	h._hud.set_band_city_panel(band_panel)
	await _verb_band()
	h._hud.set_detail_card_open(true)
	await h._settle()
	h._assert_hud("a band's card draws no old mark, pointer line or verb %s" % [_card_leftovers()],
		_card_leftovers().is_empty())
	await h._save("land_panel_card_band")
	h._hud.close_detail_card()
	await _show_herd(HerdFx.deadly_herd_fixture(), [])
	h._hud.set_detail_card_open(true)
	await h._settle()
	var words := _card_words()
	h._assert_hud("a herd's card draws no old mark or button %s" % [_card_leftovers()], _card_leftovers().is_empty())
	h._assert_hud("…and its meters are drawn, not glyphs", words.contains(MeterBarArt.PATH_PREFIX + "pips"))
	await h._save("land_panel_card_herd")
	h._hud.close_detail_card()
	h._hud.update_band_alerts([])
	await _show(BaseFx.food_tile_fixture())
	h._hud.set_detail_card_open(true)
	await h._settle()
	h._assert_hud("bare land's card draws no old mark %s" % [_card_leftovers()], _card_leftovers().is_empty())
	await h._save("land_panel_card_land")
	h._hud.close_detail_card()
	h._hud.set_band_city_panel(null)
	band_panel.queue_free()
	await h._settle()
	var warn := "[color=#%s]x[/color]" % HudStyle.WARN_HEX
	var healthy := "[color=#%s]x[/color]" % HudStyle.HEALTHY_HEX
	var quiet := "[color=#%s]x[/color]" % LookStyle.QUIET.to_html(false)
	h._assert_hud("the old warn and healthy inks are the quiet one",
		DetailCardLook.recolor(warn) == quiet and DetailCardLook.recolor(healthy) == quiet
		and DetailCardLook.color(HudStyle.WARN) == LookStyle.QUIET
		and DetailCardLook.color(HudStyle.HEALTHY) == LookStyle.QUIET)

## The panel's words and numbers.
func _words_and_numbers() -> void:
	await _verb_band()
	h._assert_hud("a band's verbs are the card's words %s" % [_words("verbs", "word")],
		_words("verbs", "word") == ["Move", "Scout", "Trade", "Split"])
	var worked := LandPanelModel.job_column({"id": "a", "name": "a", "crew": 11, "amount": "30",
		"amount_side": HudLandPanelVocab.HERE, "brings": "+6.8 food"})
	var one := LandPanelModel.job_column({"id": "b", "name": "b", "crew": 1, "amount": "30"})
	var idle := LandPanelModel.job_column({"id": "c", "name": "c", "crew": 0, "amount": "30",
		"amount_side": HudLandPanelVocab.HERE})
	var losing := LandPanelModel.job_column({"id": "d", "name": "d", "crew": 11, "amount": "30",
		"brings": "+6.8 food", "lost": LOST_TURNS})
	h._assert_hud("a worked job leads with hands and what it brings (%s)" % _line_of(worked),
		_line_of(worked) == "11 hands, +6.8 food")
	h._assert_hud("one is a hand (%s %s)" % [one["figure"], one["side"]], one["side"] == HudLandPanelVocab.HAND)
	h._assert_hud("a job nobody works leads with what is there (%s %s)" % [idle["figure"], idle["side"]],
		idle["figure"] == "30" and idle["side"] == HudLandPanelVocab.HERE)
	h._assert_hud("a loss takes the words' place, and they move to the hover (%s)" % _line_of(losing),
		_line_of(losing) == "11 hands, " + LandPanelModel.lost_words(LOST_TURNS)
		and losing["tail_tone"] == LookStyle.Tone.DANGER and losing["side_tone"] == LookStyle.Tone.INK
		and String(losing["tooltip"]).contains("+6.8 food"))
	_warned_lines()
	await _drawn_line()
	await _note_line()
	_warn_words()
	h._assert_hud("a rate has one decimal, a tiny one still shows",
		LandPanelModel.rate(2.24) == "+2.2" and LandPanelModel.rate(0.03) != "+0.0")
	var tile := BaseFx.food_tile_fixture()
	tile["temperature"] = LETHAL_TEMPERATURE
	tile["tags_text"] = "Polar, Wetland"
	await _show(tile)
	var words: Array = []
	for text: String in _facts_quiet():
		words.append_array(text.to_lower().split(HudLandPanelVocab.CLIMATE_JOIN))
	var twice: Array = words.filter(func(word: String) -> bool: return words.count(word) > 1)
	h._assert_hud("no quiet word is said twice %s" % [words], words.has("wetland") and twice.is_empty())
	# Another people's band at war with us: a subject with several quiet words of its own.
	var listed := _working_band()
	listed["faction"] = OTHER_PEOPLE
	var listed_tile := BaseFx.food_tile_fixture()
	listed_tile["units"] = [listed]
	h._hud._band_labor.set_warn_off({"hostilities": [{"other_faction": OTHER_PEOPLE}]})
	h._hud.update_band_alerts([])
	await _show(listed_tile)
	var shown: Array = []
	for node: Node in _panel()._heading_row.get_children():
		shown.append((node as Button).text)
	h._assert_hud("the quiet words are one comma-joined list %s" % [shown],
		shown.filter(func(text: String) -> bool: return text.ends_with(",")).size() >= 1
		and not String(shown.back()).ends_with(","))
	h._hud._band_labor.reset_diplomacy()
	var peak := BaseFx.food_tile_fixture()
	peak["terrain_label"] = OTHER_TERRAIN
	peak["site_name"] = "Great Peak"
	peak["site_category"] = HudLandPanelVocab.LANDMARK
	await _show(peak)
	var quiet_words := _facts_quiet()
	var panel_words := _words("quiet", "text")
	h._assert_hud("…and the ground's other words are not on the panel %s" % [panel_words],
		not panel_words.has(OTHER_TERRAIN.to_lower()))
	h._assert_hud("a landmark heads its hex, the terrain first among the quiet words (%s %s)"
			% [_model().get("heading"), quiet_words],
		String(_model().get("heading", "")) == "Great Peak" and not quiet_words.is_empty()
		and quiet_words[0] == OTHER_TERRAIN.to_lower() and not quiet_words.has("Great Peak"))
	var foreign := _working_band()
	foreign["faction"] = OTHER_PEOPLE
	var there := BaseFx.food_tile_fixture()
	there["units"] = [foreign]
	h._hud._band_labor.set_warn_off({"hostilities": [{"other_faction": OTHER_PEOPLE}]})
	h._hud.update_band_alerts([])
	await _show(there)
	var first: Dictionary = (_model().get("quiet", [{}]) as Array)[0]
	h._assert_hud("a people at war with us says so first, in danger ink (%s)" % first.get("text"),
		first.get("text") == HudLandPanelVocab.AT_WAR and first.get("tone") == LookStyle.Tone.DANGER)
	h._hud._band_labor.reset_diplomacy()
	var hunted := HerdFx.herd_fixture()
	hunted["predator_eaten_by"] = "wolf"
	hunted["ecology_phase"] = HudLandPanelVocab.PHASE_THRIVING
	await _show_herd(hunted, [])
	var said := _words("quiet", "text")
	h._assert_hud("a hunted herd says who eats it and not that it thrives %s" % [said],
		said.has("wolves are eating them") and not said.has(HudLandPanelVocab.PHASE_THRIVING)
		and _column("predator").is_empty())
	_tight_heading()
	await _show_herd(HerdFx.herd_fixture(), [_hunting_band()])
	await _show_herd(HerdFx.wild_herd_fixture(), [_working_band()])
	h._hud.set_detail_card_open(true)
	await h._settle()
	h._assert_hud("where the panel offers the hunt the card does not say `hunt only` (%s)" % [
			_part(JobParts.GO).get("word")],
		String(_part(JobParts.GO).get("word", "")) == HudJobVocab.START
			and not String(h._hud.occupant_detail.text).contains("hunt only"))
	_assert_rows_pulled("a herd's card")
	h._hud.close_detail_card()
	await h._settle()
	await _show_herd(HerdFx.herd_fixture(), [_hunting_band()])
	h._assert_hud("a worked herd says what it gives a turn (%s %s)" % [_part(JobParts.YIELD).get("figure"),
			_part(JobParts.YIELD).get("side")],
		String(_part(JobParts.YIELD).get("figure", "")).begins_with("+")
			and String(_part(JobParts.YIELD).get("side", "")).ends_with(HudJobVocab.A_TURN))
	var pen := HerdFx.unfoddered_pen_herd_fixture()
	pen["pen_fed_fraction"] = 1.0
	pen["pen_pasture_fraction"] = 0.0
	pen["fodder_draw"] = 0.0
	await _show_herd(pen, [])
	h._assert_hud("a full pen with no source yet says nothing of its feed (%s)" % _column("pen").get("note"),
		not _column("pen").is_empty() and String(_column("pen").get("note", "")) == "")
	# Both stores taught and a band to build them: a hex with neither offers both.
	var stores = STORES_CHAPTER.new()
	var rungs: Array = h._hud._topbar.ladder_rungs()
	h._hud.update_ladder_rungs(stores._catalog())
	h._hud.update_intensification([{"faction": 0, "knowledges": {STORES_CHAPTER.STORAGE: 1.0}}])
	var idle_band := _working_band()
	idle_band["labor_assignments"] = []
	h._hud.update_band_alerts([idle_band])
	await _show(BaseFx.food_tile_fixture())
	var empty_stores: Array = _columns().filter(func(column: Dictionary) -> bool:
		return String(column["id"]).begins_with("store:") and String(column["figure"]) == "0")
	var build := _column("build")
	var links: Array = build.get("links", [])
	var words_of := links.map(func(link: Dictionary) -> String: return String(link["text"]))
	h._assert_hud("stores not built are two lines under `Build`, not `0` columns (%s %s)"
			% [empty_stores.size(), words_of],
		empty_stores.is_empty() and words_of.size() == 2
		and words_of.has("a storage pit") and words_of.has("a storehouse"))
	var one_build := _thing(HudLandPanelVocab.BUILD_ID)
	if one_build != null:
		one_build.pressed.emit()
	await h._settle()
	var buildings: BuildingsView = h._hud._jobs.buildings.view
	var cells: Array = buildings.find_children("*", "Button", true, false).filter(
		func(button: Button) -> bool: return button.has_meta(BuildingsView.CELL_META))
	var named: Array = buildings.model().get("cells", []).map(
		func(cell: Dictionary) -> String: return String(cell["name"]))
	h._assert_hud("…which is one thing, `Build`, opening onto each of them %s" % [named],
		one_build != null and buildings.visible and cells.size() == words_of.size() + 1
		and named == ["Storage pit", "Storehouse", "Tended patch"])
	var drawn: Button = cells[words_of.size() - 1] if cells.size() >= words_of.size() else null
	var branch := String(drawn.get_meta(BuildingsView.CELL_META)) if drawn != null else ""
	if drawn != null:
		drawn.pressed.emit()
	await h._settle()
	h._assert_hud("pressing a `Build` choice opens its job (%s / %s)" % [branch, h._hud._jobs.subject_key()],
		branch != "" and h._hud._jobs.subject_key().begins_with("tile:")
		and h._hud._jobs.subject_key().ends_with(branch))
	h._hud._jobs.close()
	await h._settle()
	h._hud.update_ladder_rungs(rungs)
	h._assert_hud("no limit, not no max", HudLandPanelVocab.NO_MAX == "no limit")
	await _event_words()

func _event_words() -> void:
	var dock: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(dock)
	await h._settle()
	dock.ingest_events([
		{"tick": 45, "kind": "hunt_danger", "faction": 0, "label": "The aurochs hunt cost the party three lives",
			"detail": "killed=3.000 wounded=1.000 species=Aurochs", "seq": 1},
		{"tick": 46, "kind": "site_discovered", "faction": 0, "label": "Verdant Basin",
			"detail": "category=settle_site at=18,31", "seq": 2}])
	dock.set_current_turn(46)
	var site := dock._events.back() as Dictionary
	var born := dock._events.front() as Dictionary
	h._assert_hud("a site found reads as a place to settle (%s)" % dock._row_label(site),
		dock._row_label(site) == "Good place to settle: Verdant Basin")
	h._assert_hud("this turn's events carry no turn, older ones say theirs (%s, %s)"
			% [dock._turn_stamp(46), dock._turn_stamp(45)],
		dock._turn_stamp(46) == "" and dock._turn_stamp(45) == "turn 45")
	var bar_row := dock._make_event_row(born, ScreenLayout.CARD_TEXT_WIDTH, true)
	var log_row := dock._make_event_row(born, ScreenLayout.CARD_TEXT_WIDTH)
	h._assert_hud("a sentence keeps its tail for the hover and the log",
		bar_row.find_child("EventDetail", true, false) == null
		and log_row.find_child("EventDetail", true, false) != null and bar_row.tooltip_text.contains("Aurochs"))
	bar_row.free()
	log_row.free()
	dock.queue_free()
	await h._settle()

## The small screen's small map is behind the word `Map` while the panel is open.
func _map_word() -> void:
	h._canvas_size = SMALL_CANVAS
	await h._settle()
	await _verb_band()
	await h._settle()
	var layout: ScreenLayoutController = h._hud.screen_layout()
	var link: Button = layout._map_link
	var nav: Control = h._hud.nav_backing
	h._assert_hud("small with the panel open: the map is put away behind `%s`" % link.text,
		link.visible and not nav.is_visible_in_tree()
		and link.get_global_rect().end.y <= h._hud.turn_orb.get_global_rect().position.y + PIXEL)
	link.pressed.emit()
	await h._settle()
	await h._settle()
	h._assert_hud("pressing it shows the small map (%s above %s)" % [link.get_global_rect(), nav.get_global_rect()],
		nav.is_visible_in_tree() and link.visible
		and not link.get_global_rect().grow(-PIXEL).intersects(nav.get_global_rect().grow(-PIXEL)))
	await h._save("land_panel_small_map")
	link.pressed.emit()
	await h._settle()
	h._assert_hud("pressing it again puts it away", not nav.is_visible_in_tree())
	link.pressed.emit()
	await h._settle()
	await _show(BaseFx.food_tile_fixture())
	await h._settle()
	h._assert_hud("another pick puts it away", not nav.is_visible_in_tree() and link.visible)
	h._canvas_size = FULL_CANVAS
	await h._settle()
	await h._settle()
	h._assert_hud("a wide screen has no such word", not link.visible and nav.is_visible_in_tree())

## A bottom dock on the lowest canvas: the card takes the room, and the `Split` form stands on screen in it.
## And the map is asked to move a hidden hex when the card opens.
func _short_room() -> void:
	var layout: ScreenLayoutController = h._hud.screen_layout()
	var opened := [0]
	var count := func() -> void: opened[0] += 1
	layout.card_opened.connect(count)
	h._canvas_size = SHORT_CANVAS
	await h._settle()
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	h._hud.set_band_city_panel(panel)
	panel.set_dock(SIDE_BOTTOM)
	h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", SIDE_BOTTOM, panel.current_reservation_size(), false)
	await _verb_band()
	await h._settle()
	var word := String(HudComposeVocab.verb_for_id(HudComposeVocab.VERB_SPLIT)[HudComposeVocab.VERB_KEY_TOOLTIP])
	for child in _panel()._verb_row.get_children():
		if (child as Button).text == word:
			(child as Button).pressed.emit()
	for _i in range(FORM_SETTLES):
		await h._settle()
	await h._save("land_panel_split_short")
	var forms: BandFormController = h._hud._jobs.forms
	var send := forms.view.find_child("Go", true, false) as Button
	var window: Rect2 = h.get_viewport().get_visible_rect()
	h._assert_hud("a short room gives the Split form the big view, the card shut",
		forms.is_open() and forms.view.visible and not h._hud.tile_panel.visible)
	h._assert_hud("…with the Split form's button on screen, unscrolled by the player (%s)"
			% (send.get_global_rect() if send != null else Rect2()),
		send != null and send.text == HudFormVocab.GO_SPLIT and window.encloses(send.get_global_rect()))
	h._hud.close_verb_form()
	await h._settle()
	# The scroll claims below want a card longer than the room: read in full.
	h._hud.set_detail_card_open(true)
	for _i in range(FORM_SETTLES):
		await h._settle()
	h._assert_hud("an opened card asks the map to show the hex it may hide (%d)" % opened[0], opened[0] == 1)
	var close: Button = h._hud.tile_panel.find_child("CardClose", true, false)
	var title: Label = h._hud.tile_panel.find_child("CardTitle", true, false)
	var drawer: ScrollContainer = h._hud.subject_scroll
	# More under the heading than the room holds, whatever the card's own rows come to.
	var filler := Control.new()
	filler.custom_minimum_size.y = SCROLL_FILLER_HEIGHT
	h._hud.subject_body.add_child(filler)
	h._hud._drawer.fit_subject_drawer(true)
	for _i in range(FORM_SETTLES):
		await h._settle()
	drawer.scroll_vertical = int(drawer.get_v_scroll_bar().max_value)
	await h._settle()
	var card := _card_drawn_rect()
	h._assert_hud("the name line and its `✕` stay while what is under them scrolls (%s, %s, scrolled %d)"
			% [title.get_global_rect(), close.get_global_rect(), drawer.scroll_vertical],
		drawer.scroll_vertical > 0 and card.encloses(close.get_global_rect())
			and card.encloses(title.get_global_rect())
			and close.get_global_rect().end.y <= drawer.get_global_rect().position.y)
	var bar := drawer.get_v_scroll_bar()
	var dock_bar: VScrollBar = h._hud.left_dock_scroll.get_v_scroll_bar()
	h._assert_hud("the one scrollbar stands inside the card, on its words' edge (%s in %s, the dock's %s)"
			% [bar.get_global_rect(), card, dock_bar.visible],
		bar.visible and not dock_bar.visible
			and bar.get_global_rect().end.x <= card.end.x - ScreenLayout.CARD_FADE + PIXEL)
	filler.queue_free()
	var closed := [0]
	var shut := func() -> void: closed[0] += 1
	layout.card_closed.connect(shut)
	h._hud.close_detail_card()
	await h._settle()
	h._assert_hud("closing the card brings the panel back", _panel().visible)
	h._assert_hud("…and asks the map to centre the hex again (%d)" % closed[0], closed[0] == 1)
	layout.card_closed.disconnect(shut)
	h._hud._compose.clear_verb()
	layout.card_opened.disconnect(count)
	h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", SIDE_BOTTOM, 0.0, false)
	h._hud.set_band_city_panel(null)
	panel.queue_free()
	h._canvas_size = FULL_CANVAS
	await h._settle()
	await h._settle()

## Which picture a band, a pen and a ground wear.
func _paintings_by_kind() -> void:
	var file := func(painting: Dictionary) -> String:
		return String(painting.get(HudPaintingVocab.PATH, "")).get_file().get_basename()
	var bands: Array = ["camp", "village", "town", "city", ""].map(func(stage: String) -> String:
		return file.call(HudPaintingVocab.for_band(stage)))
	h._assert_hud("a band wears its stage's picture, an unknown one the camp's %s" % [bands],
		bands == ["camp", "village", "city", "city", "camp"])
	h._assert_hud("tundra and periglacial steppe each wear their own",
		file.call(HudPaintingVocab.for_land(TUNDRA_ID)) == "tundra"
		and file.call(HudPaintingVocab.for_land(PERIGLACIAL_ID)) == "periglacial_steppe")
	h._assert_hud("sheep and goats are penned in their own picture, deer in the wild one",
		file.call(HudPaintingVocab.for_herd("Wild Sheep", true)) == "sheep_pen"
		and file.call(HudPaintingVocab.for_herd("Crag Goats", true)) == "sheep_pen"
		and file.call(HudPaintingVocab.for_herd("Red Deer", true)) == "deer")
	_every_subject_painted(file)
	var snow := HudPaintingVocab.for_land(SNOWFIELD_ID)
	h._assert_hud("snow is drawn darker (%s)" % snow.get(HudPaintingVocab.SHADE),
		float(snow.get(HudPaintingVocab.SHADE, 1.0)) < 1.0)

## Every ground of the terrain config and every species of the sim's fauna has a picture that is there.
func _every_subject_painted(file: Callable) -> void:
	var terrains: Array = (JSON.parse_string(FileAccess.get_file_as_string(TERRAIN_CONFIG)) as Dictionary)["terrains"]
	var wrong: Array = []
	for terrain: Dictionary in terrains:
		var painting := HudPaintingVocab.for_land(int(terrain["id"]))
		var own := String(terrain["name"])
		# Some grounds keep the shorter file name their picture was first given.
		var expected := String(FILE_OF_TERRAIN.get(own, own))
		if painting.is_empty() or file.call(painting) != expected:
			wrong.append(own)
	h._assert_hud("every terrain id has its own picture, and the file is there (%d; wrong %s)"
			% [terrains.size(), wrong], not terrains.is_empty() and wrong.is_empty())
	var fauna: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(
		ProjectSettings.globalize_path("res://").path_join(FAUNA_CONFIG)))
	var unpainted: Array = []
	for species: Dictionary in (fauna["species"] as Dictionary).values():
		var label := String(species["display_name"])
		var own := FoodIcons.species_key_for(label).replace(" ", "_")
		if own == "" or file.call(HudPaintingVocab.for_herd(label, false)) != own \
				or HudPaintingVocab.for_herd(label, true).is_empty():
			unpainted.append(label)
	h._assert_hud("every species of the fauna has its picture, wild and penned %s" % [unpainted],
		not (fauna["species"] as Dictionary).is_empty() and unpainted.is_empty())

# ---- what a snapshot does --------------------------------------------------------------------------------

func _stale_under_a_stage() -> void:
	await _show(BaseFx.food_tile_fixture())
	h._hud.open_knowledge_panel()
	await h._settle()
	var tile := BaseFx.food_tile_fixture()
	tile["terrain_label"] = OTHER_TERRAIN
	await _show(tile)
	h._hud.close_knowledge_panel()
	await h._settle()
	h._assert_hud("a panel back from under a stage screen shows the hex as it is now (%s)" % _model().get("heading"),
		_panel().visible and _heading_texts().has(LandPanelModel.sentence_case(OTHER_TERRAIN)))

func _one_pass_a_snapshot() -> void:
	var band := _working_band()
	h._hud.update_band_alerts([band])
	await _show(BaseFx.food_tile_fixture())
	var read := _controller().refresh_count
	var placed := _controller().place_count
	h._hud.update_band_alerts([band])
	h._hud.update_forage_patches([])
	h._hud.update_sighted_armies([])
	h._hud.reapply_selection("tile", BaseFx.food_tile_fixture())
	await h._settle()
	h._assert_hud("one snapshot reads the panel's facts once and lays it out once (%d, %d)"
			% [_controller().refresh_count - read, _controller().place_count - placed],
		_controller().refresh_count - read == 1 and _controller().place_count - placed == 1)

# ---- every dock side ---------------------------------------------------------------------------------------

func _nothing_overlaps() -> void:
	var layout: ScreenLayoutController = h._hud.screen_layout()
	var dock: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(dock)
	var push_height := func(height: float, glass: bool) -> void: h._hud.set_events_extent(height, glass)
	var push_layout := func() -> void: h.MAIN_SCRIPT.forward_screen_layout(layout, null, dock)
	dock.height_changed.connect(push_height)
	h._hud.screen_layout_changed.connect(push_layout)
	await h.get_tree().process_frame
	dock.ingest_events(WorldFx.event_dock_fixture())
	push_height.call(dock.drawn_height(), true)
	push_layout.call()
	await h._settle()
	var event_row := dock._rows.get_child(0) as Control
	var on_events: Array = await _any_reaches_map(event_row.get_global_rect().get_center())
	h._assert_hud("an event's words take click, wheel and right press (%s)" % [on_events], on_events.is_empty())
	for canvas: Vector2i in LAYOUT_CANVASES:
		h._canvas_size = canvas
		await h._settle()
		for edge: int in DOCKS:
			var panel: BandCityPanel = null
			if edge >= 0:
				panel = h.BAND_CITY_PANEL_SCENE.instantiate()
				h.add_child(panel)
				await h.get_tree().process_frame
				panel.set_dock(edge)
				h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, panel.current_reservation_size(),
					edge == SIDE_TOP)
			await _show(BaseFx.food_tile_fixture())
			await h._settle()
			_assert_orb_clear("%dx%d dock %d" % [canvas.x, canvas.y, edge])
			h._hud.set_detail_card_open(true)
			await h._settle()
			await h._settle()
			_assert_apart("%dx%d dock %d" % [canvas.x, canvas.y, edge], dock, panel)
			h._hud.close_detail_card()
			await h._settle()
			if panel != null:
				h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, 0.0, false)
				panel.queue_free()
				await h.get_tree().process_frame
				await h._settle()
		if canvas != LAYOUT_CANVASES.back():
			await _moved_under_the_card(canvas, dock)
	h._hud.screen_layout_changed.disconnect(push_layout)
	dock.queue_free()
	h._hud.set_events_extent(0.0, false)
	h._canvas_size = FULL_CANVAS
	await h._settle()

## The dock changes edge, folds and unfolds while the card stands open; nothing is left on anything else.
func _moved_under_the_card(canvas: Vector2i, dock: EventDockPanel) -> void:
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	var was_collapsed := panel.is_collapsed()
	var edge := SIDE_LEFT
	panel.set_dock(edge)
	h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, panel.current_reservation_size(), false)
	await _show(BaseFx.food_tile_fixture())
	h._hud.set_detail_card_open(true)
	await h._settle()
	for step: Array in [["dock", SIDE_BOTTOM], ["fold", true], ["fold", false], ["dock", SIDE_TOP],
			["fold", true], ["dock", SIDE_RIGHT], ["fold", false]]:
		h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, 0.0, false)
		if String(step[0]) == "dock":
			edge = step[1]
			panel.set_dock(edge)
		else:
			panel.set_collapsed(step[1])
		await h.get_tree().process_frame
		h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, panel.current_reservation_size(),
			edge == SIDE_TOP)
		await h._settle()
		await h._settle()
		_assert_apart("%dx%d card open, %s %s" % [canvas.x, canvas.y, step[0], step[1]], dock, panel)
	panel.set_collapsed(was_collapsed)
	h._hud.close_detail_card()
	h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, 0.0, false)
	panel.queue_free()
	await h.get_tree().process_frame
	await h._settle()

## One thing after the hands: danger, else the warning word, else building, else what it brings.
func _warned_lines() -> void:
	var slip := HudSelectionVocab.WARN_WORD_SLIPPING
	var warned := LandPanelModel.job_column({"id": "a", "name": "a", "crew": 11, "brings": "+6.8 food",
		"warn": slip})
	h._assert_hud("a warning word takes what it brings, in plain ink (%s)" % _line_of(warned),
		_line_of(warned) == "11 hands, " + slip and warned["tail_tone"] == LookStyle.Tone.INK
		and String(warned["tooltip"]).contains("+6.8 food") and warned["rank"] == HudLandPanelVocab.RANK_WARNING)
	var short := LandPanelModel.job_column({"id": "a", "name": "a", "crew": 4, "kit_short": "1 axe", "warn": slip})
	h._assert_hud("a shortage is said before a warning word (%s)" % _line_of(short),
		_line_of(short) == "4 hands, 1 axe short" and String(short["tooltip"]).contains(slip))
	h._assert_hud("a short kit is said in main ink, not red", short["tail_tone"] == LookStyle.Tone.INK)
	var farm := LandPanelModel.job_column({"id": "a", "name": "a", "crew": 2, "lost": LOST_TURNS, "thing": "farm"})
	h._assert_hud("what is lost is named, so it is not the hands (%s)" % _line_of(farm),
		_line_of(farm) == "2 hands, farm " + LandPanelModel.lost_words(LOST_TURNS))
	h._assert_hud("a link's underline is never under a screen pixel",
		LookStyle.underline_thickness(SHRUNK_SCALE) * SHRUNK_SCALE >= 1.0)
	var building := LandPanelModel.job_column({"id": "a", "name": "a", "crew": 2, "brings": "+1.0 food",
		"stock": HudLandPanelVocab.BUILDING})
	h._assert_hud("a site worked and built keeps its food in the hover (%s)" % _line_of(building),
		_line_of(building) == "2 hands, " + HudLandPanelVocab.BUILDING
		and String(building["tooltip"]).contains("+1.0 food"))
	var paused := LandPanelModel.job_column({"id": "a", "name": "a", "crew": 0, "amount": "830",
		"stock": HudLandPanelVocab.BUILDING})
	h._assert_hud("a build nobody is on reads nought building (%s)" % _line_of(paused),
		_line_of(paused) == "0 " + HudLandPanelVocab.BUILDING)
	var store := LandPanelModel.job_column({"id": "a", "name": "a", "crew": 0, "amount": "40",
		"amount_side": "of 200 food", "warn": HudSelectionVocab.WARN_WORD_OUT_OF_REACH, "keeps_amount": true})
	h._assert_hud("a store nobody is on keeps what it holds (%s)" % _line_of(store),
		_line_of(store) == "40 of 200 food, " + HudSelectionVocab.WARN_WORD_OUT_OF_REACH)

## A column led by its pips keeps the note on the line every other note stands on.
func _note_line() -> void:
	var lines: Array = []
	var made: Array = []
	for data: Dictionary in [{"figure": "3", "bar": LandPanelModel.bar(1.0, 2.0), "note": "a"},
			{"pips": {"filled": 3, "count": 5}, "note": "a"}]:
		var column := LandPanel.Column.new()
		h.add_child(column)
		column.show_column(LandPanelModel.column("x", "x", data), HudLandPanelVocab.MAX_COLUMN_PITCH)
		made.append(column)
	await h._settle()
	await h._settle()
	for column: LandPanel.Column in made:
		lines.append(column._note.global_position.y - column.global_position.y)
		column.queue_free()
	h._assert_hud("a note under pips stands on the common note line (%s)" % [lines],
		absf(float(lines[0]) - float(lines[1])) <= PIXEL)

## The hands stand drawn beside their warning, not only in the model.
func _drawn_line() -> void:
	var column := LandPanel.Column.new()
	h.add_child(column)
	column.show_column(LandPanelModel.job_column({"id": "a", "name": "a", "crew": PARTY_PEOPLE,
		"warn": HudSelectionVocab.WARN_WORD_SLIPPING}), HudLandPanelVocab.MAX_COLUMN_PITCH)
	await h._settle()
	var side: Label = column._side
	h._assert_hud("the hands are drawn before the warning word (%s %.0f wide, then %s)"
			% [side.text, side.size.x, column._tail.text],
		side.text == HudLandPanelVocab.HANDS + "," and column._tail.visible
			and side.size.x >= side.get_theme_font("font").get_string_size(side.text, HORIZONTAL_ALIGNMENT_LEFT, -1,
				side.get_theme_font_size("font_size")).x - 1.0)
	column.queue_free()
	var budget := ScreenLayout.TEXT_HEIGHT - (HudLandPanelVocab.COLUMN_TOP - HudLandPanelVocab.CONTENT_TEXT_TOP)
	for row: String in ["note", "stepper"]:
		var two := LandPanelModel.job_column({"id": "a", "name": "a", "crew": PARTY_PEOPLE,
			"lost": LOST_TURNS})
		if row == "note":
			two["note"] = HudLandPanelVocab.HANDS
		else:
			two["stepper"] = {"value": PARTY_PEOPLE, "can_lower": true, "can_raise": true}
		var tall := LandPanel.Column.new()
		h.add_child(tall)
		tall.show_column(two, NARROW_COLUMN)
		await h._settle()
		h._assert_hud("a warning on its own line keeps the column with a %s above the panel's foot (%.0f of %.0f)"
				% [row, tall.get_combined_minimum_size().y, budget],
			tall._tail_under.visible and tall.get_combined_minimum_size().y <= budget)
		h._assert_hud("…and the hands above it have no comma (%s)" % tall._side.text,
			not tall._side.text.ends_with(","))
		tall.queue_free()

## A column's figure line as a player reads it.
func _line_of(column: Dictionary) -> String:
	var tail := String(column.get("tail", ""))
	return "%s %s%s" % [column.get("figure", ""), column.get("side", ""), "" if tail == "" else ", " + tail]

## With the card shut, the orb and the small map are on none of the heading's words, verbs or close mark.
func _assert_orb_clear(what: String) -> void:
	var corner: Rect2 = h._hud.screen_layout().rect(ScreenLayout.CORNER).grow(-PIXEL)
	var under: Array = []
	for node: Node in [_panel()._close] + _panel()._verb_row.get_children() + _panel()._heading_row.get_children():
		if (node as Control).get_global_rect().intersects(corner):
			under.append((node as Button).text)
	h._assert_hud("%s: the orb is on none of the heading's words, verbs or close mark %s" % [what, under],
		under.is_empty())

## The events, the panel's words, the detail card, the small map, the orb and the build stamp
## stand clear of each other and of a docked panel.
func _assert_apart(what: String, dock: EventDockPanel, band_panel: BandCityPanel) -> void:
	var layout: ScreenLayoutController = h._hud.screen_layout()
	var events_shown := dock._root.visible
	var rects := {"events": dock._root.get_global_rect() if events_shown else Rect2(), "panel": layout.panel_solid_rect(),
		"card": _card_drawn_rect(), "orb": h._hud.turn_orb.get_global_rect()}
	if h._hud.nav_backing.is_visible_in_tree():
		rects["small map"] = h._hud.nav_backing.get_global_rect()
	if h._hud._build_label.visible:
		rects["build stamp"] = h._hud._build_label.get_global_rect()
	if band_panel != null:
		rects["docked panel"] = band_panel._root.get_global_rect()
	var crossed: Array = []
	var names: Array = rects.keys()
	for i in names.size():
		for j in range(i + 1, names.size()):
			var a: Rect2 = rects[names[i]]
			var b: Rect2 = rects[names[j]]
			if a.has_area() and b.has_area() and a.grow(-PIXEL).intersects(b.grow(-PIXEL)):
				crossed.append("%s on %s" % [names[i], names[j]])
	h._assert_hud("%s: nothing stands on anything else %s" % [what, crossed], crossed.is_empty())
	var reading := _card_drawn_rect()
	# Its readable height: the layout's, less the fade at its foot (none where it takes the whole room) and
	# the gap the dock column keeps over it.
	var lost := float(h._hud._left_dock_margin_top) + (0.0 if layout.card_fills() else ScreenLayout.CARD_FADE)
	var room := layout.rect(ScreenLayout.ROOM)
	h._assert_hud("%s: the open card is there to be read (%.0f tall)" % [what, reading.size.y],
		reading.has_area() and reading.size.y >= minf(h._hud.tile_panel.size.y,
			minf(ScreenLayout.CARD_MIN_HEIGHT, room.size.y) - lost) - PIXEL)
	h._assert_hud("%s: the panel is drawn unless the card takes the whole room" % what,
		_panel().visible == layout.panel_drawn())
	var orb: Rect2 = rects["orb"]
	h._assert_hud("%s: the orb's glass counts as hiding the map" % what,
		layout.covered_rects().any(func(cover: Rect2) -> bool: return cover.encloses(orb)))
	if layout.panel_drawn():
		_assert_glass(what)
		_assert_left_edge(what, dock)
	var clear := layout.rect(ScreenLayout.CLEAR)
	var events := Rect2()
	if events_shown:
		events = dock._root.get_global_rect()
		events.size.y += GlassLayer.EVENTS_FOOT
	var hidden: Array = []
	for named: Array in [["events and their fade", events], ["card", _card_drawn_rect()]]:
		if clear.size.y > ScreenLayout.CLEAR_MIN.y and clear.size.x > ScreenLayout.CLEAR_MIN.x \
				and clear.grow(-PIXEL).intersects(named[1]):
			hidden.append(named[0])
	h._assert_hud("%s: a hex is centred clear of the events and the open card %s" % [what, hidden],
		hidden.is_empty())
	var panel_box := layout.rect(ScreenLayout.PANEL)
	var card := _card_drawn_rect()
	h._assert_hud("%s: the card never lies over the painting (%.0f, %.0f)" % [what, card.end.y, panel_box.position.y],
		not _panel()._art.is_visible_in_tree() or card.end.y <= panel_box.position.y + PIXEL)
## The panel's glass is solid under all of its words, and to the edge a docked panel stands against.
func _assert_glass(what: String) -> void:
	var layout: ScreenLayoutController = h._hud.screen_layout()
	var pane: ColorRect = layout.glass()._panes[HudLandPanelVocab.PANE]
	var material := pane.material as ShaderMaterial
	var stops: Vector4 = material.get_shader_parameter("x_stops")
	var alphas: Vector4 = material.get_shader_parameter("x_alphas")
	var text := layout.rect(ScreenLayout.PANEL_TEXT)
	var lead := (text.position.x - pane.position.x) / pane.size.x
	var tail := (text.end.x - pane.position.x) / pane.size.x
	var room := layout.rect(ScreenLayout.ROOM)
	var solid := stops.y <= lead + SLIVER and stops.z >= tail - SLIVER and alphas.y == 1.0 and alphas.z == 1.0
	if room.position.x > 0.0:
		solid = solid and alphas.x == 1.0
	if room.end.x < h.get_viewport().get_visible_rect().size.x and pane.position.x + pane.size.x >= room.end.x - PIXEL:
		solid = solid and alphas.w == 1.0
	h._assert_hud("%s: the glass is solid from the words' left edge to their right (%s %s, %.2f to %.2f)"
		% [what, stops, alphas, lead, tail], solid)

## The events', the card's and the panel's words start at one left edge.
func _assert_left_edge(what: String, dock: EventDockPanel) -> void:
	var lefts := {"panel": (_panel()._heading_row.get_child(0) as Control).get_global_rect().position.x,
		"events": (dock._rows.get_child(0) as Control).get_global_rect().position.x,
		"card": (h._hud.tile_panel.find_child("CardTitle", true, false) as Control).get_global_rect().position.x}
	if not dock._root.visible:
		lefts["events"] = lefts["panel"]
	var apart: bool = absf(lefts["events"] - lefts["panel"]) > PIXEL or absf(lefts["card"] - lefts["panel"]) > PIXEL
	h._assert_hud("%s: the events, the card and the panel start at one left edge %s" % [what, lefts], not apart)

func _baseline(label: Control) -> float:
	var font := label.get_theme_font("font")
	var size_px := label.get_theme_font_size("font_size")
	if label is Button:
		return label.global_position.y + (label.size.y - font.get_height(size_px)) * 0.5 + font.get_ascent(size_px)
	return label.global_position.y + font.get_ascent(size_px)

## Baselines, rows and inks of the panel's words.
func _type_and_rows() -> void:
	await _verb_band()
	var heading: Control = _panel()._heading_row
	var words: Array = []
	for node: Node in heading.get_children():
		words.append(_baseline(node))
	for node: Node in _panel()._verb_row.get_children():
		words.append(_baseline(node))
	var spread: float = words.max() - words.min()
	h._assert_hud("the names, the quiet words and the verbs stand on one baseline (%s)" % [words], spread <= PIXEL)
	# A figure and its words are a column's grammar: one is drawn as it stands.
	_panel().show_model(LandPanelModel.build({"columns": [LandPanelModel.column("provisions", "Provisions",
		{"figure": "24", "side": "4 turns"})]}, HudLandPanelVocab.MAX_COLUMNS))
	await h._settle()
	var provisions := _panel().column_control("provisions")
	var gap: float = provisions._side.global_position.x - provisions._figure.get_global_rect().end.x
	h._assert_hud("a figure and its words share a baseline, 6 px apart (%.0f, %.0f, gap %.0f)"
			% [_baseline(provisions._figure), _baseline(provisions._side), gap],
		absf(_baseline(provisions._figure) - _baseline(provisions._side)) <= PIXEL
		and absf(gap - FIGURE_GAP) <= PIXEL)
	h._assert_hud("a column's name is quiet, so its figure leads",
		provisions._name.get_theme_color("font_disabled_color") == LookStyle.QUIET
		and provisions._name.get_theme_color("font_color") == LookStyle.QUIET)
	await _verb_band()
	var others: Array = []
	var ground: Array = []
	for node: Node in heading.get_children():
		var button := node as Button
		var action: Dictionary = button.get_meta(LandPanel.ACTION_META, {})
		var is_ground := String(action.get("kind", "")) == LandPanel.NAME_KIND_LAND
		if is_ground:
			ground.append(button.get_theme_font_size("font_size"))
		if is_ground or button.get_theme_font_size("font_size") == LookStyle.HEADING_SIZE:
			others.append(button.get_theme_color("font_color"))
	h._assert_hud("the ground under what is picked is named in the quiet size %s" % [ground],
		ground == [LookStyle.SIDE_SIZE])
	h._assert_hud("the other names on the hex are quiet, not dim %s" % [others],
		others.has(LookStyle.QUIET) and not others.has(LookStyle.OFF))
	h._assert_hud("a bar's plenty is straw, gold kept for what is chosen",
		LookStyle.STRAW == Color("e6d3ac") and LookStyle.GOLD == Color("e9c46a"))
	var kinds: Array = []
	for entry: Array in [["worked", HudLandPanelVocab.RANK_WORKED], ["warned", HudLandPanelVocab.RANK_WARNING],
			["unbuilt", HudLandPanelVocab.RANK_BUILD], ["lost", HudLandPanelVocab.RANK_DANGER],
			["plain", HudLandPanelVocab.RANK_PLAIN], ["open", HudLandPanelVocab.RANK_BUILDABLE]]:
		kinds.append(LandPanelModel.column(entry[0], entry[0], {"rank": entry[1]}))
	var order: Array = []
	for column: Dictionary in LandPanelModel.build({"columns": kinds}, kinds.size())["columns"]:
		order.append(column["id"])
	h._assert_hud("danger, warning, worked, open, plain, unbuilt (%s)" % [order],
		order == ["lost", "warned", "worked", "open", "plain", "unbuilt"])
	h._canvas_size = SMALL_CANVAS
	await h._settle()
	await _verb_band()
	_give_groups(MANY_KINDS)
	await h._settle()
	var more: Control = _panel()._pager
	var on_group: Array = []
	var row := _panel().band_row()
	for thing in row.group_buttons() + row.stat_figures():
		if thing.get_global_rect().intersects(more.get_global_rect()):
			on_group.append(thing.item.get("id", ""))
	var text_end: float = h._hud.screen_layout().rect(ScreenLayout.PANEL_TEXT).end.x
	h._assert_hud("too many kinds of work are pages, the pager on no group and no figure (%s %s)"
			% [more.get_global_rect(), on_group], more != null and more.visible and on_group.is_empty()
		and more.get_global_rect().end.x <= text_end + PIXEL)
	(more.get_child(2) as Button).pressed.emit()
	await h._settle()
	var turned := [_page_words(), _group_ids()]
	h._hud.update_band_alerts([_working_band()])
	_give_groups(MANY_KINDS)
	await h._settle()
	h._assert_hud("a snapshot keeps the pager's page (%s then %s)" % [turned, [_page_words(), _group_ids()]],
		turned[0] != "" and _page_words() == turned[0] and _group_ids() == turned[1]
		and not turned[0].begins_with("1 "))
	var last := _page_words()
	for press in PAGE_PRESSES:
		(more.get_child(2) as Button).pressed.emit()
		await h._settle()
	var at_end := _page_words()
	(more.get_child(0) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("presses past the last page are not kept: one back turns one back (%s, %s, %s)"
		% [last, at_end, _page_words()], _page_words() != at_end)
	# The ground itself picked on the same hex is another subject.
	h._hud._selectioncard.choose_name("land", null)
	await h._settle()
	h._assert_hud("another subject on the same hex starts at the first page (%d)" % h._hud._landpanel._page,
		h._hud._landpanel._page == 0)
	var next_door := BaseFx.food_tile_fixture()
	next_door["x"] = int(next_door["x"]) + 1
	next_door["units"] = [_working_band()]
	await _show(next_door)
	h._assert_hud("a new hex starts at the first page (%s)" % _page_words(), _page_words().begins_with("1 "))
	h._canvas_size = FULL_CANVAS
	await h._settle()
	await _show_herd(HerdFx.herd_fixture(), [_hunting_band({HudOrdersVocab.ROW_CHIEF_OWNED_KEY: true})])
	var sent := _panel().job_row().part(HudJobVocab.RUN_BY_ID) as JobRow.Spin
	var sent_middle: float = -1.0 if sent == null else sent.value_label.get_global_rect().get_center().y
	await _show_herd(HerdFx.herd_fixture(), [_hunting_band()])
	var asked := _panel().job_row().part(HudJobVocab.RUN_BY_ID) as JobRow.Spin
	var asked_middle: float = -2.0 if asked == null else asked.value_label.get_global_rect().get_center().y
	h._assert_hud("a leader's `Run by` and yours stand at one height (%.0f, %.0f)" % [asked_middle, sent_middle],
		absf(asked_middle - sent_middle) <= PIXEL)
	var tile := BaseFx.food_tile_fixture()
	tile["visibility_state"] = HudConst.VISIBILITY_UNEXPLORED
	await _show(tile)
	await h._settle()
	var layout: ScreenLayoutController = h._hud.screen_layout()
	var panel := layout.rect(ScreenLayout.PANEL)
	h._assert_hud("with no columns the panel is its heading strip alone (%.0f tall)" % panel.size.y,
		panel.size.y < ScreenLayout.TEXT_HEIGHT and not _panel()._art.visible
		and layout.rect(ScreenLayout.CLEAR).end.y > panel.end.y - ScreenLayout.TEXT_HEIGHT)

## What of the card is on screen: a card taller than its room scrolls inside the dock's own scroll.
func _card_drawn_rect() -> Rect2:
	var card: Control = h._hud.tile_panel
	var node: Node = card.get_parent()
	while node != null and not node is ScrollContainer:
		node = node.get_parent()
	return card.get_global_rect() if node == null else card.get_global_rect().intersection((node as Control).get_global_rect())

func _new_world() -> void:
	await _show(BaseFx.food_tile_fixture())
	h._hud.set_detail_card_open(true)
	await h._settle()
	h._hud.reset_world_state()
	await h._settle()
	h._assert_hud("a new world lets go of the hex and closes the panel and the card",
		h._hud._selection.tile_info().is_empty() and not _panel().visible and not h._hud.tile_panel.visible
		and not h._hud.is_detail_card_open())
