class_name ProductionRecipeRows
extends RefCounted

## **THE ONE LOOK OF "WHAT IT IS MADE FROM"**, shared by the kit step (`ProductionKitSection`) and the good picker
## (`ProductionMakePicker`): `item_box` is one item (art, name, `have 0 · make 1`) over its recipes, and `row` is one
## recipe across the box's full width: its radio and label, then each input as `[art] amount name`. Every
## material of the item has ONE column (`columns_of`), so fibre stands under fibre and the recipes compare down the
## page; a recipe that takes none of it leaves the column empty. All-`static`.
##
## A row is one press target; the lit row is the chosen one, and it follows its radio without a re-render. An item
## with one recipe has nothing to choose, so its row has no radio, no wash and takes no press.

const COST_MATERIAL := "material"
const COST_AMOUNT := "amount"
const COST_SHORT := "short"

static func item_box(icon: Texture2D, item_name: String, note: Label, content: Array) -> Control:
	var box := PanelContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_PASS
	box.set_meta(HudProductionVocab.RECIPE_BOX_META, item_name)
	var style := HudStyle.readout_stylebox()
	style.set_content_margin_all(HudProductionVocab.RECIPE_BOX_PADDING)
	box.add_theme_stylebox_override("panel", style)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudProductionVocab.RECIPE_ROW_SEPARATION)
	box.add_child(column)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudProductionVocab.RECIPE_HEAD_SEPARATION)
	if icon != null:
		head.add_child(_art(icon, HudProductionVocab.RECIPE_ITEM_ICON_SIZE))
	head.add_child(ProductionWidgets.label(item_name, HudProductionVocab.NAME_FONT_SIZE, HudStyle.INK))
	head.add_child(note)
	column.add_child(head)
	for control in content:
		column.add_child(control)
	return box

## `{material: width}` over the materials an item's recipes take between them, in first-seen order: one cost column
## each, as wide as its longest figure, so the five the roster's widest items take fit on one line.
static func columns_of(recipe_costs: Array) -> Dictionary:
	var columns := {}
	for costs in recipe_costs:
		for cost in costs:
			var material := String((cost as Dictionary)[COST_MATERIAL])
			var words := ThemeDB.fallback_font.get_string_size(_cost_text(cost), HORIZONTAL_ALIGNMENT_LEFT, -1,
				HudProductionVocab.SMALL_FONT_SIZE).x
			var width := ceilf(words) + HudProductionVocab.RECIPE_COST_ICON_SIZE + HudProductionVocab.RECIPE_COST_ICON_GAP
			columns[material] = maxf(float(columns.get(material, HudProductionVocab.RECIPE_COST_MIN_WIDTH)), width)
	return columns

static func _cost_text(cost: Dictionary) -> String:
	return HudCraftingVocab.COST_CLAUSE_FORMAT % [ProductionWidgets.amount_text(float(cost[COST_AMOUNT])), String(cost[COST_MATERIAL])]

## `radio` null = the only recipe. `costs` is `[{material, amount, short}]`, set out in `columns`; `detail` (or null)
## stands under them.
static func row(radio: CheckBox, label: String, costs: Array, columns: Dictionary, detail: Control) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if radio != null:
		radio.custom_minimum_size.x = HudProductionVocab.RECIPE_LABEL_WIDTH
		radio.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		line.add_child(radio)
	elif label != "":
		var only := ProductionWidgets.label(label, HudProductionVocab.BODY_FONT_SIZE, HudStyle.INK)
		only.custom_minimum_size.x = HudProductionVocab.RECIPE_LABEL_WIDTH
		line.add_child(only)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(column)
	if not costs.is_empty():
		var flow := HFlowContainer.new()
		flow.add_theme_constant_override("h_separation", HudProductionVocab.RECIPE_COST_SEPARATION)
		flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var by_material := {}
		for cost in costs:
			by_material[(cost as Dictionary)[COST_MATERIAL]] = cost
		for material in columns:
			var cell := _cost(by_material[material]) if by_material.has(material) else _no_cost()
			cell.custom_minimum_size.x = float(columns[material])
			flow.add_child(cell)
		column.add_child(flow)
	if detail != null:
		detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(detail)
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_child(line)
	if radio == null:
		panel.add_theme_stylebox_override("panel", _row_style(false))
		return panel
	var restyle := func(on: bool) -> void: panel.add_theme_stylebox_override("panel", _row_style(on))
	restyle.call(radio.button_pressed)
	radio.toggled.connect(restyle)
	if radio.disabled:
		return panel
	return ProductionWidgets.hover_row(panel, func() -> void: radio.button_pressed = true)

static func _row_style(chosen: bool) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.set_corner_radius_all(HudProductionVocab.ROW_CORNER_RADIUS)
	style.set_border_width_all(1)
	style.border_color = HudStyle.SIGNAL_DEEP if chosen else Color(HudStyle.SIGNAL_DEEP, 0.0)
	style.bg_color = Color(HudStyle.SIGNAL, HudProductionVocab.RECIPE_CHOSEN_ALPHA if chosen else 0.0)
	style.content_margin_left = HudProductionVocab.RECIPE_ROW_PADDING_H
	style.content_margin_right = HudProductionVocab.RECIPE_ROW_PADDING_H
	style.content_margin_top = HudProductionVocab.RECIPE_ROW_PADDING_V
	style.content_margin_bottom = HudProductionVocab.RECIPE_ROW_PADDING_V
	return style

static func _no_cost() -> Control:
	var gap := Control.new()
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return gap

static func _cost(cost: Dictionary) -> Control:
	var material := String(cost[COST_MATERIAL])
	var cell := HBoxContainer.new()
	cell.add_theme_constant_override("separation", HudProductionVocab.RECIPE_COST_ICON_GAP)
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.set_meta(HudProductionVocab.RECIPE_COST_META, material)
	var art := ProductionWidgets.icon_for(material)
	if art != null:
		cell.add_child(_art(art, HudProductionVocab.RECIPE_COST_ICON_SIZE))
	var words := ProductionWidgets.label(_cost_text(cost), HudProductionVocab.SMALL_FONT_SIZE,
		HudStyle.DANGER if bool(cost[COST_SHORT]) else HudStyle.INK)
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(words)
	return cell

static func _art(texture: Texture2D, size: float) -> TextureRect:
	var rect := TextureRect.new()
	rect.texture = texture
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.custom_minimum_size = Vector2.ONE * size
	rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect
