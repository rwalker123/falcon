extends CanvasLayer
class_name EventDockPanel

## THE EVENT DOCK (issue #272) — this turn's events, at the top of the screen.
##
## A CanvasLayer standing in `ScreenLayout`'s events rect. It reserves nothing: the map and the HUD lay
## out under it, and the glass pane behind it is `ScreenLayoutController`'s.
##
## It keeps every event the client holds and draws the latest few over the map: the `recent_count` most
## recent that pass the detail floor, NEWEST FIRST (one row on a small screen), then an "All events" link.
## One exception to the order: an unread Alert pins to the leading slot and holds it until All events is
## opened. You get chronology and you never lose the raid. The whole log is All events (`EventLogView`).
##
## **ONLY ROWS AND LINKS TAKE THE MOUSE** while collapsed; every container is `MOUSE_FILTER_IGNORE`, so
## the rest of the strip lets the map have it.
##
## **THE HEIGHT NEVER DEPENDS ON CONTENT**: the collapsed block holds `recent_count` rows whether or
## not it has that many events, so only a preference or a screen change moves it.
##
## The importance model — which kind is an Alert and which channel it rides — lives in
## `hud/hud_event_vocab.gd`, not here.

# ---- geometry (canvas-space px) --------------------------------------------
## Over the map, the HUD and the list panel (103).
const LAYER_INDEX := 104
## One row: as tall as anything pressable.
const ROW_HEIGHT := float(LookStyle.HIT_HEIGHT)
const PAD_TOP := 8.0
## Where the words stop inside the events rect, clear of the pane's faded side; they start at the panel
## text's left edge (`ScreenLayout.text_inset`).
const TEXT_RIGHT := 20.0
const ROW_ITEM_SEPARATION := 10
const LINK_SEPARATION := 16
# ---- typography ------------------------------------------------------------
const ROW_FONT_SIZE := LookStyle.SIDE_SIZE
const TURN_FONT_SIZE := LookStyle.NOTE_SIZE
const DETAIL_FONT_SIZE := LookStyle.NOTE_SIZE
## The share of a row's words the detail phrase may claim before the message is cut.
const DETAIL_SHARE := 0.35
## Narrower than this a detail phrase says nothing, so it is left to the row's tooltip.
const DETAIL_MIN_SHOWN := 40.0

# ---- the bar's row budget --------------------------------------------------
## How many rows the bar may show. Two rows is ~50px of reserved edge; three is defensible; four
## starts to read as a panel rather than as chrome.
const RECENT_COUNT_MIN := 1
const RECENT_COUNT_MAX := 4
const DEFAULT_RECENT_COUNT := 2
## A small screen shows one row, whatever the preference.
const SMALL_ROW_COUNT := 1

# ---- retention -------------------------------------------------------------
## How many TURNS the client keeps until a snapshot says otherwise. **The sim is the authority** —
## `command_events_retention_turns` overrides this — but a client that has not heard yet must still
## bound its own accumulation, and this matches the sim's shipped default.
const DEFAULT_RETENTION_TURNS := 20

# ---- persistence -----------------------------------------------------------
## A new section in the file the voice register, the Telling's collapsed state and `[hud_panels]`
## already use. There are two prefs files already and the panel rules say not to add a third.
const CONFIG_SECTION := "events"
const CONFIG_KEY_RECENT_COUNT := "recent_count"
const CONFIG_KEY_DETAIL_LEVEL := "detail_level"
const CONFIG_KEY_CHANNELS := "channels"
const CONFIG_KEY_SUPPRESSED := "suppressed"
## The retired command feed's own hidden/shown key, in the section `Hud` still owns. Read ONCE, so a
## player who had opened the feed lands on the bar that replaces it open too; then erased, so the
## migration can never re-fire over a later choice made here.
const LEGACY_PANELS_SECTION := "hud_panels"
const LEGACY_KEY_COMMAND_FEED_SUPPRESSED := "command_feed_suppressed"
## The bar ships VISIBLE — unlike the feed it replaces, which shipped hidden because it was six
## read-only receipts in a dock column that had the verbs in it. A notification the player has to go
## and find is the thing this whole arc exists to remove.
const DEFAULT_SUPPRESSED := false
## Preview harnesses point this at a scratch file so a render can neither READ nor WRITE the
## player's real prefs. Unset, it falls through to `NarrativeForkPanel.config_path()` — so a harness
## that has already isolated THAT file (every one of them has) gets this section isolated with it.
static var config_path_override: String = ""

## "No height has been published yet", so the first layout always emits.
const HEIGHT_UNPUBLISHED := -1.0


# ---- signals ---------------------------------------------------------------
## How far down the events now stand from the top of the room, and whether they stand on the glass pane.
## `ScreenLayoutController` takes it.
signal height_changed(height: float, glass: bool)
## The `All events` link.
signal all_events_requested
## What is held, or how it is filtered, changed.
signal changed

## **THE DOCK'S FIRST PER-ROW SIGNAL: take me to this band's Work tab.** Emitted by the `Work tab`
## link a row wears when the sim cut, dropped or narrowed one of that band's labor rows — see
## `EventWords.work_tab_link_band` for which rows those are.
##
## **IT CARRIES A `band_id`, NOT AN `entity`, and that is the wire's constraint rather than a
## preference.** The dock's only input is the sim's `band=` detail token, which is the durable
## `BandId`; the client-local entity handle every overlay reader keys on is a ROSTER fact, and the
## roster lives in `HudLayer`. So the join happens exactly once, where it is possible, at
## `HudLayer.show_band_work_tab` — the dock never learns an entity and the panel never learns a
## `band_id`. `Main` relays, as it does for every other dock signal: the coordinator mediates and the
## strip never reaches the HUD itself.
signal band_work_tab_requested(band_id: int)
## An army-sighted row's `Attack` button: the sighted army's unit id, and the player's own unit (or, failing
## that, band) nearest it, so the picker can preselect one. Zero is "none".
signal army_attack_requested(enemy_unit: int, near_unit: int, near_band: int)
## A dead leader's or an overrun headquarters' `Show`: the unit it names and the hex (`(-1, -1)` with none).
signal army_event_link_requested(unit_id: int, hex: Vector2i)
## `Show` on a leader's old-age line: the `post=` token, the post's id (0 in the pool) and, for a living leader,
## their id (a dead one is never named to open).
signal leader_place_link_requested(post: String, place_id: int, leader_id: int)
## A source-related warn-off row's `Go there` link (#844): the line's `source=` token (`tile:x,y` or `herd:<id>`). `Main`
## relays it to the HUD, which owns the herd roster and the map jump. A hostility line names no place and has no link.
signal source_place_requested(token: String)
## A discovery's `Knowledge` link.
signal knowledge_requested

# ---- state -----------------------------------------------------------------
var _suppressed: bool = DEFAULT_SUPPRESSED
var _recent_count: int = DEFAULT_RECENT_COUNT
var _detail_level: String = HudEventVocab.DEFAULT_DETAIL_LEVEL
var _channels: Dictionary = {}
## The events rect `ScreenLayout` gave (`set_layout`), and whether the screen is a small one. Empty
## until a layout arrives, when the block works it out from its own viewport.
var _layout_rect := Rect2()
var _under_card := false
## Stepped aside for the map view, the open log with it.
var _aside := false
var _small := false
## How far in from the rect's left edge the words start.
var _lead := ScreenLayout.text_inset(false)
var _published_height := HEIGHT_UNPUBLISHED
## An unread Alert pins to the leading slot. Opening All events is what marks alerts read — the pin
## exists to survive until the player has actually had a chance to look.
var _alert_seen: bool = true
## The `order` of the row currently wearing the pin, or -1. An `order` rather than the record itself:
## two events can carry equal field values (that is the bug `seq` de-duplication fixes), so identity
## has to be an id, never a `==` on the dictionary.
var _pinned_order: int = -1

## Normalized event records in ARRIVAL order. Each is
## `{tick, kind, faction, label, detail, seq, rung, channel, order}`.
var _events: Array[Dictionary] = []
## The wording and the rungs; it holds the roster's band names and the armies in sight.
var words := EventWords.new()
## `seq` → true. **THE DE-DUPLICATION KEY IS `seq`, NOT A SYNTHESIZED SIGNATURE.** Every consumer
## used to key on `"%d|%s|%s|%s" % [tick, kind, label, detail]`, which collapses two IDENTICAL
## events in one turn into one — two wolf packs raiding the same band on the same turn were reported
## as a single raid. `seq` is monotonic per event, so it cannot.
##
## **`seq` IS ONE-BASED AND `0` IS A SENTINEL** meaning "this row never went through
## `CommandEventLog::push`" (it is also the FlatBuffers default for an absent field). Treating 0 as a
## real key would collide every such row onto one, so `_ingest_row_is_new` routes them to the
## signature fallback instead.
var _seen_seq: Dictionary = {}
## The fallback for a row carrying no usable `seq` — the old signature, kept ONLY so a mixed frame
## cannot crash or duplicate every row every turn. A row with a real `seq` never touches this.
var _seen_signature: Dictionary = {}
var _ingest_order: int = 0
var _retention_turns: int = DEFAULT_RETENTION_TURNS
## The newest turn the client has seen — what a client-side note is stamped with, and what the
## retention window is measured back from.
var _current_turn: int = -1
# ---- nodes -----------------------------------------------------------------
var _root: Control
var _panel: PanelContainer
var _column: VBoxContainer
var _rows: VBoxContainer
var _inset: MarginContainer
var _more_button: Button
var _more_count: Label

func _ready() -> void:
	layer = LAYER_INDEX
	_load_prefs()
	_build()
	_apply_layout()
	_render()
	var vp := get_viewport()
	if vp != null:
		vp.size_changed.connect(_on_viewport_resized)

func _on_viewport_resized() -> void:
	_apply_layout()
	_render()

# ---- ingest ----------------------------------------------------------------

## Merge one batch of snapshot `command_events` dicts (`{tick, kind, faction, label, detail, seq}`).
##
## **THIS IS PER-FRAME HISTORY, NEVER RECONSTRUCTIBLE** — a delta carries only the rows appended
## since the baseline, a full snapshot carries the whole retained ring — so the dock ACCUMULATES and
## de-duplicates rather than replacing. Re-ingesting a full snapshot's ring is therefore harmless,
## and is the backfill for a player who connected mid-session.
##
## NARRATIVE KINDS ARE SKIPPED — they belong to `TellingPanel` (a receipt and a telling want opposite
## retention and density). That test lives THERE, in `handles_kind()`, so a kind can never be claimed
## by both surfaces or dropped by both.
##
## IGNORED KINDS ARE DROPPED HERE TOO, and the position in the loop is the contract — see
## `HudEventVocab.IGNORED_KINDS`.
## The sighted set, a whole-section replace: rows whose army left it lose their buttons.
func set_sighted_armies(list: Variant) -> void:
	if not (list is Array):
		return
	var held: Dictionary = {}
	for army_variant in (list as Array):
		var army: Dictionary = army_variant
		held[int(army.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))] = army
	if held == words.sighted_units:
		return
	words.sighted_units = held
	_render()

func ingest_events(events_variant: Variant) -> void:
	if not (events_variant is Array):
		return
	var events_array: Array = events_variant
	var appended := false
	for entry_variant in events_array:
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		var kind: String = String(entry.get("kind", "")).strip_edges()
		if TellingPanel.handles_kind(kind):
			continue
		# BEFORE the de-duplication below, deliberately: an ignored kind must occupy neither a `seq`
		# slot nor a signature. Filtering after would leave the dock suppressing the first re-ingest
		# of every row it had already dropped, the moment a kind stopped being ignored.
		if HudEventVocab.IGNORED_KINDS.has(kind):
			continue
		var tick: int = int(entry.get("tick", -1))
		var label: String = String(entry.get("label", "")).strip_edges()
		var detail: String = String(entry.get("detail", "")).strip_edges()
		# ONE-BASED: 0 means "unsequenced" (see `_seen_seq`), so it takes the signature path.
		var seq: int = int(entry.get("seq", 0))
		if seq > 0:
			if _seen_seq.has(seq):
				continue
			_seen_seq[seq] = true
		else:
			# No `seq` on this row: fall back to the old signature, so a mixed frame degrades to the
			# previous (lossy) behaviour rather than duplicating every row every frame.
			var signature := "%d|%s|%s|%s" % [tick, kind, label, detail]
			if _seen_signature.has(signature):
				continue
			_seen_signature[signature] = true
		if tick > _current_turn:
			_current_turn = tick
		_append(tick, kind, int(entry.get("faction", -1)), label, detail, seq, "",
			int(entry.get("band", HudConst.NO_BAND_ID)))
		appended = true
	if appended:
		_prune()
		_render()

## Push a CLIENT-SIDE system note — socket state, a rejected command, a rollback. It rides the
## System channel under `HudEventVocab.KIND_SYSTEM`, because a dropped command socket is exactly the
## kind of thing a player must be told, and the Inspector's debug console is not where they see it.
##
## `alert` is the CALLER's severity: a lost socket is an Alert, "connected" is a receipt. Passed
## rather than derived, because the client knows which of its own lines is bad news and a string
## match on its own log text would only pretend to.
##
## `kind` defaults to `KIND_SYSTEM`, so every caller that says nothing keeps saying "this is a fault
## or a state change". The one path that opts out is the command ACKNOWLEDGEMENT, which passes
## `KIND_COMMAND_ECHO` and is dropped here — **the second of the dock's two inlets, and a filter that
## covered only `ingest_events` would be a trap**, since every client-side line arrives through this
## one instead.
func note_system(label: String, detail: String = "", alert: bool = false,
		kind: String = HudEventVocab.KIND_SYSTEM) -> void:
	if HudEventVocab.IGNORED_KINDS.has(kind):
		return
	var rung: String = HudEventVocab.RUNG_ALERT if alert else HudEventVocab.RUNG_ROUTINE
	_append(_current_turn, kind, -1, label, detail, -1, rung)
	_prune()
	_render()

## The sim's authority on how far back the client should keep events. Ignored when absent or
## non-positive — the client's own default still has to bound the accumulation.
func set_retention_turns(turns: int) -> void:
	if turns <= 0 or turns == _retention_turns:
		return
	_retention_turns = turns
	_prune()
	_render()

## The turn a client-side note is stamped with, pushed each snapshot so a system event groups with
## the sim events of the turn it happened on.
func set_current_turn(turn: int) -> void:
	if turn > _current_turn:
		_current_turn = turn
		# Rows already drawn are now an earlier turn's, and say so.
		_render()

## `band_id` → the client's own name for that band, pushed from the HUD's roster each snapshot.
## The sim writes a positional `Band <BandId>` into a demographic event's label because the snapshot
## carries no band NAME; this is what lets the dock say what every other HUD surface says instead.
func set_band_labels(labels: Dictionary) -> void:
	if labels == words.band_labels:
		return
	words.band_labels = labels.duplicate()
	_render()

## Drop the accumulated log AND the `seq` de-duplication set.
##
## **CALLED ON EVERY FULL SNAPSHOT, BEFORE THAT SNAPSHOT'S EVENTS ARE INGESTED, and that is a
## CORRECTNESS requirement rather than hygiene.** `CommandEventLog` is checkpoint state, so a
## rollback restores it *including* its `next_seq` counter — the replayed events therefore REUSE
## sequence numbers the client has already seen. A rollback publishes a full frame, so without this
## the dock would silently suppress every replayed row as a duplicate `seq` and go on showing a
## plausible but stale log, with nothing anywhere reporting a fault.
##
## A full snapshot carries the whole retained ring, so nothing is lost by clearing first; the client's
## own System-channel notes are the one thing that is, and a full frame is rare (first frame, resync,
## `new_game`, rollback) enough for that to be the right trade against a silently wrong log.
##
## For the same reason the retention trim keys on `tick`, never on `seq` arithmetic: `seq` is not
## monotonic across a rollback.
func reset() -> void:
	_events.clear()
	words.sighted_units.clear()
	words.attack_dismissed.clear()
	_seen_seq.clear()
	_seen_signature.clear()
	_ingest_order = 0
	_current_turn = -1
	_alert_seen = true
	_pinned_order = -1
	_render()

func _append(tick: int, kind: String, faction: int, label: String, detail: String,
		seq: int, rung_override: String, band: int = HudConst.NO_BAND_ID) -> void:
	var rung := rung_override if rung_override != "" else EventWords.rung_of(kind, detail)
	_events.append({
		"tick": tick,
		"kind": kind,
		"faction": faction,
		"label": label if label != "" else kind.capitalize(),
		"detail": detail,
		"seq": seq,
		"band": band,
		"rung": rung,
		"channel": String(HudEventVocab.CHANNEL_BY_KIND.get(kind, HudEventVocab.DEFAULT_CHANNEL)),
		"order": _ingest_order,
	})
	_ingest_order += 1
	# A NEW alert re-arms the pin: "unread" is a property of the alert, not of the dock.
	if rung == HudEventVocab.RUNG_ALERT:
		_alert_seen = false

## Drop whole turns off the back. **THE BOUND IS TURNS, NOT ENTRIES** — add a birth, a death and a
## coming-of-age per band per turn and a fixed entry ring evicts a wolf raid inside two turns, i.e.
## the cap would quietly eat exactly the events it exists to preserve. A turn is also the unit the
## player thinks in and the unit the log groups by.
func _prune() -> void:
	if _current_turn < 0:
		return
	var oldest := _current_turn - _retention_turns + 1
	var kept: Array[Dictionary] = []
	for event in _events:
		if int(event["tick"]) >= oldest:
			kept.append(event)
	_events = kept

# ---- the filtered pool -----------------------------------------------------

## Every retained event that passes the detail floor and whose channel is enabled, NEWEST FIRST.
##
## The sort is `(tick, seq, order)` descending. `seq` is the sim's own monotonic ordering within a
## turn; a client-side note has none, so it sorts to the TOP of its turn — it just happened, and the
## turn's sim events are already history by the time the client speaks.
func visible_events() -> Array[Dictionary]:
	var pool := _filtered()
	pool.sort_custom(_newest_first)
	return pool

## The same events, in the order held.
func _filtered() -> Array[Dictionary]:
	var floor_rungs: Array = HudEventVocab.DETAIL_FLOOR.get(
		_detail_level, HudEventVocab.DETAIL_FLOOR[HudEventVocab.DEFAULT_DETAIL_LEVEL])
	var pool: Array[Dictionary] = []
	for event in _events:
		if not floor_rungs.has(String(event["rung"])):
			continue
		if not bool(_channels.get(String(event["channel"]), true)):
			continue
		pool.append(event)
	return pool

func _newest_first(a: Dictionary, b: Dictionary) -> bool:
	var a_tick := int(a["tick"])
	var b_tick := int(b["tick"])
	if a_tick != b_tick:
		return a_tick > b_tick
	var a_seq := int(a["seq"])
	var b_seq := int(b["seq"])
	if a_seq != b_seq:
		# A client note (seq -1) is the newest thing in its turn, not the oldest.
		if a_seq < 0:
			return true
		if b_seq < 0:
			return false
		return a_seq > b_seq
	return int(a["order"]) > int(b["order"])

## The rows the BAR shows, out of `shown`: newest first, with the pinned-alert exception. An unread Alert
## that would otherwise fall outside the window claims the LEADING slot instead of vanishing — so the bar
## stays chronological AND a raid can never be pushed off by two forage receipts in the same turn.
##
## Only the newest turns are worded: as many as fill the window, and the newest alert's while it is unread.
## Sets `_pinned_order` as a side effect, which is what `_render_bar` tints the held row from.
func _bar_rows(shown: Array[Dictionary]) -> Array[Dictionary]:
	_pinned_order = -1
	var by_tick: Dictionary = {}
	var alert_tick := -1
	for event in shown:
		var tick := int(event["tick"])
		if not by_tick.has(tick):
			by_tick[tick] = []
		(by_tick[tick] as Array).append(event)
		if String(event["rung"]) == HudEventVocab.RUNG_ALERT:
			alert_tick = maxi(alert_tick, tick)
	var ticks: Array = by_tick.keys()
	ticks.sort()
	ticks.reverse()
	var rows: Array[Dictionary] = []
	for tick: int in ticks:
		if rows.size() >= _shown_count():
			break
		rows.append_array(_turn_lines(by_tick[tick]))
	rows = rows.slice(0, _shown_count())
	if _alert_seen or alert_tick < 0:
		return rows
	var top_alert: Dictionary = {}
	for event in _turn_lines(by_tick[alert_tick]):
		if String(event["rung"]) == HudEventVocab.RUNG_ALERT:
			top_alert = event
			break
	var alert_order := int(top_alert["order"])
	for row in rows:
		if int(row["order"]) == alert_order:
			return rows       # already in the window; it needs no pin
	var pinned_rows: Array[Dictionary] = [top_alert]
	for i in range(maxi(0, _shown_count() - 1)):
		if i >= rows.size():
			break
		pinned_rows.append(rows[i])
	_pinned_order = alert_order
	return pinned_rows

## One turn's events, newest first, alike ones folded.
func _turn_lines(events: Array) -> Array[Dictionary]:
	var pool: Array[Dictionary] = []
	pool.assign(events)
	pool.sort_custom(_newest_first)
	return _folded(pool)

## `pool` with one line for events that say the same thing: a second is counted and listed, not drawn.
func _folded(pool: Array[Dictionary]) -> Array[Dictionary]:
	var said := {}
	var out: Array[Dictionary] = []
	for event in pool:
		var line := _fold_key(event)
		if not said.has(line):
			said[line] = true
			out.append(event)
	return out

## Alike means the same headline, turn, rung (so an alert never hides under a lesser event) and target,
## and for a failed order the same reason. Which band is short of a good is not a different target.
func _fold_key(event: Dictionary) -> String:
	var detail := String(event["detail"])
	var label := words.row_label(event)
	# Two that differ only in the hex the sim named read alike and are still two.
	return "|".join([str(int(event["tick"])), label, EventWords.coordinates_of(String(event["label"])),
		String(event["rung"]),
		"" if HudEventVocab.ONE_LINE_KINDS.has(String(event.get("kind", ""))) \
			else EventWords.detail_token(detail, HudEventVocab.DETAIL_BAND_KEY),
		EventWords.detail_token(detail, HudWarnVocab.DETAIL_SOURCE_KEY),
		detail if label.ends_with(HudEventVocab.FAILED_SUFFIX) else ""])

# ---- public controls -------------------------------------------------------

## Every event held, in arrival order.
func events() -> Array[Dictionary]:
	return _events

func current_turn() -> int:
	return _current_turn

func retention_turns() -> int:
	return _retention_turns

## Where the events stand (`ScreenLayout.EVENTS`, its height ignored) and whether the screen is small.
func set_layout(rect: Rect2, small: bool, under_card: bool = false, beside: float = -1.0) -> void:
	var lead := ScreenLayout.text_inset(small) if beside < 0.0 else beside
	if under_card != _under_card:
		_under_card = under_card
		_apply_root_visible()
	if rect.position == _layout_rect.position and is_equal_approx(rect.size.x, _layout_rect.size.x) \
			and small == _small and is_equal_approx(lead, _lead):
		return
	_layout_rect = rect
	_small = small
	_lead = lead
	if _inset != null:
		_inset.add_theme_constant_override("margin_left", int(_lead))
	_apply_layout()
	_render()

## The rows give way to a card or a big view that stands over them.
func _apply_root_visible() -> void:
	if _root != null:
		_root.visible = not _suppressed and not _aside and not _under_card

## The depth the block takes from the top of the room: 0 while hidden.
func drawn_height() -> float:
	return 0.0 if _suppressed else _block_height()

func set_aside(aside: bool) -> void:
	if aside == _aside:
		return
	_aside = aside
	_apply_root_visible()

## Hide/show the events — the `R` hotkey.
func set_suppressed(suppressed: bool) -> void:
	if suppressed == _suppressed:
		return
	_suppressed = suppressed
	if _root != null:
		_apply_root_visible()
	_apply_layout()
	_save_prefs()

func toggle_suppressed() -> void:
	set_suppressed(not _suppressed)

func is_suppressed() -> bool:
	return _suppressed

## All events was opened: the alerts have had their chance to be looked at.
func mark_read() -> void:
	_alert_seen = true
	_render()

## Whether an alert is still holding the leading line.
func has_unread_alert() -> bool:
	return not _alert_seen

func recent_count() -> int:
	return _recent_count

func set_recent_count(count: int) -> void:
	var clamped: int = clampi(count, RECENT_COUNT_MIN, RECENT_COUNT_MAX)
	if clamped == _recent_count:
		return
	_recent_count = clamped
	_apply_layout()
	_render()
	_save_prefs()

func detail_level() -> String:
	return _detail_level

func set_detail_level(level: String) -> void:
	if not HudEventVocab.DETAIL_FLOOR.has(level) or level == _detail_level:
		return
	_detail_level = level
	_render()
	_save_prefs()

func channel_enabled(channel: String) -> bool:
	return bool(_channels.get(channel, true))

func set_channel_enabled(channel: String, enabled: bool) -> void:
	if channel_enabled(channel) == enabled:
		return
	_channels[channel] = enabled
	_render()
	_save_prefs()

## `(token: String) -> bool`: whether the HUD can place a source now (a herd only while it is in view), set by `Main`.
var _place_known: Callable = Callable()

func set_place_known(provider: Callable) -> void:
	_place_known = provider

## What `event` can be pressed for.
func links_of(event: Dictionary) -> Array[EventLinks.Link]:
	return EventLinks.of(event, words, _place_known)

## A link of an event line or of All events was pressed.
func follow(link: EventLinks.Link) -> void:
	match link.kind:
		EventLinks.LEADER:
			leader_place_link_requested.emit(link.post, link.place_id, link.leader_id)
		EventLinks.ARMY:
			army_event_link_requested.emit(link.unit, link.hex)
		EventLinks.WORK:
			band_work_tab_requested.emit(link.band)
		EventLinks.KNOWLEDGE:
			knowledge_requested.emit()
		EventLinks.PLACE:
			source_place_requested.emit(link.token)
		EventLinks.ATTACK:
			army_attack_requested.emit(link.unit, link.near_unit, link.near_band)
		EventLinks.KEEP:
			words.attack_dismissed[link.seq] = true
			_render()

# ---- construction ----------------------------------------------------------

func _build() -> void:
	_root = Control.new()
	_root.name = "EventDockRoot"
	_root.theme = LookStyle.theme()
	_root.visible = not _suppressed
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	_panel = PanelContainer.new()
	_panel.name = "EventDockCard"
	_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_panel)

	var inset := MarginContainer.new()
	_inset = inset
	inset.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inset.add_theme_constant_override("margin_left", int(_lead))
	inset.add_theme_constant_override("margin_right", int(TEXT_RIGHT))
	_panel.add_child(inset)

	_column = _make_box("EventDockColumn", 0)
	inset.add_child(_column)

	_rows = _make_box("EventRows", 0)
	_rows.clip_contents = true
	_column.add_child(_rows)

	var link_row := HBoxContainer.new()
	link_row.name = "EventLinkRow"
	# As wide as its words, which take the press and the wheel; the map keeps the rest of the strip.
	link_row.mouse_filter = Control.MOUSE_FILTER_STOP
	link_row.mouse_force_pass_scroll_events = false
	link_row.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	link_row.add_theme_constant_override("separation", LINK_SEPARATION)
	link_row.custom_minimum_size.y = ROW_HEIGHT
	_column.add_child(link_row)
	_more_button = LookStyle.link(HudEventVocab.ALL_EVENTS_TEXT, func() -> void: all_events_requested.emit())
	_more_button.name = "EventExpander"
	_more_button.focus_mode = Control.FOCUS_NONE
	link_row.add_child(_more_button)
	_more_count = LookStyle.text(TURN_FONT_SIZE, LookStyle.Tone.QUIET)
	_more_count.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	link_row.add_child(_more_count)

func _make_box(box_name: String, separation: int) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = box_name
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", separation)
	return box

func _make_label(text: String, font_size: int, color: Color) -> Label:
	var label := LookStyle.text(font_size, LookStyle.Tone.INK, text)
	label.add_theme_color_override("font_color", color)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return label

## The width `label` will need once it is DRAWN. Not `get_minimum_size()`: a label outside the tree
## shapes at the default theme's size, not at its override, while the font and size asked through
## `get_theme_*` are right either way.
static func natural_label_width(label: Label) -> float:
	var font: Font = label.get_theme_font(&"font")
	if font == null:
		return label.get_minimum_size().x
	return ceilf(font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1,
		label.get_theme_font_size(&"font_size")).x)

static func _natural_link_width(link: Button) -> float:
	return ceilf(link.get_theme_font(&"font").get_string_size(link.text, HORIZONTAL_ALIGNMENT_LEFT, -1,
		link.get_theme_font_size(&"font_size")).x)

static func _cut_label(label: Label, width: float) -> void:
	label.custom_minimum_size.x = width
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS

# ---- render ----------------------------------------------------------------

func _render() -> void:
	if _rows == null:
		return
	_render_bar()
	changed.emit()

func _shown_count() -> int:
	return SMALL_ROW_COUNT if _small else _recent_count

## The words' width inside the events rect.
func _row_width() -> float:
	return maxf(_rect().size.x - _lead - TEXT_RIGHT, 0.0)

func _render_bar() -> void:
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	var shown := _filtered()
	var rows := _bar_rows(shown)
	for event in rows:
		_rows.add_child(_make_event_row(event, _row_width()))
	# Empty slots hold the height on a quiet turn.
	for _i in range(_shown_count() - rows.size()):
		var slot := Control.new()
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.custom_minimum_size.y = ROW_HEIGHT
		_rows.add_child(slot)

	var hidden := maxi(0, shown.size() - rows.size())
	_more_button.queue_redraw()
	_more_count.visible = hidden > 0
	_more_count.text = HudEventVocab.MORE_FORMAT % hidden
	_more_count.add_theme_color_override("font_color", LookStyle.QUIET)

## One event on the map's top: what happened, the turn quiet after it, what else it says, and its links.
## It is as wide as its words, so the map keeps the rest of the strip. A headline that is already a
## sentence stands alone.
func _make_event_row(event: Dictionary, row_width: float) -> Control:
	var row := PanelContainer.new()
	row.name = "EventRow"
	row.mouse_force_pass_scroll_events = false
	row.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	row.custom_minimum_size.y = ROW_HEIGHT
	row.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	row.tooltip_text = words.tooltip(event)

	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_PASS
	line.add_theme_constant_override("separation", ROW_ITEM_SEPARATION)
	row.add_child(line)

	var headline := words.row_label(event)
	var label := _make_label(headline, ROW_FONT_SIZE, _label_color(event))
	label.name = "EventMessage"
	line.add_child(label)
	var stamp := _make_label(_turn_stamp(int(event["tick"])), TURN_FONT_SIZE, LookStyle.QUIET)
	stamp.name = "EventTurn"
	# This turn's events carry no turn tag.
	stamp.visible = stamp.text != ""

	# THE PHRASE, never the raw tokens — see `EventWords.detail_phrase`. Some labels already say everything their
	# tokens do: `HudEventVocab.LABEL_ONLY_KINDS`.
	var detail := "" if HudEventVocab.LABEL_ONLY_KINDS.has(String(event.get("kind", ""))) \
		else EventWords.detail_phrase(String(event["detail"]), String(event.get("kind", "")))
	# A failed order's why is the line's point, however long its headline.
	if EventWords.is_settle_site(event) or (not words.is_failed(event) and EventWords.is_sentence(headline)):
		detail = ""
	var links: Array[Control] = []
	for link: EventLinks.Link in links_of(event):
		links.append(EventLinks.control(link, follow, DETAIL_FONT_SIZE))

	var spent := natural_label_width(stamp) + ROW_ITEM_SEPARATION if stamp.visible else 0.0
	for extra: Control in links:
		spent += ROW_ITEM_SEPARATION + (_natural_link_width(extra) if extra is Button \
			else natural_label_width(extra))
	var room := maxf(row_width - spent, 0.0)
	var wanted := natural_label_width(label)
	var detail_label: Label = null
	var detail_wanted := 0.0
	if detail != "":
		detail_label = _make_label(detail, DETAIL_FONT_SIZE, LookStyle.QUIET)
		detail_label.name = "EventDetail"
		detail_wanted = natural_label_width(detail_label)
	var reserved := minf(detail_wanted, room * DETAIL_SHARE)
	var message_width := minf(wanted, maxf(room - reserved - ROW_ITEM_SEPARATION, 0.0))
	_cut_label(label, message_width)
	if detail_label != null:
		var detail_width := minf(detail_wanted, room - message_width - ROW_ITEM_SEPARATION)
		if detail_width >= minf(DETAIL_MIN_SHOWN, detail_wanted):
			_cut_label(detail_label, detail_width)
			line.add_child(detail_label)
		else:
			detail_label.free()
	line.add_child(stamp)
	for extra: Control in links:
		line.add_child(extra)
	return row

## Danger ink for an alert; a receipt recedes to the quiet ink.
func _label_color(event: Dictionary) -> Color:
	var rung := String(event["rung"])
	if rung == HudEventVocab.RUNG_ALERT:
		return LookStyle.DANGER
	if rung == HudEventVocab.RUNG_ROUTINE:
		return LookStyle.QUIET
	return LookStyle.INK

## `""` for this turn's events, else the turn it happened.
func _turn_stamp(tick: int) -> String:
	if tick < 0 or tick >= _current_turn:
		return ""
	return HudEventVocab.ROW_TURN_FORMAT % tick

# ---- layout ----------------------------------------------------------------

## The block: its rows and the link under them, whatever they hold.
func _block_height() -> float:
	return PAD_TOP + ROW_HEIGHT * float(_shown_count() + 1)

func _rect() -> Rect2:
	if _layout_rect.size.x > 0.0:
		return _layout_rect
	return ScreenLayout.compute(_viewport_size(), {}, _block_height(), Vector2.ZERO, false)[ScreenLayout.EVENTS]

func _viewport_size() -> Vector2:
	var vp := get_viewport()
	return vp.get_visible_rect().size if vp != null else Vector2.ZERO

func _apply_layout() -> void:
	if _root == null:
		return
	var rect := _rect()
	var box := StyleBoxEmpty.new()
	box.content_margin_top = PAD_TOP
	_panel.add_theme_stylebox_override("panel", box)
	_root.position = rect.position
	_root.size = Vector2(rect.size.x, _block_height())
	_publish_height()

func _publish_height() -> void:
	var height := drawn_height()
	if is_equal_approx(height, _published_height):
		return
	_published_height = height
	height_changed.emit(height, true)

# ---- persistence -----------------------------------------------------------

## The prefs file actually used — this panel's scratch override when a harness set one, else
## whatever `NarrativeForkPanel` resolves (which honours ITS own override, so a harness that has
## already isolated `narrative.cfg` gets this section isolated with it).
static func config_path() -> String:
	return config_path_override if config_path_override != "" else NarrativeForkPanel.config_path()

func _load_prefs() -> void:
	for channel in HudEventVocab.CHANNEL_ORDER:
		_channels[String(channel)] = true
	var cfg := ConfigFile.new()
	if cfg.load(config_path()) != OK:
		return
	_recent_count = clampi(
		int(cfg.get_value(CONFIG_SECTION, CONFIG_KEY_RECENT_COUNT, DEFAULT_RECENT_COUNT)),
		RECENT_COUNT_MIN, RECENT_COUNT_MAX)
	var level := String(cfg.get_value(CONFIG_SECTION, CONFIG_KEY_DETAIL_LEVEL,
		HudEventVocab.DEFAULT_DETAIL_LEVEL))
	if HudEventVocab.DETAIL_FLOOR.has(level):
		_detail_level = level
	# GUARD WITH `has_section_key`, NEVER a `null` default: `ConfigFile.get_value` treats a null
	# default as "no default was given" and pushes an engine ERROR. It cannot be defaulted to `[]`
	# either — an absent key means "every channel on", while a stored empty array means the player
	# turned them all off, and those must not collapse to the same branch.
	if cfg.has_section_key(CONFIG_SECTION, CONFIG_KEY_CHANNELS):
		var enabled_variant: Variant = cfg.get_value(CONFIG_SECTION, CONFIG_KEY_CHANNELS, [])
		if enabled_variant is Array:
			var enabled: Array = enabled_variant
			for channel in HudEventVocab.CHANNEL_ORDER:
				_channels[String(channel)] = enabled.has(String(channel))
	# MIGRATION — the retired command feed's hidden/shown key. A player who had opened the feed with
	# `R` lands on the bar that replaces it open too. Read once and ERASED, so a stale key in the
	# other section can never overwrite a later choice made here.
	if cfg.has_section_key(CONFIG_SECTION, CONFIG_KEY_SUPPRESSED):
		_suppressed = bool(cfg.get_value(CONFIG_SECTION, CONFIG_KEY_SUPPRESSED, DEFAULT_SUPPRESSED))
	elif cfg.has_section_key(LEGACY_PANELS_SECTION, LEGACY_KEY_COMMAND_FEED_SUPPRESSED):
		_suppressed = bool(cfg.get_value(
			LEGACY_PANELS_SECTION, LEGACY_KEY_COMMAND_FEED_SUPPRESSED, DEFAULT_SUPPRESSED))
		cfg.erase_section_key(LEGACY_PANELS_SECTION, LEGACY_KEY_COMMAND_FEED_SUPPRESSED)
		cfg.set_value(CONFIG_SECTION, CONFIG_KEY_SUPPRESSED, _suppressed)
		cfg.save(config_path())

func _save_prefs() -> void:
	var cfg := ConfigFile.new()
	cfg.load(config_path())   # preserve every other section; ignore load errors
	cfg.set_value(CONFIG_SECTION, CONFIG_KEY_RECENT_COUNT, _recent_count)
	var persisted_level: String = _detail_level
	var persisted_channels: Dictionary = _channels
	cfg.set_value(CONFIG_SECTION, CONFIG_KEY_DETAIL_LEVEL, persisted_level)
	var enabled: Array[String] = []
	for channel in HudEventVocab.CHANNEL_ORDER:
		if bool(persisted_channels.get(String(channel), true)):
			enabled.append(String(channel))
	cfg.set_value(CONFIG_SECTION, CONFIG_KEY_CHANNELS, enabled)
	cfg.set_value(CONFIG_SECTION, CONFIG_KEY_SUPPRESSED, _suppressed)
	cfg.save(config_path())
