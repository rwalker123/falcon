extends RefCounted

## **THE BATTLE MARK IS ONE TURN LONG** (#988): the battle drawn into its hex (swords, double outline, wash), the orb's way-back row
## and the panel's reachability all read ONE list, `BattleController`'s held battles. A settled battle is on the wire for one frame and is marked for the
## turn it happened in; a battle still being fought is marked every turn it fights. The click cycle and the tile card (their
## own assertions live in the `tile_panel` chapter's ring walk) read the same list. An ONLOOKER's battle (neither side the
## viewer's) is held and marked but never put to the player, and its panel has no controls.

const EXPECTED_CHECKPOINTS := 28

const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")
const StoryFx := preload("res://tools/ui_preview/chapters/camp_story_fixtures.gd")

## Hex radii (the map's zoom is its hex radius), one inside each level of detail and one on each side of every threshold.
const NEAR_HEX_RADIUS := 90.0
const FAR_HEX_RADIUS := 14.0
const REGION_HEX_RADIUS := 6.0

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
	_levels()
	_states_by_outcome(battles, band_id)
	await _onlooker(battles, turn)
	h._hud.update_overlay(turn, {})
	battles.reset_world_state()
	story.reset_world_state()
	h._hud.update_army([])
	FactionNames.reset()
	await h._settle()

## The held battles' `{id, tile}` -- what the click cycle and the tile card read; the state is asserted apart (`_states`).
func _marked(story: CampStoryController) -> Array:
	var out: Array = []
	for mark in story.map_story()["battlefields"]:
		out.append({"id": (mark as Dictionary)["id"], "tile": (mark as Dictionary)["tile"]})
	return out

func _states(story: CampStoryController) -> Array:
	var out: Array = []
	for mark in story.map_story()["battlefields"]:
		out.append((mark as Dictionary)[HudCampStoryVocab.BATTLE_STATE_KEY])
	return out

## A settled battle: marked the turn it happened, gone when the next turn resolves; the mark IS the held battle.
func _one_turn(story: CampStoryController, battles: BattleController, band_id: int, tile: Vector2i, turn: int) -> void:
	var settled := StoryFx.battle(band_id, HudBattleVocab.OUTCOME_CAMP_HELD, StoryFx.ROUND_COUNT)
	var id := int(settled[HudBattleVocab.BATTLE_ID_KEY])
	h._hud.update_battles([settled])
	await h._settle()
	h._assert_hud("one turn: the settled battle is marked on its hex the turn it happened",
		_marked(story) == [{"id": id, "tile": tile}] and battles.battles_on_tile(tile).size() == 1)
	h._assert_hud("one turn: the camp held, so the mark reads HELD (%s)" % [_states(story)],
		_states(story) == [HudCampStoryVocab.BATTLE_STATE_HELD])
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
	h._assert_hud("unsettled: marked on the turn it begins, FIGHTING (%s)" % [_states(story)],
		_marked(story) == [{"id": id, "tile": tile}] and _states(story) == [HudCampStoryVocab.BATTLE_STATE_FIGHTING])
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

## **THE MARK'S STATE FOLLOWS THE BATTLE**: fighting while it goes on, held when the viewer's camp held or it won the field (or both
## broke), fallen when the camp was taken or the field lost, watching for another people's fight.
func _states_by_outcome(battles: BattleController, band_id: int) -> void:
	var expect := {
		HudBattleVocab.OUTCOME_ONGOING: HudCampStoryVocab.BATTLE_STATE_FIGHTING,
		HudBattleVocab.OUTCOME_CAMP_HELD: HudCampStoryVocab.BATTLE_STATE_HELD,
		HudBattleVocab.OUTCOME_CAMP_TAKEN: HudCampStoryVocab.BATTLE_STATE_FALLEN,
		HudBattleVocab.OUTCOME_SPARED: HudCampStoryVocab.BATTLE_STATE_HELD,
	}
	for outcome in expect:
		var battle := StoryFx.battle(band_id, String(outcome), StoryFx.ROUND_COUNT)
		h._assert_hud("state: my camp, outcome %s reads %s" % [outcome, expect[outcome]],
			battles.mark_state(battle) == expect[outcome])
	var pack_broke := BattleFx.pack_battle(band_id, HudBattleVocab.OUTCOME_CAMP_TAKEN)
	h._assert_hud("state: a pack that broke my line reads LINE_BROKE, drawn in the held amber, not fallen red",
		battles.mark_state(pack_broke) == HudCampStoryVocab.BATTLE_STATE_LINE_BROKE
		and CampStoryRenderer.state_ink(HudCampStoryVocab.BATTLE_STATE_LINE_BROKE) == HudStyle.WARN)
	var watching := BattleFx.onlooker_camp_battle(HudBattleVocab.OUTCOME_CAMP_TAKEN)
	h._assert_hud("state: another people's fight reads WATCHING even when settled",
		battles.mark_state(watching) == HudCampStoryVocab.BATTLE_STATE_WATCHING)

## **THE ZOOM LEVELS SWITCH AT THE MAP'S OWN THRESHOLDS**: swords faint near, solid far, none (the hex filled) at region; and the
## pulse reaches only a fighting mark.
func _levels() -> void:
	var near := CampStoryRenderer.detail_for(NEAR_HEX_RADIUS)
	var far := CampStoryRenderer.detail_for(FAR_HEX_RADIUS)
	var region := CampStoryRenderer.detail_for(REGION_HEX_RADIUS)
	h._assert_hud("lod: %s radius is NEAR, %s FAR, %s REGION" % [NEAR_HEX_RADIUS, FAR_HEX_RADIUS, REGION_HEX_RADIUS],
		near == CampStoryRenderer.Detail.NEAR and far == CampStoryRenderer.Detail.FAR and region == CampStoryRenderer.Detail.REGION)
	h._assert_hud("lod: NEAR starts exactly where the map drops its unit icons (%s)" % MapView.ICON_MIN_DETAIL_RADIUS,
		CampStoryRenderer.detail_for(MapView.ICON_MIN_DETAIL_RADIUS) == CampStoryRenderer.Detail.NEAR
		and CampStoryRenderer.detail_for(MapView.ICON_MIN_DETAIL_RADIUS - 0.01) == CampStoryRenderer.Detail.FAR)
	h._assert_hud("lod: REGION starts where the map's smallest detail gate ends (%s)" % MapView.TEMPERATURE_HATCH_MIN_RADIUS,
		CampStoryRenderer.detail_for(MapView.TEMPERATURE_HATCH_MIN_RADIUS) == CampStoryRenderer.Detail.FAR
		and CampStoryRenderer.detail_for(MapView.TEMPERATURE_HATCH_MIN_RADIUS - 0.01) == CampStoryRenderer.Detail.REGION)
	var fighting := HudCampStoryVocab.BATTLE_STATE_FIGHTING
	var held := HudCampStoryVocab.BATTLE_STATE_HELD
	var near_still := CampStoryRenderer.alphas(held, CampStoryRenderer.Detail.NEAR, 0.0)
	var far_still := CampStoryRenderer.alphas(held, CampStoryRenderer.Detail.FAR, 0.0)
	h._assert_hud("lod: faint swords near (%.2f), solid far (%.2f), the wash stronger far (%.2f > %.2f)"
		% [near_still["sword"], far_still["sword"], far_still["wash"], near_still["wash"]],
		is_equal_approx(float(near_still["sword"]), HudCampStoryVocab.BATTLE_SWORD_ALPHA_NEAR)
		and is_equal_approx(float(far_still["sword"]), HudCampStoryVocab.BATTLE_SWORD_ALPHA_FAR)
		and float(far_still["wash"]) > float(near_still["wash"]))
	var lo := CampStoryRenderer.alphas(fighting, CampStoryRenderer.Detail.NEAR, 0.0)
	var hi := CampStoryRenderer.alphas(fighting, CampStoryRenderer.Detail.NEAR, 1.0)
	h._assert_hud("lod: a fighting mark pulses its swords between %.2f and %.2f near" % [lo["sword"], hi["sword"]],
		is_equal_approx(float(lo["sword"]), HudCampStoryVocab.BATTLE_SWORD_PULSE_NEAR_MIN)
		and is_equal_approx(float(hi["sword"]), HudCampStoryVocab.BATTLE_SWORD_PULSE_NEAR_MAX))
	var still_lo := CampStoryRenderer.alphas(held, CampStoryRenderer.Detail.NEAR, 0.0)
	var still_hi := CampStoryRenderer.alphas(held, CampStoryRenderer.Detail.NEAR, 1.0)
	h._assert_hud("lod: a held mark does not pulse", still_lo == still_hi)
	h._assert_hud("lod: the region fill is %.1f and pulses only while fighting" % HudCampStoryVocab.BATTLE_REGION_FILL_ALPHA,
		is_equal_approx(float(still_hi["fill"]), HudCampStoryVocab.BATTLE_REGION_FILL_ALPHA)
		and float(CampStoryRenderer.alphas(fighting, CampStoryRenderer.Detail.REGION, 0.0)["fill"])
			< float(CampStoryRenderer.alphas(fighting, CampStoryRenderer.Detail.REGION, 1.0)["fill"]))
	h._assert_hud("lod: each state has its own ink",
		CampStoryRenderer.state_ink(fighting) == HudStyle.DANGER and CampStoryRenderer.state_ink(held) == HudStyle.WARN
		and CampStoryRenderer.state_ink(HudCampStoryVocab.BATTLE_STATE_FALLEN) != HudStyle.DANGER
		and CampStoryRenderer.state_ink(HudCampStoryVocab.BATTLE_STATE_WATCHING) == HudStyle.INK_DIM)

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
		battles.battle_marks() == [{"id": id, "tile": camp_tile, HudCampStoryVocab.BATTLE_STATE_KEY: HudCampStoryVocab.BATTLE_STATE_WATCHING}] and battles.battles_on_tile(camp_tile).size() == 1)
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
	var yours := panel.find_child("You", true, false).find_child("SideName", true, false) as Label
	var theirs := panel.find_child("Them", true, false).find_child("SideName", true, false) as Label
	var cost := panel.find_child("VerdictCost", true, false) as Label
	h._assert_hud("onlooker: each side names its people (%s | %s) and the overlay's cost names them (%s)"
		% [yours.text, theirs.text, cost.text],
		yours.text == BattleFx.ONLOOKER_CAMP_PEOPLE and theirs.text == BattleFx.ONLOOKER_ATTACKER_PEOPLE
		and cost.text.begins_with(BattleFx.ONLOOKER_CAMP_PEOPLE + ": ") and cost.text.contains(BattleFx.ONLOOKER_ATTACKER_PEOPLE + ": ")
		and not cost.text.contains("Yours") and not cost.text.contains("Theirs"))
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
