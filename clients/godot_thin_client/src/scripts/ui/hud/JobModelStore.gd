class_name JobModelStore
extends RefCounted

## **What a store's, a rack's or a monument's job says** (`tile:<x>,<y>:<branch>`), and what the first
## build on ground with nothing on it says. Data in and a Dictionary out, in `JobModel`'s shape.
## `gathered`: `facts` (`tile_facts`), `rows` (the ladder's rows), `goods` (the goods rows), `painting`,
## `ground`, `names` (good display names).

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

## Which heading words the small panel stands in its parts row instead.
const ROW_KEEPER := "keeper"
const ROW_STATE := "state"


static func store(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	if bool(f["standing"]):
		return JobModel.plain(_standing(gathered))
	return JobModel.plain(_first_build(gathered))


# ---- something stands, is being built or is falling in ---------------------------------

static func _standing(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var columns: Array = []
	if bool(f["is_store"]):
		columns.append(_holds_column(f))
	columns.append(_hands_column(f))
	if not (gathered["rows"] as Array).is_empty():
		columns.append(_improve_column(gathered["rows"]))
	if bool(f["picker"]):
		columns.append(who_column(f, J.WHO, "who"))
	return {
		"title": String(f["name"]), "quiet": _quiet(gathered), "verbs": _verbs(f), "columns": columns,
		"sections": JobModel.written_columns(columns, ["holds", "hands"] + _who_ids(f)) + _standing_sections(gathered),
	}


static func _quiet(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var out: Array = [{"text": String(gathered["ground"]), "action": JobModel.action(J.OP_BACK)},
		{"text": keeper_words(f), "row": ROW_KEEPER}]
	var state := String(f["state"])
	# A build the ladder calls stalled is not "building" in the heading.
	var stalled := _stalled_face(gathered)
	if stalled != "":
		state = stalled
	if state != "":
		var entry := {"text": LandPanelModel.lower_first(state), "row": ROW_STATE}
		if stalled == "" and state.begins_with(HudStorageVocab.STORE_BUILDING_LINE):
			entry["building"] = true
		if bool(f["state_warn"]) or stalled != "":
			entry["tone"] = LookStyle.Tone.DANGER
		out.append(entry)
	if String(f["reach"]) != "":
		out.append({"text": LandPanelModel.lower_first(String(f["reach"]))})
	out.append_array(JobModel.levied(f["band"], f.get("working_row", {})))
	out.append_array(JobModel.out_there(gathered))
	return out


static func keeper_words(f: Dictionary) -> String:
	var owner := String(f["owner"])
	if bool(f["looked_after"]):
		return J.LOOKS_AFTER % owner
	if bool(f["owned"]):
		return J.UNKEPT % owner
	return owner


static func _stalled_face(gathered: Dictionary) -> String:
	for row: Dictionary in gathered.get("rows", []):
		var face := String(row["cost"]).get_slice("\n", 0)
		if face.contains(J.STALLED):
			return face.trim_prefix("%s " % HudSelectionVocab.RUNG_HAZARD_GLYPH)
	return ""


static func _verbs(f: Dictionary) -> Array:
	var out: Array = []
	if bool(f["can_fetch"]):
		out.append({"word": HudStoresVocab.FETCH_BUTTON, "tooltip": HudStoresVocab.FETCH_TIP,
			"action": JobModel.action(J.OP_FETCH)})
	if bool(f["looked_after"]):
		out.append({"word": HudStoresVocab.STORE_PAGE_STOP, "tooltip": String(f["stop_tip"]),
			"action": JobModel.action(J.OP_STOP)})
	else:
		var take_over := bool(f["take_over"])
		out.append({
			"word": HudStoresVocab.STORE_PAGE_TAKE_OVER if take_over else HudStoresVocab.STORE_PAGE_SEND_WORKERS,
			"tooltip": HudStoresVocab.STORE_PAGE_TAKE_OVER_TIP if take_over
				else HudStoresVocab.STORE_PAGE_SEND_WORKERS_TIP,
			"action": JobModel.action(J.OP_KEEP_UP)})
	return out


## The ladder's column has no line for both a warning and `Cancel`: the warning goes to the hover and
## the words beside the rung turn red.
static func _improve_column(rows: Array) -> Dictionary:
	var out := JobModel.ladder_column(rows)
	if out.has("note") and out.has("links"):
		out["tooltip"] = HudFormat.join_tooltip_lines([String(out["note"]), String(out.get("tooltip", ""))])
		out["side_tone"] = LookStyle.Tone.DANGER
		out.erase("note")
		out.erase("note_tone")
	return out


static func _holds_column(f: Dictionary) -> Dictionary:
	var capacity := int(f["capacity"])
	var side := J.STOCK_OF % HudArmyVocab.grouped(capacity)
	if not bool(f["goods_store"]):
		side = J.OF_FOOD % HudArmyVocab.grouped(capacity)
	return JobModel.column("holds", J.HOLDS, {"figure": HudArmyVocab.grouped(int(f["held"])), "side": side,
		"bar": LandPanelModel.bar(float(f["held"]), maxf(float(capacity), 1.0))})


static func _hands_column(f: Dictionary) -> Dictionary:
	var wants := int(f["wants"])
	var workers := int(f["workers"])
	var split := HudStorageVocab.hands_split(f.get("improvement", {}), int(f["keeping"]))
	var needs := J.IT_NEEDS % wants if wants > 0 else ""
	if split.is_empty():
		return JobModel.column("hands", J.HANDS, {"count": workers, "figure": str(workers), "side": needs})
	return JobModel.column("hands", J.HANDS, {"count": int(split["total"]), "figure": split["figure"], "side": split["side"],
		"note": needs if int(split["building"]) < wants else ""})


## The picked band or tribe, and the way to the big view's `Who` where there is a choice.
static func who_column(f: Dictionary, title: String, id: String) -> Dictionary:
	var parts := {"figure": String(f["who_name"])}
	if _has_choice(f):
		var open := JobModel.action(J.OP_BIG, {"section": J.SECTION_WHO})
		parts["links"] = [{"text": J.CHANGE, "action": open}]
		parts["name_action"] = open
	return JobModel.column(id, title, parts)


## The id of the who columns a big view must write out: none where its `Who` section lists them.
static func _who_ids(f: Dictionary) -> Array:
	return [] if _has_choice(f) and bool(f.get("picker", true)) else ["who", "keeper"]


static func _has_choice(f: Dictionary) -> bool:
	return (f["who"] as Array).size() > 1


static func who_section(f: Dictionary, side: int) -> Dictionary:
	if not _has_choice(f):
		return {}
	var rows: Array = []
	for row: Dictionary in f["who"]:
		var distance := int(row.get("distance", -1))
		rows.append({"name": row["name"], "idle": J.IDLE_HANDS % int(row["idle"]),
			"distance": "" if distance < 0 else (J.HERE if distance == 0 else JobModel.distance_words(distance)),
			"chosen": row["chosen"], "action": row["action"]})
	return {J.KIND: J.S_WHO, J.SIDE: side, "title": J.WHO, "rows": rows}


static func _painting_section(gathered: Dictionary, side: int) -> Dictionary:
	return {J.KIND: J.S_PAINTING, J.SIDE: side, "painting": gathered["painting"]}


static func _ladder_section(gathered: Dictionary, side: int) -> Dictionary:
	return {J.KIND: J.S_IMPROVE, J.SIDE: side, "title": J.IMPROVE, "rows": gathered["rows"]}


static func _standing_sections(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var listed := bool(f["is_store"])
	var side := 1 if listed else 0
	var out: Array = []
	if listed:
		out.append(_goods_section(gathered))
	out.append(_painting_section(gathered, side))
	if not (gathered["rows"] as Array).is_empty():
		out.append(_ladder_section(gathered, side))
	var who := who_section(f, 1) if bool(f["picker"]) else {}
	if not who.is_empty():
		out.append(who)
	var lines: Array = []
	if bool(f["falling"]):
		lines.append(JobModel.line(HudWorkVocab.STORE_FALLS_IN_HOVER, true))
	if not lines.is_empty():
		out.append({J.KIND: J.S_NOTES, J.SIDE: 1, "lines": lines})
	return out


# ---- the goods and their goals ---------------------------------------------------------

## What the store holds and what has a goal: `[{good, held, goal}]`, held goods most first, then
## goal-only goods by name. A food store has the one row, Food, held or not.
static func rows_of(improvement: Dictionary) -> Array:
	var goals := {}
	for goal in improvement.get("store_goals", []):
		if goal is Dictionary:
			goals[String((goal as Dictionary).get("good", ""))] = int((goal as Dictionary).get("value", 0))
	if not HudWorkVocab.is_goods_store(improvement):
		return [{"good": HudStoresVocab.GOOD_FOOD, "held": SupplyPlan.held_of(improvement, HudStoresVocab.GOOD_FOOD),
			"goal": int(goals.get(HudStoresVocab.GOOD_FOOD, HudStoresVocab.GOAL_UNSET))}]
	var rows: Array = []
	var seen := {}
	for good in SupplyPlan.held_goods(improvement):
		seen[String(good)] = true
		rows.append({"good": String(good), "held": SupplyPlan.held_of(improvement, String(good)),
			"goal": int(goals.get(String(good), HudStoresVocab.GOAL_UNSET))})
	var rest: Array = []
	for good in goals:
		if not seen.has(good):
			rest.append(String(good))
	rest.sort()
	for good in rest:
		rows.append({"good": good, "held": 0, "goal": int(goals.get(good, HudStoresVocab.GOAL_UNSET))})
	return rows


## The order a full list opens in: what is held (most first), what has a goal and none held (by name),
## then every other good the rosters know (by name). Fodder is cargo, not a good a store keeps, and a
## bench tool is listed only where one lies in the store.
static func opening_order(improvement: Dictionary, names: Dictionary, bench_tools: Array) -> Array:
	var held_ids: Array = []
	var goal_ids: Array = []
	var seen := {}
	for row in rows_of(improvement):
		var good := String((row as Dictionary)["good"])
		seen[good] = true
		(held_ids if int((row as Dictionary)["held"]) > 0 else goal_ids).append(good)
	var rest: Array = []
	var ids := {}
	for id in MaterialCarry.ids():
		ids[String(id)] = true
	for id in names:
		ids[String(id)] = true
	ids.erase(HudConst.CARGO_ITEM_FODDER)
	for tool in bench_tools:
		ids.erase(String(tool))
	for id in ids:
		if not seen.has(id):
			rest.append(id)
	var by_name := func(a: String, b: String) -> bool:
		return HudStoresVocab.good_title(a, names) < HudStoresVocab.good_title(b, names)
	goal_ids.sort_custom(by_name)
	rest.sort_custom(by_name)
	return held_ids + goal_ids + rest


## A goods store of our tribe, which offers goals, lists every good it can take.
static func lists_every_good(f: Dictionary) -> bool:
	return bool(f["is_store"]) and bool(f["goals"]) and bool(f["goods_store"])


## The rows to draw, in `order` where the list is the full one; a good that first appears is appended
## to `order`, so a row never moves from under the pointer.
static func goods_rows(f: Dictionary, order: Array) -> Array:
	var rows := rows_of(f["improvement"])
	if not lists_every_good(f):
		return rows
	var by_good := {}
	for row in rows:
		by_good[String((row as Dictionary)["good"])] = row
		if not order.has(String((row as Dictionary)["good"])):
			order.append(String((row as Dictionary)["good"]))
	var out: Array = []
	for good in order:
		out.append(by_good.get(good, {"good": good, "held": 0, "goal": HudStoresVocab.GOAL_UNSET}))
	return out


## The bands' own goods under the roof, by good, most first (`Spears 10, Hide 6`): the line's hover.
static func sheltered_tip(improvement: Dictionary, names: Dictionary) -> String:
	var kept: Array = []
	for entry in improvement.get("stored_goods", []):
		if entry is Dictionary and float((entry as Dictionary).get("sheltered", 0.0)) > 0.0:
			kept.append(entry)
	kept.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["sheltered"]) > float(b["sheltered"]))
	var parts: PackedStringArray = []
	for entry in kept:
		parts.append(HudWorkVocab.STORE_GOODS_LINE_FORMAT % [HudStoresVocab.good_title(String(entry["good"]), names),
			maxi(roundi(float(entry["sheltered"])), 1)])
	return HudStoresVocab.STORE_PAGE_SHELTERED_SEPARATOR.join(parts)


## The goal a `−` or `+` press sends. From Any, `−` keeps the good out (None) and `+` lands one step
## above what is held; from a number both step, `−` down to 0.
static func stepped_goal(goal: int, held: int, amount: int) -> int:
	if amount < 0:
		return 0 if goal < 0 else maxi(goal + amount, 0)
	return (held if goal < 0 else goal) + amount


static func _goods_section(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var names: Dictionary = gathered["names"]
	var goals := bool(f["goals"])
	var led := goals and bool(f["led"])
	var pending: Dictionary = gathered["pending"]
	var most := 1
	for row: Dictionary in gathered["goods"]:
		most = maxi(most, maxi(int(row["held"]), int(pending.get(row["good"], row["goal"]))))
	var rows: Array = []
	for row: Dictionary in gathered["goods"]:
		var good := String(row["good"])
		var held := int(row["held"])
		var goal := int(pending.get(good, row["goal"]))
		# A bench tool lying in the store has no goal to set, but can still be fetched.
		var offers := goals and not (f["bench_tools"] as Array).has(good)
		rows.append({"good": good, "name": HudStoresVocab.good_title(good, names), "held": held,
			"count": HudStoresVocab.STORE_SHEET_STOCK_FORMAT % held, "goal": goal, "max": most,
			"face": HudStoresVocab.goal_words(goal) if offers else "",
			"control": "" if not offers else (J.GOAL_STEPPER if led else J.GOAL_TEXT),
			"clear": offers and led and goal >= 0,
			# A good the store takes by default, holds none of and has no limit for.
			"dim": goals and held == 0 and goal == HudStoresVocab.GOAL_UNSET})
	var out := {J.KIND: J.S_GOODS, J.SIDE: 0, "title": J.GOODS, "rows": rows, "hint": "", "hint_led": led,
		"sheltered": String(f["sheltered"]), "sheltered_tip": sheltered_tip(f["improvement"], names)}
	if goals:
		out["hint"] = HudStoresVocab.STORE_SHEET_HINT if led else HudStoresVocab.STORE_SHEET_NO_LEADER
	return out


# ---- nothing stands yet ----------------------------------------------------------------

## The quote of the rung a first build raises: what it costs, and what else it asks.
static func first_row(rows: Array, verb: String) -> Dictionary:
	for row: Dictionary in rows:
		if String(row["verb"]) == verb:
			return row
	return {}


static func refusal_of(f: Dictionary) -> String:
	if not (f["refusal"] as Dictionary).is_empty():
		return HudTileVocab.refusal_hover(f["refusal"])
	return J.NOBODY_OLD_ENOUGH if bool(f["too_few"]) else ""


static func _first_build(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var quote := first_row(gathered["rows"], String(f["verb"]))
	var refusal := refusal_of(f)
	var asides := PackedStringArray()
	var warn := ""
	for aside: Dictionary in quote.get("asides", []):
		asides.append(String(aside["text"]))
		if bool(aside["warn"]) and warn == "":
			warn = String(aside["text"])
	# A refusal is an ordinary note; only a shortage the build already has is a warning.
	var why := refusal
	if not (f["refusal"] as Dictionary).is_empty():
		why = RungLadder.refusal_why(f["refusal"])
	if why != "":
		warn = ""
	# A refused rung's face is its lock, so the price stands and the refusal is said under it.
	var cost := String(f["price"]) if refusal != "" else String(quote.get("cost", f["price"]))
	var price := String(JobModel.plain(cost.get_slice("\n", 0)))
	var upkeep := price.get_slice(J.THEN_JOIN, 1) if price.contains(J.THEN_JOIN) else ""
	var needs := {"figure": price.get_slice(J.THEN_JOIN, 0), "side": "" if upkeep == "" else J.THEN % upkeep,
		"tooltip": HudFormat.join_tooltip_lines([String(quote.get("tooltip", "")), "\n".join(asides), refusal])}
	if warn != "":
		needs["note"] = warn
		needs["note_tone"] = LookStyle.Tone.DANGER
	elif why != "":
		needs["note"] = why
	elif not asides.is_empty():
		needs["note"] = asides[0]
	var build := {"word": J.BUILD, "action": JobModel.action(J.OP_FIRST_BUILD)}
	if refusal != "":
		build["enabled"] = false
		build["reason"] = why
	var sections: Array = [_painting_section(gathered, 0)]
	if not (gathered["rows"] as Array).is_empty():
		sections.append(_ladder_section(gathered, 0))
	var who := who_section(f, 1)
	if not who.is_empty():
		sections.append(who)
	var quiet: Array = [{"text": String(gathered["ground"]), "action": JobModel.action(J.OP_BACK)}]
	var verbs: Array = [build]
	if bool(f.get("sent", false)):
		quiet.append({"text": LandPanelModel.lower_first(HudStorageVocab.state_line(HudStorageVocab.StoreState.BUILDING,
			HudStorageVocab.NO_BUILD_FRACTION, [], false))})
		verbs = []
	var columns: Array = [JobModel.column("needs", J.NEEDS, needs), who_column(f, J.KEPT_BY, "keeper")]
	sections = JobModel.written_columns(columns, [] if _has_choice(f) else ["keeper"]) + sections
	return {
		"title": J.NEW_PLACE % String(f["name"]).to_lower(),
		"quiet": quiet,
		"verbs": verbs,
		"columns": columns,
		"sections": sections,
	}


## The ladder of a tile branch, each rung under its catalog name.
static func ladder_rows(track: Array, builders: Dictionary) -> Array:
	var out := JobModel.ladder_rows(track, {}, "", builders)
	for index in out.size():
		out[index]["name"] = String(track[index].get(RungLadder.ROW_NAME_KEY, ""))
	return out
