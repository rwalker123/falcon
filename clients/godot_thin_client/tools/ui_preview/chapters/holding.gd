extends RefCounted

## **A PRESS CHANGES WORDS AND PICTURES, NEVER A PLACE.** Each kind of job, its small row and its large
## view: every spin pressed to both ends and back, and every rect compared with the one before the press.
## The jobs are stood up by the chapters that own them.

const Hunt := preload("res://tools/ui_preview/chapters/job_hunt.gd")
const Gather := preload("res://tools/ui_preview/chapters/job_gather.gd")
const Store := preload("res://tools/ui_preview/chapters/job_store.gd")
const Road := preload("res://tools/ui_preview/chapters/job_road.gd")
const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const Kind := preload("res://tools/ui_preview/chapters/job_kind.gd")
const LandReadouts := preload("res://tools/ui_preview/chapters/land_readouts.gd")
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")
const ForecastFx := preload("res://tools/ui_preview/fixtures_forecast.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")

const EXPECTED_CHECKPOINTS := 45
## Crews a snapshot brings, and longer than the engine waits before a hover.
const HANDS: Array[int] = [0, 1, 2, 3, 400]
const HOVER_WAIT := 1.2
const CANVASES: Array[Vector2i] = [Vector2i(1280, 800), Vector2i(1920, 1080), Vector2i(3840, 1050)]
## More presses one way than any spin has steps.
const PRESSES := 6
const SHIFT := 0.5

var h
## How many presses changed something, over the whole chapter.
var _presses := 0


func run(harness) -> void:
	h = harness
	for child in h.get_children():
		if child is BandCityPanel:
			child.queue_free()
	await h.get_tree().process_frame
	h._hud.turn_orb._close_popover()
	for canvas: Vector2i in CANVASES:
		h._canvas_size = canvas
		await h._ensure_canvas()
		await _hunt(canvas)
		await _gather(canvas)
		await _order(canvas)
		await _road(canvas)
		await _store(canvas)
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()
	await _turns_and_hovers()
	h._hud._jobs.close()
	h._hud.release_selection()
	await h._settle()


# ---- the subjects -------------------------------------------------------------

func _hunt(canvas: Vector2i) -> void:
	var owner = Hunt.new()
	owner.h = h
	ForecastFx.install(h._hud)
	h._hud.update_intensification([{"faction": HudConst.PLAYER_FACTION_ID,
		"knowledges": {"herding": 1.0, "penning": 1.0}}])
	var herd: Dictionary = owner._herd()
	await owner._stand(owner._band(owner.BAND_TILE, String(herd["id"]), false), herd)
	await owner._open(herd)
	await _both("%s a wild herd" % canvas.x, canvas)
	var pen := HerdFx.unfoddered_pen_herd_fixture()
	var penned: Dictionary = owner._herd()
	penned.merge(pen, true)
	penned.merge({"x": owner.BAND_TILE.x, "y": owner.BAND_TILE.y}, true)
	await owner._stand(owner._band(owner.BAND_TILE, String(penned["id"]), true), penned)
	await owner._open(penned)
	await _both("%s a penned herd" % canvas.x, canvas)


func _gather(canvas: Vector2i) -> void:
	var owner = Gather.new()
	owner.h = h
	owner._knowledge()
	var tile: Dictionary = owner._wild()
	await owner._stand(owner._band(owner._near(tile), tile, true), tile)
	await owner._open(tile)
	await _both("%s a patch" % canvas.x, canvas)


func _order(canvas: Vector2i) -> void:
	var owner = Kind.new()
	owner.h = h
	owner._workings = Kind.WorkingsCh.new()
	owner._orders = Kind.OrdersCh.new()
	owner._orders.h = h
	owner._orders._workings = owner._workings
	h._hud.update_deposit_rungs(owner._workings._deposit_catalog())
	h._hud.update_ladder_knowledge(owner._workings._deposit_knowledge_roster())
	var band: Dictionary = owner._band()
	await owner._stand(band)
	await owner._open(band, "wood")
	await _both("%s an order" % canvas.x, canvas)
	var working: Dictionary = owner._workings._wood_working(owner._workings.WOOD_OVER_CUT)
	await owner._open_dig(band, working)
	await _both("%s a deposit" % canvas.x, canvas)
	h._hud.update_deposits([])


func _road(canvas: Vector2i) -> void:
	var owner = Road.new()
	owner.h = h
	owner._land = LandReadouts.new()
	owner._land.h = h
	h._hud.update_route_rungs(owner._land._route_rung_catalog())
	h._hud.update_intensification([{"faction": 0, "knowledges": {
		HudFloraVocab.KNOWLEDGE_TRACK_ROADBUILDING: 1.0, HudFloraVocab.KNOWLEDGE_TRACK_PAVING: 1.0}}])
	h._hud.update_band_alerts(owner._bands())
	await owner._open(owner._road(HudRouteVocab.RUNG_KEY_DIRT_ROAD, 1.0))
	await _both("%s a road" % canvas.x, canvas)
	h._hud._band_labor.set_roads([])


func _store(canvas: Vector2i) -> void:
	var owner = Store.new()
	owner.h = h
	owner._fx = Store.Fx.new()
	owner._fx.h = h
	owner._set_catalog(false)
	var bands: Array = [owner._fx._ashfell(owner._fx._refs()), owner._fx._neighbour()]
	await owner._stand(bands, [owner._fx._house()])
	await owner._open()
	await _both("%s a store" % canvas.x, canvas)
	h._hud.update_tile_improvements([])


## Snapshots bring other crews, and a pointer rests on an arrow.
func _turns_and_hovers() -> void:
	var owner = Hunt.new()
	owner.h = h
	ForecastFx.install(h._hud)
	var herd: Dictionary = owner._herd()
	var id := String(herd["id"])
	await owner._stand(owner._band(owner.BAND_TILE, id, true), herd)
	await owner._open(herd)
	await h._settle()
	await _take_pictures()
	var first := _row_rects()
	var moved: Array = []
	for hands: int in HANDS:
		var band: Dictionary = owner._band(owner.BAND_TILE, id, true, {"row": {"workers": hands}})
		h._hud.update_band_alerts([band])
		await h._settle()
		await h._settle()
		var now := _row_rects()
		for key: String in first:
			if not now.has(key) or not _same(first[key], now[key]):
				moved.append("%s at %d hands: %s -> %s" % [key, hands, first[key], now.get(key)])
	h._assert_hud("turns bringing %s hands move nothing %s" % [HANDS, moved.slice(0, 3)],
		h._hud._jobs.is_open() and moved.is_empty())
	var row := _row()
	var said := PackedStringArray()
	for part_id: String in row.shown_parts():
		said.append(row.part(part_id).said())
	var shown := " ".join(said).to_lower()
	var repeats: Array = []
	var arrow: Button = null
	for part_id: String in row.shown_parts():
		var part: JobRow.Part = row.part(part_id)
		for control: Control in [part] + part.find_children("*", "Button", true, false):
			for line: String in control.tooltip_text.split("\n", false):
				if shown.contains(line.strip_edges().trim_suffix(".").to_lower()):
					repeats.append([part_id, line])
				elif arrow == null and control is Button and control.visible:
					arrow = control as Button
	h._assert_hud("no hover says what the row already shows %s" % [repeats], repeats.is_empty())
	var popup: PopupPanel = null
	if arrow != null:
		var at := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(),
			arrow.get_global_rect().get_center())
		InputProbe.hover(h.get_viewport(), at)
		# By the clock, since the engine's own wait does not run on the harness's frames.
		var until := Time.get_ticks_msec() + int(HOVER_WAIT * 1000.0)
		while popup == null and Time.get_ticks_msec() < until:
			await h._settle()
			for node: Node in h.get_tree().root.find_children("*", "PopupPanel", true, false):
				if (node as PopupPanel).visible and (node as PopupPanel).theme_type_variation == &"TooltipPanel":
					popup = node
	var bottom := -1 if popup == null else popup.position.y + popup.size.y
	h._assert_hud("a hover's box opens above the row (%d over %d)" % [bottom, int(row.global_position.y)],
		popup != null and bottom <= int(row.global_position.y))
	InputProbe.hover(h.get_viewport(), Vector2.ZERO)
	await h._settle()


## The row before and after a press on Take.
func _take_pictures() -> void:
	await h._save("holding_take_before")
	var row := _row()
	for id: String in row.shown_parts():
		var spin := row.part(id) as JobRow.Spin
		if spin == null or not spin.said().contains(Job.TAKE_LABEL):
			continue
		for arrow: Button in [spin.raise, spin.lower]:
			if arrow.visible and not arrow.disabled:
				arrow.pressed.emit()
				await h._settle()
				await h._settle()
				await h._save("holding_take_after")
				return


# ---- pressing -----------------------------------------------------------------

## The small row, then the large view.
func _both(label: String, canvas: Vector2i) -> void:
	await h._settle()
	if not h._hud._jobs.is_open():
		h._assert_hud("%s: its job is open" % label, false)
		return
	if not h._hud._jobs.is_big_open():
		await _pressed("%s row" % label, _row_arrows, _row_rects)
		h._hud._jobs.open_big()
		await h._settle()
		await h._settle()
		await h._settle()
	await _pressed("%s large" % label, _big_arrows, _big_rects)
	h._hud._jobs.close()
	await h._settle()


## Every arrow up first, then down, each pressed until it gives no more.
func _pressed(label: String, arrows: Callable, rects: Callable) -> void:
	var first: Dictionary = rects.call()
	var moved: Array = []
	var pressed := 0
	var count: int = (arrows.call() as Array).size()
	for index in count:
		for step in PRESSES:
			var found: Array = arrows.call()
			if index >= found.size() or (found[index] as Button).disabled:
				break
			var button: Button = found[index]
			var before: Dictionary = rects.call()
			button.pressed.emit()
			await h._settle()
			await h._settle()
			pressed += 1
			var after: Dictionary = rects.call()
			for id: String in before:
				if not after.has(id) or not _same(before[id], after[id]):
					moved.append("%s after %d/%d: %s %s -> %s" % [id, index, step, id, before[id],
						after.get(id)])
			if not moved.is_empty():
				break
		if not moved.is_empty():
			break
	_presses += pressed
	h._assert_hud("%s: %d presses move nothing of %d things %s" % [label, pressed, first.size(),
		moved.slice(0, 3)], moved.is_empty())


func _same(a: Variant, b: Variant) -> bool:
	if a is Rect2:
		return (a as Rect2).position.distance_to((b as Rect2).position) <= SHIFT \
			and (a as Rect2).size.distance_to((b as Rect2).size) <= SHIFT
	return a == b


func _row() -> JobRow:
	return h._hud._landpanel.view.find_child("Content", true, false).find_child("JobRow", true, false) as JobRow


func _row_arrows() -> Array:
	var out: Array = []
	var row := _row()
	if row == null:
		return out
	for id: String in row.shown_parts():
		var part: JobRow.Part = row.part(id)
		if part is JobRow.Spin:
			for arrow: Button in [(part as JobRow.Spin).raise, (part as JobRow.Spin).lower]:
				if arrow.visible:
					out.append(arrow)
	return out


func _row_rects() -> Dictionary:
	var out := {"panel": h._hud.screen_layout().rect(ScreenLayout.PANEL)}
	var row := _row()
	if row == null:
		return out
	out["shown"] = row.shown_parts()
	for id: String in row.shown_parts():
		out[id] = row.part(id).get_global_rect()
	return out


func _big_arrows() -> Array:
	var view: BigView = h._hud._jobs.view
	var front := view.find_child("Front", true, false) as Control
	var out: Array = []
	if front == null:
		return out
	for button: Button in front.find_children("*", "Button", true, false):
		if not button.is_queued_for_deletion() and button.is_visible_in_tree() \
				and (String(button.name).begins_with("Next") or String(button.name).begins_with("Previous")
					or [LookStyle.NEXT_GLYPH, LookStyle.PREV_GLYPH, "+", "−"].has(button.text)):
			out.append(button)
	return out


func _big_rects() -> Dictionary:
	var view: BigView = h._hud._jobs.view
	var out := {"view": view.get_global_rect(), "pages": view.pages()}
	var go := view.find_child("Go", true, false) as Button
	if go != null and go.is_visible_in_tree():
		out["go"] = go.get_global_rect()
	var index := 0
	for arrow: Button in _big_arrows():
		out["arrow%d" % index] = arrow.get_global_rect()
		index += 1
	return out
