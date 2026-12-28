class_name BandStoresView

## **THE STORES ZONE'S BLOCKS** (Logistics L1, #1075). All-`static`: handed one band's dict (`store_rows`), the item names
## and the row callbacks, it returns a column of BLOCKS the dock flows (a head with its summary and the Send… button, then SHORT first,
## then FOOD AND FODDER / MATERIALS / KIT, one `StoreRowView` per good). On a bottom dock `FlowColumns` fills 30px rows down the
## strip and on into the next column; on a side dock the same blocks stack. Words and sizes are `HudStoresVocab`'s.
##
## `callbacks`: `open(band, good)`, `leads(band, good) -> bool` (does a press on the row go anywhere; absent = yes), `send(band)`, `goal(band, good, value)`, `moved(band) -> [{good, text, tip}]`, `band_name(band_id) -> String` (a maker's name), `count_names() -> Dictionary` (the hover's counted nouns).

static func build_zone(raw_band: Dictionary, names: Dictionary, _turn: int, callbacks: Dictionary) -> VBoxContainer:
	# Each row is stamped with what the band's own bench has on order for it (`HudStoresVocab.with_orders`).
	var band := HudStoresVocab.with_orders(raw_band)
	var col := HudWidgets.make_zone_column()
	col.add_theme_constant_override("separation", int(HudStoresVocab.ROW_SEPARATION))
	var parts := HudStoresVocab.partition(band)
	var short_rows: Array = parts["short"]
	var leader := HudOrdersVocab.has_leader(band)
	var drawn := int(parts["drawn"])
	var head := _head(band, parts, leader, callbacks)
	FlowColumns.keep_with_next(head)
	col.add_child(head)
	var wearing := _wearing_line(band, names, callbacks)
	if wearing != null:
		col.add_child(wearing)
	if drawn == 0:
		col.add_child(HudWidgets.alloc_hint_label(HudStoresVocab.EMPTY_LINE))
		return col
	var moved_by_good := _moved_by_good(band, callbacks)
	var columns := StoreRowView.measure(_drawn_rows(parts), leader, names, _chips(moved_by_good))
	if not short_rows.is_empty():
		_group(col, band, HudStoresVocab.SHORT_TITLE, short_rows, names, leader, moved_by_good, callbacks,
			HudStoresVocab.status_color(short_rows[0]), columns)
	for group in HudStoresVocab.GROUP_ORDER:
		var rows: Array = (parts["groups"] as Dictionary)[group]
		if not rows.is_empty():
			_group(col, band, String(HudStoresVocab.GROUP_TITLES[group]), rows, names, leader, moved_by_good,
				callbacks, HudStyle.INK_FAINT, columns)
	return col

## Every drawn row, short first (the order the tab draws them).
static func _drawn_rows(parts: Dictionary) -> Array:
	var rows: Array = (parts["short"] as Array).duplicate()
	for group in HudStoresVocab.GROUP_ORDER:
		rows.append_array((parts["groups"] as Dictionary)[group] as Array)
	return rows

## `{good: chip text}` from the `moved` callback's entries.
static func _chips(moved_by_good: Dictionary) -> Dictionary:
	var out := {}
	for good in moved_by_good:
		out[good] = String((moved_by_good[good] as Dictionary).get("text", ""))
	return out

## A title's width as the row draws it.
static func title_width(title: String) -> float:
	return ThemeDB.fallback_font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1.0, HudStoresVocab.ROW_FONT_SIZE).x

static func _moved_by_good(band: Dictionary, callbacks: Dictionary) -> Dictionary:
	var out := {}
	if callbacks.has("moved"):
		for entry in (callbacks["moved"] as Callable).call(band):
			out[String((entry as Dictionary)["good"])] = entry
	return out

## The head: STORES, the summary, and (on a chiefless band with something to spare) the Send… button, all on the head's one line.
static func _head(band: Dictionary, parts: Dictionary, leader: bool, callbacks: Dictionary) -> Control:
	var short := (parts["short"] as Array).size()
	var summary := HudStoresVocab.summary_text(int(parts["drawn"]) - HudStoresVocab.helps_growth_count(parts), short, HudStoresVocab.below_goal_count(parts),
		HudStoresVocab.filling_count(parts))
	var head := HudWidgets.zone_head(HudStoresVocab.HEAD_TITLE, summary, null, HudStoresVocab.summary_color(parts))
	if not leader and callbacks.has("send") and _has_spare(band):
		var send := Button.new()
		send.text = HudStoresVocab.SEND_BUTTON
		send.tooltip_text = HudStoresVocab.SEND_TIP
		send.focus_mode = Control.FOCUS_NONE
		HudStyle.apply_button(send, "ghost")
		HudWidgets.compact(send, HudStoresVocab.SMALL_FONT_SIZE, HudStoresVocab.SEND_PADDING_V)
		send.pressed.connect(func() -> void: (callbacks["send"] as Callable).call(band))
		send.set_meta("stores_send", true)
		head.add_child(send)
	return head

## **THE WEARING-OUT LINE** (#1077), only while the band loses goods to the open: `Wearing out in the open: Hides, Spears +2 more`,
## and, where the Storage lesson is known and no storehouse is kept or being raised, a `Build a storehouse` button.
static func _wearing_line(band: Dictionary, names: Dictionary, callbacks: Dictionary) -> Control:
	var text := HudStoresVocab.wearing_text(band, names)
	if text == "":
		return null
	var line := HBoxContainer.new()
	line.set_meta(HudStoresVocab.WEARING_LINE_META, true)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_theme_constant_override("separation", HudStoresVocab.ROW_CELL_GAP)
	line.custom_minimum_size = Vector2(0.0, HudStoresVocab.ROW_HEIGHT)
	var label := Label.new()
	label.text = text
	label.tooltip_text = text
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	label.add_theme_font_size_override("font_size", HudStoresVocab.SMALL_FONT_SIZE)
	# Amber only when the player can act on it: with no Build button the line is information, in the dim ink.
	var can_build := callbacks.has("build_storehouse") and HudStoresVocab.offers_storehouse(band)
	label.add_theme_color_override("font_color", HudStyle.WARN if can_build else HudStyle.INK_DIM)
	line.add_child(label)
	if can_build:
		var build := Button.new()
		build.text = HudStoresVocab.WEARING_BUILD_BUTTON
		var saves := HudStorageVocab.goods_saves_text(band)
		build.tooltip_text = saves if saves != "" else HudStoresVocab.WEARING_BUILD_TIP
		build.focus_mode = Control.FOCUS_NONE
		HudStyle.apply_button(build, "ghost")
		HudWidgets.compact(build, HudStoresVocab.SMALL_FONT_SIZE, HudStoresVocab.SEND_PADDING_V)
		build.set_meta(HudStoresVocab.WEARING_BUILD_META, true)
		build.pressed.connect(func() -> void: (callbacks["build_storehouse"] as Callable).call(band))
		line.add_child(build)
	return line

static func _has_spare(band: Dictionary) -> bool:
	for row in HudStoresVocab.rows_of(band):
		if HudStoresVocab.give_at(row as Dictionary, HudStoresVocab.URGENCY_ROUTINE) > 0:
			return true
	return false

static func _group(col: VBoxContainer, band: Dictionary, title: String, rows: Array, names: Dictionary, leader: bool,
		moved_by_good: Dictionary, callbacks: Dictionary, ink: Color, columns: Dictionary) -> void:
	var head := HudWidgets.zone_head(title, str(rows.size()), null, ink)
	FlowColumns.keep_with_next(head)
	col.add_child(head)
	for row_variant in rows:
		var row: Dictionary = row_variant
		var good := String(row.get("good", ""))
		var moved: Dictionary = moved_by_good.get(good, {})
		var view := StoreRowView.new()
		var maker := HudFormat.ANOTHER_BAND_NAME
		if callbacks.has("band_name"):
			maker = String((callbacks["band_name"] as Callable).call(int(row.get("maker_band", HudConst.NO_BAND_ID))))
		var count_names: Dictionary = (callbacks["count_names"] as Callable).call() if callbacks.has("count_names") else {}
		var leads: bool = (callbacks["leads"] as Callable).call(band, good) if callbacks.has("leads") \
			else callbacks.has("open")
		view.setup(row, leader, names, String(moved.get("text", "")), String(moved.get("tip", "")), maker, columns,
			count_names, leads)
		if callbacks.has("open"):
			view.opened.connect(func(g: String) -> void: (callbacks["open"] as Callable).call(band, g))
		if callbacks.has("goal"):
			view.goal_changed.connect(func(g: String, v: int) -> void: (callbacks["goal"] as Callable).call(band, g, v))
		col.add_child(view)
