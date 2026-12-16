extends RefCounted

## **WHAT A CAMP FIGHT COST** (issues #975, #974) - `band_panel_preview`'s states for the Militia card (the bare-number stepper
## and its typeable field, the answer bar, the fight chip, the title's info tooltip), the PEOPLE block's loss line and the turn
## orb's battle reason, in a file of their own so the fixtures do not grow the harness. Driven from the harness's run order
## (`h`), rendering into the same long-lived panel, APPENDED LAST so no earlier frame moves.
##
## The fixture is the Rushford fight of turn 2: the militia setting is 70, 66 can answer, 6 militia fell and 1 was wounded
## (back 3 turns on), and the camp's whole loss is 7. Claims: the number is the setting ALONE and typing commits the same
## `warrior_settings_requested` the buttons send, the bar and its tooltips, the chip and where it goes after the turn changes
## (and the ⓘ taking the figures over), the PEOPLE line, the orb's reason and its Jump, and that the chip and the orb's Jump
## both open the battle panel (`BattleController.reopen`).

const BAND_NAME := "Rushford"
const BAND_ENTITY := 904
const BAND_SIZE_BEFORE := 30
const MILITIA_SET := 70
const CAN_ANSWER_SHORT := 66
const TYPED_SETTING := 30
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

func _chip() -> Button:
	var card := _card()
	return card.find_child(HudBattleVocab.FIGHT_CHIP_NODE, true, false) as Button if card != null else null

func _count_field() -> LineEdit:
	var card := _card()
	return card.find_child(HudBattleVocab.MILITIA_COUNT_NODE, true, false) as LineEdit if card != null else null

func _info_tip() -> String:
	var card := _card()
	var badge := card.find_child(HudBattleVocab.MILITIA_INFO_NODE, true, false) as Control if card != null else null
	return badge.tooltip_text if badge != null else "(no info badge)"

func _chip_texts(chip: Button) -> Array:
	var texts: Array = []
	for label in chip.find_children("*", "Label", true, false):
		texts.append((label as Label).text)
	return texts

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

	# ---- 1. A fight the militia can still answer for: the number is the setting alone, the bar says all can answer ----
	var healed := _band(BAND_SIZE_BEFORE - CAMP_KILLED, true, id, MILITIA_SET)
	var orb_band := healed.duplicate(true)
	hud.update_battles([battle])
	h._push_bands([healed])
	battles.close_battle_panel(id)
	await h._settle()
	var field := _count_field()
	h._assert_band_panel("card: the stepper's number is the bare setting (got %s)" % (field.text if field != null else "none"),
		field != null and field.text == str(MILITIA_SET))
	var bar := _card().find_child(HudBattleVocab.MILITIA_ANSWER_BAR_NODE, true, false) as Control
	h._assert_band_panel("card: the bar's tooltip says all of them can answer (got %s)" % (bar.tooltip_text if bar != null else "none"),
		bar != null and bar.tooltip_text == HudBattleVocab.MILITIA_ALL_ANSWER_FORMAT % MILITIA_SET)
	h._assert_band_panel("card: no 'N ready' while the whole setting can answer",
		_card().find_child(HudBattleVocab.MILITIA_READY_NODE, true, false) == null)
	var chip := _chip()
	var chip_texts: Array = _chip_texts(chip) if chip != null else []
	h._assert_band_panel("chip: the fight at the gates reads T2, 6 dead, 1 wounded and an arrow (got %s)" % [chip_texts],
		chip != null and chip_texts == ["T2", "6 dead", "1 wounded", "›"])
	h._assert_band_panel("chip: its tooltip is the whole sentence (got %s)" % (chip.tooltip_text if chip != null else ""),
		chip != null and chip.tooltip_text == "Fight at the gates, turn 2: 6 dead, 1 wounded (back in 3 turns). Open the battle.")
	h._assert_band_panel("chip: while the chip shows, the info tooltip is only the description",
		_info_tip() == HudBattleVocab.MILITIA_CARD_HINT)
	h._assert_band_panel("chip: 'workers took their place' is gone from the card",
		not _chip_texts(chip).any(func(t: String) -> bool: return t.contains("took their place")))

	# The Militia card's controls are the Scouting card's size: the number reads at the Scouting value's font, the stepper rows are
	# one height, and `War party...` is the kit picker's height and text size.
	var scout_value: Control = null
	var kit_picker: Control = null
	for node in h._panel.find_children("*", "", true, false):
		if scout_value == null and node.has_meta(HudWorkVocab.SCOUT_RANGE_VALUE_META):
			scout_value = node
		if kit_picker == null and node.has_meta(KitRoster.KIT_PICKER_META):
			kit_picker = node
	var party := _card().find_child("WarPartyButton", true, false) as Button
	if scout_value != null:
		var scout_row := scout_value.get_parent() as Control
		var militia_row := _card().find_child("MilitiaStepper", true, false) as Control
		h._assert_band_panel("size: the Militia stepper row is as tall as the Scouting one (%.0f vs %.0f)"
				% [militia_row.size.y, scout_row.size.y], is_equal_approx(militia_row.size.y, scout_row.size.y))
		h._assert_band_panel("size: the number's text is the Scouting value's size (%d vs %d)"
				% [field.get_theme_font_size("font_size"), scout_value.get_theme_font_size("font_size")],
			field.get_theme_font_size("font_size") == scout_value.get_theme_font_size("font_size"))
	else:
		h._fail("band_panel_militia_loss - no Scouting card to size the Militia card against")
	if kit_picker != null and party != null:
		h._assert_band_panel("size: War party... is the kit picker's height and text size (%.0f/%d vs %.0f/%d)"
				% [party.size.y, party.get_theme_font_size("font_size"), kit_picker.size.y, kit_picker.get_theme_font_size("font_size")],
			is_equal_approx(party.size.y, kit_picker.size.y)
			and party.get_theme_font_size("font_size") == kit_picker.get_theme_font_size("font_size"))
	else:
		h._fail("band_panel_militia_loss - no kit picker or War party button to compare")

	# ---- 2. Typing a number commits on Enter, clamped to the cap, through the same signal the buttons use --------------
	var sent: Array = []
	var capture := func(payload: Dictionary) -> void: sent.append(payload)
	hud.warrior_settings_requested.connect(capture)
	field.text = str(TYPED_SETTING)
	field.text_submitted.emit(field.text)
	h._assert_band_panel("typed: Enter sends militia=%d (%s)" % [TYPED_SETTING, sent],
		sent.size() == 1 and String(h.MAIN_SCRIPT.format_warrior_settings(sent[0]).get("line", "")).ends_with("militia=%d" % TYPED_SETTING))
	field.text = str(TYPED_SETTING + 1000)
	field.text_submitted.emit(field.text)
	h._assert_band_panel("typed: a number over the cap is clamped to it (%s, field %s)" % [sent, field.text],
		sent.size() == 2 and int(sent[1]["militia"]) == WORKING_AGE and field.text == str(WORKING_AGE) and int(field.text) < TYPED_SETTING + 1000)
	field.text = "x%s" % str(TYPED_SETTING)
	field.text_changed.emit(field.text)
	h._assert_band_panel("typed: letters are dropped as they are typed (got %s)" % field.text, field.text == str(TYPED_SETTING))
	hud.warrior_settings_requested.disconnect(capture)

	# ---- 3. Short: the bar's amber share, 'N ready' and the shortfall sentence; the chip is unchanged -----------------
	var short := _band(BAND_SIZE_BEFORE - CAMP_KILLED, true, id, CAN_ANSWER_SHORT)
	h._push_bands([short])
	await h._settle()
	field = _count_field()
	h._assert_band_panel("card: short or not, the number is still the setting alone (got %s)" % (field.text if field != null else "none"),
		field != null and field.text == str(MILITIA_SET))
	var ready := _card().find_child(HudBattleVocab.MILITIA_READY_NODE, true, false) as Label
	h._assert_band_panel("shortfall: '%d ready' in amber (got %s)" % [CAN_ANSWER_SHORT, ready.text if ready != null else "no label"],
		ready != null and ready.text == HudBattleVocab.MILITIA_READY_FORMAT % CAN_ANSWER_SHORT
			and ready.get_theme_color("font_color") == HudStyle.WARN)
	bar = _card().find_child(HudBattleVocab.MILITIA_ANSWER_BAR_NODE, true, false) as Control
	var parties: int = hud._band_labor.band_party_workers(short)
	h._assert_band_panel("shortfall: the bar's tooltip names wounded and unfit, and only the causes that are not 0 (got %s)"
			% (bar.tooltip_text if bar != null else ""),
		bar != null and bar.tooltip_text.contains("1 wounded") and bar.tooltip_text.contains("1 unfit to fight")
			and bar.tooltip_text.contains("away on parties") == (parties > 0) and not bar.tooltip_text.contains(" 0 "))
	var reader_warriors := int(hud._band_labor.effective_role_workers(short, HudConst.LABOR_KIND_WARRIOR)["workers"])
	h._assert_band_panel("shortfall: the warriors cause matches the Warrior row reader (%d > 0) (got %s)"
			% [reader_warriors, bar.tooltip_text if bar != null else ""],
		reader_warriors > 0 and bar != null and bar.tooltip_text.contains("%d serving as warriors" % reader_warriors))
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
	# The orb hands back the ROW it was pressed on (kind + panel subject), so only the decline row names the battle.
	var shrunk := orb_band.duplicate(true)
	shrunk["size"] = SHRUNK_SIZE
	var rows: Array = hud._attention.build_band_attention([shrunk], [])
	var decline := {}
	var idle := {}
	for row_variant in rows:
		var row: Dictionary = row_variant
		if String(row.get("kind", "")) == HudAttentionVocab.ATTENTION_KIND_LOSING_POPULATION:
			decline = row
		elif String(row.get("kind", "")) == HudAttentionVocab.ATTENTION_KIND_IDLE_WORKERS:
			idle = row
	h._assert_band_panel("orb rows: the decline row carries the battle as its panel subject (%s)" % [decline.get(HudAttentionVocab.ATTENTION_PANEL_SUBJECT, "none")],
		not decline.is_empty() and int(decline.get(HudAttentionVocab.ATTENTION_PANEL_SUBJECT, 0)) == id)
	h._assert_band_panel("orb rows: the same band has an idle_workers row on the same tile that names no battle",
		not idle.is_empty() and int(idle["x"]) == int(decline["x"]) and int(idle["y"]) == int(decline["y"])
		and not idle.has(HudAttentionVocab.ATTENTION_PANEL_SUBJECT))
	if not idle.is_empty() and not decline.is_empty():
		hud._attention.on_turn_orb_focus(int(idle["x"]), int(idle["y"]), String(idle["kind"]), 0)
		await h._settle()
		h._assert_band_panel("orb Jump: the idle_workers row on the band's tile does NOT open the battle panel",
			not battles.panel_for(id).is_open() and alerts.size() == 1)
		alerts.clear()
		hud._attention.on_turn_orb_focus(int(decline["x"]), int(decline["y"]), String(decline["kind"]),
			int(decline[HudAttentionVocab.ATTENTION_PANEL_SUBJECT]))
	await h._settle()
	h._assert_band_panel("orb Jump: the decline row opens the battle panel (reopen with the id), no plain recentre",
		battles.panel_for(id).is_open() and alerts.is_empty())
	battles.close_battle_panel(id)
	await h._settle()
	chip = _chip()
	if chip != null:
		chip.pressed.emit()
	await h._settle()
	h._assert_band_panel("chip: opens the same battle panel (reopen with the id)",
		chip != null and battles.panel_for(id).is_open())
	battles.close_battle_panel(id)
	hud.alert_focus_requested.disconnect(focus)

	# ---- 4. The turn changes: the line, the PEOPLE row and the orb reason go; the tooltip keeps the fight ----------
	hud.update_overlay(BATTLE_TURN + 1, {})
	hud.update_battles([])
	h._push_bands([short])
	await h._settle()
	h._assert_band_panel("next turn: the battle is no longer held", not battles.holds(id))
	h._assert_band_panel("next turn: the chip and the PEOPLE line are gone", _chip() == null and _people_line() == null)
	h._assert_band_panel("next turn: the info tooltip adds 'Last fight (T2): 6 dead, 1 wounded.' (got %s)" % _info_tip(),
		_info_tip() == HudBattleVocab.MILITIA_CARD_HINT + " Last fight (T2): 6 dead, 1 wounded.")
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
