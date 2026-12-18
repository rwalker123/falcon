extends Node

## Renders the playtest report's markup overlay and chat panel to `ui_preview_out/` (issue #1102).
## Run through the wrapper, windowed: `scripts/preview.sh res://tools/playtest_report_preview.tscn`.

const OUT_DIR := "res://ui_preview_out"
const SCRATCH := "user://playtest_preview_out"

func _save(name: String) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	RenderingServer.force_draw()
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(ProjectSettings.globalize_path(OUT_DIR).path_join(name + ".png"))

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.25, 0.4, 0.3)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)
	var demo := Button.new()
	demo.text = "A game button"
	demo.position = Vector2(80, 80)
	demo.size = Vector2(200, 60)
	add_child(demo)
	var report := PlaytestReport.new()
	report.reports_dir_override = ProjectSettings.globalize_path(SCRATCH).path_join(str(int(Time.get_unix_time_from_system())))
	add_child(report)
	await get_tree().process_frame
	report.open({"scan_root": self, "turn": 3})
	report._canvas.strokes = [PackedVector2Array([Vector2(60, 70), Vector2(300, 70), Vector2(300, 160), Vector2(60, 160), Vector2(62, 72)])]
	report._canvas.queue_redraw()
	await _save("playtest_markup")
	var path: String = report.send()
	var thread := path.get_base_dir()
	var f := FileAccess.open(thread.path_join("002-claude-steps.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"steps": [{"do": "click", "control": "A game button", "label": "Press the button"}, {"do": "wait_turn", "label": "Wait for the turn"}]}))
	f.close()
	f = FileAccess.open(thread.path_join("002-claude.md"), FileAccess.WRITE)
	f.store_string("## Playtest this\n\n1. Press **the button**\n2. Wait a turn\n\n- it should *not* crash")
	f.close()
	await get_tree().create_timer(PlaytestReport.POLL_SECONDS * 1.5).timeout
	await _save("playtest_chat")
	get_tree().quit(0)
