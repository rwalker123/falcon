class_name MusterBook
extends RefCounted

## **MUSTER POINTS, THE PURE HALF** (`docs/plan_battles.md`, "Muster points"): all-`static` answers over the snapshot's
## `muster_points` (`[{id, name, x, y, is_default}]`) and `muster_walks` (`[{unit, point, turns}]`), and the command
## spelling `Main.format_unit_order` delegates to. `MusterController` holds the state; nothing here does.

## The point with `id`, `{}` when none.
static func point_of(points: Array, id: int) -> Dictionary:
	for row_variant in points:
		var row: Dictionary = row_variant
		if int(row.get(HudMusterVocab.POINT_ID_KEY, HudMusterVocab.NO_POINT)) == id:
			return row
	return {}

## The starred point's id, `NO_POINT` when none is.
static func default_id(points: Array) -> int:
	for row_variant in points:
		var row: Dictionary = row_variant
		if bool(row.get(HudMusterVocab.POINT_DEFAULT_KEY, false)):
			return int(row.get(HudMusterVocab.POINT_ID_KEY, HudMusterVocab.NO_POINT))
	return HudMusterVocab.NO_POINT

## The point on hex (x, y), `{}` when none.
static func point_at(points: Array, tile: Vector2i) -> Dictionary:
	for row_variant in points:
		var row: Dictionary = row_variant
		if int(row.get(HudMusterVocab.POINT_X_KEY, -1)) == tile.x and int(row.get(HudMusterVocab.POINT_Y_KEY, -1)) == tile.y:
			return row
	return {}

static func tile_of(point: Dictionary) -> Vector2i:
	return Vector2i(int(point.get(HudMusterVocab.POINT_X_KEY, 0)), int(point.get(HudMusterVocab.POINT_Y_KEY, 0)))

## `Muster 1`, `Muster 2`...: the first of them no point carries yet.
static func default_name(points: Array) -> String:
	var taken: Dictionary = {}
	for row_variant in points:
		taken[String((row_variant as Dictionary).get(HudMusterVocab.POINT_NAME_KEY, ""))] = true
	var number := 1
	while taken.has(HudMusterVocab.DEFAULT_NAME_FORMAT % number):
		number += 1
	return HudMusterVocab.DEFAULT_NAME_FORMAT % number

## The server's estimate (turns) for `unit` to reach `point`, `-1` when it sent no row.
static func walk_turns(walks: Array, unit: int, point: int) -> int:
	for row_variant in walks:
		var row: Dictionary = row_variant
		if int(row.get(HudMusterVocab.WALK_UNIT_KEY, -1)) == unit and int(row.get(HudMusterVocab.WALK_POINT_KEY, -1)) == point:
			return int(row.get(HudMusterVocab.WALK_TURNS_KEY, 0))
	return -1

## The turns until the last of `unit_ids` stands at `point`; `-1` when none of them has a row.
static func all_there_turns(walks: Array, unit_ids: Array, point: int) -> int:
	var worst := -1
	for id in unit_ids:
		worst = maxi(worst, walk_turns(walks, int(id), point))
	return worst

## Whether one of `unit_ids` could be sent (`ArmyTree.can_attack`, the units the server times) yet has no row to `point`:
## there is no way through.
static func has_no_way(walks: Array, units: Array, unit_ids: Array, point: int) -> bool:
	var by_id := ArmyTree.index(units)
	for id in unit_ids:
		var unit: Dictionary = by_id.get(int(id), {})
		if not unit.is_empty() and ArmyTree.can_attack(units, unit) and walk_turns(walks, int(id), point) < 0:
			return true
	return false

## `All at <point> in N turns`, "" when nobody ticked has a walk to it.
static func arrival_text(point_name: String, turns: int) -> String:
	if turns < 0:
		return ""
	return HudMusterVocab.ARRIVE_FORMAT % [point_name, ArmyStation.turns_text(turns)]

## `Mustering · 2 of 3 in` for a unit gathering at its muster hex, "" for any other.
static func status_text(unit: Dictionary) -> String:
	if String(unit.get(HudArmyVocab.UNIT_STATUS_KEY, "")) != HudMusterVocab.STATUS_MUSTERING:
		return ""
	return HudMusterVocab.STATUS_FORMAT % [int(unit.get(HudMusterVocab.UNIT_IN_KEY, 0)), int(unit.get(HudMusterVocab.UNIT_OF_KEY, 0))]

## Whether any of the viewer's units has a muster hex: the map keeps the outlines up while one does.
static func any_unit_gathering(units: Array) -> bool:
	for unit_variant in units:
		if bool((unit_variant as Dictionary).get(HudMusterVocab.UNIT_HAS_KEY, false)):
			return true
	return false

## The `muster=<x>,<y>` order token for a payload that carries a hex, "" otherwise.
static func order_token(payload: Dictionary) -> String:
	var tile: Variant = payload.get(HudMusterVocab.PAYLOAD_MUSTER, null)
	if not (tile is Vector2i):
		return ""
	return HudMusterVocab.COMMAND_ORDER_FORMAT % [(tile as Vector2i).x, (tile as Vector2i).y]

## The four point verbs as `{line, message}` (what `Main._send_formatted_command` takes), `{}` when the payload is short of
## a field. Unlike a `unit_*` order none of them names a unit.
static func command_of(payload: Dictionary) -> Dictionary:
	var verb := String(payload.get(HudArmyVocab.VERB_KEY, ""))
	var faction := int(payload.get("faction", HudConst.PLAYER_FACTION_ID))
	var head := "%s %d" % [verb, faction]
	var point := int(payload.get(HudMusterVocab.PAYLOAD_POINT, HudMusterVocab.NO_POINT))
	var point_name := String(payload.get(HudArmyVocab.PAYLOAD_NAME, "")).strip_edges()
	match verb:
		HudMusterVocab.VERB_ADD:
			if point_name == "" or not payload.has(HudMusterVocab.PAYLOAD_X) or not payload.has(HudMusterVocab.PAYLOAD_Y):
				return {}
			return {"line": "%s %d %d %s" % [head, int(payload[HudMusterVocab.PAYLOAD_X]), int(payload[HudMusterVocab.PAYLOAD_Y]),
				point_name], "message": HudMusterVocab.MESSAGE_ADD}
		HudMusterVocab.VERB_RENAME:
			if point_name == "" or point == HudMusterVocab.NO_POINT:
				return {}
			return {"line": "%s %d %s" % [head, point, point_name], "message": HudMusterVocab.MESSAGE_RENAME}
		HudMusterVocab.VERB_REMOVE:
			if point == HudMusterVocab.NO_POINT:
				return {}
			return {"line": "%s %d" % [head, point], "message": HudMusterVocab.MESSAGE_REMOVE}
		HudMusterVocab.VERB_DEFAULT:
			var word := str(point) if point != HudMusterVocab.NO_POINT else HudMusterVocab.COMMAND_NONE_WORD
			return {"line": "%s %s" % [head, word], "message": HudMusterVocab.MESSAGE_DEFAULT}
	return {}
