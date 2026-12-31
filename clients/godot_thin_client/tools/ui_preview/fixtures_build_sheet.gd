extends RefCounted

## The tile's build sheet (`Build storage pit`), stood up for checks on how a `ComposeSheet` behaves.

const BRANCH := "food_stores"


## The ladder that offers a storage pit on any seen hex. Answers what `restore` puts back.
static func stage(h) -> Dictionary:
	var before := {"rungs": (h._hud.ladder_rungs() as Array).duplicate(true),
		"branches": (h._hud._topbar.ladder_branches() as Array).duplicate(true)}
	h._hud.update_ladder_rungs([_rung("food_stores:unstored", 1, "No store", "", ""),
		_rung("food_stores:storage_pit", 2, "Storage pit", "dig", "food_stores:unstored")])
	h._hud.update_ladder_branches([{"branch": BRANCH, "area": "food", "source_kind": "tile", "label": "Food stores"}])
	return before


static func restore(h, before: Dictionary) -> void:
	h._hud._drawercompose.close_compose_sheet()
	h._hud.update_ladder_rungs(before["rungs"])
	h._hud.update_ladder_branches(before["branches"])


## Open it over the hex that is picked.
static func open(h) -> void:
	h._hud._drawercompose.open_tile_compose(h._hud._selection.tile_info(), BRANCH)


static func _rung(key: String, order: int, label: String, verb: String, requires: String) -> Dictionary:
	return {"rung_key": key, "branch": BRANCH, "order": order, "display_name": label, "label": label,
		"label_fallback": label.to_lower(), "verb": verb, "source_kind": "tile", "unlock_knowledge": "storage",
		"requires_rung": requires, "earns_knowledge": "", "work_cost": 60.0, "build_material_cost": 0.0,
		"build_material_id": "", "max_builders": 3, "upkeep_work_per_turn": 0.5, "min_belief": 0.0}
