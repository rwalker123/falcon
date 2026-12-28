extends RefCounted

## A NARROW STAGE (`docs/plan_panel_stage.md`): the band panel docked left at its wide width and the right column leave a
## stage far narrower than any surface's nominal width. **A stage surface is never wider than the stage**: each one is
## opened here in that room and must lie inside the stage's region on both edges, with its body still scrolling when it
## is taller than the room.
##
## **WHAT IS DRAWN IS JUDGED, NOT THE NODE HANDED OVER** (`_assert_inside`): a surface's outer panel has its size
## assigned, so the `PanelContainer` inside it can grow past the room while the outer rect still fits.
##
## The staged states of the knowledge screen and the outfitting card, and their real-room pass, are `stage_fit.gd`.
##
## One chapter of the `ui_preview` state walk; **the order is load-bearing** (`test-harnesses.md`).

## The checkpoints this chapter owes the walk (see `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 46
## A scroll offset past the bench, so the ledger fills the view (the scroll clamps it to its end).
const LEDGER_SCROLL_TARGET := 100000

const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const DocksLegend := preload("res://tools/ui_preview/chapters/docks_legend.gd")
const StoryFx := preload("res://tools/ui_preview/chapters/camp_story_fixtures.gd")
const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const OpeningCard := preload("res://tools/ui_preview/chapters/opening_card.gd")
const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")

## The id and depth of the left strip the band panel docked wide would reserve: the stage that is left is about 590px,
## against nominal widths of 560 to 960.
const NARROW_RESERVER := &"narrow_stage_probe"
const NARROW_LEFT_RESERVE := 640.0
## Pixels of rounding slack on the containment claims.
const EDGE_EPSILON := 0.5
## The widest the narrowed stage may be for the precondition to mean anything (the widest nominal surface is 960).
const NARROW_STAGE_CEILING := 700.0
var h
func run(harness) -> void:
	h = harness
	var stage: StageController = h._hud.stage()
	stage.reset()
	h._hud._targeting.cancel_active_targeting()
	h._hud.update_pending_forks([])
	h._hud.update_battles([])
	MAIN_SCRIPT.push_hud_strip(h._hud, NARROW_RESERVER, SIDE_LEFT, NARROW_LEFT_RESERVE, false)
	await h._settle()
	var room: Rect2 = stage.region().get_global_rect()
	h._assert_hud("narrow: the stage is narrower than any nominal surface width (%.0f)" % room.size.x,
		room.size.x < NARROW_STAGE_CEILING and room.size.x > 0.0)
	await _knowledge(stage)
	await _fork(stage)
	await _camp_cards(stage)
	await _battle_and_picker(stage)
	await _army(stage)
	await _opening_and_loadout(stage)
	stage.reset()
	h._hud.update_pending_forks([])
	MAIN_SCRIPT.push_hud_strip(h._hud, NARROW_RESERVER, SIDE_LEFT, 0.0, false)
	await h._settle()

func _assert_inside(what: String, card: Control) -> void:
	assert_inside(h, what, card)

## What the surface DRAWS lies inside the stage's region on both edges, and no scroll holds content wider than itself.
## Static so `stage_fit.gd` reuses it.
static func assert_inside(harness, what: String, card: Control) -> void:
	var room: Rect2 = harness._hud.stage().region().get_global_rect()
	assert_strip_and_clear(harness, what, card)
	var span := Vector2(INF, -INF)
	var wide: Array[String] = []
	if card != null:
		span = _drawn_span(card, span, wide, true)
	harness._assert_hud("narrow/%s: inside the stage on both edges (drawn %.0f..%.0f, stage %.0f..%.0f)"
			% [what, span.x, span.y, room.position.x, room.end.x],
		span.y > span.x and span.x >= room.position.x - EDGE_EPSILON
		and span.y <= room.end.x + EDGE_EPSILON)
	harness._assert_hud("narrow/%s: no scroll holds content wider than itself %s" % [what, str(wide)],
		card != null and wide.is_empty())

## The leftmost and rightmost drawn edges under `node`. A `ScrollContainer` or a clipping node bounds what is below
## it, so only its own rect counts from there down (`edges` false); the scrolls below are still checked.
static func _drawn_span(node: Control, span: Vector2, wide: Array[String], edges: bool) -> Vector2:
	if not node.is_visible_in_tree():
		return span
	if edges:
		var rect := node.get_global_rect()
		span = Vector2(minf(span.x, rect.position.x), maxf(span.y, rect.end.x))
	var scroll := node as ScrollContainer
	if scroll != null and scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED:
		for child in scroll.get_children():
			var content := child as Control
			if content != null and content.visible and content.size.x > scroll.size.x + EDGE_EPSILON:
				wide.append("%s %.0f in %.0f" % [scroll.name, content.size.x, scroll.size.x])
	var below := edges and scroll == null and not node.clip_contents
	for child in node.get_children():
		if child is Control:
			span = _drawn_span(child as Control, span, wide, below)
	return span

func _knowledge(stage: StageController) -> void:
	h._hud.open_knowledge_panel()
	await h._settle()
	await h._settle()
	_assert_inside("knowledge", h._hud.knowledge_panel().panel())
	await h._save("stage_narrow_knowledge")
	h._hud.close_knowledge_panel()
	await h._settle()

func _fork(stage: StageController) -> void:
	var orb: TurnOrbController = h._hud.turn_orb_controller()
	h._hud.update_pending_forks([])
	h._hud.update_pending_forks(DocksLegend.new()._pending_forks_fixture())
	await h._settle()
	await h._settle()
	_assert_inside("fork", orb._fork_panel._card)
	await h._save("stage_narrow_fork")
	stage.reset()
	h._hud.update_pending_forks([])
	await h._settle()

func _camp_cards(stage: StageController) -> void:
	var camp: Dictionary = StoryFx.camp()
	var band_id := int(camp["band_id"])
	var story: CampStoryController = h._hud.camp_story()
	story.reset_world_state()
	h._hud.update_band_alerts([camp])
	h._hud.update_army(StoryFx.units(band_id, StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false, "home"))
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 3, false))
	await h._settle()
	await h._settle()
	_assert_inside("camp warning", story.threat_card())
	await h._save("stage_narrow_camp_warning")
	h._hud.update_sighted_armies(StoryFx.sighted(band_id, 1, true))
	await h._settle()
	await h._settle()
	_assert_inside("camp gates", story.threat_card())
	await h._save("stage_narrow_camp_gates")
	h._hud.update_sighted_armies([])
	await h._settle()
	h._hud.update_battles([StoryFx.battle(band_id, HudBattleVocab.OUTCOME_CAMP_TAKEN, StoryFx.ROUND_COUNT)])
	await h._settle()
	await h._settle()
	h._hud.battles().battle_panel().skip_replay()
	await h._settle()
	_assert_inside("settled battle", h._hud.battles().battle_panel())
	h._hud.battles().reset_world_state()
	stage.reset()
	story.reset_world_state()
	await h._settle()

func _battle_and_picker(stage: StageController) -> void:
	var band := BattleFx.with_toe(BandFx.band_fixture(), 6, 6)
	h._hud.update_band_alerts([band])
	var camp := int(band["band_id"])
	h._hud.update_battles([BattleFx.battle(camp, HudBattleVocab.OUTCOME_ONGOING, HudBattleVocab.ORDER_HOLD, true, true)])
	await h._settle()
	await h._settle()
	_assert_inside("battle", h._hud.battles().battle_panel())
	await h._save("stage_narrow_battle")
	h._hud.battles().close_battle_panel()
	h._hud.update_battles([])
	await h._settle()
	stage.reset()
	await h._settle()

## The order of battle in the narrow room: its card inside the stage on both edges (the chart yields, the detail column
## keeps its width, the top bar scrolls sideways).
func _army(stage: StageController) -> void:
	h._hud.update_army(ArmyFx.marching())
	h._hud.order_of_battle().open_view(ArmyFx.HOME)
	await h._settle()
	await h._settle()
	var view: OrderOfBattleView = h._hud.order_of_battle().view_node()
	_assert_inside("order of battle", view.card())
	h._assert_hud("narrow/order of battle: the detail column keeps its fixed width",
		is_equal_approx(view.find_child("DetailScroll", true, false).size.x, HudArmyVocab.DETAIL_COLUMN_WIDTH))
	await h._save("stage_narrow_oob")
	h._hud.order_of_battle().close()
	h._hud.update_army([])
	stage.reset()
	await h._settle()

func _opening_and_loadout(stage: StageController) -> void:
	var opening = OpeningCard.new()
	opening.h = h
	opening._new_world()
	h._hud.update_band_alerts([opening._grant_band(true)])
	h._hud.ingest_command_events(opening._opening_events())
	await h._settle()
	await h._settle()
	_assert_inside("opening card", h._hud.opening_card().panel()._card)
	await h._save("stage_narrow_opening")
	h._hud.dismiss_opening_card()
	await h._settle()
	await h._settle()
	_assert_inside("outfitting", h._hud.starting_loadout_panel().panel())
	await h._save("stage_narrow_outfitting")

## The strip lies inside the stage rect on both edges, and neither it nor the surface overlaps the Telling card
## ("At the fire"). Static so the main stage chapter reuses it.
static func assert_strip_and_clear(harness, what: String, card: Control) -> void:
	var stage: StageController = harness._hud.stage()
	var strip := stage.strip()
	var bounds: Rect2 = stage.stage_rect()
	var strip_rect := strip.get_global_rect()
	harness._assert_hud("stage/%s: the strip lies inside the stage on both edges (strip %.0f..%.0f, stage %.0f..%.0f)"
			% [what, strip_rect.position.x, strip_rect.end.x, bounds.position.x, bounds.end.x],
		strip.visible and strip_rect.position.x >= bounds.position.x - EDGE_EPSILON
		and strip_rect.end.x <= bounds.end.x + EDGE_EPSILON)
	var telling: Control = harness._hud.telling_panel
	var telling_rect := telling.get_global_rect() if telling != null and telling.is_visible_in_tree() else Rect2()
	var card_rect := card.get_global_rect() if card != null else Rect2()
	harness._assert_hud("stage/%s: neither the strip nor the surface overlaps the At the fire card" % what,
		not strip_rect.intersects(telling_rect) and not card_rect.intersects(telling_rect))
