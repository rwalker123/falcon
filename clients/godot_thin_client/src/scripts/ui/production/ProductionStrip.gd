class_name ProductionStrip
extends PanelContainer

## **THE TOP STRIP** — `⚒ Production`, the scope's name dropdown with its ◂ ▸ walkers (and the tribe
## fold, while there is a tribe to fold), how many benches and crafters the scope holds, and ✕.
## Rebuilt in place on every `render`; it holds no state of its own, only what it was last handed, and
## says what the player did through signals — the controller owns the scope.

signal scope_chosen(scope: Dictionary)
signal walked(delta: int)
signal fold_toggled
signal close_requested

func _init() -> void:
	name = "ProductionStrip"
	# The bar is the top of the menu's one card, so it draws no card of its own.
	add_theme_stylebox_override("panel", HudStyle.empty_stylebox())
	mouse_filter = Control.MOUSE_FILTER_STOP

## `bands` is the player's roster; `scope` the current scope; `benches` / `crafters` the scope's counts;
## `running_out` the scope's goods at danger, soonest first (`ProductionModel.running_out`).
func render(bands: Array, scope: Dictionary, fold_open: bool, benches: int, crafters: int,
		running_out: Array[Dictionary]) -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudProductionVocab.STRIP_SEPARATION)
	add_child(row)

	# LEFT: the title and whose production it is. RIGHT: the counts and the close.
	row.add_child(ProductionWidgets.label("%s %s" % [HudProductionVocab.TITLE_GLYPH, HudProductionVocab.TITLE],
		HudProductionVocab.STRIP_FONT_SIZE, HudStyle.INK))
	if bands.size() > 1:
		row.add_child(_walker(HudProductionVocab.SCOPE_PREV_GLYPH, HudProductionVocab.SCOPE_PREV_TOOLTIP, -1))
		row.add_child(_scope_picker(bands, scope, fold_open))
		row.add_child(_walker(HudProductionVocab.SCOPE_NEXT_GLYPH, HudProductionVocab.SCOPE_NEXT_TOOLTIP, 1))
	else:
		row.add_child(ProductionScope.with_icon(
			ProductionScope.icon_control(scope, bands, HudProductionVocab.SCOPE_ICON_ROW),
			ProductionWidgets.label(ProductionScope.name_of(scope, bands), HudProductionVocab.STRIP_FONT_SIZE, HudStyle.INK_DIM)))
	if bands.size() <= 1:
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(spacer)

	if not running_out.is_empty():
		row.add_child(_warning(running_out))
	row.add_child(ProductionWidgets.benches_mark(benches))
	row.add_child(ProductionWidgets.crafters_mark(crafters, HudProductionVocab.COUNT_MARK_SIZE,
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

## `⚠ N`, the goods about to run out named on its hover with their turns left.
func _warning(goods: Array[Dictionary]) -> Label:
	var mark := ProductionWidgets.label(HudProductionVocab.WARNING_FORMAT % goods.size(),
		HudProductionVocab.STRIP_FONT_SIZE, HudStyle.DANGER)
	var lines: Array[String] = [HudProductionVocab.WARNING_TITLE]
	for index in range(mini(goods.size(), HudProductionVocab.WARNING_TIP_MAX)):
		var good: Dictionary = goods[index]
		lines.append(HudProductionVocab.WARNING_LINE_FORMAT % [String(good[HudProductionVocab.GOOD_NAME]),
			ProductionModel.turns_text(float(good[HudProductionVocab.GOOD_TURNS]),
				float(good[HudProductionVocab.GOOD_STOCK]))])
	if goods.size() > HudProductionVocab.WARNING_TIP_MAX:
		lines.append(HudProductionVocab.WARNING_MORE_FORMAT % (goods.size() - HudProductionVocab.WARNING_TIP_MAX))
	mark.tooltip_text = "\n".join(lines)
	mark.mouse_filter = Control.MOUSE_FILTER_PASS
	mark.set_meta(HudProductionVocab.WARNING_META, goods.size())
	return mark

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
		picks.append({"label": HudProductionVocab.FOLD_HIDE_ENTRY if fold_open else HudProductionVocab.FOLD_SHOW_ENTRY,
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
