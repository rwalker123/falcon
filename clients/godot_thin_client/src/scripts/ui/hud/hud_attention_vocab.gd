class_name HudAttentionVocab

## Turn-orb attention / band-decline vocabulary (the attention-registry producers + the losing-
## population decline reasons).

# Turn-orb attention contract (see TurnOrb.gd). The folded-in Alerts panel became
# three producers here: starving (critical), losing_population (warn), idle_workers (warn) —
# plus a fourth, awaiting_orders (warn): an expedition parked at its objective, burning provisions
# until the player acts. That is structurally the SAME class as idle workers (a demand on the
# player, an efficiency loss, not a crisis), so it shares their WARN severity and, like them, must
# be discoverable from the orb rather than only by having the right band panel open.
const ATTENTION_KIND_STARVING := "starving"

const ATTENTION_KIND_LOSING_POPULATION := "losing_population"

const ATTENTION_KIND_IDLE_WORKERS := "idle_workers"
const IDLE_HANDS_LABEL_FORMAT := "%d hands free"
const IDLE_HAND_LABEL_ONE := "1 hand free"

const ATTENTION_KIND_AWAITING_ORDERS := "awaiting_orders"

# A pen whose keeper could not pay this turn's feed: the herd is SHRINKING every turn, and with it
# the yield a 25-turn investment was built for. It recovers if fed again, so this is a reversible
# loss the player must be told about WHILE it is reversible — exactly what the orb is for.
#
# SEVERITY IS DELIBERATELY WARN, NOT CRITICAL, and that is a framing decision about DOUBLE-REPORTING:
# a pen only goes unfed when the keeper's larder came up short, so the SAME empty larder normally
# also trips `starving` (critical) on that band. The two are not one alert twice — they are two
# different LOSSES from one cause (the people are dying / the herd is dying), with two different
# subjects, two different jumps (the band's tile / the herd's tile) and two different remedies. But
# only ONE of them gets to shout: the band's `starving` row stays the critical headline, and the pen
# row rides below it as the consequence the player would otherwise never see coming.
const ATTENTION_KIND_STARVING_PEN := "starving_pen"

const ATTENTION_PEN_LABEL_FORMAT := "%s pen starving"

# The detail carries the fed fraction and the consequence — and NOTHING else. It deliberately does
# NOT name the keeper band: the orb's rows CLIP at POPOVER_WIDTH (sized to the widest producer), and
# appending "· Band 1" pushed this row past it (rendered, looked at, cut). The row already names the
# herd, and its Jump lands on that herd — the band adds nothing the player can act on here.
const ATTENTION_PEN_DETAIL_FORMAT := "%d%% fed — the herd is shrinking"

## **A BUILT RUNG THE BAND'S KEEPING POOL DID NOT COVER** (issue #442; the test corrected against
## `docs/plan_standing_upkeep.md` §2.5) — a Tended Patch or a Field whose Agriculture pool came up
## short, or a tamed/penned herd whose Husbandry pool did. Both are the same loss: 25 turns of
## investment bleeding back to wild while the player looks somewhere else.
##
## **IT IS THE SHORTFALL, NOT A CREW COUNT, AND BOTH WEBS HAD IT WRONG.** The plant half asked *is
## anybody FORAGING this patch* and the animal half compared the herd's HUNT party against
## `upkeepWorkersNeeded`. Keeping is a band-level POOL: there are no per-source keepers to count, a
## patch nobody harvests is still kept, and a herd whose hunting party is smaller than its keeper
## demand is the ordinary case — so the plant test alarmed on every idle rung and the animal one on
## nearly every managed herd. Both now ask `SourceForecast.is_under_kept`, the one gate the source's
## own card asks, so the orb and the card cannot disagree.
##
## **IT CANNOT LIVE ON THE WORK BOARD, and that is why it is an attention row.** The board lists
## ASSIGNMENTS; a source whose keeping is short may have none, so it is *absent* from the board rather
## than flagged on it — the one state the board structurally cannot report. The orb is the generic
## "something needs you" hub and finds the player wherever they are looking.
##
## WARN, not critical, for the `starving_pen` reason: it is a reversible loss, and the grace means it
## has usually not even begun. **The urgency lives in the DETAIL TEXT, not in a persistent counter row**
## — a permanent countdown on a card would make the player watch a number instead of act on it.
const ATTENTION_KIND_UNDER_KEPT_RUNG := "under_kept_rung"

const ATTENTION_KIND_UNDER_KEPT_HERD := "under_kept_herd"

# `Tended Patch (31, 18) under-kept` — the rung noun comes from HudComposeVocab.IMPROVEMENT_DONE_LABELS,
# never retyped, so the alert and the compose sheet's done-state label name the rung identically.
#
# **THE `at` IS GONE, and it is a hex the row was always naming that way elsewhere**: the work board
# writes `Forage (27, 26)` and the map's own labels carry the bare pair. It was the two characters
# between this label fitting the popover and clipping mid-word, and the whole client already reads a
# following `(x, y)` as *where*.
const ATTENTION_UNDER_KEPT_LABEL_FORMAT := "%s (%d, %d) under-kept"

# THE COUNTDOWN CLAUSE, and its three readings. `neglectGraceRemaining` is `(grace + 1) - neglect`:
# `0` means the ground is reverting NOW, `N > 0` means it starts in N more turns of shortfall. The
# third case is `hasNeglectGrace == false` — no countdown published — which must render NO number at
# all, because a false bool beside a `0` would otherwise read as the most urgent state there is.
#
# **THEY LOST THEIR SUBJECTS, AND THE ROW IS WHY.** They read `the tending lapses in %d turn%s` and
# `the ground is reverting now` when the clause was the WHOLE detail and had to say what it was about.
# It is the second half of a sentence now — the pool and its bill lead — so the subject is already on
# the row, and every word spent restating it is a word of the countdown that clips off the popover.
const ATTENTION_LAPSE_SOON_FORMAT := "lapses in %d turn%s"

const ATTENTION_LAPSE_NOW := "reverting now"

# **NOT "nobody is keeping it"** — that named a per-source crew that does not exist, and it read as a
# contradiction beside a detail already quoting a PARTIAL shortfall. All this case knows is that the
# source published no countdown, so that is what it says — and it says it in the two words the row
# has left, this being the longest of the three clauses to sit behind the longest of the two bills.
const ATTENTION_LAPSE_UNKNOWN := "no countdown"

# `Aurochs Herd under-kept` — the herd's own label; the plant web names its hex instead, which a herd
# cannot (it migrates).
const ATTENTION_UNDER_KEPT_HERD_LABEL_FORMAT := "%s under-kept"

# **WHERE THE FACT ENDS AND THE CONSEQUENCE BEGINS**, spelled once and INTERPOLATED into the detail
# format below rather than typed inside it. A countdown can only appear after it, and the bill before
# it carries digits of its own — so an assertion that *no countdown is rendered* has to be made about
# the tail, and it must split on the same string the row was joined with.
const ATTENTION_CLAUSE_SEPARATOR := " — "

# `Husbandry short 1 work — sheds in 3 turns`, and `Agriculture short 1.5 work — reverting now` on
# the plant web. ONE format for both webs, because under the pooled model they are one sentence:
# which POOL is short, by how much WORK, and what happens next.
#
# **`a turn` IS DROPPED AND THE RATE IS NOT LOST WITH IT.** Every figure the keeping model states is
# per turn — the pool card's coverage line, the offered rung's standing price, the sim's own demand —
# so the unit is the arc's default rather than this row's claim, and the two words it costs are two
# words of the countdown that would otherwise clip off the popover.
#
# **IT QUOTES WORK, AND ITS SUBJECT IS THE SITE'S OWN CREW.** It named a POOL (`Husbandry short 1
# work`) until `docs/plan_site_crews.md` retired the keeping pools: a patch or a herd is kept by the
# crew on its own work row now, so the remedy is that row's stepper and the row names the crew. The
# bill stays in the work units the sim bills it in — hands are the wrong unit once gear moves how many
# hands a rate takes.
## The shortfall prints to two decimals, trimmed: a real shortfall can be a few hundredths of a work
## unit, and the one-decimal `format_work_units` would print it as `0.0`.
const ATTENTION_UNDER_KEPT_SHORTFALL_DECIMALS := 2
const ATTENTION_UNDER_KEPT_DETAIL_FORMAT := "Crew short %s work" \
    + ATTENTION_CLAUSE_SEPARATOR + "%s"

const ATTENTION_SHED_SOON_FORMAT := "sheds in %d turn%s"

# `shedding animals now` — the noun went for the plant clauses' reason: the row above it already names
# the herd, so *animals* was the third time this card said what was at stake.
const ATTENTION_SHED_NOW := "shedding now"

# English plural suffix for the countdown clauses ("in 1 turn" / "in 2 turns"). Spelled once, beside
# the formats that interpolate it.
const ATTENTION_TURN_PLURAL_SUFFIX := "s"

## The Telling (docs/plan_the_telling.md): a narrative fork awaiting the player's answer.
##
## CRITICAL and `blocking` — it holds the end-turn, as do the camp-gates rows (`TurnOrbController._gates_blocking_attention`,
## an army at a camp's gates awaiting an answer); no other producer does. That is a
## deliberate asymmetry with every other row: a starving band is a loss you can choose to accept,
## but a fork is the game asking who your people ARE, and letting it scroll past unanswered is the
## one outcome the arc cannot afford. The out is not "ignore it" but the DEFER choice, which the
## panel always offers and always keeps enabled.
##
## It is NON-LOCATING (x/y = -1): the question lives in a panel, not on a hex, so the orb row reads
## `Open ▸` and routes through `panel_requested` rather than a map jump.
const ATTENTION_KIND_DECISION := "decision"

const ATTENTION_NON_LOCATING := -1

## The orb's rows CLIP at POPOVER_WIDTH, and a fork's narration is a paragraph — so the row carries
## only a fixed prompt and the fork's own first clause; the QUESTION itself belongs in the panel.
const ATTENTION_DECISION_LABEL := "A question awaits an answer"

const ATTENTION_DECISION_DETAIL_MAX_CHARS := 64

const ATTENTION_DECISION_DETAIL_ELLIPSIS := "…"

const UNANSWERED_FORK_LABEL := "A question went unanswered"

const UNANSWERED_FORK_DETAIL := "The turn advanced past a pending fork — it will settle as if nothing was said."

## **A FINISHED BUILD HANDED ITS CREW SOMEWHERE** (`docs/plan_standing_upkeep.md` §2.3). The turn a
## rung completes, its builders have finished the thing they were staffed for: if the finished rung
## declares an upkeep those hands CARRY onto its keeping, and if it does not they are FREE. Either
## way it is a re-allocation the player did not type, on the turn they are deciding what to do next.
##
## **IT IS AN ATTENTION ROW BECAUSE OF WHEN IT HAS TO BE READ.** The sim announces it on the feed,
## which is a log — read after the fact, if at all — and the whole point of the hand-off is that the
## player can re-task those hands BEFORE ending the turn. The orb is the surface that finds them
## wherever they are looking, which is exactly the requirement.
##
## **INFO, not warn.** Nothing is wrong: a build finished, which is the good news, and the row exists
## to hand back a decision rather than to report a loss. It sorts below every real problem.
const ATTENTION_KIND_CREW_HANDOFF := "crew_handoff"

## **A GATHERING WAS HELD THIS TURN** (#698) -- two bands met. A NOTICE, `info`, LOCATING: it jumps to
## the band MET (the event's `band`, resolved by `AttentionController._met_band_tile`), and is
## non-locating only when that band cannot be resolved. Deliberately NOT on
## `ATTENTION_KINDS_WITH_A_PANEL`: nothing is wrong, and the row's text is the sim's own sentence
## (`Elk Band met River Band at (12, 7).`), shown verbatim rather than recomposed. Keyed on the event
## kind alone; the detail is never parsed.
const ATTENTION_KIND_GATHERING := "gathering_held"

## The event kind on the command-event stream that raises it, and the row's fallback label.
const GATHERING_EVENT_KIND := "gathering_held"
const ATTENTION_GATHERING_LABEL := "A gathering"

## The row's label — the sim's own sentence, verbatim (*"3 of your cultivate crew stay on (31, 18) to
## keep it"*). Not recomposed here: the sim knows which rung finished, how many hands moved and where
## they went, and a second phrasing of one event is how two surfaces come to describe it differently.
const ATTENTION_HANDOFF_DETAIL_CARRIED := "they are on its keeping now — the source's own sheet moves them"

const ATTENTION_HANDOFF_DETAIL_FREED := "they are idle — the band's list has them"

## **NON-LOCATING**, like the fork row: the event names its source in words but carries no
## coordinates, and parsing a tile out of a sentence to place a jump is a guess. The row reads
## `Open ▸` rather than promising a hex it cannot reach.
const ATTENTION_HANDOFF_MAX_ROWS := 3

const ATTENTION_HANDOFF_OVERFLOW_LABEL_FORMAT := "+%d more crews changed job"

const ATTENTION_HANDOFF_OVERFLOW_DETAIL := "builds finished and their hands moved"

## **THE KNOWLEDGE SCREEN'S PRODUCER — A DISCOVERY FINISHED THIS TURN**
## (`docs/plan_knowledge_screen.md` §5).
##
## **NON-LOCATING**, for the reason §1 dropped the jump: a discovery unlocks a verb across the whole
## map, so there is no one hex `focus_on_tile` could land on. It opens the screen instead, on the
## `New this turn` filter — the list it just named (see `TurnOrbController`).
##
## **IT SUPERSEDES THE ONE-SHOT SYSTEM NOTE.** `FactionReadouts._announce_knowledge_unlock` posted
## `"<Track> learned"` + the unlock sentence to the event dock's System channel; it is retired, so a
## completed discovery is announced HERE and nowhere else. The unlock sentence did not go with it —
## `FactionReadouts.KNOWLEDGE_UNLOCK_NOTES` is still the screen's *"what it lets you do"* copy, which
## is where the row sends the player to read it.
##
## **THE UNSPENT BACKLOG IS DELIBERATELY NOT A SECOND KIND HERE** — see
## `AttentionController.knowledge_attention` for why an aggregate `"N discoveries unspent"` row was
## built and then cut. The count lives on the action bar's PIP, which §1 gave it.
const ATTENTION_KIND_KNOWLEDGE_LEARNED := "knowledge_learned"

## `Cultivation learned` / `Tanning learned` — the node's OWN player-facing name, one format for both
## webs. The retired note carried a five-entry table of these strings; a format over the label the
## screen draws covers the craft column too, and cannot drift from what the column says.
const ATTENTION_KNOWLEDGE_LEARNED_LABEL_FORMAT := "%s learned"

## **THE DETAIL DOES NOT CARRY THE UNLOCK SENTENCE, and that is the `ATTENTION_DECISION_LABEL` rule
## again.** The orb's rows CLIP at `POPOVER_WIDTH`, and the shortest of the unlock notes is already
## wider than a row's text cell — so the sentence would ship cut mid-word on the one surface that
## exists to announce it. It lives one press away, in full, under the detail pane's *"What it lets you
## do"* head, which is what the row's `Open ▸` reaches.
const ATTENTION_KNOWLEDGE_LEARNED_DETAIL := "see what it lets your hands do"

## **A BAND GAINED A LEADER THIS TURN** (#859) -- the sim's `leader_emerged` command event. News, so
## `info`; it locates on the band's tile (`Jump →`). One row per band; the detail points at the Band
## tab, where the leader block lives. Both details are kept short because orb rows CLIP at
## `POPOVER_WIDTH`.
const ATTENTION_KIND_LEADER_EMERGED := "leader_emerged"

const ATTENTION_LEADER_CHIEF_LABEL_FORMAT := "%s has a chief"

const ATTENTION_LEADER_COUNCIL_LABEL_FORMAT := "%s has an elders' council"

const ATTENTION_LEADER_CHIEF_DETAIL_FORMAT := "Chief %s — see the Band page"

const ATTENTION_LEADER_COUNCIL_DETAIL_FORMAT := "%s speaks for them — Band page"

## The event kind this producer ingests, and the tokens its detail carries (`kind=chief name=Ash`;
## the council's kind token is `elder_council`). The name is everything after `name=` -- it may hold
## spaces.
const LEADER_EVENT_KIND := "leader_emerged"

const LEADER_DETAIL_KIND_TOKEN := "kind="

const LEADER_DETAIL_NAME_TOKEN := "name="

const LEADER_DETAIL_KIND_COUNCIL := "elder_council"

## The cohort's own `leader_kind` codes (`native/src/dict/population.rs`): 0 none, 1 chief, 2 council.
const LEADER_KIND_CHIEF := 1

const LEADER_KIND_COUNCIL := 2

## **A HERD YOUR BANDS HUNT HAS DROPPED INTO THE DANGER BANDS** -- warns BEFORE the point of no return.
## `stressed` is below the herd's stressed fraction of its carrying capacity; `collapsing` is below the
## Allee point, where it keeps declining even if hunting stops. Both are `warn`; a STANDING condition
## (the row stays while the herd is in either band). Found through the bands' own Hunt assignments
## (a herd carries no owner), so a herd nobody of ours hunts never alarms.
const ATTENTION_KIND_HERD_THINNING := "herd_thinning"

const ATTENTION_HERD_THINNING_LABEL_FORMAT := "%s herd thinning"

const ATTENTION_HERD_COLLAPSING_LABEL_FORMAT := "%s herd collapsing"

const ATTENTION_HERD_THINNING_DETAIL_FORMAT := "down to %d%% — ease the hunt"

const ATTENTION_HERD_COLLAPSING_DETAIL_FORMAT := "down to %d%% — dying out even if left alone"





## **THE OPENING LOADOUT IS STILL UNSPENT** (issue #629) — the turn-one outfitting window is open and
## something in it has not been committed. NON-LOCATING (an opening loadout is a faction fact and no
## hex holds it), and deliberately **NOT `blocking`**: the window shutting is the SIM's business —
## it closes on the first turn advance whether or not an order was sent — so the orb's job here is to
## say what walking away costs, never to hold the turn. The row's `Open ▸` brings the picker back,
## which is why the kind is on `ATTENTION_KINDS_WITH_A_PANEL` below.
const ATTENTION_KIND_OPENING_LOADOUT := "opening_loadout"

## **THE KITS THIS BAND HOLDS DO NOT COVER THE WORK ASSIGNED TO IT**, raised only while the band's
## outfitting window is open: the player outfitted trapping kits and assigned a stalking hunt, or
## changed the loadout after assigning work. NON-LOCATING (a band fact; no hex holds it), `warn` and
## never `critical` (nothing is lost, the work just runs bare), and deliberately **NOT `blocking`**
## for `ATTENTION_KIND_OPENING_LOADOUT`'s reasons — the window shutting is the sim's business. Its
## `Open ▸` brings the picker back on the row's own band, so it is on the list below.
const ATTENTION_KIND_LOADOUT_KIT_SHORT := "loadout_kit_short"

## ⛔ **WHICH SUBJECT A NON-LOCATING ROW'S PANEL MUST OPEN ON — carried by the orb and READ BY NOBODY
## THERE.** `panel_requested` used to say only WHICH KIND was pressed, which is all a producer with
## one panel-wide subject needs; the outfitting picker has one window PER BAND, so a row pressed
## without its own subject opened whichever band the card happened to be showing. The value is opaque
## to the orb — a durable `band_id` today — and `TurnOrbController` is what interprets it.
##
## A row that omits it is a producer whose panel has one subject, which is every other one; the orb
## carries `0` for those and the panel opens on whatever it was already on.
const ATTENTION_PANEL_SUBJECT := "panel_subject"


## **WHICH NON-LOCATING KINDS ACTUALLY OPEN SOMETHING.** A row with no `x`/`y` renders `Open ▸` and
## routes through `panel_requested`, and `TurnOrbController` decides what that opens — so a kind with
## no branch there renders an affordance that does nothing when pressed.
##
## `crew_handoff` is deliberately such a kind: the sim's completion event carries no coordinates, so
## the row can name neither a hex to jump to nor one source to open (a turn may finish several). It
## says WHERE those hands are in words instead, and wears no affordance at all — a promise the row
## cannot keep is worse than no promise.
## A row's own action word, where `Open ▸` would not say what the press does.
const ATTENTION_ACTION_TEXT := "action_text"
const ATTENTION_KINDS_WITH_A_PANEL: Array[String] = [ATTENTION_KIND_DECISION,
    ATTENTION_KIND_KNOWLEDGE_LEARNED, ATTENTION_KIND_OPENING_LOADOUT,
    ATTENTION_KIND_LOADOUT_KIT_SHORT, HudDealingsVocab.ATTENTION_KIND_DEALING, HudAskVocab.ATTENTION_KIND,
    HudLeaderVocab.ORB_NEEDED_KIND, HudLeaderVocab.ORB_RISEN_KIND,
    HudLeaderVocab.ORB_LOST_KIND, HudLeaderVocab.ORB_EMPTY_KIND, HudLeaderVocab.ORB_EXPOSED_KIND,
    HudLeaderVocab.ORB_OLD_KIND, HudLeaderVocab.ORB_DIED_KIND]

## **SATISFIED / COMPLETE** — a standing requirement the player has finished meeting, drawn in
## `HudStyle.READY`. It ranks BELOW `info` (see `TurnOrb.SEVERITY_RANK`), so a row wearing it never
## takes the orb's accent off a real warning; it colours the orb only when it is the highest entry
## present. **It is not a flavour of `info`**: that rung means neutral NEWS, which is a statement about
## something that happened rather than about a thing being done.
const ATTENTION_SEVERITY_READY := "ready"

const ATTENTION_SEVERITY_INFO := "info"

const ATTENTION_SEVERITY_CRITICAL := "critical"

const ATTENTION_SEVERITY_WARN := "warn"

# Awaiting expeditions are listed ONE ROW EACH (not one aggregate like idle workers): each parked
# party is a SEPARATE decision with its own destination, so an aggregate row would have nowhere to
# jump. The popover is positioned ABOVE the orb (`TurnOrb._position_popover`), so an unbounded list
# would climb off the top of the screen and take the `Advance ▸` footer with it — hence a cap, past
# which the remainder folds into a single overflow row that jumps to the first party beyond it.

# The under-kept-rung producer caps for THE SAME REASON and therefore at the same number — a mid-game
# empire can hold a dozen improved patches, and the popover climbing off the top of the screen would
# take the `Advance ▸` footer with it. A downward alias rather than a second literal 3: two constants
# holding one number for one reason is how they drift apart.


## **A STORE FALLING IN** with something of its own inside, which one of our bands in reach can still save. One row per store, soonest
## lost first, capped like the under-kept rows (the same off-screen-popover reason).
const ATTENTION_KIND_STORE_FALLING := "store_falling"
## A store whose `store_life_left` (0..1 of its whole life, across every rung it falls through; -1 when not falling, empty or foreign) is at
## or under this is raised on the orb.
const STORE_FALLING_MAX_LIFE_LEFT := 0.5
const STORE_LIFE_LEFT_KEY := "store_life_left"
## `Storage pit falling in`.
const STORE_FALLING_LABEL_FORMAT := "%s falling in"
## `200 food inside · lost in 11 turns`. The countdown's lowest value is 1: the store is lost when the coming turn resolves.
const STORE_FALLING_DETAIL_FORMAT := "%s · %s"
const STORE_FALLING_INSIDE_FORMAT := "%s inside"
const STORE_FALLING_LOST_NEXT := "lost next turn"
const STORE_FALLING_LOST_FORMAT := "lost in %d turns"
const STORE_FALLING_MANY_FORMAT := "%d goods inside"
const STORE_FALLING_GOOD_FORMAT := "%d %s"
const STORE_FALLING_GOODS_SEPARATOR := ", "




# The row's context line: "<mission> · <objective>" (the objective is the party's own
# tile). Mission words come from HudExpeditionVocab.EXPEDITION_MISSION_LABELS, the demand
# headline from HudExpeditionVocab.EXPEDITION_PHASE_LABELS — neither is retyped here.
const ATTENTION_AWAITING_DETAIL_FORMAT := "%s · %s"
## A war party holding a taken camp waits on its victory order: one row per own occupation, "<camp>: choose what to do",
## "Raid, Raze, Conquer or Withdraw · decides in 2 turns" (the countdown words are `HudCampStoryVocab.decides_text`).
const ATTENTION_VICTORY_LABEL_FORMAT := "%s: choose what to do"
const ATTENTION_VICTORY_DETAIL_FORMAT := "Raid, Raze, Conquer or Withdraw · %s"

const ATTENTION_TILE_FORMAT := "(%d, %d)"

# Why a band is losing population — appended to the losing_population alert label.
## **A FIGHT AT THE CAMP IS THE MOST SPECIFIC REASON** (#975), checked first: `7 of Rushford's people fell (T2)`, the band's whole loss, worded apart from
## the Militia card's `6 fell at the gates` (the militia's share) so two counts never read as one. Its Jump opens the battle panel.
const DECLINE_REASON_BATTLE_FORMAT := "%d of %s's people fell (%s)"
const DECLINE_REASON_STARVING := "starving"
## The starving row's detail when the band came SHORT of its meal — the shortfall is what is killing
## people, so it is named ahead of any runway figure, with the remedy.
## Kept to the orb row's detail width (it clips with an ellipsis past ~40 characters at 1500px).
const STARVING_SHORTFALL_DETAIL_FORMAT := "short %s food — more hands on food"

## The `cause=` words of a `died` event. Old age is never why a band is "losing population".
const DEATH_CAUSE_AGE := "age"
const DEATH_CAUSE_HUNGER := "hunger"
const DEATH_CAUSE_COLD := "cold"
const DEATH_CAUSE_HEAT := "heat"
const DECLINE_REASON_HUNGER := "died of hunger"
const DECLINE_REASON_KILLED_HUNTING_FORMAT := "killed hunting %s"

# Morale-driven loss is now emigration/relocation (people don't die of low morale —
# see docs/plan_civ_wellbeing.md), so a shrink with emigrants last turn reads this.
const DECLINE_REASON_PEOPLE_LEAVING := "people leaving"

# **THE GROUND ITSELF IS KILLING THEM** (issue #614). Temperature mortality is FOOD-INDEPENDENT and
# leaves morale clamped at 100 %, so a freezing band reached none of the reasons above and the row
# rendered with an EMPTY detail line — the player watched the count fall and, in their words, *"knew
# people were dying but didn't know why"*.
#
# **The words are the tile chip's** (`⚠ Lethal cold` / `⚠ Lethal heat`), minus the mark: one
# vocabulary across the card and the bar, so a player who reads the orb row and then opens the hex
# meets the same phrase rather than two names for one fact.
const DECLINE_REASON_LETHAL_COLD := "lethal cold"

const DECLINE_REASON_LETHAL_HEAT := "lethal heat"

# ---- the chief's build proposal, riding the idle-workers entry ---------------------------------------
## The band dict's own key (an array of 0 or 1 dicts, the sim's words already resolved in `text`).
const CHIEF_PROPOSALS_KEY := "chief_proposals"
const PROPOSAL_TEXT_KEY := "text"
const PROPOSAL_BUILD_KEY := "build_key"
const PROPOSAL_ESCALATION_KEY := "escalation"
## The proposal's own `trigger` (what raised it) and the value that means the band's food order reads Falling.
const PROPOSAL_TRIGGER_KEY := "trigger"
const PROPOSAL_TRIGGER_FOOD_FALLING := "food_falling"
## The trigger of a proposal of NEW GROUND (an off-site Cultivate) raised because the band's food rows pay almost nothing.
const PROPOSAL_TRIGGER_LOW_YIELD := "low_yield"
## The trigger of a STORAGE build (drying rack, pit, granary) raised because food is rotting; the lowest-precedence trigger.
const PROPOSAL_TRIGGER_SPOILING := "spoiling"
## **THE FALLING-FOOD ROW.** A Falling-only proposal is raised with NO idle hands, so it has no idle-workers
## entry to ride; this is the entry that carries it. WARN, like the idle row: a loss in progress the
## player can still answer, not yet a starving crisis. The sim's sentence rides beneath it as the block.
const ATTENTION_KIND_FOOD_FALLING := "food_falling"
const ATTENTION_FOOD_FALLING_LABEL_FORMAT := "%s food falling"
const ATTENTION_FOOD_FALLING_DETAIL := "Chief proposes a fix"
## **THE LOW-YIELD ROW.** A low-yield proposal is raised with NO idle hands (everyone is working, for almost
## nothing), so like the falling row it needs an entry of its own. WARN, the idle row's rung: an efficiency loss.
const ATTENTION_KIND_LOW_YIELD := "low_yield"
const ATTENTION_LOW_YIELD_LABEL_FORMAT := "%s hands wasted"
const ATTENTION_LOW_YIELD_DETAIL := "Chief proposes new ground"
## **THE SPOILING ROW.** A spoiling proposal is raised with no idle hands, food not falling and no low-yield hands,
## so it too needs an entry of its own. WARN: food is being lost, not yet a crisis.
const ATTENTION_KIND_SPOILING := "spoiling"
const ATTENTION_SPOILING_LABEL_FORMAT := "%s food spoiling"
const ATTENTION_SPOILING_DETAIL := "Chief proposes storage"
## **A STOREHOUSE OFFER** (#1077): a proposal whose build is the storehouse rung, raised by the chief when spare goods wear out in the open
## (the `spoiling` trigger's goods half, its sentence led `Goods wearing out`) or by a tribe leader. It wears the storehouse mark and
## names the build and the goods, never food: the sim's sentence rides beneath it as sent.
const ATTENTION_KIND_STOREHOUSE := "storehouse_offer"
const STOREHOUSE_RUNG_KEY := "goods_stores:storehouse"
const ATTENTION_STOREHOUSE_LABEL_FORMAT := "%s goods wearing out"
const ATTENTION_STOREHOUSE_DETAIL := "Chief proposes a storehouse"
## Does this proposal's build key name the storehouse rung? A band's key is `goods_stores:storehouse@3,4`, a tribe's
## `storage:goods_stores:storehouse@3,4`.
static func is_storehouse_key(build_key: String) -> bool:
    return build_key.contains(STOREHOUSE_RUNG_KEY)

## **THE CHIEF'S LAND WARNING** (`trigger == "land_shortfall"`): ADVICE, never a build offer. The sim publishes
## it as a second `chief_proposals` row beside any build offer, so it rides an entry of its own and the build
## offer's row is never displaced by it. It has no Approve - only "Not now", which sends the same
## `defer_proposal` with the row's own build key (`land_shortfall`).
const PROPOSAL_TRIGGER_LAND_SHORTFALL := "land_shortfall"
const ATTENTION_KIND_LAND_SHORTFALL := "land_shortfall"
const ATTENTION_LAND_SHORTFALL_LABEL_FORMAT := "%s land is short"
const ATTENTION_LAND_SHORTFALL_DETAIL := "Chief's advice"
## The wire's two counts: how many of the band the land feeds, and how many mouths there are.
const PROPOSAL_FEEDABLE_KEY := "feedable"
const PROPOSAL_MOUTHS_KEY := "mouths"
## The block flag that makes the orb draw advice (two lines, Not now only) instead of an offer.
const PROPOSAL_ADVICE_KEY := "advice"
const LAND_ADVICE_HEADLINE_FORMAT := "Our land can't feed us all — it feeds about %d of our %d."
const LAND_ADVICE_SUGGESTION := "Split the band or move camp."
## The entry key the orb reads the proposal block from, and what that block carries.
const ATTENTION_PROPOSAL := "proposal"
const PROPOSAL_BAND_ID := "band_id"
const PROPOSAL_FACTION := "faction"
## The escalation rung at which the block tints amber (`band_orders.proposal_idle_turns_wasted`).
const PROPOSAL_ESCALATION_WASTED := 2
const PROPOSAL_APPROVE_LABEL := "Approve"
const PROPOSAL_NOT_NOW_LABEL := "Not now"
const PROPOSAL_APPROVE_TOOLTIP := "The chief declares this build and raises any keep order it names."
const PROPOSAL_NOT_NOW_TOOLTIP := "Hide this proposal for a while."
## The two actions the orb reports, and the payload key naming one.
const PROPOSAL_ACTION_KEY := "action"
const PROPOSAL_ACTION_APPROVE := "approve"
const PROPOSAL_ACTION_DEFER := "defer"
## The amber block's wash opacity over the popover card.
const PROPOSAL_WASH_ALPHA := 0.14

## **A QUESTION WAITING FOR THE STAGE** (`docs/plan_panel_stage.md`): the game asked while another surface held the
## stage, so the question is a row here instead. The kind is a PREFIX plus the stage's surface id (`waiting:camp_gates`),
## so one producer serves every question the stage holds -- the camp warning, At the gates, the battle panel -- and a
## new question needs no new kind. The fork keeps its own `decision` row.
const ATTENTION_KIND_WAITING_PREFIX := "waiting:"
const ATTENTION_WAITING_DETAIL := "waiting while you finish here"

## An ANSWERED fork's row kind (the orb's `Change ▸` rows, not entries). Camp answers carry `answered_camp:` + the
## surface id.
const ATTENTION_KIND_ANSWERED_DECISION := "answered_decision"
const ATTENTION_KIND_ANSWERED_CAMP_PREFIX := "answered_camp:"

static func waiting_kind(surface_id: String) -> String:
    return ATTENTION_KIND_WAITING_PREFIX + surface_id

static func is_waiting_kind(kind: String) -> bool:
    return kind.begins_with(ATTENTION_KIND_WAITING_PREFIX)

static func waiting_surface(kind: String) -> String:
    return kind.trim_prefix(ATTENTION_KIND_WAITING_PREFIX)

## An answered row's own link, drawn under it (`TurnOrb.answer_link_requested`): its words and tooltip. Absent = no link.
const ANSWERED_LINK_TEXT := "link_text"
const ANSWERED_LINK_TOOLTIP := "link_tooltip"

static func answered_camp_kind(surface_id: String) -> String:
    return ATTENTION_KIND_ANSWERED_CAMP_PREFIX + surface_id

static func is_answered_camp_kind(kind: String) -> bool:
    return kind.begins_with(ATTENTION_KIND_ANSWERED_CAMP_PREFIX)

static func answered_camp_surface(kind: String) -> String:
    return kind.trim_prefix(ATTENTION_KIND_ANSWERED_CAMP_PREFIX)

## A row's herd, which holds its identity while it walks.
const ATTENTION_HERD_ID := "herd_id"
## What one band adds to a need that folds several.
const ATTENTION_MEMBER := "member"
const ATTENTION_KIND_LOW_MORALE := "low_morale"
const LOW_MORALE_LABEL_FORMAT := "%s low on morale"
const LOW_MORALE_DETAIL_FORMAT := "%d%% output"
## A proposal block's short name, its food gain, what it folds with, and the band's free and working hands.
const PROPOSAL_PHRASE_KEY := "phrase"
const PROPOSAL_GAIN_KEY := "food_saved"
const PROPOSAL_LIKE_KEY := "like"
const PROPOSAL_FREE_KEY := "free"
const PROPOSAL_HANDS_KEY := "hands"


## Proposals alike in what they do and how far, whatever their sentence.
static func like_of(proposal: Dictionary) -> String:
    var verb := String(proposal.get("verb", ""))
    var rung := String(proposal.get("rung", ""))
    return "" if verb == "" and rung == "" else "%s:%s" % [verb, rung]
