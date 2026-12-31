class_name LandPanelModel
extends RefCounted

## **What the land panel says**, data in and a Dictionary out: no nodes, no controllers. `facts` is what
## `LandPanelController` gathered; the answer is
## `{kind, heading, heading_action, quiet, names, verbs, columns, more, painting}`.
##
## A column is `{id, name, name_action, figure, figure_tone, side, side_tone, bar, pips, note, note_tone,
## stepper, tooltip, rank}`; `bar` is `{value, max, mark, tone}`, `pips` is `{filled, count}`, `stepper` is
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


## One column, every part defaulted. `rank` orders it (danger, worked, buildable, plain).
static func column(id: String, name: String, parts: Dictionary = {}) -> Dictionary:
	var out := {
		"id": id, "name": name, "name_short": "", "name_action": {}, "name_tooltip": "",
		"figure": "", "figure_tone": LookStyle.Tone.INK, "side": "", "side_short": "", "side_tone": LookStyle.Tone.INK,
		"bar": {}, "pips": {}, "note": "", "note_tone": LookStyle.Tone.INK, "stepper": {},
		"tooltip": "", "rank": V.RANK_PLAIN,
	}
	out.merge(parts, true)
	return out


static func bar(value: float, maximum: float, mark: float = LookStyle.BAR_NO_MARK,
		tone: LookStyle.Tone = LookStyle.Tone.INK) -> Dictionary:
	return {"value": value, "max": maximum, "mark": mark, "tone": tone}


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


## A job's column: hands, then the danger or what is there, then who sends them or what they bring.
## `job` is `{id, name, name_short, crew, has_crew, stock, lost, kit_short, note, name_action, stepper, tooltip}`;
## `lost` is the turns left, or -1 when nothing is being lost.
static func job_column(job: Dictionary) -> Dictionary:
	var lost := int(job.get("lost", -1))
	var short := String(job.get("kit_short", ""))
	var side := String(job.get("stock", ""))
	var tone := LookStyle.Tone.INK
	if lost >= 0:
		side = lost_words(lost)
		tone = LookStyle.Tone.DANGER
	elif short != "":
		side = V.SHORT % short
		tone = LookStyle.Tone.DANGER
	var crew := int(job.get("crew", 0))
	var openable: bool = not (job.get("name_action", {}) as Dictionary).is_empty()
	return column(String(job["id"]), String(job["name"]), {
		"name_short": String(job.get("name_short", "")),
		"figure": str(crew) if bool(job.get("has_crew", true)) else "",
		"side": side, "side_tone": tone,
		"note": String(job.get("note", "")),
		"name_action": job.get("name_action", {}), "stepper": job.get("stepper", {}),
		"tooltip": String(job.get("tooltip", "")),
		"rank": work_rank(tone == LookStyle.Tone.DANGER, crew, openable),
	})


## The painting of a hex: the ground, with the jobs worked on it in the picture.
static func land_painting(terrain_id: int, farmed: bool, quarried: bool) -> Dictionary:
	var jobs: Array = []
	if farmed:
		jobs.append(HudPaintingVocab.JOB_FARM)
	if quarried:
		jobs.append(HudPaintingVocab.JOB_QUARRY)
	return HudPaintingVocab.for_land(terrain_id, jobs)
