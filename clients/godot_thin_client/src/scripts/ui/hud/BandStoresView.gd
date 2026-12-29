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
	var drawn := int(parts["drawn"]) - HudStoresVocab.helps_growth_count(parts)
	var short_ink := HudStoresVocab.status_color((parts["short"] as Array)[0]) if short > 0 else HudStyle.WARN
	var summary := _cells_box(HudStoresVocab.summary_cells(drawn, short, HudStoresVocab.below_goal_count(parts),
		HudStoresVocab.filling_count(parts), short_ink))
	var head := HudWidgets.zone_head(HudStoresVocab.HEAD_TITLE, "", null, HudStoresVocab.summary_color(parts), "", "", "",
		HudStyle.INK_DIM, "", _head_icon(HudStoresVocab.ICON_STORE, HudStyle.INK_FAINT), summary)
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

## **THE WEARING-OUT LINE** (#1077), only while the band loses goods to the open: the rain mark, then the ART of each good wearing out
## (most wear first, as many as fit, then `+N` only when some do not), and, where the Storage lesson is known and no storehouse is kept
## or being raised, a `Build` button wearing the storehouse mark. Hovers: the rain says `Wearing out in the open`, a good says its name
## and how many lie in the open; the button's hover starts `Build a storehouse`.
static func _wearing_line(band: Dictionary, names: Dictionary, callbacks: Dictionary) -> Control:
	var goods := HudStoresVocab.wearing_goods(band)
	if goods.is_empty():
		return null
	var line := HBoxContainer.new()
	line.set_meta(HudStoresVocab.WEARING_LINE_META, true)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_theme_constant_override("separation", HudStoresVocab.ROW_CELL_GAP)
	line.custom_minimum_size = Vector2(0.0, HudStoresVocab.ROW_HEIGHT)
	# Amber only when the player can act on it: with no Build button the line is information, in the dim ink.
	var can_build := callbacks.has("build_storehouse") and HudStoresVocab.offers_storehouse(band)
	var ink := HudStyle.WARN if can_build else HudStyle.INK_DIM
	var rain := StoreCellIcons.icon_control(HudStoresVocab.ICON_RAIN, HudStoresVocab.CELL_ICON_SIZE, ink)
	rain.mouse_filter = Control.MOUSE_FILTER_STOP
	rain.tooltip_text = HudStoresVocab.WEARING_RAIN_TIP
	rain.set_meta(HudStoresVocab.WEARING_RAIN_META, true)
	rain.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(rain)
	var strip := StoreWearingGoods.new()
	strip.setup(goods.map(func(entry: Dictionary) -> Dictionary:
		var row := HudStoresVocab.row_of(band, String(entry["good"]))
		return {"good": String(entry["good"]), "tip": HudStoresVocab.wearing_good_tip(row, names)}), ink)
	line.add_child(strip)
	if can_build:
		var build := Button.new()
		build.text = HudStoresVocab.WEARING_BUILD_FACE
		build.icon = StoreCellIcons.texture(HudStoresVocab.ICON_STORE)
		build.add_theme_constant_override("icon_max_width", int(HudStoresVocab.CELL_ICON_SIZE))
		var saves := HudStorageVocab.goods_saves_text(band)
		build.tooltip_text = HudStoresVocab.WEARING_BUILD_TIP_HEAD + "\n" + (saves if saves != "" else HudStoresVocab.WEARING_BUILD_TIP)
		build.focus_mode = Control.FOCUS_NONE
		HudStyle.apply_button(build, "ghost")
		HudWidgets.compact(build, HudStoresVocab.SMALL_FONT_SIZE, HudStoresVocab.SEND_PADDING_V)
		# The storehouse mark is coloured art: no tint on any state.
		for state in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color", "icon_hover_pressed_color"]:
			build.add_theme_color_override(state, Color.WHITE)
		build.set_meta(HudStoresVocab.WEARING_BUILD_META, true)
		build.pressed.connect(func() -> void: (callbacks["build_storehouse"] as Callable).call(band))
		line.add_child(build)
	return line

## A head's icon: the group's own art, or white art in the head's ink.
static func _head_icon(icon: String, ink: Color) -> Control:
	return StoreCellIcons.icon_control(icon, HudStoresVocab.HEAD_ICON_SIZE, ink)

static func _group_icon(title: String) -> String:
	if title == HudStoresVocab.SHORT_TITLE:
		return HudStoresVocab.ICON_WARN
	if title == HudStoresVocab.GROUP_TITLES[HudStoresVocab.GROUP_FOOD]:
		return HudStoresVocab.ICON_FOOD_GROUP
	if title == HudStoresVocab.GROUP_TITLES[HudStoresVocab.GROUP_MATERIAL]:
		return HudStoresVocab.ICON_MATERIAL_GROUP
	return HudStoresVocab.ICON_KIT_GROUP

## Number + icon pairs side by side, each with its own hover (the STORES head's summary).
static func _cells_box(cells: Array) -> Control:
	if cells.is_empty():
		return null
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", int(HudStoresVocab.CELL_PAIR_GAP))
	box.set_meta("stores_summary_cells", cells)
	for cell in cells:
		box.add_child(StoreCellIcons.control_for(cell as Dictionary, HudStoresVocab.HEAD_SUMMARY_FONT_SIZE, HudStoresVocab.HEAD_ICON_SIZE))
	return box

static func _has_spare(band: Dictionary) -> bool:
	for row in HudStoresVocab.rows_of(band):
		if HudStoresVocab.give_at(row as Dictionary, HudStoresVocab.URGENCY_ROUTINE) > 0:
			return true
	return false

static func _group(col: VBoxContainer, band: Dictionary, title: String, rows: Array, names: Dictionary, leader: bool,
		moved_by_good: Dictionary, callbacks: Dictionary, ink: Color, columns: Dictionary) -> void:
	var head := HudWidgets.zone_head(title, str(rows.size()), null, ink, "", "", "", HudStyle.INK_DIM, "",
		_head_icon(_group_icon(title), ink))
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
