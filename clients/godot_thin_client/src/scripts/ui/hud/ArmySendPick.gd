class_name ArmySendPick
extends RefCounted

## **THE PICK SET OF A SEND MODE** (attack and help, `OrderOfBattleController.open_attack` / `open_help`) -- all-`static`,
## stateless. The controller holds the pick set (`{leaf id: true}`); this answers which boxes can be ticked, what a tick on
## a parent does, the tally, the per-box arrival badge and the send bar's arrival line.
##
## **THE PICK SET HOLDS LEAVES** (the soldier-holding level-0 units), never containers: a ticked parent is its eligible
## leaves ticked, and a parent's mark is derived (`state_of`), so the set is what is sent and nothing else.
##
## `ctx` is the mode's context, `context_of`'s answer: `{mode, enemy, attack_walks, picks, muster}` for attack (`muster` is `MusterController.model`),
## `{mode, band, army_turns, bands, station_walks, camp, picks}` for help, `{}` outside a send mode.

const ALL := "all"
const SOME := "some"
const NONE := "none"

## The send context out of a view model, `{}` outside a send mode.
static func context_of(model: Dictionary) -> Dictionary:
	var attack: Dictionary = model.get("attack", {})
	if not attack.is_empty():
		var target: Dictionary = model.get("attack_target", {})
		return {"mode": HudArmyVocab.MODE_ATTACK, "enemy": int(attack.get("enemy", 0)),
			"target_in_sight": not target.is_empty() and bool(target.get("in_sight", true)),
			"attack_walks": model.get("attack_walks", []), "picks": model.get("send_picks", {}),
			"muster": model.get("muster", {})}
	var help: Dictionary = model.get("help", {})
	if not help.is_empty():
		return {"mode": HudArmyVocab.MODE_HELP, "band": int(help.get(HudArmyVocab.HELP_BAND_KEY, 0)),
			"army_turns": int(help.get(HudArmyVocab.HELP_TURNS_KEY, 0)), "bands": model.get("bands", {}),
			"station_walks": model.get("station_walks", []), "camp": String(help.get(HudArmyVocab.HELP_CAMP_KEY, "")),
			"picks": model.get("send_picks", {})}
	return {}

## The leaves under `id` that a tick would pick: attack -- those `ArmyTree.can_attack`; help -- those the camp's guard can
## reach and that do not already stand at (or walk to) the camp.
static func pickable_leaves(units: Array, id: int, ctx: Dictionary) -> Array:
	var out: Array = []
	if ctx.is_empty():
		return out
	for leaf_variant in ArmyTree.squads_under(units, id):
		var leaf: Dictionary = leaf_variant
		if String(ctx["mode"]) == HudArmyVocab.MODE_ATTACK:
			if ArmyTree.can_attack(units, leaf) and not _no_way_to_enemy(leaf, ctx):
				out.append(ArmyTree.id_of(leaf))
		elif ArmyStation.can_reach(units, leaf, int(ctx["band"]), ctx["bands"]) \
				and ArmyStation.destination(leaf) != int(ctx["band"]) \
				and ArmyStation.has_way(leaf, int(ctx["band"]), ctx["station_walks"]):
			out.append(ArmyTree.id_of(leaf))
	return out

## The server sends attack walks only for an army in sight, so a missing row says "no way" only then.
static func _no_way_to_enemy(leaf: Dictionary, ctx: Dictionary) -> bool:
	return bool(ctx.get("target_in_sight", false)) \
		and attack_turns(ctx["attack_walks"], ArmyTree.id_of(leaf), int(ctx["enemy"])) < 0

## Whether any soldier-holding leaf under `id` that could otherwise go has no way to the mode's place.
static func _has_no_way_leaf(units: Array, id: int, ctx: Dictionary) -> bool:
	for leaf_variant in ArmyTree.squads_under(units, id):
		var leaf: Dictionary = leaf_variant
		if String(ctx["mode"]) == HudArmyVocab.MODE_ATTACK:
			if ArmyTree.can_attack(units, leaf) and _no_way_to_enemy(leaf, ctx):
				return true
		elif ArmyStation.can_reach(units, leaf, int(ctx["band"]), ctx["bands"]) \
				and not ArmyStation.has_way(leaf, int(ctx["band"]), ctx["station_walks"]):
			return true
	return false

## `ALL` / `SOME` / `NONE` of `leaf_ids` are in `picks`; `NONE` for an empty list.
static func state_of(picks: Dictionary, leaf_ids: Array) -> String:
	var hit := 0
	for id in leaf_ids:
		if picks.has(int(id)):
			hit += 1
	if hit == 0:
		return NONE
	return ALL if hit == leaf_ids.size() else SOME

## One press on a box: untick the lot when every leaf is ticked, else tick them all.
static func toggled(picks: Dictionary, leaf_ids: Array) -> Dictionary:
	var out := picks.duplicate()
	if leaf_ids.is_empty():
		return out
	var clear := state_of(picks, leaf_ids) == ALL
	for id in leaf_ids:
		if clear:
			out.erase(int(id))
		else:
			out[int(id)] = true
	return out

## The picks that are still a leaf that can go (a snapshot may have moved or removed one).
static func settled(units: Array, picks: Dictionary, ctx: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for id in picks:
		if pickable_leaves(units, int(id), ctx).has(int(id)):
			out[int(id)] = true
	return out

## The soldiers in the picked leaves.
static func tally(units: Array, picks: Dictionary) -> int:
	var by_id := ArmyTree.index(units)
	var total := 0
	for id in picks:
		total += int((by_id.get(int(id), {}) as Dictionary).get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	return total

# ---- timing --------------------------------------------------------------------------------------------------

## The server's estimate (turns) for `unit` to reach `enemy`, `-1` when it sent no row.
static func attack_turns(walks: Array, unit: int, enemy: int) -> int:
	for row_variant in walks:
		var row: Dictionary = row_variant
		if int(row.get(HudArmyVocab.ATTACK_WALK_UNIT_KEY, -1)) == unit \
				and int(row.get(HudArmyVocab.ATTACK_WALK_ENEMY_KEY, -1)) == enemy:
			return int(row.get(HudArmyVocab.ATTACK_WALK_TURNS_KEY, 0))
	return -1

## `{show, text, before, tip, neutral}`: a chart box's badge in attack mode -- its slowest eligible leaf's turns. `neutral`
## says the chip wears the plain ink (an attack has no before/after).
static func attack_badge(units: Array, id: int, ctx: Dictionary) -> Dictionary:
	var out := {"show": false, "text": "", "before": false, "tip": "", "neutral": true}
	var point := chosen_muster(ctx.get("muster", {}))
	if not point.is_empty():
		return muster_badge(pickable_leaves(units, id, ctx), ctx["muster"], point)
	var worst := -1
	for leaf in pickable_leaves(units, id, ctx):
		worst = maxi(worst, attack_turns(ctx["attack_walks"], int(leaf), int(ctx["enemy"])))
	if worst < 0:
		return out
	out["show"] = true
	out["text"] = str(worst)
	out["tip"] = HudArmyVocab.SEND_ARRIVE_ONE_FORMAT % ArmyStation.turns_text(worst)
	return out

## The chosen muster point of a `MusterController.model`, `{}` for None.
static func chosen_muster(muster: Dictionary) -> Dictionary:
	return MusterBook.point_of(muster.get("points", []), int(muster.get("choice", HudMusterVocab.NO_POINT)))

## **WITH A MUSTER POINT CHOSEN** a box's badge is its slowest leaf's turns TO THE POINT, so the boxes agree with the bar's
## `All at <point> in N turns`. Same chip as the attack badge (neutral ink); nothing to show when no leaf has a walk row.
static func muster_badge(leaf_ids: Array, muster: Dictionary, point: Dictionary) -> Dictionary:
	var out := {"show": false, "text": "", "before": false, "tip": "", "neutral": true}
	var worst := MusterBook.all_there_turns(muster.get("walks", []), leaf_ids, int(point.get(HudMusterVocab.POINT_ID_KEY, HudMusterVocab.NO_POINT)))
	if worst < 0:
		return out
	out["show"] = true
	out["text"] = str(worst)
	out["tip"] = MusterBook.arrival_text(String(point.get(HudMusterVocab.POINT_NAME_KEY, "")), worst)
	return out

## The March on... chooser's badge for a box: the slowest ticked-or-not Squad under it that can march, to the chosen point; `{}`
## with None or outside a march chooser.
static func chooser_badge(units: Array, id: int, chooser: Dictionary) -> Dictionary:
	if String(chooser.get("mode", "")) != HudArmyVocab.CHOOSER_MODE_MARCH:
		return {}
	var muster: Dictionary = chooser.get("muster", {})
	var point := chosen_muster(muster)
	if point.is_empty():
		return {}
	var leaves: Array = []
	for squad in ArmyTree.squads_under(units, id):
		if OrderOfBattleRoot.squad_can_act(squad, HudArmyVocab.CHOOSER_MODE_MARCH):
			leaves.append(ArmyTree.id_of(squad))
	return muster_badge(leaves, muster, point)

## One chart box's badge in the current mode, `{}` outside a send mode.
static func badge_of(units: Array, id: int, ctx: Dictionary) -> Dictionary:
	if ctx.is_empty():
		return {}
	if String(ctx["mode"]) == HudArmyVocab.MODE_ATTACK:
		return attack_badge(units, id, ctx)
	return ArmyStation.help_badge(units, id, int(ctx["band"]), ctx["bands"], ctx["station_walks"], int(ctx["army_turns"]))

## What a box says when it cannot be ticked: a short phrase, or "" when it can.
static func refusal_of(units: Array, id: int, ctx: Dictionary) -> String:
	if ctx.is_empty() or not pickable_leaves(units, id, ctx).is_empty():
		return ""
	if _has_no_way_leaf(units, id, ctx):
		return HudArmyVocab.NO_WAY_TEXT
	if String(ctx["mode"]) == HudArmyVocab.MODE_ATTACK:
		if SoldierFillBar.is_all_wounded(ArmyTree.index(units).get(id, {})):
			return HudArmyVocab.SEND_ALL_WOUNDED_TIP
		return HudArmyVocab.SEND_CANNOT_ATTACK_TIP
	if bool(badge_of(units, id, ctx).get("show", false)):
		return HudArmyVocab.SEND_STANDS_TIP
	return HudArmyVocab.SEND_CANNOT_HELP_TIP

## A box dims when it can neither be ticked nor stands already answered.
static func is_dim(units: Array, id: int, ctx: Dictionary) -> bool:
	var why := refusal_of(units, id, ctx)
	return why != "" and why != HudArmyVocab.SEND_STANDS_TIP

# ---- the send bar --------------------------------------------------------------------------------------------

## The bar's figures for the picks: `{mode, picked, soldiers, arrival, arrival_warn, arrival_before, arrival_tip}`.
## `arrival` is "" when no picked leaf has a time.
static func bar_of(units: Array, ctx: Dictionary) -> Dictionary:
	var picks: Dictionary = ctx.get("picks", {})
	var out := {"mode": String(ctx.get("mode", "")), "picked": picks.size(), "soldiers": tally(units, picks),
		"arrival": "", "arrival_warn": false, "arrival_before": false, "arrival_tip": "", "no_way": false}
	if picks.is_empty():
		return out
	var by_id := ArmyTree.index(units)
	if String(ctx["mode"]) == HudArmyVocab.MODE_HELP:
		var arrivals := ArmyStation.help_arrivals(units, picks.keys(), int(ctx["band"]), ctx["bands"], ctx["station_walks"],
			int(ctx["army_turns"]))
		out["arrival"] = ArmyStation.range_text(arrivals)
		out["arrival_before"] = bool(arrivals["before"])
		out["arrival_warn"] = out["arrival"] != "" and not bool(arrivals["before"])
		if out["arrival"] != "":
			out["arrival_tip"] = (HudArmyVocab.HELP_ARRIVES_BEFORE_FORMAT if out["arrival_before"] else HudArmyVocab.HELP_ARRIVES_AFTER_FORMAT) \
				% [String(ctx.get("camp", "")), ArmyStation.turns_text(int(arrivals["max"]))]
		return out
	if muster_has_no_way(units, ctx.get("muster", {}), picks.keys()):
		out["arrival"] = HudArmyVocab.NO_WAY_TEXT
		out["arrival_warn"] = true
		out["no_way"] = true
		return out
	var gathered := _muster_arrival(ctx)
	if gathered != "":
		out["arrival"] = gathered
		return out
	var low := -1
	var high := -1
	var first_name := ""
	for id in picks:
		var turns := attack_turns(ctx["attack_walks"], int(id), int(ctx["enemy"]))
		if turns < 0:
			continue
		if low < 0 or turns < low:
			low = turns
			first_name = String((by_id.get(int(id), {}) as Dictionary).get(HudArmyVocab.UNIT_NAME_KEY, ""))
		high = maxi(high, turns)
	if low < 0:
		return out
	if low == high:
		out["arrival"] = HudArmyVocab.SEND_ARRIVE_ONE_FORMAT % ArmyStation.turns_text(low)
		return out
	out["arrival"] = HudArmyVocab.SEND_ARRIVE_RANGE_FORMAT % [low, high]
	out["arrival_warn"] = true
	out["arrival_tip"] = HudArmyVocab.SEND_ARRIVE_STAGGER_TOOLTIP_FORMAT % first_name
	return out

## Whether a muster point is chosen and one of `ids` has no way to it.
static func muster_has_no_way(units: Array, muster: Dictionary, ids: Array) -> bool:
	var point := chosen_muster(muster)
	return not point.is_empty() and MusterBook.has_no_way(muster.get("walks", []), units, ids,
		int(point.get(HudMusterVocab.POINT_ID_KEY, HudMusterVocab.NO_POINT)))

## **WITH A MUSTER POINT CHOSEN** the bar says when they will all stand there, `All at <point> in N turns` (N = the slowest ticked
## unit's walk), in place of the stagger warning: mustering removes the stagger. "" with None, or when no ticked unit has a walk
## to it, which leaves the ordinary line.
static func _muster_arrival(ctx: Dictionary) -> String:
	var muster: Dictionary = ctx.get("muster", {})
	var point := MusterBook.point_of(muster.get("points", []), int(muster.get("choice", HudMusterVocab.NO_POINT)))
	if point.is_empty():
		return ""
	var turns := MusterBook.all_there_turns(muster.get("walks", []), (ctx.get("picks", {}) as Dictionary).keys(),
		int(point.get(HudMusterVocab.POINT_ID_KEY, HudMusterVocab.NO_POINT)))
	return MusterBook.arrival_text(String(point.get(HudMusterVocab.POINT_NAME_KEY, "")), turns)
