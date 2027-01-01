class_name JobModelAbout
extends RefCounted

## **The big view of what is picked**, in `JobModel`'s big-view shape: every panel column written out on the
## left; the painting, the facts no column says, the plants and the things on the hex on the right.
## `data`: `panel` (the panel's facts, every column), `lines` (the card's own line producers), `tips` (their
## row hovers), `said` (row keys the columns say), `plant_lines` (skipped: the plants have their own section),
## `facts` (rows no line producer writes), `plants`, `units` (a force's), `here`.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")

const SIDE_LEFT := 0
const SIDE_RIGHT := 1


static func about(data: Dictionary) -> Dictionary:
	var panel: Dictionary = data["panel"]
	var sections: Array = []
	var said_text := ""
	for quiet: Dictionary in panel.get("quiet", []):
		said_text += "\n" + String(quiet["text"])
	for column: Dictionary in panel.get("columns", []):
		var section := _column(column)
		said_text += "\n" + _section_text(section)
		sections.append(section)
	sections.append({J.KIND: J.S_PAINTING, J.SIDE: SIDE_RIGHT, "painting": panel.get("painting", {})})
	var kind := String(panel.get("kind", ""))
	var quiet_words: Array = (panel.get("quiet", []) as Array).duplicate(true)
	var rows: Array = _unheard(data.get("facts", []), quiet_words)
	rows.append_array(line_rows(data.get("lines", []), data.get("tips", {}), data.get("said", []),
		data.get("plant_lines", []), _bare(said_text)))
	if not rows.is_empty():
		sections.append(_facts(J.SECTION_ABOUT, String(J.ABOUT_TITLES.get(kind, J.ABOUT_TITLES["land"])), rows))
	var plants: Array = data.get("plants", [])
	if not plants.is_empty():
		sections.append({J.KIND: J.S_EATS, J.ID: J.SECTION_PLANTS, J.SIDE: SIDE_RIGHT, "title": J.ABOUT_PLANTS,
			"words": "", "pens": plants, "key": ""})
	if not (data.get("units", []) as Array).is_empty():
		sections.append(_facts(J.SECTION_UNITS, J.ABOUT_UNITS, data["units"]))
	if not (data.get("here", []) as Array).is_empty():
		sections.append(_facts(J.SECTION_HERE, J.ABOUT_HERE, data["here"]))
	return {"title": String(panel.get("heading", "")), "quiet": quiet_words,
		"verbs": panel.get("verbs", []), "columns": [], "sections": sections}


static func _facts(id: String, title: String, rows: Array) -> Dictionary:
	return {J.KIND: J.S_FACTS, J.ID: id, J.SIDE: SIDE_RIGHT, "title": title, "rows": rows}


static func row(name: String, value: String, tooltip: String = "", action: Dictionary = {},
		tone: LookStyle.Tone = LookStyle.Tone.INK) -> Dictionary:
	return {"name": name, "value": value, "tooltip": tooltip, "action": action, "tone": tone}


## One panel column written out: nothing in it needs a hover.
static func _column(column: Dictionary) -> Dictionary:
	var figure := String(column.get("figure", ""))
	var pips: Dictionary = column.get("pips", {})
	if not pips.is_empty():
		figure = V.PIPS_WORDS % [int(pips["filled"]), int(pips["count"])]
	var side := String(column.get("side", ""))
	var tail := String(column.get("tail", ""))
	if tail != "":
		side = tail if side == "" else side + J.ABOUT_JOIN + tail
	var note := String(column.get("note", ""))
	var seen := {}
	for part: String in ["%s %s" % [figure, side], figure, side, note, tail, String(column.get("side", ""))]:
		seen[clean(part).strip_edges().to_lower()] = true
	var lines: Array = []
	var tips: Array[String] = [String(column.get("name_tooltip", "")), String(column.get("tooltip", ""))]
	for tip: String in tips:
		for line: String in tip.split("\n", false):
			var said := clean(line).strip_edges()
			if said != "" and not seen.has(said.to_lower()):
				seen[said.to_lower()] = true
				lines.append(said)
	var links: Array = []
	for link: Dictionary in column.get("links", []):
		links.append({"word": String(link["text"]), "action": link["action"],
			"tooltip": clean(String(link.get("tooltip", "")))})
	return {J.KIND: J.S_COLUMN, J.ID: J.ABOUT_COLUMN_ID % column["id"], J.SIDE: SIDE_LEFT,
		"title": _first_upper(String(column.get("name", ""))), "action": column.get("name_action", {}),
		"figure": figure, "figure_tone": column.get("figure_tone", LookStyle.Tone.INK), "words": clean(side),
		"side_tone": column.get("side_tone", column.get("tail_tone", LookStyle.Tone.INK))
			if tail == "" else column.get("tail_tone", LookStyle.Tone.INK),
		"bar": column.get("bar", {}), "note": clean(note),
		"note_tone": column.get("note_tone", LookStyle.Tone.INK), "lines": lines, "links": links}


## The ground's rows less those the heading already says in one word; that word takes the row's hover.
static func _unheard(rows: Array, quiet_words: Array) -> Array:
	var out: Array = []
	for item: Dictionary in rows:
		var said := {}
		if String(item["name"]) in [J.ABOUT_CLIMATE, J.ABOUT_LAND_WORDS]:
			for quiet: Dictionary in quiet_words:
				var value := String(item["value"])
				var said_as := String(V.HABITABILITY_WORDS.get(value.to_lower(), value))
				if _bare(String(quiet["text"])) in [_bare(value), _bare(said_as)]:
					said = quiet
		if said.is_empty():
			out.append(item)
		elif String(said.get("tooltip", "")) == "":
			said["tooltip"] = item["tooltip"]
	return out


static func _section_text(section: Dictionary) -> String:
	var parts: Array = [section["title"], "%s %s" % [section["figure"], section["words"]], section["note"]]
	parts.append_array(section["lines"])
	return "\n".join(PackedStringArray(parts))


## The card's lines as `name  value` rows. A key a column says is left out, and so is a value already written
## there; a line nobody mapped shows.
static func line_rows(lines: Array, tips: Dictionary, said: Array, plant_lines: Array,
		said_text: String) -> Array:
	var rows: Array = []
	var skipped := false
	for line: String in lines:
		if line == DetailFormat.BREAKDOWN_DIVIDER_LINE or plant_lines.has(line):
			continue
		var indented := line.begins_with(DetailFormat.MORALE_BREAKDOWN_INDENT)
		var at := line.find(DetailFormat.DETAIL_KV_SEPARATOR)
		var key := line.substr(0, at).strip_edges() if at >= 0 else ""
		var value := clean(line.substr(at + DetailFormat.DETAIL_KV_SEPARATOR.length()) if at >= 0 else line) \
			.strip_edges()
		if key == "" and indented and not rows.is_empty() and not skipped:
			(rows.back() as Dictionary)["value"] += J.ABOUT_JOIN + value
			continue
		skipped = key != "" and said.has(key)
		if skipped or value == "" or _said(value, said_text):
			continue
		var name := clean(key)
		name = _first_upper(name)
		# A value that opens with its own row's name says it twice.
		if name != "" and value.to_lower().begins_with(name.to_lower() + " "):
			value = value.substr(name.length()).strip_edges()
		var out := row(name, value, clean(String(tips.get(key, ""))))
		if line.contains(HudSelectionVocab.RUNG_HAZARD_GLYPH):
			out["tone"] = LookStyle.Tone.DANGER
		rows.append(out)
	return rows


## Whether a column already says every part of `value`, each as words of its own.
static func _said(value: String, said_text: String) -> bool:
	if value.length() <= J.ABOUT_SHORT:
		return false
	for part: String in value.replace(J.ABOUT_JOIN, J.ABOUT_PARTS).split(J.ABOUT_PARTS, false):
		var words := _bare(part)
		var at := said_text.find(words)
		while at >= 0 and not _stands_alone(said_text, at, words.length()):
			at = said_text.find(words, at + 1)
		if at < 0:
			return false
	return true


## As the two sides are matched: small letters, no brackets, one space between words.
static func _bare(text: String) -> String:
	var out := text.to_lower().replace("(", " ").replace(")", " ")
	while out.contains("  "):
		out = out.replace("  ", " ")
	return out.strip_edges()


static func _first_upper(text: String) -> String:
	return text if text == "" else text[0].to_upper() + text.substr(1)


## Not a piece of a longer word or number (`1 hex` in `11 hexes`).
static func _stands_alone(text: String, at: int, length: int) -> bool:
	var before := text.substr(at - 1, 1) if at > 0 else ""
	var after := text.substr(at + length, 1)
	return not _in_word(before) and not _in_word(after)


static func _in_word(letter: String) -> bool:
	return letter != "" and (letter.is_valid_int() or letter.to_lower() != letter.to_upper())


## A line in the new look's words: no BBCode, glyphs or block meters, `a turn`, `about`, `hexes`.
static func clean(text: String) -> String:
	var bbcode := RegEx.create_from_string(J.ABOUT_BBCODE)
	var out := bbcode.sub(text, "", true)
	out = _meters(out)
	for glyph: String in J.ABOUT_GLYPHS:
		out = out.replace(glyph, "")
	for word: String in J.ABOUT_HEXES:
		out = out.replace(word, J.ABOUT_HEXES[word])
	return String(JobModel.plain(out))


## A meter of blocks as a percentage; dropped where a number or a percentage already follows it.
static func _meters(text: String) -> String:
	var cells := RegEx.create_from_string(J.ABOUT_METER_CELLS)
	var out := text
	var found := cells.search(out)
	while found != null:
		var run := found.get_string()
		var after := out.substr(found.get_end()).strip_edges()
		var percent := J.ABOUT_METER % roundi(100.0 * run.count(J.ABOUT_METER_FULL) / float(run.length()))
		var first := after.get_slice(" ", 0)
		var said := "" if first.trim_suffix("%").is_valid_float() else percent + (J.ABOUT_JOIN if after != "" else "")
		out = out.substr(0, found.get_start()) + said + after
		found = cells.search(out)
	return out
