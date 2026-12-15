extends RefCounted

## **THE ENEMY-ARMY CARD SHOWS WHAT SCOUTING HAS LEARNED** (`docs/plan_battles.md`, "Decided: what a sighting tells").
## One read-only card, reached from the tile card's army row: the count as a range with a certainty meter, then
## the weapons, the wounded and the orders, each only once it is known and each stamped with the turn it was read
## when that was before this one. Four states: far with nothing known, close with weapons and wounded, followed
## with orders known, and last seen.

const EXPECTED_CHECKPOINTS := 4

const TURN := 40
const FACTION := 2
const FAR_TILE := Vector2i(9, 4)
const CLOSE_TILE := Vector2i(12, 7)
const FOLLOWED_TILE := Vector2i(15, 3)
const GHOST_TILE := Vector2i(18, 6)
const FAR_UNIT := 811
const CLOSE_UNIT := 812
const FOLLOWED_UNIT := 813
const GHOST_UNIT := 814
const FAR_LOW := 8
const FAR_HIGH := 16
const FAR_CERTAINTY := 0.1
const CLOSE_LOW := 11
const CLOSE_HIGH := 13
const CLOSE_CERTAINTY := 0.7
const FOLLOWED_SIZE := 12
const FOLLOWED_TURNS := 5
const FOLLOWED_DEFENCE := 0.4
const WEAPON_SEEN_AGO := 3
const GHOST_AGO := 5
const GHOST_CERTAINTY := 0.5

var h

func _tile(tile: Vector2i) -> Dictionary:
	return {"x": tile.x, "y": tile.y, "terrain": "Prairie", "terrain_tags": [], "biome_label": "Prairie"}

func _army(unit: int, tile: Vector2i, name: String, low: int, high: int, certainty: float) -> Dictionary:
	return {"unit": unit, "faction": FACTION, "unit_name": name, "people_name": "Riverfolk", "x": tile.x, "y": tile.y,
		"size_low": low, "size_high": high, "certainty": certainty, "first_seen_turn": TURN - 6, "level": 1,
		"level_word": "Platoon", "status": "marching", "prev_x": tile.x - 1, "prev_y": tile.y, "in_sight": true,
		"last_seen_turn": TURN, "kind": "army", "weapons": [], "has_weapons": false, "weapons_seen_turn": 0,
		"wounded": 0, "has_wounded": false, "wounded_seen_turn": 0, "followed_turns": 0, "has_stance": false,
		"defence_share": 0.0, "has_front": false, "front_order": "", "has_pursue": false, "pursue": false,
		"orders_seen_turn": 0}

func _sighted() -> Array:
	var far := _army(FAR_UNIT, FAR_TILE, "Riverfolk Spears", FAR_LOW, FAR_HIGH, FAR_CERTAINTY)
	var close := _army(CLOSE_UNIT, CLOSE_TILE, "Riverfolk Archers", CLOSE_LOW, CLOSE_HIGH, CLOSE_CERTAINTY)
	close["has_weapons"] = true
	close["weapons_seen_turn"] = TURN
	close["weapons"] = [{"item": "spear", "name": "Spear", "count": 7}, {"item": "bow", "name": "Bow", "count": 4}]
	close["has_wounded"] = true
	close["wounded"] = 2
	close["wounded_seen_turn"] = TURN
	var followed := _army(FOLLOWED_UNIT, FOLLOWED_TILE, "Riverfolk Host", FOLLOWED_SIZE, FOLLOWED_SIZE, 1.0)
	followed["has_weapons"] = true
	followed["weapons_seen_turn"] = TURN - WEAPON_SEEN_AGO
	followed["weapons"] = [{"item": "spear", "name": "Spear", "count": 9}]
	followed["followed_turns"] = FOLLOWED_TURNS
	followed["has_stance"] = true
	followed["defence_share"] = FOLLOWED_DEFENCE
	followed["has_front"] = true
	followed["front_order"] = HudBattleVocab.FRONT_WEAR_DOWN
	var ghost := _army(GHOST_UNIT, GHOST_TILE, "Mist Walkers", CLOSE_LOW, CLOSE_HIGH, GHOST_CERTAINTY)
	ghost["in_sight"] = false
	ghost["last_seen_turn"] = TURN - GHOST_AGO
	ghost["has_weapons"] = true
	ghost["weapons_seen_turn"] = TURN - GHOST_AGO
	ghost["weapons"] = [{"item": "spear", "name": "Spear", "count": 6}]
	return [far, close, followed, ghost]

func run(harness) -> void:
	h = harness
	h._hud.set_turn(TURN) if h._hud.has_method("set_turn") else null
	h._hud.update_army([])
	h._hud.update_sighted_armies(_sighted())
	var sighted := _sighted()
	var far_lines := HudArmyVocab.sighted_card_lines(sighted[0], TURN)
	h._assert_hud("enemy card: a far army's count is a range (%s)" % str(far_lines),
		far_lines.has("%s: %d–%d ▰▱▱▱▱" % [HudArmyVocab.SIGHTED_CARD_WARRIORS_KEY, FAR_LOW, FAR_HIGH])
		and far_lines.has(HudArmyVocab.SIGHTED_CARD_WEAPONS_UNKNOWN)
		and far_lines.has(HudArmyVocab.SIGHTED_CARD_WOUNDED_UNKNOWN)
		and far_lines.has(HudArmyVocab.SIGHTED_CARD_ORDERS_UNKNOWN))
	await _show(FAR_TILE, "enemy_card_far")
	h._assert_hud("enemy card: the count row carries the certainty sentence",
		(h._hud.occupant_detail.get_meta(DetailFormat.ROW_HOVERS_META, {}) as Dictionary).get(
			HudArmyVocab.SIGHTED_CARD_WARRIORS_KEY, "") == HudArmyVocab.SIGHTED_CARD_CERTAINTY_TOOLTIP)
	var close_lines := HudArmyVocab.sighted_card_lines(sighted[1], TURN)
	h._assert_hud("enemy card: a close army lists its weapons and wounded (%s)" % str(close_lines),
		close_lines.has("Weapon: Spear ×7") and close_lines.has("Weapon: Bow ×4") and close_lines.has("Wounded: 2"))
	await _show(CLOSE_TILE, "enemy_card_close")
	var followed_lines := HudArmyVocab.sighted_card_lines(sighted[2], TURN)
	h._assert_hud("enemy card: a followed army shows its orders, the old weapons stamped, and what is still unknown (%s)" % str(followed_lines),
		followed_lines.has("%s: %d ▰▰▰▰▰" % [HudArmyVocab.SIGHTED_CARD_WARRIORS_KEY, FOLLOWED_SIZE])
		and followed_lines.has("%s: 40%% defence" % HudArmyVocab.ORDERS_STANCE_KEY)
		and followed_lines.has("%s: Wear them down" % HudArmyVocab.ORDERS_FRONT_KEY)
		and followed_lines.has("Weapon: Spear ×9 (seen turn %d)" % (TURN - WEAPON_SEEN_AGO))
		and followed_lines.has("Followed %d turns" % FOLLOWED_TURNS))
	await _show(FOLLOWED_TILE, "enemy_card_followed")
	var ghost_lines := HudArmyVocab.sighted_card_lines(sighted[3], TURN)
	await _show(GHOST_TILE, "enemy_card_last_seen")
	h._assert_hud("enemy card: a last-seen army says the turn and offers no Attack (%s)" % str(ghost_lines),
		ghost_lines.has("%s: Last seen turn %d" % [HudArmyVocab.SIGHTED_CARD_SEEN_KEY, TURN - GHOST_AGO])
		and not _attack_visible())
	# The link's route: the HUD lights the same card for a sighted entry handed to it.
	h._hud.show_tile_selection(_tile(FAR_TILE))
	h._hud.show_sighted_army(_sighted()[1])
	await h._settle()
	var sel = h._hud._selection
	h._assert_hud("enemy card: the See-their-army route lights that army's card",
		sel.subject() == HudSelectionState.SUBJECT_ARMY and int(sel.army().get("unit", 0)) == CLOSE_UNIT)
	h._hud.update_sighted_armies([])
	await h._settle()

func _show(tile: Vector2i, frame: String) -> void:
	h._hud.show_tile_selection(_tile(tile))
	await h._settle()
	await h._save(frame)

func _attack_visible() -> bool:
	var attack := h._hud.find_child("ArmyAttackButton", true, false) as Button
	return attack != null and attack.is_visible_in_tree()
