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
const EXPECTED_CHECKPOINTS := 67

const Probe := preload("res://tools/ui_preview/needs_probe.gd")
const NeedsVocab := preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const DocksLegend := preload("res://tools/ui_preview/chapters/docks_legend.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const EVENT_DOCK_SCENE := preload("res://src/ui/EventDockPanel.tscn")
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")

const RAN_ON_MSEC := 10000
const FORK_BEAT := "sedentarization.soft_drift"
const FORK_CHOICE := "yes_trail"
const CRAFTING_BAND_ENTITY := 71

const EventBar := preload("res://tools/ui_preview/event_bar.gd")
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
	await _needs_over_a_screen(stage)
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
	h._assert_hud("stage: the waiting question still blocks End Turn", Probe.blocks(h._hud))
	await h._save("stage_question_waits")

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
		Probe.answered(h._hud).size() == 1 and not Probe.blocks(h._hud))
	# The server keeps the fork pending with its answer: the next frame says the same thing.
	var forks: Array = DocksLegend.new()._pending_forks_fixture()
	for fork in forks[0]["forks"]:
		fork["answered_choice"] = FORK_CHOICE
	h._hud.update_pending_forks(forks)
	await h._settle()
	h._assert_hud("stage: a fork carrying answered_choice is an answered row, never auto-opened",
		Probe.answered(h._hud).size() == 1 and not stage.is_open(HudStageVocab.ID_FORK)
		and not Probe.blocks(h._hud))
	Probe.open(h._hud)
	await h._settle()
	await h._save("stage_answered_row")
	Probe.close(h._hud)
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
		MAIN_SCRIPT.escape_claimant(false, false, false, false, false) == MAIN_SCRIPT.ESC_PAUSE)
	h._hud.update_band_alerts([_band()])
	h._hud.order_of_battle().open_view()
	await h._settle()
	h._assert_hud("esc: the HUD answers Main's probes", h._hud.has_method("is_stage_open")
		and h._hud.has_method("stage_back") and h._hud.is_stage_open())
	h._assert_hud("esc: an open screen is the stage's",
		MAIN_SCRIPT.escape_claimant(false, false, false, false, true) == MAIN_SCRIPT.ESC_STAGE_BACK)
	h._assert_hud("esc: a knowledge reading outranks the stage",
		MAIN_SCRIPT.escape_claimant(false, false, true, false, true) == MAIN_SCRIPT.ESC_KNOWLEDGE_DETAIL)
	h._hud.stage_back()
	await h._settle()
	h._assert_hud("esc: the step closed the screen", not h._hud.is_stage_open())

## The HUD's draw order, back to front: stage, docked chrome, popover layer. With the Order of battle on the stage, a docked panel overlapping the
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
	var viewport: Viewport = h.get_viewport()
	var card_rect := card.get_global_rect()
	# A list an earlier chapter left behind is no longer the HUD's, and would stand over the card.
	for child in h.get_children():
		if child is BandCityPanel and child != h._hud._bandpanel._panel:
			child.queue_free()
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

## **Nothing of the needs hides under a stage screen**: the strip's badge, `Look` and the orb's arrows each put
## the screen aside as a press on the list does, and a trouble is seen only once it is drawn.
func _needs_over_a_screen(stage: StageController) -> void:
	var needs := Probe.controller(h._hud)
	var viewport: Viewport = h.get_viewport()
	stage.reset()
	needs.reset()
	h._hud.update_band_alerts([_band()])
	h._hud.order_of_battle().open_view()
	h._hud.update_pending_forks([])
	h._hud.update_pending_forks(DocksLegend.new()._pending_forks_fixture())
	await h._settle()
	var badge := stage.strip().find_child("StageBadge", true, false) as Button
	badge.pressed.emit()
	await h._settle()
	h._assert_hud("stage/needs: the strip's badge draws `Needs you`, the work screen shut and the question put off",
		needs.view.is_visible_in_tree() and stage.is_empty() and stage.is_waiting(HudStageVocab.ID_FORK))
	var button := _first_button(needs.view)
	var centre := button.get_global_rect().get_center()
	InputProbe.hover(viewport, InputProbe.canvas_to_window(viewport, h.get_window(), centre))
	await h.get_tree().process_frame
	h._assert_hud("stage/needs: …and a pointer over one of its buttons picks that button (%s)"
		% [viewport.gui_get_hovered_control()], viewport.gui_get_hovered_control() == button)
	await h._save("stage_needs_from_badge")
	Probe.close(h._hud)
	stage.reset()
	h._hud.update_pending_forks([])
	h._hud.order_of_battle().open_view()
	await h._settle()
	# Through the HUD's own registry: shutting a screen pushes it again.
	h._hud.turn_orb_controller().set_band_attention([{"kind": HudAttentionVocab.ATTENTION_KIND_STARVING, "label": "Pinewold starving",
		"detail": "", "severity": HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL, "x": 71, "y": 18,
		"owner": CRAFTING_BAND_ENTITY}])
	h._assert_hud("stage/needs: a trouble under a screen is not seen", h._hud.turn_orb.word() == NeedsVocab.WORD_LOOK)
	# Past the pause a changed word arms.
	needs.turn.now = func() -> int: return Time.get_ticks_msec() + RAN_ON_MSEC
	needs.turn.press()
	await h._settle()
	h._assert_hud("stage/needs: `Look` puts the screen aside and draws the trouble, then reads `End turn`",
		needs.panel.is_visible_in_tree() and stage.is_empty() and h._hud.turn_orb.word() == NeedsVocab.WORD_END)
	await h._save("stage_needs_look")
	needs.close_panel()
	needs.turn.now = Time.get_ticks_msec
	h._hud.turn_orb_controller().set_band_attention([])
	needs.reset()
	stage.reset()
	await h._settle()
	await _listings_over_a_question(stage)

func _first_button(node: Node) -> Button:
	if node is Button:
		return node as Button
	for child in node.get_children():
		var found := _first_button(child)
		if found != null:
			return found
	return null

## The events rows as a real node, wired as `Main` wires them, so the floating room (and the targeting banner)
## start below it. Returns it; the caller frees it with `_release_event_bar`.
func _event_bar() -> EventDockPanel:
	var bar: EventDockPanel = await EventBar.mount(h)
	bar.set_recent_count(1)
	bar.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	for channel in HudEventVocab.CHANNEL_ORDER:
		bar.set_channel_enabled(String(channel), true)
	await h._settle()
	return bar

func _release_event_bar(bar: EventDockPanel) -> void:
	EventBar.release(h, bar)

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
	h._hud._targeting.begin_verb_pick(_band(), HudComposeVocab.COMPOSE_MISSION_SCOUT,
		func(_target: Dictionary) -> String: return "")
	await h._settle()
	h._assert_hud("stage/pick: an armed scout pick hides the strip and the surface",
		stage.is_suspended() and not stage.strip().is_visible_in_tree() and not knowledge.is_visible_in_tree())
	var banner := h._hud.find_child("TargetingBanner", true, false) as Control
	h._assert_hud("stage/pick: the banner is up", banner != null and banner.is_visible_in_tree())
	h._assert_hud("stage/pick: the banner sits below the event bar (banner top %.0f, bar bottom %.0f)"
			% [banner.get_global_rect().position.y, EventBar.foot(h)],
		banner.get_global_rect().position.y >= EventBar.foot(h) - 0.5)
	h._hud.update_pending_forks(DocksLegend.new()._pending_forks_fixture())
	await h._settle()
	h._assert_hud("stage/pick: a question arriving mid-pick waits (%s)" % [stage.waiting()],
		not stage.waiting().is_empty() and stage.history_ids() == held)
	await h._save("stage_hidden_during_pick")
	h._assert_hud("stage/pick: Esc cancels the pick first",
		MAIN_SCRIPT.escape_claimant(false, true, false, false, true) == MAIN_SCRIPT.ESC_TARGETING)
	h._hud._targeting.cancel_active_targeting()
	await h._settle()
	h._assert_hud("stage/pick: cancelling brings the stage back as it was (%s, showing %s)"
			% [stage.history_ids(), stage.showing_id()],
		not stage.is_suspended() and stage.history_ids() == held and stage.showing_id() == showing
		and knowledge.is_visible_in_tree() and stage.strip().is_visible_in_tree())
	await h._save("stage_restored_after_pick")
	h._assert_hud("stage/pick: a second Esc steps Back on the stage",
		MAIN_SCRIPT.escape_claimant(false, false, false, false, true) == MAIN_SCRIPT.ESC_STAGE_BACK)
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
			and banner.get_global_rect().position.y >= EventBar.foot(h) - 0.5)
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


## **`Needs you`, All events and All wards open over a question the same way**: the question is left waiting, and
## what was pressed for is seen.
func _listings_over_a_question(stage: StageController) -> void:
	var opens := {
		"Needs you": func() -> void: Probe.controller(h._hud).open_view(),
		"All events": func() -> void: h._hud._eventlog.open(),
		"All wards": func() -> void: h._hud._wards.open(),
	}
	var views := {"Needs you": Probe.controller(h._hud).view, "All events": h._hud._eventlog.view,
		"All wards": h._hud._wards.view}
	var bar: EventDockPanel = await EventBar.mount(h)
	h._hud.set_event_dock(bar)
	h._hud.update_band_alerts([_band()])
	for name: String in opens:
		stage.reset()
		h._hud.update_pending_forks([])
		h._hud.update_pending_forks(DocksLegend.new()._pending_forks_fixture())
		await h._settle()
		var asked := stage.showing_id() == HudStageVocab.ID_FORK
		(opens[name] as Callable).call()
		await h._settle()
		h._assert_hud("stage/%s: over a question it leaves the question waiting and is in sight (asked %s)" % [name, asked],
			asked and stage.is_empty() and stage.is_waiting(HudStageVocab.ID_FORK)
			and (views[name] as Control).is_visible_in_tree())
		h._hud.close_listing()
		await h._settle()
	stage.reset()
	h._hud.update_pending_forks([])
	EventBar.release(h, bar)
	await h._settle()
