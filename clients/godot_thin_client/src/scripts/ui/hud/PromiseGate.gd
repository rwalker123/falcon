class_name PromiseGate
extends RefCounted

## **THE BREAK-PROMISE GATE** (#844). A player command that works a source we promised another people to leave
## asks first. The classifiers below say which commands those are, and mirror the sim exactly: a labor row on a
## patch, working, tile improvement or herd (`SourceRef::of_target`), a build on one (`of_build`), a tribe work on
## a tile, a denial raid on a herd and an approved proposal. A band-wide role, a road and a band improvement name
## no source, and neither does lowering or stopping a row. The classifiers are all-`static`; the instance owns the
## question, the dialog and what happens after each button.

const SOURCE_TILE := HudWarnVocab.SOURCE_TILE
const SOURCE_HERD := HudWarnVocab.SOURCE_HERD
const KIND_FORAGE := "forage"
const KIND_HUNT := "hunt"
const KIND_EXTRACT := "extract"
const KIND_TILE := "tile"
const NO_ROLLBACK := ""

var _host: Node
var _promised_to: Callable
var _send: Callable
var _rollback: Callable
var _dialog: ConfirmationDialog = null

## `promised_to(source) -> int` is the people we promised, or -1; `send(formatted) -> bool` puts the line on
## the wire; `rollback(method, payload)` takes back an optimistic write the player did not go through with.
func _init(host: Node, promised_to: Callable, send: Callable, rollback: Callable) -> void:
	_host = host
	_promised_to = promised_to
	_send = send
	_rollback = rollback

## The open question, for the harness.
func dialog() -> ConfirmationDialog:
	return _dialog if is_instance_valid(_dialog) else null

## Send `formatted`, asking first when `source` is one we promised to leave. **Returns whether the order is
## standing**: true when it was sent and also while the question is open, so the HUD's optimistic write is held
## and a confirmed order looks exactly like one that was never gated; `Cancel` (or a send that fails after
## `Break our promise`) takes the write back through `rollback_method`.
func send(formatted: Dictionary, source: Dictionary, rollback_method: String, payload: Dictionary) -> bool:
	if formatted.is_empty():
		return false
	var people := int(_promised_to.call(source)) if not source.is_empty() else -1
	if people < 0:
		return bool(_send.call(formatted))
	_close()
	var dialog := ConfirmationDialog.new()
	dialog.dialog_text = HudWarnVocab.BREAK_PROMISE_FORMAT % FactionMark.faction_name(people)
	dialog.ok_button_text = HudWarnVocab.BREAK_PROMISE_OK
	dialog.cancel_button_text = HudWarnVocab.BREAK_PROMISE_CANCEL
	dialog.title = HudWorkVocab.CONFIRM_DIALOG_TITLE
	HudStyle.apply_dialog(dialog)
	dialog.confirmed.connect(func() -> void:
		if not bool(_send.call(formatted)) and rollback_method != NO_ROLLBACK:
			_rollback.call(rollback_method, payload)
		dialog.queue_free())
	dialog.canceled.connect(func() -> void:
		if rollback_method != NO_ROLLBACK:
			_rollback.call(rollback_method, payload)
		dialog.queue_free())
	_host.add_child(dialog)
	dialog.popup_centered()
	_dialog = dialog
	return true

func _close() -> void:
	if is_instance_valid(_dialog):
		_dialog.queue_free()
	_dialog = null

# ---- which commands name a source ------------------------------------------------------------------

static func tile_source(x: int, y: int) -> Dictionary:
	return {"kind": SOURCE_TILE, "x": x, "y": y, "herd_id": ""}

static func herd_source(herd_id: String) -> Dictionary:
	return {"kind": SOURCE_HERD, "x": 0, "y": 0, "herd_id": herd_id}

## `assign_labor`, at ANY count: a count of 0 is `No max`, the way a row is opened, and only `stop_labor` ends one.
## A hunt kept by need (follow, no hands) asks too: such a row musters by itself.
static func labor_source(payload: Dictionary) -> Dictionary:
	var kind := String(payload.get("kind", "")).strip_edges().to_lower()
	var x := int(payload.get("x", -1))
	var y := int(payload.get("y", -1))
	match kind:
		KIND_FORAGE, KIND_EXTRACT, KIND_TILE:
			return tile_source(x, y) if x >= 0 and y >= 0 else {}
		KIND_HUNT:
			var herd_id := String(payload.get("herd_id", "")).strip_edges()
			return herd_source(herd_id) if herd_id != "" else {}
	return {}

## A declared build. `kind` is the source kind `Main` resolved for the verb; a road is no source.
static func improvement_source(payload: Dictionary, kind: String) -> Dictionary:
	if kind == HudRouteVocab.SOURCE_KIND_ROAD:
		return {}
	if kind == HudRouteVocab.SOURCE_KIND_HERD:
		var herd_id := String(payload.get("herd_id", "")).strip_edges()
		return herd_source(herd_id) if herd_id != "" else {}
	var x := int(payload.get("x", -1))
	var y := int(payload.get("y", -1))
	return tile_source(x, y) if x >= 0 and y >= 0 else {}

## A tribe work on a tile. Stopping one, the levy and the city commands name none.
static func tribe_source(payload: Dictionary) -> Dictionary:
	if String(payload.get(HudTribeVocab.ACTION_KEY, "")) != HudTribeVocab.COMMAND_WORK:
		return {}
	var x := int(payload.get("x", -1))
	var y := int(payload.get("y", -1))
	return tile_source(x, y) if x >= 0 and y >= 0 else {}

## A denial raid draws on its herd.
static func raid_source(payload: Dictionary) -> Dictionary:
	var herd_id := String(payload.get("fauna_id", "")).strip_edges()
	return herd_source(herd_id) if herd_id != "" else {}

## An approved proposal, and ONLY an approval (deferring never asks). A chief's offer names its tile on the band's own
## published row (`has_tile`); an offer with no tile builds on a band improvement or a herd the wire does not name, and
## names no source here. A tribe leader's offer names it in its key (`monument@x,y`, `storage:<rung>@x,y`); a road
## (`road:a-b`) is no source.
static func proposal_source(payload: Dictionary, band: Dictionary) -> Dictionary:
	if String(payload.get("action", "")) != HudTribeVocab.ORB_APPROVE:
		return {}
	var key := String(payload.get("build_key", "")).strip_edges()
	if bool(payload.get(HudTribeVocab.ORB_PROPOSAL_TRIBE_FLAG, false)):
		var at := key.rfind("@")
		if at < 0:
			return {}
		var parts := key.substr(at + 1).split(",")
		if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
			return {}
		return tile_source(int(parts[0]), int(parts[1]))
	for row in Array(band.get(HudAttentionVocab.CHIEF_PROPOSALS_KEY, [])):
		if not (row is Dictionary):
			continue
		var proposal: Dictionary = row
		if String(proposal.get(HudAttentionVocab.PROPOSAL_TRIGGER_KEY, "")) == HudAttentionVocab.PROPOSAL_TRIGGER_LAND_SHORTFALL:
			continue
		if not bool(proposal.get("has_tile", false)):
			return {}
		return tile_source(int(proposal.get("tile_x", -1)), int(proposal.get("tile_y", -1)))
	return {}
