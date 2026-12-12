extends RefCounted
class_name MarkdownBBCode

## **Markdown -> RichTextLabel BBCode, as a pure static helper** (`.claude/rules/client/manuals-viewer.md`).
##
## Written for the in-game Manuals viewer, so it covers the Markdown the repo's docs actually use and
## nothing more: ATX headings, bold / italic / inline code, fenced blocks, nested lists, quotes, rules,
## pipe tables and links. **Anything else degrades to plain text, and no input can make it throw** --
## the docs are hand-written, and a viewer that dies on a stray bracket is worse than one that shows it.
##
## Two spaces are in play and they must not be confused: the SOURCE is Markdown, the OUTPUT is BBCode.
## The one rule that protects the output is that **every literal `[` is emitted as `[lb]`** before any
## tag is added around it, because Godot reads a bare `[` as the start of a tag and a stray `[b` would
## swallow the rest of the label.

const HudStyle = preload("res://src/scripts/ui/HudStyle.gd")

## Heading font sizes, `#` through `####` (deeper levels share the last). Body text is the label's own
## `normal_font_size`, so these read as steps above it.
const HEADING_SIZES := [26, 22, 18, 16]
const HEADING_MAX_LEVEL := 6
## A heading line's rule is as long as this many box-drawing dashes (a horizontal rule block).
const RULE_GLYPHS := 48
const RULE_GLYPH := "─"
const BULLET_GLYPH := "•"
## Spaces a tab counts as when measuring a list item's indent.
const TAB_WIDTH := 4
## Spaces of leading indent that make one list nesting level.
const LIST_INDENT_STEP := 2
## Table cell padding, as `[cell padding=]` wants it: left, top, right, bottom.
const CELL_PADDING := "6,3,6,3"
## A table column's share of the width is its longest cell, held between these so one long prose cell
## cannot starve a short column and a one-word column is not squeezed to nothing.
const COLUMN_WEIGHT_MIN := 4
const COLUMN_WEIGHT_MAX := 40
## The heading level that starts a new section of a document (`## `).
const SECTION_SPLIT_LEVEL := 2


# ---- public entry points -----------------------------------------------------------------------

## The whole Markdown text as BBCode. Never throws; `""` in, `""` out.
static func convert(markdown: String) -> String:
	return "\n".join(_convert_blocks(markdown.replace("\r\n", "\n").replace("\r", "\n").split("\n")))


## Inline-only conversion (no block structure) -- for a heading or a table cell.
static func inline(text: String) -> String:
	return _inline(text, 0)


## `{title, sections: [{title, slug, body, overview}], anchors: {slug: section_index}}`.
##
## A section is the text under one `## ` heading, up to the next. Text before the first `##`, minus the
## `# ` title line, is an `Overview` section when it holds anything. `anchors` maps the slug of EVERY
## heading (the `##` ones and the deeper ones inside them) to its section, so `#some-subheading` jumps
## to the section that contains it. `## ` lines inside a fenced block are text, not headings.
static func split_sections(markdown: String) -> Dictionary:
	var lines := markdown.replace("\r\n", "\n").replace("\r", "\n").split("\n")
	var title := ""
	var sections: Array = []
	var anchors := {}
	var current := {"title": "Overview", "slug": "overview", "lines": PackedStringArray(), "overview": true}
	var fence := ""
	for line in lines:
		var fence_now := _fence_marker(line)
		if fence != "":
			if fence_now == fence:
				fence = ""
			current["lines"].append(line)
			continue
		if fence_now != "":
			fence = fence_now
			current["lines"].append(line)
			continue
		var level := _heading_level(line)
		if level == 1 and title == "":
			title = _heading_text(line)
			_register_anchor(anchors, title, 0)
			continue
		if level == SECTION_SPLIT_LEVEL:
			if not (bool(current["overview"]) and _is_blank_lines(current["lines"])):
				sections.append(current)
			var heading := _heading_text(line)
			current = {"title": heading, "slug": slug(heading), "lines": PackedStringArray(), "overview": false}
			_register_anchor(anchors, heading, sections.size())
			continue
		if level > SECTION_SPLIT_LEVEL:
			_register_anchor(anchors, _heading_text(line), sections.size())
		current["lines"].append(line)
	if not (bool(current["overview"]) and _is_blank_lines(current["lines"])):
		sections.append(current)
	var out: Array = []
	for s in sections:
		out.append({
			"title": String(s["title"]),
			"slug": String(s["slug"]),
			"body": "\n".join(s["lines"]).strip_edges(),
			"overview": bool(s["overview"]),
		})
	# The title's anchor (and any anchor registered before the first section existed) points at the
	# first section, which is where the top of the document is.
	for key in anchors.keys():
		anchors[key] = clampi(int(anchors[key]), 0, maxi(0, out.size() - 1))
	return {"title": title, "sections": out, "anchors": anchors}


## The first `# ` heading's text, or `""`. Fenced blocks are skipped, so a `# comment` in a shell
## snippet is not mistaken for the title.
static func first_heading(markdown: String) -> String:
	var fence := ""
	for line in markdown.replace("\r\n", "\n").split("\n"):
		var fence_now := _fence_marker(line)
		if fence != "":
			if fence_now == fence:
				fence = ""
			continue
		if fence_now != "":
			fence = fence_now
			continue
		if _heading_level(line) == 1:
			return _heading_text(line)
	return ""


## GitHub-style anchor slug: lower-cased, punctuation dropped, spaces to hyphens.
static func slug(heading: String) -> String:
	var out := ""
	for ch in heading.strip_edges().to_lower():
		if ch == " " or ch == "-":
			out += "-"
		elif ch == "_" or _is_alnum(ch):
			out += ch
	return out


# ---- block structure ---------------------------------------------------------------------------

static func _convert_blocks(lines: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	var paragraph := PackedStringArray()
	var quote := PackedStringArray()
	var list_item := {}   # {level, marker, text} while an item may still take continuation lines
	var fence := ""
	var fence_lines := PackedStringArray()
	var i := 0
	while i < lines.size():
		var line: String = lines[i]
		# ---- inside a fenced block: verbatim, no inline parsing -------------------------------
		if fence != "":
			if _fence_marker(line) == fence:
				out.append(_code_block(fence_lines))
				fence = ""
				fence_lines = PackedStringArray()
			else:
				fence_lines.append(line)
			i += 1
			continue
		var fence_start := _fence_marker(line)
		if fence_start != "":
			_flush_paragraph(out, paragraph)
			_flush_quote(out, quote)
			_flush_item(out, list_item)
			fence = fence_start
			i += 1
			continue
		# ---- blank line ends whatever was open ------------------------------------------------
		if line.strip_edges().is_empty():
			_flush_paragraph(out, paragraph)
			_flush_quote(out, quote)
			_flush_item(out, list_item)
			if out.size() > 0 and out[out.size() - 1] != "":
				out.append("")
			i += 1
			continue
		# ---- table: a pipe row followed by a separator row ------------------------------------
		if i + 1 < lines.size() and line.contains("|") and _is_table_separator(lines[i + 1]):
			_flush_paragraph(out, paragraph)
			_flush_quote(out, quote)
			_flush_item(out, list_item)
			var rows: Array = [_split_row(line)]
			var j := i + 2
			while j < lines.size() and lines[j].contains("|") and not lines[j].strip_edges().is_empty():
				rows.append(_split_row(lines[j]))
				j += 1
			out.append(_table(rows))
			i = j
			continue
		# ---- horizontal rule (before lists: `* * *` and `---` both look like items) ------------
		if _is_rule(line):
			_flush_paragraph(out, paragraph)
			_flush_quote(out, quote)
			_flush_item(out, list_item)
			out.append("[color=#%s]%s[/color]" % [HudStyle.LINE.to_html(false), RULE_GLYPH.repeat(RULE_GLYPHS)])
			i += 1
			continue
		# ---- heading ---------------------------------------------------------------------------
		var level := _heading_level(line)
		if level > 0:
			_flush_paragraph(out, paragraph)
			_flush_quote(out, quote)
			_flush_item(out, list_item)
			if out.size() > 0 and out[out.size() - 1] != "":
				out.append("")
			out.append(_heading(level, _heading_text(line)))
			i += 1
			continue
		# ---- quote -----------------------------------------------------------------------------
		var stripped := line.strip_edges(true, false)
		if stripped.begins_with(">"):
			_flush_paragraph(out, paragraph)
			_flush_item(out, list_item)
			var inner := stripped
			while inner.begins_with(">"):
				inner = inner.substr(1).strip_edges(true, false)
			quote.append(inner)
			i += 1
			continue
		# ---- list item -------------------------------------------------------------------------
		var item := _list_item(line)
		if not item.is_empty():
			_flush_paragraph(out, paragraph)
			_flush_quote(out, quote)
			_flush_item(out, list_item)
			list_item = item
			i += 1
			continue
		# ---- continuation of a list item (indented), else paragraph text -----------------------
		if not list_item.is_empty() and _indent_width(line) > 0:
			list_item["text"] = String(list_item["text"]) + " " + line.strip_edges()
			i += 1
			continue
		_flush_quote(out, quote)
		_flush_item(out, list_item)
		paragraph.append(line)
		i += 1
	# Unterminated fence: show what there is rather than lose it.
	if fence != "":
		out.append(_code_block(fence_lines))
	_flush_paragraph(out, paragraph)
	_flush_quote(out, quote)
	_flush_item(out, list_item)
	return out


static func _flush_paragraph(out: PackedStringArray, paragraph: PackedStringArray) -> void:
	if paragraph.is_empty():
		return
	var parts := PackedStringArray()
	for raw in paragraph:
		# A trailing backslash or two spaces is Markdown's hard break; anything else is a soft wrap.
		var hard := raw.ends_with("  ") or raw.ends_with("\\")
		var text := raw.strip_edges()
		if raw.ends_with("\\"):
			text = text.trim_suffix("\\")
		parts.append(_inline(text, 0) + ("\n" if hard else " "))
	out.append("".join(parts).strip_edges(false, true))
	paragraph.clear()


static func _flush_quote(out: PackedStringArray, quote: PackedStringArray) -> void:
	if quote.is_empty():
		return
	var text := _inline(" ".join(quote).strip_edges(), 0)
	out.append("[indent][color=#%s][i]%s[/i][/color][/indent]" % [HudStyle.INK_DIM.to_html(false), text])
	quote.clear()


static func _flush_item(out: PackedStringArray, item: Dictionary) -> void:
	if item.is_empty():
		return
	var level := int(item["level"])
	var open := "[indent]".repeat(level)
	var close := "[/indent]".repeat(level)
	out.append("%s%s %s%s" % [open, String(item["marker"]), _inline(String(item["text"]), 0), close])
	item.clear()


static func _heading(level: int, text: String) -> String:
	var size: int = HEADING_SIZES[mini(level, HEADING_SIZES.size()) - 1]
	return "[font_size=%d][b][color=#%s]%s[/color][/b][/font_size]" % [size, HudStyle.INK.to_html(false), _inline(text, 0)]


static func _code_block(code_lines: PackedStringArray) -> String:
	var escaped := PackedStringArray()
	for l in code_lines:
		escaped.append(_escape(l))
	return "[color=#%s][code]%s[/code][/color]" % [HudStyle.INK_DIM.to_html(false), "\n".join(escaped)]


## Rows of cells -> `[table=N]`. The header row is bold, the separator row never reaches here, and a
## short row is padded so the table stays rectangular.
static func _table(rows: Array) -> String:
	var columns := 0
	for r in rows:
		columns = maxi(columns, (r as Array).size())
	if columns == 0:
		return ""
	var weights: Array = []
	for c in columns:
		var longest := 0
		for r in rows:
			if c < (r as Array).size():
				longest = maxi(longest, String(r[c]).length())
		weights.append(clampi(longest, COLUMN_WEIGHT_MIN, COLUMN_WEIGHT_MAX))
	var parts := PackedStringArray()
	parts.append("[table=%d]" % columns)
	for ri in rows.size():
		var row: Array = rows[ri]
		for c in columns:
			var cell_text := String(row[c]) if c < row.size() else ""
			var body := _inline(cell_text, 0)
			if ri == 0:
				body = "[b]%s[/b]" % body
			parts.append("[cell expand=%d padding=%s]%s[/cell]" % [int(weights[c]), CELL_PADDING, body])
	parts.append("[/table]")
	return "".join(parts)


# ---- line classifiers --------------------------------------------------------------------------

## ``` or ~~~ (three or more), returned as the opening run so the close must match it. `""` if none.
static func _fence_marker(line: String) -> String:
	var t := line.strip_edges(true, false)
	for ch in ["`", "~"]:
		var run := 0
		while run < t.length() and t[run] == ch:
			run += 1
		if run >= 3:
			return String(ch).repeat(run)
	return ""


static func _heading_level(line: String) -> int:
	var t := line.strip_edges(true, false)
	var n := 0
	while n < t.length() and t[n] == "#":
		n += 1
	if n == 0 or n > HEADING_MAX_LEVEL:
		return 0
	# `#word` is not a heading; a bare `#` run is an empty one and is not either.
	if n >= t.length() or (t[n] != " " and t[n] != "\t"):
		return 0
	return n


static func _heading_text(line: String) -> String:
	var t := line.strip_edges()
	var n := 0
	while n < t.length() and t[n] == "#":
		n += 1
	t = t.substr(n).strip_edges()
	# A closing `###` run is decoration.
	while t.ends_with("#"):
		t = t.trim_suffix("#")
	return t.strip_edges()


static func _is_rule(line: String) -> bool:
	var t := line.strip_edges().replace(" ", "")
	if t.length() < 3:
		return false
	var ch := t[0]
	if ch != "-" and ch != "*" and ch != "_":
		return false
	for k in t.length():
		if t[k] != ch:
			return false
	return true


static func _is_table_separator(line: String) -> bool:
	var t := line.strip_edges()
	if not t.contains("|") and not t.contains("-"):
		return false
	if not t.contains("|"):
		return false
	var saw_dash := false
	for k in t.length():
		var ch := t[k]
		if ch == "-":
			saw_dash = true
		elif ch != "|" and ch != ":" and ch != " ":
			return false
	return saw_dash


## Cells of one pipe row, outer pipes dropped, `\|` kept as a literal pipe.
static func _split_row(line: String) -> Array:
	var t := line.strip_edges()
	if t.begins_with("|"):
		t = t.substr(1)
	if t.ends_with("|") and not t.ends_with("\\|"):
		t = t.substr(0, t.length() - 1)
	var cells: Array = []
	var cur := ""
	var in_code := false
	var k := 0
	while k < t.length():
		var ch := t[k]
		if ch == "\\" and k + 1 < t.length() and t[k + 1] == "|":
			cur += "|"
			k += 2
			continue
		if ch == "`":
			in_code = not in_code
		if ch == "|" and not in_code:
			cells.append(cur.strip_edges())
			cur = ""
		else:
			cur += ch
		k += 1
	cells.append(cur.strip_edges())
	return cells


## `{level, marker, text}` for a list item line, else `{}`.
static func _list_item(line: String) -> Dictionary:
	var indent := _indent_width(line)
	var t := line.strip_edges(true, false)
	if t.length() < 2:
		return {}
	var marker := ""
	var rest := ""
	if (t[0] == "-" or t[0] == "*" or t[0] == "+") and (t[1] == " " or t[1] == "\t"):
		marker = BULLET_GLYPH
		rest = t.substr(2)
	else:
		var d := 0
		while d < t.length() and t[d] >= "0" and t[d] <= "9":
			d += 1
		if d > 0 and d + 1 < t.length() and (t[d] == "." or t[d] == ")") and t[d + 1] == " ":
			marker = t.substr(0, d) + "."
			rest = t.substr(d + 2)
	if marker == "":
		return {}
	# Level 1 is the top list; each LIST_INDENT_STEP of leading space nests one deeper.
	return {"level": 1 + indent / LIST_INDENT_STEP, "marker": marker, "text": rest.strip_edges()}


static func _indent_width(line: String) -> int:
	var w := 0
	for k in line.length():
		if line[k] == " ":
			w += 1
		elif line[k] == "\t":
			w += TAB_WIDTH
		else:
			break
	return w


static func _is_blank_lines(lines: PackedStringArray) -> bool:
	for l in lines:
		if not l.strip_edges().is_empty():
			return false
	return true


static func _register_anchor(anchors: Dictionary, heading: String, section_index: int) -> void:
	var s := slug(heading)
	if s != "" and not anchors.has(s):
		anchors[s] = section_index


# ---- inline ------------------------------------------------------------------------------------

static func _escape(text: String) -> String:
	return text.replace("[", "[lb]")


## Inline Markdown -> BBCode. `depth` bounds recursion so a pathological nest cannot blow the stack;
## past it the text is emitted escaped and untagged.
static func _inline(text: String, depth: int) -> String:
	if depth > 6:
		return _escape(text)
	var out := ""
	var n := text.length()
	var i := 0
	while i < n:
		var ch := text[i]
		# Backslash escape: the next punctuation character is literal.
		if ch == "\\" and i + 1 < n and _is_punct(text[i + 1]):
			out += _escape(text[i + 1])
			i += 2
			continue
		# `code` (a run of backticks closes with a run of the same length)
		if ch == "`":
			var run := 0
			while i + run < n and text[i + run] == "`":
				run += 1
			var ticks := "`".repeat(run)
			var close := text.find(ticks, i + run)
			if close > i + run:
				var code := text.substr(i + run, close - i - run)
				out += "[color=#%s][code]%s[/code][/color]" % [HudStyle.SIGNAL.to_html(false), _escape(code)]
				i = close + run
				continue
			out += ticks
			i += run
			continue
		# Image `![alt](url)` degrades to its alt text; link `[text](url)`.
		if ch == "[" or (ch == "!" and i + 1 < n and text[i + 1] == "["):
			var is_image := ch == "!"
			var open := i + (1 if is_image else 0)
			var link := _parse_link(text, open)
			if not link.is_empty():
				var label := String(link["text"])
				var url := String(link["url"])
				if is_image:
					out += _inline(label, depth + 1)
				else:
					out += "[url=%s][color=#%s]%s[/color][/url]" % [
						_safe_url(url), HudStyle.SIGNAL.to_html(false), _inline(label, depth + 1)]
				i = int(link["end"])
				continue
			out += ("!" if is_image else "") + "[lb]"
			i = open + 1
			continue
		# **bold** / __bold__
		if (ch == "*" or ch == "_") and i + 1 < n and text[i + 1] == ch:
			var close_b := _find_closer(text, i + 2, ch + ch, true)
			if close_b > i + 2 and (ch == "*" or _word_boundary_before(text, i)):
				out += "[b]%s[/b]" % _inline(text.substr(i + 2, close_b - i - 2), depth + 1)
				i = close_b + 2
				continue
			out += _escape(ch + ch)
			i += 2
			continue
		# *italic* / _italic_
		if ch == "*" or ch == "_":
			var opens := i + 1 < n and not _is_space(text[i + 1])
			if ch == "_":
				opens = opens and _word_boundary_before(text, i)
			if opens:
				var close_i := _find_closer(text, i + 1, ch, false)
				if close_i > i + 1:
					out += "[i]%s[/i]" % _inline(text.substr(i + 1, close_i - i - 1), depth + 1)
					i = close_i + 1
					continue
		out += _escape(ch)
		i += 1
	return out


## `[text](url)` starting at `open` (the `[`), or `{}`. The link text may nest one level of brackets;
## the URL may hold balanced parentheses and an optional `"title"` which is dropped.
static func _parse_link(text: String, open: int) -> Dictionary:
	var n := text.length()
	var depth := 0
	var k := open
	var close := -1
	while k < n:
		var c := text[k]
		if c == "\\":
			k += 2
			continue
		if c == "[":
			depth += 1
		elif c == "]":
			depth -= 1
			if depth == 0:
				close = k
				break
		k += 1
	if close < 0 or close + 1 >= n or text[close + 1] != "(":
		return {}
	var p := close + 2
	var paren := 1
	var q := p
	while q < n:
		if text[q] == "(":
			paren += 1
		elif text[q] == ")":
			paren -= 1
			if paren == 0:
				break
		q += 1
	if paren != 0:
		return {}
	var url := text.substr(p, q - p).strip_edges()
	var space := url.find(" ")
	if space > 0:
		url = url.substr(0, space)
	if url.begins_with("<") and url.ends_with(">"):
		url = url.substr(1, url.length() - 2)
	if url == "":
		return {}
	return {"text": text.substr(open + 1, close - open - 1), "url": url, "end": q + 1}


## A URL becomes a `[url=...]` argument, which Godot ends at the first `]` -- so brackets are
## percent-encoded -- and the viewer reads it back unchanged as the meta string.
static func _safe_url(url: String) -> String:
	return url.replace("[", "%5B").replace("]", "%5D")


## The index of the closing delimiter `delim` at or after `from`, or -1. For emphasis the closer must
## follow a non-space, and a single `*`/`_` closer must not be half of a doubled one.
static func _find_closer(text: String, from: int, delim: String, doubled: bool) -> int:
	var k := from
	var n := text.length()
	while k < n:
		var found := text.find(delim, k)
		if found < 0:
			return -1
		if found > 0 and _is_space(text[found - 1]):
			k = found + 1
			continue
		if not doubled and found + 1 < n and text[found + 1] == delim:
			# `**` while looking for `*`: skip both so `*a **b** c*` pairs sensibly.
			k = found + 2
			continue
		# An `_` closer inside a word (snake_case) is not a closer.
		if delim.begins_with("_") and found + delim.length() < n and _is_alnum(text[found + delim.length()]):
			k = found + 1
			continue
		return found
	return -1


static func _word_boundary_before(text: String, i: int) -> bool:
	return i == 0 or not _is_alnum(text[i - 1])


static func _is_space(ch: String) -> bool:
	return ch == " " or ch == "\t" or ch == "\n"


static func _is_alnum(ch: String) -> bool:
	if ch.length() != 1:
		return false
	var c := ch.unicode_at(0)
	return (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c > 127


static func _is_punct(ch: String) -> bool:
	return ch.length() == 1 and "\\`*_{}[]()#+-.!|<>~\"'".contains(ch)
