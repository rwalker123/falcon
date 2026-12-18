class_name HudAftermathVocab
extends RefCounted

## **THE AFTER-THE-BATTLE PANEL'S VOCABULARY** (`CampAftermathPanel`, `CampAftermathController`): the camp outcome events
## (`camp_raided` / `camp_razed` / `camp_conquered` / `camp_withdrawn`, two rows each, `side=lost|gained`) as ONE model the
## panel draws and the dock row summarises. Detail tokens: `band= from= to= side= captives=<n> food=<n>
## took=<id>:<n>,<id>:<n> burned_food=<n> burned=<id>:<n>,...`; any may be absent or zero (`burned*` only on a raze, nothing
## but the first four on a withdrawal). All-`static`, pure; names and icons are passed in, never held.

# ---- the detail tokens -------------------------------------------------------------------------------------------
const KEY_BAND := "band"
const KEY_FROM := "from"
const KEY_TO := "to"
const KEY_SIDE := "side"
const KEY_CAPTIVES := "captives"
const KEY_FOOD := "food"
const KEY_TOOK := "took"
const KEY_BURNED_FOOD := "burned_food"
const KEY_BURNED := "burned"
const LIST_SEPARATOR := ","
const PAIR_SEPARATOR := ":"

# ---- the words ---------------------------------------------------------------------------------------------------------
const TITLE_FORMAT := "AFTER THE BATTLE · %s"
## `{camp}` is the band, `{people}` the people that took it.
const HEADLINE_LOST := {
	HudEventVocab.KIND_CAMP_RAIDED: "{camp} was raided",
	HudEventVocab.KIND_CAMP_RAZED: "{camp} was burned",
	HudEventVocab.KIND_CAMP_CONQUERED: "{camp} was taken by {people}",
	HudEventVocab.KIND_CAMP_WITHDRAWN: "They withdrew from {camp}",
}
const HEADLINE_GAINED := {
	HudEventVocab.KIND_CAMP_RAIDED: "You raided {camp}",
	HudEventVocab.KIND_CAMP_RAZED: "You burned {camp}",
	HudEventVocab.KIND_CAMP_CONQUERED: "{camp} answers to you now",
	HudEventVocab.KIND_CAMP_WITHDRAWN: "You withdrew from {camp}",
}
const HEADING_TAKEN := "Taken"
const HEADING_CARRIED := "Carried off"
const HEADING_BURNED := "Burned"
const NOTHING_TAKEN := "Nothing was taken."

# ---- the panel's look -----------------------------------------------------------------------------------------------
const PANEL_NAME := "CampAftermathPanel"
const PANEL_WIDTH := 420.0
const PANEL_PLACEMENT_X := 0.5
const HEADLINE_FONT_SIZE := 20
const HEADING_FONT_SIZE := 11
const ROW_FONT_SIZE := 14
const ROW_ICON_SIZE := 22.0
const ROW_SEPARATION := 8
const GROUP_SEPARATION := 4
const NOTHING_FONT_SIZE := 13
const HEADLINE_NODE := "AftermathHeadline"
const GROUP_NODE_FORMAT := "AftermathGroup_%d"
const ROW_NODE_FORMAT := "AftermathRow_%s"
const NOTHING_NODE := "AftermathNothing"
const COUNT_NODE := "Count"

# ---- the goods ---------------------------------------------------------------------------------------------------------
const GOOD_CAPTIVES := "captives"
const GOOD_FOOD := "food"
const NAME_CAPTIVES_ONE := "Captive"
const NAME_CAPTIVES_MANY := "Captives"
const NAME_FOOD := "Food"
## The marks the three fixed goods wear (`HudSprites`); an item or material wears the mark of its own id when art exists, else the fallback.
const MARK_CAPTIVES := "workers"
const MARK_FOOD := "food"
const MARK_FALLBACK := "kit_fallback"
## A row's hover sentence: the count and the noun, then what happened to them.
const TIP_TAKEN_FORMAT := "%s: %d taken."
const TIP_CARRIED_FORMAT := "%s: %d carried off."
const TIP_BURNED_FORMAT := "%s: %d burned."

# ---- the dock row's short summary -----------------------------------------------------------------------------------
const SUMMARY_LOST_FORMAT := "lost %s"
const SUMMARY_GAINED_FORMAT := "carried off %s"
const SUMMARY_JOIN := ", "
const SUMMARY_FOOD_FORMAT := "%d food"
const SUMMARY_CAPTIVES_ONE := "1 captive"
const SUMMARY_CAPTIVES_FORMAT := "%d captives"
const SUMMARY_GOODS_ONE := "1 good"
const SUMMARY_GOODS_FORMAT := "%d goods"

## `[{id, count}]` out of an `id:n,id:n` token; a malformed entry or a count of 0 is left out.
static func parse_list(token: String) -> Array:
	var out: Array = []
	for entry in token.split(LIST_SEPARATOR, false):
		var pair := String(entry).split(PAIR_SEPARATOR)
		if pair.size() != 2 or not pair[1].is_valid_int() or int(pair[1]) <= 0:
			continue
		out.append({"id": pair[0], "count": int(pair[1])})
	return out

static func _int_token(detail: String, key: String) -> int:
	var value := HudEventVocab.detail_token(detail, key)
	return int(value) if value.is_valid_int() else 0

## The tokens of one camp-event row: `{band, from, to, side, captives, food, took, burned_food, burned}`.
static func parse(detail: String) -> Dictionary:
	var band := HudEventVocab.detail_token(detail, KEY_BAND)
	return {
		"band": int(band) if band.is_valid_int() else HudConst.NO_BAND_ID,
		"from": _int_token(detail, KEY_FROM), "to": _int_token(detail, KEY_TO),
		"side": HudEventVocab.detail_token(detail, KEY_SIDE),
		"captives": _int_token(detail, KEY_CAPTIVES), "food": _int_token(detail, KEY_FOOD),
		"took": parse_list(HudEventVocab.detail_token(detail, KEY_TOOK)),
		"burned_food": _int_token(detail, KEY_BURNED_FOOD),
		"burned": parse_list(HudEventVocab.detail_token(detail, KEY_BURNED)),
	}

static func headline(kind: String, side: String, camp: String, people: String) -> String:
	var table: Dictionary = HEADLINE_GAINED if side == HudEventVocab.SIDE_GAINED else HEADLINE_LOST
	return String(table.get(kind, "")).replace("{camp}", camp).replace("{people}", people)

## The headline's ink: the viewer's loss reads danger, their act healthy, a withdrawal plain.
static func headline_color(kind: String, side: String) -> Color:
	if kind == HudEventVocab.KIND_CAMP_WITHDRAWN:
		return HudStyle.INK
	return HudStyle.HEALTHY if side == HudEventVocab.SIDE_GAINED else HudStyle.DANGER

## An item's or material's name: the client's catalogue name, else the id with its underscores read as words.
static func good_name(id: String, names: Dictionary) -> String:
	var named := String(names.get(id, ""))
	return named if named != "" else HudLoadoutVocab.material_label(id)


static func _mark_of(id: String) -> String:
	if id == GOOD_CAPTIVES:
		return MARK_CAPTIVES
	if id == GOOD_FOOD:
		return MARK_FOOD
	return id if HudSprites.SPRITE_PATHS.has(id) else MARK_FALLBACK

## The hover names the good, then the count (`Spear: 4 carried off.`): no plural is guessed, since `food`, `wood` and `hide`
## are amounts and `spear`, `flint blank` are counted, and the client cannot tell which a material is.
static func _row(id: String, name: String, count: int, tip_format: String, mark: String) -> Dictionary:
	return {"id": id, "name": name, "count": count, "mark": mark, "tip": tip_format % [name, count]}

static func _group(heading: String, tip_format: String, captives: int, food: int, items: Array, names: Dictionary) -> Dictionary:
	var rows: Array = []
	if captives > 0:
		rows.append(_row(GOOD_CAPTIVES, NAME_CAPTIVES_ONE if captives == 1 else NAME_CAPTIVES_MANY, captives, tip_format, MARK_CAPTIVES))
	if food > 0:
		rows.append(_row(GOOD_FOOD, NAME_FOOD, food, tip_format, MARK_FOOD))
	for item in items:
		var id := String((item as Dictionary)["id"])
		rows.append(_row(id, good_name(id, names), int((item as Dictionary)["count"]), tip_format, _mark_of(id)))
	return {"heading": heading, "rows": rows}

## **THE PANEL'S MODEL**: `{title, head, color, groups: [{heading, rows: [{id, name, count, mark, tip}]}], nothing}`.
## `groups` holds the Taken / Carried off group and, on a raze, the Burned one; a group with no row is left out, and `nothing`
## is true when the outcome moved no goods at all (a withdrawal, or a raid that found nothing).
static func model(kind: String, detail: String, camp: String, people: String, names: Dictionary) -> Dictionary:
	var tokens := parse(detail)
	var side := String(tokens["side"])
	var groups: Array = []
	var moved := _group(HEADING_CARRIED if side == HudEventVocab.SIDE_GAINED else HEADING_TAKEN,
		TIP_CARRIED_FORMAT if side == HudEventVocab.SIDE_GAINED else TIP_TAKEN_FORMAT,
		int(tokens["captives"]), int(tokens["food"]), tokens["took"], names)
	var burned := _group(HEADING_BURNED, TIP_BURNED_FORMAT, 0, int(tokens["burned_food"]), tokens["burned"], names)
	if not (moved["rows"] as Array).is_empty():
		groups.append(moved)
	if not (burned["rows"] as Array).is_empty():
		groups.append(burned)
	return {"title": TITLE_FORMAT % camp.to_upper(), "head": headline(kind, side, camp, people),
		"color": headline_color(kind, side), "groups": groups, "nothing": groups.is_empty(),
		"surface_title": HudStageVocab.TITLE_AFTERMATH_FORMAT % camp}

## The dock row's detail: `lost 40 food, 6 goods, 2 captives` / `carried off ...`; "" when nothing moved. The items are
## counted, not named (the dock holds no item catalogue); the panel names each.
static func summary(kind: String, detail: String) -> String:
	if kind == HudEventVocab.KIND_CAMP_WITHDRAWN:
		return ""
	var tokens := parse(detail)
	var parts: Array[String] = []
	if int(tokens["food"]) > 0:
		parts.append(SUMMARY_FOOD_FORMAT % int(tokens["food"]))
	var goods := 0
	for item in tokens["took"]:
		goods += int((item as Dictionary)["count"])
	if goods > 0:
		parts.append(SUMMARY_GOODS_ONE if goods == 1 else SUMMARY_GOODS_FORMAT % goods)
	var captives := int(tokens["captives"])
	if captives > 0:
		parts.append(SUMMARY_CAPTIVES_ONE if captives == 1 else SUMMARY_CAPTIVES_FORMAT % captives)
	if parts.is_empty():
		return ""
	var format := SUMMARY_GAINED_FORMAT if String(tokens["side"]) == HudEventVocab.SIDE_GAINED else SUMMARY_LOST_FORMAT
	return format % SUMMARY_JOIN.join(parts)
