extends RefCounted

## THE BIG VIEWS AT THE SIZES THE GAME IS PLAYED AT: every page of each, saved as
## `big_<what>_<size>_<page>.png`, with the page's cut checked.
##
## One chapter of the `ui_preview` state walk, appended last so no existing frame moves.

const EXPECTED_CHECKPOINTS := 212

const Gather := preload("res://tools/ui_preview/chapters/job_gather.gd")
const Hunt := preload("res://tools/ui_preview/chapters/job_hunt.gd")
const Workings := preload("res://tools/ui_preview/chapters/workings.gd")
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


## Page one's spinners start where their labels do, and `Leave standing` ends where the chart does.
func _assert_edges(view: BigView, what: String, size: Vector2i) -> void:
	if not view.model().has("front"):
		return
	var front := view.get_node("Front")
	var chart := front.find_child("Chart", true, false) as Control
	if chart.is_visible_in_tree():
		var close_end := (view.get_node("Close") as Control).get_global_rect().end.x
		h._assert_hud("%s at %d: the chart ends inside the close mark's edge (%.0f, %.0f)" % [what, size.x,
			chart.get_global_rect().end.x, close_end], chart.get_global_rect().end.x <= close_end + EDGE)
	for label: Node in front.find_children("*", "Label", true, false):
		var words := label as Label
		if words.text == Job.LEAVE_TITLE and chart.is_visible_in_tree():
			var box := words.get_parent() as Control
			var raise_end := (box.get_child(1) as LookStyle.LookStepper).raise_button.get_global_rect().end.x
			h._assert_hud("%s at %d: Leave standing ends with the chart (%.0f, %.0f, %.0f)" % [what, size.x,
				words.get_global_rect().end.x, raise_end, chart.get_global_rect().end.x],
				absf(words.get_global_rect().end.x - chart.get_global_rect().end.x) <= EDGE
				and absf(raise_end - chart.get_global_rect().end.x) <= EDGE)
		elif words.text in [Job.TAKE_LABEL, Job.PRIORITY]:
			var arrow := words.get_parent().get_child(1).get_child(0) as Control
			h._assert_hud("%s at %d: %s starts where its spinner does" % [what, size.x, words.text],
				absf(words.get_global_rect().position.x - arrow.get_global_rect().position.x) <= EDGE)
