extends RefCounted

## **SENDING SEVERAL UNITS AT AN ARMY** (#987): `Attack` on a sighted army opens the order of battle in ATTACK MODE, aimed at
## that army. Every box that can go wears a tick square, a click anywhere on a box ticks it (a parent ticks its leaves), the
## send bar tallies the picks against the enemy's count and says when they arrive, and ONE button sends one `unit_attack` per
## ticked unit. The mode is a separate pick set that dies with the mode: outside it the chart behaves as ever.
##
## **THE COMMAND LINES ARE ASSERTED BY EQUALITY** through the real `Main.format_unit_order`. Help mode's multi-select is
## asserted in `guard_stations.gd`, beside its fixtures.

const EXPECTED_CHECKPOINTS := 69

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const GUARD := 2
const PLATOON_ONE := 20
const PLATOON_TWO := 21
const SQUAD_ONE := 30
const SQUAD_TWO := 31
const SQUAD_THREE := 32
const SQUAD_FOUR := 33
const SQUAD_FIVE := 34
const SQUAD_BATTLE := 35
const ENEMY := 900
const ENEMY_NAME := "Riverfolk Spears"
const ENEMY_LOW := 9
const ENEMY_HIGH := 15
const ENEMY_FACTION := 2
## The server's estimate (turns) for each unit to reach the Spears.
const WALKS := {SQUAD_ONE: 2, SQUAD_TWO: 2, SQUAD_THREE: 3, SQUAD_FOUR: 1, SQUAD_FIVE: 2}
const FIGHT_UNIT := 7
## Muster points: the starred Ford and the plain Ridge, and the turns each ticked unit takes to reach each.
const RIDGE := 1
const FORD := 2
const RIDGE_TILE := Vector2i(12, 8)
const FORD_TILE := Vector2i(10, 7)
const MUSTER_WALKS := {RIDGE: {SQUAD_ONE: 1, SQUAD_TWO: 2, SQUAD_THREE: 2, SQUAD_FOUR: 1, SQUAD_FIVE: 3},
	FORD: {SQUAD_ONE: 2, SQUAD_TWO: 3, SQUAD_THREE: 4, SQUAD_FOUR: 1, SQUAD_FIVE: 2}}
const NEW_TILE := Vector2i(5, 6)

var h
var sent: Array = []

func _squad(id: int, parent: int, ordinal: String, soldiers: int) -> Dictionary:
	return ArmyFx._unit(id, parent, "squad", 0, "Squad", ordinal + " Squad", "", soldiers, false, GUARD, [])

func _units() -> Array:
	var guard: Dictionary = ArmyFx._unit(GUARD, ArmyFx.ROOT, "guard", 2, "Hundred", "Rushford tribe Guard", "", 44, true, GUARD, [])
	var fighting := _squad(SQUAD_BATTLE, PLATOON_TWO, "6th", 5)
	fighting["battle"] = FIGHT_UNIT
	fighting["status"] = "engaged"
	return [ArmyFx._root(44, []), guard,
		ArmyFx._unit(PLATOON_ONE, GUARD, "unit", 1, "Platoon", "1st Platoon", "", 26, false, GUARD, []),
		ArmyFx._unit(PLATOON_TWO, GUARD, "unit", 1, "Platoon", "2nd Platoon", "", 18, false, GUARD, []),
		_squad(SQUAD_ONE, PLATOON_ONE, "1st", 10), _squad(SQUAD_TWO, PLATOON_ONE, "2nd", 8),
		_squad(SQUAD_THREE, PLATOON_ONE, "3rd", 8), _squad(SQUAD_FOUR, PLATOON_TWO, "4th", 7),
		ArmyFx.away(_squad(SQUAD_FIVE, PLATOON_TWO, "5th", 6), "marching", 31, "Cinderford", 4), fighting]

func _sighted() -> Array:
	return [{"unit": ENEMY, "faction": ENEMY_FACTION, "unit_name": ENEMY_NAME, "people_name": "Riverfolk", "x": 14, "y": 9,
		"size_low": ENEMY_LOW, "size_high": ENEMY_HIGH, "first_seen_turn": 40, "in_sight": true}]

func _walks() -> Array:
	var rows: Array = []
	for unit in WALKS:
		rows.append({"unit": unit, "enemy_unit": ENEMY, "turns": WALKS[unit]})
	return rows

func _lines() -> Array:
	return sent.map(func(p: Dictionary) -> String: return String(MAIN_SCRIPT.format_unit_order(p).get("line", "")))

func _press(view: Node, unit_id: int) -> void:
	var chart: ArmyChart = (view as OrderOfBattleView).chart()
	chart._click(chart.box_screen_rect(unit_id).get_center())

func _tick(view: Node, unit_id: int) -> String:
	var box := view.find_child("Unit_%d" % unit_id, true, false)
	var tick := box.find_child(HudArmyVocab.SEND_TICK_NAME, true, false) if box != null else null
	return String(tick.state) if tick != null else ""

func _text(view: Node, node_name: String) -> String:
	var label := view.find_child(node_name, true, false) as Label
	return label.text if label != null else ""

func _badge(view: Node, unit_id: int) -> String:
	var box := view.find_child("Unit_%d" % unit_id, true, false)
	var chip := box.find_child(HudArmyVocab.SEND_BADGE_NAME, true, false) if box != null else null
	return (chip.find_child(HudArmyVocab.HELP_BADGE_TEXT_NAME, true, false) as Label).text if chip != null else ""

func _tick_count(view: Node) -> int:
	return view.find_children(HudArmyVocab.SEND_TICK_NAME, "", true, false).size()

func _go(view: Node) -> Button:
	return view.find_child(HudArmyVocab.SEND_GO_NAME, true, false) as Button

func run(harness) -> void:
	h = harness
	h._hud.unit_order_requested.connect(func(payload: Dictionary) -> void: sent.append(payload))
	var oob = h._hud.order_of_battle()
	oob.close()
	h._hud.update_army(_units())
	h._hud.update_sighted_armies(_sighted())
	h._hud.update_attack_walks(_walks())
	await _open(oob)
	await _multi(oob)
	await _empty_and_send(oob)
	await _no_bleed(oob)
	await _ends(oob)
	await _no_way(oob)
	await _muster_picker(oob)
	await _muster_manager(oob)
	oob.close()
	h._hud.update_muster_points([])
	h._hud.update_muster_walks([])
	h._hud.update_army([])
	h._hud.update_sighted_armies([])
	h._hud.update_attack_walks([])
	await h._settle()

## Opening: the near unit is ticked, the bar names THEIR army and tallies against it.
func _open(oob) -> void:
	h._hud.show_attack_mode(ENEMY, SQUAD_ONE, 0)
	await h._settle()
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("attack: Attack opens the view aimed at the army with the near unit ticked",
		oob.is_open() and oob.attack() == {"enemy": ENEMY} and oob.send_picks() == {SQUAD_ONE: true} and oob.help().is_empty())
	# A card with no near unit and no near band (the sighted-army card) opens with NOTHING ticked, not the whole army.
	oob.open_attack(ENEMY, HudArmyVocab.NO_UNIT, HudConst.NO_BAND_ID)
	h._assert_hud("attack: opened with no near unit and no near band, nothing is ticked (got %s)" % [str(oob.send_picks())],
		oob.attack() == {"enemy": ENEMY} and oob.send_picks().is_empty())
	oob.open_attack(ENEMY, SQUAD_ONE, HudConst.NO_BAND_ID)
	h._assert_hud("attack: a near unit still pre-ticks just its own leaves (got %s)" % [str(oob.send_picks())],
		oob.send_picks() == {SQUAD_ONE: true})
	await h._settle()
	h._assert_hud("attack: the bar names the army and its count apart (got '%s' '%s')" % [_text(view, "SendTitle"), _text(view, "SendCount")],
		_text(view, HudArmyVocab.SEND_TITLE_NAME) == "Attack · Riverfolk Spears" and _text(view, HudArmyVocab.SEND_COUNT_NAME) == "· 9–15")
	h._assert_hud("attack: the tally reads 10 soldiers against 9–15, arriving in 2 turns (got %s %s %s)"
			% [_text(view, "SendTallyNumber"), _text(view, HudArmyVocab.SEND_VERSUS_NAME), _text(view, HudArmyVocab.SEND_ARRIVAL_NAME)],
		_text(view, "SendTallyNumber") == "10" and _text(view, HudArmyVocab.SEND_VERSUS_NAME) == "9–15"
		and _text(view, HudArmyVocab.SEND_ARRIVAL_NAME) == "Arrive in 2 turns")
	h._assert_hud("attack: the Attack button is live and filled in the danger ink",
		_go(view).text == "Attack" and not _go(view).disabled
		and (_go(view).get_theme_stylebox("normal") as StyleBoxFlat).bg_color == HudStyle.DANGER)
	h._assert_hud("attack: ticked leaf shows all, its parent the dash, an unticked one empty (%s %s %s)"
			% [_tick(view, SQUAD_ONE), _tick(view, PLATOON_ONE), _tick(view, SQUAD_TWO)],
		_tick(view, SQUAD_ONE) == "all" and _tick(view, PLATOON_ONE) == "some" and _tick(view, SQUAD_TWO) == "none")
	h._assert_hud("attack: a box shows its turns, a parent its slowest leaf (leaf '%s', 1st Platoon '%s')" % [_badge(view, SQUAD_ONE), _badge(view, PLATOON_ONE)],
		_badge(view, SQUAD_ONE) == "2" and _badge(view, PLATOON_ONE) == "3")
	var fight := view.find_child("Unit_%d" % SQUAD_BATTLE, true, false)
	var tip: String = view.chart()._get_tooltip(view.chart().box_screen_rect(SQUAD_BATTLE).get_center())
	h._assert_hud("attack: a unit in a fight cannot go: no tick, dimmed, one short phrase in its tooltip",
		_tick(view, SQUAD_BATTLE) == "" and fight != null and fight.get_child(0).modulate.a < 1.0
		and tip.contains(HudArmyVocab.SEND_CANNOT_ATTACK_TIP) and _tick(view, ArmyFx.ROOT) == "")
	view.chart().fit()
	await h._settle()
	await h._save("oob_attack_mode_open")

## A parent ticks its leaves, a half-ticked parent shows the dash, staggered arrivals warn.
func _multi(oob) -> void:
	var view: OrderOfBattleView = oob.view_node()
	_press(view, PLATOON_ONE)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("attack: a click on a parent ticks every leaf under it and focuses it",
		oob.send_picks() == {SQUAD_ONE: true, SQUAD_TWO: true, SQUAD_THREE: true} and oob.selected_id() == PLATOON_ONE
		and _tick(view, PLATOON_ONE) == "all")
	_press(view, SQUAD_FOUR)
	await h._settle()
	view = oob.view_node()
	var arrival := view.find_child(HudArmyVocab.SEND_ARRIVAL_NAME, true, false) as Label
	h._assert_hud("attack: 33 soldiers picked, a half-ticked parent shows the dash (got %s, %s)" % [_text(view, "SendTallyNumber"), _tick(view, PLATOON_TWO)],
		_text(view, "SendTallyNumber") == "33" and _tick(view, PLATOON_TWO) == "some" and _tick(view, SQUAD_FIVE) == "none")
	h._assert_hud("attack: arrivals that differ read amber with the warning mark and the stagger sentence (got '%s' / '%s')" % [arrival.text, arrival.tooltip_text],
		arrival.text == "⚠ Arrive over 1–3 turns" and arrival.get_theme_color("font_color") == HudStyle.WARN
		and arrival.tooltip_text == "4th Squad arrives first and fights alone until the rest join.")
	_press(view, SQUAD_FOUR)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("attack: a second click on a ticked box unticks it", not oob.send_picks().has(SQUAD_FOUR) and _tick(view, SQUAD_FOUR) == "none")
	_press(view, SQUAD_FOUR)
	await h._settle()
	oob.view_node().chart().fit()
	await h._settle()
	await h._save("oob_attack_mode_multi")

## Nothing ticked: the one instruction and a greyed button. Then two ticked, one press, two orders.
func _empty_and_send(oob) -> void:
	var view: OrderOfBattleView = oob.view_node()
	for picked in oob.send_picks().keys():
		_press(oob.view_node(), int(picked))
	await h._settle()
	view = oob.view_node()
	h._assert_hud("attack: unticking every box leaves the bar saying what to do, the button off and no Clear",
		oob.send_picks().is_empty() and _text(view, HudArmyVocab.SEND_EMPTY_NAME) == "Pick units on the chart"
		and _go(view).disabled and view.find_child("SendClear", true, false) == null
		and view.find_child(HudArmyVocab.SEND_ARRIVAL_NAME, true, false) == null)
	view.chart().fit()
	await h._settle()
	await h._save("oob_attack_mode_empty")
	_press(view, SQUAD_ONE)
	_press(oob.view_node(), SQUAD_TWO)
	await h._settle()
	sent.clear()
	_go(oob.view_node()).pressed.emit()
	await h._settle()
	h._assert_hud("attack: two ticked leaves send exactly two `unit_attack` lines (%s)" % [_lines()],
		_lines() == ["unit_attack 0 %d %d" % [SQUAD_ONE, ENEMY], "unit_attack 0 %d %d" % [SQUAD_TWO, ENEMY]])
	h._assert_hud("attack: the mode ends, picks are cleared and the view stays open",
		oob.attack().is_empty() and oob.send_picks().is_empty() and oob.is_open())

## After the mode, the chart is the plain chart: a press selects and ticks nothing.
func _no_bleed(oob) -> void:
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("no bleed: no tick square or send bar remains", _tick_count(view) == 0
		and view.find_child(HudArmyVocab.SEND_BAR_NAME, true, false) == null)
	_press(view, SQUAD_FOUR)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("no bleed: a press selects only; the pick set stays empty and no tick appears",
		oob.selected_id() == SQUAD_FOUR and oob.send_picks().is_empty() and _tick_count(view) == 0)
	(view.find_child("March", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("no bleed: March on… opens its own mode on the selected unit alone",
		not oob.march().is_empty() and oob.send_picks().keys() == [SQUAD_FOUR] and oob.attack().is_empty())
	oob.escape()
	await h._settle()

## Esc, a mode switch and an army leaving sight each end the mode.
func _ends(oob) -> void:
	h._hud.show_attack_mode(ENEMY, SQUAD_ONE, 0)
	await h._settle()
	oob.escape()
	await h._settle()
	h._assert_hud("attack: Esc leaves the mode first, the view stays open, picks cleared",
		oob.attack().is_empty() and oob.send_picks().is_empty() and oob.is_open() and _tick_count(oob.view_node()) == 0)
	h._hud.show_attack_mode(ENEMY, SQUAD_ONE, 0)
	oob.open_help({HudArmyVocab.HELP_BAND_KEY: 7, HudArmyVocab.HELP_CAMP_KEY: "Rushford", HudArmyVocab.HELP_ARMY_KEY: "x",
		HudArmyVocab.HELP_TURNS_KEY: 3})
	await h._settle()
	h._assert_hud("attack: opening help mode ends attack mode and drops its picks",
		oob.attack().is_empty() and not oob.help().is_empty() and oob.send_picks().is_empty())
	oob.leave_send()
	h._hud.show_attack_mode(ENEMY, SQUAD_ONE, 0)
	await h._settle()
	h._hud.update_sighted_armies([])
	await h._settle()
	h._assert_hud("attack: the army leaving sight ends the mode and the banner goes",
		oob.attack().is_empty() and oob.is_open() and oob.view_node().find_child(HudArmyVocab.SEND_BAR_NAME, true, false) == null)
	h._hud.update_sighted_armies(_sighted())
	h._hud.show_attack_mode(ENEMY, SQUAD_ONE, 0)
	await h._settle()
	oob.close()
	oob.open_view()
	await h._settle()
	h._assert_hud("attack: closing the view ends the mode; a normal open carries no send node",
		oob.attack().is_empty() and oob.send_picks().is_empty() and _tick_count(oob.view_node()) == 0)

## A unit the server sends no walk row for has no way through: it cannot be ticked, and a muster point it cannot reach
## stops the send.
func _no_way(oob) -> void:
	oob.close()
	h._hud.update_attack_walks(_walks().filter(func(row: Dictionary) -> bool: return int(row["unit"]) != SQUAD_TWO))
	h._hud.show_attack_mode(ENEMY, SQUAD_ONE, 0)
	await h._settle()
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	var tip: String = view.chart()._get_tooltip(view.chart().box_screen_rect(SQUAD_TWO).get_center())
	h._assert_hud("attack: a unit with no way to the army cannot be ticked and says why (got '%s')" % tip,
		_tick(view, SQUAD_TWO) == "" and tip.contains(HudArmyVocab.NO_WAY_TEXT))
	view.chart().fit()
	await h._settle()
	await h._save("oob_attack_mode_no_way")
	h._hud.update_muster_points(_points())
	h._hud.update_muster_walks(_muster_walks().filter(func(row: Dictionary) -> bool: return int(row["unit"]) != SQUAD_ONE))
	oob.muster().choose(FORD)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("muster: a ticked unit with no way to the point stops the send (got '%s')" % _text(view, HudArmyVocab.SEND_ARRIVAL_NAME),
		_text(view, HudArmyVocab.SEND_ARRIVAL_NAME).ends_with(HudArmyVocab.NO_WAY_TEXT) and _go(view).disabled)
	await h._save("oob_muster_no_way")
	oob.close()
	h._hud.update_muster_points([])
	h._hud.update_muster_walks([])
	h._hud.update_attack_walks(_walks())

# ---- muster points (#987) ------------------------------------------------------------------------------------------

func _points() -> Array:
	return [{"id": RIDGE, "name": "Ridge", "x": RIDGE_TILE.x, "y": RIDGE_TILE.y, "is_default": false},
		{"id": FORD, "name": "Ford", "x": FORD_TILE.x, "y": FORD_TILE.y, "is_default": true}]

func _muster_walks() -> Array:
	var rows: Array = []
	for point in MUSTER_WALKS:
		for unit in MUSTER_WALKS[point]:
			rows.append({"unit": unit, "point": point, "turns": MUSTER_WALKS[point][unit]})
	return rows

func _menu_items(row: Node) -> Array:
	var popup := (row.find_child(HudMusterVocab.MENU_NAME, true, false) as MenuButton).get_popup()
	var out: Array = []
	for index in range(popup.item_count):
		out.append(popup.get_item_text(index))
	return out

func _menu_pick(row: Node, index: int) -> void:
	(row.find_child(HudMusterVocab.MENU_NAME, true, false) as MenuButton).get_popup().id_pressed.emit(index)

func _button_texts(node: Node) -> Array:
	return node.find_children("*", "Button", true, false).filter(func(b: Node) -> bool: return not (b is MenuButton)).map(
		func(b: Button) -> String: return b.text)

func _picker(view: Node) -> OptionButton:
	return view.find_child(HudMusterVocab.PICKER_NAME, true, false) as OptionButton

func _pick_item(view: Node, text: String) -> void:
	var drop := _picker(view)
	for index in range(drop.item_count):
		if drop.get_item_text(index) == text:
			drop.select(index)
			drop.item_selected.emit(index)
			return

func _arrival(view: Node) -> Label:
	return view.find_child(HudArmyVocab.SEND_ARRIVAL_NAME, true, false) as Label

## The send bar's picker: preselected on the default, the arrival line, the order token, no stagger warning.
func _muster_picker(oob) -> void:
	h._hud.update_muster_points(_points())
	h._hud.update_muster_walks(_muster_walks())
	h._hud.show_attack_mode(ENEMY, SQUAD_ONE, 0)
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	var drop := _picker(view)
	h._assert_hud("muster: attack mode opens with the picker on the default point (got '%s')" % [drop.get_item_text(drop.selected) if drop != null else "none"],
		drop != null and drop.get_item_text(drop.selected) == "Ford" and oob.muster().choice() == FORD
		and drop.item_count == 4 and drop.get_item_text(3) == HudMusterVocab.ADD_BUTTON_TEXT)
	_press(view, PLATOON_ONE)
	await h._settle()
	view = oob.view_node()
	var line := _arrival(view)
	h._assert_hud("muster: a chosen point says when all will be there, in place of the stagger warning (got '%s')" % [line.text],
		line.text == "All at Ford in 4 turns" and line.get_theme_color("font_color") != HudStyle.WARN and line.tooltip_text == ""
		and oob.send_picks().size() == 3)
	h._assert_hud("muster: with a point chosen a box's badge is its turns to the point (leaf '%s', 1st Platoon '%s')" % [_badge(view, SQUAD_ONE), _badge(view, PLATOON_ONE)],
		_badge(view, SQUAD_ONE) == "2" and _badge(view, PLATOON_ONE) == "4")
	var bar_icon := view.find_child(HudMusterVocab.PICKER_ICON_NAME, true, false) as TextureRect
	h._assert_hud("muster: the send bar's picker wears the muster icon left of its label",
		bar_icon != null and bar_icon.texture != null and bar_icon.get_parent() == _picker(view).get_parent()
		and bar_icon.get_index() == 0)
	var muster_button := view.find_child(HudMusterVocab.MANAGER_BUTTON_NAME, true, false) as Button
	h._assert_hud("muster: the top-bar button is icon-only with `Muster points` as its tooltip",
		muster_button != null and muster_button.text == "" and muster_button.icon != null and muster_button.tooltip_text == "Muster points")
	view.chart().fit()
	await h._settle()
	await h._save("oob_attack_muster_picker")
	_pick_item(view, "Ridge")
	await h._settle()
	view = oob.view_node()
	h._assert_hud("muster: picking another point changes the time and leaves the ticks alone (got '%s')" % [_arrival(view).text],
		_arrival(view).text == "All at Ridge in 2 turns" and oob.send_picks().size() == 3)
	_pick_item(view, HudMusterVocab.PICKER_NONE_TEXT)
	await h._settle()
	view = oob.view_node()
	h._assert_hud("muster: with None the badges go back to turns to the army (leaf '%s', 1st Platoon '%s')" % [_badge(view, SQUAD_ONE), _badge(view, PLATOON_ONE)],
		_badge(view, SQUAD_ONE) == "2" and _badge(view, PLATOON_ONE) == "3")
	h._assert_hud("muster: None brings back the ordinary arrival line and its warning (got '%s')" % [_arrival(view).text],
		_arrival(view).text == "⚠ Arrive over 2–3 turns" and oob.muster().choice() == HudMusterVocab.NO_POINT)
	_pick_item(view, "Ridge")
	await h._settle()
	sent.clear()
	_go(oob.view_node()).pressed.emit()
	await h._settle()
	h._assert_hud("muster: every order carries the chosen hex (%s)" % [_lines()],
		_lines() == ["unit_attack 0 %d %d muster=12,8" % [SQUAD_ONE, ENEMY], "unit_attack 0 %d %d muster=12,8" % [SQUAD_TWO, ENEMY],
			"unit_attack 0 %d %d muster=12,8" % [SQUAD_THREE, ENEMY]])
	# A mode opened with no default starts on None.
	h._hud.update_muster_points([{"id": RIDGE, "name": "Ridge", "x": RIDGE_TILE.x, "y": RIDGE_TILE.y, "is_default": false}])
	h._hud.show_attack_mode(ENEMY, SQUAD_ONE, 0)
	await h._settle()
	drop = _picker(oob.view_node())
	h._assert_hud("muster: with no default the picker starts on None", drop.get_item_text(drop.selected) == "None" and oob.muster().choice() == -1)
	h._hud.update_muster_points(_points())
	await _muster_chooser(oob)
	await _muster_status(oob)
	oob.leave_send()

## The March on... chooser carries the picker (and the arrival under it); help mode, the recall chooser and a plain open do not.
func _muster_chooser(oob) -> void:
	oob.leave_send()
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("muster no bleed: a plain open of the view carries no picker", _picker(view) == null)
	oob.open_help({HudArmyVocab.HELP_BAND_KEY: 7, HudArmyVocab.HELP_CAMP_KEY: "Rushford", HudArmyVocab.HELP_ARMY_KEY: "x",
		HudArmyVocab.HELP_TURNS_KEY: 3})
	await h._settle()
	h._assert_hud("muster no bleed: help mode carries no picker", _picker(oob.view_node()) == null and not oob.help().is_empty())
	oob.leave_send()
	# Leaving help mode closes the view.
	oob.open_view()
	await h._settle()
	(oob.view_node().find_child("Recall", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("muster no bleed: Recall carries no picker", _picker(oob.view_node()) == null and oob.recall_mode())
	oob.escape()
	oob.select_unit(PLATOON_ONE)
	(oob.view_node().find_child("March", true, false) as Button).pressed.emit()
	await h._settle()
	view = oob.view_node()
	var drop := _picker(view)
	h._assert_hud("muster: the March on... chooser carries the picker, on the default point",
		drop != null and drop.get_item_text(drop.selected) == "Ford" and not oob.march().is_empty())
	var chooser_icon := view.find_child(HudMusterVocab.PICKER_ICON_NAME, true, false) as TextureRect
	h._assert_hud("muster: the March chooser's picker wears the muster icon too",
		chooser_icon != null and chooser_icon.texture != null and chooser_icon.get_index() == 0
		and chooser_icon.get_parent() == drop.get_parent())
	var line := view.find_child(HudArmyVocab.SEND_ARRIVAL_NAME, true, false) as Label
	h._assert_hud("muster: the chooser says when the ticked Squads are all there (got '%s')" % [line.text if line != null else ""],
		line != null and line.text.begins_with("All at Ford in "))
	h._assert_hud("muster: the chooser's boxes show their turns to the point too (3rd Squad '%s')" % [_badge(view, SQUAD_THREE)],
		_badge(view, SQUAD_THREE) == "4")
	view.chart().fit()
	await h._settle()
	await h._save("oob_march_muster_picker")
	oob.escape()
	await h._settle()

## A unit gathering at its hex reads `Mustering · 2 of 3 in` on its box and in the detail column.
func _muster_status(oob) -> void:
	var units := _units()
	var gathering: Dictionary = units[4]
	gathering["status"] = "mustering"
	gathering["has_muster"] = true
	gathering["muster_x"] = FORD_TILE.x
	gathering["muster_y"] = FORD_TILE.y
	gathering["muster_in"] = 2
	gathering["muster_of"] = 3
	h._hud.update_army(units)
	oob.select_unit(SQUAD_ONE)
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	var box := view.find_child("Unit_%d" % SQUAD_ONE, true, false)
	var where := box.find_child(HudMusterVocab.BOX_LINE_NAME, true, false) as Label
	var status := view.find_child("OrderFacts", true, false) as Label
	h._assert_hud("muster: a gathering unit's box says how many are in (got '%s')" % [where.text if where != null else ""],
		where != null and where.text == "Mustering · 2 of 3 in")
	h._assert_hud("muster: the line under its order says the same (got '%s')" % [status.text if status != null else ""],
		status != null and status.text.begins_with("Mustering · 2 of 3 in"))
	view.chart().fit()
	await h._settle()
	await h._save("oob_muster_status")
	h._hud.update_army(_units())
	await h._settle()

## The manager list: the star, the name, rename, delete and a new point from the map.
func _muster_manager(oob) -> void:
	oob.open_view()
	await h._settle()
	var view: OrderOfBattleView = oob.view_node()
	h._assert_hud("muster manager: the list is shut until the button is pressed", view.muster_list() == null)
	(view.find_child(HudMusterVocab.MANAGER_BUTTON_NAME, true, false) as Button).pressed.emit()
	await h._settle()
	view = oob.view_node()
	var list: Control = view.muster_list()
	h._assert_hud("muster manager: one row per point and a `+ New on the map` row",
		list != null and list.find_child(HudMusterVocab.MANAGER_ROW_NAME_FORMAT % RIDGE, true, false) != null
		and list.find_child(HudMusterVocab.MANAGER_ROW_NAME_FORMAT % FORD, true, false) != null
		and (list.find_child(HudMusterVocab.ADD_BUTTON_NAME, true, false) as Button).text == "+ New on the map")
	var ford_row := list.find_child(HudMusterVocab.MANAGER_ROW_NAME_FORMAT % FORD, true, false)
	var ridge_row := list.find_child(HudMusterVocab.MANAGER_ROW_NAME_FORMAT % RIDGE, true, false)
	h._assert_hud("muster manager: the default's star is filled, the other hollow",
		(ford_row.find_child(HudMusterVocab.STAR_NAME, true, false) as Button).text == HudMusterVocab.STAR_ON_TEXT
		and (ridge_row.find_child(HudMusterVocab.STAR_NAME, true, false) as Button).text == HudMusterVocab.STAR_OFF_TEXT)
	await h._save("oob_muster_manager")
	h._assert_hud("muster manager: a point row has a ⋯ menu and neither ✎ nor ✕",
		ridge_row.find_child(HudMusterVocab.MENU_NAME, true, false) is MenuButton
		and _menu_items(ridge_row) == ["Rename", "Delete"] and _button_texts(ridge_row).find("✎") < 0 and _button_texts(ridge_row).find("✕") < 0)
	sent.clear()
	(ridge_row.find_child(HudMusterVocab.STAR_NAME, true, false) as Button).pressed.emit()
	(ford_row.find_child(HudMusterVocab.STAR_NAME, true, false) as Button).pressed.emit()
	_menu_pick(ridge_row, 1)
	h._assert_hud("muster manager: star, clear the star and Delete send the three verbs (%s)" % [_lines()],
		_lines() == ["muster_default 0 %d" % RIDGE, "muster_default 0 none", "muster_remove 0 %d" % RIDGE])
	# Rename: the menu's Rename swaps the name for a field (no client length cap; the server refuses a long name); Enter sends it.
	_menu_pick(ridge_row, 0)
	await h._settle()
	view = oob.view_node()
	var edit := view.muster_list().find_child(HudMusterVocab.EDIT_NAME, true, false) as LineEdit
	h._assert_hud("muster manager: rename opens a field holding the name, with no client-side length cap",
		edit != null and edit.text == "Ridge" and edit.max_length == 0)
	var rename_view: Control = oob.view_node().muster_list()
	var save := rename_view.find_child(HudMusterVocab.CONFIRM_BUTTON_NAME, true, false) as Button
	var rename_edit := rename_view.find_child(HudMusterVocab.EDIT_NAME, true, false) as LineEdit
	var rename_cancel := rename_view.find_child(HudMusterVocab.ADD_CANCEL_NAME, true, false) as Control
	var gap_right: float = rename_view.global_position.x + rename_view.size.x - (rename_cancel.global_position.x + rename_cancel.size.x)
	h._assert_hud("muster manager: the rename field fills the row, ✓ ✕ at the right edge (field %d wide, ✕ %d px from the edge)" % [rename_edit.size.x, gap_right],
		rename_edit.size.x > HudMusterVocab.MANAGER_WIDTH * 0.45 and gap_right <= float(HudMusterVocab.MANAGER_PADDING) + 2.0)
	h._assert_hud("muster manager: the rename row ends in a primary ✓ (`Save`) and a ✕",
		save != null and save.text == "✓" and save.tooltip_text == "Save" and not save.disabled
		and rename_view.find_child(HudMusterVocab.ADD_CANCEL_NAME, true, false) != null)
	await h._save("oob_muster_manager_rename")
	sent.clear()
	edit.text_submitted.emit("Low Ridge")
	h._assert_hud("muster manager: Enter in the field sends muster_rename (%s)" % [_lines()], _lines() == ["muster_rename 0 %d Low Ridge" % RIDGE])
	# A new point: the map pick commits a hex, the name field appears prefilled, Enter adds it.
	await h._settle()
	oob.muster()._commit_pick({TargetingController.PICK_TILE_KEY: NEW_TILE})
	await h._settle()
	view = oob.view_node()
	edit = view.muster_list().find_child(HudMusterVocab.EDIT_NAME, true, false) as LineEdit
	h._assert_hud("muster manager: a picked hex opens the name field with `Muster 1` ready (got '%s')" % [edit.text if edit != null else ""],
		edit != null and edit.text == "Muster 1")
	var new_view: Control = view.muster_list()
	var new_save := new_view.find_child(HudMusterVocab.CONFIRM_BUTTON_NAME, true, false) as Button
	var coords := new_view.find_child(HudMusterVocab.COORDS_NAME, true, false) as Label
	h._assert_hud("muster manager: the hex sits on a small dim line UNDER the field (got '%s')" % [coords.text if coords != null else ""],
		coords != null and coords.text == "(5, 6)" and coords.global_position.y >= edit.global_position.y + edit.size.y
		and coords.get_theme_color("font_color") == HudStyle.INK_DIM)
	edit.text_changed.emit("  ")
	h._assert_hud("muster manager: ✓ is disabled while the name is blank", new_save != null and new_save.disabled)
	edit.text = "Muster 1"
	edit.text_changed.emit("Muster 1")
	await h._save("oob_muster_manager_new")
	sent.clear()
	edit.text_submitted.emit("Hill camp")
	h._assert_hud("muster manager: Enter sends muster_add with the hex (%s)" % [_lines()], _lines() == ["muster_add 0 5 6 Hill camp"])
	# Esc puts away a rename first, then the list.
	oob.muster().start_rename(FORD)
	oob.escape()
	h._assert_hud("muster manager: Esc ends a rename, then shuts the list",
		oob.muster().model()["editing"] == -1 and oob.muster().is_manager_open())
	oob.escape()
	h._assert_hud("muster manager: a second Esc shuts the list and keeps the view", not oob.muster().is_manager_open() and oob.is_open())
	await h._settle()
	await _picker_started_add(oob)

## A point started from the send picker finishes the job: ✓ shuts the list, and when the snapshot carries the point the picker
## lands on it.
func _picker_started_add(oob) -> void:
	oob.muster().escape()
	h._hud.show_attack_mode(ENEMY, SQUAD_ONE, 0)
	await h._settle()
	_pick_item(oob.view_node(), HudMusterVocab.ADD_BUTTON_TEXT)
	oob.muster()._commit_pick({TargetingController.PICK_TILE_KEY: NEW_TILE})
	await h._settle()
	sent.clear()
	oob.view_node().muster_list().find_child(HudMusterVocab.EDIT_NAME, true, false).text_submitted.emit("Hill camp")
	await h._settle()
	h._assert_hud("muster picker: saving a point started from the picker shuts the list (%s)" % [_lines()],
		_lines() == ["muster_add 0 5 6 Hill camp"] and oob.view_node().muster_list() == null)
	var points := _points()
	points.append({"id": 9, "name": "Hill camp", "x": NEW_TILE.x, "y": NEW_TILE.y, "is_default": false})
	h._hud.update_muster_points(points)
	await h._settle()
	var drop := _picker(oob.view_node())
	h._assert_hud("muster picker: once the snapshot carries it the picker lands on the new point (got '%s')" % [drop.get_item_text(drop.selected)],
		oob.muster().choice() == 9 and drop.get_item_text(drop.selected) == "Hill camp")
	oob.leave_send()
	h._hud.update_muster_points(_points())
