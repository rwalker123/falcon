class_name ProductionStrip
extends PanelContainer

## **THE TOP STRIP** — `⚒ Production`, the scope's name dropdown with its ◂ ▸ walkers (and the tribe
## fold, while there is a tribe to fold), how many benches and crafters the scope holds, and ✕.
## Rebuilt in place on every `render`; it holds no state of its own, only what it was last handed, and
## says what the player did through signals — the controller owns the scope. In a room that holds one column it is two
## lines: the title, the scope and ✕, then the running-out stepper and the counts.

signal scope_chosen(scope: Dictionary)
signal walked(delta: int)
signal fold_toggled
signal close_requested
## The running-out stepper was pressed: `-1` back, `+1` forward.
signal stepped(delta: int)

func _init() -> void:
	name = "ProductionStrip"
	# The bar is the top of the menu's one card, so it draws no card of its own.
	add_theme_stylebox_override("panel", HudStyle.empty_stylebox())
	mouse_filter = Control.MOUSE_FILTER_STOP

## `bands` is the player's roster; `scope` the current scope; `benches` / `crafters` the scope's counts;
## `running_out` how many of the scope's goods are at danger (`ProductionModel.running_out`) and `position` which of
## them is open, `NO_POSITION` for none; `two_lines` for the tight room.
func render(bands: Array, scope: Dictionary, fold_open: bool, benches: int, crafters: int,
		running_out: int, position: int, two_lines: bool = false) -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	var lines := VBoxContainer.new()
	lines.add_theme_constant_override("separation", HudProductionVocab.MENU_SEPARATION)
	add_child(lines)
	var row := _line()
	lines.add_child(row)

	# LEFT: the title and whose production it is. RIGHT: the counts and the close.
	row.add_child(ProductionWidgets.label("%s %s" % [HudProductionVocab.TITLE_GLYPH, HudProductionVocab.TITLE],
		HudProductionVocab.STRIP_FONT_SIZE, HudStyle.INK))
	if bands.size() > 1:
		row.add_child(_walker(HudProductionVocab.SCOPE_PREV_GLYPH, HudProductionVocab.SCOPE_PREV_TOOLTIP, -1))
		row.add_child(_scope_picker(bands, scope, fold_open))
		row.add_child(_walker(HudProductionVocab.SCOPE_NEXT_GLYPH, HudProductionVocab.SCOPE_NEXT_TOOLTIP, 1))
	else:
		# The name takes what the bar has left and is what gives way when that is too little.
		var scope_name := ProductionWidgets.label(ProductionScope.name_of(scope, bands),
			HudProductionVocab.STRIP_FONT_SIZE, HudStyle.INK_DIM)
		scope_name.clip_text = true
		scope_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		scope_name.custom_minimum_size = Vector2.ZERO
		scope_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var named := ProductionScope.with_icon(
			ProductionScope.icon_control(scope, bands, HudProductionVocab.SCOPE_ICON_ROW), scope_name)
		named.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(named)

	var counts := row
	if two_lines:
		counts = _line()
		counts.alignment = BoxContainer.ALIGNMENT_END
		lines.add_child(counts)
	if running_out > 0:
		counts.add_child(_stepper(running_out, position))
	counts.add_child(ProductionWidgets.benches_mark(benches))
	counts.add_child(ProductionWidgets.crafters_mark(crafters, HudProductionVocab.COUNT_MARK_SIZE,
		HudProductionVocab.STRIP_FONT_SIZE, HudStyle.INK_DIM))

	var close := Button.new()
	close.text = HudProductionVocab.CLOSE_GLYPH
	close.tooltip_text = HudProductionVocab.CLOSE_TOOLTIP
	close.focus_mode = Control.FOCUS_NONE
	close.add_theme_font_size_override("font_size", HudProductionVocab.STRIP_GLYPH_FONT_SIZE)
	close.custom_minimum_size = Vector2(HudProductionVocab.STRIP_BUTTON_SIZE, HudProductionVocab.STRIP_BUTTON_SIZE)
	HudStyle.apply_button(close, "ghost")
	close.pressed.connect(func() -> void: close_requested.emit())
	row.add_child(close)

func _line() -> HBoxContainer:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.STRIP_SEPARATION)
	return line

## `‹ ⚠ 5 running out ›`, or `‹ ⚠ 1 of 5 running out ›` on one of them, in the danger ink its goods wear.
func _stepper(count: int, position: int) -> Control:
	var words := HudProductionVocab.RUNNING_OUT_FORMAT % count if position == HudProductionVocab.NO_POSITION \
		else HudProductionVocab.RUNNING_OUT_STEP_FORMAT % [position + 1, count]
	return ProblemStepper.build(words, HudStyle.DANGER, HudProductionVocab.STRIP_FONT_SIZE,
		HudProductionVocab.RUNNING_OUT_PREV_TOOLTIP, HudProductionVocab.RUNNING_OUT_NEXT_TOOLTIP,
		func(delta: int) -> void: stepped.emit(delta))

func _walker(glyph: String, tip: String, delta: int) -> Button:
	# The band panel switcher's own button and glyph, drawn a step larger to match the strip's text.
	var button := BandCityPanel.make_icon_button(glyph, tip)
	button.custom_minimum_size = Vector2(HudProductionVocab.STRIP_BUTTON_SIZE, HudProductionVocab.STRIP_BUTTON_SIZE)
	button.add_theme_font_size_override("font_size", HudProductionVocab.STRIP_GLYPH_FONT_SIZE)
	button.pressed.connect(func() -> void: walked.emit(delta))
	return button

func _scope_picker(bands: Array, scope: Dictionary, fold_open: bool) -> OptionButton:
	var entries := ProductionScope.entries(bands, fold_open)
	var picks: Array = []
	var selected := HudWidgets.NO_ENTRY_SELECTED
	for i in range(entries.size()):
		var entry: Dictionary = entries[i]
		var entry_scope := ProductionScope.of_entry(entry)
		if ProductionScope.same(entry_scope, scope):
			selected = i
		var glyph := ProductionScope.entry_glyph(entry_scope, bands)
		picks.append({"label": ("%s %s" % [glyph, String(entry[ProductionScope.KEY_LABEL])]) if glyph != "" \
			else String(entry[ProductionScope.KEY_LABEL]),
			HudWidgets.MENU_ENTRY_ICON: ProductionScope.icon_texture(entry_scope, bands),
			"on_pick": func() -> void: scope_chosen.emit(entry_scope)})
	if TribePicker.has_tribe(bands):
		# The tribe fold lives IN the dropdown, as its last entry — a bare triangle beside it said nothing.
		picks.append({"label": HudTribeVocab.PICKER_FOLD_HIDE_ENTRY if fold_open else HudTribeVocab.PICKER_FOLD_SHOW_ENTRY,
			"on_pick": func() -> void: fold_toggled.emit()})
	var face_glyph := ProductionScope.entry_glyph(scope, bands)
	var face := ProductionScope.name_of(scope, bands)
	var picker := HudWidgets.build_option_picker(picks, selected, ("%s %s" % [face_glyph, face]) if face_glyph != "" else face,
		HudProductionVocab.SCOPE_TOOLTIP)
	# The scope picker takes what the strip has left, so the strip's counts sit tight beside it.
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.custom_minimum_size.x = HudProductionVocab.SCOPE_PICKER_MIN_WIDTH
	var popup := picker.get_popup()
	# The closed face wears the named scope's mark whatever the entries hold (a band in a folded tribe has no entry).
	var face_art := ProductionScope.icon_texture(scope, bands)
	if face_art != null:
		picker.icon = face_art
	# The closed face's mark is drawn at the same size as the entries'.
	picker.add_theme_constant_override("icon_max_width", int(HudProductionVocab.SCOPE_ICON_ROW))
	for i in range(entries.size()):
		var indent := int((entries[i] as Dictionary)[ProductionScope.KEY_INDENT])
		if indent > 0:
			popup.set_item_indent(i, indent)
	return picker
