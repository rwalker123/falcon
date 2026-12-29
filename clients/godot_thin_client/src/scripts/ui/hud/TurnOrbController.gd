class_name TurnOrbController
extends RefCounted

## Owns the TURN-ORB / ATTENTION / FORK cluster (HUD decomposition Phase 1b, docs/plan_hud_decomposition.md):
## the bottom-right turn orb's wiring, the narrative-fork panel (The Telling), and the attention-registry
## ASSEMBLY (three halves: the band/expedition rows fed in by HudLayer, the knowledge rows fed in the same
## way, and the snapshot-driven fork producer this controller owns outright). Built on the
## LegendController/FactionReadouts idiom — HudLayer holds one as `_turnorb`, keeps thin
## reflective delegators for the five methods Main reaches by reflection, and RELAYS this controller's own
## signals onto the HudLayer signals Main connects to (the controller never emits a HudLayer signal directly).
##
## Two seams to band/labor stay outside this controller: `HudLayer.update_band_alerts` FEEDS the band half
## here via `set_band_attention`, and the orb's "Jump →" band routing (`AttentionController.on_turn_orb_focus`)
## lives on that controller, reached through the relayed `focus_requested`. Holds PURE data + the orb node +
## the lazily-created fork panel; the
## controller is a RefCounted and cannot `add_child`, so it parents the fork panel into the `_host` node.

# --- The controller's OWN signals (HudLayer connects + relays each; see the class header) ---
# The player answered a fork — relayed to HudLayer.answer_fork_requested.
signal answer_fork_requested(payload: Dictionary)
# The fork card's narration should be read / stopped — relayed by HudLayer to the narrator.
signal narration_requested(lines: PackedStringArray)
signal narration_stopped
# The orb face advanced the turn (after catching the book up) — relayed to HudLayer.next_turn_requested(1).
signal advance_requested
## A chief-proposal button (Approve / Not now): `{action, band_id, faction, build_key}`.
signal proposal_action_requested(payload: Dictionary)
## A supply block's button (Logistics L1): the payload `SupplyController` built.
signal supply_action_requested(payload: Dictionary)
# An orb row's "Jump →" — HudLayer wires this to AttentionController.on_turn_orb_focus (the band-routing handler).
signal focus_requested(x: int, y: int, kind: String, subject: int)
# A "a people awaits your answer" orb row was activated -- relayed to HudLayer, which brings the
# receiving band's Dealings tab forward (`BandPanelController.focus_dealings`). The row is
# non-locating, so it reaches this controller through `panel_requested`, not a map jump.
signal dealings_focus_requested(band_id: int)
## A leader row's `Choose…` / `See` (#956): `LeaderController` knows what its subject is.
signal leader_row_requested(kind: String, subject: int)
## A gates row's `Open ▸`: that camp's gates card is wanted (relayed by `HudLayer` to the camp story).
signal gates_focus_requested(band_id: int)
## The `Open ▸` of an incoming ask's row: bring that dealing's card to the stage (`DealingAskController.bring_forward`).
signal ask_focus_requested(dealing_id: int)
## An answered CAMP row's `Change ▸` (`surface_id`, `subject`): relayed to `HudLayer`, which hands it to the camp story.
signal answer_change_requested(surface_id: String, subject: int)
## An answered CAMP row's "Call for help →" (`surface_id`, `subject`): relayed to `HudLayer`, which hands it to the camp story.
signal answer_help_requested(surface_id: String, subject: int)

# --- Collaborators (handed in by HudLayer) ---
var _turn_orb: TurnOrb = null
# The HUD CanvasLayer, so the RefCounted controller has a node to parent the fork panel into.
var _host: Node = null
var _telling: TellingPanel = null
## The knowledge screen, so a knowledge attention row can open it on the filter that matches the
## question the row asked. **Handed over AFTER construction** (`set_knowledge_panel`), not through
## `_init`: this controller is built in `_ready` well before `KnowledgePanelController` is, and a
## constructor argument would force one of the two to move for no reason but the wiring. The same
## late hand-over `_bandpanel.set_attention(_attention)` makes, for the same shape of reason.
var _knowledge: KnowledgePanelController = null
## The outfitting picker, for the loadout rows' `Open ▸` — which reaches **that row's own band**, the
## row carrying it as `HudAttentionVocab.ATTENTION_PANEL_SUBJECT`. The card's band switcher is the
## other way to a second window, for a player who never opened the popover.
var _loadout: StartingLoadoutController = null
## Where a client-side note goes. It was the retired left-dock command feed; it is
## `HudLayer.note_system_event` now (→ `system_note_requested` → the event dock's System channel),
## injected as a Callable because the panel is `Main`'s and neither this controller nor the HUD owns
## it. Injected rather than reached for through `_host`, which is a PARENTING host, not a back-ref.
var _note_sink: Callable

# --- Owned state (moved off HudLayer) ---
# The player faction's pending forks + stance axes, cached from the snapshot. `_band_attention` is the
# band/expedition half of the orb registry, cached so a fork arriving on its own delta can rebuild the
# registry WITHOUT re-running the band producers (set_attention is a full replace, and the band producers
# consume the losing-population diff, so re-invoking update_band_alerts would silently eat that alert).
var _pending_forks: Array = []
var _stance_axes: Array = []
var _band_attention: Array = []
## The KNOWLEDGE half of the registry (`docs/plan_knowledge_screen.md` §5), cached beside the band
## half and for the same reason: `set_attention` is a full replace, so a fork arriving on its own
## delta has to be able to rebuild the whole registry without re-running the other producers.
var _knowledge_attention: Array = []
## The EVENT half: crew hand-off and gathering rows, derived from the command-event stream. Its own
## half because `Main` ingests that stream AFTER `update_band_alerts`, so the rows exist only once
## `HudLayer.ingest_command_events` has run; pushed from there, they land the frame they arrive.
var _event_attention: Array = []
## The leaders half: one row per tribe or city whose leader only stands in (`LeaderController.needed_rows`).
var _leader_attention: Array = []
## The OUTFITTING half (issue #629) — its own half for `_knowledge_attention`'s reason: it is produced
## by a cluster whose ingest is not this controller's, so a snapshot that moves a window without
## moving the band alerts must still be able to replace it alone. **It carries ONE ROW PER BAND with
## an open window**, so it is no longer empty from turn two onward: a split opens one on the splinter
## on whatever turn it happens.
var _loadout_attention: Array = []
## The DEALINGS half (early diplomacy): one row per band with a pending item addressed to it. Its own
## half for `_loadout_attention`'s reason -- the `dealings` section moves on a command and on a turn
## without moving the band alerts -- and **the answer window is ONE turn**, so a row that waited for a
## `populations` frame to appear would be the row that arrived after the offer had lapsed.
var _dealing_attention: Array = []
# Beats already auto-opened this session, so a fork the player dismissed does not re-open on every
# subsequent snapshot. Keyed by beat_id.
var _auto_opened_forks: Dictionary = {}
var _fork_panel: NarrativeForkPanel = null
## The stage (`docs/plan_panel_stage.md`): the fork is a question it shows, queues or parks, and the waiting rows
## the orb carries are derived from it.
var _stage: StageController = null
## The camp story's answered rows, handed in whole (`set_camp_answered`); cleared by that controller on a turn change.
var _camp_answered: Array = []
## The battle panels the player has put away, as way-back rows (`BattleController.battle_rows_changed`): "Open ▸".
var _battle_rows: Array = []
## One blocking orb entry per camp whose gates question is unanswered (`set_gates_attention`).
var _gates_attention: Array = []
## The beat the stage is (or will be) showing the fork panel for.
var _stage_beat: String = ""
var _voice_medium_id: String = TellingPanel.MEDIUM_ORAL

func _init(turn_orb: TurnOrb, host: Node, telling: TellingPanel, note_sink: Callable) -> void:
	_turn_orb = turn_orb
	_host = host
	_telling = telling
	_note_sink = note_sink
	_connect_turn_orb()
	_ensure_fork_panel()

## Wire the turn orb: it re-emits the existing advance/jump signals, so the Main wiring
## (next_turn_requested / alert_focus_requested → MapView.focus_on_tile) is unchanged — the orb just
## replaces the old advance-turn button as their source.
func _connect_turn_orb() -> void:
	if _turn_orb == null:
		return
	if not _turn_orb.is_connected("focus_requested", Callable(self, "_on_turn_orb_focus")):
		_turn_orb.focus_requested.connect(_on_turn_orb_focus)
	if not _turn_orb.is_connected("advance_requested", Callable(self, "_on_turn_orb_advance")):
		_turn_orb.advance_requested.connect(_on_turn_orb_advance)
	if not _turn_orb.is_connected("proposal_action_requested", Callable(self, "_on_turn_orb_proposal_action")):
		_turn_orb.proposal_action_requested.connect(_on_turn_orb_proposal_action)
	if not _turn_orb.is_connected("panel_requested", Callable(self, "_on_turn_orb_panel_requested")):
		_turn_orb.panel_requested.connect(_on_turn_orb_panel_requested)
	if not _turn_orb.is_connected("supply_action_requested", Callable(self, "_on_turn_orb_supply_action")):
		_turn_orb.supply_action_requested.connect(_on_turn_orb_supply_action)
	if not _turn_orb.is_connected("answer_change_requested", Callable(self, "_on_answer_change_requested")):
		_turn_orb.answer_change_requested.connect(_on_answer_change_requested)
	if not _turn_orb.is_connected("answer_link_requested", Callable(self, "_on_answer_link_requested")):
		_turn_orb.answer_link_requested.connect(_on_answer_link_requested)

# ---- The Telling: the fork decision surface --------------------------------

## Build the narrative-fork panel once. It is parented into the HUD CanvasLayer (`_host`), NOT into
## `layout_root`: the panel is a modal overlay over the whole window, so it must not inset with the reserved
## docks the way the layout column does. Added last so it draws above every card. The controller is a
## RefCounted (no `add_child`), so the host node does the parenting.
func _ensure_fork_panel() -> void:
	if _fork_panel != null:
		return
	_fork_panel = NarrativeForkPanel.new()
	_fork_panel.name = "NarrativeForkPanel"
	_fork_panel.answer_selected.connect(_on_fork_answer_selected)
	_fork_panel.dismissed.connect(_on_fork_dismissed)
	_fork_panel.narration_requested.connect(
		func(text: String) -> void: narration_requested.emit(PackedStringArray([text])))
	_fork_panel.narration_stopped.connect(func() -> void: narration_stopped.emit())
	_host.add_child(_fork_panel)

## The stage, handed over by `HudLayer` right after construction (it is built first, so this is a plain hand-over).
func set_stage(stage: StageController) -> void:
	_stage = stage

## The strip's badge was pressed: open the orb's attention list (the waiting questions are rows in it).
func open_attention_list() -> void:
	if _turn_orb != null:
		_turn_orb.open_popover()

## The stage's held/waiting set changed: the waiting rows follow it.
func on_stage_changed() -> void:
	_push_attention()

## The battle panels' way-back rows (`{label, detail, kind, panel_subject, reopen}`).
func set_battle_rows(rows: Array) -> void:
	if _battle_rows == rows:
		return
	_battle_rows = rows
	_push_attention()

## The camps with an army at their gates and no answer yet: one BLOCKING row each, like the Telling fork's, so End Turn
## waits on them whether the card is on the stage, waiting or parked. Parking does not answer them.
func set_supply_attention(rows: Array) -> void:
	_supply_attention = rows
	_push_attention()

## The SUPPLY half (`SupplyController.attention_rows`): short bands and chiefs' open asks.
var _supply_attention: Array = []

func set_gates_attention(rows: Array) -> void:
	_gates_attention = rows
	_push_attention()

## The incoming asks' rows (`DealingAskController.attention_rows`): one per ask, `blocking` on its last turn, so End Turn
## waits on them whether the card is on the stage, waiting or put aside.
func set_ask_attention(rows: Array) -> void:
	_ask_attention = rows
	_push_attention()

var _ask_attention: Array = []

## The camp story's answered rows (the same `{label, detail, kind, panel_subject}` shape the fork's are).
func set_camp_answered(rows: Array) -> void:
	if _camp_answered == rows:
		return
	_camp_answered = rows
	_push_attention()

## Cache the PLAYER faction's pending forks and rebuild the orb registry.
##
## The caller only invokes this when the snapshot actually CARRIES the key (deltas omit an unchanged
## field), so this is never reached with "absent means cleared" semantics.
func update_pending_forks(forks_variant: Variant) -> void:
	_pending_forks = _faction_rows(forks_variant, "forks")
	_forget_gone_beats()
	_drop_resolved_fork()
	_push_attention()
	_maybe_auto_open_fork()

## A beat that left the wire is a beat that may be asked again: the once-per-beat latch only covers a beat still pending.
func _forget_gone_beats() -> void:
	var live := {}
	for fork_variant in _pending_forks:
		if fork_variant is Dictionary:
			live[String((fork_variant as Dictionary).get("beat_id", ""))] = true
	for beat in _auto_opened_forks.keys():
		if not live.has(beat):
			_auto_opened_forks.erase(beat)

## The turn resolved the fork the stage held or kept waiting (it is gone from the wire): off the stage with it.
func _drop_resolved_fork() -> void:
	if _stage_beat == "":
		return
	for fork_variant in _pending_forks:
		if fork_variant is Dictionary and String((fork_variant as Dictionary).get("beat_id", "")) == _stage_beat:
			return
	_stage_beat = ""
	var held := _stage.is_open(HudStageVocab.ID_FORK)
	_stage.withdraw(HudStageVocab.ID_FORK)
	if held:
		_fork_panel.close()

## Cache the PLAYER faction's stance axes — what the people's behaviour and their answers together say
## about who they are. Displayed by the fork panel; no other consumer yet.
func update_stance_axes(axes_variant: Variant) -> void:
	_stance_axes = _faction_rows(axes_variant, "axes")

## The player faction's narrator MEDIUM — oral saga → painted chronicle → written record.
##
## Follows the `sedentarization` ingest precedent exactly: a per-faction wire array, scanned for
## PLAYER_FACTION_ID. The caller only invokes this when the snapshot actually CARRIES the key (a delta
## omits an unchanged field), so absence means "unchanged" and never "cleared".
##
## Presentational only — it never selects different copy. Both narrative surfaces take it, so the panel's
## title/accent and the fork panel's header age together rather than drifting apart.
func update_voice_medium(medium_variant: Variant) -> void:
	if not (medium_variant is Array):
		return
	var medium_id := ""
	for entry_variant in (medium_variant as Array):
		if entry_variant is Dictionary and int((entry_variant as Dictionary).get("faction", -1)) == HudConst.PLAYER_FACTION_ID:
			medium_id = String((entry_variant as Dictionary).get("medium_id", ""))
			break
	_voice_medium_id = medium_id
	if _telling != null:
		_telling.set_voice_medium(medium_id)
	if _fork_panel != null:
		_fork_panel.set_voice_medium(medium_id)

## The narrator's medium id as last pushed (`oral` until the first snapshot names one) — the voice
## selector for the spoken narrator, which `HudLayer` reads back after each update.
func current_voice_medium() -> String:
	return _voice_medium_id

## Pull the player faction's nested child array out of a per-faction wire array
## (`[{faction, <key>: [...]}, …]`), the shape `discovered_sites`/`sedentarization` also use.
func _faction_rows(variant: Variant, key: String) -> Array:
	if not (variant is Array):
		return []
	for entry_variant in (variant as Array):
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		if int(entry.get("faction", -1)) != HudConst.PLAYER_FACTION_ID:
			continue
		var rows: Variant = entry.get(key, [])
		return rows if rows is Array else []
	return []

## Store the band/expedition half of the orb registry (assembled by HudLayer.update_band_alerts) and push
## the whole registry. This is the write half of the `_band_attention` seam; the two INTERNAL callers
## (`update_pending_forks`, `_on_fork_answer_selected`) call `_push_attention` directly.
func set_band_attention(attention: Array) -> void:
	_band_attention = attention
	_push_attention()

## Store the EVENT half (hand-offs, gatherings) and push the whole registry. Guarded on
## equality like the other event-sized halves: it is empty on most frames.
func set_leader_attention(rows: Array) -> void:
	if _leader_attention == rows:
		return
	_leader_attention = rows
	_push_attention()

func set_event_attention(attention: Array) -> void:
	if _event_attention == attention:
		return
	_event_attention = attention
	_push_attention()

## The band/expedition half as last stored — read by `HudLayer._after_pending_change`, which refreshes
## the idle rows in it when a pending edit moves the idle count between snapshots.
func band_attention() -> Array:
	return _band_attention

## Store the KNOWLEDGE half of the registry and push the whole thing — the `set_band_attention` seam,
## one field over.
##
## **IT IS A SEPARATE HALF BECAUSE OF WHEN ITS ROWS CAN BE BUILT, not for tidiness.** The band
## producers run inside `HudLayer.update_band_alerts`, BEFORE that method ingests the snapshot; the
## knowledge producer reads a roster that is only correct AFTER the screen's turn diff has rolled,
## thirty lines later — and on a delta carrying knowledge but no populations, `update_band_alerts`
## does not run at all. Folded into the band half they would have to be built at a moment that is
## wrong for one of the two; as its own half each is built where its own inputs are ready.
##
## **AND IT ONLY PUSHES WHEN THE ROWS ACTUALLY CHANGED, which is rarely.** A discovery finishes on a
## handful of turns in a campaign, so this half is EMPTY on nearly every snapshot — and re-pushing an
## unchanged half costs a deep copy of the band half, a re-sort and an orb redraw, on a seam that runs
## on every delta carrying populations, knowledge or catalogues. Unguarded, that is a SECOND full
## registry push per snapshot beside `set_band_attention`'s.
##
## **The cost showed up as a FLAKE, not as a number.** `band_panel_preview`'s queue drag gestures are
## bounded by a frame budget, and the extra push was enough to drop build orders the same harness
## never drops on `main` — measured across paired runs, since a gesture that lands 53px of the 56px
## it drives for reports as a mysterious intermittent failure rather than as a slowdown.
func set_knowledge_attention(attention: Array) -> void:
	if _knowledge_attention == attention:
		return
	_knowledge_attention = attention
	_push_attention()

## Store the OUTFITTING half and push the whole registry — `set_knowledge_attention`'s seam, one field
## over, guarded the same way and for the same measured reason. **The guard matters MORE now that
## every band can have a window**, not less: this half is empty on every turn nobody is outfitting,
## which is most of a campaign, and an unguarded push would cost a deep copy of the band half and an
## orb redraw on every snapshot of it.
func set_loadout_attention(attention: Array) -> void:
	if _loadout_attention == attention:
		return
	_loadout_attention = attention
	_push_attention()

## Store the DEALINGS half and push the whole registry -- `set_loadout_attention`'s seam, guarded the
## same way (empty on nearly every turn, so an unguarded push would cost a deep copy and an orb redraw).
func set_dealing_attention(attention: Array) -> void:
	if _dealing_attention == attention:
		return
	_dealing_attention = attention
	_push_attention()

## The knowledge screen, handed over once `HudLayer` has built it. See `_knowledge`.
func set_knowledge_panel(knowledge: KnowledgePanelController) -> void:
	_knowledge = knowledge

## The opening-loadout picker, handed over once `HudLayer` has built it — the panel the loadout row's
## `Open ▸` brings back.
func set_starting_loadout_panel(loadout: StartingLoadoutController) -> void:
	_loadout = loadout

## Forward the authoritative snapshot turn to the orb, so HudLayer.update_overlay's fan-out no longer
## touches the orb node directly.
func set_turn(turn: int) -> void:
	if _turn_orb != null:
		_turn_orb.set_turn(turn)

## The orb registry = the cached band/expedition producers + the cached knowledge producer + the fork
## producer, pushed as ONE replace. `TurnOrb.set_attention` replaces wholesale, so every half must fold
## in here rather than call it separately — a second call would wipe every row the others produced.
func _push_attention() -> void:
	if _turn_orb == null:
		return
	var attention: Array = _band_attention.duplicate(true)
	attention.append_array(_event_attention)
	attention.append_array(_leader_attention)
	attention.append_array(_knowledge_attention)
	attention.append_array(_loadout_attention)
	attention.append_array(_dealing_attention)
	attention.append_array(_ask_attention)
	attention.append_array(_supply_attention)
	attention.append_array(_pending_fork_attention())
	attention.append_array(_gates_blocking_attention())
	attention.append_array(_waiting_attention())
	_turn_orb.set_attention(attention)
	_turn_orb.set_answered(_answered_rows())

## Is this pending fork answered? The sim keeps an answered fork in `pending_forks` until the turn resolves, with
## `answered_choice` naming the choice on record (`""` = unanswered).
static func _is_answered(fork: Dictionary) -> bool:
	return String(fork.get("answered_choice", "")) != ""

## Producer 6 — a narrative fork awaiting an answer. One row per UNANSWERED pending fork, `blocking` so the orb
## disables its `Advance ▸` footer (the client-side end-turn gate; the server never blocks). An answered fork is
## not a row here: it is an answered row (`_answered_rows`), which neither counts nor blocks.
func _pending_fork_attention() -> Array:
	var rows: Array = []
	var register := NarrativeForkPanel.load_voice_register()
	for fork_variant in _pending_forks:
		if not (fork_variant is Dictionary) or _is_answered(fork_variant):
			continue
		var fork: Dictionary = fork_variant
		rows.append({
			"kind": HudAttentionVocab.ATTENTION_KIND_DECISION,
			"severity": HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL,
			"blocking": true,
			"label": HudAttentionVocab.ATTENTION_DECISION_LABEL,
			"detail": _fork_row_detail(fork, register),
			"x": HudAttentionVocab.ATTENTION_NON_LOCATING, "y": HudAttentionVocab.ATTENTION_NON_LOCATING,
		})
	return rows

## Producer 7 -- a camp with an army at its gates that the player has not answered: `blocking`, so the orb's `Advance ▸`
## is disabled (the fork's gate). Its `Open ▸` brings the gates card forward.
func _gates_blocking_attention() -> Array:
	var rows: Array = []
	for gate in _gates_attention:
		rows.append({
			"kind": HudAttentionVocab.waiting_kind(HudStageVocab.ID_CAMP_GATES),
			"severity": HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL,
			"blocking": true,
			"label": String(gate["label"]),
			"detail": String(gate["detail"]),
			HudAttentionVocab.ATTENTION_PANEL_SUBJECT: int(gate["subject"]),
			"x": HudAttentionVocab.ATTENTION_NON_LOCATING, "y": HudAttentionVocab.ATTENTION_NON_LOCATING,
		})
	return rows

## A row for each question the stage holds back (the camp warning, At the gates, the battle panel): `Open ▸` takes the
## stage. The fork is not repeated here -- it has its own `decision` row.
func _waiting_attention() -> Array:
	var rows: Array = []
	if _stage == null:
		return rows
	for waiting in _stage.waiting():
		var id := String(waiting["id"])
		if id == HudStageVocab.ID_FORK or id == HudStageVocab.ID_CAMP_GATES or HudStageVocab.is_ask_surface(id):
			continue
		rows.append({
			"kind": HudAttentionVocab.waiting_kind(id),
			"severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
			"label": String(waiting["title"]),
			"detail": HudAttentionVocab.ATTENTION_WAITING_DETAIL,
			"x": HudAttentionVocab.ATTENTION_NON_LOCATING, "y": HudAttentionVocab.ATTENTION_NON_LOCATING,
		})
	return rows

## The answered rows: the answered forks, then the camp story's. Not entries -- see `TurnOrb.set_answered`.
func _answered_rows() -> Array:
	var rows: Array = []
	var register := NarrativeForkPanel.load_voice_register()
	for fork_variant in _pending_forks:
		if not (fork_variant is Dictionary) or not _is_answered(fork_variant):
			continue
		var fork: Dictionary = fork_variant
		rows.append({
			"kind": HudAttentionVocab.ATTENTION_KIND_ANSWERED_DECISION,
			"label": HudAttentionVocab.ATTENTION_DECISION_LABEL,
			"detail": _choice_label(fork, String(fork.get("answered_choice", "")), register),
		})
	rows.append_array(_camp_answered)
	rows.append_array(_battle_rows)
	return rows

## The words of the choice `choice_id` on `fork`, in the player's register.
func _choice_label(fork: Dictionary, choice_id: String, register: String) -> String:
	for choice_variant in fork.get("choices", []):
		if choice_variant is Dictionary and String((choice_variant as Dictionary).get("choice_id", "")) == choice_id:
			return NarrativeForkPanel.text_in_register((choice_variant as Dictionary).get("label", []), register)
	return choice_id

## The orb row's one-line taste of the question. The narration is a paragraph and orb rows CLIP, so it is
## truncated here on purpose — the full telling is the panel's job.
func _fork_row_detail(fork: Dictionary, register: String) -> String:
	var narration := NarrativeForkPanel.text_in_register(fork.get("narration", []), register)
	if narration.length() <= HudAttentionVocab.ATTENTION_DECISION_DETAIL_MAX_CHARS:
		return narration
	return narration.substr(0, HudAttentionVocab.ATTENTION_DECISION_DETAIL_MAX_CHARS).strip_edges() + HudAttentionVocab.ATTENTION_DECISION_DETAIL_ELLIPSIS

var _battle_caption: PanelContainer = null
var _battle_caption_text := ""

## The End-turn control's caption while a camp has an army at its gates ("End turn · battle at <camp>"); `""` clears it.
func set_battle_caption(text: String) -> void:
	if _battle_caption_text == text:
		return
	_battle_caption_text = text
	_refresh_battle_caption()

func battle_caption() -> Control:
	return _battle_caption

func _refresh_battle_caption() -> void:
	if _battle_caption_text == "":
		if _battle_caption != null:
			_battle_caption.visible = false
		return
	if _battle_caption == null:
		_battle_caption = PanelContainer.new()
		_battle_caption.name = "BattleCaption"
		_battle_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var label := Label.new()
		label.name = "Text"
		label.add_theme_font_size_override("font_size", HudCampStoryVocab.CHIP_FONT_SIZE)
		label.add_theme_color_override("font_color", HudStyle.DANGER)
		_battle_caption.add_child(label)
		var box := StyleBoxFlat.new()
		box.bg_color = HudStyle.PANEL_SOLID
		box.border_color = HudStyle.DANGER
		box.set_border_width_all(1)
		box.set_corner_radius_all(HudCampStoryVocab.CHIP_RADIUS)
		box.content_margin_left = HudCampStoryVocab.CHIP_PAD_X
		box.content_margin_right = HudCampStoryVocab.CHIP_PAD_X
		box.content_margin_top = HudCampStoryVocab.CHIP_PAD_Y
		box.content_margin_bottom = HudCampStoryVocab.CHIP_PAD_Y
		_battle_caption.add_theme_stylebox_override("panel", box)
		_battle_caption.z_index = HudCampStoryVocab.CHIP_Z
		_host.add_child(_battle_caption)
		_battle_caption.resized.connect(_place_battle_caption)
		_turn_orb.resized.connect(_place_battle_caption)
		_turn_orb.item_rect_changed.connect(_place_battle_caption)
		_turn_orb.get_viewport().size_changed.connect(_place_battle_caption)
	(_battle_caption.get_node("Text") as Label).text = _battle_caption_text
	_battle_caption.visible = true
	_battle_caption.reset_size()
	_place_battle_caption()
	# The orb's own layout may not have settled the frame the chip is first shown on.
	_place_battle_caption.call_deferred()

## The chip sits to the orb disc's LEFT, vertically centred on it, from the orb's live rect so it follows a resize,
## an interface-scale change or the orb moving. The orb's popover opens ABOVE the disc, so the left side is clear.
func _place_battle_caption() -> void:
	if _battle_caption == null or _turn_orb == null or not _battle_caption.visible:
		return
	var orb := _turn_orb.orb_rect()
	var size := _battle_caption.get_combined_minimum_size()
	_battle_caption.global_position = Vector2(
		orb.position.x - HudCampStoryVocab.CHIP_ORB_GAP - size.x,
		orb.position.y + (orb.size.y - size.y) * 0.5)

## Open the panel automatically the FIRST time a fork appears — an identity-defining moment should not
## wait behind a click. Tracked by beat_id so a dismissed fork does not re-open every snapshot.
func _maybe_auto_open_fork() -> void:
	var fork := _first_unanswered_fork()
	if fork.is_empty():
		return
	var beat_id := String(fork.get("beat_id", ""))
	if beat_id == "" or _auto_opened_forks.has(beat_id):
		return
	_auto_opened_forks[beat_id] = true
	_ask_fork(fork)

func _first_unanswered_fork() -> Dictionary:
	for fork_variant in _pending_forks:
		if fork_variant is Dictionary and not _is_answered(fork_variant):
			return fork_variant
	return {}

func _first_answered_fork() -> Dictionary:
	for fork_variant in _pending_forks:
		if fork_variant is Dictionary and _is_answered(fork_variant):
			return fork_variant
	return {}

## The game asks the question: it takes the stage when the stage is empty and WAITS (an orb row, the strip's badge)
## when it is not.
func _ask_fork(fork: Dictionary) -> void:
	_ensure_fork_panel()
	_stage_beat = String(fork.get("beat_id", ""))
	_stage.ask(HudStageVocab.ID_FORK, _fork_panel, HudStageVocab.TITLE_FORK, _present_fork,
		_fork_panel.close)

func _present_fork() -> void:
	for fork_variant in _pending_forks:
		if fork_variant is Dictionary and String((fork_variant as Dictionary).get("beat_id", "")) == _stage_beat:
			_fork_panel.show_fork(fork_variant)
			return

## An orb row (or the badge) asked for the fork: it takes the stage now.
func _open_fork_panel(fork: Dictionary) -> void:
	if fork.is_empty():
		return
	_ensure_fork_panel()
	if _stage.is_open(HudStageVocab.ID_FORK):
		_stage_beat = String(fork.get("beat_id", ""))
		_stage.bring_forward(HudStageVocab.ID_FORK)
		_present_fork()
		return
	_ask_fork(fork)
	if not _stage.is_open(HudStageVocab.ID_FORK):
		_stage.take(HudStageVocab.ID_FORK)

## The fork panel's own `✕`: "not now", the question goes back to the orb's list unanswered.
func _on_fork_dismissed() -> void:
	_stage.not_now(HudStageVocab.ID_FORK)

## A non-locating orb row was activated. The orb reports only the KIND; this controller owns which panel a
## kind opens, so a future non-locating producer needs no orb change.
##
## **A KIND WITH NO BRANCH HERE RENDERS AN AFFORDANCE THAT DOES NOTHING** — the row still wears
## `Open ▸` if `HudAttentionVocab.ATTENTION_KINDS_WITH_A_PANEL` lists it, and pressing it reaches this
## method and falls off the end. So the two lists are one decision made twice, and adding a
## non-locating producer means both.
##
## **THE KNOWLEDGE ROW OPENS ITS SCREEN ON `New this turn`** — the list holding the discovery it just
## named. A row that opened on whatever filter the player last set would make them hunt for it.
func _on_turn_orb_panel_requested(kind: String, subject: int) -> void:
	if kind == HudAttentionVocab.ATTENTION_KIND_DECISION:
		_open_fork_panel(_first_unanswered_fork())
		return
	if kind == HudAttentionVocab.waiting_kind(HudStageVocab.ID_CAMP_GATES) and subject != TurnOrb.PANEL_SUBJECT_NONE:
		gates_focus_requested.emit(subject)
		return
	if HudAttentionVocab.is_waiting_kind(kind):
		_stage.bring_forward(HudAttentionVocab.waiting_surface(kind))
		return
	if HudLeaderVocab.ORB_KINDS.has(kind):
		leader_row_requested.emit(kind, subject)
		return
	if kind == HudAskVocab.ATTENTION_KIND:
		ask_focus_requested.emit(subject)
		return
	if kind == HudDealingsVocab.ATTENTION_KIND_DEALING:
		# The row's own band, carried as its panel subject: the dealing is addressed to ONE band and
		# its Dealings tab is where it is answered.
		dealings_focus_requested.emit(subject)
		return
	if kind == HudAttentionVocab.ATTENTION_KIND_OPENING_LOADOUT \
			or kind == HudAttentionVocab.ATTENTION_KIND_LOADOUT_KIT_SHORT:
		if _loadout != null:
			# ⛔ **THE ROW'S OWN BAND, not whichever the card is showing.** Every band has an
			# outfitting window of its own, so a press that ignored the subject would answer the
			# wrong row — and with two rows reading alike, invisibly. `open_band` declines a band
			# with no open window, and a `0` subject (a producer that named none) falls through to
			# the plain open, which is what every other panel kind wants.
			if subject != TurnOrb.PANEL_SUBJECT_NONE:
				_loadout.open_band(subject)
			else:
				_loadout.open()
		return
	if _knowledge == null:
		return
	if kind == HudAttentionVocab.ATTENTION_KIND_KNOWLEDGE_LEARNED:
		_knowledge.open_on_filter(HudKnowledgeVocab.FILTER_NEW)

## The player answered (or changed their answer). The sim keeps the fork -- and its `answered_choice` -- until the turn
## resolves, so the local cache is updated in place (so the orb's gate lifts and the answered row appears at once) and
## the next snapshot is authoritative. The card leaves the stage; a re-answer sends the command again.
func _on_fork_answer_selected(payload: Dictionary) -> void:
	var beat_id := String(payload.get("beat_id", ""))
	var choice_id := String(payload.get("choice_id", ""))
	if beat_id == "" or choice_id == "":
		return
	for fork_variant in _pending_forks:
		if fork_variant is Dictionary and String((fork_variant as Dictionary).get("beat_id", "")) == beat_id:
			(fork_variant as Dictionary)["answered_choice"] = choice_id
	_stage.withdraw(HudStageVocab.ID_FORK)
	_push_attention()
	emit_signal("answer_fork_requested", {
		"faction": HudConst.PLAYER_FACTION_ID,
		"beat_id": beat_id,
		"choice_id": choice_id,
	})

func _on_answer_link_requested(kind: String, subject: int) -> void:
	if HudAttentionVocab.is_answered_camp_kind(kind):
		answer_help_requested.emit(HudAttentionVocab.answered_camp_surface(kind), subject)

## An answered row's `Change ▸`: the fork reopens on the stage with the answer on record outlined.
func _on_answer_change_requested(kind: String, subject: int) -> void:
	if kind == HudAttentionVocab.ATTENTION_KIND_ANSWERED_DECISION:
		_open_fork_panel(_first_answered_fork())
		return
	if HudAttentionVocab.is_answered_camp_kind(kind):
		answer_change_requested.emit(HudAttentionVocab.answered_camp_surface(kind), subject)

## Is a fork holding the turn? Read by the Inspector-path advance note (the dev toolbar and autoplay are
## deliberately NOT gated — see docs/plan_the_telling.md).
func has_pending_fork() -> bool:
	return not _first_unanswered_fork().is_empty()

## The dev toolbar / autoplay advanced past an unanswered fork. Not a gate — a RECEIPT: the server will
## expire the fork to its defer branch, which is a real narrative outcome, so a developer who skipped the
## question must be able to see that they did. Routed through the same note sink every other
## client-side note takes, which lands it on the event dock's System channel.
func note_unanswered_fork() -> void:
	_note_sink.call(HudAttentionVocab.UNANSWERED_FORK_LABEL, HudAttentionVocab.UNANSWERED_FORK_DETAIL)

## An orb row's "Jump →". The band routing stays on HudLayer (`_on_turn_orb_focus` reaches into band/labor
## helpers), so the controller just re-emits its own `focus_requested`, which HudLayer relays into that
## retained handler.
func _on_turn_orb_focus(x: int, y: int, kind: String, subject: int) -> void:
	emit_signal("focus_requested", x, y, kind, subject)

func _on_turn_orb_supply_action(payload: Dictionary) -> void:
	supply_action_requested.emit(payload)

func _on_turn_orb_proposal_action(payload: Dictionary) -> void:
	proposal_action_requested.emit(payload)

func _on_turn_orb_advance() -> void:
	# Advancing the turn is "catch me up": reveal the newest telling so a player who moves on isn't left
	# parked on an old page (mid-turn beats only mark the book unread — see TellingPanel.reveal_newest).
	if _telling != null:
		_telling.reveal_newest()
	emit_signal("advance_requested")
