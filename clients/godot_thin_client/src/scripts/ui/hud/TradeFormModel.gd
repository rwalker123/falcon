class_name TradeFormModel

## The trade party's form as data: where to, how it is sent, who carries it, what is given and what is
## asked. Static; makes no nodes.

const F = preload("res://src/scripts/ui/hud/hud_form_vocab.gd")


static func build(state: Dictionary) -> Dictionary:
	var model := {"mission": HudComposeVocab.COMPOSE_MISSION_TRADE, "title": F.TITLE_TRADE,
		"quiet": F.FROM % String(state["from"])}
	var mode := String(state["mode"])
	var proposing := mode == HudDealingsVocab.TRADE_MODE_PROPOSE
	var go := {"label": F.GO_PROPOSE if proposing else F.GO_SEND, "enabled": false, "reason": "",
		"tooltip": HudDealingsVocab.TRADE_PROPOSE_HINT if proposing
			else HudComposeVocab.SEND_TRADE_EXPEDITION_HINT,
		"meta": HudWidgets.SEND_TRADE_CONFIRM_META}
	model["go"] = go
	# A shipment needs a band to go to.
	if not bool(state["knows_any"]):
		go["reason"] = HudComposeVocab.COMPOSE_DESTINATION_NO_TIES
		model["blocks"] = []
		return model
	var idle := int(state["idle"])
	var workers := int(state["workers"])
	var destination: Dictionary = state.get("destination", {})
	var blocks: Array = [_to(destination),
		{"kind": "party", "side": -1, "art": HudObjectVocab.PARTY_TRADE, "art_tall": F.PARTY_ART_HEIGHT,
			"count": workers, "min": HudConst.WORKER_STEP, "max": maxi(idle, HudConst.WORKER_STEP),
			"words": F.OF_IDLE % idle, "max_reason": HudComposeVocab.TRADE_PORTERS_AT_MAX_REASON,
			"tooltip": HudComposeVocab.TRADE_PORTERS_SUB_FORMAT % [workers, idle,
				HudCraftingVocab.BATCH_AMOUNT_FORMAT % float(state["carry"])]},
		_mode_pick(state, mode)]
	var goods := BandFormGoods.block(F.GIVE_TITLE, state)
	goods["side"] = 0
	blocks.append(goods)
	if proposing:
		blocks.append(_ask(state))
	model["blocks"] = blocks
	var reasons := PackedStringArray()
	if destination.is_empty():
		reasons.append(HudDealingsVocab.TRADE_PROPOSE_NEEDS_DESTINATION if proposing
			else HudComposeVocab.TRADE_SEND_NEEDS_DESTINATION)
	if proposing and not bool(state["asks"]):
		reasons.append(HudDealingsVocab.TRADE_PROPOSE_NEEDS_ASK)
	var mass := float(state["mass"])
	var cap := float(state["cap"])
	if not proposing and (goods["rows"] as Array).is_empty():
		reasons = PackedStringArray([HudComposeVocab.COMPOSE_CARGO_NO_STORES])
	elif mass <= 0.0:
		if not proposing:
			reasons.append(HudComposeVocab.TRADE_SEND_NEEDS_CARGO)
	elif cap > 0.0 and mass > cap:
		reasons.append(HudComposeVocab.COMPOSE_CARGO_OVER_CAP_REASON)
	go["reason"] = HudComposeVocab.TRADE_SEND_REASON_SEPARATOR.join(reasons)
	go["enabled"] = reasons.is_empty()
	return model


static func _to(destination: Dictionary) -> Dictionary:
	if destination.is_empty():
		return {"kind": "to", "side": -1, "unset": true, "art": HudObjectVocab.PLACE_CAMP, "name": F.CHOOSE_WHO,
			"line": "", "tooltip": ""}
	var distance := int(destination.get("distance", -1))
	var bearing := String(destination.get("bearing", ""))
	var line := ""
	if distance == 0:
		line = F.DESTINATION_HERE
	elif distance > 0:
		line = (F.HEX_AWAY % bearing if distance == 1 else F.HEXES_AWAY % [distance, bearing]).strip_edges()
	return {"kind": "to", "side": -1, "unset": false, "art": HudObjectVocab.PLACE_CAMP,
		"name": destination["name"], "line": line, "tooltip": destination["tooltip"]}


static func _mode_pick(state: Dictionary, mode: String) -> Dictionary:
	var hostile := String(state.get("hostile_reason", ""))
	var propose := String(state.get("propose_reason", ""))
	return {"kind": "pick", "side": -1, "id": "mode", "title": F.AS_TITLE, "chosen": mode, "options": [
		{"id": HudDealingsVocab.TRADE_MODE_GIFT, "word": F.AS_GIFT,
			"tooltip": HudDealingsVocab.TRADE_MODE_GIFT_HINT, "reason": ""},
		{"id": HudDealingsVocab.TRADE_MODE_OFFER, "word": F.AS_OFFER,
			"tooltip": HudDealingsVocab.TRADE_MODE_OFFER_HINT, "reason": hostile},
		{"id": HudDealingsVocab.TRADE_MODE_PROPOSE, "word": F.AS_TRADE,
			"tooltip": HudDealingsVocab.TRADE_MODE_PROPOSE_HINT, "reason": propose}]}


static func _ask(state: Dictionary) -> Dictionary:
	var rows: Array = []
	for good: Dictionary in state.get("ask", []):
		var amount := float(good["amount"])
		rows.append({"key": good["key"], "name": good["name"], "art": F.ART_GOODS_PREFIX + String(good["id"]),
			"amount": amount, "minus_reason": HudComposeVocab.COMPOSE_CARGO_NONE_PACKED_REASON if amount <= 0.0
				else ""})
	return {"kind": "ask", "side": 1, "title": F.ASK_TITLE, "rows": rows}
