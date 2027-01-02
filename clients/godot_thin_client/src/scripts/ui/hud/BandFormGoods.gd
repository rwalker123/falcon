class_name BandFormGoods

## The goods list a Scout pack or a shipment is loaded from, as plain rows: counts as numbers beside
## their words. Makes no nodes.

const F = preload("res://src/scripts/ui/hud/hud_form_vocab.gd")


## `state.goods` are the goods the band holds (`key, name, id, held, amount, ceiling, weight_words,
## batches, open`); `title` heads the list.
static func block(title: String, state: Dictionary) -> Dictionary:
	var rows: Array = []
	for good: Dictionary in state.get("goods", []):
		if float(good["held"]) <= 0.0:
			continue
		var row := _row(good, String(good["name"]), String(good["id"]), state)
		var batches: Array = good.get("batches", [])
		row["graded"] = batches.size() > 1
		row["open"] = bool(good.get("open", false))
		rows.append(row)
		if not row["open"]:
			continue
		for batch: Dictionary in batches:
			if float(batch["held"]) <= 0.0:
				continue
			var grade := _row(batch, F.GRADE % [String(batch["name"]), amount_text(float(batch["held"]))], "", state)
			grade["grade"] = true
			rows.append(grade)
	var mass := float(state.get("mass", 0.0))
	var cap := float(state.get("cap", 0.0))
	return {"kind": "goods", "title": title, "rows": rows,
		"empty": F.NOTHING_HELD if rows.is_empty() else "",
		"pack": {"mass": mass, "cap": cap, "words": F.CARRIED % [amount_text(mass), amount_text(cap)],
			"full": bool(state.get("full", false)), "over": bool(state.get("over", false))}}


## An amount as the forms show it: one decimal, none when whole. Display only.
static func amount_text(value: float) -> String:
	return (HudCraftingVocab.BATCH_AMOUNT_FORMAT % value).trim_suffix(".0")


static func _row(good: Dictionary, name: String, id: String, state: Dictionary) -> Dictionary:
	var held := float(good["held"])
	var amount := float(good["amount"])
	var ceiling := float(good["ceiling"])
	var add_reason := _add_reason(amount, held, ceiling, float(state.get("epsilon", 0.0)))
	return {"key": String(good["key"]), "name": name,
		"art": "" if id == "" else F.ART_GOODS_PREFIX + id,
		"held": held, "held_words": F.HELD % amount_text(held), "amount": amount, "ceiling": ceiling,
		"minus_reason": HudComposeVocab.COMPOSE_CARGO_NONE_PACKED_REASON if amount <= 0.0 else "",
		"plus_reason": add_reason,
		"all_reason": _add_reason(amount, held, float(good.get("all", ceiling)), float(state.get("epsilon", 0.0))),
		"tooltip": String(good.get("tooltip", "")), "graded": false, "open": false, "grade": false}


## Why no more can be loaded, or "".
static func _add_reason(amount: float, held: float, ceiling: float, epsilon: float) -> String:
	if amount < ceiling - epsilon:
		return ""
	if amount >= held - epsilon:
		return HudComposeVocab.TRADE_CARGO_ALL_LOADED_REASON
	return HudComposeVocab.TRADE_PACK_FULL_REASON


## Under a party's count: how many can be ordered out, and how many of those sent come off their work.
static func can_go_words(workers: int, state: Dictionary) -> String:
	var words := HudFormVocab.OF_CAN_GO % int(state["idle"])
	var taken := taken_words(workers, state)
	return words if taken == "" else words + "\n" + taken


## `takes 3 from work` where the party is bigger than the free hands, else `""`.
static func taken_words(workers: int, state: Dictionary) -> String:
	var past := workers - int(state.get("free", state.get("idle", workers)))
	return HudFormVocab.TAKES_FROM_WORK % past if past > 0 else ""
