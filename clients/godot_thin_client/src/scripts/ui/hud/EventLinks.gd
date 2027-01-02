class_name EventLinks
extends RefCounted

## **What an event can be pressed for**: the place or army it is about, the Work tab, the source, and an
## army's two answers (or that it is out of sight). The event lines and All events offer the same ones.

const LEADER := "leader"
const ARMY := "army"
const WORK := "work"
const PLACE := "place"
const ATTACK := "attack"
const KEEP := "keep"
const GONE := "gone"
## A discovery: its screen, on what is new.
const KNOWLEDGE := "knowledge"

## The links that already lead to a place.
const PLACES: Array[String] = [LEADER, ARMY, PLACE]

const NAMES := {LEADER: "LeaderPlaceLink", ARMY: "ArmyEventLink", WORK: "WorkTabLink", PLACE: "PlaceLink",
	ATTACK: "AttackLink", KEEP: "KeepGoingLink", GONE: "OutOfSightNote",
	KNOWLEDGE: "KnowledgeLink"}


class Link:
	var kind := ""
	var word := ""
	var tip := ""
	## `false` is dim, and `tip` says why.
	var enabled := true
	var danger := false
	## What the press carries, by `kind`.
	var post := ""
	var place_id := 0
	var leader_id := 0
	var unit := 0
	var near_unit := 0
	var near_band := 0
	var band := 0
	var hex := Vector2i(-1, -1)
	var token := ""
	var seq := 0

	func _init(of_kind: String, said: String, tooltip: String = "") -> void:
		kind = of_kind
		word = said
		tip = tooltip


## `place_known` is `(token) -> bool`, whether a source can be placed now; unset, every one can.
static func of(event: Dictionary, words: EventWords, place_known: Callable) -> Array[Link]:
	var out: Array[Link] = []
	var kind := String(event.get("kind", ""))
	var detail := String(event["detail"])
	if kind == HudAttentionVocab.ATTENTION_KIND_KNOWLEDGE_LEARNED:
		out.append(Link.new(KNOWLEDGE, HudEventVocab.KNOWLEDGE_LINK_TEXT))
	if EventWords.is_life_line(event):
		_add(out, _leader(event))
	elif [HudLeaderVocab.EVENT_DIED, HudLeaderVocab.EVENT_OVERRUN].has(kind):
		_add(out, _army(event))
	var band := EventWords.work_tab_link_band(event)
	if band != HudConst.NO_BAND_ID:
		var work := Link.new(WORK, HudEventVocab.WORK_TAB_LINK_TEXT)
		work.band = band
		out.append(work)
	var token := EventWords.detail_token(detail, HudWarnVocab.DETAIL_SOURCE_KEY)
	if (HudWarnVocab.KINDS.has(kind) or kind == HudEventVocab.KIND_DEALING) \
			and not HudWarnVocab.source_from_token(token).is_empty():
		var place := Link.new(PLACE, HudWarnVocab.PLACE_LINK_TEXT, HudWarnVocab.PLACE_LINK_TIP)
		place.token = token
		if place_known.is_valid() and not bool(place_known.call(token)):
			place.enabled = false
			place.tip = HudWarnVocab.PLACE_LINK_OUT_OF_VIEW
		out.append(place)
	if words.offers_attack(event):
		var attack := Link.new(ATTACK, HudEventVocab.ARMY_SIGHTED_ATTACK_TEXT,
			HudEventVocab.ARMY_SIGHTED_ATTACK_TOOLTIP)
		attack.danger = true
		attack.unit = _int_of(detail, "unit")
		attack.near_unit = _int_of(detail, "near_unit")
		attack.near_band = _int_of(detail, "near_band")
		out.append(attack)
		var keep := Link.new(KEEP, HudEventVocab.ARMY_SIGHTED_KEEP_GOING_TEXT,
			HudEventVocab.ARMY_SIGHTED_KEEP_GOING_TOOLTIP)
		keep.seq = int(event.get("seq", 0))
		out.append(keep)
	elif words.shows_out_of_sight(event):
		out.append(Link.new(GONE, HudEventVocab.OUT_OF_SIGHT_NOTE))
	return out


## The node a link is drawn as; `GONE` is words, the rest press `on_press`.
static func control(link: Link, on_press: Callable, size: int) -> Control:
	if link.kind == GONE:
		var note := LookStyle.text(size, LookStyle.Tone.QUIET, link.word)
		note.name = NAMES[link.kind]
		note.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		return note
	var button := LookStyle.link(link.word, on_press.bind(link), size)
	button.focus_mode = Control.FOCUS_NONE
	button.name = NAMES[link.kind]
	button.tooltip_text = link.tip
	if not link.enabled:
		LookStyle.set_link_enabled(button, false, link.tip)
	if link.danger:
		for color_name in ["font_color", "font_hover_color", "font_pressed_color"]:
			button.add_theme_color_override(color_name, LookStyle.DANGER)
	return button


static func _add(out: Array[Link], link: Link) -> void:
	if link != null:
		out.append(link)


static func _int_of(detail: String, key: String) -> int:
	var raw := EventWords.detail_token(detail, key)
	return int(raw) if raw.is_valid_int() else 0


## `Show`: the hex when the event states one, else the unit in the order of battle. `null` with neither.
static func _army(event: Dictionary) -> Link:
	var detail := String(event["detail"])
	var out := Link.new(ARMY, HudLeaderVocab.EVENT_SHOW_LINK)
	out.unit = _int_of(detail, "unit")
	out.hex = EventWords.army_event_hex(detail)
	return null if out.unit == 0 and out.hex.x < 0 else out


## `Show`: the place led, else a living pool leader's row. `null` for a dead pool leader, who is nowhere.
static func _leader(event: Dictionary) -> Link:
	var detail := String(event["detail"])
	var post := EventWords.detail_token(detail, HudLeaderVocab.EVENT_POST_KEY)
	var alive := String(event.get("kind", "")) == HudLeaderVocab.EVENT_OLD
	var raw_place := EventWords.detail_token(detail, post) if post != "" else ""
	var out := Link.new(LEADER, HudLeaderVocab.EVENT_SHOW_LINK)
	out.post = post
	out.place_id = int(raw_place) if raw_place.is_valid_int() else 0
	out.leader_id = _int_of(detail, HudLeaderVocab.EVENT_LEADER_TOKEN.trim_suffix("=")) if alive else 0
	if post == HudLeaderVocab.EVENT_POST_POOL:
		return null if out.leader_id == 0 else out
	return out if raw_place.is_valid_int() else null
