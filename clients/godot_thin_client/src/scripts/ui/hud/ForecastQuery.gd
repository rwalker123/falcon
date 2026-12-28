extends RefCounted
class_name ForecastQuery

## **THE FORECAST QUERY SEAM** — the client's half of the command socket's second direction
## (`sim_runtime/proto/command.proto` → "THE QUERY CHANNEL").
##
## The two pre-launch raid forecasts used to ride the per-turn snapshot: every huntable herd carried a
## (floor × party) table and a (party) table, pre-computed for ONE kit over a FRESH component set. They
## were ~93% of a turn's capture and they were WRONG for anyone who had worn their gear or picked
## another kit. The sheets now ASK, and are answered for their exact (band, kit, party, floor).
##
## **WHY IT IS ITS OWN OBJECT.** Three sheets across two controllers compose a raid — the Band panel's
## hunting-party and denial forms and the herd drawer's expedition branch — and every one of them needs
## the same four things: a request id, a rule for which reply is still wanted, a rule for what to show
## while waiting, and a re-render when the answer lands. That is a seam, not a helper, and two copies of
## it would drift the moment one sheet learned to keep its last answer and the other did not.
##
## **IT OWNS NO SOCKET.** `Main` injects a sender and pumps the replies in (`set_sender` / `deliver`),
## the coordinator-mediation rule: this layer is reachable from the HUD, and the HUD does not reach the
## network. That also makes every state below drivable from a harness with no server at all.
##
## **A QUERY TRIGGERS NO SNAPSHOT.** The server deliberately skips its re-capture for a question that
## changed nothing. The reply IS the render input, so a sheet must never wait on a frame — it waits
## here, and `answered` is what tells it to rebuild.

## Emitted on the main thread when a subject's answer changes — landed, failed, or went stale enough to
## stop being shown. The sheets rebuild off it; the payload is the SUBJECT, not the answer, so a
## listener re-reads through `view()` and cannot render a reply the seam has already superseded.
signal answered(subject: String)

# ---- the questions, spelled as `bridge/query.rs` matches them -------------------------------------
const KIND_DENIAL_RAID := "denial_raid_forecast"
## **THE RESIDENT CREW'S TAKE CURVE** — one row per crew size, each row the WHOLE crew's animals per
## turn with the engagement, the retreat and the FIGHT already resolved. It is the Assign Herders
## panel's question, and it is not the trip sheet's: a raid is priced at
## `combat_config.expedition_danger_multiplier` and a band hunting its own range is not, so the two
## replies differ by half again in the fight term and neither may borrow the other's rows.
const KIND_HUNT_CREW_TAKE := "hunt_crew_take"
## **THE WORK PARTY'S QUESTION** — what a crew brings HOME per turn off a source past the band's
## apron, how far it walks, how many are on the road at a time and when the first load lands. One kind
## for every web; the ask's `source_kind` says which (`bridge/query.rs` refuses any other value).
## An `extract` ask names its deposit by tile AND `material`, and its reply's `rate_home` is in that
## material's own units, not food.
const KIND_WORK_PARTY := "work_party_forecast"
const WORK_PARTY_SOURCE_HUNT := "hunt"
const WORK_PARTY_SOURCE_FORAGE := "forage"
const WORK_PARTY_SOURCE_EXTRACT := "extract"
## **THE DEPOSIT SHEET'S CREW CURVE** (issue #663) — one row per crew size, each the WHOLE crew's cut
## this turn at the working's standing rung with the band's kit applied (its carry capping the cut),
## how many whole kits the crew holds, and what they would cut once the working stands one rung up. The deposit twin of
## `KIND_HUNT_CREW_TAKE`, keyed the same way: on the band's pool, so a stepper tick asks nothing new.
const KIND_DEPOSIT_CREW_TAKE := "deposit_crew_take"
## **THE PATCH SHEET'S CREW CURVE** — one row per crew `{workers, take, keep_hands}`, `take` next
## turn's provisions by the hands the patch's keeping leaves. Asked on a KEPT patch only, keyed like
## the deposit curve: on the band's pool, so a stepper tick asks nothing new.
const KIND_FORAGE_CREW_TAKE := "forage_crew_take"
## **THE STAFFING PREVIEW** - a dry run of the sim's real staffing with a not-yet-worked row added at the
## sheet's Priority / Max / floor / kit: the crew the command will give it, and which rows give hands up.
## The ask names its source the way the work-party ask does (`source_kind` + address). Keyed on the
## Priority and Max beside the curve's terms, so changing either on the sheet re-asks.
const KIND_STAFFING_PREVIEW := "staffing_preview"
## **A HEADQUARTERS' COMMAND RANGE** (#956): `{faction_id, unit, leader (0 = its own), x, y}`; the client never
## works out range, reach or percent itself (`LeaderController.range_view`).
const KIND_COMMAND_RANGE := "command_range"

# ---- what a sheet gets back -----------------------------------------------------------------------

## An exact answer for the composed key. Render the numbers.
const STATE_READY := "ready"

## An answer is in flight and there is nothing honest to show yet — first open on a subject, or a
## re-query whose previous answer has aged past `STALE_AFTER_MSEC`. Render the placeholder.
const STATE_PENDING := "pending"

## The server refused, or the round trip failed. Render the terse failure, never blank numbers.
const STATE_FAILED := "failed"

## **HOW LONG A SUPERSEDED ANSWER MAY STAND WHILE ITS REPLACEMENT IS IN FLIGHT.**
##
## A stepper tick changes the composed key, so strictly there is no answer for what is on screen. But
## the round trip is local and typically sub-frame, and blanking a sheet's numbers on every `+` press
## is a worse lie than showing the previous party's for one frame — it reads as "this raid has no
## forecast". So the last answer for the same SUBJECT stands while the new one flies.
##
## Past this it stops standing. The threshold is what keeps "briefly one tick behind" from becoming
## "quietly showing a number for a party you are not sending": beyond it the sheet says it is waiting.
const STALE_AFTER_MSEC := 400

## **HOW LONG A TRANSPORT FAILURE STANDS BEFORE THE SAME QUESTION MAY BE PUT AGAIN.**
##
## A refusal the SERVER spelled (`sim_runtime::commands::query_error` — `unknown_herd`, `unknown_kit`,
## `kit_wrong_job`, `invalid_floor`, `invalid_party`, `invalid_crew`, `unknown_band`,
## `no_active_world`) is a statement about the QUESTION, and the sheet composed that question out of
## the band, herd, kit and party it is already rendering. Re-asking cannot change the answer, so a
## server token is never re-asked at all — `ask` runs once per render, and retrying there would spin
## the socket instead of fixing anything.
##
## **NONE OF THEM GETS PROSE OF ITS OWN, and `invalid_crew` did not change that** — see
## `HudComposeVocab.FORECAST_FAILED_FORMAT`: every one of these is a CLIENT bug if it ever fires in
## normal play, so the token rides one honest failure line rather than earning a sentence for a state
## the UI is built to make unreachable. What `invalid_crew` earned instead is the clamp that stops the
## client asking for it at all (`DrawerComposeController._crew_take_workers`).
##
## `QUERY_ERROR_TRANSPORT` says nothing about the question. A refused connect, the worker's read
## timeout, a decode error, a HUD standing up before `Main` has a command client — every one of them
## heals on its own, and none of them is evidence that this question is bad. Held forever, a server
## restarted with a compose sheet open leaves that sheet reading `No forecast available (transport)`
## for the rest of the session, and the player's only escape is to change kit, party or floor. So it
## is asked again once this has elapsed since the failure landed: long enough that an unreachable
## server costs one question every few seconds rather than one per frame, short enough that a server
## coming back is picked up while the sheet is still open.
const TRANSPORT_RETRY_AFTER_MSEC := 2000

## The id of a request that was never made. `0` is never issued — the sequence starts at 1 — so it can
## be told apart from a real reply.
const NO_REQUEST_ID := 0

var _sender: Callable = Callable()
var _next_request_id: int = NO_REQUEST_ID
## subject -> {"answer": Dictionary, "answer_key": String, "asked_key": String, "asked_id": int,
##             "asked_at": int, "error": String, "error_key": String, "error_at": int}
var _subjects: Dictionary = {}
## request_id -> subject, for the reply that has not landed yet.
var _inflight: Dictionary = {}

## Inject the transport. `sender` is `func(request_id: int, ask: Dictionary) -> bool` — true when the
## question reached the socket. Nothing here is sent until one is set, so a HUD standing up before the
## command client exists simply asks nothing.
func set_sender(sender: Callable) -> void:
	_sender = sender

## **THE SUBJECT KEY — what "the same forecast, re-asked" means.** Kind + band + herd, and deliberately
## NOT the kit, party or floor: those are exactly the things a player changes while looking at one
## sheet, and they are what the stale-answer rule exists to smooth over. Changing HERD is a different
## question, and its previous answer must never be shown against it.
static func subject_of(kind: String, band_id: int, herd_id: String) -> String:
	return "%s:%d:%s" % [kind, band_id, herd_id]

## …and the exact key, which adds everything the answer actually depends on. Two renders with the same
## key ask nothing new; any difference is a fresh question.
##
## **A CURVE KEYS ON ITS CAP, NOT ON THE COMPOSED CREW** (`KIND_HUNT_CREW_TAKE`). That reply carries
## one row per crew from 1 to `max_workers`, so stepping the stepper does not change the question —
## and keying it on the stepper would put a fresh round trip behind every `+` press for an answer the
## seam is already holding. The parameter is the crew term either way, which is why there is one
## `key_of` rather than a second spelling of it.
##
## > #### ⛔ THE BAND'S GEAR IS A KEY TERM, AND ITS ABSENCE WAS A REPORTED BUG
## >
## > Two ASSIGN HUNTERS sheets for one band and herd at one crew of 3 — one fully kitted, one reading
## > `1 of 3 Stalking kits available` — rendered a **byte-identical** NEXT TURN panel. The server was
## > never wrong: it prices the curve off the band's live wear and publishes `armed_crew` so the
## > plateau can be explained. **The client never asked again.** This key was band · herd · kit ·
## > party · floor, the gear appeared nowhere in it, and `ask` returns early whenever the key it holds
## > an answer for matches — so the first answer stood for the session however the ledger changed.
##
## `band` and `kits` are what the gear term is folded out of, through
## `KitRoster.gear_fingerprint` — the ONE producer, which carries what is in the fingerprint and why
## the gear's CONDITION deliberately is not. **They are required arguments on purpose**: a caller left
## on the old arity would keep the stale answer at its own surface and nothing would say so, so the
## signature is one that cannot compile half-updated.
static func key_of(subject: String, kit_id: String, party_workers: int, floor: float,
		band: Dictionary, kits: Array) -> String:
	return "%s:%s:%d:%f:%s" % [subject, kit_id, party_workers, floor,
		KitRoster.gear_fingerprint(kits, kit_id, band)]

## The staffing preview's exact key: the curve key's terms (kit, Max as the crew term, floor, gear) plus
## the Priority and whatever the source adds (a patch's ticked plants).
static func preview_key_of(subject: String, kit_id: String, max_workers: int, floor: float,
		priority: String, band: Dictionary, kits: Array, extra: String = "") -> String:
	return "%s:priority=%s%s" % [key_of(subject, kit_id, max_workers, floor, band, kits), priority,
		extra]

## **ASK, IDEMPOTENTLY.** Call it on every render of a sheet: a key already answered or already in
## flight sends nothing, so the sheets do not need to remember what they asked. `params` is the
## `QueryCommand` payload minus the `kind`, which `kind` supplies.
func ask(kind: String, subject: String, key: String, params: Dictionary) -> void:
	var entry: Dictionary = _subjects.get(subject, {})
	if String(entry.get("answer_key", "")) == key or String(entry.get("asked_key", "")) == key:
		return
	if String(entry.get("error_key", "")) == key and not _retry_is_due(entry):
		# A question the SERVER refused is not re-asked at all, and a round trip that FAILED is not
		# re-asked on every rebuild — see `TRANSPORT_RETRY_AFTER_MSEC` for which is which.
		return
	if not _sender.is_valid():
		return
	_next_request_id += 1
	var request_id := _next_request_id
	var ask_payload := params.duplicate()
	ask_payload["kind"] = kind
	entry["asked_key"] = key
	entry["asked_id"] = request_id
	entry["asked_at"] = Time.get_ticks_msec()
	_subjects[subject] = entry
	_inflight[request_id] = subject
	if not bool(_sender.call(request_id, ask_payload)):
		_inflight.erase(request_id)
		_fail(subject, key, HudComposeVocab.QUERY_ERROR_TRANSPORT)

## What to render for `key` right now: `{"state", "answer", "error"}`. `answer` is `{}` in every state
## but `STATE_READY`, so a caller that ignores `state` renders nothing rather than zeros.
##
## **A STALE ANSWER COMES BACK AS `STATE_READY` AND IS NOT MARKED**, within `STALE_AFTER_MSEC`. It is
## the previous tick's numbers for the same subject, on screen for a fraction of a frame; a badge
## saying so would flicker harder than the numbers it apologises for. Past the threshold it is not
## returned at all — see the const.
func view(subject: String, key: String) -> Dictionary:
	return _view(subject, key, true)

## **THE SAME READ WITH THE STALE ARM CLOSED** — for a control whose MOTION is the question.
##
## The stale window is a bargain struck for the STEPPER: a `+` press moves the crew by one, the
## previous crew's row is within a hand of the new one, and showing it for a frame beats blanking the
## readout on every press. **A HARVEST-FLOOR DRAG is not that gesture.** The floor bounds the room the
## whole curve is computed against, so the rows asked at the floor the drag STARTED from are not "one
## tick behind" — they are the answer to a question the player has already left.
##
## And a drag RE-ASKS as it moves, which is what makes the stale arm actively wrong here rather than
## merely generous: every ask re-stamps `asked_at`, so read through `view` the window would renew for
## the whole length of the drag and the sheet would state the starting floor's take, confidently, until
## the player let go. That is the defect the drag-time re-ask exists to close, wearing the fix's face.
##
## So a dragging sheet reads HERE: an answer stands only for the key it was actually asked at, and
## anything else is `STATE_PENDING` — the take line then says it is waiting, which is honest.
func view_exact(subject: String, key: String) -> Dictionary:
	return _view(subject, key, false)

func _view(subject: String, key: String, accept_stale: bool) -> Dictionary:
	var entry: Dictionary = _subjects.get(subject, {})
	if entry.is_empty():
		return {"state": STATE_PENDING, "answer": {}, "error": ""}
	if String(entry.get("answer_key", "")) == key:
		return {"state": STATE_READY, "answer": entry.get("answer", {}), "error": ""}
	if String(entry.get("error_key", "")) == key:
		return {"state": STATE_FAILED, "answer": {}, "error": String(entry.get("error", ""))}
	var answer: Dictionary = entry.get("answer", {})
	if accept_stale and not answer.is_empty() and String(entry.get("asked_key", "")) == key \
			and Time.get_ticks_msec() - int(entry.get("asked_at", 0)) < STALE_AFTER_MSEC:
		return {"state": STATE_READY, "answer": answer, "error": ""}
	return {"state": STATE_PENDING, "answer": {}, "error": ""}

## **HAS THIS QUESTION STOPPED BEING IN FLIGHT?** — true for an answer and for a refusal, false only
## while one is still coming.
##
## It exists for the ONE-SHOT problem, and the sheets' crew auto-fill is what has it: a promise to fill
## the stepper with the SIM'S plateau is a promise about a number that rides the reply, while the render
## that ARMS the one-shot is by construction the render that has just asked. Spending it there fills the
## party from the no-answer fallback and the real answer lands a frame later with nothing left to apply
## it to — the fill silently becomes "as many hands as the band has", which is a different promise.
##
## **A FAILURE COUNTS AS SETTLED**, deliberately: a question that will never be answered must not leave
## a one-shot armed for the rest of the composing act.
static func answer_settled(view: Dictionary) -> bool:
	return String(view.get("state", STATE_PENDING)) != STATE_PENDING

## Pump the native drain (`CommandBridge.poll_query_replies`) in. Called once a frame by `Main`; an
## empty array is the ordinary case and costs nothing.
func deliver(replies: Array) -> void:
	for reply_variant in replies:
		if reply_variant is Dictionary:
			_deliver_one(reply_variant as Dictionary)

## **A SUBJECT WHOSE STALE WINDOW HAS JUST CLOSED HAS TO REDRAW.** Nothing else would tell it: no reply
## landed, so `deliver` emits nothing, and a sheet showing a superseded answer would keep showing it
## until the player touched something. Called from the same per-frame pump.
func expire_stale() -> void:
	var now := Time.get_ticks_msec()
	for subject in _subjects:
		var entry: Dictionary = _subjects[subject]
		if String(entry.get("asked_key", "")) == "" or entry.get("answer", {}).is_empty():
			continue
		if bool(entry.get("stale_announced", false)):
			continue
		if now - int(entry.get("asked_at", 0)) >= STALE_AFTER_MSEC:
			entry["stale_announced"] = true
			_subjects[subject] = entry
			answered.emit(String(subject))

## **FORGET EVERYTHING — the world boundary** (`HudLayer.reset_world_state`, itself driven by
## `Main._reset_per_world_state`; the shared contract is `.claude/rules/core_sim/world-handoff.md`).
##
## **THE COMPOSED KEY CANNOT TELL TWO WORLDS APART, and neither half of it is unlucky enough to.** A
## subject is kind + band + herd: band ids restart low in a new world, and a herd id is derived from
## its species and index (`herd_red_deer_00`), so a fresh world hands out the same handles the last one
## used. Opening that band's sheet at the same kit, party and floor therefore matches `answer_key`
## exactly, and the sheet renders the PREVIOUS world's numbers as `STATE_READY`. A held failure is
## worse: `ask` refuses to re-put a question it holds a server refusal for, so one stale `unknown_herd`
## would stick to the new world's sheet for good.
##
## `_next_request_id` deliberately does NOT reset — the sequence stays monotonic across worlds, so a
## reply from the old world cannot collide with a new request's id. It is dropped either way, `deliver`
## answering only ids still in `_inflight`.
func reset() -> void:
	_subjects.clear()
	_inflight.clear()

func _deliver_one(reply: Dictionary) -> void:
	var request_id := int(reply.get("request_id", NO_REQUEST_ID))
	if not _inflight.has(request_id):
		return
	var subject := String(_inflight[request_id])
	_inflight.erase(request_id)
	var entry: Dictionary = _subjects.get(subject, {})
	# **DROP A REPLY THE SHEET HAS MOVED PAST.** The player stepped the party twice while the first
	# answer was in flight; landing it now would overwrite the newer question's key with older numbers
	# and the sheet would settle on the wrong party. The id that is still wanted is the one recorded
	# when the CURRENT key was asked.
	if int(entry.get("asked_id", NO_REQUEST_ID)) != request_id:
		return
	var key := String(entry.get("asked_key", ""))
	if not bool(reply.get("ok", false)):
		_fail(subject, key, String(reply.get("error", HudComposeVocab.QUERY_ERROR_TRANSPORT)))
		return
	entry["answer"] = reply
	entry["answer_key"] = key
	entry["asked_key"] = ""
	entry["asked_id"] = NO_REQUEST_ID
	entry["stale_announced"] = false
	entry["error"] = ""
	entry["error_key"] = ""
	_subjects[subject] = entry
	answered.emit(subject)

## **MAY THE FAILURE THIS ENTRY HOLDS BE ASKED AGAIN?** — the transport token, and only once
## `TRANSPORT_RETRY_AFTER_MSEC` has passed since it landed. Every other token is the server's own
## refusal vocabulary and is held for good.
##
## **A RETRY DOES NOT CLEAR THE FAILURE**, and `ask` deliberately leaves `error_key` standing: `view`
## answers `STATE_FAILED` for as long as it is there, so the sheet keeps showing the terse failure
## until an answer actually lands. A server coming back is then ONE transition on screen rather than a
## flicker out to the pending placeholder and back.
func _retry_is_due(entry: Dictionary) -> bool:
	if String(entry.get("error", "")) != HudComposeVocab.QUERY_ERROR_TRANSPORT:
		return false
	return Time.get_ticks_msec() - int(entry.get("error_at", 0)) >= TRANSPORT_RETRY_AFTER_MSEC

func _fail(subject: String, key: String, token: String) -> void:
	var entry: Dictionary = _subjects.get(subject, {})
	entry["error"] = token
	entry["error_key"] = key
	# When the failure landed, which is what the transport retry counts from. Re-stamped on every
	# failure, so a retry that fails again waits the whole interval out rather than the remains of it.
	entry["error_at"] = Time.get_ticks_msec()
	entry["asked_key"] = ""
	entry["asked_id"] = NO_REQUEST_ID
	# The previous answer goes with the failure: it was for another party, and standing it beside a
	# failure line would present stale numbers as the answer to a question that was refused.
	entry["answer"] = {}
	entry["answer_key"] = ""
	_subjects[subject] = entry
	answered.emit(subject)
