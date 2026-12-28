class_name HudReplyVocab
extends RefCounted

## **THE ANSWERS TO WHAT WE ASKED** (#844, `.claude/rules/client/warn-off.md` -> "Asks and answers"): the words, the reading
## of a command-event line into one row, and the panel's geometry. The sim tells the people that ASKED, in a `dealing` or
## `treaty` line carrying `with=<the people asked>`; a line carrying `from=` is the receiver's own and is never a reply.
## A leaf with pure `static func`s; `DealingReplyController` is the one reader.

# ---- the wire's tokens -------------------------------------------------------------------------------------------
const KEY_STATUS := "status"
const KEY_WITH := "with"
const KEY_FROM := "from"
const KEY_BY := "by"
const KEY_KIND := "kind"
const KEY_SOURCE := "source"
const KEY_REASON := "reason"
const KEY_REPORTED := "reported"
const REPORTED_ENVOY := "envoy"
const REASON_LINK_BROKEN := "link_broken"

const STATUS_LEFT := "left"
const STATUS_ACCEPTED := "accepted"
const STATUS_REFUSED := "refused"
const STATUS_DECLINED := "declined"
const STATUS_EXPIRED := "expired"
const STATUS_COUNTERED := "countered"
const STATUS_FAILED := "failed"
const STATUS_WITHDRAWN := "withdrawn"

## What was asked, by `ASKED_*`: the place for a demand or a stay offer, else one word.
const ASKED_DEMAND := "demand"
const ASKED_STAY := "stay_offer"
const ASKED_PEACE := "peace"
const ASKED_TREATY := "treaty"
const ASKED_TRADE := "trade"
const ASKED_WORDS := {ASKED_PEACE: "Peace", ASKED_TREATY: "Treaty", ASKED_TRADE: "Trade"}

# ---- the words ---------------------------------------------------------------------------------------------------
const WORD_LEFT := "Left"
const WORD_AGREED := "Agreed"
const WORD_REFUSED := "Refused"
const WORD_NO_ANSWER := "No answer"
const WORD_WANT_ELSE := "Want something else"
const WORD_FELL_THROUGH := "Fell through"
const WORD_NOTHING_SAID := "Nothing said"
const WORD_ROAD_BROKEN := "Road broken"

const TONE_HEALTHY := "healthy"
const TONE_DANGER := "danger"
const TONE_WARN := "warn"
const MARK_HEALTHY := "✓"
const MARK_DANGER := "✕"
const MARK_WARN := "!"

const ACTION_SOLDIERS := "soldiers"
const ACTION_ANSWER := "answer"
const SOLDIERS_LABEL := HudWarnVocab.ACTION_SEND_SOLDIERS
const ANSWER_LABEL := HudWarnVocab.ACTION_ANSWER_LINK
const ANSWER_TIP := "Open what they ask."
const PLACE_TIP := "Show this place."
const ROW_DETAIL_ONE := "1 answer"
const ROW_DETAIL_MANY_FORMAT := "%d answers"

# ---- the panel ---------------------------------------------------------------------------------------------------
const PANEL_NAME := "DealingReplies"
const PANEL_WIDTH := 420.0
const PANEL_PLACEMENT_X := 0.5
const NAME_FONT_SIZE := 15
const BODY_FONT_SIZE := 14
const ICON_SIZE := 24.0
const ROW_SEPARATION := 2
const ROW_GAP := 10
## Kept between the list's rows and its scrollbar so the bar never touches the answer word.
const SCROLLBAR_GAP := 10
## The list scrolls past this many rows, so the card's height never depends on how many replies came.
const ROWS_MAX_VISIBLE := 6
const NODE_LIST := "RepliesList"
const NODE_ROW_FORMAT := "Reply_%d"
const NODE_WHO := "ReplyWho"
const NODE_WHAT := "ReplyWhat"
const NODE_ICON := "ReplyIcon"
const NODE_WORD := "ReplyWord"
const NODE_ACTION := "ReplyAction"

## A reply is filed while its turn is played (tick = turn) or with the turn's resolution (tick = turn - 1).
const TICK_THIS_TURN_LAG := 0
const TICK_RESOLUTION_LAG := 1


static func token(detail: String, key: String) -> String:
	return HudEventVocab.detail_token(detail, key)


## What was asked, from the line's own `kind=` and the event's kind.
static func asked_of(event_kind: String, detail: String) -> String:
	var kind := token(detail, KEY_KIND)
	if kind == HudWarnVocab.KIND_DEMAND:
		return ASKED_DEMAND
	if kind == HudWarnVocab.KIND_STAY_OFFER:
		return ASKED_STAY
	if kind == HudWarnVocab.KIND_PEACE:
		return ASKED_PEACE
	if event_kind == HudEventVocab.KIND_TREATY or kind.contains(ASKED_TREATY):
		return ASKED_TREATY
	return ASKED_TRADE


## One command event as a reply row, or `{}` when it is not an answer to something we asked. `us` is our faction.
## `{seq, tick, status, people, asked, token, source, word, tone, mark, action}`.
static func parse(entry: Dictionary, us: int) -> Dictionary:
	var event_kind := String(entry.get("kind", ""))
	if event_kind != HudEventVocab.KIND_DEALING and event_kind != HudEventVocab.KIND_TREATY:
		return {}
	if int(entry.get("faction", HudConst.NO_FACTION_ID)) != us:
		return {}
	var detail := String(entry.get("detail", ""))
	if token(detail, KEY_FROM) != "" or not token(detail, KEY_WITH).is_valid_int():
		return {}
	var status := token(detail, KEY_STATUS)
	var asked := asked_of(event_kind, detail)
	var word := ""
	var tone := TONE_WARN
	match status:
		STATUS_LEFT:
			if token(detail, KEY_BY) == str(us):
				return {}
			word = WORD_LEFT
			tone = TONE_HEALTHY
			asked = ASKED_DEMAND
		STATUS_ACCEPTED:
			if asked == ASKED_DEMAND:
				return {}
			word = WORD_AGREED
			tone = TONE_HEALTHY
		STATUS_REFUSED, STATUS_DECLINED:
			word = WORD_REFUSED
			tone = TONE_DANGER
		STATUS_EXPIRED:
			word = WORD_NO_ANSWER
		STATUS_COUNTERED:
			word = WORD_WANT_ELSE
		STATUS_FAILED:
			word = WORD_FELL_THROUGH
		STATUS_WITHDRAWN:
			if token(detail, KEY_REASON) == REASON_LINK_BROKEN:
				word = WORD_ROAD_BROKEN
			elif token(detail, KEY_REPORTED) == REPORTED_ENVOY:
				word = WORD_NOTHING_SAID
			else:
				return {}
		_:
			return {}
	var source_token := token(detail, KEY_SOURCE)
	var action := ""
	if status == STATUS_COUNTERED:
		action = ACTION_ANSWER
	elif asked == ASKED_DEMAND and source_token != "" \
			and (status == STATUS_REFUSED or status == STATUS_DECLINED or status == STATUS_EXPIRED):
		action = ACTION_SOLDIERS
	return {
		"seq": int(entry.get("seq", 0)), "tick": int(entry.get("tick", -1)), "status": status,
		"people": int(token(detail, KEY_WITH)), "asked": asked, "token": source_token,
		"source": HudWarnVocab.source_from_token(source_token), "word": word, "tone": tone,
		"mark": mark_of(tone), "action": action,
	}


static func mark_of(tone: String) -> String:
	match tone:
		TONE_HEALTHY:
			return MARK_HEALTHY
		TONE_DANGER:
			return MARK_DANGER
	return MARK_WARN


static func tone_color(tone: String) -> Color:
	match tone:
		TONE_HEALTHY:
			return HudStyle.HEALTHY
		TONE_DANGER:
			return HudStyle.DANGER
	return HudStyle.WARN


## Is a line of tick `tick` one this turn shows?
static func is_current(tick: int, turn: int) -> bool:
	return tick == turn - TICK_THIS_TURN_LAG or tick == turn - TICK_RESOLUTION_LAG


static func row_detail(count: int) -> String:
	return ROW_DETAIL_ONE if count == 1 else ROW_DETAIL_MANY_FORMAT % count
