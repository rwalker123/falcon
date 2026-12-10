extends Logger
## Counts the engine's own SCRIPT ERRORs, so a harness can fail on them.
##
## **WHY A HARNESS NEEDS THIS.** Godot prints a `SCRIPT ERROR` and ABORTS only the failing call, which
## answers its return type's default; the coroutine awaiting it carries on. A harness that is one long
## `await`ing walk therefore keeps going past the abort, never makes the claims the aborted state had
## left, and exits 0. Nothing in GDScript can catch the error itself, but the engine reports it to every
## registered `Logger`, and that is the one place an abort is visible from inside the run.
##
## `_log_error` can be called from any thread, so the tally is guarded by a mutex.

var _mutex := Mutex.new()
var _count := 0
var _first := ""

func _log_error(function: String, file: String, line: int, code: String, rationale: String,
		_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	if error_type != Logger.ERROR_TYPE_SCRIPT:
		return
	_mutex.lock()
	_count += 1
	if _first == "":
		_first = "%s:%d in %s: %s" % [file, line, function, rationale if rationale != "" else code]
	_mutex.unlock()

func count() -> int:
	_mutex.lock()
	var n := _count
	_mutex.unlock()
	return n

func first() -> String:
	_mutex.lock()
	var s := _first
	_mutex.unlock()
	return s
