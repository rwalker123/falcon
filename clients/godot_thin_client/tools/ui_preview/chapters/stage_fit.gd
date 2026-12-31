extends RefCounted

## **THE TWO SURFACES THAT RE-FORM FOR A NARROW STAGE** (issue #1185): the knowledge screen's two-column form and the
## outfitting card's stacked arrangements, staged with full content, in the 568 room `stage_narrow.gd` uses and in the
## real one, a 1920x1080 window with the band panel docked left. Every way into and out of a reading is driven by real
## clicks. The camp outcome card is measured here too, the battle panel's narrow field box at its biggest, and the
## Production menu in both rooms: one column at a time in the narrow one, two in the real one.
##
## One chapter of the `ui_preview` state walk. **It is LAST**: it pushes its own roster, turn and catalogues, which
## every later frame would carry.

## The checkpoints this chapter owes the walk (see `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 301
## A scroll offset past the end of any card; the scroll clamps it.
const SCROLL_END := 100000

const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const StageNarrow := preload("res://tools/ui_preview/chapters/stage_narrow.gd")
const KnowledgeFx := preload("res://tools/ui_preview/fixtures_knowledge.gd")
## Chapters borrowed for their FIXTURES and pointer helpers.
const KnowledgeChapter := preload("res://tools/ui_preview/chapters/knowledge_panel.gd")
const LoadoutChapter := preload("res://tools/ui_preview/chapters/starting_loadout.gd")
const AftermathChapter := preload("res://tools/ui_preview/chapters/camp_aftermath.gd")
const VictoryChapter := preload("res://tools/ui_preview/chapters/victory_choice.gd")
const StoryFx := preload("res://tools/ui_preview/chapters/camp_story_fixtures.gd")
const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const ProductionChapter := preload("res://tools/ui_preview/chapters/production_overlay.gd")

## The real room: a 1920x1080 window with the band panel docked left at its own width, and the region that leaves.
const REAL_WINDOW := Vector2i(1920, 1080)
## (The left column is the detail card's, its faded edge included.)
const REAL_ROOM_WIDTH := 572.0
## …and what a stage screen itself gets there, the card being away while it is open.
const REAL_OPEN_WIDTH := 1132.0
## Where the knowledge checks park the list, and how many knowledges they leave finished so the rest are learning.
## The strip check's room: wide enough for every tab, then the share of its own width it is narrowed to.
const STRIP_ROOM_WIDE := 1200.0
const STRIP_ROOM_HEIGHT := 400.0
const STRIP_NARROWING := 0.6
const STRIP_TITLES := ["Order of battle at the Salt Marshes", "Knowledge of the High Watershed",
	"Outfitting the Confederation"]
const LIST_SCROLL := 120
const KNOWN_TRACKS := 3
const LEARNING_FLOOR := 0.15
const LEARNING_STEP := 0.04
const KNOWLEDGE_TURN := 90
## The shares of the replay the narrow battle panel is measured at, and the one the mid-fight frame is taken at.
const BATTLE_SHARES := [0.0, 0.25, 0.5, 0.75, 1.0]
const BATTLE_MID_SHARE := 0.6
## The longest people names the onlooker's panel is asked to hold.
const LONG_CAMP_PEOPLE := "Confederation of the Seven Salt Marshes"
const LONG_ATTACKER_PEOPLE := "Children of the High Eastern Watershed"
const AFTERMATH_TURN := 50
## The knowledge the checks open from an area tab.
const AREA_FOOD := &"food"
const AREA_PICK := "cultivation"

const WorldFx := preload("res://tools/ui_preview/fixtures_world.gd")

var h
## The knowledge chapter's instance, for its fixtures and real-pointer presses.
var _knowledge_kit
## The card size the current form opened at; every later press is held to it.
var _knowledge_size := Vector2.ZERO

func run(harness) -> void:
	h = harness
	# The claims here are about the room left between BOTH columns.
	WorldFx.occupy_right_dock(h._hud, true)
	await h._settle()
	var stage: StageController = h._hud.stage()
	stage.reset()
	h._hud._targeting.cancel_active_targeting()
	h._hud.update_pending_forks([])
	h._hud.update_battles([])
	# The logistics chapters leave a Band/City panel standing, which re-docks on the next roster and takes a strip
	# of the room. Both rooms here are measured from a HUD without one; the chrome comes out of its rail first.
	h._hud.reflow_dock_row(SIDE_LEFT, 0.0)
	h._hud.set_band_city_panel(null)
	for child in h.get_children():
		if child is BandCityPanel:
			child.queue_free()
	await h.get_tree().process_frame
	for id in h._hud._reservations.keys():
		h._hud.set_reserved_inset(id, SIDE_LEFT, 0.0)
	await _reserve(StageNarrow.NARROW_LEFT_RESERVE)
	await _narrow_knowledge(stage)
	await _knowledge_interaction(stage)
	await _strip_refit()
	await _knowledge_under_production(stage)
	await _camp_aftermath(stage)
	await _narrow_battles(stage)
	await _grant_loadout("narrow")
	await _take_loadout("narrow")
	await _narrow_production(stage)
	await _real_room(stage)
	stage.reset()
	await _reserve(0.0)
	WorldFx.occupy_right_dock(h._hud, false)
	await h._settle()

func _assert_inside(what: String, card: Control) -> void:
	StageNarrow.assert_inside(h, what, card)

# ---- the knowledge screen ------------------------------------------------------------------------------------

## A roster with several knowledges finished, many learning and some ready to use, on a fresh view.
func _stage_knowledge() -> void:
	_knowledge_kit = KnowledgeChapter.new()
	_knowledge_kit.h = h
	var controller: KnowledgePanelController = h._hud.knowledge_panel()
	controller.close()
	controller.reset_world_state()
	var roster := KnowledgeFx.ladder_roster_complete()
	h._hud.update_ladder_knowledge(roster)
	h._hud.update_ladder_rungs(KnowledgeFx.ladder_rungs())
	h._hud.update_ladder_areas(KnowledgeFx.ladder_areas())
	var tracks := {}
	var ids := KnowledgeFx.ladder_track_ids(roster)
	for i in ids.size():
		tracks[ids[i]] = 1.0 if i < KNOWN_TRACKS else minf(LEARNING_FLOOR + LEARNING_STEP * i, 0.9)
	h._hud.update_band_alerts([_knowledge_kit._band([])])
	h._hud.update_crafting_catalogues([], [], _knowledge_kit._recipes(), _knowledge_kit._craft_knowledge_mixed())
	h._hud.update_overlay(KNOWLEDGE_TURN, {})
	h._hud.update_intensification([KnowledgeFx.progress_row(HudConst.PLAYER_FACTION_ID, tracks)])

func _knowledge_panel() -> KnowledgePanel:
	return h._hud.knowledge_panel().panel()

func _middle() -> ScrollContainer:
	return _knowledge_panel().find_child("KnowledgeMiddle", true, false) as ScrollContainer

func _reading() -> ScrollContainer:
	return _knowledge_panel().find_child("KnowledgeReadingScroll", true, false) as ScrollContainer

func _meta(key: String, value: String) -> Node:
	return _knowledge_kit._find_meta(_knowledge_panel(), key, value)

func _back_link() -> Button:
	return _meta(HudKnowledgeVocab.BACK_TO_LIST_META, "true") as Button

func _has_blurb(pill: StringName) -> bool:
	return _meta(HudKnowledgeVocab.BLURB_META, String(pill)) != null

## The first list row wholly on screen.
func _visible_row_key() -> String:
	var view := _middle().get_global_rect()
	for node in _middle().find_children("*", "PanelContainer", true, false):
		if node.has_meta(HudKnowledgeVocab.ROW_META) and view.encloses((node as Control).get_global_rect()):
			return String(node.get_meta(HudKnowledgeVocab.ROW_META))
	return ""

## Open the reading of a row the list is showing; answers its key.
func _pick_visible_row() -> String:
	var key := _visible_row_key()
	await _knowledge_kit._press_node(key)
	h._assert_hud("narrow/knowledge — picking `%s` shows its reading in the list's place" % key,
		key != "" and _meta(HudKnowledgeVocab.READING_META, key) != null and _reading().visible
		and not _middle().visible and _back_link() != null)
	return key

## A list is up: no reading, no covering pane, and the card where it was.
func _assert_on_list(what: String) -> void:
	h._assert_hud("narrow/knowledge — %s" % what,
		_middle().visible and not _reading().visible and not h._hud.knowledge_panel().is_detail_open())
	h._assert_hud("narrow/knowledge — …and the card has not moved (%s of %s)"
			% [str(_knowledge_panel().card().size), str(_knowledge_size)],
		_knowledge_panel().card().size.is_equal_approx(_knowledge_size))

func _set_list_scroll(offset: int) -> void:
	_middle().scroll_vertical = offset
	await h._settle()

func _narrow_knowledge(stage: StageController) -> void:
	_stage_knowledge()
	h._hud.open_knowledge_panel()
	await h._settle()
	await h._settle()
	h._assert_hud("narrow/knowledge — the narrow room takes the two-column form",
		_knowledge_panel().is_tight())
	_assert_inside("populated knowledge", _knowledge_panel())
	await h._save("stage_narrow_knowledge_list")
	await _knowledge_kit._press_node(_visible_row_key())
	_assert_inside("knowledge reading", _knowledge_panel())
	await h._save("stage_narrow_knowledge_reading")
	h._hud.close_knowledge_panel()
	await h._settle()

## Every way into and out of a reading in the two-column form, by real clicks, then the form change itself.
func _knowledge_interaction(stage: StageController) -> void:
	_stage_knowledge()
	var controller: KnowledgePanelController = h._hud.knowledge_panel()
	h._hud.open_knowledge_panel()
	await h._settle()
	await h._settle()
	_knowledge_size = _knowledge_panel().card().size
	var learning := HudKnowledgeVocab.FILTER_LEARNING
	var known := HudKnowledgeVocab.FILTER_KNOWN

	await _knowledge_kit._press_pill(learning)
	await _set_list_scroll(LIST_SCROLL)
	h._assert_hud("narrow/knowledge — the learning list is long enough to scroll (%d)" % _middle().scroll_vertical,
		_middle().scroll_vertical == LIST_SCROLL)
	await _pick_visible_row()
	h._assert_hud("narrow/knowledge — the way back names the pill's list (`%s`)" % _back_link().text,
		_back_link().text == HudKnowledgeVocab.BACK_TO_LIST_FORMAT % HudKnowledgeVocab.PILL_LIST_NAMES[learning])
	await _knowledge_kit._click(_back_link())
	_assert_on_list("the link returns to the list")
	h._assert_hud("narrow/knowledge — …at the offset it was left at (%d)" % _middle().scroll_vertical,
		_middle().scroll_vertical == LIST_SCROLL and _has_blurb(learning))

	await _pick_visible_row()
	await _knowledge_kit._press_pill(learning)
	_assert_on_list("the lit pill returns to its list")
	h._assert_hud("narrow/knowledge — …and stays on (offset %d)" % _middle().scroll_vertical,
		_has_blurb(learning) and _middle().scroll_vertical == LIST_SCROLL)

	await _pick_visible_row()
	await _knowledge_kit._press_pill(known)
	_assert_on_list("another pill shows its list")
	h._assert_hud("narrow/knowledge — …from the top", _has_blurb(known) and _middle().scroll_vertical == 0)
	await _knowledge_kit._press_pill(known)
	_assert_on_list("with no reading open the pill toggles off")
	h._assert_hud("narrow/knowledge — …back to the Now tab", not _has_blurb(known))

	await _pick_visible_row()
	h._assert_hud("narrow/knowledge — the way back names the tab (`%s`)" % _back_link().text,
		_back_link().text == HudKnowledgeVocab.BACK_TO_LIST_FORMAT % HudKnowledgeVocab.TAB_NOW_LABEL)
	await _knowledge_kit._press_tab(HudKnowledgeVocab.TAB_NOW)
	_assert_on_list("the lit tab returns to its list")

	await _pick_visible_row()
	await _knowledge_kit._press_tab(AREA_FOOD)
	_assert_on_list("another tab shows its list")
	h._assert_hud("narrow/knowledge — …that tab's",
		_meta(HudKnowledgeVocab.DOMAIN_META, "plant") != null)
	await _knowledge_kit._press_node(AREA_PICK)
	h._assert_hud("narrow/knowledge — a token opens its reading, with the area named on the way back",
		_reading().visible and _back_link() != null and _back_link().text
			== HudKnowledgeVocab.BACK_TO_LIST_FORMAT % HudKnowledgeVocab.area_label(AREA_FOOD))
	h._assert_hud("narrow/knowledge — Esc closes the reading", controller.close_detail())
	await h._settle()
	_assert_on_list("Esc lands on the list")

	await _knowledge_kit._press_node(AREA_PICK)
	controller.open_on_filter(HudKnowledgeVocab.FILTER_READY)
	await h._settle()
	_assert_on_list("the turn orb's hand-over lands on the list")
	h._assert_hud("narrow/knowledge — …the ready-to-use one", _has_blurb(HudKnowledgeVocab.FILTER_READY))

	# The room crosses the threshold with a reading open, both ways.
	await _knowledge_kit._press_pill(learning)
	await _set_list_scroll(LIST_SCROLL)
	var key: String = await _pick_visible_row()
	await _reserve(0.0)
	h._assert_hud("narrow/knowledge — a wider room re-forms to three columns, keeping pill and reading",
		not _knowledge_panel().is_tight() and _middle().visible and _reading().visible and _back_link() == null
		and _meta(HudKnowledgeVocab.READING_META, key) != null and _has_blurb(learning))
	h._assert_hud("narrow/knowledge — …and the list's place (%d)" % _middle().scroll_vertical,
		_middle().scroll_vertical == LIST_SCROLL)
	# Wide: a pick keeps the list's place.
	var wide_size := _knowledge_panel().card().size
	await _knowledge_kit._press_node(key)
	await _set_list_scroll(LIST_SCROLL)
	var other := _visible_row_key()
	await _knowledge_kit._press_node(other)
	h._assert_hud("narrow/knowledge — wide: a pick keeps the list's scroll offset (%d)" % _middle().scroll_vertical,
		_meta(HudKnowledgeVocab.READING_META, other) != null and _middle().scroll_vertical == LIST_SCROLL)
	h._assert_hud("narrow/knowledge — wide: the card has not moved", _knowledge_panel().card().size == wide_size)
	await _reserve(StageNarrow.NARROW_LEFT_RESERVE)
	h._assert_hud("narrow/knowledge — the narrow room again shows that reading alone",
		_knowledge_panel().is_tight() and _reading().visible and not _middle().visible
		and _meta(HudKnowledgeVocab.READING_META, other) != null
		and _knowledge_panel().card().size.is_equal_approx(_knowledge_size))
	await _knowledge_kit._click(_back_link())
	h._assert_hud("narrow/knowledge — …and the list behind it keeps its place (%d)" % _middle().scroll_vertical,
		_middle().visible and _middle().scroll_vertical == LIST_SCROLL)
	h._hud.close_knowledge_panel()
	controller.reset_world_state()
	stage.reset()
	await h._settle()

## Re-reserve the left strip and let the showing surface re-fit.
func _reserve(width: float) -> void:
	MAIN_SCRIPT.push_hud_strip(h._hud, StageNarrow.NARROW_RESERVER, SIDE_LEFT, width, false)
	await h._settle()
	await h._settle()
	await h._settle()

# ---- the strip ------------------------------------------------------------------------------------------------

## The strip's drawn rect, tabs and badge included.
func _assert_strip_inside(what: String, stage: StageController) -> void:
	var bounds := stage.stage_rect()
	var span := StageNarrow._drawn_span(stage.strip(), Vector2(INF, -INF), [] as Array[String], true)
	h._assert_hud("strip — %s: drawn inside the stage (%.0f..%.0f, stage %.0f..%.0f)"
			% [what, span.x, span.y, bounds.position.x, bounds.end.x],
		span.x >= bounds.position.x - StageNarrow.EDGE_EPSILON and span.y <= bounds.end.x + StageNarrow.EDGE_EPSILON)

func _trimmed_tabs(stage: StageController) -> int:
	var count := 0
	for child in stage.strip().find_children("%s*" % StageController.TAB_NAME_PREFIX, "Button", true, false):
		if (child as Button).clip_text:
			count += 1
	return count

## A stage of its own, so that ONE `refit_room` is the whole change of room.
func _strip_refit() -> void:
	var host := Control.new()
	host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(host)
	var room := Control.new()
	room.mouse_filter = Control.MOUSE_FILTER_IGNORE
	room.size = Vector2(STRIP_ROOM_WIDE, STRIP_ROOM_HEIGHT)
	host.add_child(room)
	var stage := StageController.new()
	stage.setup(host, room, null)
	for i in STRIP_TITLES.size():
		stage.show_work("strip_%d" % i, Control.new(), STRIP_TITLES[i], func() -> void: pass)
	var asked := Control.new()
	stage.ask("strip_question", asked, STRIP_TITLES[0], func() -> void: pass, func() -> void: pass)
	await h._settle()
	var natural := ceilf(stage.strip().get_combined_minimum_size().x)
	room.size.x = natural + 1.0
	stage.refit_room()
	await h._settle()
	h._assert_hud("strip — tabs that just fit are whole, with a question waiting",
		_trimmed_tabs(stage) == 0 and stage.is_waiting("strip_question"))
	_assert_strip_inside("just fitting", stage)
	room.size.x = roundf(natural * STRIP_NARROWING)
	stage.refit_room()
	await h._settle()
	h._assert_hud("strip — the narrower room trims the tabs", _trimmed_tabs(stage) == STRIP_TITLES.size())
	_assert_strip_inside("narrowed in one call", stage)
	stage.bring_forward("strip_0")
	await h._settle()
	_assert_strip_inside("rebuilt in the narrow room", stage)
	h._assert_hud("strip — …ending at the stage's width (%.0f of %.0f)" % [stage.strip().size.x, stage.stage_rect().size.x],
		is_equal_approx(stage.strip().size.x, stage.stage_rect().size.x))
	room.size.x = natural + 1.0
	stage.refit_room()
	await h._settle()
	h._assert_hud("strip — widened again, the tabs are whole", _trimmed_tabs(stage) == 0)
	_assert_strip_inside("widened", stage)
	host.queue_free()
	await h._settle()

# ---- knowledge under production -------------------------------------------------------------------------------

## What `Main` would do with Escape now, fed from the HUD's own probes.
func _escape_claim() -> String:
	var hud: HudLayer = h._hud
	return MAIN_SCRIPT.escape_claimant(false, hud.is_compose_sheet_open(), hud.is_targeting_active(),
		hud.is_work_inspector_open(), hud.is_knowledge_detail_open(), hud.is_verb_form_open(), hud.is_stage_open(), hud.order_of_battle_has_escape_step(),
		hud.is_supply_sheet_open())

func _channel_row(picker: OverlayPicker) -> Button:
	picker.open_channels()
	await h._settle()
	for node in picker._list.get_children():
		if (node as Button).text.ends_with(HudProductionVocab.PANELS_MARK):
			return node as Button
	return null

func _knowledge_under_production(stage: StageController) -> void:
	_stage_knowledge()
	h._hud.open_knowledge_panel()
	await h._settle()
	await h._settle()
	var key: String = await _pick_visible_row()
	stage.set_suspended(true)
	h._assert_hud("narrow/knowledge — a reading hidden by a map pick claims no Esc", not h._hud.is_knowledge_detail_open())
	stage.set_suspended(false)
	await h._settle()

	# A real map view and a real picker, joined as `Main` joins them.
	var map: MapView = h.MAP_VIEW_SCRIPT.new()
	h.add_child(map)
	map.visible = false
	# The row is offered only while a band of the player's has a bench.
	var benches := CraftingFixtures.new()
	benches.h = h
	map.units = [benches._crafting_band()]
	var picker := OverlayPicker.new()
	h.add_child(picker)
	picker.set_map_view(map)
	var told := func(_legend: Dictionary) -> void: h._hud.note_overlay_channel(map.active_overlay_key)
	map.overlay_legend_changed.connect(told)
	MAIN_SCRIPT.wire_overlay_pick(map, h._hud)
	h._assert_hud("pick — the names the relay is probed by exist", picker.has_signal("channel_picked")
		and map.has_method("note_channel_picked") and map.has_signal("overlay_channel_picked")
		and h._hud.has_method("note_overlay_channel_picked")
		and map.is_connected("overlay_channel_picked", Callable(h._hud, "note_overlay_channel_picked")))

	var production := HudStageVocab.ID_PRODUCTION
	var knowledge := HudStageVocab.ID_KNOWLEDGE
	var row: Button = await _channel_row(picker)
	h._assert_hud("pick — the channel menu lists Production", row != null)
	await _knowledge_kit._click(row)
	h._assert_hud("pick — a row press that turns the channel on opens the tab once, in front",
		stage.history_ids() == [knowledge, production] and stage.is_showing(production))

	# The open menu's catcher would eat the next click.
	picker.close_popover()
	await _knowledge_kit._click(stage.strip().find_child("StageBack", true, false) as Button)
	await h._settle()
	h._assert_hud("pick — Back puts Knowledge in front of the open Production tab",
		stage.is_showing(knowledge) and stage.is_open(production))
	map.active_overlay_key = ""
	map.overlay_channels_ingested.emit()
	await h._settle()
	h._assert_hud("pick — a snapshot's re-assert leaves Knowledge in front",
		stage.is_showing(knowledge) and stage.is_open(production) and map.active_overlay_key == OverlayChannels.PRODUCTION_KEY)

	await _knowledge_kit._click(await _channel_row(picker))
	h._assert_hud("pick — pressing the Production row again brings its tab forward, closing nothing",
		stage.is_showing(production) and stage.history_ids() == [knowledge, production])

	h._assert_hud("narrow/knowledge — Production over a reading: Esc is the stage's Back (%s)" % _escape_claim(),
		_escape_claim() == MAIN_SCRIPT.ESC_STAGE_BACK)
	h._hud.stage_back()
	await h._settle()
	h._assert_hud("narrow/knowledge — …which returns to Knowledge with the same reading open",
		stage.is_showing(knowledge) and _reading().visible and _meta(HudKnowledgeVocab.READING_META, key) != null)
	h._assert_hud("narrow/knowledge — …where Esc is the reading's", _escape_claim() == MAIN_SCRIPT.ESC_KNOWLEDGE_DETAIL)
	h._hud.close_knowledge_detail()
	await h._settle()
	_assert_on_list("and closes it")

	picker.close_popover()
	picker.queue_free()
	map.overlay_legend_changed.disconnect(told)
	map.queue_free()
	h._hud.note_overlay_channel("")
	h._hud.close_knowledge_panel()
	h._hud.knowledge_panel().reset_world_state()
	stage.reset()
	await h._settle()

# ---- the battle panel ----------------------------------------------------------------------------------------

func _field_box(panel: BattlePanel) -> Control:
	return panel.find_child("FieldBox", true, false) as Control

## The narrow box holds everything it draws: each side's words within their reserved two lines and the verdict's lines
## inside the box.
func _box_holds(panel: BattlePanel) -> bool:
	var box := _field_box(panel).get_global_rect().grow(StageNarrow.EDGE_EPSILON)
	for side in ["You", "Them"]:
		var words := panel.find_child(side, true, false).find_child("Words", true, false) as Control
		if words.size.y > HudCampStoryVocab.FIELD_NARROW_WORDS_HEIGHT + StageNarrow.EDGE_EPSILON:
			return false
	for label_name in ["VerdictWhy", "VerdictCost"]:
		var label := panel.find_child(label_name, true, false) as Label
		if not box.encloses(label.get_global_rect()) or label.get_line_count() > label.get_visible_line_count():
			return false
	return true

## Measure the panel at several moments of its replay: inside the stage, one size throughout, nothing overflowing the box.
func _assert_battle(what: String, panel: BattlePanel) -> void:
	h._assert_hud("narrow/%s — the narrow field box" % what, panel.is_narrow())
	var size := panel.card().size
	var box_size := _field_box(panel).size
	for share in BATTLE_SHARES:
		panel.set_replay_time(panel.replay_total() * float(share))
		await h._settle()
		_assert_inside("%s at %d%%" % [what, roundi(float(share) * 100.0)], panel)
		h._assert_hud("narrow/%s — at %d%% the card and box keep their size (%s of %s) and hold their words"
				% [what, roundi(float(share) * 100.0), str(panel.card().size), str(size)],
			panel.card().size == size and _field_box(panel).size == box_size and _box_holds(panel))

func _show_battle(battle: Dictionary) -> BattlePanel:
	h._hud.update_battles([battle])
	await h._settle()
	await h._settle()
	var battles: BattleController = h._hud.battles()
	var id := int(battle[HudBattleVocab.BATTLE_ID_KEY])
	# An onlooker's battle is held and never asked: its mark's way in opens it.
	if battles.panel_for(id) == null or not battles.panel_for(id).visible:
		battles.reopen(id)
		await h._settle()
		await h._settle()
	return battles.panel_for(id)

func _clear_battles(stage: StageController) -> void:
	h._hud.update_battles([])
	h._hud.battles().reset_world_state()
	stage.reset()
	await h._settle()

func _narrow_battles(stage: StageController) -> void:
	await _clear_battles(stage)
	var band := BattleFx.with_toe(BandFx.band_fixture(), 6, 6)
	h._hud.update_band_alerts([band])
	var camp := int(band["band_id"])
	h._hud.update_overlay(StoryFx.STARTED_TURN + 1, {})

	# Settled, two turns, hundreds a side.
	var panel: BattlePanel = await _show_battle(StoryFx.huge_battle(camp))
	h._assert_hud("narrow/huge battle — the fight spans two turns", panel.is_multi_turn())
	await _assert_battle("huge battle", panel)
	panel.set_replay_time(panel.replay_total() * BATTLE_MID_SHARE)
	await h._settle()
	await h._save("stage_narrow_battle_huge_mid")
	panel.skip_replay()
	await h._settle()
	h._assert_hud("narrow/huge battle — both lines read broken at the end",
		(panel.find_child("You", true, false).find_child("Broke", true, false) as Label).text == HudCampStoryVocab.FIELD_BROKE
		and (panel.find_child("Them", true, false).find_child("Broke", true, false) as Label).text == HudCampStoryVocab.FIELD_BROKE)
	await h._save("stage_narrow_battle_huge_end")

	# The room crosses the threshold mid-replay, both ways.
	panel.restart_replay()
	panel.set_replay_time(panel.replay_total() * BATTLE_MID_SHARE)
	await h._settle()
	var at := panel.replay_time()
	await _reserve(0.0)
	h._assert_hud("narrow/battle — a wider room re-forms to the normal box, keeping the clock (%.2f)" % panel.replay_time(),
		not panel.is_narrow() and is_equal_approx(panel.replay_time(), at) and not panel.is_playing())
	var wide_min := panel.card().get_combined_minimum_size().x
	h._assert_hud("narrow/battle — the normal box fits under the threshold it gives way at (%.0f)" % wide_min,
		wide_min + 2.0 * HudBattleVocab.CARD_MARGIN <= HudCampStoryVocab.FIELD_NARROW_BELOW_ROOM)
	panel.restart_replay()
	await _reserve(StageNarrow.NARROW_LEFT_RESERVE)
	h._assert_hud("narrow/battle — the narrow room again, still playing", panel.is_narrow() and panel.is_playing())
	panel.skip_replay()
	await _clear_battles(stage)

	# Live, still being fought, with its rows and the surprise tags on the title.
	var live := StoryFx.huge_battle(camp, HudBattleVocab.OUTCOME_ONGOING)
	live[HudBattleVocab.BATTLE_SURPRISED_DEFENCE_KEY] = true
	live[HudBattleVocab.BATTLE_SURPRISED_ATTACK_KEY] = true
	for group_variant in live[HudBattleVocab.BATTLE_GROUPS_KEY]:
		(group_variant as Dictionary)[HudBattleVocab.GROUP_BROKEN_KEY] = false
	panel = await _show_battle(live)
	await _assert_battle("huge live battle", panel)
	await h._save("stage_narrow_battle_huge_live")
	await _clear_battles(stage)

	# An onlooker's, between two long-named peoples.
	FactionNames.update([{"faction": BattleFx.ONLOOKER_CAMP_FACTION, "name": LONG_CAMP_PEOPLE},
		{"faction": BattleFx.ONLOOKER_ATTACKER_FACTION, "name": LONG_ATTACKER_PEOPLE}])
	var watched := BattleFx.onlooker_camp_battle(HudBattleVocab.OUTCOME_CAMP_TAKEN)
	panel = await _show_battle(watched)
	await _assert_battle("onlooker battle", panel)
	await h._save("stage_narrow_battle_onlooker")
	await _clear_battles(stage)
	FactionNames.reset()

	# The victory choice.
	var choice = VictoryChapter.new()
	choice.h = h
	h._hud.update_overlay(VictoryChapter.TURN, {})
	h._hud.update_army(choice._units())
	h._hud.update_occupations(choice._occupation())
	panel = await _show_battle(BattleFx.unit_attacks(HudBattleVocab.OUTCOME_CAMP_TAKEN))
	panel.skip_replay()
	await h._settle()
	h._assert_hud("narrow/victory choice — the panel carries the four orders",
		panel.find_child(HudCampStoryVocab.VICTORY_BLOCK_NAME, true, false) != null)
	await _assert_battle("victory choice", panel)
	await h._save("stage_narrow_battle_victory")
	h._hud.update_occupations([])
	h._hud.update_army([])
	await _clear_battles(stage)

# ---- the camp outcome -----------------------------------------------------------------------------------------

func _camp_aftermath(stage: StageController) -> void:
	var fixtures = AftermathChapter.new()
	fixtures.h = h
	h._hud.update_overlay(AFTERMATH_TURN, {})
	var id: int = await fixtures._file([fixtures._row("camp_raided", AftermathChapter.OUR_PEOPLE,
		"Saltmarch was raided", "band=%d from=%d to=%d side=lost captives=2 food=40 took=spear:6,hide:3,flint_blank:2"
			% [AftermathChapter.OUR_CAMP, AftermathChapter.OUR_PEOPLE, AftermathChapter.RIVAL])])
	_assert_inside("camp aftermath", fixtures._panel(id))
	await h._save("stage_narrow_aftermath")
	h._hud.aftermath().reset_world_state()
	stage.reset()
	await h._settle()

# ---- the real room --------------------------------------------------------------------------------------------

func _real_room(stage: StageController) -> void:
	stage.reset()
	var canvas: Vector2i = h._canvas_size
	h._canvas_size = REAL_WINDOW
	await _reserve(BandCityPanel.PANEL_WIDTH)
	h._show_tile(BaseFx.food_tile_fixture())
	h._hud.set_detail_card_open(true)
	await h._settle()
	var room: Rect2 = stage.region().get_global_rect()
	h._assert_hud("room: 1920x1080, the band panel docked left and the card open leave %.0f (%.0f)"
			% [REAL_ROOM_WIDTH, room.size.x], is_equal_approx(room.size.x, REAL_ROOM_WIDTH))
	_stage_knowledge()
	h._hud.open_knowledge_panel()
	await h._settle()
	await h._settle()
	_assert_inside("room knowledge", _knowledge_panel())
	# A stage screen puts the panel and the card away, so the column the card held is its room too.
	var open_room: Rect2 = stage.region().get_global_rect()
	h._assert_hud("room: with the knowledge screen open the card is away and the screen has %.0f (%.0f)"
			% [REAL_OPEN_WIDTH, open_room.size.x],
		not h._hud.tile_panel.is_visible_in_tree() and is_equal_approx(open_room.size.x, REAL_OPEN_WIDTH))
	await h._save("stage_room_knowledge_list")
	await _knowledge_kit._press_tab(AREA_FOOD)
	_assert_inside("room knowledge area", _knowledge_panel())
	await h._save("stage_room_knowledge_area")
	await _knowledge_kit._press_pill(HudKnowledgeVocab.FILTER_LEARNING)
	_assert_inside("room knowledge pill", _knowledge_panel())
	await h._save("stage_room_knowledge_pill")
	await _knowledge_kit._press_node(_visible_row_key())
	_assert_inside("room knowledge reading", _knowledge_panel())
	await h._save("stage_room_knowledge_reading")
	h._hud.close_knowledge_panel()
	h._hud.knowledge_panel().reset_world_state()
	stage.reset()
	await h._settle()
	await _grant_loadout("room")
	await _take_loadout("room")
	await _room_production(stage)
	h._canvas_size = canvas
	await h._settle()

# ---- outfitting -------------------------------------------------------------------------------------------------

## The outfitting chapter's own window: the catalogues, then the band or bands.
func _loadout_fixtures():
	var fixtures = LoadoutChapter.new()
	fixtures.h = h
	h._hud.update_equipment_config(JSON.stringify(fixtures._equipment_config()))
	h._hud.update_crafting_catalogues(null, null, fixtures._recipes(), [])
	h._hud.update_opening_loadout(fixtures._campaign())
	return fixtures

func _save_loadout(tag: String, surface: String) -> void:
	await h._settle()
	await h._settle()
	h._hud.open_starting_loadout_panel()
	await h._settle()
	await h._settle()
	var panel: StartingLoadoutPanel = h._hud.starting_loadout_panel().panel()
	_assert_inside("%s %s" % [tag, surface], panel)
	await h._save("stage_%s_%s" % [tag, surface])
	var scroll := panel.find_child("LoadoutScroll", true, false) as ScrollContainer
	if scroll.get_v_scroll_bar().max_value > scroll.size.y + StageNarrow.EDGE_EPSILON:
		scroll.scroll_vertical = SCROLL_END
		await h._settle()
		_assert_inside("%s %s scrolled" % [tag, surface], panel)
		await h._save("stage_%s_%s_end" % [tag, surface])
		scroll.scroll_vertical = 0

func _grant_loadout(tag: String) -> void:
	var fixtures = _loadout_fixtures()
	h._hud.update_band_alerts([fixtures._grant_band()])
	await _save_loadout(tag, "fit_outfitting")

func _take_loadout(tag: String) -> void:
	var fixtures = _loadout_fixtures()
	h._hud.update_band_alerts([fixtures._grant_band(), fixtures._splinter_band()])
	h._hud.starting_loadout_panel().open_band(fixtures._band_id(LoadoutChapter.SPLINTER_BAND_ENTITY))
	await _save_loadout(tag, "fit_outfitting_take")
	h._assert_hud("%s/outfitting — the take window is the one up" % tag,
		h._hud.starting_loadout_panel().is_take())
	h._hud.update_band_alerts([])
	await h._settle()

# ---- production -----------------------------------------------------------------------------------------------

## A full roster on the Production tab, through the production chapter's own fixtures.
func _open_production(stage: StageController):
	stage.reset()
	var fixtures = ProductionChapter.new()
	fixtures.h = h
	fixtures._fx = CraftingFixtures.new()
	fixtures._fx.h = h
	ProductionMenu.reset_memory()
	h._hud.production().reset()
	fixtures._feed(fixtures._bands(ProductionChapter.WHOLE_PEOPLE_BANDS, true))
	h._hud.note_overlay_channel(OverlayChannels.PRODUCTION_KEY)
	await h._settle()
	await h._settle()
	await h._settle()
	return fixtures

func _close_production() -> void:
	h._hud.note_overlay_channel("")
	h._hud.update_band_alerts([])
	ProductionMenu.reset_memory()
	await h._settle()

func _assert_production(what: String) -> void:
	await h._settle()
	await h._settle()
	_assert_inside(what, h._hud.production().menu())
	var bar: Rect2 = h._hud.production().menu().bar_slot().get_global_rect()
	var strip: Control = h._hud.production().strip()
	h._assert_hud("%s: the bar asks for no more than it has (%.0f of %.0f)"
			% [what, strip.get_combined_minimum_size().x, bar.size.x],
		strip.get_combined_minimum_size().x <= bar.size.x + StageNarrow.EDGE_EPSILON)

## Press the goods heading, by a real click on its caret.
func _press_goods_head() -> void:
	var head: Control = h._hud.production().menu().head_of(HudProductionVocab.SECTION_GOODS)
	await _knowledge_kit._click(head.get_child(0) as Control)
	await h._settle()

func _first_tile() -> Control:
	for node in h._hud.production().rail().find_children("*", "Control", true, false):
		if node.has_meta(HudProductionVocab.GOODS_TILE_META) and (node as Control).is_visible_in_tree():
			return node as Control
	return null

func _narrow_production(stage: StageController) -> void:
	await _open_production(stage)
	var controller: ProductionController = h._hud.production()
	var menu: ProductionMenu = controller.menu()
	h._assert_hud("narrow/production — one column: the bench beside the folded goods strip",
		menu.one_column() and menu.bench_column().is_visible_in_tree() and not menu.goods_shown() and ProductionMenu.goods_open)
	await _assert_production("production benches")
	await h._save("stage_narrow_production_bench")
	await _press_goods_head()
	h._assert_hud("narrow/production — the caret shows the goods in the bench's place",
		menu.goods_page_open() and menu.goods_shown() and not menu.bench_column().is_visible_in_tree()
		and menu.goods_column().size.x > ProductionLayout.goods_width(true) and ProductionMenu.goods_open)
	await _assert_production("production goods")
	await h._save("stage_narrow_production_goods")
	await _press_goods_head()
	h._assert_hud("narrow/production — pressing the caret again returns to the bench",
		not menu.goods_page_open() and menu.bench_column().is_visible_in_tree() and ProductionMenu.goods_open)
	await _press_goods_head()
	var tile := _first_tile()
	var key := String(tile.get_meta(HudProductionVocab.GOODS_TILE_META))
	await _knowledge_kit._click(tile)
	await h._settle()
	h._assert_hud("narrow/production — picking `%s` returns to the bench and shows its page" % key,
		not menu.goods_page_open() and menu.bench_column().is_visible_in_tree() and controller.picked_good() == key
		and controller.good_view().is_visible_in_tree() and ProductionMenu.goods_open)
	await _assert_production("production good")
	await h._save("stage_narrow_production_good")
	await _press_goods_head()
	await _knowledge_kit._click(_first_tile())
	await h._settle()
	h._assert_hud("narrow/production — picking the open good again from the goods view still shows its page",
		controller.picked_good() == key and controller.good_view().is_visible_in_tree())
	await _press_goods_head()
	controller._on_running_out_stepped(1)
	await h._settle()
	h._assert_hud("narrow/production — the running-out stepper opens a good's page from the goods view",
		not menu.goods_page_open() and controller.picked_good() != "" and controller.good_view().is_visible_in_tree()
		and ProductionMenu.goods_open)
	await _assert_production("production running out")
	controller._on_place_opened(ProductionChapter.FIRST_ENTITY)
	await h._settle()
	await _assert_production("production place")
	await h._save("stage_narrow_production_place")
	controller._on_make_list_requested()
	await h._settle()
	await _assert_production("production make list")
	await h._save("stage_narrow_production_make")
	await _reserve(0.0)
	h._assert_hud("narrow/production — a wider room brings both columns back",
		not menu.one_column() and menu.goods_shown() and menu.bench_column().is_visible_in_tree())
	await _reserve(StageNarrow.NARROW_LEFT_RESERVE)
	h._assert_hud("narrow/production — the narrow room again holds one", menu.one_column() and not menu.goods_shown())
	await _close_production()

func _room_production(stage: StageController) -> void:
	await _open_production(stage)
	var controller: ProductionController = h._hud.production()
	h._assert_hud("room/production — two columns", not controller.menu().one_column() and controller.menu().goods_shown())
	await _assert_production("room production benches")
	await h._save("stage_room_production_bench")
	controller._on_good_picked(ProductionChapter.PICKED_GOOD)
	await _assert_production("room production good")
	await h._save("stage_room_production_good")
	await _close_production()
