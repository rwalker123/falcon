class_name LandPanelModel
extends RefCounted

## **What the land panel says**, data in and a Dictionary out: no nodes, no controllers. `facts` is what
## `LandPanelController` gathered; the answer is
## `{kind, heading, heading_action, heading_step, quiet, names, verbs, columns, more, page, pages, painting}`.
## `heading_step` is `{prev, next}` actions for `‹ name ›`; `more` counts the columns off this page.
##
## A column is `{id, name, name_action, figure, figure_tone, side, side_tone, tail, tail_tone, bar, pips,
## note, note_tone, stepper, links, tooltip, rank}` (`tail` follows `side` after a comma); `bar` is `{value, max, mark, tone}`, `pips` is `{filled, count}`, `stepper` is
## `{value, can_lower, can_raise, action}`. `choices` is `[{word, chosen, enabled, reason, meta}]`, `pick` is
## `{label, can_step, can_open, prev, next, open, tooltip}`, `drag` the action an adjustable bar mark sends
## (with `value` 0..1 and `committed`). `align_foot` keeps the figure and bar rows so what is under them
## stands on the common line. A missing part is `""`, `[]` or `{}`.

const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")


## `column_limit` is how many columns the width holds.
static func build(facts: Dictionary, column_limit: int, page: int = 0, room: float = 0.0) -> Dictionary:
	var model := {
		"kind": String(facts.get("kind", "")),
		"heading": String(facts.get("heading", "")),
		"heading_action": facts.get("heading_action", {}),
		"quiet": facts.get("quiet", []),
		"heading_step": facts.get("heading_step", {}),
		"names": facts.get("names", []),
		"verbs": facts.get("verbs", []),
		"columns": [],
		"more": 0,
		"painting": facts.get("painting", {}),
	}
	if String(facts.get(V.LAYOUT, "")) == V.LAYOUT_JOB:
		model[V.LAYOUT] = V.LAYOUT_JOB
		model["parts"] = facts.get("parts", [])
		return model
	if String(facts.get(V.LAYOUT, "")) == V.LAYOUT_CREW:
		model[V.LAYOUT] = V.LAYOUT_CREW
		model[V.GROUPS] = facts.get(V.GROUPS, [])
		model[V.STATS] = facts.get(V.STATS, {})
		model["page"] = page
		return model
	if String(facts.get(V.LAYOUT, "")) == V.LAYOUT_THINGS:
		_add_things(model, facts, page, room)
		return model
	var columns: Array = facts.get("columns", [])
	var order: Array = range(columns.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		var ra := int(columns[a].get("rank", V.RANK_PLAIN))
		var rb := int(columns[b].get("rank", V.RANK_PLAIN))
		return ra < rb if ra != rb else a < b)
	var sorted: Array = []
	for index: int in order:
		sorted.append(columns[index])
	var limit := maxi(column_limit, 1)
	# Columns that carry their own width stand as many to a page as fit it, narrowed by `WIDTH_MIN_SCALE`.
	var sized := room > 0.0 and not sorted.is_empty() and float(sorted[0].get("width", 0.0)) > 0.0
	var starts: Array[int] = [0]
	var used := 0.0
	for index in sorted.size():
		var wide: float = maxf(float(sorted[index].get("width", 0.0)) * V.WIDTH_MIN_SCALE,
			float(sorted[index].get("min_width", 0.0)))
		var full: bool = used + wide > room if sized else index - starts.back() >= limit
		if full and index > starts.back():
			starts.append(index)
			used = 0.0
		used += wide
	var pages := starts.size()
	var shown := clampi(page, 0, pages - 1)
	var until := starts[shown + 1] if shown + 1 < pages else sorted.size()
	model["columns"] = sorted.slice(starts[shown], until)
	model["more"] = sorted.size() - (model["columns"] as Array).size()
	model["page"] = shown
	model["pages"] = pages
	return model


## The hex as things: ordered by rank (what else stands here first), as many to a page as the width holds.
## `wide` puts the heading beside them in a column of `head_width`.
static func _add_things(model: Dictionary, facts: Dictionary, page: int, room: float) -> void:
	var items: Array = facts.get(V.ITEMS, [])
	var order: Array = range(items.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		var ra := int(items[a].get("rank", V.RANK_PLAIN))
		var rb := int(items[b].get("rank", V.RANK_PLAIN))
		return ra < rb if ra != rb else a < b)
	var quiet: Array = facts.get("panel_quiet", [])
	var wide := room >= V.THINGS_WIDE_FROM
	var head := things_head_width(String(model["heading"]), quiet) if wide else 0.0
	var space := room - (head + V.THINGS_HEAD_GAP if wide else 0.0) \
		- (LookStyle.CLOSE_HIT.x + V.CLOSE_GAP if wide else 0.0)
	var ordered: Array = order.map(func(index: int) -> Dictionary: return items[index])
	# The panel has grown as far as it may: the pictures shrink, and only then does the row turn into pages.
	var tall := ThingsRow.fitted_height(ordered, not wide, space)
	var pages := ThingsRow.pages(ordered, not wide, space, tall)
	if pages.size() > 1:
		tall = ThingsRow.art_height(true)
		pages = ThingsRow.pages(ordered, not wide, space - V.THINGS_PAGER_WIDTH, tall)
	model["art_tall"] = tall
	var shown := clampi(page, 0, maxi(pages.size() - 1, 0))
	var on_page: Array = pages[shown] if not pages.is_empty() else []
	model[V.LAYOUT] = V.LAYOUT_THINGS
	model["quiet"] = quiet
	model[V.JOINED] = bool(facts.get(V.JOINED, false))
	model["names"] = []
	model["wide"] = wide
	model["head_width"] = head
	model["things_room"] = space - (V.THINGS_PAGER_WIDTH if pages.size() > 1 else 0.0)
	model[V.ITEMS] = on_page
	model["more"] = items.size() - on_page.size()
	model["page"] = shown
	model["pages"] = pages.size()


## The px of words' width the hex's row takes in one piece, its heading beside it.
static func things_wanted_width(heading: String, quiet: Array, items: Array) -> float:
	return things_head_width(heading, quiet) + V.THINGS_HEAD_GAP + ThingsRow.row_width(items, false) \
		+ LookStyle.CLOSE_HIT.x + V.CLOSE_GAP


## The wide heading's column: its name, and the quiet line under it.
static func things_head_width(heading: String, quiet: Array) -> float:
	var named := LookStyle.heading_font().get_string_size(heading, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
		LookStyle.HEADING_SIZE).x
	var under := 0.0
	for entry: Dictionary in quiet:
		var font := LookStyle.strong_font() if bool(entry.get("strong", false)) else LookStyle.text_font()
		under += font.get_string_size(String(entry["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1.0,
			LookStyle.SIDE_SIZE).x + V.HEADING_GAP
	return clampf(ceilf(maxf(named, under)), V.THINGS_HEAD_MIN, V.THINGS_HEAD_MAX)


## One column, every part defaulted. `rank` orders it (danger, warning, worked, buildable, plain, unbuilt).
static func column(id: String, name: String, parts: Dictionary = {}) -> Dictionary:
	var out := {
		"id": id, "name": name, "name_short": "", "name_action": {}, "name_tooltip": "",
		"figure": "", "figure_tone": LookStyle.Tone.INK, "side": "", "side_short": "", "side_tone": LookStyle.Tone.INK,
		"tail": "", "tail_tone": LookStyle.Tone.INK, "keep_bar_row": false,
		"bar": {}, "pips": {}, "note": "", "note_tone": LookStyle.Tone.INK, "stepper": {}, "links": [],
		"choices": [], "pick": {}, "drag": {}, "align_foot": false, "width": 0.0, "min_width": 0.0,
		"tooltip": "", "rank": V.RANK_PLAIN, "alert": "", "alert_danger": false,
	}
	out.merge(parts, true)
	return out


static func bar(value: float, maximum: float, mark: float = LookStyle.BAR_NO_MARK,
		tone: LookStyle.Tone = LookStyle.Tone.INK) -> Dictionary:
	return {"value": value, "max": maximum, "mark": mark, "tone": tone}


## `Alluvial Plain` as `Alluvial plain`: the first letter keeps its case, the rest is lower.
## Several things worked the same way show different people: each further one takes the next figure of
## that work's crew.
static func vary_people(items: Array) -> void:
	var crews: Array = [HudObjectVocab.GATHER_CREW, HudObjectVocab.HUNT_CREW, HudObjectVocab.HERD_CREW,
		HudObjectVocab.WOOD_CREW, HudObjectVocab.STONE_CREW]
	var seen: Dictionary = {}
	for item: Dictionary in items:
		var art := String(item.get("art", ""))
		for crew: Array in crews:
			if art == crew[0]:
				var at := int(seen.get(art, 0))
				item["art"] = crew[at % crew.size()]
				seen[art] = at + 1


static func sentence_case(text: String) -> String:
	return text if text.is_empty() else text[0] + text.substr(1).to_lower()


## `Scouting` as `scouting`, the names inside it left alone.
static func lower_first(text: String) -> String:
	return text if text.is_empty() else text[0].to_lower() + text.substr(1)


## A rate at one decimal; one too small to show at that is given finer.
static func rate(value: float) -> String:
	var text: String = V.RATE % value
	return SourceForecast.format_signed(value) if absf(text.to_float()) <= 0.0 and value != 0.0 else text


## `thing` names what is lost where the words stand beside a count of hands.
static func lost_words(grace: int, thing: String = "") -> String:
	var words := V.LOST_NOW if grace <= 0 else V.LOST_IN_ONE if grace == 1 else V.LOST_IN % grace
	return words if thing == "" else V.THING_LOST % [thing, words]


## The rank of a work column: in danger, worked, open to be worked, or neither.
static func work_rank(danger: bool, crew: int, openable: bool) -> int:
	if danger:
		return V.RANK_DANGER
	if crew > 0:
		return V.RANK_WORKED
	return V.RANK_BUILDABLE if openable else V.RANK_PLAIN


## A job's column. A worked one reads `<n> hands`, then **one** thing after a comma: the danger if there is
## one (lost, short of kit), else the warning word, else what it is doing (`stock`), else what it brings a
## turn (`brings`). What that pushes out goes in the hover. One nobody works leads with what is there
## (`amount`, `amount_side`), except a paused build (`0 building`) and, unless it `keeps_amount` (a store),
## one with something to warn of. `job` is `{id, name, name_short, crew, has_crew, keeps_amount, amount,
## amount_side, stock, brings, warn, lost, kit_short, note, name_action, stepper, tooltip, held}`; `lost`
## is the turns left, or -1 when nothing is being lost.
static func job_column(job: Dictionary) -> Dictionary:
	var lost := int(job.get("lost", -1))
	var short := String(job.get("kit_short", ""))
	var crew := int(job.get("crew", 0))
	var has_crew := bool(job.get("has_crew", true))
	var stock := String(job.get("stock", ""))
	var brings := String(job.get("brings", ""))
	var amount := String(job.get("amount", ""))
	var warn := String(job.get("warn", ""))
	var danger := ""
	if lost >= 0:
		danger = lost_words(lost, String(job.get("thing", "")))
	elif short != "":
		danger = V.SHORT % short
	var told := danger if danger != "" else warn
	var worked := has_crew and (crew > 0 or amount == "" or stock != ""
		or (told != "" and not bool(job.get("keeps_amount", false))))
	var side := ""
	var tail := told
	if worked and crew == 0 and stock != "" and told == "":
		side = stock
	elif worked:
		side = V.HAND if crew == 1 else V.HANDS
		if tail == "":
			tail = stock if stock != "" else brings
	else:
		side = stock if stock != "" else String(job.get("amount_side", ""))
	var displaced: Array[String] = []
	for word: String in [warn, stock, brings]:
		if word != "" and word != tail and word != side:
			displaced.append(word)
	var tooltip := String(job.get("tooltip", ""))
	if not displaced.is_empty():
		var lines: Array[String] = displaced.duplicate()
		lines.append(tooltip)
		tooltip = HudFormat.join_tooltip_lines(lines)
	# Red is for something about to be lost; a short kit is main ink.
	var tone := LookStyle.Tone.DANGER if lost >= 0 else LookStyle.Tone.INK
	var openable: bool = not (job.get("name_action", {}) as Dictionary).is_empty()
	var figure := ""
	if has_crew:
		figure = str(crew) if worked else amount
	var rank := work_rank(danger != "", maxi(crew, int(bool(job.get("held", false)))), openable)
	if danger == "" and warn != "":
		rank = V.RANK_WARNING
	return column(String(job["id"]), String(job["name"]), {
		"alert": told, "alert_danger": lost >= 0,
		"name_short": String(job.get("name_short", "")),
		"figure": figure, "side": side, "tail": tail, "tail_tone": tone,
		"source": (job.get("source", {}) as Dictionary).merged({"crew": crew, "danger": danger,
			"warn": warn}) if job.has("source") else {},
		"note": String(job.get("note", "")),
		"name_action": job.get("name_action", {}), "stepper": job.get("stepper", {}),
		"tooltip": tooltip, "rank": rank,
	})


## Food a turn a herd gives at the food peak, `0` without a growth curve.
static func herd_peak_food(herd: Dictionary, prefix: String) -> float:
	var samples := SourceForecast.regrowth_samples(herd, prefix)
	if not SourceForecast.has_growth_curve(samples):
		return 0.0
	return maxf(SourceForecast.regrowth_at(samples, SourceForecast.FLOOR_FOOD_PEAK), 0.0) \
		* float(herd.get(SourceForecast.FORECAST_PROVISIONS_PER_BIOMASS_KEY, 0.0))


## The painting of a hex: the ground, with the jobs worked on it in the picture.
static func land_painting(terrain_id: int, farmed: bool, quarried: bool) -> Dictionary:
	var jobs: Array = []
	if farmed:
		jobs.append(HudPaintingVocab.JOB_FARM)
	if quarried:
		jobs.append(HudPaintingVocab.JOB_QUARRY)
	return HudPaintingVocab.for_land(terrain_id, jobs)
