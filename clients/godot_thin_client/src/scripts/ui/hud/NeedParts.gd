extends RefCounted

## **The controls of a need**, the same in the bottom panel and in `Needs you`: a band's name, what is
## proposed and what it brings, the buttons, and the links of anything else. They only signal.

const V = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const Need := preload("res://src/scripts/ui/hud/Need.gd")

const LINK_GAP := 22.0


## Every press a need's controls can make.
class Sink:
	signal offer_pressed(offer: Need.Offer, action: String)
	signal offers_approved(offers: Array)
	signal opened(need: Need)
	signal band_pressed(entity: int)
	signal place_pressed(offer: Need.Offer)
	signal supply_pressed(payload: Dictionary)
	signal link_pressed(need: Need)


static func link(word: String, on_press: Callable, node_name: String, size_px: int = LookStyle.LINK_SIZE) -> Button:
	var button := LookStyle.link(word, on_press, size_px)
	button.name = node_name
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size.y = LookStyle.HIT_HEIGHT
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return button


## A label that keeps to `width`, cut short with the whole of it on the hover.
static func clipped(words: String, width: float, size_px: int = LookStyle.SIDE_SIZE,
		tone: LookStyle.Tone = LookStyle.Tone.INK) -> Label:
	var label := LookStyle.text(size_px, tone, words)
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.custom_minimum_size.x = width
	label.size.x = width
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.tooltip_text = words
	return label


## `+2.0 food`, `""` where the sim sends no gain.
static func gain(offer: Need.Offer) -> String:
	if offer.gain < V.GAIN_LEAST:
		return ""
	return V.GAIN_FORMAT % String.num(offer.gain, V.GAIN_DECIMALS).pad_decimals(V.GAIN_DECIMALS)


## A `‹` or `›` with the orb's arrows' press area.
static func arrow(glyph: String, on_press: Callable, node_name: String) -> Button:
	var button := link(glyph, on_press, node_name)
	button.custom_minimum_size.x = LookStyle.HIT_HEIGHT
	return button


## Where an offer's place is from its band; a press shows it on the map.
static func place_link(offer: Need.Offer, sink: Sink) -> Button:
	var button := link(offer.where, func() -> void: sink.place_pressed.emit(offer), "Place")
	button.tooltip_text = V.SHOW_ON_MAP
	return button


static func band_link(offer: Need.Offer, words: String, sink: Sink) -> Button:
	var button := link(words, func() -> void: sink.band_pressed.emit(offer.entity), "Band")
	button.disabled = offer.entity < 0
	return button


## `Approve` and `Not now` of one offer, or what stands in their place. `sent` holds what was
## answered this turn: one approval a band.
static func buttons(offer: Need.Offer, sent: Dictionary, sink: Sink) -> Control:
	var row := FormParts.line(LINK_GAP)
	row.name = "Buttons"
	if sent.has(offer.sent_key()):
		var done := FormParts.words(String(sent[offer.sent_key()]))
		done.name = "Sent"
		done.custom_minimum_size.y = LookStyle.HIT_HEIGHT
		done.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(done)
		return row
	if offer.join:
		var join := link(HudTribeVocab.JOIN_NOW_LABEL,
			func() -> void: sink.offer_pressed.emit(offer, HudTribeVocab.ORB_JOIN_ACTION), "Join")
		join.tooltip_text = HudTribeVocab.JOIN_NOW_TOOLTIP
		row.add_child(join)
		return row
	if not offer.advice:
		var approve := link(V.APPROVE,
			func() -> void: sink.offer_pressed.emit(offer, HudAttentionVocab.PROPOSAL_ACTION_APPROVE), "Approve")
		approve.tooltip_text = HudTribeVocab.ORB_PROPOSAL_APPROVE_TOOLTIP if offer.tribe \
			else HudAttentionVocab.PROPOSAL_APPROVE_TOOLTIP
		row.add_child(approve)
	var not_now := link(V.NOT_NOW,
		func() -> void: sink.offer_pressed.emit(offer, HudAttentionVocab.PROPOSAL_ACTION_DEFER), "NotNow")
	not_now.tooltip_text = HudAttentionVocab.PROPOSAL_NOT_NOW_TOOLTIP
	row.add_child(not_now)
	return row


## What a need that is no proposal can be answered with: a supply row's buttons, its own opening link, and
## an answered one's second link.
static func links(need: Need, sink: Sink) -> HFlowContainer:
	var row := HFlowContainer.new()
	row.name = "Links"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("h_separation", int(LINK_GAP))
	for action: Dictionary in need.supply.get("actions", []):
		var payload: Dictionary = action["payload"]
		var button := link(String(action["label"]), func() -> void: sink.supply_pressed.emit(payload),
			"Supply_%s" % payload["action"])
		button.tooltip_text = String(action.get("tip", ""))
		row.add_child(button)
	if need.open_word != "":
		row.add_child(link(need.open_word, func() -> void: sink.opened.emit(need), "Open"))
	if need.link_word != "":
		var second := link(need.link_word, func() -> void: sink.link_pressed.emit(need), "AnsweredLink")
		second.tooltip_text = need.link_tip
		row.add_child(second)
	return row


## The goods a supply need names beyond its first, as pictures with their names on the hover.
static func goods(need: Need) -> Control:
	var entries: Array = need.supply.get("goods", [])
	var row := FormParts.line(6)
	row.name = "Goods"
	for entry: Dictionary in entries:
		var texture: Texture2D = entry.get(HudStoresVocab.ORB_GOOD_TEXTURE)
		if texture == null:
			var word := FormParts.words(String(entry.get(HudStoresVocab.ORB_GOOD_TIP, "")))
			row.add_child(word)
			continue
		var picture := TextureRect.new()
		picture.texture = texture
		picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		picture.custom_minimum_size = Vector2.ONE * LookStyle.HIT_HEIGHT * 0.6
		picture.tooltip_text = String(entry.get(HudStoresVocab.ORB_GOOD_TIP, ""))
		row.add_child(picture)
	return row
