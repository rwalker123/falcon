class_name LandPanelModel
extends RefCounted

## **What the land panel says**, data in and a Dictionary out: no nodes, no controllers. `facts` is what
## `LandPanelController` gathered; the answer is
## `{kind, heading, heading_action, quiet, names, verbs, columns, more, painting}`.
##
## A column is `{id, name, name_action, figure, figure_tone, side, side_tone, bar, pips, note, note_tone,
## stepper, links, tooltip, rank}`; `bar` is `{value, max, mark, tone}`, `pips` is `{filled, count}`, `stepper` is
## `{value, can_lower, can_raise, action}`. A missing part is `""` or `{}`.

const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")


## `column_limit` is how many columns the width holds.
static func build(facts: Dictionary, column_limit: int) -> Dictionary:
	var model := {
		"kind": String(facts.get("kind", "")),
		"heading": String(facts.get("heading", "")),
		"heading_action": facts.get("heading_action", {}),
		"quiet": facts.get("quiet", []),
		"names": facts.get("names", []),
		"verbs": facts.get("verbs", []),
		"columns": [],
		"more": 0,
		"painting": facts.get("painting", {}),
	}
	var columns: Array = facts.get("columns", [])
	var order: Array = range(columns.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		var ra := int(columns[a].get("rank", V.RANK_PLAIN))
		var rb := int(columns[b].get("rank", V.RANK_PLAIN))
		return ra < rb if ra != rb else a < b)
	var sorted: Array = []
	for index: int in order:
		sorted.append(columns[index])
	var limit := maxi(column_limit, 0)
	model["more"] = maxi(sorted.size() - limit, 0)
	model["columns"] = sorted.slice(0, limit)
	return model


## One column, every part defaulted. `rank` orders it (danger, warning, worked, buildable, plain, unbuilt).
static func column(id: String, name: String, parts: Dictionary = {}) -> Dictionary:
	var out := {
		"id": id, "name": name, "name_short": "", "name_action": {}, "name_tooltip": "",
		"figure": "", "figure_tone": LookStyle.Tone.INK, "side": "", "side_short": "", "side_tone": LookStyle.Tone.INK,
		"bar": {}, "pips": {}, "note": "", "note_tone": LookStyle.Tone.INK, "stepper": {}, "links": [],
		"tooltip": "", "rank": V.RANK_PLAIN,
	}
	out.merge(parts, true)
	return out


static func bar(value: float, maximum: float, mark: float = LookStyle.BAR_NO_MARK,
		tone: LookStyle.Tone = LookStyle.Tone.INK) -> Dictionary:
	return {"value": value, "max": maximum, "mark": mark, "tone": tone}


## `Alluvial Plain` as `Alluvial plain`: the first letter keeps its case, the rest is lower.
static func sentence_case(text: String) -> String:
	return text if text.is_empty() else text[0] + text.substr(1).to_lower()


## `Scouting` as `scouting`, the names inside it left alone.
static func lower_first(text: String) -> String:
	return text if text.is_empty() else text[0].to_lower() + text.substr(1)


## A rate at one decimal; one too small to show at that is given finer.
static func rate(value: float) -> String:
	var text: String = V.RATE % value
	return SourceForecast.format_signed(value) if absf(text.to_float()) <= 0.0 and value != 0.0 else text


static func lost_words(grace: int) -> String:
	if grace <= 0:
		return V.LOST_NOW
	return V.LOST_IN_ONE if grace == 1 else V.LOST_IN % grace


## The rank of a work column: in danger, worked, open to be worked, or neither.
static func work_rank(danger: bool, crew: int, openable: bool) -> int:
	if danger:
		return V.RANK_DANGER
	if crew > 0:
		return V.RANK_WORKED
	return V.RANK_BUILDABLE if openable else V.RANK_PLAIN


## A job's column. A worked one leads with its hands: the danger, else what it is doing (`stock`), else
## `hands` with what it brings a turn (`brings`). One nobody works leads with what is there (`amount`,
## `amount_side`). `job` is `{id, name, name_short, crew, has_crew, amount, amount_side, stock, brings,
## lost, kit_short, note, name_action, stepper, tooltip, held}`; `lost` is the turns left, or -1 when
## nothing is being lost.
static func job_column(job: Dictionary) -> Dictionary:
	var lost := int(job.get("lost", -1))
	var short := String(job.get("kit_short", ""))
	var crew := int(job.get("crew", 0))
	var has_crew := bool(job.get("has_crew", true))
	var stock := String(job.get("stock", ""))
	var brings := String(job.get("brings", ""))
	var amount := String(job.get("amount", ""))
	var worked := has_crew and (crew > 0 or amount == "")
	var side := stock
	var side_short := ""
	if worked and stock == "":
		side = V.HAND if crew == 1 else V.HANDS
		if brings != "":
			side_short = brings
			side += V.SIDE_JOIN + brings
	elif not worked and stock == "":
		side = String(job.get("amount_side", ""))
	var tone := LookStyle.Tone.INK
	if lost >= 0:
		side = lost_words(lost)
		side_short = ""
		tone = LookStyle.Tone.DANGER
	elif short != "":
		side = V.SHORT % short
		side_short = ""
		tone = LookStyle.Tone.DANGER
	var openable: bool = not (job.get("name_action", {}) as Dictionary).is_empty()
	var figure := ""
	if has_crew:
		figure = str(crew) if worked else amount
	return column(String(job["id"]), String(job["name"]), {
		"name_short": String(job.get("name_short", "")),
		"figure": figure,
		"side": side, "side_short": side_short, "side_tone": tone,
		"note": String(job.get("note", "")),
		"name_action": job.get("name_action", {}), "stepper": job.get("stepper", {}),
		"tooltip": String(job.get("tooltip", "")),
		"rank": work_rank(tone == LookStyle.Tone.DANGER, maxi(crew, int(bool(job.get("held", false)))), openable),
	})


## The painting of a hex: the ground, with the jobs worked on it in the picture.
static func land_painting(terrain_id: int, farmed: bool, quarried: bool) -> Dictionary:
	var jobs: Array = []
	if farmed:
		jobs.append(HudPaintingVocab.JOB_FARM)
	if quarried:
		jobs.append(HudPaintingVocab.JOB_QUARRY)
	return HudPaintingVocab.for_land(terrain_id, jobs)
