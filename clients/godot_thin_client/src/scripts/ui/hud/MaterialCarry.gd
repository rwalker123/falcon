class_name MaterialCarry

## **THE ONE CLIENT HOME FOR WHAT A MATERIAL WEIGHS ON A CARRIER'S BACK** (#1074, Logistics L0).
## The sim prices every material by its own `materials.json` weight, published per material as
## `carry_weight` on the crafting catalogue (`MaterialDefState.carryWeight`); the flat per-cohort /
## per-window `material_carry_weight` lever is retired. Every load computation — the outfit picker's
## carry bar, the trade sheet's mass meter, the in-flight `Carrying:` row — sums
## `units × weight_of(id)` through THIS file, so two surfaces cannot weigh one pack two ways.
##
## The catalogue is a per-world constant that arrives once (`Hud.update_crafting_catalogues`), so the
## weights live in a `static var` rather than being threaded through every call.
##
## ⛔ **AN ID THE CATALOGUE DOES NOT NAME IS A BUG, NOT A WEIGHTLESS GOOD.** `weight_of` answers
## `0.0` for it (so a screen does not crash) but `push_error`s first: a silent 0 would under-price a
## pack and the meter would clear a load the server refuses.

## The catalogue row's key (`native/src/dict/subsistence.rs`).
const CARRY_WEIGHT_KEY := "carry_weight"
const MATERIAL_ID_KEY := "id"

static var _weights: Dictionary = {}
## What one kit item weighs on a carrier's back: one per world (`campaign.item_carry_weight`), fed by
## `StartingLoadoutController.set_campaign_loadout`.
static var _item_weight := 0.0

## Replace the table from the crafting catalogue (`materials`). Ignored unless a NON-EMPTY Array — the
## catalogue is a per-world constant, so the last value stands.
static func set_catalogue(materials_variant: Variant) -> void:
	if not (materials_variant is Array) or (materials_variant as Array).is_empty():
		return
	var weights: Dictionary = {}
	for row_variant in materials_variant:
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		var id := String(row.get(MATERIAL_ID_KEY, ""))
		if id != "":
			weights[id] = float(row.get(CARRY_WEIGHT_KEY, 0.0))
	_weights = weights

static func clear() -> void:
	_weights = {}
	_item_weight = 0.0

static func set_item_weight(weight: float) -> void:
	_item_weight = weight

static func item_weight() -> float:
	return _item_weight

## Every material the catalogue names.
static func ids() -> Array:
	return _weights.keys()

static func has_material(material_id: String) -> bool:
	return _weights.has(material_id)

## What one unit of `material_id` weighs. Unknown ids are a bug (see the file header).
static func weight_of(material_id: String) -> float:
	if not _weights.has(material_id):
		push_error("MaterialCarry: material '%s' is not in the catalogue; weighing it 0" % material_id)
		return 0.0
	return float(_weights[material_id])

## Σ units × weight over `{material_id: units}`, skipping `skip_id` (the row being edited).
static func load_of(units_by_id: Dictionary, skip_id: String = "") -> float:
	var total := 0.0
	for id_variant in units_by_id.keys():
		var id := String(id_variant)
		if id != skip_id:
			total += float(units_by_id[id_variant]) * weight_of(id)
	return total

## The lightest catalogued material, or `INF` with none — what the smallest press can add.
static func lightest_positive() -> float:
	var lightest := INF
	for weight in _weights.values():
		if float(weight) > 0.0:
			lightest = minf(lightest, float(weight))
	return lightest
