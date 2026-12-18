class_name PlaytestReportWriter
extends RefCounted

## **THE FILE HALF OF THE PLAYTEST REPORT** (issue #1102): where threads live and how strokes are burned
## into the image. The thread format itself is `PlaytestThread`. Pure statics - no nodes.

const REPORTS_SUBDIR := ".claude/playtest_reports"
const FALLBACK_DIR := "user://playtest_reports"
## `res://` is `<root>/clients/godot_thin_client/`, so the worktree root is this many levels up.
const RES_DEPTH_BELOW_ROOT := 2

## The directory reports are written under. An existing `.git` entry (a file in a worktree, a directory
## in the main checkout) marks the root; otherwise the user dir, so a report is never lost.
static func resolve_reports_dir() -> String:
	var root := ProjectSettings.globalize_path("res://").simplify_path()
	for _i in range(RES_DEPTH_BELOW_ROOT):
		root = root.get_base_dir()
	if FileAccess.file_exists(root.path_join(".git")) or DirAccess.dir_exists_absolute(root.path_join(".git")):
		return root.path_join(REPORTS_SUBDIR)
	var fallback := ProjectSettings.globalize_path(FALLBACK_DIR)
	print("[PlaytestReport] no git root above res:// - using ", fallback)
	return fallback

static func timestamp(now: Dictionary = {}) -> String:
	var t: Dictionary = now if not now.is_empty() else Time.get_datetime_dict_from_system()
	return "%04d%02d%02d-%02d%02d%02d" % [t["year"], t["month"], t["day"], t["hour"], t["minute"], t["second"]]

## Burn each stroke (image-pixel polylines) into a copy of `image` as a round-capped line of `width_px`.
static func compose_marked(image: Image, strokes: Array, width_px: float, color: Color) -> Image:
	var out := image.duplicate() as Image
	var radius := maxf(width_px * 0.5, 0.5)
	for stroke in strokes:
		var points: PackedVector2Array = stroke
		if points.size() == 1:
			_stamp(out, points[0], radius, color)
		for i in range(1, points.size()):
			var from := points[i - 1]
			var to := points[i]
			var steps := maxi(int(ceil(from.distance_to(to))), 1)
			for s in range(steps + 1):
				_stamp(out, from.lerp(to, float(s) / float(steps)), radius, color)
	return out

static func _stamp(image: Image, center: Vector2, radius: float, color: Color) -> void:
	var r := int(ceil(radius))
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			if float(dx * dx + dy * dy) > radius * radius:
				continue
			var x := int(round(center.x)) + dx
			var y := int(round(center.y)) + dy
			if x >= 0 and y >= 0 and x < image.get_width() and y < image.get_height():
				image.set_pixel(x, y, color)
