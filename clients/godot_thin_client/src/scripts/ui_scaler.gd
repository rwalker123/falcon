extends Node

## The INTERFACE SCALE applier — the one and only writer of `Window.content_scale_factor`.
##
## It reads `ClientSettings.ui_scale` and sets the window's minimum size; no theme, no font, no
## layout. Setting `content_scale_factor = s` shrinks the logical viewport by exactly `s` (with the
## project's `canvas_items` stretch and `expand` aspect, a 1920-wide base becomes 1280 at 1.5), so every UI
## `CanvasLayer`, every anchor and all GUI input re-lay-out at the new size with no code change —
## which is why nothing in the HUD had to be touched for this setting to exist.
##
## **The map is NOT scaled by it.** `MapView` counter-scales itself by `1 / ui_scale` off the same
## setting, so the world holds still while the chrome around it grows. That compensation belongs to
## `MapView` — this autoload deliberately holds no handle to it, and must not grow one.
##
## **It is an autoload, and that is load-bearing**: the setting has to hold on the landing screen
## (which has no `Main`) and survive the `LandingScreen.tscn` -> `Main.tscn` swap. It must also be
## declared AFTER `ClientSettings` in `project.godot`'s `[autoload]` block — autoload `_ready` runs
## in declaration order, and this one reads that one.

## **The smallest window the game can be dragged to, in screen POINTS.** The UI is laid out at
## 1920x1080 and the stretch shrinks the whole of it to fit the window's tighter side, so a narrow
## window renders every font at a fraction of its size; this floor keeps that above two-thirds.
## Points, not pixels: on a 2x Retina screen a pixel floor would still allow a window half this size.
const MIN_WINDOW_SIZE := Vector2i(1280, 720)


func _ready() -> void:
	_apply_ui_scale()
	ClientSettings.changed.connect(_apply_ui_scale)
	# Deferred: `current_scene` is not set until the main scene exists, after the autoloads.
	_apply_min_window_size.call_deferred()


## Only when the client booted AS THE GAME (the frame-rate governor's test, `ClientSettings`): the
## preview harnesses run this project too and pin windows of their own, smaller than this floor.
func _apply_min_window_size() -> void:
	var scene := get_tree().current_scene
	var main_scene := String(ProjectSettings.get_setting("application/run/main_scene", ""))
	if scene == null or scene.scene_file_path != main_scene:
		return
	var points_to_pixels := DisplayServer.screen_get_scale(get_window().current_screen)
	get_window().min_size = Vector2i(Vector2(MIN_WINDOW_SIZE) * points_to_pixels)

## Push the persisted interface scale onto the window. `ClientSettings` has already clamped it to
## [UI_SCALE_MIN, UI_SCALE_MAX], so there is nothing to re-validate here.
func _apply_ui_scale() -> void:
	get_window().content_scale_factor = ClientSettings.ui_scale
