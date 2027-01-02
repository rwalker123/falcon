class_name LandPanelPaging
extends RefCounted

## **How much of the land panel's model one page holds**, measured for the view: how many columns or things
## the words' width takes, and the px the hex's heading and row stand in.

const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")


## `column_limit` is how many columns the width holds.
static func paged(model: Dictionary, column_limit: int, page: int = 0, room: float = 0.0) -> Dictionary:
	match String(model.get(V.LAYOUT, "")):
		V.LAYOUT_JOB:
			pass
		V.LAYOUT_CREW:
			model["page"] = page
		V.LAYOUT_THINGS:
			_page_things(model, page, room)
		_:
			_page_columns(model, column_limit, page, room)
	return model


static func _page_columns(model: Dictionary, column_limit: int, page: int, room: float) -> void:
	var sorted: Array = model["columns"]
	var limit := maxi(column_limit, 1)
	# Columns that carry their own width stand as many to a page as fit it, narrowed by `WIDTH_MIN_SCALE`.
	var sized := room > 0.0 and not sorted.is_empty() and V.column_width(sorted[0]) > 0.0
	var starts: Array[int] = [0]
	var used := 0.0
	for index in sorted.size():
		var wide: float = maxf(V.column_width(sorted[index]) * V.WIDTH_MIN_SCALE,
			V.column_min_width(sorted[index]))
		var full: bool = used + wide > room if sized else index - starts.back() >= limit
		if full and index > starts.back():
			starts.append(index)
			used = 0.0
		used += wide
	var pages := starts.size()
	var shown := clampi(page, 0, pages - 1)
	var until := starts[shown + 1] if shown + 1 < pages else sorted.size()
	model["columns"] = sorted.slice(starts[shown], until)
	model["more"] = sorted.size() - (model["columns"] as Array).size()
	model["page"] = shown
	model["pages"] = pages


## The hex as things, as many to a page as the width holds.
## `wide` puts the heading beside them in a column of `head_width`.
static func _page_things(model: Dictionary, page: int, room: float) -> void:
	var ordered: Array = model[V.ITEMS]
	var quiet: Array = model["quiet"]
	var wide := room >= V.THINGS_WIDE_FROM
	var head := things_head_width(String(model["heading"]), quiet) if wide else 0.0
	var space := room - (head + V.THINGS_HEAD_GAP if wide else 0.0) \
		- (LookStyle.CLOSE_HIT.x + V.CLOSE_GAP if wide else 0.0)
	# The panel has grown as far as it may: the pictures shrink, and only then does the row turn into pages.
	var tall := ThingsRow.fitted_height(ordered, not wide, space)
	var pages := ThingsRow.pages(ordered, not wide, space, tall)
	if pages.size() > 1:
		tall = ThingsRow.art_height(true)
		pages = ThingsRow.pages(ordered, not wide, space - V.THINGS_PAGER_WIDTH, tall)
	model["art_tall"] = tall
	var shown := clampi(page, 0, maxi(pages.size() - 1, 0))
	var on_page: Array = pages[shown] if not pages.is_empty() else []
	model["wide"] = wide
	model["head_width"] = head
	model["things_room"] = space - (V.THINGS_PAGER_WIDTH if pages.size() > 1 else 0.0)
	model[V.ITEMS] = on_page
	model["more"] = ordered.size() - on_page.size()
	model["page"] = shown
	model["pages"] = pages.size()


## The px of words' width the hex's row takes in one piece, its heading beside it.
static func things_wanted_width(heading: String, quiet: Array, items: Array) -> float:
	return things_head_width(heading, quiet) + V.THINGS_HEAD_GAP + ThingsRow.row_width(items, false) \
		+ LookStyle.CLOSE_HIT.x + V.CLOSE_GAP


## The wide heading's column: its name, and the quiet line under it.
static func things_head_width(heading: String, quiet: Array) -> float:
	var named := LookStyle.heading_font().get_string_size(heading, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
		LookStyle.HEADING_SIZE).x
	var under := 0.0
	for entry: Dictionary in quiet:
		var font := LookStyle.strong_font() if bool(entry.get("strong", false)) else LookStyle.text_font()
		under += font.get_string_size(String(entry["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1.0,
			LookStyle.SIDE_SIZE).x + V.HEADING_GAP
	return clampf(ceilf(maxf(named, under)), V.THINGS_HEAD_MIN, V.THINGS_HEAD_MAX)
