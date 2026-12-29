extends RefCounted

## March on…, Send soldiers… at a site and Recall…: the order of battle's send modes (#844).
##
## One chapter of the `ui_preview` state walk, appended LAST in `CHAPTERS` so no earlier frame moves.
## Each mode picks on the chart with the same ticks, bar, muster picker, Esc and ✕ as attack mode; the food box is gone, so no
## order carries `food=`. **THE COMMAND LINES ARE ASSERTED BY EQUALITY** through the real `Main.format_unit_order`.
##
## What it holds: each mode's opening ticks, a parent ticking its leaves, a box that cannot go and its reason, one order per
## ticked leaf for a march on an army, a camp and a site (hex and herd), the muster on each that has it, recall, the site flow
## Shared sites -> chart -> Send -> Shared sites (and by ✕), the contract-breach confirm coming first, Esc, and no CheckBox in
## the view. Frames at 1920 and a real 3840x1050.

const EXPECTED_CHECKPOINTS := 4

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const TURN := 60
const THEIRS := 1
const THEIR_NAME := "Brackfolk"
const THEIR_BAND := 4410
const SOURCE_X := 66
const SOURCE_Y := 12
const HERD_ID := "herd-9"
const ENEMY_UNIT := 900
const ENEMY_TILE := Vector2i(14, 9)
const CAMP_TILE := Vector2i(20, 5)
const CAMP_BAND_ID := 32
const FORD_ID := 1
const FORD_TILE := Vector2i(12, 8)
const FORD_TURNS_HOME := 2
const FORD_TURNS_FIRST := 3
const WRAP_GRID_WIDTH := 96
const GRID_HEIGHT := 48
## The squads of `ArmyFx.marching()`: two at home, three away.
const HOME_ONE := 3
const HOME_TWO := 4
const AWAY_MARCHING := 5
const AWAY_ARRIVED := 6
const AWAY_RETURNING := 7
const ULTRAWIDE := Vector2i(3840, 1050)
const CHAPTER_CANVAS := Vector2i(1920, 1080)
const SETTLE_FRAMES := 4
const STAY_TURNS := 5
const CONTRACT_ENDS := 64

var h
var sent: Array = []

func _lines() -> Array:
	return sent.map(func(p: Dictionary) -> String: return String(MAIN_SCRIPT.format_unit_order(p).get("line", "")))

func _source() -> Dictionary:
	return {"kind": 1, "x": SOURCE_X, "y": SOURCE_Y, "herd_id": ""}

func _herd_source() -> Dictionary:
	return {"kind": 2, "x": 0, "y": 0, "herd_id": HERD_ID}

func _section(extra: Dictionary = {}) -> Dictionary:
	var section := {"hostilities": [], "refused_demands": [], "leave_promises": [], "stay_contracts": [],
		"foreign_workings": [{"source": _source(), "x": SOURCE_X, "y": SOURCE_Y, "faction": THEIRS, "band": THEIR_BAND, "ours_too": true},
			{"source": _herd_source(), "x": 0, "y": 0, "faction": THEIRS, "band": THEIR_BAND, "ours_too": true}],
		"held_sources": [], "stay_default_turns": STAY_TURNS}
	section.merge(extra, true)
	return section

func _bands() -> Array:
	var band := BandFx.band_fixture()
	band.merge({"band_id": ArmyFx.BAND_ID, "entity": 9100, "pos": [SOURCE_X - 3, SOURCE_Y]}, true)
	return [band]

func _sighted() -> Array:
	return [{"unit": ENEMY_UNIT, "faction": 2, "unit_name": "Riverfolk Spears", "people_name": "Riverfolk",
		"x": ENEMY_TILE.x, "y": ENEMY_TILE.y, "size_low": 12, "size_high": 12, "first_seen_turn": TURN - 2, "level": 1,
		"level_word": "Platoon", "status": "marching", "prev_x": ENEMY_TILE.x - 1, "prev_y": ENEMY_TILE.y,
		"in_sight": true, "last_seen_turn": TURN}]

func _units(only_one_home: bool = false) -> Array:
	var units: Array = ArmyFx.marching()
	if only_one_home:
		units[2] = ArmyFx.away(units[2], "marching", 31, "Cinderford", 6)
	return units

func _view() -> OrderOfBattleView:
	return h._hud.order_of_battle().view_node()

func _go() -> Button:
	return _view().find_child(HudArmyVocab.SEND_GO_NAME, true, false) as Button

func _title() -> String:
	var label := _view().find_child(HudArmyVocab.SEND_TITLE_NAME, true, false) as Label
	return label.text if label != null else ""

func _picks() -> Array:
	var ids: Array = h._hud.order_of_battle().send_picks().keys()
	ids.sort()
	return ids

func _checkboxes() -> int:
	return _view().find_children("*", "CheckBox", true, false).size()

func _has_confirm() -> bool:
	for child in h._hud.find_children("*", "ConfirmationDialog", true, false):
		if (child as Window).visible:
			return true
	return false

func _confirm(ok: bool) -> void:
	for child in h._hud.find_children("*", "ConfirmationDialog", true, false):
		if (child as Window).visible:
			var dialog := child as ConfirmationDialog
			(dialog.get_ok_button() if ok else dialog.get_cancel_button()).pressed.emit()
	await h._settle()

func _ready_world() -> void:
	h._hud.update_band_alerts(_bands())
	h._hud.update_army(_units())
	h._hud.update_army_learning(ArmyFx.learning())
	h._hud.update_sighted_armies(_sighted())
	h._hud.update_warn_off(_section())
	h._hud.update_muster_points([{"id": FORD_ID, "name": "Ford", "x": FORD_TILE.x, "y": FORD_TILE.y, "is_default": true}])
	h._hud.update_muster_walks([{"unit": HOME_ONE, "point": FORD_ID, "turns": FORD_TURNS_HOME},
		{"unit": HOME_TWO, "point": FORD_ID, "turns": FORD_TURNS_FIRST}])
	h._hud._band_labor.set_grid(WRAP_GRID_WIDTH, GRID_HEIGHT, true)

func run(harness) -> void:
	h = harness
	var prior_canvas: Vector2i = h._canvas_size
	h._canvas_size = CHAPTER_CANVAS
	h._hud.unit_order_requested.connect(func(payload: Dictionary) -> void: sent.append(payload))
	var oob = h._hud.order_of_battle()
	oob.set_targets_provider(func() -> Array: return [{"tile": CAMP_TILE, "band_id": CAMP_BAND_ID}])
	_ready_world()
	await _openings(oob)
	await _march_orders(oob)
	await _site_flow(oob)
	await _march_breaks_a_deal(oob)
	await _recall(oob)
	await _frames(oob)
	oob.close()
	h._hud.update_army([])
	h._hud.update_warn_off(_section())
	# A selected band draws in the left column with no dock up, wider than the column; the next chapter measures the room.
	h._hud.clear_selection()
	h._canvas_size = prior_canvas

## What each mode starts ticked, a parent ticking its leaves, a box that cannot go and why.
func _openings(oob) -> void:
	oob.open_view()
	oob.select_unit(ArmyFx.ROOT)
	oob.open_march()
	await h._settle()
	h._assert_hud("modes: March on… with the root selected and two units able to go ticks nothing", _picks().is_empty()
		and oob.march().get("label", "x") == "" and _title() == HudArmyVocab.SEND_MARCH_TITLE)
	h._assert_hud("modes: its button is the map pick's words, greyed until a unit is ticked",
		_go().text == HudArmyVocab.PICK_BUTTON_TEXT and _go().disabled)
	h._assert_hud("modes: the tally asks for units while nothing is ticked",
		_view().find_child(HudArmyVocab.SEND_EMPTY_NAME, true, false) != null)
	oob.select_unit(ArmyFx.BAND_UNIT)
	oob.open_march()
	await h._settle()
	h._assert_hud("modes: a parent selected ticks every leaf under it that can go (got %s)" % str(_picks()),
		_picks() == [HOME_ONE, HOME_TWO])
	var ctx := ArmySendPick.context_of(oob._send_fields())
	var leaves := ArmySendPick.pickable_leaves(_units(), ArmyFx.BAND_UNIT, ctx)
	h._assert_hud("modes: the parent reads all ticked", ArmySendPick.state_of(oob.send_picks(), leaves) == ArmySendPick.ALL)
	oob.toggle_send(HOME_ONE)
	await h._settle()
	h._assert_hud("modes: one leaf off makes the parent half ticked",
		ArmySendPick.state_of(oob.send_picks(), leaves) == ArmySendPick.SOME and _picks() == [HOME_TWO])
	h._assert_hud("modes: an away unit cannot march and says why",
		ArmySendPick.refusal_of(_units(), AWAY_MARCHING, ctx) == HudArmyVocab.SEND_AWAY_TIP
		and ArmySendPick.is_dim(_units(), AWAY_MARCHING, ctx))
	var wounded := _units()
	(wounded[2] as Dictionary)["wounded"] = int((wounded[2] as Dictionary)["warriors"])
	h._hud.update_army(wounded)
	h._assert_hud("modes: a unit whose soldiers are all wounded cannot march and says so",
		ArmySendPick.refusal_of(wounded, HOME_ONE, ctx) == HudArmyVocab.SEND_ALL_WOUNDED_TIP)
	h._hud.update_army(_units())
	oob.select_unit(HOME_TWO)
	oob.open_march()
	h._assert_hud("modes: a unit selected starts ticked alone", _picks() == [HOME_TWO])
	h._hud.update_army(_units(true))
	oob.select_unit(ArmyFx.ROOT)
	oob.open_march()
	h._assert_hud("modes: the only unit that can go starts ticked", _picks() == [HOME_TWO])
	h._assert_hud("modes: no box carries a CheckBox", _checkboxes() == 0)
	oob.leave_send()
	h._hud.update_army(_units())
	await h._settle()

## One order per ticked leaf: an army, a camp, and the muster on each.
func _march_orders(oob) -> void:
	oob.select_unit(ArmyFx.BAND_UNIT)
	oob.open_march()
	await h._settle()
	_go().pressed.emit()
	await h._settle()
	h._assert_hud("march: the button arms the map pick and reads Click the map…",
		h._hud._targeting.is_verb_pick_armed(HudArmyVocab.PICK_MISSION_MARCH) and _go().text == HudArmyVocab.PICK_BUTTON_ARMED_TEXT)
	sent.clear()
	h._hud.notify_targeting_click({"x": ENEMY_TILE.x, "y": ENEMY_TILE.y})
	await h._settle()
	h._assert_hud("march: a click on a sighted army sends unit_attack per ticked leaf (%s)" % str(_lines()),
		_lines() == ["unit_attack 0 %d %d muster=%d,%d" % [HOME_ONE, ENEMY_UNIT, FORD_TILE.x, FORD_TILE.y],
			"unit_attack 0 %d %d muster=%d,%d" % [HOME_TWO, ENEMY_UNIT, FORD_TILE.x, FORD_TILE.y]])
	h._assert_hud("march: the mode ends and the view stays open", oob.march().is_empty() and oob.is_open())
	oob.select_unit(ArmyFx.BAND_UNIT)
	oob.open_march()
	await h._settle()
	_go().pressed.emit()
	sent.clear()
	h._hud.notify_targeting_click({"x": CAMP_TILE.x, "y": CAMP_TILE.y})
	await h._settle()
	h._assert_hud("march: a click on a camp sends unit_march per ticked leaf (%s)" % str(_lines()),
		_lines() == ["unit_march 0 %d %d muster=%d,%d" % [HOME_ONE, CAMP_BAND_ID, FORD_TILE.x, FORD_TILE.y],
			"unit_march 0 %d %d muster=%d,%d" % [HOME_TWO, CAMP_BAND_ID, FORD_TILE.x, FORD_TILE.y]])
	h._assert_hud("march: no order carries food", _lines().all(func(line: String) -> bool: return not line.contains("food=")))

## Shared sites -> the chart -> Send -> Shared sites, by Send and by ✕, the contract confirm first.
func _site_flow(oob) -> void:
	oob.close()
	h._hud.update_muster_points([])
	h._hud.open_warn_places(THEIRS, _source())
	await h._settle()
	h._hud._warn_off.send_soldiers(_source(), THEIRS)
	await h._settle()
	h._assert_hud("site: Send soldiers… opens a mode named for the place, not its coordinates ('%s')" % _title(),
		oob.is_open() and not oob.march().is_empty() and _title().begins_with("Send soldiers · ") and not _title().contains("("))
	h._assert_hud("site: our band standing nearest has its soldiers ticked", _picks() == [HOME_ONE, HOME_TWO])
	h._assert_hud("site: its button is Send, live", _go().text == HudWarnVocab.SEND_GO and not _go().disabled)
	await h._save("oob_site_mode")
	sent.clear()
	_go().pressed.emit()
	await h._settle()
	h._assert_hud("site: Send sends one unit_march per leaf at the hex (%s)" % str(_lines()),
		_lines() == ["unit_march 0 %d %d tile %d %d" % [HOME_ONE, THEIR_BAND, SOURCE_X, SOURCE_Y],
			"unit_march 0 %d %d tile %d %d" % [HOME_TWO, THEIR_BAND, SOURCE_X, SOURCE_Y]])
	h._assert_hud("site: the view closes and Shared sites is back", not oob.is_open()
		and h._hud.stage().is_showing(HudStageVocab.ID_WARN_PLACES))
	# A herd, and the ✕.
	h._hud._warn_off.send_soldiers(_herd_source(), THEIRS)
	await h._settle()
	sent.clear()
	_go().pressed.emit()
	await h._settle()
	h._assert_hud("site: a herd reads 'herd <id>' in the line (%s)" % str(_lines()),
		_lines().size() == 2 and String(_lines()[0]) == "unit_march 0 %d %d herd %s" % [HOME_ONE, THEIR_BAND, HERD_ID])
	h._hud._warn_off.send_soldiers(_source(), THEIRS)
	await h._settle()
	sent.clear()
	(_view().find_child(HudArmyVocab.SEND_LEAVE_NAME, true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("site: ✕ sends nothing, closes the view and Shared sites is back",
		sent.is_empty() and not oob.is_open() and h._hud.stage().is_showing(HudStageVocab.ID_WARN_PLACES))
	h._hud._warn_off.send_soldiers(_source(), THEIRS)
	await h._settle()
	h._assert_hud("site: Esc is a step of the mode and leaves through the same door", oob.has_escape_step())
	oob.escape()
	await h._settle()
	h._assert_hud("site: Esc closes the view", not oob.is_open())
	# Under a contract the question comes first.
	var contract := {"id": 5, "payer": THEIRS, "demander": 0, "source": _source(), "turns": STAY_TURNS, "state": "running",
		"ends_turn": CONTRACT_ENDS, "goods": {"food": 6.0, "materials": []}}
	h._hud.update_warn_off(_section({"stay_contracts": [contract]}))
	sent.clear()
	h._hud._warn_off.send_soldiers(_source(), THEIRS)
	await h._settle()
	h._assert_hud("site: under a contract the confirm comes first and no mode is open yet",
		_has_confirm() and not oob.is_open() and sent.is_empty())
	await _confirm(false)
	h._assert_hud("site: Cancel opens nothing", not oob.is_open())
	h._hud._warn_off.send_soldiers(_source(), THEIRS)
	await h._settle()
	await _confirm(true)
	h._assert_hud("site: OK opens the mode", oob.is_open() and _title().begins_with("Send soldiers · "))
	oob.close()
	h._hud.update_warn_off(_section())
	h._hud.warn_places().close()
	h._hud.update_muster_points([{"id": FORD_ID, "name": "Ford", "x": FORD_TILE.x, "y": FORD_TILE.y, "is_default": true}])

## March on…'s map click on a site under a pay-to-stay deal asks first: No keeps the ticks and sends nothing, Yes sends. A site with
## a refusal and no deal is sent at once.
func _march_breaks_a_deal(oob) -> void:
	oob.close()
	h._hud.update_muster_points([])
	var contract := {"id": 5, "payer": THEIRS, "demander": 0, "source": _source(), "turns": STAY_TURNS, "state": "running",
		"ends_turn": CONTRACT_ENDS, "goods": {"food": 6.0, "materials": []}}
	var orders := ["unit_march 0 %d %d tile %d %d" % [HOME_ONE, THEIR_BAND, SOURCE_X, SOURCE_Y],
		"unit_march 0 %d %d tile %d %d" % [HOME_TWO, THEIR_BAND, SOURCE_X, SOURCE_Y]]
	h._hud.update_warn_off(_section({"stay_contracts": [contract]}))
	await _click_site(oob)
	h._assert_hud("march on a deal: the game asks first and nothing is sent", _has_confirm() and sent.is_empty())
	await h._save("oob_march_breaks_deal")
	await _confirm(false)
	h._assert_hud("march on a deal: No sends nothing and keeps the ticks", sent.is_empty() and not oob.march().is_empty()
		and _picks() == [HOME_ONE, HOME_TWO])
	h._assert_hud("march on a deal: after No the button offers the map pick again",
		_go().text == HudArmyVocab.PICK_BUTTON_TEXT and not _go().disabled)
	_go().pressed.emit()
	h._hud.notify_targeting_click({"x": SOURCE_X, "y": SOURCE_Y})
	await h._settle()
	await _confirm(true)
	h._assert_hud("march on a deal: Yes sends one order per ticked leaf (%s)" % str(_lines()), _lines() == orders)
	h._assert_hud("march on a deal: then the mode ends", oob.march().is_empty() and oob.is_open())
	h._hud.update_warn_off(_section({"refused_demands": [{"source": _source(), "refuser": THEIRS, "demander": 0}]}))
	await _click_site(oob)
	h._assert_hud("march on a refusal: no question, the orders go (%s)" % str(_lines()), not _has_confirm() and _lines() == orders)
	h._hud.update_warn_off(_section())
	h._hud.update_muster_points([{"id": FORD_ID, "name": "Ford", "x": FORD_TILE.x, "y": FORD_TILE.y, "is_default": true}])

## March on… with the band's two leaves ticked, the pick armed and the shared site clicked.
func _click_site(oob) -> void:
	oob.open_view()
	oob.select_unit(ArmyFx.BAND_UNIT)
	oob.open_march()
	await h._settle()
	_go().pressed.emit()
	sent.clear()
	h._hud.notify_targeting_click({"x": SOURCE_X, "y": SOURCE_Y})
	await h._settle()

## Recall: the units that are away, one order per tick, the view stays open.
func _recall(oob) -> void:
	oob.open_view()
	oob.select_unit(ArmyFx.ROOT)
	oob.open_recall()
	await h._settle()
	h._assert_hud("recall: the title is Recall, no muster picker, nothing ticked of three away",
		_title() == HudArmyVocab.SEND_RECALL_TITLE and _picks().is_empty()
		and _view().find_child(HudMusterVocab.PICKER_ICON_NAME, true, false) == null)
	var ctx := ArmySendPick.context_of(oob._send_fields())
	h._assert_hud("recall: a unit at home cannot be picked and says why",
		ArmySendPick.refusal_of(_units(), HOME_ONE, ctx) == HudArmyVocab.SEND_NOT_AWAY_TIP)
	oob.toggle_send(AWAY_MARCHING)
	oob.toggle_send(AWAY_ARRIVED)
	await h._settle()
	await h._save("oob_recall_mode")
	h._assert_hud("recall: its button reads Recall", _go().text == HudArmyVocab.SEND_GO_RECALL_TEXT and not _go().disabled)
	sent.clear()
	_go().pressed.emit()
	await h._settle()
	h._assert_hud("recall: one unit_recall per ticked leaf (%s)" % str(_lines()),
		_lines() == ["unit_recall 0 %d" % AWAY_MARCHING, "unit_recall 0 %d" % AWAY_ARRIVED] or _lines() == ["unit_recall 0 %d" % AWAY_ARRIVED, "unit_recall 0 %d" % AWAY_MARCHING])
	h._assert_hud("recall: the mode ends and the view stays open", not oob.recall_mode() and oob.is_open())

## The three modes at the window's size and at a real 3840x1050, with several units.
func _frames(oob) -> void:
	oob.select_unit(ArmyFx.BAND_UNIT)
	oob.open_march()
	await h._settle()
	await h._save("oob_march_mode")
	oob.open_recall()
	oob.toggle_send(AWAY_RETURNING)
	await h._settle()
	await h._save("oob_recall_mode_wide_prep")
	h.get_window().borderless = true
	h.get_window().size = ULTRAWIDE
	for _frame in SETTLE_FRAMES:
		await h.get_tree().process_frame
	oob.select_unit(ArmyFx.BAND_UNIT)
	oob.open_march()
	for _frame in SETTLE_FRAMES:
		await h.get_tree().process_frame
	RenderingServer.force_draw()
	await h.get_tree().process_frame
	await _save_wide("oob_march_mode_wide")
	oob.open_recall()
	oob.toggle_send(AWAY_MARCHING)
	oob.toggle_send(AWAY_ARRIVED)
	for _frame in SETTLE_FRAMES:
		await h.get_tree().process_frame
	RenderingServer.force_draw()
	await h.get_tree().process_frame
	await _save_wide("oob_recall_mode_wide")
	h._hud.open_warn_places(THEIRS, _source())
	h._hud._warn_off.send_soldiers(_source(), THEIRS)
	for _frame in SETTLE_FRAMES:
		await h.get_tree().process_frame
	RenderingServer.force_draw()
	await h.get_tree().process_frame
	await _save_wide("oob_site_mode_wide")
	oob.close()
	h._hud.warn_places().close()
	h.get_window().borderless = false
	h._pin_canvas(h.get_window())
	await h._settle()

func _save_wide(frame: String) -> void:
	var image: Image = h.get_viewport().get_texture().get_image()
	if image == null:
		push_warning("ui_preview: null image (dummy renderer?) -- skipping %s.png" % frame)
		return
	h._assert_hud("%s: the frame is %s (got %s)" % [frame, str(ULTRAWIDE), str(image.get_size())], image.get_size() == ULTRAWIDE)
	if image.save_png("%s/%s.png" % [h.OUT_DIR, frame]) != OK:
		h._fail("failed to save %s" % frame)
