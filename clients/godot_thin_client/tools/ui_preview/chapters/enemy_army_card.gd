extends RefCounted

## **THE ENEMY-ARMY CARD IS A SCOUTING REPORT** (`docs/plan_battles.md`, "Decided: what a sighting tells (#971)"): one
## designed card (`EnemyArmyCard`) for another people's sighted army, reached from the tile card's army row. Five states,
## as an army comes on: seen far off with nothing known (no Strength to judge, Readiness unknown), close with its Strength,
## weapons and Readiness read, followed by recon with its orders, at the gates, lost from sight (the card faded, no Attack, no
## Send recon), and a close army whose Readiness alone is still unread.

const EXPECTED_CHECKPOINTS := 28

const StoryFx := preload("res://tools/ui_preview/chapters/camp_story_fixtures.gd")

const TURN := 40
const FACTION := 2
const FAR_TILE := Vector2i(9, 4)
const FAR_UNIT := 811
const GHOST_TILE := Vector2i(18, 6)
const GHOST_UNIT := 814
const GHOST_AGO := 5
const FAR_LOW := 8
const FAR_HIGH := 24
const FAR_CERTAINTY := 0.15
const CLOSE_LOW := 11
const CLOSE_HIGH := 13
const CLOSE_CERTAINTY := 0.6
const CLOSE_AWAY := 3
const CLOSE_TURNS := 2
const FOLLOWED_SIZE := 12
const FOLLOWED_TURNS := 3
const FORCE_UNITS := 7
const FORCE_HOST := 900
const FORCE_RED := 901
const FORCE_BLUE := 902
const FORCE_FIRST_UNIT := 910
const FORCE_WOUNDED := 5
const FORCE_LEVEL_HOST := 4
const FORCE_LEVEL_COMPANY := 2
## The force fixture's units with learned orders: all three on one, only the stance on the other.
const FORCE_ORDERS_UNIT_INDEX := 1
const FORCE_ORDERS_PARTIAL_INDEX := 3
const FOLLOWED_DEFENCE := 0.4
const WEAPON_SEEN_AGO := 3
const WOUNDED_SEEN_AGO := 1
const CLOSE_STRENGTH_LOW := 18
const CLOSE_STRENGTH_HIGH := 26
const FOLLOWED_STRENGTH := 22
const FOLLOWED_READINESS := 0.9
const CLOSE_READINESS := 0.62
const CLOSE_WOUNDED := 2
const GATES_AWAY := 1

var h

func _tile(tile: Vector2i) -> Dictionary:
	return {"x": tile.x, "y": tile.y, "terrain": "Prairie", "terrain_tags": [], "biome_label": "Prairie"}

## A sighted entry with nothing learned yet, as the native decoder writes it.
func _army(unit: int, tile: Vector2i, name: String, low: int, high: int, certainty: float) -> Dictionary:
	return {"unit": unit, "faction": FACTION, "unit_name": name, "people_name": "Riverfolk", "x": tile.x, "y": tile.y,
		"size_low": low, "size_high": high, "certainty": certainty, "first_seen_turn": TURN - 6, "level": 1,
		"level_word": "Platoon", "status": "marching", "prev_x": tile.x - 1, "prev_y": tile.y, "in_sight": true,
		"last_seen_turn": TURN, "kind": "army", "weapons": [], "has_weapons": false, "weapons_seen_turn": 0,
		"wounded": 0, "has_wounded": false, "wounded_seen_turn": 0, "followed_turns": 0, "has_stance": false,
		"defence_share": 0.0, "has_front": false, "front_order": "", "has_pursue": false, "pursue": false,
		"orders_seen_turn": 0, "toward_band": 0, "toward_band_name": "", "hexes_away": 0, "turns_to_reach": 0,
		"has_strength": false, "strength_low": 0, "strength_high": 0, "has_readiness": false, "readiness": 0.0,
		"readiness_word": "", "fatigue": 0.0, "made_out": false, "chain": []}

## Strength read (the weapons seen), as the sim derives it from the count and the weapons.
func _strength(army: Dictionary, low: int, high: int) -> void:
	army["has_strength"] = true
	army["strength_low"] = low
	army["strength_high"] = high

## Readiness read from right beside them, with the turn it was read.
func _readiness(army: Dictionary, share: float, word: String, wounded: int, tired: bool, seen: int) -> void:
	army["has_readiness"] = true
	army["readiness"] = share
	army["readiness_word"] = word
	army["wounded"] = wounded
	army["has_wounded"] = true
	army["wounded_seen_turn"] = seen
	army["fatigue"] = 0.3 if tired else 0.0

func _closing(army: Dictionary, band_id: int, away: int, turns: int) -> Dictionary:
	army["toward_band"] = band_id
	army["toward_band_name"] = String(StoryFx.camp().get("name", ""))
	army["hexes_away"] = away
	army["turns_to_reach"] = turns
	return army

func _weapons(army: Dictionary, seen: int, list: Array) -> void:
	army["has_weapons"] = true
	army["weapons_seen_turn"] = seen
	army["weapons"] = list

func run(harness) -> void:
	h = harness
	var camp: Dictionary = StoryFx.camp()
	var band_id := int(camp["band_id"])
	var camp_tile := Vector2i(StoryFx.CAMP_X, StoryFx.CAMP_Y)
	h._hud._band_labor.set_turn(TURN)
	h._hud.camp_story().reset_world_state()
	h._hud.update_band_alerts([camp])
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))

	# 1. Far off: nothing known, no camp of ours in reach.
	var far := _army(FAR_UNIT, FAR_TILE, "Riverfolk Spears", FAR_LOW, FAR_HIGH, FAR_CERTAINTY)
	await _show([far], FAR_TILE, "enemy_card_far")
	h._assert_hud("enemy card far: not enough to judge with how to learn it, no bar, the soldiers count, Readiness unknown",
		_text("StrengthUnknown") == HudArmyVocab.ENEMY_STRENGTH_UNKNOWN
		and _text("StrengthHint") == "Get within 2 hexes to see their arms" and _node("StrengthBar") == null
		and _text("SoldiersLine") == "%d–%d soldiers" % [FAR_LOW, FAR_HIGH]
		and _text("StatusText") == HudArmyVocab.ENEMY_STATUS_MARCHING
		and _text("Word") == HudArmyVocab.READINESS_UNKNOWN_WORD and _text("Hint") == HudArmyVocab.readiness_unknown_hint()
		and _node("Certainty").lit == 1 and _action("ArmyReconButton").text == HudArmyVocab.ENEMY_BUTTON_RECON)

	# 2. Close and closing on our camp: weapons and wounded read, our soldiers as the blue tick.
	var close_tile := camp_tile - Vector2i(CLOSE_AWAY, 0)
	var close := _closing(_army(StoryFx.ENEMY_UNIT, close_tile, "Riverfolk Archers", CLOSE_LOW, CLOSE_HIGH, CLOSE_CERTAINTY),
		band_id, CLOSE_AWAY, CLOSE_TURNS)
	_weapons(close, TURN, [{"item": "spear", "name": "Spear", "count": 7}, {"item": "bow", "name": "Bow", "count": 4}])
	_strength(close, CLOSE_STRENGTH_LOW, CLOSE_STRENGTH_HIGH)
	_readiness(close, CLOSE_READINESS, "worn", CLOSE_WOUNDED, true, TURN - WOUNDED_SEEN_AGO)
	await _show([close], close_tile, "enemy_card_close")
	var close_bar: StrengthBar = _node("StrengthBar")
	h._assert_hud("enemy card close: marching on the camp, the Strength range, the blue camp mark, the soldiers and arms, Worn with its reasons and read turn",
		_text("StatusText") == HudArmyVocab.ENEMY_STATUS_MARCHING_ON_FORMAT % String(camp["name"])
		and _text("StatusDetail") == HudArmyVocab.ENEMY_STATUS_AWAY_FORMAT % CLOSE_TURNS
		and _text("StrengthRange") == "%d–%d" % [CLOSE_STRENGTH_LOW, CLOSE_STRENGTH_HIGH]
		and close_bar != null and close_bar.low == CLOSE_STRENGTH_LOW and close_bar.high == CLOSE_STRENGTH_HIGH
		and close_bar.mine == StoryFx.CAMP_STRENGTH and close_bar.mine_label == "%s %d" % [camp["name"], StoryFx.CAMP_STRENGTH]
		and close_bar.tooltip_text.containsn("blue")
		and _text("SoldiersLine") == "%d–%d soldiers · mostly spears, some bows" % [CLOSE_LOW, CLOSE_HIGH]
		and _text("Word") == "Worn" and _node("Gauge").lit == 6
		and _texts("Text", "Chips") == ["%d wounded" % CLOSE_WOUNDED, "Tired"]
		and _texts("SeenTurn") == ["· turn %d" % (TURN - WOUNDED_SEEN_AGO)])

	# 3. Followed by recon: the orders read, Recall recon offered.
	var followed := _closing(_army(StoryFx.ENEMY_UNIT, close_tile, "Riverfolk Host", FOLLOWED_SIZE, FOLLOWED_SIZE, 1.0),
		band_id, CLOSE_AWAY, 1)
	_weapons(followed, TURN - WEAPON_SEEN_AGO, [{"item": "spear", "name": "Spear", "count": 9}, {"item": "club", "name": "Club", "count": 3}])
	followed["followed_turns"] = FOLLOWED_TURNS
	followed["has_stance"] = true
	followed["defence_share"] = FOLLOWED_DEFENCE
	followed["has_front"] = true
	followed["front_order"] = HudBattleVocab.FRONT_WEAR_DOWN
	followed["has_pursue"] = true
	followed["pursue"] = true
	_strength(followed, FOLLOWED_STRENGTH, FOLLOWED_STRENGTH)
	_readiness(followed, FOLLOWED_READINESS, "fresh", 0, false, TURN)
	h._hud.update_band_alerts([camp, StoryFx.recon_party(band_id)])
	await _show([followed], close_tile, "enemy_card_followed")
	h._assert_hud("enemy card followed: the exact Strength, orders in the own-orders words, Fresh with no reasons, Recall recon",
		_text("StrengthRange") == str(FOLLOWED_STRENGTH) and _text("CountNote") == HudArmyVocab.ENEMY_COUNT_EXACT
		and _text("Word") == "Fresh" and _node("Chips") == null
		and _text("Followed") == HudArmyVocab.ENEMY_ORDERS_FOLLOWED_FORMAT % FOLLOWED_TURNS
		and _texts("Label", "OrderColumns") == [HudArmyVocab.ORDERS_STANCE_FORMAT % 40, "Wear them down",
			HudArmyVocab.ORDERS_PURSUE_ON]
		and _action("ArmyReconButton").text == HudArmyVocab.ENEMY_BUTTON_RECALL and _actions_pinned()
		and _node("Certainty").lit == 5)

	# 4. At the gates: the red band, the camp's tick, none hurt.
	var gates := StoryFx.sighted(band_id, GATES_AWAY, true)[0] as Dictionary
	var intel := _army(StoryFx.ENEMY_UNIT, Vector2i(int(gates["x"]), int(gates["y"])), "Riverfolk Host", FOLLOWED_SIZE,
		FOLLOWED_SIZE, 1.0)
	for key in intel:
		if not gates.has(key):
			gates[key] = intel[key]
	_weapons(gates, TURN, [{"item": "spear", "name": "Spear", "count": 9}])
	_strength(gates, FOLLOWED_STRENGTH, FOLLOWED_STRENGTH)
	_readiness(gates, FOLLOWED_READINESS, "fresh", 0, false, TURN)
	gates["followed_turns"] = 1
	gates["has_stance"] = true
	gates["defence_share"] = FOLLOWED_DEFENCE
	await _show([gates], Vector2i(int(gates["x"]), int(gates["y"])), "enemy_card_gates")
	h._assert_hud("enemy card gates: at the camp's gates, attack next turn, the camp's mark, the unknown orders dimmed",
		_text("StatusText") == HudArmyVocab.ENEMY_STATUS_GATES_FORMAT % String(camp["name"])
		and _text("StatusDetail") == HudArmyVocab.ENEMY_STATUS_GATES_DETAIL
		and _node("StrengthBar").mine == StoryFx.CAMP_STRENGTH
		and _texts("Label", "OrderColumns") == [HudArmyVocab.ORDERS_STANCE_FORMAT % 40,
			HudArmyVocab.ENEMY_ORDERS_FRONT_LABEL, HudArmyVocab.ENEMY_ORDERS_PURSUE_LABEL])

	# 5. Lost from sight: grey band, faded, no Attack, no Send recon.
	h._hud.update_band_alerts([camp])
	var ghost := _army(GHOST_UNIT, GHOST_TILE, "Mist Walkers", CLOSE_LOW, CLOSE_HIGH, CLOSE_CERTAINTY)
	ghost["in_sight"] = false
	ghost["last_seen_turn"] = TURN - GHOST_AGO
	_weapons(ghost, TURN - GHOST_AGO, [{"item": "spear", "name": "Spear", "count": 7}])
	await _show([ghost], GHOST_TILE, "enemy_card_last_seen")
	h._assert_hud("enemy card last seen: when and how long ago, faded, no Attack and no Send recon",
		_text("StatusText") == HudArmyVocab.ENEMY_STATUS_LAST_SEEN
		and _text("StatusDetail") == "turn %d · %d turns ago" % [TURN - GHOST_AGO, GHOST_AGO]
		and _action("ArmyAttackButton") == null and _action("ArmyReconButton") == null
		and _card().modulate != Color.WHITE)

	# 6. Close with Strength known but Readiness unread: the gauge is dim, the word Unknown, the hint says how to learn it.
	var unread := _closing(_army(StoryFx.ENEMY_UNIT, close_tile, "Riverfolk Archers", CLOSE_LOW, CLOSE_HIGH, CLOSE_CERTAINTY),
		band_id, CLOSE_AWAY, CLOSE_TURNS)
	_weapons(unread, TURN, [{"item": "spear", "name": "Spear", "count": 5}, {"item": "bow", "name": "Bow", "count": 5},
		{"item": "club", "name": "Club", "count": 2}])
	_strength(unread, CLOSE_STRENGTH_LOW, CLOSE_STRENGTH_HIGH)
	await _show([unread], close_tile, "enemy_card_readiness_unknown")
	h._assert_hud("enemy card readiness unknown: the Strength shows, the weapons are listed (none over half), Readiness reads Unknown",
		_text("StrengthRange") == "%d–%d" % [CLOSE_STRENGTH_LOW, CLOSE_STRENGTH_HIGH]
		and _text("SoldiersLine") == "%d–%d soldiers · spears, bows" % [CLOSE_LOW, CLOSE_HIGH]
		and _text("Word") == HudArmyVocab.READINESS_UNKNOWN_WORD and _text("Hint") == HudArmyVocab.readiness_unknown_hint()
		and _node("Chips") == null)

	# 7. A hex holding seven of their units: the force card, in a two-level chain with a can't-make-out row.
	var force_tile := Vector2i(30, 8)
	var force := _force(force_tile, false)
	h._hud.update_band_alerts([camp])
	await _show(force, force_tile, "enemy_card_force_pick")
	h._hud.show_sighted_army(force[0])
	await h._settle()
	await h._save("enemy_card_force")
	# The card is taller than the drawer's room, so it scrolls: the same state scrolled to its units.
	var scroll := h._hud.find_child("SubjectScroll", true, false) as ScrollContainer
	if scroll != null:
		scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
		await h._settle()
		await h._save("enemy_card_force_units")
		scroll.scroll_vertical = 0
	var members := ArmyTree.force_members(force, force[0])
	h._assert_hud("force card: opened for a hex of seven units of one people (%d members), not the single card" % members.size(),
		_force_card() != null and _card() == null and members.size() == FORCE_UNITS)
	h._assert_hud("force card: titled by people (units not all made out), subtitled with the units seen",
		_ftext("Name") == "Riverfolk army" and _ftext("People") == "Riverfolk · %d units seen" % FORCE_UNITS)
	h._assert_hud("force card: Strength is not shown while one unit's is unread (not enough to judge, no bar)",
		_ftext("StrengthUnknown") == HudArmyVocab.ENEMY_STRENGTH_UNKNOWN and _fnode("StrengthBar") == null)
	h._assert_hud("force card: Readiness is the weighted mean of the units that have one (Worn), chips sum the wounded",
		_ftext("Word") == "Worn" and _ftexts("Text", "Chips") == ["%d wounded" % FORCE_WOUNDED, "Tired"])
	h._assert_hud("force card: the shared leaders are header rows, indented below each other",
		_fnode("Leader_%d" % FORCE_HOST) != null and _fnode("Leader_%d" % FORCE_RED) != null
		and _indent_of("Leader_%d" % FORCE_RED) > _indent_of("Leader_%d" % FORCE_HOST)
		and _indent_of("Unit_%d" % (FORCE_FIRST_UNIT)) > _indent_of("Leader_%d" % FORCE_RED))
	var orders_row := _fnode("Unit_%d" % (FORCE_FIRST_UNIT + FORCE_ORDERS_UNIT_INDEX))
	var partial_row := _fnode("Unit_%d" % (FORCE_FIRST_UNIT + FORCE_ORDERS_PARTIAL_INDEX))
	h._assert_hud("force card: a unit row carries one mark per learned order (stance, front, pursuit) with the single card's tooltips; unlearned orders show nothing",
		orders_row != null and orders_row.find_child("StanceMark", true, false) != null
		and (orders_row.find_child("FrontMark", true, false) as Control).tooltip_text == String(HudBattleVocab.FRONT_LABELS[HudBattleVocab.FRONT_WEAR_DOWN])
		and (orders_row.find_child("PursuitMark", true, false) as Control).tooltip_text == HudArmyVocab.ORDERS_PURSUE_ON
		and partial_row.find_child("StanceMark", true, false) != null and partial_row.find_child("FrontMark", true, false) == null
		and partial_row.find_child("PursuitMark", true, false) == null
		and _fnode("Unit_%d" % FORCE_FIRST_UNIT).find_child("OrderMarks", true, false).get_child_count() == 0
		and _fnode("Unit_%d" % FORCE_FIRST_UNIT).find_child("UnitBar", true, false).global_position.x == orders_row.find_child("UnitBar", true, false).global_position.x)
	h._assert_hud("force card: the units not made out fold into one dashed row saying not enough to judge",
		_fnode("CantMakeOut") != null and _ftext("UnknownTitle") == HudArmyVocab.FORCE_UNKNOWN_ROW_TITLE
		and _ftext("UnknownRange") == HudArmyVocab.ENEMY_STRENGTH_UNKNOWN)
	h._assert_hud("force card: Attack and Send recon are pinned under the body",
		_faction("ArmyAttackButton") != null and _faction("ArmyReconButton") != null)
	h._assert_hud("force card: a force whose units are all made out is titled by the leader they share",
		ForceCard.title_of(_force(force_tile, true)) == "Fen Host")
	# Every unit's Strength read: the sum shows, with the camp's blue mark.
	var known_force := _force(force_tile, true)
	h._hud.update_sighted_armies(known_force)
	h._hud.show_sighted_army(known_force[0])
	await h._settle()
	await h._save("enemy_card_force_known")
	var total := ArmyTree.force_strength(known_force)
	h._assert_hud("force card known: the summed range %d–%d, titled by the shared leader, no can't-make-out row" % [
			int(total["low"]), int(total["high"])],
		_ftext("StrengthRange") == HudArmyVocab.grouped_range(int(total["low"]), int(total["high"]))
		and _ftext("Name") == "Fen Host" and _fnode("CantMakeOut") == null and _fnode("StrengthBar") != null)
	# Attack / Send recon act on the largest unit by strength_high (Blue Spears, 4th), else by size_high.
	h._assert_hud("force card: the actions' target is the unit with the highest strength_high",
		int(ArmyTree.force_target(known_force).get("unit", 0)) == FORCE_FIRST_UNIT + 3)
	var no_strength := _force(force_tile, false)
	for entry in no_strength:
		(entry as Dictionary)["has_strength"] = false
	h._assert_hud("force card: with no Strength read anywhere the target is the largest by size_high",
		int(ArmyTree.force_target(no_strength).get("unit", 0)) == FORCE_FIRST_UNIT + no_strength.size() - 1)
	# A unit row opens that unit's own card.
	(_fnode("Unit_%d" % FORCE_FIRST_UNIT) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("force card: a unit row opens that unit's own enemy-army card",
		_card() != null and _force_card() == null and int(h._hud._selection.army().get("unit", 0)) == FORCE_FIRST_UNIT)

	# The See-their-army route lights this same card for a sighted entry handed to the HUD.
	h._hud.update_sighted_armies([far, ghost])
	h._hud.show_tile_selection(_tile(FAR_TILE))
	h._hud.show_sighted_army(ghost)
	await h._settle()
	var sel = h._hud._selection
	h._assert_hud("enemy card: the See-their-army route lights that army's card",
		sel.subject() == HudSelectionState.SUBJECT_ARMY and int(sel.army().get("unit", 0)) == GHOST_UNIT)
	h._hud.update_sighted_armies([])
	h._hud.update_band_alerts([StoryFx.camp()])
	h._hud.update_army([])
	await h._settle()

## The seven units of one force on one hex: five made out (three under Red Company, two under Blue Company, both under the Fen
## Host) and two not, the last of which has no Strength read. With `all_known` every unit is made out and has its Strength.
func _force(tile: Vector2i, all_known: bool) -> Array:
	var out: Array = []
	var specs := [
		[FORCE_RED, "Red Spears", 40, 60, 0.9, 50, 0.3, true], [FORCE_RED, "Red Archers", 30, 44, 0.7, 40, 0.0, true],
		[FORCE_RED, "Red Slingers", 22, 30, 1.0, 30, 0.0, true], [FORCE_BLUE, "Blue Spears", 55, 75, 0.45, 60, 0.0, true],
		[FORCE_BLUE, "Blue Raiders", 18, 24, 0.9, 20, 0.5, true], [0, "Hill Band", 20, 28, 0.0, 0, 0.0, false],
		[0, "Marsh Band", 0, 0, 0.0, 0, 0.0, false]]
	for i in range(specs.size()):
		var spec: Array = specs[i]
		var army := _army(FORCE_FIRST_UNIT + i, tile, String(spec[1]), 70 + 10 * i, 90 + 12 * i, 0.5)
		army["level"] = 1
		army["level_word"] = "Company"
		var made_out: bool = bool(spec[7]) or all_known
		army["made_out"] = made_out
		if made_out:
			var host := {"unit": FORCE_HOST, "name": "Fen Host", "level": FORCE_LEVEL_HOST, "level_word": "Army"}
			var parent_id := int(spec[0]) if int(spec[0]) != 0 else FORCE_RED
			var company := {"unit": parent_id, "name": "Red Company" if parent_id == FORCE_RED else "Blue Company",
				"level": FORCE_LEVEL_COMPANY, "level_word": "Company"}
			army["chain"] = [company, host]
		if int(spec[2]) > 0 or all_known:
			_strength(army, int(spec[2]) if int(spec[2]) > 0 else 12, int(spec[3]) if int(spec[3]) > 0 else 16)
		if float(spec[4]) > 0.0:
			_readiness(army, float(spec[4]), "fresh" if float(spec[4]) >= 0.8 else ("worn" if float(spec[4]) >= 0.5 else "battered"),
				FORCE_WOUNDED if i == 0 else 0, float(spec[6]) > 0.0, TURN)
		if i == FORCE_ORDERS_UNIT_INDEX:
			army["has_stance"] = true
			army["defence_share"] = 0.6
			army["has_front"] = true
			army["front_order"] = HudBattleVocab.FRONT_WEAR_DOWN
			army["has_pursue"] = true
			army["pursue"] = true
		elif i == FORCE_ORDERS_PARTIAL_INDEX:
			army["has_stance"] = true
			army["defence_share"] = 0.3
		out.append(army)
	return out

func _force_card() -> Control:
	var card := h._hud.find_child("ForceCard", true, false) as Control
	return card if card != null and card.is_visible_in_tree() else null

func _fnode(node_name: String) -> Node:
	var card := _force_card()
	return card.find_child(node_name, true, false) if card != null else null

func _ftexts(node_name: String, root_name: String = "") -> Array:
	var out: Array = []
	var card := _force_card()
	if card == null:
		return out
	var root: Node = card if root_name == "" else card.find_child(root_name, true, false)
	if root == null:
		return out
	for node in root.find_children(node_name, "Label", true, false):
		out.append((node as Label).text)
	return out

func _ftext(node_name: String) -> String:
	var all := _ftexts(node_name)
	return all[0] if not all.is_empty() else ""

func _faction(node_name: String) -> Button:
	var row := h._hud.find_child("ForceActions", true, false) as Control
	if row == null or not row.is_visible_in_tree():
		return null
	return row.find_child(node_name, true, false) as Button

## The x a row's content starts at, measured from the card's left (the indent spacer's width is the depth).
func _indent_of(node_name: String) -> float:
	var row := _fnode(node_name) as Control
	if row == null:
		return -1.0
	var first: Control = row.get_child(0) as Control
	if first is HBoxContainer:
		first = (first as HBoxContainer).get_child(0) as Control
	return first.custom_minimum_size.x

func _show(sighted: Array, tile: Vector2i, frame: String) -> void:
	h._hud.update_sighted_armies(sighted)
	# A fresh selection each time: a tile chosen again keeps the subject it had, and a lone army row is only auto-picked
	# on arrival.
	h._hud._selection.clear()
	h._hud.show_tile_selection(_tile(tile))
	await h._settle()
	# The card gives way to a stage screen, so a warning the sighting raised is put aside first.
	var stage: StageController = h._hud.stage()
	while stage.showing_id() != "":
		stage.not_now(stage.showing_id())
		await h._settle()
	await h._save(frame)

func _card() -> Control:
	var card := h._hud.find_child("EnemyArmyCard", true, false) as Control
	return card if card != null and card.is_visible_in_tree() else null

## A button of the pinned action row, which lives under the drawer's scrolling body and not in the card; null when the row
## is hidden (an army out of sight).
func _action(node_name: String) -> Button:
	var row := h._hud.find_child("EnemyArmyActions", true, false) as Control
	if row == null or not row.is_visible_in_tree():
		return null
	return row.find_child(node_name, true, false) as Button

## The action row sits OUTSIDE the scrolling body, directly under it, and inside the window: Attack is never below the fold.
func _actions_pinned() -> bool:
	var row := h._hud.find_child("EnemyArmyActions", true, false) as Control
	var scroll := h._hud.find_child("SubjectScroll", true, false) as ScrollContainer
	if row == null or scroll == null or not row.is_visible_in_tree():
		return false
	return not scroll.is_ancestor_of(row) and row.get_global_rect().position.y >= scroll.get_global_rect().end.y - 1.0 \
		and row.get_global_rect().end.y <= row.get_viewport_rect().size.y

func _node(node_name: String, root_name: String = "") -> Node:
	var card := _card()
	if card == null:
		return null
	var root: Node = card if root_name == "" else card.find_child(root_name, true, false)
	return root.find_child(node_name, true, false) if root != null else null

func _text(node_name: String, index: int = 0) -> String:
	var all := _texts(node_name)
	return all[index] if index < all.size() else ""

## The text of every node of that name under the card (or under `root_name`), in tree order.
func _texts(node_name: String, root_name: String = "") -> Array:
	var out: Array = []
	var card := _card()
	if card == null:
		return out
	var root: Node = card if root_name == "" else card.find_child(root_name, true, false)
	if root == null:
		return out
	for node in root.find_children(node_name, "Label", true, false):
		out.append((node as Label).text)
	return out
