extends RefCounted

## **A PRESS CHANGES WORDS AND PICTURES, NEVER A PLACE.** Each kind of job, its small row and its large
## view: every spin pressed to both ends and back, and every rect compared with the one before the press.
## The jobs are stood up by the chapters that own them.

const Hunt := preload("res://tools/ui_preview/chapters/job_hunt.gd")
const Gather := preload("res://tools/ui_preview/chapters/job_gather.gd")
const Store := preload("res://tools/ui_preview/chapters/job_store.gd")
const Road := preload("res://tools/ui_preview/chapters/job_road.gd")
const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const Job_readouts := preload("res://tools/ui_preview/job_readouts.gd")
const Kind := preload("res://tools/ui_preview/chapters/job_kind.gd")
const LandReadouts := preload("res://tools/ui_preview/chapters/land_readouts.gd")
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")
const ForecastFx := preload("res://tools/ui_preview/fixtures_forecast.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")

## Ten bands, and how far each camps; the order `From` steps them in.
const FROM_NAMES: Array[String] = ["Ashfell", "Brookfell", "Cairn", "Dunmore", "Elmwick", "Fernley", "Greyfen",
	"Hollin", "Ivel", "Juniper"]
const FROM_AWAY: Array[int] = [0, 3, 1, 5, 2, 7, 2, 6, 4, 8]
const FROM_ORDER: Array[String] = ["Ashfell", "Cairn", "Elmwick", "Greyfen", "Brookfell", "Ivel", "Dunmore",
	"Hollin", "Fernley", "Juniper"]
const EXPECTED_CHECKPOINTS := 215
## Crews a snapshot brings, and longer than the engine waits before a hover.
## The bands a large view offers by name.
const BAND_LINKS: Array[String] = ["Ashfell", "Thornhollow", "Pinewold", "Greyfen"]
const HANDS: Array[int] = [0, 1, 2, 3, 400]
const HOVER_WAIT := 1.2
const CANVASES: Array[Vector2i] = [Vector2i(1280, 800), Vector2i(1920, 1080), Vector2i(3840, 1050)]
## More presses one way than any spin has steps.
const PRESSES := 6
const SHIFT := 0.5
const HERE_HEAD := 8
const MOST_HEAD := 13
## 80% of the thirteen, in whole animals.
const GENTLY_STANDING := 10
const IDLE_HANDS := 120
## A stock this share of what the ground holds is under what Best leaves.
const THIN_STOCK := 0.3
const SENT := 3
const TAKE_BEST := "Best"
const TAKE_GENTLY := "Gently"

var h
## How many presses changed something, over the whole chapter.
var _presses := 0
## How many large views had room to fade in.
var _faded := 0


func run(harness) -> void:
	h = harness
	for child in h.get_children():
		if child is BandCityPanel:
			child.queue_free()
	await h.get_tree().process_frame
	# A dock an earlier chapter stood up reserves no room here.
	h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", SIDE_BOTTOM, 0.0, false)
	h._hud.turn_orb._close_popover()
	for canvas: Vector2i in CANVASES:
		h._canvas_size = canvas
		await h._ensure_canvas()
		await _hunt(canvas)
		await _gather(canvas)
		await _order(canvas)
		await _road(canvas)
		await _store(canvas)
		await _too_few_here(canvas)
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()
	h._assert_hud("large views fade in where there is room (%d)" % _faded, _faded > 0)
	await _measures_afresh()
	await _other_reasons()
	await _every_way_in()
	for canvas: Vector2i in CANVASES:
		h._canvas_size = canvas
		await h._ensure_canvas()
		await _from_rule(canvas.x)
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()
	await _turns_and_hovers()
	await _under_a_dock()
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
	h._hud.show_unit_selection(band)
	await h._settle()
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
	await owner._open(owner._road(HudRouteVocab.RUNG_KEY_DIRT_ROAD, 1.0, owner.NEAR_ID))
	await _both("%s a road" % canvas.x, canvas, true)
	h._hud._band_labor.set_roads([])


func _store(canvas: Vector2i) -> void:
	var owner = Store.new()
	owner.h = h
	owner._fx = Store.Fx.new()
	owner._fx.h = h
	owner._set_catalog(false)
	var bands: Array = [owner._fx._ashfell(owner._fx._refs(), true, true), owner._fx._neighbour()]
	await owner._stand(bands, [owner._fx._house()])
	await owner._open()
	await _both("%s a store to keep" % canvas.x, canvas, true)
	await owner._stand(bands, [owner._fx._full_store()])
	await owner._open()
	await _settle_then_large("%s a store's goals" % canvas.x, canvas)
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
	await _hovers_clear_the_heading()


## Every hover the row opens stands clear of `Stop` and `✕` over it.
func _hovers_clear_the_heading() -> void:
	var row := _row()
	var held: Array[Rect2] = []
	for button: BaseButton in row.get_parent().find_children("*", "BaseButton", true, false):
		if button.is_visible_in_tree() and not row.is_ancestor_of(button):
			held.append(button.get_global_rect())
	var covered: Array = []
	var opened := 0
	for part_id: String in row.shown_parts():
		var part: JobRow.Part = row.part(part_id)
		for control: Control in [part] + part.find_children("*", "Button", true, false):
			if control.tooltip_text == "" or not control.is_visible_in_tree():
				continue
			var popup := await _hovered(control)
			if popup != null:
				opened += 1
				var box := Rect2(Vector2(popup.position), Vector2(popup.size))
				for rect: Rect2 in held:
					if box.intersects(rect):
						covered.append([part_id, box, rect])
			InputProbe.hover(h.get_viewport(), Vector2.ZERO)
			await h._settle()
			break
	h._assert_hud("%d hovers stand clear of the %d verbs over the row %s" % [opened, held.size(),
		covered.slice(0, 3)], opened > 0 and held.size() >= 2 and covered.is_empty())


## The tooltip's box after the pointer rests on `control`, null where none opens.
func _hovered(control: Control) -> PopupPanel:
	InputProbe.hover(h.get_viewport(), InputProbe.canvas_to_window(h.get_viewport(), h.get_window(),
		control.get_global_rect().get_center()))
	# By the clock, since the engine's own wait does not run on the harness's frames.
	var until := Time.get_ticks_msec() + int(HOVER_WAIT * 1000.0)
	while Time.get_ticks_msec() < until:
		await h._settle()
		for node: Node in h.get_tree().root.find_children("*", "PopupPanel", true, false):
			if (node as PopupPanel).visible and (node as PopupPanel).theme_type_variation == &"TooltipPanel":
				await h._settle()
				return node as PopupPanel
	return null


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


## A wild herd nobody works, 8 of 13 here and 120 idle: Best sends three, Gently sends none. The press
## between them moves nothing, the one reason is the stock, and `Take Best` does what the spin does.
func _too_few_here(canvas: Vector2i) -> void:
	var owner = Hunt.new()
	owner.h = h
	ForecastFx.install(h._hud)
	owner._wire()
	var herd: Dictionary = owner._herd()
	var body := float(herd["body_mass"])
	herd.merge({"biomass": HERE_HEAD * body, "carrying_capacity": MOST_HEAD * body}, true)
	_send(SENT)
	await _stand_few(owner, herd)
	await _take_to(TAKE_BEST)
	var best := _row_rects()
	var label := "%s too few here" % canvas.x
	h._assert_hud("%s: at Best three will go (%s)" % [label, _crew_said()], _crew_said().contains(str(SENT)))
	await h._save("holding_few_%d_row_best" % canvas.x)
	_send(0)
	await _take_to(TAKE_GENTLY)
	var gently := _row_rects()
	await h._save("holding_few_%d_row_gently" % canvas.x)
	h._assert_hud("%s: at Gently nobody goes (%s)" % [label, _crew_said()], _crew_said().contains("0"))
	h._assert_hud("%s: the press moves nothing in the row %s" % [label, _differences(best, gently)],
		_differences(best, gently).is_empty())
	h._hud._jobs.open_big()
	await h._settle()
	await h._settle()
	await h._settle()
	var why := _reasons()
	var expected := Job.TOO_FEW % [TAKE_GENTLY, str(GENTLY_STANDING), str(HERE_HEAD)]
	h._assert_hud("%s: one reason, the stock (%s)" % [label, why], why == [expected])
	var words := " ".join(Job_readouts.lines(h._hud._jobs.view)).to_lower()
	h._assert_hud("%s: no spears line and no priority advice (%s)" % [label, words],
		not words.contains("spear") and not words.contains("raise it to") and not words.contains("priority work"))
	await h._save("holding_few_%d_big_gently" % canvas.x)
	var view: BigView = h._hud._jobs.view
	var second := ""
	for page in range(1, view.pages()):
		view.turn(1)
		await h._settle()
		if page == 1:
			second = " ".join(Job_readouts.lines(view))
		await h._save("holding_few_%d_big_gently_p%d" % [canvas.x, page + 1])
	h._assert_hud("%s: its page two asks which band hunts (%s)" % [label, second],
		second.contains(Job.WHICH_BAND % Job.DOES_HUNT))
	# An opening that names no section starts at page one, even over a big view left standing turned.
	h._hud._jobs.open_big()
	await h._settle()
	h._assert_hud("%s: opened again it is on page one (%d)" % [label, view.page()], view.page() == 0)
	h._hud._jobs.close_big()
	await h._settle()
	h._hud._jobs.open_big()
	await h._settle()
	await h._settle()
	var press := _link(Job.TAKE_PRESS % TAKE_BEST)
	h._assert_hud("%s: the reason offers `Take Best`" % label, press != null)
	if press != null:
		var before := _big_rects()
		_send(SENT)
		press.pressed.emit()
		await h._settle()
		await h._settle()
		await h._settle()
		h._assert_hud("%s: Take Best takes the reason away %s" % [label, _reasons()], _reasons().is_empty())
		h._assert_hud("%s: …and moves no arrow %s" % [label, _differences(before, _big_rects())],
			_differences(before, _big_rects()).is_empty())
		await h._save("holding_few_%d_big_best" % canvas.x)
	var by_press: String = await _started(owner)
	# The same start after choosing Best on the spin.
	await _stand_few(owner, herd)
	await _take_to(TAKE_GENTLY)
	await _take_to(TAKE_BEST)
	var by_spin: String = await _started(owner)
	h._assert_hud("%s: Take Best starts with the spin's own line (%s / %s)" % [label, by_press, by_spin],
		by_press != "" and by_press == by_spin)
	ForecastFx.staffing_preview_canned = {}
	owner._unwire()
	h._hud._jobs.close()
	await h._settle()


## The herd picked with its job open, and a second band that could hunt it.
func _stand_few(owner: Variant, herd: Dictionary) -> void:
	var extra := {"idle_workers": IDLE_HANDS, "working_age": IDLE_HANDS}
	var band: Dictionary = owner._band(owner.BAND_TILE, String(herd["id"]), false, {"band": extra})
	await owner._stand(band, herd)
	h._hud._band_labor._player_bands = [band, owner._band(owner.BAND_TILE, String(herd["id"]), false,
		{"band": extra.merged({"entity": owner.BAND_ENTITY + 1, "name": "Brookfell", "id": "Brookfell"})})]
	await owner._open(herd)


## `From` steps the bands closest first, ties by name, moving nothing, and Start sends the one shown.
func _from_rule(width: int) -> void:
	var owner = Hunt.new()
	owner.h = h
	ForecastFx.install(h._hud)
	owner._wire()
	var herd: Dictionary = owner._herd()
	_forget_answers()
	_send(SENT)
	var bands: Array = []
	for index in FROM_NAMES.size():
		bands.append(owner._band(Vector2i(owner.BAND_TILE.x + FROM_AWAY[index], owner.BAND_TILE.y),
			String(herd["id"]), false, {"band": {"entity": owner.BAND_ENTITY + index, "name": FROM_NAMES[index],
				"id": FROM_NAMES[index], "idle_workers": IDLE_HANDS, "working_age": IDLE_HANDS}}))
	await owner._stand(bands[0], herd)
	h._hud._band_labor._player_bands = bands
	await owner._open(herd)
	var label := "%d From" % width
	var row := _row()
	h._assert_hud("%s: Take and From stand with the button (%s)" % [label, row.shown_parts()],
		row.shown_parts().has(JobParts.FROM) and _take_spin() != null and row.shown_parts().has(JobParts.GO))
	var from := row.part(JobParts.FROM)
	var button := row.part(JobParts.GO)
	var left_of := from.get_global_rect().position.x
	var over: Array = []
	for id: String in row.shown_parts():
		if id != JobParts.FROM and id != JobParts.GO and row.part(id).get_global_rect().end.x > left_of + SHIFT:
			over.append(id)
	h._assert_hud("%s: it stands directly left of the button, over nothing %s" % [label, over],
		from.get_global_rect().end.x <= button.get_global_rect().position.x + SHIFT and over.is_empty())
	var first := _row_rects()
	var said: Array = []
	var moved: Array = []
	for step in FROM_NAMES.size():
		said.append(Job_readouts.from_of(h._hud._jobs.model(), "value"))
		var spin := _row().part(JobParts.FROM) as JobRow.Spin
		spin.raise.pressed.emit()
		await h._settle()
		await h._settle()
		moved.append_array(_differences(first, _row_rects()))
	var wanted := FROM_ORDER.duplicate()
	var start := wanted.find(said[0])
	var turned := wanted.slice(maxi(start, 0)) + wanted.slice(0, maxi(start, 0))
	h._assert_hud("%s: the arrows step closest first, ties by name, and wrap %s" % [label, said],
		start >= 0 and said == turned and Job_readouts.from_of(h._hud._jobs.model(), "value") == said[0])
	h._assert_hud("%s: %d steps move nothing %s" % [label, said.size(), moved.slice(0, 3)],
		said.size() == FROM_NAMES.size() and moved.is_empty())
	await h._save("holding_from_%d" % width)
	(_row().part(JobParts.FROM) as JobRow.Spin).raise.pressed.emit()
	await h._settle()
	await h._settle()
	var shown := Job_readouts.from_of(h._hud._jobs.model(), "value")
	var entity := int((bands[FROM_NAMES.find(shown)] as Dictionary)["band_id"])
	var sent := await _started(owner)
	h._assert_hud("%s: Start sends the band shown (%s, %s)" % [label, shown, sent],
		sent.contains(" %d " % entity) and shown != said[0])
	ForecastFx.staffing_preview_canned = {}
	h._hud._jobs.close()


func _send(workers: int) -> void:
	ForecastFx.staffing_preview_canned = {"workers": workers, "idle_before": IDLE_HANDS,
		"idle_after": IDLE_HANDS - workers, "losses": []}


func _started(owner: Variant) -> String:
	owner._lines.clear()
	var go: Array = h._hud._jobs.model().get("parts", []).filter(
		func(part: Dictionary) -> bool: return String(part["id"]) == JobParts.GO)
	if go.is_empty():
		return ""
	h._hud._jobs.on_action(go[0]["action"])
	await h._settle()
	return " | ".join(PackedStringArray(owner._lines))


func _crew_said() -> String:
	var row := _row()
	return "" if row == null or row.part(JobParts.CREW) == null else row.part(JobParts.CREW).said()


func _take_spin() -> JobRow.Spin:
	var row := _row()
	for id: String in row.shown_parts():
		var spin := row.part(id) as JobRow.Spin
		if spin != null and spin.said().contains(Job.TAKE_LABEL):
			return spin
	return null


## Press the row's Take until it says `word`.
func _take_to(word: String) -> void:
	for direction: int in [1, -1]:
		for step in PRESSES:
			var spin := _take_spin()
			if spin == null or spin.said().contains(word):
				return
			var arrow := spin.raise if direction > 0 else spin.lower
			if not arrow.visible or arrow.disabled:
				break
			arrow.pressed.emit()
			await h._settle()
			await h._settle()
	h._assert_hud("the row's Take reaches %s" % word, false)


func _reasons() -> Array:
	return h._hud._jobs.view.find_children("Why", "Label", true, false).filter(
		func(node: Node) -> bool: return not node.is_queued_for_deletion() and (node as Label).is_visible_in_tree()) \
		.map(func(node: Node) -> String: return (node as Label).text)


func _link(word: String) -> Button:
	for button: Button in h._hud._jobs.view.find_children("*", "Button", true, false):
		if button.text == word and not button.is_queued_for_deletion() and button.is_visible_in_tree():
			return button
	return null


func _differences(before: Dictionary, after: Dictionary) -> Array:
	var out: Array = []
	for id: String in before:
		if not after.has(id) or not _same(before[id], after[id]):
			out.append("%s: %s -> %s" % [id, before[id], after.get(id)])
	return out.slice(0, 3)


## Another job is measured afresh: one opened after a larger one stands as it does opened alone.
func _measures_afresh() -> void:
	var gather = Gather.new()
	gather.h = h
	gather._knowledge()
	var tile: Dictionary = gather._wild()
	await gather._stand(gather._band(gather._near(tile), tile, true), tile)
	await gather._open(tile)
	var row_alone := _row_rects()
	h._hud._jobs.open_big()
	await h._settle()
	await h._settle()
	var big_alone := _big_rects()
	h._hud._jobs.close()
	var owner = Hunt.new()
	owner.h = h
	ForecastFx.install(h._hud)
	var herd: Dictionary = owner._herd()
	await owner._stand(owner._band(owner.BAND_TILE, String(herd["id"]), true), herd)
	await owner._open(herd)
	h._hud._jobs.open_big()
	await h._settle()
	await h._settle()
	h._hud._jobs.close()
	await gather._stand(gather._band(gather._near(tile), tile, true), tile)
	await gather._open(tile)
	var row_after := _row_rects()
	h._hud._jobs.open_big()
	await h._settle()
	await h._settle()
	var big_after := _big_rects()
	h._assert_hud("another job is measured afresh, row %s and large view %s" % [
		_differences(row_alone, row_after), _differences(big_alone, big_after)], row_alone.size() > 1
		and _differences(row_alone, row_after).is_empty() and _differences(big_alone, big_after).is_empty())
	h._hud._jobs.close()
	await h._settle()


## The other reasons nobody goes, each the only one said.
func _other_reasons() -> void:
	var owner = Hunt.new()
	owner.h = h
	ForecastFx.install(h._hud)
	var herd: Dictionary = owner._herd()
	var body := float(herd["body_mass"])
	herd.merge({"biomass": HERE_HEAD * body, "carrying_capacity": MOST_HEAD * body}, true)
	ForecastFx.staffing_preview_canned = {"workers": 0, "idle_before": IDLE_HANDS,
		"idle_after": IDLE_HANDS, "losses": []}
	_forget_answers()
	await _stand_few(owner, herd)
	await _take_to(TAKE_BEST)
	await _reason_is("hands free and no certain answer", Job.NOBODY_WOULD_COME)
	_spins_share_lines()
	var busy := {"kind": "forage", "workers": 3, "workers_needed": 3, "floor": 0.5, "target_x": 1,
		"target_y": 1, "priority": HudWorkVocab.WORK_PRIORITY_NORMAL}
	await _no_hands(owner, herd, [busy], "Nobody would come at Normal priority. Raise it to High.")
	await _no_hands(owner, herd, [], "Nobody would come at Normal priority.")
	await _no_hands(owner, herd, [busy.merged({"priority": HudWorkVocab.WORK_PRIORITY_HIGH}, true)],
		"Nobody would come at Normal priority.")

	var fierce: Dictionary = owner._herd({"defense": 40.0, "durability": 8.0, "engage_rate": 0.5})
	ForecastFx.staffing_preview_canned = {"workers": 0, "idle_before": IDLE_HANDS,
		"idle_after": IDLE_HANDS, "losses": []}
	_forget_answers()
	await _stand_few(owner, fierce)
	await _reason_is("nobody armed", Job.NOBODY_ARMED)
	var words := " ".join(Job_readouts.lines(h._hud._jobs.view))
	h._assert_hud("nobody armed: no count of who has a weapon (%s)" % words, not words.contains("Only 0"))

	var gather = Gather.new()
	gather.h = h
	gather._knowledge()
	var tile: Dictionary = gather._wild()
	var prefix := HudComposeVocab.FORAGE_FORECAST_PREFIX
	var capacity := float(tile[prefix + SourceForecast.FORECAST_CAPACITY_KEY])
	tile[prefix + SourceForecast.FORECAST_BIOMASS_KEY] = capacity * THIN_STOCK
	_forget_answers()
	await gather._stand(gather._band(gather._near(tile), tile, false), tile)
	await gather._open(tile)
	await _reason_is("a thin patch", Job.TOO_FEW % [TAKE_BEST, JobModel.number(capacity * 0.5),
		JobModel.number(capacity * THIN_STOCK)])
	h._assert_hud("a thin patch offers `Take Everything`", _link(Job.TAKE_PRESS % "Everything") != null)

	var kind = Kind.new()
	kind.h = h
	kind._workings = Kind.WorkingsCh.new()
	kind._orders = Kind.OrdersCh.new()
	kind._orders.h = h
	kind._orders._workings = kind._workings
	h._hud.update_deposit_rungs(kind._workings._deposit_catalog())
	h._hud.update_ladder_knowledge(kind._workings._deposit_knowledge_roster())
	var working: Dictionary = kind._workings._wood_working(kind._workings.WOOD_OVER_CUT)
	working["stock"] = float(working["capacity"]) * THIN_STOCK
	_forget_answers()
	# Nobody cuts here yet.
	var idle: Dictionary = kind._band(false)
	idle["labor_assignments"] = []
	await kind._open_dig(idle, working)
	await _reason_is("a thin stand of wood", Job.TOO_FEW % [TAKE_BEST,
		JobModel.number(float(working["capacity"]) * 0.5), JobModel.number(float(working["stock"]))])
	h._hud.update_deposits([])
	ForecastFx.staffing_preview_canned = {}
	h._hud._jobs.close()
	await h._settle()


func _no_hands(owner: Variant, herd: Dictionary, rows: Array, expected: String) -> void:
	ForecastFx.staffing_preview_canned = {"workers": 0, "idle_before": 0, "idle_after": 0, "losses": []}
	var band: Dictionary = owner._band(owner.BAND_TILE, String(herd["id"]), false,
		{"band": {"idle_workers": 0, "labor_assignments": rows}})
	_forget_answers()
	await owner._stand(band, herd)
	await owner._open(herd)
	await _take_to(TAKE_BEST)
	await _reason_is("no hand free beside %d rows" % rows.size(), expected)


## What was answered before is dropped, so the canned reply set now is the one drawn.
func _forget_answers() -> void:
	var query: ForecastQuery = h._hud.forecast_query()
	query.reset()


## The job's large view says `expected` as its one reason.
func _reason_is(label: String, expected: String) -> void:
	h._hud._jobs.open_big()
	await h._settle()
	await h._settle()
	await h._settle()
	h._assert_hud("%s: the one reason is `%s` %s" % [label, expected, _reasons()], _reasons() == [expected])


## Neighbouring spins have their titles on one line and their values on one line.
func _spins_share_lines() -> void:
	var view: BigView = h._hud._jobs.view
	for pair: Array in [[Job.TAKE_LABEL, Job.LEAVE_TITLE], [Job.KIT, Job.PRIORITY]]:
		var tops: Array = []
		var values: Array = []
		for title: String in pair:
			for label: Label in view.find_children("*", "Label", true, false):
				if label.text == title and label.is_visible_in_tree() and not label.is_queued_for_deletion():
					tops.append(label.global_position.y)
					var spin := label.get_parent().get_child(label.get_index() + 1) as Control
					values.append(spin.get_global_rect().get_center().y)
					break
		h._assert_hud("%s and %s share their lines (%s %s)" % [pair[0], pair[1], tops, values],
			tops.size() == 2 and absf(tops[0] - tops[1]) <= SHIFT and absf(values[0] - values[1]) <= SHIFT)


## However a job's large view is come to, it stands on page one.
func _every_way_in() -> void:
	var owner = Hunt.new()
	owner.h = h
	ForecastFx.install(h._hud)
	var herd: Dictionary = owner._herd()
	var ways := {
		"opened over itself": func() -> void: pass,
		"shut and opened": func() -> void: h._hud._jobs.close_big(),
		"the job shut and picked again": func() -> void:
			h._hud._jobs.close()
			await owner._open(herd),
	}
	await owner._stand(owner._band(owner.BAND_TILE, String(herd["id"]), true), herd)
	await owner._open(herd)
	for way: String in ways:
		h._hud._jobs.open_big()
		await h._settle()
		await h._settle()
		var view: BigView = h._hud._jobs.view
		view.turn(1)
		await h._settle()
		var turned := view.page()
		await ways[way].call()
		await h._settle()
		h._hud._jobs.open_big()
		await h._settle()
		await h._settle()
		h._assert_hud("%s: from page %d it opens on page one (%d)" % [way, turned + 1, view.page() + 1],
			turned > 0 and view.page() == 0)
	h._hud._jobs.close()
	await h._settle()


## With the band dock at either side of each window, page one stays inside the view and above the foot,
## with a reason to show.
func _under_a_dock() -> void:
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	h._hud.set_band_city_panel(panel)
	UiScaler.fit_in_harness = true
	UiScaler.apply()
	var owner = Hunt.new()
	owner.h = h
	ForecastFx.install(h._hud)
	var herd: Dictionary = owner._herd()
	var body := float(herd["body_mass"])
	herd.merge({"biomass": HERE_HEAD * body, "carrying_capacity": MOST_HEAD * body}, true)
	for canvas: Vector2i in CANVASES:
		h._canvas_size = canvas
		await h._ensure_canvas()
		# A dock at the top or bottom leaves less than page one takes; #1236 removes the choice of edge.
		for edge: int in [SIDE_LEFT, SIDE_RIGHT]:
			panel.set_dock(edge)
			h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, panel.current_reservation_size(), false)
			_forget_answers()
			_send(0)
			await owner._stand(owner._band(owner.FAR_BAND_TILE, String(herd["id"]), false), herd)
			await owner._open(herd)
			_row_keeps("%d dock %d" % [canvas.x, edge])
			h._hud._jobs.open_big()
			await h._settle()
			await h._settle()
			await h._settle()
			var label := "%d dock %d" % [canvas.x, edge]
			h._assert_hud("%s: a far herd's job opens large" % label, h._hud._jobs.is_big_open())
			_front_fits(label)
			await h._save("holding_dock%d_%d_big" % [edge, canvas.x])
			h._hud._jobs.close()
			h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, 0.0, false)
	ForecastFx.staffing_preview_canned = {}
	h._hud.set_band_city_panel(null)
	panel.queue_free()
	UiScaler.fit_in_harness = false
	UiScaler.apply()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()


# ---- pressing -----------------------------------------------------------------

## The large view alone, for a job whose row has nothing to set.
func _settle_then_large(label: String, canvas: Vector2i) -> void:
	await h._settle()
	h._hud._jobs.open_big()
	await h._settle()
	await h._settle()
	await _both(label, canvas)


## The small row, then the large view.
func _both(label: String, canvas: Vector2i, picks_in_big := false) -> void:
	await h._settle()
	if not h._hud._jobs.is_open():
		h._assert_hud("%s: its job is open" % label, false)
		return
	if picks_in_big:
		await _picked_across("%s row" % label)
	elif not h._hud._jobs.is_big_open():
		var pressed := await _pressed_all("%s row" % label, _row_arrows, _row_rects)
		h._assert_hud("%s row has something to press (%d)" % [label, pressed], pressed > 0)
	if not h._hud._jobs.is_big_open():
		h._hud._jobs.open_big()
		await h._settle()
		await h._settle()
		await h._settle()
	await _fades_in(label)
	_front_fits(label)
	var view: BigView = h._hud._jobs.view
	var top := view.get_global_rect()
	var presses := 0
	var tops: Array = []
	for page in view.pages():
		if page > 0:
			view.turn(1)
			await h._settle()
		presses += await _pressed_all("%s large p%d" % [label, page + 1], _big_arrows, _big_rects)
		if not _same(top, view.get_global_rect()):
			tops.append([page + 1, view.get_global_rect()])
	h._assert_hud("%s large: %d presses over %d pages keep its place %s %s" % [label, presses, view.pages(), top,
		tops], presses > 0 and tops.is_empty())
	h._hud._jobs.close()
	await h._settle()


## The small row holds `From`, the take and the button, no part lying over another.
func _row_keeps(label: String) -> void:
	var row := _row()
	if row == null:
		h._assert_hud("%s: the job's row is drawn" % label, false)
		return
	var shown := row.shown_parts()
	var over: Array = []
	for index in shown.size():
		for other in range(index + 1, shown.size()):
			if row.part(shown[index]).get_global_rect().grow(-SHIFT).intersects(
					row.part(shown[other]).get_global_rect()):
				over.append([shown[index], shown[other]])
	h._assert_hud("%s: the row keeps Take and From with the button, nothing overlapping (%s %s)" % [label,
		shown, over], shown.has(JobParts.FROM) and shown.has(JobParts.TAKE) and shown.has(JobParts.GO)
			and over.is_empty())


## Page one's words and pictures end above the foot.
func _front_fits(label: String) -> void:
	var view: BigView = h._hud._jobs.view
	var front := view.find_child("Front", true, false) as Control
	if front == null or not front.is_visible_in_tree():
		return
	var foot := view.get_global_rect().end.y
	for node: Node in view.find_children("*", "Button", true, false):
		var button := node as Button
		if button.is_visible_in_tree() and not button.is_queued_for_deletion() \
				and (button.name == "Go" or String(button.get_parent().name).contains("Pager")):
			foot = minf(foot, button.get_global_rect().position.y)
	var end := 0.0
	var lowest := ""
	var wide: Array = []
	for node: Node in front.find_children("*", "Control", true, false):
		var control := node as Control
		if (control is Label or control is BaseButton or control is TextureRect) \
				and control.is_visible_in_tree() and control.get_global_rect().end.y > end:
			end = control.get_global_rect().end.y
			lowest = "%s %s" % [control.get_class(), control.get("text")]
		if (control is Label or control is BaseButton) and control.is_visible_in_tree() \
				and control.get_global_rect().end.x > view.get_global_rect().end.x + SHIFT:
			wide.append(control.get("text"))
	h._assert_hud("%s large: page one ends above the foot (%d over %d, %s)" % [label, int(end), int(foot),
		lowest], end <= foot + SHIFT)
	h._assert_hud("%s large: nothing on page one passes the view's right edge %s" % [label, wide], wide.is_empty())


## The large view's glass fades into the map above it, and a pointer there rests on the map.
func _fades_in(label: String) -> void:
	var fault := Job_readouts.big_fade_fault(h._hud)
	h._assert_hud("%s large: its top fades into the map %s" % [label, fault], fault == "")
	var head := Job_readouts.big_head(h._hud)
	if head <= 0.0:
		return
	_faded += 1
	var view: Control = h._hud._jobs.view
	var at := Vector2(view.get_global_rect().get_center().x, view.global_position.y - head * 0.5)
	InputProbe.hover(h.get_viewport(), InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), at))
	await h._settle()
	var over: Control = h.get_viewport().gui_get_hovered_control()
	h._assert_hud("%s large: a press on the fade reaches the map (%s)" % [label, over], over == null)
	InputProbe.hover(h.get_viewport(), Vector2.ZERO)
	await h._settle()


## A road's row and a store's have no spin: what changes them is the band picked in the large view.
func _picked_across(label: String) -> void:
	var first := _row_rects()
	var moved: Array = []
	var pressed := 0
	for name: String in BAND_LINKS + BAND_LINKS:
		h._hud._jobs.open_big()
		await h._settle()
		await h._settle()
		var link: Button = null
		for button: Button in _big_arrows():
			if button.text == name and not button.disabled:
				link = button
		if link != null:
			link.pressed.emit()
			await h._settle()
			await h._settle()
			pressed += 1
		h._hud._jobs.close_big()
		await h._settle()
		await h._settle()
		var after := _row_rects()
		for id: String in first:
			if not after.has(id) or not _same(first[id], after[id]):
				moved.append("%s after %s: %s -> %s" % [id, name, first[id], after.get(id)])
	h._assert_hud("%s: %d picks of a band move nothing of %d things %s" % [label, pressed, first.size(),
		moved.slice(0, 3)], pressed > 0 and moved.is_empty())


## Every arrow up first, then down, each pressed until it gives no more.
## Answers how many presses it made.
func _pressed_all(label: String, arrows: Callable, rects: Callable) -> int:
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
	return pressed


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
		if id == JobParts.GO:
			continue
		var part: JobRow.Part = row.part(id)
		# A stepper is a pair of arrows; a part's one press is a way in, which is not pressed here.
		var arrows: Array = part.find_children("*", "Button", true, false)
		if arrows.size() >= 2:
			out.append_array(arrows.filter(func(button: Button) -> bool: return button.visible))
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
	var out: Array = []
	for button: Button in view.find_children("*", "Button", true, false):
		if not button.is_queued_for_deletion() and button.is_visible_in_tree() \
				and not String(button.get_parent().name).contains("Pager") \
				and (String(button.name).begins_with("Next") or String(button.name).begins_with("Previous")
					or [LookStyle.NEXT_GLYPH, LookStyle.PREV_GLYPH, "+", "−"].has(button.text)
					or button.has_meta("store_goal_more") or button.has_meta("store_goal_less")
					or BAND_LINKS.has(button.text) or button.name == "Word"):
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
