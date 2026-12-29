extends BattleCard
class_name DealingRepliesPanel

## **THE ANSWERS PANEL** (#844, `.claude/rules/client/warn-off.md` -> "Asks and answers"): one card a turn listing every
## reply to what we asked, in arrival order. A row is two lines: the people's name (its outline hex and colour) with the
## answer word and its mark on the right, then what we asked (a place's art and name, or `Peace` / `Treaty` / `Trade`) with
## at most one action. A place's name is a link that shows it. **The list scrolls inside `ROWS_MAX_VISIBLE` rows**, so the
## card's height never depends on how many replies came. Pure view: `render(model)`; presses go out as signals.

signal place_pressed(index: int)
signal action_pressed(index: int, action: String)

func _ready() -> void:
	configure(HudReplyVocab.PANEL_NAME, HudStageVocab.TITLE_REPLIES, HudReplyVocab.PANEL_WIDTH,
		HudReplyVocab.PANEL_PLACEMENT_X)


## `model`: `{rows: [{people, who, place, asked_text, word, tone, mark, action, action_text, action_tip, action_disabled}]}`.
func render(model: Dictionary) -> void:
	var body := fresh_body()
	var rows: Array = model.get("rows", [])
	var scroll := ScrollContainer.new()
	scroll.name = HudReplyVocab.NODE_LIST
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", HudReplyVocab.ROW_GAP)
	for index in rows.size():
		column.add_child(_row(index, rows[index]))
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if rows.size() > HudReplyVocab.ROWS_MAX_VISIBLE:
		margin.add_theme_constant_override("margin_right", HudReplyVocab.SCROLLBAR_GAP)
	margin.add_child(column)
	scroll.add_child(margin)
	body.add_child(scroll)
	_fit_list(scroll, column)
	present()
	# The rows' heights depend on the width the card settles at, so measure again once it has.
	await get_tree().process_frame
	_fit_list(scroll, column)
	await get_tree().process_frame
	_fit_list(scroll, column)
	refit()


## The list is as tall as its first `ROWS_MAX_VISIBLE` laid-out rows and the gaps between them: up to that many never
## scroll and nothing is clipped; beyond it the list scrolls and ends on a whole row.
## The arguments are untyped because a re-render can free them while a fit waits a frame.
func _fit_list(scroll, column) -> void:
	if not is_instance_valid(scroll) or not is_instance_valid(column):
		return
	var shown := mini(column.get_child_count(), HudReplyVocab.ROWS_MAX_VISIBLE)
	var height := 0.0
	for index in shown:
		height += (column.get_child(index) as Control).get_combined_minimum_size().y
	if shown > 1:
		height += float(shown - 1) * float(HudReplyVocab.ROW_GAP)
	scroll.custom_minimum_size = Vector2(0.0, height)


func _row(index: int, row: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.name = HudReplyVocab.NODE_ROW_FORMAT % index
	box.add_theme_constant_override("separation", HudReplyVocab.ROW_SEPARATION)
	var people := int(row.get("people", HudConst.NO_FACTION_ID))
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudWarnVocab.HEADER_GAP)
	head.add_child(WarnHexMark.outline_of(people, WarnHexMark.CARD_MARK_SIZE))
	var who := WarnPlaceHeader.text_label(String(row.get("who", "")), HudReplyVocab.NAME_FONT_SIZE,
		WarnOffPlaces.people_color(people))
	who.name = HudReplyVocab.NODE_WHO
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	who.clip_text = true
	head.add_child(who)
	var tone := String(row.get("tone", HudReplyVocab.TONE_WARN))
	var word := WarnPlaceHeader.text_label("%s %s" % [String(row.get("mark", "")), String(row.get("word", ""))],
		HudReplyVocab.BODY_FONT_SIZE, HudReplyVocab.tone_color(tone))
	word.name = HudReplyVocab.NODE_WORD
	head.add_child(word)
	box.add_child(head)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudWarnVocab.HEADER_GAP)
	var place: Dictionary = row.get("place", {})
	if not place.is_empty():
		var refused: String = String(row.get("place_state", ""))
		if refused != "":
			line.add_child(WarnHexMark.for_state(refused, HudConst.PLAYER_FACTION_ID, people, WarnHexMark.CARD_MARK_SIZE))
		var icon := WarnPlaceHeader.place_icon(place)
		icon.custom_minimum_size = Vector2(HudReplyVocab.ICON_SIZE, HudReplyVocab.ICON_SIZE)
		icon.name = HudReplyVocab.NODE_ICON
		line.add_child(icon)
		if bool(row.get("linked", false)):
			var link := HudWidgets.build_inline_link(String(row.get("asked_text", "")), HudStyle.INK,
				func() -> void: place_pressed.emit(index))
			link.name = HudReplyVocab.NODE_WHAT
			link.add_theme_font_size_override("font_size", HudReplyVocab.BODY_FONT_SIZE)
			link.alignment = HORIZONTAL_ALIGNMENT_LEFT
			link.tooltip_text = HudReplyVocab.PLACE_TIP
			link.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			line.add_child(link)
		else:
			var name_label := WarnPlaceHeader.text_label(String(row.get("asked_text", "")), HudReplyVocab.BODY_FONT_SIZE,
				HudStyle.INK)
			name_label.name = HudReplyVocab.NODE_WHAT
			name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			line.add_child(name_label)
	else:
		var what := WarnPlaceHeader.text_label(String(row.get("asked_text", "")), HudReplyVocab.BODY_FONT_SIZE,
			HudStyle.INK_DIM)
		what.name = HudReplyVocab.NODE_WHAT
		what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(what)
	var action := String(row.get("action", ""))
	if action != "":
		line.add_child(_action(index, row, action))
	box.add_child(line)
	return box


func _action(index: int, row: Dictionary, action: String) -> Button:
	var button := Button.new()
	button.name = "%s_%d" % [HudReplyVocab.NODE_ACTION, index]
	button.text = String(row.get("action_text", ""))
	button.tooltip_text = String(row.get("action_tip", ""))
	button.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(button, "ghost")
	HudWidgets.draw_as_picture(button, String(row.get("action_mark", "")))
	if bool(row.get("action_disabled", false)):
		button.disabled = true
	else:
		button.pressed.connect(func() -> void: action_pressed.emit(index, action))
	return button
