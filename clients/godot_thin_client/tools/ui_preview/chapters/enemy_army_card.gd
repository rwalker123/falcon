extends RefCounted

## **THE ENEMY-ARMY CARD IS A SCOUTING REPORT** (`docs/plan_battles.md`, "Decided: what a sighting tells (#971)"): one
## designed card (`EnemyArmyCard`) for another people's sighted army, reached from the tile card's army row. Five states,
## as an army comes on: seen far off with nothing known, close with weapons and wounded, followed by recon with its orders,
## at the gates, and lost from sight (the card faded, no Attack, no Send recon).

const EXPECTED_CHECKPOINTS := 5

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
const FOLLOWED_DEFENCE := 0.4
const WEAPON_SEEN_AGO := 3
const WOUNDED_SEEN_AGO := 1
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
		"orders_seen_turn": 0, "toward_band": 0, "toward_band_name": "", "hexes_away": 0, "turns_to_reach": 0}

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
	h._assert_hud("enemy card far: a range, a best guess, nothing learned, no blue tick",
		_text("Count") == "%d–%d" % [FAR_LOW, FAR_HIGH] and _text("CountNote") == HudArmyVocab.ENEMY_COUNT_GUESS
		and _text("StatusText") == HudArmyVocab.ENEMY_STATUS_MARCHING and _node("CountBar").mine < 0
		and _text("UnknownText", 0) == HudArmyVocab.ENEMY_WEAPONS_UNKNOWN
		and _text("UnknownText", 1) == HudArmyVocab.ENEMY_WOUNDED_UNKNOWN
		and _node("Certainty").lit == 1 and _action("ArmyReconButton").text == HudArmyVocab.ENEMY_BUTTON_RECON)

	# 2. Close and closing on our camp: weapons and wounded read, our soldiers as the blue tick.
	var close_tile := camp_tile - Vector2i(CLOSE_AWAY, 0)
	var close := _closing(_army(StoryFx.ENEMY_UNIT, close_tile, "Riverfolk Archers", CLOSE_LOW, CLOSE_HIGH, CLOSE_CERTAINTY),
		band_id, CLOSE_AWAY, CLOSE_TURNS)
	_weapons(close, TURN, [{"item": "spear", "name": "Spear", "count": 7}, {"item": "bow", "name": "Bow", "count": 4}])
	close["has_wounded"] = true
	close["wounded"] = 2
	close["wounded_seen_turn"] = TURN - WOUNDED_SEEN_AGO
	await _show([close], close_tile, "enemy_card_close")
	h._assert_hud("enemy card close: marching on the camp, the weapons, the wounded stamped with its turn, the tick",
		_text("StatusText") == HudArmyVocab.ENEMY_STATUS_MARCHING_ON_FORMAT % String(camp["name"])
		and _text("StatusDetail") == HudArmyVocab.ENEMY_STATUS_AWAY_FORMAT % CLOSE_TURNS
		and _node("CountBar").mine == StoryFx.HOME_WARRIORS
		and _texts("WeaponName") == ["Spear", "Bow"] and _texts("WeaponCount") == ["×7", "×4"]
		and _text("WoundedCount") == "2" and _texts("TileTurn") == ["· turn %d" % (TURN - WOUNDED_SEEN_AGO)])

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
	h._hud.update_band_alerts([camp, StoryFx.recon_party(band_id)])
	await _show([followed], close_tile, "enemy_card_followed")
	h._assert_hud("enemy card followed: the exact count, orders in the own-orders words, the weapons stamped, Recall recon",
		_text("Count") == str(FOLLOWED_SIZE) and _text("CountNote") == HudArmyVocab.ENEMY_COUNT_EXACT
		and _text("Followed") == HudArmyVocab.ENEMY_ORDERS_FOLLOWED_FORMAT % FOLLOWED_TURNS
		and _texts("Label", "OrderColumns") == [HudArmyVocab.ORDERS_STANCE_FORMAT % 40, "Wear them down",
			HudArmyVocab.ORDERS_PURSUE_ON]
		and _texts("TileTurn") == ["· turn %d" % (TURN - WEAPON_SEEN_AGO)]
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
	gates["has_wounded"] = true
	gates["wounded_seen_turn"] = TURN
	gates["followed_turns"] = 1
	gates["has_stance"] = true
	gates["defence_share"] = FOLLOWED_DEFENCE
	await _show([gates], Vector2i(int(gates["x"]), int(gates["y"])), "enemy_card_gates")
	h._assert_hud("enemy card gates: at the camp's gates, attack next turn, none hurt, the unknown orders dimmed",
		_text("StatusText") == HudArmyVocab.ENEMY_STATUS_GATES_FORMAT % String(camp["name"])
		and _text("StatusDetail") == HudArmyVocab.ENEMY_STATUS_GATES_DETAIL
		and _text("WoundedNote") == HudArmyVocab.ENEMY_WOUNDED_NONE and _node("CountBar").mine == StoryFx.HOME_WARRIORS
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

func _show(sighted: Array, tile: Vector2i, frame: String) -> void:
	h._hud.update_sighted_armies(sighted)
	# A fresh selection each time: a tile chosen again keeps the subject it had, and a lone army row is only auto-picked
	# on arrival.
	h._hud._selection.clear()
	h._hud.show_tile_selection(_tile(tile))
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
