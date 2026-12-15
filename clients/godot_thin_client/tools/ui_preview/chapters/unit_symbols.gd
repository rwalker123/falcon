extends RefCounted

## **CLICKING A HEX LISTS ITS UNITS** (the selection card's roster beside bands and herds). An own unit's row opens
## the order of battle on that unit, selected; another people's row lights a read-only army card in the drawer with
## `Attack` while the army is in sight and without it once it is last-seen. A hex with exactly one unit and no band
## selects that unit's row on its own. The map's symbols are `map_preview`'s (`map_unit_symbols_*`).

const EXPECTED_CHECKPOINTS := 11

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")

const OWN_UNIT := 4
const OWN_TILE := Vector2i(6, 3)
const ENEMY_TILE := Vector2i(9, 4)
const GHOST_TILE := Vector2i(12, 7)
const ENEMY_UNIT := 801
const GHOST_UNIT := 802
const TURN := 40
const GHOST_AGO := 5

var h

func _tile(tile: Vector2i) -> Dictionary:
	return {"x": tile.x, "y": tile.y, "terrain": "Prairie", "terrain_tags": [], "biome_label": "Prairie"}

func _units() -> Array:
	var units := ArmyFx.marching()
	for unit in units:
		if int(unit["id"]) == OWN_UNIT:
			unit["x"] = OWN_TILE.x
			unit["y"] = OWN_TILE.y
	return units

func _sighted() -> Array:
	return [
		{"unit": ENEMY_UNIT, "faction": 2, "unit_name": "Riverfolk Spears", "people_name": "Riverfolk",
			"x": ENEMY_TILE.x, "y": ENEMY_TILE.y, "size_low": 12, "size_high": 12, "first_seen_turn": TURN - 3, "level": 1,
			"level_word": "Platoon", "status": "marching", "prev_x": ENEMY_TILE.x - 1, "prev_y": ENEMY_TILE.y,
			"in_sight": true, "last_seen_turn": TURN},
		{"unit": GHOST_UNIT, "faction": 2, "unit_name": "Reed Scouts", "people_name": "Riverfolk",
			"x": GHOST_TILE.x, "y": GHOST_TILE.y, "size_low": 4, "size_high": 4, "first_seen_turn": TURN - 9, "level": 0,
			"level_word": "Squad", "status": "arrived", "prev_x": GHOST_TILE.x, "prev_y": GHOST_TILE.y,
			"in_sight": false, "last_seen_turn": TURN - GHOST_AGO},
	]

func run(harness) -> void:
	h = harness
	h._hud.set_turn(TURN) if h._hud.has_method("set_turn") else null
	h._hud.update_army(_units())
	h._hud.update_sighted_armies(_sighted())
	var oob = h._hud.order_of_battle()
	if oob.is_open():
		oob.close()
	h._assert_hud("unit hex: the order of battle lists the unit on its hex",
		oob.units_at(OWN_TILE.x, OWN_TILE.y).size() == 1 and oob.units_at(ENEMY_TILE.x, ENEMY_TILE.y).size() == 1)
	# One own unit and no band: its row is the subject on its own, and the order of battle opens on it.
	h._hud.show_tile_selection(_tile(OWN_TILE))
	await h._settle()
	h._assert_hud("unit hex: a hex with one unit and no band opens the order of battle on it, selected",
		oob.is_open() and oob.selected_id() == OWN_UNIT)
	await h._save("unit_hex_own")
	oob.close()
	# Another people's army in sight: a read-only card with Attack.
	h._hud.show_tile_selection(_tile(ENEMY_TILE))
	await h._settle()
	var attack := _find_button(h._hud, "ArmyAttackButton")
	h._assert_hud("unit hex: an army in sight shows its card with Attack", attack != null and attack.is_visible_in_tree())
	h._assert_hud("unit hex: the card does not open the order of battle", not oob.is_open())
	await h._save("unit_hex_enemy")
	if attack != null:
		attack.pressed.emit()
		await h._settle()
		var picker: AttackPickerPanel = oob.attack_picker()
		h._assert_hud("unit hex: Attack opens the attack picker", picker != null and picker.visible)
		oob.close_attack_picker()
	# A last-seen army: the card says how long ago, and offers no Attack.
	h._hud.show_tile_selection(_tile(GHOST_TILE))
	await h._settle()
	h._assert_hud("unit hex: a last-seen army offers no Attack", _find_button(h._hud, "ArmyAttackButton") == null
		or not _find_button(h._hud, "ArmyAttackButton").is_visible_in_tree())
	var ghost_status := HudArmyVocab.enemy_status(_sighted()[1], TURN, "")
	h._assert_hud("unit hex: the card says last seen turn %d, %d turns ago" % [TURN - GHOST_AGO, GHOST_AGO],
		String(ghost_status["text"]) == HudArmyVocab.ENEMY_STATUS_LAST_SEEN
		and String(ghost_status["detail"]) == "turn %d · %d turns ago" % [TURN - GHOST_AGO, GHOST_AGO])
	await h._save("unit_hex_last_seen")
	var heading := HudArmyVocab.enemy_status(_sighted()[0], TURN, "")
	h._assert_hud("unit hex: a moving army's card names its heading", String(heading["detail"]) == "heading east")
	h._assert_hud("unit hex: the compass reads screen octants",
		ArmyTree.compass_word(Vector2i(0, 0), Vector2i(0, -1)) == "north"
		and ArmyTree.compass_word(Vector2i(0, 0), Vector2i(1, 1)) == "south-east")
	h._hud.update_sighted_armies([_sighted()[1]])
	await h._settle()
	h._hud.show_tile_selection(_tile(ENEMY_TILE))
	await h._settle()
	h._assert_hud("unit hex: an army that left the list leaves its hex empty",
		oob.units_at(ENEMY_TILE.x, ENEMY_TILE.y).is_empty())

func _find_button(root: Node, node_name: String) -> Button:
	return root.find_child(node_name, true, false) as Button
