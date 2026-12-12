extends RefCounted

## "Sighting is a decision" (`docs/plan_battles.md`): an enemy army entering sight is a row on the event dock
## with Attack / Keep going, an Attack picker of the player's own units that can go, the order of battle's
## March picker listing sighted armies beside bands, the home guard's "Send out at…", and the chase status line.
##
## **THE COMMAND LINES ARE ASSERTED BY EQUALITY** through the real `Main.format_unit_order`.

const EXPECTED_CHECKPOINTS := 28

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

var h
var _sent_units: Array = []

func _sighted() -> Array:
	return [
		{"unit": SPEARS_UNIT, "faction": SPEARS_FACTION, "unit_name": "Riverfolk Spears",
			"people_name": "Riverfolk", "x": 14, "y": 9, "size": SPEARS_SIZE, "first_seen_turn": ROW_TURN, "in_sight": true},
		{"unit": LONE_UNIT, "faction": SPEARS_FACTION, "unit_name": "Reed Scout", "people_name": "Riverfolk",
			"x": 20, "y": 3, "size": LONE_SIZE, "first_seen_turn": ROW_TURN, "in_sight": true},
	]

func _row() -> Dictionary:
	return {"tick": ROW_TURN, "kind": "army_sighted", "faction": 0, "seq": ROW_SEQ,
		"label": "Riverfolk: Riverfolk Spears sighted at (14, 9), 12 warriors; 3 hexes east of 2nd Squad",
		"detail": "unit=%d faction=%d x=14 y=9 size=%d near_unit=%d near_name=2nd Squad distance=3 direction=east"
			% [SPEARS_UNIT, SPEARS_FACTION, SPEARS_SIZE, NEAR_UNIT]}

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
	h._hud.show_attack_picker(SPEARS_UNIT, NEAR_UNIT, 0)
	await h._settle()
	var oob = h._hud.order_of_battle()
	var picker: AttackPickerPanel = oob.attack_picker()
	h._assert_hud("sighting: the attack picker opens", picker != null and picker.visible)
	if picker == null:
		return
	h._assert_hud("sighting: it preselects the near unit", picker.selected_unit() == NEAR_UNIT)
	h._assert_hud("sighting: the home guard is offered as 'Send the home guard out'",
		_has_button_text(picker, HudArmyVocab.ATTACK_HOME_GUARD))
	h._assert_hud("sighting: a unit with a fight on its hands is not offered", picker.find_child("Pick_%d" % ArmyFx.ROOT, true, false) == null)
	await h._save("sighting_attack_picker")
	_sent_units.clear()
	(picker.find_child("AttackConfirm", true, false) as Button).pressed.emit()
	h._assert_hud("sighting: Attack sends the unit at the army",
		_sent_units.size() == 1 and String(MAIN_SCRIPT.format_unit_order(_sent_units[0]).get("line", ""))
		== "unit_attack 0 %d %d" % [NEAR_UNIT, SPEARS_UNIT])
	h._assert_hud("sighting: the picker closes after the order", not picker.visible)

func _has_button_text(root: Node, text: String) -> bool:
	for node in root.find_children("*", "Button", true, false):
		if (node as Button).text == text:
			return true
	return false

func _march_picker() -> void:
	var units := ArmyFx.marching()
	h._hud.update_army(units)
	var oob = h._hud.order_of_battle()
	if not oob.is_open():
		oob.open()
	oob.focus_unit(ArmyFx.BAND_UNIT)
	oob.select_unit(4)
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	await h._settle()
	var panel: OrderOfBattlePanel = oob.panel()
	var march := panel.find_child("MarchPicker", true, false) as OptionButton
	h._assert_hud("sighting: the March picker lists sighted armies beside bands", march != null)
	if march != null:
		var labels: Array = []
		for i in march.item_count:
			labels.append(march.get_item_text(i))
		h._assert_hud("sighting: an army reads 'Riverfolk Spears · Riverfolk · 12 warriors' (got %s)" % [labels],
			labels.has("Riverfolk Spears · Riverfolk · 12 warriors")
			and labels.has("Reed Scout · Riverfolk · 1 warrior"))
		await h._save("sighting_march_picker")
		_sent_units.clear()
		march.select(march.item_count - 2)
		march.item_selected.emit(march.item_count - 2)
		(panel.find_child("MarchButton", true, false) as Button).pressed.emit()
		h._assert_hud("sighting: choosing an army sends unit_attack, not unit_march",
			_sent_units.size() == 1 and String(MAIN_SCRIPT.format_unit_order(_sent_units[0]).get("line", ""))
			== "unit_attack 0 4 %d" % SPEARS_UNIT)
	oob.select_unit(ArmyFx.HOME)
	await h._settle()
	var send := panel.find_child("SendOutPicker", true, false) as OptionButton
	h._assert_hud("sighting: the home guard's Orders tab offers 'Send out at…'", send != null
		and send.get_item_text(0) == HudArmyVocab.SEND_OUT_PLACEHOLDER)
	if send != null:
		h._assert_hud("sighting: it lists armies only (placeholder + 2), never bands (got %d)" % send.item_count,
			send.item_count == 3)
		await h._save("sighting_send_out")
		_sent_units.clear()
		send.select(1)
		send.item_selected.emit(1)
		(panel.find_child("SendOutButton", true, false) as Button).pressed.emit()
		h._assert_hud("sighting: Send out sends the home guard at the army",
			_sent_units.size() == 1 and String(MAIN_SCRIPT.format_unit_order(_sent_units[0]).get("line", ""))
			== "unit_attack 0 %d %d" % [ArmyFx.HOME, SPEARS_UNIT])
	var chasing := ArmyFx.marching()
	chasing[4]["target_unit"] = SPEARS_UNIT
	chasing[4]["target_band"] = 0
	chasing[4]["target_name"] = "Riverfolk Spears"
	h._assert_hud("sighting: a unit chasing an army reads 'Chasing the Riverfolk Spears' (got '%s')"
		% HudArmyVocab.status_line(chasing[4]),
		HudArmyVocab.status_line(chasing[4]) == "Chasing the Riverfolk Spears")
	h._hud.update_army(chasing)
	oob.select_unit(CHASER)
	await h._settle()
	await h._save("sighting_chasing")

## A LAST-SEEN army (`in_sight` false) is drawn on the map and read on its card, and is never a TARGET: the server
## refuses `unit_attack` on it (`not_sighted`), so no list or button may offer it.
func _last_seen_not_offered() -> void:
	var ghost := {"unit": GHOST_ARMY, "faction": SPEARS_FACTION, "unit_name": GHOST_NAME, "people_name": "Riverfolk",
		"x": 3, "y": 3, "size": 9, "first_seen_turn": ROW_TURN - 6, "in_sight": false, "last_seen_turn": ROW_TURN - 2}
	var list := _sighted()
	list.append(ghost)
	h._hud.update_sighted_armies(list)
	var oob = h._hud.order_of_battle()
	oob.focus_unit(ArmyFx.BAND_UNIT)
	oob.select_unit(4)
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	await h._settle()
	var march := oob.panel().find_child("MarchPicker", true, false) as OptionButton
	h._assert_hud("sighting: a last-seen army is not offered by March on...", march != null
		and not _picker_text(march).contains(GHOST_NAME) and _picker_text(march).contains("Riverfolk Spears"))
	oob.select_unit(ArmyFx.HOME)
	await h._settle()
	var send := oob.panel().find_child("SendOutPicker", true, false) as OptionButton
	h._assert_hud("sighting: a last-seen army is not offered by Send out at...", send != null
		and not _picker_text(send).contains(GHOST_NAME))
	oob.open_attack_picker(GHOST_ARMY, 4, 0)
	await h._settle()
	h._assert_hud("sighting: the attack picker does not open on a last-seen army",
		oob.attack_picker() == null or not oob.attack_picker().visible)
	var dock: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(dock)
	await h.get_tree().process_frame
	dock.set_sighted_armies(list)
	var row := _row()
	row["seq"] = ROW_SEQ + 1
	row["detail"] = "unit=%d faction=%d x=3 y=3 size=9 near_unit=%d near_name=2nd Squad distance=3 direction=east" \
		% [GHOST_ARMY, SPEARS_FACTION, NEAR_UNIT]
	dock.ingest_events([row])
	await h._settle()
	h._assert_hud("sighting: the dock row of an army out of sight loses Attack and says so",
		dock.find_child("AttackLink", true, false) == null and dock.find_child("OutOfSightNote", true, false) != null)
	dock.queue_free()
	await h._settle()
	h._hud.update_sighted_armies(_sighted())

func _picker_text(picker: OptionButton) -> String:
	var text := ""
	for i in picker.item_count:
		text += picker.get_item_text(i) + "\n"
	return text
