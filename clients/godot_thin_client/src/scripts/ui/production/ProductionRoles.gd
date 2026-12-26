class_name ProductionRoles
extends RefCounted

## **WHAT A GOOD IS FOR, joined out of published fields** — the role line under a good's name, and a
## bench tool's benefit against bare hands. All-`static`, stateless; every join is against the
## `ProductionBook`. A join that finds nothing renders no line rather than an invented one.
##
## A TOOL names the material line it bounds (and, where the equipment config carries the numbers, what
## it buys), a STOCK recipe names the characteristic its input is SPENT worst-first on, and a KIT names
## the craft that makes it.

## The role line for a good's suggested `offer`: a tool's benefit, else the material line it serves, a
## stock recipe's craft and spend axis, else the craft that makes it. `""` when nothing joins.
static func role_line(offer: Dictionary, book: ProductionBook) -> String:
	var group := String(offer.get(HudCraftingVocab.OFFER_GROUP_KEY, ""))
	var recipe := book.recipe(String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, "")))
	if group == HudCraftingVocab.GROUP_TOOL:
		var benefit := tool_benefit(offer, book)
		if not benefit.is_empty():
			return String(benefit[HudProductionVocab.LINE])
		var served := tool_material_names(String(offer.get(HudCraftingVocab.OFFER_OUTPUT_ITEM_ID_KEY, "")), book)
		if served != "":
			return HudCraftingVocab.ROLE_TOOL_FORMAT % served
	var craft_name := book.craft_name(String(recipe.get(HudCraftingVocab.MATERIAL_CRAFT_KEY, "")))
	if group == HudCraftingVocab.GROUP_STOCK:
		for input_variant in recipe.get(HudCraftingVocab.RECIPE_INPUTS_KEY, []):
			if not (input_variant is Dictionary):
				continue
			var axis := String((input_variant as Dictionary).get("reads_axis", ""))
			if axis == "":
				continue
			if craft_name == "":
				return HudCraftingVocab.ROLE_STOCK_NO_CRAFT_FORMAT % axis
			return HudCraftingVocab.ROLE_STOCK_FORMAT % [craft_name, axis]
	return craft_name

## Every material a bench tool serves (a tool bounds a craft LINE: the loom serves fibre AND cordage).
static func tool_materials(item_id: String, book: ProductionBook) -> Array[Dictionary]:
	var served: Array[Dictionary] = []
	if item_id == "":
		return served
	for material_variant in book.materials:
		if material_variant is Dictionary and String((material_variant as Dictionary).get(
				HudCraftingVocab.MATERIAL_TOOL_ITEM_ID_KEY, "")) == item_id:
			served.append(material_variant)
	return served

## The served materials' ids joined for a clause: `fibre and cordage`, `hide, leather and bone`.
static func tool_material_names(item_id: String, book: ProductionBook) -> String:
	var ids: Array[String] = []
	for material in tool_materials(item_id, book):
		ids.append(String(material.get(HudCraftingVocab.MATERIAL_ID_KEY, "")))
	if ids.size() <= 1:
		return "".join(ids)
	var last: String = ids.pop_back()
	return HudCraftingVocab.ROLE_TOOL_LIST_FORMAT % [HudCraftingVocab.ROLE_TOOL_LIST_SEPARATOR.join(ids), last]

## A tool's declared craft stat off the parsed equipment config — the first tier's value, else the
## item's own; `NAN` when the config does not carry it (never a guessed number).
static func tool_stat(config: Dictionary, item_id: String, stat: String) -> float:
	var items: Variant = config.get(HudCraftingVocab.EQUIPMENT_ITEMS_KEY, {})
	if not (items is Dictionary) or not (items as Dictionary).has(item_id):
		return NAN
	var item: Dictionary = (items as Dictionary)[item_id]
	var layers: Array = []
	var tiers: Variant = item.get(HudCraftingVocab.EQUIPMENT_TIERS_KEY, [])
	if tiers is Array and not (tiers as Array).is_empty():
		layers.append((tiers as Array)[0])
	layers.append(item)
	for layer in layers:
		if not (layer is Dictionary):
			continue
		for effect in (layer as Dictionary).get(HudCraftingVocab.EQUIPMENT_EFFECTS_KEY, []):
			if effect is Dictionary and String((effect as Dictionary).get(
					HudCraftingVocab.EQUIPMENT_STAT_KEY, "")) == stat:
				return float((effect as Dictionary).get(HudCraftingVocab.EQUIPMENT_EQUIPPED_KEY, NAN))
	return NAN

## The rating word a 0..1 reading falls in, off the published legend (never a table typed here).
static func band_name_at(value: float, book: ProductionBook) -> String:
	var band_name := ""
	for band_variant in book.legend:
		if not (band_variant is Dictionary):
			continue
		var band: Dictionary = band_variant
		if value >= float(band.get(HudCraftingVocab.BAND_LEGEND_FROM_KEY, 0.0)):
			band_name = String(band.get(HudCraftingVocab.BAND_LEGEND_NAME_KEY, ""))
	return band_name

static func _speed_text(multiple: float) -> String:
	var rounded := snappedf(multiple, HudCraftingVocab.ROLE_TOOL_SPEED_STEP)
	if is_equal_approx(rounded, roundf(rounded)):
		return str(int(roundf(rounded)))
	return "%.1f" % rounded

## **WHAT A BENCH TOOL BUYS AGAINST BARE HANDS** — `{line, tooltip}`, or `{}` when any number the claim
## stands on is not on the wire (the caller then states only the material it bounds).
static func tool_benefit(offer: Dictionary, book: ProductionBook) -> Dictionary:
	if String(offer.get(HudCraftingVocab.OFFER_GROUP_KEY, "")) != HudCraftingVocab.GROUP_TOOL:
		return {}
	var item_id := String(offer.get(HudCraftingVocab.OFFER_OUTPUT_ITEM_ID_KEY, ""))
	var served := tool_materials(item_id, book)
	var material: Dictionary = served[0] if not served.is_empty() else {}
	var config := book.equipment_config
	if material.is_empty() or config.is_empty():
		return {}
	var tool_speed := tool_stat(config, item_id, HudCraftingVocab.STAT_CRAFT_SPEED)
	var ceiling := tool_stat(config, item_id, HudCraftingVocab.STAT_CRAFT_QUALITY_CEILING)
	var hand_rate := float(material.get(HudCraftingVocab.MATERIAL_HAND_RATE_KEY, 0.0))
	if is_nan(tool_speed) or is_nan(ceiling) or hand_rate <= 0.0:
		return {}
	var band := band_name_at(ceiling, book)
	if band == "":
		return {}
	var craft_name := book.craft_name(String(material.get(HudCraftingVocab.MATERIAL_CRAFT_KEY, "")))
	var served_names := tool_material_names(item_id, book)
	var line_subject := craft_name if craft_name != "" else served_names.capitalize()
	var tooltip_subject := craft_name.to_lower() if craft_name != "" else served_names
	var speed := _speed_text(tool_speed / hand_rate)
	var parts: Array[String] = [HudCraftingVocab.ROLE_TOOL_SPEED_FORMAT % [line_subject, speed]]
	var efficiency := tool_stat(config, item_id, HudCraftingVocab.STAT_CRAFT_MATERIAL_EFFICIENCY)
	var saved_percent := 0 if is_nan(efficiency) else int(roundf((1.0 - efficiency) * 100.0))
	var saving_clause := ""
	if saved_percent > 0:
		parts.append(HudCraftingVocab.ROLE_TOOL_SAVING_FORMAT % [saved_percent, served_names])
		saving_clause = HudCraftingVocab.ROLE_TOOL_TOOLTIP_SAVING_FORMAT % [saved_percent, served_names]
	parts.append(HudCraftingVocab.ROLE_TOOL_QUALITY_FORMAT % band)
	var hand_clause := ""
	if bool(material.get(HudCraftingVocab.MATERIAL_HAND_WORKABLE_KEY, false)):
		var hand_band := band_name_at(float(material.get(HudCraftingVocab.MATERIAL_HAND_CEILING_KEY, 0.0)), book)
		if hand_band != "":
			hand_clause = HudCraftingVocab.ROLE_TOOL_TOOLTIP_HAND_FORMAT % hand_band
	var tool_name := String(offer.get(HudCraftingVocab.OFFER_DISPLAY_NAME_KEY, item_id)).to_lower()
	return {
		HudProductionVocab.LINE: HudCraftingVocab.ROLE_TOOL_SEPARATOR.join(parts),
		HudProductionVocab.TOOLTIP: HudCraftingVocab.ROLE_TOOL_TOOLTIP_FORMAT % [tool_name, tooltip_subject, speed,
			saving_clause, band, hand_clause],
	}
