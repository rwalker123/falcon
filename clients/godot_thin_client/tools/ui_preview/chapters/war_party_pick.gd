extends RefCounted

## The war party's pick and its form, and the `assembling` status word (#976, #969).
##
## One chapter of the `ui_preview` state walk, appended LAST in `CHAPTERS` so no earlier frame moves.
## **THE COMMAND LINES ARE ASSERTED BY EQUALITY** through the real `Main.format_unit_order`.
##
## What it holds: the War party form capped at what can go (and its none-can-go state), the pick banner
## drawn BELOW the event strip, the refusal hint at the cursor (never a feed event), a pick that takes a
## sighted army (the `unit=` form) and refuses a last-seen ghost, and an assembling own unit and army.

const EXPECTED_CHECKPOINTS := 31

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const EVENT_DOCK_SCENE := preload("res://src/ui/EventDockPanel.tscn")
## `Main.EVENT_DOCK_OVERLAY`, restated so the harness and the client cannot publish different keys.
const EVENT_DOCK_OVERLAY := &"event_dock"

const MILITIA := 10
const CAN_GO := 6
const BAND_ID := 7
const ENEMY_UNIT := 900
const GHOST_UNIT := 905
const ENEMY_TILE := Vector2i(14, 9)
const GHOST_TILE := Vector2i(3, 3)
const CAMP_TILE := Vector2i(20, 5)
const CAMP_BAND_ID := 32
const CAMP_NAME := "Rushford"
## A known band standing apart from every army, the band-form target.
const BAND_TILE := Vector2i(8, 12)
const BAND_TARGET_ID := 31
const BAND_NAME := "Cinderford"
const EMPTY_TILE := Vector2i(2, 2)
const ASSEMBLING_UNIT := 4
const TURN := 41
const BAR_ROWS := 2
const ROOM_EPSILON := 1.0
const HINT_POINTER := Vector2(700.0, 300.0)

var h
var _sent: Array = []
var _system_notes: Array = []

func _band(can_go: int) -> Dictionary:
	return {"band_id": BAND_ID, "faction": 0, "name": "Ashfell", "militia": MILITIA, "war_party_max": can_go,
		"entity": 701, "pos": [6, 6]}

func _sighted() -> Array:
	return [
		{"unit": ENEMY_UNIT, "faction": 2, "unit_name": "Riverfolk Spears", "people_name": "Riverfolk",
			"x": ENEMY_TILE.x, "y": ENEMY_TILE.y, "size_low": 12, "size_high": 12, "first_seen_turn": TURN - 2, "level": 1,
			"level_word": "Platoon", "status": "marching", "prev_x": ENEMY_TILE.x - 1, "prev_y": ENEMY_TILE.y,
			"in_sight": true, "last_seen_turn": TURN},
		{"unit": GHOST_UNIT, "faction": 2, "unit_name": "Mist Walkers", "people_name": "Riverfolk",
			"x": GHOST_TILE.x, "y": GHOST_TILE.y, "size_low": 5, "size_high": 5, "first_seen_turn": TURN - 9, "level": 0,
			"level_word": "Squad", "status": "arrived", "prev_x": GHOST_TILE.x, "prev_y": GHOST_TILE.y,
			"in_sight": false, "last_seen_turn": TURN - 5},
		{"unit": 910, "faction": 2, "unit_name": "Rushford Raisers", "people_name": "Riverfolk",
			"x": CAMP_TILE.x, "y": CAMP_TILE.y, "size_low": 8, "size_high": 8, "first_seen_turn": TURN, "level": 0,
			"level_word": "Squad", "status": "assembling", "prev_x": CAMP_TILE.x, "prev_y": CAMP_TILE.y,
			"in_sight": true, "last_seen_turn": TURN},
		{"unit": 911, "faction": 2, "unit_name": "Marsh Raisers", "people_name": "Marshfolk",
			"x": 24, "y": 11, "size_low": 6, "size_high": 6, "first_seen_turn": TURN, "level": 0, "level_word": "Squad",
			"status": "assembling", "prev_x": 24, "prev_y": 11, "in_sight": true, "last_seen_turn": TURN},
	]

func _foreign_bands() -> Array:
	return [{"entity": 3100, "band_id": CAMP_BAND_ID, "name": CAMP_NAME, "pos": [CAMP_TILE.x, CAMP_TILE.y]},
		{"entity": 3101, "band_id": BAND_TARGET_ID, "name": BAND_NAME, "pos": [BAND_TILE.x, BAND_TILE.y]}]

func _tile(tile: Vector2i) -> Dictionary:
	return {"x": tile.x, "y": tile.y, "terrain": "Prairie", "terrain_tags": [], "biome_label": "Prairie"}

func run(harness) -> void:
	h = harness
	h._hud.unit_order_requested.connect(func(payload: Dictionary) -> void: _sent.append(payload))
	h._hud.system_note_requested.connect(func(label: String, detail: String) -> void:
		_system_notes.append([label, detail]))
	_assert_command_lines()
	await _form()
	await _pick_and_banner()
	await _assembling()

func _assert_command_lines() -> void:
	var line := func(p: Dictionary) -> String: return String(MAIN_SCRIPT.format_unit_order(p).get("line", ""))
	h._assert_hud("war party cmd: a band target keeps the positional spelling",
		line.call({"verb": "war_party", "faction": 0, "band_id": BAND_ID, "warriors": 3, "target_band": 31})
		== "war_party 0 7 3 31")
	h._assert_hud("war party cmd: an army target is spelled unit=<id> and no order carries food",
		line.call({"verb": "war_party", "faction": 0, "band_id": BAND_ID, "warriors": 3,
			"target_unit": ENEMY_UNIT}) == "war_party 0 7 3 unit=900")
	h._assert_hud("war party cmd: both targets, or neither, decline",
		line.call({"verb": "war_party", "faction": 0, "band_id": BAND_ID, "warriors": 3,
			"target_unit": ENEMY_UNIT, "target_band": 31}) == ""
		and line.call({"verb": "war_party", "faction": 0, "band_id": BAND_ID, "warriors": 3}) == "")

# ---- the form -------------------------------------------------------------------------------------------------

func _form_popup() -> PopupPanel:
	return h._hud.find_child(MilitiaCard.WAR_PARTY_POPOVER_NAME, true, false) as PopupPanel

func _form() -> void:
	MilitiaCard.open_war_party(h._hud, _band(CAN_GO), func(_people: int) -> void: pass)
	await h._settle()
	var popup := _form_popup()
	var spin := popup.find_child(HudBattleVocab.WAR_PARTY_NODE_COUNT, true, false) as SpinBox if popup != null else null
	var can_go := popup.find_child(HudBattleVocab.WAR_PARTY_NODE_CAN_GO, true, false) as Label if popup != null else null
	h._assert_hud("form: militia 10 with 6 able to go caps the count at 6 and opens on 6",
		spin != null and int(spin.max_value) == CAN_GO and int(spin.value) == CAN_GO)
	h._assert_hud("form: it says '6 can go' beside the number",
		can_go != null and can_go.text == HudArmyVocab.WAR_PARTY_CAN_GO_FORMAT % CAN_GO)
	var send := popup.find_child(HudBattleVocab.WAR_PARTY_NODE_SEND, true, false) as Button if popup != null else null
	h._assert_hud("form: Start is live, and the form has no food box",
		send != null and not send.disabled and popup.find_child("WarPartyFood", true, false) == null)
	await h._save("war_party_form")
	popup.hide()
	await h._settle()
	MilitiaCard.open_war_party(h._hud, _band(0), func(_people: int) -> void: pass)
	await h._settle()
	popup = _form_popup()
	send = popup.find_child(HudBattleVocab.WAR_PARTY_NODE_SEND, true, false) as Button if popup != null else null
	can_go = popup.find_child(HudBattleVocab.WAR_PARTY_NODE_CAN_GO, true, false) as Label if popup != null else null
	h._assert_hud("form: nobody able to go disables Start", send != null and send.disabled)
	h._assert_hud("form: ...and says why in plain words",
		can_go != null and can_go.text == HudArmyVocab.WAR_PARTY_NONE_CAN_GO)
	await h._save("war_party_form_none")
	popup.hide()
	await h._settle()

# ---- the pick -------------------------------------------------------------------------------------------------

func _pick_commit(people: int) -> Callable:
	var bandpanel = h._hud._bandpanel
	return func() -> void: bandpanel._arm_war_party_pick(_band(CAN_GO), people)

func _pick_and_banner() -> void:
	h._hud.update_army(ArmyFx.marching())
	h._hud.update_sighted_armies(_sighted())
	h._hud._band_labor.set_foreign_bands(_foreign_bands())
	var bar: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(bar)
	await h.get_tree().process_frame
	bar.occupancy_changed.connect(
		func(edge: int, extent: float) -> void: h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, edge, extent))
	bar.set_dock(SIDE_TOP)
	bar.set_recent_count(BAR_ROWS)
	bar.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	for channel in HudEventVocab.CHANNEL_ORDER:
		bar.set_channel_enabled(String(channel), true)
	bar.set_perpendicular_insets(h._hud.left_column_width(), h._hud.right_column_width())
	bar.ingest_events([
		{"tick": TURN, "kind": "tame", "faction": 0, "label": "The aurochs herd has grown tame",
			"detail": "", "seq": 9701},
		{"tick": TURN, "kind": "came_of_age", "faction": 0, "label": "A child came of age in Band 1",
			"detail": "count=1", "seq": 9702},
	])
	h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, bar.get_dock(), bar.occupied_extent())
	await h._settle()
	await h._settle()
	var targeting: TargetingController = h._hud._targeting
	h._hud._bandpanel._arm_war_party_pick(_band(CAN_GO), CAN_GO)
	await h._settle()
	await h._settle()
	var banner := h._hud.find_child("TargetingBanner", true, false) as Control
	var strip_bottom: float = bar.occupied_extent()
	h._assert_hud("pick: the banner is up and says 'click a band or an army' (%s)" % targeting.banner_text(),
		targeting.banner_text().contains("click a band or an army"))
	h._assert_hud("pick: the banner sits BELOW the event strip (top %.0f, strip bottom %.0f)"
		% [banner.get_global_rect().position.y, strip_bottom],
		strip_bottom > 0.0 and banner.get_global_rect().position.y >= strip_bottom - ROOM_EPSILON)
	await h._save("war_party_banner_below_strip")
	# Hovering a sighted army, and a band, states what a click would send the party at.
	targeting.note_hover(_tile(ENEMY_TILE))
	h._assert_hud("pick: hovering a sighted army names it in the banner (%s)" % targeting.banner_text(),
		targeting.banner_text().contains("Riverfolk Spears"))
	targeting.note_hover(_tile(BAND_TILE))
	h._assert_hud("pick: hovering a known band names it in the banner (%s)" % targeting.banner_text(),
		targeting.banner_text().contains(BAND_NAME))
	# A click on nothing: a hint at the cursor, the pick stays armed, and NOTHING reaches the feed.
	_sent.clear()
	_system_notes.clear()
	targeting.note_hover(_tile(EMPTY_TILE))
	# The pointer stands over open map, where the hint is drawn beside it.
	h.get_viewport().warp_mouse(HINT_POINTER)
	h._hud.notify_targeting_click(_tile(EMPTY_TILE))
	await h._settle()
	h._assert_hud("pick: a click on nothing shows the refusal as a hint at the cursor",
		targeting.pick_hint_text() == HudArmyVocab.PICK_REFUSAL_RAID)
	h._assert_hud("pick: ...the pick stays armed, nothing is sent, and nothing is filed to the feed",
		h._hud.is_targeting_active() and _sent.is_empty() and _system_notes.is_empty())
	await h._save("war_party_pick_refusal_hint")
	targeting.note_hover(_tile(ENEMY_TILE))
	h._assert_hud("pick: the hint goes when the cursor moves to another hex", targeting.pick_hint_text() == "")
	# A last-seen ghost is not a target.
	targeting.note_hover(_tile(GHOST_TILE))
	h._hud.notify_targeting_click(_tile(GHOST_TILE))
	h._assert_hud("pick: a last-seen army is refused like an empty hex",
		targeting.pick_hint_text() == HudArmyVocab.PICK_REFUSAL_RAID and _sent.is_empty())
	# A sighted army: the unit= form.
	h._hud.notify_targeting_click(_tile(ENEMY_TILE))
	await h._settle()
	var line := String(MAIN_SCRIPT.format_unit_order(_sent[0]).get("line", "")) if _sent.size() == 1 else ""
	h._assert_hud("pick: a click on a sighted army sends the unit= form (got '%s')" % line,
		line == "war_party 0 7 %d unit=%d" % [CAN_GO, ENEMY_UNIT])
	h._assert_hud("pick: the pick ends with the order, and the hint with it",
		not h._hud.is_targeting_active() and targeting.pick_hint_text() == "")
	# A band: the positional form.
	_sent.clear()
	h._hud._bandpanel._arm_war_party_pick(_band(CAN_GO), 3)
	h._hud.notify_targeting_click(_tile(BAND_TILE))
	line = String(MAIN_SCRIPT.format_unit_order(_sent[0]).get("line", "")) if _sent.size() == 1 else ""
	h._assert_hud("pick: a click on a known band sends the band form (got '%s')" % line,
		line == "war_party 0 7 3 %d" % BAND_TARGET_ID)
	# The refusal hint is the one path for every pick on this controller: the quarry pick shares it.
	h._hud._bandpanel._arm_war_party_pick(_band(CAN_GO), 3)
	h._hud.cancel_active_targeting()
	h._assert_hud("pick: cancelling takes the banner and any hint down",
		not h._hud.is_targeting_active() and targeting.pick_hint_text() == "")
	h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, bar.get_dock(), 0.0)
	bar.queue_free()
	h._hud._band_labor.set_foreign_bands([])
	await h._settle()

# ---- assembling -----------------------------------------------------------------------------------------------

func _assembling() -> void:
	var units := ArmyFx.marching()
	for i in units.size():
		if int(units[i]["id"]) == ASSEMBLING_UNIT:
			units[i] = ArmyFx.away(units[i], HudArmyVocab.STATUS_ASSEMBLING, 0, "", 0)
	h._hud.update_army(units)
	var oob = h._hud.order_of_battle()
	oob.open_view(ASSEMBLING_UNIT)
	oob.select_tab(HudArmyVocab.TAB_ORDERS)
	await h._settle()
	var view: Control = oob.view_node()
	var status := view.find_child("StatusLine", true, false) as Label if view != null else null
	h._assert_hud("assembling: with no target on the wire an own unit reads 'Assembling in camp' (got '%s')"
		% (status.text if status != null else "-"), status != null and status.text == HudArmyVocab.STATUS_ASSEMBLING_TEXT)
	var facts := view.find_child("OrderFacts", true, false) as Label if view != null else null
	h._assert_hud("assembling: under it stands when it sets out (got '%s')" % (facts.text if facts != null else "-"),
		facts != null and facts.text.begins_with(HudArmyVocab.ORDER_SETS_OUT_NEXT))
	h._assert_hud("assembling: its chart tag says Assembling",
		HudArmyVocab.status_tag(units[3]) == HudArmyVocab.STATUS_TAG_ASSEMBLING)
	h._assert_hud("assembling: an assembling unit is away (drawn), is not a Recall, and can still be sent at an army",
		HudArmyVocab.is_away(units[3]) and not HudArmyVocab.can_recall(units[3]) and ArmyTree.can_attack(units, units[3]))
	await h._save("assembling_own_unit")
	oob.close()
	# A sighted army that is assembling: the card names the camp (the band known there, else the hex).
	h._hud._band_labor.set_foreign_bands(_foreign_bands())
	h._hud.update_sighted_armies(_sighted())
	h._hud.show_tile_selection(_tile(CAMP_TILE))
	await h._settle()
	var card := _card_text()
	h._assert_hud("assembling: the army card says 'Raising an army' at the camp (got '%s')" % card,
		card.contains("Riverfolk") and card.contains(HudArmyVocab.ENEMY_STATUS_RAISING)
		and card.contains("at %s" % CAMP_NAME) and not card.contains("heading"))
	await h._save("assembling_sighted_army")
	h._hud.show_tile_selection(_tile(Vector2i(24, 11)))
	await h._settle()
	card = _card_text()
	h._assert_hud("assembling: with no known band the card names the hex (got '%s')" % card,
		card.contains("Marshfolk") and card.contains(HudArmyVocab.ENEMY_STATUS_RAISING) and card.contains("at (24, 11)"))
	h._hud._band_labor.set_foreign_bands([])
	await h._settle()

func _card_text() -> String:
	var card: Node = h._hud.find_child("EnemyArmyCard", true, false)
	if card == null or not (card as Control).is_visible_in_tree():
		return ""
	var parts: Array[String] = []
	for node in card.find_children("*", "Label", true, false):
		parts.append((node as Label).text)
	return " | ".join(parts)
