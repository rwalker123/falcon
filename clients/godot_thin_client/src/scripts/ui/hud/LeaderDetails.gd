class_name LeaderDetails
extends RefCounted

## **THE LEADER DETAILS BODY** (#956, `.claude/rules/client/leaders.md`): what `LeaderSheet` shows about one
## leader - the portrait and experience, what they lead and where they were earned, a unit leader's own figure, and
## the buttons their post allows. All-`static`; `world` is `{faction, places, by_key, units}`. Every figure drawn is
## a wire field.

const V := preload("res://src/scripts/ui/hud/hud_leader_vocab.gd")

## The portrait, the name, and the experience: one line, or one per kind for a leader who has both.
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
	for line in experience_lines(leader):
		words.add_child(LeaderSheet._label(line, V.BODY_FONT_SIZE, HudStyle.INK_DIM))
	row.add_child(words)
	return row

static func experience_lines(leader: Dictionary) -> PackedStringArray:
	var word := String(leader[V.KEY_SPECIALTY_WORD])
	var civic := int(roundf(float(leader.get(V.KEY_CIVIC_EXPERIENCE, 0.0))))
	var military := int(roundf(float(leader.get(V.KEY_MILITARY_EXPERIENCE, 0.0))))
	if civic > 0 and military > 0:
		return PackedStringArray([word, V.DETAILS_CIVIC_FORMAT % civic, V.DETAILS_MILITARY_FORMAT % military])
	return PackedStringArray([V.UNIT_LEADER_SUB_FORMAT % [word, LeaderRules.experience(leader)]])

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
	out["replace"] = not ArmyLeadership.is_fixed(units, unit)
	out["pool"] = not away and not ArmyLeadership.in_battle(unit)
	if not (out["replace"] and out["pool"]):
		if ArmyLeadership.in_battle(unit):
			out["note"] = V.NOTE_IN_BATTLE
		elif away:
			out["note"] = V.NOTE_MARCH_LED
	return out
