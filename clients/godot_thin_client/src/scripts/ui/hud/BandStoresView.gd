class_name BandStoresView

## **THE STORES ZONE'S BLOCKS** (Logistics L1, #1075). All-`static`: handed one band's dict (`store_rows`), the item names
## and the row callbacks, it returns a column of BLOCKS the dock flows (a head with its summary and legend, then SHORT first,
## then FOOD AND FODDER / MATERIALS / KIT, one `StoreRowView` per good). On a bottom dock `FlowColumns` fills 30px rows down the
## strip and on into the next column; on a side dock the same blocks stack. Words and sizes are `HudStoresVocab`'s.
##
## `callbacks`: `open(band, good)`, `send(band)`, `goal(band, good, value)`, `moved(band) -> [{good, text, tip}]`, `band_name(band_id) -> String` (a maker's name).

static func build_zone(band: Dictionary, names: Dictionary, _turn: int, callbacks: Dictionary) -> VBoxContainer:
	var col := HudWidgets.make_zone_column()
	col.add_theme_constant_override("separation", int(HudStoresVocab.ROW_SEPARATION))
	var parts := HudStoresVocab.partition(band)
	var short_rows: Array = parts["short"]
	var leader := HudOrdersVocab.has_leader(band)
	var drawn := int(parts["drawn"])
	var head := _head(band, drawn, short_rows.size(), leader, callbacks)
	FlowColumns.keep_with_next(head)
	col.add_child(head)
	if drawn == 0:
		col.add_child(HudWidgets.alloc_hint_label(HudStoresVocab.EMPTY_LINE))
		return col
	var moved_by_good := _moved_by_good(band, callbacks)
	if not short_rows.is_empty():
		_group(col, band, HudStoresVocab.SHORT_TITLE, short_rows, names, leader, moved_by_good, callbacks,
			HudStoresVocab.status_color(short_rows[0]))
	for group in HudStoresVocab.GROUP_ORDER:
		var rows: Array = (parts["groups"] as Dictionary)[group]
		if not rows.is_empty():
			_group(col, band, String(HudStoresVocab.GROUP_TITLES[group]), rows, names, leader, moved_by_good,
				callbacks, HudStyle.INK_FAINT)
	return col

static func _moved_by_good(band: Dictionary, callbacks: Dictionary) -> Dictionary:
	var out := {}
	if callbacks.has("moved"):
		for entry in (callbacks["moved"] as Callable).call(band):
			out[String((entry as Dictionary)["good"])] = entry
	return out

static func _head(band: Dictionary, drawn: int, short: int, leader: bool, callbacks: Dictionary) -> Control:
	var block := HudWidgets.make_zone_block()
	var summary_ink := HudStoresVocab.status_color(HudStoresVocab.short_rows(band)[0]) if short > 0 else HudStyle.HEALTHY
	block.add_child(HudWidgets.zone_head(HudStoresVocab.HEAD_TITLE, HudStoresVocab.summary_text(drawn, short), null,
		summary_ink))
	var legend := HBoxContainer.new()
	legend.add_theme_constant_override("separation", HudStoresVocab.ROW_CELL_GAP)
	var goal_words := HudStoresVocab.LEGEND_GOAL_LEADER if leader else HudStoresVocab.LEGEND_GOAL_CHIEFLESS
	var goal_label := _legend_label("▌ " + goal_words)
	legend.add_child(goal_label)
	legend.add_child(_legend_label(HudStoresVocab.LEGEND_FORECAST % _look_ahead(band)))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	legend.add_child(spacer)
	if not leader and callbacks.has("send") and _has_spare(band):
		var send := Button.new()
		send.text = HudStoresVocab.SEND_BUTTON
		send.tooltip_text = HudStoresVocab.SEND_TIP
		send.focus_mode = Control.FOCUS_NONE
		HudStyle.apply_button(send, "ghost")
		HudWidgets.compact(send, HudStoresVocab.SMALL_FONT_SIZE, HudStoresVocab.SEND_PADDING_V)
		send.pressed.connect(func() -> void: (callbacks["send"] as Callable).call(band))
		send.set_meta("stores_send", true)
		legend.add_child(send)
	block.add_child(legend)
	return block

static func _legend_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", HudStoresVocab.SMALL_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	return label

## The look-ahead the ▼ marker stands at, in turns. The wire carries the forecast, not the horizon, so it is read back off
## a row that is moving and not clamped at zero (`(forecast - stock) / net`); `DEFAULT_LOOK_TURNS` when none is.
static func _look_ahead(band: Dictionary) -> int:
	for row_variant in HudStoresVocab.rows_of(band):
		var row: Dictionary = row_variant
		var net := float(row.get("net", 0.0))
		var forecast := float(row.get("forecast", 0.0))
		if absf(net) >= HudStoresVocab.LOOK_PROBE_MIN_NET and forecast > 0.0:
			var look := int(roundf((forecast - float(row.get("stock", 0.0))) / net))
			if look > 0:
				return look
	return HudStoresVocab.DEFAULT_LOOK_TURNS

static func _has_spare(band: Dictionary) -> bool:
	for row in HudStoresVocab.rows_of(band):
		if HudStoresVocab.give_at(row as Dictionary, HudStoresVocab.URGENCY_ROUTINE) > 0:
			return true
	return false

static func _group(col: VBoxContainer, band: Dictionary, title: String, rows: Array, names: Dictionary, leader: bool,
		moved_by_good: Dictionary, callbacks: Dictionary, ink: Color) -> void:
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
		view.setup(row, leader, names, String(moved.get("text", "")), String(moved.get("tip", "")), maker)
		if callbacks.has("open"):
			view.opened.connect(func(g: String) -> void: (callbacks["open"] as Callable).call(band, g))
		if callbacks.has("goal"):
			view.goal_changed.connect(func(g: String, v: int) -> void: (callbacks["goal"] as Callable).call(band, g, v))
		col.add_child(view)
