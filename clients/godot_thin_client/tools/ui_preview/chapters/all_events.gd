extends RefCounted

## ALL EVENTS (#1237): the log as a big view, fed through the real dock and HUD. One line a kind a turn, summed
## against the raw rows; an alert never inside a quiet sum; each link; the filters saved; twenty turns kept.

const EXPECTED_CHECKPOINTS := 36

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const EventBar := preload("res://tools/ui_preview/event_bar.gd")
const Model := preload("res://src/scripts/ui/hud/EventLogModel.gd")
const V := preload("res://src/scripts/ui/hud/hud_event_log_vocab.gd")

const NOW := 30
const KEPT := 20
const WARDS := 4
const WARD_NAMES := ["Rushford", "Duskmere", "Millstone", "Foxhollow"]
const FIRST_BAND := 5
const LEAVERS := [12, 27, 23, 27]
const BORN := [20, 22]
const DIED := [30, 32]
const SPEARS := 900
## A headline too long for the turns' column, in the sim's own shape.
const LONG_LABEL := "Duanek: Yarreth tribe Guard sighted at (22, 11), 8\u201324 soldiers; 6 hexes east of Millstone; closing on Millstone, 6 hexes away, 5 turns"
const SEQ_BASE := 1000
const SIZES := [Vector2i(1280, 800), Vector2i(1920, 1080), Vector2i(3840, 1050)]

var h
var _bar: EventDockPanel
var _seq := SEQ_BASE
var _sent: Array = []


func run(harness) -> void:
	h = harness
	# Nothing an earlier chapter left picked or open stands in these pictures.
	h._hud.reset_world_state()
	h._hud.release_selection()
	var left_over: Array = h.find_children("*", "BandCityPanel", true, false).filter(
		func(node: CanvasLayer) -> bool: return node.visible)
	for node: CanvasLayer in left_over:
		node.visible = false
	var roster := _roster()
	h._hud.update_band_alerts(roster)
	_bar = await EventBar.mount(h)
	h._hud.set_event_dock(_bar)
	_bar.band_work_tab_requested.connect(func(band: int) -> void: _sent.append(["work", band]))
	_bar.leader_place_link_requested.connect(
		func(post: String, place: int, leader: int) -> void: _sent.append(["leader", post, place, leader]))
	_bar.army_event_link_requested.connect(func(unit: int, hex: Vector2i) -> void: _sent.append(["army", unit, hex]))
	_bar.army_attack_requested.connect(
		func(enemy: int, unit: int, band: int) -> void: _sent.append(["attack", enemy, unit, band]))
	_bar.source_place_requested.connect(func(token: String) -> void: _sent.append(["place", token]))
	var place := func(x: int, y: int) -> void: _sent.append(["show", x, y])
	h._hud.alert_focus_requested.connect(place)
	_bar.set_place_known(func(_token: String) -> bool: return true)
	var labels := {}
	for index in WARDS:
		labels[str(FIRST_BAND + index)] = WARD_NAMES[index]
	_bar.set_band_labels(labels)
	_bar.set_sighted_armies(_sighted(true))
	_bar.ingest_events(_history())
	await h._settle()
	await _check_open()
	await _check_sums()
	await _check_filters()
	await _check_links()
	await _check_kept()
	await _draw_sizes()
	await _turn_arrives_while_open()
	h._hud.close_listing()
	h._hud.alert_focus_requested.disconnect(place)
	EventBar.release(h, _bar)
	for node: CanvasLayer in left_over:
		node.visible = true
	await h._settle()


## A turn that arrives while the view is open is drawn into it; a hunt the sim names without a verb is said.
func _turn_arrives_while_open() -> void:
	var level: String = _bar._detail_level
	_bar.set_detail_level(HudEventVocab.RUNG_ROUTINE)
	h._hud._eventlog.open()
	await h._settle()
	_bar.ingest_events(_history() + [{"tick": NOW + 1, "kind": "hunt_report", "faction": 0, "seq": SEQ_BASE + 900,
		"label": "The Wild Boar hunt", "detail": "engaged=2.000 fled=0.000 killed=2 species=Wild Boar"}])
	await h._settle()
	await h._settle()
	_check("a new turn's line is drawn into the open view, with a verb (%s)" % str(_texts(NOW + 1)),
		h._hud._eventlog.is_open() and _texts(NOW + 1) == ["Hunters killed 2 Wild Boar"])
	_bar.set_detail_level(level)
	_check("a herd short of hands is Trouble", HudEventVocab.RUNG_BY_KIND["herd_under_herded"] == HudEventVocab.RUNG_ALERT)


func _check(label: String, ok: bool) -> void:
	h._assert_hud("all events: " + label, ok)


func _view() -> EventLogView:
	return h._hud._eventlog.view


func _lines(tick: int = -1) -> Array:
	var out: Array = []
	for turn: Model.Turn in _view().model.turns:
		if tick < 0 or turn.tick == tick:
			out.append_array(turn.lines)
	return out


func _texts(tick: int) -> Array:
	return _lines(tick).map(func(line: Model.Line) -> String: return line.text)


func _line_with(part: String, tick: int = -1) -> Model.Line:
	for line: Model.Line in _lines(tick):
		if line.text.contains(part):
			return line
	return null


func _choose(line: Model.Line) -> void:
	_view().picked.emit(line.key)
	await h._settle()


func _pick_part(name: String) -> LookStyle.LookPick:
	var part := _view().content().find_child(name, true, false)
	if part is LookStyle.LookPick:
		return part
	return part.find_children("*", "HBoxContainer", true, false).filter(
		func(node: Node) -> bool: return node is LookStyle.LookPick)[0]


# ---- the fixtures ----------------------------------------------------------------

func _roster() -> Array:
	var out: Array = []
	var ids: Array = range(FIRST_BAND, FIRST_BAND + WARDS)
	for index in WARDS:
		var band := BandFx.band_fixture()
		band.merge({"name": WARD_NAMES[index], "id": WARD_NAMES[index], "entity": 700 + index,
			"band_id": FIRST_BAND + index, "current_x": 20 + index, "current_y": 30, "pos": [20 + index, 30],
			"tribe_id": 7, "tribe_name": "Sovrak tribe", "tribe_member_bands": ids, "city_id": 3,
			"city_name": "Sovrak", "city_ward_bands": ids, "settlement_stage_id": "village"}, true)
		out.append(band)
	return out


func _row(tick: int, kind: String, label: String, detail: String, band: int = 0) -> Dictionary:
	_seq += 1
	return {"tick": tick, "kind": kind, "faction": 0, "label": label, "detail": detail, "seq": _seq, "band": band}


func _sighted(in_sight: bool) -> Array:
	return [{"unit": SPEARS, "faction": 1, "unit_name": "Riverfolk Spears", "people_name": "Riverfolk", "x": 14,
		"y": 9, "size_low": 12, "size_high": 12, "first_seen_turn": NOW, "in_sight": in_sight}]


func _history() -> Array:
	var out: Array = []
	for tick in range(NOW - KEPT - 4, NOW + 1):
		for index in WARDS:
			var band := FIRST_BAND + index
			out.append(_row(tick, "migrated", "%d left Band %d" % [LEAVERS[index] + tick % 3, band],
				"band=%d count=%d direction=out" % [band, LEAVERS[index] + tick % 3], band))
		for index in BORN.size():
			var band := FIRST_BAND + index
			out.append(_row(tick, "born", "%d children were born in Band %d" % [BORN[index], band],
				"band=%d count=%d" % [band, BORN[index]], band))
			out.append(_row(tick, "died", "%d elders died of old age in Band %d" % [DIED[index], band],
				"band=%d count=%d bracket=elder cause=age" % [band, DIED[index]], band))
	# An alert death inside the same turn as the quiet ones.
	out.append(_row(NOW, "died", "3 workers died of cold in Band %d" % FIRST_BAND,
		"band=%d count=3 bracket=working cause=cold" % FIRST_BAND, FIRST_BAND))
	for field in 3:
		out.append(_row(NOW, "sow", "A field at (%d, 4) is slipping" % field,
			"status=slipping rung=forage:field x=%d y=4 progress=60 band=%d" % [field, FIRST_BAND], FIRST_BAND))
	out.append(_row(NOW, "forage", "Foragers cut to 3 at (44, 18)",
		"status=trimmed reason=too_few_workers kind=forage x=44 y=18 band=%d workers=3 lost=1" % FIRST_BAND,
		FIRST_BAND))
	out.append(_row(NOW, HudLeaderVocab.EVENT_OLD, "Edda, who speaks for Foxhollow, has grown old",
		"leader=12 post=band band=%d" % (FIRST_BAND + 3), FIRST_BAND + 3))
	out.append(_row(NOW, HudLeaderVocab.EVENT_OVERRUN, "Your headquarters was overrun",
		"side=defender unit=4 hex=6,7"))
	out.append(_row(NOW, "army_closing", LONG_LABEL, ""))
	for index in 3:
		out.append(_row(NOW, "leader_emerged", "The elders' council forms; Pell speaks for it",
			"kind=elder_council name=Pell", FIRST_BAND + index))
	for index in 2:
		out.append(_row(NOW, "leader_emerged", "Orrin is chief", "kind=chief name=Orrin", FIRST_BAND + index))
	out.append(_row(NOW, "predator_sighted", "Grey wolves sighted at (13, 3); 8 hexes north of Rushford",
		"x=13 y=3 species=Grey Wolf Pack"))
	out.append(_row(NOW, "dealing", "Faction 1 left the land at your demand",
		"status=left with=1 source=tile:3,3 by=1"))
	out.append(_row(NOW, "army_sighted", "Riverfolk: Riverfolk Spears sighted at (14, 9), 12 warriors",
		"unit=%d faction=1 x=14 y=9 size_low=12 size_high=12 near_unit=3 near_name=2nd Squad distance=3 direction=east"
			% SPEARS))
	return out


# ---- opening -----------------------------------------------------------------------

func _check_open() -> void:
	_check("an unread alert holds the leading line on the map", _bar.has_unread_alert())
	(_bar.find_child("EventExpander", true, false) as Button).pressed.emit()
	await h._settle()
	_check("`All events` opens it over the list and marks the alerts read",
		h._hud.is_listing_open() and _view().is_visible_in_tree() and not _bar.has_unread_alert())
	_check("the map's lines give way to it", not (_bar._root as Control).is_visible_in_tree())
	_check("turns are headings, newest first (%s)" % str(_view().model.turns.map(
		func(turn: Model.Turn) -> int: return turn.tick).slice(0, 4)), _view().model.turns[0].tick == NOW
			and _view().model.turns[1].tick == NOW - 1)
	_check("the newest line is picked", _view().model.selected == _lines()[0])
	_check("more turns than a page turn by pager (%d)" % _view().pages(), _view().pages() > 1
		and _view().content().find_child("PageNext", true, false) != null)
	var over: Array[String] = []
	var wrapped := 0
	for node: Node in _view().content().find_children("*", "Button", true, false):
		if node.has_meta(EventLogView.LINE_META):
			var words := node.find_child("Words", true, false) as Label
			if words.get_line_count() > 1:
				wrapped += 1
			if words.get_line_count() * words.get_line_height() > (node as Control).size.y:
				over.append(words.text.left(30))
	_check("a long headline wraps inside its own line, none spilling onto the next (%d wrapped, over %s)"
		% [wrapped, str(over)], wrapped > 0 and over.is_empty())
	_check("nothing says what is kept", not _words().contains("retained") and not _words().contains("keeps"))
	_check("no scroll container", _view().find_children("*", "ScrollContainer", true, false).is_empty())
	await h._save("all_events")


func _words() -> String:
	var parts := PackedStringArray()
	for node: Node in _view().content().find_children("*", "", true, false):
		if node is Label:
			parts.append((node as Label).text)
		elif node is Button:
			parts.append((node as Button).text)
	return " | ".join(parts)


# ---- the sums -----------------------------------------------------------------------

func _raw(tick: int, kind: String, ward: int = 0, bracket: String = "") -> int:
	var total := 0
	for event: Dictionary in _bar.events():
		var detail := String(event["detail"])
		if int(event["tick"]) == tick and String(event["kind"]) == kind \
				and (ward == 0 or detail.contains("band=%d " % ward)) \
				and (bracket == "" or detail.contains("bracket=" + bracket)):
			total += int(EventWords.detail_token(detail, "count"))
	return total


func _check_sums() -> void:
	var tick := NOW - 1
	var moved := "%d left %d wards" % [_raw(tick, "migrated"), WARDS]
	var natural := "%d born, %d died of old age" % [_raw(tick, "born"), _raw(tick, "died")]
	var texts := _texts(tick)
	_check("people of a kind are one line a turn, summed (%s)" % str(texts),
		texts.size() == 2 and texts.has(moved) and texts.has(natural))
	var now := _texts(NOW)
	_check("an alert death stays its own line, not inside the quiet sum (%s)" % str(now.filter(
		func(text: String) -> bool: return text.contains("died"))),
		_line_with("3 people died of cold in Rushford", NOW) != null
			and _line_with("%d born, %d died of old age" % [_raw(NOW, "born"), _raw(NOW, "died", 0, "elder")],
				NOW) != null)
	_check("…and it is red", _line_with("3 people died of cold", NOW).tone == LookStyle.Tone.DANGER)
	var councils := _line_with("3 elders' councils form", NOW)
	_check("like folds with like for every kind: `3 elders' councils form`, `2 chiefs chosen` (%s)" % str(now),
		councils != null and _line_with("2 chiefs chosen", NOW) != null)
	await _choose(councils)
	_check("…listing each at the right", _view().model.detail.rows.size() == 3)
	_check("a sighting names no coordinates (%s)" % str(now),
		_line_with("Grey wolves sighted, 8 hexes north of Rushford", NOW) != null
			and now.all(func(text: String) -> bool: return not text.contains("(13")))
	_bar.set_detail_level(HudEventVocab.RUNG_ROUTINE)
	h._hud._eventlog.open()
	await h._settle()
	_check("`Everything` folds the three slipping fields to one line (%s)" % str(_line_with("slipping", NOW) != null),
		_line_with("3 fields slipping", NOW) != null)
	await _choose(_line_with("3 fields slipping", NOW))
	_check("…opened at the right, each of them", _view().model.detail.rows.size() == 3)
	await h._save("all_events_fold")
	# Not the level found: an earlier chapter may have left `Everything` saved.
	_bar.set_detail_level(HudEventVocab.DEFAULT_DETAIL_LEVEL)
	h._hud._eventlog.open()
	await h._settle()
	await _choose(_line_with("left %d wards" % WARDS, tick))
	var detail := _view().model.detail
	_check("a people line has its bars over the turns held (%d bars)" % detail.charts[0].bars.size(),
		detail.charts.size() == 1 and detail.charts[0].bars.size() == KEPT and detail.charts[0].title == "Left, turn by turn")
	var wrong := detail.charts[0].bars.filter(
		func(bar: Model.Bar) -> bool: return bar.count != _raw(bar.turn, "migrated"))
	var chosen := detail.charts[0].bars.filter(func(bar: Model.Bar) -> bool: return bar.chosen)
	_check("every bar is that turn's raw rows, the picked turn marked (%d wrong)" % wrong.size(),
		wrong.is_empty() and chosen.size() == 1 and chosen[0].turn == tick)
	var shares: Array = detail.shares.map(func(share: Model.Share) -> String: return "%s %s" % [share.name, share.words])
	var raw: Array = range(WARDS).map(func(index: int) -> String:
		return "%s %d left" % [WARD_NAMES[index], _raw(tick, "migrated", FIRST_BAND + index)])
	shares.sort()
	raw.sort()
	_check("…and each ward's share (%s)" % str(shares), shares == raw)
	await h._save("all_events_left")


# ---- the filters --------------------------------------------------------------------

func _check_filters() -> void:
	var show := _pick_part("Show")
	var at := show.next_button.global_position
	show.prev_button.pressed.emit()
	await h._settle()
	show = _pick_part("Show")
	_check("`Show ‹ Trouble ›` keeps the alerts alone (%s)" % show.name_button.text,
		show.name_button.text == "Trouble" and _lines().all(
			func(line: Model.Line) -> bool: return line.tone == LookStyle.Tone.DANGER))
	_check("the arrow stands still as the word changes", show.next_button.global_position.is_equal_approx(at))
	show.next_button.pressed.emit()
	await h._settle()
	(_view().content().find_child("Channel_battles", true, false) as Button).pressed.emit()
	await h._settle()
	_check("`Battles` off takes the sighting out",
		_line_with("Spears", NOW) == null and not _bar.channel_enabled("battles"))
	# The preference is on disk and shared between runs: start from the default, whatever was left there.
	_bar.set_recent_count(EventDockPanel.DEFAULT_RECENT_COUNT)
	await h._settle()
	_pick_part("MapLines").next_button.pressed.emit()
	await h._settle()
	var cfg := ConfigFile.new()
	cfg.load(EventDockPanel.config_path())
	_check("level, channels and map lines are saved (%s, %s, %s)" % [cfg.get_value("events", "detail_level"),
		str(cfg.get_value("events", "channels")), cfg.get_value("events", "recent_count")],
		cfg.get_value("events", "detail_level") == HudEventVocab.RUNG_NOTABLE
			and cfg.get_value("events", "channels") == ["world", "system"]
			and cfg.get_value("events", "recent_count") == EventDockPanel.DEFAULT_RECENT_COUNT + 1
			and _pick_part("MapLines").name_button.text == str(EventDockPanel.DEFAULT_RECENT_COUNT + 1))
	(_view().content().find_child("Channel_battles", true, false) as Button).pressed.emit()
	await h._settle()
	_bar.set_recent_count(EventDockPanel.DEFAULT_RECENT_COUNT)
	var ward := _pick_part("Ward")
	ward.next_button.pressed.emit()
	await h._settle()
	ward = _pick_part("Ward")
	var others: Array = _lines().filter(func(line: Model.Line) -> bool:
		return line.events.any(func(event: Dictionary) -> bool: return Model.band_of(event) != FIRST_BAND))
	_check("`‹ All wards ›` steps to one ward's events (%s, %d others)" % [ward.name_button.text, others.size()],
		ward.name_button.text == WARD_NAMES[0] and others.is_empty() and not _lines().is_empty())
	h._hud.close_listing()
	(_bar.find_child("EventExpander", true, false) as Button).pressed.emit()
	await h._settle()
	_check("the ward filter is not saved", _pick_part("Ward").name_button.text == V.ALL_WARDS)


# ---- the links ----------------------------------------------------------------------

## Open it afresh, pick the line holding `part` and press the link named `link`.
func _press_link(part: String, link: String) -> bool:
	if not h._hud.is_listing_open():
		(_bar.find_child("EventExpander", true, false) as Button).pressed.emit()
		await h._settle()
	var line := _line_with(part, NOW)
	if line == null:
		return false
	await _choose(line)
	var button := _view().content().find_child(link, true, false) as Button
	if button == null or button.disabled:
		return false
	_sent.clear()
	button.pressed.emit()
	await h._settle()
	return true


func _check_links() -> void:
	var pressed := await _press_link("has grown old", "LeaderPlaceLink")
	_check("`Show` on an old leader goes to the place led (%s)" % str(_sent),
		pressed and _sent == [["leader", "band", FIRST_BAND + 3, 12]] and not h._hud.is_listing_open())
	pressed = await _press_link("overrun", "ArmyEventLink")
	_check("`Show` on an overrun names the unit and hex (%s)" % str(_sent),
		pressed and _sent == [["army", 4, Vector2i(6, 7)]])
	pressed = await _press_link("Foragers cut", "WorkTabLink")
	_check("`Work` names the band (%s)" % str(_sent), pressed and _sent == [["work", FIRST_BAND]])
	pressed = await _press_link("left the land", "PlaceLink")
	_check("`Go there` names the source (%s)" % str(_sent), pressed and _sent == [["place", "tile:3,3"]])
	pressed = await _press_link("Spears", "AttackLink")
	_check("`Attack` names the army and the near unit (%s)" % str(_sent),
		pressed and _sent == [["attack", SPEARS, 3, 0]])
	pressed = await _press_link("Foragers cut", "ShowOnMap")
	_check("`Show on the map` goes to the event's hex (%s)" % str(_sent), pressed and _sent == [["show", 44, 18]])
	pressed = await _press_link("Spears", "KeepGoingLink")
	_check("`Keep going` drops the two buttons and stays", pressed and h._hud.is_listing_open()
		and _view().content().find_child("AttackLink", true, false) == null and _sent.is_empty())
	h._hud.close_listing()
	_bar.words.attack_dismissed.clear()
	_bar.set_sighted_armies(_sighted(false))
	(_bar.find_child("EventExpander", true, false) as Button).pressed.emit()
	await h._settle()
	await _choose(_line_with("Spears", NOW))
	var note := _view().content().find_child("OutOfSightNote", true, false) as Label
	_check("an army out of sight says so, and offers no `Attack`", note != null
		and note.text == HudEventVocab.OUT_OF_SIGHT_NOTE and _view().model.detail.rows[0].dim
		and _view().content().find_child("AttackLink", true, false) == null)
	await h._save("all_events_out_of_sight")


# ---- twenty turns -------------------------------------------------------------------

func _check_kept() -> void:
	var ticks: Array = _view().model.turns.map(func(turn: Model.Turn) -> int: return turn.tick)
	_check("twenty turns are kept (%d, %d..%d)" % [ticks.size(), ticks.back(), ticks.front()],
		ticks.size() == KEPT and ticks.front() == NOW and ticks.back() == NOW - KEPT + 1)
	var pages := _view().pages()
	var seen: Dictionary = {}
	for page in pages:
		for node: Node in _view().content().find_children("*", "Button", true, false):
			if node.has_meta(EventLogView.LINE_META):
				seen[node.get_meta(EventLogView.LINE_META)] = true
		_view().turn(1)
		await h._settle()
	_check("every line is on one of the %d pages (%d of %d)" % [pages, seen.size(), _lines().size()],
		seen.size() == _lines().size())


# ---- the three sizes ------------------------------------------------------------------

func _draw_sizes() -> void:
	h._hud.close_listing()
	_bar.set_sighted_armies(_sighted(true))
	var canvas: Vector2i = h._canvas_size
	for size: Vector2i in SIZES:
		h._canvas_size = size
		await h._ensure_canvas()
		await h._settle()
		h._hud._eventlog.open()
		await h._settle()
		await _choose(_line_with("left %d wards" % WARDS, NOW))
		var room := _view().get_global_rect()
		var outside: Array[String] = []
		for node: Node in _view().content().find_children("*", "Button", true, false):
			if not room.grow(1.0).encloses((node as Control).get_global_rect()):
				outside.append(String(node.name))
		_check("at %dx%d every press stands inside the view (%s)" % [size.x, size.y, str(outside)],
			outside.is_empty())
		await h._save("all_events_%dx%d" % [size.x, size.y])
		h._hud.close_listing()
		await h._settle()
	h._canvas_size = canvas
	await h._ensure_canvas()
