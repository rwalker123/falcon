class_name JobModelKind
extends RefCounted

## **What a whole kind of work's job says** (`kind:<band>:<kind>`), data in and a Dictionary out, in
## `JobModel`'s shape. `gathered`: `facts` (`kind_facts`), `places` (a row a place, with its `name`,
## `rung` and `open` press), `goal` (`{offers, value, held}`), `row` (the Stores row), `painting`,
## `has_leader`.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const LandVocab = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")


## The step the sums of a falling store are said to, so that they add up as read.
const FALL_STEP := 0.1

static func kind(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var columns: Array = [_hands_column(gathered), _keep_column(gathered), _priority_column(f),
		_places_column(gathered)]
	return JobModel.plain({
		"title": HudOrdersVocab.order_name(String(f["kind"])),
		"quiet": _quiet(f),
		"verbs": _verbs(f),
		"columns": columns,
		"sections": JobModel.written_columns(columns, ["hands"]) + _sections(gathered),
	})


static func is_led(f: Dictionary) -> bool:
	return HudOrdersVocab.is_chief_owned(f["order"])


static func _quiet(f: Dictionary) -> Array:
	var band: Dictionary = f["band"]
	return [{"text": HudFormat.band_name(band)},
		{"text": J.LEADER_SENDS % JobModel.leader_says(band, "sends") if is_led(f) else J.YOU_SEND,
		"sends": true}]


static func _verbs(f: Dictionary) -> Array:
	var band: Dictionary = f["band"]
	var kind_id := String(f["kind"])
	if not is_led(f):
		return [{"word": J.LET_LEADER % HudOrdersVocab.who_lower(band), "tooltip": offer_words(band, kind_id),
			"action": JobModel.action(J.OP_CLAIM)}]
	# Only a material's order is released whole; food and fodder are released a place at a time.
	if HudOrdersVocab.is_turns_kind(kind_id):
		return []
	var stands := int(f["release_rows"])
	return [{"word": J.CREW_ALL_YOURSELF, "tooltip": HudOrdersVocab.CREW_ALL_TIP_FORMAT % [
		HudOrdersVocab.possessive_lower(band), stands, kind_id,
		HudOrdersVocab.STAND_SINGULAR if stands == 1 else HudOrdersVocab.STAND_PLURAL],
		"action": JobModel.action(J.OP_RELEASE)}]


static func offer_words(band: Dictionary, kind_id: String) -> String:
	match kind_id:
		HudOrdersVocab.KIND_FOOD:
			return HudOrdersVocab.OFFER_FOOD_FORMAT % HudOrdersVocab.who(band)
		HudOrdersVocab.KIND_FODDER:
			return HudOrdersVocab.OFFER_FODDER_FORMAT % HudOrdersVocab.who(band)
	return HudOrdersVocab.OFFER_MATERIAL_FORMAT % [HudOrdersVocab.who(band), kind_id]


# ---- the state ----------------------------------------------------------------

## The Work tab's own state of a led order, judged against the Stores goal as the tab does.
## `{text, tip, warn, full}`, `{}` for an order the player runs; `full` marks the refill's eta.
static func state(f: Dictionary) -> Dictionary:
	if not is_led(f):
		return {}
	var goaled := HudOrdersVocab.with_goal(f["band"], f["order"])
	var said := HudOrdersVocab.state_of(goaled, f["item_names"])
	var text := String(said.get("text", ""))
	var tone: StringName = said.get("tone", HudOrdersVocab.TONE_PLAIN)
	var eta := HudOrdersVocab.eta_turns(goaled)
	if _out_of_reach(f):
		text = HudOrdersVocab.OUT_OF_REACH
	# What the ground gives is a long sentence: the panel keeps its first words, the big view says it whole.
	var whole := ""
	# A falling store's sums are said once, by its own sentence, so the state says no figure of its own.
	var falls := HudOrdersVocab.is_turns_kind(String(goaled.get("kind", ""))) and _store_falls(goaled)
	var land := String(goaled.get(HudOrdersVocab.LIMIT_KEY, "")) == HudOrdersVocab.LIMIT_LAND \
		or (falls and float(goaled.get("sustainable", 0.0)) < float(goaled.get("draw", 0.0)))
	if land and text.contains(J.DASH):
		whole = "" if falls else text
		text = text.get_slice(J.DASH, 0)
	var full := tone == HudOrdersVocab.TONE_OK and eta > 0
	if full:
		text = J.FULL_IN % HudOrdersVocab.turns(eta)
	return {"text": text, "whole": whole, "tip": String(said.get("tip", "")), "full": full,
		"warn": tone == HudOrdersVocab.TONE_BAD}


static func _out_of_reach(f: Dictionary) -> bool:
	var order: Dictionary = f["order"]
	return is_led(f) and String(order.get(HudOrdersVocab.LIMIT_KEY, HudOrdersVocab.LIMIT_NONE)) == HudOrdersVocab.LIMIT_HANDS \
		and HudOrdersVocab.hands_out_of_reach(
			HudOrdersVocab.hold_short(order) + HudOrdersVocab.refill_short(order),
			int((f["band"] as Dictionary).get("working_age", 0)))


# ---- panel columns ------------------------------------------------------------

## The hands on the listed places, the leader's and the player's own: the one count every surface says.
static func hands(gathered: Dictionary) -> int:
	var sum := 0
	for place: Dictionary in gathered["places"]:
		sum += _place_hands(place)
	return sum


## The hands on the places the leader runs.
static func led_hands(gathered: Dictionary) -> int:
	if not is_led(gathered["facts"]):
		return 0
	var sum := 0
	for place: Dictionary in gathered["places"]:
		if not bool(place["yours"]):
			sum += _place_hands(place)
	return sum


static func take_words(f: Dictionary) -> String:
	var take := float((f["order"] as Dictionary).get("take", 0.0))
	return "" if take <= 0.0 else J.TAKE % [SourceForecast.format_magnitude(take), String(f["kind"])]


static func _hands_column(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var parts := {"count": hands(gathered), "figure": str(hands(gathered)), "side": take_words(f)}
	var said := state(f)
	if not said.is_empty():
		parts["note"] = said["text"]
		parts["note_tone"] = LookStyle.Tone.DANGER if said["warn"] else LookStyle.Tone.INK
		parts["wrap_note"] = true
		parts["tooltip"] = said["tip"]
	var out := JobModel.column("hands", J.HANDS, parts)
	out[LandVocab.FORM] = LandVocab.FORM_KIND_HANDS
	return out


static func goal_figure(f: Dictionary, value: int) -> String:
	if value <= 0:
		return J.NOT_SET
	if HudOrdersVocab.is_turns_kind(String(f["kind"])):
		return HudOrdersVocab.turns(value)
	return HudArmyVocab.grouped(value)


## `eating` names what a turns figure counts: the big view and the hover say it, the panel's line does not.
static func has_words(f: Dictionary, eating: bool = true) -> String:
	var order: Dictionary = f["order"]
	if HudOrdersVocab.is_turns_kind(String(f["kind"])):
		return (J.HAS_EATING if eating else J.HAS) % HudOrdersVocab.have_text(order)
	return J.HAS % HudArmyVocab.grouped(int(floorf(float(order.get("on_hand", 0.0)))))


## The bar in the Stores row's units (its goal is turns for food and fodder), else in the order's own.
static func goal_bar(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var row: Dictionary = gathered["row"]
	var value: int = gathered["goal"]["value"]
	var have := float((f["order"] as Dictionary).get("on_hand", 0.0))
	var mark := float(value)
	var scale := 0.0
	if not row.is_empty():
		have = float(row.get("stock", 0.0))
		mark = HudStoresVocab.units_of(row, value)
		scale = HudStoresVocab.bar_scale(row, gathered["has_leader"])
	# Turns of a good nothing uses have no units, so the bar is drawn in turns.
	if mark <= 0.0 and value > 0:
		have = float((f["order"] as Dictionary).get("on_hand", 0.0))
		mark = float(value)
		scale = 0.0
	var top := maxf(maxf(scale, mark * J.BAR_HEADROOM), maxf(have, 1.0))
	var out := LandPanelModel.bar(have, top, mark if mark > 0.0 else LookStyle.BAR_NO_MARK)
	out["goal"] = true
	return out


## `− +` where the Stores tab offers the goal, `{}` where it does not.
static func goal_stepper(gathered: Dictionary) -> Dictionary:
	var goal: Dictionary = gathered["goal"]
	if not bool(goal["offers"]):
		return {}
	var value := int(goal["value"])
	var floor_value := HudStoresVocab.goal_floor(gathered["row"])
	var f: Dictionary = gathered["facts"]
	return {"value": value, "can_lower": value > floor_value, "can_raise": true, "least": floor_value,
		"key": "goal:%s:%d:" % [f["kind"], int((f["band"] as Dictionary).get("entity", -1))],
		"format": func(shown: float) -> String: return goal_figure(f, int(shown)),
		"action": JobModel.action(J.OP_GOAL, {"value": value})}


static func _keep_column(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var parts := {"figure": goal_figure(f, gathered["goal"]["value"]), "side": has_words(f, false),
		"bar": goal_bar(gathered)}
	if HudOrdersVocab.is_turns_kind(String(f["kind"])):
		parts["tooltip"] = has_words(f)
	var stepper := goal_stepper(gathered)
	if not stepper.is_empty():
		parts["nudge"] = stepper
	return JobModel.column("keep", J.KEEP, parts)


static func _priority_column(f: Dictionary) -> Dictionary:
	return JobModel.priority_column({"priority": String((f["order"] as Dictionary).get("priority",
		HudOrdersVocab.PRIORITY_NORMAL))}, false)


static func _places_column(gathered: Dictionary) -> Dictionary:
	var places: Array = gathered["places"]
	var worked := worked_of(places)
	return JobModel.column("places", J.PLACES, {"figure": str(places.size()),
		"side": "" if worked == places.size() else J.PLACES_WORKED % worked,
		"links": [{"text": J.SEE_ALL, "action": JobModel.action(J.OP_BIG, {"section": J.S_PLACES})}]})


# ---- the big view -------------------------------------------------------------

static func worked_of(places: Array) -> int:
	return places.filter(func(place: Dictionary) -> bool: return _place_hands(place) > 0).size()


static func _place_hands(place: Dictionary) -> int:
	return int((place["row"] as Dictionary).get("workers", 0))


## A place with no hands and nothing coming in; a hunt by need has no hands and still brings food.
static func _is_idle(place: Dictionary, kind_id: String) -> bool:
	return _place_hands(place) <= 0 and HudOrdersVocab.product_of(place["row"], kind_id) <= 0.0


## Idle places last; then most hands first, then nearest; the wire's order between equals.
static func sorted_places(places: Array, kind_id: String) -> Array:
	var keyed: Array = []
	for index in places.size():
		var away := int(places[index].get("away", -1))
		keyed.append([1 if _is_idle(places[index], kind_id) else 0, -_place_hands(places[index]),
			away if away >= 0 else J.FAR_AWAY, index])
	keyed.sort()
	return keyed.map(func(key: Array) -> Dictionary: return places[key[3]])


## Beside the name: how far, and `yours` where the leader runs the rest.
static func _place_aside(place: Dictionary, led: bool) -> String:
	var parts := PackedStringArray()
	var away := int(place.get("away", -1))
	if away >= 0:
		var way := String(place.get("way", ""))
		parts.append(J.HERE if away == 0 else ("%s %s" % [JobModel.distance_words(away), way]).strip_edges())
	if led and bool(place["yours"]):
		parts.append(J.YOURS)
	return ", ".join(parts)


static func place_rows(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var kind_id := String(f["kind"])
	var out: Array = []
	for place: Dictionary in sorted_places(gathered["places"], kind_id):
		var row: Dictionary = place["row"]
		# Stone does not grow back, so nothing is left standing.
		var left := "" if kind_id == J.STONE else J.LEAVE_PERCENT % SourceForecast.floor_percent(
			float(row.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR)))
		out.append({"name": place["name"], "action": place["open"], "rung": place["rung"],
			"hands": str(int(row.get("workers", 0))), "left": left,
			"take": _source_take(HudOrdersVocab.product_of(row, kind_id)),
			"aside": _place_aside(place, is_led(f))})
	return out


## A good at 0 is left out.
static func _source_take(amount: float) -> String:
	return "" if amount <= 0.0 else HudOrdersVocab.SRC_TAKE_FORMAT % amount


static func _places_section(gathered: Dictionary) -> Dictionary:
	var f: Dictionary = gathered["facts"]
	var sources: Array = (gathered["places"] as Array).map(func(place: Dictionary) -> Dictionary:
		return {"row": place["row"], "yours": place["yours"]})
	var rows := place_rows(gathered)
	var idle := (gathered["places"] as Array).filter(
		func(place: Dictionary) -> bool: return _is_idle(place, String(f["kind"]))).size()
	var shown := maxi(J.PLACES_SHOWN, rows.size() - idle)
	var fold := {}
	if rows.size() > shown:
		var all: bool = gathered.get("all_places", false)
		fold = {"word": J.PLACES_FEWER if all else J.PLACES_MORE % (rows.size() - shown),
			"action": JobModel.action(J.OP_ALL_PLACES, {"value": not all})}
		if not all:
			rows = rows.slice(0, shown)
	return {J.KIND: J.S_PLACES, J.SIDE: 0, "title": J.PLACES_TITLE % [J.PLACES, (gathered["places"] as Array).size()],
		# The take stands beside the hands; its split by place is on the heading's hover.
		"sum": "",
		"sum_tip": BandOrdersSheets.take_split_tip(f["band"], sources, String(f["kind"])),
		"heads": [J.HEAD_HANDS, J.HEAD_LEFT, J.A_TURN], "rows": rows, "fold": fold,
		"none": J.NO_PLACES % String(f["kind"])}


## The sentences less the order's state, which Hands says above them.
static func _unsaid(gathered: Dictionary) -> Array:
	var state_text := String(state(gathered["facts"]).get("text", ""))
	var sent := _sends_words(gathered)
	# The state opens its sentence with a capital.
	return sentences(gathered).filter(func(line: Dictionary) -> bool:
		return String(line["text"]).to_lower() != state_text.to_lower() and String(line["text"]) != sent)


## `Willem sends 26 hands to cut this turn`, `""` unless they are all the hands: page one says the crew
## and the heading who sends them.
static func _sends_words(gathered: Dictionary) -> String:
	var f: Dictionary = gathered["facts"]
	var kind_id := String(f["kind"])
	var crew := led_hands(gathered)
	if not is_led(f) or crew != hands(gathered):
		return ""
	var verb := HudOrdersVocab.who_verb(f["band"], "sends")
	if HudOrdersVocab.is_turns_kind(kind_id):
		return String(JobModel.line(HudOrdersVocab.SENDS_TO_FORMAT % [verb, crew, kind_id])["text"])
	return String(JobModel.line(HudOrdersVocab.SENDS_FORMAT % [verb, crew,
		String(HudOrdersVocab.CREW_NOUNS.get(kind_id, "workers"))])["text"])


## The sheet's sentences, each once.
static func sentences(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var band: Dictionary = f["band"]
	var order: Dictionary = f["order"]
	var kind_id := String(f["kind"])
	var led := is_led(f)
	var turns_kind := HudOrdersVocab.is_turns_kind(kind_id)
	var draw := float(order.get("draw", 0.0))
	var take := float(order.get("take", 0.0))
	var goal := int(order.get("target", 0))
	var crew := led_hands(gathered)
	# The store is full only where it holds its target: an order may want no refill yet hold far less.
	var full_store := goal > 0 and float(order.get("on_hand", 0.0)) >= float(goal)
	var at_target := int(order.get("refill_wanted", 0)) == 0 and crew == 0 and full_store
	var said := state(f)
	var lines: Array = []
	# A food or fodder store that falls is one sentence with its sums, said in place of the others.
	var falls := turns_kind and _store_falls(order)
	if led:
		if turns_kind:
			lines.append(JobModel.line(HudOrdersVocab.SENDS_TO_FORMAT % [
				HudOrdersVocab.who_verb(band, "sends"), crew, kind_id]))
		elif at_target:
			lines.append(JobModel.line(HudOrdersVocab.AT_TARGET_NOBODY_FORMAT
				% String(HudOrdersVocab.NOBODY_VERBS.get(kind_id, "works"))))
		elif crew > 0:
			lines.append(JobModel.line(HudOrdersVocab.SENDS_FORMAT % [HudOrdersVocab.who_verb(band, "sends"),
				crew, String(HudOrdersVocab.CREW_NOUNS.get(kind_id, "workers"))]))
	if not said.is_empty() and not bool(said["full"]) and not falls:
		lines.append(JobModel.line(String(said["text"]), bool(said["warn"]), String(said["tip"])))
	if not turns_kind:
		var chiefs_rows := int(f["release_rows"])
		if chiefs_rows == 0 and not at_target:
			var refill := int(order.get("refill_heads", 0))
			lines.append(JobModel.line(HudOrdersVocab.HOLD_REFILL_FORMAT % [int(order.get("hold_heads", 0)),
				(HudOrdersVocab.REFILL_ONE if refill == 1 else HudOrdersVocab.REFILL_MANY) % refill, goal]))
		if at_target and kind_id == J.STONE:
			lines.append(JobModel.line(HudOrdersVocab.AT_TARGET_DIGGERS_FORMAT % goal))
		var kitted := 0
		var bare := 0
		for row: Dictionary in BandOrdersSheets.material_rows(band, kind_id):
			kitted += int(row.get("kitted_staffed", 0))
			bare += int(row.get("bare_staffed", 0))
		if kitted + bare > 0:
			lines.append(JobModel.line(HudOrdersVocab.SPLIT_FORMAT % [kitted,
				String(HudOrdersVocab.SPLIT_KIT_WORDS.get(kind_id, "kits")), bare]))
		if kind_id == J.WOOD:
			if led:
				var leader := HudOrdersVocab.who(band)
				lines.append(JobModel.line(HudOrdersVocab.LEAVES_STANDS_COUNCIL
					if HudOrdersVocab.is_council(band) or leader == ""
					else HudOrdersVocab.LEAVES_STANDS_FORMAT % leader))
			var sustainable := float(order.get("sustainable", 0.0))
			if sustainable < draw:
				lines.append(JobModel.line(HudOrdersVocab.STANDS_SHORT_FORMAT % [sustainable,
					HudFormat.band_name(band), draw], true))
	elif led and kind_id == HudOrdersVocab.KIND_FODDER:
		lines.append(JobModel.line(HudOrdersVocab.CUT_BEST_FORMAT % HudOrdersVocab.who_verb(band, "cuts")))
	elif led:
		var above := int(order.get("refill_wanted", 0)) == 0 and float(order.get("on_hand", 0.0)) >= float(goal)
		lines.append(JobModel.line(HudOrdersVocab.EASE_LEARNING_FORMAT % goal if above
			else HudOrdersVocab.EASE_BEST_FORMAT))
	var eta := HudOrdersVocab.eta_turns(order)
	var short_of := take - draw
	var says_falls := false
	if falls:
		says_falls = true
		var drawn := snappedf(draw, FALL_STEP)
		var taken := snappedf(take, FALL_STEP)
		lines.append(JobModel.line(J.STORE_FALLS % [HudOrdersVocab.order_name(kind_id),
			WorkListModel.figure_text(drawn - taken), WorkListModel.figure_text(taken),
			WorkListModel.figure_text(drawn)], bool(said.get("warn", false)), String(said.get("tip", ""))))
		if float(order.get("sustainable", 0.0)) < draw:
			lines.append(JobModel.line(J.LAND_GIVES_TOO_LITTLE))
	if falls:
		pass
	elif not turns_kind and int(order.get("refill_wanted", 0)) == 0 and full_store:
		lines.append(JobModel.line(HudOrdersVocab.NEXT_TURN_NOTHING_FORMAT % ("dug" if kind_id == J.STONE else "cut")))
	elif eta > 0:
		# A refill's eta is said once, as the state's own words.
		if said.is_empty() or not bool(said["full"]):
			lines.append(JobModel.line(HudOrdersVocab.NEXT_TURN_BACK_FORMAT % [goal_figure(f, int(order.get("target", 0))),
				HudOrdersVocab.turns(eta)]))
	elif short_of < 0.0:
		says_falls = true
		lines.append(JobModel.line(HudOrdersVocab.NEXT_TURN_FALLS_FORMAT % [HudOrdersVocab.order_name(kind_id),
			-short_of, HudOrdersVocab.FALLS_AFTER_WORDS.get(kind_id, HudOrdersVocab.FALLS_AFTER_MATERIAL_WORDS)]))
	if said.get("full", false):
		# A sentence of its own here, so it opens with a capital.
		var full_line := String(said["text"])
		lines.append(JobModel.line(full_line.left(1).to_upper() + full_line.substr(1), false, String(said["tip"])))
	if kind_id == HudOrdersVocab.KIND_FOOD:
		var hide := 0.0
		var bone := 0.0
		for place: Dictionary in gathered["places"]:
			hide += HudOrdersVocab.product_of(place["row"], J.HIDE)
			bone += HudOrdersVocab.product_of(place["row"], J.BONE)
		var goods: Array = JobModel.bringing([JobModel.good(J.HIDE, hide), JobModel.good(J.BONE, bone)])
		if not goods.is_empty():
			lines.append(JobModel.line(J.ALSO_BRINGS % J.AND.join(PackedStringArray(goods.map(
				func(one: Dictionary) -> String: return J.GOOD_PLUS % [one["id"], float(one["amount"])])))))
	# A `falls` line has already said what is left after eating.
	if turns_kind and not says_falls and not is_zero_approx(short_of):
		lines.append(JobModel.line(HudOrdersVocab.AFTER_EATING_FORMAT % ("%+.2f" % short_of)))
	if not turns_kind and bool(order.get("has_site", false)):
		lines.append(JobModel.line("", false, "", {"word": J.SHOW_ON_MAP, "action": JobModel.action(J.OP_SHOW)}))
	return lines


## Does the store lose by more than the figures' own rounding?
static func _store_falls(order: Dictionary) -> bool:
	return snappedf(float(order.get("take", 0.0)), FALL_STEP) < snappedf(float(order.get("draw", 0.0)), FALL_STEP)


static func _eats_section(f: Dictionary) -> Dictionary:
	var band: Dictionary = f["band"]
	var kind_id := String(f["kind"])
	var draw := float((f["order"] as Dictionary).get("draw", 0.0))
	var words := ""
	var pens: Array = []
	if kind_id == HudOrdersVocab.KIND_FOOD:
		words = HudOrdersVocab.FOOD_EATS_FORMAT % [HudFormat.band_name(band), draw]
	elif (f["pens"] as Array).is_empty():
		words = HudOrdersVocab.FODDER_EATS_NONE if snappedf(draw, 0.1) <= 0.0 \
			else HudOrdersVocab.FODDER_EATS_FORMAT % draw
	else:
		for pen: Dictionary in f["pens"]:
			var hay := float(pen.get("fodder_draw", 0.0)) + float(pen.get("pen_fodder_shortfall", 0.0))
			var pasture := clampf(float(pen.get("pen_pasture_fraction", 0.0)), 0.0, 1.0)
			pens.append({"name": HudOrdersVocab.PEN_NAME_FORMAT % [SourceForecast.herd_display_name(pen),
				int(pen.get("x", -1)), int(pen.get("y", -1))], "hay": HudOrdersVocab.PEN_FODDER_FORMAT % hay,
				"pasture": pasture,
				"tooltip": HudOrdersVocab.PEN_SPLIT_TIP_FORMAT % int(roundf(pasture * 100.0))})
	return {J.KIND: J.S_EATS, J.SIDE: 1, "title": HudOrdersVocab.WHAT_EATS_IT, "words": words, "pens": pens,
		"key": "" if pens.is_empty() else J.PEN_KEY}


static func _sections(gathered: Dictionary) -> Array:
	var f: Dictionary = gathered["facts"]
	var notes := _unsaid(gathered)
	var turns_kind := HudOrdersVocab.is_turns_kind(String(f["kind"]))
	var whole := String(state(f).get("whole", ""))
	if whole != "" and not notes.any(func(line: Dictionary) -> bool: return String(line["text"]) == whole):
		notes.push_front(JobModel.line(whole))
	if _out_of_reach(f):
		notes.push_front(JobModel.line(HudOrdersVocab.OUT_OF_REACH_HELP))
	var out: Array = [_places_section(gathered), {J.KIND: J.S_NOTES, J.SIDE: 0, "lines": notes}]
	var stepper := goal_stepper(gathered)
	out.append({J.KIND: J.S_KEEP, J.SIDE: 1, "title": J.KEEP, "has": has_words(f), "bar": goal_bar(gathered),
		"figure": goal_figure(f, gathered["goal"]["value"]), "stepper": stepper})
	out.append({J.KIND: J.S_ORDER_PRIORITY, J.SIDE: 1, "title": J.PRIORITY,
		"choices": _priority_column(f).get("choices", [])})
	if turns_kind:
		var eats := _eats_section(f)
		# A falling store's sentence says what is eaten, so the section stays only for its list of eaters.
		if not _store_falls(f["order"]) or not (eats["pens"] as Array).is_empty():
			out.append(eats)
	return out
