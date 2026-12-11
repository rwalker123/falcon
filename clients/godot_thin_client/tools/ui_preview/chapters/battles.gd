extends RefCounted

## The battle panel and the TOE panel: the two free-floating cards of the battles cluster.
##
## One chapter of the `ui_preview` state walk, appended LAST in `CHAPTERS` so no earlier frame moves.
## The Warrior card (their opener) lives on the Band panel, so its frames and the real-input checks
## are `band_panel_preview`'s; this chapter judges what the HUD itself hosts.

const EXPECTED_CHECKPOINTS := 58

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")

var h

## The numbers the fixtures state, named so each assertion reads as a claim rather than a literal.
const ARMY_BODIES_SHORT := 3.0
const MILITIA_BODIES := 4.0
## Fewer than `ARMY_BODIES_SHORT` on purpose: the Militia tab states the MILITIA's shortfall, so a tab that
## read the combined `armed_short` instead would say 3 and fail.
const MILITIA_BODIES_SHORT := 2.0

func run(harness) -> void:
	h = harness
	var band := BattleFx.with_toe(BandFx.band_fixture(), ARMY_BODIES_SHORT, MILITIA_BODIES_SHORT)
	h._hud.update_band_alerts([band])
	var camp := int(band["band_id"])
	await _toe(band, camp)
	await _battle(camp)
	await _settled(camp)
	h._hud.battles().close_toe()
	h._hud.battles().close_battle_panel()
	h._hud.update_battles([])
	await h._settle()

func _toe(band: Dictionary, camp: int) -> void:
	var battles = h._hud.battles()
	battles.open_toe({"band_id": camp})
	await h._settle()
	var panel: ToePanel = battles.toe_panel()
	h._assert_hud("toe: the panel opens from the card's link", battles.is_toe_open() and panel != null)
	h._assert_hud("toe: it opens on the Army tab", panel.current_tab() == HudBattleVocab.GROUP_ARMY)
	var grid := panel.find_child("ToeGrid", true, false) as GridContainer
	h._assert_hud("toe: a grid with the five headings", grid != null
		and grid.columns == HudBattleVocab.TOE_HEADERS.size())
	if grid != null:
		# Headings, then one row of five cells per fixture row (spears, then bare hands).
		var cells := grid.get_child_count()
		h._assert_hud("toe: two army rows under the headings (%d cells)" % cells,
			cells == HudBattleVocab.TOE_HEADERS.size() * 3)
		var bare := grid.get_child(HudBattleVocab.TOE_HEADERS.size() * 2) as Label
		h._assert_hud("toe: the bare-handed row says so, in amber",
			bare != null and bare.text == HudBattleVocab.TOE_BARE_HANDS
			and bare.get_theme_color("font_color") == HudStyle.WARN)
	_assert_clear_of_hud("toe", panel)
	await h._save("toe_army")
	panel.select_tab(HudBattleVocab.GROUP_MILITIA)
	await h._settle()
	h._assert_hud("toe: the Militia tab is selected", panel.current_tab() == HudBattleVocab.GROUP_MILITIA)
	var note_none := _label_with(panel, HudBattleVocab.TOE_MILITIA_NONE)
	h._assert_hud("toe: a militia that is not called says so", note_none != null)
	await h._save("toe_militia_none")
	var called := band.duplicate(true)
	called[HudBattleVocab.MILITIA_CALL_KEY] = HudBattleVocab.MILITIA_CALL_HALF
	h._hud.update_band_alerts([called])
	await h._settle()
	var short := _label_with(panel, HudBattleVocab.TOE_MILITIA_SHORT_FORMAT % roundi(MILITIA_BODIES_SHORT))
	h._assert_hud("toe: a called militia short of arms states the MILITIA's own count (militia_short)", short != null)
	h._assert_hud("toe: …and not the combined armed_short",
		_label_with(panel, HudBattleVocab.TOE_MILITIA_SHORT_FORMAT % roundi(ARMY_BODIES_SHORT)) == null)
	if short != null:
		h._assert_hud("toe: …in amber", short.get_theme_color("font_color") == HudStyle.WARN)
	await h._save("toe_militia_short")
	h._assert_hud("toe: a second press on the link closes it", _toggle_closes(battles, camp))
	h._hud.update_band_alerts([band])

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

func _toggle_closes(battles, camp: int) -> bool:
	battles.open_toe({"band_id": camp})
	return not battles.is_toe_open()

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
		army_skill != null and army_skill.text == HudBattleVocab.SKILL_LABELS[HudBattleVocab.SKILL_TRAINED])
	h._assert_hud("battle: the army's current front (Wear them down) is offered; the pack has none",
		surprised_panel.find_child("Front_army_wear_down", true, false) != null
		and surprised_panel.find_child("Fronts_pack", true, false) == null)
	await h._save("battle_surprised_tired")
	# Both cards up together share the one room: the TOE goes under the battle panel, covering nothing.
	battles.open_toe({"band_id": camp})
	await h._settle()
	await h._settle()
	var toe: ToePanel = battles.toe_panel()
	h._assert_hud("battles: the TOE and the battle panel are open together",
		battles.is_toe_open() and battles.is_battle_open())
	if toe != null:
		_assert_clear_of_hud("toe beside an open battle", toe)
		h._assert_hud("battles: the TOE does not cover the battle panel",
			not toe.get_global_rect().intersects(battles.battle_panel().get_global_rect()))
	await h._save("battle_with_toe")
	battles.close_toe()
	await h._settle()

func _settled(camp: int) -> void:
	var battles = h._hud.battles()
	h._hud.update_battles([BattleFx.battle(camp, HudBattleVocab.OUTCOME_CAMP_HELD,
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
