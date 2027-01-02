extends CanvasLayer
class_name EventDockPanel

## THE EVENT DOCK (issue #272) — this turn's events, at the top of the screen.
##
## A CanvasLayer standing in `ScreenLayout`'s events rect. It reserves nothing: the map and the HUD lay
## out under it, and the glass pane behind it is `ScreenLayoutController`'s.
##
## TWO STATES, and only two:
##   • COLLAPSED — the `recent_count` most recent events that pass the detail floor, NEWEST FIRST (one
##     row on a small screen), then an "All events" link. One exception to the order: an unread Alert
##     pins to the leading slot and holds it until the log is opened. You get chronology and you never
##     lose the raid.
##   • EXPANDED — the turn-grouped log on solid brown, with the channel, detail floor and row count
##     chips and an "Earlier turns" walk-back. The rows above it give way to one title line, so the
##     log's newest turn is never printed twice.
##
## **ONLY ROWS AND LINKS TAKE THE MOUSE** while collapsed; every container is `MOUSE_FILTER_IGNORE`, so
## the rest of the strip lets the map have it. The open log takes all of its own clicks.
##
## **THE HEIGHT NEVER DEPENDS ON CONTENT**: the collapsed block holds `recent_count` rows whether or
## not it has that many events, so only a preference or a screen change moves it.
##
## The importance model — which kind is an Alert and which channel it rides — lives in
## `hud/hud_event_vocab.gd`, not here.

# ---- geometry (canvas-space px) --------------------------------------------
## Over the map, the HUD and the Band/City panel (103), so the open log is never drawn under them.
const LAYER_INDEX := 104
## One row: as tall as anything pressable.
const ROW_HEIGHT := float(LookStyle.HIT_HEIGHT)
const PAD_TOP := 8.0
const PAD_BOTTOM := 8.0
## Where the words stop inside the events rect, clear of the pane's faded side; they start at the panel
## text's left edge (`ScreenLayout.text_inset`).
const TEXT_RIGHT := 20.0
const ROW_ITEM_SEPARATION := 10
const LINK_SEPARATION := 16
## The open log's target height, under the title and the Close link.
const LOG_HEIGHT := 360.0
## The open log never covers more than this share of the window; it scrolls inside itself past it.
const MAX_STRIP_HEIGHT_FRACTION := 0.5
const LOG_SECTION_SEPARATION := 6
const LOG_HEAD_SEPARATION := 14
const LOG_TURN_GROUP_SEPARATION := 0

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
## The row-count control's faces. Derived from the bounds so the control and the clamp agree.
const RECENT_COUNT_CHOICES: Array[int] = [1, 2, 3, 4]

# ---- retention -------------------------------------------------------------
## How many TURNS the client keeps until a snapshot says otherwise. **The sim is the authority** —
## `command_events_retention_turns` overrides this — but a client that has not heard yet must still
## bound its own accumulation, and this matches the sim's shipped default.
const DEFAULT_RETENTION_TURNS := 20
## How many turns the expanded log shows before "Earlier turns" extends it, and by how much.
const LOG_WINDOW_TURNS := 5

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
## How far down the events now stand from the top of the room, and whether they stand on the glass pane
## (the open log has its own backing). `ScreenLayoutController` takes it.
signal height_changed(height: float, glass: bool)

## **THE DOCK'S FIRST PER-ROW SIGNAL: take me to this band's Work tab.** Emitted by the `Work tab`
## link a row wears when the sim cut, dropped or narrowed one of that band's labor rows — see
## `_work_tab_link_band` for which rows those are.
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

# ---- state -----------------------------------------------------------------
var _suppressed: bool = DEFAULT_SUPPRESSED
var _expanded: bool = false
var _recent_count: int = DEFAULT_RECENT_COUNT
var _detail_level: String = HudEventVocab.DEFAULT_DETAIL_LEVEL
var _channels: Dictionary = {}
var _log_window_turns: int = LOG_WINDOW_TURNS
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
var _published_glass := true
## An unread Alert pins to the leading slot. Opening the log is what marks alerts read — the pin
## exists to survive until the player has actually had a chance to look.
var _alert_seen: bool = true
## The `order` of the row currently wearing the pin, or -1. An `order` rather than the record itself:
## two events can carry equal field values (that is the bug `seq` de-duplication fixes), so identity
## has to be an id, never a `==` on the dictionary.
var _pinned_order: int = -1

## Normalized event records in ARRIVAL order. Each is
## `{tick, kind, faction, label, detail, seq, rung, channel, order}`.
var _events: Array[Dictionary] = []
## The armies of other peoples the viewer's people has in sight now (`ArmySection.sighted`), by unit id, and the
## army-sighted rows whose buttons the player dismissed with `Keep going`, by `seq`. A row offers `Attack` /
## `Keep going` only while its army is still in `_sighted_units` and its seq is not in `_attack_dismissed`.
var _sighted_units: Dictionary = {}
var _attack_dismissed: Dictionary = {}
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
## `band_id` (as a String) → the name the CLIENT gives that band. Pushed from `Hud` each snapshot
## via `Main` (`band_labels_changed`), and it covers detached PARTIES as well as resident bands. An
## event label is composed sim-side by durable `BandId`; the display name lives on the cohort — so a
## demographic event's label is re-written at RENDER time from the `band=` token rather than stamped
## at ingest, which also means a roster change relabels the rows already held.
var _band_labels: Dictionary = {}

# ---- nodes -----------------------------------------------------------------
var _root: Control
var _panel: PanelContainer
var _column: VBoxContainer
var _rows: VBoxContainer
var _inset: MarginContainer
var _more_button: Button
var _more_count: Label
var _log: VBoxContainer
var _log_head: HFlowContainer
var _log_scroll: ScrollContainer
var _log_body: VBoxContainer
var _log_foot: HFlowContainer
var _earlier_button: Button
var _retention_label: Label
var _channel_chips: Dictionary = {}    # channel:String -> Button
var _detail_chips: Dictionary = {}     # rung:String    -> Button
var _count_chips: Dictionary = {}      # count:int      -> Button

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
	if held == _sighted_units:
		return
	_sighted_units = held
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
		_append(tick, kind, int(entry.get("faction", -1)), label, detail, seq, "")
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
	if labels == _band_labels:
		return
	_band_labels = labels.duplicate()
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
	_sighted_units.clear()
	_attack_dismissed.clear()
	_seen_seq.clear()
	_seen_signature.clear()
	_ingest_order = 0
	_current_turn = -1
	_alert_seen = true
	_pinned_order = -1
	_log_window_turns = LOG_WINDOW_TURNS
	_render()

func _append(tick: int, kind: String, faction: int, label: String, detail: String,
		seq: int, rung_override: String) -> void:
	var rung := rung_override if rung_override != "" else _resolve_rung(kind, detail)
	# The attacker is told of the headquarters it overran; only its owner is alarmed.
	if rung_override == "" and kind == HudLeaderVocab.EVENT_OVERRUN and _detail_token(detail, "side") == HudEventVocab.OVERRUN_SIDE_ATTACKER:
		rung = HudEventVocab.RUNG_NOTABLE
	_events.append({
		"tick": tick,
		"kind": kind,
		"faction": faction,
		"label": label if label != "" else kind.capitalize(),
		"detail": detail,
		"seq": seq,
		"rung": rung,
		"channel": String(HudEventVocab.CHANNEL_BY_KIND.get(kind, HudEventVocab.DEFAULT_CHANNEL)),
		"order": _ingest_order,
	})
	_ingest_order += 1
	# A NEW alert re-arms the pin: "unread" is a property of the alert, not of the dock.
	if rung == HudEventVocab.RUNG_ALERT:
		_alert_seen = false

## The rung a kind sits on, OVERRIDDEN by a `status=` token when the sim's detail says a source or a
## crew changed without the player asking. The token test is what separates a rung going feral from
## the completion that preceded it on the same kind, and a crew cut to three from the forage receipt
## it rides beside — both pairs share a KIND, and only the token can tell them apart.
##
## **THE OVERRIDE IS A LOOKUP, NOT A PROMOTION TO ALERT.** It returned `RUNG_ALERT` outright while the
## table held only `feral` and `lapsed`, which are both Alert; `trimmed` and `pruned` are Notable, so
## the rung now comes off the matched entry. See `HudEventVocab.DETAIL_STATUS_STYLE` for why each
## token sits where it does.
func _resolve_rung(kind: String, detail: String) -> String:
	# A death of old age was told of beforehand, and a pool leader's leaves no post empty.
	if _is_notable_death(kind, detail):
		return HudEventVocab.RUNG_NOTABLE
	# A treaty the OTHER people broke is Notable whatever its kind says (`breach_against_us`): the
	# status table cannot tell the two `status=ended` lines apart, because the difference is a comparison.
	if HudEventVocab.is_treaty_end(kind, detail):
		return HudEventVocab.RUNG_NOTABLE if HudEventVocab.breach_against_us(kind, detail) \
			else HudEventVocab.RUNG_ROUTINE
	if HudEventVocab.is_notable_dealing_line(kind, detail):
		return HudEventVocab.RUNG_NOTABLE
	if HudWarnVocab.is_bad_news(kind, detail, HudConst.PLAYER_FACTION_ID):
		return HudEventVocab.RUNG_ALERT
	var token := _detail_status_key(detail)
	if token != "":
		return String(HudEventVocab.DETAIL_STATUS_RUNG[token])
	return String(HudEventVocab.RUNG_BY_KIND.get(kind, HudEventVocab.DEFAULT_RUNG))

## **THE SIM'S DETAIL, RENDERED AS PROSE.** `category=settle_site at (64,36)` becomes
## `Settle site · (64, 36)`; `band=3 count=4 direction=out` becomes `departed`.
##
## The wire tokens are a MACHINE CONTRACT — they exist so the client can join a `band=` id to its
## roster name and promote a `status=` row to Alert — and printing them was the defect: an internal
## identifier reached a player-facing bar. **The RAW string stays the input to `_detail_status_key`**,
## which matches whole `key=value` fragments and must never start matching prose.
##
## The walk, and why each branch exists:
##   • A token with `=` opens a fragment. Its KEY is dropped when `DETAIL_KEY_HIDDEN` names it (the
##     label already said it), otherwise the VALUE is rendered and the key kept only when the value
##     is NUMERIC — `Warriors 3` needs its key, `Category Settle site` is worse for having one.
##   • A `(x,y)` token is a coordinate, re-spaced. Ray asked for the hex coordinates to stay.
##   • A bare word is either grammar (`at`, dropped — the ` · ` join does that work) or the
##     CONTINUATION of the previous value. That second case is load-bearing and not hypothetical:
##     the sim writes `species=Grey Wolf`, so a naive space-split loses the `Wolf`.
##
## **THE GENERIC FALLBACK IS THE POINT.** A kind or a token can be added server-side with no schema
## change, so a value with no table row is the COMMON case over time — underscores become spaces and
## the first letter is capitalised, which makes a raw identifier on screen impossible by
## construction rather than by anyone remembering to add a row.
##
## It takes no `kind`: no rule that survived the spec keys on one. The single candidate — hiding
## `bracket`/`cause` on `died`, whose label already says "An elder died of cold in Band 1" — is
## contradicted by `DETAIL_VALUE_LABELS`, which names exactly those values, so the trailing column
## restates them compactly on purpose. Add the parameter when a rule needs it, not before.
## A battle row's detail in plain words ("6 of yours dead, 1 wounded · 4 of theirs dead"), never the engine's own fields
## (`wounded=0.597`, `hidden_killed=`, `index=`, `outcome=CampTaken`): numbers are whole people, a side that lost
## nobody says nothing, and the group / index / outcome tokens are join keys the label already speaks for.
static func battle_detail_phrase(kind: String, detail: String) -> String:
	var values: Dictionary = {}
	for token in detail.split(" ", false):
		var split := token.find("=")
		if split > 0:
			values[token.substr(0, split)] = token.substr(split + 1)
	var parts: Array[String] = []
	if kind == HudEventVocab.KIND_BATTLE_ROUND:
		# The sim's tokens are whole people from the RECEIVING people's point of view: `killed` / `wounded` are the
		# receiving people's, `theirs_*` the other side's. The same integers the battle panel's cost lines show.
		var yours := HudEventVocab.battle_side_phrase(HudEventVocab.BATTLE_YOURS_DEAD_FORMAT,
			HudEventVocab.BATTLE_YOURS_WOUNDED_FORMAT, roundi(float(values.get("killed", "0"))),
			roundi(float(values.get("wounded", "0"))))
		var theirs := HudEventVocab.battle_side_phrase(HudEventVocab.BATTLE_THEIRS_DEAD_FORMAT,
			HudEventVocab.BATTLE_THEIRS_WOUNDED_FORMAT, roundi(float(values.get("theirs_killed", "0"))),
			roundi(float(values.get("theirs_wounded", "0"))))
		if yours != "":
			parts.append(yours)
		if theirs != "":
			parts.append(theirs)
	elif kind == HudEventVocab.KIND_BATTLE_ENDED:
		var rounds := int(String(values.get("rounds", "0")))
		if rounds > 0:
			parts.append((HudEventVocab.BATTLE_ROUNDS_ONE if rounds == 1 else HudEventVocab.BATTLE_ROUNDS_FORMAT % rounds))
	return HudEventVocab.DETAIL_PHRASE_SEPARATOR.join(parts)

static func detail_phrase(detail: String, kind: String = "") -> String:
	if detail == "":
		return ""
	# A leader line's label says it all; a refused assignment (no `leader=`) keeps its sentence.
	if (kind == HudLeaderVocab.EVENT_ROSE or kind == HudLeaderVocab.EVENT_POSTED) \
			and detail.contains(HudLeaderVocab.EVENT_LEADER_TOKEN):
		return ""
	# A death's or an old age's label names the leader and their post; an overrun adds where.
	if kind == HudLeaderVocab.EVENT_DIED or kind == HudLeaderVocab.EVENT_OLD:
		return ""
	if kind == HudLeaderVocab.EVENT_OVERRUN:
		var hex := army_event_hex(detail)
		return "(%d, %d)" % [hex.x, hex.y] if hex.x >= 0 else ""
	if HudEventVocab.BATTLE_KINDS.has(kind):
		return battle_detail_phrase(kind, detail)
	if HudEventVocab.CAMP_KINDS.has(kind):
		return HudAftermathVocab.summary(kind, detail)
	if _is_prose_detail(detail):
		return detail
	var fragments: Array[String] = []
	# Parallel to `fragments`: the raw value of the `key=value` each entry came from, or `""` for a
	# coordinate / bare word. A continuation appends to the last entry that HAS one.
	var open_key: String = ""
	var open_value: String = ""
	var open_index := -1
	# True while the last fragment opened was a HIDDEN key: its value's continuation words ("Orrin II"
	# after `name=`) are the hidden value's own and must not surface as bare words.
	var in_hidden_value := false
	var tokens := detail.split(" ", false)
	# The status-scoped hidden keys, if this line carries one of their `status=` tokens.
	var status_hidden: Dictionary = {}
	for token in tokens:
		if HudEventVocab.DETAIL_KEY_HIDDEN_BY_STATUS.has(token):
			status_hidden = HudEventVocab.DETAIL_KEY_HIDDEN_BY_STATUS[token]
			break
	for token in tokens:
		var coordinate := _coordinate_phrase(token)
		if coordinate != "":
			fragments.append(coordinate)
			open_index = -1
			in_hidden_value = false
			continue
		if HudEventVocab.DETAIL_FRAGMENT_HIDDEN.has(token):
			open_index = -1
			in_hidden_value = false
			continue
		var split := token.find("=")
		if split > 0:
			open_key = token.substr(0, split)
			open_value = token.substr(split + 1)
			if HudEventVocab.DETAIL_KEY_HIDDEN.has(open_key) or status_hidden.has(open_key):
				open_index = -1
				in_hidden_value = true
				continue
			in_hidden_value = false
			if open_key == HudEventVocab.DETAIL_FIELD_KEY:
				var hex := open_value.split(",", false)
				if hex.size() == 2 and hex[0].is_valid_int() and hex[1].is_valid_int():
					fragments.append(HudEventVocab.DETAIL_FIELD_FORMAT % (
						HudEventVocab.DETAIL_COORDINATE_FORMAT % [int(hex[0]), int(hex[1])]))
					open_index = -1
					continue
			if HudEventVocab.DETAIL_WHOLE_PEOPLE_KEYS.has(open_key) and open_value.is_valid_float():
				# People are counted whole: floor, never round a fraction up into a person, hide below one.
				open_index = -1
				var people := int(floorf(open_value.to_float()))
				if people >= 1:
					fragments.append(HudEventVocab.BATTLE_WOUNDED_FORMAT % people)
				continue
			fragments.append(_key_value_phrase(open_key, open_value))
			open_index = fragments.size() - 1
			continue
		if HudEventVocab.DETAIL_FILLER_WORDS.has(token) or in_hidden_value:
			continue
		if open_index >= 0:
			# A continuation of the previous value — `species=Grey` then `Wolf`.
			open_value += " " + token
			fragments[open_index] = _key_value_phrase(open_key, open_value)
			continue
		fragments.append(_english(token))
	return HudEventVocab.DETAIL_PHRASE_SEPARATOR.join(fragments)

## **A DETAIL THE SIM WROTE AS A SENTENCE, WHICH IS SHOWN VERBATIM.** Every COMMAND REFUSAL takes
## this path — `emit_command_failure` puts the sim's own explanation in the `detail` slot ("Ashfoot
## cannot split — a new band starts with 4 workers and this one would have 2.") — and the token walk below
## would split it on spaces and rejoin the words with ` · `, turning one sentence into a column of
## capitalised words.
##
## **A SINGLE BARE TOKEN IS NOT PROSE**, which is why the word count is half the test: `herd_gone` is
## an identifier and must keep going through `_english` to reach the screen as `Herd gone`. Nor is a
## detail carrying a `key=value` fragment or a `(x,y)` coordinate anywhere in it — those are the
## machine contract, and one token of it makes the whole string one.
static func _is_prose_detail(detail: String) -> bool:
	var words := 0
	for token in detail.split(" ", false):
		if token.find("=") > 0 or _coordinate_phrase(token) != "":
			return false
		words += 1
	return words > 1

## One `key=value` as prose. A numeric value keeps its key (`Warriors 3`); an enumerated one is the
## whole phrase (`Settle site`), because the key restates what the value already says.
static func _key_value_phrase(key: String, value: String) -> String:
	if value.is_valid_float():
		return HudEventVocab.DETAIL_NUMERIC_FORMAT % [_english(key), _trimmed_number(value)]
	if HudEventVocab.DETAIL_VALUE_LABELS.has(value):
		return String(HudEventVocab.DETAIL_VALUE_LABELS[value])
	return _english(value)

## `(64,36)` → `(64, 36)`, or `""` when the token is not a coordinate.
static func _coordinate_phrase(token: String) -> String:
	if not token.begins_with("(") or not token.ends_with(")"):
		return ""
	var inner := token.substr(1, token.length() - 2)
	var parts := inner.split(",", false)
	if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return ""
	return HudEventVocab.DETAIL_COORDINATE_FORMAT % [int(parts[0]), int(parts[1])]

## A wire number as a READ number. The sim writes casualties with `{:.3}` — that precision is honest
## on the wire, where a `Scalar` really can be fractional, and it is DEBUG OUTPUT on a notification
## bar: `Killed 2.000` is a float where the player is owed a count. Trailing zeros and a bare decimal
## point come off, so `2.000` → `2` while a genuinely fractional `1.750` → `1.75`.
##
## It TRIMS rather than rounds, deliberately — rounding here would state a precision the sim did not,
## and a casualty count that reads `2` when the sim said `1.5` is a lie the player cannot detect.
static func _trimmed_number(value: String) -> String:
	# THE EARLY RETURN IS LOAD-BEARING, not a fast path: `rstrip("0")` on a bare `100` would strip
	# the value's own trailing zeros and yield `1`. Only a number carrying a decimal point has
	# trailing zeros that mean nothing.
	if not value.contains("."):
		return value
	return value.rstrip("0").rstrip(".")

## The generic fallback: an identifier as English. `herd_gone` → `Herd gone`.
static func _english(raw: String) -> String:
	var words := raw.replace("_", " ").strip_edges()
	if words == "":
		return ""
	return words.substr(0, 1).to_upper() + words.substr(1)

## The `status=` fragment this detail carries, or `""`. Matched on the WHOLE space-delimited
## `key=value` fragment against the detail the sim writes (`"status=feral reason=untended …"`), so a
## token can only match the field it names — a bare substring test on `feral` would also fire on a
## species key or a tile label that happened to contain the word.
func _detail_status_key(detail: String) -> String:
	if detail == "":
		return ""
	for token in detail.split(" ", false):
		if HudEventVocab.DETAIL_STATUS_RUNG.has(token):
			return String(token)
	return ""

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
func _visible_events() -> Array[Dictionary]:
	var floor_rungs: Array = HudEventVocab.DETAIL_FLOOR.get(
		_detail_level, HudEventVocab.DETAIL_FLOOR[HudEventVocab.DEFAULT_DETAIL_LEVEL])
	var pool: Array[Dictionary] = []
	for event in _events:
		if not floor_rungs.has(String(event["rung"])):
			continue
		if not bool(_channels.get(String(event["channel"]), true)):
			continue
		pool.append(event)
	pool.sort_custom(_newest_first)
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

## The rows the BAR shows: newest first, with the pinned-alert exception. An unread Alert that would
## otherwise fall outside the window claims the LEADING slot instead of vanishing — so the bar stays
## chronological AND a raid can never be pushed off by two forage receipts in the same turn.
##
## Sets `_pinned_order` as a side effect, which is what `_render_bar` tints the held row from.
func _bar_rows() -> Array[Dictionary]:
	_pinned_order = -1
	var pool := _folded(_visible_events())
	var rows: Array[Dictionary] = []
	if pool.is_empty():
		return rows
	for i in range(mini(_shown_count(), pool.size())):
		rows.append(pool[i])
	if _alert_seen:
		return rows
	var top_alert: Dictionary = {}
	for event in pool:
		if String(event["rung"]) == HudEventVocab.RUNG_ALERT:
			top_alert = event
			break
	if top_alert.is_empty():
		return rows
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
## and for a failed order the same reason.
func _fold_key(event: Dictionary) -> String:
	var detail := String(event["detail"])
	var label := _row_label(event)
	return "|".join([str(int(event["tick"])), label, String(event["rung"]),
		_detail_token(detail, HudEventVocab.DETAIL_BAND_KEY),
		_detail_token(detail, HudWarnVocab.DETAIL_SOURCE_KEY),
		detail if label.ends_with(HudEventVocab.FAILED_SUFFIX) else ""])

## The distinct turns present in the visible pool, newest first.
func _visible_turns(pool: Array[Dictionary]) -> Array[int]:
	var turns: Array[int] = []
	for event in pool:
		var tick := int(event["tick"])
		if not turns.has(tick):
			turns.append(tick)
	return turns

# ---- public controls -------------------------------------------------------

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

## The collapsed rows give way to a detail card that stands over them; the open log does not.
func _apply_root_visible() -> void:
	if _root != null:
		_root.visible = not _suppressed and not _aside and not (_under_card and not _expanded)

## The depth the collapsed block takes from the top of the room: 0 while hidden. The open log floats
## over the map, so opening it moves nothing.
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

func set_expanded(expanded: bool) -> void:
	if expanded == _expanded:
		return
	_expanded = expanded
	# Opening the log is what marks alerts read — the pin exists to survive until the player has
	# actually had a chance to look at them.
	if _expanded:
		_alert_seen = true
		_log_window_turns = LOG_WINDOW_TURNS
	_apply_root_visible()
	_apply_layout()
	_render()

func is_expanded() -> bool:
	return _expanded

func set_recent_count(count: int) -> void:
	var clamped: int = clampi(count, RECENT_COUNT_MIN, RECENT_COUNT_MAX)
	if clamped == _recent_count:
		return
	_recent_count = clamped
	_apply_layout()
	_render()
	_save_prefs()

func set_detail_level(level: String) -> void:
	if not HudEventVocab.DETAIL_FLOOR.has(level) or level == _detail_level:
		return
	_detail_level = level
	_log_window_turns = LOG_WINDOW_TURNS
	_render()
	_save_prefs()

func set_channel_enabled(channel: String, enabled: bool) -> void:
	if bool(_channels.get(channel, true)) == enabled:
		return
	_channels[channel] = enabled
	_log_window_turns = LOG_WINDOW_TURNS
	_render()
	_save_prefs()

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
	_more_button = LookStyle.link(HudEventVocab.ALL_EVENTS_TEXT, _on_more_pressed)
	_more_button.name = "EventExpander"
	_more_button.focus_mode = Control.FOCUS_NONE
	link_row.add_child(_more_button)
	_more_count = LookStyle.text(TURN_FONT_SIZE, LookStyle.Tone.QUIET)
	_more_count.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	link_row.add_child(_more_count)

	_log = _build_log()
	_column.add_child(_log)

func _make_box(box_name: String, separation: int) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = box_name
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", separation)
	return box

func _make_flow(flow_name: String) -> HFlowContainer:
	var flow := HFlowContainer.new()
	flow.name = flow_name
	flow.add_theme_constant_override("h_separation", LOG_HEAD_SEPARATION)
	return flow

func _build_log() -> VBoxContainer:
	var log_column := _make_box("EventLog", LOG_SECTION_SEPARATION)
	log_column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_column.visible = false

	_log_head = _make_flow("EventLogHead")
	log_column.add_child(_log_head)

	_log_head.add_child(_make_control_label(HudEventVocab.CHANNELS_LABEL))
	for channel in HudEventVocab.CHANNEL_ORDER:
		var channel_chip := _make_chip(String(HudEventVocab.CHANNEL_LABELS[channel]))
		channel_chip.pressed.connect(_on_channel_chip_pressed.bind(String(channel)))
		_log_head.add_child(channel_chip)
		_channel_chips[String(channel)] = channel_chip

	_log_head.add_child(_make_control_label(HudEventVocab.DETAIL_LABEL))
	for rung in HudEventVocab.RUNG_ORDER:
		var detail_chip := _make_chip(String(HudEventVocab.DETAIL_FLOOR_LABELS[rung]))
		detail_chip.pressed.connect(_on_detail_chip_pressed.bind(String(rung)))
		_log_head.add_child(detail_chip)
		_detail_chips[String(rung)] = detail_chip

	_log_head.add_child(_make_control_label(HudEventVocab.ROWS_LABEL))
	for count in RECENT_COUNT_CHOICES:
		var count_chip := _make_chip(str(count))
		count_chip.pressed.connect(_on_count_chip_pressed.bind(count))
		_log_head.add_child(count_chip)
		_count_chips[count] = count_chip

	_log_scroll = ScrollContainer.new()
	_log_scroll.name = "EventLogScroll"
	_log_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_log_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_log_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_column.add_child(_log_scroll)

	_log_body = _make_box("EventLogBody", LOG_TURN_GROUP_SEPARATION)
	_log_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log_scroll.add_child(_log_body)

	# A flow, so a narrow log wraps the retention sentence under the link.
	_log_foot = _make_flow("EventLogFoot")
	log_column.add_child(_log_foot)

	_earlier_button = LookStyle.link(HudEventVocab.EARLIER_TURNS_TEXT, _on_earlier_pressed)
	_earlier_button.name = "EarlierTurns"
	_earlier_button.focus_mode = Control.FOCUS_NONE
	_log_foot.add_child(_earlier_button)

	_retention_label = LookStyle.text(TURN_FONT_SIZE, LookStyle.Tone.QUIET)
	_retention_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_log_foot.add_child(_retention_label)
	return log_column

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

func _make_control_label(text: String) -> Label:
	var label := _make_label(text, TURN_FONT_SIZE, LookStyle.QUIET)
	label.custom_minimum_size.y = ROW_HEIGHT
	return label

func _make_chip(text: String) -> Button:
	var chip := LookStyle.link(text, Callable(), TURN_FONT_SIZE)
	chip.focus_mode = Control.FOCUS_NONE
	return chip

# ---- render ----------------------------------------------------------------

func _render() -> void:
	if _rows == null:
		return
	_render_bar()
	_render_log()
	_refresh_chips()

func _shown_count() -> int:
	return SMALL_ROW_COUNT if _small else _recent_count

## The words' width inside the events rect.
func _row_width() -> float:
	return maxf(_rect().size.x - _lead - TEXT_RIGHT, 0.0)

func _render_bar() -> void:
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	var pool := _visible_events()
	var rows: Array[Dictionary] = []
	if _expanded:
		_pinned_order = -1
		var turns := _visible_turns(pool)
		var title := HudEventVocab.EMPTY_TEXT
		if not turns.is_empty():
			title = HudEventVocab.EXPANDED_TITLE_FORMAT % [turns[turns.size() - 1], turns[0]]
		_rows.add_child(_make_message_row(title))
	else:
		rows = _bar_rows()
		for event in rows:
			_rows.add_child(_make_event_row(event, _row_width(), true))
		# Empty slots hold the height on a quiet turn.
		for _i in range(_shown_count() - rows.size()):
			var slot := Control.new()
			slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
			slot.custom_minimum_size.y = ROW_HEIGHT
			_rows.add_child(slot)

	var hidden := 0 if _expanded else maxi(0, pool.size() - rows.size())
	# Hot while an unread alert is still waiting behind the rows.
	var hot := not _alert_seen and hidden > 0
	_more_button.text = HudEventVocab.CLOSE_TEXT if _expanded else HudEventVocab.ALL_EVENTS_TEXT
	_more_button.queue_redraw()
	_more_count.visible = hidden > 0
	_more_count.text = HudEventVocab.MORE_FORMAT % hidden
	_more_count.add_theme_color_override("font_color", LookStyle.QUIET)

func _make_message_row(text: String) -> Control:
	var label := _make_label(text, ROW_FONT_SIZE, LookStyle.QUIET)
	label.custom_minimum_size.y = ROW_HEIGHT
	return label

## One event: what happened, the turn quiet after it, what else it says, and its links. It is as wide
## as its words, so the map keeps the rest of the strip.
## `in_bar` is a row on the map's top, which keeps only the headline where that is already a sentence.
func _make_event_row(event: Dictionary, row_width: float, in_bar: bool = false) -> Control:
	var row := PanelContainer.new()
	row.name = "EventRow"
	row.mouse_force_pass_scroll_events = false
	row.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	row.custom_minimum_size.y = ROW_HEIGHT
	row.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	row.tooltip_text = _row_tooltip(event)

	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_PASS
	line.add_theme_constant_override("separation", ROW_ITEM_SEPARATION)
	row.add_child(line)

	var label := _make_label(_row_label(event), ROW_FONT_SIZE, _label_color(event))
	label.name = "EventMessage"
	line.add_child(label)
	var stamp := _make_label(_turn_stamp(int(event["tick"])), TURN_FONT_SIZE, LookStyle.QUIET)
	stamp.name = "EventTurn"
	# This turn's events carry no turn tag.
	stamp.visible = stamp.text != ""

	# THE PHRASE, never the raw tokens — see `detail_phrase`. Some labels already say everything their
	# tokens do: `HudEventVocab.LABEL_ONLY_KINDS`.
	var detail := "" if HudEventVocab.LABEL_ONLY_KINDS.has(String(event.get("kind", ""))) \
		else detail_phrase(String(event["detail"]), String(event.get("kind", "")))
	# A failed order's why is the line's point, however long its headline.
	var failed := _row_label(event).ends_with(HudEventVocab.FAILED_SUFFIX)
	if _is_settle_site(event) or (in_bar and not failed and _is_sentence(_row_label(event))):
		detail = ""
	var links := _row_links(event)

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

## What a row can be pressed for, in the order it reads: the place or army it is about, the Work tab,
## the source, and an army's two answers (or that it is out of sight).
func _row_links(event: Dictionary) -> Array[Control]:
	var links: Array[Control] = []
	if _is_life_line(event):
		var place_link := _make_leader_place_link(event)
		if place_link != null:
			links.append(place_link)
	elif [HudLeaderVocab.EVENT_DIED, HudLeaderVocab.EVENT_OVERRUN].has(String(event.get("kind", ""))):
		var army_link := _make_army_event_link(event)
		if army_link != null:
			links.append(army_link)
	var link_band := _work_tab_link_band(event)
	if link_band != HudConst.NO_BAND_ID:
		links.append(_make_work_tab_link(link_band))
	var place_token := _detail_token(String(event["detail"]), HudWarnVocab.DETAIL_SOURCE_KEY)
	if (HudWarnVocab.KINDS.has(String(event.get("kind", ""))) or String(event.get("kind", "")) == HudEventVocab.KIND_DEALING) and not HudWarnVocab.source_from_token(place_token).is_empty():
		links.append(_make_place_link(place_token))
	if _offers_attack(event):
		links.append(_make_attack_link(event))
		links.append(_make_keep_going_link(event))
	elif _shows_out_of_sight(event):
		var gone := _make_label(HudEventVocab.OUT_OF_SIGHT_NOTE, DETAIL_FONT_SIZE, LookStyle.QUIET)
		gone.name = "OutOfSightNote"
		links.append(gone)
	return links

static func _make_row_link(word: String, on_press: Callable) -> Button:
	var link := LookStyle.link(word, on_press, DETAIL_FONT_SIZE)
	link.focus_mode = Control.FOCUS_NONE
	return link

## The `hex=x,y` of an army event, `(-1, -1)` with none.
static func army_event_hex(detail: String) -> Vector2i:
	for token in detail.split(" ", false):
		if token.begins_with(HudEventVocab.HEX_TOKEN):
			var parts := token.trim_prefix(HudEventVocab.HEX_TOKEN).split(",")
			if parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int():
				return Vector2i(int(parts[0]), int(parts[1]))
	return Vector2i(-1, -1)

## `Show`: the hex when the event states one, else the unit in the order of battle. `null` with neither.
func _make_army_event_link(event: Dictionary) -> Button:
	var detail := String(event["detail"])
	var raw := _detail_token(detail, "unit")
	var unit := int(raw) if raw.is_valid_int() else 0
	var hex := army_event_hex(detail)
	if unit == 0 and hex.x < 0:
		return null
	var link := _make_row_link(HudLeaderVocab.EVENT_SHOW_LINK,
		func() -> void: army_event_link_requested.emit(unit, hex))
	link.name = "ArmyEventLink"
	return link

## A leader grew old, or died of old age or suddenly: the lines whose `Show` is the place led.
func _is_life_line(event: Dictionary) -> bool:
	var kind := String(event.get("kind", ""))
	if kind == HudLeaderVocab.EVENT_OLD:
		return true
	var cause := _detail_token(String(event["detail"]), HudLeaderVocab.EVENT_CAUSE_KEY)
	return kind == HudLeaderVocab.EVENT_DIED \
		and (cause == HudLeaderVocab.EVENT_CAUSE_AGE or cause == HudLeaderVocab.EVENT_CAUSE_SUDDEN)

## A death that is Notable rather than an Alert: of old age, or of somebody in the pool.
func _is_notable_death(kind: String, detail: String) -> bool:
	return kind == HudLeaderVocab.EVENT_DIED \
		and (_detail_token(detail, HudLeaderVocab.EVENT_CAUSE_KEY) == HudLeaderVocab.EVENT_CAUSE_AGE
			or _detail_token(detail, HudLeaderVocab.EVENT_POST_KEY) == HudLeaderVocab.EVENT_POST_POOL)

## `Show`: the place led, else a living pool leader's row. `null` for a dead pool leader, who is nowhere.
func _make_leader_place_link(event: Dictionary) -> Button:
	var detail := String(event["detail"])
	var post := _detail_token(detail, HudLeaderVocab.EVENT_POST_KEY)
	var alive := String(event.get("kind", "")) == HudLeaderVocab.EVENT_OLD
	var raw_place := _detail_token(detail, post) if post != "" else ""
	var place_id := int(raw_place) if raw_place.is_valid_int() else 0
	var raw_leader := _detail_token(detail, HudLeaderVocab.EVENT_LEADER_TOKEN.trim_suffix("="))
	var leader_id := int(raw_leader) if alive and raw_leader.is_valid_int() else 0
	if post == HudLeaderVocab.EVENT_POST_POOL:
		if leader_id == 0:
			return null
	elif not raw_place.is_valid_int():
		return null
	var link := _make_row_link(HudLeaderVocab.EVENT_SHOW_LINK,
		func() -> void: leader_place_link_requested.emit(post, place_id, leader_id))
	link.name = "LeaderPlaceLink"
	return link

## The band whose Work tab this row offers, or `HudConst.NO_BAND_ID`.
##
## The wire's own absent-band sentinel is reused rather than a fresh `-1`: `NO_BAND_ID` is the value a
## real band never takes, so a malformed `band=0` and a missing token answer alike, and no reader has
## to learn a second spelling of "no band".
##
## **TWO CONDITIONS, BOTH READ OFF THE SIM'S MACHINE TOKENS AND NEITHER OFF THE LABEL'S PROSE**: the
## `status=` fragment is one `HudEventVocab.DETAIL_STATUS_WORK_LINK` names — a labor row the sim cut,
## dropped or narrowed — and the detail carries a `band=` id to jump to.
##
## ⛔ **A ROW THAT NAMES NO BAND GETS NO LINK, and that is the point of the second condition.**
## Recovering a band by reading the rendered sentence is exactly the drift the `key=value` contract
## exists to prevent, and a link that jumped to whatever band the panel happened to be showing would
## be worse than no link at all. The labor system's lines carry the band's **durable id** beside the
## source now, so the condition holds where a cohort has one and withholds the link where it does not
## — see `HudEventVocab.DETAIL_STATUS_WORK_LINK`.
func _work_tab_link_band(event: Dictionary) -> int:
	var detail := String(event["detail"])
	if not HudEventVocab.DETAIL_STATUS_WORK_LINK.has(_detail_status_key(detail)):
		return HudConst.NO_BAND_ID
	var raw_id := _detail_token(detail, HudEventVocab.DETAIL_BAND_KEY)
	if not raw_id.is_valid_int():
		return HudConst.NO_BAND_ID
	return int(raw_id)

## Whether an army-sighted row still offers its two choices: its army is in sight now and the player has
## not answered `Keep going`.
func _offers_attack(event: Dictionary) -> bool:
	if not HudEventVocab.SIGHTING_KINDS.has(String(event.get("kind", ""))):
		return false
	var enemy := _detail_token(String(event["detail"]), "unit")
	return enemy.is_valid_int() and bool((_sighted_units.get(int(enemy), {}) as Dictionary).get("in_sight", false)) \
		and not _attack_dismissed.has(int(event.get("seq", 0)))

## Whether an army-sighted row's army can no longer be attacked (a last-seen entry, or gone from the list) and the
## player has not answered: the row says so in place of the buttons, since the server refuses `unit_attack` on it.
func _shows_out_of_sight(event: Dictionary) -> bool:
	return HudEventVocab.SIGHTING_KINDS.has(String(event.get("kind", ""))) and not _offers_attack(event) \
		and not _attack_dismissed.has(int(event.get("seq", 0)))

func _make_attack_link(event: Dictionary) -> Button:
	var detail := String(event["detail"])
	var enemy := int(_detail_token(detail, "unit"))
	var near_unit := int(_detail_token(detail, "near_unit")) if _detail_token(detail, "near_unit").is_valid_int() else 0
	var near_band := int(_detail_token(detail, "near_band")) if _detail_token(detail, "near_band").is_valid_int() else 0
	var link := _make_row_link(HudEventVocab.ARMY_SIGHTED_ATTACK_TEXT,
		func() -> void: army_attack_requested.emit(enemy, near_unit, near_band))
	link.name = "AttackLink"
	link.tooltip_text = HudEventVocab.ARMY_SIGHTED_ATTACK_TOOLTIP
	for color_name in ["font_color", "font_hover_color", "font_pressed_color"]:
		link.add_theme_color_override(color_name, LookStyle.DANGER)
	return link

## `(token: String) -> bool`: whether the HUD can place a source now (a herd only while it is in view), set by `Main`.
var _place_known: Callable = Callable()

func set_place_known(provider: Callable) -> void:
	_place_known = provider

func _make_place_link(token: String) -> Button:
	var link := _make_row_link(HudWarnVocab.PLACE_LINK_TEXT,
		func() -> void: source_place_requested.emit(token))
	link.name = "PlaceLink"
	link.tooltip_text = HudWarnVocab.PLACE_LINK_TIP
	if _place_known.is_valid() and not bool(_place_known.call(token)):
		LookStyle.set_link_enabled(link, false, HudWarnVocab.PLACE_LINK_OUT_OF_VIEW)
	return link

func _make_keep_going_link(event: Dictionary) -> Button:
	var seq := int(event.get("seq", 0))
	var link := _make_row_link(HudEventVocab.ARMY_SIGHTED_KEEP_GOING_TEXT,
		func() -> void:
			_attack_dismissed[seq] = true
			_render())
	link.name = "KeepGoingLink"
	link.tooltip_text = HudEventVocab.ARMY_SIGHTED_KEEP_GOING_TOOLTIP
	return link

func _make_work_tab_link(band_id: int) -> Button:
	var link := _make_row_link(HudEventVocab.WORK_TAB_LINK_TEXT,
		func() -> void: band_work_tab_requested.emit(band_id))
	link.name = "WorkTabLink"
	return link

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

static func _is_sentence(headline: String) -> bool:
	return headline.split(" ", false).size() >= HudEventVocab.SENTENCE_WORDS

func _is_settle_site(event: Dictionary) -> bool:
	return String(event.get("kind", "")) == HudEventVocab.KIND_SITE_DISCOVERED \
		and _detail_token(String(event.get("detail", "")), HudEventVocab.DETAIL_CATEGORY_KEY) \
			== HudEventVocab.CATEGORY_SETTLE_SITE

## The row's label with the sim's id-spelled band name swapped for the CLIENT's, when the event
## carries a `band=` token naming a band the roster knows. Resolved here rather than at ingest so a
## roster change relabels rows already held, and so a row that arrives before the first
## `set_band_labels` is not stuck with the fallback forever.
##
## **The swap is bounded at a DIGIT boundary**, or the sim's `Band 3` would also rewrite the `Band 3`
## inside `Band 30`. A plain `String.replace` is exactly that bug.
## **EVERY TOKEN THAT NAMES A BAND IS SWAPPED, not just `band=`** (arc #527). A shipment's landing
## line names the band it landed at through the sim's own fallback spelling (`band <id>`, from
## `ExpeditionMission::destination_display`) and repeats the id as `destination=<id>` — so without a
## second entry in `HudEventVocab.BAND_ID_TOKEN_LABELS` the feed would print one band's raw id beside
## the `Bound for Band 2` the parties strip prints for the same party. Two surfaces naming one band
## differently is the defect the `band=` swap exists to remove; a table is what stops it regrowing
## once per producer.
func _row_label(event: Dictionary) -> String:
	var label := String(event["label"])
	var raw_label := label
	var detail := String(event["detail"])
	if _is_settle_site(event):
		return HudEventVocab.SETTLE_SITE_LABEL % label
	# "<name>, a Civic Leader, has risen in <place>" reads here as "... has risen in <place> and joined the pool".
	if String(event.get("kind", "")) == HudLeaderVocab.EVENT_ROSE:
		for article: String in HudLeaderVocab.EVENT_ROSE_ARTICLES:
			label = label.replace(article, HudLeaderVocab.EVENT_ROSE_ARTICLE_SHORT)
		label += HudLeaderVocab.EVENT_ROSE_TAIL
	for token_key in HudEventVocab.BAND_ID_TOKEN_LABELS:
		label = _swap_band_label(label, detail, String(token_key),
			String(HudEventVocab.BAND_ID_TOKEN_LABELS[token_key]))
	for token_key in HudEventVocab.PEOPLE_ID_TOKEN_KEYS:
		label = _swap_people_label(label, detail, String(token_key))
	# The camp events compose from the sim's UNSWAPPED sentence: the people swap above would otherwise
	# rewrite the " of Faction N" span the camp's name is recovered from.
	var camp_label := _camp_event_label(String(event.get("kind", "")), raw_label, detail)
	if String(event.get("kind", "")) == HudEventVocab.KIND_ARMY_GOT_AWAY:
		return HudAftermathVocab.escape_label(detail)
	if String(event.get("kind", "")) == HudEventVocab.KIND_ARMY_SIGHTED:
		return _army_sighted_label(raw_label, detail)
	if String(event.get("kind", "")) == HudEventVocab.KIND_SCOUTS_SIGHTED:
		return HudEventVocab.SCOUTS_SIGHTED_LABEL
	return camp_label if camp_label != raw_label else label

## **AN ARMY-SIGHTED LABEL IS COMPOSED HERE**, in on-screen words ("2nd Squad sights the Riverfolk Spears
## (12 warriors), 3 hexes east"), off the detail tokens `unit= size_low= size_high= near_name= distance= direction=`. The
## army's name is the sighted section's while it is in sight, else recovered from the sim's own sentence
## (`<people>: <unit> sighted at (x, y), ...`). A row missing the tokens keeps the sim's label.
func _army_sighted_label(raw_label: String, detail: String) -> String:
	var unit_token := _detail_token(detail, "unit")
	var low_token := _detail_token(detail, "size_low")
	var high_token := _detail_token(detail, "size_high")
	var distance_token := _detail_token(detail, "distance")
	var direction := _detail_token(detail, "direction")
	if _detail_token(detail, "status") == HudArmyVocab.STATUS_ASSEMBLING:
		return _assembling_label(raw_label, detail, unit_token)
	if not unit_token.is_valid_int() or not low_token.is_valid_int() or not high_token.is_valid_int() or not distance_token.is_valid_int():
		return raw_label
	var army_name := String((_sighted_units.get(int(unit_token), {}) as Dictionary).get(
		HudArmyVocab.SIGHTED_NAME_KEY, ""))
	if army_name == "":
		var head := raw_label.split(" sighted at ", false)
		army_name = head[0].substr(head[0].find(": ") + 2) if head.size() > 0 and head[0].find(": ") != -1 else ""
	if army_name == "":
		return raw_label
	var count_text := HudArmyVocab.range_text(int(low_token), int(high_token))
	var distance := int(distance_token)
	var where: String = (HudEventVocab.ARMY_SIGHTED_DISTANCE_ONE % direction) if distance == 1 \
		else (HudEventVocab.ARMY_SIGHTED_DISTANCE_MANY % [distance, direction])
	var near_name := _detail_text_between(detail, "near_name=", " distance=")
	if near_name == "":
		return HudEventVocab.ARMY_SIGHTED_LABEL_FAR_FORMAT % [army_name, count_text, where]
	return HudEventVocab.ARMY_SIGHTED_LABEL_FORMAT % [near_name, army_name, count_text, where]

## An army sighted while it is still assembling reads "<People> are raising an army at <camp>": the sighted
## entry's people and camp name while it is in sight, else the sim's own sentence's people and the detail's hex.
func _assembling_label(raw_label: String, detail: String, unit_token: String) -> String:
	var army: Dictionary = (_sighted_units.get(int(unit_token), {}) as Dictionary).duplicate() \
		if unit_token.is_valid_int() else {}
	if String(army.get(HudArmyVocab.SIGHTED_PEOPLE_KEY, "")) == "":
		var colon := raw_label.find(": ")
		army[HudArmyVocab.SIGHTED_PEOPLE_KEY] = raw_label.substr(0, colon) if colon != -1 else ""
	if not army.has("x"):
		army["x"] = int(_detail_token(detail, "x"))
		army["y"] = int(_detail_token(detail, "y"))
	return HudArmyVocab.raising_line(army)

## The text of `detail` after `start` up to `stop` (a name that may hold spaces), or "".
static func _detail_text_between(detail: String, start: String, stop: String) -> String:
	var from := detail.find(start)
	if from == -1:
		return ""
	from += start.length()
	var to := detail.find(stop, from)
	return detail.substr(from, to - from if to != -1 else -1).strip_edges()

## **A CAMP EVENT'S LABEL IS COMPOSED HERE**, in the viewer's own words and the SAME wording as the after-the-battle
## panel's headline ("You raided X" / "X was raided"), joined on the detail tokens exactly as `band_changed_hands` is: the
## band by `band=` (the roster's name, else the camp's name recovered from the sim's own sentence,
## `HudEventVocab.camp_name_of`, the resolver the panel reads too), the other people by `to=` on a lost row. Any other
## kind, and a row missing the tokens, keeps the label it was handed.
func _camp_event_label(kind: String, label: String, detail: String) -> String:
	if not HudEventVocab.CAMP_KINDS.has(kind):
		return label
	var side := _detail_token(detail, "side")
	var band_name := HudEventVocab.camp_name_of(String(_band_labels.get(_detail_token(detail, "band"), "")), label, side, kind)
	var other := _detail_token(detail, "to") if side == HudEventVocab.SIDE_LOST else ""
	var people := FactionMark.faction_name(int(other)) if other.is_valid_int() else ""
	var composed := HudEventVocab.camp_event_label(kind, side, band_name, people)
	return composed if composed != "" and band_name != "" else label

## **A PEOPLE NAMED BY A `from=` / `to=` TOKEN reads with its published name** — the sim-minted
## `faction_names` row, through `FactionMark.faction_name` (the ONE resolver; the viewer's own people
## included). Joined on the TOKEN exactly as `band=` is: the sim spells the people `Faction <id>` from
## the same id, and the prose is only searched for that span, never parsed for a number. A label that
## does not carry the span (a `band_changed_hands` line's `from=` is the viewer, said as "us") is
## left untouched.
func _swap_people_label(label: String, detail: String, token_key: String) -> String:
	var raw_id := _detail_token(detail, token_key)
	if not raw_id.is_valid_int():
		return label
	var faction := int(raw_id)
	return _swap_span(label, HudEventVocab.SIM_FACTION_LABEL_FORMAT % faction,
		FactionMark.faction_name(faction))

## One token's swap: replace the SIM's rendering of the band named by `token_key` with the client's
## own name for it. `label` unchanged when the token is absent, the roster does not know the id, or
## the two names already agree.
##
## **The swap is bounded at a DIGIT boundary**, or the sim's `Band 3` would also rewrite the `Band 3`
## inside `Band 30`. A plain `String.replace` is exactly that bug.
func _swap_band_label(label: String, detail: String, token_key: String,
		sim_format: String) -> String:
	var raw_id := _detail_token(detail, token_key)
	if raw_id == "" or not _band_labels.has(raw_id):
		return label
	var client_name := String(_band_labels[raw_id])
	# **AN EMPTY NAME NEVER SUBSTITUTES.** `HudBandLaborState.band_label_for_id` answers `""` for a
	# band the roster does not hold, and a fixture can publish one directly; swapping that in would
	# delete the band from the sentence and leave `… has grown` with no subject. The sim's own
	# `Band <id>` is a worse name than the roster's, and a strictly better one than nothing.
	if client_name == "":
		return label
	return _swap_span(label, sim_format % int(raw_id), client_name)

## Replace the first occurrence of `sim_name` in `label` with `client_name`, bounded at a DIGIT
## boundary so `Band 3` never rewrites the head of `Band 30` (nor `Faction 1` of `Faction 12`). Shared by
## the band and the people joins, so the boundary rule is written once.
func _swap_span(label: String, sim_name: String, client_name: String) -> String:
	if client_name == "" or client_name == sim_name:
		return label
	var at := label.find(sim_name)
	while at >= 0:
		var after := at + sim_name.length()
		if after >= label.length() or not label.substr(after, 1).is_valid_int():
			return label.substr(0, at) + client_name + label.substr(after)
		at = label.find(sim_name, at + 1)
	return label

## The value of one space-delimited `key=value` token in a detail string, or `""`. The same whole-
## fragment discipline `_detail_status_key` uses, for the same reason.
func _detail_token(detail: String, key: String) -> String:
	if detail == "":
		return ""
	var prefix := key + "="
	for token in detail.split(" ", false):
		if token.begins_with(prefix):
			return token.substr(prefix.length())
	return ""

func _row_tooltip(event: Dictionary) -> String:
	var parts: Array[String] = [_row_label(event)]
	var detail := detail_phrase(String(event["detail"]), String(event.get("kind", "")))
	if detail != "":
		parts.append(detail)
	parts.append("%s · %s" % [String(event["kind"]), String(event["rung"])])
	return "\n".join(parts)

func _render_log() -> void:
	if _log == null:
		return
	_log.visible = _expanded
	if not _expanded:
		return
	for child in _log_body.get_children():
		_log_body.remove_child(child)
		child.queue_free()
	var pool := _visible_events()
	var turns := _visible_turns(pool)
	var shown: int = mini(_log_window_turns, turns.size())
	for i in range(shown):
		var turn := turns[i]
		var group := _make_box("EventTurnGroup", LOG_TURN_GROUP_SEPARATION)
		group.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		group.add_child(_make_label(HudEventVocab.LOG_TURN_HEAD_FORMAT % turn,
			TURN_FONT_SIZE, LookStyle.QUIET))
		for event in pool:
			if int(event["tick"]) == turn:
				group.add_child(_make_event_row(event, _row_width()))
		_log_body.add_child(group)

	var exhausted := shown >= turns.size()
	_earlier_button.text = HudEventVocab.EARLIER_TURNS_EXHAUSTED_TEXT if exhausted \
		else HudEventVocab.EARLIER_TURNS_TEXT
	LookStyle.set_link_enabled(_earlier_button, not exhausted, HudEventVocab.EARLIER_TURNS_EXHAUSTED_TEXT)
	_retention_label.text = HudEventVocab.LOG_RETENTION_FORMAT % [
		shown, turns.size(), _retention_turns]

func _refresh_chips() -> void:
	for channel in _channel_chips:
		_apply_chip_state(_channel_chips[channel], bool(_channels.get(channel, true)))
	for rung in _detail_chips:
		_apply_chip_state(_detail_chips[rung], String(rung) == _detail_level)
	for count in _count_chips:
		_apply_chip_state(_count_chips[count], int(count) == _recent_count)

func _apply_chip_state(chip: Button, selected: bool) -> void:
	var box: StyleBox = StyleBoxEmpty.new()
	if selected:
		var wash := StyleBoxFlat.new()
		wash.bg_color = LookStyle.SELECTED_WASH
		box = wash
	for state in ["normal", "hover", "pressed", "hover_pressed"]:
		chip.add_theme_stylebox_override(state, box)
	for color_name in ["font_color", "font_hover_color", "font_pressed_color"]:
		chip.add_theme_color_override(color_name, LookStyle.INK if selected else LookStyle.QUIET)

# ---- handlers --------------------------------------------------------------

func _on_more_pressed() -> void:
	set_expanded(not _expanded)

func _on_earlier_pressed() -> void:
	_log_window_turns += LOG_WINDOW_TURNS
	_render_log()

func _on_channel_chip_pressed(channel: String) -> void:
	set_channel_enabled(channel, not bool(_channels.get(channel, true)))

func _on_detail_chip_pressed(rung: String) -> void:
	set_detail_level(rung)

func _on_count_chip_pressed(count: int) -> void:
	set_recent_count(count)

# ---- layout ----------------------------------------------------------------

## The collapsed block: its rows and the link under them, whatever they hold.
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
	var height := _block_height()
	if _expanded:
		height = minf(PAD_TOP + ROW_HEIGHT * 2.0 + LOG_HEIGHT + PAD_BOTTOM,
			_viewport_size().y * MAX_STRIP_HEIGHT_FRACTION)
	var box: StyleBox = StyleBoxEmpty.new()
	if _expanded:
		box = LookStyle.solid_panel()
		box.content_margin_left = 0.0
		box.content_margin_right = 0.0
		box.content_margin_bottom = PAD_BOTTOM
	box.content_margin_top = PAD_TOP
	_panel.add_theme_stylebox_override("panel", box)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP if _expanded else Control.MOUSE_FILTER_IGNORE
	# The open log scrolls itself; at its ends the wheel stops there too.
	_panel.mouse_force_pass_scroll_events = not _expanded
	_log.visible = _expanded
	_root.position = rect.position
	_root.size = Vector2(rect.size.x, height)
	_publish_height()

func _publish_height() -> void:
	var height := drawn_height()
	var glass := not _expanded
	if is_equal_approx(height, _published_height) and glass == _published_glass:
		return
	_published_height = height
	_published_glass = glass
	height_changed.emit(height, glass)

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
