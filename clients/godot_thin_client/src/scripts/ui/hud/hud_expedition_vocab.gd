class_name HudExpeditionVocab

## A party already walking home: the recall verb's face and why it cannot be pressed.
const EXPEDITION_RETURNING_WORD := "Returning"
const EXPEDITION_RETURNING_TOOLTIP := "Heading home — folds workers + provisions back on arrival."

## Expedition + action-status vocabulary. `STATUS_HINTS` embeds the `EXPEDITION_PHASE_*` keys, so the
## two families MUST live in one module (load-time cycle safety).

# Scouting expedition (docs/plan_exploration_and_sites.md §2). A detached party is a cohort
# tagged Expedition flowing through the same populations[] array as a band; it carries no labor
# in v1, so its drawer shows a dedicated mission/phase/party/provisions readout + Recall/Move
# instead of the labor-allocation panel. The outfit affordance (party stepper + send) lives on a
# resident band's allocation panel.
const EXPEDITION_MISSION_SCOUT := "scout"

## **THE SHIPMENT** (arc #527, issue #517) — a shipment is a party that WALKS IT. It names no
## herd and takes no floor; what it names is another BAND, and what it carries is a manifest drawn
## off its home band's stores (`expedition_cargo_food` + `expedition_cargo_fodder` +
## `expedition_cargo_materials` — three accounts that never convert, and are never summed on screen).
##
## **THE DESTINATION HAS A KEY AND A DISPLAY TWIN, and only one of them may be rendered**:
## `expedition_destination_band` is the `BandId`
## `send_trade_expedition` addresses, `expedition_destination_name` is the string a readout shows,
## resolved sim-side at launch and carried for the party's life because the party outlives its
## destination's presence in the viewer's world.
##
## It reuses the phases that already exist (`outbound` → deposit → `returning`), so no phase word is
## added here.
const EXPEDITION_MISSION_TRADE := "trade"

const EXPEDITION_MISSION_STATION := "station"

## **AN ARMY'S MARCH PARTY** — the detached party a unit (or a militia war party) becomes when sent at a camp
## (`ExpeditionMission::Attack`). It is the ARMY, not a band: the units rows state its soldiers, so a population row
## carrying this mission is kept out of every band list.
const EXPEDITION_MISSION_ATTACK := "attack"

## Whether a population row (`units` entry) is an army's march party. THE ONE PREDICATE: the band list, the
## re-click ring, the band token and the scout-party symbol all ask it, so none of them can disagree about whether
## the party is a band. The unit symbol is its only mark on the map.
static func is_army_march_party(unit: Dictionary) -> bool:
	return bool(unit.get("is_expedition", false)) \
		and String(unit.get("expedition_mission", "")) == EXPEDITION_MISSION_ATTACK

## **AN ENVOY** (early diplomacy C2): a party with no cargo that walks a treaty proposal to another people's
## band and posts it on arrival. It carries `envoy_terms` on its cohort row.
const EXPEDITION_MISSION_ENVOY := "envoy"

## **A STATIONED PARTY** (issue #774) — people a band posts at a band it holds a live tie with. The
## host is named exactly as a shipment's destination is (`expedition_destination_band` is the key,
## `expedition_destination_name` the display twin), and the home band feeds the party from its own
## food, so it carries no cargo and publishes no food runway (`turns_of_food` reads 999). It walks the
## shipment's `outbound` phase, then sits in `stationed` until a recall, withdrawn hospitality, a short
## larder at home or a vanished host ends the post.
const EXPEDITION_PHASE_STATIONED := "stationed"

const EXPEDITION_PHASE_OUTBOUND := "outbound"

# One source: the phase key `awaiting` is also the status-glyph key + the orb producer's key.
const EXPEDITION_PHASE_AWAITING := FoodIcons.STATUS_AWAITING

const EXPEDITION_PHASE_RETURNING := "returning"

const EXPEDITION_MISSION_LABELS := {
	"scout": "Scouting expedition",
	"trade": "Trade party",
	"station": "Stationed people",
	"envoy": "Envoy",
}

## **THE PARENTHETICAL FORMS** — the mission word `HudFormat.band_name` tags a detached party's name
## with, so a party reads `Ashfell (Scout)` beside its home band's bare `Ashfell`. One word each,
## because they ride INSIDE a name on a map marker; the long forms above stay exactly as they are for
## the rows that state a mission as a fact rather than as an epithet.
##
## A mission missing from this table degrades to the BARE band name — never to `Ashfell ()`, which is
## why the caller tests `has` rather than reading a default out of it.
## A scout party that follows an army is RECON on screen; ordinary tile scouting stays "Scout". The party's
## cohort carries the followed army's unit id under this key (0 / absent = not following).
const PARTY_FOLLOW_KEY := "expedition_follow_unit"
const PARTY_RECON_LABEL := "Recon"
## A following party's mission line: `Recon (following <army name>)`; the army's name is dropped where the
## sighted list is not to hand (`PARTY_RECON_LABEL` alone).
const PARTY_RECON_FOLLOWING_FORMAT := "Recon (following %s)"
## A party's panel heading (`PartyPanelModel`); its home band stands quiet beside it.
const PARTY_HEADINGS := {
	"scout": "Scouting party",
	"trade": "Trade party",
	"station": "Stationed people",
	"envoy": "Envoy",
}
const PARTY_FROM_FORMAT := "from %s"
const PARTY_PEOPLE_WORD := "people"
const PARTY_TO_FORMAT := "to %s"
const PARTY_WITH_FORMAT := "with %s"
## Missions whose bound band is where they walk to; any other is with it.
const MISSIONS_SENT_TO_A_BAND: Array[String] = ["trade", "envoy"]
## Missions that stand where they are sent, so a Move holds (recon aside, which follows its army).
const MISSIONS_THAT_TAKE_MOVE: Array[String] = ["scout"]
const PARTY_FOOD_TOOLTIP := "Food for the road"
## Beside a party's food figure: `24` `food, 6 turns`.
const PARTY_FOOD_SIDE := "food, %s"
const PARTY_TRADE_FOOD_WORD := "food to trade"
const PARTY_GIFT_FOOD_WORD := "food to give"
const PARTY_GOOD_TOOLTIP := "%s · %.1f carried in all"
const PARTY_MORE_FORMAT := "%d more"
const PARTY_MORE_ENTRY := "%s %s"
const PARTY_GOODS_JOIN := " · "

const PARTY_SHORT_LABELS := {
	"scout": "Scout",
	"trade": "Trade",
	"station": "Station",
	"envoy": "Envoy",
}

## How the mission word joins the name: `<band> (<mission>)`.
const PARTY_NAME_FORMAT := "%s (%s)"

## **A SHIPMENT OR AN ENVOY STANDING IN A CAMP IS NOT WAITING FOR ORDERS** -- it is waiting for the people
## it came to answer. `awaiting` on these two missions reads this, and its hint says so; every other
## mission keeps `Awaiting orders` (it IS parked until the player acts).
const MISSIONS_WAITING_ON_AN_ANSWER: Array[String] = [EXPEDITION_MISSION_TRADE, EXPEDITION_MISSION_ENVOY]
const EXPEDITION_PHASE_WAITING_ON_ANSWER_LABEL := "Waiting on an answer"
const STATUS_HINT_WAITING_ON_ANSWER := "waiting in their camp for them to answer"

const EXPEDITION_PHASE_LABELS := {
	"outbound": "Outbound",
	"awaiting": "Awaiting orders",
	"returning": "Returning",
	"stationed": "Stationed",
}

# ---- Action-status vocabulary: row GLYPHS, tooltip WORDS ---------------------------------------
# A Current-actions / Active-expeditions row states its state with a GLYPH (`FoodIcons.STATUS_ICONS`,
# the one glyph registry, exactly like the policy icons) and moves the WORDS into the row tooltip.
# The rows were spelling everything out (`🌰 Forage (27, 26) [sustain] · pending`) — long, and the
# pending row is ALREADY amber, so "· pending" repeated what the tint said.
# Two orthogonal layers (see `FoodIcons.STATUS_ICONS`), kept deliberately separate:
#   • STATUS — what the action is doing: a confirmed local forage/hunt row has no sim phase, it is
#     simply `working`; an expedition's is the sim's `ExpeditionPhase`.
#   • `pending` — a state of the ORDER, not the action (composed locally, not yet acknowledged by the
#     sim, resolves on turn advance). It rides on ANY row, is a MODIFIER (never a phase member), and
#     takes the row's glyph slot + keeps the amber label tint that ties it to the pending map hex.
# EXCEPTION — `awaiting` KEEPS ITS WORDS. It is not a status but a DEMAND ON THE PLAYER: the party is
# parked at its objective burning provisions until you act. A status you already expect is fine to
# hide behind a hover; a call to action must never require one. So an awaiting row renders
# glyph + WARN-tinted words, while every other state is glyph-only.
# Separates a row's trailing glyphs from its label (and from each other): "🌰 Forage (27, 26)  ♻  ●".
const ROW_GLYPH_SEPARATOR := "  "

# Word forms for the two ORDER-level statuses. The expedition PHASE words are NOT duplicated here —
# `HudFormat.status_label` reads them from `EXPEDITION_PHASE_LABELS`, their single source of truth.
const STATUS_LABELS := {
	FoodIcons.STATUS_PENDING: "Pending",
	FoodIcons.STATUS_WORKING: "Working",
}

# The one-line behaviour hint the tooltip appends after the status word ("" = the word says it all).
const STATUS_HINTS := {
	FoodIcons.STATUS_PENDING: "starts when you advance the turn",
	FoodIcons.STATUS_WORKING: "",
	EXPEDITION_PHASE_OUTBOUND: "heading to the target",
	EXPEDITION_PHASE_AWAITING: "parked at the objective — it needs an order",
	EXPEDITION_PHASE_RETURNING: "heading home",
	EXPEDITION_PHASE_STATIONED: "staying with the host, fed from home",
}

const STATUS_HINT_FORMAT := "%s — %s"

## The amber callout on a party that has reached its objective and is standing there for orders.
## **IT NAMES EVERY ACTION THE DRAWER OFFERS, AND ONLY THOSE.** Founding a band is no longer one of
## them — a band splits where it stands (issue #511, `docs/plan_band_fission.md`), so an arrived
## scouting party has exactly the two answers below and this sentence must not imply a third.
const EXPEDITION_AWAITING_CALLOUT := "Reached its objective — Move it onward or Recall it home."

# ---- The stationed party's rows (issue #774) ------------------------------------------------------
# One sentence per phase on the Parties zone row; `%s` is the host's name, resolved through
# `HudBandLaborState.host_label_for_id` (a band this faction holds, else the name the tie remembers,
# else `Band near (x, y)` — never the `BandId`).
const STATION_ROW_STATIONED_FORMAT := "Stationed with %s"
const STATION_ROW_OUTBOUND_FORMAT := "Going to stay with %s"
const STATION_ROW_RETURNING_FORMAT := "Coming home from %s"
## The drawer / inspector strip's host row key.
const STATION_HOST_ROW := "Host"
