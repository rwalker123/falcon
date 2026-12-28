class_name LeaderBlock
extends RefCounted

## **THE LEADER BLOCK AND THE NEXT LEADER ROW** (#956, `.claude/rules/client/leaders.md`): the one build of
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
		if bool(view.get("old", false)):
			body += "[color=#%s]%s%s[/color]" % [HudStyle.WARN.to_html(false), V.JOIN, V.STAGE_WORDS[V.STAGE_OLD]]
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
		var tip := old_tip(tooltip) if bool(view.get("old", false)) else tooltip
		var opener := door(face, leader_name, int(view.get("leader_id", V.NO_LEADER)), on_open, tip)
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

## An Old leader's hover, ahead of whatever else the block says.
static func old_tip(rest: String = "") -> String:
	return V.OLD_TIP if rest == "" else V.OLD_TIP + "\n" + rest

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
	var column := VBoxContainer.new()
	column.set_meta(V.BANK_META, Vector2(practice, need))
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.mouse_filter = Control.MOUSE_FILTER_PASS
	column.tooltip_text = tooltip
	column.add_theme_constant_override("separation", V.TIGHT_GAP)
	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var cap := _label(head, V.CAP_FONT_SIZE, HudStyle.INK_DIM)
	cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(cap)
	line.add_child(_label(figure(practice, need), V.SMALL_FONT_SIZE, HudStyle.INK))
	column.add_child(line)
	column.add_child(_bar(need, sources))
	return column

## `N of M`.
static func figure(practice: float, need: float) -> String:
	return V.BANK_FIGURE_FORMAT % [int(floor(minf(practice, need))), int(round(need))]

## The NEXT LEADER kinds of a band, in the wire's order; `with_civic` is false for a band with no leader,
## whose own progress block is its Civic bar.
static func band_kinds(band: Dictionary, with_civic: bool) -> Array:
	var banks: Array = band.get(V.KEY_LEADER_BANKS, []).filter(func(row: Dictionary) -> bool:
		return with_civic or String(row[V.KEY_SPECIALTY]) != V.SPECIALTY_CIVIC)
	return kinds(banks, band_sources(band), V.BANK_TIP_BAND, TribeRoster.is_ward(band))

## One entry per bank row for `build_kinds`. `civic_sources` splits the Civic fill (empty: one colour);
## `in_city` picks the Religious words of a city or its ward.
static func kinds(banks: Array, civic_sources: Array, civic_tip: String, in_city: bool) -> Array:
	var out: Array = []
	for row in banks:
		var key := String(row[V.KEY_SPECIALTY])
		var practice := float(row[V.KEY_PRACTICE])
		var need := float(row[V.KEY_THRESHOLD])
		var civic := key == V.SPECIALTY_CIVIC
		var sources: Array = civic_sources if civic and not civic_sources.is_empty() \
			else [{"points": practice, "color": _kind_color(key), "word": ""}]
		var lines := PackedStringArray([String(V.SPECIALTY_CHIPS.get(key, row[V.KEY_SPECIALTY_WORD])),
			figure(practice, need), civic_tip if civic else _kind_tip(key, in_city)])
		var keyed := source_line(sources)
		if keyed != "":
			lines.append(keyed)
		out.append({"key": key, "practice": practice, "need": need, "sources": sources,
			"tooltip": "\n".join(lines)})
	return out

static func _kind_tip(key: String, in_city: bool) -> String:
	match key:
		V.SPECIALTY_MILITARY:
			return V.BANK_TIP_MILITARY
		V.SPECIALTY_RELIGIOUS:
			return V.BANK_TIP_RELIGIOUS_CITY if in_city else V.BANK_TIP_RELIGIOUS
		V.SPECIALTY_ENGINEER:
			return V.BANK_TIP_ENGINEER
		V.SPECIALTY_EDUCATION:
			return V.BANK_TIP_EDUCATION
	return ""

## A kind's one fill colour. A function: the palette is installed at runtime.
static func _kind_color(key: String) -> Color:
	match key:
		V.SPECIALTY_MILITARY:
			return V.SPLIT_IN_COLOR
		V.SPECIALTY_RELIGIOUS:
			return HudStyle.BELIEF
		V.SPECIALTY_ENGINEER:
			return HudStyle.SIGNAL
		V.SPECIALTY_EDUCATION:
			return HudStyle.READY
	return HudFormat.chief_source_colors()[0]

## `builds 3 · splits 3`, the named sources with points.
static func source_line(sources: Array) -> String:
	var words := PackedStringArray()
	for source in sources:
		var points := float(source.get("points", 0.0))
		if points > 0.0 and String(source.get("word", "")) != "":
			words.append(V.BANK_KEY_FORMAT % [source["word"], int(round(points))])
	return V.BANK_KEY_SEPARATOR.join(words)

## **NEXT LEADER BY KIND**: the head (none when `head` is empty), then ONE row of cells, a kind's icon over its
## fill bar. A cell hovers to its word, `N of M` and what earns it; the row carries no words. `null` with no kinds.
static func build_kinds(entries: Array, head: String = V.BANK_HEAD) -> Control:
	if entries.is_empty():
		return null
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.mouse_filter = Control.MOUSE_FILTER_PASS
	column.add_theme_constant_override("separation", V.GAP)
	if head != "":
		column.add_child(_label(head, V.CAP_FONT_SIZE, HudStyle.INK_DIM))
	var row := HFlowContainer.new()
	row.name = V.BANK_ROW_NAME
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_theme_constant_override("h_separation", V.BANK_CELL_GAP)
	row.add_theme_constant_override("v_separation", V.BANK_CELL_GAP)
	for entry in entries:
		row.add_child(_cell(entry))
	column.add_child(row)
	return column

static func _cell(entry: Dictionary) -> Control:
	var cell := VBoxContainer.new()
	cell.set_meta(V.BANK_META, Vector2(float(entry["practice"]), float(entry["need"])))
	cell.set_meta(V.BANK_KIND_META, String(entry["key"]))
	cell.custom_minimum_size.x = V.BANK_CELL_WIDTH
	cell.mouse_filter = Control.MOUSE_FILTER_PASS
	cell.tooltip_text = String(entry["tooltip"])
	cell.add_theme_constant_override("separation", V.TIGHT_GAP)
	var icon := TextureRect.new()
	icon.texture = HudSprites.for_mark(String(V.BANK_ICONS.get(entry["key"], "")))
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.custom_minimum_size = Vector2(V.BANK_ICON_SIZE, V.BANK_ICON_SIZE)
	icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(icon)
	cell.add_child(_bar(float(entry["need"]), entry["sources"]))
	return cell

## A bar `need` long, one stretch per source. The price doubles past the first leader, so the bar is
## proportional where the first leader's is one glyph per point.
static func _bar(need: float, sources: Array) -> Control:
	var bar := HBoxContainer.new()
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.custom_minimum_size.y = V.BANK_BAR_HEIGHT
	bar.add_theme_constant_override("separation", V.BANK_PART_GAP)
	var used := 0.0
	for source in sources:
		var points := minf(float(source.get("points", 0.0)), need - used)
		if points <= 0.0:
			continue
		used += points
		bar.add_child(_part(source["color"], points))
	if need > used:
		bar.add_child(_part(HudStyle.LINE_SOFT, need - used))
	return bar

# ---- what the leaders over a band give it ------------------------------------------------------------------

## A share as a whole percent.
static func percent(share: float) -> int:
	return roundi(share * V.HELP_SHARE_PERCENT)

## `Crafting +31%` for a kind and a share.
static func help_words(row: Dictionary, share: float) -> String:
	var key := String(row[V.KEY_SPECIALTY])
	return V.HELP_FORMAT % [V.HELP_WORDS.get(key, row[V.KEY_SPECIALTY_WORD]), percent(share)]

## `Crafting +31% · Teaching +6%` for a band's `leader_help`; `""` when nothing rounds above 0.
static func help_line(rows: Array) -> String:
	var parts := PackedStringArray()
	for row in rows:
		if percent(float(row[V.KEY_HELP])) > 0:
			parts.append(help_words(row, float(row[V.KEY_HELP])))
	return V.JOIN.join(parts)

## Whose it is, a line per kind both leaders give to: `Crafting +31%: Neva 25%, Orrin 6%`.
static func help_tip(rows: Array, band_leader: String, tribe_leader: String) -> String:
	var lines := PackedStringArray()
	for row in rows:
		var own := percent(float(row[V.KEY_FROM_BAND_LEADER]))
		var above := percent(float(row[V.KEY_FROM_TRIBE_LEADER]))
		if own > 0 and above > 0:
			lines.append(V.HELP_WHOSE_FORMAT % [help_words(row, float(row[V.KEY_HELP])),
				V.HELP_PART_FORMAT % [band_leader, own], V.HELP_PART_FORMAT % [tribe_leader, above]])
	return "\n".join(lines)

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

## The military bank's one source (a soldier unit's).
static func military_sources(practice: float) -> Array:
	return [{"points": practice, "color": V.SPLIT_IN_COLOR, "word": ""}]
