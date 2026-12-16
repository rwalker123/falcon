class_name WorkTradeModel
extends RefCounted

## **THE SELECTED BAND'S TRADE, AS ONE MODEL** (`docs/plan_work_trails.md` "Trade") — the local-exchange links
## to its pooling partners, the goods each way, and its trade parties in flight. The work bar's Trade chip,
## the trails layer and the hex card all read this one dictionary. All-`static`.
##
## ⛔ **IT DERIVES NO AMOUNT PER LINK.** Pooling is an anonymous pool (`ExchangeNetworkRenderer`): the sim
## never decided "A's stone went to B". What is exact is the selected band's OWN net per good this turn, so
## direction lives on the good — a good netted in flows toward the camp on every link, a good netted out
## flows away — and no link is ever given a figure of its own.
##
## ⛔ **EVERY GOOD, NEVER FOOD ALONE.** A good is a `TradeLedger` commodity: food (`provisions`), fodder, or
## a material at whatever rating. Goods are never summed across commodities.
##
## A link is built only to a partner the map shows (`MapView._unit_hidden_by_fog`), exactly as the minimap's
## Trade network layer does; a partner it cannot place has no link, though the chip still counts the exchange.

# ---- the model's keys ------------------------------------------------------------------------------
const KEY_KIND := "kind"
const KEY_LINKS := "links"
const KEY_GOODS := "goods"
const KEY_PARTIES := "parties"
const KEY_CAMP_TILE := "camp_tile"
const KEY_SENTENCE := "sentence"
const KEY_LOCAL_TEXT := "local_text"
const KEY_ROUTE_TEXT := "route_text"

## One link: the partner's band, its tile, and the polyline from the partner to the camp.
const LINK_BAND := "band"
const LINK_TILE := "tile"
const LINK_POINTS := "points"

## One good the selected band nets this turn: the account id its dots are coloured by, the word, and the
## signed net.
const GOOD_ID := "id"
const GOOD_LABEL := "label"
const GOOD_NET := "net"

## One trade party: its hands, where it is, the polyline camp → party → destination, what it carries and
## whether it is heading home.
const PARTY_ENTITY := "entity"
const PARTY_HANDS := "hands"
const PARTY_TILE := "tile"
const PARTY_POINTS := "points"
const PARTY_CARGO := "cargo"
const PARTY_RETURNING := "returning"
const PARTY_TEXT := "text"
const PARTY_CARGO_TEXT := "cargo_text"
const PARTY_DEST_NAME := "dest_name"

## A cargo entry / a stream's fields.
const CARGO_ID := "id"
const CARGO_AMOUNT := "amount"
const STREAM_COLOR := "color"
const STREAM_RATE := "rate"
const STREAM_FORWARD := "forward"
const STREAM_INDEX := "index"
const STREAM_ID := "id"

## The hex card's rows: `{name, figure, sub}`.
const CARD_NAME := "name"
const CARD_FIGURE := "figure"
const CARD_SUB := "sub"

## A segment longer than this share of a horizontally wrapping map is a wrap artifact (the same rule
## `ExchangeNetworkRenderer.WRAP_SKIP_FRACTION` states).
const WRAP_SKIP_FRACTION := 0.4
## Two points closer than this share of a hex radius are one point: a party standing in the camp has no
## leg to draw.
const SAME_POINT_FACTOR := 0.5

## Build the model for `band` (the selected player band), `{}` when there is nothing to show.
static func build(view: MapView, band: Dictionary, radius: float, origin: Vector2, camp: Vector2) -> Dictionary:
	if band.is_empty() or bool(band.get("is_expedition", false)):
		return {}
	var by_band := _visible_bands(view)
	var goods := local_goods(band)
	var parties := _parties(view, band, by_band, radius, origin, camp)
	var has_pool := not TradeLedger.pooling_links(band).is_empty()
	var shipments := route_goods(band)
	if not has_pool and TradeLedger.crossings(band).is_empty() and parties.is_empty():
		return {}
	var links := _links(view, band, by_band, radius, origin, camp)
	var local_text := ""
	if not goods.is_empty():
		local_text = HudWorkTrailsVocab.TRADE_LOCAL_FORMAT % [DetailFormat.TRANSFER_LABEL_LOCAL, goods_text(goods)]
	var route_parts: Array[String] = []
	for party in parties:
		route_parts.append(String(party[PARTY_TEXT]))
	if parties.is_empty() and not shipments.is_empty():
		route_parts.append(HudWorkTrailsVocab.TRADE_SHIPMENT_FORMAT % goods_text(shipments))
	var route_text := ""
	if not route_parts.is_empty():
		route_text = HudWorkTrailsVocab.TRADE_ROUTE_FORMAT % [DetailFormat.TRANSFER_LABEL_ROUTE,
			HudWorkTrailsVocab.TRADE_ROUTE_JOIN.join(PackedStringArray(route_parts))]
	var sentence_parts: Array[String] = [WorkOverlayModel.kind_label(HudWorkTrailsVocab.KIND_TRADE)]
	if local_text != "":
		sentence_parts.append(local_text)
	if route_text != "":
		sentence_parts.append(route_text)
	var hands := 0
	for party in parties:
		hands += int(party[PARTY_HANDS])
	var headline: Array = goods if not goods.is_empty() else shipments
	var kind := {
		WorkOverlayModel.KIND_ID: HudWorkTrailsVocab.KIND_TRADE,
		WorkOverlayModel.KIND_LABEL: WorkOverlayModel.kind_label(HudWorkTrailsVocab.KIND_TRADE),
		WorkOverlayModel.KIND_COLOR: HudStyle.TRADE,
		WorkOverlayModel.KIND_HANDS: hands,
		WorkOverlayModel.KIND_WANTED: hands,
		WorkOverlayModel.KIND_HAS_WANTED: false,
		WorkOverlayModel.KIND_RATE_TEXT: (HudWorkTrailsVocab.TRADE_RATE_FORMAT % [HudWorkTrailsVocab.TRADE_NO_HANDS_GLYPH, good_text(headline[0])]) if not headline.is_empty() else "",
		WorkOverlayModel.KIND_BUILDS: 0,
		WorkOverlayModel.KIND_HANDS_TEXT: "" if hands > 0 else HudWorkTrailsVocab.TRADE_NO_HANDS_GLYPH,
		WorkOverlayModel.KIND_TOOLTIP: HudWorkTrailsVocab.TOOLTIP_SEPARATOR.join(PackedStringArray(sentence_parts)),
	}
	var band_pos: Array = Array(band.get("pos", []))
	return {
		KEY_KIND: kind, KEY_LINKS: links, KEY_GOODS: goods, KEY_PARTIES: parties,
		KEY_LOCAL_TEXT: local_text, KEY_ROUTE_TEXT: route_text,
		KEY_SENTENCE: String(kind[WorkOverlayModel.KIND_TOOLTIP]),
		KEY_CAMP_TILE: Vector2i(int(band_pos[0]), int(band_pos[1])) if band_pos.size() == 2 else Vector2i(-1, -1),
	}

# ---- goods ------------------------------------------------------------------------------------------

## The account id a commodity's dots and words use: food and fodder are the two accounts, a material is its
## own id.
static func account_id(commodity: String) -> String:
	match TradeLedger.commodity_rank(commodity):
		TradeLedger.RANK_FOOD: return HudWorkTrailsVocab.ACCOUNT_FOOD
		TradeLedger.RANK_FODDER: return HudWorkTrailsVocab.ACCOUNT_FODDER
	return commodity

## The goods this band nets through LOCAL EXCHANGE this turn, largest first; a good that nets even is not
## moving and is left out.
static func local_goods(band: Dictionary) -> Array[Dictionary]:
	return _sorted_goods(TradeLedger.moving_goods(band))

## The signed goods its shipments moved this turn (a return already netted against its export).
static func route_goods(band: Dictionary) -> Array[Dictionary]:
	var signed: Array[Dictionary] = []
	for crossing in TradeLedger.net_shipment_crossings(band):
		signed.append(crossing)
	var out: Array[Dictionary] = []
	for good in TradeLedger.group_goods(signed):
		if not TradeLedger.is_even(float(good[TradeLedger.GOOD_NET])):
			out.append(good)
	return _sorted_goods(out)

static func _sorted_goods(goods: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for good in goods:
		var commodity := String(good[TradeLedger.GOOD_COMMODITY])
		out.append({
			GOOD_ID: account_id(commodity),
			GOOD_LABEL: TradeLedger.commodity_label(commodity).to_lower(),
			GOOD_NET: float(good[TradeLedger.GOOD_NET]),
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return absf(float(a[GOOD_NET])) > absf(float(b[GOOD_NET])))
	return out

static func amount_text(value: float) -> String:
	var magnitude := absf(value)
	if is_equal_approx(magnitude, roundf(magnitude)):
		return HudWorkTrailsVocab.TRADE_AMOUNT_WHOLE_FORMAT % int(roundf(magnitude))
	return HudWorkTrailsVocab.TRADE_AMOUNT_FORMAT % magnitude

## `+1.2 food` / `−3 stone`.
static func good_text(good: Dictionary) -> String:
	var net := float(good[GOOD_NET])
	return HudWorkTrailsVocab.TRADE_GOOD_FORMAT % [
		HudWorkTrailsVocab.TRADE_SIGN_IN if net >= 0.0 else HudWorkTrailsVocab.TRADE_SIGN_OUT,
		amount_text(net), String(good[GOOD_LABEL])]

static func goods_text(goods: Array) -> String:
	var parts: Array[String] = []
	for good in goods:
		parts.append(good_text(good))
	return HudWorkTrailsVocab.TRADE_GOOD_JOIN.join(PackedStringArray(parts))

## The streams a trail carries, from goods `[{id, net}]` or cargo `[{id, amount}]`-shaped rows normalised
## to `{id, rate, forward}`: quiet = only the largest, rich = every good. `forward_of` says, per row,
## whether it travels along the polyline's own order.
static func streams(rows: Array, full: bool) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(rows.size()):
		if i > 0 and not full:
			break
		var row: Dictionary = rows[i]
		out.append({
			STREAM_ID: String(row[STREAM_ID]),
			STREAM_COLOR: WorkOverlayModel.account_color(String(row[STREAM_ID])),
			STREAM_RATE: float(row[STREAM_RATE]),
			STREAM_FORWARD: bool(row[STREAM_FORWARD]),
			STREAM_INDEX: i,
		})
	return out

## The streams of a pooling link, whose polyline runs partner → camp: a good netted IN flows forward.
static func link_streams(goods: Array, full: bool) -> Array[Dictionary]:
	var rows: Array = []
	for good in goods:
		rows.append({STREAM_ID: String(good[GOOD_ID]), STREAM_RATE: absf(float(good[GOOD_NET])),
			STREAM_FORWARD: float(good[GOOD_NET]) > 0.0})
	return streams(rows, full)

## The streams of a trade party, whose polyline runs camp → party → destination: outbound flows forward,
## a party heading home flows back.
static func party_streams(party: Dictionary, full: bool) -> Array[Dictionary]:
	var rows: Array = []
	for cargo in party[PARTY_CARGO]:
		rows.append({STREAM_ID: String(cargo[CARGO_ID]), STREAM_RATE: float(cargo[CARGO_AMOUNT]),
			STREAM_FORWARD: not bool(party[PARTY_RETURNING])})
	return streams(rows, full)

# ---- the map ----------------------------------------------------------------------------------------

## Every band the map shows, by band id: the player's own always, another people's only on a visible hex.
static func _visible_bands(view: MapView) -> Dictionary:
	var by_band: Dictionary = {}
	for unit in view.units:
		if bool(unit.get("is_expedition", false)) or view._unit_hidden_by_fog(unit):
			continue
		if Array(unit.get("pos", [])).size() != 2:
			continue
		var band_id := TradeLedger.band_id_of(unit)
		if band_id != HudConst.NO_BAND_ID:
			by_band[band_id] = unit
	return by_band

static func _center_of(view: MapView, unit: Dictionary, radius: float, origin: Vector2) -> Vector2:
	var pos: Array = Array(unit.get("pos", []))
	return view._hex_center_wrapped(int(pos[0]), int(pos[1]), radius, origin)

static func _tile_of(unit: Dictionary) -> Vector2i:
	var pos: Array = Array(unit.get("pos", []))
	return Vector2i(int(pos[0]), int(pos[1]))

static func _is_wrap_artifact(view: MapView, a: Vector2, b: Vector2) -> bool:
	return view._wrap_horizontal and absf(a.x - b.x) > view.last_map_size.x * WRAP_SKIP_FRACTION

static func _links(view: MapView, band: Dictionary, by_band: Dictionary, radius: float, origin: Vector2,
		camp: Vector2) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen: Dictionary = {}
	for link in TradeLedger.pooling_links(band):
		var other := int(link[HudTradeVocab.LINK_BAND_ID])
		if seen.has(other) or not by_band.has(other):
			continue
		seen[other] = true
		var partner: Dictionary = by_band[other]
		var center := _center_of(view, partner, radius, origin)
		if center.distance_to(camp) < radius * SAME_POINT_FACTOR or _is_wrap_artifact(view, center, camp):
			continue
		out.append({LINK_BAND: other, LINK_TILE: _tile_of(partner),
			LINK_POINTS: PackedVector2Array([center, camp])})
	return out

## The selected band's trade parties on the map: `expedition_mission == trade`, detached by this band.
static func _parties(view: MapView, band: Dictionary, by_band: Dictionary, radius: float, origin: Vector2,
		camp: Vector2) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for unit in view.units:
		if not bool(unit.get("is_expedition", false)) or not HudConst.is_player_unit(unit):
			continue
		if not HudBandLaborState.is_trade_party(unit) \
				or int(unit.get("home_band_entity", -1)) != int(band.get("entity", -2)):
			continue
		if Array(unit.get("pos", [])).size() != 2:
			continue
		var returning := String(unit.get("expedition_phase", "")).strip_edges().to_lower() \
			== HudExpeditionVocab.EXPEDITION_PHASE_RETURNING
		var points := PackedVector2Array([camp])
		var here := _center_of(view, unit, radius, origin)
		if here.distance_to(camp) >= radius * SAME_POINT_FACTOR and not _is_wrap_artifact(view, here, camp):
			points.append(here)
		var dest_name := HudFormat.expedition_destination_label(unit)
		var dest_id := int(unit.get("expedition_destination_band", HudConst.NO_BAND_ID))
		if by_band.has(dest_id):
			var dest_unit: Dictionary = by_band[dest_id]
			if dest_name == "":
				dest_name = HudFormat.band_name(dest_unit)
			var dest := _center_of(view, dest_unit, radius, origin)
			var last := points[points.size() - 1]
			if dest.distance_to(last) >= radius * SAME_POINT_FACTOR and not _is_wrap_artifact(view, dest, last):
				points.append(dest)
		var cargo := party_cargo(unit)
		var hands := int(unit.get("size", 0))
		var cargo_text := cargo_words(cargo)
		out.append({
			PARTY_ENTITY: int(unit.get("entity", -1)), PARTY_HANDS: hands, PARTY_TILE: _tile_of(unit),
			PARTY_POINTS: points, PARTY_CARGO: cargo, PARTY_RETURNING: returning,
			PARTY_CARGO_TEXT: cargo_text, PARTY_DEST_NAME: dest_name,
			PARTY_TEXT: _party_text(hands, cargo_text, dest_name, returning),
		})
	return out

static func _party_text(hands: int, cargo_text: String, dest_name: String, returning: bool) -> String:
	if cargo_text == "":
		return HudWorkTrailsVocab.TRADE_PARTY_EMPTY_FORMAT % hands
	if returning:
		return HudWorkTrailsVocab.TRADE_PARTY_HOME_FORMAT % [hands, cargo_text]
	if dest_name == "":
		return HudWorkTrailsVocab.TRADE_PARTY_OUT_UNNAMED_FORMAT % [hands, cargo_text]
	return HudWorkTrailsVocab.TRADE_PARTY_OUT_FORMAT % [hands, cargo_text, dest_name]

## What a party carries, one entry per account (`expedition_cargo_*`), never summed across goods.
static func party_cargo(unit: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	_add_cargo(out, HudWorkTrailsVocab.ACCOUNT_FOOD, float(unit.get("expedition_cargo_food", 0.0)))
	_add_cargo(out, HudWorkTrailsVocab.ACCOUNT_FODDER, float(unit.get("expedition_cargo_fodder", 0.0)))
	for row_variant in unit.get("expedition_cargo_materials", []):
		if row_variant is Dictionary:
			var row: Dictionary = row_variant
			_add_cargo(out, String(row.get("material_id", "")).strip_edges(), float(row.get("amount", 0.0)))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a[CARGO_AMOUNT]) > float(b[CARGO_AMOUNT]))
	return out

static func _add_cargo(into: Array[Dictionary], id: String, amount: float) -> void:
	if id != "" and not TradeLedger.is_even(amount):
		into.append({CARGO_ID: id, CARGO_AMOUNT: amount})

## `20 stone and 4 food`.
static func cargo_words(cargo: Array) -> String:
	var parts: Array[String] = []
	for entry in cargo:
		parts.append(HudWorkTrailsVocab.TRADE_CARGO_FORMAT % [amount_text(float(entry[CARGO_AMOUNT])),
			String(entry[CARGO_ID])])
	return HudWorkTrailsVocab.TRADE_CARGO_JOIN.join(PackedStringArray(parts))

# ---- the hex card -----------------------------------------------------------------------------------

## The Trade rows for `tile`: the whole goods split on the selected band's own hex, and one row naming the
## cargo and destination on a trade party's hex.
static func card_rows(trade: Dictionary, tile: Vector2i) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if trade.is_empty():
		return out
	var kind: Dictionary = trade[KEY_KIND]
	if tile == trade[KEY_CAMP_TILE]:
		var parts: Array[String] = []
		for key in [KEY_LOCAL_TEXT, KEY_ROUTE_TEXT]:
			if String(trade[key]) != "":
				parts.append(String(trade[key]))
		out.append({CARD_NAME: String(kind[WorkOverlayModel.KIND_LABEL]),
			CARD_FIGURE: String(kind[WorkOverlayModel.KIND_RATE_TEXT]),
			CARD_SUB: HudWorkTrailsVocab.TOOLTIP_SEPARATOR.join(PackedStringArray(parts))})
	for party in trade[KEY_PARTIES]:
		if party[PARTY_TILE] == tile:
			out.append({CARD_NAME: HudWorkTrailsVocab.TRADE_CARD_PARTY_NAME,
				CARD_FIGURE: HudWorkTrailsVocab.TRADE_PARTY_EMPTY_FORMAT % int(party[PARTY_HANDS]),
				CARD_SUB: String(party[PARTY_TEXT])})
	return out
