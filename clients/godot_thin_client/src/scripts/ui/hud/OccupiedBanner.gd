class_name OccupiedBanner
extends RefCounted

## **THE OCCUPIED BANNER** (`docs/plan_battles.md`, "Camp under attack"): the band panel's red banner over a camp an enemy
## unit holds -- who holds it, and a countdown to the turn they decide. All-`static`, built from an `army.occupations`
## row by `BandPanelController`.

## `occupation` is an `army.occupations` row; `turn` the current turn.
static func build_banner(occupation: Dictionary, turn: int) -> Control:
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
	text.custom_minimum_size = Vector2(HudCampStoryVocab.OCCUPIED_WIDTH * 0.5, 0.0)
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
