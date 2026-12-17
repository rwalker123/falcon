extends Node

## Headless guard for the one-fact-per-line tooltip rule (issue #175, re-enforced by #978): every
## `*TOOLTIP*` constant in a HUD vocab file (`src/scripts/ui/hud/hud_*_vocab.gd`) is short lines
## joined with `\n`, never one long sentence. A Godot tooltip does not wrap, so a long line runs
## across the screen over the map. `.claude/rules/client/harness-headless-guards.md` owns the why.
##
## Reads each vocab script's constant map, so a String constant, and every String inside an Array or
## Dictionary constant, is measured exactly as the client holds it. A `%s` placeholder counts as its
## own two characters: the guard bounds the authored wording, not a filled-in figure.
##
## Run as a scene (the vocab scripts reach other `class_name`s, which want the project loaded):
##   godot --headless --path clients/godot_thin_client res://tools/tooltip_line_guard.tscn
## Exits 0 on PASS, 1 on FAIL.

## The longest line a vocab tooltip may carry, in characters. Past this a hover reads as a paragraph
## and stretches toward the map's width; a split at a sentence or clause boundary fixes it.
const TOOLTIP_LINE_MAX_CHARS := 80
const VOCAB_DIR := "res://src/scripts/ui/hud"
const VOCAB_PREFIX := "hud_"
const VOCAB_SUFFIX := "_vocab.gd"
const TOOLTIP_MARK := "TOOLTIP"

var _failures := 0
var _checks := 0
var _files := 0
## Tooltip lines measured, apart from the per-file load checks, so an empty sweep cannot pass.
var _lines := 0


func _ready() -> void:
	var dir := DirAccess.open(VOCAB_DIR)
	if dir == null:
		printerr("FAIL: cannot open %s" % VOCAB_DIR)
		get_tree().quit(1)
		return
	var names := Array(dir.get_files())
	names.sort()
	for file_name: String in names:
		if file_name.begins_with(VOCAB_PREFIX) and file_name.ends_with(VOCAB_SUFFIX):
			_check_vocab(VOCAB_DIR.path_join(file_name))
	_check(_files > 0, "found no vocab files under %s" % VOCAB_DIR)
	_check(_lines > 0, "measured no tooltip lines")
	print("tooltip_line_guard: %d vocab files, %d lines, %d checks, %d failed" % [_files, _lines, _checks, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAIL: " + what)


func _check_vocab(path: String) -> void:
	var script := load(path) as Script
	_check(script != null, "%s did not load" % path)
	if script == null:
		return
	_files += 1
	var constants := script.get_script_constant_map()
	for key: String in constants:
		if key.contains(TOOLTIP_MARK):
			for text: String in _strings_in(constants[key]):
				_check_lines(path.get_file(), key, text)


func _strings_in(value: Variant) -> Array[String]:
	var out: Array[String] = []
	if value is String:
		out.append(value)
	elif value is Array:
		for item: Variant in value:
			out.append_array(_strings_in(item))
	elif value is Dictionary:
		for item: Variant in (value as Dictionary).values():
			out.append_array(_strings_in(item))
	return out


func _check_lines(file_name: String, key: String, text: String) -> void:
	for line: String in text.split("\n"):
		_lines += 1
		_check(line.length() <= TOOLTIP_LINE_MAX_CHARS,
			"%s %s has a %d-character line (max %d) -- split it one fact per line (#175): %s"
				% [file_name, key, line.length(), TOOLTIP_LINE_MAX_CHARS, line])
