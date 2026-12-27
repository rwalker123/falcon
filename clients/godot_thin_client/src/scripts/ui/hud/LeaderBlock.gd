class_name LeaderBlock
extends RefCounted

## **THE LEADER BLOCK AND THE NEXT LEADER BARS** (#956, `.claude/rules/client/leaders.md`): the one build of
## both, shared by the Band tab and the tribe / city page. Stateless: the caller hands in a `view`
## (`LeaderController.block_view`) and the Callable the button presses.

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")

## A settled post reads `Title · Civic Leader`, and its portrait and words open the leader (`door`). **A STAND-IN IS DRAWN AS AN EMPTY POST** (the
## empty portrait frame, `No city leader` / `No tribe leader`, amber `X takes over in N turns`, a primary `Choose…`, no
## face and no title); no leader at all reads the same name line and carries no button. `on_choose` answers
## `Choose…`, `on_open` the door. `lines` are the extra text lines
## under the sub line (`[{text, color}]`), the band's reach among them.
static func build(view: Dictionary, on_choose: Callable, on_open: Callable, lines: Array = [],
		tooltip: String = "") -> Control:
	var block := HBoxContainer.new()
	block.name = HudWorkVocab.BAND_LEADER_BLOCK_NAME
	block.set_meta(HudWorkVocab.BAND_LEADER_BLOCK_META, true)
	block.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	block.mouse_filter = Control.MOUSE_FILTER_PASS
	block.add_theme_constant_override("separation", HudWorkVocab.BAND_LEADER_BLOCK_SEPARATION)
	block.tooltip_text = tooltip
	var leader_name := String(view.get("name", ""))
	var acting := bool(view.get("acting", false))
	var empty := leader_name == "" or acting
	var portrait := LeaderPortrait.make(int(view.get("faction", HudConst.PLAYER_FACTION_ID)), empty,
		bool(view.get("council", false)), "" if acting else leader_name, int(view.get("era", LeaderPortrait.ERA_EARLY)))
	block.add_child(portrait)
	var body := "[color=#%s]%s[/color]" % [HudStyle.INK.to_html(false),
		String(V.NO_GOVERNMENT_LEADER.get(String(view.get("kind", "")), V.NO_LEADER_NAME)) if empty else leader_name]
	if not empty:
		body += "\n[color=#%s]%s[/color]" % [HudStyle.INK_DIM.to_html(false),
			V.BLOCK_SUB_FORMAT % [V.cap(String(view.get("title", ""))), String(view.get("kind_word", ""))]]
	if acting:
		body += "\n[color=#%s]%s[/color]" % [HudStyle.WARN.to_html(false),
			V.takes_over(leader_name, int(view.get("turns", 0)))]
	for line in lines:
		body += "\n[color=#%s]%s[/color]" % [(line["color"] as Color).to_html(false), String(line["text"])]
	var text := RichTextLabel.new()
	text.name = HudWorkVocab.BAND_LEADER_TEXT_NAME
	text.bbcode_enabled = true
	text.fit_content = true
	text.scroll_active = false
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	text.mouse_filter = Control.MOUSE_FILTER_PASS
	text.text = body
	text.tooltip_text = tooltip
	if not empty:
		var face := HBoxContainer.new()
		face.add_theme_constant_override("separation", HudWorkVocab.BAND_LEADER_BLOCK_SEPARATION)
		block.remove_child(portrait)
		face.add_child(portrait)
		face.add_child(text)
		var opener := door(face, leader_name, int(view.get("leader_id", V.NO_LEADER)), on_open, tooltip)
		opener.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		block.add_child(opener)
		return block
	block.add_child(text)
	if acting:
		var button := Button.new()
		button.text = V.CHOOSE_BUTTON
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		HudStyle.apply_button(button, "primary")
		button.set_meta(V.BLOCK_BUTTON_META, true)
		button.pressed.connect(func() -> void: on_choose.call())
		block.add_child(button)
	return block

## **A LEADER'S PORTRAIT AND WORDS AS ONE BUTTON** that opens them: flat until hovered, `content` drawn over it and
## taking no pointer. A `PanelContainer` sizes both to the content, which a `Button` alone would not.
static func door(content: Control, leader_name: String, leader_id: int, on_open: Callable,
		extra_tooltip: String = "") -> PanelContainer:
	var holder := PanelContainer.new()
	holder.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	var button := Button.new()
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	HudStyle.apply_button(button, "ghost")
	button.tooltip_text = V.OPEN_TIP_FORMAT % leader_name
	if extra_tooltip != "":
		button.tooltip_text += "\n" + extra_tooltip
	button.set_meta(V.DOOR_META, leader_id)
	button.pressed.connect(func() -> void: on_open.call())
	holder.add_child(button)
	_pass_to_button(content)
	holder.add_child(content)
	return holder

## The whole face ignores the pointer. Not `HudWidgets.mute_button_face`, which also resizes every label.
static func _pass_to_button(root: Control) -> void:
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in root.get_children():
		if child is Control:
			_pass_to_button(child as Control)

## **A SOLDIER UNIT'S NEXT LEADER**: one kind, so `head` and its `N of M` share a line over the bar. `null`
## when the unit states no price.
static func build_bank(head: String, practice: float, need: float, sources: Array, tooltip: String) -> Control:
	if need <= 0.0:
		return null
	var column := _bank_column(practice, need, tooltip)
	column.add_child(_figure_line(head, V.CAP_FONT_SIZE, HudStyle.INK_DIM, practice, need))
	_add_bar(column, need, sources)
	return column

## One leader kind's row for `build_kinds`; `key` is a `V.SPECIALTY_*` token.
static func kind(key: String, practice: float, need: float, sources: Array, tooltip: String) -> Dictionary:
	return {"key": key, "practice": practice, "need": need, "sources": sources, "tooltip": tooltip}

## **NEXT LEADER BY KIND**: the head (none when `head` is empty), then per kind its word, `N of M` and bar,
## each hovering to what earns it. A kind with no price draws no row; `null` when none has one.
static func build_kinds(kinds: Array, head: String = V.BANK_HEAD) -> Control:
	var priced := kinds.filter(func(row: Dictionary) -> bool: return float(row["need"]) > 0.0)
	if priced.is_empty():
		return null
	var column := _bank_column(float(priced[0]["practice"]), float(priced[0]["need"]), "")
	column.add_theme_constant_override("separation", V.BANK_KIND_GAP)
	if head != "":
		column.add_child(_label(head, V.CAP_FONT_SIZE, HudStyle.INK_DIM))
	for row in priced:
		var practice := float(row["practice"])
		var need := float(row["need"])
		var block := _bank_column(practice, need, String(row["tooltip"]))
		block.set_meta(V.BANK_KIND_META, String(row["key"]))
		block.add_child(_figure_line(String(V.SPECIALTY_CHIPS[row["key"]]), V.SMALL_FONT_SIZE, HudStyle.INK,
			practice, need))
		_add_bar(block, need, row["sources"])
		column.add_child(block)
	return column

## A bank column, stating its figures on `V.BANK_META`.
static func _bank_column(practice: float, need: float, tooltip: String) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.set_meta(V.BANK_META, Vector2(practice, need))
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.mouse_filter = Control.MOUSE_FILTER_PASS
	column.tooltip_text = tooltip
	column.add_theme_constant_override("separation", V.TIGHT_GAP)
	return column

static func _figure_line(word: String, size: int, ink: Color, practice: float, need: float) -> Control:
	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var cap := _label(word, size, ink)
	cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(cap)
	line.add_child(_label(V.BANK_FIGURE_FORMAT % [int(floor(minf(practice, need))), int(round(need))],
		V.SMALL_FONT_SIZE, HudStyle.INK))
	return line

## A bar `need` long, one stretch per source, and the sources' key under it. The price doubles past the
## first leader, so the bar is proportional where the first leader's is one glyph per point.
static func _add_bar(column: VBoxContainer, need: float, sources: Array) -> void:
	var bar := HBoxContainer.new()
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.custom_minimum_size.y = V.BANK_BAR_HEIGHT
	bar.add_theme_constant_override("separation", V.BANK_PART_GAP)
	var used := 0.0
	var words := PackedStringArray()
	for source in sources:
		var points := minf(float(source.get("points", 0.0)), need - used)
		if points <= 0.0:
			continue
		used += points
		bar.add_child(_part(source["color"], points))
		if String(source.get("word", "")) != "":
			words.append(V.BANK_KEY_FORMAT % [source["word"], int(round(points))])
	if need > used:
		bar.add_child(_part(HudStyle.LINE_SOFT, need - used))
	column.add_child(bar)
	if not words.is_empty():
		var key := _label(V.BANK_KEY_SEPARATOR.join(words), V.CAP_FONT_SIZE, HudStyle.INK_DIM)
		key.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		column.add_child(key)

static func _part(color: Color, stretch: float) -> ColorRect:
	var part := ColorRect.new()
	part.color = color
	part.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	part.size_flags_stretch_ratio = stretch
	part.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return part

static func _label(text: String, size: int, ink: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", ink)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

## A band's five sources in the chief bar's order and colours.
static func band_sources(band: Dictionary) -> Array:
	var colors := HudFormat.chief_source_colors()
	var out: Array = []
	for i in range(HudFormat.CHIEF_SOURCE_KEYS.size()):
		out.append({"points": float(band.get(HudFormat.CHIEF_SOURCE_KEYS[i], 0.0)), "color": colors[i],
			"word": V.BANK_SOURCE_WORDS[i]})
	return out

## A tribe's or city's one source.
static func tribe_sources(practice: float) -> Array:
	return [{"points": practice, "color": HudFormat.chief_source_colors()[0], "word": ""}]

## The military bank's one source (a soldier unit's, or a band's militia and war parties).
static func military_sources(practice: float) -> Array:
	return [{"points": practice, "color": V.SPLIT_IN_COLOR, "word": ""}]

## A band's Military kind row; priced 0 (draws nothing) until it has earned toward one.
static func military_kind(band: Dictionary) -> Dictionary:
	var practice := float(band.get(V.KEY_BAND_MILITARY_PRACTICE, 0.0))
	return kind(V.SPECIALTY_MILITARY, practice, float(band.get(V.KEY_BAND_MILITARY_THRESHOLD, 0.0)),
		military_sources(practice), V.BANK_TIP_MILITARY)
