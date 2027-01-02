extends RefCounted

## **A SIGHTING IS A SCOUTING REPORT** (`docs/plan_battles.md`, "Decided: what a sighting tells (#971)"): what the
## panel and its big view say of another people's sighted army. Five states, as an army comes on: seen far off with
## nothing known (no Strength to judge, Readiness unknown), close with its Strength, weapons and Readiness read,
## followed by recon with its orders, at the gates, lost from sight (no Attack, no Send recon), and a close army whose
## Readiness alone is still unread; then a hex holding a force of seven units.

const Readout := preload("res://tools/ui_preview/readouts.gd")
const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const Land := preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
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

const ATTACK_ACTS := [HudLandPanelVocab.ACT_ATTACK]
const RECON_ACTS := [HudLandPanelVocab.ACT_RECON, HudLandPanelVocab.ACT_RECON_RECALL]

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
	await _show([far], FAR_TILE, "about_army_far")
	h._assert_hud("army far: not enough to judge with how to learn it, no bar",
		_strength_figure() == Land.UNKNOWN
		and _strength_lines().has("Get within 2 hexes to see their arms")
		and (_column("strength").get("bar", {}) as Dictionary).is_empty())
	h._assert_hud("army far: the soldiers count, marching, Readiness unknown with how to learn it (%s)" % _column("soldiers"),
		_column("soldiers").get("figure", "") == "%d–%d" % [FAR_LOW, FAR_HIGH]
		and _value(Job.ABOUT_NOW).begins_with(HudArmyVocab.ENEMY_STATUS_MARCHING)
		and _value(Job.ABOUT_READINESS) == HudArmyVocab.READINESS_UNKNOWN_WORD
		and _tip(Job.ABOUT_READINESS) == HudArmyVocab.readiness_unknown_hint())
	h._assert_hud("army far: one pip of how sure, said with what it is, and recon offered",
		int((_column("sure").get("pips", {}) as Dictionary).get("filled", -1)) == 1
		and _column("sure").get("tooltip", "") == HudArmyVocab.SIGHTED_CARD_CERTAINTY_TOOLTIP
		and String(Readout.about_drawn(h)["text"]).contains("How well we know them")
		and _verb(RECON_ACTS).text == HudArmyVocab.ENEMY_BUTTON_RECON)
	await Readout.close_about(h)

	# 2. Close and closing on our camp: weapons and wounded read, our soldiers as the blue tick.
	var close_tile := camp_tile - Vector2i(CLOSE_AWAY, 0)
	var close := _closing(_army(StoryFx.ENEMY_UNIT, close_tile, "Riverfolk Archers", CLOSE_LOW, CLOSE_HIGH, CLOSE_CERTAINTY),
		band_id, CLOSE_AWAY, CLOSE_TURNS)
	_weapons(close, TURN, [{"item": "spear", "name": "Spear", "count": 7}, {"item": "bow", "name": "Bow", "count": 4}])
	_strength(close, CLOSE_STRENGTH_LOW, CLOSE_STRENGTH_HIGH)
	_readiness(close, CLOSE_READINESS, "worn", CLOSE_WOUNDED, true, TURN - WOUNDED_SEEN_AGO)
	await _show([close], close_tile, "about_army_close")
	var bar: Dictionary = _column("strength").get("bar", {})
	h._assert_hud("army close: marching on the camp, the Strength range and our camp's against it (%s)" % str(bar),
		_value(Job.ABOUT_NOW) == Job.ABOUT_COUNT_WORDS % [HudArmyVocab.ENEMY_STATUS_MARCHING_ON_FORMAT % String(camp["name"]),
			HudArmyVocab.ENEMY_STATUS_AWAY_FORMAT % CLOSE_TURNS]
		and _strength_figure() == "%d–%d" % [CLOSE_STRENGTH_LOW, CLOSE_STRENGTH_HIGH]
		and _strength_lines().has(HudArmyVocab.ENEMY_COUNT_GUESS)
		and not bar.is_empty()
		and _column("strength").get("note", "") == _ours(camp))
	h._assert_hud("army close: the soldiers and arms, Worn with its reasons and read turn (%s)" % _value(Job.ABOUT_READINESS),
		_soldiers() == ["%d–%d" % [CLOSE_LOW, CLOSE_HIGH], "mostly spears, some bows"]
		and _value(Job.ABOUT_READINESS) == "Worn, %d wounded, tired, read turn %d" % [CLOSE_WOUNDED, TURN - WOUNDED_SEEN_AGO])
	Readout.assert_columns_written_out(h, "army close")
	Readout.assert_well_formed(h, "army close")
	await Readout.close_about(h)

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
	await _show([followed], close_tile, "about_army_followed")
	h._assert_hud("army followed: the exact Strength, Fresh with no reasons (%s)" % _value(Job.ABOUT_READINESS),
		_strength_figure() == str(FOLLOWED_STRENGTH) and _strength_lines().has(HudArmyVocab.ENEMY_COUNT_EXACT)
		and _value(Job.ABOUT_READINESS) == "Fresh")
	h._assert_hud("army followed: orders in the own-orders words, Recall recon, all five pips",
		_value(Job.ABOUT_ORDERS) == HudArmyVocab.ENEMY_ORDERS_FOLLOWED_FORMAT % FOLLOWED_TURNS
		and _orders() == [HudArmyVocab.ORDERS_STANCE_FORMAT % 40, "Wear them down", HudArmyVocab.ORDERS_PURSUE_ON]
		and _verb(RECON_ACTS).text == HudArmyVocab.ENEMY_BUTTON_RECALL and _actions_pinned()
		and int((_column("sure").get("pips", {}) as Dictionary).get("filled", -1)) == 5)
	await Readout.close_about(h)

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
	await _show([gates], Vector2i(int(gates["x"]), int(gates["y"])), "about_army_gates")
	h._assert_hud("army gates: at the camp's gates, attack next turn, the camp's mark, the unlearned orders unknown (%s)"
		% str(_orders()),
		_value(Job.ABOUT_NOW) == Job.ABOUT_COUNT_WORDS % [HudArmyVocab.ENEMY_STATUS_GATES_FORMAT % String(camp["name"]),
			HudArmyVocab.ENEMY_STATUS_GATES_DETAIL]
		and _column("strength").get("note", "") == _ours(camp)
		and _orders() == [HudArmyVocab.ORDERS_STANCE_FORMAT % 40, Job.ABOUT_UNKNOWN, Job.ABOUT_UNKNOWN])
	await Readout.close_about(h)

	# 5. Lost from sight: grey band, faded, no Attack, no Send recon.
	h._hud.update_band_alerts([camp])
	var ghost := _army(GHOST_UNIT, GHOST_TILE, "Mist Walkers", CLOSE_LOW, CLOSE_HIGH, CLOSE_CERTAINTY)
	ghost["in_sight"] = false
	ghost["last_seen_turn"] = TURN - GHOST_AGO
	_weapons(ghost, TURN - GHOST_AGO, [{"item": "spear", "name": "Spear", "count": 7}])
	await _show([ghost], GHOST_TILE, "about_army_last_seen")
	h._assert_hud("army last seen: when and how long ago, no Attack and no Send recon",
		_value(Job.ABOUT_NOW) == Job.ABOUT_COUNT_WORDS % [HudArmyVocab.ENEMY_STATUS_LAST_SEEN,
			"turn %d · %d turns ago" % [TURN - GHOST_AGO, GHOST_AGO]]
		and _column("sure").get("note", "") == Land.SEEN % (TURN - GHOST_AGO)
		and _verb(ATTACK_ACTS) == null and _verb(RECON_ACTS) == null
		and _value(Job.ABOUT_ATTACK) == "" and _value(Job.ABOUT_RECON) == "")
	Readout.assert_well_formed(h, "army last seen")
	await Readout.close_about(h)

	# 6. Close with Strength known but Readiness unread: the gauge is dim, the word Unknown, the hint says how to learn it.
	var unread := _closing(_army(StoryFx.ENEMY_UNIT, close_tile, "Riverfolk Archers", CLOSE_LOW, CLOSE_HIGH, CLOSE_CERTAINTY),
		band_id, CLOSE_AWAY, CLOSE_TURNS)
	_weapons(unread, TURN, [{"item": "spear", "name": "Spear", "count": 5}, {"item": "bow", "name": "Bow", "count": 5},
		{"item": "club", "name": "Club", "count": 2}])
	_strength(unread, CLOSE_STRENGTH_LOW, CLOSE_STRENGTH_HIGH)
	await _show([unread], close_tile, "about_army_readiness_unknown")
	h._assert_hud("army readiness unknown: the Strength shows, the weapons are listed (none over half), Readiness reads Unknown",
		_strength_figure() == "%d–%d" % [CLOSE_STRENGTH_LOW, CLOSE_STRENGTH_HIGH]
		and _soldiers() == ["%d–%d" % [CLOSE_LOW, CLOSE_HIGH], "spears, bows"]
		and _value(Job.ABOUT_READINESS) == HudArmyVocab.READINESS_UNKNOWN_WORD
		and _tip(Job.ABOUT_READINESS) == HudArmyVocab.readiness_unknown_hint())
	await Readout.close_about(h)

	# 7. A hex holding seven of their units: the force, in a two-level chain with a can't-make-out row.
	var force_tile := Vector2i(30, 8)
	var force := _force(force_tile, false)
	h._hud.update_band_alerts([camp])
	await _show(force, force_tile, "about_force_pick")
	await Readout.close_about(h)
	h._hud.show_sighted_army(force[0])
	await h._settle()
	await Readout.open_about(h)
	await h._save("about_force")
	var members := ArmyTree.force_members(force, force[0])
	h._assert_hud("force: a hex of seven units of one people (%d members) is read as the force" % members.size(),
		h._hud._selection.army().has(SelectionCardController.FORCE_MEMBERS_KEY) and members.size() == FORCE_UNITS)
	h._assert_hud("force: titled by people (units not all made out), saying the units seen (%s)" % _value(Job.ABOUT_PEOPLE),
		h._hud._jobs.model()["title"] == "Riverfolk army"
		and _value(Job.ABOUT_PEOPLE) == "Riverfolk · %d units seen" % FORCE_UNITS)
	h._assert_hud("force: Strength is not shown while one unit's is unread (not enough to judge, no bar)",
		_strength_figure() == Land.UNKNOWN
		and (_column("strength").get("bar", {}) as Dictionary).is_empty())
	h._assert_hud("force: Readiness is the weighted mean of the units that have one (Worn), the wounded summed",
		_value(Job.ABOUT_READINESS) == "Worn, %d wounded, tired" % FORCE_WOUNDED)
	var names := _unit_names()
	h._assert_hud("force: the shared leaders stand over their units (%s)" % str(names),
		names.find("Fen Host") == 0 and names.find("Red Company") == 1 and names.find("Red Spears") > 1
		and names.find("Blue Company") > names.find("Red Spears") and names.find("Blue Spears") > names.find("Blue Company"))
	var ordered := _unit_value("Red Archers")
	var partial := _unit_value("Blue Spears")
	var bare := _unit_value("Red Spears")
	h._assert_hud("force: a unit row says each learned order, unlearned orders nothing (%s / %s / %s)" % [ordered, partial, bare],
		ordered.contains("60% defence") and ordered.contains("wear them down")
		and ordered.contains(LandPanelModel.lower_first(HudArmyVocab.ORDERS_PURSUE_ON))
		and partial.contains("30% defence") and not partial.contains("wear them down")
		and not partial.contains(LandPanelModel.lower_first(HudArmyVocab.ORDERS_PURSUE_ON))
		and not bare.contains("defence"))
	var unknown := Readout.about_row(h, HudArmyVocab.FORCE_UNKNOWN_ROW_TITLE, Job.SECTION_UNITS)
	h._assert_hud("force: the units not made out fold into one row saying not enough to judge",
		unknown.get("value", "") == HudArmyVocab.ENEMY_STRENGTH_UNKNOWN
		and unknown.get("tooltip", "") == HudArmyVocab.FORCE_UNKNOWN_ROW_TOOLTIP)
	h._assert_hud("force: Attack and Send recon stand in the panel",
		_verb(ATTACK_ACTS) != null and _verb(RECON_ACTS) != null)
	Readout.assert_columns_written_out(h, "force")
	Readout.assert_well_formed(h, "force")
	await Readout.close_about(h)
	h._assert_hud("force: a force whose units are all made out is titled by the leader they share",
		ArmyTree.force_title(_force(force_tile, true)) == "Fen Host")
	# Every unit's Strength read: the sum shows.
	var known_force := _force(force_tile, true)
	h._hud.update_sighted_armies(known_force)
	h._hud.show_sighted_army(known_force[0])
	await h._settle()
	await Readout.open_about(h)
	await h._save("about_force_known")
	var total := ArmyTree.force_strength(known_force)
	var summed := HudArmyVocab.grouped_range(int(total["low"]), int(total["high"]))
	h._assert_hud("force known: the summed range %s, titled by the shared leader, no can't-make-out row" % summed,
		_strength_figure() == summed and h._hud._jobs.model()["title"] == "Fen Host"
		and Readout.about_row(h, HudArmyVocab.FORCE_UNKNOWN_ROW_TITLE, Job.SECTION_UNITS).is_empty()
		and _column("strength").get("figure", "") == summed)
	# Attack / Send recon act on the largest unit by strength_high (Blue Spears, 4th), else by size_high.
	h._assert_hud("force: the actions' target is the unit with the highest strength_high",
		int(ArmyTree.force_target(known_force).get("unit", 0)) == FORCE_FIRST_UNIT + 3)
	var no_strength := _force(force_tile, false)
	for entry in no_strength:
		(entry as Dictionary)["has_strength"] = false
	h._assert_hud("force: with no Strength read anywhere the target is the largest by size_high",
		int(ArmyTree.force_target(no_strength).get("unit", 0)) == FORCE_FIRST_UNIT + no_strength.size() - 1)
	# A unit row picks that unit, and the view becomes its own.
	h._hud._jobs.on_action(Readout.about_row(h, "Red Spears", Job.SECTION_UNITS)["action"])
	await h._settle()
	await h._settle()
	h._assert_hud("force: a unit row picks that unit, the view now its own",
		h._hud._jobs.is_about() and h._hud._jobs.model()["title"] == "Red Spears"
		and int(h._hud._selection.army().get("unit", 0)) == FORCE_FIRST_UNIT
		and Readout.about_section(h, Job.SECTION_UNITS).is_empty())
	await h._save("about_force_unit")
	await Readout.close_about(h)

	# The See-their-army route lights this same card for a sighted entry handed to the HUD.
	h._hud.update_sighted_armies([far, ghost])
	h._hud.show_tile_selection(_tile(FAR_TILE))
	h._hud.show_sighted_army(ghost)
	await h._settle()
	var sel = h._hud._selection
	h._assert_hud("army: the See-their-army route picks that army",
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

func _value(name: String) -> String:
	return Readout.about_value(h, name)

func _tip(name: String) -> String:
	return String(Readout.about_row(h, name).get("tooltip", ""))

## The Strength column's note on our camp's own.
func _ours(camp: Dictionary) -> String:
	return Land.RIVAL_STRENGTH % [String(camp["name"]), HudArmyVocab.grouped(StoryFx.CAMP_STRENGTH)]

func _orders() -> Array:
	return [_value(HudArmyVocab.ENEMY_ORDERS_STANCE_LABEL), _value(HudArmyVocab.ENEMY_ORDERS_FRONT_LABEL),
		_value(HudArmyVocab.ENEMY_ORDERS_PURSUE_LABEL)]

## The Strength column as the big view writes it out.
func _strength_figure() -> String:
	var section := Readout.about_section(h, Job.ABOUT_COLUMN_ID % "strength")
	return String(section.get("figure", "")) if String(section.get("figure", "")) != "" \
		else String(section.get("words", ""))

func _strength_lines() -> Array:
	return Readout.about_section(h, Job.ABOUT_COLUMN_ID % "strength").get("lines", [])

## The panel column of that id, `{}` where there is none.
func _column(id: String) -> Dictionary:
	for column: Dictionary in (h._hud._landpanel as LandPanelController).facts().get("columns", []):
		if String(column["id"]) == id:
			return column
	return {}

## The soldiers and their arms as the big view writes the column out.
func _soldiers() -> Array:
	var section := Readout.about_section(h, Job.ABOUT_COLUMN_ID % "soldiers")
	return [String(section.get("figure", "")), String(section.get("note", ""))]

## The `Units` rows by what each names: a leader's own name, else the row's.
func _unit_names() -> Array:
	var out: Array = []
	for row: Dictionary in Readout.about_section(h, Job.SECTION_UNITS).get("rows", []):
		out.append(String(row["value"]) if String(row["name"]) == Job.ABOUT_LEADER else String(row["name"]))
	return out

func _unit_value(name: String) -> String:
	return Readout.about_value(h, name, Job.SECTION_UNITS)

## Pick the hex of a fresh sighting, and open the big view on what the pick lit.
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
	await Readout.open_about(h)
	await h._save(frame)

## The big view's heading verb that does one of `acts`, null where it offers none.
func _verb(acts: Array) -> Button:
	var row := (h._hud._jobs.view as BigView).find_child("Verbs", true, false)
	for child in (row.get_children() if row != null else []):
		var button := child as Button
		if button != null and button.is_visible_in_tree() and not button.is_queued_for_deletion() \
				and acts.has((button.get_meta(BigView.ACTION_META, {}) as Dictionary).get(Land.ACTION, "")):
			return button
	return null

## The verbs stand on screen, so they are never below a fold.
func _actions_pinned() -> bool:
	var button := _verb(RECON_ACTS)
	return button != null and h.get_viewport().get_visible_rect().encloses(button.get_global_rect())
