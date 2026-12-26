class_name LeaderBlock
extends RefCounted

## **THE LEADER BLOCK AND THE NEXT LEADER BAR** (#956, `.claude/rules/client/leaders.md`): the one build of
## both, shared by the Band tab and the tribe / city page. Stateless: the caller hands in a `view`
## (`LeaderController.block_view`) and the Callable the button presses.

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")

## A settled post reads `Title · Civic Leader` with a `Replace…`. **A STAND-IN IS DRAWN AS AN EMPTY POST** (the
## empty portrait frame, `No city leader` / `No tribe leader`, amber `X takes over in N turns`, a primary `Choose…`, no
## face and no title); no leader at all reads the same name line and carries no button. `lines` are the extra text lines
## under the sub line (`[{text, color}]`), the band's reach among them.
static func build(view: Dictionary, on_press: Callable, lines: Array = [], tooltip: String = "") -> Control:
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
	block.add_child(LeaderPortrait.make(int(view.get("faction", HudConst.PLAYER_FACTION_ID)), empty,
		bool(view.get("council", false)), "" if acting else leader_name, int(view.get("era", LeaderPortrait.ERA_EARLY))))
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
	block.add_child(text)
	if acting or not empty:
		var button := Button.new()
		button.text = V.CHOOSE_BUTTON if acting else V.REPLACE_BUTTON
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		HudStyle.apply_button(button, "primary" if acting else "ghost")
		button.set_meta(V.BLOCK_BUTTON_META, true)
		button.pressed.connect(func() -> void: on_press.call())
		block.add_child(button)
	return block

## **NEXT LEADER** `N of M`: a bar the threshold long, one stretch per source in the chief bar's colours. The
## price doubles past the first leader, so the bar is proportional where the first leader's is one glyph per
## point. `sources` is `[{points, color, word}]`; a tribe or city passes one with no word. `null` when the
## band or tribe states no price.
static func build_bank(practice: float, need: float, sources: Array, tooltip: String) -> Control:
	if need <= 0.0:
		return null
	var column := VBoxContainer.new()
	column.set_meta(V.BANK_META, Vector2(practice, need))
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.mouse_filter = Control.MOUSE_FILTER_PASS
	column.tooltip_text = tooltip
	column.add_theme_constant_override("separation", V.TIGHT_GAP)
	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var cap := _label(V.BANK_HEAD, V.CAP_FONT_SIZE, HudStyle.INK_DIM)
	cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(cap)
	var shown := minf(practice, need)
	head.add_child(_label(V.BANK_FIGURE_FORMAT % [int(floor(shown)), int(round(need))],
		V.SMALL_FONT_SIZE, HudStyle.INK))
	column.add_child(head)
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
	return column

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

## A band's four sources in the chief bar's order and colours.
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
