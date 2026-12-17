extends RefCounted
class_name ScenarioListing

## **THE SCENARIO LISTING SEAM** — the Load pane's half of `list_scenarios` / `load_scenario`
## (`docs/plan_scenarios.md` §2.7, `.claude/rules/client/save-load-menu.md`).
##
## A scenario is a starting world the server builds from a file, offered beside the saved runs: the
## PUBLIC ones are built into the server and ship in every build, the DEVELOPER ones are local
## fixtures present only when the server finds the files on disk. The server tags each listing and
## sends the public ones first; this seam only splits them, it never decides which is which.
##
## Modelled on `SaveSlots` and for the same reasons — it owns no socket (the owner injects a sender and
## pumps replies into `deliver`), its request ids come from a block of `QueryRequestIds`, and a reply
## for an id it does not hold is ignored so one drained batch can be handed to every seam. It is NOT
## `WorkbenchScenarioHost`: that one routes a reply to the Callable that asked and carries no list
## state, no signal and no retry-aware failure split, which is what a pane needs.
##
## **A FAILED LISTING IS SILENT.** The saves area of the same pane already reports a dead connection;
## a second line from here would say the same thing twice. So a failure leaves both groups empty and
## the pane draws neither.

## The listing changed — landed, or failed and was cleared.
signal listing_changed
## A `load_scenario` was answered. `refusals` is the server's `"<path in file>: <reason>"` lines; it is
## empty on success and on a transport failure (`transport` tells those two apart from a refusal).
signal load_finished(path: String, ok: bool, transport: bool, refusals: Array)

const KIND_LIST := "list_scenarios"
const KIND_LOAD := "load_scenario"

const ERROR_TRANSPORT := "transport"

var _sender: Callable = Callable()
var _next_request_id: int = QueryRequestIds.REQUEST_ID_BASE
## request_id -> `{kind, path}` for the asks not yet answered.
var _inflight: Dictionary = {}
var _list_pending := false

## The public listings, then the developer ones, each `{path, name, note, public}` in the server's order.
var public_scenarios: Array = []
var developer_scenarios: Array = []
var load_in_flight := false


func _init() -> void:
	_next_request_id = QueryRequestIds.reserve_block()


func set_sender(sender: Callable) -> void:
	_sender = sender


## Ask for the listing. A refresh while one is in flight is dropped (the answer coming is to the same
## question). A send that fails clears the groups, which is what "show nothing" means.
func refresh() -> void:
	if _list_pending:
		return
	_list_pending = true
	if not _dispatch(KIND_LIST, ""):
		_list_pending = false
		_clear()


## Ask the server to build the scenario at `path`, EXACTLY as listed (a public one is
## `public:<file>.json`; never converted or disk-checked here). The answer arrives as `load_finished`.
func request_load(path: String) -> bool:
	if load_in_flight:
		return false
	load_in_flight = true
	if not _dispatch(KIND_LOAD, path):
		load_in_flight = false
		load_finished.emit(path, false, true, [])
		return false
	return true


func is_busy() -> bool:
	return load_in_flight


func has_any() -> bool:
	return not public_scenarios.is_empty() or not developer_scenarios.is_empty()


## The listing row for `path`, `{}` when it is not listed.
func entry_for(path: String) -> Dictionary:
	for group in [public_scenarios, developer_scenarios]:
		for entry in group:
			if String((entry as Dictionary).get("path", "")) == path:
				return entry as Dictionary
	return {}


func deliver(replies: Array) -> void:
	for reply_variant in replies:
		if reply_variant is Dictionary:
			_deliver_one(reply_variant as Dictionary)


func _dispatch(kind: String, path: String) -> bool:
	if not _sender.is_valid():
		return false
	_next_request_id += 1
	var request_id := _next_request_id
	_inflight[request_id] = {"kind": kind, "path": path}
	var ask := {"kind": kind}
	if kind == KIND_LOAD:
		ask["path"] = path
	if not bool(_sender.call(request_id, ask)):
		_inflight.erase(request_id)
		return false
	return true


func _deliver_one(reply: Dictionary) -> void:
	var request_id := int(reply.get("request_id", QueryRequestIds.NO_REQUEST_ID))
	if not _inflight.has(request_id):
		return
	var held: Dictionary = _inflight[request_id]
	_inflight.erase(request_id)
	var ok := bool(reply.get("ok", false))
	if String(held["kind"]) == KIND_LIST:
		_list_pending = false
		if ok:
			_split(reply.get("listings", []) as Array)
		else:
			_clear()
		return
	load_in_flight = false
	var refusals: Array = reply.get("refusals", []) as Array
	var error := String(reply.get("error", ""))
	# A dead socket says nothing about the ask and is the only failure worth retrying; every other
	# refusal is a statement about THIS scenario. One that came as a bare token still gets a line.
	var transport := not ok and refusals.is_empty() and (error == "" or error == ERROR_TRANSPORT)
	if not ok and refusals.is_empty() and not transport:
		refusals = [error]
	load_finished.emit(String(held["path"]), ok, transport, refusals)


func _split(listings: Array) -> void:
	public_scenarios = []
	developer_scenarios = []
	for entry_variant in listings:
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		if bool(entry.get("public", false)):
			public_scenarios.append(entry)
		else:
			developer_scenarios.append(entry)
	listing_changed.emit()


func _clear() -> void:
	public_scenarios = []
	developer_scenarios = []
	listing_changed.emit()
