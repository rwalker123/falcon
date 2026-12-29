class_name HudAskVocab
extends RefCounted

## **WHAT ANOTHER PEOPLE ASKS OF US, AND THE CARD THAT ASKS IT** (#844, `.claude/rules/client/warn-off.md` -> "Asks and
## answers"): the words, the buttons each kind of ask offers, the card's geometry and the turn orb's rows for them. Every
## dealing whose `receiver_faction` is ours and whose `sender_faction` is not is an ask; an offer between our own bands is
## not and keeps the Trade tab's quiet row. A leaf with a few pure `static func`s over decoded `dealings` rows.

# ---- what an ask is ------------------------------------------------------------------------------------------------
## An ask's window is one turn, so its last turn is its first.
const LAST_TURNS_LEFT := 1

## The buttons' ids (`DealingAskCard.action_pressed`).
const ACT_ACCEPT := "accept"
const ACT_LEAVE := "leave"
const ACT_PAY := "pay"
const ACT_COUNTER := "counter"
const ACT_REFUSE := "refuse"
const ACT_PLACE := "place"

# ---- the words ---------------------------------------------------------------------------------------------------
## After the people's name: `Sarnavi want you to leave`.
const WHAT_DEMAND := "want you to leave"
const WHAT_STAY_OFFER := "offer to pay to stay"
const WHAT_PEACE := "offer peace"
const WHAT_TREATY := "propose a treaty"
const WHAT_OFFER := "offer a trade"
const WHAT_GIFT := "offer a gift"
const WHAT_PROPOSAL := "propose a trade"
const WHAT_COUNTER := "want a different trade"
const WHAT_REPLY := "name a return"
const WHAT_FALLBACK := "ask something of you"
const NAME_FORMAT := "%s %s"

const CARD_TITLE := "Asked of you"
const LEAVE_LABEL := "Leave"
const PAY_LABEL := "Pay to stay…"
const ACCEPT_LABEL := "Accept"
const ACCEPT_SHEET_LABEL := "Accept…"
const COUNTER_LABEL := "Counter…"
const REFUSE_LABEL := "Refuse"
const TAKE_LABEL := "Take it"
const REJECT_LABEL := "Reject it"
const PLACE_LINK := "Show on map"
const PLACE_LINK_TIP := "Open the shared sites on this place."
const STAY_TURNS_FORMAT := "For %d turns"
const REFUSE_TIP := "Say no."
const REFUSE_TIP_DEMAND := "Stay. It does not make you enemies."

# ---- the turn orb's rows -----------------------------------------------------------------------------------------
## The orb's `Open ▸` on this kind brings that ask's card forward (`TurnOrbController`).
const ATTENTION_KIND := "ask_answer"
const ATTENTION_OVERFLOW_LABEL_FORMAT := "%d more want your answer"
const ATTENTION_OVERFLOW_DETAIL := "Open the first"
const ATTENTION_MAX_ROWS := 3

# ---- the card ----------------------------------------------------------------------------------------------------
const PANEL_NAME := "DealingAsk"
const PANEL_WIDTH := 400.0
const PANEL_PLACEMENT_X := 0.5
const HEADLINE_FONT_SIZE := 18
const BODY_FONT_SIZE := 14
const GOODS_ICON_SIZE := 24.0
const NODE_GOODS_ICON := "AskGoodsIcon"
const GOODS_SEPARATION := 6
const ACTION_SEPARATION := 6
const NODE_HEADLINE := "AskHeadline"
const NODE_WHO := "AskWho"
const NODE_PLACE := "AskPlace"
const NODE_PLACE_LINK := "AskPlaceLink"
const NODE_GOODS := "AskGoods"
const NODE_TERMS := "AskTerms"
const NODE_ACTIONS := "AskActions"
const NODE_ACTION_FORMAT := "Ask_%s"

# ---- the reading of a dealing ------------------------------------------------------------------------------------

## Is this dealing another people asking us something?
static func is_ask(dealing: Dictionary) -> bool:
	var sender := int(dealing.get("sender_faction", HudConst.NO_FACTION_ID))
	return int(dealing.get("receiver_faction", HudConst.NO_FACTION_ID)) == HudConst.PLAYER_FACTION_ID \
		and sender != HudConst.PLAYER_FACTION_ID and sender != HudConst.NO_FACTION_ID


## Is this the last turn the ask can be answered? Then the turn waits for it.
static func is_last_turn(dealing: Dictionary) -> bool:
	return int(dealing.get("turns_left", 0)) <= LAST_TURNS_LEFT


## A demand or a stay offer names a place, and says where it is.
static func names_a_place(dealing: Dictionary) -> bool:
	var kind := String(dealing.get("kind", ""))
	return kind == HudWarnVocab.KIND_DEMAND or kind == HudWarnVocab.KIND_STAY_OFFER


static func what_of(dealing: Dictionary) -> String:
	match String(dealing.get("kind", "")):
		HudWarnVocab.KIND_DEMAND:
			return WHAT_DEMAND
		HudWarnVocab.KIND_STAY_OFFER:
			return WHAT_STAY_OFFER
		HudWarnVocab.KIND_PEACE:
			return WHAT_PEACE
		HudDealingsVocab.KIND_TREATY_PROPOSAL:
			return WHAT_TREATY
		HudDealingsVocab.KIND_PROPOSAL:
			return WHAT_PROPOSAL
		HudDealingsVocab.KIND_COUNTER:
			return WHAT_COUNTER
		HudDealingsVocab.KIND_REPLY:
			return WHAT_REPLY
		HudDealingsVocab.KIND_OFFER:
			return WHAT_GIFT if DealingsRoster.is_gift(dealing) else WHAT_OFFER
	return WHAT_FALLBACK


## The ask in one line, the people first: `Sarnavi want you to leave`.
static func sentence(dealing: Dictionary) -> String:
	return NAME_FORMAT % [FactionMark.faction_name(int(dealing.get("sender_faction", HudConst.NO_FACTION_ID))),
		what_of(dealing)]


## Each answer's picture (`HudWidgets.draw_as_picture`): the same ones the Shared sites screen draws.
const ACT_MARKS := {ACT_ACCEPT: HudWarnVocab.MARK_ACCEPT, ACT_LEAVE: HudWarnVocab.MARK_LEAVE, ACT_PAY: HudWarnVocab.MARK_PAY,
	ACT_COUNTER: HudWarnVocab.MARK_PAY, ACT_REFUSE: HudWarnVocab.MARK_REFUSE}


## The buttons the kind offers, in order: `[{id, text, variant, tip}]`. Every kind has a no.
static func buttons(dealing: Dictionary) -> Array:
	var refuse := {"id": ACT_REFUSE, "text": REFUSE_LABEL, "variant": "ghost", "tip": REFUSE_TIP}
	match String(dealing.get("kind", "")):
		HudWarnVocab.KIND_DEMAND:
			refuse["tip"] = REFUSE_TIP_DEMAND
			return [{"id": ACT_LEAVE, "text": LEAVE_LABEL, "variant": "primary", "tip": ""},
				{"id": ACT_PAY, "text": PAY_LABEL, "variant": "ghost", "tip": ""}, refuse]
		HudWarnVocab.KIND_PEACE:
			return [{"id": ACT_ACCEPT, "text": ACCEPT_LABEL, "variant": "primary", "tip": HudWarnVocab.TIP_ACCEPT_PEACE},
				refuse]
		HudDealingsVocab.KIND_REPLY:
			return [{"id": ACT_ACCEPT, "text": TAKE_LABEL, "variant": "primary", "tip": ""},
				{"id": ACT_REFUSE, "text": REJECT_LABEL, "variant": "ghost", "tip": REFUSE_TIP}]
		HudDealingsVocab.KIND_OFFER:
			var label := ACCEPT_LABEL if DealingsRoster.is_gift(dealing) else ACCEPT_SHEET_LABEL
			return [{"id": ACT_ACCEPT, "text": label, "variant": "primary", "tip": ""}, refuse]
	return [{"id": ACT_ACCEPT, "text": ACCEPT_LABEL, "variant": "primary", "tip": ""},
		{"id": ACT_COUNTER, "text": COUNTER_LABEL, "variant": "ghost", "tip": ""}, refuse]


## Does pressing `action` on this ask open a form somewhere else, so the card steps aside?
static func opens_form(action: String, dealing: Dictionary) -> bool:
	if action == ACT_COUNTER or action == ACT_PAY:
		return true
	return action == ACT_ACCEPT and String(dealing.get("kind", "")) == HudDealingsVocab.KIND_OFFER \
		and not DealingsRoster.is_gift(dealing)


## The goods the ask carries, one row each (`{id, text}`): the icon's mark, then the amount and name.
static func goods_of(dealing: Dictionary) -> Array:
	var goods: Dictionary = {}
	match String(dealing.get("kind", "")):
		HudWarnVocab.KIND_STAY_OFFER:
			goods = Dictionary(dealing.get("pay_goods", {}))
		HudWarnVocab.KIND_PEACE, HudDealingsVocab.KIND_OFFER:
			goods = Dictionary(dealing.get("goods_sent", {}))
		_:
			return []
	var rows := HudDealingsVocab.goods_rows(goods)
	var texts := HudDealingsVocab.goods_terms(goods)
	var out: Array = []
	for index in mini(rows.size(), texts.size()):
		out.append({"id": String((rows[index] as Dictionary).get("id", "")), "text": String(texts[index])})
	return out


## The terms that are not goods: a treaty's, a trade's, how long a stay lasts.
static func terms_of(dealing: Dictionary, band_labor: HudBandLaborState) -> String:
	match String(dealing.get("kind", "")):
		HudWarnVocab.KIND_DEMAND, HudWarnVocab.KIND_PEACE, HudDealingsVocab.KIND_OFFER:
			return ""
		HudWarnVocab.KIND_STAY_OFFER:
			var turns := int(dealing.get("stay_turns", 0))
			return STAY_TURNS_FORMAT % turns if turns > 0 else ""
	return DealingsRoster.what_text(dealing, DealingsRoster.DIRECTION_INCOMING,
		int(dealing.get("receiver_band", HudConst.NO_BAND_ID)), band_labor)


## What the card draws: `{id, sender, who, what, sentence, place, nearest, goods, terms, buttons}`.
static func model(dealing: Dictionary, place: Dictionary, band_labor: HudBandLaborState) -> Dictionary:
	var sender := int(dealing.get("sender_faction", HudConst.NO_FACTION_ID))
	return {
		"id": int(dealing.get("id", 0)),
		"sender": sender,
		"who": FactionMark.faction_name(sender),
		"what": what_of(dealing),
		"sentence": sentence(dealing),
		"place": place,
		"nearest": WarnPlaceHeader.nearest_words(place) if not place.is_empty() else "",
		"goods": goods_of(dealing),
		"terms": terms_of(dealing, band_labor),
		"buttons": buttons(dealing),
	}
