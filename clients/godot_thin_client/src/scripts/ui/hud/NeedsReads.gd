extends RefCounted

## **The producers' rows read into `Need`s.** Each half of the HUD that finds something keeps saying it as
## one row; this is the one place that reads those rows, so nothing past it holds a Dictionary of them.

const V = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const Need := preload("res://src/scripts/ui/hud/Need.gd")

const NONE := -1
## The key of a tribe's road offer, which names no source.
const ROAD_PREFIX := "road:"


## What reading a row takes besides the row.
class Context:
	## The player's bands, for who owns a place and who an offer is on.
	var bands: Array = []
	## `func(payload, band) -> String`: the people promised the place an approval would work, `""` for none.
	var promised: Callable = Callable()
	var grid_width := 0
	var wraps := false


static func needs(rows: Array, answered: Array, ctx: Context) -> Array[Need]:
	var out: Array[Need] = []
	for row_variant in rows:
		var row: Dictionary = row_variant
		if V.NEWS_KINDS.has(String(row.get("kind", ""))):
			continue
		out.append(_need(row, ctx))
	for row_variant in answered:
		out.append(_answered(row_variant as Dictionary))
	return out


static func _need(row: Dictionary, ctx: Context) -> Need:
	var need := Need.new()
	need.kind = String(row.get("kind", ""))
	need.title = EventWords.plain_words(String(row.get("label", "")))
	need.detail = EventWords.plain_words(String(row.get("detail", "")))
	need.place_tail = String(row.get(HudAttentionVocab.ATTENTION_PLACE_TAIL, ""))
	need.tip = String(row.get("tip", ""))
	need.at = Vector2i(int(row.get("x", NONE)), int(row.get("y", NONE)))
	need.subject = int(row.get(HudAttentionVocab.ATTENTION_PANEL_SUBJECT, 0))
	need.owner = int(row.get("owner", NONE))
	need.herd_id = String(row.get(HudAttentionVocab.ATTENTION_HERD_ID, ""))
	need.supply = row.get(HudStoresVocab.ORB_SUPPLY_KEY, {})
	need.about = String(row.get(HudAttentionVocab.ATTENTION_ABOUT, ""))
	if row.has(HudAttentionVocab.ATTENTION_MEMBER):
		need.members.append(row[HudAttentionVocab.ATTENTION_MEMBER])
	var critical := String(row.get("severity", "")) == HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL
	if bool(row.get("blocking", false)):
		need.group = V.Group.BLOCKING
	elif V.DANGER_KINDS.has(need.kind) or (critical and not need.supply.is_empty()):
		need.group = V.Group.DANGER
		need.danger = true
	var opens_panel := HudAttentionVocab.ATTENTION_KINDS_WITH_A_PANEL.has(need.kind) \
		or HudAttentionVocab.is_waiting_kind(need.kind)
	if need.locates() or opens_panel:
		need.open_word = String(row.get(HudAttentionVocab.ATTENTION_ACTION_TEXT, V.OPEN))
	var under_kept: bool = need.kind == HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_RUNG \
		or need.kind == HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_HERD
	if under_kept:
		if need.owner < 0:
			need.owner = _owner_of(need.at, ctx.bands)
		need.to_owner = need.owner >= 0
	# A place in somebody's list, and a herd somebody keeps, open in that band's.
	elif need.owner >= 0 and (need.herd_id != "" or need.place_tail != ""):
		need.to_owner = true
	# A store is saved by a band that can take from it.
	if need.kind == HudAttentionVocab.ATTENTION_KIND_STORE_FALLING and need.owner < 0:
		need.owner = _store_reacher(need.at, ctx.bands)
	var block: Variant = row.get(HudAttentionVocab.ATTENTION_PROPOSAL, null)
	if block is Dictionary:
		need.offers.append(_offer(block as Dictionary, row, ctx))
	need.key = _key(need)
	return need


static func _answered(row: Dictionary) -> Need:
	var need := Need.new()
	need.kind = String(row.get("kind", ""))
	need.group = V.Group.ANSWERED
	need.title = String(row.get("label", ""))
	need.reopens = bool(row.get("reopen", false))
	need.detail = String(row.get("detail", "")) if need.reopens \
		else HudStageVocab.ANSWERED_DETAIL_FORMAT % String(row.get("detail", ""))
	need.subject = int(row.get(HudAttentionVocab.ATTENTION_PANEL_SUBJECT, 0))
	need.open_word = HudStageVocab.REOPEN_LABEL if need.reopens else V.CHANGE
	need.link_word = String(row.get(HudAttentionVocab.ANSWERED_LINK_TEXT, ""))
	need.link_tip = String(row.get(HudAttentionVocab.ANSWERED_LINK_TOOLTIP, ""))
	need.key = _key(need)
	return need


## What holds this need across turns: its kind and the one thing it is about. A place that stays put names
## it before the band that keeps it.
static func _key(need: Need) -> String:
	var about := ""
	var placed := need.kind == HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_RUNG \
		or need.kind == HudAttentionVocab.ATTENTION_KIND_STORE_FALLING \
		or need.kind == HudWarnVocab.ATTENTION_KIND_HELD
	if need.about != "":
		about = need.about
	elif need.herd_id != "":
		about = need.herd_id
	elif need.subject > 0:
		about = str(need.subject)
	elif placed and need.locates():
		about = V.POINT_FORMAT % [need.at.x, need.at.y]
	elif need.owner >= 0:
		about = str(need.owner)
	elif need.locates():
		about = V.POINT_FORMAT % [need.at.x, need.at.y]
	else:
		about = need.title
	# A tribe's offer stands beside the chief's of the same sort.
	if not need.offers.is_empty() and need.offers[0].tribe:
		about = V.TRIBE_KEY_FORMAT % about
	return V.KEY_FORMAT % [need.kind, about]


## The first band that can take from the store on a hex, -1 for none.
static func _store_reacher(at: Vector2i, bands: Array) -> int:
	for band_variant in bands:
		var band: Dictionary = band_variant
		for ref in band.get("open_stores", []):
			if int((ref as Dictionary).get("x", NONE)) == at.x and int((ref as Dictionary).get("y", NONE)) == at.y:
				return int(band.get("entity", NONE))
	return NONE


## The band with hands on a hex, -1 for none.
static func _owner_of(at: Vector2i, bands: Array) -> int:
	for band_variant in bands:
		var band: Dictionary = band_variant
		for entry in HudBandLaborState.labor_assignments_of(band):
			var row: Dictionary = entry
			if int(row.get("target_x", NONE)) == at.x and int(row.get("target_y", NONE)) == at.y:
				return int(band.get("entity", NONE))
	return NONE


static func _offer(block: Dictionary, row: Dictionary, ctx: Context) -> Need.Offer:
	var offer := Need.Offer.new()
	offer.band_id = int(block.get(HudAttentionVocab.PROPOSAL_BAND_ID, HudConst.NO_BAND_ID))
	offer.faction = int(block.get(HudAttentionVocab.PROPOSAL_FACTION, HudConst.PLAYER_FACTION_ID))
	offer.build_key = String(block.get(HudAttentionVocab.PROPOSAL_BUILD_KEY, ""))
	offer.tribe = bool(block.get(HudTribeVocab.ORB_PROPOSAL_TRIBE_FLAG, false))
	offer.join = bool(block.get(HudTribeVocab.ORB_JOIN_FLAG, false))
	offer.advice = bool(block.get(HudAttentionVocab.PROPOSAL_ADVICE_KEY, false))
	offer.text = String(block.get(HudAttentionVocab.PROPOSAL_TEXT_KEY, ""))
	offer.title = String(block.get(HudAttentionVocab.PROPOSAL_PHRASE_KEY, ""))
	offer.gain = float(block.get(HudAttentionVocab.PROPOSAL_GAIN_KEY, 0.0))
	offer.like = String(block.get(HudAttentionVocab.PROPOSAL_LIKE_KEY, ""))
	offer.road = offer.build_key.begins_with(ROAD_PREFIX)
	if offer.advice:
		offer.title = HudAttentionVocab.LAND_ADVICE_HEADLINE_FORMAT % [
			int(block.get(HudAttentionVocab.PROPOSAL_FEEDABLE_KEY, 0)),
			int(block.get(HudAttentionVocab.PROPOSAL_MOUTHS_KEY, 0))]
		offer.text = HudAttentionVocab.LAND_ADVICE_SUGGESTION
	if offer.join:
		offer.title = String(row.get("label", ""))
	var band := {}
	for band_variant in ctx.bands:
		if int((band_variant as Dictionary).get("band_id", HudConst.NO_BAND_ID)) == offer.band_id:
			band = band_variant
			break
	if not band.is_empty():
		offer.entity = int(band.get("entity", NONE))
		offer.band_name = HudFormat.band_name(band)
		offer.is_ward = TribeRoster.is_ward(band)
		offer.free = int(block.get(HudAttentionVocab.PROPOSAL_FREE_KEY, NONE))
		offer.hands = int(block.get(HudAttentionVocab.PROPOSAL_HANDS_KEY, NONE))
		offer.tile = Vector2i(int(row.get("x", NONE)), int(row.get("y", NONE)))
		_place_offer(offer, band, ctx)
	if offer.title == "":
		offer.title = offer.text
	if ctx.promised.is_valid():
		offer.promised = String(ctx.promised.call(offer.payload(HudAttentionVocab.PROPOSAL_ACTION_APPROVE), band))
	return offer


## **No hex's coordinates are read by a player**: the offer's words lose them, and say how far the place is
## and which way from the band. The idle hands in the chief's sentence are the band's own count.
static func _place_offer(offer: Need.Offer, band: Dictionary, ctx: Context) -> void:
	var found := EventWords.coordinates_of(offer.build_key.replace("@", "(") + ")") if offer.build_key.contains("@") else ""
	if found == "":
		found = EventWords.coordinates_of(offer.title + " " + offer.text)
	if found != "":
		var parts := found.trim_prefix("(").trim_suffix(")").split(",")
		offer.site = Vector2i(int(parts[0]), int(parts[1]))
	elif offer.tribe:
		offer.site = offer.tile
	offer.where = _where(band, offer.site, ctx)
	if EventWords.coordinates_of(offer.title) != "":
		offer.title = EventWords.plain_words(offer.title.replace(V.THE_PATCH, V.A_PATCH))
	offer.title = offer.title.left(1).to_upper() + offer.title.substr(1)
	var at := EventWords.coordinates_of(offer.text)
	if at != "" and offer.where != "":
		offer.text = offer.text.replace(V.AT_FORMAT % at, " " + offer.where)
	offer.text = EventWords.plain_words(offer.text)
	if offer.free >= 0:
		var idle := RegEx.create_from_string(V.IDLE_COUNT_PATTERN)
		offer.text = idle.sub(offer.text, "%d $1" % offer.free, true)


static func _where(band: Dictionary, site: Vector2i, ctx: Context) -> String:
	var camp := SourceForecast.band_tile(band)
	if site.x < 0 or site.y < 0 or camp.x < 0 or camp.y < 0:
		return ""
	var far := SourceForecast.hex_distance_wrapped(camp.x, camp.y, site.x, site.y, ctx.grid_width, ctx.wraps)
	if far == 0:
		return HudWorkListVocab.IN_CAMP
	var way := SourceForecast.compass_bearing(camp.x, camp.y, site.x, site.y, ctx.grid_width, ctx.wraps)
	if far < 0 or way == "":
		return ""
	return HudWorkListVocab.HEX_ONE % way if far == 1 else HudWorkListVocab.HEXES % [far, way]
