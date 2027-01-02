class_name WardsModel
extends RefCounted

## **All wards / All bands, worded**: the sorted and grouped lines and the picked one's foot. Typed data
## out; no nodes, no sizes.

const V = preload("res://src/scripts/ui/hud/hud_wards_vocab.gd")
const W = preload("res://src/scripts/ui/hud/hud_work_list_vocab.gd")
const Reads := preload("res://src/scripts/ui/hud/WardsReads.gd")
const Trouble := preload("res://src/scripts/ui/hud/WorkTrouble.gd")
const Model := preload("res://src/scripts/ui/hud/WorkListModel.gd")


## One heading and the lines under it, held in this order while the view is open.
class Section:
	## Which government and which `Needs most` group; `""` where it has neither.
	var government := ""
	var group := ""
	var entities: Array[int] = []


class Item:
	pass


class Head extends Item:
	var title := ""
	var count := ""
	## The government a `Rename` here renames, `""` for none.
	var rename := ""
	var government := ""


class Line extends Item:
	var entry: Reads.Entry = null
	## The leading thing: a figure (may be `""`) and its words.
	var big := ""
	var words := ""
	var danger := false
	## The food column: a figure (`""` where the lead already says it) and its bar.
	var food := ""
	var food_fraction := 0.0
	var food_danger := false
	## A ward's focus, `""` for none, and why it does nothing now.
	var focus := ""
	var focus_nobody := ""
	var focus_nobody_tip := ""
	var selected := false


class Foot:
	var entity := -1
	var show_focus := false
	var focus := HudTribeVocab.WARD_FOCUS_NONE
	var can_unassign := false


var title := ""
var quiet := ""
## The government the heading's `Rename` renames, `""` for none.
var rename := ""
var sort := V.SORT_NEEDS
var items: Array[Item] = []
var foot: Foot = null


static func key_of(government: Reads.Government) -> String:
	return "%s:%d" % [government.kind, government.id]


## The order the lines stand in: every government's own, sorted by `sort`.
static func order_of(governments: Array[Reads.Government], sort: String) -> Array[Section]:
	var out: Array[Section] = []
	for government: Reads.Government in governments:
		var ranked := _ranked(government.members)
		if sort != V.SORT_NEEDS:
			ranked = _sorted(government.members, sort)
		# A faction listing heads by government, so its groups stay under that one heading.
		var grouped := sort == V.SORT_NEEDS and governments.size() == 1
		var section: Section = null
		for entry: Reads.Entry in ranked:
			var group := group_of(entry) if grouped else ""
			if section == null or section.group != group:
				section = Section.new()
				section.government = key_of(government)
				section.group = group
				out.append(section)
			section.entities.append(entry.entity)
	return out


## `held` with whoever has left taken out and whoever is new put at the end of their own section.
static func keep_order(held: Array[Section], governments: Array[Reads.Government], sort: String) -> Array[Section]:
	var fresh := order_of(governments, sort)
	var present: Dictionary = {}
	for section: Section in fresh:
		for entity: int in section.entities:
			present[entity] = section
	var out: Array[Section] = []
	var placed: Dictionary = {}
	for old: Section in held:
		var kept := Section.new()
		kept.government = old.government
		kept.group = old.group
		for entity: int in old.entities:
			if present.has(entity) and (present[entity] as Section).government == old.government:
				kept.entities.append(entity)
				placed[entity] = true
		if not kept.entities.is_empty():
			out.append(kept)
	for section: Section in fresh:
		for entity: int in section.entities:
			if placed.has(entity):
				continue
			var at := -1
			for index in out.size():
				if out[index].government == section.government and out[index].group == section.group:
					at = index
			if at < 0:
				var made := Section.new()
				made.government = section.government
				made.group = section.group
				out.append(made)
				at = out.size() - 1
			out[at].entities.append(entity)
	return out


static func group_of(entry: Reads.Entry) -> String:
	match entry.trouble.rule:
		Trouble.Rule.FOOD_OUT, Trouble.Rule.FOOD_FALLING:
			return V.GROUP_FOOD
		Trouble.Rule.MORALE:
			return V.GROUP_MORALE
		Trouble.Rule.OUTPUT:
			return V.GROUP_OUTPUT
		Trouble.Rule.PLACE_LOST:
			return V.GROUP_LOST
		Trouble.Rule.ORDER_SHORT:
			return V.GROUP_SHORT
		Trouble.Rule.HANDS_FREE:
			return V.GROUP_HANDS
	return V.GROUP_WELL


## `Needs most`: group by group, inside a group the worst first by `WorkTrouble`'s own order.
static func _ranked(members: Array[Reads.Entry]) -> Array[Reads.Entry]:
	var out: Array[Reads.Entry] = []
	for group: String in V.GROUPS:
		var here: Array[Reads.Entry] = []
		for entry: Reads.Entry in members:
			if group_of(entry) == group:
				here.append(entry)
		if group == V.GROUP_WELL:
			out.append_array(_sorted(here, V.SORT_FOOD))
			continue
		var rules: Array[int] = []
		for entry: Reads.Entry in here:
			if not rules.has(entry.trouble.rule):
				rules.append(entry.trouble.rule)
		rules.sort()
		for rule: int in rules:
			var reads: Array[WorkListReads.Band] = []
			var by_read: Dictionary = {}
			for entry: Reads.Entry in here:
				if entry.trouble.rule == rule:
					reads.append(entry.read)
					by_read[entry.entity] = entry
			for band: WorkListReads.Band in Trouble.of(reads).matched:
				out.append(by_read[band.entity])
	return out


static func _sorted(members: Array[Reads.Entry], sort: String) -> Array[Reads.Entry]:
	var keyed: Array = []
	for index in members.size():
		keyed.append([_sort_key(members[index], sort), index])
	keyed.sort_custom(func(a: Array, b: Array) -> bool:
		return a[0] < b[0] if not is_equal_approx(a[0], b[0]) else a[1] < b[1])
	var out: Array[Reads.Entry] = []
	for pair: Array in keyed:
		out.append(members[int(pair[1])])
	return out


## Lower is listed first.
static func _sort_key(entry: Reads.Entry, sort: String) -> float:
	match sort:
		V.SORT_HANDS:
			return -float(entry.idle)
		V.SORT_MORALE:
			return entry.read.morale
		V.SORT_FOOD:
			# A runway with no end is the longest.
			return entry.read.food.turns if BandFoodStatus.is_limited(entry.read.food.turns) else INF
		V.SORT_WORKING:
			return -float(maxi(entry.working_age - entry.idle, 0))
		V.SORT_PEOPLE:
			return -float(entry.people)
	return 0.0


static func build(governments: Array[Reads.Government], scope: Reads.Scope, order: Array[Section], sort: String,
		selected: int) -> WardsModel:
	var out := WardsModel.new()
	out.sort = sort
	var wards := scope.kind == TribeRoster.SUBJECT_CITY
	out.title = V.TITLE_WARDS if wards else V.TITLE_BANDS
	var people := 0
	var entries: Dictionary = {}
	var by_key: Dictionary = {}
	for government: Reads.Government in governments:
		people += government.people
		by_key[key_of(government)] = government
		for entry: Reads.Entry in government.members:
			entries[entry.entity] = entry
	var several := governments.size() > 1
	var said := V.PEOPLE_ONE if people == 1 else V.PEOPLE_MANY % HudArmyVocab.grouped(people)
	var single: Reads.Government = governments[0] if governments.size() == 1 else null
	if scope.kind != "" and single != null:
		said = V.SUBJECT_PEOPLE % [single.title, said]
		out.rename = key_of(single)
	out.quiet = said
	var headed := ""
	for section: Section in order:
		var government: Reads.Government = by_key.get(section.government)
		if government == null:
			continue
		if (several or (single != null and scope.kind == "" and single.title != "")) and headed != section.government:
			headed = section.government
			var head := Head.new()
			head.government = section.government
			head.title = government.title if government.title != "" else V.LONE_BANDS
			head.count = _counted(government.members.size(), government.kind == TribeRoster.SUBJECT_CITY)
			if government.kind != TribeRoster.SUBJECT_BAND:
				head.rename = section.government
			out.items.append(head)
		if section.group != "":
			var head := Head.new()
			head.title = V.GROUP_TITLES[section.group]
			head.count = _counted(section.entities.size(), wards)
			out.items.append(head)
		for entity: int in section.entities:
			if not entries.has(entity):
				continue
			var line := _line(entries[entity], sort)
			line.selected = entity == selected
			out.items.append(line)
			if line.selected:
				out.foot = _foot(entries[entity])
	return out


static func _counted(count: int, wards: bool) -> String:
	var words: Array = V.COUNT_WARDS if wards else V.COUNT_BANDS
	return String(words[0]) if count == 1 else String(words[1]) % count


static func _line(entry: Reads.Entry, sort: String) -> Line:
	var out := Line.new()
	out.entry = entry
	var rule := entry.trouble.rule
	var heading := entry.heading
	var food := entry.read.food
	out.danger = entry.trouble.is_danger()
	var food_led := rule == Trouble.Rule.FOOD_OUT or rule == Trouble.Rule.FOOD_FALLING
	match rule:
		Trouble.Rule.FOOD_OUT, Trouble.Rule.FOOD_FALLING:
			if rule == Trouble.Rule.FOOD_OUT and (food.hungry or floori(food.turns) < 1):
				out.words = heading.status
			else:
				out.big = Model.turns_text(food.turns)
				out.words = V.OF_FOOD if rule == Trouble.Rule.FOOD_OUT else V.OF_FOOD_FALLING
		Trouble.Rule.MORALE:
			out.big = W.PERCENT % roundi(entry.read.morale * 100.0)
			var trend := heading.status.trim_prefix(W.STATUS_LOW).trim_prefix(", ")
			out.words = V.MORALE if trend == "" else V.MORALE_TREND % trend
		Trouble.Rule.OUTPUT:
			out.big = W.PERCENT % roundi(entry.read.output * 100.0)
			out.words = V.OUTPUT_BELOW
		Trouble.Rule.PLACE_LOST:
			out.words = V.LEAD_NAMED % [heading.name, heading.status]
		Trouble.Rule.ORDER_SHORT:
			out.words = V.LEAD_SHORT % [heading.name, heading.status]
		Trouble.Rule.HANDS_FREE:
			out.big = HudArmyVocab.grouped(entry.idle)
			out.words = V.HANDS_FREE_OF % HudArmyVocab.grouped(entry.working_age)
	if not food_led:
		out.food = V.FOOD_OF % Model.turns_text(food.turns)
	if _lead_sorted(out, entry, sort) and food_led:
		out.food = V.FOOD_OF % Model.turns_text(food.turns)
	if entry.is_ward and entry.focus != HudTribeVocab.WARD_FOCUS_NONE:
		for spec: Dictionary in HudTribeVocab.WARD_FOCUSES:
			if int(spec["focus"]) == entry.focus:
				out.focus = String(spec["label"])
		if entry.spare <= 0:
			out.focus_nobody = String(V.FOCUS_NOBODY_WORDS.get(entry.focus, ""))
			out.focus_nobody_tip = String(HudTribeVocab.WARD_FOCUS_NOBODY_TIPS.get(entry.focus, ""))
	var goal := float(food.goal_turns) if food.goal_turns > 0 else BandFoodStatus.warn_turns()
	out.food_fraction = clampf(food.turns / goal, 0.0, 1.0)
	out.food_danger = food.critical or food.hungry
	return out


## Sorted by people, hands at work or morale, the line leads with that figure. Whether it did.
static func _lead_sorted(out: Line, entry: Reads.Entry, sort: String) -> bool:
	match sort:
		V.SORT_PEOPLE:
			out.big = HudArmyVocab.grouped(entry.people)
			out.words = V.PERSON_LEAD if entry.people == 1 else V.PEOPLE_LEAD
			out.danger = false
		V.SORT_WORKING:
			out.big = HudArmyVocab.grouped(maxi(entry.working_age - entry.idle, 0))
			out.words = V.WORKING_LEAD
			out.danger = false
		V.SORT_MORALE:
			out.big = W.PERCENT % roundi(entry.read.morale * 100.0)
			var trend := entry.heading.status.trim_prefix(W.STATUS_LOW).trim_prefix(", ")
			var low := entry.trouble.rule == Trouble.Rule.MORALE
			out.words = V.MORALE if trend == "" or not low else V.MORALE_TREND % trend
			out.danger = out.danger and low
		_:
			return false
	return true


static func _foot(entry: Reads.Entry) -> Foot:
	var out := Foot.new()
	out.entity = entry.entity
	out.show_focus = entry.is_ward
	out.focus = entry.focus
	out.can_unassign = entry.worked > 0
	return out
