extends Node

## **The new look over a real picture**: the glass on a map screenshot, every `LookStyle` builder on it,
## and the paintings `HudPaintingVocab` picks. Run it through
## `scripts/preview.sh res://tools/look_preview.tscn`; it writes `ui_preview_out/look_*.png`.
## Each size is a `SubViewport` of the window's pixels holding the canvas the size rule gives it.

const UiScalerScript := preload("res://src/scripts/ui_scaler.gd")
const TAG := "look_preview"
const FAIL_FORMAT := "%s: FAIL — %s"
const OUT_DIR := "res://ui_preview_out"
## A real map, from the website's screenshot (it has no HUD over it).
const BACKDROP := "res://../../site/art/shot-map.webp"
const SIZES: Array[Vector2i] = [Vector2i(1920, 1080), Vector2i(1280, 800)]
const BASE := Vector2(1920, 1080)
const SETTLE_FRAMES := 40
const EVENTS_HEIGHT := 140.0
const CORNER := Vector2(236, 300)
const COLUMN_WIDTH := 218.0
const THUMB := Vector2(180, 120)

var _failures: int = 0
@onready var _watchdog: Node = $Watchdog


func _ready() -> void:
	DirAccess.make_dir_absolute(OUT_DIR)
	print("%s: renderer %s" % [TAG, RenderingServer.get_current_rendering_method()])
	var backdrop := Image.load_from_file(ProjectSettings.globalize_path(BACKDROP))
	if backdrop == null:
		_fail("no backdrop at %s" % BACKDROP)
	else:
		var texture := ImageTexture.create_from_image(backdrop)
		for size in SIZES:
			await _shoot(texture, size, true)
		await _shoot(texture, SIZES[0], false)
	GlassLayer.blur_enabled = true
	_watchdog.call("disarm")
	print("%s: %s" % [TAG, "PASS" if _failures == 0 else "%d failure(s)" % _failures])
	get_tree().quit(0 if _failures == 0 else 1)


func _fail(message: String) -> void:
	_failures += 1
	push_error(FAIL_FORMAT % [TAG, message])


func _settle() -> void:
	_watchdog.call("note_progress")
	for _i in range(SETTLE_FRAMES):
		await get_tree().process_frame
		RenderingServer.force_draw(false)


func _shoot(backdrop: Texture2D, pixels: Vector2i, blur: bool) -> void:
	GlassLayer.blur_enabled = blur
	var canvas: Vector2 = UiScalerScript.canvas_for(Vector2(pixels), BASE, 1.0)
	var view := SubViewport.new()
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.size = pixels
	view.size_2d_override = Vector2i(canvas.round())
	view.size_2d_override_stretch = true
	view.gui_embed_subwindows = true
	add_child(view)

	var map := TextureRect.new()
	map.texture = backdrop
	map.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	map.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	map.size = canvas
	view.add_child(map)

	var hud := CanvasLayer.new()
	view.add_child(hud)
	var glass := GlassLayer.new()
	hud.add_child(glass)
	var root := Control.new()
	root.theme = LookStyle.theme()
	root.size = canvas
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(root)
	await get_tree().process_frame

	var layout := ScreenLayout.compute(canvas, {}, EVENTS_HEIGHT, CORNER, true)
	var panel: Rect2 = layout[ScreenLayout.PANEL]
	var events: Rect2 = layout[ScreenLayout.EVENTS]
	var corner: Rect2 = layout[ScreenLayout.CORNER]
	glass.set_pane(&"panel", panel, GlassLayer.bottom_panel_fades())
	glass.set_pane(&"events", events, GlassLayer.events_fades(events.size.y))
	glass.set_pane(&"corner", corner, GlassLayer.corner_fades())
	# A detail card over the busiest part of the map, where the blur has something to show.
	var card := Rect2(canvas * Vector2(0.34, 0.4), Vector2(ScreenLayout.CARD_TEXT_WIDTH, canvas.y * 0.3))
	glass.set_pane(&"card", card, GlassLayer.solid_fades())
	_at(root, LookStyle.heading("Glass over the map"), card.position + Vector2(20, 8))
	_at(root, LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET,
		"fertile, hospitable, lost in 2 turns, 5,000"), card.position + Vector2(20, 60))
	_events_sample(root, events)
	_panel_sample(root, layout[ScreenLayout.PANEL_TEXT])
	_thumbs(root, canvas)
	var popup := _popup_sample(root, canvas)
	await _settle()

	var name := "look_%dx%d%s" % [pixels.x, pixels.y, "" if blur else "_flat"]
	var image := view.get_texture().get_image()
	if image == null:
		_fail("no picture for %s (run windowed, never --headless)" % name)
	else:
		var path := OUT_DIR.path_join(name + ".png")
		image.save_png(path)
		print("%s: wrote %s, canvas %s" % [TAG, path, canvas.round()])
	if not popup.visible:
		_fail("the popup over the glass is not showing")
	view.queue_free()
	await get_tree().process_frame


func _at(parent: Control, child: Control, position: Vector2) -> Control:
	parent.add_child(child)
	child.position = position
	return child


func _events_sample(root: Control, events: Rect2) -> void:
	var origin := events.position + Vector2(72, 6)
	_at(root, LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.DANGER,
		"Hide, fibre and bone will run short at the benches"), origin)
	_at(root, LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.INK,
		"The Sovrak tribe becomes a city"), origin + Vector2(0, 38))
	_at(root, LookStyle.link("All events"), origin + Vector2(0, 70))


func _panel_sample(root: Control, text: Rect2) -> void:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 26)
	line.add_child(LookStyle.heading("Alluvial plain"))
	var quiet := LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET, "fertile, hospitable, by a river")
	quiet.size_flags_vertical = Control.SIZE_SHRINK_END
	line.add_child(quiet)
	var lit := LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.GOLD, "gypsy 0123456789")
	lit.size_flags_vertical = Control.SIZE_SHRINK_END
	line.add_child(lit)
	_at(root, line, text.position)

	var verbs := HBoxContainer.new()
	verbs.add_theme_constant_override("separation", 24)
	verbs.add_child(LookStyle.link("Attack"))
	verbs.add_child(LookStyle.link("Send recon"))
	var dim := LookStyle.link("Split")
	LookStyle.set_link_enabled(dim, false, "Too few people to split")
	verbs.add_child(dim)
	var focused := LookStyle.link("Focused")
	verbs.add_child(focused)
	verbs.add_child(LookStyle.close_button())
	root.add_child(verbs)
	verbs.reset_size()
	verbs.position = Vector2(text.end.x - verbs.size.x, text.position.y - 4)
	focused.grab_focus()

	var top := text.position.y + 52
	var step := minf(COLUMN_WIDTH, text.size.x / 5.0)
	for i in range(5):
		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", 2)
		_at(root, column, Vector2(text.position.x + step * i, top))
		column.add_child(LookStyle.text(LookStyle.NAME_SIZE, LookStyle.Tone.QUIET,
			["Wild emmer farm", "Deadfall", "Morale", "How sure", "Grazing"][i]))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		column.add_child(row)
		match i:
			0:
				row.add_child(LookStyle.figure("5"))
				row.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.DANGER, "lost in 2 turns"))
				var stepper := LookStyle.stepper("5")
				column.add_child(stepper)
			1:
				row.add_child(LookStyle.figure("10"))
				row.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.DANGER, "10 sleds short"))
				var stepper := LookStyle.stepper("0")
				stepper.set_bounds(false, true, "Nobody is working here")
				column.add_child(stepper)
			2:
				row.add_child(LookStyle.figure("14%"))
				column.add_child(LookStyle.bar(14, 100, 60, LookStyle.Tone.DANGER))
				column.add_child(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET, "falling"))
			3:
				column.add_child(LookStyle.pips(3))
				column.add_child(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.QUIET, "seen this turn"))
			4:
				row.add_child(LookStyle.figure("110"))
				row.add_child(LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET, "of 150"))
				column.add_child(LookStyle.bar(110, 150))
				column.add_child(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.OFF, "switched off"))


## The paintings the vocabulary picks, one per kind of asking.
func _thumbs(root: Control, canvas: Vector2) -> void:
	var picks := [
		["land, farmed", HudPaintingVocab.for_land(10, [HudPaintingVocab.JOB_FARM])],
		["land, unworked", HudPaintingVocab.for_land(10)],
		["quarry", HudPaintingVocab.for_land(24, [HudPaintingVocab.JOB_QUARRY])],
		["sea", HudPaintingVocab.for_land(0)],
		["herd", HudPaintingVocab.for_herd("Wild Aurochs", false)],
		["pen", HudPaintingVocab.for_herd("Wild Aurochs", true)],
		["store", HudPaintingVocab.for_store()],
		["rival army", HudPaintingVocab.for_army(false)],
	]
	var grid := GridContainer.new()
	grid.columns = 2
	for pick: Array in picks:
		var box := VBoxContainer.new()
		var painting: Dictionary = pick[1]
		var frame := TextureRect.new()
		frame.custom_minimum_size = THUMB
		frame.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		frame.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		if not painting.is_empty():
			frame.texture = HudPaintingVocab.texture(painting[HudPaintingVocab.PATH])
		box.add_child(frame)
		box.add_child(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.INK,
			"%s%s" % [pick[0], " (none)" if painting.is_empty() else ""]))
		grid.add_child(box)
	_at(root, grid, Vector2(canvas.x - THUMB.x * 2 - 20, 12))


## A popup window over the glass and a tooltip-styled box: neither is read by the glass.
func _popup_sample(root: Control, canvas: Vector2) -> PopupPanel:
	var popup := PopupPanel.new()
	popup.theme = LookStyle.theme()
	popup.add_theme_stylebox_override("panel", LookStyle.solid_panel())
	popup.add_child(LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.INK, "A popup stays solid brown"))
	root.add_child(popup)
	popup.popup(Rect2i(Vector2i(canvas * Vector2(0.12, 0.3)), Vector2i(10, 10)))
	return popup
