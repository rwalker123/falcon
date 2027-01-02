class_name PlacesModel
extends RefCounted

## **What the places, bands, roads and band-improvement panels say**, data in and a Dictionary out: the
## bottom panel's row of things, and the big view's table of places.

const Reads := preload("res://src/scripts/ui/hud/WorkListReads.gd")
const Model := preload("res://src/scripts/ui/hud/WorkListModel.gd")
const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
const P = preload("res://src/scripts/ui/hud/hud_places_vocab.gd")

const SORT_TROUBLE := "trouble"
const SORT_YIELD := "yield"
const SORT_NAME := "name"
const SORTS: Array[String] = [SORT_TROUBLE, SORT_YIELD, SORT_NAME]


## The places of `kind_id` among `places`; the food kind is every kind that brings food.
static func of_kind(places: Array, kind_id: String) -> Array:
	return places.filter(func(place: Reads.Place) -> bool:
		return Reads.FOOD_KINDS.has(place.kind_id) if kind_id == Reads.KIND_FOOD else place.kind_id == kind_id)


## The next of `SORTS`, and `SORT_TROUBLE` for anything unsaved.
static func sort_of(saved: String) -> String:
	return saved if SORTS.has(saved) else SORT_TROUBLE


static func next_sort(saved: String) -> String:
	return SORTS[(SORTS.find(sort_of(saved)) + 1) % SORTS.size()]


static func food_of(place: Reads.Place) -> float:
	return float(place.yields.get(Reads.KIND_FOOD, 0.0))


static func take_of(place: Reads.Place) -> float:
	var sum := 0.0
	for account: String in place.yields:
		sum += float(place.yields[account])
	return sum


## Worst warning first, then most brought, or by name; the order read between equals.
static func sorted(places: Array, sort: String, options: Model.Options) -> Array:
	var keyed: Array = []
	for index in places.size():
		var place: Reads.Place = places[index]
		var worst := place.worst()
		var key: Variant = 0
		match sort_of(sort):
			SORT_TROUBLE:
				key = worst.kind if worst != null else Reads.Warn.size()
			SORT_YIELD:
				key = -take_of(place)
			SORT_NAME:
				key = Model.place_name(place, options)
		keyed.append([key, index])
	keyed.sort()
	return keyed.map(func(entry: Array) -> Reads.Place: return places[entry[1]])


static func warning_of(place: Reads.Place, options: Model.Options) -> String:
	var worst := place.worst()
	if worst == null:
		return ""
	var alone: Array[Reads.Place] = [place]
	var said := Model.warning_text(worst.kind, alone, options)
	return said.trim_prefix("1 ") if Model._counts_places(worst.kind) else said


static func is_danger(place: Reads.Place) -> bool:
	var worst := place.worst()
	return worst != null and (worst.kind == Reads.Warn.LOST or worst.kind == Reads.Warn.STARVING_PEN)


static func art_of(place: Reads.Place) -> String:
	var alone: Array[Reads.Place] = [place]
	var own := ""
	if place.crop != "":
		own = HudObjectVocab.plant(place.crop)
	elif place.labor_kind == SourceForecast.LABOR_KIND_HUNT and place.subject != "":
		own = HudObjectVocab.animal(place.subject)
	# A farm wears its crop and a pen its animal, where there is a picture of it.
	if own != "" and HudObjectVocab.has_file(own):
		return own
	return Model._art_of(place.kind_id, alone)


## `+26 wood`, `""` where nothing comes in.
static func yields_text(places: Array, options: Model.Options) -> String:
	var sums: Dictionary = {}
	for place: Reads.Place in places:
		for account: String in place.yields:
			sums[account] = float(sums.get(account, 0.0)) + float(place.yields[account])
	var said := PackedStringArray()
	for account: String in sums:
		if float(sums[account]) > 0.0:
			said.append(P.PLUS % [Model.figure_text(float(sums[account])), Model.item_name(account, options)])
	return P.AND.join(said)


## `+13.1 food`, `""` where no food comes in.
static func food_text(places: Array, options: Model.Options) -> String:
	var sum := 0.0
	for place: Reads.Place in places:
		sum += float(place.yields.get(HudOrdersVocab.KIND_FOOD, 0.0))
	return "" if sum <= 0.0 else P.PLUS % [Model.figure_text(sum), Model.item_name(HudOrdersVocab.KIND_FOOD, options)]


static func hands_of(places: Array) -> int:
	var sum := 0
	for place: Reads.Place in places:
		sum += place.hands
	return sum


static func hands_text(count: int) -> String:
	return P.HANDS_ONE if count == 1 else P.HANDS_MANY % HudArmyVocab.grouped(count)


static func quiet(words: Array) -> Array:
	var out: Array = []
	for text: String in words:
		if text != "":
			out.append({"text": text})
	return out


static func item(id: String, name: String, figure: String, art: String, action: Dictionary,
		warn: String, danger: bool, hover: String) -> Dictionary:
	return {"id": id, "name": name, "short": name, "figure": figure, "side": "", "art": art, "action": action,
		"tooltip": hover, "warn": warn, "danger": danger}


## The bottom panel's facts: a heading that opens the big view where `big`, and things in a row.
static func panel(heading: String, said: Array, items: Array, verbs: Array, painting: Dictionary,
		big: bool) -> Dictionary:
	return {"kind": "places", "heading": heading, "heading_action": JobModel.action(J.OP_BIG) if big else {},
		"panel_quiet": said, "quiet": said, "names": [], "verbs": verbs, "painting": painting,
		# Its quiet words read as one list, comma-joined.
		V.LAYOUT: V.LAYOUT_THINGS, V.ITEMS: items, V.JOINED: true}


## The big view: every place, a row each.
static func table(heading: String, band_name: String, places: Array, sort: String,
		options: Model.Options) -> Dictionary:
	var rows: Array = []
	for place: Reads.Place in sorted(places, sort, options):
		var floor_share := float(place.left_share)
		rows.append({"name": Model.place_name(place, options), "art": art_of(place),
			"action": JobModel.action(P.OP_PLACE, {"x": place.x, "y": place.y, "herd_id": place.herd_id,
				"material": place.material, "branch": place.branch, "kind": place.labor_kind}),
			"rung": place.subject if place.labor_kind == SourceForecast.LABOR_KIND_HUNT else "",
			"hands": str(place.hands),
			"left": "" if floor_share < 0.0 else J.LEAVE_PERCENT % SourceForecast.floor_percent(floor_share),
			"take": "" if take_of(place) <= 0.0 else P.TABLE_TAKE % take_of(place),
			"aside": warning_of(place, options)})
	var section := {J.KIND: J.S_PLACES, J.SIDE: 0, "title": "", "sum": "", "sum_tip": "",
		"heads": [J.HEAD_HANDS, P.HEAD_LEFT_STANDING, J.A_TURN], "rows": rows, "none": P.NO_PLACES,
		"fold": {"word": P.SORT % String(P.SORT_WORDS[sort_of(sort)]), "action": JobModel.action(P.OP_SORT)}}
	return {"title": heading, "quiet": [{"text": band_name}], "verbs": [], "columns": [], J.TALL: true,
		"sections": [section]}
