extends RefCounted

## "Sighting is a decision" (`docs/plan_battles.md`): an enemy army entering sight is a row on the event dock
## with Attack / Keep going, Attack mode on the order of battle (tick the units to send), the order of battle's
## March picker listing sighted armies beside bands, the home guard's "Send out at…", and the chase status line.
##
## **THE COMMAND LINES ARE ASSERTED BY EQUALITY** through the real `Main.format_unit_order`.

const EXPECTED_CHECKPOINTS := 22

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const EVENT_DOCK_SCENE := preload("res://src/ui/EventDockPanel.tscn")

const SPEARS_UNIT := 900
const SPEARS_FACTION := 2
const SPEARS_SIZE := 12
const LONE_UNIT := 901
const LONE_SIZE := 1
const NEAR_UNIT := 5
const ROW_SEQ := 9901
const ROW_TURN := 41
const CHASER := 5
const GHOST_ARMY := 905
const GHOST_NAME := "Mist Walkers"
## Where the sighted Spears stand and where the last-seen Mist Walkers were (`_sighted`, `_last_seen_not_offered`).
const SPEARS_TILE := Vector2i(14, 9)
const GHOST_TILE := Vector2i(3, 3)

var h
var _sent_units: Array = []

func _sighted() -> Array:
	return [
		{"unit": SPEARS_UNIT, "faction": SPEARS_FACTION, "unit_name": "Riverfolk Spears",
			"people_name": "Riverfolk", "x": 14, "y": 9, "size_low": SPEARS_SIZE, "size_high": SPEARS_SIZE, "first_seen_turn": ROW_TURN, "in_sight": true},
		{"unit": LONE_UNIT, "faction": SPEARS_FACTION, "unit_name": "Reed Scout", "people_name": "Riverfolk",
			"x": 20, "y": 3, "size_low": LONE_SIZE, "size_high": LONE_SIZE, "first_seen_turn": ROW_TURN, "in_sight": true},
	]

func _row() -> Dictionary:
	return {"tick": ROW_TURN, "kind": "army_sighted", "faction": 0, "seq": ROW_SEQ,
		"label": "Riverfolk: Riverfolk Spears sighted at (14, 9), 12 warriors; 3 hexes east of 2nd Squad",
		"detail": "unit=%d faction=%d x=14 y=9 size_low=%d size_high=%d near_unit=%d near_name=2nd Squad distance=3 direction=east"
			% [SPEARS_UNIT, SPEARS_FACTION, SPEARS_SIZE, SPEARS_SIZE, NEAR_UNIT]}

func run(harness) -> void:
	h = harness
	h._hud.unit_order_requested.connect(func(payload: Dictionary) -> void: _sent_units.append(payload))
	var line := func(p: Dictionary) -> String: return String(MAIN_SCRIPT.format_unit_order(p).get("line", ""))
	h._assert_hud("sighting cmd: unit_attack names the unit and the army",
		line.call({"verb": "attack", "faction": 0, "unit": 5, "enemy_unit": 900}) == "unit_attack 0 5 900")
	h._assert_hud("sighting cmd: an attack with no army declines",
		line.call({"verb": "attack", "faction": 0, "unit": 5}) == "")

	h._hud.update_army(ArmyFx.marching())
	h._hud.update_sighted_armies(_sighted())
	await _dock_row()
	await _picker()
	await _march_picker()
	await _last_seen_not_offered()

func _dock_row() -> void:
	FactionNames.update([{"faction": SPEARS_FACTION, "name": "Riverfolk"}])
	var dock: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(dock)
	await h.get_tree().process_frame
	dock.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	for channel in HudEventVocab.CHANNEL_ORDER:
		dock.set_channel_enabled(String(channel), true)
	dock.reset()
	dock.set_expanded(true)
	dock.set_sighted_armies(_sighted())
	dock.ingest_events([_row()])
	await h._settle()
	var attacks: Array = []
	dock.army_attack_requested.connect(func(e: int, u: int, b: int) -> void: attacks.append([e, u, b]))
	var event: Dictionary = dock._events[0] if not dock._events.is_empty() else {}
	var label: String = dock._row_label(event) if not event.is_empty() else "(no row)"
	h._assert_hud("sighting: the row reads in on-screen words (got '%s')" % label,
		label == "2nd Squad sights the Riverfolk Spears (12 warriors), 3 hexes east")
	h._assert_hud("sighting: the row is Notable", String(event.get("rung", "")) == HudEventVocab.RUNG_NOTABLE)
	var attack := dock.find_child("AttackLink", true, false) as Button
	var keep := dock.find_child("KeepGoingLink", true, false) as Button
	h._assert_hud("sighting: the row offers Attack and Keep going while the army is in sight",
		attack != null and keep != null)
	await h._save("sighting_row")
	if attack != null:
		attack.pressed.emit()
	h._assert_hud("sighting: Attack asks for the army and the near unit", attacks == [[SPEARS_UNIT, NEAR_UNIT, 0]])
	dock.set_sighted_armies([_sighted()[1]])
	await h._settle()
	h._assert_hud("sighting: the buttons go once the army leaves sight",
		dock.find_child("AttackLink", true, false) == null)
	dock.set_sighted_armies(_sighted())
	await h._settle()
	keep = dock.find_child("KeepGoingLink", true, false) as Button
	if keep != null:
		keep.pressed.emit()
	await h._settle()
	h._assert_hud("sighting: Keep going dismisses the buttons and sends nothing",
		dock.find_child("AttackLink", true, false) == null and _sent_units.is_empty())
	dock.queue_free()
	await h._settle()
	FactionNames.reset()

func _picker() -> void:
	h._hud.update_attack_walks([{"unit": NEAR_UNIT, "enemy_unit": SPEARS_UNIT, "turns": 2}])
	h._hud.show_attack_mode(SPEARS_UNIT, NEAR_UNIT, 0)
	await h._settle()
	var oob = h._hud.order_of_battle()
	h._assert_hud("sighting: Attack opens the order of battle aimed at the army",
		oob.is_open() and oob.attack() == {"enemy": SPEARS_UNIT})
	h._assert_hud("sighting: the near unit starts ticked", oob.send_picks() == {NEAR_UNIT: true})
	await h._save("sighting_attack_mode")
	_sent_units.clear()
	(oob.view_node().find_child(HudArmyVocab.SEND_GO_NAME, true, false) as Button).pressed.emit()
	h._assert_hud("sighting: Attack sends the unit at the army",
		_sent_units.size() == 1 and String(MAIN_SCRIPT.format_unit_order(_sent_units[0]).get("line", ""))
		== "unit_attack 0 %d %d" % [NEAR_UNIT, SPEARS_UNIT])
	h._assert_hud("sighting: the mode ends after the order and the view stays open",
		oob.attack().is_empty() and oob.send_picks().is_empty() and oob.is_open())
	oob.close()
	h._hud.update_attack_walks([])

func _march_picker() -> void:
	var units := ArmyFx.marching()
	h._hud.update_army(units)
	var oob = h._hud.order_of_battle()
	oob.open_view()
	await h._settle()
	var panel: OrderOfBattleView = oob.view_node()
	(panel.find_child("March", true, false) as Button).pressed.emit()
	await h._settle()
	oob.toggle_send(4)
	await h._settle()
	var pick := panel.find_child(HudArmyVocab.SEND_GO_NAME, true, false) as Button
	h._assert_hud("sighting: March on… arms a map pick for its target from the send bar", pick != null and not pick.disabled)
	if pick != null:
		pick.pressed.emit()
		await h._settle()
		await h._save("sighting_march_picker")
		_sent_units.clear()
		h._hud.notify_targeting_click({"x": SPEARS_TILE.x, "y": SPEARS_TILE.y})
		var chases := 0
		for payload in _sent_units:
			var line := String(MAIN_SCRIPT.format_unit_order(payload).get("line", ""))
			if line.begins_with("unit_attack 0 ") and line.ends_with(" %d" % SPEARS_UNIT):
				chases += 1
		h._assert_hud("sighting: clicking a sighted army on the map sends unit_attack, not unit_march",
			chases > 0 and chases == _sent_units.size())
		h._assert_hud("sighting: after the send a unit that was sent is on show, on its Orders tab",
			_sent_units.any(func(payload: Dictionary) -> bool:
				return int(payload.get(HudArmyVocab.PAYLOAD_UNIT, 0)) == int(oob._selected))
			and String(oob._tab) == HudArmyVocab.TAB_ORDERS)
	var chasing := ArmyFx.marching()
	chasing[4]["target_unit"] = SPEARS_UNIT
	chasing[4]["target_band"] = 0
	chasing[4]["target_name"] = "Riverfolk Spears"
	h._assert_hud("sighting: a unit sent at an army reads 'Marching on the Riverfolk Spears' (got '%s')"
		% HudArmyVocab.status_line(chasing[4]),
		HudArmyVocab.status_line(chasing[4]) == "Marching on the Riverfolk Spears")
	h._hud.update_army(chasing)
	oob.select_unit(CHASER)
	await h._settle()
	await h._save("sighting_chasing")
	await _order_line_checks(oob, chasing)

## A LAST-SEEN army (`in_sight` false) is drawn on the map and read on its card, and is never a TARGET: the server
## refuses `unit_attack` on it (`not_sighted`), so no list or button may offer it.
func _last_seen_not_offered() -> void:
	var ghost := {"unit": GHOST_ARMY, "faction": SPEARS_FACTION, "unit_name": GHOST_NAME, "people_name": "Riverfolk",
		"x": 3, "y": 3, "size_low": 9, "size_high": 9, "first_seen_turn": ROW_TURN - 6, "in_sight": false, "last_seen_turn": ROW_TURN - 2}
	var list := _sighted()
	list.append(ghost)
	h._hud.update_sighted_armies(list)
	var oob = h._hud.order_of_battle()
	oob.open_view()
	await h._settle()
	(oob.view_node().find_child("March", true, false) as Button).pressed.emit()
	await h._settle()
	oob.toggle_send(4)
	await h._settle()
	(oob.view_node().find_child(HudArmyVocab.SEND_GO_NAME, true, false) as Button).pressed.emit()
	await h._settle()
	_sent_units.clear()
	h._hud.notify_targeting_click({"x": GHOST_TILE.x, "y": GHOST_TILE.y})
	h._assert_hud("sighting: a click on a last-seen army is refused: nothing is sent and the pick stays armed",
		_sent_units.is_empty() and h._hud._targeting.is_verb_pick_armed(HudArmyVocab.PICK_MISSION_MARCH))
	h._hud._targeting.disarm_verb_picks()
	oob.open_attack(GHOST_ARMY, 4, 0)
	await h._settle()
	h._assert_hud("sighting: attack mode does not open on a last-seen army", oob.attack().is_empty())
	var dock: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(dock)
	await h.get_tree().process_frame
	dock.set_sighted_armies(list)
	var row := _row()
	row["seq"] = ROW_SEQ + 1
	row["detail"] = "unit=%d faction=%d x=3 y=3 size_low=9 size_high=9 near_unit=%d near_name=2nd Squad distance=3 direction=east" \
		% [GHOST_ARMY, SPEARS_FACTION, NEAR_UNIT]
	dock.ingest_events([row])
	await h._settle()
	h._assert_hud("sighting: the dock row of an army out of sight loses Attack and says so",
		dock.find_child("AttackLink", true, false) == null and dock.find_child("OutOfSightNote", true, false) != null)
	dock.queue_free()
	await h._settle()
	h._hud.update_sighted_armies(_sighted())


## The order is said once, at the head of the Orders tab: from the turn it is given, with a link to the place, and nothing about it
## in the header. The link closes the view and asks for the army's hex.
func _order_line_checks(oob, chasing: Array) -> void:
	var gathering := chasing.duplicate(true)
	for unit in gathering:
		if int(unit["id"]) == CHASER:
			unit["status"] = HudArmyVocab.STATUS_ASSEMBLING
	h._hud.update_army(gathering)
	oob.select_unit(CHASER)
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	await h._settle()
	var view: Control = oob.view_node()
	var line := view.find_child("StatusLine", true, false) as Button
	h._assert_hud("order line: the turn it is given it already says where (got '%s')" % (line.text if line != null else "no link"),
		line != null and line.text == HudArmyVocab.ORDER_LINK_FORMAT % "Marching on the Riverfolk Spears")
	h._assert_hud("order line: the header has no second status for a unit that is away",
		view.find_child(HudArmyVocab.STATUS_NAME, true, false) == null)
	var facts := view.find_child("OrderFacts", true, false) as Label
	h._assert_hud("order line: under it, when it sets out and its food (got '%s')" % (facts.text if facts != null else ""),
		facts != null and facts.text.begins_with(HudArmyVocab.ORDER_SETS_OUT_NEXT + " · ") and facts.text.contains("of food"))
	var source := view.find_child("OrdersSource", true, false) as Label
	h._assert_hud("order line: whose fighting orders it follows stands on its own row over the Stance",
		source != null and view.find_child("OrdersSourceRow", true, false).is_ancestor_of(source))
	await h._save("sighting_order_line")
	gathering = gathering.duplicate(true)
	for unit in gathering:
		if int(unit["id"]) == CHASER:
			unit["in_supply"] = false
	h._hud.update_army(gathering)
	await h._settle()
	facts = view.find_child("OrderFacts", true, false) as Label
	h._assert_hud("order line: out of supply is said there, in amber (got '%s')" % (facts.text if facts != null else ""),
		facts != null and facts.text.contains(HudArmyVocab.SUPPLY_OUT_TEXT)
		and facts.get_theme_color("font_color") == HudStyle.WARN)
	var asked: Array = []
	var on_place := func(x: int, y: int) -> void: asked.append(Vector2i(x, y))
	h._hud.alert_focus_requested.connect(on_place)
	(view.find_child("StatusLine", true, false) as Button).pressed.emit()
	await h._settle()
	h._hud.alert_focus_requested.disconnect(on_place)
	h._assert_hud("order line: pressed, it closes the view and shows the army's hex (got %s)" % str(asked),
		asked == [SPEARS_TILE] and not oob.is_open())
	h._hud.update_army(chasing)
	oob.open_view(CHASER)
	await h._settle()
