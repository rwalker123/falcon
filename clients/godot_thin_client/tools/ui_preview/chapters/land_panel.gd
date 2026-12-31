extends RefCounted

## The land panel (`LandPanelController` / `LandPanel`): what stands for each kind of subject, on a full
## and a small canvas; the names line; its presses, its sheet, and what takes the mouse.
##
## One chapter of the `ui_preview` state walk, appended LAST in `CHAPTERS` so no earlier frame moves. It
## closes the detail card the walk otherwise keeps open.

const EXPECTED_CHECKPOINTS := 149

const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")

const FULL_CANVAS := Vector2i(1920, 1080)
const SMALL_CANVAS := Vector2i(1280, 800)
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
	await _rival_army()
	_own_army_and_battle()
	_danger_first()
	await _stepper()
	await _mouse()
	await _sheet()
	await _stage()
	await _closing()
	await _herd_workers()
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
	await _stale_under_a_stage()
	await _one_pass_a_snapshot()
	await _nothing_overlaps()
	await _new_world()
	h._hud.assign_labor_requested.disconnect(_record)
	h._set_world_herds([])
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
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

func _columns() -> Array:
	return _model().get("columns", [])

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
	h._assert_hud("%s: every column is on screen %s" % [what, outside], outside.is_empty())
	h._assert_hud("%s: no column stands on its neighbour %s" % [what, overlaps], overlaps.is_empty())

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
		String(_model().get("heading", "")) == "Prairie Steppe")
	h._assert_hud("%s land: the site and habitability are said quietly %s" % [tag, _words("quiet", "text")],
		_words("quiet", "text").size() >= 2)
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
	h._assert_hud("%s herd: a herd column with its count against what the land feeds (%s)"
			% [tag, _column("herd").get("side")],
		not _column("herd").is_empty() and not (_column("herd").get("bar", {}) as Dictionary).is_empty())
	var workers := _column("workers")
	h._assert_hud("%s herd: a worked herd opens from its workers' name, an unworked one from the verb %s" % [tag,
			_words("verbs", "word")],
		not _words("verbs", "word").has(HudLandPanelVocab.HUNT) if not workers.is_empty()
		else _words("verbs", "word").has(HudLandPanelVocab.HUNT))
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
	h._assert_hud("a party: its own heading, its people and its provisions %s" % [_columns().size()],
		String(_model().get("kind", "")) == HudLandPanelVocab.KIND_PARTY
		and not _column("people").is_empty() and not _column("provisions").is_empty())
	var dim: Array = []
	for verb: Dictionary in _model().get("verbs", []):
		if not bool(verb.get("enabled", true)):
			dim.append(String(verb.get("reason", "")))
	h._assert_hud("a returning party's recall is dim and says why %s" % [dim],
		dim == [HudExpeditionVocab.EXPEDITION_RETURNING_TOOLTIP])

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
	h._assert_hud("a job in danger stands first and says when it is lost (%s)" % first.get("side"),
		String(first["id"]) == "lost" and first["side_tone"] == LookStyle.Tone.DANGER
		and String(first["side"]) == LandPanelModel.lost_words(LOST_TURNS))

# ---- presses -------------------------------------------------------------------------------------------

func _stepper() -> void:
	var band := _working_band()
	h._hud.update_band_alerts([band])
	await _show(BaseFx.food_tile_fixture())
	var stepper: Dictionary = _column("forage").get("stepper", {})
	h._assert_hud("a job one of our bands works carries a stepper %s" % [stepper], not stepper.is_empty())
	var control := _panel().column_control("forage")
	h._hud.update_band_alerts([band])
	await h._settle()
	h._assert_hud("a snapshot under the pointer keeps the column's own node",
		control != null and _panel().column_control("forage") == control)
	_sent.clear()
	control._stepper.raised.emit()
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
	var control := _panel().column_control("forage")
	var door: Dictionary = _column("forage").get("name_action", {})
	h._assert_hud("the plants' name opens their sheet", not door.is_empty())
	control._name.pressed.emit()
	await h._settle()
	await h._settle()
	var sheet: ComposeSheet = h._hud._drawercompose._compose_sheet
	var layout: ScreenLayoutController = h._hud.screen_layout()
	var top := layout.rect(ScreenLayout.PANEL_TEXT).position.y
	var window: Rect2 = h.get_viewport().get_visible_rect()
	var rect: Rect2 = sheet._card.get_global_rect()
	h._assert_hud("the sheet is open with the detail card still closed",
		h._hud.is_compose_sheet_open() and not h._hud.is_detail_card_open())
	h._assert_hud("…standing above the heading line (%s, %.0f)" % [rect, top],
		rect.end.y <= top - ScreenLayout.SHEET_GAP + PIXEL)
	h._assert_hud("…and on screen (%s)" % rect, window.grow(PIXEL).encloses(rect))
	await h._save("land_panel_sheet")
	h._hud.close_compose_sheet()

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
	return MAIN_SCRIPT.escape_claimant(false, false, false, false, false, false, false, false, false, false,
		card, panel)

func _closing() -> void:
	await _show(BaseFx.food_tile_fixture())
	var left: float = h._hud.left_column_width()
	var heading: Dictionary = _model().get("heading_action", {})
	_controller()._on_action(heading, _panel())
	await h._settle()
	h._assert_hud("the heading opens the detail card",
		h._hud.is_detail_card_open() and h._hud.tile_panel.is_visible_in_tree())
	var card: Rect2 = h._hud.tile_panel.get_global_rect()
	var sheet: Rect2 = h._hud.screen_layout().rect(ScreenLayout.SHEET)
	h._assert_hud("…which ends above the panel's words (%s in %s)" % [card, sheet], card.end.y <= sheet.end.y + PIXEL)
	h._assert_hud("…and pushes nothing aside", h._hud.left_column_width() == left and left == 0.0)
	await h._save("land_panel_detail_card")
	h._assert_hud("Esc takes the card first", _claim(true, true) == MAIN_SCRIPT.ESC_DETAIL_CARD)
	h._assert_hud("…then the panel", _claim(false, true) == MAIN_SCRIPT.ESC_LAND_PANEL)
	h._assert_hud("…and only then opens the pause menu", _claim(false, false) == MAIN_SCRIPT.ESC_PAUSE)
	_controller()._on_action(heading, _panel())
	await h._settle()
	h._assert_hud("the heading again closes the card and leaves the panel",
		not h._hud.is_detail_card_open() and h._hud.is_land_panel_open())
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
const DOCKS := [-1, SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]
const LAYOUT_CANVASES: Array[Vector2i] = [Vector2i(1280, 800), Vector2i(1920, 1080), Vector2i(3840, 1050)]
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
	h._hud.update_band_alerts(bands)
	h._hud.release_selection()
	h._set_world_herds([herd])
	# An earlier chapter's build catalog can leave builders on the fixture herd; this walk counts hunters.
	herd[HudComposeVocab.BARE_FORECAST_PREFIX + SourceForecast.FORECAST_BUILDERS_STAFFED_KEY] = 0
	var shown := herd.duplicate(true)
	shown["tile_info"] = HerdFx.plain_herd_tile_info()
	h._show_herd(shown)
	await h._settle()

func _herd_workers() -> void:
	await _show_herd(HerdFx.herd_fixture(), [_hunting_band()])
	var workers := _column("workers")
	var herd := _column("herd")
	h._assert_hud("a worked herd says how many hunt it, under `%s` (%s %s)" % [HudComposeVocab.HUNT_CREW_LABEL,
			workers.get("name"), workers.get("figure")],
		String(workers.get("name", "")) == HudComposeVocab.HUNT_CREW_LABEL
		and String(workers.get("figure", "")) == str(HUNTERS))
	h._assert_hud("…with the stepper under the hands, not under the animals",
		not (workers.get("stepper", {}) as Dictionary).is_empty() and (herd.get("stepper", {}) as Dictionary).is_empty()
		and String(herd.get("note", "")) == "")
	h._assert_hud("…its name opens the sheet, and the heading line does not say it again %s" % [_words("verbs", "word")],
		not (workers.get("name_action", {}) as Dictionary).is_empty()
		and not _words("verbs", "word").has(HudLandPanelVocab.HUNT))
	await h._save("land_panel_herd_worked")
	await _show_herd(HerdFx.herd_fixture(), [_working_band()])
	h._assert_hud("an unworked herd has no hunters column and keeps its verb %s" % [_words("verbs", "word")],
		_column("workers").is_empty() and _words("verbs", "word").has(HudLandPanelVocab.HUNT))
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
	h._assert_hud("builders on a herd nobody hunts are not called hunting (%s %s)" % [_column("workers").get("figure"),
			_column("workers").get("side")],
		String(_column("workers").get("side", "")) == HudLandPanelVocab.CREW_BUILDING)
	var pen := HerdFx.starving_pen_herd_fixture()
	pen["id"] = HERD_ID
	await _show_herd(pen, [_hunting_band()])
	var feed := _column("pen")
	h._assert_hud("a pen's feed reads as how well fed and where from (%s %s / %s)" % [feed.get("figure"),
			feed.get("side"), feed.get("note")],
		String(feed.get("side", "")) == HudLandPanelVocab.FED and String(feed.get("figure", "")).ends_with("%")
		and String(feed.get("note", "")) == HudLandPanelVocab.FROM_BOTH % [40, 7])
	h._assert_hud("…and its hands are the herders (%s)" % _column("workers").get("name"),
		String(_column("workers").get("name", "")) == HudComposeVocab.HERD_CREW_LABEL)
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
	await _show_herd(HerdFx.herd_fixture(), [_hunting_band({"move_with_herd": true, "muster_crew": 0}, 0)])
	var workers := _column("workers")
	h._assert_hud("a hunt by need has no stepper and says what the sheet says (%s)" % workers.get("side"),
		String(workers.get("side", "")) == HudLandPanelVocab.NEED_WAITING
		and (workers.get("stepper", {}) as Dictionary).is_empty())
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
		out.append((node as Button).text)
	return out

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
	var title := ForceCard.title_of([spears, bows])
	var names := _words("names", "text")
	h._assert_hud("a force shows its own title first and lit (%s)" % [names],
		not names.is_empty() and names[0] == title and _lit_names() == [title])
	var button := _heading_button(title)
	if button != null:
		await _click(button)
	h._assert_hud("…and pressing it opens the card", h._hud.is_detail_card_open())
	h._hud.close_detail_card()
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
	await _click(_verb_button(words[0]))
	h._assert_hud("a verb opens the card with its form",
		h._hud.is_detail_card_open() and _controller()._bandpanel.has_pending_verb())
	await _click(_heading_button(_lit_names()[0]))
	h._assert_hud("the heading closes the card and the form with it",
		not h._hud.is_detail_card_open() and not _controller()._bandpanel.has_pending_verb())
	await _verb_band()
	await _click(_verb_button(words[0]))
	await _click(_verb_button(words[1]))
	h._hud.close_verb_form()
	await h._settle()
	h._assert_hud("a card a verb opened still closes with the form after a second verb",
		not h._hud.is_detail_card_open())

# ---- paintings -------------------------------------------------------------------------------------------

const UNPAINTED_SPECIES := "Steppe Runners"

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
	h._assert_hud("a party shows its ground's painting (%s)" % shown.get_file(), shown != "" and shown == ground)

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
	var workers := _panel().column_control("workers")
	var herd := _panel().column_control("herd")
	h._assert_hud("the probes have their columns", workers != null and herd != null)
	if workers == null or herd == null:
		return
	var heading: Control = _panel()._heading_row
	var last := heading.get_child(heading.get_child_count() - 1) as Control
	var targets := {
		"a figure": workers._figure.get_global_rect().get_center(),
		"side words": herd._side.get_global_rect().get_center(),
		"a bar": herd._bar_slot.get_global_rect().get_center(),
		"the stepper's value": workers._stepper.get_global_rect().get_center(),
		"a column's name": herd._name.get_global_rect().get_center(),
		"empty heading line": Vector2(last.get_global_rect().end.x + PRESS_GAP, last.get_global_rect().get_center().y),
	}
	for name: String in targets:
		var reached: Array = await _any_reaches_map(targets[name])
		h._assert_hud("%s on the panel takes click, wheel and right press (%s)" % [name, reached], reached.is_empty())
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
		if (node as BaseButton).focus_mode != Control.FOCUS_NONE:
			takers.append((node as Button).text)
	h._assert_hud("no button on the panel takes the keyboard %s" % [takers], takers.is_empty())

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
		_panel().visible and _heading_texts().has(OTHER_TERRAIN))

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
	var bar := WorkBar.new()
	bar.setup(h)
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
			h._hud.set_detail_card_open(true)
			await h._settle()
			await h._settle()
			_assert_apart("%dx%d dock %d" % [canvas.x, canvas.y, edge], dock, panel, bar)
			h._hud.close_detail_card()
			if panel != null:
				h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, 0.0, false)
				panel.queue_free()
				await h.get_tree().process_frame
				await h._settle()
	bar.update_model("Band", null, [_work_kind(), _work_kind()])
	bar.place(Rect2(Vector2.ZERO, Vector2(WorkBar.width_for(2) * HALF, FULL_CANVAS.y)))
	h._assert_hud("a work bar with no room for its figures is not drawn", not bar.placed_rect().has_area())
	bar.place(Rect2(Vector2.ZERO, Vector2(FULL_CANVAS)))
	h._assert_hud("…and is drawn again where there is room", bar.placed_rect().has_area())
	bar.canvas_layer.queue_free()
	h._hud.screen_layout_changed.disconnect(push_layout)
	dock.queue_free()
	h._hud.set_events_extent(0.0, false)
	h._canvas_size = FULL_CANVAS
	await h._settle()

## The events, the panel's words, the detail card, the small map, the orb, the job bar and the build stamp
## stand clear of each other and of a docked panel.
func _assert_apart(what: String, dock: EventDockPanel, band_panel: BandCityPanel, bar: WorkBar) -> void:
	var layout: ScreenLayoutController = h._hud.screen_layout()
	bar.update_model("Band", null, [_work_kind()])
	bar.place(layout.work_bar_room(), WorkBar.PANEL_CLEARANCE, layout.rect(ScreenLayout.CORNER))
	var rects := {"events": dock._root.get_global_rect(), "panel": layout.panel_solid_rect(),
		"card": _card_drawn_rect(), "orb": h._hud.turn_orb.get_global_rect(),
		"job bar": bar.placed_rect()}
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
	var sheet := layout.rect(ScreenLayout.SHEET)
	h._assert_hud("%s: the work bar's room is beside the detail card, not under it" % what,
		not layout.work_bar_room().intersects(sheet.grow(-PIXEL)))

## What of the card is on screen: a card taller than its room scrolls inside the dock's own scroll.
func _card_drawn_rect() -> Rect2:
	var card: Control = h._hud.tile_panel
	var node: Node = card.get_parent()
	while node != null and not node is ScrollContainer:
		node = node.get_parent()
	return card.get_global_rect() if node == null else card.get_global_rect().intersection((node as Control).get_global_rect())

func _work_kind() -> Dictionary:
	return {WorkOverlayModel.KIND_ID: "forage", WorkOverlayModel.KIND_COLOR: Color.WHITE,
		WorkOverlayModel.KIND_HANDS: HUNTERS, WorkOverlayModel.KIND_RATE_TEXT: "+1.0",
		WorkOverlayModel.KIND_HAS_WANTED: false, WorkOverlayModel.KIND_TOOLTIP: ""}

func _new_world() -> void:
	await _show(BaseFx.food_tile_fixture())
	h._hud.set_detail_card_open(true)
	await h._settle()
	h._hud.reset_world_state()
	await h._settle()
	h._assert_hud("a new world lets go of the hex and closes the panel and the card",
		h._hud._selection.tile_info().is_empty() and not _panel().visible and not h._hud.tile_panel.visible
		and not h._hud.is_detail_card_open())
