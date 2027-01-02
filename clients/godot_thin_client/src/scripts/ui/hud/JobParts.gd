class_name JobParts
extends RefCounted

## **A job's small panel as pictures**: turns a job model and what it was read from into the parts the
## panel draws (`parts`), the few words its heading keeps (`panel_quiet`) and the verbs left beside them
## (`panel_verbs`). `Start` and `Build` become the one go button; who runs the job becomes `Run by`, on the
## panel and in the big view. No nodes; every command is one the model already carried.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")

const TYPE_DEPOSIT := "deposit"
const TYPE_PATCH := "patch"
const TYPE_HERD := "herd"
const TYPE_STORE := "store"
const TYPE_ROAD := "road"
const TYPE_KIND := "kind"

const PART := "part"
## A part carrying this is never dropped for room.
const HELD := "held"
const MOST := "most"
const CREW := "crew"
const YIELD := "yield"
const SPIN := "spin"
const NEXT := "next"
const WORDS := "words"
const GO := "go"
const FROM := "from"
const TAKE := "take"
const GROWS := "crop"
## The spins `From` may stack under where a row is too narrow for both side by side.
const OVER_FROM: Array[String] = [TAKE, GROWS, "keep"]
## A thing's ladder spinner in the small row, and a wild source's `Build`.
const RUNG := "rung"
const BUILD_PART := "build"
const RUNG_PASTORAL := "pastoral"
## Which parts leave first where the row cannot hold them all.
## `From`, the take and the button never do.
const DROP_ORDER: Array[String] = [NEXT, RUNG, J.RUN_BY_ID, WORDS, YIELD]


## `draft` is true where a new job has been set to be started by the band's leader; `hands` where the job was
## opened to send hands.
static func apply(model: Dictionary, gathered: Dictionary, type: String, land: Dictionary,
		draft: bool, hands: bool = false) -> void:
	var facts: Dictionary = gathered.get("facts", {})
	var band: Dictionary = facts.get("band", {})
	var verbs: Array = (model.get("verbs", []) as Array).duplicate(true)
	var run_by := _run_by(verbs, facts, band, type, draft)
	var rest: Array = []
	var go := {}
	for verb: Dictionary in verbs:
		var op := _op(verb)
		if op == J.OP_CLAIM or op == J.OP_RELEASE:
			continue
		if op == J.OP_START and draft and not run_by.is_empty() and bool(run_by.get("draft", false)):
			# The claim takes no hands and names no crop, so nothing that blocks a start of your own blocks it.
			verb.merge({"action": run_by["claim"], "enabled": true, "reason": "",
				"tooltip": String(run_by["tooltip"])}, true)
		rest.append(verb)
		if _is_go(op, type):
			go = {PART: GO, "id": GO, "word": verb["word"], "action": verb["action"],
				"enabled": bool(verb.get("enabled", true)), "reason": String(verb.get("reason", "")),
				"tooltip": String(verb.get("tooltip", ""))}
	_name_who(model, gathered, type, go)
	model["verbs"] = rest
	model["panel_verbs"] = rest.filter(func(verb: Dictionary) -> bool:
		return not _is_go(_op(verb), type))
	var parts: Array = []
	match type:
		TYPE_ROAD:
			go = _road(parts, model, gathered, go)
		TYPE_STORE:
			_store(parts, model, gathered)
		TYPE_KIND:
			_kind(parts, model, gathered)
		_:
			_source(parts, model, gathered, type, land)
	if not run_by.is_empty():
		parts.append(run_by)
		_add_to_big(model, run_by)
	# The next improvement stands before who runs it, and gives way first.
	var next := _next_of(model, gathered, type)
	if type != TYPE_ROAD and not next.is_empty():
		var at := parts.size()
		for index in parts.size():
			if String(parts[index]["id"]) == J.RUN_BY_ID:
				at = index
		parts.insert(at, next)
	if not go.is_empty():
		if type != TYPE_KIND:
			_from(parts, model, gathered)
		parts.append(go)
	# The crew's hover says why nobody would go.
	var why := String((gathered.get("reason", {}) as Dictionary).get("text", ""))
	if why != "":
		for index in parts.size():
			if String(parts[index]["id"]) == CREW:
				parts[index] = (parts[index] as Dictionary).merged({"tooltip": HudFormat.join_tooltip_lines(
					[why, String(parts[index].get("tooltip", ""))])}, true)
	if hands and (run_by.is_empty() or not bool(run_by.get("led", false))):
		_add_most(parts, model)
	model["parts"] = parts
	var heading := _quiet(model.get("quiet", []))
	if type == TYPE_HERD:
		_add_head(heading, facts["herd"])
		_move_drifting(parts, heading)
	_say_building_once(model.get("quiet", []), parts, heading)
	# A climate that kills is said first, so a narrow line never drops it.
	var deadly := heading.filter(func(entry: Dictionary) -> bool:
		return entry.get("tone", LookStyle.Tone.QUIET) == LookStyle.Tone.DANGER and entry.has("short"))
	for entry: Dictionary in deadly:
		heading.erase(entry)
		heading.insert(0, entry)
	model["panel_quiet"] = heading


## The big view's `At most` beside the people, on the small panel. Nothing where the job has no stepper.
static func _add_most(parts: Array, model: Dictionary) -> void:
	var most := {}
	for section: Dictionary in model.get("sections", []):
		if String(section[J.KIND]) == J.S_CREW:
			most = section.get("stepper", {})
	var at := 0
	for index in parts.size():
		if String(parts[index]["id"]) == CREW:
			at = index + 1
	if most.is_empty():
		return
	var action: Dictionary = most["action"]
	var value := int(most["value"])
	parts.insert(at, {PART: SPIN, "id": MOST, HELD: true, "label": J.FRONT_AT_MOST,
		"value": str(value) if value > 0 else J.ANY_MAX,
		"prev": action.merged({"direction": -1}, true) if bool(most["can_lower"]) else {},
		"next": action.merged({"direction": 1}, true) if bool(most["can_raise"]) else {},
		"glyphs": [LookStyle.LOWER_GLYPH, LookStyle.RAISE_GLYPH], "widest": [J.ANY_MAX, J.FIGURE_WIDEST],
		"count": {"action": action, "key": "panel_max", "value": value, "least": action.get("floor", -INF),
			"most": action.get("upper", INF),
			"format": func(shown: float) -> String: return str(int(shown)) if shown > 0.0 else J.ANY_MAX},
		"tooltip": ""})


## `From` stands directly before the button, and the heading no longer says who goes or how far.
static func _from(parts: Array, model: Dictionary, gathered: Dictionary) -> void:
	var from := JobModel.from_of(gathered)
	from.merge({PART: SPIN, "id": FROM, "label": J.FROM, "tooltip": ""})
	parts.append(from)
	var quiet: Array = []
	for entry: Dictionary in model.get("quiet", []):
		if not entry.has("from"):
			quiet.append(entry)
		elif entry.has("from_why"):
			quiet.append({"text": entry["from_why"], "action": entry.get("action", {})})
	model["quiet"] = quiet


## What a band does with the herd here: a managed herd is kept, a wild one hunted.
static func herd_verb(gathered: Dictionary) -> String:
	var managed := String((gathered.get("facts", {}) as Dictionary).get("crew_label", "")) \
		== HudComposeVocab.HERD_CREW_LABEL
	return J.DOES_KEEP_THEM if managed else J.DOES_HUNT


## The band pick is headed by what the bands would do here.
static func _name_who(model: Dictionary, gathered: Dictionary, type: String, go: Dictionary) -> void:
	var does := ""
	match type:
		TYPE_HERD:
			does = herd_verb(gathered)
		TYPE_PATCH:
			does = J.DOES_GATHER
		TYPE_DEPOSIT:
			does = J.DOES_CUT if String((gathered.get("facts", {}) as Dictionary).get("material", "")) == J.WOOD \
				else J.DOES_DIG
		TYPE_STORE, TYPE_ROAD:
			does = J.DOES_BUILD if String(go.get("word", "")) == J.BUILD else J.DOES_KEEP
		_:
			return
	var sections: Array = model.get("sections", [])
	for index in sections.size():
		if String(sections[index].get(J.KIND, "")) == J.S_WHO:
			sections[index] = (sections[index] as Dictionary).merged({"title": J.WHICH_BAND % does}, true)


## The verb the panel's one cream button presses. A store nobody keeps is taken on the same way.
static func _is_go(op: String, type: String) -> bool:
	return op == J.OP_START or op == J.OP_FIRST_BUILD or (type == TYPE_STORE and op == J.OP_KEEP_UP)


static func _op(verb: Dictionary) -> String:
	return String((verb.get("action", {}) as Dictionary).get(J.OP, ""))


static func _column(model: Dictionary, id: String) -> Dictionary:
	for column: Dictionary in model.get("columns", []):
		if String(column.get("id", "")) == id:
			return column
	return {}


## The heading keeps what has no other home: not the way back to the ground, who sends them or what is
## taken, which the big view's heading still says.
static func _quiet(quiet: Array) -> Array:
	return quiet.filter(func(entry: Dictionary) -> bool:
		var action: Dictionary = entry.get("action", {})
		var op := String(action.get(J.OP, ""))
		if op == J.OP_BACK or op == J.OP_ORDER or String(entry.get("text", "")) == J.YOU_SEND:
			return false
		if op == J.OP_BIG and String(action.get("section", "")) == J.SECTION_CARRY:
			return false
		return not bool(entry.get("sends", false)) and not entry.has("row")).map(_without_why)


## How many are there, after who works them.
static func _add_head(quiet: Array, herd: Dictionary) -> void:
	var head := LandPanelController.herd_head_count(herd)
	if head <= 0:
		return
	quiet.insert(mini(1, quiet.size()), {"text": V.HERD_HERE % HudArmyVocab.grouped(head),
		"tooltip": LandPanelController.herd_head_words(herd)})


## Where the `Building` part stands, neither the heading nor the keeper's words say it again.
static func _say_building_once(quiet: Array, parts: Array, heading: Array) -> void:
	if not parts.any(func(part: Dictionary) -> bool:
			return String(part[PART]) == NEXT and bool(part.get("building", false))):
		return
	for entry: Dictionary in quiet:
		if not entry.has("building"):
			continue
		for index in range(heading.size() - 1, -1, -1):
			if String(heading[index]["text"]) == String(entry["text"]):
				heading.remove_at(index)
		for part: Dictionary in parts:
			if String(part.get("under", "")) == String(entry["text"]):
				part["under"] = ""


## `drifting` is about the herd, not the people on it: it is said in the herd's own line.
static func _move_drifting(parts: Array, heading: Array) -> void:
	for part: Dictionary in parts:
		if String(part[PART]) == CREW and String(part["warn"]) == HudSelectionVocab.RUNG_UNDER_KEPT_ANIMAL_WORD:
			heading.append({"text": part["warn"], "tooltip": part["tooltip"]})
			part["warn"] = ""


## A far place's `too far` is said by the yield, so the heading keeps the distance alone.
static func _without_why(entry: Dictionary) -> Dictionary:
	if not entry.has("short") or not String(entry.get("text", "")).ends_with(J.TOO_FAR):
		return entry
	var out := entry.duplicate()
	out["text"] = entry["short"]
	return out


# ---- run by -----------------------------------------------------------------------

static func _run_by(verbs: Array, facts: Dictionary, band: Dictionary, type: String, draft: bool) -> Dictionary:
	var claim := {}
	var release := {}
	var starts := false
	for verb: Dictionary in verbs:
		match _op(verb):
			J.OP_CLAIM:
				claim = verb
			J.OP_RELEASE:
				release = verb
			J.OP_START:
				starts = true
	var led := type == TYPE_KIND and JobModelKind.is_led(facts)
	if claim.is_empty() and release.is_empty() and not led:
		return {}
	var leader := HudOrdersVocab.who(band)
	var out := {PART: SPIN, "id": J.RUN_BY_ID, "label": J.RUN_BY, "value": J.RUN_BY_YOU, "prev": {},
		"next": {}, "tooltip": "", "widest": [J.RUN_BY_YOU, leader]}
	var press := {}
	if not release.is_empty():
		out["value"] = leader
		press = release["action"]
		out["tooltip"] = String(release.get("tooltip", ""))
	elif led:
		out["value"] = leader
		out["tooltip"] = J.RUN_BY_PLACES
	else:
		press = claim["action"]
		out["tooltip"] = String(claim.get("tooltip", ""))
		if starts:
			out["draft"] = true
			out["claim"] = claim["action"]
			out["value"] = leader if draft else J.RUN_BY_YOU
			press = JobModel.action(J.OP_RUN_BY, {"leader": not draft})
	out["prev"] = press
	out["next"] = press
	out["led"] = out["value"] == leader
	return out


## The model's `Run by`, `{}` with none. The panel's part and the big view's are the same Dictionary.
static func run_by_of(model: Dictionary) -> Dictionary:
	for part: Dictionary in model.get("parts", []):
		if String(part["id"]) == J.RUN_BY_ID:
			return part
	return {}


## `Run by` as it will stand once the server has answered a press: the other name, and the press that
## would take it back. A food or fodder order is taken back a place at a time, so it has none.
static func show_run_by(run_by: Dictionary, led: bool, facts: Dictionary, type: String) -> void:
	if bool(run_by["led"]) == led:
		return
	var press := JobModel.action(J.OP_RELEASE if led else J.OP_CLAIM)
	if led and type == TYPE_KIND and HudOrdersVocab.is_turns_kind(String(facts["kind"])):
		press = {}
	run_by.merge({"led": led, "value": HudOrdersVocab.who(facts["band"]) if led else J.RUN_BY_YOU,
		"prev": press, "next": press, "tooltip": J.RUN_BY_PLACES if press.is_empty() else ""}, true)


static func _add_to_big(model: Dictionary, run_by: Dictionary) -> void:
	var sections: Array = model.get("sections", [])
	for section: Dictionary in sections:
		if String(section.get(J.KIND, "")) == J.S_CREW:
			section[J.RUN_BY_ID] = run_by
			return
	sections.append({J.KIND: J.S_RUN_BY, J.SIDE: 0, J.RUN_BY_ID: run_by})


# ---- a source: plants, a herd, a working --------------------------------------------

static func _land_column(gathered: Dictionary, type: String, land: Dictionary) -> Dictionary:
	if type == TYPE_PATCH:
		return gathered.get("column", {})
	if type == TYPE_HERD:
		return _column(gathered.get("panel", {}), "workers")
	var id := "deposit:%s" % String(gathered["facts"].get("material", ""))
	return _column(land, id)


static func _source(parts: Array, model: Dictionary, gathered: Dictionary, type: String,
		land: Dictionary) -> void:
	var facts: Dictionary = gathered["facts"]
	var hands := _column(model, "hands")
	var need: bool = type == TYPE_HERD and bool(facts.get("needs_hunt", false))
	var new_farm := type == TYPE_PATCH and JobModelGather.is_new_farm(facts)
	if not hands.is_empty():
		var arts: Array = HudObjectVocab.GATHER_CREW
		var working := bool(facts.get("is_working", false))
		# A started job whose builders are out with nobody hunting. An unstarted one reads as its own
		# work, and what is being built shows as the `Building` part alone.
		var builders_only := working and type == TYPE_HERD \
			and StringName(hands.get("state", V.STATE_NONE)) == V.STATE_BUILDING
		if type == TYPE_HERD:
			# Builders with nobody hunting are drawn as herders.
			arts = HudObjectVocab.HERD_CREW if JobModelHunt.hands_name(facts) == J.HERDERS \
					or builders_only \
				else HudObjectVocab.HUNT_CREW
		elif type == TYPE_DEPOSIT:
			arts = HudObjectVocab.WOOD_CREW if String(facts["material"]) == V.MATERIAL_WOOD \
				else HudObjectVocab.STONE_CREW
		var row: Dictionary = (gathered.get("strip", {}) as Dictionary).get(WorkStrip.M_ROW, {})
		var crew := _crew(String(hands.get("figure", "")), working, row, arts,
			_land_column(gathered, type, land), hands)
		if new_farm and int(crew["hands"]) == V.NO_HANDS:
			crew["side"] = J.HANDS_LATER
			crew["lit"] = 0
		# Builders with nobody hunting are not at work on the herd, and say so.
		if builders_only:
			crew["side"] = String(hands["tail"])
		if need:
			crew["side"] = String(hands.get("side", ""))
			if int(crew["hands"]) == V.NO_HANDS:
				crew["count"] = 1
				crew["lit"] = 0
		parts.append(crew)
	if not need and not new_farm:
		var made := _yield(gathered, type)
		if not made.is_empty():
			parts.append(made)
	if type == TYPE_DEPOSIT and not bool(facts["offers_floor"]):
		var stock := _column(model, "stand")
		parts.append(_words(String(stock.get("name", "")), String(stock.get("figure", "")), {},
			String(stock.get("tooltip", ""))))
	if new_farm:
		var pick: Dictionary = _column(model, "crop").get("pick", {})
		if not pick.is_empty():
			parts.append({PART: SPIN, "id": GROWS, "label": J.GROWS_LABEL, "value": String(pick["label"]),
				"prev": pick.get("prev", {}), "next": pick.get("next", {}), "open": pick.get("open", {}),
				"widest": pick.get("labels", []),
				"tooltip": String(pick.get("tooltip", ""))})
	elif type != TYPE_DEPOSIT or bool(facts["offers_floor"]):
		var stand := _column(model, "stand")
		if not stand.is_empty():
			parts.append(_take(float(facts["floor"]), not (stand.get("choices", []) as Array).is_empty(),
				String(stand.get("tooltip", ""))))
	if type == TYPE_HERD:
		var feed := _column(model, "pen")
		var herd: Dictionary = facts["herd"]
		if not feed.is_empty() and RungQuotes.is_enclosed(herd, HudComposeVocab.BARE_FORECAST_PREFIX) \
				and PenStatus.is_starving(PenStatus.fed_fraction(herd)):
			parts.append(_words(J.FEED, String(feed.get("figure", feed.get("side", ""))), {},
				String(feed.get("tooltip", ""))))


static func _crew(figure: String, working: bool, row: Dictionary, arts: Array, land: Dictionary,
		hands: Dictionary) -> Dictionary:
	var count := int(hands.get("count", 0))
	var shown := clampi(count, 1, arts.size())
	var out := {PART: CREW, "id": CREW, "arts": arts.slice(shown - 1, shown) if shown == 1 else arts.slice(0, shown),
		"all": arts,
		"count": shown, "lit": mini(count, shown), "figure": figure,
		"hands": int(hands.get("hands", V.NO_HANDS)),
		"side": J.AT_WORK if working else J.WILL_GO, "warn": "", "danger": false,
		"action": JobModel.action(J.OP_BIG, {"section": J.S_CREW}), "link": false,
		"tooltip": String(hands.get("tooltip", ""))}
	var short := 0
	if working and not row.is_empty():
		short = HudWorkVocab.crew_shortfall(int(row.get("workers", 0)), int(row.get("max_workers", 0)),
			int(row.get("useful_crew", 0)))
	if short > 0 and int(row.get("max_workers", 0)) > 0:
		var wanted := count + short
		out["figure"] = J.OF_WANTED % [count, wanted]
		out["hands"] = count
		out["side"] = J.CAME
		out["link"] = true
		var drawn := clampi(wanted, 1, arts.size())
		out["arts"] = arts.slice(0, drawn)
		out["count"] = drawn
		out["lit"] = clampi(drawn - mini(short, drawn), 0, drawn)
	var alert := String(land.get("alert", ""))
	if alert != "" and StringName(land.get("alert_kind", V.ALERT_OTHER)) == V.ALERT_KIT:
		out["side_plain"] = out["side"]
		out["side"] = "%s, %s" % [out["side"], alert]
		out["link"] = true
		out["count"] = maxi(int(out["count"]), 2)
		var drawn := int(out["count"])
		out["arts"] = arts.slice(0, drawn)
		out["lit"] = mini(int(out["lit"]), drawn - 1)
	elif alert != "":
		out["warn"] = alert
		out["danger"] = bool(land.get("alert_danger", false))
	return out


static func _words(label: String, figure: String, action: Dictionary, tooltip: String) -> Dictionary:
	return {PART: WORDS, "id": "words:%s" % label, "label": label, "figure": figure, "action": action,
		"tooltip": tooltip}


## What the crew brings has not been answered yet: its place is kept, with nothing said.
static func _awaited(account: String) -> Dictionary:
	return {PART: YIELD, "id": YIELD, "art": HudObjectVocab.goods(account), "figure": "", "side": "",
		"grey": true, "tooltip": "", "rest": [], "awaited": true}


## What the crew brings a turn: the main good, the rest on hover; greyed `0` and why when nothing comes.
static func _yield(gathered: Dictionary, type: String) -> Dictionary:
	var facts: Dictionary = gathered["facts"]
	var goods: Array = []
	var none := ""
	var account := ""
	match type:
		TYPE_PATCH:
			if not JobModelGather.has_answer(gathered):
				return _awaited(HudObjectVocab.FOOD_ACCOUNT)
			goods = JobModelGather.goods_of(gathered)
			none = JobModelGather.no_goods_words(gathered)
		TYPE_HERD:
			if not JobModelHunt.has_answer(gathered):
				return _awaited("meat")
			goods = JobModelHunt.goods_of(gathered)
			none = JobModelHunt.no_goods_words(gathered)
		TYPE_DEPOSIT:
			account = String(facts["material"])
			var take := JobModel.take_of(gathered["take"], account, facts["party_view"])
			var value := float(take["value"])
			if value < 0.0:
				return _awaited(account)
			goods = [JobModel.good(account, value)] if value > 0.0 else []
			none = String(take["text"])
	# `rest` is what the crew brings besides the good shown.
	var out := {PART: YIELD, "id": YIELD, "art": "", "figure": "", "side": "", "grey": false, "tooltip": "",
		"rest": []}
	if goods.is_empty():
		out["art"] = HudObjectVocab.goods(account if account != "" else HudObjectVocab.FOOD_ACCOUNT)
		if type == TYPE_HERD:
			out["art"] = HudObjectVocab.goods("meat")
		out["figure"] = "0"
		out["side"] = J.YIELD_NONE_HOME % JobModel.account_word(account if account != "" \
			else HudObjectVocab.FOOD_ACCOUNT) if none == J.NONE_HOME else none
		out["grey"] = true
		out["tooltip"] = none
		# That nothing comes home is never dropped from the row.
		out[HELD] = true
		return out
	var main: Dictionary = goods[0]
	for one: Dictionary in goods:
		if String(one["id"]) == HudObjectVocab.FOOD_ACCOUNT:
			main = one
	var id := String(main["id"])
	out["rest"] = goods.filter(func(one: Dictionary) -> bool: return one != main)
	var art_account := "meat" if type == TYPE_HERD and id == HudObjectVocab.FOOD_ACCOUNT else id
	out["art"] = HudObjectVocab.goods(art_account)
	out["figure"] = JobModel.good_figure(main)
	out["side"] = "%s %s" % [main["name"], J.A_TURN]
	out["tooltip"] = "%s %s" % [JobModel.goods_words(goods), J.A_TURN]
	return out


## `Take ‹ Best ›`: the three settings in the order of what they leave standing; a value set by hand says
## what it leaves and steps to the next setting that way.
static func _take(floor_value: float, enabled: bool, tooltip: String) -> Dictionary:
	var at := SourceForecast.floor_percent(floor_value)
	var value := J.LEAVES % at
	var below := {}
	var above := {}
	var best_below := -1
	var best_above := 101
	for preset_variant in SourceForecast.FLOOR_PRESETS:
		var preset := String(preset_variant)
		var floor_of := SourceForecast.floor_for_preset(preset)
		var percent := SourceForecast.floor_percent(floor_of)
		if percent == at:
			value = String(J.FLOOR_WORDS[preset])
			if preset == SourceForecast.FLOOR_PRESET_LEARN:
				tooltip = HudFormat.join_tooltip_lines([J.GENTLY_TEACHES, tooltip] as Array[String])
		elif percent < at and percent > best_below:
			best_below = percent
			below = JobModel.action(J.OP_FLOOR, {"value": floor_of, "committed": true})
		elif percent > at and percent < best_above:
			best_above = percent
			above = JobModel.action(J.OP_FLOOR, {"value": floor_of, "committed": true})
	return {PART: SPIN, "id": TAKE, "label": J.TAKE_LABEL, "value": value, "widest": J.FLOOR_WORDS.values() + [J.LEAVES % 100],
		"prev": below if enabled else {}, "next": above if enabled else {}, "tooltip": tooltip}


# ---- the next improvement ---------------------------------------------------------------

static func _rows(model: Dictionary) -> Array:
	for section: Dictionary in model.get("sections", []):
		if String(section.get(J.KIND, "")) == J.S_IMPROVE:
			return section.get("rows", [])
	return []


static func _next_row(rows: Array) -> Dictionary:
	for row: Dictionary in rows:
		if bool(row.get("next", false)):
			return row
	return {}


## Whether a rung comes by use alone: there is nothing to order on it.
static func _wearing_in(row: Dictionary) -> bool:
	return String(row.get("state", "")) == RungLadder.STATE_UNORDERED


## `species` is the herd the row's job is on, else "": a tamed herd is drawn as its own animal.
static func rung_art(row: Dictionary, species: String = "") -> String:
	return _row_art(row, species)


static func _row_art(row: Dictionary, species: String = "") -> String:
	# A pen made larger is pictured by the animals in it.
	if species != "" and String(row.get("op", "")) == J.OP_EXTEND:
		return HudObjectVocab.animal(species)
	if species != "" and HudObjectVocab.rung_of_verb(String(row.get("verb", ""))) \
			== HudObjectVocab.rung("animal", RUNG_PASTORAL):
		return HudObjectVocab.animal(species)
	if String(row.get("op", "")) == J.OP_EXTEND:
		return HudObjectVocab.rung("animal", "pen")
	var art := HudObjectVocab.rung_of_verb(String(row.get("verb", "")))
	# A road's rung that wears in has no verb: its own rung names the picture.
	var roads: Array = HudObjectVocab.RUNG_IDS["route"]
	var worn := HudRouteVocab.RUNG_ORDER.find(String(row.get("rung", "")))
	if art == "" and worn >= 0:
		art = HudObjectVocab.rung("route", String(roads[worn]))
	return art


## How long the rung being raised still needs, as the job says it; `""` where it says none.
static func building_turns(row: Dictionary, model: Dictionary) -> String:
	var turns := String(row.get("turns", ""))
	if turns != "":
		return turns
	var side := String(_column(model, "improve").get("side", ""))
	return side if side.contains(J.TURN_WORD) else ""


static func _next_of(model: Dictionary, gathered: Dictionary, type: String) -> Dictionary:
	var row := _next_row(_rows(model))
	if row.is_empty():
		return {}
	# The first build is the panel's own job, not a next one.
	if type == TYPE_STORE and not bool(gathered["facts"].get("standing", false)):
		return {}
	var species := ""
	if type == TYPE_HERD:
		var herd: Dictionary = gathered["facts"]["herd"]
		species = String(herd.get("species", herd.get("label", "")))
	var art := _row_art(row, species)
	if art == "":
		return {}
	var label := J.NEXT_LABEL
	if bool(row.get("building", false)):
		var turns := building_turns(row, model)
		label = J.NEXT_BUILDING if turns == "" else "%s, %s" % [J.NEXT_BUILDING, turns]
	var worn := _wearing_in(row)
	var building := bool(row.get("building", false)) and not worn
	if worn:
		label = "%s, %s" % [J.NEXT_LABEL, String(_column(model, "improve").get("side", ""))]
	return {PART: NEXT, "id": NEXT, "art": art, "label": label, "name": String(row["name"]), "building": building,
		# What is being built is the one thing the player waits for.
		HELD: bool(row.get("building", false)),
		"action": JobModel.action(J.OP_BIG, {"section": J.S_IMPROVE}),
		"tooltip": String(_column(model, "improve").get("tooltip", ""))}


# ---- road, store, whole kind -------------------------------------------------------------

static func _road(parts: Array, model: Dictionary, gathered: Dictionary, go: Dictionary) -> Dictionary:
	var row := _next_row(_rows(model))
	if not row.is_empty() and _row_art(row) != "":
		parts.append(_next_of(model, gathered, TYPE_ROAD))
		if not bool(row.get("building", false)) and not _wearing_in(row):
			var word := String(row.get("word", ""))
			var reason := String(row.get("gate", ""))
			go = {PART: GO, "id": GO, "word": J.BUILD, "enabled": word != "",
				"action": JobModel.row_action(row) if word != "" else {},
				"reason": reason if reason != "" else String(row.get("cost", "")),
				"tooltip": String(row.get("tooltip", ""))}
	var hands := _column(model, "hands")
	if not hands.is_empty():
		var crew := _crew(String(hands.get("figure", "")), true, {},
			HudObjectVocab.ROAD_CREW, {}, hands)
		crew["side"] = String(hands.get("side", ""))
		crew["action"] = JobModel.action(J.OP_BIG, {"section": "column:hands"})
		if String(hands.get("note", "")) != "":
			crew["warn"] = String(hands["note"])
			crew["danger"] = hands.get("note_tone", LookStyle.Tone.INK) == LookStyle.Tone.DANGER
		parts.append(crew)
	var condition := _column(model, "condition")
	if not condition.is_empty():
		var said := _words(J.CONDITION, String(condition.get("figure", "")), {},
			HudFormat.join_tooltip_lines([String(condition.get("side", "")), String(condition.get("note", "")),
				String(condition.get("tooltip", ""))] as Array[String]))
		said["danger"] = true
		parts.append(said)
	return go


static func _store(parts: Array, model: Dictionary, gathered: Dictionary) -> void:
	var facts: Dictionary = gathered["facts"]
	var branch := String(facts["branch"])
	var needs := _column(model, "needs")
	if not bool(facts.get("standing", false)):
		if not needs.is_empty():
			var said := _words(J.NEEDS, String(needs.get("figure", "")), {}, String(needs.get("tooltip", "")))
			said["under"] = String(needs.get("note", needs.get("side", "")))
			said["danger"] = needs.get("note_tone", LookStyle.Tone.INK) == LookStyle.Tone.DANGER
			parts.append(said)
		var art := HudObjectVocab.rung_of_verb(String(facts.get("verb", "")))
		if art != "":
			parts.append({PART: YIELD, "id": YIELD, "art": art, "figure": "", "side": String(facts.get("name", "")),
				"grey": false, "tooltip": ""})
		return
	var improvement: Dictionary = facts.get("improvement", {})
	var rung := HudStorageVocab.pictured_rung(improvement, gathered.get("ladder", []))
	var rungs: Array = HudObjectVocab.RUNG_IDS.get(branch, [""])
	var holds := _column(model, "holds")
	# A store still going up holds nothing, and its picture is already the one being built.
	if String(holds.get("figure", "")) != "" or String(holds.get("side", "")) != "":
		parts.append({PART: YIELD, "id": YIELD,
			"art": HudObjectVocab.rung(branch, rung if rungs.has(rung) else String(rungs[0])),
			"figure": String(holds.get("figure", "")), "side": String(holds.get("side", "")), "grey": false,
			"faded": HudStorageVocab.raising_rung(improvement, gathered.get("ladder", [])) != "", "tooltip": String(holds.get("tooltip", ""))})
	var kept := _kept(model.get("quiet", []))
	if not kept.is_empty():
		parts.append(kept)
	var hands := _column(model, "hands")
	if int(hands.get("count", 0)) > 0:
		var crew := _crew(String(hands["figure"]), true, {}, HudObjectVocab.STORE_CREW, {}, hands)
		crew["action"] = JobModel.action(J.OP_BIG, {"section": "column:hands"})
		if int(improvement.get(HudStorageVocab.BUILDERS_STAFFED_KEY, 0)) > 0:
			crew["side"] = String(hands["side"])
		parts.append(crew)


## Who keeps a standing store and how it fares, beside what it holds.
static func _kept(quiet: Array) -> Dictionary:
	var said := {}
	for entry: Dictionary in quiet:
		if entry.has("row"):
			said[String(entry["row"])] = entry
	if said.is_empty():
		return {}
	var state: Dictionary = said.get(JobModelStore.ROW_STATE, {})
	var out := _words(String((said.get(JobModelStore.ROW_KEEPER, {}) as Dictionary).get("text", "")), "", {}, "")
	out["under"] = String(state.get("text", ""))
	out["danger"] = state.get("tone", LookStyle.Tone.QUIET) == LookStyle.Tone.DANGER
	return out


static func _kind(parts: Array, model: Dictionary, gathered: Dictionary) -> void:
	var facts: Dictionary = gathered["facts"]
	var kind_id := String(facts["kind"])
	var hands := _column(model, "hands")
	var arts: Array = HudObjectVocab.GATHER_CREW
	if kind_id == V.MATERIAL_WOOD:
		arts = HudObjectVocab.WOOD_CREW
	elif kind_id == V.MATERIAL_STONE:
		arts = HudObjectVocab.STONE_CREW
	var crew := _crew(String(hands.get("figure", "")), true, {}, arts, {}, hands)
	crew["action"] = JobModel.action(J.OP_BIG, {"section": "column:hands"})
	var note := String(hands.get("note", ""))
	var danger: bool = hands.get("note_tone", LookStyle.Tone.INK) == LookStyle.Tone.DANGER
	parts.append(crew)
	var take := float((facts["order"] as Dictionary).get("take", 0.0))
	if take > 0.0:
		# How the store fares is about the goods: it stands under them, and under the crew with none coming.
		var word := JobModel.account_word(kind_id)
		parts.append({PART: YIELD, "id": YIELD, "art": HudObjectVocab.goods(kind_id),
			"figure": "+%s" % SourceForecast.format_magnitude(take), "side": "%s %s" % [word, J.A_TURN],
			"warn": note, "danger": danger, "grey": false, "tooltip": ""})
	elif note != "":
		crew["warn"] = note
		crew["danger"] = danger
	var keep := _column(model, "keep")
	if not keep.is_empty():
		var nudge: Dictionary = keep.get("nudge", {})
		var prev := {}
		var next := {}
		if not nudge.is_empty():
			var press: Dictionary = nudge["action"]
			if bool(nudge["can_lower"]):
				prev = press.merged({"direction": -1}, true)
			if bool(nudge["can_raise"]):
				next = press.merged({"direction": 1}, true)
		parts.append({PART: SPIN, "id": "keep", "label": J.KEEP, "value": String(keep.get("figure", "")),
			"prev": prev, "next": next, "glyphs": [LookStyle.LOWER_GLYPH, LookStyle.RAISE_GLYPH], "count": nudge,
			"widest": [J.KEEP_WIDEST],
			"tooltip": String(keep.get("side", ""))})
	var places := _column(model, "places")
	if not places.is_empty():
		parts.append(_words(J.PLACES, String(places.get("figure", "")),
			JobModel.action(J.OP_BIG, {"section": J.S_PLACES}), String(places.get("side", ""))))
