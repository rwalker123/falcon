class_name SupplySheet
extends Control

## **THE SUPPLY SHEET** (Logistics L1, #1075): a modal card, `HudStoresVocab.SHEET_WIDTH` x `SHEET_HEIGHT`, over a scrim. Left: the
## band's goods (supply mode: SHORT OF; send mode: CAN SPARE), each one line. Right, for the picked good: what it is short of,
## then every same-faction band IN REACH with a stepper, the figures that say what it can give, and the
## bands out of reach as one line. Footer: Fill <good>, Fill every need, and the strong Move button. The sheet PLANS, the server
## decides: Move emits one `{from, to, good, amount}` per (giver, good) and the pass clamps each to what can be carried.
## The arithmetic is `SupplyPlan`'s; the words are `HudStoresVocab`'s. Rebuilt whole on every change -- it holds no nodes of state.

signal move_requested(moves: Array)
signal closed

const NeedsWords := preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")

var _subject_id := -1
var _mode := SupplyPlan.MODE_SUPPLY
var _good := ""
var _amounts: Dictionary = {}
var _bands: Array = []
var _names: Dictionary = {}
var _count_names: Dictionary = {}
var _card: PanelContainer = null
## The open store the sheet was opened on (`SupplyPlan.store_key`), `""` when it was opened on a good. A store focus lists every good the
## store holds, a good the band has no row for included (`SupplyPlan.with_store_rows`).
var _store_focus := ""

func _ready() -> void:
	name = "SupplySheet"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false

func is_open() -> bool:
	return visible

func subject_id() -> int:
	return _subject_id

func good() -> String:
	return _good

func amounts() -> Dictionary:
	return _amounts

func set_names(names: Dictionary) -> void:
	_names = names

func set_count_names(count_names: Dictionary) -> void:
	_count_names = count_names

## Open on `band_id` in `mode`, on `good` (`""` = the first of the left list). `bands`: every own band dict.
func open(band_id: int, mode: String, good_id: String, bands: Array, store_focus: String = "") -> void:
	_subject_id = band_id
	_mode = mode
	_good = good_id
	_store_focus = store_focus
	_amounts = {}
	_bands = bands
	visible = true
	_rebuild()

## A new snapshot: keep the picks, refresh the figures. A subject that has gone closes the sheet.
func refresh(bands: Array) -> void:
	_bands = bands
	if visible:
		if _subject().is_empty():
			close()
		else:
			_drop_stale_amounts()
			_rebuild()

## A turn may have emptied a store or a giver the picks name: drop the picks whose source is gone and clamp the rest to what is left,
## so Move sends only what is still there.
func _drop_stale_amounts() -> void:
	var subject := _subject()
	for good in _amounts.keys():
		var by_id: Dictionary = _amounts[good]
		for id in by_id.keys():
			var left := _source_left(subject, String(good), id)
			if left <= 0:
				by_id.erase(id)
			else:
				by_id[id] = mini(int(by_id[id]), left)
		if by_id.is_empty():
			_amounts.erase(good)

## What the pick `id` (a store key, or a band id) can still give of `good` now.
func _source_left(subject: Dictionary, good: String, id: Variant) -> int:
	if SupplyPlan.is_store_key(id):
		for store in SupplyPlan.store_entries(subject, good):
			if String((store as Dictionary)["key"]) == String(id):
				return int((store as Dictionary)["held"])
		return 0
	for entry in SupplyPlan.candidates(subject, good, _others(), _mode):
		if int((entry as Dictionary)["id"]) == int(id):
			return int((entry as Dictionary)["cap"])
	return 0

func close() -> void:
	if not visible:
		return
	visible = false
	_amounts = {}
	_store_focus = ""
	for child in get_children():
		child.queue_free()
	closed.emit()

func _subject() -> Dictionary:
	for band in _bands:
		if int((band as Dictionary).get("band_id", -1)) == _subject_id:
			return SupplyPlan.with_store_rows(band as Dictionary, _store_focus)
	return {}

## Is the sheet on a store with the picked good not wanted: nothing short of it, nothing below its goal?
func _taking_from_store(subject: Dictionary) -> bool:
	return _store_focus != "" and _mode == SupplyPlan.MODE_SUPPLY and _good != "" \
		and HudStoresVocab.wanted_of(HudStoresVocab.row_of(subject, _good)) <= 0

## What the focused store holds of `good_id`.
func _focus_held(subject: Dictionary, good_id: String) -> int:
	for store in SupplyPlan.store_entries(subject, good_id):
		if String((store as Dictionary)["key"]) == _store_focus:
			return int((store as Dictionary)["held"])
	return 0

## The focused store's kind in words (`storehouse`), lower case for a sentence.
func _focus_kind(subject: Dictionary) -> String:
	for store in SupplyPlan.store_entries(subject, _good):
		if String((store as Dictionary)["key"]) == _store_focus and String((store as Dictionary)["kind"]) != "":
			return String((store as Dictionary)["kind"]).to_lower()
	return HudStoresVocab.STORE_HEAD_FALLBACK

## What the other camps are called: wards where every one of them is.
func _noun(many: bool) -> String:
	var others := _others()
	var wards := not others.is_empty() and others.all(func(b: Dictionary) -> bool: return TribeRoster.is_ward(b))
	if wards:
		return NeedsWords.WARDS if many else NeedsWords.WARD
	return NeedsWords.BANDS if many else NeedsWords.BAND


func _others() -> Array:
	return _bands.filter(func(b): return int((b as Dictionary).get("band_id", -1)) != _subject_id)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		close()
		accept_event()

# ---- Build --------------------------------------------------------------------------------------------------

func _label(text: String, size: int, ink: Color, wrap: bool = false) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", ink)
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label

func _rebuild() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	var subject := _subject()
	if subject.is_empty():
		return
	var left := SupplyPlan.left_goods(subject, _mode)
	if _store_focus != "":
		left = SupplyPlan.fetchable_goods(subject, _store_focus)
	# Supply mode keeps the good it was opened on, even with other goods short; send mode keeps it only while it can be spared.
	var keeps := not HudStoresVocab.row_of(subject, _good).is_empty() if _mode == SupplyPlan.MODE_SUPPLY \
		else _in_rows(left, _good) or left.is_empty()
	if _good == "" or HudStoresVocab.row_of(subject, _good).is_empty() or not keeps:
		_good = String((left[0] as Dictionary).get("good", "")) if not left.is_empty() else ""
	var scrim := ColorRect.new()
	scrim.color = HudStoresVocab.SCRIM_COLOR
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(scrim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	_card = PanelContainer.new()
	_card.custom_minimum_size = Vector2(HudStoresVocab.SHEET_WIDTH, HudStoresVocab.SHEET_HEIGHT)
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := HudStyle.card_stylebox()
	style.bg_color = HudStyle.PANEL_SOLID
	style.set_content_margin_all(HudStoresVocab.SHEET_PADDING)
	_card.add_theme_stylebox_override("panel", style)
	center.add_child(_card)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudStoresVocab.SHEET_SEPARATION)
	_card.add_child(column)
	column.add_child(_header(subject))
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", HudStoresVocab.SHEET_SEPARATION * 2)
	column.add_child(body)
	body.add_child(_left_column(subject, left if _store_focus != "" else SupplyPlan.listed_goods(subject, _mode, _good)))
	body.add_child(_right_column(subject))
	column.add_child(_footer(subject, left))

func _in_rows(rows: Array, good_id: String) -> bool:
	for row in rows:
		if String((row as Dictionary).get("good", "")) == good_id:
			return true
	return false

func _header(subject: Dictionary) -> Control:
	var row := HBoxContainer.new()
	var fmt := HudStoresVocab.SHEET_TITLE_SUPPLY_FORMAT if _mode == SupplyPlan.MODE_SUPPLY \
		else HudStoresVocab.SHEET_TITLE_SEND_FORMAT
	var title := _label(fmt % HudFormat.band_name(subject), HudStoresVocab.TITLE_FONT_SIZE, HudStyle.INK)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(title)
	var close_button := Button.new()
	close_button.text = HudStoresVocab.CLOSE_GLYPH
	close_button.tooltip_text = HudStoresVocab.CLOSE_TIP
	close_button.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(close_button, "ghost")
	close_button.pressed.connect(close)
	close_button.set_meta("supply_close", true)
	row.add_child(close_button)
	return row

func _left_column(subject: Dictionary, left: Array) -> Control:
	var column := VBoxContainer.new()
	column.custom_minimum_size.x = HudStoresVocab.SHEET_LEFT_WIDTH
	column.add_theme_constant_override("separation", 4)
	var any_short := false
	for row in left:
		any_short = any_short or HudStoresVocab.is_short(row as Dictionary)
	var left_head := HudStoresVocab.LEFT_SHORT_HEAD if any_short else HudStoresVocab.LEFT_GOOD_HEAD
	if _store_focus != "" and not any_short:
		left_head = HudStoresVocab.LEFT_STORE_HEAD
	column.add_child(HudWidgets.alloc_section_label(left_head if _mode == SupplyPlan.MODE_SUPPLY else HudStoresVocab.LEFT_SPARE_HEAD))
	if left.is_empty():
		column.add_child(_label(HudStoresVocab.NOTHING_SHORT if _mode == SupplyPlan.MODE_SUPPLY \
			else HudStoresVocab.NOTHING_TO_SPARE, HudStoresVocab.BODY_FONT_SIZE, HudStyle.INK_DIM))
		return column
	# Covered goods sink to the bottom (stable otherwise).
	var live: Array = []
	var covered: Array = []
	for row in left:
		var is_cov := _mode == SupplyPlan.MODE_SUPPLY \
			and SupplyPlan.is_covered(subject, String((row as Dictionary).get("good", "")), _amounts)
		(covered if is_cov else live).append(row)
	for row in live + covered:
		column.add_child(_need_row(subject, row as Dictionary, row in covered))
	return column

func _need_row(subject: Dictionary, row: Dictionary, covered: bool) -> Control:
	var good_id := String(row.get("good", ""))
	var button := Button.new()
	button.custom_minimum_size = Vector2(0.0, HudStoresVocab.NEED_ROW_HEIGHT)
	button.focus_mode = Control.FOCUS_NONE
	button.toggle_mode = false
	HudStyle.apply_button(button, "primary" if good_id == _good else "ghost")
	button.set_meta("supply_need", good_id)
	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	line.offset_left = 6
	line.offset_right = -6
	line.add_theme_constant_override("separation", 6)
	line.add_child(HudWidgets.good_mark(ProductionWidgets.icon_for(good_id), HudStoresVocab.ICON_SIZE))
	var name_label := _label(HudStoresVocab.good_title(good_id, _names), HudStoresVocab.BODY_FONT_SIZE,
		HudStyle.INK_FAINT if covered else HudStyle.INK)
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(name_label)
	var figure := ""
	var ink := HudStyle.INK_DIM
	if _mode == SupplyPlan.MODE_SUPPLY:
		if covered:
			figure = "✓"
			ink = HudStyle.HEALTHY
		elif HudStoresVocab.is_short(row):
			figure = "short %d" % HudStoresVocab.still_short(row)
			ink = HudStoresVocab.status_color(row)
		elif _store_focus != "":
			# On a store the left figure is what the store holds of the good, not the band's own standing.
			figure = str(_focus_held(subject, good_id))
		elif HudStoresVocab.is_below_goal(row) or HudStoresVocab.is_filling(row):
			figure = HudStoresVocab.status_text(row)
			ink = HudStoresVocab.status_color(row)
	else:
		figure = "spare %d" % HudStoresVocab.give_at(row, HudStoresVocab.URGENCY_ROUTINE)
	var figure_label := _label(figure, HudStoresVocab.SMALL_FONT_SIZE, ink)
	figure_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(figure_label)
	button.add_child(line)
	button.pressed.connect(func() -> void:
		_good = good_id
		_rebuild())
	return button

func _right_column(subject: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", HudStoresVocab.SHEET_SEPARATION)
	if _good == "":
		return column
	var row := HudStoresVocab.row_of(subject, _good)
	var label := HudStoresVocab.many_label(_good, _names, _count_names)
	var name := HudFormat.band_name(subject)
	var short := HudStoresVocab.still_short(row)
	var wanted := HudStoresVocab.wanted_of(row)
	var head := ""
	var head_ink := HudStyle.INK
	if _mode == SupplyPlan.MODE_SEND:
		var spare := HudStoresVocab.give_at(row, HudStoresVocab.URGENCY_ROUTINE)
		head = HudStoresVocab.HEAD_SEND_FORMAT % [name, spare, HudStoresVocab.count_label(_good, spare, _names, _count_names)]
	elif HudStoresVocab.is_hungry(row):
		head = HudStoresVocab.HEAD_HUNGRY_FORMAT % [name, short, HudStoresVocab.count_label(_good, short, _names, _count_names)]
	elif HudStoresVocab.is_short(row):
		var runout := float(row.get("runout", HudStoresVocab.NO_RUNOUT))
		var short_label := HudStoresVocab.count_label(_good, short, _names, _count_names)
		if HudStoresVocab.is_out(row):
			head = HudStoresVocab.HEAD_SHORT_OUT_FORMAT % [name, short, short_label]
		elif runout >= 0.0:
			head = HudStoresVocab.HEAD_SHORT_FORMAT % [name, short, short_label, HudStoresVocab.turns_phrase(int(ceilf(runout)))]
		else:
			head = HudStoresVocab.HEAD_SHORT_NO_RUNOUT_FORMAT % [name, short, short_label]
	elif wanted > 0:
		head = HudStoresVocab.HEAD_BELOW_FORMAT % [name, wanted, HudStoresVocab.count_label(_good, wanted, _names, _count_names)]
	elif _store_focus != "":
		var in_store := _focus_held(subject, _good)
		head = HudStoresVocab.STORE_HEAD_FORMAT % [_focus_kind(subject), in_store,
			HudStoresVocab.count_label(_good, in_store, _names, _count_names)]
	else:
		head = HudStoresVocab.HEAD_COVERED_FORMAT % [name, HudStoresVocab.many_label(_good, _names, _count_names)]
	if _mode == SupplyPlan.MODE_SUPPLY and (HudStoresVocab.is_short(row) or wanted > 0):
		head_ink = HudStoresVocab.status_color(row)
	var head_label := _label(head, HudStoresVocab.BODY_FONT_SIZE + 1, head_ink, true)
	head_label.set_meta("supply_head", head)
	column.add_child(head_label)
	var taking := _taking_from_store(subject)
	column.add_child(_planned_bar(row, _focus_held(subject, _good) if taking else -1))
	column.add_child(HudWidgets.alloc_section_label(
		(HudStoresVocab.TAKE_HEAD_FORMAT if _mode == SupplyPlan.MODE_SUPPLY else HudStoresVocab.SEND_HEAD_FORMAT) % label.to_upper()))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 4)
	scroll.add_child(list)
	column.add_child(scroll)
	# A sheet opened to take from a store, on a good nothing is short of, does not offer the neighbours.
	var entries := SupplyPlan.candidates(subject, _good, _others(), _mode) if not taking else []
	var in_reach: Array = entries.filter(func(e): return bool((e as Dictionary)["in_reach"]))
	var out_of_reach := entries.size() - in_reach.size()
	# THE OPEN STORES COME FIRST (nearest first): the sim fills a shortage from them before it asks a neighbour.
	var stores: Array = SupplyPlan.store_entries(subject, _good) if _mode == SupplyPlan.MODE_SUPPLY else []
	for store in stores:
		list.add_child(_store_row(subject, store as Dictionary))
	if in_reach.is_empty() and stores.is_empty():
		list.add_child(_label((HudStoresVocab.NO_GIVERS if _mode == SupplyPlan.MODE_SUPPLY
			else HudStoresVocab.NO_TAKERS) % _noun(true),
			HudStoresVocab.BODY_FONT_SIZE, HudStyle.INK_DIM, true))
	for entry in in_reach:
		list.add_child(_giver_row(subject, entry as Dictionary))
	if out_of_reach > 0:
		list.add_child(_label(HudStoresVocab.OUT_OF_REACH_ONE % _noun(false) if out_of_reach == 1
			else HudStoresVocab.OUT_OF_REACH_MANY % [out_of_reach, _noun(true)], HudStoresVocab.SMALL_FONT_SIZE,
			HudStyle.INK_FAINT))
	return column

## `store_held` >= 0: nothing is wanted, so the bar fills toward what the focused store holds.
func _planned_bar(row: Dictionary, store_held: int = -1) -> Control:
	var short := maxf(float(HudStoresVocab.wanted_of(row)) if store_held < 0 else float(store_held), 1.0)
	var planned := float(SupplyPlan.planned_total(_amounts, _good))
	var bar := ProgressBar.new()
	bar.custom_minimum_size.y = HudStoresVocab.BAR_HEIGHT
	bar.show_percentage = false
	bar.min_value = 0.0
	bar.max_value = short if _mode == SupplyPlan.MODE_SUPPLY else maxf(float(HudStoresVocab.give_at(row, HudStoresVocab.URGENCY_ROUTINE)), 1.0)
	bar.value = planned
	bar.add_theme_stylebox_override("background", _flat(HudStyle.LINE_SOFT))
	bar.add_theme_stylebox_override("fill", _flat(HudStyle.HEALTHY))
	return bar

func _flat(color: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(HudStoresVocab.BAR_CORNER)
	return sb

func _giver_row(subject: Dictionary, entry: Dictionary) -> Control:
	var id := int(entry["id"])
	var panel := PanelContainer.new()
	panel.custom_minimum_size.y = HudStoresVocab.GIVER_ROW_HEIGHT
	panel.add_theme_stylebox_override("panel", HudStyle.readout_stylebox())
	panel.set_meta("supply_giver", id)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 8)
	panel.add_child(line)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override("separation", 0)
	var name_line := HBoxContainer.new()
	name_line.add_theme_constant_override("separation", 6)
	var name_label := _label(String(entry["name"]), HudStoresVocab.BODY_FONT_SIZE + 1, HudStyle.INK)
	name_line.add_child(name_label)
	if bool(entry["leader"]) and _mode == SupplyPlan.MODE_SUPPLY:
		var crown := _label(HudStoresVocab.CHIEF_MARK, HudStoresVocab.BODY_FONT_SIZE, HudStyle.WARN)
		crown.tooltip_text = HudStoresVocab.CHIEF_TIP
		name_line.add_child(crown)
	text.add_child(name_line)
	var amount := int((_amounts.get(_good, {}) as Dictionary).get(id, 0))
	var info := ""
	var ink := HudStyle.INK_DIM
	if _mode == SupplyPlan.MODE_SEND:
		info = HudStoresVocab.TAKER_SHORT_FORMAT % [int(entry["short"]), int(entry["stock"])]
	elif bool(entry["leader"]):
		var urgency_word := HudStoresVocab.URGENCY_WORD_HUNGRY \
			if int(entry["urgency"]) == HudStoresVocab.URGENCY_HUNGRY else HudStoresVocab.URGENCY_WORD_SHORT
		info = HudStoresVocab.GIVER_STOCK_CHIEF_FORMAT % [int(entry["cap"]), HudFormat.band_name(subject), urgency_word]
	else:
		info = HudStoresVocab.GIVER_STOCK_FORMAT % [int(entry["stock"]), int(entry["spare"])]
		if amount > int(entry["spare"]):
			info = HudStoresVocab.GIVER_LEAVES_FORMAT % (amount - int(entry["spare"]))
			ink = HudStyle.WARN
	text.add_child(_label(info, HudStoresVocab.SMALL_FONT_SIZE, ink, true))
	line.add_child(text)
	line.add_child(_stepper(id, amount, int(entry["cap"])))
	return panel

## **AN OPEN STORE AS A GIVER**: `Storage pit · 3 hexes`, what it holds of the good, and the band's own limit once that is what
## stops the stepper (`Your band can carry 40 more this turn`). The receiver carries a fetch, so the cap is the pack room, not what a
## giver can spare.
func _store_row(subject: Dictionary, store: Dictionary) -> Control:
	var key := String(store["key"])
	var amount := int((_amounts.get(_good, {}) as Dictionary).get(key, 0))
	var cap := SupplyPlan.store_cap(subject, store, _good, _amounts)
	var held := int(store["held"])
	var panel := PanelContainer.new()
	panel.custom_minimum_size.y = HudStoresVocab.GIVER_ROW_HEIGHT
	panel.add_theme_stylebox_override("panel", HudStyle.readout_stylebox())
	panel.set_meta("supply_store", key)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 8)
	panel.add_child(line)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override("separation", 0)
	var kind := String(store["kind"]) if String(store["kind"]) != "" else HudStoresVocab.STORE_GIVER_FALLBACK
	var name_label := _label(HudStoresVocab.STORE_GIVER_NAME_FORMAT % [kind, HudStoresVocab.distance_words(int(store["distance"]))],
		HudStoresVocab.BODY_FONT_SIZE + 1, HudStyle.INK)
	text.add_child(name_label)
	var info := HudStoresVocab.STORE_HOLDS_FORMAT % [held, HudStoresVocab.count_label(_good, held, _names, _count_names)]
	var ink := HudStyle.INK_DIM
	var binds := cap < held
	if binds:
		var left := maxi(cap - amount, 0)
		info = HudStoresVocab.STORE_CARRY_LIMIT_FORMAT % left if left > 0 else HudStoresVocab.STORE_CARRY_FULL
		ink = HudStyle.WARN
	var info_label := _label(info, HudStoresVocab.SMALL_FONT_SIZE, ink, true)
	info_label.set_meta("supply_store_info", info)
	text.add_child(info_label)
	line.add_child(text)
	line.add_child(_stepper(key, amount, cap))
	return panel

func _stepper(id: Variant, amount: int, cap: int) -> Control:
	var box := HBoxContainer.new()
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.add_theme_constant_override("separation", 4)
	var less := Button.new()
	less.text = HudWorkVocab.STEPPER_MINUS_FACE
	less.focus_mode = Control.FOCUS_NONE
	less.disabled = amount <= 0
	HudStyle.apply_button(less, "ghost")
	less.set_meta("supply_less", id)
	box.add_child(less)
	var value := _label(str(amount), HudStoresVocab.BODY_FONT_SIZE + 2, HudStyle.INK if amount > 0 else HudStyle.INK_FAINT)
	value.custom_minimum_size.x = 36.0
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	value.set_meta("supply_value", amount)
	box.add_child(value)
	var more := Button.new()
	more.text = HudWorkVocab.STEPPER_PLUS_FACE
	more.focus_mode = Control.FOCUS_NONE
	more.disabled = amount >= cap
	HudStyle.apply_button(more, "ghost")
	more.set_meta("supply_more", id)
	box.add_child(more)
	StepControl.bind(less, more, {"key": "supply:%s:%s" % [_good, id], "value": amount, "least": 0, "most": cap,
		"shows": value, "format": func(shown: float) -> String: return str(int(shown)),
		"stepped": func(step: float) -> void: _step(id, int(step), cap)})
	return box

func _step(id: Variant, delta: int, cap: int) -> void:
	var by_good: Dictionary = _amounts.get(_good, {})
	by_good[id] = clampi(int(by_good.get(id, 0)) + delta, 0, cap)
	_amounts[_good] = by_good
	_rebuild()

func _footer(subject: Dictionary, left: Array) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudStoresVocab.SHEET_SEPARATION)
	var fill_one := Button.new()
	fill_one.text = HudStoresVocab.FILL_GOOD_FORMAT % HudStoresVocab.many_label(_good, _names, _count_names)
	fill_one.focus_mode = Control.FOCUS_NONE
	var supplying := _mode == SupplyPlan.MODE_SUPPLY
	var fill_one_empty := _good != "" and _plan(subject, _good).is_empty()
	var reason := ""
	fill_one.disabled = _good == "" or fill_one_empty
	if fill_one_empty:
		var good_words := HudStoresVocab.many_label(_good, _names, _count_names)
		if supplying and HudStoresVocab.wanted_of(HudStoresVocab.row_of(subject, _good)) <= 0:
			fill_one.tooltip_text = HudStoresVocab.FILL_NOT_NEEDED_FORMAT % [HudFormat.band_name(subject), good_words]
			reason = fill_one.tooltip_text
		else:
			fill_one.tooltip_text = (HudStoresVocab.FILL_NO_GIVER_FORMAT if supplying else HudStoresVocab.FILL_NO_TAKER_FORMAT) \
				% [_noun(false), good_words]
			reason = (HudStoresVocab.NOBODY_TO_SPARE_FORMAT if supplying else HudStoresVocab.NOBODY_NEEDS_FORMAT) \
				% good_words
	HudStyle.apply_button(fill_one, "ghost")
	fill_one.set_meta("supply_fill_good", true)
	var take_all := _taking_from_store(subject)
	if take_all:
		fill_one.text = HudStoresVocab.TAKE_ALL
		var take_plan := SupplyPlan.take_all(subject, _store_focus, _good, _amounts)
		fill_one.disabled = take_plan.is_empty()
		fill_one.tooltip_text = HudStoresVocab.TAKE_ALL_FULL_TIP if take_plan.is_empty() else ""
		reason = fill_one.tooltip_text
	fill_one.pressed.connect(func() -> void:
		_amounts[_good] = SupplyPlan.take_all(subject, _store_focus, _good, _amounts) if take_all else _plan(subject, _good)
		_rebuild())
	row.add_child(fill_one)
	# Fill every need fills shortages: with none on a store focus it would only sit there doing nothing.
	var any_short := false
	for r in left:
		any_short = any_short or HudStoresVocab.is_short(r as Dictionary)
	var show_fill_all := _store_focus == "" or any_short
	var fill_all := Button.new()
	fill_all.text = HudStoresVocab.FILL_ALL
	fill_all.focus_mode = Control.FOCUS_NONE
	var fill_all_empty := false
	if not left.is_empty():
		fill_all_empty = true
		for r in left:
			if not _plan(subject, String((r as Dictionary).get("good", ""))).is_empty():
				fill_all_empty = false
				break
	fill_all.disabled = left.is_empty() or fill_all_empty
	if fill_all_empty:
		fill_all.tooltip_text = (HudStoresVocab.FILL_ALL_NO_GIVER if supplying else HudStoresVocab.FILL_ALL_NO_TAKER) \
			% _noun(false)
	HudStyle.apply_button(fill_all, "ghost")
	fill_all.set_meta("supply_fill_all", true)
	fill_all.pressed.connect(func() -> void:
		for r in left:
			# On a store focus the list also holds goods that are not short: those keep what the player picked.
			if supplying and not HudStoresVocab.is_short(r as Dictionary):
				continue
			var g := String((r as Dictionary).get("good", ""))
			_amounts[g] = _plan(subject, g)
		_rebuild())
	if show_fill_all:
		row.add_child(fill_all)
	else:
		fill_all.free()
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	var totals := SupplyPlan.totals(subject, _others(), _amounts, _mode)
	var move := Button.new()
	var total := int(totals["total"])
	var ask := int(totals["ask"])
	move.text = (HudStoresVocab.MOVE_ASK_FORMAT % [total, ask]) if ask > 0 and ask < total \
		else HudStoresVocab.MOVE_FORMAT % total
	move.focus_mode = Control.FOCUS_NONE
	move.disabled = total <= 0
	HudStyle.apply_button(move, "primary")
	move.set_meta("supply_move", true)
	move.pressed.connect(_on_move)
	# A dim button has its one reason beside it; one reason speaks for the row.
	if reason == "" and move.disabled:
		reason = HudStoresVocab.NOTHING_PICKED
	if reason != "":
		spacer.add_child(_reason_label(reason))
	row.add_child(move)
	return row

## The footer's reason, across the room between the fill buttons and `Move`.
func _reason_label(reason: String) -> Label:
	var said := _label(reason, LookStyle.NOTE_SIZE, HudStyle.INK_DIM, true)
	said.name = "Reason"
	said.set_anchors_preset(Control.PRESET_FULL_RECT)
	said.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	said.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return said

func _plan(subject: Dictionary, good_id: String) -> Dictionary:
	return SupplyPlan.fill_supply(subject, good_id, _others(), _amounts) if _mode == SupplyPlan.MODE_SUPPLY \
		else SupplyPlan.fill_send(subject, good_id, _others())

func _store_by_key(key: String, good_id: String) -> Dictionary:
	for store in SupplyPlan.store_entries(_subject(), good_id):
		if String((store as Dictionary)["key"]) == key:
			return store as Dictionary
	return {}

func _on_move() -> void:
	var moves: Array = []
	for good_id in _amounts:
		for id in (_amounts[good_id] as Dictionary):
			var amount := int((_amounts[good_id] as Dictionary)[id])
			if amount <= 0:
				continue
			if SupplyPlan.is_store_key(id):
				var store := _store_by_key(String(id), String(good_id))
				moves.append({"store": {HudStoresVocab.KEY_STORE_X: int(store.get("x", -1)), HudStoresVocab.KEY_STORE_Y: int(store.get("y", -1)),
					HudStoresVocab.KEY_STORE_BRANCH: String(store.get("branch", ""))}, "kind": String(store.get("kind", "")),
					"to": _subject_id, "good": String(good_id), "amount": amount})
			elif _mode == SupplyPlan.MODE_SUPPLY:
				moves.append({"from": int(id), "to": _subject_id, "good": String(good_id), "amount": amount})
			else:
				moves.append({"from": _subject_id, "to": int(id), "good": String(good_id), "amount": amount})
	move_requested.emit(moves)
	close()
