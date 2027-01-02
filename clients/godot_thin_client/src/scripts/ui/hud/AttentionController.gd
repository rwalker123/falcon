class_name AttentionController
extends RefCounted

## THE BAND/EXPEDITION ATTENTION PRODUCERS + THEIR JUMP ROUTING (HUD decomposition,
## docs/plan_hud_decomposition.md).
##
## WHAT THIS IS — and the domain split with `TurnOrbController`. The turn orb's attention registry is
## assembled from several halves. `TurnOrbController` owns the orb WIDGET, the snapshot-driven fork
## producer, and the registry ASSEMBLY (`set_band_attention` / `_push_attention` fold the band half +
## the event half (`event_attention`, pushed from `ingest_command_events`) + the fork half into ONE `TurnOrb.set_attention` and severity-sort). This controller owns the OTHER
## half: PRODUCING the band/expedition attention rows, and ROUTING their "Jump →". `HudLayer.update_band_alerts`
## builds the array through `build_band_attention` and hands it to `_turnorb.set_band_attention(...)`.
##
## THE ATTENTION BUILD MUST RUN BEFORE INGEST — a read-before-write on the previous sizes. Producer 2
## (losing-population) compares each band's current `size` to `_band_labor.prev_band_sizes()`, which
## `_band_labor.ingest_snapshot_bands(...)` OVERWRITES for next turn. So `build_band_attention` runs the
## PURE producers only and reads the pre-ingest `prev_band_sizes`; `update_band_alerts` calls it BEFORE
## it ingests. `build_band_attention` deliberately does NOT ingest — that stays on `HudLayer`.
##
## THE INJECTION SURFACE IS ONE CALLABLE — `_herd_label_for_id` (the pen/expedition rows name a herd by
## species). It stays on `HudLayer` because resolving a herd id reads THREE collaborators (the roster,
## the current selection, and the snapshot herd list), so it cannot fold onto `HudBandLaborState`.
## Reached through the typed adapter below rather than called raw: `Callable.call` returns `Variant`,
## which trips warnings-as-errors. `HudBandLaborState.labor_assignments_of` is a public `static func`, so
## the pen producers call it as a class-name static (exactly how `DetailFormat` reaches it) — no injection.
##
## IT EMITS ITS OWN `alert_focus_requested`; `HudLayer` RELAYS it (the `TurnOrbController` pattern — the
## controller never emits a HudLayer signal). The direct `_bandpanel.select_expedition` /
## `focus_labor_source` calls in `on_turn_orb_focus` stay direct (the controller holds `_bandpanel`).

signal alert_focus_requested(x: int, y: int)

## Sort key for an unworked rung whose source reports NO neglect grace (`has_neglect_grace == false`
## — nothing at risk). It must sort BEHIND every real countdown, and it cannot be the honest `0`,
## which is the wire's "the penalty is biting NOW" and therefore the most urgent value there is. A
## deliberately unreachable turn count rather than `INT_MAX`, so the number reads as what it means.
const NEGLECT_GRACE_ABSENT_SORT := 9999

# --- Collaborators handed in by HudLayer (the SAME instances it holds) ---
# The digested per-snapshot player world: `prev_band_sizes` (Producer 2), `player_bands` (the pen jump),
# `player_expeditions` (the awaiting jump), and `find_world_herd` (the pen producers).
var _band_labor: HudBandLaborState = null
# The Band/City panel — the orb's expedition/pen jumps reuse its own focus paths.
var _bandpanel: BandPanelController = null
## The battle controller's seams, handed in by `HudLayer` (`set_battle_hooks`): `holds(id) -> bool` and `reopen(id) -> bool`. Unset = no fight is held.
var _battle_holds := Callable()
var _battle_reopen := Callable()
## `Callable(camp band id) -> {id, x, y}` (or `{}`): the held battle at a camp and its hex, for the victory-order row.
var _battle_of_camp := Callable()
## The snapshot's `army.occupations`: the viewer's own rows are the war parties waiting on their victory order.
var _occupations: Array = []

# --- The one retained HudLayer helper, injected as a Callable (see the class header) ---
var _herd_label_for_id_fn: Callable

## **THE BUILD HAND-OFFS THIS TURN** (`docs/plan_standing_upkeep.md` §2.3) — `{label, carried}` rows
## ingested off the command-event stream, held until the turn moves on.
##
## **THEY ARE HELD, not read straight out of the events, because the two arrive on different
## dispatches.** `Main` feeds `command_events` and `populations` separately and the attention array is
## rebuilt from the populations pass, so a producer that read the event array would answer empty on
## every frame but the one the events landed on — and the rows would flicker away mid-turn, which is
## exactly when the player is deciding what to do with those hands.
var _handoffs: Array[Dictionary] = []

## This turn's `gathering_held` rows (label + detail), under the same tick/seq filters as `_handoffs`
## and cleared on the same turn change.
var _gatherings: Array[Dictionary] = []

## The turn `_handoffs` describes. A hand-off is news about ONE turn, so the list is dropped whole
## when the turn changes rather than accumulating a session's worth of finished builds.
var _handoff_turn: int = -1

## **THE `seq`s ALREADY TAKEN FOR `_handoff_turn`** — the de-duplication set, dropped with the rows it
## describes. One frame is not one delivery of a row: a mid-tick RECAPTURE delta re-ships every event
## appended since the turn's baseline, so the same hand-off arrives twice inside one turn and would
## otherwise be announced twice.
##
## Keyed on the sim's own monotonic `seq` and nothing else — a signature over label+detail would
## silently collapse two bands that finished the same rung with the same crew size on the same tile.
var _handoff_seqs: Dictionary = {}

## **THE LEADERS THAT EMERGED THIS TURN** (#859) -- `{band_id, kind, name}`, ingested off the same
## command stream and held under the SAME rules as `_handoffs`: windowed on the event's own `tick`,
## de-duplicated on `seq` (the set above -- `seq` is global, so one set serves both), dropped whole
## when the turn changes. ONE per band. After a load there is no event for an old chief, so no row.
var _leaders: Array[Dictionary] = []
var _risen_leaders: Array[int] = []
var _risen_rows: Callable = Callable()
## The turn's life news (#956): who grew old, and the bands whose leader died of old age or suddenly (`{band_id, name, next_name}`).
var _old_leaders: Array[int] = []
var _dead_leaders: Array[Dictionary] = []
var _life_rows: Callable = Callable()

func _init(band_labor: HudBandLaborState, bandpanel: BandPanelController,
        herd_label_for_id: Callable) -> void:
    _band_labor = band_labor
    _bandpanel = bandpanel
    _herd_label_for_id_fn = herd_label_for_id

## A friendlier label for a herd id. Retained on HudLayer, which resolves it from the roster, the
## current selection AND the snapshot herd list. Typed adapter: `Callable.call` returns `Variant`.
func _herd_label_for_id(herd_id: String) -> String:
    return String(_herd_label_for_id_fn.call(herd_id))

## Build the band/expedition attention array for THIS snapshot — Producers 1–5, in the exact append
## order the old `update_band_alerts` loop produced. `player_bands` / `player_expeditions` are the
## already-split rosters; this runs BEFORE `HudBandLaborState.ingest_snapshot_bands`, so Producer 2
## still reads the pre-ingest `prev_band_sizes` (the load-bearing ordering — see the class header).
## MUST NOT ingest; that stays in `update_band_alerts`.
##
## A row NAMES its band through `HudFormat.band_name`, the client's one naming rule, so the orb, the
## picker and the map all say the same word for one band. It used to number `player_bands` positions
## here instead, which is the counting this arc removed (issue #615).
## **EVERY ENTRY NAMES ITS `owner`**, the entity the alert is ABOUT — the band for the five band-scoped
## producers, the party for the awaiting-orders one. The turn orb never needed it (it renders one flat
## list and jumps by `x`/`y`), but the faction page's Work and Parties tabs GROUP by it, and an alert
## that cannot say whose it is cannot be put on a row.
##
## **`x`/`y` is NOT a substitute and must not be used as one.** Two bands can stand on one tile, and a
## starving pen's coordinates are deliberately the HERD's rather than the keeper's — so locating an
## alert and attributing it are different questions with different answers.
##
## The UNDER-KEPT-RUNG producer stamps no owner, and that is a fact about the sim rather than an
## omission: a patch is owned by the FACTION (`patch.owner == PLAYER_FACTION_ID`), never by a band, so
## there is no band whose row it could sit on. `OWNER_NONE` is what it reads as.
const OWNER_NONE := -1

## The two tokens a hand-off event is recognized by, on the sim's own `status=... action=...` detail
## line (`systems::labor`'s completion pass). Matched structurally rather than by the label's words,
## because the label is a sentence written for the player and the detail is the contract.
const HANDOFF_ACTION_TOKEN := "action=build_complete"

const HANDOFF_STATUS_CARRIED := "status=carried_to_upkeep"

const HANDOFF_STATUS_FREED := "status=freed"

## The event's own turn, and the sim's own monotonic sequence — two fields the decoder inserts on every
## command event (`native/src/dict/campaign.rs`) and the two this producer filters on.
const HANDOFF_TICK_KEY := "tick"

const HANDOFF_SEQ_KEY := "seq"

## The band an event is about — the decoder's top-level `band` key (`0` / `HudConst.NO_BAND_ID` when it
## is about none). A `gathering_held` event carries the gathering band's durable id here.
const EVENT_BAND_KEY := "band"

## **A ROW THE SIM NEVER SEQUENCED.** `seq` is ONE-BASED, so `0` is the FlatBuffers default and means
## the row never went through `CommandEventLog::push`. There is nothing to de-duplicate on, so such a
## row is admitted rather than dropped — the same reading `EventDockPanel` gives it, minus that panel's
## signature fallback, because the tick filter above already bounds this producer to ONE turn's events.
const HANDOFF_SEQ_UNSEQUENCED := 0

## The tick of an event that states none. Below every real turn, so an unstamped row can never match
## the current one — which is the honest answer: this producer announces THIS turn's hand-offs, and a
## row that will not say which turn it belongs to is not evidence about this one.
const HANDOFF_TICK_NONE := -1

## **A RESOLUTION EVENT IS STAMPED ONE TURN BEHIND THE FRAME THAT CARRIES IT.** The sim pushes the
## events of a turn's resolution (a gathering in `TurnStage::Visibility`, a build hand-off in the
## Population stage) with the `SimulationTick` it holds BEFORE it advances, and `advance_tick` runs in
## `TurnStage::Snapshot` right before the snapshot is captured, whose header turn is the post-advance
## value. So an event raised by resolving turn N rides the frame whose turn is N + 1 and says `tick == N`.
## Filtering on `tick == turn` matched nothing live (the harness stamped `tick == turn`, which is why it
## passed). The turn a row must name is `turn - RESOLUTION_TICK_LAG`.
const RESOLUTION_TICK_LAG := 1

## The turn's events that say why people were lost: `died` (its `cause=`), a hunt that cost lives (`hunt_danger`: `killed=<k> wounded=<w> band=<id> species=<s>`, the species last and possibly several words).
const EVENT_KIND_DIED := "died"
const EVENT_KIND_HUNT_DANGER := "hunt_danger"
const EVENT_TOKEN_CAUSE := "cause="
const EVENT_TOKEN_COUNT := "count="
const EVENT_TOKEN_SPECIES := "species="
## The turn a drop was seen on, by band entity: `{turn, from}`.
var _shrunk: Dictionary = {}
## This turn's deaths by band id and cause (old age left out), the species whose hunt cost lives.
var _deaths: Dictionary = {}
var _hunt_deaths: Dictionary = {}   # band id -> species of a hunt that cost it lives
## **INGEST THE TURN'S BUILD HAND-OFFS** (`docs/plan_standing_upkeep.md` §2.3) — the completions whose
## crew moved, off the same `command_events` array the Telling and the event dock read.
##
## **THE SIM'S OWN SENTENCE IS KEPT VERBATIM.** It knows which rung finished, how many hands moved and
## where they went (*"3 of your cultivate crew stay on (31, 18) to keep it"*); recomposing it here
## would be a second description of one event, and the two would drift.
##
## The `status=` token is what separates the two outcomes: `carried_to_upkeep` means those hands are
## now paying the rung's keeping, `freed` means they are idle. Anything else on the stream is not a
## hand-off and is left to the surfaces that own it.
##
## **THE FRAME IS NOT THE FILTER — THE EVENT'S OWN `tick` IS.** `command_events` is per-frame HISTORY
## and the array's SHAPE varies by frame kind: a delta carries the rows appended since the client's
## cursor, and a **full snapshot carries the whole retained ring** — up to
## `command_events_retention_turns` of them, so an initial connect or a resync after a dropped delta
## re-delivers every hand-off of the last twenty turns. Taking the array as "what happened this turn"
## re-dated all of them to now and flooded the orb with builds the player finished long ago. So a row
## joins `_handoffs` only if its own `tick` IS the turn just RESOLVED (`_handoff_turn -
## RESOLUTION_TICK_LAG`, see that constant: the sim stamps resolution events before it advances the
## tick, so they ride the NEXT frame); the backfill still reaches the surfaces
## that want history (the Telling, the event dock) and reaches this one as nothing at all, which is
## correct — a hand-off is a decision about hands that moved THIS turn.
##
## **AND ONE TURN'S ROWS CAN ARRIVE TWICE, so the `seq` set is the other half.** A mid-tick recapture
## delta re-ships every row since the turn baseline, which passes the tick filter by construction; the
## sim's monotonic `seq` is what says *this is the same row again*. The two filters answer different
## questions (WHICH TURN vs SEEN ALREADY) and neither substitutes for the other.
func ingest_command_events(events_variant: Variant, turn: int) -> void:
    if not (events_variant is Array):
        return
    if turn != _handoff_turn:
        _handoffs.clear()
        _gatherings.clear()
        _leaders.clear()
        _risen_leaders.clear()
        _old_leaders.clear()
        _dead_leaders.clear()
        _deaths.clear()
        _hunt_deaths.clear()
        _handoff_seqs.clear()
        _handoff_turn = turn
    for entry_variant in events_variant:
        if not (entry_variant is Dictionary):
            continue
        var entry: Dictionary = entry_variant
        var detail := String(entry.get("detail", ""))
        if [EVENT_KIND_DIED, EVENT_KIND_HUNT_DANGER].has(String(entry.get("kind", ""))):
            _ingest_loss_event(entry, detail)
            continue
        if String(entry.get("kind", "")) == HudAttentionVocab.GATHERING_EVENT_KIND:
            if int(entry.get(HANDOFF_TICK_KEY, HANDOFF_TICK_NONE)) != _handoff_turn - RESOLUTION_TICK_LAG:
                continue
            var gather_seq := int(entry.get(HANDOFF_SEQ_KEY, HANDOFF_SEQ_UNSEQUENCED))
            if gather_seq != HANDOFF_SEQ_UNSEQUENCED:
                if _handoff_seqs.has(gather_seq):
                    continue
                _handoff_seqs[gather_seq] = true
            _gatherings.append({
                "label": String(entry.get("label", "")).strip_edges(),
                "detail": detail.strip_edges(),
                "band_id": int(entry.get(EVENT_BAND_KEY, HudConst.NO_BAND_ID)),
            })
            continue
        if String(entry.get("kind", "")) == HudAttentionVocab.LEADER_EVENT_KIND:
            _ingest_leader_event(entry, detail)
            continue
        if String(entry.get("kind", "")) == HudLeaderVocab.EVENT_ROSE:
            _ingest_risen_event(entry, detail)
            continue
        if String(entry.get("kind", "")) == HudLeaderVocab.EVENT_OLD:
            _ingest_old_event(entry, detail)
            continue
        if String(entry.get("kind", "")) == HudLeaderVocab.EVENT_DIED:
            _ingest_natural_death_event(entry, detail)
            continue
        if not detail.contains(HANDOFF_ACTION_TOKEN):
            continue
        var carried := detail.contains(HANDOFF_STATUS_CARRIED)
        if not carried and not detail.contains(HANDOFF_STATUS_FREED):
            continue
        if int(entry.get(HANDOFF_TICK_KEY, HANDOFF_TICK_NONE)) != _handoff_turn - RESOLUTION_TICK_LAG:
            continue
        var seq := int(entry.get(HANDOFF_SEQ_KEY, HANDOFF_SEQ_UNSEQUENCED))
        if seq != HANDOFF_SEQ_UNSEQUENCED:
            if _handoff_seqs.has(seq):
                continue
            _handoff_seqs[seq] = true
        _handoffs.append({
            "label": String(entry.get("label", "")).strip_edges(),
            "carried": carried,
        })

## The alert for a source another people holds against us, at `at`.
func _held_row(row: Dictionary, at: Vector2i) -> Dictionary:
    var source: Dictionary = row.get("source", {})
    # A herd walks, so its hex does not name it: its id does, or who holds it and what they hold.
    var about := ""
    if int(source.get("kind", HudWarnVocab.SOURCE_NONE)) == HudWarnVocab.SOURCE_HERD:
        about = String(source.get("herd_id", ""))
        if about == "":
            about = HudAttentionVocab.ATTENTION_ABOUT_HELD_FORMAT % [int(row.get("holder", -1)),
                HudWarnVocab.source_noun(source)]
    return {
        "kind": HudWarnVocab.ATTENTION_KIND_HELD,
        "owner": int(row.get("unit", 0)),
        "severity": HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL,
        "label": HudWarnVocab.ORB_HELD_FORMAT % FactionMark.faction_name(int(row.get("holder", -1))),
        "detail": HudWarnVocab.source_words(source),
        "x": at.x, "y": at.y,
        HudAttentionVocab.ATTENTION_ABOUT: about,
    }

## Where the band a gathering MET is, resolved when the event half is pushed (never cached): the
## player's own roster first (a same-people gathering), then the foreign bands in sight this frame
## (`band_entry_for_id` covers both), then the connections section's remembered `last_seen` tile for
## that `subject_band_id`. Anything unresolved is the non-locating sentinel.
func _met_band_tile(band_id: int) -> Vector2i:
    var unresolved := Vector2i(HudAttentionVocab.ATTENTION_NON_LOCATING, HudAttentionVocab.ATTENTION_NON_LOCATING)
    if band_id == HudConst.NO_BAND_ID:
        return unresolved
    var band := _band_labor.band_entry_for_id(band_id)
    if not band.is_empty():
        return Vector2i(int(band.get("current_x", unresolved.x)), int(band.get("current_y", unresolved.y)))
    for tie_variant in _band_labor.connections():
        if not (tie_variant is Dictionary):
            continue
        var tie: Dictionary = tie_variant
        if int(tie.get("subject_band_id", HudConst.NO_BAND_ID)) == band_id:
            return Vector2i(int(tie.get("last_seen_x", unresolved.x)), int(tie.get("last_seen_y", unresolved.y)))
    for known_variant in _band_labor.known_foreign_bands():
        var known: Dictionary = known_variant
        if int(known["band_id"]) == band_id:
            return known["tile"]
    return unresolved

## Turn-orb items for the gatherings held this turn (#698). They locate the band the gathering MET
## (`_met_band_tile`), else are non-locating; the sim's own sentence is the row's detail.
func _gathering_attention() -> Array:
    var items: Array = []
    for i in _gatherings.size():
        var gathering: Dictionary = _gatherings[i]
        if i >= HudAttentionVocab.ATTENTION_HANDOFF_MAX_ROWS:
            break
        var label := String(gathering["label"])
        # Locates the gathering band like the idle-workers row does (its tile, plain recenter through
        # `on_turn_orb_focus`); a band the roster no longer holds leaves the row non-locating.
        var x := HudAttentionVocab.ATTENTION_NON_LOCATING
        var y := HudAttentionVocab.ATTENTION_NON_LOCATING
        # The sentence states the place (`at (4, 7).`); the band it names stands in where it does not.
        var tile := EventWords.detail_hex(String(gathering["detail"]))
        if tile.x < 0:
            tile = _met_band_tile(int(gathering["band_id"]))
        x = tile.x
        y = tile.y
        items.append({
            "kind": HudAttentionVocab.ATTENTION_KIND_GATHERING,
            "severity": HudAttentionVocab.ATTENTION_SEVERITY_INFO,
            "label": label if label != "" else HudAttentionVocab.ATTENTION_GATHERING_LABEL,
            "detail": String(gathering["detail"]),
            "x": x, "y": y,
        })
    return items

## Hold one `leader_emerged` event for the turn (#859). The tick filter and the `seq` de-dup are the
## hand-off's, for the same reasons (a full snapshot re-ships the whole ring; a recapture delta
## re-ships the turn). A row carrying a faction must be the player's. The kind and name come off the
## detail (`kind=chief name=Ash`); a band is held once.
func _ingest_leader_event(entry: Dictionary, detail: String) -> void:
    if int(entry.get(HANDOFF_TICK_KEY, HANDOFF_TICK_NONE)) != _handoff_turn - RESOLUTION_TICK_LAG:
        return
    if entry.has("faction") and int(entry["faction"]) != HudConst.PLAYER_FACTION_ID:
        return
    var band_id := int(entry.get("band", HudConst.NO_BAND_ID))
    if band_id == HudConst.NO_BAND_ID:
        return
    var seq := int(entry.get(HANDOFF_SEQ_KEY, HANDOFF_SEQ_UNSEQUENCED))
    if seq != HANDOFF_SEQ_UNSEQUENCED:
        if _handoff_seqs.has(seq):
            return
        _handoff_seqs[seq] = true
    for held in _leaders:
        if int(held["band_id"]) == band_id:
            return
    var kind := HudAttentionVocab.LEADER_KIND_CHIEF
    var kind_at := detail.find(HudAttentionVocab.LEADER_DETAIL_KIND_TOKEN)
    if kind_at >= 0:
        var kind_word := detail.substr(
            kind_at + HudAttentionVocab.LEADER_DETAIL_KIND_TOKEN.length()).get_slice(" ", 0)
        if kind_word == HudAttentionVocab.LEADER_DETAIL_KIND_COUNCIL:
            kind = HudAttentionVocab.LEADER_KIND_COUNCIL
    var leader_name := ""
    var name_at := detail.find(HudAttentionVocab.LEADER_DETAIL_NAME_TOKEN)
    if name_at >= 0:
        leader_name = detail.substr(
            name_at + HudAttentionVocab.LEADER_DETAIL_NAME_TOKEN.length()).strip_edges()
    _leaders.append({"band_id": band_id, "kind": kind, "name": leader_name})

## Hold the leader id of one `leader_rose` for the turn (#956). The words come from the leader's own row, which
## `LeaderController` holds.
func _ingest_risen_event(entry: Dictionary, detail: String) -> void:
    var id := _new_leader_news(entry, detail)
    if id != HudLeaderVocab.NO_LEADER and not _risen_leaders.has(id):
        _risen_leaders.append(id)

func _ingest_old_event(entry: Dictionary, detail: String) -> void:
    var id := _new_leader_news(entry, detail)
    if id != HudLeaderVocab.NO_LEADER and not _old_leaders.has(id):
        _old_leaders.append(id)

## One of this turn's events that says why people were lost, under the tick filter and `seq` de-dup the rows above use.
func _ingest_loss_event(entry: Dictionary, detail: String) -> void:
    if int(entry.get(HANDOFF_TICK_KEY, HANDOFF_TICK_NONE)) != _handoff_turn - RESOLUTION_TICK_LAG:
        return
    var seq := int(entry.get(HANDOFF_SEQ_KEY, HANDOFF_SEQ_UNSEQUENCED))
    if seq != HANDOFF_SEQ_UNSEQUENCED:
        if _handoff_seqs.has(seq):
            return
        _handoff_seqs[seq] = true
    match String(entry.get("kind", "")):
        EVENT_KIND_DIED:
            var cause := _token_of(detail, EVENT_TOKEN_CAUSE)
            if cause == HudAttentionVocab.DEATH_CAUSE_AGE or cause == "":
                return
            var band_id := int(entry.get(EVENT_BAND_KEY, HudConst.NO_BAND_ID))
            var by_cause: Dictionary = _deaths.get(band_id, {})
            by_cause[cause] = int(by_cause.get(cause, 0)) + maxi(int(_token_of(detail, EVENT_TOKEN_COUNT)), 1)
            _deaths[band_id] = by_cause
        EVENT_KIND_HUNT_DANGER:
            # The event names its band (`band=`, as `died` does); one with none is about nobody and counts for nobody.
            var hunter_band := int(entry.get(EVENT_BAND_KEY, HudConst.NO_BAND_ID))
            if hunter_band != HudConst.NO_BAND_ID:
                _hunt_deaths[hunter_band] = detail.substr(maxi(detail.find(EVENT_TOKEN_SPECIES), 0) + EVENT_TOKEN_SPECIES.length()).strip_edges()

## The value of a `key=` token in an event's detail, `""` when absent.
static func _token_of(detail: String, key: String) -> String:
    for token in detail.split(" ", false):
        if token.begins_with(key):
            return token.trim_prefix(key)
    return ""

## Only a band's death of old age, or a sudden one, has a row: a tribe's and a unit's empty posts have their own.
func _ingest_natural_death_event(entry: Dictionary, detail: String) -> void:
    var tokens := detail.split(" ", false)
    var natural := [HudLeaderVocab.EVENT_CAUSE_AGE, HudLeaderVocab.EVENT_CAUSE_SUDDEN].any(
        func(cause: String) -> bool: return tokens.has("%s=%s" % [HudLeaderVocab.EVENT_CAUSE_KEY, cause]))
    if not natural \
            or not tokens.has("%s=%s" % [HudLeaderVocab.EVENT_POST_KEY, HudLeaderVocab.EVENT_POST_BAND]):
        return
    if _new_leader_news(entry, detail) == HudLeaderVocab.NO_LEADER:
        return
    var band_id := HudConst.NO_BAND_ID
    for token in tokens:
        if token.begins_with(HudLeaderVocab.EVENT_BAND_TOKEN):
            band_id = int(token.trim_prefix(HudLeaderVocab.EVENT_BAND_TOKEN))
    var name_at := detail.find(HudLeaderVocab.EVENT_NAME_TOKEN)
    var next_at := detail.find(HudLeaderVocab.EVENT_NEXT_NAME_TOKEN)
    if name_at < 0:
        return
    var from := name_at + HudLeaderVocab.EVENT_NAME_TOKEN.length()
    var to := detail.length()
    for token in HudLeaderVocab.EVENT_NAME_ENDS:
        var at := detail.find(token, from)
        if at >= 0:
            to = mini(to, at)
    _dead_leaders.append({"band_id": band_id, "name": detail.substr(from, to - from),
        "next_name": "" if next_at < 0 else detail.substr(next_at + HudLeaderVocab.EVENT_NEXT_NAME_TOKEN.length())})

## The `leader=` id of one of this turn's own leader lines, under the tick filter and `seq` de-dup the rows above
## use; `NO_LEADER` for anything else or a line already seen.
func _new_leader_news(entry: Dictionary, detail: String) -> int:
    if int(entry.get(HANDOFF_TICK_KEY, HANDOFF_TICK_NONE)) != _handoff_turn - RESOLUTION_TICK_LAG:
        return HudLeaderVocab.NO_LEADER
    if entry.has("faction") and int(entry["faction"]) != HudConst.PLAYER_FACTION_ID:
        return HudLeaderVocab.NO_LEADER
    var at := detail.find(HudLeaderVocab.EVENT_LEADER_TOKEN)
    if at < 0:
        return HudLeaderVocab.NO_LEADER
    var seq := int(entry.get(HANDOFF_SEQ_KEY, HANDOFF_SEQ_UNSEQUENCED))
    if seq != HANDOFF_SEQ_UNSEQUENCED:
        if _handoff_seqs.has(seq):
            return HudLeaderVocab.NO_LEADER
        _handoff_seqs[seq] = true
    return int(detail.substr(at + HudLeaderVocab.EVENT_LEADER_TOKEN.length()).get_slice(" ", 0))

## `Callable(old_ids, deaths) -> Array`: the orb rows for the turn's life news.
func set_life_rows_provider(provider: Callable) -> void:
    _life_rows = provider

## `Callable(leader_ids) -> Array`: the orb rows for leaders who joined the pool this turn.
func set_risen_rows_provider(provider: Callable) -> void:
    _risen_rows = provider

## Turn-orb items for the bands that gained a leader this turn (#859). `info` news, located on the
## band's CURRENT tile (so it wears `Jump →`). The band is found in THIS snapshot's roster; a band
## not in it (not ours, or gone) raises nothing. When the event named no leader, the band's own
## cohort (`leader_kind` / `leader_name`) supplies the kind and name.
func _leader_emerged_attention(player_bands: Array) -> Array:
    var items: Array = []
    for held in _leaders:
        for band_variant in player_bands:
            if not (band_variant is Dictionary):
                continue
            var band: Dictionary = band_variant
            if int(band.get("band_id", HudConst.NO_BAND_ID)) != int(held["band_id"]):
                continue
            var kind := int(held["kind"])
            var leader_name := String(held["name"])
            if leader_name == "":
                leader_name = String(band.get("leader_name", ""))
                kind = int(band.get("leader_kind", kind))
            var council := kind == HudAttentionVocab.LEADER_KIND_COUNCIL
            var band_name := HudFormat.band_name(band)
            items.append({
                "kind": HudAttentionVocab.ATTENTION_KIND_LEADER_EMERGED,
                "owner": int(band.get("entity", OWNER_NONE)),
                "severity": HudAttentionVocab.ATTENTION_SEVERITY_INFO,
                "label": (HudAttentionVocab.ATTENTION_LEADER_COUNCIL_LABEL_FORMAT if council
                    else HudAttentionVocab.ATTENTION_LEADER_CHIEF_LABEL_FORMAT) % band_name,
                "detail": (HudAttentionVocab.ATTENTION_LEADER_COUNCIL_DETAIL_FORMAT if council
                    else HudAttentionVocab.ATTENTION_LEADER_CHIEF_DETAIL_FORMAT) % leader_name,
                "x": int(band.get("current_x", -1)), "y": int(band.get("current_y", -1)),
            })
            break
    return items

## Turn-orb items for the builds that finished this turn and moved their crew (Producer 8) — the
## next-turn attention half of §2.3's *"either way it is announced"*.
##
## **NON-LOCATING** (`x < 0`): the event names its source in words and carries no coordinates, so the
## row reads `Open` rather than promising a jump it would have to guess. Capped like the awaiting
## rows, for the same off-screen-popover reason.
func _crew_handoff_attention() -> Array:
    var items: Array = []
    for i in _handoffs.size():
        var handoff: Dictionary = _handoffs[i]
        if i >= HudAttentionVocab.ATTENTION_HANDOFF_MAX_ROWS:
            items.append({
                "kind": HudAttentionVocab.ATTENTION_KIND_CREW_HANDOFF,
                "severity": HudAttentionVocab.ATTENTION_SEVERITY_INFO,
                "label": HudAttentionVocab.ATTENTION_HANDOFF_OVERFLOW_LABEL_FORMAT % (
                    _handoffs.size() - i),
                "detail": HudAttentionVocab.ATTENTION_HANDOFF_OVERFLOW_DETAIL,
                "x": HudAttentionVocab.ATTENTION_NON_LOCATING,
                "y": HudAttentionVocab.ATTENTION_NON_LOCATING,
            })
            break
        items.append({
            "kind": HudAttentionVocab.ATTENTION_KIND_CREW_HANDOFF,
            "severity": HudAttentionVocab.ATTENTION_SEVERITY_INFO,
            "label": String(handoff["label"]),
            "detail": HudAttentionVocab.ATTENTION_HANDOFF_DETAIL_CARRIED \
                if bool(handoff["carried"]) \
                else HudAttentionVocab.ATTENTION_HANDOFF_DETAIL_FREED,
            "x": HudAttentionVocab.ATTENTION_NON_LOCATING,
            "y": HudAttentionVocab.ATTENTION_NON_LOCATING,
        })
    return items

## **THE KNOWLEDGE SCREEN'S PRODUCER — A DISCOVERY FINISHED THIS TURN**
## (`docs/plan_knowledge_screen.md` §5), over the flattened roster the screen itself draws
## (`KnowledgePanelController.nodes`).
##
## **IT IS A `static func` AND TAKES NO COLLABORATOR, WHICH IS WHAT PUTS IT OUTSIDE THE ORDERING
## HAZARD.** Every other producer here is a method because it reads the band/labor model; this one
## reads nothing but the list handed to it, so it cannot be run against a model that has not caught
## up. `HudLayer._refresh_knowledge_readouts` is the per-snapshot caller, and it rolls the screen's
## turn diff on the line above — see that method for why the two must not be separated. (The world
## boundary pushes this too, over a diff that has just been dropped rather than rolled.)
##
## NON-LOCATING and `info`: nothing is wrong — a track finished, which is the good news — so it sorts
## below every real problem, the `crew_handoff` argument exactly.
##
## > ### ⛔ THE UNSPENT BACKLOG IS NOT A SECOND PRODUCER HERE, AND THAT IS A DECISION
## >
## > §5 asked for one — an aggregate `"N discoveries unspent"` row — and it was built, rendered and
## > then cut. **THE ORB IS FOR EVENTS AND LOSSES IN PROGRESS; AN UNSPENT DISCOVERY IS A STANDING
## > CONDITION**, so its row never went away and the orb never returned to the calm all-clear pulse.
## > A permanently-lit attention hub teaches the player to stop looking at it, which costs more than
## > the nudge is worth — and the nudge already has a home: §1 gave the unspent count to the action
## > bar's PIP, which is mounted on all three of the Band/City panel's layouts including the
## > collapsed rail. The row was the same fact on a second surface, and the surface that could least
## > afford it.
## >
## > The player has also already been told: the discovery was announced HERE the turn it landed.
## >
## > `turn_orb.gd` asserts the ABSENCE — a faction sitting on four unspent discoveries raises no orb
## > row at all — so re-adding one fails a test rather than quietly restoring the lit orb.
static func knowledge_attention(nodes: Array) -> Array:
    var items: Array = []
    # ONE ROW PER TRACK COMPLETED THIS TURN, read off the roster's own `new_this_turn` rather than off
    # the raw diff: the roster applies the "new implies KNOWN" conjunction, and taking the flag off the
    # same nodes the columns draw is what stops the orb naming a discovery the screen's `New this turn`
    # pill does not count.
    for node_variant in nodes:
        if not (node_variant is Dictionary):
            continue
        var node: Dictionary = node_variant
        if not KnowledgeRoster.matches(node, HudKnowledgeVocab.FILTER_NEW):
            continue
        items.append({
            "kind": HudAttentionVocab.ATTENTION_KIND_KNOWLEDGE_LEARNED,
            "severity": HudAttentionVocab.ATTENTION_SEVERITY_INFO,
            "label": HudAttentionVocab.ATTENTION_KNOWLEDGE_LEARNED_LABEL_FORMAT % String(
                node.get(HudKnowledgeVocab.NODE_LABEL, "")),
            "detail": HudAttentionVocab.ATTENTION_KNOWLEDGE_LEARNED_DETAIL,
            "x": HudAttentionVocab.ATTENTION_NON_LOCATING,
            "y": HudAttentionVocab.ATTENTION_NON_LOCATING,
        })
    return items

## Producer 3's row for one band, or `{}` when nobody is idle. Its own function because the orb must be
## able to refresh JUST these rows when a pending edit moves `people_idle` between snapshots
## (`refresh_idle_rows`) without re-running producers that read pre-ingest state.
func _idle_workers_row(entry: Dictionary) -> Dictionary:
    var idle_workers := _band_labor.people_idle(entry)
    if idle_workers <= 0:
        return {}
    var row := {
        "kind": HudAttentionVocab.ATTENTION_KIND_IDLE_WORKERS,
        "owner": int(entry.get("entity", -1)),
        "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
        "label": HudAttentionVocab.IDLE_HAND_LABEL_ONE if idle_workers == 1 \
			else HudAttentionVocab.IDLE_HANDS_LABEL_FORMAT % idle_workers,
        "detail": HudFormat.band_name(entry),
        "x": int(entry.get("current_x", -1)), "y": int(entry.get("current_y", -1)),
        HudAttentionVocab.ATTENTION_MEMBER: {"entity": int(entry.get("entity", -1)),
            "name": HudFormat.band_name(entry), "ward": TribeRoster.is_ward(entry), "free": idle_workers},
    }
    # **THE CHIEF'S PROPOSAL RIDES THIS ENTRY** — the sim's sentence as published, never composed here.
    var block := _proposal_block_of(entry)
    if not block.is_empty():
        row[HudAttentionVocab.ATTENTION_PROPOSAL] = block
    return row

## The band's first published chief row that is (`advice` true) or is not the land warning, `{}` when none.
## The warning rides BEHIND the build offer on the wire, so a build offer is read past it.
func _chief_row_where(entry: Dictionary, advice: bool) -> Dictionary:
    var proposals: Array = entry.get(HudAttentionVocab.CHIEF_PROPOSALS_KEY, [])
    for row in proposals:
        if not (row is Dictionary):
            continue
        var is_advice := String((row as Dictionary).get(HudAttentionVocab.PROPOSAL_TRIGGER_KEY, "")) \
            == HudAttentionVocab.PROPOSAL_TRIGGER_LAND_SHORTFALL
        if is_advice == advice:
            return row
    return {}

## The chief's land warning as an entry of its own, `{}` while he has none out. Independent of the idle /
## falling / low-yield chain: it is advice beside whatever offer that chain carries, not another offer.
func _land_shortfall_row(entry: Dictionary) -> Dictionary:
    var advice := _chief_row_where(entry, true)
    if advice.is_empty():
        return {}
    return {
        "kind": HudAttentionVocab.ATTENTION_KIND_LAND_SHORTFALL,
        "owner": int(entry.get("entity", -1)),
        "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
        "label": HudAttentionVocab.ATTENTION_LAND_SHORTFALL_LABEL_FORMAT % HudFormat.band_name(entry),
        "detail": HudAttentionVocab.ATTENTION_LAND_SHORTFALL_DETAIL,
        "x": int(entry.get("current_x", -1)), "y": int(entry.get("current_y", -1)),
        HudAttentionVocab.ATTENTION_PROPOSAL: {
            HudAttentionVocab.PROPOSAL_ADVICE_KEY: true,
            HudAttentionVocab.PROPOSAL_BUILD_KEY: String(advice.get(HudAttentionVocab.PROPOSAL_BUILD_KEY, "")),
            HudAttentionVocab.PROPOSAL_FEEDABLE_KEY: int(advice.get(HudAttentionVocab.PROPOSAL_FEEDABLE_KEY, 0)),
            HudAttentionVocab.PROPOSAL_MOUTHS_KEY: int(advice.get(HudAttentionVocab.PROPOSAL_MOUTHS_KEY, 0)),
            HudAttentionVocab.PROPOSAL_ESCALATION_KEY: 0,
            HudAttentionVocab.PROPOSAL_BAND_ID: int(entry.get("band_id", HudConst.NO_BAND_ID)),
            HudAttentionVocab.PROPOSAL_FACTION: int(entry.get("faction", HudConst.PLAYER_FACTION_ID)),
        },
    }

## The orb's proposal block for a band's published proposal, `{}` when it has none.
func _proposal_block_of(entry: Dictionary) -> Dictionary:
    var proposal := _chief_row_where(entry, false)
    if proposal.is_empty():
        return {}
    return {
        HudAttentionVocab.PROPOSAL_PHRASE_KEY: String(proposal.get(HudAttentionVocab.PROPOSAL_PHRASE_KEY, "")),
        HudAttentionVocab.PROPOSAL_GAIN_KEY: float(proposal.get(HudAttentionVocab.PROPOSAL_GAIN_KEY, 0.0)),
        HudAttentionVocab.PROPOSAL_LIKE_KEY: HudAttentionVocab.like_of(proposal),
        HudAttentionVocab.PROPOSAL_FREE_KEY: _band_labor.people_idle(entry),
        HudAttentionVocab.PROPOSAL_HANDS_KEY: int(entry.get("working_age", 0)),
        HudAttentionVocab.PROPOSAL_TEXT_KEY: String(proposal.get(HudAttentionVocab.PROPOSAL_TEXT_KEY, "")),
        HudAttentionVocab.PROPOSAL_BUILD_KEY: String(proposal.get(HudAttentionVocab.PROPOSAL_BUILD_KEY, "")),
        HudAttentionVocab.PROPOSAL_ESCALATION_KEY: int(proposal.get(HudAttentionVocab.PROPOSAL_ESCALATION_KEY, 0)),
        HudAttentionVocab.PROPOSAL_TRIGGER_KEY: String(proposal.get(HudAttentionVocab.PROPOSAL_TRIGGER_KEY, "")),
        HudAttentionVocab.PROPOSAL_BAND_ID: int(entry.get("band_id", HudConst.NO_BAND_ID)),
        HudAttentionVocab.PROPOSAL_FACTION: int(entry.get("faction", HudConst.PLAYER_FACTION_ID)),
    }

## **ONE ORB ROW PER TRIBE WHOSE LEADER HAS A PROPOSAL OUT** (`.claude/rules/client/tribe-panel.md`). The sim
## publishes `tribe_proposal` on every member, so the row is read off the tribe's FIRST member and keyed by
## `tribe_id` - three members never make three rows. Styled like the band chief's proposal row (the sim's
## sentence as published, `Approve` / `Not now` beneath it) but its block carries the tribe flag, so the
## answer leaves as `tribe_proposal ...` and never as `approve_proposal`. Locating: the proposal names a tile.
func tribe_proposal_attention(player_bands: Array) -> Array:
    var rows: Array = []
    var seen: Dictionary = {}
    for band_variant in player_bands:
        if not (band_variant is Dictionary) or not TribeRoster.is_member(band_variant):
            continue
        var tribe_id := TribeRoster.tribe_id_of(band_variant)
        if seen.has(tribe_id):
            continue
        seen[tribe_id] = true
        var members := TribeRoster.members(player_bands, tribe_id)
        var first := TribeRoster.address_band(members)
        var proposal: Variant = first.get(HudTribeVocab.KEY_PROPOSAL, {})
        if not (proposal is Dictionary) or String((proposal as Dictionary).get(HudTribeVocab.PROPOSAL_KEY, "")) == "":
            continue
        var tribe_name := TribeRoster.city_title(String(first.get(HudTribeVocab.KEY_CITY_NAME, ""))) \
            if TribeRoster.is_ward(first) else String(first.get(HudTribeVocab.KEY_TRIBE_NAME, ""))
        var tile_x := int((proposal as Dictionary).get(HudTribeVocab.PROPOSAL_TILE_X, -1))
        var tile_y := int((proposal as Dictionary).get(HudTribeVocab.PROPOSAL_TILE_Y, -1))
        var storehouse := HudAttentionVocab.is_storehouse_key(String((proposal as Dictionary).get(HudTribeVocab.PROPOSAL_KEY, "")))
        rows.append({
            "kind": HudAttentionVocab.ATTENTION_KIND_STOREHOUSE if storehouse else HudTribeVocab.ORB_KIND,
            "owner": int(first.get("entity", -1)),
            "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
            "label": HudTribeVocab.ORB_LABEL_FORMAT % [String((proposal as Dictionary)[HudTribeVocab.PROPOSAL_TITLE]), tribe_name],
            "detail": String((proposal as Dictionary)[HudTribeVocab.PROPOSAL_PURPOSE]),
            "x": tile_x, "y": tile_y,
            HudAttentionVocab.ATTENTION_PROPOSAL: {
                HudAttentionVocab.PROPOSAL_TEXT_KEY: String((proposal as Dictionary)[HudTribeVocab.PROPOSAL_TEXT]),
                HudAttentionVocab.PROPOSAL_PHRASE_KEY: String((proposal as Dictionary)[HudTribeVocab.PROPOSAL_TITLE]),
                HudAttentionVocab.PROPOSAL_BUILD_KEY: String((proposal as Dictionary).get(HudTribeVocab.PROPOSAL_KEY, "")),
                HudAttentionVocab.PROPOSAL_ESCALATION_KEY: 0,
                HudAttentionVocab.PROPOSAL_TRIGGER_KEY: "",
                HudAttentionVocab.PROPOSAL_BAND_ID: int(first.get("band_id", HudConst.NO_BAND_ID)),
                HudAttentionVocab.PROPOSAL_FACTION: int(first.get("faction", HudConst.PLAYER_FACTION_ID)),
                HudTribeVocab.ORB_PROPOSAL_TRIBE_FLAG: true,
            },
        })
    return rows

## **ONE ORB ROW PER BAND THAT HAS BEEN OFFERED THE CITY** (#865, `docs/plan_city_from_tribe.md` §1): a band of the
## city's people that is linked and stays put carries `city_join_offer` once its clock has run the offer turns.
## The row reads `Greyfen can join Reedwater` with one **Join now** button (`city_join`) and the line `joins in N turns
## unless it moves`; there is no Not now, because moving the band is the only way to say no. It locates the band.
func city_join_attention(player_bands: Array) -> Array:
    var rows: Array = []
    for band_variant in player_bands:
        if not (band_variant is Dictionary):
            continue
        var band: Dictionary = band_variant
        if bool(band.get("is_expedition", false)) or TribeRoster.is_ward(band) \
                or not bool(band.get(HudTribeVocab.KEY_CITY_JOIN_OFFER, false)):
            continue
        var left := int(band.get(HudTribeVocab.KEY_CITY_JOIN_TURNS_LEFT, 0))
        var label := HudTribeVocab.JOIN_OFFER_LABEL_FORMAT % [HudFormat.band_name(band),
            TribeRoster.city_title(String(band.get(HudTribeVocab.KEY_CITY_JOIN_TARGET_NAME, "")))]
        rows.append({
            "kind": HudTribeVocab.ORB_JOIN_KIND,
            "owner": int(band.get("entity", -1)),
            "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
            "label": label,
            "detail": HudTribeVocab.JOIN_OFFER_DETAIL,
            "x": int(band.get("current_x", -1)), "y": int(band.get("current_y", -1)),
            HudAttentionVocab.ATTENTION_PROPOSAL: {
                HudAttentionVocab.PROPOSAL_TEXT_KEY: HudFormat.join_clock_text(left),
                HudAttentionVocab.PROPOSAL_BUILD_KEY: "",
                HudAttentionVocab.PROPOSAL_ESCALATION_KEY: 0,
                HudAttentionVocab.PROPOSAL_TRIGGER_KEY: "",
                HudAttentionVocab.PROPOSAL_BAND_ID: int(band.get("band_id", HudConst.NO_BAND_ID)),
                HudAttentionVocab.PROPOSAL_FACTION: int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
                HudTribeVocab.ORB_JOIN_FLAG: true,
            },
        })
    return rows

## The row a FALLING-FOOD proposal rides, `{}` unless the band's published proposal was raised by falling
## food. The server prefers the idle wording when hands are idle, and the idle row (which then carries
## the proposal) wins here too, so one proposal is never offered on two rows.
## Producer: a band under the low-morale line. `member` is what folds several into one need.
func _low_morale_row(entry: Dictionary) -> Dictionary:
    var morale := float(entry.get("morale", 1.0))
    if morale >= BandFoodStatus.critical_morale():
        return {}
    var output := roundi(float(entry.get("output_multiplier", SourceForecast.OUTPUT_FULL))
        * HudConst.PROGRESS_PERCENT_SCALE)
    var left := int(entry.get("last_emigrated", 0))
    return {
        "kind": HudAttentionVocab.ATTENTION_KIND_LOW_MORALE,
        "owner": int(entry.get("entity", OWNER_NONE)),
        "severity": HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL,
        "label": HudAttentionVocab.LOW_MORALE_LABEL_FORMAT % HudFormat.band_name(entry),
        "detail": HudAttentionVocab.LOW_MORALE_DETAIL_FORMAT % output,
        "x": int(entry.get("current_x", -1)), "y": int(entry.get("current_y", -1)),
        HudAttentionVocab.ATTENTION_MEMBER: {"entity": int(entry.get("entity", OWNER_NONE)),
            "name": HudFormat.band_name(entry), "ward": TribeRoster.is_ward(entry), "output": output, "left": left},
    }

func _food_falling_row(entry: Dictionary) -> Dictionary:
    if not _idle_workers_row(entry).is_empty():
        return {}
    var block := _proposal_block_of(entry)
    if String(block.get(HudAttentionVocab.PROPOSAL_TRIGGER_KEY, "")) != HudAttentionVocab.PROPOSAL_TRIGGER_FOOD_FALLING:
        return {}
    return {
        "kind": HudAttentionVocab.ATTENTION_KIND_FOOD_FALLING,
        "owner": int(entry.get("entity", -1)),
        "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
        "label": HudAttentionVocab.ATTENTION_FOOD_FALLING_LABEL_FORMAT % HudFormat.band_name(entry),
        "detail": HudAttentionVocab.ATTENTION_FOOD_FALLING_DETAIL,
        "x": int(entry.get("current_x", -1)), "y": int(entry.get("current_y", -1)),
        HudAttentionVocab.ATTENTION_PROPOSAL: block,
    }

## The row a LOW-YIELD proposal (new ground, raised because the food rows pay almost nothing) rides, `{}`
## unless the band's published proposal has that trigger. Idle row first, then the falling row, then this
## one: one proposal is never on two rows.
func _low_yield_row(entry: Dictionary) -> Dictionary:
    if not _idle_workers_row(entry).is_empty() or not _food_falling_row(entry).is_empty():
        return {}
    var block := _proposal_block_of(entry)
    if String(block.get(HudAttentionVocab.PROPOSAL_TRIGGER_KEY, "")) != HudAttentionVocab.PROPOSAL_TRIGGER_LOW_YIELD:
        return {}
    return {
        "kind": HudAttentionVocab.ATTENTION_KIND_LOW_YIELD,
        "owner": int(entry.get("entity", -1)),
        "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
        "label": HudAttentionVocab.ATTENTION_LOW_YIELD_LABEL_FORMAT % HudFormat.band_name(entry),
        "detail": HudAttentionVocab.ATTENTION_LOW_YIELD_DETAIL,
        "x": int(entry.get("current_x", -1)), "y": int(entry.get("current_y", -1)),
        HudAttentionVocab.ATTENTION_PROPOSAL: block,
    }

## The row a SPOILING proposal (a storage build, raised because food is rotting) rides, `{}` unless the
## band's published proposal has that trigger. Lowest precedence: idle, falling and low-yield rows first.
func _spoiling_row(entry: Dictionary) -> Dictionary:
    if not _idle_workers_row(entry).is_empty() or not _food_falling_row(entry).is_empty() \
            or not _low_yield_row(entry).is_empty():
        return {}
    var block := _proposal_block_of(entry)
    if String(block.get(HudAttentionVocab.PROPOSAL_TRIGGER_KEY, "")) != HudAttentionVocab.PROPOSAL_TRIGGER_SPOILING:
        return {}
    # A storehouse is goods wearing out in the open, not food rotting: its own words and mark.
    var storehouse := HudAttentionVocab.is_storehouse_key(String(block.get(HudAttentionVocab.PROPOSAL_BUILD_KEY, "")))
    return {
        "kind": HudAttentionVocab.ATTENTION_KIND_STOREHOUSE if storehouse else HudAttentionVocab.ATTENTION_KIND_SPOILING,
        "owner": int(entry.get("entity", -1)),
        "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
        "label": (HudAttentionVocab.ATTENTION_STOREHOUSE_LABEL_FORMAT if storehouse \
            else HudAttentionVocab.ATTENTION_SPOILING_LABEL_FORMAT) % HudFormat.band_name(entry),
        "detail": HudAttentionVocab.ATTENTION_STOREHOUSE_DETAIL if storehouse else HudAttentionVocab.ATTENTION_SPOILING_DETAIL,
        "x": int(entry.get("current_x", -1)), "y": int(entry.get("current_y", -1)),
        HudAttentionVocab.ATTENTION_PROPOSAL: block,
    }

## The band half with every idle-workers row recomputed against the CURRENT pending overlay. A stepper
## press changes `people_idle` but not the snapshot, and a full `build_band_attention` then would run
## the losing-population producer against `prev_band_sizes` that ingest has already overwritten and so
## drop those rows. Every row that is not an idle row passes through untouched.
func refresh_idle_rows(attention: Array, player_bands: Array) -> Array:
    var out: Array = []
    for row_variant in attention:
        if row_variant is Dictionary and _is_idle_or_falling_row(row_variant as Dictionary):
            continue
        out.append(row_variant)
    for band_variant in player_bands:
        if band_variant is Dictionary:
            var row := _idle_workers_row(band_variant)
            if row.is_empty():
                row = _food_falling_row(band_variant)
            if row.is_empty():
                row = _low_yield_row(band_variant)
            if row.is_empty():
                row = _spoiling_row(band_variant)
            if not row.is_empty():
                out.append(row)
    return out

## Both rows a pending edit can swap between (idle hands carry the proposal, else falling food does). The TRIBE's storehouse
## offer shares the storehouse kind but is no band's row: it is not recomputed here, so it must pass through.
static func _is_idle_or_falling_row(row: Dictionary) -> bool:
    var kind := String(row.get("kind", ""))
    var proposal: Variant = row.get(HudAttentionVocab.ATTENTION_PROPOSAL, {})
    if proposal is Dictionary and bool((proposal as Dictionary).get(HudTribeVocab.ORB_PROPOSAL_TRIBE_FLAG, false)):
        return false
    return kind == HudAttentionVocab.ATTENTION_KIND_IDLE_WORKERS \
        or kind == HudAttentionVocab.ATTENTION_KIND_FOOD_FALLING \
        or kind == HudAttentionVocab.ATTENTION_KIND_LOW_YIELD \
        or kind == HudAttentionVocab.ATTENTION_KIND_SPOILING \
        or kind == HudAttentionVocab.ATTENTION_KIND_STOREHOUSE

func set_battle_hooks(holds: Callable, reopen: Callable, battle_of_camp: Callable = Callable()) -> void:
    _battle_holds = holds
    _battle_reopen = reopen
    _battle_of_camp = battle_of_camp

func set_occupations(list: Variant) -> void:
    if list is Array:
        _occupations = list

## The id of the band's last camp battle when `BattleController` still holds it, else `0`.
func _held_battle_of(entry: Dictionary) -> int:
    if not MilitiaCard.has_last_battle(entry) or not _battle_holds.is_valid():
        return 0
    var id := MilitiaCard.last_battle_id(entry)
    return id if bool(_battle_holds.call(id)) else 0

func build_band_attention(player_bands: Array, player_expeditions: Array) -> Array:
    var attention: Array = []
    for i in player_bands.size():
        if not (player_bands[i] is Dictionary):
            continue
        var entry: Dictionary = player_bands[i]
        var entity := int(entry.get("entity", -1))
        var size := int(entry.get("size", 0))
        var turns := float(entry.get("turns_of_food", BandFoodStatus.UNLIMITED_TURNS))
        var morale := float(entry.get("morale", 1.0))
        var morale_cause := int(entry.get("morale_cause", DetailFormat.MORALE_CAUSE_NONE))
        var last_emigrated := int(entry.get("last_emigrated", 0))
        var x := int(entry.get("current_x", -1))
        var y := int(entry.get("current_y", -1))
        var band_name := HudFormat.band_name(entry)
        # Producer 1 — starving: larder below the critical threshold, OR the band came short of its
        # meal this turn (red/critical). The second arm is the hand-to-mouth band: the meal is eaten
        # before the take lands, so it goes hungry every turn on a positive average rate, and no
        # runway threshold ever fired for it. Its detail names the shortfall — that is what is
        # killing people — rather than the runway.
        var shortfall := DetailFormat.band_food_shortfall(entry)
        var short := DetailFormat.band_is_starving(entry)
        if DetailFormat.band_has_starving_alert(entry):
            attention.append({
                "kind": HudAttentionVocab.ATTENTION_KIND_STARVING,
                "owner": entity,
                "severity": HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL,
                "label": "%s starving" % band_name,
                "detail": HudAttentionVocab.STARVING_SHORTFALL_DETAIL_FORMAT
                    % SourceForecast.format_magnitude(shortfall) if short
                    else DetailFormat.food_turns_text(turns),
                "x": x, "y": y,
            })
        # Producer 2 — losing population: the band shrank AND something this turn killed or drove out its people (amber/warn).
        # Reads the PRE-INGEST `prev_band_sizes` — this runs before `update_band_alerts` ingests — and remembers the drop
        # for the rest of the turn, so a later build (and the event half) sees it after the ingest has overwritten them.
        _note_shrink(entity, size)
        var losing := _losing_row(entry)
        if not losing.is_empty():
            attention.append(losing)
        # Producer 3 — idle labor: working-age workers unassigned (amber/warn). Supersedes
        # the old activity==idle alert (a worker count is more actionable than a state flag).
        # The SAME idle the People bar and its idle card state (`HudBandLaborState.people_idle`:
        # pending-aware, net of the hands the next hunting-by-need muster takes), so the orb, the bar
        # and the card cannot disagree.
        var idle_row := _idle_workers_row(entry)
        if not idle_row.is_empty():
            attention.append(idle_row)
        else:
            var falling_row := _food_falling_row(entry)
            if not falling_row.is_empty():
                attention.append(falling_row)
            else:
                var low_yield_row := _low_yield_row(entry)
                if not low_yield_row.is_empty():
                    attention.append(low_yield_row)
                else:
                    var spoiling_row := _spoiling_row(entry)
                    if not spoiling_row.is_empty():
                        attention.append(spoiling_row)
        var morale_row := _low_morale_row(entry)
        if not morale_row.is_empty():
            attention.append(morale_row)
        var land_row := _land_shortfall_row(entry)
        if not land_row.is_empty():
            attention.append(land_row)
        # Producer 5 — a starving pen this band keeps (amber/warn; see HudAttentionVocab.ATTENTION_KIND_STARVING_PEN
        # for why it is not critical). Keyed off the band's OWN Corral assignments, never a scan of
        # every herd on the wire: that is what makes it the PLAYER's pen (a herd carries no owner
        # field client-side) and what lets the row name the keeper who has to fix it.
        attention.append_array(_starving_pen_attention(entry))
        # Producer 7 — a MANAGED herd this band keeps whose keeping its Husbandry pool did not cover
        # (amber/warn). Keyed off the band's own hunt assignments for the `_starving_pen_attention`
        # reason: a herd carries no owner field client-side, so a scan of `world_herds()` would alarm
        # on a rival's.
        attention.append_array(_under_kept_herd_attention(entry))
    # Producer 4 — awaiting orders: a detached party parked at its objective, burning provisions
    # until the player acts (amber/warn, same class as idle labor). Runs over the EXPEDITIONS split
    # out above, not the bands — a party is never a labor actor, so it never enters the band loop.
    attention.append_array(_awaiting_orders_attention(player_expeditions))
    attention.append_array(_victory_order_attention())
    # Producer 6 — a BUILT plant rung whose keeping the Agriculture pool did not cover. Runs over the
    # PATCHES, outside the band loop, and that is structural rather than stylistic: the whole point is
    # that there may be no assignment to hang it on, so there is no band whose roster it could be found
    # through. Patches carry an owner on the wire (herds do not), which is what makes an
    # assignment-free scan attributable here.
    attention.append_array(_under_kept_rung_attention(player_bands))
    attention.append_array(_falling_store_attention(player_bands))
    attention.append_array(_lost_place_attention(player_bands, attention))
    # Producer 8 — a finished build's crew moved (§2.3). Outside the band loop and fed by the command
    # stream rather than by the roster: a hand-off is an EVENT, and no band field records that it
    # happened.
    # (The hand-off and gathering rows are NOT built here — see `event_attention`.)
    # (Producer 9, leader-emerged, is an event row too — see `event_attention`.)
    # Producer 10 — a herd our bands hunt is stressed / collapsing. After the band loop because one
    # herd is hunted by several bands and gets ONE row.
    attention.append_array(_herd_thinning_attention(player_bands))
    # The tribe leader's proposal rows - after the band loop, since a tribe is read once whatever its size.
    attention.append_array(tribe_proposal_attention(player_bands))
    attention.append_array(city_join_attention(player_bands))
    return attention

## **THE EVENT HALF OF THE ORB REGISTRY** — the crew hand-off rows, the gathering rows, then the leader-emerged rows,
## in that order. They are derived from the command-event stream, which `Main` ingests AFTER `update_band_alerts`
## within a frame, so folding them into `build_band_attention` delivered them a frame late (or, on the
## opening frame, never). `HudLayer.ingest_command_events` pushes this array to the orb as its own half
## the moment the rows are ingested, so they land the frame they arrive whatever order Main runs in.
func event_attention() -> Array:
    var rows: Array = _crew_handoff_attention()
    rows.append_array(_gathering_attention())
    rows.append_array(_leader_emerged_attention(_band_labor.player_bands()))
    if _risen_rows.is_valid():
        rows.append_array(_risen_rows.call(_risen_leaders))
    if _life_rows.is_valid():
        rows.append_array(_life_rows.call(_old_leaders, _dead_leaders))
    return rows

## **THE DEALINGS HALF OF THE REGISTRY** (early diplomacy) -- one row per band with an item addressed to
## it, because the answer window is ONE turn and the orb is the only surface that reaches the player on
## the turn it opens. Built from the `dealings` section alone, so it is rebuilt whenever that section
## moves (`HudLayer.update_dealings`), not with the band alerts.
##
## **NON-LOCATING AND CARRYING ITS BAND**: the row opens the receiving band's Dealings tab
## (`ATTENTION_PANEL_SUBJECT`), where the answer is given; a map jump would put the player on a hex
## with nothing to press. `warn` and never `blocking`. Only an item between OUR OWN bands is here: another people's ask
## is `DealingAskController`'s, with a card of its own and a row that holds the turn. Capped like the awaiting rows.
## The orb row's label: one waiting item reads generically, several say how many.
func _dealing_attention_label(rows: Array) -> String:
    return HudDealingsVocab.ATTENTION_LABEL if rows.size() == 1 else HudDealingsVocab.ATTENTION_LABEL_MANY_FORMAT % rows.size()

func build_dealing_attention() -> Array:
    var per_band: Dictionary = {}
    var order: Array[int] = []
    for dealing_variant in _band_labor.dealings():
        if not (dealing_variant is Dictionary):
            continue
        var dealing: Dictionary = dealing_variant
        if int(dealing.get("receiver_faction", HudConst.NO_FACTION_ID)) != HudConst.PLAYER_FACTION_ID:
            continue
        # Another people's ask has its own card and its own rows (`DealingAskController`); what is left is our own bands'.
        if HudAskVocab.is_ask(dealing):
            continue
        var band_id := int(dealing.get("receiver_band", HudConst.NO_BAND_ID))
        if band_id == HudConst.NO_BAND_ID:
            continue
        if not per_band.has(band_id):
            per_band[band_id] = []
            order.append(band_id)
        (per_band[band_id] as Array).append(dealing)
    var items: Array = []
    for i in order.size():
        var band_id: int = order[i]
        var rows: Array = per_band[band_id]
        var first: Dictionary = rows[0]
        var people := FactionMark.faction_name(int(first.get("sender_faction", HudConst.NO_FACTION_ID)))
        var band_name := _band_labor.band_label_for_id(band_id)
        items.append({
            "kind": HudDealingsVocab.ATTENTION_KIND_DEALING,
            "owner": band_id,
            "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
            "label": _dealing_attention_label(rows),
            "detail": HudDealingsVocab.ATTENTION_DETAIL_FORMAT % [people, band_name],
            HudAttentionVocab.ATTENTION_PANEL_SUBJECT: band_id,
            "x": HudAttentionVocab.ATTENTION_NON_LOCATING, "y": HudAttentionVocab.ATTENTION_NON_LOCATING,
        })
    # A source held against us by another people's soldiers is an alert that jumps to the place (#844).
    for row in _band_labor.warn_off().rows("held_sources"):
        var source: Dictionary = row.get("source", {})
        if int(row.get("against", -1)) != HudConst.PLAYER_FACTION_ID \
                or int(source.get("kind", HudWarnVocab.SOURCE_NONE)) == HudWarnVocab.SOURCE_NONE:
            continue
        # A tile jumps to itself; a herd to the hex it stands on while it is in view, else the row does not locate.
        var at := Vector2i(int(source.get("x", 0)), int(source.get("y", 0)))
        if int(source.get("kind", HudWarnVocab.SOURCE_NONE)) == HudWarnVocab.SOURCE_HERD:
            var herd := _band_labor.find_world_herd(String(source.get("herd_id", "")))
            at = Vector2i(int(herd.get("x", HudAttentionVocab.ATTENTION_NON_LOCATING)),
                int(herd.get("y", HudAttentionVocab.ATTENTION_NON_LOCATING))) if not herd.is_empty() \
                else Vector2i(HudAttentionVocab.ATTENTION_NON_LOCATING, HudAttentionVocab.ATTENTION_NON_LOCATING)
        items.append(_held_row(row, at))
    return items

## An orb row's "Jump →". A row that locates an AWAITING EXPEDITION routes through the SAME path the
## Band panel's Active-expeditions row click uses (`BandPanelController.select_expedition`: recenter + pin the
## exact expedition so its drawer opens and the panel band isn't hijacked) rather than a second,
## weaker jump that would only recenter the hex and auto-select whatever occupant sits on it. Every
## other producer (band-located) keeps the plain recenter.
func on_turn_orb_focus(x: int, y: int, kind: String = "", subject: int = TurnOrb.PANEL_SUBJECT_NONE) -> void:
    # ONLY the losing-population row whose reason is a fight carries a battle (as its panel subject), so only it opens the battle
    # panel; every other row on the band's tile keeps its own jump, and a battle that is gone recentres as any row does.
    if kind == HudAttentionVocab.ATTENTION_KIND_LOSING_POPULATION and subject != TurnOrb.PANEL_SUBJECT_NONE \
            and _battle_reopen.is_valid() and bool(_battle_reopen.call(subject)):
        return
    # A war party's victory-order row carries its battle: the choice is made on that panel.
    if kind == HudAttentionVocab.ATTENTION_KIND_AWAITING_ORDERS and subject != TurnOrb.PANEL_SUBJECT_NONE \
            and _battle_reopen.is_valid() and bool(_battle_reopen.call(subject)):
        return
    var exp := _awaiting_expedition_at(x, y)
    if not exp.is_empty():
        _bandpanel.select_expedition(int(exp.get("entity", -1)), x, y)
        return
    # A starving-pen or under-kept-herd row jumps to the HERD, not just its hex: `focus_labor_source`
    # (the very path the Band panel's Hunt row uses) recenters AND pins the herd, so the drawer that
    # explains the alert — the pen's marked `Fed:` row and its shortfall, the husbandry rung's own
    # under-kept note — is what actually opens.
    var alerted_herd := _alerted_herd_at(x, y)
    if alerted_herd != "":
        _bandpanel.focus_labor_source(x, y, alerted_herd)
        return
    # An under-kept-rung row names the LAND, the forage twin of the herd branch above: the patch's rung
    # rows and its improvement control live on the land card, so a bare recentre would land on the hex
    # and then let its auto-pick open whichever band or herd happens to stand there.
    if _under_kept_rung_at(x, y) or kind == HudAttentionVocab.ATTENTION_KIND_STORE_FALLING:
        _bandpanel.focus_labor_source(x, y)
        return
    alert_focus_requested.emit(x, y)

## The expedition's OBJECTIVE in words — the tile it is parked on — the "where do I have to go / what
## is this about" half of an attention row's context.
func _expedition_objective(exp: Dictionary) -> String:
    return HudAttentionVocab.ATTENTION_TILE_FORMAT % [int(exp.get("current_x", -1)), int(exp.get("current_y", -1))]

## Turn-orb attention items for every expedition parked in `awaiting` (Producer 4). ONE ROW PER
## PARTY — each is its own decision with its own place to go (unlike idle workers, which are
## genuinely one aggregate per band).
func _awaiting_orders_attention(expeditions: Array) -> Array:
    var awaiting: Array = []
    for exp_variant in expeditions:
        if not (exp_variant is Dictionary):
            continue
        var exp: Dictionary = exp_variant
        # A shipment or envoy parked in a camp waits on someone else's answer: nothing for the player
        # to do, so it is no row (a reply addressed to us is already a row, through the dealing).
        # A war party holding a taken camp waits on its victory order, which is answered on the battle panel: its row is
        # `_victory_order_attention`'s, one per occupation, never this generic one.
        if String(exp.get("expedition_mission", "")) == HudExpeditionVocab.EXPEDITION_MISSION_ATTACK:
            continue
        if HudFormat.awaits_orders(exp):
            awaiting.append(exp)
    var items: Array = []
    for i in awaiting.size():
        var exp: Dictionary = awaiting[i]
        var x := int(exp.get("current_x", -1))
        var y := int(exp.get("current_y", -1))
        items.append({
            "kind": HudAttentionVocab.ATTENTION_KIND_AWAITING_ORDERS,
            "owner": int(exp.get("entity", -1)),
            "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
            # The demand headline reuses the phase words ("Awaiting orders"); the context line names
            # the mission + its objective, so the row is actionable without opening anything.
            "label": HudFormat.expedition_phase_label(HudExpeditionVocab.EXPEDITION_PHASE_AWAITING,
                String(exp.get("expedition_mission", ""))),
            "detail": HudAttentionVocab.ATTENTION_AWAITING_DETAIL_FORMAT % [
                DetailFormat.party_mission_label(exp),
                _expedition_objective(exp)],
            "x": x, "y": y,
        })
    return items

## One row per OWN occupation (a war party of the viewer's holding a taken camp, awaiting its victory order): "<camp>: choose
## what to do", with the four orders and the countdown as its detail. Its Jump reopens that camp's battle panel, where the
## choice is made, and carries the battle as its panel subject; the row sits at the battle's hex so the map goes there too.
func _victory_order_attention() -> Array:
    var items: Array = []
    var turn := _band_labor.current_turn()
    for variant in HudCampStoryVocab.own_occupations(_occupations):
        var row: Dictionary = variant
        var camp := int(row.get(HudCampStoryVocab.OCCUPATION_BAND_KEY, HudConst.NO_BAND_ID))
        var item := {
            "kind": HudAttentionVocab.ATTENTION_KIND_AWAITING_ORDERS,
            "owner": OWNER_NONE,
            "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
            "label": HudAttentionVocab.ATTENTION_VICTORY_LABEL_FORMAT
                % String(row.get(HudCampStoryVocab.OCCUPATION_BAND_NAME_KEY, "")),
            "detail": HudAttentionVocab.ATTENTION_VICTORY_DETAIL_FORMAT % HudCampStoryVocab.decides_text(
                int(row.get(HudCampStoryVocab.OCCUPATION_DECIDE_BY_KEY, turn)), turn),
            "x": HudAttentionVocab.ATTENTION_NON_LOCATING, "y": HudAttentionVocab.ATTENTION_NON_LOCATING,
        }
        var place: Dictionary = _battle_of_camp.call(camp) if _battle_of_camp.is_valid() else {}
        if not place.is_empty():
            item["x"] = int(place["x"])
            item["y"] = int(place["y"])
            item[HudAttentionVocab.ATTENTION_PANEL_SUBJECT] = int(place["id"])
        items.append(item)
    return items

## Turn-orb attention items for the STARVING PENS one band keeps (Producer 5). One row per pen — a
## pen is a distinct 25-turn investment with its own herd, its own tile and its own fed fraction, so
## (unlike idle workers) there is nothing meaningful to aggregate. Driven by `PenStatus`, the same
## test the herd drawer and the map badge ask, so the three surfaces cannot disagree.
##
## The pens are found through the band's OWN hunt labor assignments: the client has no owner field
## on a herd, so scanning `_band_labor.world_herds()` would happily alarm on a RIVAL's starving pen.
##
## **THE `policy == "corral"` FILTER IS GONE, AND IT HAD SILENTLY KILLED THIS PRODUCER** (issue #442).
## `policy` is always one of the four STANCES now and the build verb rides its own `improvement` field,
## so the old test could never again be true and no starving pen has been reported since the axes
## split. The filter was only ever the ATTRIBUTION half ("is this pen ours?"), which the assignment
## walk already answers; whether it is a starving PEN is `PenStatus.herd_is_starving`'s job, and that
## reads `pen_fed_fraction`, which only a penned herd carries.
func _starving_pen_attention(band: Dictionary) -> Array:
    var items: Array = []
    for entry in _hunted_herds_of(band):
        var herd_id: String = entry["herd_id"]
        var herd: Dictionary = entry["herd"]
        if not PenStatus.herd_is_starving(herd):
            continue
        var fed := PenStatus.fed_fraction(herd)
        items.append({
            "kind": HudAttentionVocab.ATTENTION_KIND_STARVING_PEN,
            HudAttentionVocab.ATTENTION_HERD_ID: herd_id,
            "owner": int(band.get("entity", -1)),
            "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
            "label": HudAttentionVocab.ATTENTION_PEN_LABEL_FORMAT % _herd_label_for_id(herd_id),
            "detail": HudAttentionVocab.ATTENTION_PEN_DETAIL_FORMAT % int(round(fed * HudConst.PROGRESS_PERCENT_SCALE)),
            # The HERD's live tile — a penned herd is pinned, but the jump must still land on the
            # animals (that is where the drawer with the fed fraction and the feed cost opens),
            # not on the keeper band.
            "x": int(herd.get("x", -1)), "y": int(herd.get("y", -1)),
        })
    return items

## **EVERY HERD THIS BAND HAS HANDS ON**, as `{herd_id, herd}` pairs against the herd's LIVE dict —
## the one walk both herd-side producers and both of their jump lookups share, so "which herds are
## ours" is answered in exactly one place. A herd that has left the visible fauna set is dropped here
## rather than in four callers.
func _hunted_herds_of(band: Dictionary) -> Array:
    var found: Array = []
    for a_variant in HudBandLaborState.labor_assignments_of(band):
        if not (a_variant is Dictionary):
            continue
        var a: Dictionary = a_variant
        if String(a.get("kind", "")).to_lower() != SourceForecast.LABOR_KIND_HUNT:
            continue
        var herd_id := String(a.get("fauna_id", ""))
        # Herds MIGRATE, so the LIVE dict is the authority on where this one is — never the
        # assignment's launch-time target.
        var herd := _band_labor.find_world_herd(herd_id)
        if herd.is_empty():
            continue
        found.append({"herd_id": herd_id, "herd": herd})
    return found

## Turn-orb items for every BUILT plant rung the player owns whose keeping the band's AGRICULTURE pool
## did not cover this turn (Producer 6).
##
## **IT ASKS THE SHORTFALL, NOT THE HARVEST CREW** (`docs/plan_standing_upkeep.md` §2.5). It read
## `forage_effort_at(x, y).workers <= 0` — *is anybody GATHERING here* — and then said the tending was
## lapsing. Those are two different questions: a patch's rung rots from an unpaid KEEPING bill, which a
## band-level pool pays whether or not a single forager stands on the ground, so an idle-but-kept patch
## was alarmed on every turn and a harvested-but-underpaid one was silent. `SourceForecast.is_under_kept`
## is the gate the tile card's own rung row uses, so the orb and the card now answer as one.
##
## **COMPLETED RUNGS ONLY, and that matches the sim's own announce rule**: `forage::announce_rung_lost`
## fires when a *finished* meter crosses back below complete and stays silent through the partial bleed
## after it, because "the thing that mattered has already happened". A half-built meter reverting is
## already stated where the player is looking at that patch — the tile card's WARN `Reverting N%` row —
## and alarming on every one of them would bury the rows that are about a real loss.
##
## Ownership is the patch's OWN `owner` field, so this scan cannot alarm on a rival's ground. Sorted
## most-urgent-first.
##
## **IT TAKES NO ROSTER ANY MORE, and that is the shortfall test's doing.** It used to be handed THIS
## snapshot's `player_bands` because it folded crews over them and the producers run BEFORE
## `ingest_snapshot_bands`; the shortfall is the sim's own published number on the patch, so there is
## no crew to fold and no stale-roster hazard left to guard against.
func _under_kept_rung_attention(player_bands: Array) -> Array:
    var candidates: Array = []
    for tile_key in _band_labor.forage_patch_lookup():
        var patch: Dictionary = _band_labor.forage_patch_lookup()[tile_key]
        if not bool(patch.get("has_owner", false)) \
                or int(patch.get("owner", -1)) != HudConst.PLAYER_FACTION_ID:
            continue
        # The HIGHEST built rung names the row, because that is the one the plant web unwinds first —
        # the same newest-first order the wire's own countdown describes.
        var rung := RungQuotes.held_verb(patch)
        if rung == "":
            continue
        # THE ONE UNDER-KEPT TEST — the source's published `upkeepShortfall` against its published
        # demand, which is the same number the decay acts on and the same call the tile card's rung
        # row makes.
        if not SourceForecast.is_under_kept(patch, HudComposeVocab.BARE_FORECAST_PREFIX):
            continue
        var x := int(patch.get("x", -1))
        var y := int(patch.get("y", -1))
        candidates.append({
            "x": x, "y": y, "rung": rung, "patch": patch,
            # Sort key: the wire's countdown, with "nothing at risk" pushed to the back rather than
            # colliding with the biting-now zero.
            "urgency": int(patch.get("neglect_grace_remaining", 0)) \
                if bool(patch.get("has_neglect_grace", false)) else NEGLECT_GRACE_ABSENT_SORT,
        })
    candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
        return int(a["urgency"]) < int(b["urgency"]))
    var items: Array = []
    for c: Dictionary in candidates:
        var at := Vector2i(int(c["x"]), int(c["y"]))
        var keeper := _keeper_of(at, player_bands)
        var led := _leader_runs(keeper, func(row: Dictionary) -> bool:
            return int(row.get("target_x", -1)) == at.x and int(row.get("target_y", -1)) == at.y)
        var name := DetailFormat.improvement_done_noun(String(c["rung"]))
        var why := _hands_short_words(c["patch"])
        if not keeper.is_empty():
            var where := _where_from(keeper, at)
            if where != "":
                name = HudWorkListVocab.PLACE_AT % [name, where]
            why = HudWorkListVocab.PLACE_AT % [why, HudFormat.band_name(keeper)]
        if led:
            why = _said_run(why, keeper)
        var turns := _neglect_turns(c["patch"])
        var label := HudAttentionVocab.PATCH_SHORT_FORMAT % name if turns < 0 \
            else HudAttentionVocab.PATCH_LOST_NOW_FORMAT % name if turns == 0 \
            else HudAttentionVocab.PATCH_LOST_ONE_FORMAT % name if turns == 1 \
            else HudAttentionVocab.PATCH_LOST_FORMAT % [name, turns]
        var item := {
            "kind": HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_RUNG,
            "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
            "label": label,
            "detail": why,
            "x": at.x, "y": at.y,
            HudAttentionVocab.ATTENTION_ACTION_TEXT: HudAttentionVocab.SEND_HANDS \
                if not keeper.is_empty() and not led else HudAttentionVocab.TO_THE_PATCH,
        }
        if not keeper.is_empty():
            item["owner"] = int(keeper.get("entity", -1))
        items.append(item)
    return items

## Whether the band's leader or elders run the row `matches` names, so its hands are not the player's.
static func _leader_runs(band: Dictionary, matches: Callable) -> bool:
    if band.is_empty() or not HudOrdersVocab.has_leader(band):
        return false
    for row_variant in HudBandLaborState.labor_assignments_of(band):
        var row: Dictionary = row_variant
        if bool(matches.call(row)) and HudOrdersVocab.row_is_chiefs(row):
            return true
    return false

## `why`, then who runs it: `1 hand short · The elders run it`.
static func _said_run(why: String, band: Dictionary) -> String:
    return HudAttentionVocab.RUN_BY_FORMAT % [why, HudOrdersVocab.who_verb(band, HudAttentionVocab.RUNS)]

## The link of a place whose hands a leader sends: where it goes, and nothing promised.
static func _to_the(place: WorkReads.Place) -> String:
    match place.labor_kind:
        SourceForecast.LABOR_KIND_HUNT:
            return HudAttentionVocab.TO_THE_HERD
        SourceForecast.LABOR_KIND_FORAGE:
            return HudAttentionVocab.TO_THE_PATCH
        HudConst.LABOR_KIND_ROADWORK:
            return HudAttentionVocab.TO_THE_ROAD
        HudConst.LABOR_KIND_EXTRACT:
            return HudAttentionVocab.TO_THE_MATERIAL % place.material
    return HudAttentionVocab.TO_THE_BUILDING

## The band with hands on a hex, `{}` for none.
static func _keeper_of(at: Vector2i, player_bands: Array) -> Dictionary:
    for band_variant in player_bands:
        if not (band_variant is Dictionary):
            continue
        for row_variant in HudBandLaborState.labor_assignments_of(band_variant):
            var row: Dictionary = row_variant
            if int(row.get("target_x", -1)) == at.x and int(row.get("target_y", -1)) == at.y:
                return band_variant
    return {}

## `2 hexes NE` of a band, `""` where it cannot be placed.
func _where_from(band: Dictionary, at: Vector2i) -> String:
    var camp := SourceForecast.band_tile(band)
    if camp.x < 0 or camp.y < 0 or at.x < 0 or at.y < 0:
        return ""
    var far := SourceForecast.hex_distance_wrapped(camp.x, camp.y, at.x, at.y,
        _band_labor.grid_width(), _band_labor.wrap_horizontal())
    if far == 0:
        return HudWorkListVocab.IN_CAMP
    var way := SourceForecast.compass_bearing(camp.x, camp.y, at.x, at.y,
        _band_labor.grid_width(), _band_labor.wrap_horizontal())
    if far < 0 or way == "":
        return ""
    return HudWorkListVocab.HEX_ONE % way if far == 1 else HudWorkListVocab.HEXES % [far, way]

## Turns until the keeping's neglect bites: `0` is now, `-1` where no count is published.
static func _neglect_turns(src: Dictionary) -> int:
    var state := SourceForecast.upkeep_state(src, HudComposeVocab.BARE_FORECAST_PREFIX)
    return int(state["grace"]) if bool(state["at_risk"]) else -1

## **Why, in hands**: the unpaid share of the keeping as hands of the crew it wants.
static func _hands_short_words(src: Dictionary) -> String:
    if SourceForecast.upkeep_tools_short(src, HudComposeVocab.BARE_FORECAST_PREFIX):
        return HudAttentionVocab.SHORT_OF_TOOLS
    var state := SourceForecast.upkeep_state(src, HudComposeVocab.BARE_FORECAST_PREFIX)
    var demand := float(state["demand"])
    var short := float(state["shortfall"]) * int(state["crew"]) / demand if demand > 0.0 else 0.0
    if short < 1.0:
        return HudAttentionVocab.A_LITTLE_SHORT
    return HudWorkListVocab.HANDS_SHORT_ONE if roundi(short) == 1 \
        else HudWorkListVocab.HANDS_SHORT_MANY % HudArmyVocab.grouped(roundi(short))

## **PLACES BEING LOST**, off the read the list, All wards and the city page use (`WorkTrouble.lost_places`):
## one line a place. A place an under-kept or falling-store line already names is left to that line.
func _lost_place_attention(player_bands: Array, told: Array) -> Array:
    var ctx: WorkReads.Context = list_context.call() if list_context.is_valid() else null
    if ctx == null:
        return []
    var options := WorkModel.Options.new()
    options.item_names = ctx.item_names
    options.rungs = ctx.rungs
    var named: Dictionary = {}
    for row: Dictionary in told:
        var kind := String(row.get("kind", ""))
        if kind == HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_HERD:
            named["herd:" + String(row[HudAttentionVocab.ATTENTION_HERD_ID])] = true
        elif kind == HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_RUNG \
                or kind == HudAttentionVocab.ATTENTION_KIND_STORE_FALLING:
            named["%d,%d" % [int(row["x"]), int(row["y"])]] = true
    var seen: Dictionary = {}
    var items: Array = []
    for band: WorkReads.Band in WorkReads.read_bands(ctx, player_bands):
        for place: WorkReads.Place in WorkTrouble.lost_places(band):
            var at := "%d,%d" % [place.x, place.y]
            if seen.has(place.work_key()) or (place.herd_id != "" and named.has("herd:" + place.herd_id)) \
                    or (place.herd_id == "" and place.x >= 0 and named.has(at)):
                continue
            seen[place.work_key()] = true
            var turns := place.warning_of(WorkReads.Warn.LOST).turns
            var name := WorkModel.place_name(place, options)
            var why := WorkModel.lost_cause(place, options)
            var said := band.name if why == "" else HudWorkListVocab.PLACE_AT % [why, band.name]
            if place.chief:
                said = _said_run(said, _band_labor.player_band_by_entity(band.entity))
            items.append({
                "kind": HudAttentionVocab.ATTENTION_KIND_PLACE_LOST,
                "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
                "label": HudAttentionVocab.PATCH_LOST_NOW_FORMAT % name if turns <= 0 \
                    else HudAttentionVocab.PATCH_LOST_ONE_FORMAT % name if turns == 1 \
                    else HudAttentionVocab.PATCH_LOST_FORMAT % [name, turns],
                "detail": said,
                "owner": band.entity,
                "x": place.x, "y": place.y,
                HudAttentionVocab.ATTENTION_ABOUT: place.work_key(),
                HudAttentionVocab.ATTENTION_PLACE_TAIL: "%s:%s" % [place.labor_kind, place.herd_id] \
                    if place.herd_id != "" else "%s:%d,%d" % [place.labor_kind, place.x, place.y],
                HudAttentionVocab.ATTENTION_ACTION_TEXT: _to_the(place) if place.chief \
                    else HudAttentionVocab.SEND_HANDS,
            })
    return items

const WorkReads := preload("res://src/scripts/ui/hud/WorkListReads.gd")
const WorkModel := preload("res://src/scripts/ui/hud/WorkListModel.gd")
const WorkTrouble := preload("res://src/scripts/ui/hud/WorkTrouble.gd")
## `func() -> WorkListReads.Context`: what the list itself is read with.
var list_context: Callable = Callable()

## `Callable(good, amount) -> String`: the counted noun a good is spoken in (`hide`, `spears`), for the falling-store row's contents.
var good_namer: Callable = Callable()

## **A STORE FALLING IN GETS A ROW** (#1077): an improvement of our own people that is a store, holds something of its own (goods merely
## sheltered under its roof do not count), is falling in THIS turn (`turns_until_lost` >= 0, a queued repair nobody works included), has
## `store_life_left` (the sim's share of its whole life, over every rung) at or under `STORE_FALLING_MAX_LIFE_LEFT`, and that one of our
## bands can still save (some band lists it in `open_stores`, or its owner is in reach: `store_in_reach`). Whoever owns it or nobody. One row per store, soonest lost first.
func _falling_store_attention(player_bands: Array) -> Array:
    var reachable := {}
    for band in player_bands:
        if band is Dictionary:
            for ref in (band as Dictionary).get("open_stores", []):
                if ref is Dictionary:
                    reachable[SupplyPlan.store_key(ref)] = true
    var candidates: Array = []
    for row in _band_labor.tile_improvements():
        if not (row is Dictionary) or not bool((row as Dictionary).get("own_people", false)):
            continue
        var improvement: Dictionary = row
        var turns := HudWorkVocab.turns_until_lost(improvement)
        var name := HudStorageVocab.store_kind_name(improvement)
        if name == "" or turns < 0:
            continue
        var life_left := float(improvement[HudAttentionVocab.STORE_LIFE_LEFT_KEY])
        if life_left < 0.0 or life_left > HudAttentionVocab.STORE_FALLING_MAX_LIFE_LEFT:
            continue
        var goods := SupplyPlan.held_goods(improvement)
        var x := int(improvement.get("tile_x", -1))
        var y := int(improvement.get("tile_y", -1))
        var can_save := bool(improvement.get("store_in_reach", false)) \
            or reachable.has(SupplyPlan.store_key({"x": x, "y": y, "branch": improvement.get("branch", "")}))
        if goods.is_empty() or not can_save:
            continue
        candidates.append({"x": x, "y": y, "name": name, "turns": turns, "improvement": improvement, "goods": goods,
            "branch": String(improvement.get("branch", ""))})
    candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
        if int(a["turns"]) != int(b["turns"]):
            return int(a["turns"]) < int(b["turns"])
        return String(a["name"]) < String(b["name"]))
    var items: Array = []
    for i in candidates.size():
        var c: Dictionary = candidates[i]
        var inside := _inside_words(c["improvement"], c["goods"])
        var item := {
            "kind": HudAttentionVocab.ATTENTION_KIND_STORE_FALLING,
            "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
            "label": HudAttentionVocab.STORE_FALLING_LABEL_FORMAT % String(c["name"]),
            "detail": HudAttentionVocab.STORE_FALLING_DETAIL_FORMAT % [inside["words"], _lost_words(int(c["turns"]))],
            "mark": HudStorageVocab.store_mark_of(String(c["name"])),
            "x": int(c["x"]), "y": int(c["y"]),
        }
        if String(inside["tip"]) != "":
            item["tip"] = inside["tip"]
        items.append(item)
    return items

## `{words, tip}`: what is inside a falling store. One good reads `15 hide inside`; several read `N goods inside`, the list (most first) the hover.
func _inside_words(improvement: Dictionary, goods: Array) -> Dictionary:
    var parts: PackedStringArray = []
    for good in goods:
        var amount := SupplyPlan.held_of(improvement, String(good))
        parts.append(HudAttentionVocab.STORE_FALLING_GOOD_FORMAT % [amount, String(good_namer.call(String(good), amount)) \
            if good_namer.is_valid() else String(good)])
    if parts.size() == 1:
        return {"words": HudAttentionVocab.STORE_FALLING_INSIDE_FORMAT % parts[0], "tip": ""}
    return {"words": HudAttentionVocab.STORE_FALLING_MANY_FORMAT % parts.size(),
        "tip": HudAttentionVocab.STORE_FALLING_GOODS_SEPARATOR.join(parts)}

static func _lost_words(turns: int) -> String:
    return HudAttentionVocab.STORE_FALLING_LOST_NEXT if turns <= 1 else HudAttentionVocab.STORE_FALLING_LOST_FORMAT % turns

## Turn-orb items for the MANAGED herds one band keeps whose keeping the band's HUSBANDRY pool did not
## cover (Producer 7) — the animal half of "you built this and then walked away".
##
## **THE ATTRIBUTION IS THE ASSIGNMENT; THE ALARM IS THE SHORTFALL.** A herd carries no owner field, so
## a herd with NO assignment cannot be tied to the player at all (the same reason
## `_starving_pen_attention` walks assignments rather than `world_herds()`); a band that abandons its
## herd outright is told by the sim's own `too_few_workers` / lapse feed line instead. The walk answers
## *is this ours*, and nothing else — whether the keeping is being paid is `is_under_kept`'s answer,
## off the herd's own published shortfall.
##
## **IT USED TO SUBTRACT TWO DIFFERENT ACTIVITIES.** The gate was `hunt_effort_on(herd) < herders_needed`
## — the TAKE crew against the KEEPING demand — which fires on every managed herd whose hunting party
## is smaller than its keeper bill, i.e. the normal case. Measured on a live report: a herd with six
## keepers supplying 9.0 against a demand of 8.27 and `upkeepShortfall == 0` raised this row while its
## own herd card, reading the shortfall, correctly stayed silent.
func _under_kept_herd_attention(band: Dictionary) -> Array:
    var items: Array = []
    for entry in _hunted_herds_of(band):
        var herd_id: String = entry["herd_id"]
        var herd: Dictionary = entry["herd"]
        if not _herd_is_under_kept(herd):
            continue
        var name := _herd_label_for_id(herd_id)
        var turns := _neglect_turns(herd)
        var led := _leader_runs(band, func(row: Dictionary) -> bool:
            return String(row.get("fauna_id", "")) == herd_id)
        items.append({
            "kind": HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_HERD,
            HudAttentionVocab.ATTENTION_HERD_ID: herd_id,
            "owner": int(band.get("entity", -1)),
            "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
            "label": HudAttentionVocab.PATCH_SHORT_FORMAT % name if turns < 0 \
                else HudAttentionVocab.HERD_LEAVING_FORMAT % name if turns == 0 \
                else HudAttentionVocab.HERD_LEAVES_ONE_FORMAT % name if turns == 1 \
                else HudAttentionVocab.HERD_LEAVES_FORMAT % [name, turns],
            "detail": _said_run(_hands_short_words(herd), band) if led else _hands_short_words(herd),
            # The HERD's live tile — herds migrate, and the drawer that explains the alert (its
            # husbandry rung row) opens on the animals, not on the keeper band.
            "x": int(herd.get("x", -1)), "y": int(herd.get("y", -1)),
            HudAttentionVocab.ATTENTION_ACTION_TEXT: HudAttentionVocab.TO_THE_HERD if led \
                else HudAttentionVocab.SEND_HANDS,
        })
    return items

## **Is this herd's keeping being underpaid?** `SourceForecast.is_under_kept` and nothing else — one
## gate for the orb row, the herd card's rung row and the work board's note, so the three surfaces
## cannot contradict each other about a single herd. It carries its own "is this herd managed at all"
## test (`upkeepWorkersNeeded > 0` is `0` on a wild herd), so a wild hunt can never trip it, and it
## needs no roster: the shortfall is the sim's, not a fold over crews the client may not have ingested.
func _herd_is_under_kept(herd: Dictionary) -> bool:
    return SourceForecast.is_under_kept(herd, HudComposeVocab.BARE_FORECAST_PREFIX)

## **THE DANGER-BAND PHASE OF A HUNTED HERD, or `""`.** A corralled herd is the pen producers' (it
## has `starving_pen`), never this one's.
func _thinning_phase_of(herd: Dictionary) -> String:
    if RungQuotes.is_enclosed(herd):
        return ""
    var phase := String(herd.get("ecology_phase", ""))
    if phase == SourceForecast.ECOLOGY_PHASE_COLLAPSING or phase == SourceForecast.ECOLOGY_PHASE_STRESSED:
        return phase
    return ""

## Turn-orb items for the herds the player's bands hunt that have dropped into the `stressed` or
## `collapsing` band (Producer 10). Found through the bands' own Hunt assignments (`_hunted_herds_of`)
## over THIS snapshot's roster, de-duplicated across bands. Warn for both phases; sorted collapsing
## first then by remaining percentage ascending. A herd with no
## carrying capacity has no percentage to quote and raises nothing.
func _herd_thinning_attention(player_bands: Array) -> Array:
    var found: Dictionary = {}
    for band_variant in player_bands:
        if not (band_variant is Dictionary):
            continue
        var band: Dictionary = band_variant
        for entry in _hunted_herds_of(band):
            var herd_id: String = entry["herd_id"]
            if found.has(herd_id):
                continue
            var herd: Dictionary = entry["herd"]
            var phase := _thinning_phase_of(herd)
            var capacity := float(herd.get("carrying_capacity", 0.0))
            if phase == "" or capacity <= 0.0:
                continue
            found[herd_id] = {
                "herd_id": herd_id, "herd": herd, "phase": phase,
                "owner": int(band.get("entity", OWNER_NONE)),
                "percent": int(round(float(herd.get("biomass", 0.0)) / capacity
                    * HudConst.PROGRESS_PERCENT_SCALE)),
            }
    var candidates: Array = found.values()
    candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
        var a_collapsing: bool = a["phase"] == SourceForecast.ECOLOGY_PHASE_COLLAPSING
        var b_collapsing: bool = b["phase"] == SourceForecast.ECOLOGY_PHASE_COLLAPSING
        if a_collapsing != b_collapsing:
            return a_collapsing
        return int(a["percent"]) < int(b["percent"]))
    var items: Array = []
    for i in candidates.size():
        var c: Dictionary = candidates[i]
        var herd: Dictionary = c["herd"]
        var x := int(herd.get("x", -1))
        var y := int(herd.get("y", -1))
        var collapsing: bool = c["phase"] == SourceForecast.ECOLOGY_PHASE_COLLAPSING
        items.append({
            "kind": HudAttentionVocab.ATTENTION_KIND_HERD_THINNING,
            HudAttentionVocab.ATTENTION_HERD_ID: String(c["herd_id"]),
            "owner": int(c["owner"]),
            "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
            "label": (HudAttentionVocab.ATTENTION_HERD_COLLAPSING_LABEL_FORMAT if collapsing
                else HudAttentionVocab.ATTENTION_HERD_THINNING_LABEL_FORMAT)
                % _herd_label_for_id(String(c["herd_id"])),
            "detail": (HudAttentionVocab.ATTENTION_HERD_COLLAPSING_DETAIL_FORMAT if collapsing
                else HudAttentionVocab.ATTENTION_HERD_THINNING_DETAIL_FORMAT) % int(c["percent"]),
            "x": x, "y": y,
        })
    return items

## The alerting herd (if any) standing on `(x, y)`, for the orb's jump routing — the herd twin of
## `_awaiting_expedition_at`. Only herds the player's own bands work, via the same `_hunted_herds_of`
## walk the producers use, so a row can never route to a herd no producer would have alerted on.
## Both herd producers share it: a starving pen and an under-kept herd want the same jump (open the
## animals' own drawer, where the fed fraction and the husbandry rung row explain the alert).
func _alerted_herd_at(x: int, y: int) -> String:
    for band_variant in _band_labor.player_bands():
        if not (band_variant is Dictionary):
            continue
        for entry in _hunted_herds_of(band_variant):
            var herd_id: String = entry["herd_id"]
            var herd: Dictionary = entry["herd"]
            if int(herd.get("x", -1)) != x or int(herd.get("y", -1)) != y:
                continue
            if PenStatus.herd_is_starving(herd) or _herd_is_under_kept(herd) \
                    or _thinning_phase_of(herd) != "":
                return herd_id
    return ""

## Is there an under-kept BUILT rung on `(x, y)` — i.e. did Producer 6 put a row here? Its jump names
## the LAND rather than merely recentring, because the patch's own rung rows and its improvement
## control live on the land card and that is what the player has to reach to fix it. It asks the SAME
## three questions the producer does, in the same order, so a row and its jump cannot disagree.
func _under_kept_rung_at(x: int, y: int) -> bool:
    var patch: Dictionary = _band_labor.forage_patch_lookup().get(Vector2i(x, y), {})
    if patch.is_empty() or not bool(patch.get("has_owner", false)) \
            or int(patch.get("owner", -1)) != HudConst.PLAYER_FACTION_ID:
        return false
    if not SourceForecast.source_is_improved(patch, ""):
        return false
    return SourceForecast.is_under_kept(patch, HudComposeVocab.BARE_FORECAST_PREFIX)

## The awaiting expedition standing on (x, y), or {} — lets the orb's Jump reuse the panel's own
## expedition-focus path instead of a second, weaker one (see `on_turn_orb_focus`).
func _awaiting_expedition_at(x: int, y: int) -> Dictionary:
    for exp_variant in _band_labor.player_expeditions():
        if not (exp_variant is Dictionary):
            continue
        var exp: Dictionary = exp_variant
        if HudFormat.expedition_phase_key(exp) != HudExpeditionVocab.EXPEDITION_PHASE_AWAITING:
            continue
        if int(exp.get("current_x", -1)) == x and int(exp.get("current_y", -1)) == y:
            return exp
    return {}

## The held battle that cost this band people, or 0: the decline row's reason is that fight, and the row carries its id.
func _battle_loss_of(band: Dictionary) -> int:
    var battle := _held_battle_of(band)
    # The band keeps its last battle for later turns; only a fight of the turn just resolved is why it shrank now.
    var fresh := MilitiaCard.last_battle_turn(band) >= _band_labor.current_turn() - RESOLUTION_TICK_LAG
    return battle if battle != 0 and fresh and MilitiaCard.last_battle_killed(band) > 0 else 0

## The decline row's battle, as the panel subject the orb hands back on Jump (`{}` when the reason is not a fight).
func _battle_subject(band: Dictionary) -> Dictionary:
    var battle := _battle_loss_of(band)
    return {HudAttentionVocab.ATTENTION_PANEL_SUBJECT: battle} if battle != 0 else {}

## The losing-population row of a band that shrank this turn for a real cause, `{}` when it did not or nothing killed or drove out its
## people (old age, a party, scout, envoy or levy sent out, a split he ordered, morale alone).
func _losing_row(entry: Dictionary) -> Dictionary:
    var entity := int(entry.get("entity", -1))
    var drop: Dictionary = _shrunk.get(entity, {})
    if drop.is_empty() or int(drop["turn"]) != _band_labor.current_turn() or int(entry.get("size", 0)) >= int(drop["from"]):
        return {}
    var detail := _decline_reason(entry)
    if detail == "":
        return {}
    var x := int(entry.get("current_x", -1))
    var y := int(entry.get("current_y", -1))
    return {
        "kind": HudAttentionVocab.ATTENTION_KIND_LOSING_POPULATION,
        "owner": entity,
        "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
        "label": "%s losing population" % HudFormat.band_name(entry),
        "detail": detail,
        "x": x, "y": y,
    }.merged(_battle_subject(entry))

## Remember a drop against the previous snapshot for the rest of the turn.
func _note_shrink(entity: int, size: int) -> void:
    var prev: Dictionary = _band_labor.prev_band_sizes()
    if prev.has(entity) and size < int(prev[entity]):
        _shrunk[entity] = {"turn": _band_labor.current_turn(), "from": int(prev[entity])}

## The orb's band half with every losing-population row rebuilt against the events now ingested. The events ride the frame AFTER the
## populations (`Main` ingests them second), so the row built with the band half could not yet know a death's cause.
func refresh_losing_rows(attention: Array, player_bands: Array) -> Array:
    var out: Array = []
    for row_variant in attention:
        if row_variant is Dictionary and String((row_variant as Dictionary).get("kind", "")) \
                == HudAttentionVocab.ATTENTION_KIND_LOSING_POPULATION:
            continue
        out.append(row_variant)
    for band_variant in player_bands:
        if band_variant is Dictionary:
            var row := _losing_row(band_variant)
            if not row.is_empty():
                out.append(row)
    return out

## Why a band that shrank this turn is losing people, `""` when nothing did. **ONLY A CAUSE THAT KILLS OR DRIVES OUT PEOPLE COUNTS**, read off this turn's
## own events where the sim states them: a fight at the camp, hunger, cold or heat (the `died` events' `cause=`, never inferred from the larder or the hex),
## hunters killed, people leaving, a group breaking away. Old age never counts, nor does morale alone (it kills nobody), nor people the player sent
## away himself. A band already shown starving gets no second "starving" row.
func _decline_reason(band: Dictionary) -> String:
    if _battle_loss_of(band) != 0:
        return HudAttentionVocab.DECLINE_REASON_BATTLE_FORMAT % [MilitiaCard.last_battle_killed(band),
            HudFormat.band_name(band), HudBattleVocab.turn_stamp(MilitiaCard.last_battle_turn(band))]
    var deaths := _deaths_of(band)
    if int(deaths.get(HudAttentionVocab.DEATH_CAUSE_COLD, 0)) > 0:
        return HudAttentionVocab.DECLINE_REASON_LETHAL_COLD
    if int(deaths.get(HudAttentionVocab.DEATH_CAUSE_HEAT, 0)) > 0:
        return HudAttentionVocab.DECLINE_REASON_LETHAL_HEAT
    if int(deaths.get(HudAttentionVocab.DEATH_CAUSE_HUNGER, 0)) > 0 and not DetailFormat.band_has_starving_alert(band):
        return HudAttentionVocab.DECLINE_REASON_HUNGER
    var hunted: String = _hunt_deaths.get(int(band.get("band_id", HudConst.NO_BAND_ID)), "")
    if hunted != "" and _handoff_turn == _band_labor.current_turn():
        return HudAttentionVocab.DECLINE_REASON_KILLED_HUNTING_FORMAT % hunted.to_lower()
    if int(band.get("last_emigrated", 0)) > 0:
        return HudAttentionVocab.DECLINE_REASON_PEOPLE_LEAVING
    # `band_broke_away` names the band that LEFT (`band=`, `from=`, `to=`, `side=`), never the band it left, so no shrunk band can
    # be told it was the one: the break-away gives a reason to nobody.
    return ""

## This turn's non-age deaths of a band by cause (`{}` when the events of the turn have not arrived or none named it).
func _deaths_of(band: Dictionary) -> Dictionary:
    if _handoff_turn != _band_labor.current_turn():
        return {}
    return _deaths.get(int(band.get("band_id", HudConst.NO_BAND_ID)), {})
