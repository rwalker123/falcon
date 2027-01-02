extends RefCounted
## THE SMALL MAP AND THE MAP VIEW on the HUD (issue #1239): the corner stays put as land is found, and
## the view takes the screen but for the turn orb and gives it back.

const EXPECTED_CHECKPOINTS := 39

const InspectorScene := preload("res://src/ui/InspectorLayer.tscn")
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const EventBar := preload("res://tools/ui_preview/event_bar.gd")
const LeaderFx := preload("res://tools/ui_preview/fixtures_leadership.gd")
const NeedFx := preload("res://tools/ui_preview/fixtures_needs.gd")
const Probe := preload("res://tools/ui_preview/needs_probe.gd")
const PartyForms := preload("res://tools/ui_preview/chapters/party_forms.gd")
const TradeCh := preload("res://tools/ui_preview/chapters/trade.gd")
const DocksLegend := preload("res://tools/ui_preview/chapters/docks_legend.gd")
const STOPPED_BUTTONS: Array[MouseButton] = [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_WHEEL_DOWN]

const GRID := Vector2i(56, 36)
const HOME := Vector2i(28, 18)
## Hexes known in each direction from home: a first camp, then a wide one.
const FIRST_REACH := Vector2i(1, 0)
const WIDE_REACH := Vector2i(20, 9)
const CANVASES: Array[Vector2i] = [Vector2i(1280, 800), Vector2i(1920, 1080), Vector2i(3840, 1050)]
const SMALL_SCALE := 1.5
const SMALLEST_TEXT := 18
const LAND_IDS: Array[int] = [0, 1, 4, 6, 7]
const PIXEL := 1.0
## Past the roll-up's last moment.
const ROLLED := 10.0
const LONG_NEED := "The Sovrak City storehouse waits for your answer"
const LEADER_ID := 7
## The menu is `Main`'s overlay, which this harness has none of.
const PAUSE := "the pause menu"
const SWEEP_STEP := 6.0

var h
var _view: Node2D = null


func run(harness) -> void:
	h = harness
	var layout: ScreenLayoutController = h._hud.screen_layout()
	h._hud.stage().reset()
	h._hud.release_selection()
	h._canvas_size = CANVASES[1]
	await h._settle()
	_view = h.MAP_VIEW_SCRIPT.new()
	h.add_child(_view)
	_view.set_hud_reference(h._hud)
	var forward := func() -> void: h.MAIN_SCRIPT.forward_screen_layout(layout, _view, null)
	layout.layout_changed.connect(forward)
	_view.set_fow_enabled(true)
	_show(FIRST_REACH)
	forward.call()
	await h._settle()
	await h._settle()

	for canvas: Vector2i in CANVASES:
		h._canvas_size = canvas
		_show(FIRST_REACH)
		await h._settle()
		await h._settle()
		var first: Rect2 = h._hud.nav_backing.get_global_rect()
		var tag := "%dx%d" % [canvas.x, canvas.y]
		await h._save("small_map_first_%s" % tag)
		_show(WIDE_REACH)
		_view.overlay_choice().pick("terrain_tags")
		await h._settle()
		await h._settle()
		var wide: Rect2 = h._hud.nav_backing.get_global_rect()
		h._assert_hud("%s: the corner stands still as land is found and an overlay comes on (%s, %s)"
				% [tag, first, wide], first.is_equal_approx(wide) and first.has_area())
		_view.overlay_choice().pick(OverlayChannels.NO_OVERLAY_KEY)
		await h._settle()
		await h._save("small_map_wide_%s" % tag)

		var small: SmallMapView = _view._minimap.small
		var taken: Array[String] = []
		for part: String in ["ZoomOut", "ZoomIn", "SmallMapMarks", "OpenMap"]:
			var control := small.find_child(part, true, false) as Control
			for button: MouseButton in STOPPED_BUTTONS:
				if await _reaches_map(control.get_global_rect().get_center(), button):
					taken.append("%s %d" % [part, button])
			_view.close_map_view()
			await h._settle()
		h._assert_hud("%s: no button or wheel on the small map reaches the map (%s)" % [tag, taken], taken.is_empty())
		_view.overlay_choice().pick("terrain_tags")
		await h._settle()
		await h._settle()
		var gaps: Array[Vector2] = []
		var box := small.get_global_rect()
		for row: float in [0.0, SmallMapView.STRIP_TOP, SmallMapView.MAP_TOP]:
			var x := box.position.x + PIXEL
			while x < box.end.x:
				var at := Vector2(x, box.position.y + row + SmallMapView.ROW_HEIGHT * 0.5)
				if row != SmallMapView.MAP_TOP and await _reaches_map(at, MOUSE_BUTTON_LEFT):
					gaps.append(at)
				x += SWEEP_STEP
			_view.close_map_view()
			await h._settle()
		h._assert_hud("%s: nor between its buttons and words (%s)" % [tag, str(gaps.slice(0, 4))], gaps.is_empty())
		_view.overlay_choice().pick(OverlayChannels.NO_OVERLAY_KEY)
		await h._settle()
		_view.close_map_view()
		await h._settle()
		var panel: MapViewPanel = _view._minimap.panel
		(small.find_child("OpenMap", true, false) as Button).pressed.emit()
		await h._settle()
		await h._settle()
		h._assert_hud("%s: `Map` opens the view, and only the orb keeps the corner" % tag,
			_view.map_view_open() and panel.is_visible_in_tree() and not small.is_visible_in_tree()
				and h._hud.turn_orb.is_visible_in_tree() and not layout.panel_allowed())
		var window: Rect2 = h.get_viewport().get_visible_rect()
		var land: Rect2 = _view.local_rect_to_canvas(_view.map_camera().land_rect())
		h._assert_hud("%s: the known land stands right of the view's panel (%s beside %s)"
				% [tag, land, panel.get_global_rect()],
			window.grow(PIXEL).encloses(land) and land.position.x >= panel.get_global_rect().end.x - PIXEL)
		var wrong := _bad_controls(panel)
		h._assert_hud("%s: nothing in the panel is under %d px, scrolls or leaves the window (%s)"
				% [tag, SMALLEST_TEXT, wrong], wrong.is_empty())
		await h._save("small_map_view_%s" % tag)
		(panel.find_child("CloseMap", true, false) as Button).pressed.emit()
		await h._settle()
		await h._settle()
		h._assert_hud("%s: closing it gives the corner back where it was (%s)" % [tag, h._hud.nav_backing.get_global_rect()],
			not _view.map_view_open() and h._hud.nav_backing.get_global_rect().is_equal_approx(first))

	# The small layout keeps the word.
	h._canvas_size = CANVASES[0]
	await _scale(SMALL_SCALE)
	layout.set_panel_open(true)
	await h._settle()
	var link := h._hud.find_child("MapLink", true, false) as Button
	h._assert_hud("small layout: `Map` stands in the small map's place", link != null and link.is_visible_in_tree())
	link.pressed.emit()
	await h._settle()
	await h._settle()
	h._assert_hud("…and opens the map view", _view.map_view_open() and not link.is_visible_in_tree())
	await h._save("small_map_view_small_layout")
	_view.close_map_view()
	layout.set_panel_open(false)
	await _scale(ClientSettings.UI_SCALE_DEFAULT)

	await _gives_way()
	await _aiming()
	await _small_layout_overlay(layout)
	await _nothing_stays_drawn()
	await _developer_picker()

	layout.layout_changed.disconnect(forward)
	_view.queue_free()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()


## A press and release moved out of any control's way shows up in the harness's unhandled input.
func _reaches_map(at: Vector2, button: MouseButton) -> bool:
	h._unhandled_press_seen = false
	var window_point := InputProbe.canvas_to_window(h.get_viewport(), h.get_window(), at)
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = button
		event.pressed = pressed
		event.position = window_point
		event.global_position = window_point
		h.get_viewport().push_input(event)
	await h.get_tree().process_frame
	return h._unhandled_press_seen


## The map view, a work screen and a big view give way to each other, both directions.
func _gives_way() -> void:
	h._canvas_size = CANVASES[1]
	await h._settle()
	var stage: StageController = h._hud.stage()
	h._hud.open_knowledge_panel()
	await h._settle()
	await _open_view()
	h._assert_hud("the map view opened over a work screen parks it",
		_view.map_view_open() and not stage.root().is_visible_in_tree())
	_view.close_map_view()
	await h._settle()
	h._assert_hud("…and gives it back", h._hud.is_stage_open() and stage.root().is_visible_in_tree())
	await _open_view()
	h._hud.open_knowledge_panel()
	await h._settle()
	h._assert_hud("asking for the parked screen closes the map view",
		not _view.map_view_open() and stage.root().is_visible_in_tree())
	stage.reset()
	await h._settle()
	await _open_view()
	h._hud.open_knowledge_panel()
	await h._settle()
	h._assert_hud("…as opening a work screen over the map view does", not _view.map_view_open())
	stage.reset()
	await h._settle()

	h._job_patch(BaseFx.food_tile_fixture())
	await h._settle()
	await h._settle()
	var jobs: Variant = h._hud._jobs
	var shown: bool = jobs.view.is_visible_in_tree()
	await _open_view()
	h._assert_hud("the map view opened over a big view parks it (was up %s)" % shown,
		shown and _view.map_view_open() and not jobs.view.is_visible_in_tree())
	await h._save("small_map_view_over_big")
	_view.close_map_view()
	await h._settle()
	h._assert_hud("…and gives it back", jobs.view.is_visible_in_tree())
	await _open_view()
	jobs.open_big()
	await h._settle()
	h._assert_hud("opening a big view closes the map view", not _view.map_view_open())
	jobs.close()
	h._hud.release_selection()
	_view.close_map_view()
	await h._settle()


## While a command is being aimed the map view is not offered, and one that is up closes.
func _aiming() -> void:
	var aim := {"active": true, "need": "tile", "origin_x": HOME.x, "origin_y": HOME.y}
	await _open_view()
	_view.set_targeting(aim)
	await h._settle()
	h._assert_hud("a command being aimed closes the map view", not _view.map_view_open())
	await _open_view()
	var link := _view._minimap.small.find_child("OpenMap", true, false) as Button
	h._assert_hud("…and it is not offered while aiming (disabled %s)" % link.disabled,
		not _view.map_view_open() and link.disabled)
	_view.set_targeting({})
	await h._settle()
	h._assert_hud("…until the aim is over", not link.disabled)


## In the small layout the word `Map` reads as the overlay's name, with its ✕.
func _small_layout_overlay(layout: ScreenLayoutController) -> void:
	h._canvas_size = CANVASES[0]
	await _scale(SMALL_SCALE)
	layout.set_panel_open(true)
	await h._settle()
	_view.overlay_choice().pick("terrain_tags")
	await h._settle()
	await h._settle()
	var link := h._hud.find_child("MapLink", true, false) as Button
	var clear := h._hud.find_child("MapLinkClear", true, false) as Button
	var label := OverlayChannels.short_label(_view, "terrain_tags")
	h._assert_hud("small layout: the overlay's name and ✕ stand where `Map` does (%s)" % link.text,
		link.is_visible_in_tree() and link.text == label and clear != null and clear.is_visible_in_tree())
	await h._save("small_map_small_layout_overlay")
	if clear != null:
		clear.pressed.emit()
		await h._settle()
	h._assert_hud("…and ✕ takes the overlay off", link.text == ScreenLayoutController.MAP_WORD
		and _view.overlay_choice().selected_key == OverlayChannels.NO_OVERLAY_KEY)
	_view.overlay_choice().pick(OverlayChannels.NO_OVERLAY_KEY)
	layout.set_panel_open(false)
	await _scale(ClientSettings.UI_SCALE_DEFAULT)


## **EVERY SURFACE THAT CAN BE UP WHEN `M` IS PRESSED**: it steps aside and comes back, or `M` is
## refused. Nothing but the view and the turn orb is drawn.
func _nothing_stays_drawn() -> void:
	h._canvas_size = CANVASES[0]
	# The three sizes as the game has them: the interface scale applies as it does in play.
	UiScaler.fit_in_harness = true
	UiScaler.apply()
	await h._ensure_canvas()
	h._hud.stage().reset()
	h._hud.release_selection()
	var band_panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(band_panel)
	await h.get_tree().process_frame
	h._hud.set_band_city_panel(band_panel)
	var bar: EventDockPanel = await EventBar.mount(h)
	var push := func() -> void:
		h.MAIN_SCRIPT.forward_screen_layout(h._hud.screen_layout(), _view, bar)
	h._hud.screen_layout_changed.connect(push)
	var parties := PartyForms.new()
	parties.h = h
	parties._trade = TradeCh.new()
	parties._trade.h = h
	await h._settle()

	# What the clean view draws of itself.
	await _press_m()
	var clean := _drawn_outside_view()
	_view.close_map_view()
	await h._settle()

	var hud: HudLayer = h._hud
	var stage: StageController = hud.stage()
	var jobs: Variant = hud._jobs
	var telling: TellingPanel = hud._telling
	var army: ArmyMapController = hud._order_of_battle.map_view_controller()

	await _steps_aside("a work screen (knowledge)", clean, hud.open_knowledge_panel, stage.reset)
	var ask := func() -> void:
		var forks: Array = DocksLegend.new()._pending_forks_fixture()
		hud.update_pending_forks(forks)
		if not hud.is_stage_open():
			hud._turnorb._open_fork_panel(forks[0]["forks"][0])
	var answer := func() -> void:
		hud.update_pending_forks([])
		stage.reset()
	await _steps_aside("a question waiting on an answer", clean, ask, answer)
	for mission: String in ["scout", "trade", "split"]:
		await _steps_aside("the %s form" % mission, clean, parties._open.bind(mission), parties._close)
	var open_job := func() -> void:
		hud.release_selection()
		h._job_patch(BaseFx.food_tile_fixture())
	var close_job := func() -> void:
		jobs.close()
		hud.release_selection()
	await _steps_aside("a job and its build panel", clean, open_job, close_job)
	var pick_unit := func() -> void:
		hud.update_army(ArmyFx.tribe_ten())
		army.show(int((ArmyFx.tribe_ten()[1] as Dictionary)["id"]))
	var drop_unit := func() -> void:
		army.close()
		hud.update_army([])
	await _steps_aside("a unit's card on the map", clean, pick_unit, drop_unit)

	telling.reset()
	var tell := func() -> void:
		telling.ingest_events([{"tick": TellingPanel.OPENING_TICK, "kind": TellingPanel.KIND_NARRATIVE_BEAT,
			"label": "The first fires are lit along the water, and the old ones begin to name the stars."}], 0)
	await _steps_aside("the Telling", clean, tell, telling.reset)
	await _telling_goes_on(telling, tell)

	Probe.set_rows(hud, Probe.rows(hud) + [NeedFx.question_row()])
	hud.set_event_dock(bar)
	var need_panel := func() -> void:
		hud.update_band_alerts(NeedFx.wards())
		hud._needs.show_panel()
	await _steps_aside("the need panel", clean, need_panel, hud._needs.close_panel)
	for listing: Array in [["Needs you", hud._needs.open_view, hud._needs.close_view],
			["All events", hud._eventlog.open, hud._eventlog.close], ["All wards", hud._wards.open, hud._wards.close]]:
		await _steps_aside(listing[0], clean, listing[1], listing[2])
		await _open_view()
		(listing[1] as Callable).call()
		await h._settle()
		await h._settle()
		h._assert_hud("…and opening %s from the map view closes the view and shows it" % listing[0],
			not _view.map_view_open() and hud.screen_layout().listing_open() and hud.is_listing_open())
		(listing[2] as Callable).call()
		await h._settle()

	await _corner_over_panels(hud, jobs, telling, tell, parties)

	var roster := [parties._band(), parties._trade._neighbour_band()]
	var supply := func() -> void:
		hud._supply.refresh(roster, 1)
		hud._supply.open_sheet(roster[0], SupplyController.MODE_SUPPLY, "provisions")
	await _is_refused("the supply sheet", supply, hud.close_supply_sheet)
	var lead := func() -> void:
		hud.update_leaders([LeaderFx.leader(LEADER_ID, "Orrin", 0.0, 0, 0, "")])
		hud._leaders.open_details(LEADER_ID)
	var unlead := func() -> void:
		hud.close_leader_sheet()
		hud.update_leaders([])
	await _is_refused("the leader sheet", lead, unlead)
	await _is_refused(PAUSE, _view.set_modal_menu_open.bind(true), _view.set_modal_menu_open.bind(false))

	h._hud.screen_layout_changed.disconnect(push)
	EventBar.release(h, bar)
	h._hud.set_band_city_panel(null)
	band_panel.queue_free()
	h._hud.update_treaties({"treaties": [], "standing_links": []})
	h._hud.release_selection()
	h._canvas_size = CANVASES[1]
	UiScaler.fit_in_harness = false
	UiScaler.apply()
	await h._settle()


## **THE SMALL LAYOUT'S CORNER OVER A PANEL**: from below the orb, one line over it with the arrows on
## that line, `Map` above, and the rolled Telling in its own place. None lies over another or over a word
## or button on screen; under a big view the Telling is gone.
func _corner_over_panels(hud: HudLayer, jobs: Variant, telling: TellingPanel, tell: Callable,
		parties: Variant) -> void:
	await h._ensure_canvas()
	h._assert_hud("the corner is judged in the small layout", hud.screen_layout().is_small())
	telling.reset()
	tell.call()
	telling.debug_roll_up()
	telling.debug_shut_at(ROLLED)
	var hex := func() -> void: h._show_tile(BaseFx.food_tile_fixture())
	# A job in the bottom panel, its big view shut.
	var job := func() -> void:
		hex.call()
		await h._settle()
		h._job_patch(BaseFx.food_tile_fixture())
		jobs.close_big()
	var need := func() -> void: hud._needs.show_panel()
	var band := func() -> void:
		await parties._open("scout")
		await parties._close()
	var long_row := NeedFx.question_row()
	long_row["label"] = LONG_NEED
	Probe.set_rows(hud, [long_row, NeedFx.first_danger()])
	for picked: Array in [["nothing picked", Callable()], ["a hex", hex], ["a job", job], ["a band", band],
			["the need panel", need]]:
		hud._needs.close_panel()
		jobs.close()
		hud.release_selection()
		await h._settle()
		if (picked[1] as Callable).is_valid():
			await (picked[1] as Callable).call()
		await h._settle()
		await h._settle()
		telling.place()
		await h._settle()
		var parts := _corner_parts(hud)
		var wrong := _crowded(parts)
		var line := hud.turn_orb.find_child("NeedLine", true, false) as Control
		var previous := hud.turn_orb.find_child("NeedPrev", true, false) as Control
		var level := not previous.is_visible_in_tree() or (line.is_visible_in_tree()
			and absf(previous.get_global_rect().get_center().y - line.get_global_rect().get_center().y) <= PIXEL * 2.0)
		var drawn: bool = hud.screen_layout().panel_drawn()
		h._assert_hud("corner, %s: nothing lies over anything (panel %s big %s/%s, %s over %s)" % [picked[0], drawn,
				hud.screen_layout().big_asked(), hud.screen_layout()._big_holder,
				parts.keys(), wrong.slice(0, 3)], wrong.is_empty() and parts.has("Telling")
			and (picked[0] == "nothing picked" or (drawn and level)))
		await h._save("corner_%s" % String(picked[0]).replace(" ", "_"))
	hud._needs.close_panel()
	jobs.close()
	hud.release_selection()
	for large: Array in [["a big view", func() -> void: h._job_patch(BaseFx.food_tile_fixture())], ["Needs you", hud._needs.open_view], ["All events", hud._eventlog.open],
			["All wards", hud._wards.open], ["a work screen", hud.open_knowledge_panel]]:
		(large[1] as Callable).call()
		await h._settle()
		await h._settle()
		h._assert_hud("the Telling steps aside under %s" % large[0], not telling.is_visible_in_tree())
		hud._needs.close_view()
		hud._eventlog.close()
		hud._wards.close()
		hud.stage().reset()
		jobs.close()
		hud.release_selection()
		await h._settle()
		await h._settle()
		h._assert_hud("…and is back after it", telling.is_visible_in_tree())
	telling.reset()


func _corner_parts(hud: HudLayer) -> Dictionary:
	var parts := {"orb": hud.turn_orb.orb_rect()}
	for named: Array in [["NeedLine", hud.turn_orb], ["NeedPrev", hud.turn_orb], ["NeedNext", hud.turn_orb],
			["MapLink", hud], ["TellingRoll", hud]]:
		var control := (named[1] as Node).find_child(named[0], true, false) as Control
		if control != null and control.is_visible_in_tree():
			parts["Telling" if named[0] == "TellingRoll" else named[0]] = control.get_global_rect()
	return parts


## What lies over what: the corner's parts on each other, or on a word or button that is not theirs.
func _crowded(parts: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var names := parts.keys()
	for index in names.size():
		for other in range(index + 1, names.size()):
			if (parts[names[index]] as Rect2).grow(-PIXEL).intersects(parts[names[other]]):
				out.append("%s on %s" % [names[index], names[other]])
	var own: Array[Node] = [h._hud.turn_orb, h._hud._telling]
	for node: Node in h.find_children("*", "Control", true, false):
		if not (node is Label or node is Button) or String(node.get("text")) == "" or node.name == "MapLink" \
				or own.any(func(root: Node) -> bool: return root.is_ancestor_of(node)):
			continue
		var control := node as Control
		if not control.is_visible_in_tree() or _alpha(control) <= 0.0:
			continue
		for part: String in names:
			if (parts[part] as Rect2).grow(-PIXEL).intersects(control.get_global_rect()):
				out.append("%s on `%s`" % [part, control.get("text")])
	return out


## The harness stops the clock, so the pause before the first stroke is ended by hand.
func _telling_goes_on(telling: TellingPanel, tell: Callable) -> void:
	tell.call()
	telling.debug_timeout()
	await _press_m()
	h._assert_hud("…and it is still being written under the view (state %d, ticking %s)"
			% [telling.debug_state(), telling.is_processing()], _view.map_view_open()
		and telling.debug_state() == TellingPanel.State.WRITING and telling.is_processing())
	_view.close_map_view()
	telling.reset()
	await h._settle()


func _steps_aside(what: String, clean: Dictionary, open: Callable, shut: Callable) -> void:
	await open.call()
	await h._settle()
	await h._settle()
	var before := _drawn_outside_view()
	await _press_m()
	var over: Array[String] = []
	var now := _drawn_outside_view()
	for id: int in now:
		if not clean.has(id):
			over.append(now[id])
	var opened: bool = _view.map_view_open()
	await h._save("map_over_%s" % what.validate_filename().replace(" ", "_"))
	_view.close_map_view()
	await h._settle()
	await h._settle()
	var after := _drawn_outside_view()
	var lost: Array[String] = []
	for id: int in before:
		if not after.has(id) and is_instance_id_valid(id):
			lost.append(before[id])
	var stood := before.keys().any(func(id: int) -> bool: return not clean.has(id))
	h._assert_hud("%s steps aside and comes back (stood %s, view %s, over %s, not back %s)" % [what, stood, opened,
			over.slice(0, 3), lost.slice(0, 3)], stood and opened and over.is_empty() and lost.is_empty())
	await shut.call()
	await h._settle()


func _is_refused(what: String, open: Callable, shut: Callable) -> void:
	var clean := _drawn_outside_view()
	await open.call()
	await h._settle()
	var stood := _drawn_outside_view().keys().any(func(id: int) -> bool: return not clean.has(id))
	await _press_m()
	h._assert_hud("with %s up (drawn %s), `M` is refused" % [what, stood],
		(stood or what == PAUSE) and not _view.map_view_open())
	_view.close_map_view()
	await shut.call()
	await h._settle()


func _press_m() -> void:
	for pressed: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_M
		event.physical_keycode = KEY_M
		event.pressed = pressed
		h.get_viewport().push_input(event)
		await h.get_tree().process_frame
	await h._settle()
	await h._settle()


## Everything on screen that paints, outside the view, its panel and the turn orb, by instance id.
func _drawn_outside_view() -> Dictionary:
	var out := {}
	var mine: Array[Node] = [_view, _view._minimap.panel, h._hud.turn_orb]
	var window: Rect2 = h.get_viewport().get_visible_rect()
	for node: Node in h.find_children("*", "", true, false):
		if mine.any(func(root: Node) -> bool: return root == node or root.is_ancestor_of(node)):
			continue
		if node is Window:
			if (node as Window).visible:
				out[node.get_instance_id()] = String(node.get_path())
			continue
		var item := node as CanvasItem
		if item == null or not item.is_visible_in_tree() or _alpha(item) <= 0.0:
			continue
		if item is Control:
			var box := (item as Control).get_global_rect()
			if not box.has_area() or not box.intersects(window):
				continue
		var paints := (node is Label or node is Button) and (String(node.get("text")) != "" or (node is Button and node.icon != null))
		paints = paints or (node is TextureRect and node.texture != null) or node is Panel or node is PanelContainer
		paints = paints or (node.get_script() != null and node.has_method("_draw"))
		if paints:
			out[node.get_instance_id()] = "%s %s" % [String(node.get_path()).right(70), node.get("text") if node.get("text") != null else ""]
	return out


func _alpha(item: CanvasItem) -> float:
	var alpha := item.self_modulate.a
	var at: Node = item
	while at is CanvasItem:
		alpha *= (at as CanvasItem).modulate.a
		at = at.get_parent()
	return alpha


func _open_view() -> void:
	_view.open_map_view()
	await h._settle()
	await h._settle()


func _developer_picker() -> void:
	var inspector: Node = InspectorScene.instantiate()
	h.add_child(inspector)
	var page: Node = inspector.get_node("RootPanel/TabContainer/Map")
	page.set_map_view(_view)
	var picker := page.find_child("DeveloperOverlayPicker", true, false) as OptionButton
	var offered: Array[String] = []
	for index in picker.item_count:
		offered.append(picker.get_item_text(index))
	var listed: Array[String] = []
	for row: Dictionary in OverlayChannels.map_rows(_view):
		listed.append(String(row["key"]))
	h._assert_hud("the developer overlays are the Inspector's and not the view's (%s; view %s)" % [offered, listed],
		picker.item_count > 1 and listed.all(func(key: String) -> bool: return not OverlayChannels.DEVELOPER_KEYS.has(key)))
	inspector.queue_free()


## The member is assigned, never `set_ui_scale`, which would write the settings file.
func _scale(value: float) -> void:
	ClientSettings.ui_scale = value
	ClientSettings.changed.emit()
	await h._settle()


func _bad_controls(root: Control) -> Array[String]:
	var out: Array[String] = []
	var window: Rect2 = h.get_viewport().get_visible_rect().grow(PIXEL)
	for node: Node in root.find_children("*", "Control", true, false):
		var control := node as Control
		if control.is_queued_for_deletion() or not control.is_visible_in_tree():
			continue
		if control is ScrollContainer:
			out.append("scroll %s" % control.name)
		var words := control is Label or control is Button
		if words and String(control.get("text")) != "" and control.get_theme_font_size("font_size") < SMALLEST_TEXT:
			out.append("%s at %d" % [control.get("text"), control.get_theme_font_size("font_size")])
		var box := control.get_global_rect()
		if words and not window.encloses(box):
			out.append("off screen %s" % control.name)
		if words and box.end.x > root.get_global_rect().end.x + PIXEL:
			out.append("past the panel %s" % control.get("text"))
	return out


func _show(reach: Vector2i) -> void:
	var total := GRID.x * GRID.y
	var vis := PackedFloat32Array()
	vis.resize(total)
	var terrain: Array = []
	terrain.resize(total)
	for i in total:
		var col := i % GRID.x
		var row := i / GRID.x
		vis[i] = 1.0 if absi(col - HOME.x) <= reach.x and absi(row - HOME.y) <= reach.y else 0.0
		terrain[i] = LAND_IDS[(col / 3 + row / 3) % LAND_IDS.size()]
	var channels := {"visibility": {"label": "Fog of War", "description": "", "normalized": vis, "raw": vis}}
	_view.display_snapshot({
		"grid": {"width": GRID.x, "height": GRID.y, "wrap_horizontal": true},
		"overlays": {"terrain": terrain, "channels": channels, "channel_order": PackedStringArray(channels.keys())},
		"populations": [], "herds": [],
	})
