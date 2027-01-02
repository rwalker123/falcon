class_name ScoutFormModel

## The scouting party's form as data: who goes, their kit, what they do on meeting strangers and the pack
## for them. Static; makes no nodes.

const F = preload("res://src/scripts/ui/hud/hud_form_vocab.gd")


static func build(state: Dictionary) -> Dictionary:
	var workers := int(state["workers"])
	var idle := int(state["idle"])
	var strangers := String(state["strangers"])
	var blocks: Array = [
		{"kind": "party", "side": 0, "art": HudObjectVocab.PERSON_SCOUT, "art_tall": F.SCOUT_ART_HEIGHT,
			"count": workers, "min": HudConst.WORKER_STEP, "max": idle, "words": BandFormGoods.can_go_words(workers, state), "tooltip": ""},
	]
	var kit: Dictionary = state.get("kit", {})
	if not kit.is_empty():
		var sight := int(kit["sight"])
		var held := int(kit["held"])
		var crew := int(kit["crew"])
		blocks.append({"kind": "kit", "side": 0, "name": kit["name"],
			"art": "" if String(kit["lead_item"]) == "" else F.ART_ITEM_PREFIX + String(kit["lead_item"]),
			"count": int(kit["count"]), "index": int(kit["index"]),
			"line": "" if sight <= 0 else (F.SEES_ONE if sight == 1 else F.SEES % sight),
			"short": F.KIT_READY % [held, crew] if held < crew else "", "tooltip": kit["tooltip"],
			"names": kit.get("names", []),
			"arts": (kit.get("leads", []) as Array).map(func(lead: String) -> String:
				return "" if lead == "" else F.ART_ITEM_PREFIX + lead),
			# The longest the lines under the name can read.
			"widest": [F.SEES % F.WIDEST_COUNT, F.KIT_READY % [F.WIDEST_COUNT, F.WIDEST_COUNT]]})
	blocks.append({"kind": "pick", "side": 1, "id": "strangers", "title": F.STRANGERS_TITLE, "chosen": strangers,
		"options": [
			_option(HudDealingsVocab.STRANGERS_KEEP, F.STRANGERS_KEEP_WORD, HudDealingsVocab.SCOUT_STRANGERS_KEEP_HINT),
			_option(HudDealingsVocab.STRANGERS_GIVE, F.STRANGERS_GIVE_WORD, HudDealingsVocab.SCOUT_STRANGERS_GIVE_HINT),
			_option(HudDealingsVocab.STRANGERS_OFFER, F.STRANGERS_OFFER_WORD,
				HudDealingsVocab.SCOUT_STRANGERS_OFFER_HINT)]})
	if strangers != HudDealingsVocab.STRANGERS_KEEP:
		var goods := BandFormGoods.block("", state)
		goods["side"] = 1
		blocks.append(goods)
	var reason := String(state.get("no_hands", ""))
	if reason == "" and strangers != HudDealingsVocab.STRANGERS_KEEP and not bool(state.get("packed", false)):
		reason = F.NEEDS_GIFT
	return {"mission": HudComposeVocab.COMPOSE_MISSION_SCOUT, "title": F.TITLE_SCOUT,
		"quiet": F.FROM % String(state["from"]), "blocks": blocks,
		"go": {"label": F.GO_SCOUT, "enabled": reason == "", "reason": reason,
			"tooltip": HudComposeVocab.SEND_EXPEDITION_HINT, "meta": HudWidgets.SEND_EXPEDITION_CONFIRM_META}}


static func _option(id: String, word: String, tip: String, reason: String = "") -> Dictionary:
	return {"id": id, "word": word, "tooltip": tip, "reason": reason}
