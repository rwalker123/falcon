extends RefCounted

## **THE BATTLE MARK IS ONE TURN LONG** (#988): the crossed-swords mark, the orb's way-back row and the panel's reachability
## all read ONE list, `BattleController`'s held battles. A settled battle is on the wire for one frame and is marked for the
## turn it happened in; a battle still being fought is marked every turn it fights. The click cycle and the tile card (their
## own assertions live in the `tile_panel` chapter's ring walk) read the same list. An ONLOOKER's battle (neither side the
## viewer's) is held and marked but never put to the player, and its panel has no controls.

const EXPECTED_CHECKPOINTS := 16

const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")
const StoryFx := preload("res://tools/ui_preview/chapters/camp_story_fixtures.gd")

## Two hex radii (the map's zoom is its hex radius) at which the mark's on-screen size is compared.
const FAR_HEX_RADIUS := 12.0
const NEAR_HEX_RADIUS := 90.0

var h

func run(harness) -> void:
	h = harness
	var camp: Dictionary = StoryFx.camp()
	var band_id := int(camp["band_id"])
	var tile := Vector2i(StoryFx.CAMP_X, StoryFx.CAMP_Y)
	var story: CampStoryController = h._hud.camp_story()
	var battles: BattleController = h._hud.battles()
	story.reset_world_state()
	battles.reset_world_state()
	h._hud._targeting.cancel_active_targeting()
	h._hud.update_band_alerts([camp])
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	var turn: int = h._hud._band_labor.current_turn()
	h._hud.update_overlay(turn, {})
	await h._settle()
	h._assert_hud("marks: no 3-turn fade is left in the vocabulary",
		not (load("res://src/scripts/ui/hud/hud_camp_story_vocab.gd") as GDScript).get_script_constant_map().has("BATTLEFIELD_MARK_TURNS"))
	await _one_turn(story, battles, band_id, tile, turn)
	await _unsettled(story, battles, band_id, tile, turn)
	_constant_size()
	await _onlooker(battles, turn)
	h._hud.update_overlay(turn, {})
	battles.reset_world_state()
	story.reset_world_state()
	h._hud.update_army([])
	FactionNames.reset()
	await h._settle()

func _marked(story: CampStoryController) -> Array:
	return story.map_story()["battlefields"]

## A settled battle: marked the turn it happened, gone when the next turn resolves; the mark IS the held battle.
func _one_turn(story: CampStoryController, battles: BattleController, band_id: int, tile: Vector2i, turn: int) -> void:
	var settled := StoryFx.battle(band_id, HudBattleVocab.OUTCOME_CAMP_HELD, StoryFx.ROUND_COUNT)
	var id := int(settled[HudBattleVocab.BATTLE_ID_KEY])
	h._hud.update_battles([settled])
	await h._settle()
	h._assert_hud("one turn: the settled battle is marked on its hex the turn it happened",
		_marked(story) == [{"id": id, "tile": tile}] and battles.battles_on_tile(tile).size() == 1)
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	battles.close_battle_panel(id)
	await h._settle()
	h._assert_hud("one turn: the mark and the orb row are the same battle (%d rows)" % orb._battle_rows.size(),
		orb._battle_rows.size() == 1 and int(orb._battle_rows[0][HudAttentionVocab.ATTENTION_PANEL_SUBJECT]) == id)
	# The turn resolves: the battle is not sent again and its mark goes with the orb row.
	h._hud.update_overlay(turn + 1, {})
	h._hud.update_battles([])
	await h._settle()
	h._assert_hud("one turn: the next turn leaves no mark and no way back",
		_marked(story).is_empty() and battles.battle_ids().is_empty() and orb._battle_rows.is_empty())
	h._hud.update_overlay(turn, {})

## A fight that goes on is marked every turn it fights, and goes the turn it is not on the wire.
func _unsettled(story: CampStoryController, battles: BattleController, band_id: int, tile: Vector2i, turn: int) -> void:
	var whole := StoryFx.battle(band_id, HudBattleVocab.OUTCOME_ONGOING, StoryFx.ROUND_COUNT)
	var id := int(whole[HudBattleVocab.BATTLE_ID_KEY])
	h._hud.update_battles([StoryFx.at_round(whole, 1)])
	await h._settle()
	h._assert_hud("unsettled: marked on the turn it begins", _marked(story) == [{"id": id, "tile": tile}])
	h._hud.update_overlay(turn + 1, {})
	h._hud.update_battles([StoryFx.later_turn(whole, 1)])
	await h._settle()
	h._assert_hud("unsettled: still marked on its second turn", _marked(story) == [{"id": id, "tile": tile}])
	h._hud.update_overlay(turn + 2, {})
	h._hud.update_battles([])
	await h._settle()
	h._assert_hud("unsettled: unmarked once it is no longer fought", _marked(story).is_empty())
	h._hud.update_overlay(turn, {})
	battles.reset_world_state()

## The swords are the same size on screen at every zoom: the hex radius moves their anchor, never their size.
func _constant_size() -> void:
	var centre := Vector2(100.0, 100.0)
	var far := CampStoryRenderer.battle_mark_geometry(centre, FAR_HEX_RADIUS)
	var near := CampStoryRenderer.battle_mark_geometry(centre, NEAR_HEX_RADIUS)
	h._assert_hud("size: the mark's on-screen radius is %.0f px at both zooms (%s / %s)"
		% [HudCampStoryVocab.BATTLE_MARK_RADIUS_PX, far["radius"], near["radius"]],
		is_equal_approx(float(far["radius"]), float(near["radius"]))
		and is_equal_approx(float(far["radius"]), HudCampStoryVocab.BATTLE_MARK_RADIUS_PX))
	h._assert_hud("size: only the anchor follows the zoom", (far["center"] as Vector2) != (near["center"] as Vector2))

## Another people's fight: held and marked where it is, never asked of the player, read-only, both peoples named.
func _onlooker(battles: BattleController, turn: int) -> void:
	FactionNames.update([{"faction": BattleFx.ONLOOKER_CAMP_FACTION, "name": BattleFx.ONLOOKER_CAMP_PEOPLE},
		{"faction": BattleFx.ONLOOKER_ATTACKER_FACTION, "name": BattleFx.ONLOOKER_ATTACKER_PEOPLE}])
	var camp_fight := BattleFx.onlooker_camp_battle()
	var id := int(camp_fight[HudBattleVocab.BATTLE_ID_KEY])
	h._hud.update_battles([camp_fight])
	await h._settle()
	h._assert_hud("onlooker: a battle of other peoples is held but not put to the player",
		battles.battle_ids() == [id] and not h._hud.stage().is_open(HudStageVocab.battle_surface(id))
		and not h._hud.stage().is_waiting(HudStageVocab.battle_surface(id)))
	var camp_tile := Vector2i(BattleFx.ONLOOKER_CAMP_X, BattleFx.ONLOOKER_CAMP_Y)
	h._assert_hud("onlooker: the mark lands on the wired camp hex though no band of the viewer's is known there",
		battles.battle_marks() == [{"id": id, "tile": camp_tile}] and battles.battles_on_tile(camp_tile).size() == 1)
	battles.reopen(id)
	await h._settle()
	var panel := battles.panel_for(id)
	var controls: Array = []
	for node in panel.find_children("*", "Button", true, false):
		var button_name := String(node.name)
		if button_name.begins_with("Order_") or button_name.begins_with("Pursue_") or button_name.begins_with("Front_"):
			controls.append(button_name)
	h._assert_hud("onlooker: an unsettled fight still shows no controls (%s)" % str(controls),
		controls.is_empty() and panel.find_child("Row_militia_home", true, false) == null
		and panel.find_child("BattleRows", true, false) != null)
	h._assert_hud("onlooker: the title names both peoples (%s)" % panel._title_label.text,
		panel._title_label.text == HudCampStoryVocab.ONLOOKER_TITLE_FORMAT % [
			BattleFx.ONLOOKER_CAMP_PEOPLE, BattleFx.ONLOOKER_ATTACKER_PEOPLE])
	var yours := panel.find_child("CostYours", true, false) as Label
	var theirs := panel.find_child("CostTheirs", true, false) as Label
	h._assert_hud("onlooker: each side's cost line names its people (%s | %s)" % [yours.text, theirs.text],
		yours.text.begins_with(BattleFx.ONLOOKER_CAMP_PEOPLE + ": ") and theirs.text.begins_with(BattleFx.ONLOOKER_ATTACKER_PEOPLE + ": ")
		and not yours.text.begins_with("Yours") and not theirs.text.begins_with("Theirs"))
	await h._save("battle_onlooker")
	battles.close_battle_panel(id)
	# The wire's name stands in when the roster does not know the band; with no people either, the band's name does.
	var unnamed := camp_fight.duplicate(true)
	unnamed[HudBattleVocab.BATTLE_HAS_CAMP_FACTION_KEY] = false
	h._hud.update_battles([unnamed])
	await h._settle()
	h._assert_hud("onlooker: with no people on the wire the camp's own name stands for it",
		battles._title_of(id) == HudCampStoryVocab.ONLOOKER_TITLE_FORMAT % [
			BattleFx.ONLOOKER_CAMP_NAME, BattleFx.ONLOOKER_ATTACKER_PEOPLE])
	h._hud.update_battles([])
	await h._settle()
