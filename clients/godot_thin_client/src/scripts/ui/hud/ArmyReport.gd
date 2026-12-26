class_name ArmyReport
extends RefCounted

## **WHAT THE ARMY TAB AND THE FULL VIEW SAY ABOUT THE TREE** (`docs/plan_battles.md`, "The panel") -- all-`static`,
## stateless, pure. The figures, a row per army, the problems and where they roll up, the "+ New <size>" ghost slot's
## rule and the folds a view opens with are all answered here from the `army` list and `army_learning` handed in, so
## the tab, the top bar and the chart cannot disagree about a count. Every size word comes off the wire (a unit's
## `level_word`, the learning's words): no word of the ladder is typed here.

# ---- the armies and the three figures -----------------------------------------------------------------------

## The top-level armies: the root's children (each government's guard; a nation's host beside them later).
static func armies(units: Array) -> Array:
	return ArmyTree.children_of(units, ArmyTree.root_id(units))

static func total_soldiers(units: Array) -> int:
	var total := 0
	for army in armies(units):
		total += int((army as Dictionary).get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	return total

static func marching_count(units: Array) -> int:
	return ArmyTree.marching_squads(units).size()

## The smallest size's word, read off the tree.
static func squad_word(units: Array) -> String:
	return ArmyTree.squad_word(units, "")

## `1 Squad` / `3 Squads`.
static func squads_phrase(count: int, word: String) -> String:
	return HudArmyVocab.SQUADS_ONE_FORMAT % word if count == 1 else HudArmyVocab.SQUADS_MANY_FORMAT % [count, HudLeaderVocab.plural(word)]

static func battles_phrase(count: int) -> String:
	return HudArmyVocab.BATTLES_ONE if count == 1 else HudArmyVocab.BATTLES_MANY_FORMAT % count

static func more_battles_phrase(count: int) -> String:
	return HudArmyVocab.BATTLES_MORE_ONE if count == 1 else HudArmyVocab.BATTLES_MORE_MANY_FORMAT % count

## The learned figure's caption: `3 battles to Thousand`, or `learned` when there is no next size.
static func learned_caption(learning: Dictionary) -> String:
	var next_word := String(learning.get("next_word", ""))
	if next_word == "":
		return HudArmyVocab.FIGURE_LEARNED_DONE_CAPTION
	var to_next := int(learning.get("battles_to_next", 0))
	if to_next == 1:
		return HudArmyVocab.FIGURE_NEXT_ONE_FORMAT % next_word
	return HudArmyVocab.FIGURE_NEXT_FORMAT % [to_next, next_word]

## **THE CAP SENTENCE** -- "A tribe's guard grows to a Hundred; a city's to a Thousand." -- read off the wire's
## `ladder` (every size word, index = level) at `guard_cap_tribe` and `guard_cap_city`. A clause whose cap is out of
## the ladder's range is left out; `""` when neither has a word.
static func cap_sentence(_units: Array, learning: Dictionary) -> String:
	var ladder: Array = learning.get("ladder", [])
	var parts: Array = []
	for entry in HudArmyVocab.CAP_GOVERNMENTS:
		var cap := int(learning.get(entry["key"], -1))
		if cap < 0 or cap >= ladder.size():
			continue
		parts.append((HudArmyVocab.CAP_FIRST_FORMAT if parts.is_empty() else HudArmyVocab.CAP_NEXT_FORMAT)
			% [entry["name"], String(ladder[cap])])
	if parts.is_empty():
		return ""
	return HudArmyVocab.CAP_JOIN.join(parts) + HudArmyVocab.CAP_END

## The learned figure's tooltip.
static func learned_tooltip(units: Array, learning: Dictionary, linked: bool = false) -> String:
	var cap := cap_sentence(units, learning)
	var tip := HudArmyVocab.LEARNED_TOOLTIP if cap == "" else "%s %s" % [HudArmyVocab.LEARNED_TOOLTIP, cap]
	return tip + HudArmyVocab.LEARNED_LINK_TOOLTIP if linked else tip

# ---- one army's row ----------------------------------------------------------------------------------------

## A unit's status in a row: `At <home band>`, `Marching · supplied` for a Squad out, or `2 Squads marching` for a unit over them.
static func status_text(units: Array, unit: Dictionary, bands: Dictionary = {}) -> String:
	if ArmyTree.holds_soldiers(unit):
		if not HudArmyVocab.is_away(unit):
			return HudArmyVocab.at_home_text(ArmyTree.home_name(units, unit, bands))
		return HudArmyVocab.TAG_FORMAT % [HudArmyVocab.status_tag(unit),
			HudArmyVocab.SUPPLY_TAG_IN if bool(unit.get(HudArmyVocab.UNIT_IN_SUPPLY_KEY, false)) else HudArmyVocab.SUPPLY_TAG_OUT]
	var away := 0
	for squad in ArmyTree.squads_under(units, ArmyTree.id_of(unit)):
		if HudArmyVocab.is_away(squad):
			away += 1
	if away == 0:
		return HudArmyVocab.at_home_text(ArmyTree.home_name(units, unit, bands))
	var word := squad_word(units)
	return HudArmyVocab.MARCHING_ONE_FORMAT % word if away == 1 else HudArmyVocab.MARCHING_MANY_FORMAT % [away, HudLeaderVocab.plural(word)]

## Whether anything under (or at) `id` is marching.
static func is_marching(units: Array, id: int) -> bool:
	for squad in ArmyTree.squads_under(units, id):
		if HudArmyVocab.is_away(squad):
			return true
	return false

# ---- problems -----------------------------------------------------------------------------------------------

## The items a Squad requests more of than it has, in the request's own order.
static func short_items(unit: Dictionary) -> Array:
	var out: Array = []
	for row_variant in unit.get(HudArmyVocab.UNIT_REQUESTED_KEY, []):
		var row: Dictionary = row_variant
		if int(row.get(HudArmyVocab.ITEM_REQUESTED_KEY, 0)) > int(row.get(HudArmyVocab.ITEM_HAS_KEY, 0)):
			out.append(String(row.get(HudArmyVocab.ITEM_NAME_KEY, "")))
	return out

static func is_short(unit: Dictionary) -> bool:
	return not short_items(unit).is_empty()

## Away and out of supply: the food it carried has run out.
static func is_out_of_supply(unit: Dictionary) -> bool:
	return HudArmyVocab.is_away(unit) and not bool(unit.get(HudArmyVocab.UNIT_IN_SUPPLY_KEY, false))

## A Squad with a problem: short of an item it requests, or away and out of supply.
static func has_problem(unit: Dictionary) -> bool:
	return is_short(unit) or is_out_of_supply(unit)

## Every Squad with a problem, in tree order (the armies in list order, depth first).
static func problem_squads(units: Array) -> Array:
	var out: Array = []
	for army in armies(units):
		_collect_problems(units, army, out)
	return out

static func _collect_problems(units: Array, unit: Dictionary, out: Array) -> void:
	if ArmyTree.holds_soldiers(unit) and has_problem(unit):
		out.append(unit)
	for kid in ArmyTree.children_of(units, ArmyTree.id_of(unit)):
		_collect_problems(units, kid, out)

## Whether anything at or under `id` has a problem (the chart box's amber mark).
static func has_problem_under(units: Array, id: int) -> bool:
	for squad in ArmyTree.squads_under(units, id):
		if has_problem(squad):
			return true
	return false

## The stepper's list, `[{unit, type}]`: the short and unsupplied Squads (type `""`), then the leaders' problems
## (`ArmyLeadership.problems`).
static func problems(units: Array, free_military: int) -> Array:
	var out: Array = []
	for squad in problem_squads(units):
		out.append({ArmyLeadership.PROBLEM_UNIT: squad, ArmyLeadership.PROBLEM_TYPE: ""})
	out.append_array(ArmyLeadership.problems(units, free_military))
	return out

## The stepper's text: `⚠ 5 Squads short` / `⚠ 2 of 5 Squads short` with only supply problems; with leader problems,
## the one type, `N leader problems`, or `N problems` when both kinds stand, and `2 of 5 · <type>` once stepping.
static func stepper_text(units: Array, list: Array, index: int) -> String:
	var short := list.filter(func(p): return String(p[ArmyLeadership.PROBLEM_TYPE]) == "").size()
	var word := squad_word(units)
	if short == list.size():
		var phrase := squads_phrase(short, word)
		if index < 0:
			return HudArmyVocab.PROBLEM_COUNT_FORMAT % phrase
		return HudArmyVocab.PROBLEM_STEP_FORMAT % [index % maxi(short, 1) + 1, phrase]
	if index >= 0:
		var at := index % list.size()
		var type := String(list[at][ArmyLeadership.PROBLEM_TYPE])
		if type == "":
			type = HudLeaderVocab.PROBLEM_SHORT_FORMAT % word
		return HudLeaderVocab.PROBLEM_MARK_FORMAT % (HudLeaderVocab.PROBLEM_STEP_FORMAT % [at + 1, list.size(), type])
	if list.size() == 1:
		return HudLeaderVocab.PROBLEM_MARK_FORMAT % String(list[0][ArmyLeadership.PROBLEM_TYPE])
	var format := HudLeaderVocab.PROBLEM_LEADERS_FORMAT if short == 0 else HudLeaderVocab.PROBLEM_MIXED_FORMAT
	return HudLeaderVocab.PROBLEM_MARK_FORMAT % (format % list.size())

## One amber line per top-level army that has a problem: `{army, text, tooltip}`, rolled up.
static func problem_lines(units: Array, item_names: Dictionary) -> Array:
	var lines: Array = []
	var word := squad_word(units)
	for army in armies(units):
		var short_squads := 0
		var out_of_supply := 0
		var items: Dictionary = {}
		for squad in ArmyTree.squads_under(units, ArmyTree.id_of(army)):
			var short := short_items(squad)
			if not short.is_empty():
				short_squads += 1
				for item in short:
					items[item] = true
			if is_out_of_supply(squad):
				out_of_supply += 1
		var parts: Array = []
		if short_squads > 0:
			parts.append(HudArmyVocab.PROBLEM_SHORT_FORMAT % [squads_phrase(short_squads, word), _items_text(items, item_names)])
		if out_of_supply > 0:
			parts.append(HudArmyVocab.PROBLEM_SUPPLY_FORMAT % squads_phrase(out_of_supply, word))
		if parts.is_empty():
			continue
		lines.append({"army": ArmyTree.id_of(army),
			"text": HudArmyVocab.PROBLEM_LINE_FORMAT % [String((army as Dictionary).get(HudArmyVocab.UNIT_NAME_KEY, "")),
				HudArmyVocab.PROBLEM_PART_SEPARATOR.join(parts)],
			"tooltip": HudArmyVocab.PROBLEM_LINK_TOOLTIP_FORMAT % word})
	return lines

## The item a short army names: its one short item (lower case, plural), else `weapons`.
static func _items_text(items: Dictionary, item_names: Dictionary) -> String:
	if items.size() != 1:
		return HudArmyVocab.PROBLEM_ITEM_FALLBACK
	var item := String(items.keys()[0])
	var label := String(item_names.get(item, item.replace("_", " "))).to_lower()
	return label if label.ends_with(HudArmyVocab.PROBLEM_ITEM_PLURAL) else label + HudArmyVocab.PROBLEM_ITEM_PLURAL

# ---- the "+ New <size>" ghost slot ---------------------------------------------------------------------------

## The ghost slot under the SELECTED unit, or `{}` when it has none: `{label, reason, enabled, tip}`.
## A unit above Squad size offers its next size down. A guard still at Squad size cannot hold Squads until the next
## size is learned: its slot is greyed, says what to learn, and its tooltip carries the whole sentence and the caps.
static func ghost_for(units: Array, unit: Dictionary, learning: Dictionary) -> Dictionary:
	if unit.is_empty() or ArmyTree.is_root(unit):
		return {}
	if ArmyTree.can_make_below(units, unit):
		return {"label": HudArmyVocab.GHOST_NAME_FORMAT % ArmyTree.below_word(units, unit), "reason": "",
			"enabled": true, "tip": ""}
	if ArmyTree.kind_of(unit) != HudArmyVocab.KIND_GUARD or not ArmyTree.holds_soldiers(unit):
		return {}
	var word := String(unit.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, ""))
	var next_word := String(learning.get("next_word", ""))
	var to_next := int(learning.get("battles_to_next", 0))
	var cap := cap_sentence(units, learning)
	var tip: String
	var reason: String
	if next_word == "":
		reason = HudArmyVocab.GHOST_REASON_TOP
		tip = HudArmyVocab.GHOST_TIP_TOP_FORMAT % word
	else:
		reason = HudArmyVocab.GHOST_REASON_FORMAT % [next_word, battles_phrase(to_next)]
		tip = HudArmyVocab.GHOST_TIP_FORMAT % [word, more_battles_phrase(to_next), next_word, HudLeaderVocab.plural(word)]
	if cap != "":
		tip = "%s %s" % [tip, cap]
	return {"label": HudArmyVocab.GHOST_NAME_FORMAT % word, "reason": reason, "enabled": false, "tip": tip}

# ---- the folds a view opens with -----------------------------------------------------------------------------

## How many boxes fit side by side across a chart `width` wide at the readable zoom a view opens at.
static func leaf_capacity(width: float) -> int:
	var room := width / HudArmyVocab.CHART_DEFAULT_MIN_ZOOM - HudArmyVocab.CHART_FIT_MARGIN * 2.0 + HudArmyVocab.BOX_GAP_X
	return maxi(int(room / (HudArmyVocab.BOX_WIDTH + HudArmyVocab.BOX_GAP_X)), 1)

## **THE DEFAULT FOLDS**: every unit with units under it starts folded, then the tree unfolds level by level from the
## top while the number of visible leaves still fits `capacity` boxes across. Returns `{unit id: true}` for the units
## left folded. The top level is always shown, however many armies there are.
static func default_folds(units: Array, capacity: int) -> Dictionary:
	var folds: Dictionary = {}
	for unit in units:
		if not ArmyTree.is_root(unit) and not ArmyTree.children_of(units, ArmyTree.id_of(unit)).is_empty():
			folds[ArmyTree.id_of(unit)] = true
	var level: Array = armies(units)
	while not level.is_empty():
		var trial := folds.duplicate()
		var next_level: Array = []
		for unit in level:
			var kids := ArmyTree.children_of(units, ArmyTree.id_of(unit))
			if not kids.is_empty():
				trial.erase(ArmyTree.id_of(unit))
				next_level.append_array(kids)
		if next_level.is_empty() or visible_leaves(units, trial) > capacity:
			break
		folds = trial
		level = next_level
	return folds

## How many boxes sit on the chart's bottom row under `folds`: a folded unit, or one with nothing under it, is a leaf.
static func visible_leaves(units: Array, folds: Dictionary) -> int:
	var total := 0
	for army in armies(units):
		total += _leaves_under(units, army, folds)
	return total

static func _leaves_under(units: Array, unit: Dictionary, folds: Dictionary) -> int:
	var id := ArmyTree.id_of(unit)
	var kids := ArmyTree.children_of(units, id)
	if kids.is_empty() or folds.get(id, false):
		return 1
	var total := 0
	for kid in kids:
		total += _leaves_under(units, kid, folds)
	return total
