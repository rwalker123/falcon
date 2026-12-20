class_name PlaytestThread
extends RefCounted

## **THE ON-DISK THREAD** (issue #1102): one folder per conversation under `.claude/playtest_reports/`,
## holding numbered messages both sides append to. Pure statics - no nodes.
##
## Files, with `NNN` a 3-digit sequence shared by both authors:
##   `NNN-ray.md`            the developer's text (the COMMIT POINT of the message)
##   `NNN-marked.png`, `NNN-clean.png`, `NNN-facts.json`   only when the message came from an F1 capture
##   `NNN-claude.md`         the Claude session's reply (written by that side the same way)
## A message exists only once its `.md` does: attachments are written first, then the text is written as
## `NNN-ray.md.tmp` and renamed. Readers ignore `*.tmp`.

## An empty file directly in the thread folder marking an unrelated side issue. Written right after the
## folder is created, BEFORE any `NNN-ray.md`; it does not start with digits, so it is never a message.
const SIDE_MARKER := "side"
const AUTHOR_RAY := "ray"
const AUTHOR_CLAUDE := "claude"
const SEQ_DIGITS := 3
const TEXT_SUFFIX := ".md"
const TMP_SUFFIX := ".tmp"
const MARKED_SUFFIX := "-marked.png"
const CLEAN_SUFFIX := "-clean.png"
const FACTS_SUFFIX := "-facts.json"
## Claude's optional step script for a reply (written BEFORE the reply's `.md`), and what the game writes
## back after running it.
const STEPS_SUFFIX := "-claude-steps.json"
const RUN_SUFFIX := "-run.json"
const RUN_END_SUFFIX := "-run-end.png"
const UI_SUFFIX := "-ui.json"

static func seq_prefix(seq: int) -> String:
	return ("%0" + str(SEQ_DIGITS) + "d") % seq

## The leading sequence number of a file name, or -1 when it does not start with `NNN-`.
static func _seq_of(file: String) -> int:
	if file.length() <= SEQ_DIGITS or file[SEQ_DIGITS] != "-":
		return -1
	var digits := file.substr(0, SEQ_DIGITS)
	return int(digits) if digits.is_valid_int() else -1

## 1 + the highest sequence of ANY file present, either author, attachments and `.tmp` included.
static func next_seq(dir: String) -> int:
	var highest := 0
	for file in DirAccess.get_files_at(dir):
		highest = maxi(highest, _seq_of(file))
	return highest + 1

## Every committed message, ascending: `{seq, author, text_path, marked, clean, facts}` (attachment paths
## are "" when absent).
static func messages(dir: String) -> Array:
	var out: Array = []
	for file in DirAccess.get_files_at(dir):
		var seq := _seq_of(file)
		if seq < 0:
			continue
		for author in [AUTHOR_RAY, AUTHOR_CLAUDE]:
			if file == "%s-%s%s" % [seq_prefix(seq), author, TEXT_SUFFIX]:
				var base := dir.path_join(seq_prefix(seq))
				out.append({
					"seq": seq, "author": author, "text_path": dir.path_join(file),
					"marked": _existing(base + MARKED_SUFFIX), "clean": _existing(base + CLEAN_SUFFIX),
					"facts": _existing(base + FACTS_SUFFIX),
					"steps": _existing(base + STEPS_SUFFIX),
				})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["seq"] < b["seq"])
	return out

static func _existing(path: String) -> String:
	return path if FileAccess.file_exists(path) else ""

static func highest_claude_seq(dir: String) -> int:
	var highest := 0
	for message in messages(dir):
		if message["author"] == AUTHOR_CLAUDE:
			highest = maxi(highest, int(message["seq"]))
	return highest

## The newest thread folder under `reports_dir` ("" when none). Names are timestamps, so name order is time order.
static func latest_thread(reports_dir: String) -> String:
	var newest := ""
	if not DirAccess.dir_exists_absolute(reports_dir):
		return ""
	for name in DirAccess.get_directories_at(reports_dir):
		if name > newest:
			newest = name
	return reports_dir.path_join(newest) if newest != "" else ""

static func new_thread(reports_dir: String, stamp: String, side: bool = false) -> String:
	var dir := reports_dir.path_join(stamp)
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return ""
	if side and not _write_text(dir.path_join(SIDE_MARKER), ""):
		return ""
	return dir

static func is_side(dir: String) -> bool:
	return dir != "" and FileAccess.file_exists(dir.path_join(SIDE_MARKER))

static func read_text(path: String) -> String:
	return FileAccess.get_file_as_string(path)

## Append the developer's message. `clean`/`marked` are null and `facts` empty for a text-only follow-up.
## Returns the `.md` path, or "" on failure.
static func append_ray(dir: String, text: String, clean: Image, marked: Image, facts: Dictionary) -> String:
	var seq := next_seq(dir)
	var base := dir.path_join(seq_prefix(seq))
	if marked != null and marked.save_png(base + MARKED_SUFFIX) != OK:
		return ""
	if clean != null and clean.save_png(base + CLEAN_SUFFIX) != OK:
		return ""
	if not facts.is_empty() and not _write_text(base + FACTS_SUFFIX, JSON.stringify(facts, "  ")):
		return ""
	var final_path := "%s-%s%s" % [base, AUTHOR_RAY, TEXT_SUFFIX]
	var tmp_path := final_path + TMP_SUFFIX
	if not _write_text(tmp_path, text):
		return ""
	if DirAccess.rename_absolute(tmp_path, final_path) != OK:
		return ""
	return final_path

static func _write_text(path: String, text: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true

## Write an arbitrary attachment for message `seq` (`NNN` + `suffix`), returning its path or "".
static func write_attachment(dir: String, seq: int, suffix: String, text: String) -> String:
	var path := dir.path_join(seq_prefix(seq) + suffix)
	return path if _write_text(path, text) else ""

static func write_image_attachment(dir: String, seq: int, suffix: String, image: Image) -> String:
	var path := dir.path_join(seq_prefix(seq) + suffix)
	return path if image.save_png(path) == OK else ""

## The sequence number of a message file path (`.../002-claude.md` -> 2).
static func seq_of_path(path: String) -> int:
	return _seq_of(path.get_file())
