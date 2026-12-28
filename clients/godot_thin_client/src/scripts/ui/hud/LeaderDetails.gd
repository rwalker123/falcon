class_name LeaderDetails
extends RefCounted

## **THE LEADER DETAILS BODY** (#956, `.claude/rules/client/leaders.md`): what `LeaderSheet` shows about one
## leader - the portrait and experience, what they lead and where they were earned, a unit leader's own figure, and
## the buttons their post allows. All-`static`; `world` is `{faction, places, by_key, units, statistics, camps}`. Every figure drawn is
## a wire field.

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")
## Kind, points, what it gives.
const KIND_COLUMNS := 3

## The portrait, the name, the leader's title, and a line per kind of experience: kind, points, and what it
## gives where they lead, in aligned columns.
static func head(leader: Dictionary, world: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.name = V.DETAILS_HEAD_NAME
	row.add_theme_constant_override("separation", V.ROW_GAP)
	var portrait := LeaderPortrait.make(int(world["faction"]), false, false, String(leader[V.KEY_NAME]),
		LeaderRules.era_for(leader, world["by_key"]))
	row.add_child(LeaderSheet._boxed(portrait, V.DETAILS_PORTRAIT))
	var words := LeaderSheet._stack(0.0)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_child(LeaderSheet._clipped(String(leader[V.KEY_NAME]), V.TITLE_FONT_SIZE, HudStyle.INK))
	words.add_child(LeaderSheet.stage_line(String(leader[V.KEY_SPECIALTY_WORD]), leader,
		V.BODY_FONT_SIZE, HudStyle.INK_DIM))
	var grid := GridContainer.new()
	grid.name = V.DETAILS_KINDS_NAME
	grid.columns = KIND_COLUMNS
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid.add_theme_constant_override("h_separation", V.DETAILS_COLUMN_GAP)
	for line in experience_rows(leader, world):
		grid.add_child(LeaderSheet._label(String(line["kind"]), V.BODY_FONT_SIZE, HudStyle.INK_DIM))
		var points := LeaderSheet._label(str(line["points"]), V.BODY_FONT_SIZE, HudStyle.INK)
		points.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		grid.add_child(points)
		grid.add_child(LeaderSheet._label(String(line["gives"]), V.BODY_FONT_SIZE, HudStyle.INK))
	words.add_child(grid)
	var stats := LeaderStatBars.build(leader, world.get("statistics", []))
	if stats != null:
		stats.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		words.add_child(stats)
	row.add_child(words)
	return row

## `[{kind, points, gives}]`: the leader's own kind first, then the wire's order.
static func experience_rows(leader: Dictionary, world: Dictionary) -> Array:
	var own := String(leader[V.KEY_SPECIALTY])
	var first: Array = []
	var rest: Array = []
	for row in leader.get(V.KEY_EXPERIENCE_BY_KIND, []):
		var key := String(row[V.KEY_SPECIALTY])
		(first if key == own else rest).append({
			"kind": String(V.SPECIALTY_CHIPS.get(key, row[V.KEY_SPECIALTY_WORD])),
			"points": int(roundf(float(row[V.KEY_POINTS]))), "gives": gives(leader, row, world)})
	return first + rest

## What one kind of a leader's experience gives where they lead, off the wire: `""` when nothing. A pool leader
## reads what they would give at home; a unit post shows no work figure.
static func gives(leader: Dictionary, row: Dictionary, world: Dictionary) -> String:
	var key := String(row[V.KEY_SPECIALTY])
	if not V.HELP_WORDS.has(key):
		return ""
	var place := post(leader, world)
	if place.is_empty():
		var at_home_share := float(row[V.KEY_HELP_AT_HOME])
		return "" if LeaderBlock.percent(at_home_share) <= 0 \
			else V.HELP_AT_HOME_FORMAT % LeaderBlock.help_words(row, at_home_share)
	if place["kind"] == V.TYPE_UNIT:
		return ""
	var share := 0.0
	if key == V.SPECIALTY_CIVIC:
		var home := LeaderRules.at_home(leader, place, world["places"], world["by_key"])
		share = float(row[V.KEY_HELP_AT_HOME if home else V.KEY_HELP])
	else:
		var source := V.KEY_FROM_BAND_LEADER if place["kind"] == V.TYPE_BAND else V.KEY_FROM_TRIBE_LEADER
		for given in (place["band"] as Dictionary).get(V.KEY_LEADER_HELP, []):
			if String(given[V.KEY_SPECIALTY]) == key:
				share = float(given[source])
	return "" if LeaderBlock.percent(share) <= 0 else LeaderBlock.help_words(row, share)

## The place a leader's post is, `{}` in the pool.
static func post(leader: Dictionary, world: Dictionary) -> Dictionary:
	return (world["by_key"] as Dictionary).get(LeaderRules.held_key(leader), {})

## `Leads 2nd Ten` / `Mayor of Rushford` / `In the pool`.
static func leads_line(leader: Dictionary, world: Dictionary) -> String:
	var place := post(leader, world)
	if not place.is_empty() and place["kind"] == V.TYPE_BAND:
		return V.LEADS_UNIT_FORMAT % place["name"]
	return LeaderRules.where(leader, world["by_key"])

## A unit leader's own figure: a headquarters' command range, or what they add to their Squad in battle. `""` for
## every other post.
static func figure_line(leader: Dictionary, world: Dictionary) -> String:
	var place := post(leader, world)
	if place.is_empty() or place["kind"] != V.TYPE_UNIT:
		return ""
	var unit: Dictionary = place["unit"]
	if ArmyLeadership.has_hq(unit):
		var reach := int(unit.get("command_range", 0))
		return V.DETAILS_RANGE_FORMAT % V.hexes(reach) if reach > 0 else ""
	for helper in unit.get("helpers", []):
		if int(helper.get("unit", HudArmyVocab.NO_UNIT)) == ArmyTree.id_of(unit):
			return V.DETAILS_HELP_FORMAT % (V.PERCENT_FORMAT % roundi(float(helper.get("percent", 0.0))))
	return ""

static func body(leader: Dictionary, world: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.name = V.DETAILS_BODY_NAME
	column.add_theme_constant_override("separation", V.TIGHT_GAP)
	column.add_child(_line(leads_line(leader, world), HudStyle.INK, "Leads"))
	var places: Array = world["places"]
	var home := LeaderRules.home_label(leader, places, world["by_key"])
	if home != "":
		var place := post(leader, world)
		var at_home := not place.is_empty() and LeaderRules.at_home(leader, place, places, world["by_key"])
		column.add_child(_line(V.FROM_FORMAT % home + (V.AT_HOME if at_home else ""),
			HudStyle.HEALTHY if at_home else HudStyle.INK_DIM, "From"))
	var figure := figure_line(leader, world)
	if figure != "":
		column.add_child(_line(figure, HudStyle.INK, "Figure"))
	return column

static func _line(text: String, ink: Color, node_name: String) -> Label:
	var label := LeaderSheet._label(text, V.BODY_FONT_SIZE, ink)
	label.name = node_name
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label

## **WHAT CAN BE DONE**: `{replace, pool, assign, note}`. A pool leader is assigned; a post is replaced; a unit
## post also gives its leader back. A unit that cannot be changed now says why where the buttons would be.
static func actions(leader: Dictionary, world: Dictionary) -> Dictionary:
	var out := {"replace": false, "pool": false, "assign": false, "note": ""}
	var place := post(leader, world)
	if place.is_empty():
		out["assign"] = true
		return out
	if place["kind"] != V.TYPE_UNIT:
		out["replace"] = true
		return out
	var units: Array = world["units"]
	var unit: Dictionary = place["unit"]
	var away := ArmyLeadership.is_marching(unit) or ArmyLeadership.is_walking(unit)
	var camps: Dictionary = world.get("camps", {})
	var off_camp := ArmyLeadership.is_off_camp(unit, camps)
	out["replace"] = not ArmyLeadership.is_fixed(units, unit, camps)
	out["pool"] = not away and not off_camp and not ArmyLeadership.in_battle(unit)
	if not (out["replace"] and out["pool"]):
		if ArmyLeadership.in_battle(unit):
			out["note"] = V.NOTE_IN_BATTLE
		elif away:
			out["note"] = V.NOTE_MARCH_LED
		elif off_camp:
			out["note"] = V.NOTE_AWAY_POOL if out["replace"] else V.NOTE_AWAY
	return out
