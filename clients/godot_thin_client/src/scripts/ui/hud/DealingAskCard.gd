extends BattleCard
class_name DealingAskCard

## **THE CARD AN INCOMING ASK OPENS** (#844, `.claude/rules/client/warn-off.md` -> "Asks and answers"): another people asks
## us something and this takes the middle of the screen. The people's name in its colour and what it wants, the place under
## it for a demand or a stay offer (heading and distance exactly as the Shared sites screen draws them, via
## `WarnPlaceHeader`) with the map button at its right, the terms, then the answers as pictures on one row. No countdown and no sentence about what
## silence means. Pure view: `render(model)` takes `HudAskVocab.model`; presses go out as `action_pressed`.

## A button was pressed: `HudAskVocab.ACT_*`.
signal action_pressed(action: String)

func _ready() -> void:
	configure(HudAskVocab.PANEL_NAME, HudAskVocab.CARD_TITLE, HudAskVocab.PANEL_WIDTH, HudAskVocab.PANEL_PLACEMENT_X)


func render(model: Dictionary) -> void:
	var body := fresh_body()
	body.add_child(_headline(model))
	var place: Dictionary = model.get("place", {})
	if not place.is_empty():
		var head := WarnPlaceHeader.header(place)
		head.add_child(_place_link())
		body.add_child(head)
		body.add_child(WarnPlaceHeader.nearest_label(String(model.get("nearest", ""))))
	var goods: Array = model.get("goods", [])
	if not goods.is_empty():
		body.add_child(_goods(goods))
	var terms := String(model.get("terms", ""))
	if terms != "":
		var label := WarnPlaceHeader.text_label(terms, HudAskVocab.BODY_FONT_SIZE, HudStyle.INK)
		label.name = HudAskVocab.NODE_TERMS
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		body.add_child(label)
	body.add_child(_actions(model.get("buttons", [])))
	present()


func _headline(model: Dictionary) -> Control:
	var row := HFlowContainer.new()
	row.name = HudAskVocab.NODE_HEADLINE
	row.add_theme_constant_override("h_separation", HudAskVocab.GOODS_SEPARATION)
	var who := WarnPlaceHeader.text_label(String(model.get("who", "")), HudAskVocab.HEADLINE_FONT_SIZE,
		WarnOffPlaces.people_color(int(model.get("sender", HudConst.NO_FACTION_ID))))
	who.name = HudAskVocab.NODE_WHO
	row.add_child(who)
	row.add_child(WarnPlaceHeader.text_label(String(model.get("what", "")), HudAskVocab.HEADLINE_FONT_SIZE, HudStyle.INK))
	return row


func _place_link() -> Button:
	var link := Button.new()
	link.name = HudAskVocab.NODE_PLACE_LINK
	link.text = HudAskVocab.PLACE_LINK
	link.tooltip_text = HudAskVocab.PLACE_LINK_TIP
	link.focus_mode = Control.FOCUS_NONE
	link.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	HudStyle.apply_button(link, "ghost")
	HudWidgets.draw_as_picture(link, HudWarnVocab.MARK_MAP)
	link.pressed.connect(func() -> void: action_pressed.emit(HudAskVocab.ACT_PLACE))
	return link


func _goods(goods: Array) -> Control:
	var column := VBoxContainer.new()
	column.name = HudAskVocab.NODE_GOODS
	column.add_theme_constant_override("separation", HudAskVocab.GOODS_SEPARATION)
	for row_variant in goods:
		var row: Dictionary = row_variant
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", HudAskVocab.GOODS_SEPARATION)
		var icon := HudWidgets.good_mark(HudSprites.for_good(String(row["id"])), HudAskVocab.GOODS_ICON_SIZE)
		icon.name = HudAskVocab.NODE_GOODS_ICON
		line.add_child(icon)
		line.add_child(WarnPlaceHeader.text_label(String(row["text"]), HudAskVocab.BODY_FONT_SIZE, HudStyle.INK))
		column.add_child(line)
	return column


func _actions(buttons: Array) -> Control:
	var row := HBoxContainer.new()
	row.name = HudAskVocab.NODE_ACTIONS
	row.add_theme_constant_override("separation", HudAskVocab.ACTION_SEPARATION)
	for entry_variant in buttons:
		var entry: Dictionary = entry_variant
		var button := Button.new()
		button.name = HudAskVocab.NODE_ACTION_FORMAT % String(entry["id"])
		button.text = String(entry["text"])
		button.tooltip_text = String(entry.get("tip", ""))
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		HudStyle.apply_button(button, String(entry.get("variant", "ghost")))
		var id := String(entry["id"])
		HudWidgets.draw_as_picture(button, String(HudAskVocab.ACT_MARKS[id]))
		button.pressed.connect(func() -> void: action_pressed.emit(id))
		row.add_child(button)
	return row
