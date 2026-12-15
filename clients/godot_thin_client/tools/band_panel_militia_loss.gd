extends RefCounted

## **WHAT A CAMP FIGHT COST** (issue #975) - `band_panel_preview`'s states for the Militia card's loss line and shortfall,
## the PEOPLE block's loss line and the turn orb's battle reason, in a file of their own so the fixtures do not grow the
## harness. Driven from the harness's run order (`h`), rendering into the same long-lived panel, APPENDED LAST so no
## earlier frame moves.
##
## The fixture is the Rushford fight of turn 2: the militia setting is 10, 8 can answer, 6 militia fell and 1 was wounded
## (back 3 turns on), and the camp's whole loss is 7. Claims: the loss line and where it goes after the turn changes, the
## shortfall and its causes, the PEOPLE line, the orb's reason and its Jump, and that the card's link and the orb's Jump
## both open the battle panel (`BattleController.reopen`).

const BAND_NAME := "Rushford"
const BAND_ENTITY := 904
const BAND_SIZE_BEFORE := 30
const MILITIA_SET := 10
const CAN_ANSWER_SHORT := 8
const WORKING_AGE := 40
const BATTLE_TURN := 2
const HEAL_IN_TURNS := 3
const MILITIA_KILLED := 6
const MILITIA_WOUNDED := 1
const CAMP_KILLED := 7
const CAMP_WOUNDED := 1
const UNFIT := 1
const LOW_MORALE := 0.1
const SHRUNK_SIZE := 1

var h

func _band(size: int, last_battle: bool, battle_id: int, can_answer: int) -> Dictionary:
	var band: Dictionary = h._band_fixture().duplicate(true)
	band["entity"] = BAND_ENTITY
	band["name"] = BAND_NAME
	band["size"] = size
	band["morale"] = LOW_MORALE
	band["tribe_name"] = ""
	band[HudBattleVocab.MILITIA_KEY] = MILITIA_SET
	band[HudBattleVocab.WORKING_AGE_KEY] = WORKING_AGE
	band[HudBattleVocab.SPARE_WORKERS_KEY] = WORKING_AGE
	band[HudBattleVocab.MILITIA_SHORT_KEY] = 0.0
	band[HudBattleVocab.MILITIA_CAN_ANSWER_KEY] = can_answer
	band[HudWorkVocab.BAND_WOUNDED_KEY] = MILITIA_WOUNDED
	band[HudWorkVocab.BAND_UNFIT_KEY] = UNFIT
	band[HudBattleVocab.HAS_LAST_BATTLE_KEY] = last_battle
	if last_battle:
		band[HudBattleVocab.LAST_BATTLE_ID_KEY] = battle_id
		band[HudBattleVocab.LAST_BATTLE_TURN_KEY] = BATTLE_TURN
		band[HudBattleVocab.LAST_BATTLE_KILLED_KEY] = CAMP_KILLED
		band[HudBattleVocab.LAST_BATTLE_WOUNDED_KEY] = CAMP_WOUNDED
		band[HudBattleVocab.LAST_BATTLE_MILITIA_KILLED_KEY] = MILITIA_KILLED
		band[HudBattleVocab.LAST_BATTLE_MILITIA_WOUNDED_KEY] = MILITIA_WOUNDED
		band[HudBattleVocab.LAST_BATTLE_HEAL_TURN_KEY] = BATTLE_TURN + HEAL_IN_TURNS
	return band

func _card() -> Node:
	return h._panel.find_child("MilitiaCard", true, false)

func _link() -> Button:
	var card := _card()
	return card.find_child(HudBattleVocab.LOSS_LINK_NODE, true, false) as Button if card != null else null

func _count_label() -> Label:
	var card := _card()
	return card.find_child(HudBattleVocab.SHORTFALL_NODE, true, false) as Label if card != null else null

func _people_line() -> Label:
	return h._panel.find_child(HudBattleVocab.PEOPLE_LOSS_NODE, true, false) as Label

## The orb reads the band's size against the PREVIOUS snapshot's; the panel's pushes already ingested it, so the entry
## handed in is smaller than any size the harness pushed (the row appears when the band shrank).
func _orb_detail(band: Dictionary) -> String:
	var shrunk := band.duplicate(true)
	shrunk["size"] = SHRUNK_SIZE
	for row_variant in h._hud._attention.build_band_attention([shrunk], []):
		var row: Dictionary = row_variant
		if String(row.get("kind", "")) == HudAttentionVocab.ATTENTION_KIND_LOSING_POPULATION:
			return String(row.get("detail", ""))
	return "(no losing-population row)"

func run(harness) -> void:
	h = harness
	var hud = h._hud
	var battles: BattleController = hud.battles()
	battles.reset_world_state()
	hud.update_overlay(BATTLE_TURN, {})
	var band_id: int = BAND_ENTITY + h.FIXTURE_BAND_ID_OFFSET
	var battle: Dictionary = BattleFx.unit_attacked(band_id)
	battle[HudBattleVocab.BATTLE_OUTCOME_KEY] = HudBattleVocab.OUTCOME_CAMP_HELD
	var id := int(battle[HudBattleVocab.BATTLE_ID_KEY])
	# The band before the fight, so the shrink the orb watches for is real.
	h._panel.set_active_tab(&"band")
	h._push_bands([_band(BAND_SIZE_BEFORE, false, id, MILITIA_SET)])
	await h._settle()

	# ---- 1. A fight the militia can still answer for: the loss line says the dead were replaced -------------------
	var healed := _band(BAND_SIZE_BEFORE - CAMP_KILLED, true, id, MILITIA_SET)
	var orb_band := healed.duplicate(true)
	hud.update_battles([battle])
	h._push_bands([healed])
	battles.close_battle_panel(id)
	await h._settle()
	var link := _link()
	h._assert_band_panel("loss: the line reads the militia's dead, the replacements and the wounded (got %s)"
			% (link.text if link != null else "no line"),
		link != null and link.text == "6 fell at the gates (T2) · 6 workers took their place · 1 wounded, back in 3 turns")
	h._assert_band_panel("loss: no shortfall when the whole setting can answer", _count_label() == null)

	# ---- 2. The same fight with 8 able to answer: the shortfall, and no "took their place" ------------------------
	var short := _band(BAND_SIZE_BEFORE - CAMP_KILLED, true, id, CAN_ANSWER_SHORT)
	h._push_bands([short])
	await h._settle()
	link = _link()
	h._assert_band_panel("loss: the line is '6 fell at the gates (T2) · 1 wounded, back in 3 turns' (got %s)"
			% (link.text if link != null else "no line"),
		link != null and link.text == "6 fell at the gates (T2) · 1 wounded, back in 3 turns")
	h._assert_band_panel("loss: ...and says nothing of replacements while short",
		link != null and not link.text.contains("took their place"))
	var count := _count_label()
	h._assert_band_panel("shortfall: the count reads '10 set · 8 can answer' in amber (got %s)"
			% (count.text if count != null else "no label"),
		count != null and count.text == "10 set · 8 can answer"
			and count.get_theme_color("font_color") == HudStyle.WARN)
	var parties: int = hud._band_labor.band_party_workers(short)
	h._assert_band_panel("shortfall: the tooltip names wounded and unfit, and only the causes that are not 0 (got %s)"
			% (count.tooltip_text if count != null else ""),
		count != null and count.tooltip_text.contains("1 wounded") and count.tooltip_text.contains("1 unfit to fight")
			and count.tooltip_text.contains("away on parties") == (parties > 0)
			and not count.tooltip_text.contains(" 0 "))
	# The fixture band has warriors on its Warrior row: the cause is that row's own reader, not spare_workers.
	var reader_warriors := int(hud._band_labor.effective_role_workers(short, HudConst.LABOR_KIND_WARRIOR)["workers"])
	h._assert_band_panel("shortfall: the warriors cause matches the Warrior row reader (%d > 0) (got %s)"
			% [reader_warriors, count.tooltip_text if count != null else ""],
		reader_warriors > 0 and count != null
			and count.tooltip_text.contains("%d serving as warriors" % reader_warriors))
	var people := _people_line()
	h._assert_band_panel("people: an amber '−7 workers: fell at Rushford (T2)' line under PEOPLE (got %s)"
			% (people.text if people != null else "no line"),
		people != null and people.text == "−7 workers: fell at Rushford (T2)"
			and people.get_theme_color("font_color") == HudStyle.WARN)
	await h._save("band_panel_militia_loss_short")

	# ---- 3. The orb: the battle reason is asked first, and its Jump opens the battle panel -----------------------
	h._assert_band_panel("orb: the detail reads '7 of <band>'s people fell (T2)', ahead of the band's low morale (got %s)"
			% _orb_detail(orb_band),
		_orb_detail(orb_band) == "7 of %s's people fell (T2)" % HudFormat.band_name(orb_band))
	var alerts: Array = []
	var focus := func(x: int, y: int) -> void: alerts.append(Vector2i(x, y))
	hud.alert_focus_requested.connect(focus)
	h._assert_band_panel("reopen: the panel is put away first", not battles.panel_for(id).is_open())
	hud._attention.on_turn_orb_focus(int(orb_band["current_x"]), int(orb_band["current_y"]))
	await h._settle()
	h._assert_band_panel("orb Jump: opens the battle panel (reopen with the id), no plain recentre",
		battles.panel_for(id).is_open() and alerts.is_empty())
	battles.close_battle_panel(id)
	await h._settle()
	link = _link()
	if link != null:
		link.pressed.emit()
	await h._settle()
	h._assert_band_panel("card link: opens the same battle panel (reopen with the id)",
		link != null and battles.panel_for(id).is_open())
	battles.close_battle_panel(id)
	hud.alert_focus_requested.disconnect(focus)

	# ---- 4. The turn changes: the line, the PEOPLE row and the orb reason go; the tooltip keeps the fight ----------
	hud.update_overlay(BATTLE_TURN + 1, {})
	hud.update_battles([])
	h._push_bands([short])
	await h._settle()
	h._assert_band_panel("next turn: the battle is no longer held", not battles.holds(id))
	h._assert_band_panel("next turn: the loss line and the PEOPLE line are gone",
		_link() == null and _people_line() == null)
	var card := _card()
	h._assert_band_panel("next turn: the card's tooltip carries 'Last fight: 6 fell at the gates (T2) · 1 wounded' (got %s)"
			% (card.tooltip_text if card != null else ""),
		card != null and card.tooltip_text.contains("Last fight: 6 fell at the gates (T2) · 1 wounded"))
	var later := _orb_detail(orb_band)
	h._assert_band_panel("next turn: the orb falls back to the band's low morale (got %s)" % later,
		later == HudAttentionVocab.DECLINE_REASON_LOW_MORALE or later == "")
	await h._save("band_panel_militia_loss_folded")

	# ---- the world as the next state expects it ----------------------------------------------------------------
	battles.reset_world_state()
	hud.update_overlay(BATTLE_TURN, {})
	h._push_bands([h._arrivals_starving_band_fixture()])
	await h._settle()

const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")
