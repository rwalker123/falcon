extends RefCounted

## Words, groups and sizes of what needs the player: the orb's one word, the line beside it, the bottom
## panel's need and the `Needs you` view.

## The three groups in the order the player meets them, and the fourth, what is answered already.
enum Group { BLOCKING, DANGER, WHEN_YOU_LIKE, ANSWERED }

const GROUP_TITLES := {
	Group.BLOCKING: "Before the turn can end", Group.DANGER: "In danger",
	Group.WHEN_YOU_LIKE: "When you like", Group.ANSWERED: "Answered",
}

const TITLE := "Needs you"
const TURN := "Turn %d"
const TURN_LEAD := "Turn "

# ---- the orb's one word: what a press does ---------------------------------------------------
const WORD_ANSWER := "Answer"
const WORD_FIGHT := "Fight"
const WORD_OUTFIT := "Outfit"
const WORD_LOOK := "Look"
const WORD_END := "End turn"
const WORD_WAITING := "Waiting"
const WAITING_FOR_OTHERS := "Waiting for the others"
## A press does nothing for this long after the word or what it does changes.
const PRESS_PAUSE_SEC := 0.5

const STEP_FORMAT := "need %d of %d"
## The one need the proposal rows fold into.
const PROPOSALS_KIND := "proposals"
## The need's words where a panel leaves no room for the sentence, by kind: whole words, no wider than the
## orb. A card put off says `SHORT_WAITING`, a kind with none of its own `SHORT_NEED`.
const SHORT_WORDS := {
	HudAttentionVocab.ATTENTION_KIND_STARVING: "Starving",
	HudAttentionVocab.ATTENTION_KIND_LOSING_POPULATION: "People lost",
	HudAttentionVocab.ATTENTION_KIND_LOW_MORALE: "Low morale",
	HudAttentionVocab.ATTENTION_KIND_IDLE_WORKERS: "Hands free",
	HudAttentionVocab.ATTENTION_KIND_FOOD_FALLING: "Food falling",
	HudAttentionVocab.ATTENTION_KIND_LOW_YIELD: "Hands wasted",
	HudAttentionVocab.ATTENTION_KIND_SPOILING: "Food spoils",
	HudAttentionVocab.ATTENTION_KIND_STOREHOUSE: "Storehouse",
	HudAttentionVocab.ATTENTION_KIND_LAND_SHORTFALL: "Short of land",
	HudAttentionVocab.ATTENTION_KIND_STARVING_PEN: "Pen starving",
	HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_RUNG: "Land untended",
	HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_HERD: "Herd untended",
	HudAttentionVocab.ATTENTION_KIND_AWAITING_ORDERS: "Orders due",
	HudAttentionVocab.ATTENTION_KIND_STORE_FALLING: "Store falling",
	HudAttentionVocab.ATTENTION_KIND_HERD_THINNING: "Herd thinning",
	HudDealingsVocab.ATTENTION_KIND_DEALING: "An offer",
	HudAttentionVocab.ATTENTION_KIND_DECISION: "A question",
	HudAttentionVocab.ATTENTION_KIND_OPENING_LOADOUT: "Outfitting",
	HudAttentionVocab.ATTENTION_KIND_LOADOUT_KIT_SHORT: "Kit short",
	HudAskVocab.ATTENTION_KIND: "A request",
	HudWarnVocab.ATTENTION_KIND_HELD: "Ground held",
	HudStoresVocab.KIND_SHORT: "Goods short",
	HudStoresVocab.KIND_ASK: "Goods asked",
	HudTribeVocab.ORB_KIND: "A proposal",
	HudTribeVocab.ORB_JOIN_KIND: "City offer",
	HudLeaderVocab.ORB_NEEDED_KIND: "No leader",
	HudLeaderVocab.ORB_LOST_KIND: "Leader lost",
	HudLeaderVocab.ORB_EMPTY_KIND: "No leader",
	HudLeaderVocab.ORB_EXPOSED_KIND: "HQ exposed",
	HudLeaderVocab.ORB_DIED_KIND: "Leader died",
	PROPOSALS_KIND: "Proposals",
	LATER_KIND: "Goods later",
	NOBODY_KIND: "Goods short",
	HudAttentionVocab.ATTENTION_KIND_PLACE_LOST: "Place lost",
}
const SHORT_WAITING := "A card waits"
const SHORT_NEED := "A need"
const SHORT_FIGHT := "A battle"
const SHORT_OTHERS := "Their turn"

## A canvas this much wider than tall stands the arrows in the bottom panel.
const ULTRAWIDE_ASPECT := 2.3

# ---- kinds of row that are news: All events tells them ---------------------------------------
const NEWS_KINDS: Array[String] = [
	HudAttentionVocab.ATTENTION_KIND_CREW_HANDOFF, HudAttentionVocab.ATTENTION_KIND_GATHERING,
	HudAttentionVocab.ATTENTION_KIND_LEADER_EMERGED, HudAttentionVocab.ATTENTION_KIND_KNOWLEDGE_LEARNED,
	HudLeaderVocab.ORB_RISEN_KIND, HudLeaderVocab.ORB_OLD_KIND,
]
## Something is being lost: these stand under `In danger`, in red.
const DANGER_KINDS: Array[String] = [
	HudAttentionVocab.ATTENTION_KIND_STARVING, HudAttentionVocab.ATTENTION_KIND_LOSING_POPULATION,
	HudAttentionVocab.ATTENTION_KIND_LOW_MORALE, HudAttentionVocab.ATTENTION_KIND_STARVING_PEN,
	HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_RUNG, HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_HERD,
	HudAttentionVocab.ATTENTION_KIND_STORE_FALLING, HudAttentionVocab.ATTENTION_KIND_HERD_THINNING,
	HudWarnVocab.ATTENTION_KIND_HELD, HudLeaderVocab.ORB_EXPOSED_KIND,
	HudAttentionVocab.ATTENTION_KIND_PLACE_LOST,
]
## Rows a chief's proposal rides: two or more fold into one need.
const PROPOSAL_KINDS: Array[String] = [
	HudAttentionVocab.ATTENTION_KIND_IDLE_WORKERS, HudAttentionVocab.ATTENTION_KIND_FOOD_FALLING,
	HudAttentionVocab.ATTENTION_KIND_LOW_YIELD, HudAttentionVocab.ATTENTION_KIND_SPOILING,
	HudAttentionVocab.ATTENTION_KIND_STOREHOUSE,
]
const PROPOSALS_TITLE := "Their leaders propose work"
const HANDS_FREE_FORMAT := "%s hands free in %d %s"
const PROPOSALS_IN_FORMAT := "Proposals in %d %s"
const WARDS := "wards"
const BANDS := "bands"
const WARD := "ward"
const BAND := "band"
const LIKE_COUNT_FORMAT := "· %d %s"
const HANDS_FREE_IN_FORMAT := "%s hands free, %s"
const ONE_HAND_FREE_IN_FORMAT := "1 hand free, %s"
## The one line the asks for goods far off fold into.
const LATER_KIND := "later_asks"
const LATER_FORMAT := "%d %s will want goods later"
const ONE_LATER := "1 %s will want goods later"
## The one line the asks nobody can cover fold into, and its list.
const NOBODY_KIND := "nobody_asks"
const NOBODY_FORMAT := "%d %s are short of goods nobody can spare"
const ONE_NOBODY := "1 %s is short of goods nobody can spare"
const NOBODY_ENTRY_KIND := "nobody_entry"
const NOBODY_ENTRY_FORMAT := "%s · %s"
const STORES := "Stores"
## The sim's phrases that name a hex, said without it.
const THE_PATCH := "the patch"
const A_PATCH := "a patch"
const AT_FORMAT := " at %s"
## The idle count inside a chief's sentence.
const IDLE_COUNT_PATTERN := "\\b\\d+ (idle hands?|hands? idle|hands? wasted)"
const LOW_MORALE_TITLE_FORMAT := "%d %s low on morale"
const LOW_MORALE_LEFT_FORMAT := "%d%% output, %s left this turn"
const LOW_MORALE_DETAIL_FORMAT := "%d%% output"
const LEFT_FORMAT := "%s left this turn"

const FREE_FORMAT := "%s free"
const FREE_OF_FORMAT := "%s of %s free"
const NAMED_FREE_FORMAT := "%s, %s free"
const GAIN_FORMAT := "+%s food"
const GAIN_DECIMALS := 1
const GAIN_LEAST := 0.05
const PROMISED_FORMAT := "Promised to the %s"
const APPROVE := HudAttentionVocab.PROPOSAL_APPROVE_LABEL
const NOT_NOW := HudAttentionVocab.PROPOSAL_NOT_NOW_LABEL
const APPROVE_ALL_FORMAT := "Approve all %d"
const APPROVE_SOME_FORMAT := "Approve %d"
const OPEN := "Open"
const SENT_APPROVED := "Approved"
const SENT_LATER := "Not now"
const SENT_JOINED := HudTribeVocab.JOIN_NOW_LABEL
## Who an offer comes from, and what an answer to it is counted by: who, of which band, for what.
const ASKS_CHIEF := "chief"
const ASKS_TRIBE := "tribe"
const ASKS_JOIN := "join"
const ASKS_ADVICE := "advice"
const SENT_KEY_FORMAT := "%s:%d:%s"
const TRIBE_KEY_FORMAT := "%s:tribe"
## The order never left the client.
const TURN_NOT_SENT := "Your turn was not sent"
const SHORT_NOT_SENT := "Not sent"
const SHOW_ON_MAP := "Show on map"
const CHANGE := "Change"
const NOTHING := "Nothing needs you"
## Between the parts of a key.
const KEY_FORMAT := "%s:%s"
const POINT_FORMAT := "%d,%d"


## What a band's line says in a folded need: its output where morale is low, else its free hands.
static func member_words(member: Dictionary, with_left: bool) -> String:
	if not member.has("output"):
		return FREE_FORMAT % HudArmyVocab.grouped(int(member["free"]))
	if with_left and int(member["left"]) > 0:
		return LOW_MORALE_LEFT_FORMAT % [int(member["output"]), HudArmyVocab.grouped(int(member["left"]))]
	return LOW_MORALE_DETAIL_FORMAT % int(member["output"])


static func short_words(kind: String) -> String:
	if HudAttentionVocab.is_waiting_kind(kind):
		return SHORT_WAITING
	return String(SHORT_WORDS.get(kind, SHORT_NEED))
