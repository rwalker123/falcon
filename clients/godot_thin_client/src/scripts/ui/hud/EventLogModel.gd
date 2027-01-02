class_name EventLogModel
extends RefCounted

## **All events, worded**: the turns with one line per kind, and the chosen line's right-hand side. The
## events handed in are already filtered by level, channel and ward, newest first, so a sum never takes in
## a line the player asked not to see, and only lines of one rung are summed. No nodes, no sizes.

const V = preload("res://src/scripts/ui/hud/hud_event_log_vocab.gd")


class Line:
	var key := ""
	var tick := 0
	var text := ""
	var tone: int = LookStyle.Tone.INK
	var events: Array[Dictionary] = []


class Turn:
	var tick := 0
	var lines: Array[Line] = []


class Bar:
	var turn := 0
	var count := 0
	## On the chosen turn, what lines of other rungs add to `count`.
	var more := 0
	var chosen := false


class Chart:
	var what := ""
	var title := ""
	var bars: Array[Bar] = []


class Share:
	var name := ""
	var words := ""
	var place := V.NO_PLACE


class Row:
	var event: Dictionary = {}
	var text := ""
	var detail := ""
	var band := ""
	var danger := false
	var dim := false
	## Where `Show on the map` under this row goes; a line of one event has it at the foot.
	var place := V.NO_PLACE
	var links: Array[EventLinks.Link] = []


class Detail:
	var title := ""
	var danger := false
	var painting: Dictionary = {}
	var charts: Array[Chart] = []
	var shares: Array[Share] = []
	var rows: Array[Row] = []
	var place := V.NO_PLACE


## What the words and the dock already know, and the roster.
class Context:
	var words: EventWords = null
	## `{band_id: the band's dict}` of the player's bands.
	var bands: Dictionary = {}
	## `{band_id: hex}` of other peoples' bands we know of.
	var known: Dictionary = {}
	## `(event) -> Array[EventLinks.Link]`.
	var links_of := Callable()
	## Every event held, whatever is filtered, for the charts.
	var all: Array[Dictionary] = []
	## The band the ward filter names, 0 for all.
	var ward := 0


var turns: Array[Turn] = []
var selected: Line = null
var detail: Detail = null


static func band_of(event: Dictionary) -> int:
	var band := int(event.get("band", 0))
	if band != 0:
		return band
	var token := EventWords.detail_token(String(event["detail"]), HudEventVocab.DETAIL_BAND_KEY)
	return int(token) if token.is_valid_int() else 0


static func build(pool: Array[Dictionary], ctx: Context, chosen: String) -> EventLogModel:
	var out := EventLogModel.new()
	var turn: Turn = null
	var held: Dictionary = {}
	for event: Dictionary in pool:
		var tick := int(event["tick"])
		if turn == null or turn.tick != tick:
			turn = Turn.new()
			turn.tick = tick
			out.turns.append(turn)
		var key := "%d|%s" % [tick, _group_of(event, ctx)]
		var line: Line = held.get(key)
		if line == null:
			line = Line.new()
			line.key = key
			line.tick = tick
			line.tone = _tone(String(event["rung"]))
			held[key] = line
			turn.lines.append(line)
		line.events.append(event)
	for each: Turn in out.turns:
		for line: Line in each.lines:
			line.text = _text(line.events, ctx)
			if line.key == chosen:
				out.selected = line
	if out.selected == null and not out.turns.is_empty():
		out.selected = out.turns[0].lines[0]
	if out.selected != null:
		out.detail = _detail(out.selected, ctx)
	return out


static func _tone(rung: String) -> int:
	if rung == HudEventVocab.RUNG_ALERT:
		return LookStyle.Tone.DANGER
	return LookStyle.Tone.QUIET if rung == HudEventVocab.RUNG_ROUTINE else LookStyle.Tone.INK


## What a people event counts (`V.BORN` …), `""` for any other and for a move to or from another people.
static func people_kind(event: Dictionary) -> String:
	var detail := String(event["detail"])
	if EventWords.detail_token(detail, "count") == "":
		return ""
	match String(event["kind"]):
		"born":
			return V.BORN
		"died":
			return V.DIED
		"came_of_age":
			return V.CAME_OF_AGE
		"aged":
			return V.AGED
		"migrated":
			if EventWords.detail_token(detail, "to") != "" or EventWords.detail_token(detail, "from") != "":
				return ""
			return V.LEFT if EventWords.detail_token(detail, "direction") == "out" else V.CAME
	return ""


## The words `event` shares a line under when a turn holds more than one of them.
static func _fold_words(event: Dictionary, ctx: Context) -> String:
	var kind := String(event["kind"])
	var detail := String(event["detail"])
	if ctx.words.is_failed(event):
		return V.FAILED_WORDS
	var status := EventWords.detail_status_key(detail)
	if V.STATUS_WORDS.has(status):
		if status == V.SLIPPING_TOKEN and V.FIELD_KINDS.has(kind):
			return V.FIELDS_SLIPPING
		var words := String(V.STATUS_WORDS[status])
		return words % String(V.JOB_NOUNS.get(kind, kind)) if words.begins_with("%%") else words
	if kind == V.EMERGED_KIND:
		var table := V.EMERGED_WORDS if EventWords.detail_token(detail, "city") == "" else V.EMERGED_WARD_WORDS
		var leader := EventWords.detail_token(detail, "kind")
		if table.has(leader):
			return table[leader]
	var sides: Dictionary = V.SIDE_WORDS.get(kind, {})
	var side := EventWords.detail_token(detail, "side")
	if sides.has(side):
		return sides[side]
	return String(V.FOLD_WORDS.get(kind, V.FOLD_OTHER % kind.replace("_", " ")))


## Events sharing this and a turn are one line. The rung is part of it: an alert is never inside a quieter sum.
static func _group_of(event: Dictionary, ctx: Context) -> String:
	var rung := String(event["rung"])
	var people := people_kind(event)
	if people == V.BORN or people == V.DIED:
		return "natural|%s" % rung
	if people == V.LEFT or people == V.CAME:
		return "moved|%s" % rung
	if people != "":
		return "%s|%s" % [people, rung]
	return "%s|%s" % [_fold_words(event, ctx), rung]


static func _count(event: Dictionary) -> int:
	return int(EventWords.detail_token(String(event["detail"]), "count"))


static func _text(events: Array[Dictionary], ctx: Context) -> String:
	if events.size() == 1:
		return ctx.words.row_label(events[0])
	var people := people_kind(events[0])
	if people == "":
		return _fold_words(events[0], ctx) % events.size()
	var totals: Dictionary = {}
	var bands: Dictionary = {}
	var causes: Dictionary = {}
	for event: Dictionary in events:
		var what := people_kind(event)
		totals[what] = int(totals.get(what, 0)) + _count(event)
		if not bands.has(what):
			bands[what] = {}
		bands[what][band_of(event)] = true
		if what == V.DIED:
			causes[EventWords.detail_token(String(event["detail"]), "cause")] = true
	var parts := PackedStringArray()
	for what: String in V.PEOPLE_ORDER:
		if not totals.has(what):
			continue
		var count := HudArmyVocab.grouped(int(totals[what]))
		match what:
			V.LEFT:
				parts.append(V.LEFT_SUM % [count, _bands_text(bands[what].keys(), ctx)])
			V.CAME:
				parts.append(V.CAME_SUM % [count, _bands_text(bands[what].keys(), ctx)])
			V.BORN:
				parts.append(V.BORN_SUM % count)
			V.DIED:
				var cause := String(causes.keys()[0]) if causes.size() == 1 else ""
				parts.append(V.DIED_OF_SUM % [count, V.CAUSE_WORDS[cause]] if V.CAUSE_WORDS.has(cause)
					else V.DIED_SUM % count)
			V.CAME_OF_AGE:
				parts.append(V.CAME_OF_AGE_SUM % count)
			V.AGED:
				parts.append(V.AGED_SUM % count)
	return V.SUM_JOIN.join(parts)


## The roster's name; a band gone from it keeps the name the sim calls it by, `""` for no band.
static func _band_name(band: int, ctx: Context) -> String:
	var held := String(ctx.words.band_labels.get(str(band), ""))
	return held if held != "" or band == 0 else V.GONE_BAND % band


## A band's name where there is one band, else how many.
static func _bands_text(bands: Array, ctx: Context) -> String:
	if bands.size() == 1 and _band_name(int(bands[0]), ctx) != "":
		return _band_name(int(bands[0]), ctx)
	var wards := bands.all(func(band: int) -> bool: return TribeRoster.is_ward(ctx.bands.get(band, {})))
	if bands.size() == 1:
		return V.WARD_ONE if wards else V.BAND_ONE
	return (V.WARDS_COUNT if wards else V.BANDS_COUNT) % bands.size()


static func _detail(line: Line, ctx: Context) -> Detail:
	var out := Detail.new()
	out.title = line.text
	out.danger = line.tone == LookStyle.Tone.DANGER
	var first: Dictionary = line.events[0]
	out.painting = _painting(first, ctx)
	var folded := line.events.size() > 1
	out.place = V.NO_PLACE if folded else _place(line.events, ctx)
	if people_kind(first) != "":
		_people(out, line, ctx)
		if line.events.size() > 1:
			return out
	for event: Dictionary in line.events:
		var row := Row.new()
		row.event = event
		row.text = ctx.words.row_label(event)
		var kind := String(event["kind"])
		if not HudEventVocab.LABEL_ONLY_KINDS.has(kind) and not EventWords.is_settle_site(event) \
				and people_kind(event) == "":
			row.detail = _unsaid(EventWords.detail_phrase(String(event["detail"]), kind),
				row.text + " " + line.text)
		row.band = _band_name(band_of(event), ctx)
		row.danger = String(event["rung"]) == HudEventVocab.RUNG_ALERT
		row.links = ctx.links_of.call(event)
		row.dim = row.links.any(func(link: EventLinks.Link) -> bool: return link.kind == EventLinks.GONE)
		if folded and not row.links.any(func(link: EventLinks.Link) -> bool: return link.kind in EventLinks.PLACES):
			row.place = _event_place(event, ctx)
		out.rows.append(row)
	return out


## `phrase` without what `said` already says.
static func _unsaid(phrase: String, said: String) -> String:
	var spoken := said.to_lower()
	return HudEventVocab.DETAIL_PHRASE_SEPARATOR.join(Array(phrase.split(HudEventVocab.DETAIL_PHRASE_SEPARATOR, false))
		.filter(func(part: String) -> bool: return not spoken.contains(part.to_lower())))


static func _people(out: Detail, line: Line, ctx: Context) -> void:
	var kinds: Array[String] = []
	for event: Dictionary in line.events:
		if not kinds.has(people_kind(event)):
			kinds.append(people_kind(event))
	# The turns something was said of: the one being played has nothing yet.
	var oldest := line.tick
	var newest := line.tick
	for event: Dictionary in ctx.all:
		oldest = mini(oldest, int(event["tick"]))
		newest = maxi(newest, int(event["tick"]))
	kinds.sort_custom(func(a: String, b: String) -> bool: return V.PEOPLE_ORDER.find(a) < V.PEOPLE_ORDER.find(b))
	for what: String in kinds:
		var counts: Dictionary = {}
		for event: Dictionary in ctx.all:
			if people_kind(event) == what and (ctx.ward == 0 or band_of(event) == ctx.ward):
				counts[int(event["tick"])] = int(counts.get(int(event["tick"]), 0)) + _count(event)
		var chart := Chart.new()
		chart.what = what
		chart.title = V.CHART_TITLES[what]
		for turn in range(maxi(oldest, 0), newest + 1):
			var bar := Bar.new()
			bar.turn = turn
			bar.count = int(counts.get(turn, 0))
			bar.chosen = turn == line.tick
			if bar.chosen:
				var own := 0
				for event: Dictionary in line.events:
					if people_kind(event) == what:
						own += _count(event)
				bar.more = maxi(bar.count - own, 0)
				bar.count = own
			chart.bars.append(bar)
		out.charts.append(chart)
	var by_band: Dictionary = {}
	for event: Dictionary in line.events:
		var band := band_of(event)
		if not by_band.has(band):
			by_band[band] = []
		(by_band[band] as Array).append(event)
	for band: int in by_band:
		var share := Share.new()
		share.name = _band_name(band, ctx)
		share.words = _share_words(by_band[band], kinds)
		if line.events.size() > 1:
			share.place = _place(Array(by_band[band], TYPE_DICTIONARY, &"", null), ctx)
		out.shares.append(share)


## One band's part of a people line: each kind's count, and for the dead who they were and of what.
static func _share_words(events: Array, kinds: Array[String]) -> String:
	var said := PackedStringArray()
	for what: String in kinds:
		var of_kind := events.filter(func(event: Dictionary) -> bool: return people_kind(event) == what)
		if of_kind.is_empty():
			continue
		if what == V.DIED:
			said.append_array(_deaths(of_kind, of_kind.size() == events.size()))
			continue
		var count := 0
		for event: Dictionary in of_kind:
			count += _count(event)
		said.append(String(V.SHARE_WORDS[what]) % HudArmyVocab.grouped(count))
	return V.SHARE_JOIN.join(said)


## `2 children of hunger` for each who and cause; with other kinds beside them, `3 died of cold`.
static func _deaths(events: Array, alone: bool) -> PackedStringArray:
	var totals: Dictionary = {}
	for event: Dictionary in events:
		var detail := String(event["detail"])
		var key := [EventWords.detail_token(detail, "bracket"), EventWords.detail_token(detail, "cause")]
		totals[key] = int(totals.get(key, 0)) + _count(event)
	var out := PackedStringArray()
	for key: Array in totals:
		var count := HudArmyVocab.grouped(int(totals[key]))
		var who := String(V.WHO_WORDS.get(key[0], ""))
		if int(totals[key]) == 1:
			who = String(V.WHO_WORDS_ONE.get(key[0], ""))
		if who != "":
			count = "%s %s" % [count, who]
		if not V.CAUSE_WORDS.has(key[1]):
			out.append(V.DIED_SUM % count)
		elif alone:
			out.append(V.OF_CAUSE % [count, V.CAUSE_WORDS[key[1]]])
		else:
			out.append(V.DIED_OF_SUM % [count, V.CAUSE_WORDS[key[1]]])
	return out


## A painting that is plainly of the thing: the army, the herd, else the band's own place. `{}` for none.
static func _painting(event: Dictionary, ctx: Context) -> Dictionary:
	var kind := String(event["kind"])
	var species := EventWords.species_of(String(event["detail"]))
	if species != "":
		return HudPaintingVocab.for_herd(species, false)
	if HudEventVocab.BATTLE_KINDS.has(kind) or HudEventVocab.SIGHTING_KINDS.has(kind):
		return HudPaintingVocab.for_army(false)
	var band: Dictionary = ctx.bands.get(band_of(event), {})
	if band.is_empty():
		return {}
	var stage := String(band.get("settlement_stage_id", ""))
	if stage == "":
		stage = String(HudFormat.settlement_stage_view(band).get("id", ""))
	return HudPaintingVocab.for_band(stage)


## The one place the line is about, `V.NO_PLACE` when it is about more than one.
static func _place(events: Array[Dictionary], ctx: Context) -> Vector2i:
	var at := _event_place(events[0], ctx)
	for event: Dictionary in events:
		if _event_place(event, ctx) != at:
			return V.NO_PLACE
	return at


## An event's own hex, else its band's.
static func _event_place(event: Dictionary, ctx: Context) -> Vector2i:
	var detail := String(event["detail"])
	var hex := EventWords.army_event_hex(detail)
	if hex.x < 0:
		hex = EventWords.detail_hex(detail)
	if hex.x >= 0:
		return hex
	var x := EventWords.detail_token(detail, "x")
	var y := EventWords.detail_token(detail, "y")
	if x.is_valid_int() and y.is_valid_int():
		return Vector2i(int(x), int(y))
	var band: Dictionary = ctx.bands.get(band_of(event), {})
	if band.is_empty():
		return ctx.known.get(band_of(event), V.NO_PLACE)
	return Vector2i(int(band.get("current_x", -1)), int(band.get("current_y", -1)))
