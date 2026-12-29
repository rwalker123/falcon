class_name HudWarnVocab
extends RefCounted

## **THE WARN-OFF VOCABULARY** (issue #844, `docs/plan_warn_off.md` section 7): the "Shared sites" panel's
## words and geometry, the tile card's name marks, the three sheets (tell them to leave, pay to stay, offer
## peace), the Peoples tab's places row, the break-promise prompt, and the order of battle's holding words.
## A LEAF: it reads nothing. Every number it prints (turns left, the default stay turns) is the sim's, read
## off the wire by the caller.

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
const TURNS_LEFT_ONE := "1 turn left"
const TURNS_LEFT_FORMAT := "%d turns left"
const PAYMENT_ON_ITS_WAY := "payment on its way"
const TIP_ORDER_OF_BATTLE := "Open this unit in the order of battle: Raze, Take and Recall are there."
## The hover on Send soldiers… for a people with no tribe, whose only way at a place it works too is a fight.
const TIP_SEND_SOLDIERS_FIRST := "Choose who marches. It makes your two peoples enemies."
const TIP_ASK_FIRST := "Ask them to leave first.\nIf they refuse, soldiers can drive them out."
const TIP_SEND_SOLDIERS := "Choose who marches. They scatter the crew and hold the place."
const CARD_NAME := "WarnOffLines"
const CARD_SEPARATION := 4
## The break-our-word confirm for Send soldiers under a pay-to-stay contract.
const SEND_BREAKS_CONTRACT_FORMAT := "You pay %s to stay here. Sending soldiers breaks your word with them."
const SEND_BREAKS_CONTRACT_THEY_PAY_FORMAT := "%s pay you to stay here. Sending soldiers breaks your word with them."
const SEND_BREAKS_OK := "Send soldiers"

# ---- the "Shared sites" panel and its map view ---------------------------------------------------------
const PANEL_EYEBROW := "SHARED SITES"
const PANEL_NAME := "WarnPlacesPanel"
const CLOSE_GLYPH := "✕"
const CLOSE_TIP := "Close"
const NAME_TIP := "Open the shared sites"
const PLACES_ONE := "1 shared site"
const PLACES_FORMAT := "%d shared sites"
## The Peoples row's hover: what the sites are, then what the screen offers (soldiers alone when there is no tribe or city to speak).
const PLACES_ROW_TIP := "You both work these places.\nOpen to ask them to leave."
const PLACES_ROW_TIP_SOLDIERS := "You both work these places.\nOpen to send soldiers."
## The site stepper shows from this many shared sites, or from one while none is picked.
const SITE_STEP_MIN := 2
const SITE_AT_FORMAT := "Site %d of %d"
const SITE_PREV_TIP := "Previous site"
const SITE_NEXT_TIP := "Next site"
const PICK_NOTHING := "Click a lit hex."
const PICK_NO_PLACE := "You share no sites."
const STEP_PREV := "◀"
const STEP_NEXT := "▶"
const STEP_FORMAT := "%d / %d"
const STEP_TIP := "Another people"
const NEAREST_OUT_OF_SIGHT := "Out of sight"
const NEAREST_HERE_FORMAT := "At %s"
const NEAREST_ONE_FORMAT := "1 hex %s of %s"
const NEAREST_FORMAT := "%d hexes %s of %s"
## Who works a shared site: their band (or their people's name) and ours; or theirs alone where the place is ours by ownership.
const BOTH_WORK_FORMAT := "%s and %s both work here."
const OWNED_WORK_FORMAT := "%s works here. It is yours."
const PLACE_LAND := "Land"
const MARK_LAND := "worked_land"
const PLACE_HERD := "Herd"
const PLACE_PATCH := "Wild plants"
const MARK_HERD := "hunt"
const MARK_PATCH := "forage"
## "What stands": the line and its dim second line.
const STANDS_ANSWER_DEMAND := "They want you to leave"
const STANDS_ANSWER_OFFER := "They offer to pay to stay"
const STANDS_OFFER_SECOND_FORMAT := "%s for %d turns"
const STANDS_HELD_OURS := "Our soldiers hold this"
const STANDS_HELD_THEIRS := "Their soldiers hold this"
const STANDS_CANNOT_WORK := "You cannot work it."
const STANDS_THEY_PAY := "They pay you to stay"
const STANDS_WE_PAY := "You pay them to stay"
const STANDS_WAITING_DEMAND := "You told them to leave"
const STANDS_WAITING_OFFER := "You offered to pay them to stay"
const STANDS_WAITING_SECOND := "Waiting for their answer"
const STANDS_REFUSED := "They refused to leave"
## What you can do.
const ACTION_TELL := "Tell them to leave"
## The hover on Tell them to leave: who sends, then what silence means. The first line is the road's when a kept road carries it.
const TIP_TELL_ENVOY_FORMAT := "%s sends someone to tell them.\nSilence is a refusal."
const TIP_TELL_ROAD_FORMAT := "%s sends word by road.\nSilence is a refusal."
## What replaces Tell them to leave while the envoy walks, for a demand and an offer alike; word reaches them when it arrives.
const STANDS_ON_THE_WAY := "Envoy on the way"
const TIP_ON_THE_WAY := "Your people's word reaches them when the envoy does."
## The envoy has said it and walks home with the answer: the site stays waiting until it is back.
const STANDS_COMING_HOME := "Envoy coming home"
const TIP_COMING_HOME := "You hear their answer when the envoy is back."
const ACTION_ORDER_OF_BATTLE := "Order of battle"
const ACTION_SEND_SOLDIERS := "Send soldiers…"
const ACTION_ANSWER_LINK := "Answer →"
const ACTION_ACCEPT_OFFER := "Accept"
## The tile card's name chip.
const NAME_CHIP_PREFIX := "WarnName_"
## Peoples row.
const PLACES_ROW_NAME_PREFIX := "WarnPlacesRow_"
const WAITING_LINE_NAME_PREFIX := "WarnWaiting_"

# ---- the three sheets ---------------------------------------------------------------------------------
const TITLE_STAY_FORMAT := "Pay %s to stay"
const TITLE_PEACE_FORMAT := "Offer %s peace"
const BUTTON_STAY := "Offer to pay"
const BUTTON_COUNTER := "Pay to stay"
const BUTTON_ASK := "Ask for this"
const BUTTON_PEACE := "Offer peace"
const SECTION_FROM := "From"
const SECTION_PAY := "You pay"
const FORM_PAID_BY := "Paid by"
const FORM_THEY_PAY := "They pay"
const FORM_FONT_SIZE := 14
const CANCEL_LABEL := "Cancel"
## The least of the goods list worth showing beside a fixed top; a shorter room scrolls the site's details with it.
const FORM_GOODS_MIN_HEIGHT := 120.0
const SECTION_GIVE := "Goods with the envoy"
const TURNS_LABEL := "Turns"
const TURNS_STEP := 1
const TURNS_MIN := 1
const NO_BAND_OF_THEIRS := "No band of theirs is known to send to."
## The envoy of a demand or a pay offer is one person: neither carries goods.
const ENVOY_PARTY := 1
const NO_BAND_TO_SEND := "You have no band to send."
const NEEDS_GOODS := "Name something to pay."
const STAY_HINT := "The turns count from the turn the goods arrive."
const STAY_SEND_TIP := "They may accept, counter or refuse."
const TIP_SEND_ROAD_FORMAT := "%s sends word by road.\nThey may accept or refuse."
const TIP_SEND_ENVOY_FORMAT := "%s sends someone to ask them.\nThey may accept or refuse."
const NO_HANDS_FOR_GOODS := "No free workers to carry goods."
const MESSAGE_DEMAND_FORMAT := "Told %s to leave %s."
const MESSAGE_STAY_FORMAT := "Offered to pay %s to stay on %s."
const MESSAGE_PEACE_FORMAT := "Offered %s peace."
const MESSAGE_COUNTER_STAY := "Offered to pay to stay."

# ---- the answers (the Peoples tab and the orb) --------------------------------------------------------
const ANSWER_DEMAND_FORMAT := "They want you to leave the %s"
const ANSWER_STAY_FORMAT := "They will pay %s to stay on the %s for %d turns"
const ANSWER_PEACE := "They offer peace"
const ANSWER_PEACE_GOODS_FORMAT := "They offer peace, with %s"
const OUT_PEACE := "You offered peace"
const ACTION_LEAVE := "Leave"
const ACTION_PAY_TO_STAY := "Pay to stay…"
const ACTION_REFUSE := "Refuse"
const ACTION_ACCEPT := "Accept"
const ACTION_COUNTER := "Counter…"
const TIP_REFUSE := "Say no."
const TIP_ACCEPT_PEACE := "End the hostility."
const LEAVE_CONFIRM_FORMAT := "Leave the %s? Your crew walks home, and you may not come back unless you break your word."
const LEAVE_CONFIRM_OK := "Leave"
const ORB_DEMAND_FORMAT := "%s want you to leave"
const ORB_STAY_FORMAT := "%s offer to pay to stay"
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

# ---- the panel's geometry and type ---------------------------------------------------------------------------------
const PANEL_WIDTH := 350.0
const PANEL_MARGIN := 8.0
const PANEL_PADDING := 10
const PANEL_SEPARATION := 8
const PANEL_MIN_HEIGHT := 120.0
const EYEBROW_FONT_SIZE := 10
const NAME_FONT_SIZE := 17
const PLACE_NAME_FONT_SIZE := 16
const ACTION_SEPARATION := 6
## The three things to do at a shared site are drawn, on one row: word goes, goods go, spears go. The name leads the hover.
const MARK_TELL := "envoy"
const MARK_PAY := "trade"
const MARK_SOLDIERS := "spears"
## The answers to what they asked are drawn the same way: feet walk off, hands clasp, a palm refuses; a counter is goods.
const MARK_LEAVE := "leave"
const MARK_ACCEPT := "accept"
const MARK_REFUSE := "refuse"
## Soldiers holding a source: burn it, plant our flag on it, call them home; the chart opens the order of battle.
const MARK_RAZE := "raze"
const MARK_TAKE := "take"
const MARK_RECALL := "recall"
const MARK_ORDER_OF_BATTLE := "order_of_battle"
## The pay form's way back to the buttons, and an ask's place on the map.
const MARK_BACK := "back"
const MARK_MAP := "map"
const ACTION_ICON_SIZE := 28
const ACTION_ICON_HEIGHT := 40.0
const ACTION_ICON_MIN_WIDTH := 56.0
const ACTION_ICON_PADDING := 5
const ACTION_HOVER_FORMAT := "%s\n%s"
const BODY_FONT_SIZE := 14
const DIM_FONT_SIZE := 12
## The Peoples tab's places row, a bordered button.
const PLACES_ROW_HEIGHT := 30.0
const PLACES_ROW_PADDING := 6
const STAND_BORDER := 1
const STAND_PADDING := 8
const ICON_BOX := 32.0
const NAME_CHIP_FONT_SIZE := 11
const HEADER_GAP := 4

## The labor model's change reasons that move what the "Shared sites" screen shows.
const PLACES_REFRESH_REASONS: Array[StringName] = [&"warn_off", &"dealings", &"world_herds", &"snapshot", &"connections", &"grid", &"forage_patches", &"deposits", &"goodwill"]
const TIP_ANSWER_LINK := "Open the shared sites, and answer there."
const PLACES_ROW_ARROW := "→"
