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
## The headline is `HudEventVocab.camp_event_label` (the dock's label too), so the two never disagree; the people is the
## subject of every one. The line under it says what the outcome moved when the goods list cannot.
const LINE_CONQUERED_LOST := "The band and all it holds answer to them now."
const LINE_CONQUERED_GAINED := "The band and all it holds answer to you now."
const LINE_NOTHING_LOST := "They left with nothing."
const LINE_NOTHING_GAINED := "Your soldiers left with nothing."
const HEADING_CARRIED := "Carried off"
const HEADING_BURNED := "Burned"
const HEADING_TOTALS_FORMAT := "%s · %s, %s"
const TOTAL_GOODS_ONE := "1 good"
const TOTAL_GOODS_FORMAT := "%d goods"
const TOTAL_KINDS_ONE := "1 kind"
const TOTAL_KINDS_FORMAT := "%d kinds"

# ---- the panel's look -----------------------------------------------------------------------------------------------
const PANEL_NAME := "CampAftermathPanel"
const PANEL_WIDTH := 480.0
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
const LINE_NODE := "AftermathLine"
const TOTALS_NODE_FORMAT := "AftermathTotals_%d"
const SCROLL_NODE := "AftermathGoods"
const GRID_NODE_FORMAT := "AftermathGrid_%d"
## The goods grid: columns, the width of one cell (name clips inside it), and the most cell-lines the goods area shows before it
## scrolls inside itself, so the card's height is bounded by this and never by the haul.
const GRID_COLUMNS := 3
const CELL_WIDTH := 138.0
const GRID_H_SEPARATION := 6
const GRID_V_SEPARATION := 4
const GOODS_MAX_LINES := 8
const COUNT_MIN_WIDTH := 34.0
const LINE_FONT_SIZE := 13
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
	return HudEventVocab.camp_event_label(kind, side, camp, people)

## The line under the headline: a conquest moves no goods (the whole band changes hands), a withdrawal or an empty raid or
## raze left with nothing; "" when a goods list follows.
static func line_of(kind: String, side: String, has_goods: bool) -> String:
	var gained := side == HudEventVocab.SIDE_GAINED
	if kind == HudEventVocab.KIND_CAMP_CONQUERED:
		return LINE_CONQUERED_GAINED if gained else LINE_CONQUERED_LOST
	if kind == HudEventVocab.KIND_CAMP_WITHDRAWN or not has_goods:
		return LINE_NOTHING_GAINED if gained else LINE_NOTHING_LOST
	return ""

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

static func _plain(count: int, one: String, many_format: String) -> String:
	return one if count == 1 else many_format % count

## Captives and food first, then every other good by count descending, ties by name.
static func _ordered(items: Array, names: Dictionary) -> Array:
	var out := items.duplicate()
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["count"]) != int(b["count"]):
			return int(a["count"]) > int(b["count"])
		return good_name(String(a["id"]), names) < good_name(String(b["id"]), names))
	return out

static func _group(heading: String, tip_format: String, captives: int, food: int, items: Array, names: Dictionary) -> Dictionary:
	var rows: Array = []
	if captives > 0:
		rows.append(_row(GOOD_CAPTIVES, NAME_CAPTIVES_ONE if captives == 1 else NAME_CAPTIVES_MANY, captives, tip_format, MARK_CAPTIVES))
	if food > 0:
		rows.append(_row(GOOD_FOOD, NAME_FOOD, food, tip_format, MARK_FOOD))
	for item in _ordered(items, names):
		var id := String((item as Dictionary)["id"])
		rows.append(_row(id, good_name(id, names), int((item as Dictionary)["count"]), tip_format, _mark_of(id)))
	var goods := 0
	for row in rows:
		goods += int((row as Dictionary)["count"])
	var totals := HEADING_TOTALS_FORMAT % [heading, _plain(goods, TOTAL_GOODS_ONE, TOTAL_GOODS_FORMAT),
		_plain(rows.size(), TOTAL_KINDS_ONE, TOTAL_KINDS_FORMAT)]
	return {"heading": heading, "totals": totals, "rows": rows, "goods": goods}

## **THE PANEL'S MODEL**: `{title, head, line, color, groups: [{heading, totals, rows: [{id, name, count, mark, tip}]}]}`.
## `groups` holds the Carried off group (both sides) and, on a raze, the Burned one; a group with no row is left out.
static func model(kind: String, detail: String, camp: String, people: String, names: Dictionary) -> Dictionary:
	var tokens := parse(detail)
	var side := String(tokens["side"])
	var groups: Array = []
	var moved := _group(HEADING_CARRIED, TIP_CARRIED_FORMAT, int(tokens["captives"]), int(tokens["food"]), tokens["took"], names)
	var burned := _group(HEADING_BURNED, TIP_BURNED_FORMAT, 0, int(tokens["burned_food"]), tokens["burned"], names)
	if not (moved["rows"] as Array).is_empty():
		groups.append(moved)
	if not (burned["rows"] as Array).is_empty():
		groups.append(burned)
	return {"title": TITLE_FORMAT % camp.to_upper(), "head": headline(kind, side, camp, people),
		"line": line_of(kind, side, not groups.is_empty()),
		"color": headline_color(kind, side), "groups": groups,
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

# ---- an army that got away (`army_got_away`) -------------------------------------------------------------------------
# Detail tokens: `status=fell_back|gone unit= enemy_unit= against= fought=0|1 next=home|camp [camp=<band>] x= y=
# enemy_name= unit_name=`; a name's spaces travel as underscores.
const KEY_UNIT := "unit"
const KEY_ENEMY_UNIT := "enemy_unit"
const KEY_STATUS := "status"
const KEY_FOUGHT := "fought"
const KEY_NEXT := "next"
const KEY_CAMP := "camp"
const KEY_ENEMY_NAME := "enemy_name"
const KEY_UNIT_NAME := "unit_name"
const STATUS_GONE := "gone"
const NEXT_CAMP := "camp"
## `camp` of a unit that goes home (band id 0 is a real band).
const NO_CAMP := -1
const NAME_SPACE := "_"
const ESCAPE_FELL_BACK := "They fell back."
const ESCAPE_GONE := "They are gone."
const ESCAPE_NO_FIGHT := " No fight."
const ESCAPE_HOME_ONE_FORMAT := "%s is heading home."
const ESCAPE_HOME_MANY_FORMAT := "Your %d units are heading home."
const ESCAPE_CAMP_ONE_FORMAT := "%s goes on to %s."
const ESCAPE_CAMP_MANY_FORMAT := "Your %d units go on to %s."
const ESCAPE_CAMP_UNNAMED := "their camp"
const ESCAPE_ROW_FELL_BACK := "%s fell back."
const ESCAPE_ROW_GONE := "%s is gone."
const SENTENCE_JOIN := " "

## The tokens of one `army_got_away` row: `{unit, enemy_unit, gone, fought, camp, enemy_name, unit_name}`; `camp` is
## `NO_CAMP` for a unit that goes home.
static func parse_escape(detail: String) -> Dictionary:
	var to_camp := HudEventVocab.detail_token(detail, KEY_NEXT) == NEXT_CAMP
	return {
		"unit": _int_token(detail, KEY_UNIT), "enemy_unit": _int_token(detail, KEY_ENEMY_UNIT),
		"gone": HudEventVocab.detail_token(detail, KEY_STATUS) == STATUS_GONE,
		"fought": _int_token(detail, KEY_FOUGHT) != 0,
		"camp": _int_token(detail, KEY_CAMP) if to_camp else NO_CAMP,
		"enemy_name": HudEventVocab.detail_token(detail, KEY_ENEMY_NAME).replace(NAME_SPACE, SENTENCE_JOIN),
		"unit_name": HudEventVocab.detail_token(detail, KEY_UNIT_NAME).replace(NAME_SPACE, SENTENCE_JOIN),
	}

## `They fell back. No fight.`; without the last two words when a battle was fought on the way.
static func escape_head(tokens: Dictionary) -> String:
	var head := ESCAPE_GONE if bool(tokens["gone"]) else ESCAPE_FELL_BACK
	return head if bool(tokens["fought"]) else head + ESCAPE_NO_FIGHT

## The dock row's label: the panel's headline with the army as its subject.
static func escape_label(detail: String) -> String:
	var tokens := parse_escape(detail)
	var label := (ESCAPE_ROW_GONE if bool(tokens["gone"]) else ESCAPE_ROW_FELL_BACK) % tokens["enemy_name"]
	return label if bool(tokens["fought"]) else label + ESCAPE_NO_FIGHT

## What the units that were after it do now: those going home in one sentence, those going on to a camp in another.
## `chasers` are `parse_escape` rows, `camp_label` a `(band id) -> String`.
static func escape_line(chasers: Array, camp_label: Callable) -> String:
	var home: Array = []
	var by_camp: Dictionary = {}
	for chaser_variant in chasers:
		var chaser: Dictionary = chaser_variant
		var camp := int(chaser["camp"])
		if camp == NO_CAMP:
			home.append(chaser)
		else:
			by_camp[camp] = by_camp.get(camp, []) + [chaser]
	var parts: Array[String] = []
	if home.size() == 1:
		parts.append(ESCAPE_HOME_ONE_FORMAT % home[0]["unit_name"])
	elif not home.is_empty():
		parts.append(ESCAPE_HOME_MANY_FORMAT % home.size())
	for camp in by_camp:
		var going: Array = by_camp[camp]
		var label := String(camp_label.call(int(camp)))
		if label == "":
			label = ESCAPE_CAMP_UNNAMED
		parts.append(ESCAPE_CAMP_ONE_FORMAT % [going[0]["unit_name"], label] if going.size() == 1
			else ESCAPE_CAMP_MANY_FORMAT % [going.size(), label])
	return SENTENCE_JOIN.join(parts)

## The result panel's model for an army that got away, in `model`'s shape with no goods.
static func escape_model(chasers: Array, camp_label: Callable) -> Dictionary:
	var first: Dictionary = chasers[0]
	var enemy := String(first["enemy_name"])
	return {"title": enemy.to_upper(), "head": escape_head(first), "line": escape_line(chasers, camp_label),
		"color": HudStyle.INK, "groups": [], "surface_title": HudStageVocab.TITLE_ESCAPE_FORMAT % enemy}
