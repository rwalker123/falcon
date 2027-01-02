extends CanvasLayer
class_name BandCityPanel

## **The work list**: fixed on the left, full height, over the map, on the glass (`ScreenLayout.LIST`).
## It is the frame of every page about the people (a band, a ward, a tribe, a city, the faction): the
## page names, what the subject belongs to and its free hands, the subject itself, the page, and the two
## words at the foot. A SUBJECT declares its pages (`set_zone_layout`) and fills them (`set_zones`); the
## panel places what it is given and reads no snapshot.
##
## The map keeps nothing back for it. Only the solid part takes the mouse; the faded edge beside it is
## the map's. A big view stands over it, and the list is hidden until that view goes.

## The player walked the subjects (`-1` back, `+1` on).
signal cycle_requested(delta: int)
## The subject's name or its free hands were pressed: go to it on the map.
signal subject_activated
signal hands_activated
signal breadcrumb_activated
signal rename_submitted(new_name: String)
signal production_requested
signal knowledge_requested
## The room a page has changed, so a paged page must page again.
signal zones_resized
## The page on screen changed without a re-render.
signal shown_zone_changed
## A new set of pages was handed in.
signal zones_set

const LAYER_INDEX := 103
## The width of one block of the old panel's style: a party's strip, a zone of the faction page.
const ZONE_PARTY_WIDTH := 354.0
const PANEL_CONTENT_MARGIN_H := 12
const PANEL_CONTENT_MARGIN_V := 10
const ICON_BUTTON_SIZE := 24.0
const ICON_BUTTON_FONT_SIZE := 13
## An icon face's art, and the padding that keeps the art inside the button.
const ICON_BUTTON_ICON_MAX_WIDTH := 18
const ICON_BUTTON_SPRITE_PADDING := (ICON_BUTTON_SIZE - ICON_BUTTON_ICON_MAX_WIDTH) / 2.0
const BODY_EMPTY_TEXT := "No band selected"
## Between the page names, the header, the page and the foot.
const PART_SEPARATION := 10
## Above the foot, under it, and between the top of the screen and the page names.
const FRAME_PAD_TOP := 0
const FRAME_PAD_BOTTOM := 12
const CARRY_SETTLE_FRAMES := 3

const ZONE_BAND := &"band"
const ZONE_WORK := &"work"
const ZONE_PARTIES := &"parties"
const ZONE_TRADE := &"trade"
const ZONE_PEOPLES := &"peoples"
const ZONE_ARMY := &"army"
const ZONE_LEADERS := &"leaders"
const ZONE_STORES := &"stores"
const ZONE_KEYS: Array[StringName] = [ZONE_BAND, ZONE_WORK, ZONE_PARTIES, ZONE_STORES, ZONE_TRADE,
	ZONE_PEOPLES, ZONE_ARMY, ZONE_LEADERS]
const ZONE_SPEC_KEY := "key"
const ZONE_SPEC_LABEL := "label"

const DEFAULT_ZONE_LAYOUT: Array[Dictionary] = [
	{ZONE_SPEC_KEY: ZONE_BAND, ZONE_SPEC_LABEL: ""},
	{ZONE_SPEC_KEY: ZONE_WORK, ZONE_SPEC_LABEL: ""},
	{ZONE_SPEC_KEY: ZONE_PARTIES, ZONE_SPEC_LABEL: ""},
]
const DEFAULT_TAB := ZONE_WORK
const CYCLE_PREV := -1
const CYCLE_NEXT := 1

const CONFIG_PATH := "user://band_city_dock.cfg"
const CONFIG_SECTION := "dock"
const CONFIG_KEY_TAB := "tab"
## The Work page's sort, stored here and read by whoever owns that page.
const CONFIG_KEY_WORK_SORT := "work_sort"
## Set by a harness to keep its preferences off the player's.
static var config_path_override := ""

var _shown := true
var _layout: ScreenLayoutController = null
var _root: Control = null
var _frame: MarginContainer = null
var _names: ListPageNames = null
var _header: ListHeader = null
var _foot: ListFoot = null
var _body_host: VBoxContainer = null
var _empty_state: Label = null
## Where the page stands: the scrolling pages and the work page, one at a time.
var _page_area: Control = null
var _page_scroll: ListScroll = null
var _work_host: Control = null
var _band_present := false
var _zones: Dictionary = {}
var _zone_layout: Array[Dictionary] = DEFAULT_ZONE_LAYOUT
var _active_tab: StringName = DEFAULT_TAB
var _work_sort_pref := ""
## zone -> {words, danger}: what a page's name says on hover, and whether it is red.
var _tab_badges: Dictionary = {}
var _page_key := ""
## Each scroll's offset, carried across a rebuild of the same page.
var _carried: Dictionary = {}
var _carry_pending := false
var _last_work_zone_size := Vector2.ZERO


func _ready() -> void:
	layer = LAYER_INDEX
	_load_prefs()
	_build()
	var vp := get_viewport()
	if vp != null:
		vp.size_changed.connect(_place)
	_place()


func _exit_tree() -> void:
	# A panel leaving the tree gives back the list's room, or the big views stay narrowed by it.
	if _layout != null:
		_layout.layout_changed.disconnect(_place)
		_layout.set_list_open(false)
		_layout = null
	for zone_variant in _zones.values():
		if zone_variant is Node and is_instance_valid(zone_variant) and (zone_variant as Node).get_parent() == null:
			(zone_variant as Node).free()
	_zones.clear()


# ---- where it stands ---------------------------------------------------------

## Take the screen's layout as the one that places the list; `null` lets it go.
func bind_layout(layout: ScreenLayoutController) -> void:
	if _layout == layout:
		return
	if _layout != null:
		_layout.layout_changed.disconnect(_place)
		_layout.set_list_open(false)
	_layout = layout
	if _layout != null:
		_layout.layout_changed.connect(_place)
		_layout.set_list_open(_shown)
	_place()


## The list's rects: the layout's, or its own of a bare window where no layout places it.
func _list_rects() -> Dictionary:
	if _layout != null and _layout.rect(ScreenLayout.LIST).has_area():
		return {ScreenLayout.LIST_SOLID: _layout.rect(ScreenLayout.LIST_SOLID),
			ScreenLayout.LIST_TEXT: _layout.rect(ScreenLayout.LIST_TEXT)}
	var window := get_viewport().get_visible_rect().size if get_viewport() != null else Vector2.ZERO
	return ScreenLayout.list_rects(Rect2(Vector2.ZERO, window))


func _place() -> void:
	if _root == null or not is_inside_tree():
		return
	var rects := _list_rects()
	var solid: Rect2 = rects[ScreenLayout.LIST_SOLID]
	var words: Rect2 = rects[ScreenLayout.LIST_TEXT]
	_root.position = solid.position
	_root.size = solid.size
	_frame.add_theme_constant_override("margin_left", int(words.position.x - solid.position.x))
	_frame.add_theme_constant_override("margin_right", int(solid.end.x - words.end.x))
	_header.set_room(words.size.x)
	# A big view stands over the list, which takes nothing until it goes.
	_root.visible = _shown and not (_layout != null and (_layout.big_open() or _layout.map_view_open()))
	_rebuild_page_names()
	_notify_zones_resized()


## Whether the narrow list is the one standing.
func _is_narrow() -> bool:
	var solid: Rect2 = _list_rects()[ScreenLayout.LIST_SOLID]
	return solid.size.x < ScreenLayout.LIST_SOLID_WIDTH


## The list's solid rect on screen, empty while it is not drawn.
func card_rect() -> Rect2:
	return _root.get_global_rect() if _root != null and _root.visible else Rect2()


func set_shown(shown: bool) -> void:
	if shown == _shown:
		return
	_shown = shown
	if _layout != null:
		_layout.set_list_open(shown)
	_place()


# ---- the subject -------------------------------------------------------------

## The subject's name; `detail` is what else there is to say of it (its stage, where it is), on the
## name's hover. A people's or a city's page passes its bare name as `rename_name`, which offers `Rename`,
## and the page's key as `rename_key`.
func set_header(subject_name: String, detail: String = "", rename_name: String = "",
		rename_key: String = "") -> void:
	_header.set_subject(subject_name, detail, rename_name, rename_key)


func set_breadcrumb(parent_name: String, words: String = "") -> void:
	_header.set_parent_name(words if words != "" else parent_name, "" if parent_name == "" \
		else HudTribeVocab.BREADCRUMB_TIP_FORMAT % [parent_name, HudTribeVocab.BREADCRUMB_TIP])


## What page this is, where it belongs to nothing: words, not a way anywhere.
func set_page_kind(words: String) -> void:
	_header.set_page_kind(words)


func set_cycler(index: int, count: int) -> void:
	_header.set_walk(index, count)


func set_hands(total: int, free: int) -> void:
	_header.set_hands(total, free)


## The aggregate pages are on no hex, so their name and hands lead nowhere.
func set_subject_jumpable(jumpable: bool) -> void:
	_header.set_jumpable(jumpable)


# ---- the pages ---------------------------------------------------------------

## Declare the pages of the subject about to be filled: `{key, label}` in order.
func set_zone_layout(specs: Array) -> void:
	var next: Array[Dictionary] = []
	for spec_variant in specs:
		if spec_variant is Dictionary and ZONE_KEYS.has(StringName((spec_variant as Dictionary).get(ZONE_SPEC_KEY, &""))):
			next.append(spec_variant)
	if next.is_empty() or next == _zone_layout:
		return
	_free_zones()
	_zone_layout = next
	_rebuild_page_names()


## Fill the declared pages. The panel takes the controls over and frees them at the next fill.
func set_zones(contents: Dictionary) -> void:
	_free_zones()
	var declared := _zone_order()
	for key in contents:
		var content_variant: Variant = contents[key]
		if not (content_variant is Control):
			continue
		if declared.has(StringName(key)):
			_zones[StringName(key)] = content_variant
		else:
			(content_variant as Node).queue_free()
	if _zones.is_empty():
		set_band_present(false)
		return
	_band_present = true
	_empty_state.visible = false
	_page_area.visible = true
	_rebuild_page_names()
	_reparent_zones()
	_restore_page_scroll()
	zones_set.emit()


func set_band_present(present: bool) -> void:
	_band_present = present
	if not present:
		_free_zones()
	_empty_state.visible = not present
	_page_area.visible = present


## Where the Work page stands.
func work_page_host() -> Control:
	return _work_host


## The height and width a page has, which no content moves.
func zone_size(_zone: StringName) -> Vector2:
	if not _shown or _root == null:
		return Vector2.ZERO
	var rects := _list_rects()
	var words: Rect2 = rects[ScreenLayout.LIST_TEXT]
	var chrome := _names.get_combined_minimum_size().y + _header.get_combined_minimum_size().y \
		+ _foot.get_combined_minimum_size().y + float(3 * PART_SEPARATION + FRAME_PAD_TOP + FRAME_PAD_BOTTOM)
	return Vector2(words.size.x, maxf(words.size.y - chrome, 0.0))


func work_zone_size() -> Vector2:
	return zone_size(ZONE_WORK)


## Whether `zone` is the page on screen.
func shows_zone(zone: StringName) -> bool:
	return _shown and _effective_tab() == zone


## What a zone's blocks are children of.
func block_host(zone: StringName, fallback: Control) -> Control:
	var control: Variant = _zones.get(zone)
	return control as Control if control is Control else fallback


func set_active_tab(zone: StringName) -> void:
	if not ZONE_KEYS.has(zone) or zone == _active_tab:
		return
	var was := _effective_tab()
	_active_tab = zone
	_save_prefs()
	_rebuild_page_names()
	_reparent_zones()
	if _effective_tab() != was:
		shown_zone_changed.emit()


## What page `zone` is waiting on, in words for its name's hover; `danger` turns the name red.
func set_tab_badge(zone: StringName, words: String, danger: bool = false) -> void:
	if not ZONE_KEYS.has(zone):
		return
	_tab_badges[zone] = {"words": words, "danger": danger}
	_rebuild_page_names()


func set_knowledge_new(count: int) -> void:
	_foot.set_new_count(count)


func knowledge_new() -> int:
	return _foot.new_count()


## The page the scroll offset belongs to: a new one starts at its top.
func set_page_key(key: String) -> void:
	if key == _page_key:
		return
	_page_key = key
	_carried.clear()
	_page_scroll.scroll_vertical = 0


## Scroll the page so `target` is on screen, once its layout has settled.
func reveal_control(target: Control) -> void:
	for _frame_index in range(CARRY_SETTLE_FRAMES + 1):
		await get_tree().process_frame
	if not is_instance_valid(target) or not target.is_inside_tree():
		return
	for scroll: ListScroll in [_page_scroll]:
		if scroll.is_ancestor_of(target):
			scroll.ensure_control_visible(target)


func _zone_order() -> Array[StringName]:
	var keys: Array[StringName] = []
	for spec in _zone_layout:
		keys.append(StringName(spec.get(ZONE_SPEC_KEY, &"")))
	return keys


func _tab_label_text(zone: StringName) -> String:
	for spec in _zone_layout:
		if StringName(spec.get(ZONE_SPEC_KEY, &"")) == zone:
			return String(spec.get(ZONE_SPEC_LABEL, ""))
	return ""


## The selected page, or the first the subject has: the selection outlives a change of subject.
func _effective_tab() -> StringName:
	if _zones.get(_active_tab) is Control:
		return _active_tab
	for zone in _zone_order():
		if _zones.get(zone) is Control:
			return zone
	return _active_tab


func _rebuild_page_names() -> void:
	if _names == null:
		return
	var open := _effective_tab()
	var pages: Array[Dictionary] = []
	for zone in _zone_order():
		var badge: Dictionary = _tab_badges.get(zone, {})
		pages.append({"id": zone, "word": _tab_label_text(zone), "hover": String(badge.get("words", "")),
			"danger": bool(badge.get("danger", false)), "open": zone == open})
	_names.show_pages(pages, _is_narrow())


func _reparent_zones() -> void:
	var open := _effective_tab()
	for zone in _zone_order():
		var zone_variant: Variant = _zones.get(zone)
		if not (zone_variant is Control):
			continue
		var control: Control = zone_variant
		if zone != open:
			_detach(control)
			continue
		# The Work page is drawn in `work_page_host()`; its zone only says the page is there.
		if zone == ZONE_WORK:
			_detach(control)
			continue
		if control.get_parent() != _page_scroll:
			_detach(control)
			_page_scroll.add_child(control)
		control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		control.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_work_host.visible = open == ZONE_WORK
	_page_scroll.visible = open != ZONE_WORK


func _free_zones() -> void:
	_capture_page_scroll()
	for key in _zones:
		var zone_variant: Variant = _zones[key]
		if zone_variant is Node:
			_detach(zone_variant)
			(zone_variant as Node).queue_free()
	_zones.clear()


func _detach(node: Node) -> void:
	if node != null and node.get_parent() != null:
		node.get_parent().remove_child(node)


## Only a scroll that is drawn answers for its offset; a hidden one keeps what it last said.
func _capture_page_scroll() -> void:
	for scroll: ListScroll in [_page_scroll]:
		if scroll != null and scroll.is_visible_in_tree():
			_carried[scroll] = scroll.scroll_vertical


## A rebuilt page has no height until its layout settles, so the offset is put back as the bar grows.
func _restore_page_scroll() -> void:
	for scroll: ListScroll in [_page_scroll]:
		_apply_page_scroll(scroll)
	_carry_pending = true
	for _frame_index in range(CARRY_SETTLE_FRAMES):
		if not is_inside_tree():
			break
		await get_tree().process_frame
	_carry_pending = false


func _apply_page_scroll(scroll: ListScroll) -> void:
	var want := int(_carried.get(scroll, 0))
	if want <= 0:
		return
	scroll.scroll_vertical = want
	var bar := scroll.get_v_scroll_bar()
	if bar.has_meta("carry_hooked"):
		return
	bar.set_meta("carry_hooked", true)
	bar.changed.connect(func() -> void:
		var target := int(_carried.get(scroll, 0))
		if _carry_pending and target > 0:
			scroll.scroll_vertical = target)


func _notify_zones_resized() -> void:
	var size_now := work_zone_size()
	if size_now.is_equal_approx(_last_work_zone_size):
		return
	_last_work_zone_size = size_now
	zones_resized.emit()


# ---- building ----------------------------------------------------------------

func _build() -> void:
	_root = Control.new()
	_root.name = "PanelRoot"
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.clip_contents = true
	add_child(_root)
	_frame = MarginContainer.new()
	_frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_frame.add_theme_constant_override("margin_top", FRAME_PAD_TOP)
	_frame.add_theme_constant_override("margin_bottom", FRAME_PAD_BOTTOM)
	_root.add_child(_frame)
	var column := VBoxContainer.new()
	column.name = "PanelColumn"
	column.add_theme_constant_override("separation", PART_SEPARATION)
	_frame.add_child(column)

	_names = ListPageNames.new()
	_names.picked.connect(set_active_tab)
	column.add_child(_names)
	_header = ListHeader.new()
	_header.cycled.connect(func(delta: int) -> void: cycle_requested.emit(delta))
	_header.subject_pressed.connect(func() -> void: subject_activated.emit())
	_header.hands_pressed.connect(func() -> void: hands_activated.emit())
	_header.parent_pressed.connect(func() -> void: breadcrumb_activated.emit())
	_header.name_entered.connect(func(new_name: String) -> void: rename_submitted.emit(new_name))
	column.add_child(_header)

	_body_host = VBoxContainer.new()
	_body_host.name = "BandBodyHost"
	_body_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_body_host)
	_empty_state = LookStyle.text(LookStyle.SIDE_SIZE, LookStyle.Tone.QUIET, BODY_EMPTY_TEXT)
	_body_host.add_child(_empty_state)
	_page_area = Control.new()
	_page_area.name = "PageArea"
	_page_area.clip_contents = true
	_page_area.visible = false
	_page_area.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body_host.add_child(_page_area)
	_page_scroll = ListScroll.new()
	_page_scroll.name = "PageScroll"
	_page_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_page_area.add_child(_page_scroll)
	_work_host = Control.new()
	_work_host.name = "WorkPageHost"
	_work_host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_work_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_work_host.visible = false
	_page_area.add_child(_work_host)

	_foot = ListFoot.new()
	_foot.production_pressed.connect(func() -> void: production_requested.emit())
	_foot.knowledge_pressed.connect(func() -> void: knowledge_requested.emit())
	column.add_child(_foot)
	# The lines above and below the page take from its room, and may only learn their height a frame late.
	for part: Control in [_names, _header, _foot]:
		part.minimum_size_changed.connect(func() -> void: _notify_zones_resized.call_deferred())


# ---- shared faces ------------------------------------------------------------

## An icon button's face: art or glyph, never both. **Public and `static`** because `ProductionStrip`
## builds its buttons with it.
static func make_icon_button(glyph: String, tooltip: String, sprite: Texture2D = null) -> Button:
	var btn := Button.new()
	if sprite != null:
		btn.icon = sprite
		btn.add_theme_constant_override("icon_max_width", ICON_BUTTON_ICON_MAX_WIDTH)
	else:
		btn.text = glyph
	btn.tooltip_text = tooltip
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(ICON_BUTTON_SIZE, ICON_BUTTON_SIZE)
	btn.add_theme_font_size_override("font_size", ICON_BUTTON_FONT_SIZE)
	HudStyle.apply_button(btn, "ghost")
	if sprite != null:
		repad_button_for_sprite(btn)
		# A SYMBOL-family face is one flat white tone and takes the ghost label's own ink in every state
		# (`SymbolSprites`); a picture keeps its colours, so this only fires for the symbols.
		if SymbolSprites.is_symbol_texture(sprite):
			for state in ["icon_normal_color", "icon_pressed_color", "icon_focus_color",
					"icon_hover_color", "icon_hover_pressed_color"]:
				btn.add_theme_color_override(state, HudStyle.button_font_color("ghost"))
			btn.add_theme_color_override("icon_disabled_color", HudStyle.button_font_color("ghost", true))
	return btn


## The ghost button's faces with art padding in place of label padding.
static func repad_button_for_sprite(btn: Button) -> void:
	var boxes := HudStyle.button_styleboxes("ghost")
	for item in boxes:
		var sb: StyleBoxFlat = boxes[item]
		sb.content_margin_left = ICON_BUTTON_SPRITE_PADDING
		sb.content_margin_right = ICON_BUTTON_SPRITE_PADDING
		sb.content_margin_top = ICON_BUTTON_SPRITE_PADDING
		sb.content_margin_bottom = ICON_BUTTON_SPRITE_PADDING
		btn.add_theme_stylebox_override(item, sb)


# ---- preferences -------------------------------------------------------------

func _load_prefs() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(_config_path()) != OK:
		return
	var tab := StringName(str(cfg.get_value(CONFIG_SECTION, CONFIG_KEY_TAB, String(DEFAULT_TAB))))
	if ZONE_KEYS.has(tab):
		_active_tab = tab
	# Unvalidated: the sort's words are its page's, which rejects one it does not know.
	_work_sort_pref = str(cfg.get_value(CONFIG_SECTION, CONFIG_KEY_WORK_SORT, ""))


func _save_prefs() -> void:
	var cfg := ConfigFile.new()
	cfg.load(_config_path())   # keeps any other section; a missing file is none
	cfg.set_value(CONFIG_SECTION, CONFIG_KEY_TAB, String(_active_tab))
	cfg.set_value(CONFIG_SECTION, CONFIG_KEY_WORK_SORT, _work_sort_pref)
	cfg.save(_config_path())


## The Work page's persisted sort, `""` when the player has never chosen one.
func work_sort_pref() -> String:
	return _work_sort_pref


func set_work_sort_pref(value: String) -> void:
	_work_sort_pref = value
	_save_prefs()


static func _config_path() -> String:
	return config_path_override if config_path_override != "" else CONFIG_PATH
