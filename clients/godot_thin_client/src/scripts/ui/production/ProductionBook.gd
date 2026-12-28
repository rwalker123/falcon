class_name ProductionBook
extends RefCounted

## **THE PER-WORLD CRAFTING CATALOGUES the Production overlay reads** — the materials, the shared
## rating vocabulary, the recipe book, the viewer's craft tracks and the equipment config. One holder
## so the model, the rail and both detail views join against the SAME lists and cannot disagree about
## what a recipe makes.
##
## Ingested the way `ProductionController` ingests them: a non-Array leaves the last value standing,
## because a delta carries a section only when it changed and absence means "unchanged", never "the
## world has none".

var materials: Array = []
var legend: Array = []
var recipes: Array = []
var craft_knowledge: Array = []
## The parsed `equipmentConfigJson`; a bench tool's craft stats are read from it.
var equipment_config: Dictionary = {}
## The sim's `stock_warning` levers: the turns of run-out at which a good reads as danger, warn, or wears a count.
var stock_warning: Dictionary = {}

func set_catalogues(new_materials: Variant, new_legend: Variant, new_recipes: Variant,
		new_craft_knowledge: Variant) -> void:
	if new_materials is Array:
		materials = new_materials
	if new_legend is Array:
		legend = new_legend
	if new_recipes is Array:
		recipes = new_recipes
	if new_craft_knowledge is Array:
		craft_knowledge = _player_tracks(new_craft_knowledge)

func set_stock_warning(warning: Variant) -> void:
	if warning is Dictionary:
		stock_warning = warning

func set_equipment_config(json: Variant) -> void:
	if not (json is String) or String(json).is_empty():
		return
	var parsed: Variant = JSON.parse_string(String(json))
	equipment_config = parsed if parsed is Dictionary else {}

func recipe(recipe_id: String) -> Dictionary:
	for entry in recipes:
		if entry is Dictionary and String((entry as Dictionary).get(
				HudCraftingVocab.RECIPE_ID_KEY, "")) == recipe_id:
			return entry
	return {}

func material(material_id: String) -> Dictionary:
	for entry in materials:
		if entry is Dictionary and String((entry as Dictionary).get(
				HudCraftingVocab.MATERIAL_ID_KEY, "")) == material_id:
			return entry
	return {}

func craft_track(craft_id: String) -> Dictionary:
	for entry in craft_knowledge:
		if entry is Dictionary and String((entry as Dictionary).get(
				HudCraftingVocab.CRAFT_KNOWLEDGE_CRAFT_ID_KEY, "")) == craft_id:
			return entry
	return {}

## The craft's own name as the sim spells it, else empty — the client never maps a craft id to English.
func craft_name(craft_id: String) -> String:
	return String(craft_track(craft_id).get(HudCraftingVocab.CRAFT_KNOWLEDGE_DISPLAY_NAME_KEY, ""))

## **WHAT A RECIPE MAKES, AS GOOD KEYS** — `[{key, amount}]`. An equipment output keys by its item id
## and a material output by `material:<id>`, the same keys `ProductionModel` names a tile by.
func outputs_of(recipe_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for output_variant in recipe(recipe_id).get(HudCraftingVocab.RECIPE_OUTPUTS_KEY, []):
		if not (output_variant is Dictionary):
			continue
		var output: Dictionary = output_variant
		var equipment_id := String(output.get(HudCraftingVocab.RECIPE_OUTPUT_EQUIPMENT_ID_KEY, ""))
		var material_id := String(output.get(HudCraftingVocab.RECIPE_OUTPUT_MATERIAL_ID_KEY, ""))
		var amount := float(output.get(HudCraftingVocab.RECIPE_OUTPUT_AMOUNT_KEY, 0.0))
		if equipment_id != "":
			out.append({HudProductionVocab.KEY: equipment_id, HudProductionVocab.AMOUNT: amount})
		elif material_id != "":
			out.append({HudProductionVocab.KEY: HudCraftingVocab.LEDGER_MATERIAL_ROW_KEY_FORMAT % material_id,
				HudProductionVocab.AMOUNT: amount})
	return out

## The player's own tracks, filtered here once. The wire carries the viewer's alone, so this is
## defence in depth — the rail must never end up quoting another people's Tanning.
func _player_tracks(tracks: Array) -> Array:
	var kept: Array = []
	for track_variant in tracks:
		if track_variant is Dictionary and int((track_variant as Dictionary).get(
				HudCraftingVocab.CRAFT_KNOWLEDGE_FACTION_KEY, -1)) == HudConst.PLAYER_FACTION_ID:
			kept.append(track_variant)
	return kept
