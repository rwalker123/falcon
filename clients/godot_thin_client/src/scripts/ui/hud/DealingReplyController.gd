class_name DealingReplyController
extends RefCounted

## **THE ANSWERS TO WHAT WE ASKED** (#844, `.claude/rules/client/warn-off.md` -> "Asks and answers"): the controller half of
## `DealingRepliesPanel`. It reads `HudLayer.ingest_command_events`, keeps the `dealing` and `treaty` lines that tell the
## people that ASKED how it went (`HudReplyVocab.parse`), and asks the player about them as ONE stage question, `replies`,
## listing every reply of the turn in arrival order.
##
## **TIMING.** A reply can land while the turn is played (the line's tick is the turn) or with the turn's resolution (the
## tick is the turn before). Both are taken, older ones are not (a fresh client is handed the whole log), and a line is taken
## once for the life of the world, on its `seq`. A reply that arrives while the panel is held, waiting or showing joins it;
## after the player closed it, a new one asks again with the turn's rows. **The turn changing drops the panel**, and until
## then a closed one leaves a way-back row in the orb. The ask cards take the stage first: the panel asks one frame after
## the replies are read, by which time the same frame's `dealings` have been asked.
##
## The buttons are the Shared sites screen's own: `Send soldiers…` is `WarnOffController.send_soldiers`, greyed with its
## reason; `Answer →` brings that people's ask card forward and is not offered once the ask is gone.

## The orb's way-back rows changed: `[{kind, label, detail, panel_subject, reopen}]`.
signal rows_changed(rows: Array)
## A place's name was pressed: show it on the Shared sites screen.
signal place_requested(people: int, source: Dictionary)
## A place link whose place is no longer listed on Shared sites (a crew that left): the hex it stands on, to show on the map.
signal hex_requested(x: int, y: int)
## `Answer →` was pressed: bring that people's ask forward.
signal answer_requested(people: int, source: Dictionary)

const FIRST_SUBJECT := 1

var _host: Node = null
var _band_labor: HudBandLaborState = null
var _stage: StageController = null
var _warn: WarnOffController = null
var _panel: DealingRepliesPanel = null
var _turn := 0
var _rows: Array = []
var _seen: Dictionary = {}
var _flush_pending := false
var _last_rows: Array = []
## `(people: int, source: Dictionary) -> int`: the dealing id of that people's ask still standing, 0 when there is none.
var _ask_finder: Callable = Callable()


func setup(host: Node, band_labor: HudBandLaborState, stage: StageController, warn: WarnOffController) -> void:
	_host = host
	_band_labor = band_labor
	_stage = stage
	_warn = warn
	_stage.changed.connect(_emit_rows)


func set_ask_finder(finder: Callable) -> void:
	_ask_finder = finder


func set_turn(turn: int) -> void:
	if turn == _turn:
		return
	_turn = turn
	_drop()


## The snapshot's command events: the replies of this turn not yet taken.
func ingest_events(events_variant: Variant) -> void:
	if not (events_variant is Array):
		return
	var added := false
	for entry_variant in (events_variant as Array):
		if not (entry_variant is Dictionary):
			continue
		var row := HudReplyVocab.parse(entry_variant, HudConst.PLAYER_FACTION_ID)
		if row.is_empty():
			continue
		var seq := int(row["seq"])
		if _seen.has(seq) or not HudReplyVocab.is_current(int(row["tick"]), _turn):
			continue
		_seen[seq] = true
		_rows.append(row)
		added = true
	if added and not _flush_pending:
		_flush_pending = true
		Callable(self, "_flush").call_deferred()


## Ask now rather than a frame on (the harness, and a caller that has already read the asks).
func flush_now() -> void:
	_flush()


func _flush() -> void:
	_flush_pending = false
	if not _rows.is_empty():
		_present()


func _ensure_panel() -> DealingRepliesPanel:
	if _panel != null and is_instance_valid(_panel):
		return _panel
	_panel = DealingRepliesPanel.new()
	_panel.centre_vertically = true
	_host.add_child(_panel)
	_panel.closed.connect(close)
	_panel.place_pressed.connect(_on_place_pressed)
	_panel.action_pressed.connect(_on_action_pressed)
	return _panel


func _present() -> void:
	var panel := _ensure_panel()
	var surface := HudStageVocab.ID_REPLIES
	_stage.ask(surface, panel, HudStageVocab.TITLE_REPLIES, _render, _finish_close, true, func() -> void: pass)
	if _stage.is_open(surface):
		_render()
	_emit_rows()


## The rows the panel draws, as they stand now (the Answer link follows whether the ask is still there).
func model() -> Dictionary:
	var ctx := WarnOffPlaces.context(_band_labor, HudConst.PLAYER_FACTION_ID)
	var out: Array = []
	for row in _rows:
		out.append(_view_of(row, ctx))
	return {"rows": out}


func _view_of(row: Dictionary, ctx: Dictionary) -> Dictionary:
	var people := int(row["people"])
	var source: Dictionary = row["source"]
	var asked := String(row["asked"])
	var view := {"people": people, "who": FactionMark.faction_name(people), "word": row["word"], "tone": row["tone"],
		"mark": row["mark"], "action": "", "place": {}, "place_state": "",
		"asked_text": String(HudReplyVocab.ASKED_WORDS.get(asked, ""))}
	if not source.is_empty() and (asked == HudReplyVocab.ASKED_DEMAND or asked == HudReplyVocab.ASKED_STAY):
		var place := WarnOffPlaces.place_label(source, ctx)
		view["place"] = place
		# The link opens Shared sites while the place is listed there, else the map at its hex; a place with no known hex has none.
		view["linked"] = _is_listed(people, source) or _warn.place_of(source).x >= 0
		view["asked_text"] = String(place.get("name", ""))
		if String(row["tone"]) == HudReplyVocab.TONE_DANGER:
			view["place_state"] = WarnOffPlaces.STATE_REFUSED
	match String(row["action"]):
		HudReplyVocab.ACTION_SOLDIERS:
			var blocked := _warn.send_block(source, people)
			view["action"] = HudReplyVocab.ACTION_SOLDIERS
			view["action_text"] = HudReplyVocab.SOLDIERS_LABEL
			view["action_mark"] = HudWarnVocab.MARK_SOLDIERS
			view["action_tip"] = blocked if blocked != "" else HudWarnVocab.TIP_SEND_SOLDIERS
			view["action_disabled"] = blocked != ""
		HudReplyVocab.ACTION_ANSWER:
			if _ask_finder.is_valid() and int(_ask_finder.call(people, source)) > 0:
				view["action"] = HudReplyVocab.ACTION_ANSWER
				view["action_text"] = HudReplyVocab.ANSWER_LABEL
				view["action_mark"] = HudWarnVocab.MARK_TELL
				view["action_tip"] = HudReplyVocab.ANSWER_TIP
	return view


func _render() -> void:
	if _panel != null and is_instance_valid(_panel):
		_panel.render(model())


## The asks changed: an `Answer →` link follows its ask.
func refresh() -> void:
	if not _rows.is_empty() and _stage.is_open(HudStageVocab.ID_REPLIES):
		_render()


## Whether Shared sites lists `source` for `people` as it stands now.
func _is_listed(people: int, source: Dictionary) -> bool:
	var hostile := _band_labor.warn_off().is_hostile(people)
	var places := WarnOffPlaces.reachable(WarnOffPlaces.places_for(people,
		WarnOffPlaces.context(_band_labor, HudConst.PLAYER_FACTION_ID)), hostile)
	return WarnOffPlaces.index_of_source(places, source) >= 0


func _on_place_pressed(index: int) -> void:
	if index >= _rows.size():
		return
	var people := int(_rows[index]["people"])
	var source: Dictionary = _rows[index]["source"]
	if _is_listed(people, source):
		place_requested.emit(people, source)
		return
	var at := _warn.place_of(source)
	if at.x >= 0:
		hex_requested.emit(at.x, at.y)


func _on_action_pressed(index: int, action: String) -> void:
	if index >= _rows.size():
		return
	var row: Dictionary = _rows[index]
	if action == HudReplyVocab.ACTION_SOLDIERS:
		_warn.send_soldiers(row["source"], int(row["people"]))
	elif action == HudReplyVocab.ACTION_ANSWER:
		answer_requested.emit(int(row["people"]), row["source"])


## The player's ✕: the panel goes, the turn's rows stay for the orb's way back.
func close() -> void:
	if _stage.is_open(HudStageVocab.ID_REPLIES):
		_stage.close(HudStageVocab.ID_REPLIES)
		return
	_finish_close()


func _finish_close() -> void:
	_stage.withdraw(HudStageVocab.ID_REPLIES)
	if _panel != null and is_instance_valid(_panel):
		_panel.dismiss()
	_emit_rows()


## **THE WAY BACK**: the orb's row brings the turn's answers to the stage.
func reopen() -> bool:
	if _rows.is_empty():
		return false
	_present()
	_stage.bring_forward(HudStageVocab.ID_REPLIES)
	return true


func has_rows() -> bool:
	return not _rows.is_empty()


func row_count() -> int:
	return _rows.size()


func panel() -> DealingRepliesPanel:
	return _panel if _panel != null and is_instance_valid(_panel) else null


func _drop() -> void:
	_stage.withdraw(HudStageVocab.ID_REPLIES)
	if _panel != null and is_instance_valid(_panel):
		_panel.dismiss()
	_rows.clear()
	_emit_rows()


func _emit_rows() -> void:
	var rows: Array = []
	var surface := HudStageVocab.ID_REPLIES
	if not _rows.is_empty() and not _stage.is_open(surface) and not _stage.is_waiting(surface):
		rows.append({
			"kind": HudAttentionVocab.answered_camp_kind(HudStageVocab.ID_REPLIES),
			"label": HudStageVocab.TITLE_REPLIES,
			"detail": HudReplyVocab.row_detail(_rows.size()),
			HudAttentionVocab.ATTENTION_PANEL_SUBJECT: FIRST_SUBJECT,
			CampAftermathController.ROW_REOPEN_KEY: true,
		})
	if rows == _last_rows:
		return
	_last_rows = rows
	rows_changed.emit(rows)


func reset_world_state() -> void:
	_drop()
	_seen.clear()
