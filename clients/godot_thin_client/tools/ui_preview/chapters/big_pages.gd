extends RefCounted

## THE BIG VIEWS AT THE SIZES THE GAME IS PLAYED AT: every page of each, saved as
## `big_<what>_<size>_<page>.png`, with the page's cut checked.
##
## One chapter of the `ui_preview` state walk, appended last so no existing frame moves.

const EXPECTED_CHECKPOINTS := 422

const Gather := preload("res://tools/ui_preview/chapters/job_gather.gd")
const Hunt := preload("res://tools/ui_preview/chapters/job_hunt.gd")
const Workings := preload("res://tools/ui_preview/chapters/workings.gd")
const Kinds := preload("res://tools/ui_preview/chapters/job_kind.gd")
const Orders := preload("res://tools/ui_preview/chapters/band_orders.gd")
const Stores := preload("res://tools/ui_preview/chapters/job_store.gd")
const StoreFx := preload("res://tools/ui_preview/chapters/logistics_fetch.gd")
const Roads := preload("res://tools/ui_preview/chapters/land_readouts.gd")
const DoorQ := preload("res://tools/ui_preview/door_query.gd")
const JOB_READOUTS := preload("res://tools/ui_preview/job_readouts.gd")
const Readout := preload("res://tools/ui_preview/readouts.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const ForecastFx := preload("res://tools/ui_preview/fixtures_forecast.gd")
const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

const SIZES := [Vector2i(1280, 800), Vector2i(1920, 1080), Vector2i(3840, 1050)]
const SMALLEST := Vector2i(1280, 800)
## More pages than this at the smallest size is a wasted column.
const MOST_PAGES := 2
const ORDER_KINDS := ["food", "wood"]
const TAKES := {"workers": 3, "idle_before": 1, "idle_after": 0, "losses": [
	{"kind": "scout", "before": 4, "after": 2}]}
## The px two edges that line up may differ by.
const EDGE := 1.5

var h


func run(harness) -> void:
	h = harness
	ForecastFx.install(h._hud)
	var kept: Vector2i = h._canvas_size
	UiScaler.fit_in_harness = true
	await _gather()
	await _hunt()
	await _workings()
	await _orders()
	await _stores()
	await _road()
	await _hex()
	h._hud._jobs.close()
	UiScaler.fit_in_harness = false
	h._canvas_size = kept
	UiScaler.apply()
	await h._settle()


func _gather() -> void:
	var gather = Gather.new()
	gather.h = h
	gather._knowledge()
	gather._wire()
	ForecastFx.staffing_preview_canned = TAKES
	var fresh: Dictionary = gather._wild()
	await gather._stand(gather._band(gather._near(fresh), fresh, false), fresh)
	await gather._open(fresh)
	await _open_big()
	await _shots("gather_new")
	ForecastFx.staffing_preview_canned = {}
	var tile := BaseFx.food_tile_fixture()
	await gather._stand(gather._band(gather._near(tile), tile, true, {"row": {"improvement": "cultivate"}}), tile)
	await gather._open(tile)
	await _open_big()
	await _shots("gather_building")
	gather._unwire()


func _hunt() -> void:
	var hunt = Hunt.new()
	hunt.h = h
	h._hud.update_intensification([{"faction": HudConst.PLAYER_FACTION_ID,
		"knowledges": {"herding": 1.0, "penning": 1.0}}])
	hunt._wire()
	ForecastFx.staffing_preview_canned = TAKES
	var quarry: Dictionary = hunt._herd()
	await hunt._stand(hunt._band(hunt.BAND_TILE, String(quarry["id"]), false), quarry)
	await hunt._open(quarry)
	await _open_big()
	await _shots("hunt_new")
	ForecastFx.staffing_preview_canned = {}
	var herd: Dictionary = hunt._herd()
	await hunt._stand(hunt._band(hunt.BAND_TILE, String(herd["id"]), true), herd)
	await hunt._open(herd)
	await _open_big()
	await _shots("hunt_worked")
	var pen := HerdFx.domesticated_herd_fixture()
	pen.merge({"x": hunt.BAND_TILE.x, "y": hunt.BAND_TILE.y, "keeping": hunt.KEEPING}, true)
	await hunt._stand(hunt._band(hunt.BAND_TILE, String(pen["id"]), true), pen)
	await hunt._open(pen)
	await _open_big()
	h._assert_hud("the pen has no curve to draw",
		not bool((h._hud._jobs.model()["front"]["chart"]["model"] as Dictionary).get("known", true)))
	await _shots("pen")
	hunt._unwire()


func _workings() -> void:
	var workings = Workings.new()
	workings.h = h
	h._hud.update_band_alerts([workings._working_band_fixture()])
	h._hud.update_deposit_rungs(workings._deposit_catalog())
	h._hud.update_ladder_knowledge(workings._deposit_knowledge_roster())
	h._show_tile(workings._workings_tile([workings._wood_working(workings.WOOD_OVER_CUT),
		workings._stone_working(workings.STONE_TAKE)]))
	await h._settle()
	await workings._open_job(workings._wood_working(workings.WOOD_OVER_CUT))
	await _open_big()
	await _shots("wood_running")
	h._hud._jobs.close()
	h._hud.update_band_alerts([workings._band_at_the_working()])
	h._show_tile(workings._workings_tile([workings._idle_stone_working()]))
	await h._settle()
	h._hud._compose.set_deposit_max(workings.FRESH_STONE_CUTTERS)
	await workings._open_job(workings._idle_stone_working())
	await _open_big()
	await _shots("stone_new")


func _orders() -> void:
	var kinds = Kinds.new()
	kinds.h = h
	kinds._workings = Workings.new()
	kinds._workings.h = h
	kinds._orders = Orders.new()
	kinds._orders.h = h
	kinds._orders._workings = kinds._workings
	# An order's job opens on its band's hex, which the map has to be asked for.
	h._hud.alert_focus_requested.connect(kinds._on_focus)
	for kind: String in ORDER_KINDS:
		var band: Dictionary = kinds._band()
		await kinds._stand(band)
		await kinds._open(band, kind)
		await _open_big()
		var view: BigView = h._hud._jobs.view
		var front := view.get_node("Front")
		var run_by := JOB_READOUTS.run_by(view)
		h._assert_hud("the %s order: `Run by` and `Priority` are spinners on page one" % kind,
			run_by != null and front.is_ancestor_of(run_by) and front.find_child(Job.PRIORITY, true, false) != null
			and view.page() == 0)
		await _shots("order_%s" % kind)
	h._hud.alert_focus_requested.disconnect(kinds._on_focus)


func _stores() -> void:
	var stores = Stores.new()
	stores.h = h
	stores._fx = StoreFx.new()
	stores._fx.h = h
	h._hud._jobs.close()
	stores._set_catalog(false)
	var fx = stores._fx
	await stores._stand([fx._ashfell(fx._refs()), fx._neighbour()], [fx._house({})])
	await stores._open_big()
	await _shots("store")
	await stores._stand([fx._ashfell([]), fx._neighbour()], [])
	await stores._open_big()
	await _shots("store_new")
	h._hud._jobs.close()
	h._hud.update_tile_improvements([])


func _road() -> void:
	var roads = Roads.new()
	roads.h = h
	h._hud.update_route_rungs(roads._route_rung_catalog())
	h._show_tile(roads._road_tile_fixture(roads._road_fixture(HudRouteVocab.RUNG_KEY_DIRT_ROAD, 1.0, 2.0,
		0.5, 2, 3, true, 0.5, 6, roads._road_keeper_band())))
	await h._settle()
	h._assert_hud("the road's job opens from its card row", DoorQ.press(h._hud, HudRouteVocab.ROAD_ROW))
	await h._settle()
	await _open_big()
	await _shots("road")


func _hex() -> void:
	h._hud._jobs.close()
	var gather = Gather.new()
	gather.h = h
	var tile: Dictionary = gather._wild()
	await gather._stand(gather._band(gather._near(tile), tile, true), tile)
	await Readout.open_about(h)
	await _shots("hex")


func _open_big() -> void:
	h._hud._jobs.open_big()
	await h._settle()


## Every page of the open view at every size.
func _shots(what: String) -> void:
	var view: BigView = h._hud._jobs.view
	for size: Vector2i in SIZES:
		h._canvas_size = size
		await h._settle()
		UiScaler.apply()
		await h._settle()
		await h._settle()
		view.to_top()
		await h._settle()
		var tall := view.size.y
		_assert_edges(view, what, size)
		_assert_right_half(view, what, size)
		_assert_heading_and_foot(view, what, size)
		for page in view.pages():
			await h._save("big_%s_%dx%d_%d" % [what, size.x, size.y, page + 1])
			h._assert_hud("%s at %d, page %d is drawn" % [what, size.x, page + 1],
				not JOB_READOUTS.drawn(view).is_empty())
			h._assert_hud("%s at %d, page %d: the view is as tall as on page 1 (%.0f, %.0f)" % [what, size.x,
				page + 1, view.size.y, tall], is_equal_approx(view.size.y, tall))
			view.turn(1)
			await h._settle()
		if size == SMALLEST:
			h._assert_hud("%s at %d takes %d pages at most (%d)" % [what, size.x, MOST_PAGES, view.pages()],
				view.pages() <= MOST_PAGES)
		view.turn(-view.pages())
		await h._settle()


## The quiet words stay inside the view, and the foot's reason keeps clear of the pager.
func _assert_heading_and_foot(view: BigView, what: String, size: Vector2i) -> void:
	var end := view.get_global_rect().end.x
	var quiet := view.get_node("Quiet") as Container
	h._assert_hud("%s at %d: every quiet word is inside the view" % [what, size.x], quiet.get_children().all(
		func(word: Control) -> bool: return word.get_global_rect().end.x <= end + EDGE))
	var pager := view.get_node("Pager") as Control
	var why: Control = null
	for child: Node in view.get_children():
		if child is Label and (child as Label).vertical_alignment == VERTICAL_ALIGNMENT_CENTER:
			why = child as Control
	# Asserted with or without a reason, so the count of claims does not turn on what the walk left behind.
	var shared := pager.is_visible_in_tree() and why != null and why.is_visible_in_tree()
	h._assert_hud("%s at %d: the foot's reason starts after the pager" % [what, size.x],
		not shared or why.get_global_rect().position.x >= pager.get_global_rect().position.x
			+ pager.get_combined_minimum_size().x)


## A job's page one leaves no half empty: something is drawn on the right below its first line.
func _assert_right_half(view: BigView, what: String, size: Vector2i) -> void:
	if not view.model().has("front"):
		return
	var front := view.get_node("Front") as BigFront
	var under: Array = [front.extra, front.below, front.find_child("Chart", true, false)]
	h._assert_hud("%s at %d: page one's right half is filled" % [what, size.x], under.any(
		func(part: Control) -> bool: return part.is_visible_in_tree() and part.size.y > 0.0))


## Page one's spinners start where their labels do, and `Take` and `Leave standing` share one line
## beside the chart.
func _assert_edges(view: BigView, what: String, size: Vector2i) -> void:
	if not view.model().has("front"):
		return
	var front := view.get_node("Front")
	var chart := front.find_child("Chart", true, false) as Control
	if chart.is_visible_in_tree():
		var close_end := (view.get_node("Close") as Control).get_global_rect().end.x
		h._assert_hud("%s at %d: the chart ends inside the close mark's edge (%.0f, %.0f)" % [what, size.x,
			chart.get_global_rect().end.x, close_end], chart.get_global_rect().end.x <= close_end + EDGE)
	var take: Label = null
	for label: Node in front.find_children("*", "Label", true, false):
		if (label as Label).text == Job.TAKE_LABEL and (label as Label).is_visible_in_tree():
			take = label as Label
	for label: Node in front.find_children("*", "Label", true, false):
		var words := label as Label
		if words.text == Job.LEAVE_TITLE and take != null:
			var stepper := words.get_parent().get_child(1) as LookStyle.LookStepper
			var raise_end := stepper.raise_button.get_global_rect().end.x
			var left_of := chart.get_global_rect().position.x if chart.is_visible_in_tree() else INF
			h._assert_hud("%s at %d: Leave standing stands on Take's line, left of the chart (%.0f, %.0f, %.0f, %.0f)"
				% [what, size.x, take.global_position.y, words.global_position.y, raise_end, left_of],
				absf(take.global_position.y - words.global_position.y) <= EDGE and raise_end <= left_of
				and absf(words.global_position.x - stepper.lower_button.global_position.x) <= EDGE)
		elif words.text in [Job.TAKE_LABEL, Job.PRIORITY, Job.KIT]:
			var arrow := words.get_parent().get_child(1).get_child(0) as Control
			h._assert_hud("%s at %d: %s starts where its spinner does" % [what, size.x, words.text],
				absf(words.get_global_rect().position.x - arrow.get_global_rect().position.x) <= EDGE)
