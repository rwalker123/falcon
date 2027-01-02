extends RefCounted

## **The order of what needs the player, and like folded with like**: questions, then danger, then what can
## wait, then what is answered. A chief's proposals are one need, and so are the bands low on morale.

const V = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const Need := preload("res://src/scripts/ui/hud/Need.gd")


static func build(needs: Array[Need]) -> Array[Need]:
	var out: Array[Need] = []
	var idle: Array[Need] = []
	var proposals: Array[Need] = []
	var low: Array[Need] = []
	var later: Array[Need] = []
	for need in needs:
		if need.group == V.Group.ANSWERED:
			out.append(need)
		elif need.kind == HudAttentionVocab.ATTENTION_KIND_IDLE_WORKERS:
			idle.append(need)
		elif V.PROPOSAL_KINDS.has(need.kind) and not need.offers.is_empty() and not need.offers[0].tribe:
			proposals.append(need)
		elif need.kind == HudAttentionVocab.ATTENTION_KIND_LOW_MORALE:
			low.append(need)
		elif bool(need.supply.get(HudStoresVocab.ORB_LATER_KEY, false)):
			later.append(need)
		else:
			out.append(need)
	if idle.size() + proposals.size() > 1:
		out.append(_hands(idle, proposals))
	elif idle.size() == 1:
		out.append(_one_band_hands(idle[0]))
	else:
		out.append_array(proposals)
	if low.size() == 1:
		out.append(low[0])
	elif low.size() > 1:
		out.append(_low(low))
	# Last of what can wait.
	if not later.is_empty():
		out.append(_later(later))
	return _ordered(out)


## `71 hands free, Stagmoor`: one band's count and its name, once.
static func _one_band_hands(need: Need) -> Need:
	if not need.members.is_empty():
		var member: Dictionary = need.members[0]
		need.title = _one_band_title(int(member["free"]), String(member["name"]))
		need.detail = ""
	return need


static func _one_band_title(free: int, band_name: String) -> String:
	return V.ONE_HAND_FREE_IN_FORMAT % band_name if free == 1 \
		else V.HANDS_FREE_IN_FORMAT % [HudArmyVocab.grouped(free), band_name]


static func _later(rows: Array[Need]) -> Need:
	var need := Need.new()
	need.kind = V.LATER_KIND
	need.key = V.KEY_FORMAT % [V.LATER_KIND, ""]
	need.folded.assign(rows)
	need.title = V.ONE_LATER if rows.size() == 1 else V.LATER_FORMAT % rows.size()
	return need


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


## **Every free hand in one line**: the bands with a chief's offer, then the bands with none.
static func _hands(idle: Array[Need], proposals: Array[Need]) -> Need:
	var need := Need.new()
	need.kind = V.PROPOSALS_KIND
	need.key = V.KEY_FORMAT % [V.PROPOSALS_KIND, ""]
	# band (entity) -> {free, name, ward}, each band once.
	var counted: Dictionary = {}
	for row: Need in idle:
		for member: Dictionary in row.members:
			counted[int(member["entity"])] = member
			if row.offers.is_empty():
				need.members.append(member)
	for row: Need in idle + proposals:
		if row.offers.is_empty() or row.offers[0].tribe:
			continue
		var offer: Need.Offer = row.offers[0]
		need.offers.append(offer)
		if not counted.has(offer.entity):
			counted[offer.entity] = {"free": maxi(offer.free, 0), "name": offer.band_name, "ward": offer.is_ward}
	var free := 0
	var with_free := 0
	var wards := true
	var named := ""
	for band: Dictionary in counted.values():
		wards = wards and bool(band["ward"])
		if int(band["free"]) > 0:
			free += int(band["free"])
			with_free += 1
			named = String(band["name"])
	if with_free == 1:
		need.title = _one_band_title(free, named)
	elif with_free > 1:
		need.title = V.HANDS_FREE_FORMAT % [HudArmyVocab.grouped(free), with_free, V.WARDS if wards else V.BANDS]
	else:
		need.title = V.PROPOSALS_IN_FORMAT % [counted.size(), V.WARDS if wards else V.BANDS]
	need.detail = V.PROPOSALS_TITLE if not need.offers.is_empty() else ""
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
		need.marks.append(row.key)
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
