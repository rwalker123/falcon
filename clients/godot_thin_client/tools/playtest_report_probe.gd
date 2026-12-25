extends Node

## **PLAYTEST REPORT PROBE** (issue #1102) - drives `PlaytestReport` over a synthetic frame with no server
## and no renderer, and asserts the folder it writes: published without `.partial`, all four files, a
## `marked.png` that differs from `clean.png`, one address per stroke - then the thread: a simulated Claude
## reply is picked up by the poll and rendered, a text follow-up lands as `003-ray.md`, and a reply that
## arrives with the panel closed raises the badge.
##
## The map path is exercised against a STUB map view that answers the `report_*` seam with a fixed
## square grid - it proves the closed/open stroke logic and the report plumbing, NOT the real hex maths
## in `MapView`, which needs a live world. Run as a scene (autoloads must register):
##   godot --headless --path clients/godot_thin_client res://tools/playtest_report_probe.tscn
## Exits 0 on PASS, 1 on FAIL.

const OUT_DIR := "user://playtest_probe_out"

const FRAME_SIZE := Vector2i(640, 360)
const FRAME_COLOR := Color(0.2, 0.3, 0.2, 1.0)
## Stub grid: square cells this many image pixels across.
const CELL_PX := 80.0
## The one control the UI stroke lands on.
const BUTTON_RECT := Rect2(20.0, 20.0, 120.0, 40.0)
const BUTTON_TEXT := "Probe Button"
## A loop around cells (3,2) and (4,2), and an open line across row 3. In image pixels.
const CLOSED_LOOP := [Vector2(230, 150), Vector2(410, 150), Vector2(410, 250), Vector2(230, 250), Vector2(232, 152)]
const OPEN_LINE := [Vector2(250, 280), Vector2(330, 280), Vector2(450, 280)]
const UI_STROKE := [Vector2(30, 30), Vector2(100, 35), Vector2(120, 50)]

## Viewport units per window pixel is 1/this.
const CONTENT_SCALE := 2.0
var _failures: Array[String] = []
var _pressed_a := 0
var _pressed_b := 0

class StubMap extends Node:
	## Image pixels per viewport unit; the stub grid is laid out in IMAGE pixels.
	var to_image := Vector2.ONE
	func report_view_state() -> Dictionary:
		return {"stub": true}
	func report_camera(_s: Dictionary) -> Dictionary:
		return {"zoom": 1.0}
	func hovered_tile() -> Vector2i:
		return Vector2i(3, 2)
	func report_hex_at(_s: Dictionary, p: Vector2) -> Vector2i:
		return Vector2i(int(p.x * to_image.x / CELL_PX), int(p.y * to_image.y / CELL_PX))
	func report_hex_center(_s: Dictionary, hex: Vector2i) -> Vector2:
		return (Vector2(hex) + Vector2(0.5, 0.5)) * CELL_PX / to_image
	func report_describe_hex(hex: Vector2i, _labor) -> Dictionary:
		return {"terrain": "Stub %d,%d" % [hex.x, hex.y]}

const STAMP_GAP_SECONDS := 1.1

func _ready() -> void:
	# A content scale of 2 makes viewport units differ from window pixels, so a synthesized click only
	# lands if the runner converts through the viewport's final transform like a real OS event.
	get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	get_window().content_scale_factor = CONTENT_SCALE
	await get_tree().process_frame
	var visible := get_viewport().get_visible_rect().size
	var to_image := Vector2(FRAME_SIZE) / visible
	var tree_root := Node.new()
	tree_root.name = "ProbeRoot"
	add_child(tree_root)
	var button := _make_button(tree_root, "ProbeButton", BUTTON_TEXT, BUTTON_RECT.position / to_image, BUTTON_RECT.size / to_image)
	button.pressed.connect(func() -> void: _pressed_a += 1)
	var second := _make_button(tree_root, "SecondButton", "Second", Vector2(BUTTON_RECT.position.x, BUTTON_RECT.end.y + 40.0) / to_image, BUTTON_RECT.size / to_image)
	second.pressed.connect(func() -> void: _pressed_b += 1)
	var stub := StubMap.new()
	stub.to_image = to_image
	tree_root.add_child(stub)

	var report := PlaytestReport.new()
	report.reports_dir_override = ProjectSettings.globalize_path(OUT_DIR).path_join(str(int(Time.get_unix_time_from_system())))
	add_child(report)
	var image := Image.create(FRAME_SIZE.x, FRAME_SIZE.y, false, Image.FORMAT_RGBA8)
	image.fill(FRAME_COLOR)
	report.open_with_image({"map_view": stub, "scan_root": tree_root, "turn": 7, "ports": {"command": 1}}, image)
	_expect(report.is_open(), "overlay is open after open_with_image")
	var path: String = report._finish([
		PackedVector2Array(CLOSED_LOOP), PackedVector2Array(OPEN_LINE), PackedVector2Array(UI_STROKE),
	], "the note, exactly\nas typed")

	var seq1 := PlaytestThread.seq_prefix(1)
	_expect(path != "" and path.ends_with("%s-ray.md" % seq1), "message 001-ray.md committed")
	var thread := path.get_base_dir()
	_expect(not FileAccess.file_exists(path + PlaytestThread.TMP_SUFFIX), "no .tmp left behind")
	for suffix in [PlaytestThread.MARKED_SUFFIX, PlaytestThread.CLEAN_SUFFIX, PlaytestThread.FACTS_SUFFIX]:
		_expect(FileAccess.file_exists(thread.path_join(seq1 + suffix)), "001%s exists" % suffix)
	var marked := Image.load_from_file(thread.path_join(seq1 + PlaytestThread.MARKED_SUFFIX))
	var clean := Image.load_from_file(thread.path_join(seq1 + PlaytestThread.CLEAN_SUFFIX))
	_expect(marked != null and clean != null and marked.get_data() != clean.get_data(), "marked.png differs from clean.png")
	_expect(clean != null and clean.get_data() == image.get_data(), "clean.png is the untouched frame")
	_expect(FileAccess.get_file_as_string(path) == "the note, exactly\nas typed", "001-ray.md is verbatim")
	var json: Variant = JSON.parse_string(FileAccess.get_file_as_string(thread.path_join(seq1 + PlaytestThread.FACTS_SUFFIX)))
	_expect(json is Dictionary, "001-facts.json parses")
	if json is Dictionary:
		_check_report(json)
	_expect(report.is_panel_open() and report.thread_dir() == thread, "chat panel opened on the new thread")

	# Claude replies into the folder; the open panel must pick it up within the poll window.
	var reply := "## Try this\n\nWalk the band **east**."
	_write(thread.path_join("002-claude.md"), reply)
	await get_tree().create_timer(PlaytestReport.POLL_SECONDS * 2.5).timeout
	var panel: PlaytestChatPanel = report._panel
	_expect(panel.rendered_claude_texts.size() == 1 and panel.rendered_claude_texts[0] == reply,
		"panel rendered the reply within the poll window")

	# A text-only follow-up is 003-ray.md with no attachments.
	panel.set_input_text("fix it")
	panel.submit()
	var third := PlaytestThread.seq_prefix(3)
	_expect(FileAccess.get_file_as_string(thread.path_join(third + "-ray.md")) == "fix it", "003-ray.md written")
	for suffix in [PlaytestThread.MARKED_SUFFIX, PlaytestThread.CLEAN_SUFFIX, PlaytestThread.FACTS_SUFFIX]:
		_expect(not FileAccess.file_exists(thread.path_join(third + suffix)), "003%s absent" % suffix)

	# Panel closed: a new reply raises the badge, and the badge reopens the panel.
	report.close_panel()
	_expect(report._badge.visible and report._badge.text == PlaytestReport.BADGE_IDLE_TEXT,
		"closed panel leaves the reopen button up, idle wording")
	_write(thread.path_join("004-claude.md"), "Done.")
	await get_tree().create_timer(PlaytestReport.POLL_SECONDS * 2.5).timeout
	_expect(report._badge.visible and report._badge.text == PlaytestReport.BADGE_TEXT,
		"badge reads as a reply for one that landed while the panel was closed")
	report._badge.pressed.emit()
	_expect(report.is_panel_open() and not report._badge.visible, "badge reopens the panel")
	_expect(report._panel.offset_bottom == -PlaytestChatPanel.ORB_CLEARANCE, "panel ends above the turn orb")
	_expect(PlaytestThread.next_seq(thread) == 5, "next sequence is 1 + highest present")

	# ---- step script: real synthesized clicks, a missing target stops the run -------------------------
	_write(thread.path_join("005-claude-steps.json"), JSON.stringify({"steps": [
		{"do": "click", "control": "ProbeRoot > ProbeButton", "label": "Press the first button"},
		{"do": "click", "control": "ProbeRoot > NoSuchButton", "label": "Press a missing one"},
		{"do": "click", "control": "ProbeRoot > SecondButton", "label": "never reached"},
	]}))
	_write(thread.path_join("005-claude.md"), "Steps below.")
	await get_tree().create_timer(PlaytestReport.POLL_SECONDS * 2.5).timeout
	await report.run_steps(thread.path_join("005-claude-steps.json"))
	_expect(_pressed_a == 1, "step 1 pressed the first button through synthesized input (got %d)" % _pressed_a)
	_expect(_pressed_b == 0, "a run stops at the first missing target")
	var run: Variant = JSON.parse_string(FileAccess.get_file_as_string(thread.path_join("005-run.json")))
	_expect(run is Dictionary and run["outcome"] == "not_found", "005-run.json records not_found")
	if run is Dictionary:
		var statuses: Array = []
		for r in run["results"]:
			statuses.append(r["status"])
		_expect(statuses == ["ok", "not_found"], "per-step statuses: %s" % str(statuses))
	var auto := FileAccess.get_file_as_string(thread.path_join("006-ray.md"))
	_expect(auto.begins_with("Ran steps 1-1 of 3; step 2 not found"), "auto message wakes the session: '%s'" % auto)

	_write(thread.path_join("007-claude-steps.json"), JSON.stringify({"steps": [
		{"do": "click", "control": "ProbeRoot > SecondButton", "label": "Press the second"},
		{"do": "describe_ui", "label": "Look at the UI"},
		{"do": "wait", "seconds": 0.1},
	]}))
	_write(thread.path_join("007-claude.md"), "More steps.")
	await report.run_steps(thread.path_join("007-claude-steps.json"))
	_expect(_pressed_b == 1, "second run pressed the second button")
	_expect(FileAccess.get_file_as_string(thread.path_join("008-ray.md")) == "Ran all 3 steps.", "all-steps message")
	var ui: Variant = JSON.parse_string(FileAccess.get_file_as_string(thread.path_join("007-ui.json")))
	var chains: Array = []
	if ui is Array:
		for entry in ui:
			chains.append(entry["chain"])
	_expect(_any_ends_with(chains, "ProbeRoot > ProbeButton") and _any_ends_with(chains, "ProbeRoot > SecondButton"), "007-ui.json lists the buttons")
	await _check_side_threads(report, panel)
	_check_loop_shapes()
	_finish()

func _any_ends_with(items: Array, tail: String) -> bool:
	for item in items:
		if String(item).ends_with(tail):
			return true
	return false

func _make_button(parent: Node, node_name: String, text: String, pos: Vector2, size: Vector2) -> Button:
	var b := Button.new()
	b.name = node_name
	b.text = text
	b.position = pos
	b.size = size
	parent.add_child(b)
	return b

func _write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()

func _check_report(json: Dictionary) -> void:
	_expect(int(json.get("turn", -1)) == 7, "turn recorded")
	_expect(json.get("hovered_hex", {}).get("hex", "") == "3,2", "hovered hex recorded")
	var strokes: Array = json.get("strokes", [])
	_expect(strokes.size() == 2 + 1, "three strokes recorded")
	if strokes.size() != 3:
		return
	var closed: Dictionary = strokes[0]
	_expect(closed["kind"] == "map" and closed["closed"] == true, "loop is a closed map stroke")
	var inside: Array = []
	for row in closed.get("hexes", []):
		inside.append(row["hex"])
	_expect(inside.has("3,2") and inside.has("4,2") and not inside.has("3,3"), "loop lists the hexes inside it: %s" % str(inside))
	var open: Dictionary = strokes[1]
	var crossed: Array = []
	for row in open.get("hexes", []):
		crossed.append(row["hex"])
	_expect(open["kind"] == "map" and open["closed"] == false, "line is an open map stroke")
	_expect(crossed.has("3,3") and crossed.has("4,3") and crossed.has("5,3"), "line lists the hexes it crosses: %s" % str(crossed))
	var ui: Dictionary = strokes[2]
	_expect(ui["kind"] == "ui" and ui["ui"]["text"] == BUTTON_TEXT, "stroke on a control addresses the control")
	_expect(String(ui["ui"]["path"]).ends_with("ProbeButton"), "ui address carries the node path")

## Hand-drawn loop shapes, on a plain 100 px grid (hex = floor(p / 100), centre at +50). Found in the
## first live playtest: a circle that OVERSHOOTS its start and crosses itself read as an open line and
## listed every hex it touched.
const LOOP_CELL := 100.0
const LOOP_STEPS := 48

func _check_loop_shapes() -> void:
	var hex_at := func(p: Vector2) -> Vector2i: return Vector2i(int(floor(p.x / LOOP_CELL)), int(floor(p.y / LOOP_CELL)))
	var hex_center := func(h: Vector2i) -> Vector2: return Vector2(h) * LOOP_CELL + Vector2.ONE * LOOP_CELL * 0.5
	var target := Vector2(250.0, 250.0)
	# 1.4 turns around the centre of hex (2,2): ends a long way from where it started, crossing itself.
	var overshoot := _arc(target, 45.0, TAU * 1.4)
	_expect(overshoot[0].distance_to(overshoot[overshoot.size() - 1]) > PlaytestStrokeAddress.CLOSED_STROKE_GAP_PX,
		"overshoot fixture really ends far from its start")
	_expect(PlaytestStrokeAddress.is_closed(overshoot), "an overshooting, self-crossing circle is closed")
	var inside := PlaytestStrokeAddress.hexes_for_stroke(overshoot, hex_at, hex_center)
	_expect(inside == [Vector2i(2, 2)], "overshooting circle lists only the hex inside it: %s" % str(inside))
	# A tight loop round a marker off the hex centre encloses no centre: it points at the hex it is in.
	var tight := _arc(Vector2(220.0, 220.0), 12.0, TAU * 1.2)
	var tight_hexes := PlaytestStrokeAddress.hexes_for_stroke(tight, hex_at, hex_center)
	_expect(tight_hexes == [Vector2i(2, 2)], "a tight loop missing every centre names the hex it sits in: %s" % str(tight_hexes))
	# A gentle curve is still an open line.
	var curve := _arc(target, 150.0, TAU * 0.3)
	_expect(not PlaytestStrokeAddress.is_closed(curve), "a gentle curve stays open")

func _arc(center: Vector2, radius: float, sweep: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in range(LOOP_STEPS + 1):
		var angle := sweep * float(i) / float(LOOP_STEPS)
		points.append(center + Vector2(cos(angle), sin(angle)) * radius)
	return points

## Side issue -> message: the folder has the `side` marker and 001-ray.md; New -> message: no marker.
## Thread names are second-resolution stamps, so each new thread waits out the second.
func _check_side_threads(report: PlaytestReport, panel: PlaytestChatPanel) -> void:
	await get_tree().create_timer(STAMP_GAP_SECONDS).timeout
	panel.side_requested.emit()
	_expect(report._panel_title() == PlaytestReport.NEW_SIDE_TITLE, "pending side thread is titled as such")
	panel.set_input_text("unrelated bug")
	panel.submit()
	var side_dir := report.thread_dir()
	_expect(side_dir != "" and PlaytestThread.is_side(side_dir), "side thread has the side marker")
	_expect(FileAccess.file_exists(side_dir.path_join(PlaytestThread.SIDE_MARKER)), "side file exists")
	_expect(FileAccess.file_exists(side_dir.path_join("001-ray.md")), "side thread has 001-ray.md")
	_expect(PlaytestThread.next_seq(side_dir) == 2 and PlaytestThread.messages(side_dir).size() == 1,
		"the marker is not a message or sequence")
	_expect(report._panel_title() == PlaytestReport.SIDE_TITLE_FORMAT % side_dir.get_file(), "side thread title")
	await get_tree().create_timer(STAMP_GAP_SECONDS).timeout
	panel.new_requested.emit()
	_expect(report._panel_title() == PlaytestReport.NEW_THREAD_TITLE, "pending plain thread title")
	panel.set_input_text("related")
	panel.submit()
	var plain_dir := report.thread_dir()
	_expect(plain_dir != side_dir and not PlaytestThread.is_side(plain_dir), "New thread has no side marker")
	_expect(FileAccess.file_exists(plain_dir.path_join("001-ray.md")), "plain thread has 001-ray.md")

func _expect(ok: bool, what: String) -> void:
	if not ok:
		_failures.append(what)
		print("FAIL ", what)

func _finish() -> void:
	if _failures.is_empty():
		print("PASS playtest_report_probe")
		get_tree().quit(0)
	else:
		print("FAIL playtest_report_probe: %d failure(s)" % _failures.size())
		get_tree().quit(1)
