extends Node
class_name MinimapPanel
## Minimap panel component for the 2D map view.
##
## Handles UI setup, aspect ratio sizing, and click-to-pan interaction.
## Configuration loaded from heightfield_config.json, with fallback defaults.
##
## UI Hierarchy (created by setup()):
##   CanvasLayer (layer 102)
##     └─ anchor (Control, bottom-right positioned)
##         └─ panel (PanelContainer)
##             └─ texture_rect (TextureRect, STRETCH_KEEP_ASPECT_CENTERED)
##                 ├─ viewport_indicator (Control, for draw callbacks)
##                 └─ overlay_picker (OverlayPicker, straddling the panel's TOP BORDER)
##
## Usage:
##   var minimap := MinimapPanel.new()
##   add_child(minimap)
##   minimap.setup(self)
##   minimap.pan_requested.connect(_on_pan)
##   minimap.set_texture(my_texture)
##   minimap.set_grid_size(width, height)
##
## The parent view must provide:
##   - A texture (rendered Image of the map)
##   - A draw callback for viewport_indicator (connected via connect_indicator_draw)
##   - A handler for pan_requested signal to convert normalized coords to view coords

## Emitted when user clicks/drags on minimap. Position is normalized (0-1) within texture.
signal pan_requested(normalized_pos: Vector2)
## Emitted when drag interaction begins.
signal drag_started()
## Emitted when drag interaction ends.
signal drag_ended()

const CONFIG_PATH := "res://src/data/heightfield_config.json"

# CanvasLayer index for the floating minimap. Chosen to sit above the HUD/inspector layers.
const MINIMAP_CANVAS_LAYER := 102

# Fallback defaults (overridden by config if available)
const DEFAULT_BASE_HEIGHT := 220
const DEFAULT_MIN_WIDTH := 140.0
const DEFAULT_MAX_WIDTH := 520.0
const DEFAULT_MARGIN := 16.0

# The default panel style's border width and content inset. Named because the overlay picker docks on
# the BORDER and has to be lifted by exactly this much to straddle it — a bare literal in three places
# would be three chances for the button to drift off the line it is meant to sit on. A caller that
# passes its own `style` owns its own insets; no caller does today.
const PANEL_BORDER_WIDTH := 2
## The most the small map may take of the corner, however wide the world.
const EMBEDDED_MAX_WIDTH := 300.0
const PANEL_CORNER_RADIUS := 4
const PANEL_CONTENT_MARGIN := 4
# How far in from the panel's right edge the picker button sits.
const PICKER_INSET := 6.0

# Loaded config values
var _base_height: int = DEFAULT_BASE_HEIGHT
var _embedded_height: int = 80  # Smaller height for embedded mode
var _min_width: float = DEFAULT_MIN_WIDTH
var _max_width: float = DEFAULT_MAX_WIDTH

var canvas_layer: CanvasLayer
var anchor: Control
var panel: PanelContainer
var texture_rect: TextureRect
var viewport_indicator: Control
## The map-overlay picker docked on the panel's top border. Created by both setup paths;
## `MinimapController` is what hands it the MapView it drives.
var overlay_picker: OverlayPicker = null

var _drag_active: bool = false
var _margin: float = DEFAULT_MARGIN
var _grid_width: int = 0
var _grid_height: int = 0

## Load minimap configuration from JSON file.
func _load_config() -> void:
	if not FileAccess.file_exists(CONFIG_PATH):
		return
	var file := FileAccess.open(CONFIG_PATH, FileAccess.READ)
	if file == null:
		push_warning("[MinimapPanel] Failed to open config: " + CONFIG_PATH)
		return
	var text := file.get_as_text()
	file.close()
	var json = JSON.parse_string(text)
	if json == null:
		push_warning("[MinimapPanel] Failed to parse JSON config: " + CONFIG_PATH)
		return
	if json is Dictionary and json.has("minimap"):
		var cfg: Dictionary = json["minimap"]
		_base_height = int(cfg.get("base_height", DEFAULT_BASE_HEIGHT))
		_embedded_height = int(cfg.get("embedded_height", 80))
		_min_width = float(cfg.get("min_width", DEFAULT_MIN_WIDTH))
		_max_width = float(cfg.get("max_width", DEFAULT_MAX_WIDTH))
		_margin = float(cfg.get("margin", DEFAULT_MARGIN))

## Initialize the minimap panel UI hierarchy.
## parent: Node to add the CanvasLayer to
## layer_index: CanvasLayer layer number (default 102)
## margin: Distance from screen edge (uses config value if not specified)
## style: Optional StyleBox for the panel (null = default semi-transparent)
func setup(parent: Node, layer_index: int = MINIMAP_CANVAS_LAYER, margin: float = -1.0, style: StyleBox = null) -> void:
	_load_config()
	if margin >= 0.0:
		_margin = margin

	# Create CanvasLayer
	canvas_layer = CanvasLayer.new()
	canvas_layer.layer = layer_index
	canvas_layer.name = "MinimapLayer"
	parent.add_child(canvas_layer)

	# Create anchor control for bottom-right positioning
	anchor = Control.new()
	anchor.anchor_left = 1.0
	anchor.anchor_right = 1.0
	anchor.anchor_top = 1.0
	anchor.anchor_bottom = 1.0
	# Placeholder extents; the real width/height are set by resize_to_aspect()
	# once the grid size is known. -300 just gives a sane pre-layout footprint.
	anchor.offset_left = -300.0
	anchor.offset_right = -_margin
	anchor.offset_top = -300.0
	anchor.offset_bottom = -_margin
	canvas_layer.add_child(anchor)

	# Create panel container
	panel = PanelContainer.new()
	panel.name = "MinimapPanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)

	# Apply style
	if style != null:
		panel.add_theme_stylebox_override("panel", style)
	else:
		var default_style := StyleBoxFlat.new()
		default_style.bg_color = Color(0.1, 0.1, 0.15, 0.85)
		default_style.border_color = Color(0.3, 0.35, 0.4, 1.0)
		default_style.set_border_width_all(PANEL_BORDER_WIDTH)
		default_style.set_corner_radius_all(PANEL_CORNER_RADIUS)
		default_style.content_margin_left = PANEL_CONTENT_MARGIN
		default_style.content_margin_top = PANEL_CONTENT_MARGIN
		default_style.content_margin_right = PANEL_CONTENT_MARGIN
		default_style.content_margin_bottom = PANEL_CONTENT_MARGIN
		panel.add_theme_stylebox_override("panel", default_style)
	anchor.add_child(panel)

	# Create texture rect for minimap content
	texture_rect = TextureRect.new()
	texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	# Minimap is a 1px-per-hex raster upscaled into the panel; nearest filtering
	# keeps it crisp instead of the blurry linear default.
	texture_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	texture_rect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texture_rect.size_flags_vertical = Control.SIZE_EXPAND_FILL
	texture_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	texture_rect.gui_input.connect(_on_gui_input)
	panel.add_child(texture_rect)

	# Create viewport indicator overlay
	viewport_indicator = Control.new()
	viewport_indicator.name = "ViewportIndicator"
	viewport_indicator.mouse_filter = Control.MOUSE_FILTER_IGNORE
	viewport_indicator.set_anchors_preset(Control.PRESET_FULL_RECT)
	texture_rect.add_child(viewport_indicator)

	_build_overlay_picker()

## Initialize the minimap panel UI for embedding within an existing container.
## Unlike setup(), this does NOT create a CanvasLayer - the panel is added directly
## to the provided container and participates in normal layout flow.
##
## container: Control node to add the minimap panel to (e.g., MarginContainer in BottomBar)
## style: Optional StyleBox for the panel (null = default semi-transparent)
func setup_embedded(container: Control, style: StyleBox = null) -> void:
	_load_config()

	# Skip CanvasLayer and anchor - embed directly in container
	canvas_layer = null
	anchor = null

	# Create panel container as direct child
	panel = PanelContainer.new()
	panel.name = "MinimapPanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	# Apply style
	if style != null:
		panel.add_theme_stylebox_override("panel", style)
	else:
		var default_style := StyleBoxFlat.new()
		default_style.bg_color = Color(0.1, 0.1, 0.15, 0.85)
		default_style.border_color = Color(0.3, 0.35, 0.4, 1.0)
		default_style.set_border_width_all(PANEL_BORDER_WIDTH)
		default_style.set_corner_radius_all(PANEL_CORNER_RADIUS)
		default_style.content_margin_left = PANEL_CONTENT_MARGIN
		default_style.content_margin_top = PANEL_CONTENT_MARGIN
		default_style.content_margin_right = PANEL_CONTENT_MARGIN
		default_style.content_margin_bottom = PANEL_CONTENT_MARGIN
		panel.add_theme_stylebox_override("panel", default_style)
	container.add_child(panel)

	# Create texture rect
	texture_rect = TextureRect.new()
	texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	# Minimap is a 1px-per-hex raster upscaled into the panel; nearest filtering
	# keeps it crisp instead of the blurry linear default.
	texture_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	texture_rect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texture_rect.size_flags_vertical = Control.SIZE_EXPAND_FILL
	texture_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	texture_rect.gui_input.connect(_on_gui_input)
	panel.add_child(texture_rect)

	# Create viewport indicator overlay
	viewport_indicator = Control.new()
	viewport_indicator.name = "ViewportIndicator"
	viewport_indicator.mouse_filter = Control.MOUSE_FILTER_IGNORE
	viewport_indicator.set_anchors_preset(Control.PRESET_FULL_RECT)
	texture_rect.add_child(viewport_indicator)

	_build_overlay_picker()

## Dock the map-overlay picker on the panel's TOP BORDER (`docs/plan_knowledge_screen.md` §6a).
##
## **IT HANGS OFF `texture_rect`, WHICH IS NEITHER A CONTAINER NOR A CLIPPER.** Both nodes above it
## lay a second child out on top of the first — `panel` is a `PanelContainer`, and embedded, its own
## parent is a `MarginContainer` — so the picker would cover the map in either. A `TextureRect` frees
## its children to sit where they are put, and does not clip the part of the button that reaches above
## its own top edge, which is what puts the button ON the border rather than inside the map.
##
## It is added LAST, after `viewport_indicator`, so it draws over the indicator rather than under it.
## It is a BAR of four buttons — the eye, the channel menu, the legend and the map layers — so the reservation
## is `OverlayPicker.BAR_WIDTH`, not one button's.
func _build_overlay_picker() -> void:
	overlay_picker = OverlayPicker.new()
	overlay_picker.name = "OverlayPicker"
	overlay_picker.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	overlay_picker.offset_left = -(OverlayPicker.BAR_WIDTH + PICKER_INSET)
	overlay_picker.offset_right = -PICKER_INSET
	# GROW LEFTWARD from the right anchor. `BAR_WIDTH` is the nominal reservation, but a button's
	# stylebox padding makes it wider than `BUTTON_SIZE`, and a Control grows toward its END by default
	# — so the bar spilled right, past the panel's edge, and the third button fell off the viewport in
	# the floating mount.
	overlay_picker.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	# Lifted by the content inset plus half the button, so the border line runs through its middle.
	overlay_picker.offset_top = -(OverlayPicker.BUTTON_SIZE * 0.5) - float(PANEL_CONTENT_MARGIN)
	overlay_picker.offset_bottom = overlay_picker.offset_top + OverlayPicker.BUTTON_SIZE
	texture_rect.add_child(overlay_picker)

## Check if this minimap is in embedded mode (no CanvasLayer).
func is_embedded() -> bool:
	return canvas_layer == null and panel != null

## Set the texture to display in the minimap.
func set_texture(tex: Texture2D) -> void:
	if texture_rect != null:
		texture_rect.texture = tex

## Update the grid dimensions for aspect ratio calculation.
func set_grid_size(width: int, height: int) -> void:
	_grid_width = width
	_grid_height = height
	resize_to_aspect()

## Show or hide the minimap.
func set_visible(visible: bool) -> void:
	if canvas_layer != null:
		canvas_layer.visible = visible
	elif panel != null:
		panel.visible = visible

## Check if the minimap is visible.
func is_visible() -> bool:
	if canvas_layer != null:
		return canvas_layer.visible
	if panel != null:
		return panel.visible
	return false

## Calculate the map aspect ratio.
func get_aspect_ratio() -> float:
	if _grid_width > 0 and _grid_height > 0:
		return float(_grid_width) / float(_grid_height)
	return 1.0

## Resize the panel to match the map aspect ratio.
func resize_to_aspect() -> void:
	if panel == null or _grid_width == 0 or _grid_height == 0:
		return

	var map_aspect := get_aspect_ratio()
	# Use smaller height for embedded mode
	var target_height := float(_embedded_height if is_embedded() else _base_height)
	var widest := minf(_max_width, EMBEDDED_MAX_WIDTH) if is_embedded() else float(_max_width)
	var target_width := clampf(target_height * map_aspect, _min_width, widest)

	panel.custom_minimum_size = Vector2(target_width, target_height)

	# Only update anchor offsets if in floating mode (anchor exists)
	if anchor != null:
		anchor.offset_left = -(target_width + _margin)
		anchor.offset_top = -(target_height + _margin)

## Get the display rect of the texture within the TextureRect.
##
## Because TextureRect uses STRETCH_KEEP_ASPECT_CENTERED, the actual texture
## may not fill the entire control. This method calculates where the texture
## is actually rendered, accounting for letterboxing/pillarboxing.
##
## Returns: Rect2 with position and size of the texture display area in local coords.
##          Returns empty Rect2 if texture or container is invalid.
##
## Example: If container is 200x200 and texture is 400x200 (2:1 aspect):
##   - Texture fits to width: display_size = (200, 100)
##   - Centered vertically: display_pos = (0, 50)
##   - Result: Rect2(0, 50, 200, 100)
func get_texture_display_rect() -> Rect2:
	if texture_rect == null or texture_rect.texture == null:
		return Rect2()

	var tex_size := texture_rect.texture.get_size()
	var container_size := texture_rect.size

	if tex_size.x <= 0 or tex_size.y <= 0:
		return Rect2()
	if container_size.x <= 0 or container_size.y <= 0:
		return Rect2()

	var tex_aspect := tex_size.x / tex_size.y
	var container_aspect := container_size.x / container_size.y

	var display_size: Vector2
	var display_pos: Vector2

	if tex_aspect > container_aspect:
		# Texture is wider than container - fit to width, letterbox vertically
		display_size.x = container_size.x
		display_size.y = container_size.x / tex_aspect
		display_pos.x = 0
		display_pos.y = (container_size.y - display_size.y) * 0.5
	else:
		# Texture is taller than container - fit to height, pillarbox horizontally
		display_size.y = container_size.y
		display_size.x = container_size.y * tex_aspect
		display_pos.y = 0
		display_pos.x = (container_size.x - display_size.x) * 0.5

	return Rect2(display_pos, display_size)

## Convert a local position within the texture_rect to normalized (0-1) coordinates.
##
## Accounts for the actual texture display area (see get_texture_display_rect).
## Used to convert mouse click/drag positions to map-relative coordinates.
##
## local_pos: Position in texture_rect local coordinates (from InputEvent.position)
## Returns: Vector2 with x,y in range [0,1] representing position within the map.
##          (0,0) = top-left of map, (1,1) = bottom-right of map.
##          Returns (0.5, 0.5) if display rect is invalid.
func local_to_normalized(local_pos: Vector2) -> Vector2:
	var display_rect := get_texture_display_rect()
	if display_rect.size.x <= 0 or display_rect.size.y <= 0:
		return Vector2(0.5, 0.5)

	# Subtract display_rect position to account for letterboxing/pillarboxing offset
	var rel_pos := local_pos - display_rect.position
	return Vector2(
		clampf(rel_pos.x / display_rect.size.x, 0.0, 1.0),
		clampf(rel_pos.y / display_rect.size.y, 0.0, 1.0)
	)

## Check if dragging is active.
func is_dragging() -> bool:
	return _drag_active

## Request a redraw of the viewport indicator.
func queue_indicator_redraw() -> void:
	if viewport_indicator != null:
		viewport_indicator.queue_redraw()

## Connect a draw callback for the viewport indicator.
func connect_indicator_draw(callback: Callable) -> void:
	if viewport_indicator != null:
		viewport_indicator.draw.connect(callback)

func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_drag_active = true
				drag_started.emit()
				var norm := local_to_normalized(mb.position)
				pan_requested.emit(norm)
			else:
				_drag_active = false
				drag_ended.emit()
	elif event is InputEventMouseMotion and _drag_active:
		var motion: InputEventMouseMotion = event
		var norm := local_to_normalized(motion.position)
		pan_requested.emit(norm)
