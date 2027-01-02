class_name PartyPanelModel
extends RefCounted

## **A party's panel**: its heading, whether it takes Move, and its row of pictures (people, where it is bound,
## its food, each good it carries). Data in, Dictionaries out: no nodes, no controllers. The parts are the ones
## `JobRow` draws.

const E = preload("res://src/scripts/ui/hud/hud_expedition_vocab.gd")

## Marks the people part of a party, so its row is known for one.
const PARTY_KEY := "party"
const PEOPLE := "people"
const BOUND := "bound"
const FOOD := "provisions"
const GOOD_PREFIX := "cargo:"
const MORE := "cargo_more"
const ACCOUNT_FOOD := "food"
const ACCOUNT_FODDER := "fodder"


static func heading(party: Dictionary) -> String:
	var mission := _mission(party)
	return String(E.PARTY_HEADINGS.get(mission, HudFormat.band_name(party)))


## A party that stands where it is sent takes Move. One that re-aims by itself every turn does not: a trade
## party and an envoy at their band, stationed people at their host, recon at the army it follows.
static func takes_move(party: Dictionary) -> bool:
	return E.MISSIONS_THAT_TAKE_MOVE.has(_mission(party)) and not HudFormat.is_recon_party(party)


## `gathered` is `{destination, stage, food}`: the bound band's name and stage id, and the food carried for
## the road as it is written.
static func parts(party: Dictionary, gathered: Dictionary) -> Array:
	var mission := _mission(party)
	var art := HudObjectVocab.PARTY_TRADE if mission == E.EXPEDITION_MISSION_TRADE \
		else HudObjectVocab.PERSON_SCOUT
	var out: Array = [{JobParts.PART: JobParts.CREW, "id": PEOPLE, "arts": [art], "count": 1, "lit": 1,
		"figure": HudArmyVocab.grouped(int(party.get("size", 0))), "side": E.PARTY_PEOPLE_WORD,
		"action": {}, "tooltip": "", "snug": true, PARTY_KEY: true}]
	var destination := String(gathered.get("destination", ""))
	if destination != "":
		var to := E.PARTY_TO_FORMAT if E.MISSIONS_SENT_TO_A_BAND.has(mission) else E.PARTY_WITH_FORMAT
		# Turned round, what is named is what it is coming away from.
		if String(party.get("expedition_phase", "")).strip_edges().to_lower() == E.EXPEDITION_PHASE_RETURNING:
			to = E.PARTY_FROM_FORMAT
		out.append(_picture(BOUND, HudObjectVocab.place(String(gathered.get("stage", ""))), "", to % destination))
	# Stationed people eat from home, so they carry no food of their own.
	if mission != E.EXPEDITION_MISSION_STATION:
		var turns := float(party.get("turns_of_food", BandFoodStatus.UNLIMITED_TURNS))
		var food := _picture(FOOD, HudObjectVocab.goods(ACCOUNT_FOOD), String(gathered.get("food", "")),
			E.PARTY_FOOD_SIDE % DetailFormat.food_turns_text(turns), E.PARTY_FOOD_TOOLTIP)
		food["danger_side"] = BandFoodStatus.is_critical(turns)
		out.append(food)
	out.append_array(_goods(party))
	return out


## The goods carried, the most first: `{account, amount, figure}`.
static func carried(party: Dictionary) -> Array:
	var out: Array = []
	var food := float(party.get("expedition_cargo_food", 0.0))
	if SourceForecast.has_component(food):
		out.append({"account": ACCOUNT_FOOD, "amount": food, "figure": HudCraftingVocab.BATCH_AMOUNT_FORMAT % food})
	var fodder := DetailFormat.shipment_cargo_fodder(party)
	if fodder >= SourceForecast.FODDER_FLOW_MIN:
		out.append({"account": ACCOUNT_FODDER, "amount": fodder, "figure": SourceForecast.format_fodder(fodder)})
	for row_variant in party.get("expedition_cargo_materials", []):
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		var id := String(row.get(HudCraftingVocab.BATCH_MATERIAL_ID_KEY, "")).strip_edges()
		var amount := float(row.get(HudCraftingVocab.BATCH_AMOUNT_KEY, 0.0))
		if id != "" and SourceForecast.has_component(amount):
			out.append({"account": id, "amount": amount, "figure": HudCraftingVocab.BATCH_AMOUNT_FORMAT % amount})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["amount"]) > float(b["amount"]) if a["amount"] != b["amount"] \
			else String(a["account"]) < String(b["account"]))
	return out


## Every good carried as words, the most first: `13.6 food · 11.0 hide`.
static func carried_words(party: Dictionary) -> String:
	var said := PackedStringArray()
	for good: Dictionary in carried(party):
		said.append(E.PARTY_MORE_ENTRY % [String(good["figure"]),
			HudStoresVocab.good_title(String(good["account"])).to_lower()])
	return E.PARTY_GOODS_JOIN.join(said)


## `parts` with the goods past the first `most` folded into one `N more`, whose hover lists them.
static func folded(parts_shown: Array, most: int) -> Array:
	var out: Array = []
	var rest := PackedStringArray()
	var goods := 0
	for data: Dictionary in parts_shown:
		if not String(data["id"]).begins_with(GOOD_PREFIX):
			out.append(data)
			continue
		goods += 1
		if goods <= most:
			out.append(data)
		else:
			rest.append(String(data["said"]))
	if not rest.is_empty():
		out.append({JobParts.PART: JobParts.WORDS, "id": MORE, "label": "",
			"figure": E.PARTY_MORE_FORMAT % rest.size(), "action": {}, "tooltip": "\n".join(rest)})
	return out


## As many goods as `fits` allows, at least one.
static func fitted(parts_shown: Array, fits: Callable) -> Array:
	var most := parts_shown.filter(func(data: Dictionary) -> bool:
		return String(data["id"]).begins_with(GOOD_PREFIX)).size()
	var out := folded(parts_shown, most)
	while most > 1 and not bool(fits.call(out)):
		most -= 1
		out = folded(parts_shown, most)
	return out


## Whether these are a party's parts: its goods are folded to the row's width.
static func is_party(parts_shown: Array) -> bool:
	return not parts_shown.is_empty() and (parts_shown[0] as Dictionary).has(PARTY_KEY)


static func _goods(party: Dictionary) -> Array:
	var out: Array = []
	for good: Dictionary in carried(party):
		var account := String(good["account"])
		var name := HudStoresVocab.good_title(account)
		# Food to hand over is told apart from the party's own.
		var word := name.to_lower()
		if account == ACCOUNT_FOOD:
			word = E.PARTY_TRADE_FOOD_WORD if _mission(party) == E.EXPEDITION_MISSION_TRADE else E.PARTY_GIFT_FOOD_WORD
		var part := _picture(GOOD_PREFIX + account, HudObjectVocab.goods(account), String(good["figure"]),
			word,
			E.PARTY_GOOD_TOOLTIP % [name, DetailFormat.shipment_cargo_mass(party)])
		part["said"] = E.PARTY_MORE_ENTRY % [String(good["figure"]), name.to_lower()]
		out.append(part)
	return out


static func _picture(id: String, art: String, figure: String, side: String, tooltip: String = "") -> Dictionary:
	return {JobParts.PART: JobParts.YIELD, "id": id, "art": art, "figure": figure, "side": side,
		"tooltip": tooltip, "snug": true}


static func _mission(party: Dictionary) -> String:
	return String(party.get("expedition_mission", "")).strip_edges().to_lower()
