extends RefCounted

## **The order of what needs the player, and like folded with like**: questions, then danger, then what can
## wait, then what is answered. A chief's proposals are one need, and so are the bands low on morale.

const V = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const Need := preload("res://src/scripts/ui/hud/Need.gd")


static func build(needs: Array[Need]) -> Array[Need]:
	var out: Array[Need] = []
	var proposals: Array[Need] = []
	var low: Array[Need] = []
	for need in needs:
		if need.group == V.Group.ANSWERED:
			out.append(need)
		elif V.PROPOSAL_KINDS.has(need.kind) and not need.offers.is_empty() and not need.offers[0].tribe:
			proposals.append(need)
		elif need.kind == HudAttentionVocab.ATTENTION_KIND_LOW_MORALE:
			low.append(need)
		else:
			out.append(need)
	if proposals.size() == 1:
		out.append(proposals[0])
	elif proposals.size() > 1:
		out.append(_proposals(proposals))
	if low.size() == 1:
		out.append(low[0])
	elif low.size() > 1:
		out.append(_low(low))
	return _ordered(out)


## Group by group, each in the order it was found.
static func _ordered(needs: Array[Need]) -> Array[Need]:
	var out: Array[Need] = []
	for group: int in V.GROUP_TITLES:
		for need in needs:
			if need.group == group:
				out.append(need)
	return out


## The open needs, in order: what the arrows step through.
static func open(needs: Array[Need]) -> Array[Need]:
	return needs.filter(func(need: Need) -> bool: return need.group != V.Group.ANSWERED)


static func find(needs: Array[Need], key: String) -> Need:
	for need in needs:
		if need.key == key:
			return need
	return null


## Where the need shown stands now: the same one by key, else whatever has taken its place, never the
## first again. -1 with nothing open.
static func place(needs: Array[Need], key: String, last: int) -> int:
	if needs.is_empty():
		return -1
	for index in needs.size():
		if needs[index].key == key:
			return index
	return clampi(last, 0, needs.size() - 1)


static func _proposals(rows: Array[Need]) -> Need:
	var need := Need.new()
	need.kind = V.PROPOSALS_KIND
	need.key = V.KEY_FORMAT % [V.PROPOSALS_KIND, ""]
	var free := 0
	var with_free := 0
	var wards := true
	for row in rows:
		var offer := row.offers[0]
		need.offers.append(offer)
		wards = wards and offer.is_ward
		if offer.free > 0:
			free += offer.free
			with_free += 1
	var noun := V.WARDS if wards else V.BANDS
	if with_free == 1:
		noun = V.WARD if wards else V.BAND
	need.title = V.HANDS_FREE_FORMAT % [HudArmyVocab.grouped(free), with_free, noun] if with_free > 0 \
		else V.PROPOSALS_IN_FORMAT % [rows.size(), V.WARDS if wards else V.BANDS]
	need.detail = V.PROPOSALS_TITLE
	need.open_word = ""
	return need


static func _low(rows: Array[Need]) -> Need:
	var need := Need.new()
	need.kind = HudAttentionVocab.ATTENTION_KIND_LOW_MORALE
	need.key = V.KEY_FORMAT % [need.kind, ""]
	need.group = V.Group.DANGER
	need.danger = true
	var wards := true
	var output := 100
	var left := 0
	for row in rows:
		var member: Dictionary = row.members[0]
		need.members.append(member)
		wards = wards and bool(member["ward"])
		output = mini(output, int(member["output"]))
		left += int(member["left"])
	need.title = V.LOW_MORALE_TITLE_FORMAT % [rows.size(), V.WARDS if wards else V.BANDS]
	need.detail = V.LOW_MORALE_LEFT_FORMAT % [output, HudArmyVocab.grouped(left)] if left > 0 \
		else V.LOW_MORALE_DETAIL_FORMAT % output
	return need


## The offers that fold alike, in the order first met: `[[Offer]]`.
static func alike(need: Need) -> Array:
	var order: Array[String] = []
	var by_like: Dictionary = {}
	for offer in need.offers:
		var like: String = offer.like if offer.like != "" else offer.title
		if not by_like.has(like):
			by_like[like] = []
			order.append(like)
		by_like[like].append(offer)
	return order.map(func(like: String) -> Array: return by_like[like])


## **What `Approve all` sends**: one approval a band, none into a place promised away, no advice.
static func approvable(offers: Array) -> Array:
	var out: Array = []
	var bands: Dictionary = {}
	for offer: Need.Offer in offers:
		if offer.advice or offer.join or offer.promised != "" or bands.has(offer.band_id):
			continue
		bands[offer.band_id] = true
		out.append(offer)
	return out
