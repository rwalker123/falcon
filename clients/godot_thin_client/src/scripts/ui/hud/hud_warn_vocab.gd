class_name HudWarnVocab
extends RefCounted

## **THE WARN-OFF VOCABULARY** (issue #844, `docs/plan_warn_off.md` section 7): the tile card's lines, the
## three sheets (tell them to leave, pay to stay, offer peace), the Peoples tab's answers, promises and
## hostility, the break-promise prompt, and the order of battle's holding words. A LEAF: it reads nothing.
## Every number it prints (turns left, the default stay turns) is the sim's, read off the wire by the caller.

# ---- the wire's tokens --------------------------------------------------------------------------------
const KIND_DEMAND := "demand"
const KIND_STAY_OFFER := "stay_offer"
const KIND_PEACE := "peace"
## The dealing kinds that wait on the Peoples tab beside a treaty proposal, never on the Trade tab.
const NON_TRADE_KINDS := [HudDealingsVocab.KIND_TREATY_PROPOSAL, KIND_DEMAND, KIND_STAY_OFFER, KIND_PEACE]
## `WarnSourceState.kind`.
const SOURCE_NONE := 0
const SOURCE_TILE := 1
const SOURCE_HERD := 2
## `StayContractState.state`.
const CONTRACT_RUNNING := "running"
## The wire's holding status of a unit (`UnitState.status`).
const STATUS_HOLDING := "holding"

# ---- the commands -------------------------------------------------------------------------------------
const COMMAND_DEMAND_LEAVE := "demand_leave"
const COMMAND_OFFER_STAY := "offer_stay"
const COMMAND_PROPOSE_PEACE := "propose_peace"
const VERB_SOURCE := HudArmyVocab.VERB_SOURCE
const SOURCE_ORDER_RAZE := "raze"
const SOURCE_ORDER_TAKE := "take"
const COMPOSE_MISSION_WARN := "warn"
## Which sheet the `warn` mission shows.
const SHEET_DEMAND := "demand"
const SHEET_STAY := "stay"
const SHEET_PEACE := "peace"
const ENVOY_TOKEN_FORMAT := "envoy=%d"
const TURNS_TOKEN_FORMAT := "turns=%d"

# ---- the source, in words -----------------------------------------------------------------------------
const SOURCE_TILE_FORMAT := "land at (%d, %d)"
const SOURCE_HERD_FALLBACK := "herd"
const SOURCE_THE_FORMAT := "the %s"

# ---- the tile card ------------------------------------------------------------------------------------
const ORB_HELD_FORMAT := "%s's soldiers hold this"
const LINE_HOLD_OURS := "Our soldiers hold this"
const LINE_HOLD_THEIRS_FORMAT := "%s's soldiers hold this. You cannot work it."
const LINE_THEY_PAY_FORMAT := "%s pay to stay · %s"
const LINE_WE_PAY_FORMAT := "You pay %s to stay · %s"
const LINE_PROMISED_FORMAT := "You promised %s to leave this"
const LINE_DEMAND_WAITING_FORMAT := "%s told to leave · waiting for an answer"
const LINE_OFFER_WAITING_FORMAT := "You offered to pay %s to stay · waiting for an answer"
const LINE_WORK_HERE_FORMAT := "%s work here"
const TURNS_LEFT_ONE := "1 turn left"
const TURNS_LEFT_FORMAT := "%d turns left"
const PAYMENT_ON_ITS_WAY := "payment on its way"
const LINK_ORDER_OF_BATTLE := "Order of battle →"
const LINK_SEND_SOLDIERS := "Send soldiers…"
const LINK_TELL_LEAVE := "Tell them to leave…"
const LINK_PAY_TO_STAY := "Pay to stay…"
const TIP_ORDER_OF_BATTLE := "Open this unit in the order of battle: Raze, Take and Recall are there."
const TIP_SEND_SOLDIERS := "Choose who marches. They scatter the crew and hold the place."
const TIP_TELL_LEAVE := "Ask them to leave. They may leave, offer to pay to stay, or refuse."
const TIP_PAY_TO_STAY := "Offer them goods to leave you alone here for a number of turns."
const LINE_NAME_PREFIX := "WarnLine_"
const CARD_NAME := "WarnOffLines"
const CARD_SEPARATION := 4
const CARD_LINE_FONT_SIZE := 12
## The break-our-word confirm for Send soldiers under a pay-to-stay contract.
const SEND_BREAKS_CONTRACT_FORMAT := "You pay %s to stay here. Sending soldiers breaks your word with them."
const SEND_BREAKS_CONTRACT_THEY_PAY_FORMAT := "%s pay you to stay here. Sending soldiers breaks your word with them."
const SEND_BREAKS_OK := "Send soldiers"

# ---- the three sheets ---------------------------------------------------------------------------------
const SHEET_NAME := "Warn off"
const TITLE_DEMAND_FORMAT := "Tell %s to leave"
const TITLE_STAY_FORMAT := "Pay %s to stay"
const TITLE_PEACE_FORMAT := "Offer %s peace"
const BUTTON_DEMAND := "Tell them to leave"
const BUTTON_STAY := "Offer to pay"
const BUTTON_COUNTER := "Pay to stay"
const BUTTON_PEACE := "Offer peace"
const SECTION_FROM := "Send from"
const SECTION_TURNS := "Stay for"
const SECTION_PAY := "You pay"
const SECTION_GIVE := "Goods with the envoy"
const TURNS_LABEL := "Turns"
const TURNS_STEP := 1
const TURNS_MIN := 1
const SHEET_SOURCE_FORMAT := "About %s"
const VIA_ROAD_FORMAT := "Over the road to %s"
const VIA_ENVOY_FORMAT := "An envoy walks to %s"
const NO_BAND_OF_THEIRS := "No band of theirs is known to send to."
const NEEDS_GOODS := "Name something to pay."
const DEMAND_HINT := "They may leave, offer to pay to stay, or refuse. Silence is a refusal."
const STAY_HINT := "The turns count from the turn the goods arrive."
const PEACE_HINT := "They may accept or refuse."
const MESSAGE_DEMAND_FORMAT := "Told %s to leave %s."
const MESSAGE_STAY_FORMAT := "Offered to pay %s to stay on %s."
const MESSAGE_PEACE_FORMAT := "Offered %s peace."
const MESSAGE_COUNTER_STAY := "Offered to pay to stay."

# ---- the answers (the Peoples tab and the orb) --------------------------------------------------------
const ANSWER_DEMAND_FORMAT := "They want you to leave the %s"
const ANSWER_STAY_FORMAT := "They will pay %s to stay on the %s for %d turns"
const ANSWER_PEACE := "They offer peace"
const ANSWER_PEACE_GOODS_FORMAT := "They offer peace, with %s"
const OUT_DEMAND_FORMAT := "You told them to leave the %s"
const OUT_STAY_FORMAT := "You offered %s to stay on the %s for %d turns"
const OUT_PEACE := "You offered peace"
const ACTION_LEAVE := "Leave"
const ACTION_PAY_TO_STAY := "Pay to stay…"
const ACTION_REFUSE := "Refuse"
const ACTION_ACCEPT := "Accept"
const ACTION_COUNTER := "Counter"
const TIP_LEAVE := "Your crew walks home. You may not come back unless you break your word."
const TIP_PAY := "Offer goods to stay instead."
const TIP_REFUSE_DEMAND := "They may send soldiers."
const TIP_REFUSE := "Say no."
const TIP_ACCEPT_STAY := "Take the goods and leave them be here."
const TIP_ACCEPT_PEACE := "End the hostility."
const TIP_COUNTER_STAY := "Name different goods or turns."
const LEAVE_CONFIRM_FORMAT := "Leave the %s? Your crew walks home, and you may not come back unless you break your word."
const LEAVE_CONFIRM_OK := "Leave"
const ORB_DEMAND_FORMAT := "%s want you to leave"
const ORB_STAY_FORMAT := "%s offer to pay"
const ORB_PEACE_FORMAT := "%s offer peace"

# ---- the Peoples tab: hostility, promises and contracts -----------------------------------------------
const HOSTILE_FORMAT := "Hostile since turn %d · %s attacked first"
const HOSTILE_WAR_LEADER_FORMAT := "Led by %s"
const HOSTILE_WHO_US := "we"
const HOSTILE_WHO_THEM := "they"
const HOSTILE_TIP := "No trade, treaties or demands while you are hostile. A gift is still open."
const OFFER_PEACE_LABEL := "Offer peace…"
const OFFER_PEACE_TIP := "Ask them to end the hostility."
const HOSTILE_REFUSAL := "Not while you are hostile."
const PROMISE_THEIRS_FORMAT := "They promised to leave the %s"
const PROMISE_OURS_FORMAT := "You promised to leave the %s"
const CONTRACT_THEY_PAY_FORMAT := "They pay %s to stay on the %s · %s"
const CONTRACT_WE_PAY_FORMAT := "You pay %s to stay on the %s · %s"

# ---- the break-promise prompt ------------------------------------------------------------------------
const BREAK_PROMISE_FORMAT := "You promised %s to leave this. Working it breaks your word."
const BREAK_PROMISE_OK := "Break our promise"
const BREAK_PROMISE_CANCEL := "Cancel"

# ---- the order of battle ----------------------------------------------------------------------------
const STATUS_MARCHING_ON_FORMAT := "Marching on %s"
const STATUS_HOLDING_FORMAT := "Holding %s"
const TAG_HOLDING := "Holding"
const ACTION_RAZE := "Raze"
const ACTION_TAKE := "Take…"
const ACTION_RECALL := "Recall"
const TIP_RAZE := "Wreck what they built here."
const TIP_TAKE := "Make what is built here yours and put a band on it."
const TIP_RECALL := "Bring the unit home."
const RAZE_CONFIRM := "Raze what they built here? It cannot be undone."
const RAZE_CONFIRM_OK := "Raze"
const SOURCE_BLOCK_NAME := "HoldingBlock"
const MESSAGE_RAZE := "Razed what stood there."
const MESSAGE_TAKE := "Took what stood there."
const SEND_TITLE_FORMAT := "Who marches on the %s?"
const TAKE_NO_BAND := "You have no band to give it to."
const SEND_GO := "Send"
const SEND_GO_TIP := "Send these people to scatter the crew and hold the place."
const SEND_NO_TARGET := "You do not know a band of theirs to send soldiers to."
const SEND_NO_SOLDIERS := "You have no soldiers to send."

# ---- the feed -----------------------------------------------------------------------------------------
const KIND_HOSTILITY := "hostility"
const KIND_SOURCE_SCATTERED := "source_scattered"
const KIND_SOURCE_HOLD_ENDED := "source_hold_ended"
const KIND_SOURCE_RAZED := "source_razed"
const KIND_SOURCE_TAKEN := "source_taken"
const ATTENTION_KIND_HELD := "source_held_against_us"
const KINDS := [KIND_HOSTILITY, KIND_SOURCE_SCATTERED, KIND_SOURCE_HOLD_ENDED, KIND_SOURCE_RAZED, KIND_SOURCE_TAKEN]
## The three that are alerts that jump to the place.
# ---- the feed's place jump and who a line is bad news for -----------------------------------------------
const PLACE_LINK_TEXT := "Go there"
const PLACE_LINK_TIP := "Centre the map on the place."
const PLACE_LINK_OUT_OF_VIEW := "That herd is out of view now."
const DETAIL_SOURCE_KEY := "source"
const DETAIL_AGAINST_KEY := "against"
const DETAIL_STARTED_BY_KEY := "started_by"
const DETAIL_STATUS_KEY := "status"
const STATUS_SCATTERED := "scattered"
const SOURCE_TOKEN_TILE_PREFIX := "tile:"
const SOURCE_TOKEN_HERD_PREFIX := "herd:"


## The source a feed line's `source=` token names (`tile:x,y` or `herd:<id>`), in the wire's shape; `{}` for anything else.
static func source_from_token(token: String) -> Dictionary:
	if token.begins_with(SOURCE_TOKEN_TILE_PREFIX):
		var parts := token.substr(SOURCE_TOKEN_TILE_PREFIX.length()).split(",")
		if parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int():
			return {"kind": SOURCE_TILE, "x": int(parts[0]), "y": int(parts[1]), "herd_id": ""}
	elif token.begins_with(SOURCE_TOKEN_HERD_PREFIX) and token.length() > SOURCE_TOKEN_HERD_PREFIX.length():
		return {"kind": SOURCE_HERD, "x": 0, "y": 0, "herd_id": token.substr(SOURCE_TOKEN_HERD_PREFIX.length())}
	return {}


## Whether a warn-off feed line is BAD NEWS for the viewer (`us`): a crew of ours scattered, or hostility someone else
## opened. A scatter we did to them, or an empty one, is not.
static func is_bad_news(kind: String, detail: String, us: int) -> bool:
	var against := ""
	var started := ""
	var status := ""
	for token in detail.split(" ", false):
		if token.begins_with(DETAIL_AGAINST_KEY + "="):
			against = token.substr(DETAIL_AGAINST_KEY.length() + 1)
		elif token.begins_with(DETAIL_STARTED_BY_KEY + "="):
			started = token.substr(DETAIL_STARTED_BY_KEY.length() + 1)
		elif token.begins_with(DETAIL_STATUS_KEY + "="):
			status = token.substr(DETAIL_STATUS_KEY.length() + 1)
	if kind == KIND_SOURCE_SCATTERED:
		return status == STATUS_SCATTERED and against == str(us)
	if kind == KIND_HOSTILITY:
		return started != "" and started != str(us)
	return false

## Words for one source, `the herd` / `the land at (x, y)`.
static func source_words(source: Dictionary, herd_label: String = "") -> String:
	return SOURCE_THE_FORMAT % source_noun(source, herd_label)

## The source without its article: `herd` / `land at (x, y)`.
static func source_noun(source: Dictionary, herd_label: String = "") -> String:
	if int(source.get("kind", SOURCE_NONE)) == SOURCE_HERD:
		var label := herd_label if herd_label != "" else WarnSourceNames.herd_label(String(source.get("herd_id", "")))
		return label if label != "" else SOURCE_HERD_FALLBACK
	return SOURCE_TILE_FORMAT % [int(source.get("x", 0)), int(source.get("y", 0))]

static func turns_left_words(turns: int) -> String:
	return TURNS_LEFT_ONE if turns == 1 else TURNS_LEFT_FORMAT % turns
