class_name WorkListModel
extends RefCounted

## **The Work page as typed rows**: what stands on it, in what order, in what words and tones, and what a
## press asks for. Built from `WorkListReads`; `WorkListView` draws it and sends nothing itself.

const Reads := preload("res://src/scripts/ui/hud/WorkListReads.gd")
const Trouble := preload("res://src/scripts/ui/hud/WorkTrouble.gd")
const V := preload("res://src/scripts/ui/hud/hud_work_list_vocab.gd")
const P := preload("res://src/scripts/ui/hud/hud_places_vocab.gd")

## What a press asks for.
enum Press {
	## The band's big view at morale.
	MORALE,
	## One place's own job.
	PLACE,
	## The places of one kind.
	PLACES,
	## A whole order's job.
	ORDER,
	## The small job of an improvement not yet built.
	BUILD_OFFER,
	## The roads panel.
	ROADS,
	## The panel whose things are bands (group pages).
	BANDS,
	## The band's bottom panel, for its free hands.
	HANDS,
	## A list of things each with its own job: works, builds, places about to be lost, short orders.
	WORKS,
}

## The lists `Press.WORKS` names in `Action.kind_id`, beside a kind of work.
const LIST_BUILDS := "raising"
const LIST_STALLED := "stalled"
const LIST_LOST := "lost"
const LIST_SHORT_ORDERS := "short_orders"
const OFFER_ROW_SUFFIX := ":offer"

enum Section { WORK, ORDERS, SMALL, BUILD }


class Action:
	var press: int = Press.PLACE
	## The row pressed, `""` for the big heading.
	var row_id := ""
	var kind_id := ""
	var order_kind := ""
	var branch := ""
	## The band, on a band page.
	var band: int = Reads.NO_BAND
	## The bands, on a group page.
	var bands: Array[int] = []
	var places: Array[Reads.Place] = []
	## Asked from a tribe, city or faction page.
	var group := false
	## The heading's rule (`WorkTrouble.Rule`), `-1` for a row.
	var rule := -1


class Item:
	var id := ""
	var section: int = Section.WORK

	func height() -> float:
		return 0.0

	func signature() -> String:
		return id


class Row extends Item:
	var name := ""
	var quiet := ""
	var figure := ""
	## The hands `figure` counts, 0 where it counts none.
	var hands := 0
	var note := ""
	var note_tone: int = LookStyle.Tone.QUIET
	var art := ""
	var dim := false
	var hover := ""
	var action: Action = null

	func height() -> float:
		return V.ROW_HEIGHT

	func signature() -> String:
		return "|".join([id, name, quiet, figure, note, str(note_tone), art, str(dim), hover])


class Face:
	var name := ""
	var faction := 0
	var council := false
	var era := 0


class GroupHead extends Item:
	var title := ""
	var side := ""
	var faces: Array[Face] = []

	func height() -> float:
		return V.HEAD_HEIGHT

	func signature() -> String:
		return "|".join([id, title, side, ",".join(faces.map(func(face: Face) -> String: return face.name))])


class SmallCell:
	var material := ""
	var name := ""
	var count := ""
	## What comes in a turn and from what, `""` with nothing coming.
	var hover := ""


class SmallStores extends Item:
	var cells: Array[SmallCell] = []

	func height() -> float:
		return V.SMALL_HEIGHT

	func signature() -> String:
		return ",".join(cells.map(func(cell: SmallCell) -> String: return cell.name + cell.count + cell.hover))


class Heading:
	var rule: int = Trouble.Rule.CALM
	var name := ""
	var status := ""
	var status_tone: int = LookStyle.Tone.QUIET
	## The one bar: `fraction` of it filled, red where `red`; or, on a group page, one cell a band, lit where
	## the rule holds for that band.
	var fraction := 0.0
	var red := false
	var cells: Array[bool] = []
	var left_big := ""
	var left_small := ""
	var right_big := ""
	var right_small := ""
	var hover := ""
	var action: Action = null

	func signature() -> String:
		return "|".join([name, status, str(status_tone), str(fraction), str(red), str(cells), left_big,
			left_small, right_big, right_small, hover])


## The order rows stand in for one opening of the page: a snapshot moves none, a new one joins its
## section's end, and a row that changes hands (an order taken back) stays in the section it was in.
class Opening:
	var _seen: Array[String] = []
	var _sections: Dictionary = {}

	func arrange(rows: Array[Item]) -> Array[Item]:
		for item: Item in rows:
			item.section = _sections.get_or_add(item.id, item.section)
		var out: Array[Item] = []
		for section: int in [Section.WORK, Section.ORDERS, Section.SMALL, Section.BUILD]:
			var here := rows.filter(func(item: Item) -> bool: return item.section == section)
			for id: String in _seen:
				for item: Item in here:
					if item.id == id:
						out.append(item)
			for item: Item in here:
				if not _seen.has(item.id):
					_seen.append(item.id)
					out.append(item)
		return out


## How a model is asked for.
class Options:
	## A tribe, city or faction page: rows are sums and a press lists bands.
	var group := false
	var group_noun := V.BANDS
	## The faction page's own `Building` row.
	var faction_page := false
	## `{item id: display name}`.
	var item_names: Dictionary = {}
	## The rung catalog, for a building's name.
	var rungs: Array = []


var heading: Heading = null
var items: Array[Item] = []


func signature() -> String:
	var parts: Array[String] = [heading.signature() if heading != null else ""]
	for item: Item in items:
		parts.append(item.signature())
	return "\n".join(parts)


func row(id: String) -> Row:
	for item: Item in items:
		if item.id == id and item is Row:
			return item
	return null


static func build(bands: Array[Reads.Band], options: Options, opening: Opening = null) -> WorkListModel:
	var model := WorkListModel.new()
	if bands.is_empty():
		return model
	var trouble := Trouble.of(bands)
	model.heading = _heading(trouble, bands, options)
	var rows: Array[Item] = []
	var yours := Reads.kinds_of(bands, true)
	var all := Reads.kinds_of(bands, false)
	var orders := Reads.orders_of(bands)
	var has_food_order := orders.has(HudOrdersVocab.KIND_FOOD)
	# Food is a row of its own wherever it is neither the big one nor an order.
	if not has_food_order and model.heading.name != V.FOOD_NAME:
		rows.append(_food_row(bands, options))
	var work_ids: Array = Reads.WORK_ORDER.duplicate()
	var others: Array = yours.keys().filter(_is_other_material)
	others.sort()
	work_ids.append_array(others)
	for id: String in work_ids:
		if yours.has(id) and not orders.has(id):
			rows.append(_work_row(yours[id], bands, options, trouble))
	_add_orders(rows, orders, all, bands, options, trouble)
	_add_small(rows, bands, all, orders)
	_add_buildings(rows, bands, all, options, trouble)
	model.items = opening.arrange(rows) if opening != null else rows
	return model


static func _is_other_material(id: String) -> bool:
	return not Reads.WORK_ORDER.has(id) and id != Reads.KIND_ROADS \
		and not id.begins_with(Reads.BUILDING_KIND_PREFIX)


## `items` with the row in trouble on the first page: where it would not be, its whole section leads, it first.
static func trouble_first(items: Array[Item], room: float, heading: Heading) -> Array[Item]:
	var wanted: Item = null
	for item: Item in items:
		if not item is Row:
			continue
		var row := item as Row
		if row.note_tone == LookStyle.Tone.DANGER or (heading != null and row.name == heading.name):
			wanted = row
			break
	var pages := paginate(items, room)
	if wanted == null or pages.is_empty() or (pages[0] as Array).has(wanted):
		return items
	var head: Array[Item] = []
	var section: Array[Item] = []
	var rest: Array[Item] = []
	for item: Item in items:
		if item.section != wanted.section:
			rest.append(item)
		elif item is GroupHead:
			head.append(item)
		elif item == wanted:
			section.push_front(item)
		else:
			section.append(item)
	var out: Array[Item] = []
	out.append_array(head)
	out.append_array(section)
	out.append_array(rest)
	return out


## The items page by page, each fitting `room`. A group's head is never left at a page's foot and is said
## again where its group runs on.
static func paginate(all: Array[Item], room: float) -> Array:
	var pages: Array = []
	var page: Array[Item] = []
	var used := 0.0
	var head: GroupHead = null
	for index in all.size():
		var item := all[index]
		if item is GroupHead:
			head = item
		elif item.section != Section.ORDERS:
			head = null
		var need := item.height()
		if item is GroupHead and index + 1 < all.size():
			need += all[index + 1].height()
		if used + need > room and not page.is_empty():
			pages.append(page)
			page = []
			used = 0.0
			if head != null and not item is GroupHead:
				page.append(head)
				used = head.height()
		page.append(item)
		used += item.height()
	if not page.is_empty():
		pages.append(page)
	return pages


# ---- words -------------------------------------------------------------------------------------------

## A number as the page writes it: whole from 100, one decimal under it.
static func figure_text(value: float) -> String:
	var tenth := snappedf(value, 0.1)
	if absf(tenth) >= 100.0 or is_equal_approx(tenth, roundf(tenth)):
		return HudArmyVocab.grouped(roundi(tenth))
	return "%.1f" % tenth


static func turns_text(turns: float) -> String:
	if not BandFoodStatus.is_limited(turns):
		return V.FOOD_PLENTY
	var whole := BandFoodStatus.whole_turns(turns)
	return V.TURNS_ONE if whole == 1 else V.TURNS_MANY % HudArmyVocab.grouped(whole)


static func kind_name(kind_id: String, options: Options) -> String:
	if kind_id.begins_with(Reads.BUILDING_KIND_PREFIX):
		var parts := Reads.building_parts(kind_id)
		return HudRouteVocab.rung_name_in(options.rungs,
			parts[0] + HudStorageVocab.RUNG_ID_SEPARATOR + parts[1])
	return String(V.KIND_NAMES.get(kind_id, kind_id.capitalize()))


static func item_name(id: String, options: Options) -> String:
	var named := String(options.item_names.get(id, "")).strip_edges()
	return named.to_lower() if named != "" else id.replace("_", " ")


## `2 hexes SE`, `in camp`, `""` where it cannot be placed.
static func where_text(place: Reads.Place) -> String:
	if place.labor_kind == HudConst.LABOR_KIND_BAND or place.distance == 0:
		return V.IN_CAMP
	if place.distance < 0 or place.bearing == "":
		return ""
	return V.HEX_ONE % place.bearing if place.distance == 1 else V.HEXES % [place.distance, place.bearing]


static func place_name(place: Reads.Place, options: Options) -> String:
	var where := where_text(place)
	var called := called_name(place, options)
	return called if where == "" else V.PLACE_AT % [called, where]


## The place without where it is.
static func called_name(place: Reads.Place, options: Options) -> String:
	var called := ""
	if place.labor_kind == SourceForecast.LABOR_KIND_HUNT:
		called = place.subject
	elif place.labor_kind == SourceForecast.LABOR_KIND_FORAGE and place.crop_name != "":
		called = place.crop_name
	elif place.labor_kind == SourceForecast.LABOR_KIND_FORAGE and place.subject != "":
		called = HudFormat.food_module_label(place.subject)
	elif place.kind_id.begins_with(Reads.BUILDING_KIND_PREFIX):
		called = kind_name(place.kind_id, options)
	if called == "":
		called = String(V.PLACE_NAMES.get(place.kind_id, kind_name(place.kind_id, options)))
	return called


## One kind of warning over `places`: a count of places for what befalls a place, a sum for the rest.
static func warning_text(kind: int, places: Array[Reads.Place], options: Options) -> String:
	var count := 0
	var amount := 0.0
	var turns := Reads.NO_TURNS
	var first: Reads.Warning = null
	var counted_works: Dictionary = {}
	for place: Reads.Place in places:
		var warning := place.warning_of(kind)
		if warning == null:
			continue
		if not counted_works.has(place.work_key()):
			counted_works[place.work_key()] = true
			count += 1
		amount += warning.amount
		if first == null or (warning.turns >= 0 and warning.turns < turns):
			first = warning
			turns = warning.turns
	if first == null:
		return ""
	var many := HudArmyVocab.grouped(count)
	var items := HudOrdersVocab.join_names(first.items.map(
		func(id: String) -> String: return item_name(id, options)))
	match kind:
		Reads.Warn.LOST:
			if turns <= 0:
				return V.LOST_NOW % many
			return V.LOST_ONE % many if turns == 1 else V.LOST_MANY % [many, turns]
		Reads.Warn.STARVING_PEN:
			return V.STARVING % many
		Reads.Warn.NOBODY_BUILDING:
			return V.NOBODY_BUILDING
		Reads.Warn.MATERIAL_SHORT:
			return V.SHORT_OF % items
		Reads.Warn.UNDER_KEPT:
			return V.SLIPPING % many
		Reads.Warn.BLOCKED:
			return V.NEEDS % [figure_text(amount), items]
		Reads.Warn.OVERDRAW:
			return V.OVERWORKED % many
		Reads.Warn.SHORT_KIT:
			return V.SHORT_KIT % figure_text(amount) if items == "" else V.SHORT_ITEMS % [figure_text(amount), items]
		Reads.Warn.SHORT_HANDS:
			return hands_short_text(roundi(amount))
		Reads.Warn.ROT:
			return V.ROTTING
		Reads.Warn.PAYS_NOTHING:
			return V.PAYS_NOTHING
		Reads.Warn.CANT_MAKE:
			return V.CANT_MAKE % items
		Reads.Warn.OVERSTAFFED:
			return V.TOO_MANY_ONE if roundi(amount) == 1 else V.TOO_MANY % figure_text(amount)
		Reads.Warn.FOREIGN_BUILD:
			return V.OTHERS_BUILD
	return ""


## `1 ward`, `3 bands`.
static func counted(count: int, noun: String) -> String:
	return V.COUNTED % [count, noun.trim_suffix("s") if count == 1 else noun]


## The names of the bands a work's rows are, in the page's order.
static func whose(work: Array, bands: Array[Reads.Band]) -> String:
	var names := PackedStringArray()
	for band: Reads.Band in bands:
		for place: Reads.Place in work:
			if place.band == band.entity and not names.has(band.name):
				names.append(band.name)
	return ", ".join(names)


## The builds among `bands`, most urgent first: one with nobody on it, then the worst warning, then the
## soonest done. `stalled_only` keeps those with nobody.
static func builds_of(bands: Array[Reads.Band], stalled_only: bool = false) -> Array:
	var places: Array = []
	for band: Reads.Band in bands:
		for place: Reads.Place in band.places:
			if place.building and (not stalled_only or place.warning_of(Reads.Warn.NOBODY_BUILDING) != null):
				places.append(place)
	var keyed: Array = []
	var works := Reads.works_of(places)
	for index in works.size():
		var work: Array = works[index]
		var first: Reads.Place = work[0]
		var worst := first.worst()
		keyed.append([0 if Reads.builders_on(work) <= 0 else 1,
			worst.kind if worst != null else Reads.Warn.size(),
			first.build_turns if first.build_turns > 0 else V.TURNS_UNKNOWN_LAST, index])
	keyed.sort()
	return keyed.map(func(entry: Array) -> Array: return works[entry[3]])


## `about 6 turns`, `""` where the sim states no count.
static func about_turns(turns: int) -> String:
	if turns <= 0:
		return ""
	return V.ABOUT_TURN_ONE if turns == 1 else V.ABOUT_TURNS % turns


static func hands_short_text(count: int) -> String:
	return V.HANDS_SHORT_ONE if count == 1 else V.HANDS_SHORT_MANY % HudArmyVocab.grouped(count)


## The worst warning among `places`, `-1` for none; `skip` is one the big heading already says.
static func _worst_warning(places: Array[Reads.Place], skip: int = -1) -> int:
	var worst := -1
	for place: Reads.Place in places:
		for warning: Reads.Warning in place.warnings:
			if warning.kind != skip and (worst < 0 or warning.kind < worst):
				worst = warning.kind
	return worst


## Every warning, one line a place.
static func warnings_hover(places: Array[Reads.Place], bands: Array[Reads.Band], options: Options) -> String:
	var lines: Array[String] = []
	for place: Reads.Place in places:
		if place.warnings.is_empty():
			continue
		var said: Array[String] = []
		var sorted := place.warnings.duplicate()
		sorted.sort_custom(func(a: Reads.Warning, b: Reads.Warning) -> bool: return a.kind < b.kind)
		for warning: Reads.Warning in sorted:
			if warning.kind == Reads.Warn.CANT_MAKE:
				var reason := warning.reason.left(1).to_lower() + warning.reason.substr(1)
				said.append(V.CANT_MAKE_WHY % [item_name(warning.items[0], options), reason])
				continue
			var alone: Array[Reads.Place] = [_only(place, warning)]
			said.append(warning_text(warning.kind, alone, options).trim_prefix("1 ") \
				if counts_places(warning.kind) else warning_text(warning.kind, alone, options))
		var called := place_name(place, options)
		if options.group:
			for band: Reads.Band in bands:
				if band.entity == place.band:
					called = V.PLACE_AT % [band.name, called]
		lines.append(V.HOVER_LINE % [called, V.HOVER_JOIN.join(said)])
	return "\n".join(lines)


static func counts_places(kind: int) -> bool:
	return kind == Reads.Warn.LOST or kind == Reads.Warn.STARVING_PEN or kind == Reads.Warn.UNDER_KEPT \
		or kind == Reads.Warn.OVERDRAW


## `place` carrying `warning` alone, so one warning of several of a kind is worded by itself.
static func _only(place: Reads.Place, warning: Reads.Warning) -> Reads.Place:
	var alone := Reads.Place.new()
	alone.kind_id = place.kind_id
	alone.warnings = [warning]
	return alone


# ---- rows --------------------------------------------------------------------------------------------

static func _new_row(id: String, section: int, press: int, options: Options) -> Row:
	var out := Row.new()
	out.id = id
	out.section = section
	out.action = Action.new()
	out.action.row_id = id
	out.action.press = press
	out.action.group = options.group
	return out


## The press of a row that counts works: its one job, else the list of them.
static func _press_for(works: int, options: Options) -> int:
	if works == 1:
		return Press.PLACE
	return Press.WORKS if options.group else Press.PLACES


static func _places_text(count: int) -> String:
	return V.PLACES_ONE if count == 1 else V.PLACES_MANY % HudArmyVocab.grouped(count)


static func _gain(yields: Dictionary, account: String) -> String:
	var amount := float(yields.get(account, 0.0))
	return V.GAIN % [figure_text(amount), account] if amount >= SourceForecast.FOOD_FLOW_MIN else ""


static func _note_warning(out: Row, worst: int, places: Array[Reads.Place], options: Options) -> void:
	out.note = warning_text(worst, places, options)
	# One unfed pen reads as its panel does.
	if worst == Reads.Warn.STARVING_PEN:
		out.note = out.note.trim_prefix("1 ")
	out.note_tone = LookStyle.Tone.DANGER if is_danger_warning(worst) else LookStyle.Tone.QUIET


## Red is for what takes something from the player: a place lost, animals dying.
static func is_danger_warning(kind: int) -> bool:
	return kind == Reads.Warn.LOST or kind == Reads.Warn.STARVING_PEN


static func _food_totals(bands: Array[Reads.Band]) -> Dictionary:
	var brought := 0.0
	var eaten := 0.0
	var least: Reads.Band = null
	for band: Reads.Band in bands:
		brought += band.food.brought
		eaten += band.food.eaten
		if least == null or band.food.turns < least.food.turns:
			least = band
	return {"brought": brought, "eaten": eaten, "least": least}


static func _in_eaten(bands: Array[Reads.Band]) -> String:
	var totals := _food_totals(bands)
	return V.IN_EATEN % [figure_text(totals["brought"]), figure_text(totals["eaten"])]


static func _food_row(bands: Array[Reads.Band], options: Options) -> Row:
	var out := _new_row(Reads.KIND_FOOD, Section.WORK, Press.BANDS if options.group else Press.PLACES, options)
	var least: Reads.Band = _food_totals(bands)["least"]
	out.name = V.FOOD_NAME
	out.art = HudObjectVocab.GOODS_FOOD
	out.quiet = _in_eaten(bands)
	out.figure = turns_text(least.food.turns)
	out.note = least.name if options.group else V.STORED
	# On a group page the press lists every band with its food left.
	out.action.kind_id = "" if options.group else Reads.KIND_FOOD
	if options.group:
		out.action.rule = Trouble.Rule.CALM
	_aim(out.action, bands, options)
	out.action.places = _food_places(bands)
	# With no place of food there is no panel of places: the press goes to the band, which has the hands.
	if not options.group and out.action.places.is_empty():
		out.action.press = Press.HANDS
	return out


static func _food_places(bands: Array[Reads.Band]) -> Array[Reads.Place]:
	var out: Array[Reads.Place] = []
	for band: Reads.Band in bands:
		for place: Reads.Place in band.places:
			if Reads.FOOD_KINDS.has(place.kind_id):
				out.append(place)
	return out


static func _aim(action: Action, bands: Array[Reads.Band], options: Options) -> void:
	if not options.group:
		action.band = bands[0].entity
		return
	for band: Reads.Band in bands:
		action.bands.append(band.entity)


static func art_of(kind_id: String, places: Array[Reads.Place]) -> String:
	match kind_id:
		Reads.KIND_FARMS:
			return HudObjectVocab.rung("plant", "farm")
		Reads.KIND_GATHERING:
			return HudObjectVocab.PERSON_GATHER
		Reads.KIND_PENS:
			return HudObjectVocab.rung("animal", "pen")
		Reads.KIND_HERDS:
			return HudObjectVocab.rung("animal", "pastoral")
		Reads.KIND_HUNTS:
			return HudObjectVocab.PERSON_HUNT
		Reads.KIND_WOOD, Reads.KIND_STONE:
			return HudObjectVocab.deposit(kind_id)
		Reads.KIND_ROADS:
			var best := 0
			for place: Reads.Place in places:
				best = maxi(best, V.ROUTE_RUNGS.find(place.rung))
			return HudObjectVocab.rung(HudRouteVocab.ROAD_BRANCH, V.ROUTE_RUNGS[best])
	if kind_id.begins_with(Reads.BUILDING_KIND_PREFIX):
		var parts := Reads.building_parts(kind_id)
		return HudObjectVocab.rung(parts[0], parts[1])
	return HudObjectVocab.goods(kind_id)


static func _work_row(kind: Reads.Kind, bands: Array[Reads.Band], options: Options,
		trouble: Trouble.Trouble) -> Row:
	var works := Reads.work_count(kind.places)
	var out := _new_row(kind.id, Section.WORK, _press_for(works, options), options)
	out.name = kind_name(kind.id, options)
	out.art = art_of(kind.id, kind.places)
	out.quiet = _places_text(works)
	out.figure = HudArmyVocab.grouped(kind.hands)
	out.hands = kind.hands
	out.action.kind_id = kind.id
	out.action.places = kind.places
	_aim(out.action, bands, options)
	var worst := _worst_warning(kind.places, _said(trouble, kind.id))
	if worst >= 0:
		_note_warning(out, worst, kind.places, options)
	else:
		var account := HudOrdersVocab.KIND_FOOD if Reads.FOOD_KINDS.has(kind.id) else kind.id
		out.note = _gain(kind.yields, account)
	out.hover = warnings_hover(kind.places, bands, options)
	if kind.id == Reads.KIND_FODDER:
		out.hover = "\n".join(PackedStringArray([V.FODDER_HOVER, out.hover] if out.hover != "" else [V.FODDER_HOVER]))
	return out


## The warning the big heading already says for `kind_id`, `-1` for none.
static func _said(trouble: Trouble.Trouble, kind_id: String) -> int:
	return Reads.Warn.LOST if trouble.rule == Trouble.Rule.PLACE_LOST and trouble.place.kind_id == kind_id \
		else -1


static func _add_orders(rows: Array[Item], orders: Dictionary, all: Dictionary, bands: Array[Reads.Band],
		options: Options, trouble: Trouble.Trouble) -> void:
	if orders.is_empty():
		return
	var head := GroupHead.new()
	head.id = "orders"
	head.section = Section.ORDERS
	var hands := 0
	for band: Reads.Band in bands:
		if not band.has_leader:
			continue
		if head.title == "":
			head.title = V.GROUP_ORDERS_TITLE if options.group else HudOrdersVocab.group_title(band.source)
		if head.faces.size() < V.FACES_MOST:
			var face := Face.new()
			face.name = band.leader_name
			face.faction = band.faction
			face.council = band.council
			face.era = LeaderPortrait.era_for_band(band.source)
			head.faces.append(face)
	# A released order is the player's own work; with none led there are no leaders' orders to head.
	if orders.values().any(func(sum: Reads.OrderSum) -> bool: return sum.any_chief()):
		rows.append(head)
	var kinds: Array = orders.keys()
	kinds.sort_custom(func(a: String, b: String) -> bool:
		var left := HudOrdersVocab.order_rank(a)
		var right := HudOrdersVocab.order_rank(b)
		return a < b if left == right else left < right)
	for kind: String in kinds:
		var sum: Reads.OrderSum = orders[kind]
		hands += _hands_of(order_places(all, kind))
		rows.append(_order_row(sum, _row_places(all, kind), bands, options, trouble))
	head.side = V.GROUP_HANDS_ONE if hands == 1 else V.GROUP_HANDS % HudArmyVocab.grouped(hands)


static func order_places(all: Dictionary, order_kind: String) -> Array[Reads.Place]:
	var out: Array[Reads.Place] = []
	for id: String in all:
		for place: Reads.Place in (all[id] as Reads.Kind).places:
			if place.chief and place.order_kind == order_kind:
				out.append(place)
	return out


## The places an order's row counts: the leader's, and for a good the row is named for (wood, stone,
## fodder) the player's own too, so one good is one row. Food's kinds keep their own rows.
static func _row_places(all: Dictionary, order_kind: String) -> Array[Reads.Place]:
	var out := order_places(all, order_kind)
	if all.has(order_kind):
		for place: Reads.Place in (all[order_kind] as Reads.Kind).places:
			if not place.chief:
				out.append(place)
	return out


static func _hands_of(places: Array[Reads.Place]) -> int:
	var hands := 0
	for place: Reads.Place in places:
		hands += place.hands
	return hands


static func _order_row(sum: Reads.OrderSum, places: Array[Reads.Place], bands: Array[Reads.Band],
		options: Options, trouble: Trouble.Trouble) -> Row:
	var out := _new_row("order:" + sum.kind, Section.ORDERS,
		Press.BANDS if options.group else Press.ORDER, options)
	out.name = HudOrdersVocab.order_name(sum.kind)
	out.art = art_of(sum.kind, places) if sum.kind != HudOrdersVocab.KIND_FOOD else HudObjectVocab.GOODS_FOOD
	out.action.order_kind = sum.kind
	out.action.places = places
	_aim(out.action, bands, options)
	var heading_food := trouble.rule == Trouble.Rule.FOOD_OUT or trouble.rule == Trouble.Rule.FOOD_FALLING \
		or trouble.rule == Trouble.Rule.CALM
	var heading_short := trouble.rule == Trouble.Rule.ORDER_SHORT and trouble.order.kind == sum.kind
	var is_food := sum.kind == HudOrdersVocab.KIND_FOOD
	var short := sum.orders.any(func(order: Reads.Order) -> bool: return order.is_short())
	# The food heading says the turns, so its row counts what its press lists. A short order shows its
	# stock: the shortage is the order's own, never a second and smaller one read off a place.
	var counts := is_food and heading_food and not short
	if counts and options.group:
		out.quiet = counted(sum.bands.size(), options.group_noun)
	elif counts and not places.is_empty():
		out.quiet = _places_text(Reads.work_count(places))
	elif is_food and not short:
		out.quiet = _in_eaten(bands)
	else:
		out.quiet = _stock_of_goal(sum)
	var hands := _hands_of(places)
	if sum.any_chief() or not places.is_empty():
		out.figure = HudArmyVocab.grouped(hands)
		out.hands = hands
	out.hover = warnings_hover(places, bands, options)
	if not sum.any_chief():
		out.section = Section.WORK
		var worst := _worst_warning(places, _said(trouble, sum.kind))
		var brought := sum.take
		for place: Reads.Place in places:
			brought += float(place.yields.get(sum.kind, 0.0))
		if worst >= 0:
			_note_warning(out, worst, places, options)
		elif not is_food and brought >= SourceForecast.FOOD_FLOW_MIN:
			out.note = V.GAIN % [figure_text(brought), sum.kind]
		return out
	var said := order_note(sum, places, options, heading_short)
	out.note = said.text
	out.note_tone = said.tone
	if out.note != "":
		return out
	if is_food and not heading_food:
		var least: Reads.Band = _food_totals(bands)["least"]
		out.note = turns_text(least.food.turns)
	elif sum.orders.any(func(order: Reads.Order) -> bool: return order.falling):
		out.note = V.FALLING
	elif sum.take >= SourceForecast.FOOD_FLOW_MIN:
		out.note = V.GAIN % [figure_text(sum.take), sum.kind]
	return out


## What is wrong with an order, over the bands of `sum`: `{text, tone}`, `""` where nothing is.
## `hands_said` where the heading already says what it is short of.
static func order_note(sum: Reads.OrderSum, places: Array[Reads.Place], options: Options,
		hands_said: bool = false) -> Dictionary:
	var kit: Reads.Order = null
	for order: Reads.Order in sum.orders:
		if kit == null and order.is_short() and order.limit == HudOrdersVocab.LIMIT_KIT:
			kit = order
	var worst := _worst_warning(places)
	var out := {"text": "", "tone": LookStyle.Tone.QUIET}
	var short := sum.orders.any(func(order: Reads.Order) -> bool: return order.is_short())
	if short and not (worst >= 0 and is_danger_warning(worst)):
		worst = -1
	if worst >= 0 and is_danger_warning(worst):
		out.text = warning_text(worst, places, options)
		out.tone = LookStyle.Tone.DANGER
	elif not hands_said and sum.kind == HudOrdersVocab.KIND_FOOD and sum.orders.any(
			func(order: Reads.Order) -> bool: return order.falling and order.limit == HudOrdersVocab.LIMIT_LAND):
		out.text = V.LAND_TOO_LITTLE
	elif not hands_said and kit != null:
		var count := kit.limit_count if kit.limit_count > 0 else kit.short_hands
		out.text = V.SHORT_ITEMS % [HudArmyVocab.grouped(count), item_name(kit.limit_item, options)] \
			if kit.limit_item != "" and count > 0 else V.SHORT_KIT % HudArmyVocab.grouped(count)
	elif not hands_said and sum.short_hands > 0 and sum.orders.any(
			func(order: Reads.Order) -> bool: return order.is_short()):
		var working := 0
		for order: Reads.Order in sum.orders:
			if order.is_short():
				working += order.working
		out.text = HudOrdersVocab.OUT_OF_REACH \
			if HudOrdersVocab.hands_out_of_reach(sum.short_hands, working) else hands_short_text(sum.short_hands)
	elif worst >= 0:
		out.text = warning_text(worst, places, options)
	return out


static func _stock_of_goal(sum: Reads.OrderSum) -> String:
	if HudOrdersVocab.is_turns_kind(sum.kind):
		# Turns do not add up over bands: the shortest stands for them all.
		var least: Reads.Order = null
		for order: Reads.Order in sum.orders:
			if least == null or order.on_hand < least.on_hand:
				least = order
		return V.TURNS_OF_FORMAT % [figure_text(floorf(least.on_hand)), HudArmyVocab.grouped(least.goal)]
	if sum.goal <= 0:
		return figure_text(floorf(sum.on_hand))
	return V.OF_FORMAT % [figure_text(floorf(sum.on_hand)), HudArmyVocab.grouped(sum.goal)]


static func _add_small(rows: Array[Item], bands: Array[Reads.Band], all: Dictionary,
		orders: Dictionary) -> void:
	var stock := Reads.stock_of(bands)
	var ids: Array = stock.keys().filter(func(id: String) -> bool:
		return float(stock[id]) >= V.SMALL_LEAST and not all.has(id) and not orders.has(id))
	ids.sort_custom(func(a: String, b: String) -> bool:
		var left := V.SMALL_FIRST.find(a)
		var right := V.SMALL_FIRST.find(b)
		if left == right:
			return a < b
		if left < 0 or right < 0:
			return right < 0
		return left < right)
	if ids.is_empty():
		return
	var coming: Array = []
	for band: Reads.Band in bands:
		coming.append_array(HudBandLaborState.labor_assignments_of(band.source))
	var sources: Dictionary = {}
	for entry: Dictionary in HudOrdersVocab.by_product_rows({"labor_assignments": coming}):
		sources[entry["material"]] = entry["right"]
	var line := SmallStores.new()
	line.id = "small"
	line.section = Section.SMALL
	for id: String in ids:
		var cell := SmallCell.new()
		cell.material = id
		cell.name = String(HudOrdersVocab.BY_PRODUCT_NAMES.get(id, id.capitalize()))
		cell.count = HudArmyVocab.grouped(floori(float(stock[id])))
		cell.hover = String(sources.get(id, ""))
		line.cells.append(cell)
	rows.append(line)


static func _add_buildings(rows: Array[Item], bands: Array[Reads.Band], all: Dictionary, options: Options,
		trouble: Trouble.Trouble) -> void:
	var ids: Array = all.keys().filter(func(id: String) -> bool:
		return id.begins_with(Reads.BUILDING_KIND_PREFIX))
	var offers: Dictionary = {}
	for band: Reads.Band in bands:
		for place: Reads.Place in band.offered:
			if not ids.has(place.kind_id):
				ids.append(place.kind_id)
			if not offers.has(place.kind_id):
				var list: Array[Reads.Place] = []
				offers[place.kind_id] = list
			offers[place.kind_id].append(place)
	ids.sort_custom(func(a: String, b: String) -> bool:
		var left := V.BRANCH_ORDER.find(Reads.building_parts(a)[0])
		var right := V.BRANCH_ORDER.find(Reads.building_parts(b)[0])
		return a < b if left == right else left < right)
	for id: String in ids:
		if all.has(id):
			rows.append(_building_row(all[id], bands, options, trouble))
		# On a group page the bands that could build it stand beside those that hold it.
		if offers.has(id) and (options.group or not all.has(id)):
			rows.append(_offer_row(id, offers[id], bands, options, all.has(id)))
	if all.has(Reads.KIND_ROADS):
		rows.append(_roads_row(all[Reads.KIND_ROADS], bands, options, trouble))
	if options.faction_page:
		_add_raising(rows, bands, options)


static func _building_row(kind: Reads.Kind, bands: Array[Reads.Band], options: Options,
		trouble: Trouble.Trouble) -> Row:
	var works := Reads.work_count(kind.places)
	var out := _new_row(kind.id, Section.BUILD, _press_for(works, options), options)
	out.name = kind_name(kind.id, options)
	out.art = art_of(kind.id, kind.places)
	var only := kind.places[0]
	out.quiet = V.OF_FORMAT % [figure_text(floorf(only.stored)), figure_text(only.capacity)] \
		if works == 1 and only.capacity > 0.0 else _places_text(works)
	out.figure = HudArmyVocab.grouped(kind.hands)
	out.hands = kind.hands
	out.action.kind_id = kind.id
	out.action.branch = only.branch
	out.action.places = kind.places
	_aim(out.action, bands, options)
	var worst := _worst_warning(kind.places, _said(trouble, kind.id))
	var raised := _furthest_build(kind.places)
	if worst >= 0:
		_note_warning(out, worst, kind.places, options)
	elif raised >= 0.0:
		out.note = V.BUILDING_PERCENT % roundi(raised * HudStorageVocab.PERCENT_SCALE)
	out.hover = warnings_hover(kind.places, bands, options)
	return out


static func _offer_row(id: String, places: Array[Reads.Place], bands: Array[Reads.Band],
		options: Options, held: bool) -> Row:
	var out := _new_row(id + OFFER_ROW_SUFFIX if held else id, Section.BUILD,
		Press.BANDS if options.group else Press.BUILD_OFFER, options)
	out.name = kind_name(id, options)
	out.art = art_of(id, places)
	out.dim = true
	out.quiet = V.NOT_BUILT_IN % counted(places.size(), options.group_noun) if options.group else V.NOT_BUILT
	out.action.kind_id = id
	out.action.branch = places[0].branch
	out.action.places = places
	_aim(out.action, bands, options)
	return out


## The meter furthest along among `places`, negative where nothing is being raised.
static func _furthest_build(places: Array[Reads.Place]) -> float:
	var furthest := -1.0
	for place: Reads.Place in places:
		if place.building:
			furthest = maxf(furthest, place.build_fraction)
	return furthest


static func _roads_row(kind: Reads.Kind, bands: Array[Reads.Band], options: Options,
		trouble: Trouble.Trouble) -> Row:
	var count := Reads.work_count(kind.places)
	var press := Press.ROADS
	# On a group page: the roads themselves, or the bands where none is in sight.
	if options.group:
		press = Press.BANDS if count == 0 else _press_for(count, options)
	var out := _new_row(Reads.KIND_ROADS, Section.BUILD, press, options)
	out.name = kind_name(Reads.KIND_ROADS, options)
	out.art = art_of(Reads.KIND_ROADS, kind.places)
	if count == 0:
		out.quiet = V.ROADS_UNSEEN
	else:
		out.quiet = V.ROADS_ONE if count == 1 else V.ROADS_MANY % HudArmyVocab.grouped(count)
	out.figure = HudArmyVocab.grouped(kind.hands)
	out.hands = kind.hands
	out.action.kind_id = Reads.KIND_ROADS
	out.action.places = kind.places
	_aim(out.action, bands, options)
	var worst := _worst_warning(kind.places, _said(trouble, Reads.KIND_ROADS))
	var short_pool := bands.any(func(band: Reads.Band) -> bool: return band.road_shortfall > 0.0)
	var raised := _furthest_build(kind.places)
	if worst == Reads.Warn.LOST:
		_note_warning(out, worst, kind.places, options)
	elif short_pool:
		out.note = V.SHORT_OF_HANDS
	elif worst >= 0:
		_note_warning(out, worst, kind.places, options)
	elif raised >= 0.0:
		out.note = V.BUILDING_PERCENT % roundi(raised * HudStorageVocab.PERCENT_SCALE)
	out.hover = warnings_hover(kind.places, bands, options)
	return out


## The faction page's one row for everything being raised.
static func _add_raising(rows: Array[Item], bands: Array[Reads.Band], options: Options) -> void:
	var works := builds_of(bands)
	if works.is_empty():
		return
	var out := _new_row(LIST_BUILDS, Section.BUILD, Press.WORKS, options)
	out.name = V.BUILDING_NAME
	out.art = HudObjectVocab.PERSON_BUILD
	out.quiet = _places_text(works.size())
	var builders := 0
	var stalled := 0
	var places: Array[Reads.Place] = []
	var lines: Array[String] = []
	var furthest := 0.0
	for work: Array in works:
		var first: Reads.Place = work[0]
		builders += Reads.builders_on(work)
		stalled += 1 if Reads.builders_on(work) <= 0 else 0
		furthest = maxf(furthest, first.build_fraction)
		places.append(first)
		lines.append(build_line(work, bands, options))
	out.figure = HudArmyVocab.grouped(builders)
	out.note = V.NOBODY_BUILDING if stalled > 0 \
		else V.UP_TO_PERCENT % roundi(furthest * HudStorageVocab.PERCENT_SCALE)
	out.hover = "\n".join(lines)
	out.action.kind_id = LIST_BUILDS
	out.action.places = places
	_aim(out.action, bands, options)
	rows.append(out)


## One build as a line: what and where, whose, who is on it, how long.
static func build_line(work: Array, bands: Array[Reads.Band], options: Options) -> String:
	var first: Reads.Place = work[0]
	var builders := Reads.builders_on(work)
	var said := PackedStringArray([place_name(first, options), whose(work, bands),
		V.NOBODY_BUILDING if builders <= 0 else V.BUILDERS % builders])
	var turns := about_turns(first.build_turns)
	if builders > 0 and turns != "":
		said.append(turns)
	return V.HOVER_JOIN.join(said)


# ---- the big heading ----------------------------------------------------------------------------------

static func _heading(trouble: Trouble.Trouble, bands: Array[Reads.Band], options: Options) -> Heading:
	var out := Heading.new()
	out.rule = trouble.rule
	out.action = Action.new()
	out.action.rule = trouble.rule
	var worst := trouble.worst
	out.red = trouble.is_danger()
	out.status_tone = LookStyle.Tone.DANGER if out.red else LookStyle.Tone.QUIET
	match trouble.rule:
		Trouble.Rule.MORALE, Trouble.Rule.OUTPUT:
			_morale_heading(out, trouble, options)
		Trouble.Rule.PLACE_LOST:
			_lost_heading(out, trouble, options)
		Trouble.Rule.ORDER_SHORT:
			_order_heading(out, trouble, options)
		Trouble.Rule.PLACES_SHORT:
			_places_heading(out, trouble, options)
		Trouble.Rule.BUILD_IDLE:
			_stalled_heading(out, trouble, options)
		Trouble.Rule.HANDS_FREE:
			_hands_heading(out, trouble, options, bands)
		_:
			_food_heading(out, trouble, bands, options)
	out.action.group = options.group
	if not options.group:
		out.action.band = worst.entity
		out.action.bands = [worst.entity]
		return out
	# A group's heading: how many have it, a cell each, the worst named; a press lists what it counts.
	# Free hands are counted by every band that has one, which is what the press lists.
	var idle := trouble.rule == Trouble.Rule.HANDS_FREE
	var counted_bands: Array = bands.filter(func(band: Reads.Band) -> bool: return band.idle > 0) if idle \
		else Array(trouble.matched)
	if not idle and out.action.press != Press.WORKS and out.action.press != Press.PLACE:
		out.action.press = Press.BANDS
		out.action.rule = trouble.rule
		out.action.kind_id = ""
		out.action.order_kind = ""
	if not idle:
		for band: Reads.Band in trouble.matched:
			out.action.bands.append(band.entity)
	for band: Reads.Band in bands:
		if trouble.rule != Trouble.Rule.CALM:
			out.cells.append(counted_bands.has(band))
		elif out.action.bands.size() < bands.size():
			out.action.bands.append(band.entity)
	out.status = "" if trouble.rule == Trouble.Rule.CALM else V.GROUP_STATUS % [counted_bands.size(),
		bands.size(), options.group_noun, V.GROUP_WORDS[trouble.rule]]
	return out


static func _food_heading(out: Heading, trouble: Trouble.Trouble, bands: Array[Reads.Band],
		options: Options) -> void:
	var worst := trouble.worst
	var food := worst.food
	out.name = V.FOOD_NAME
	if trouble.rule == Trouble.Rule.FOOD_OUT:
		var turns := floori(food.turns)
		if food.hungry:
			out.status = V.STATUS_HUNGRY
		elif turns < 1:
			out.status = V.STATUS_GONE_NOW
		else:
			out.status = V.STATUS_GONE_ONE if turns == 1 else V.STATUS_GONE % turns
	elif trouble.rule == Trouble.Rule.FOOD_FALLING:
		out.status = V.LAND_TOO_LITTLE if Trouble.land_short_food(worst) else V.STATUS_RUNNING_DOWN
	var goal := float(food.goal_turns) if food.goal_turns > 0 else BandFoodStatus.warn_turns()
	out.fraction = clampf(food.turns / goal, 0.0, 1.0)
	var totals := _food_totals(bands)
	if options.group:
		out.left_big = figure_text(totals["brought"])
		out.left_small = V.FACT_IN
		out.right_big = turns_text(food.turns)
		out.right_small = worst.name
	else:
		out.left_big = turns_text(food.turns)
		out.left_small = V.FACT_STORED
		out.right_small = _in_eaten(bands)
	if options.group:
		# The bands (or wards) it counts.
		out.action.press = Press.BANDS
		return
	out.action.order_kind = HudOrdersVocab.KIND_FOOD
	if worst.order_of(HudOrdersVocab.KIND_FOOD) != null:
		out.action.press = Press.ORDER
	else:
		out.action.press = Press.PLACES
		out.action.order_kind = ""
		out.action.kind_id = Reads.KIND_FOOD
		out.action.places = _food_places(bands)


static func _morale_heading(out: Heading, trouble: Trouble.Trouble, options: Options) -> void:
	var worst := trouble.worst
	var low_morale := trouble.rule == Trouble.Rule.MORALE
	out.name = V.MORALE_NAME if low_morale else V.OUTPUT_NAME
	if low_morale:
		var delta := worst.morale_delta
		out.status = V.STATUS_LOW
		if absf(delta) > DetailFormat.MORALE_TREND_EPSILON:
			out.status = V.STATUS_LOW_RISING if delta > 0.0 else V.STATUS_LOW_FALLING
	else:
		out.status = V.STATUS_BELOW_FULL
	out.fraction = clampf(worst.morale if low_morale else worst.output, 0.0, 1.0)
	out.left_big = V.PERCENT % roundi(worst.output * 100.0)
	out.left_small = V.FACT_OUTPUT
	out.right_big = V.PERCENT % roundi(worst.morale * 100.0)
	out.right_small = V.FACT_MORALE_OF % worst.name if options.group else V.FACT_MORALE
	out.hover = V.OUTPUT_HOVER % roundi(worst.output * 100.0) if worst.output < SourceForecast.OUTPUT_FULL else ""
	out.action.press = Press.MORALE


static func _lost_heading(out: Heading, trouble: Trouble.Trouble, options: Options) -> void:
	var place := trouble.place
	var turns := place.warning_of(Reads.Warn.LOST).turns
	var total := Reads.work_count(trouble.lost)
	out.name = kind_name(place.kind_id, options) if trouble.lost.all(
		func(other: Reads.Place) -> bool: return other.kind_id == place.kind_id) else V.PLACES_NAME
	if turns <= 0:
		out.status = V.STATUS_LOST_NOW
	else:
		out.status = V.STATUS_LOST_ONE if turns == 1 else V.STATUS_LOST % turns
	if total > 1:
		var together := trouble.lost.all(
			func(other: Reads.Place) -> bool: return other.warning_of(Reads.Warn.LOST).turns == turns)
		out.status = "%d %s" % [total, out.status] if together else V.STATUS_LOST_SEVERAL % [total, out.status]
	# The time left, on the food runway's own scale.
	out.fraction = clampf(float(turns) / BandFoodStatus.warn_turns(), 0.0, 1.0)
	if options.group:
		out.left_big = HudArmyVocab.grouped(total)
		out.left_small = V.FACT_PLACE if total == 1 else V.FACT_PLACES
		out.right_big = turns_text(float(turns))
		out.right_small = trouble.worst.name
	else:
		out.left_big = HudArmyVocab.grouped(total if total > 1 else place.hands)
		out.left_small = V.FACT_PLACES if total > 1 else V.FACT_HAND if place.hands == 1 else V.FACT_HANDS
		out.right_small = where_text(place)
	# Why, where every place being lost has the one reason.
	var why := lost_cause(trouble.lost[0], options)
	if why != "" and trouble.lost.all(
			func(other: Reads.Place) -> bool: return lost_cause(other, options) == why):
		out.right_big = ""
		out.right_small = why
	var lost: Array[Reads.Place] = trouble.lost
	out.hover = warnings_hover(lost, trouble.matched, options)
	_aim_at_works(out.action, trouble, total, LIST_LOST)


## `no fodder`, `short of hurdles`, `nobody tends it`; `""` where the reads do not know.
static func lost_cause(place: Reads.Place, options: Options) -> String:
	if place.warning_of(Reads.Warn.STARVING_PEN) != null:
		return V.NO_FODDER
	var lost := place.warning_of(Reads.Warn.LOST)
	if lost != null and not lost.items.is_empty():
		return V.SHORT_OF_GOOD % ", ".join(PackedStringArray(lost.items.map(
			func(id: String) -> String: return item_name(id, options))))
	return V.NOBODY_TENDS if place.hands <= 0 else ""


## One work's own job, or the list of all the heading counts.
static func _aim_at_works(action: Action, trouble: Trouble.Trouble, total: int, list: String) -> void:
	action.press = Press.WORKS if total > 1 else Press.PLACE
	action.kind_id = list if total > 1 else trouble.place.kind_id
	action.branch = trouble.place.branch
	action.places = [trouble.place]


static func _places_heading(out: Heading, trouble: Trouble.Trouble, options: Options) -> void:
	var count := roundi(trouble.short)
	out.name = kind_name(trouble.kind_id, options)
	out.status = V.SHORT_KIT % HudArmyVocab.grouped(count) if trouble.kit else hands_short_text(count)
	var hands := 0
	for place: Reads.Place in trouble.lost:
		hands += place.hands
	out.fraction = clampf(float(hands) / maxf(float(hands) + trouble.short, 1.0), 0.0, 1.0)
	out.left_big = HudArmyVocab.grouped(count) if options.group else HudArmyVocab.grouped(hands)
	out.left_small = V.FACT_SHORT if options.group else V.FACT_HAND if hands == 1 else V.FACT_HANDS
	out.right_small = trouble.worst.name if options.group else ""
	out.action.press = Press.WORKS if options.group else Press.PLACES
	out.action.kind_id = trouble.kind_id
	out.action.branch = trouble.place.branch
	out.action.places = trouble.lost


static func _stalled_heading(out: Heading, trouble: Trouble.Trouble, options: Options) -> void:
	var place := trouble.place
	var total := Reads.work_count(trouble.lost)
	out.name = V.BUILDS_NAME if total > 1 else kind_name(place.kind_id, options)
	out.status = V.NOBODY_BUILDING
	out.fraction = clampf(place.build_fraction, 0.0, 1.0)
	var percent := V.PERCENT % roundi(place.build_fraction * HudStorageVocab.PERCENT_SCALE)
	if options.group or total > 1:
		out.left_big = HudArmyVocab.grouped(total)
		out.left_small = V.FACT_BUILD if total == 1 else V.FACT_BUILDS
		out.right_small = trouble.worst.name if options.group else ""
	else:
		out.left_big = percent
		out.left_small = V.FACT_BUILT
		out.right_small = where_text(place)
	_aim_at_works(out.action, trouble, total, LIST_STALLED)


static func _order_heading(out: Heading, trouble: Trouble.Trouble, options: Options) -> void:
	var order := trouble.order
	var worst := trouble.worst
	out.name = HudOrdersVocab.order_name(order.kind)
	if order.limit == HudOrdersVocab.LIMIT_KIT and order.limit_item != "":
		var count := order.limit_count if order.limit_count > 0 else order.short_hands
		out.status = V.SHORT_ITEMS % [HudArmyVocab.grouped(count), item_name(order.limit_item, options)]
	else:
		out.status = hands_short_text(order.short_hands)
	var out_of_reach := order.limit != HudOrdersVocab.LIMIT_KIT \
		and HudOrdersVocab.hands_out_of_reach(order.short_hands, order.working)
	out.fraction = clampf(order.on_hand / float(order.goal), 0.0, 1.0) if order.goal > 0 else 0.0
	var several := 0
	var short := 0
	var working := 0
	var on_hand := 0.0
	var goal := 0
	for band: Reads.Band in trouble.matched:
		for each: Reads.Order in band.orders:
			if each.is_short():
				several += 1
				short += each.short_hands
				working += each.working
				on_hand += each.on_hand
				goal += each.goal
	if options.group:
		out_of_reach = order.limit != HudOrdersVocab.LIMIT_KIT and HudOrdersVocab.hands_out_of_reach(short, working)
	if out_of_reach:
		out.status = HudOrdersVocab.OUT_OF_REACH
	if out_of_reach and options.group:
		out.left_big = figure_text(floorf(on_hand))
		out.left_small = V.FACT_OF % HudArmyVocab.grouped(goal)
		out.right_small = worst.name
	elif options.group:
		out.left_big = HudArmyVocab.grouped(short)
		out.left_small = V.FACT_SHORT
		out.right_small = worst.name
	else:
		out.left_big = figure_text(floorf(order.on_hand))
		out.left_small = V.FACT_OF % HudArmyVocab.grouped(order.goal)
		if order.take >= SourceForecast.FOOD_FLOW_MIN:
			out.right_big = V.GAIN % [figure_text(order.take), ""]
			out.right_big = out.right_big.strip_edges()
			out.right_small = order.kind
	# A press lists every short order where there is more than the one named.
	if options.group or several > 1:
		out.action.press = Press.WORKS
		out.action.kind_id = LIST_SHORT_ORDERS
	else:
		out.action.press = Press.ORDER
		out.action.order_kind = order.kind


static func _hands_heading(out: Heading, trouble: Trouble.Trouble, options: Options,
		bands: Array[Reads.Band]) -> void:
	var worst := trouble.worst
	out.name = V.HANDS_NAME
	out.status = V.STATUS_HANDS_FREE
	out.fraction = clampf(float(worst.idle) / float(maxi(worst.working_age, 1)), 0.0, 1.0)
	var idle := 0
	var places: Dictionary = {}
	var with_idle: Array[int] = []
	for band: Reads.Band in bands:
		idle += band.idle
		for place: Reads.Place in band.free:
			places[place.work_key()] = true
		if band.idle > 0:
			with_idle.append(band.entity)
	# The free hands once, as the page's header counts them; beside them, where they could go.
	out.left_big = HudArmyVocab.grouped(idle)
	out.left_small = V.FACT_FREE
	if not places.is_empty():
		out.right_small = P.FREE_COUNT_ONE if places.size() == 1 \
			else P.FREE_COUNT_MANY % HudArmyVocab.grouped(places.size())
	out.action.press = Press.HANDS
	out.action.bands = with_idle
