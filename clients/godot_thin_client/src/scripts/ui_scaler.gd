extends Node

## The INTERFACE SCALE applier — the one and only writer of `Window.content_scale_factor`.
##
## It turns the window size and `ClientSettings.ui_scale` into one factor (`factor_for`, the size
## rule) and sets the window's minimum size; no theme, no font, no layout. Setting
## `content_scale_factor = s` shrinks the logical viewport by exactly `s` (with the project's
## `canvas_items` stretch and `expand` aspect, a 1920-wide base becomes 1280 at 1.5), so every UI
## `CanvasLayer`, every anchor and all GUI input re-lay-out at the new size with no code change —
## which is why nothing in the HUD had to be touched for this setting to exist.
##
## **The map is NOT scaled by it.** `MapView` counter-scales itself by `1 / factor` (`factor_of`, and
## `factor_changed` to hear of a new one), so the world holds still while the chrome around it grows.
## That compensation belongs to `MapView` — this autoload deliberately holds no handle to it, and must
## not grow one.
##
## **It is an autoload, and that is load-bearing**: the setting has to hold on the landing screen
## (which has no `Main`) and survive the `LandingScreen.tscn` -> `Main.tscn` swap. It must also be
## declared AFTER `ClientSettings` in `project.godot`'s `[autoload]` block — autoload `_ready` runs
## in declaration order, and this one reads that one.

## Emitted after the window's `content_scale_factor` moved.
signal factor_changed

## **The smallest window the game can be dragged to, in screen POINTS.** The UI is laid out at
## 1920x1080 and the stretch shrinks the whole of it to fit the window's tighter side, so a narrow
## window renders every font at a fraction of its size; this floor keeps that above two-thirds.
## Points, not pixels: on a 2x Retina screen a pixel floor would still allow a window half this size.
const MIN_WINDOW_SIZE := Vector2i(1280, 720)

## The base the stretch is measured against when the window carries no `content_scale_size`.
const DEFAULT_BASE := Vector2i(1920, 1080)
## A window at least this big (in pixels) draws the 1080p layout at full size; a smaller one shrinks
## the layout from this size.
const FULL_SIZE_FLOOR := Vector2(1280.0, 800.0)
## The logical canvas is never smaller than this, whatever the slider says.
const MIN_CANVAS := Vector2(1280.0, 720.0)
## A change of factor smaller than this is not a change.
const FACTOR_EPSILON := 0.0001
## Meta a `SubViewport` carries to say which factor its contents are drawn at.
const FACTOR_META := &"interface_factor"

## The harnesses run this project without booting it as the game, and keep the plain `ui_scale` factor
## unless they set this.
static var fit_in_harness := false

var _booted_as_game := false


func _ready() -> void:
	apply()
	ClientSettings.changed.connect(apply)
	get_window().size_changed.connect(apply)
	# Deferred: `current_scene` is not set until the main scene exists, after the autoloads.
	_on_scene_ready.call_deferred()


## **The size rule**, from the window's pixels, the stretch base and the Interface scale slider.
##
## `stretch` is what `canvas_items` + `expand` already applies. Below 1 (a window smaller than the
## base) `fit` cancels it, down to `FULL_SIZE_FLOOR`, so the layout draws at full size; the slider then
## multiplies, and the result is capped so the logical canvas never falls under `MIN_CANVAS`.
static func factor_for(window: Vector2, base: Vector2, ui_scale: float) -> float:
	var stretch := minf(window.x / base.x, window.y / base.y)
	if stretch <= 0.0:
		return ui_scale
	var fit := 1.0
	if stretch < 1.0:
		if window.x >= FULL_SIZE_FLOOR.x and window.y >= FULL_SIZE_FLOOR.y:
			fit = 1.0 / stretch
		else:
			fit = minf(window.x / FULL_SIZE_FLOOR.x, window.y / FULL_SIZE_FLOOR.y) / stretch
	var cap := minf(window.x / MIN_CANVAS.x, window.y / MIN_CANVAS.y) / stretch
	return minf(fit * ui_scale, cap)


## The logical canvas a window of `window` pixels gets at `ui_scale`.
static func canvas_for(window: Vector2, base: Vector2, ui_scale: float) -> Vector2:
	var stretch := minf(window.x / base.x, window.y / base.y)
	return window / (stretch * factor_for(window, base, ui_scale))


## The factor `viewport`'s contents are drawn at: a `SubViewport` says so itself (`FACTOR_META`), the
## window carries it in `content_scale_factor`.
static func factor_of(viewport: Viewport) -> float:
	if viewport.has_meta(FACTOR_META):
		return float(viewport.get_meta(FACTOR_META))
	if viewport is Window:
		return (viewport as Window).content_scale_factor
	return ClientSettings.ui_scale


## Push the factor onto the window. `ClientSettings` has already clamped `ui_scale` to
## [UI_SCALE_MIN, UI_SCALE_MAX]. Assigning a new factor re-emits `size_changed`, and the second pass
## finds nothing to change.
func apply() -> void:
	var window := get_window()
	var factor := ClientSettings.ui_scale
	if _booted_as_game or fit_in_harness:
		var base := window.content_scale_size
		if base.x <= 0 or base.y <= 0:
			base = DEFAULT_BASE
		factor = factor_for(Vector2(window.size), Vector2(base), ClientSettings.ui_scale)
	if absf(window.content_scale_factor - factor) < FACTOR_EPSILON:
		return
	window.content_scale_factor = factor
	factor_changed.emit()


## Only when the client booted AS THE GAME (the frame-rate governor's test, `ClientSettings`): the
## preview harnesses run this project too and pin windows of their own, smaller than the floor.
func _on_scene_ready() -> void:
	var scene := get_tree().current_scene
	var main_scene := String(ProjectSettings.get_setting("application/run/main_scene", ""))
	if scene == null or scene.scene_file_path != main_scene:
		return
	_booted_as_game = true
	var points_to_pixels := DisplayServer.screen_get_scale(get_window().current_screen)
	get_window().min_size = Vector2i(Vector2(MIN_WINDOW_SIZE) * points_to_pixels)
	apply()
