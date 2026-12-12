extends RefCounted

## The battle panel, and the cards of the battles cluster below the event bar.
##
## One chapter of the `ui_preview` state walk, appended LAST in `CHAPTERS` so no earlier frame moves.
## The Warrior card lives on the Band panel, so its frames and the real-input checks are
## `band_panel_preview`'s; this chapter judges what the HUD itself hosts.

const EXPECTED_CHECKPOINTS := 44

const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")

var h

## The numbers the fixtures state, named so each assertion reads as a claim rather than a literal.
const ARMY_BODIES_SHORT := 3.0
const MILITIA_BODIES_SHORT := 2.0

const EVENT_DOCK_SCENE := preload("res://src/ui/EventDockPanel.tscn")
## `Main.EVENT_DOCK_OVERLAY`, restated so the harness and the client cannot publish different keys.
const EVENT_DOCK_OVERLAY := &"event_dock"
const BAR_ROWS := 2
const ROOM_EPSILON := 0.5
## A strip reserved along the window's bottom, standing in for a short window: it leaves the order of
## battle less room below the battle panel than its content wants, so its body must scroll inside it.
const SHORT_ROOM_COVER := 320.0
const SHORT_PROBE := &"short_room_probe"

func run(harness) -> void:
	h = harness
	var band := BattleFx.with_toe(BandFx.band_fixture(), ARMY_BODIES_SHORT, MILITIA_BODIES_SHORT)
	h._hud.update_band_alerts([band])
	var camp := int(band["band_id"])
	await _battle(camp)
	await _under_event_bar()
	await _settled(camp)
	h._hud.battles().close_battle_panel()
	h._hud.update_battles([])
	await h._settle()

## **A FLOATING BATTLE CARD COVERS NO OTHER HUD SURFACE.** It floats in the gap between the two docks
## (`Hud.center_room`), so it must sit inside that gap horizontally and so clear both dock regions, and its
## ground must be opaque: a translucent card shows the surface behind it through its own text.
func _assert_clear_of_hud(what: String, card: Control) -> void:
	var rect := card.get_global_rect()
	var room: Rect2 = h._hud.center_room.get_global_rect()
	h._assert_hud("%s: the card sits in the gap between the docks (%s in %s)" % [what, rect, room],
		rect.position.x >= room.position.x - 0.5 and rect.end.x <= room.end.x + 0.5)
	h._assert_hud("%s: it clears the left dock" % what,
		not rect.intersects(h._hud.left_dock_region.get_global_rect()))
	h._assert_hud("%s: it clears the right dock" % what,
		not rect.intersects(h._hud.right_dock_region.get_global_rect()))
	var ground := (card.find_child("*Card", true, false) as PanelContainer)
	var box := ground.get_theme_stylebox("panel") as StyleBoxFlat if ground != null else null
	h._assert_hud("%s: its ground is opaque" % what, box != null and is_equal_approx(box.bg_color.a, 1.0))

func _battle(camp: int) -> void:
	var battles = h._hud.battles()
	h._hud.update_battles([BattleFx.battle(camp, HudBattleVocab.OUTCOME_ONGOING,
		HudBattleVocab.ORDER_HOLD, true, true)])
	await h._settle()
	var panel: BattlePanel = battles.battle_panel()
	h._assert_hud("battle: a new battle opens its panel", battles.is_battle_open() and panel != null)
	var header := panel.find_child("AttackerLine", true, false) as Label
	h._assert_hud("battle: the header names the attacker and its count",
		header != null and header.text.begins_with("Wolf: 9"))
	for kind in [HudBattleVocab.GROUP_ARMY, HudBattleVocab.GROUP_MILITIA, HudBattleVocab.GROUP_PACK]:
		h._assert_hud("battle: a row for %s" % kind, panel.find_child("Row_" + kind, true, false) != null)
	h._assert_hud("battle: the army's Hold is the current order (primary)",
		panel.find_child("Order_army_hold", true, false) != null)
	h._assert_hud("battle: the militia has no Retreat",
		panel.find_child("Order_militia_retreat", true, false) == null)
	h._assert_hud("battle: the pack has no orders", panel.find_child("Orders_pack", true, false) == null)
	h._assert_hud("battle: the broken militia wears the broken mark",
		panel.find_child("Mark_broken", true, false) != null)
	h._assert_hud("battle: the army's pursue switch is a button",
		panel.find_child("Pursue_army", true, false) is Button)
	h._assert_hud("battle: no outcome line while it is undecided",
		panel.find_child("OutcomeLine", true, false) == null)
	_assert_clear_of_hud("battle", panel)
	# The tick draws from the live `break_point` field: each bar's tick sits where its OWN group's loss
	# share leaves it standing, three groups at three different shares.
	for entry in [[HudBattleVocab.GROUP_ARMY, BattleFx.ARMY_BREAK_POINT],
			[HudBattleVocab.GROUP_MILITIA, BattleFx.MILITIA_BREAK_POINT],
			[HudBattleVocab.GROUP_PACK, BattleFx.PACK_BREAK_POINT]]:
		var bar = panel.find_child("Bar_" + String(entry[0]), true, false)
		h._assert_hud("battle: the %s bar's tick is drawn from its own break_point (%s)" % [entry[0], entry[1]],
			bar != null and is_equal_approx(float(bar.tick_share), 1.0 - float(entry[1])))
	await h._save("battle_mid")
	h._hud.update_battles([BattleFx.battle(camp, HudBattleVocab.OUTCOME_ONGOING,
		HudBattleVocab.ORDER_REGROUP, false, false)])
	await h._settle()
	h._assert_hud("battle: the army's Regroup is now the live order",
		battles.battle_panel().find_child("Order_army_regroup", true, false) != null)
	await h._save("battle_regroup_pursue_off")
	# A surprised camp with a tired army and both front orders (army Wear them down, militia Strike hard).
	h._hud.update_battles([BattleFx.battle(camp, HudBattleVocab.OUTCOME_ONGOING,
		HudBattleVocab.ORDER_HOLD, true, false, true, true, BattleFx.TIRED_ARMY,
		HudBattleVocab.FRONT_WEAR_DOWN, HudBattleVocab.FRONT_STRIKE_HARD)])
	await h._settle()
	var surprised_panel: BattlePanel = battles.battle_panel()
	var tag := surprised_panel.find_child("SurprisedTag", true, false) as Label
	h._assert_hud("battle: a surprised camp wears the amber Surprised tag",
		tag != null and tag.text == HudBattleVocab.BATTLE_TAG_SURPRISED
		and tag.get_theme_color("font_color") == HudStyle.WARN
		and tag.tooltip_text == HudBattleVocab.BATTLE_TAG_SURPRISED_TOOLTIP)
	h._assert_hud("battle: surprised attackers wear the Caught-them-unready tag",
		surprised_panel.find_child("CaughtUnreadyTag", true, false) != null)
	var tired := surprised_panel.find_child("Tired_army", true, false)
	h._assert_hud("battle: a tired army's bar is amber and its tooltip states the percent",
		tired != null and tired.ink == HudStyle.WARN and tired.tooltip_text
		== HudBattleVocab.BATTLE_TIRED_TOOLTIP_FORMAT % 75)
	var fresh := surprised_panel.find_child("Tired_militia", true, false)
	h._assert_hud("battle: a fresh militia's bar is not amber", fresh != null and fresh.ink != HudStyle.WARN)
	var army_skill := surprised_panel.find_child("SkillWord_army", true, false) as Label
	h._assert_hud("battle: the army's skill tier word is shown",
		army_skill != null and army_skill.text == HudCampStoryVocab.BATTLE_SKILL_FORMAT % HudBattleVocab.SKILL_LABELS[HudBattleVocab.SKILL_TRAINED])
	h._assert_hud("battle: the army's current front (Wear them down) is offered; the pack has none",
		surprised_panel.find_child("Front_army_wear_down", true, false) != null
		and surprised_panel.find_child("Fronts_pack", true, false) == null)
	await h._save("battle_surprised_tired")
## **THE CARDS OPEN BELOW THE EVENT BAR.** The bar overlays the map without taking layout space, so the
## cards' room (`center_room`, the gap between the docks) knows nothing of it; each card also intersects
## its room with `floating_room`, which does. Stood up as the crafting chapter does, a REAL top-docked
## bar with rows, and the battle panel and the order of battle opened together under it.
func _under_event_bar() -> void:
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
		{"tick": 1, "kind": "tame", "faction": 0, "label": "The aurochs herd has grown tame",
			"detail": "", "seq": 9801},
		{"tick": 1, "kind": "came_of_age", "faction": 0, "label": "A child came of age in Band 1",
			"detail": "count=1", "seq": 9802},
	])
	h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, bar.get_dock(), bar.occupied_extent())
	h._hud.update_army(ArmyFx.two_level())
	var oob = h._hud.order_of_battle()
	oob.open()
	await h._settle()
	await h._settle()
	var bar_bottom: float = bar.occupied_extent()
	h._assert_hud("event bar: the bar covers a strip along the top (%.0f)" % bar_bottom, bar_bottom > 0.0)
	var cards := {"order of battle": oob.panel(), "battle panel": h._hud.battles().battle_panel()}
	for what in cards:
		var card: Control = cards[what]
		h._assert_hud("event bar: the %s is open" % what, card != null and card.visible)
		if card != null:
			h._assert_hud("event bar: the %s opens BELOW the bar (top %.0f, bar bottom %.0f)"
				% [what, card.get_global_rect().position.y, bar_bottom],
				card.get_global_rect().position.y >= bar_bottom - ROOM_EPSILON)
	var battle_card: Control = cards["battle panel"]
	var chart_card: Control = cards["order of battle"]
	if battle_card != null and chart_card != null:
		h._assert_hud("event bar: the order of battle and the battle panel are both visible and do not overlap",
			battle_card.visible and chart_card.visible
			and not battle_card.get_global_rect().intersects(chart_card.get_global_rect()))
		h._assert_hud("event bar: the order of battle sits under the battle panel",
			chart_card.get_global_rect().position.y >= battle_card.get_global_rect().end.y - ROOM_EPSILON)
	await h._save("battles_below_event_bar")
	h._hud.set_reserved_inset(SHORT_PROBE, SIDE_BOTTOM, SHORT_ROOM_COVER)
	await h._settle()
	await h._settle()
	var room_bottom: float = h._hud.floating_room.get_global_rect().intersection(h._hud.center_room.get_global_rect()).end.y
	if chart_card != null:
		var chart_bottom: float = chart_card.get_global_rect().end.y
		h._assert_hud("short window: the order of battle's bottom stays inside the room (%.0f of %.0f)"
			% [chart_bottom, room_bottom], chart_bottom <= room_bottom + ROOM_EPSILON)
		h._assert_hud("short window: it still sits under the battle panel",
			chart_card.get_global_rect().position.y >= battle_card.get_global_rect().end.y - ROOM_EPSILON)
	await h._save("battles_short_window")
	h._hud.set_reserved_inset(SHORT_PROBE, SIDE_BOTTOM, 0.0)
	h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, bar.get_dock(), 0.0)
	bar.queue_free()
	oob.close()
	h._hud.update_army([])
	await h._settle()

func _settled(camp: int) -> void:
	var battles = h._hud.battles()
	h._hud.battles().update_battles([BattleFx.battle(camp, HudBattleVocab.OUTCOME_CAMP_HELD,
		HudBattleVocab.ORDER_HOLD, true, false)])
	await h._settle()
	h._hud.update_battles([])
	await h._settle()
	var panel: BattlePanel = battles.battle_panel()
	h._assert_hud("settled: the panel stays up after the server stops sending it", battles.is_battle_open())
	h._assert_hud("settled: the outcome is stated", panel.find_child("OutcomeLine", true, false) != null)
	h._assert_hud("settled: no orders are offered any more",
		panel.find_child("Orders_army", true, false) == null
		or not (panel.find_child("Order_army_hold", true, false) as Button).visible
		or (panel.find_child("Order_army_hold", true, false) as Button).disabled)
	await h._save("battle_settled")
	battles.close_battle_panel()
	await h._settle()
	h._assert_hud("settled: closing the panel closes it", not battles.is_battle_open())

func _label_with(root: Node, text: String) -> Label:
	if root is Label and (root as Label).text == text:
		return root as Label
	for child in root.get_children():
		var found := _label_with(child, text)
		if found != null:
			return found
	return null
