class_name LeaderRules
extends RefCounted

## **THE LEADER SCREENS' PURE RULES** (#956): the places a leader can lead, who is at home where, the
## orderings and groups of the picker, the assign panel and the Leaders tab, and the choices for filling a
## post left behind. Everything is `static` over plain Dictionaries (the decoder's `leaders` rows and the
## player's cohorts), so a harness asserts it without a scene. The rules mirror the sim's
## `assign_leader` (`.claude/rules/core_sim/leadership.md`).
##
## **A PLACE** is `{key, kind, id, name, parent, leader, acting, turns, earned, practice, need, title,
## city_id, band, members}`: `key` is `b:<band_id>` or `t:<tribe_id>` (a city IS its tribe's post), `parent`
## the key of the tribe / city a band is in (`""` for none).

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")
const BAND_KEY_FORMAT := "b:%d"
const TRIBE_KEY_FORMAT := "t:%d"
const CITY_KEY_FORMAT := "c:%d"
const UNIT_KEY_FORMAT := "u:%d"

static func band_key(band_id: int) -> String:
	return BAND_KEY_FORMAT % band_id

static func tribe_key(tribe_id: int) -> String:
	return TRIBE_KEY_FORMAT % tribe_id

static func unit_key(unit_id: int) -> String:
	return UNIT_KEY_FORMAT % unit_id

## A place per unit of the army that may hold a leader: every unit but the people's box and a war party.
static func unit_places(units: Array, camp_hexes: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var by_id := ArmyTree.index(units)
	for unit in units:
		var entry: Dictionary = unit
		if ArmyTree.is_root(entry) or ArmyTree.is_war_party(entry):
			continue
		var parent := int(entry.get(HudArmyVocab.UNIT_PARENT_KEY, HudArmyVocab.NO_UNIT))
		var parent_unit: Dictionary = by_id.get(parent, {})
		var id := ArmyTree.id_of(entry)
		out.append({"key": unit_key(id), "kind": V.TYPE_UNIT, "id": id,
			"name": String(entry.get(HudArmyVocab.UNIT_NAME_KEY, "")),
			"parent": "" if parent_unit.is_empty() or ArmyTree.is_root(parent_unit) else unit_key(parent),
			"leader": ArmyLeadership.leader_id(entry), "off_camp": ArmyLeadership.is_off_camp(entry, camp_hexes),
			"acting": false, "turns": 0, "earned": true,
			"practice": 0.0, "need": 0.0, "title": "", "city_id": HudTribeVocab.NO_CITY, "band": {}, "members": 1,
			"level": int(entry.get(HudArmyVocab.UNIT_LEVEL_KEY, 0)),
			"level_word": String(entry.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, "")), "unit": entry,
			"tribe": int(entry.get(HudArmyVocab.UNIT_TRIBE_KEY, HudTribeVocab.NO_TRIBE))
				if bool(entry.get(HudArmyVocab.UNIT_HAS_TRIBE_KEY, false)) else HudTribeVocab.NO_TRIBE})
	return out

## Every place of the player's people, in the tree's order: each city, then each tribe (each followed by its
## bands), then each band in neither. `bands` are the player's resident cohorts.
static func build_places(bands: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for unit in TribeRoster.faction_units(bands):
		var kind := String(unit[TribeRoster.SUBJECT_KIND])
		var members: Array = unit[TribeRoster.SUBJECT_MEMBERS]
		if members.is_empty():
			continue
		if kind == TribeRoster.SUBJECT_BAND:
			out.append(_band_place(members[0], ""))
			continue
		var first: Dictionary = members[0]
		var tribe_id := TribeRoster.tribe_id_of(first)
		var parent := tribe_key(tribe_id) if tribe_id != HudTribeVocab.NO_TRIBE else ""
		if parent != "":
			out.append(_government_place(unit, first, parent))
		for band in members:
			out.append(_band_place(band, parent))
	return out

static func _government_place(unit: Dictionary, first: Dictionary, key: String) -> Dictionary:
	var is_city := String(unit[TribeRoster.SUBJECT_KIND]) == TribeRoster.SUBJECT_CITY
	var council := int(first.get(V.KEY_TRIBE_LEADER_KIND, 0)) == HudFormat.TRIBE_LEADER_COUNCIL
	var title := V.TITLE_CHIEFS_COUNCIL if council else V.TITLE_PARAMOUNT
	if is_city:
		title = V.TITLE_CITY_ASSEMBLY \
			if int(first.get(HudTribeVocab.KEY_CITY_MAYOR_KIND, 0)) == HudTribeVocab.MAYOR_KIND_ASSEMBLY \
			else V.TITLE_MAYOR
	return {"key": key, "kind": V.TYPE_CITY if is_city else V.TYPE_TRIBE,
		"id": TribeRoster.tribe_id_of(first), "name": String(unit[TribeRoster.SUBJECT_NAME]), "parent": "",
		"leader": int(first.get(V.KEY_TRIBE_LEADER_ID, V.NO_LEADER)),
		"acting": bool(first.get(V.KEY_TRIBE_LEADER_ACTING, false)),
		"turns": int(first.get(V.KEY_TRIBE_LEADER_TURNS, 0)), "earned": true,
		"practice": float(first.get(V.KEY_TRIBE_PRACTICE, 0.0)),
		"need": float(first.get(V.KEY_TRIBE_THRESHOLD, 0.0)), "title": title,
		"city_id": TribeRoster.city_id_of(first) if is_city else HudTribeVocab.NO_CITY, "band": first,
		"members": (unit[TribeRoster.SUBJECT_MEMBERS] as Array).size()}

static func _band_place(band: Dictionary, parent: String) -> Dictionary:
	var council := int(band.get("leader_kind", HudFormat.LEADER_KIND_NONE)) == HudFormat.LEADER_KIND_ELDER_COUNCIL
	var ward := TribeRoster.is_ward(band)
	var title := V.TITLE_CHIEF
	if ward:
		title = V.TITLE_WARD_COUNCIL if council else V.TITLE_ALDERMAN
		if is_seat(band):
			title = V.TITLE_CITY_ASSEMBLY if council else V.TITLE_MAYOR
	elif council:
		title = V.TITLE_ELDERS
	return {"key": band_key(int(band.get("band_id", -1))), "kind": V.TYPE_BAND,
		"id": int(band.get("band_id", -1)), "name": TribeRoster.qualified_band_name(band), "parent": parent,
		"leader": int(band.get(V.KEY_LEADER_ID, V.NO_LEADER)), "acting": false, "turns": 0,
		"earned": int(band.get(V.KEY_LEADERS_EARNED, 0)) > 0,
		"practice": float(band.get(V.KEY_BAND_PRACTICE, 0.0)), "need": float(band.get(V.KEY_BAND_THRESHOLD, 0.0)),
		"title": title, "city_id": TribeRoster.city_id_of(band), "band": band, "members": 1}

## A ward whose leader is the city's head (the Mayor, from their ward). A stand-in is not one.
static func is_seat(band: Dictionary) -> bool:
	return HudFormat.is_seat_ward(band)

static func index_places(places: Array) -> Dictionary:
	var out := {}
	for place in places:
		out[String(place["key"])] = place
	return out

static func index_leaders(leaders: Array) -> Dictionary:
	var out := {}
	for leader in leaders:
		out[int(leader[V.KEY_ID])] = leader
	return out

static func experience(leader: Dictionary) -> int:
	return int(roundf(float(leader.get(V.KEY_EXPERIENCE, 0.0))))

## The leader's experience in one kind (`V.SPECIALTY_*`), 0 when they have none.
static func experience_in(leader: Dictionary, specialty: String) -> float:
	for row in leader.get(V.KEY_EXPERIENCE_BY_KIND, []):
		if String(row[V.KEY_SPECIALTY]) == specialty:
			return float(row[V.KEY_POINTS])
	return 0.0

## What a leader earned as `kind` is weighed by at a post: a Military Leader by all their experience, anyone else
## by experience in that kind, which is what the post would gain.
static func counted_experience(of: Dictionary, kind: String) -> int:
	return experience(of) if kind == V.SPECIALTY_MILITARY else int(roundf(experience_in(of, kind)))

static func is_old(leader: Dictionary) -> bool:
	return String(leader[V.KEY_STAGE]) == V.STAGE_OLD

## `Young Adult`, `Middle Aged` or `Old`.
static func stage_words(leader: Dictionary) -> String:
	var stage := String(leader[V.KEY_STAGE])
	return String(V.STAGE_WORDS.get(stage, stage))

static func max_experience(leaders: Array) -> int:
	var best := 1
	for leader in leaders:
		best = maxi(best, experience(leader))
	return best

## The place key of the post a leader holds, `""` in the pool.
static func held_key(leader: Dictionary) -> String:
	match int(leader.get(V.KEY_POST_KIND, V.POST_POOL)):
		V.POST_BAND:
			return band_key(int(leader[V.KEY_POST_ID]))
		V.POST_TRIBE:
			return tribe_key(int(leader[V.KEY_POST_ID]))
		V.POST_UNIT:
			return unit_key(int(leader[V.KEY_POST_ID]))
	return ""

## **THE HOME AS THE SCREENS NAME IT**: the home place's own qualified name (`Fen band`, `Greyfen ward`, `Velmar
## City`), else the wire's bare `home_name` qualified by its kind. `""` for a leader with no home name.
static func home_label(leader: Dictionary, places: Array, by_key: Dictionary) -> String:
	var bare := String(leader.get(V.KEY_HOME_NAME, ""))
	if bare == "":
		return ""
	var home: Dictionary = by_key.get(home_key(leader, places), {})
	if not home.is_empty():
		return String(home["name"])
	match int(leader.get(V.KEY_HOME_KIND, V.HOME_BAND)):
		V.HOME_CITY:
			return TribeRoster.city_title(bare)
		V.HOME_BAND:
			return TribeRoster.qualified_band_name({"name": bare})
	return bare

## The place key of the leader's home.
static func home_key(leader: Dictionary, places: Array) -> String:
	var id := int(leader.get(V.KEY_HOME_ID, 0))
	match int(leader.get(V.KEY_HOME_KIND, V.HOME_BAND)):
		V.HOME_TRIBE:
			return tribe_key(id)
		V.HOME_UNIT:
			return unit_key(id)
		V.HOME_CITY:
			for place in places:
				if place["kind"] == V.TYPE_CITY and int(place["city_id"]) == id:
					return String(place["key"])
			return CITY_KEY_FORMAT % id
	return band_key(id)

## **AT HOME**: the home is the place itself, is below it (a band of this tribe / city), or is above it (the
## tribe / city this band is in).
static func at_home(leader: Dictionary, place: Dictionary, places: Array, by_key: Dictionary) -> bool:
	var home := home_key(leader, places)
	if home == String(place["key"]):
		return true
	if place["kind"] == V.TYPE_UNIT:
		return _at_home_in_unit(home, place, by_key)
	# Outside the army, a leader earned in a unit is at home with the tribe its guard serves.
	if int(leader.get(V.KEY_HOME_KIND, V.HOME_BAND)) == V.HOME_UNIT and by_key.has(home):
		home = tribe_key(int((by_key[home] as Dictionary).get("tribe", HudTribeVocab.NO_TRIBE)))
		if home == String(place["key"]):
			return true
	if by_key.has(home) and String((by_key[home] as Dictionary)["parent"]) == String(place["key"]):
		return true
	return String(place["parent"]) != "" and String(place["parent"]) == home

## A unit post is home to a leader earned in that unit, above or below it in its chain, or by the tribe, city or
## band its guard serves.
static func _at_home_in_unit(home: String, place: Dictionary, by_key: Dictionary) -> bool:
	if is_within(home, String(place["key"]), by_key) or is_within(String(place["key"]), home, by_key):
		return true
	var tribe := int(place.get("tribe", HudTribeVocab.NO_TRIBE))
	if tribe == HudTribeVocab.NO_TRIBE or not by_key.has(home):
		return false
	if home == tribe_key(tribe):
		return true
	return String((by_key[home] as Dictionary)["parent"]) == tribe_key(tribe)

## Is the place `key` `of` or below it?
static func is_within(key: String, of: String, by_key: Dictionary) -> bool:
	var cursor := key
	var guard := by_key.size()
	while guard >= 0 and cursor != "":
		if cursor == of:
			return true
		cursor = String((by_key.get(cursor, {}) as Dictionary).get("parent", ""))
		guard -= 1
	return false

## Most experienced first, ties to the lower id.
static func by_experience(a: Dictionary, b: Dictionary) -> bool:
	var exp_a := experience(a)
	var exp_b := experience(b)
	if exp_a == exp_b:
		return int(a[V.KEY_ID]) < int(b[V.KEY_ID])
	return exp_a > exp_b

static func pool(leaders: Array) -> Array:
	var out := leaders.filter(func(l): return held_key(l) == "")
	out.sort_custom(by_experience)
	return out

## What `leader` would give at `place`: the sim's figure for their own kind, the at-home one where they are at home.
## A Military Leader gives a band, tribe or city nothing.
static func worth(leader: Dictionary, place: Dictionary, places: Array, by_key: Dictionary) -> float:
	var figure: String = V.KEY_HELP_AT_HOME if at_home(leader, place, places, by_key) else V.KEY_HELP
	for row in leader.get(V.KEY_EXPERIENCE_BY_KIND, []):
		if String(row[V.KEY_SPECIALTY]) == String(leader[V.KEY_SPECIALTY]):
			return float(row[figure])
	return 0.0

## Best at `place` first, ties by experience.
static func _order_for(list: Array, place: Dictionary, places: Array, by_key: Dictionary) -> Array:
	var out := list.duplicate()
	out.sort_custom(func(a, b) -> bool:
		var worth_a := worth(a, place, places, by_key)
		var worth_b := worth(b, place, places, by_key)
		if is_equal_approx(worth_a, worth_b):
			return by_experience(a, b)
		return worth_a > worth_b)
	return out

## The leaders the picker for `place` offers: everyone, less the settled holder.
static func pick_candidates(place: Dictionary, leaders: Array) -> Array:
	if bool(place["acting"]):
		return leaders.duplicate()
	return leaders.filter(func(l): return int(l[V.KEY_ID]) != int(place["leader"]))

## Military first, then by experience: the order of a unit's picker.
static func by_military(a: Dictionary, b: Dictionary) -> bool:
	var ma := String(a[V.KEY_SPECIALTY]) == V.SPECIALTY_MILITARY
	if ma != (String(b[V.KEY_SPECIALTY]) == V.SPECIALTY_MILITARY):
		return ma
	return by_experience(a, b)

## A headquarters' order: the most units handled, then the longest command range, then `by_military`.
static func by_command(a: Dictionary, b: Dictionary) -> bool:
	for key in [V.KEY_ARMY_UNITS, V.KEY_ARMY_RANGE]:
		var mine := int((a.get(V.KEY_ARMY, {}) as Dictionary).get(key, 0))
		var theirs := int((b.get(V.KEY_ARMY, {}) as Dictionary).get(key, 0))
		if mine != theirs:
			return mine > theirs
	return by_military(a, b)

## The order leaders are offered in for a unit's post.
static func unit_order(place: Dictionary) -> Callable:
	return by_command if ArmyLeadership.has_hq(place.get("unit", {})) else by_military

## A band's fill, in the order the sim fills one: the most Civic experience, then in all.
static func by_organising(a: Dictionary, b: Dictionary) -> bool:
	var org_a := experience_in(a, V.SPECIALTY_CIVIC)
	var org_b := experience_in(b, V.SPECIALTY_CIVIC)
	if is_equal_approx(org_a, org_b):
		return by_experience(a, b)
	return org_a > org_b

## A unit's picker: one `together` group when only those on its hex can take it, else IN THE POOL / LEADING ITS UNITS / LEADING ELSEWHERE.
static func unit_pick_groups(place: Dictionary, shown: Array, places: Array, together: String = "") -> Array:
	var by_key := index_places(places)
	var free: Array = []
	var under: Array = []
	var other: Array = []
	for leader in shown:
		var held := held_key(leader)
		if held == "":
			free.append(leader)
		elif is_within(held, String(place["key"]), by_key):
			under.append(leader)
		else:
			other.append(leader)
	var groups := [[together, shown.duplicate()]] if together != "" \
		else [[V.PICK_GROUP_POOL, free], [V.PICK_GROUP_UNITS, under], [V.PICK_GROUP_ELSEWHERE, other]]
	var out: Array = []
	for group in groups:
		var rows: Array = group[1]
		if rows.is_empty():
			continue
		rows.sort_custom(unit_order(place))
		out.append({"label": group[0], "rows": rows})
	return out

## `[{label, rows}]`: IN THE POOL, LEADING ITS BANDS / WARDS, LEADING ELSEWHERE; empty groups left out.
static func pick_groups(place: Dictionary, shown: Array, places: Array) -> Array:
	var by_key := index_places(places)
	var own: Array = []
	var free: Array = []
	var other: Array = []
	for leader in shown:
		var held := held_key(leader)
		if held == "":
			free.append(leader)
		elif is_within(held, String(place["key"]), by_key):
			own.append(leader)
		else:
			other.append(leader)
	var own_label := V.PICK_GROUP_WARDS if place["kind"] == V.TYPE_CITY else V.PICK_GROUP_BANDS
	var out: Array = []
	for group in [[V.PICK_GROUP_POOL, free], [own_label, own], [V.PICK_GROUP_ELSEWHERE, other]]:
		if not (group[1] as Array).is_empty():
			out.append({"label": group[0], "rows": _order_for(group[1], place, places, by_key)})
	return out

## **THE POST LEFT BEHIND**: `{from, list, nobody}` when `leader` leads a band or a unit other than `target`, else
## `{}`. `list` is every leader the command may name as `fill` - the pool, plus the target's settled holder, who is in
## the pool once displaced - best first. A BAND post is always filled (an empty list means the sim raises someone
## new); a UNIT post may stay empty (`nobody`), and one away from home can only do that.
static func fill_choices(target: Dictionary, leader: Dictionary, leaders: Array, places: Array) -> Dictionary:
	var held := held_key(leader)
	var by_key := index_places(places)
	if held == "" or held == String(target["key"]) or not by_key.has(held):
		return {}
	var from: Dictionary = by_key[held]
	var is_unit: bool = from["kind"] == V.TYPE_UNIT
	if not is_unit and from["kind"] != V.TYPE_BAND:
		return {}
	var list := pool(leaders)
	if int(target["leader"]) != V.NO_LEADER and not bool(target["acting"]):
		for other in leaders:
			if int(other[V.KEY_ID]) == int(target["leader"]) and int(other[V.KEY_ID]) != int(leader[V.KEY_ID]):
				list.append(other)
	list.sort_custom(unit_order(from) if is_unit else by_organising)
	var away := is_unit and (ArmyLeadership.is_marching(from["unit"]) or ArmyLeadership.is_walking(from["unit"])
		or bool(from["off_camp"]))
	if away:
		list = []
	return {"from": from, "list": list, "nobody": is_unit, "away": away}

## The fill the strip shows chosen: the player's pick while it is still offered, else (a unit) nobody, or (a band)
## the best, else someone new.
static func fill_of(choices: Dictionary, picked: int) -> int:
	var list: Array = choices.get("list", [])
	for leader in list:
		if int(leader[V.KEY_ID]) == picked:
			return picked
	if bool(choices.get("nobody", false)):
		return V.FILL_NOBODY
	return int(list[0][V.KEY_ID]) if not list.is_empty() else V.FILL_NEW

## The places `leader` can be sent to: every one but the post they hold.
static func assignable(leader: Dictionary, places: Array) -> Array:
	var held := held_key(leader)
	return places.filter(func(p): return String(p["key"]) != held)

## Whether the command would accept this place: a band must have earned a leader.
static func pickable(place: Dictionary) -> bool:
	return place["kind"] != V.TYPE_BAND or (bool(place["earned"]) and int(place["leader"]) != V.NO_LEADER)

## Every post a stand-in holds open, the stand-in's own included: choosing them settles it.
static func needs_leader(places: Array) -> Array:
	return places.filter(func(p): return bool(p["acting"]))

## **WHERE THEY WOULD HELP MOST**: settled posts whose holder is less experienced, at home first, then the
## least experienced holder (`counted_experience`); `HELP_MOST_COUNT` of them.
static func help_most(leader: Dictionary, places: Array, leaders_by_id: Dictionary, all_places: Array) -> Array:
	var by_key := index_places(all_places)
	var kind := String(leader[V.KEY_SPECIALTY])
	var military := kind == V.SPECIALTY_MILITARY
	var mine := counted_experience(leader, kind)
	# A Military Leader is offered units first (empty posts, biggest first), anyone else the bands and governments.
	var out := places.filter(func(p):
		if p["kind"] == V.TYPE_UNIT:
			if not military or bool(p["off_camp"]) or ArmyLeadership.is_marching(p["unit"]) \
					or ArmyLeadership.is_walking(p["unit"]):
				return false
			if int(p["leader"]) == V.NO_LEADER:
				return true
		elif military:
			return false
		return pickable(p) and not bool(p["acting"]) and leaders_by_id.has(int(p["leader"])) \
			and mine > counted_experience(leaders_by_id[int(p["leader"])], kind))
	out.sort_custom(func(a, b) -> bool:
		var empty_a := int(a["leader"]) == V.NO_LEADER
		if empty_a != (int(b["leader"]) == V.NO_LEADER):
			return empty_a
		if empty_a and int(a["level"]) != int(b["level"]):
			return int(a["level"]) > int(b["level"])
		if empty_a:
			return String(a["key"]) < String(b["key"])
		var home_a := at_home(leader, a, all_places, by_key)
		if home_a != at_home(leader, b, all_places, by_key):
			return home_a
		var exp_a := counted_experience(leaders_by_id[int(a["leader"])], kind)
		var exp_b := counted_experience(leaders_by_id[int(b["leader"])], kind)
		if exp_a != exp_b:
			return exp_a < exp_b
		return String(a["key"]) < String(b["key"]))
	return out.slice(0, V.HELP_MOST_COUNT)

## The tree's roots (tribes, cities and lone bands), those at home first.
static func roots(leader: Dictionary, places: Array) -> Array:
	var by_key := index_places(places)
	var home: Array = []
	var rest: Array = []
	for place in places:
		if String(place["parent"]) != "" or place["kind"] == V.TYPE_UNIT:
			continue
		(home if at_home(leader, place, places, by_key) else rest).append(place)
	return home + rest

static func children(key: String, places: Array) -> Array:
	return places.filter(func(p): return String(p["parent"]) == key)

## The `· home` set for a leader: the face a leader wears is the city set when they serve in a ward or city.
static func era_for(leader: Dictionary, by_key: Dictionary) -> int:
	var held := held_key(leader)
	if by_key.has(held) and int((by_key[held] as Dictionary)["city_id"]) != HudTribeVocab.NO_CITY:
		return LeaderPortrait.ERA_CITY
	return LeaderPortrait.ERA_EARLY

## `Chief of Pinewold`, or `In the pool`.
static func where(leader: Dictionary, by_key: Dictionary) -> String:
	var held := held_key(leader)
	if not by_key.has(held):
		return V.WHERE_POOL
	var place: Dictionary = by_key[held]
	if place["kind"] == V.TYPE_UNIT:
		return V.LEADS_UNIT_FORMAT % ArmyLeadership.title_of(place["unit"])
	return V.WHERE_POST_FORMAT % [V.cap(String(place["title"])), place["name"]]

## The Leaders tab's two groups over `leaders` matching the kind chip and the search text (name, home or the
## place they lead), most experienced first.
static func tab_groups(leaders: Array, by_key: Dictionary, kind: String, query: String) -> Array:
	var needle := query.strip_edges().to_lower()
	var shown := leaders.filter(func(l):
		if kind != V.TYPE_ALL and String(l[V.KEY_SPECIALTY]) != kind:
			return false
		if needle == "":
			return true
		var held := held_key(l)
		var place_name := String((by_key.get(held, {}) as Dictionary).get("name", ""))
		return String(l[V.KEY_NAME]).to_lower().contains(needle) \
			or String(l[V.KEY_HOME_NAME]).to_lower().contains(needle) \
			or place_name.to_lower().contains(needle))
	shown.sort_custom(by_experience)
	var free := shown.filter(func(l): return held_key(l) == "")
	var busy := shown.filter(func(l): return held_key(l) != "")
	var out: Array = []
	for group in [[V.TAB_GROUP_POOL, free], [V.TAB_GROUP_LEADING, busy]]:
		if not (group[1] as Array).is_empty():
			out.append({"label": group[0], "rows": group[1]})
	return out

## `[{kind, label}]`: `All N`, then one per specialty present.
static func kind_chips(leaders: Array) -> Array:
	var counts := {}
	var order: Array = []
	for leader in leaders:
		var token := String(leader[V.KEY_SPECIALTY])
		if not counts.has(token):
			order.append([token, String(V.SPECIALTY_CHIPS.get(token, leader[V.KEY_SPECIALTY_WORD]))])
		counts[token] = int(counts.get(token, 0)) + 1
	var out: Array = [{"kind": V.TYPE_ALL, "label": V.CHIP_ALL_FORMAT % leaders.size()}]
	for entry in order:
		out.append({"kind": entry[0], "label": V.CHIP_KIND_FORMAT % [entry[1], counts[entry[0]]]})
	return out

## `assign_leader` for `leader` into `target`; `fill` only when the strip offered a real leader.
static func command(faction: int, leader_id: int, target: Dictionary, fill: int) -> Dictionary:
	var payload := {V.CMD_FACTION: faction, V.CMD_LEADER: leader_id}
	var key := V.CMD_TRIBE
	if target["kind"] == V.TYPE_BAND:
		key = V.CMD_BAND
	elif target["kind"] == V.TYPE_UNIT:
		key = V.CMD_UNIT
	payload[key] = int(target["id"])
	if fill > 0:
		payload[V.CMD_FILL] = fill
	return payload

## `assign_leader` taking `leader_id` out of a unit's post.
static func pool_command(faction: int, leader_id: int) -> Dictionary:
	return {V.CMD_FACTION: faction, V.CMD_LEADER: leader_id, V.CMD_POOL: true}
