extends RefCounted

## THE STAGE (`docs/plan_panel_stage.md`): the one place an opened screen or a question the game asks is shown.
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS` lists it. **The order is
## load-bearing** -- states render into one long-lived `HudLayer`, so a chapter moved is a set of frames changed.
##
## The states: two surfaces and the strip; a question arriving while one is open (it waits: a badge and an orb row);
## Back; the answered row in the orb; the card reopened with the answer on record outlined; and Esc through
## `Main.escape_claimant`, the stage's step in the chain.

## The checkpoints this chapter owes the walk (see `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 73

const DocksLegend := preload("res://tools/ui_preview/chapters/docks_legend.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const EVENT_DOCK_SCENE := preload("res://src/ui/EventDockPanel.tscn")
const EVENT_DOCK_OVERLAY := &"stage_probe_event_dock"
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")

const FORK_BEAT := "sedentarization.soft_drift"
const FORK_CHOICE := "yes_trail"
const CRAFTING_BAND_ENTITY := 71

var h

func run(harness) -> void:
	h = harness
	var stage: StageController = h._hud.stage()
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	# The walk before this one may have left screens or a fork behind: the chapter starts from an empty stage.
	stage.reset()
	# A pick an earlier chapter left armed hides the stage; this walk starts with none.
	h._hud._targeting.cancel_active_targeting()
	h._hud.update_pending_forks([])
	await h._settle()
	await _two_surfaces(stage)
	await _question_waits(stage, orb)
	await _back(stage)
	await _answered_row(stage, orb)
	await _reopened_with_the_answer(stage, orb)
	await _escape(stage)
	await _orb_popover_over_card(stage)
	await _hidden_during_pick(stage)
	await _removal_keeps_showing(stage)
	stage.reset()
	h._hud.update_pending_forks([])
	await h._settle()

func _band() -> Dictionary:
	return {"name": "Pinewold", "entity": CRAFTING_BAND_ENTITY, "faction": 0, "size": 30,
		"current_x": 71, "current_y": 18, "working_age": 16, "idle_workers": 6, "turns_of_food": 22.0,
		"morale": 0.8, "labor_assignments": [], "band_id": CRAFTING_BAND_ENTITY}

## Two work screens: the Order of battle, then Knowledge opened over it. The strip names both, the second is lit, Back is Close.
func _two_surfaces(stage: StageController) -> void:
	h._hud.update_band_alerts([_band()])
	h._hud.order_of_battle().open_view()
	h._hud.open_knowledge_panel()
	await h._settle()
	h._assert_hud("stage: both screens are held, the later one showing (%s)" % [stage.history_ids()],
		stage.history_ids() == [HudStageVocab.ID_ARMY, HudStageVocab.ID_KNOWLEDGE]
		and stage.showing_id() == HudStageVocab.ID_KNOWLEDGE)
	h._assert_hud("stage: the strip is up", stage.strip() != null and stage.strip().visible)
	h._assert_hud("stage: only the showing screen is drawn",
		h._hud.knowledge_panel().panel().is_visible_in_tree() and not h._hud.order_of_battle().view_node().is_visible_in_tree())
	var narrow_chapter := preload("res://tools/ui_preview/chapters/stage_narrow.gd")
	narrow_chapter.assert_strip_and_clear(h, "two surfaces", h._hud.knowledge_panel().panel())
	await h._save("stage_two_surfaces")

## A question arrives while screens are open: it stays off the stage, raises the badge and an orb row.
func _question_waits(stage: StageController, orb: TurnOrbController) -> void:
	h._hud.update_pending_forks(DocksLegend.new()._pending_forks_fixture())
	await h._settle()
	h._assert_hud("stage: the question waits and does not take the stage",
		stage.is_waiting(HudStageVocab.ID_FORK) and stage.showing_id() == HudStageVocab.ID_KNOWLEDGE
		and not orb._fork_panel.is_visible_in_tree())
	var badge := stage.strip().find_child("StageBadge", true, false) as Button
	h._assert_hud("stage: the strip's badge counts it (%s)" % [badge.text if badge != null else "none"],
		badge != null and badge.text == HudStageVocab.WAITING_FORMAT % 1)
	h._assert_hud("stage: the waiting question still blocks End Turn", orb._turn_orb.has_blocking_entry())
	h._hud.turn_orb.open_popover()
	await h._settle()
	await h._save("stage_question_waits")
	h._hud.turn_orb._close_popover()
	await h._settle()

func _back(stage: StageController) -> void:
	var before: Array = stage.history_ids()
	stage.back()
	await h._settle()
	h._assert_hud("stage: Back shows the tab to the left (%s -> %s)" % [before, stage.showing_id()],
		stage.showing_id() == HudStageVocab.ID_ARMY and stage.history_ids() == before)
	h._assert_hud("stage: on the leftmost tab Back is Close", stage.back_label() == HudStageVocab.CLOSE_LABEL)
	await h._save("stage_back")
	stage.back()
	await h._settle()
	h._assert_hud("stage: Close puts the Order of battle screen away", not stage.is_open(HudStageVocab.ID_ARMY))
	h._assert_hud("stage: closing the left tab leaves the other showing", stage.showing_id() == HudStageVocab.ID_KNOWLEDGE)
	stage.back()
	await h._settle()
	h._assert_hud("stage: the waiting question takes the emptied stage",
		stage.showing_id() == HudStageVocab.ID_FORK and orb_fork_visible())

func orb_fork_visible() -> bool:
	return h._hud.turn_orb_controller()._fork_panel.is_visible_in_tree()

## Answering: the card leaves the stage, the orb shows a green answered row, and nothing blocks the turn.
func _answered_row(stage: StageController, orb: TurnOrbController) -> void:
	orb._on_fork_answer_selected({"beat_id": FORK_BEAT, "choice_id": FORK_CHOICE})
	await h._settle()
	h._assert_hud("stage: an answered question leaves the stage", not stage.is_open(HudStageVocab.ID_FORK))
	h._assert_hud("stage: an empty stage hides its strip", stage.is_empty() and not stage.strip().visible)
	h._assert_hud("stage: the orb holds one answered row, not counted, not blocking",
		h._hud.turn_orb._answered.size() == 1 and not orb._turn_orb.has_blocking_entry())
	# The server keeps the fork pending with its answer: the next frame says the same thing.
	var forks: Array = DocksLegend.new()._pending_forks_fixture()
	for fork in forks[0]["forks"]:
		fork["answered_choice"] = FORK_CHOICE
	h._hud.update_pending_forks(forks)
	await h._settle()
	h._assert_hud("stage: a fork carrying answered_choice is an answered row, never auto-opened",
		h._hud.turn_orb._answered.size() == 1 and not stage.is_open(HudStageVocab.ID_FORK)
		and not orb._turn_orb.has_blocking_entry())
	h._hud.turn_orb.open_popover()
	await h._settle()
	await h._save("stage_answered_row")
	h._hud.turn_orb._close_popover()
	await h._settle()

## Change: the same card on the stage, the answer on record outlined; picking another sends AnswerFork again.
func _reopened_with_the_answer(stage: StageController, orb: TurnOrbController) -> void:
	var sent: Array = []
	orb.answer_fork_requested.connect(func(p: Dictionary) -> void: sent.append(p))
	orb._on_answer_change_requested(HudAttentionVocab.ATTENTION_KIND_ANSWERED_DECISION, 0)
	await h._settle()
	h._assert_hud("stage: Change reopens the question on the stage", stage.showing_id() == HudStageVocab.ID_FORK)
	var outlined := 0
	for button in orb._fork_panel.find_children("*", "Button", true, false):
		var box := (button as Button).get_theme_stylebox("normal") as StyleBoxFlat
		if box != null and box.border_width_left >= HudStyle.ANSWER_OUTLINE_WIDTH \
				and box.border_color == HudStyle.HEALTHY:
			outlined += 1
	h._assert_hud("stage: exactly the answer on record is outlined (%d)" % outlined, outlined == 1)
	await h._save("stage_answer_outlined")
	orb._on_fork_answer_selected({"beat_id": FORK_BEAT, "choice_id": "no_root"})
	await h._settle()
	h._assert_hud("stage: a changed answer is sent again", sent.size() == 1 and String(sent[0].get("choice_id", "")) == "no_root")

## ESC is one step of the stage's Back, after the knowledge reading and before the pause menu.
func _escape(stage: StageController) -> void:
	h._assert_hud("esc: with nothing on the stage the pause menu is next",
		MAIN_SCRIPT.escape_claimant(false, false, false, false, false, false, false, false) == MAIN_SCRIPT.ESC_PAUSE)
	h._hud.update_band_alerts([_band()])
	h._hud.order_of_battle().open_view()
	await h._settle()
	h._assert_hud("esc: the HUD answers Main's probes", h._hud.has_method("is_stage_open")
		and h._hud.has_method("stage_back") and h._hud.is_stage_open())
	h._assert_hud("esc: an open screen is the stage's",
		MAIN_SCRIPT.escape_claimant(false, false, false, false, false, false, false, true) == MAIN_SCRIPT.ESC_STAGE_BACK)
	h._assert_hud("esc: a knowledge reading outranks the stage",
		MAIN_SCRIPT.escape_claimant(false, false, false, false, true, false, false, true) == MAIN_SCRIPT.ESC_KNOWLEDGE_DETAIL)
	h._assert_hud("esc: a compose sheet outranks the stage",
		MAIN_SCRIPT.escape_claimant(false, true, false, false, false, false, false, true) == MAIN_SCRIPT.ESC_COMPOSE_SHEET)
	h._hud.stage_back()
	await h._settle()
	h._assert_hud("esc: the step closed the screen", not h._hud.is_stage_open())

## The HUD's draw order, back to front: stage, docked chrome, popover layer. With the Order of battle on the stage, the orb's
## popover is in the top layer and takes a click at a point the card also covers; a docked panel overlapping the
## stage region wins picking over the card.
func _orb_popover_over_card(stage: StageController) -> void:
	stage.reset()
	h._hud.update_band_alerts([_band()])
	h._hud.order_of_battle().open_view()
	await h._settle()
	var card: Control = h._hud.order_of_battle().view_node()
	var layer: Control = h._hud.popover_layer()
	h._assert_hud("stage/order: the stage draws behind the docked chrome (stage %d, LayoutRoot %d)"
			% [stage.root().get_index(), h._hud.layout_root.get_index()],
		stage.root().get_index() < h._hud.layout_root.get_index())
	h._assert_hud("stage/order: the popover layer is the HUD's last child",
		layer.get_index() == h._hud.get_child_count() - 1)
	h._hud.turn_orb.open_popover()
	await h._settle()
	var popover: Control = h._hud.turn_orb._popover
	h._assert_hud("stage/orb popover: it lives in the popover layer, above the stage card",
		popover != null and layer.is_ancestor_of(popover) and layer.get_index() > stage.root().get_index())
	# Slide the popover onto the card, so the click target is a point both cover.
	var card_rect := card.get_global_rect()
	popover.global_position = card_rect.get_center() - popover.size * 0.5
	await h._settle()
	var button := _first_button(popover)
	h._assert_hud("stage/orb popover: it has a button to press", button != null)
	var centre := button.get_global_rect().get_center()
	h._assert_hud("stage/orb popover: the button is over the card", card_rect.has_point(centre))
	var viewport: Viewport = h.get_viewport()
	InputProbe.hover(viewport, InputProbe.canvas_to_window(viewport, h.get_window(), centre))
	await h.get_tree().process_frame
	h._assert_hud("stage/orb popover: a pointer over the button picks the button, not the card (%s)"
			% [viewport.gui_get_hovered_control()],
		viewport.gui_get_hovered_control() == button)
	await h._save("stage_orb_popover_over_card")
	h._hud.turn_orb.toggle_popover()
	await h._settle()
	# A docked panel overlapping the stage region wins the pick: a STOP panel stands in for chrome under LayoutRoot.
	var dock := Panel.new()
	dock.mouse_filter = Control.MOUSE_FILTER_STOP
	h._hud.layout_root.add_child(dock)
	dock.global_position = card_rect.position + Vector2(8.0, 8.0)
	dock.size = Vector2(40.0, 40.0)
	await h._settle()
	var spot := dock.get_global_rect().get_center()
	InputProbe.hover(viewport, InputProbe.canvas_to_window(viewport, h.get_window(), spot))
	await h.get_tree().process_frame
	h._assert_hud("stage/order: a docked panel over the stage card wins the pick (%s)" % [viewport.gui_get_hovered_control()],
		viewport.gui_get_hovered_control() == dock)
	dock.queue_free()
	await h._settle()

func _first_button(node: Node) -> Button:
	if node is Button:
		return node as Button
	for child in node.get_children():
		var found := _first_button(child)
		if found != null:
			return found
	return null

## The event bar, docked TOP, as a real node, with its overlay published so the floating room (and the targeting banner)
## start below it. Returns it; the caller frees it with `_release_event_bar`.
func _event_bar() -> EventDockPanel:
	var bar: EventDockPanel = EVENT_DOCK_SCENE.instantiate()
	h.add_child(bar)
	await h.get_tree().process_frame
	bar.occupancy_changed.connect(
		func(edge: int, extent: float) -> void: h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, edge, extent))
	bar.set_dock(SIDE_TOP)
	bar.set_recent_count(1)
	bar.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	for channel in HudEventVocab.CHANNEL_ORDER:
		bar.set_channel_enabled(String(channel), true)
	bar.set_perpendicular_insets(h._hud.left_column_width(), h._hud.right_column_width())
	bar.set_edge_offset(0.0)
	h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, bar.get_dock(), bar.occupied_extent())
	await h._settle()
	return bar

func _release_event_bar(bar: EventDockPanel) -> void:
	h._hud.set_overlay_inset(EVENT_DOCK_OVERLAY, bar.get_dock(), 0.0)
	bar.queue_free()

## While a map pick is on the stage steps aside (strip and surface) and comes back as it was; the targeting banner
## sits below the event bar; a question that arrives mid-pick waits.
func _hidden_during_pick(stage: StageController) -> void:
	stage.reset()
	h._hud.update_pending_forks([])
	h._hud.update_band_alerts([_band()])
	h._hud.order_of_battle().open_view()
	h._hud.open_knowledge_panel()
	var bar := await _event_bar()
	var held := stage.history_ids()
	var showing := stage.showing_id()
	var knowledge: Control = h._hud.knowledge_panel().panel()
	h._assert_hud("stage/pick: precondition: both screens held, Knowledge showing (%s)" % [held],
		held == [HudStageVocab.ID_ARMY, HudStageVocab.ID_KNOWLEDGE] and showing == HudStageVocab.ID_KNOWLEDGE
		and knowledge.is_visible_in_tree() and stage.strip().is_visible_in_tree())
	h._hud._targeting.begin_pick_quarry(_band())
	await h._settle()
	h._assert_hud("stage/pick: an armed denial pick hides the strip and the surface",
		stage.is_suspended() and not stage.strip().is_visible_in_tree() and not knowledge.is_visible_in_tree())
	var banner := h._hud.find_child("TargetingBanner", true, false) as Control
	h._assert_hud("stage/pick: the banner is up", banner != null and banner.is_visible_in_tree())
	h._assert_hud("stage/pick: the banner sits below the event bar (banner top %.0f, bar bottom %.0f)"
			% [banner.get_global_rect().position.y, bar.occupied_extent()],
		banner.get_global_rect().position.y >= bar.occupied_extent() - 0.5)
	h._hud.update_pending_forks(DocksLegend.new()._pending_forks_fixture())
	await h._settle()
	h._assert_hud("stage/pick: a question arriving mid-pick waits (%s)" % [stage.waiting()],
		not stage.waiting().is_empty() and stage.history_ids() == held)
	await h._save("stage_hidden_during_pick")
	h._assert_hud("stage/pick: Esc cancels the pick first",
		MAIN_SCRIPT.escape_claimant(false, false, true, false, false, false, false, true) == MAIN_SCRIPT.ESC_TARGETING)
	h._hud._targeting.cancel_active_targeting()
	await h._settle()
	h._assert_hud("stage/pick: cancelling brings the stage back as it was (%s, showing %s)"
			% [stage.history_ids(), stage.showing_id()],
		not stage.is_suspended() and stage.history_ids() == held and stage.showing_id() == showing
		and knowledge.is_visible_in_tree() and stage.strip().is_visible_in_tree())
	await h._save("stage_restored_after_pick")
	h._assert_hud("stage/pick: a second Esc steps Back on the stage",
		MAIN_SCRIPT.escape_claimant(false, false, false, false, false, false, false, true) == MAIN_SCRIPT.ESC_STAGE_BACK)
	h._hud.stage_back()
	await h._settle()
	h._assert_hud("stage/pick: …and Back lands on the Order of battle", stage.showing_id() == HudStageVocab.ID_ARMY)
	h._hud.update_pending_forks([])

	# The Trade verb has no armed pick: an open sheet runs the passive pre-select, and the stage steps aside for that too.
	stage.reset()
	h._hud.order_of_battle().open_view()
	await h._settle()
	h._hud._targeting.set_preselect(_band(), HudComposeVocab.VERB_TRADE, Callable())
	await h._settle()
	h._assert_hud("stage/pick: a passive Trade pre-select hides the stage",
		h._hud._targeting.is_preselect_on() and stage.is_suspended()
		and not h._hud.order_of_battle().view_node().is_visible_in_tree())
	await h._save("stage_hidden_during_trade_pick")
	h._hud._targeting.clear_preselect()
	await h._settle()
	h._assert_hud("stage/pick: closing the sheet restores it, same tab",
		not stage.is_suspended() and stage.showing_id() == HudStageVocab.ID_ARMY
		and h._hud.order_of_battle().view_node().is_visible_in_tree())
	await _every_arming_entry_point(stage, bar)
	_release_event_bar(bar)
	stage.reset()
	await h._settle()

## Every way to arm a map pick hides the stage while armed, brings it back on cancel, and shows its banner below the
## event bar. Frames only for Move and Scout.
func _every_arming_entry_point(stage: StageController, bar: EventDockPanel) -> void:
	var band := _band()
	var no_commit := func(_target: Dictionary) -> String: return ""
	var entries := [
		{"name": "move band", "frame": "stage_hidden_during_move_pick",
			"arm": func() -> void: h._hud._targeting.begin_move_band(band)},
		{"name": "scout tile", "frame": "stage_hidden_during_scout_pick",
			"arm": func() -> void: h._hud._targeting.begin_verb_pick(band, HudComposeVocab.COMPOSE_MISSION_SCOUT, no_commit)},
		{"name": "deny quarry", "frame": "",
			"arm": func() -> void: h._hud._targeting.begin_pick_quarry(band)},
		{"name": "march", "frame": "",
			"arm": func() -> void: h._hud._targeting.begin_verb_pick(band, HudArmyVocab.PICK_MISSION_MARCH, no_commit)},
		{"name": "war party", "frame": "",
			"arm": func() -> void: h._hud._targeting.begin_verb_pick(band, HudArmyVocab.PICK_MISSION_RAID, no_commit)},
	]
	for entry in entries:
		stage.reset()
		h._hud.order_of_battle().open_view()
		await h._settle()
		var card: Control = h._hud.order_of_battle().view_node()
		(entry["arm"] as Callable).call()
		await h._settle()
		var what := String(entry["name"])
		h._assert_hud("stage/arm %s: the stage hides on arm" % what,
			stage.is_suspended() and not stage.strip().is_visible_in_tree() and not card.is_visible_in_tree())
		var banner := h._hud.find_child("TargetingBanner", true, false) as Control
		h._assert_hud("stage/arm %s: its banner is below the event bar" % what,
			banner != null and banner.is_visible_in_tree()
			and banner.get_global_rect().position.y >= bar.occupied_extent() - 0.5)
		if String(entry["frame"]) != "":
			await h._save(String(entry["frame"]))
		h._hud._targeting.cancel_active_targeting()
		await h._settle()
		h._assert_hud("stage/arm %s: cancel restores it on the same screen" % what,
			not stage.is_suspended() and stage.showing_id() == HudStageVocab.ID_ARMY and card.is_visible_in_tree())

## Removing an entry that is not the showing one leaves the showing one showing; removing the showing one falls back to
## the tab on its left (else the new first).
func _removal_keeps_showing(stage: StageController) -> void:
	var nodes: Array = []
	for i in 3:
		var node := Control.new()
		h._hud.add_child(node)
		nodes.append(node)
	var ids := ["probe_a", "probe_b", "probe_c"]
	var open_three := func() -> void:
		stage.reset()
		for i in 3:
			stage.show_work(ids[i], nodes[i], ids[i], Callable())
	open_three.call()
	h._assert_hud("stage/remove: withdrawing A behind showing C keeps C", (func() -> bool:
		stage.withdraw("probe_a")
		return stage.showing_id() == "probe_c" and stage.history_ids() == ["probe_b", "probe_c"]).call())
	open_three.call()
	stage.bring_forward("probe_a")
	h._assert_hud("stage/remove: closing C ahead of showing A keeps A", (func() -> bool:
		stage.close("probe_c")
		return stage.showing_id() == "probe_a").call())
	open_three.call()
	stage.bring_forward("probe_b")
	h._assert_hud("stage/remove: closing the showing B falls back to A", (func() -> bool:
		stage.close("probe_b")
		return stage.showing_id() == "probe_a").call())
	stage.reset()
	for node in nodes:
		node.queue_free()
	await h._settle()
