extends RefCounted

## The land panel (`LandPanelController` / `LandPanel`): what stands for each kind of subject, on a full
## and a small canvas; the names line; its presses, its sheet, and what takes the mouse.
##
## One chapter of the `ui_preview` state walk, appended LAST in `CHAPTERS` so no earlier frame moves. It
## closes the detail card the walk otherwise keeps open.

const EXPECTED_CHECKPOINTS := 74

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
	h._assert_hud("%s herd: the hunt verb %s" % [tag, _words("verbs", "word")],
		_words("verbs", "word").has(HudLandPanelVocab.HUNT))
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
