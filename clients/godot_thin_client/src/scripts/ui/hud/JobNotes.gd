class_name JobNotes
extends RefCounted

## **A job says its own sentences, never the Work tab's.** The producers a job reads write for a board of
## rows (`⚠`, `Fix:`, `row`, `Max`, `worker`); `say` rewrites every word of a job's model line by line.
## Advice stays only where the player sets that thing in this job. The Work tab keeps its own text.

## What a rule's advice needs to be live in this job.
const ALWAYS := ""
const PRIORITY := "priority"
const HANDS := "hands"
const EXTEND := "extend"

## `[pattern, said, needs, said without it]`, the first match on a line winning. `said` takes `$1`.
const RULES := [
	["^⚠ Short (\\d+) workers? · no spare hands$", "Short $1 hands. Nobody is free."],
	["^Fix: raise this row's Priority · lower another row's Max$", "Raise its priority to draw hands.", PRIORITY],
	["^⚠ Short (\\d+) workers? · no free (.+)$", "Short $1 hands. No $2 free."],
	["^Animals drifting off — add hands to this row's crew\\.$", "Animals are drifting off: add hands.",
		HANDS, "Animals are drifting off."],
	["^This ground is slipping — add hands to this row's crew\\.$", "This ground is slipping: add hands.",
		HANDS, "This ground is slipping."],
	["^(Animals drifting off|This ground is slipping) — its crew is short of (.+)\\.$", "$1: short of $2."],
	["^⚠ Overdraws the source at this policy\\.$", "Taking more than grows back."],
	["^⚠ Underfed: (.+)$", "Underfed: $1."],
	["^Underfed — (.+)$", "Underfed: $1."],
	["^\\s*Fix: fodder field · extend pen$", "Make the pen larger.", EXTEND, ""],
	["^Fix: (?:\\d+|more) \\w+ here · raise its Priority$", "Raise its priority to draw hands.", PRIORITY],
	["^Fix: (\\d+) \\w+ here.*$", "$1 hands here would carry it all.", HANDS],
	["^Fix: more \\w+ here.*$", "More hands here would carry more.", HANDS],
	# Every other remedy is set somewhere else.
	["^\\s*Fix: .*$", ""],
	["^1 (.+) is (\\d+) loads · (\\d+) \\w+ carr(?:y|ies) \\d+$", "1 $1 is $2 loads, and $3 hands carry $3."],
	["^No one would come — every worker is on a High row$", "Nobody would come. Every hand is on High priority work."],
	["^No one would come at (\\w+) priority — raise it to High$", "Nobody would come at $1 priority. Raise it to High.",
		PRIORITY, "Nobody would come at $1 priority."],
	["^Nobody is building — every worker is busy.*$", "Nobody is building. Every hand is busy."],
	["^(\\d+) \\w+ is all this ground can use — the rest would take nothing\\.$",
		"This ground can use $1 hands. More would take nothing."],
	["^Short: tending needs (\\d+) workers?, this crew can't cover it\\.$", "Short: tending needs $1 hands."],
	["^Costing what this crew (?:cuts|brings down)…$", "Working out the take…"],
	["^Take everything — the crew leaves nothing standing\\. ?(.*)$", "Take everything: nothing is left standing. $1"],
	["^Nothing is taken — the whole stock stays standing\\. A crew with nothing to work.*$",
		"Nothing is taken and the whole stock stays standing. With nothing to work, nothing is learned or built."],
	["^Nobody is on this ground\\. Put a crew on it before you order a rung\\.$",
		"Nobody is on this ground. Send hands before you order a rung."],
	["^No crew works this tile\\..*$", "Nobody works this hex. Adding hands starts the build."],
	["^The crew will raise a (.+) here\\.$", "These hands will raise a $1 here."],
	["^Pick a crop to sow - a crew works ground like this only to raise a farm\\.$",
		"No crop chosen yet. Ground like this is worked only to raise a farm."],
	["^Diggers go back to work the turn stone drops below (\\d+)\\.$", "Digging starts again when stone drops below $1."],
	["^Every row works at Best and never overdraws\\.$", "Every place is worked at Best and never overdrawn."],
	["^Above (\\d+) turns, every row eases to Gently\\.$", "Above $1 turns, every place eases to Gently."],
	["^(.+ sends?) (\\d+) diggers this turn$", "$1 $2 hands to dig this turn"],
	["^(.+ sends?) (\\d+) foresters this turn$", "$1 $2 hands to cut this turn"],
	["^Your crews: (.+)$", "Yours: $1"],
	["^(.+) crews: (.+)$", "$1: $2"],
]

## Said of every line, after the rules: what is left of the board's words.
const WORDS := [["⚠ ?", ""], ["\\bworkers\\b", "hands"], ["\\bworker\\b", "hand"], ["\\b1 hands\\b", "1 hand"],
	["\\b1 hand carry\\b", "1 hand carries"]]

## The keys of a model whose strings are read by the player; `action` and `meta` carry commands.
const SAID_KEYS := ["text", "tooltip", "note", "side", "side_short", "figure", "words", "take", "reason", "tail",
	"foot", "short", "cost", "pays", "name_tooltip", "gives", "sum_tip"]
const UNWALKED_KEYS := ["action", "meta", "model", "drag", "prev", "next", "open", "name_action", "painting"]

static var _compiled: Array = []


## `model` in the job's words.
static func say(model: Dictionary) -> Dictionary:
	var can := {ALWAYS: true, PRIORITY: _sets_priority(model), HANDS: _sets_hands(model),
		EXTEND: _offers_extend(model)}
	return _walk(model, can)


static func line(text: String, can: Dictionary = {}) -> String:
	if _compiled.is_empty():
		for rule: Array in RULES:
			_compiled.append(RegEx.create_from_string(String(rule[0])))
	var out := text
	for index in RULES.size():
		var found: RegExMatch = (_compiled[index] as RegEx).search(out)
		if found == null:
			continue
		var rule: Array = RULES[index]
		var needs := String(rule[2]) if rule.size() > 2 else ALWAYS
		var said := String(rule[1])
		if needs != ALWAYS and not bool(can.get(needs, false)):
			said = String(rule[3]) if rule.size() > 3 else ""
		for group in range(1, found.get_group_count() + 1):
			said = said.replace("$%d" % group, found.get_string(group))
		out = said.strip_edges()
		break
	for word: Array in WORDS:
		out = RegEx.create_from_string(String(word[0])).sub(out, String(word[1]), true)
	return out


## Every line of `text`, those with nothing left to say dropped.
static func _text(text: String, can: Dictionary) -> String:
	var out := PackedStringArray()
	for part: String in text.split("\n"):
		var said := line(part, can)
		if said != "" or part == "":
			out.append(said)
	return "\n".join(out)


static func _walk(value: Variant, can: Dictionary) -> Variant:
	if value is Dictionary:
		var table: Dictionary = (value as Dictionary).duplicate()
		for key: Variant in table:
			if UNWALKED_KEYS.has(key):
				continue
			if key == "lines" and table[key] is Array:
				table[key] = _lines(table[key], can)
			elif key == "clauses":
				table[key] = (table[key] as Array).map(func(clause: String) -> String: return line(clause, can))
			elif table[key] is String:
				if SAID_KEYS.has(key):
					table[key] = _text(table[key], can)
			else:
				table[key] = _walk(table[key], can)
		return table
	if value is Array:
		var list: Array = (value as Array).duplicate()
		for index in list.size():
			list[index] = _walk(list[index], can)
		return list
	return value


## A big view's written lines: one that says nothing here goes, and no sentence is said twice.
static func _lines(entries: Array, can: Dictionary) -> Array:
	var out: Array = []
	var said := {}
	for entry: Variant in entries:
		if not (entry is Dictionary):
			out.append(entry)
			continue
		var table: Dictionary = _walk(entry, can)
		var text := String(table.get("text", ""))
		if text == "" and (String((entry as Dictionary).get("text", "")) != ""
				and (table.get("link", {}) as Dictionary).is_empty()):
			continue
		if text != "" and said.has(text):
			continue
		said[text] = true
		out.append(table)
	return out


static func _sections_of(model: Dictionary, kind: String) -> Array:
	return (model.get("sections", []) as Array).filter(
		func(section: Dictionary) -> bool: return String(section.get("kind", "")) == kind)


static func _sets_priority(model: Dictionary) -> bool:
	for column: Dictionary in model.get("columns", []):
		if String(column.get("id", "")) == PRIORITY and not (column.get("choices", []) as Array).is_empty():
			return true
	return false


static func _sets_hands(model: Dictionary) -> bool:
	for column: Dictionary in model.get("columns", []):
		if String(column.get("id", "")) == HANDS and not (column.get("stepper", {}) as Dictionary).is_empty():
			return true
	return false


static func _offers_extend(model: Dictionary) -> bool:
	for section: Dictionary in _sections_of(model, "improve"):
		for row: Dictionary in section.get("rows", []):
			if String(row.get("op", "")) == "extend_pen" and String(row.get("word", "")) != "":
				return true
	return false
