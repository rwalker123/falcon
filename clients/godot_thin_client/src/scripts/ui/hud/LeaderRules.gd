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

static func band_key(band_id: int) -> String:
	return BAND_KEY_FORMAT % band_id

static func tribe_key(tribe_id: int) -> String:
	return TRIBE_KEY_FORMAT % tribe_id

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
		"id": int(band.get("band_id", -1)), "name": HudFormat.band_name(band), "parent": parent,
		"leader": int(band.get(V.KEY_LEADER_ID, V.NO_LEADER)), "acting": false, "turns": 0,
		"earned": int(band.get(V.KEY_LEADERS_EARNED, 0)) > 0,
		"practice": float(band.get(V.KEY_BAND_PRACTICE, 0.0)), "need": float(band.get(V.KEY_BAND_THRESHOLD, 0.0)),
		"title": title, "city_id": TribeRoster.city_id_of(band), "band": band, "members": 1}

## A ward whose leader is the city's head (the Mayor, acting for the city from their ward).
static func is_seat(band: Dictionary) -> bool:
	var mayor := String(band.get(HudTribeVocab.KEY_CITY_MAYOR_NAME, "")).strip_edges()
	return mayor != "" and String(band.get("leader_name", "")).strip_edges() == mayor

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
	return ""

## The place key of the leader's home.
static func home_key(leader: Dictionary, places: Array) -> String:
	var id := int(leader.get(V.KEY_HOME_ID, 0))
	match int(leader.get(V.KEY_HOME_KIND, V.HOME_BAND)):
		V.HOME_TRIBE:
			return tribe_key(id)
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
	if by_key.has(home) and String((by_key[home] as Dictionary)["parent"]) == String(place["key"]):
		return true
	return String(place["parent"]) != "" and String(place["parent"]) == home

## Is the place `key` `of` or below it?
static func is_within(key: String, of: String, by_key: Dictionary) -> bool:
	return key == of or (by_key.has(key) and String((by_key[key] as Dictionary)["parent"]) == of)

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

## At home first, then by experience.
static func _order_for(list: Array, place: Dictionary, places: Array, by_key: Dictionary) -> Array:
	var out := list.duplicate()
	out.sort_custom(func(a, b) -> bool:
		var home_a := at_home(a, place, places, by_key)
		if home_a != at_home(b, place, places, by_key):
			return home_a
		return by_experience(a, b))
	return out

## The leaders the picker for `place` offers: everyone, less the settled holder.
static func pick_candidates(place: Dictionary, leaders: Array) -> Array:
	if bool(place["acting"]):
		return leaders.duplicate()
	return leaders.filter(func(l): return int(l[V.KEY_ID]) != int(place["leader"]))

## `[{label, rows}]`: LEADING ITS BANDS / WARDS, IN THE POOL, LEADING ELSEWHERE; empty groups left out.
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
	for group in [[own_label, own], [V.PICK_GROUP_POOL, free], [V.PICK_GROUP_ELSEWHERE, other]]:
		if not (group[1] as Array).is_empty():
			out.append({"label": group[0], "rows": _order_for(group[1], place, places, by_key)})
	return out

## The picker's opening choice: the acting leader, else the best free leader at home, else the best free one.
static func default_pick(place: Dictionary, leaders: Array, places: Array) -> int:
	if bool(place["acting"]):
		return int(place["leader"])
	var by_key := index_places(places)
	var free := pool(leaders)
	for leader in free:
		if at_home(leader, place, places, by_key):
			return int(leader[V.KEY_ID])
	return int(free[0][V.KEY_ID]) if not free.is_empty() else V.NO_LEADER

## **THE BAND POST LEFT BEHIND**: `{from, list}` when `leader` leads a band other than `target`, else `{}`.
## `list` is every leader the command may name as `fill` - the pool, plus the target's settled holder, who is
## in the pool once displaced - best first. An empty list means the sim raises someone new.
static func fill_choices(target: Dictionary, leader: Dictionary, leaders: Array, places: Array) -> Dictionary:
	var held := held_key(leader)
	var by_key := index_places(places)
	if held == "" or held == String(target["key"]) or not by_key.has(held) \
			or (by_key[held] as Dictionary)["kind"] != V.TYPE_BAND:
		return {}
	var list := pool(leaders)
	if int(target["leader"]) != V.NO_LEADER and not bool(target["acting"]):
		for other in leaders:
			if int(other[V.KEY_ID]) == int(target["leader"]) and int(other[V.KEY_ID]) != int(leader[V.KEY_ID]):
				list.append(other)
	list.sort_custom(by_experience)
	return {"from": by_key[held], "list": list}

## The fill the strip shows chosen: the player's pick while it is still offered, else the best, else new.
static func fill_of(choices: Dictionary, picked: int) -> int:
	var list: Array = choices.get("list", [])
	for leader in list:
		if int(leader[V.KEY_ID]) == picked:
			return picked
	return int(list[0][V.KEY_ID]) if not list.is_empty() else V.FILL_NEW

## The places `leader` can be sent to: every one but the post they hold.
static func assignable(leader: Dictionary, places: Array) -> Array:
	var held := held_key(leader)
	return places.filter(func(p): return String(p["key"]) != held)

## Whether the command would accept this place: a band must have earned a leader.
static func pickable(place: Dictionary) -> bool:
	return place["kind"] != V.TYPE_BAND or (bool(place["earned"]) and int(place["leader"]) != V.NO_LEADER)

static func needs_leader(leader: Dictionary, places: Array) -> Array:
	return places.filter(func(p): return bool(p["acting"]) and int(p["leader"]) != int(leader[V.KEY_ID]))

## **WHERE THEY WOULD HELP MOST**: settled posts whose holder is less experienced, at home first, then the
## least experienced holder; `HELP_MOST_COUNT` of them.
static func help_most(leader: Dictionary, places: Array, leaders_by_id: Dictionary, all_places: Array) -> Array:
	var by_key := index_places(all_places)
	var mine := experience(leader)
	var out := places.filter(func(p):
		return pickable(p) and not bool(p["acting"]) and leaders_by_id.has(int(p["leader"])) \
			and mine > experience(leaders_by_id[int(p["leader"])]))
	out.sort_custom(func(a, b) -> bool:
		var home_a := at_home(leader, a, all_places, by_key)
		if home_a != at_home(leader, b, all_places, by_key):
			return home_a
		var exp_a := experience(leaders_by_id[int(a["leader"])])
		var exp_b := experience(leaders_by_id[int(b["leader"])])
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
		if String(place["parent"]) != "":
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
	payload[V.CMD_BAND if target["kind"] == V.TYPE_BAND else V.CMD_TRIBE] = int(target["id"])
	if fill > 0:
		payload[V.CMD_FILL] = fill
	return payload
