extends CanvasLayer

## **THE INSPECTOR AS `Main._send_runtime_command` SEES IT**: a `CanvasLayer` with `send_runtime_command`, recording what it was
## handed instead of writing a socket. `Main.inspector` is typed `CanvasLayer`, so this is what lets the preview stand `Main`
## up without its scene and reach the REAL send path (`_on_hud_supply_command` -> `_send_formatted_command` ->
## `_send_runtime_command`). Answers `true`, as a transport that took the line does.

## `[{line, message}]`, oldest first.
var sent: Array = []

func send_runtime_command(line: String, success_message: String, _ack_kind: String = "") -> bool:
    sent.append({"line": line, "message": success_message})
    return true
