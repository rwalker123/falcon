extends Node
## Memory probe for #1138, loaded as an autoload through a temporary override.cfg (never from
## project.godot). Once the game scene is up it switches the Inspector's autoplay on, samples
## Godot's own monitors every SAMPLE_EVERY_TURNS turns to a CSV, and at TARGET_TURN prints the
## orphan nodes and quits so the exit leak report follows.
##
## Env: MEM_PROBE_OUT (csv path, required to arm), MEM_PROBE_TURNS (target, default 120),
## MEM_PROBE_EVERY (default 10), MEM_PROBE_LOG (the stack's log; when set, each printed orphan
## ROOT is described). Usage and the override.cfg it needs: `.claude/rules/client/test-harnesses.md`.

const DEFAULT_TARGET_TURN := 120
const DEFAULT_EVERY := 10
const POLL_SECONDS := 1.0
const INSPECTOR_PATH := "/root/Main/Inspector"

var _out_path := ""
var _target := DEFAULT_TARGET_TURN
var _every := DEFAULT_EVERY
var _next_sample := 0
var _start_turn := -1
var _accum := 0.0
var _done := false

func _ready() -> void:
	_out_path = OS.get_environment("MEM_PROBE_OUT")
	if _out_path == "":
		set_process(false)
		return
	var t := OS.get_environment("MEM_PROBE_TURNS")
	if t.is_valid_int():
		_target = int(t)
	var e := OS.get_environment("MEM_PROBE_EVERY")
	if e.is_valid_int():
		_every = int(e)
	var f := FileAccess.open(_out_path, FileAccess.WRITE)
	f.store_line("wall_s,turn,static_mb,static_max_mb,objects,resources,nodes,orphans,video_mb,texture_mb,buffer_mb,tree_nodes,top_classes")
	f.close()
	print("[mem_probe] armed: out=%s target=%d every=%d pid=%d" % [_out_path, _target, _every, OS.get_process_id()])

func _process(delta: float) -> void:
	if _done:
		return
	_accum += delta
	if _accum < POLL_SECONDS:
		return
	_accum = 0.0
	var insp := get_node_or_null(INSPECTOR_PATH)
	if insp == null:
		return
	var turn := int(insp.get("_last_turn"))
	if turn <= 0:
		return
	if _start_turn < 0:
		_start_turn = turn
		_next_sample = turn
		print("[mem_probe] world up at turn %d" % turn)
	# Keep autoplay running: it switches itself off on a failed advance.
	var timer: Timer = insp.get("autoplay_timer")
	if timer != null and timer.is_stopped() and turn < _target:
		insp.call("_on_autoplay_toggled", true)
	if turn >= _next_sample:
		_sample(turn)
		_next_sample = turn + _every
	if turn >= _target:
		_done = true
		insp.call("_on_autoplay_toggled", false)
		_sample(turn)
		print("[mem_probe] target reached at turn %d; orphan nodes follow" % turn)
		Node.print_orphan_nodes()
		await get_tree().process_frame
		_describe_orphans()
		get_tree().quit(0)

## Reads the orphan list Godot just printed back out of our own log (MEM_PROBE_LOG) and describes each ROOT:
## its class, script, name, text and tooltip, plus its child count, so a nameless node can be traced to its builder.
func _describe_orphans() -> void:
	var log_path := OS.get_environment("MEM_PROBE_LOG")
	if log_path == "":
		return
	var text := FileAccess.get_file_as_string(log_path)
	var start := text.rfind("[mem_probe] target reached")
	if start < 0:
		return
	var re := RegEx.new()
	re.compile("(?m)^(\\d+) - Stray Node: (\\S*) \\(Type: (\\w+)\\)")
	var seen := 0
	for m in re.search_all(text, start):
		var path := m.get_string(2)
		if path.count("/") > 1:
			continue
		var obj := instance_from_id(int(m.get_string(1)))
		if obj == null or not (obj is Node):
			continue
		var n := obj as Node
		var script_path := ""
		if n.get_script() != null:
			script_path = (n.get_script() as Script).resource_path
		var words := ""
		if n is Label:
			words = (n as Label).text
		elif n is Button:
			words = (n as Button).text
		elif n is RichTextLabel:
			words = (n as RichTextLabel).get_parsed_text().left(60)
		var tip := (n as Control).tooltip_text.left(60) if n is Control else ""
		print("[mem_probe] orphan root %s name=%s script=%s children=%d metas=%s text=%s tip=%s" % [
			n.get_class(), n.name, script_path, n.get_child_count(), str(n.get_meta_list()), words.c_escape(), tip.c_escape()])
		seen += 1
	print("[mem_probe] described %d orphan roots" % seen)

func _sample(turn: int) -> void:
	var counts := {}
	_count_tree(get_tree().root, counts)
	var total := 0
	for k in counts:
		total += int(counts[k])
	var keys := counts.keys()
	keys.sort_custom(func(a, b): return int(counts[a]) > int(counts[b]))
	var top := PackedStringArray()
	for i in range(mini(8, keys.size())):
		top.append("%s=%d" % [keys[i], counts[keys[i]]])
	var mb := 1.0 / (1024.0 * 1024.0)
	var line := "%d,%d,%.1f,%.1f,%d,%d,%d,%d,%.1f,%.1f,%.1f,%d,%s" % [
		Time.get_ticks_msec() / 1000,
		turn,
		Performance.get_monitor(Performance.MEMORY_STATIC) * mb,
		Performance.get_monitor(Performance.MEMORY_STATIC_MAX) * mb,
		Performance.get_monitor(Performance.OBJECT_COUNT),
		Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT),
		Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
		Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT),
		Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) * mb,
		Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) * mb,
		Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) * mb,
		total,
		" ".join(top),
	]
	var f := FileAccess.open(_out_path, FileAccess.READ_WRITE)
	f.seek_end()
	f.store_line(line)
	f.close()
	print("[mem_probe] " + line)

func _count_tree(n: Node, counts: Dictionary) -> void:
	var c := n.get_class()
	counts[c] = int(counts.get(c, 0)) + 1
	for ch in n.get_children(true):
		_count_tree(ch, counts)
