class_name CampAftermathCard
extends PanelContainer

## **THE AFTERMATH** (`docs/plan_battles.md`, "Camp under attack"): "While the turn turned", a dismissable card with the
## verdict and its cost -- who fell, who holds the camp, what morale did -- and, as a static builder, the band panel's
## red OCCUPIED banner with its countdown. Both are views over what `CampStoryController` hands them.

signal dismissed

const M_HEAD := "head"
const M_COLOR := "color"
const M_LINES := "lines"

## The width of the stage's region (`0.0` = not told): the card is never wider than the stage and its text wraps to it.
var _room_width := 0.0
var _model: Dictionary = {}

func set_room_width(width: float) -> void:
	if is_equal_approx(width, _room_width):
		return
	_room_width = width
	if not _model.is_empty():
		render(_model)

func _width() -> float:
	return minf(HudCampStoryVocab.AFTERMATH_WIDTH, _room_width) if _room_width > 0.0 else HudCampStoryVocab.AFTERMATH_WIDTH

func render(model: Dictionary) -> void:
	_model = model
	for child in get_children():
		child.queue_free()
		remove_child(child)
	name = "CampAftermathCard"
	custom_minimum_size = Vector2(_width(), 0.0)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var ink: Color = model.get(M_COLOR, HudStyle.INK) as Color
	var box := HudStyle.card_stylebox()
	box.bg_color = HudStyle.PANEL_SOLID
	box.border_color = ink
	box.set_border_width_all(1)
	box.set_corner_radius_all(HudCampStoryVocab.CARD_RADIUS)
	box.set_content_margin_all(HudCampStoryVocab.CARD_PADDING)
	add_theme_stylebox_override("panel", box)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudCampStoryVocab.CARD_SEPARATION)
	add_child(column)
	column.add_child(_label(HudCampStoryVocab.AFTERMATH_TITLE, HudCampStoryVocab.TITLE_FONT_SIZE, HudStyle.INK_DIM, "Title"))
	column.add_child(_label(String(model.get(M_HEAD, "")), HudCampStoryVocab.HEADLINE_FONT_SIZE, ink, "Head"))
	for line in model.get(M_LINES, []):
		column.add_child(_label(String(line), HudCampStoryVocab.BODY_FONT_SIZE, HudStyle.INK, "Line", true))
	var close := Button.new()
	close.name = "Dismiss"
	close.text = HudCampStoryVocab.AFTERMATH_DISMISS
	close.focus_mode = Control.FOCUS_NONE
	close.size_flags_horizontal = Control.SIZE_SHRINK_END
	HudStyle.apply_button(close, "ghost")
	close.pressed.connect(func() -> void: dismissed.emit())
	column.add_child(close)

func _label(text: String, font_size: int, ink: Color, node_name: String, wrap: bool = false) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.custom_minimum_size = Vector2(_width() - 2.0 * HudCampStoryVocab.CARD_PADDING, 0.0)
	return label

## The band panel's red banner over an occupied camp: who holds it, and a countdown to the turn they decide.
## `occupation` is an `army.occupations` row; `turn` the current turn.
static func build_occupied_banner(occupation: Dictionary, turn: int) -> Control:
	var panel := PanelContainer.new()
	panel.name = "OccupiedBanner"
	var box := HudStyle.card_stylebox()
	box.bg_color = Color(HudStyle.THREAT_ACCENT.darkened(0.55), 1.0)
	box.border_color = HudStyle.DANGER
	box.set_border_width_all(1)
	box.set_corner_radius_all(HudCampStoryVocab.CARD_RADIUS - 2)
	box.set_content_margin_all(HudCampStoryVocab.CARD_PADDING - 2)
	panel.add_theme_stylebox_override("panel", box)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudCampStoryVocab.CARD_SEPARATION / 2)
	panel.add_child(column)
	var title := Label.new()
	title.text = HudCampStoryVocab.OCCUPIED_TITLE
	title.add_theme_font_size_override("font_size", HudCampStoryVocab.TITLE_FONT_SIZE)
	title.add_theme_color_override("font_color", HudStyle.DANGER)
	column.add_child(title)
	var holder := String(occupation.get(HudCampStoryVocab.OCCUPATION_UNIT_NAME_KEY, ""))
	if holder == "":
		holder = String(occupation.get(HudCampStoryVocab.OCCUPATION_PEOPLE_NAME_KEY, ""))
	var text := Label.new()
	text.name = "OccupiedText"
	text.text = HudCampStoryVocab.OCCUPIED_TEXT_FORMAT % holder
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.custom_minimum_size = Vector2(HudCampStoryVocab.AFTERMATH_WIDTH * 0.5, 0.0)
	text.add_theme_font_size_override("font_size", HudCampStoryVocab.BODY_FONT_SIZE)
	text.add_theme_color_override("font_color", HudStyle.INK)
	column.add_child(text)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudCampStoryVocab.CARD_SEPARATION)
	var decide_by := int(occupation.get(HudCampStoryVocab.OCCUPATION_DECIDE_BY_KEY, turn))
	var progress := ProgressBar.new()
	progress.name = "OccupiedCountdown"
	progress.show_percentage = false
	progress.min_value = 0.0
	progress.max_value = 1.0
	progress.value = HudCampStoryVocab.decides_progress(int(occupation.get(HudCampStoryVocab.OCCUPATION_SINCE_KEY, turn)),
		decide_by, turn)
	progress.custom_minimum_size = Vector2(0.0, HudCampStoryVocab.OCCUPIED_BAR_HEIGHT)
	progress.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	progress.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var fill := StyleBoxFlat.new()
	fill.bg_color = HudStyle.DANGER
	fill.set_corner_radius_all(HudCampStoryVocab.OCCUPIED_BAR_HEIGHT as int)
	progress.add_theme_stylebox_override("fill", fill)
	var back := StyleBoxFlat.new()
	back.bg_color = HudStyle.GROUND_2
	back.set_corner_radius_all(HudCampStoryVocab.OCCUPIED_BAR_HEIGHT as int)
	progress.add_theme_stylebox_override("background", back)
	row.add_child(progress)
	var decides := Label.new()
	decides.name = "OccupiedDecides"
	decides.text = HudCampStoryVocab.decides_text(decide_by, turn)
	decides.add_theme_font_size_override("font_size", HudCampStoryVocab.SMALL_FONT_SIZE)
	decides.add_theme_color_override("font_color", HudStyle.DANGER)
	row.add_child(decides)
	column.add_child(row)
	return panel
