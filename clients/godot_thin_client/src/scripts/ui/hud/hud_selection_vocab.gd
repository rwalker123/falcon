class_name HudSelectionVocab

## Selection-card vocabulary — roster row chrome, condition chips, the LAND/HERD row meta, the
## subject drawer geometry, the Move-band button + Band/City pointer, and the activity glyphs.

# Band-status alert types, ordered high → low priority (rendered in this order).
const BAND_ACTIVITY_IDLE := "idle"

# Occupants roster row chrome.
const ROSTER_DOT_SIZE := 9.0

const ROSTER_ROW_MIN_HEIGHT := 44.0

const ROSTER_ROW_SEPARATION := 8

const ROSTER_ROW_H_PADDING := 10.0

const ROSTER_ACCENT_WIDTH := 3.0

const ROSTER_HEADER_FONT_SIZE := 18
## Between two words that can be pressed, on one line of the card.
const CARD_LINK_SEPARATION := 22
## The tile card's battle rows: a header, one row per battle held on the hex (the button carries its battle id as meta, so a harness can find and press it).
const BATTLES_HEADER := "Battle this turn"
const BATTLE_ROW_ID_META := "battle_id"
const BATTLE_ROW_GLYPH := "⚔"
const BATTLE_ROW_TOOLTIP := "Open this battle's results."

# The leading MARK on a land / herd row — the species or site's bundled art where the client has any
# (issue #439), the emoji where it does not. A square box, sized to sit inside `ROSTER_ROW_MIN_HEIGHT`
# (30) with the row's vertical padding intact rather than to fill it.
## The mark a held SIZE TIER wears on the map, keyed by the tier's catalog id. A tier absent here wears
## its rung's own mark, so a tier the config adds is drawn with no edit; this table only lets one be
## told apart from the plain rung.
const HELD_TIER_MARKS := {"ranch": "★"}

const ROSTER_ROW_ICON_BOX := 22.0

# The emoji FALLBACK's size. It matches the size the row's own name label renders at — the stock
# default, this client applying no `Theme` — because the glyph used to live INSIDE that label, and
# splitting it out must not resize it.
const ROSTER_ROW_ICON_FONT_SIZE := 18

# A module-less land row wears NO SYMBOL. There was a neutral `◈` here; it was not a site but the
# ABSENCE of one, sitting beside a meta that already reads `No forage`, so the row said "nothing
# here" twice — once in a mark nobody could read. The mark NODE stays (an empty glyph `Label` at
# `ROSTER_ROW_ICON_BOX`), so the name goes on starting in the same column as every other row's.

# Land-row meta, shortest true form: workers on it · else the module it offers · else nothing.
#
# **THE MARK LEFT THIS STRING IN ISSUE #249** — it was `"%d %s"`, the count and the forage glyph in
# one Label, and a texture cannot live inside a `Label.text`. The mark is its own trailing node now
# (`SelectionCardController._roster_activity_mark`, the slot the band row's activity mark already
# used), so the meta is the COUNT alone and the row still reads `2 <forage>`. Same split, same
# reason, as the LEADING subject mark's in issue #439.
const LAND_META_WORKERS_FORMAT := "%d %s"

const LAND_META_NO_FORAGE := "No forage"

# Herd-row meta: the same `<count> <activity mark>` form the land row uses, so a hunted herd and a
# foraged hex state their staffing identically down the subject list — and, since issue #249, in the
# same COLUMN of drawn marks. The count alone, for the reason `LAND_META_WORKERS_FORMAT` records.
const HERD_META_WORKERS_FORMAT := "%d %s"

# Chip strip font: one notch under the row labels — a chip is a standing condition, not a heading.
const CHIP_FONT_SIZE := 18

# Tag chips are skipped when the tile reports this literal (the `tags_text` "no tags" value): an
# absent condition earns no chip, exactly as it earns no row.
const CHIP_TAGS_NONE := "none"

# The Climate chip's face: the band the sim's cut points name, and THE NUMBER THAT NAME IS HIDING.
# The band alone was the whole readout until issue #614, and a band is a wide bucket — `Temperate`
# spans everything from a lethal 3.7 °C to a comfortable 18 °C, so the label alone cannot be
# reasoned with. One decimal, because that is the resolution a survival line is stated at below.
const CHIP_CLIMATE_FORMAT := "%s · %.1f °C"

# …and the same face with no band name, for the one case that must never lose its warning: the sim
# has published its MORTALITY model but not its band CUT POINTS. The chip normally needs the cut
# points to have anything to say, but since the lethal warning merged into it, "no cut points" would
# take the only warning off the card with it. The degrees alone still carry the reading.
const CHIP_CLIMATE_DEGREES_ONLY_FORMAT := "%.1f °C"

# The WARNING PREFIX, and the tint that comes with it (`HudStyle.DANGER`, applied by the descriptor).
#
# There were TWO pills for one temperature — `Temperate · 5.0 °C` beside `⚠ Lethal cold` — and four
# pills on a tile card is more than a player reads. They are two readings of the SAME number and the
# number is already on the climate face, so the warning is a PREFIX and a tint on that face rather
# than a second pill.
#
# **It merged with CLIMATE and NOT with HABITABILITY, and the difference is arithmetic.** Habitability
# is `terrain attrition + terrain hardness + (|T - 18| - 9) x 0.004` and turns Hostile at 0.09; on
# terrain with no attrition penalty, temperature alone does not reach Hostile until -13.5 °C, while
# people start dying at 6.0 °C. That is a 19.5-degree band of lethal-but-Fair ground — exactly where
# the original defect lived — so a warning folded into habitability would be silent across the whole
# window it exists to cover.
const CHIP_CLIMATE_LETHAL_PREFIX := "⚠ "

# The hover: ONE clause, and it names what happens to the people.
#
# ⛔ **THE FIRST VERSION SAID EVERYTHING EXCEPT THAT THEY DIE.** It led with the rate, then explained
# the arithmetic — `−4.6 % of every age bracket per turn, regardless of food. 3.7 °C is 2.3 °C past
# the 6.0 °C survival line.` — and on a tile just inside the tail it rendered
# `−0.0 % … 6.0 °C is 0.0 °C past the 6.0 °C survival line`, a sentence that states nothing three
# times over. Both faults were presentation: the model was right, the copy was long, and the numbers
# were printed at a precision where they had stopped meaning anything.
#
# What is gone, and must not creep back:
#   * the SECOND SENTENCE. The degrees are on the chip face this hover now hangs off; saying them
#     again, twice, to derive a distance nobody asked for is what buried the verb.
#   * the CAPPED variant ("…, at the configured maximum rate"). A player reading a mortality figure
#     does not need to be told which term of the model is binding.
#   * "regardless of food". True, and not what the hover is for.
#
# "per turn" is deliberate and is NOT in the phrasing this was asked for: without it the figure reads
# as a one-off, and a player who takes a rate as a total rather than a per-turn compounding one has
# been under-warned in exactly the way this issue exists to fix. It matters more, not less, now that
# the tuning prices ordinary cold ground in fractions of a percent: 0.4 % sounds like nothing until
# it is 0.4 % EVERY TURN.
const CHIP_SURVIVABILITY_TOOLTIP_COLD := "⚠ Severe cold: +%s deaths/turn"

const CHIP_SURVIVABILITY_TOOLTIP_HEAT := "⚠ Severe heat: +%s deaths/turn"

# The mortality model is a FRACTION on the wire (0.0037 = 0.4 % of the tile's people, before the
# sim's per-bracket weights — see `TileSurvivability`); `survivability_percent_text` is the one place
# that conversion happens.
const CHIP_SURVIVABILITY_PERCENT_SCALE := 100.0

# The rate's display precision, in decimal places. A CONSTANT rather than a literal inside a format
# string because the floor below is DERIVED from it — change this one number and the format, the
# floor value and the `<0.1%` face all move together.
const CHIP_SURVIVABILITY_PERCENT_DECIMALS := 1

# Printed ahead of the smallest showable figure when a real, positive rate falls below it.
# **A ROUNDED `0.0%` IS A LIE ABOUT A TILE THAT KILLS**, and it was the visible half of the defect —
# so the bound is stated instead. This needs no new threshold on the model: it is purely how a number
# too small to print is printed.
const CHIP_SURVIVABILITY_PERCENT_BELOW_FLOOR_PREFIX := "<"

## The rate as the hover states it: sign-free, one decimal, and never zero.
##
## **NO LEADING MINUS.** "increased mortality" carries the direction on its own, and the minus is what
## turned an unprintably small rate into `−0.0 %` — a figure that reads as *nothing is happening* on
## ground the sim is killing people on.
static func survivability_percent_text(fraction: float) -> String:
	var value_format: String = "%%.%df%%%%" % CHIP_SURVIVABILITY_PERCENT_DECIMALS
	var percent: float = fraction * CHIP_SURVIVABILITY_PERCENT_SCALE
	var smallest_shown: float = pow(10.0, -CHIP_SURVIVABILITY_PERCENT_DECIMALS)
	if percent < smallest_shown:
		return CHIP_SURVIVABILITY_PERCENT_BELOW_FLOOR_PREFIX + (value_format % smallest_shown)
	return value_format % percent

# The drawer's floor. Below this a compose block is unreadable, so the card is allowed to push the
# dock into its own scroll rather than crushing the controls the player came here to use.
const SUBJECT_DRAWER_MIN_HEIGHT := 180.0

const SUBJECT_DRAWER_BOTTOM_MARGIN := 12.0

# The list ↔ drawer rule: one hairline, the same weight `header_stylebox` draws under a card title.
const SUBJECT_DIVIDER_HEIGHT := 1.0

# A selected PLAYER band's detail lives in the dockable Band/City panel, so its drawer here would
# otherwise be a blank gap. Say where it went instead.
## The head of the band detail's place row (`BandDetailLines`), which the card drops.
const POSITION_ROW := "Position:"
const BAND_PANEL_POINTER_TEXT := "Labor allocation is in the Band / City panel."

# …but a band's ORDERS are map actions, and the player is already on the map with this hex open, so
# the band's verb row stays in the drawer beside the pointer (§18). Its verbs are the Band/City panel's
# own (`HudComposeVocab.BAND_VERBS`) — one order, one name, on both surfaces.

# Per-activity glyph for a player band's roster row. `activity` is the kind with the
# most workers (Early-Game Labor): idle | forage | hunt | scout | warrior.
#
# **THIS IS THE FALLBACK HALF NOW** (issue #249). Four of the five have bundled art in
# `ACTIVITY_MARKS` below and draw it; this table is what they fall back to when a load fails, and
# what `idle` — the one symbolic entry, which will never have art — still renders from. Nothing was
# deleted, which is the same contract every other art family in the client has with its emoji.
const ACTIVITY_GLYPHS := {
    "idle": "·",
    "forage": "🌾",
    "hunt": "🏹",
    "scout": "🧭",
    "warrior": "🛡",
}

# Activity → `HudSprites` MARK ID, for the four activities the client ships art for. An activity
# listed here draws a `TextureRect` in place of its `ACTIVITY_GLYPHS` `Label`; one absent from it
# keeps the glyph, and so does a listed one whose art fails to load.
#
# **A SECOND TABLE RATHER THAN A WIDENING OF THE FIRST**, exactly as `TurnOrb.KIND_ICON_SPRITE` is:
# `_activity_glyph` answers in Strings and its callers want a glyph, so folding a texture lookup
# into it would change that contract for four activities' sake.
#
# **THE IDS ARE THE ACTIVITY'S, NOT THIS SURFACE'S** — `hunt` is the same file the work board's hunt
# filter chip wears. One activity, one mark, wherever in the HUD it is drawn.
#
# ⛔ **`idle` IS THE ONLY ONE ABSENT, AND IT IS NOT A GAP.** It is `·`, a tinted symbolic glyph,
# which #249 leaves as text on purpose — it says *nothing is being done*, and nothing is not a
# picture. Every PICTOGRAPHIC activity in `ACTIVITY_GLYPHS` above now has art, so this column is
# complete: there is no emoji left in it to tell apart from a drawn neighbour.
const ACTIVITY_MARKS := {
    "forage": "forage",
    "hunt": "hunt",
    "scout": "scout",
    "warrior": "warrior",
}

# **THE CREW MARK — `⚒`, ONE SPELLING FOR "THIS MANY PEOPLE WORK THIS SOURCE"** (issue #650).
# It is the map badge's own mark (`BandOverlayRenderer.BADGE_CREW_GLYPH` reads it from here) and now
# also the tile card's deposit rows'. **It lives with the roster glyphs rather than in either
# caller** because the two surfaces state one fact: a hex whose badge says `⚒4` and whose card row
# said nothing about a crew was the second half of what Ray reported.
#
# ⛔ **NOT A VERB GLYPH, AND THAT IS DELIBERATE.** `FoodIcons.POLICY_ICONS` marks the RUNG a source
# is climbing (🪓 fell, ⛏ quarry), and the standing-rung and verb glyphs already collide with each
# other (`overlay-channels.md` → the badge's chevron). A crew is a different axis from a rung, so it
# gets a mark of its own and no rung's mark ever doubles as one.
#
# ⛔ **A TEXT-PRESENTATION SYMBOL, NEVER AN EMOJI**, for `FoodIcons`' own reason: it inherits the
# label's font colour, so it dims with a dimmed row instead of staying stubbornly coloured.
const SOURCE_CREW_MARK := "⚒"

## The warning suffix a crewed door row's mark wears where the source's standing summary warns it is over-taken.
const DOOR_WARN_SUFFIX := " ⚠"

## Joins the facts a door row's hover states: its own sentence, then the standing summary's lines.
const DOOR_HOVER_SEPARATOR := "\n"

# The activity mark's box and glyph size, the pair `HudWidgets.build_marker_icon` needs. Sized to the
# roster's own row mark (`ROSTER_ROW_ICON_BOX`) so the leading subject mark and the trailing activity
# mark read as one family at one weight rather than as two unrelated pictures on one row.
const ACTIVITY_MARK_BOX := ROSTER_ROW_ICON_BOX
const ACTIVITY_MARK_FONT_SIZE := ROSTER_ROW_ICON_FONT_SIZE

# ---- THE BUILD READOUT — a rung's price in WORK, and the turns that price buys -------------------
# `docs/plan_unit_costed_work.md` §11. An improvement declares a fixed size in WORK UNITS, a crew
# produces work units per turn, and **TURNS ARE THE OUTPUT** — so the same percentage fills at
# different speeds on different rungs, and fills faster as you add hands, hold a higher escapement
# floor or carry better tools. A bare `Cultivation: 42%` was a complete statement while every rung
# cost the same 25 turns; it is not one now, and none of that is visible without these lines.
#
# The copy lives HERE, with the selection card and its subject drawer, because that is where both
# build meters render — the tile card's plant rungs and the herd drawer's animal ones. The compose
# sheet's pre-commit quote is `HudComposeVocab`'s, composed through the same shared formatters.



# Work units read WHOLE where they are whole (`50`) and to one place where they are not (`17.6`).
# The shipped costs are integers and a `50.0` beside them claims a precision the config lacks — the
# rule `_format_danger_scalar` already follows for the same reason.
const BUILD_WORK_DECIMALS := 1

# ---- ONE ROW PER LIVE METER, AND THE TURNS LEAD IT -----------------------------------------------
# The card used to spend FOUR lines on one rung — the meter in work units, an indented turn estimate,
# a `Keepers` head count and a `Keeping` sentence — and reported from play, the last two were
# unreadable: both existed to say *there is nothing to do here* and both said the same number twice.
# What a glance needs off a rung is **how long, or how much is at stake**, so the row is now one line:
#
#     Husbandry   ≈308 turns (0%)      building — the turns LEAD, the meter is context
#     Husbandry   🐄 Domesticated 100% built
#     Cultivation 🌾 Tended 92% ⚠      built and its keeping is short
#
# **THE WORK ABSOLUTES CAME OFF THE CARD.** `0.3 / 100 work` is what you read while COMPOSING a build,
# beside the stepper that moves it, so it stays on the compose sheet (`BUILD_METER_WORK_FORMAT`, still
# the sheet's) and leaves the two surfaces a player scans every turn.
#
# **THE PERCENTAGE STAYS ON A BUILT RUNG, and that is not decoration**: a completed meter sits exactly
# at its own cost, so `92%` is a rung that has already begun eroding — precisely what a glance should
# catch, and the only number on the card that shows it.

# The building row: the sim's own estimate, then the meter in parentheses. `≈` because it IS an
# estimate — it moves with the crew, the floor and the kit — which is the one hedge the never-finishes
# and built forms below deliberately do not wear.
const RUNG_TURNS_FORMAT := "≈%d turns (%d%%)"

# …and its singular, so a build one turn out does not read `≈1 turns (99%)`.
const RUNG_TURNS_ONE_FORMAT := "≈1 turn (%d%%)"

# **It wears no `≈` and needs no singular.** The hedge belongs to the SPAN — a count that moves with
# the crew — and a stated turn number is the estimate already committed to a date; `turn 41 (0%)` is
# correct at one turn out, which is exactly the case `RUNG_TURNS_ONE_FORMAT` exists for on a span.
const RUNG_COMPLETES_FORMAT := "turn %d (%d%%)"

#
# **The `·` separates two statements about ONE job**, the row tooltip's own separator: how far into
# the leg, and when the whole climb lands. It is deliberately not a parenthesis — the bracketed form
# above reads as a gloss on the date, which is exactly the attribution this face exists to break.
const RUNG_COMPLETES_LEG_FORMAT := "%s %d%% · turn %d"

# **A BUILT RUNG: its badge, then how full its meter still is.** `100%` is the healthy reading and
# anything less is erosion already under way.
const RUNG_BUILT_FORMAT := "%s %d%%"

# ---- THE FOUR HAZARDS, AND WHY EVERY ONE OF THEM CARRIES A MARK ----------------------------------
# With the `Keeping` row gone, **the ABSENCE of a hazard is the only thing that says this rung is
# fine** — so a failure state that renders bare reads as success, which is exactly the defect the
# unstaffed build was (a declared Cultivate with nobody on it rendered a calm `0%`). Every state below
# therefore leads with `RUNG_HAZARD_GLYPH`, and the tint registry keys the amber off that ONE mark
# rather than off four independent word guesses.

# The mark itself. Shared with `DetailFormat.BUILD_UNSTARTED_VALUE`, `PEN_STARVING_LABEL` and the
# overgrazing sentence, all of which already led with it.
const RUNG_HAZARD_GLYPH := "⚠"
## The tile card's meter row when ANOTHER people owns the build: `⚑ Lothari · 20%` (people, percent), in
## WARN ink. The flag is the mark the row's ink is keyed off.
const RUNG_FOREIGN_MARK := "⚑"
const RUNG_FOREIGN_FORMAT := "⚑ %s · %d%%"
## A band named with its people, City-State style: `Netherford, Lothari`. Used by the tile card's meter
## row, the compose sheet's foreign line and every band row of the selection list.
const BAND_PEOPLE_FORMAT := "%s, %s"

# **A BUILT RUNG WHOSE KEEPING IS SHORT: the badge, the mark, and WHAT IS HAPPENING TO IT.**
#
# **THE MARK USED TO STAND ALONE**, because the three lines beneath it carried the meaning — an
# `At risk:` row with a shortfall and a countdown, and an indented remedy. All three are retired
# (`DetailFormat`'s own note), so a bare `⚠` would be a warning with nothing in it: the state has to
# be ON the row — and it is the mark alone (`🌾 Tended 92% ⚠`): the row's hover carries the sentence
# (`HudWorkVocab.under_kept_tooltip_for_source`), so the row stays one short line on a card that clips.
const RUNG_UNDER_KEPT_FORMAT := "%s %s"

# The two webs' words, which are their own consequences rather than one shared adjective: ground goes
# back to wild, animals walk away. Both are the verb out of the work board's own note
# (`HudWorkVocab.WORK_ROW_UNDER_KEPT_NOTE` / `WORK_ROW_UNDER_HERDED_NOTE`). They no longer ride the
# built rung row; the map's attention row (`BandOverlayRenderer._food_attention_text`) still wears them.
const RUNG_UNDER_KEPT_PLANT_WORD := "slipping"

## The warning words the land panel and the card's rows share, said in plain ink.
const WARN_WORD_SLIPPING := "slipping"
## How the decoder joins a hex's tags into `tags_text`.
const CHIP_TAGS_SEPARATOR := ", "
const WARN_WORD_TOO_MANY := "too many"
## A take past what grows back.
const WARN_WORD_TAKING_TOO_MUCH := "taking too much"
const WARN_WORD_OUT_OF_REACH := "out of reach"
const WARN_WORD_SPOILING := "food spoiling"

const RUNG_UNDER_KEPT_ANIMAL_WORD := "drifting"

# **HAZARD: staffed EXACTLY AT the rung's rate** (`SourceForecast.BUILD_TURNS_HOLDS`, the wire's own
# `-2`). The `∞` is `DetailFormat.BUILD_TURNS_NEVER_GLYPH`, shared with the larder runway and meaning
# the opposite there, which is why the ink is what separates them. It wears no `≈`: a meter that does
# not advance has no distribution to hedge.
const RUNG_HOLDING_FORMAT := "%s %s turns (%d%%)"

# **HAZARD: staffed UNDER the rung's rate** (`SourceForecast.BUILD_TURNS_ROTS`, the wire's own `-3`) —
# the crew does not cover the maintenance the meter is billed for, so past the rung's grace the decay
# takes back work the player has already paid for.
#
# **IT WEARS THE SAME `∞` AS THE ROW ABOVE, AND SAYS ONE MORE THING.** Both never finish, so both
# earn the glyph; what a player has to be able to see is that this one is going BACKWARDS while the
# other merely stands still, and *holds* against *loses ground* is the plainest way to say it. The
# INK is the other half — `HudStyle.DANGER` here against the holding row's amber
# (`DetailFormat.rung_value_hex`) — and neither half stands alone: colour without words is a
# distinction nobody can name, words in the same amber read as the same severity.
const RUNG_ROTTING_FORMAT := "%s %s turns, %s (%d%%)"

# The words that tell the two ∞ rows apart, and the NEEDLE `rung_value_hex` keys the red off — passed
# INTO the format above rather than spelled inside it, so the phrase the row prints and the phrase the
# tint tests are one string by construction. (The BUILT badges are the same pattern one row down.)
#
# Lower-case because it lands mid-value, after the count.
const RUNG_ROTTING_PHRASE := "losing ground"

# **NOT A HAZARD: work banked, nobody on it, and the band's keeping is covering it** — the wire's own
# `-2` with no build crew (`SourceForecast.BUILD_PACE_HELD`). Parking a half-built improvement is a
# legitimate thing to do (`docs/plan_standing_upkeep.md` §2.4): the meter stays exactly where the
# player left it, indefinitely.
#
# **IT CARRIES NO `RUNG_HAZARD_GLYPH` AND TAKES THE NEUTRAL INK, and that is the whole point.** With
# the `Keeping:` row retired, the ABSENCE of a mark is the only thing that says a rung is fine — so
# marking a deliberate hold teaches the player to ignore the mark, which costs every other row in this
# family its meaning.
#
# **IT SAYS `Held` RATHER THAN `∞ turns`.** The `∞` states are statements about a CREW, and there is no
# crew here; a row that quoted a crew's never-finishing to describe a parking decision would be
# answering a question nobody asked.
const RUNG_HELD_FORMAT := "Held at %d%%"

# **HAZARD: a rung that is NOT the one in flight, carrying banked work its keeping did not cover.**
# The half of the old *work banked and nobody on it* row that survived, and it survived because the
# sim's answer cannot reach it.
#
# **THE SOURCE PUBLISHES ONE COUNTDOWN AND THE CARD HAS TWO ROWS** (`docs/plan_standing_upkeep.md`
# §4.6a). `buildTurnsRemaining` describes whichever rung `build_verb` names, so the OTHER row has no
# sentinel of its own — `-2` / `-3` replaced this format **for the at-risk meter only**, and for one
# pass nothing replaced it here, which put the Field's `≈30 turns` on a Cultivation meter nobody was
# touching. So a row that is not the rung in flight states what it IS: `RUNG_HELD_FORMAT` where the
# keeping covers it, and this where it does not.
#
# **THE FORK IS `DetailFormat.rung_is_at_risk`** — a published shortfall in EITHER currency (hands or
# goods), routed through the at-risk rung — so this row derives no number of its own and cannot
# disagree with the mark on the built row beside it, which uses the same seam.
const RUNG_REVERTING_FORMAT := "%s Reverting %d%%"

# **HAZARD: builders are on it and the meter is not moving anyway** — the sim's `-1` for a rung whose
# knowledge, site or species gate does not hold, or whose crew is standing over an empty escapement
# room. It is NOT one of the three states a crew size explains, so it gets its own word rather than
# borrowing *Reverting* (which would name the wrong remedy) or rendering as a bare percentage (which
# is the silence this whole family exists to remove).
const RUNG_STALLED_FORMAT := "%s Stalled %d%%"

# ⛔ **THIS STATE READ `⚠ Lapsed 94%`, AND NOBODY COULD SAY WHAT THAT MEANT** — reported from play on
# a Field 94% sown under a Tended Patch, with the maintainer unable to read it either. The word named
# no fact a player can check, and the mark said *something is going wrong* about a meter that was
# stable. It now states the two facts the wire carries (`94% built · not queued`), with the mark ONLY
# where the meter is actually losing work (`meterRotPerTurn > 0`). The history below is why the state
# has its own face at all; the word and the unconditional mark are what was retired.
#
# ⛔ **`RUNG_REVERTING_FORMAT` AND `RUNG_HELD_FORMAT` ARE BOTH TAKEN AND NEITHER FITS.** *Reverting* is
# a rung whose keeping does NOT cover it and which is actively slipping; this one published
# `upkeepShortfall 0` and `meterRotPerTurn 0` — it is stable, and telling the player it is bleeding
# would send them to a keeping account that is already paid. *Held* is a meter parked deliberately
# with the keeping covered, and it carries NO mark for exactly that reason; this was not a decision
# and it has already cost the player the rung's whole payoff, so the neutral would be the reassuring
# reading of a real loss.
#
# **IT IS NOT `RUNG_STALLED_FORMAT` EITHER, AND THE DIFFERENCE IS WHO IS PRESENT.** *Stalled* is
# documented above as *builders are on it and the meter is not moving anyway* — a live entry whose
# gate refuses. Nobody is on this one and no build is declared, so the two states want opposite
# remedies: a stall wants the gate cleared, a lapse wants the job declared again.
#
# ⛔ **WHETHER THE RUNG WAS ONCE FINISHED IS NOT ON THE WIRE**, so the face cannot say *Field lost*.
## A rung that fell out of repair: `95% · needs repair` while nobody is on it, `95% · being repaired` while someone is. The one word
## `repair` is what tells the row's ink apart (`DetailFormat.rung_value_hex`).
const RUNG_NEEDS_REPAIR_FORMAT := "%d%% · needs repair"
const RUNG_BEING_REPAIRED_FORMAT := "%d%% · being repaired"
const RUNG_REPAIR_PHRASE := "repair"
const RUNG_UNQUEUED_FORMAT := "%d%% built · not being built"

# …and the same state where the meter IS losing work every turn — the one case that earns the mark.
# It carries `RUNG_ROTTING_PHRASE`, so `DetailFormat.rung_value_hex` paints it red as it paints every
# meter going backwards.
const RUNG_UNQUEUED_ROTTING_FORMAT := "%s %d%% built · not being built, %s"

# The phrase both faces carry, named once so the hover that explains the state is routed off the
# value the row already composed rather than re-deriving the verdict beside it — the same shape
# `RUNG_ROTTING_PHRASE` has for the tint rule.
const RUNG_UNQUEUED_PHRASE := "not being built"

# **THE HOVER, because the mark is two words on a ~245px card.** It states the STATE, that the work is
# not lost, and the one click that resumes it — the register `WORK_ROW_READY_TRACK_TOOLTIP` set for
# the chevron, which names the word AND what the press does.
#
const RUNG_UNQUEUED_TOOLTIP_FORMAT := "%d%% built · not being built"

# The rotting twin's hover: the same three facts, plus the one that earned the mark.
const RUNG_UNQUEUED_ROTTING_CLAUSE_FORMAT := " · losing %.1f/turn"
const RUNG_UNQUEUED_FIX_LINE := "Fix: start it again from ⌃ on its row"

# **NOT A HAZARD: THE SIM HAS NOT LOOKED AT THIS ENTRY YET**
# (`SourceForecast.BUILD_TURNS_NOT_YET_ESTIMATED`, the wire's own `-5`,
# `docs/plan_standing_upkeep.md` §4.9). The player queued the build since the last turn resolved, so
# no estimate pass has run over it: there is no number because nothing has been asked.
#
# ⛔ **IT TAKES NO HAZARD GLYPH AND NO HAZARD INK, and that is the whole of the fix it belongs to.**
# It was folded onto `-1` and wore `RUNG_STALLED_FORMAT`, which put `⚠ Stalled 0%` on a fresh
# `Cultivate (4, 19)` with two builders standing on it — a warning about a build one command old,
# which the next turn then cleared by itself. A mark that appears when nothing is wrong and vanishes
# on its own is how a player is taught to ignore every other mark (`selection-card.md` → "THE ABSENCE
# OF A HAZARD IS THE ONLY SIGNAL THAT THINGS ARE FINE"). So it is one neutral word, and the one
# `*_value_hex` rule falls it through to `INK_HEX` **because it carries neither needle** — which is
# the tint rule working as designed rather than by luck.
#
const RUNG_QUEUED_FORMAT := "Declared %d%%"

# **AND IT COVERS A CREWLESS `-1` TOO — there is deliberately no *no estimate* twin.** A crew fork was
# built here for the 99% repair, on the reading that *Stalled* blames builders who do not exist, and
# it was REVERTED: `RungDef::build_accrual`'s `eligible` takes no crew count, so the sim publishes
# `-1` for a refused gate at any staffing, and `chapters/improvements.gd`'s `tile_meter_stalled` pins
# that the card must say so. **The eroded rung the repair is about never reaches this format anyway**
# — `DetailFormat.rung_row_value` answers on the `built` branch first, and a rung whose meter has
# slipped is one the source has dropped out of, so the slide is told on THAT rung's row (`🌾
# Tended 90%`, not built) rather than as a countdown.

# **IT IS NOT `RUNG_STALLED_FORMAT`, AND THE DIFFERENCE IS WHAT THE PLAYER DOES NEXT.** *Stalled* is
# a rung nobody is being held up by; this one is holding the band's ENTIRE build programme. It states
# no cause — `DetailFormat.build_blocked_lines` puts that on the line beneath, which is where the
# answer actually is.
#
# **IT IS THE WORD AND THE METER, AND NOTHING ELSE.** It read `— your builders are stuck here` for a
# release, and the tail is what *Blocked* already means: a headline that spells its own word out is
# the first line of a three-line block the player has to read before reaching the one sentence that
# tells them anything. Length is a correctness property on a ~245px card (see `BUILD_BLOCKED_REASONS`
# below), and the cheapest words to cut are the ones that repeat the word beside them.
const RUNG_BLOCKED_FORMAT := "%s Blocked %d%%"

# RETIRED — `RUNG_BLOCKED_REMEDY_FORMAT`, the KEEPING line: *"You are short of hands to look after it
# — put someone on this band's %s."* It rode the blocked block as a THIRD sentence, on the one pairing
# it was a lever for (an `escapement` refusal on a source whose keeping is also short), and Ray cut it
# with the cause's own remedy sentence: *"You don't need 'your builders are stuck here', that's what
# Blocked means. You also don't need the 2nd and 3rd sentence."*
#
# **IT IS NOT MISSING AND MUST NOT BE PUT BACK AS A "REMEDY THE BLOCK FORGOT".** The block is two
# things now — the headline and one short cause — and everything this line said is still on the card
# one row down, where the `At risk:` row states the shortfall, its countdown and the role that pays it.
# A third sentence between a hazard row and that countdown is the paragraph the trim exists to end.
#
# **AND THE `At risk:` ROW HAD TO STOP YIELDING TO IT.** `DetailFormat.build_blocked_states_keeping`
# suppressed that row's own under-kept note on this exact pairing, so cutting this line without
# deleting that predicate left the pairing with a shortfall, a countdown and nobody to put on it. Both
# are retired together; the autopsy is where the predicate was.

# **THE CAUSE ITSELF, ONE SENTENCE PER KEY** (`ForagePatchState.buildBlockedReason` /
# `HerdTelemetryState.buildBlockedReason`, `docs/plan_standing_upkeep.md` §4.6b). The sim decides
# which conjunct of the rung's gate refused and ships a short lowercase key; the WORDING is the
# client's, on `HudFloraVocab.SOW_REFUSAL_REASONS`' precedent — including its fallback, because a key
# this client has not learned still refuses and must say the one thing we do know.
#
# **THIS IS THE ROW THAT DID NOT EXIST.** The remedy above rendered only where the keeping was short,
# so a player who covered the keeping watched `⚠ Blocked 32%` sit there with NO cause at all — the
# real refusal being the herd standing below its escapement floor, which no surface named. Every key
# answers now, and the one the playtest hit is the first of them.
#
# > ### ⛔ WRITE THESE IN THE WORDS THE UI ALREADY SHOWS THE PLAYER
# >
# > The first draft shipped to a frame and was rejected on sight: *"That is non-sense, try to write it
# > in english that someone could understand."* It said **floor**, **gate**, **rung**, **source**,
# > **entry**, **the sim** and **this client** — every one of them a term from this codebase that has
# > never appeared on screen. The player's word for the floor is the compose sheet's slider label,
# > **LEAVE STANDING** (`leave 50% · ≈43 Wild Sheep`); their word for a rung is whatever the verb on
# > the button says. **A sentence a player cannot parse is worse than the silence it replaced**, since
# > it costs them the time to try.
# >
# > **AND IT HAS TO FIT.** The card is ~245px wide, so a sentence over ~120 characters wraps past
# > three lines and stops being read at all. Length is a correctness property here, not a preference.
#
# **EACH SENTENCE NAMES SOMETHING THE PLAYER CAN DO, or says plainly that there is nothing**
# (`species_ceiling`), which is the gate-reason rule this client already follows: naming a
# prerequisite without naming the lever tells a player the door is locked and not where the key is.
#
const BUILD_BLOCKED_REASONS := {
    "knowledge": "Your people have not learned how to do this yet — the Know tab shows how far along they are.",
    "no_crop": "No crop has been chosen for this patch — pick one when you declare the job.",
    "species_ceiling": "This kind of animal will not go any further, however much your people learn.",
    "rung_below": "It has to be tamed before it can be penned.",
    "owned_by_other": "Another band already holds this — yours cannot build here.",
    "site": "This ground will never support it.",
    "ring_idle": "Nobody is extending this pen.",
    "undeclared": "This job is out of date — the land has moved on since you ordered it.",
    "unworked": "This band has nobody working here any more.",
}

# **THE ONE CAUSE THAT IS WORDED PER WEB** — the state the playtest actually hit, and the only one
# whose sentence would be a lie in the other web's nouns: *animals* and *hunters* on one side,
# *growing* and *gatherers* on the other, against ONE slider both webs label **Leave standing**. The
# fork is `kind`, the same parameter `HudWorkVocab.keeping_role_name` picks Agriculture or Husbandry
# with one line down in `DetailFormat.build_blocked_lines` — one test on one argument, not a second
# way of asking which web this is.
#
# **NAME THE SLIDER, NOT THE MODEL.** "Escapement floor" is this repo's term; the player has only ever
# seen `Leave standing`, so that is the phrase these quote — in the UI's own capitalisation and in
# quotes, so it reads as a control rather than as prose.
#
# **ONE SENTENCE, AND IT HAS BEEN CUT TWICE — then given its numbers.** (The pair below now reads
# *"Builds only while you hunt it — 61 here, you leave 67 (50%) standing."*: the dependency and the
# figures replace the cut remedy, and with them the sentence wraps to two lines on the card.) The first wording spelled the consequence out — *"so
# nobody can work this herd — and taming only moves while they do"* — and rendered SIX lines in the
# ~245px card. Cutting that left three (headline, cause, remedy), which is still a paragraph standing
# between a hazard row and an `At risk:` countdown, so Ray cut the remedy too: RETIRED — *"Lower
# \"Leave standing\", or wait for the herd to grow back."* / *"…or wait for it to grow back."*
#
# **THE SLIDER IS STILL NAMED, WHICH IS WHY THESE READ AS INSTRUCTIONS WITHOUT CARRYING ONE.** *"than
# you leave standing"* quotes the control the player would move; a second sentence telling them to move
# it says the same thing twice. **ONE line is the budget** — measure a rewrite in
# `ui_preview_out/tile_meter_blocked.png` rather than in characters.
# **THE ONE CAUSE THAT NAMES A GOOD** (`docs/plan_standing_upkeep.md` §2.7 / §4.9 item 12), and the
# second cause worded off the table above rather than in it — because the table is keyed by wire key
# and the wire's key is just `materials`: WHICH good is read from the rung's own pile
# (`SourceForecast.build_material_cost`), so the sentence names the thing the store ran out of.
#
# **IT FUSES ITS LEVER INTO THE CAUSE with an em-dash**, which is this table's own rule for a key that
# survives whole, and it measures 58 characters against the card's ~120 budget.
const BUILD_BLOCKED_REASON_MATERIALS := "materials"

# **THE SHARED LEAD-IN THAT MEANS *A GOOD IS MISSING*, and it is load-bearing beyond its words.**
# `DetailFormat.detail_bbcode` tints an indented sub-line DANGER on exactly this prefix, which is what
# gives a missing MATERIAL the red the work row's own good-shortfall note takes
# (`HudWorkVocab.WORK_ROW_MATERIAL_SHORT_FORMAT`, which is built from it). **Missing hands are amber
# and a missing good is red** — one rule, two surfaces, one string.
#
const BUILD_BLOCKED_MATERIAL_SHORT_LEAD := "Short of "

const BUILD_BLOCKED_MATERIALS_FORMAT := BUILD_BLOCKED_MATERIAL_SHORT_LEAD \
    + "%s — the bench or a trade, not more builders."

# …and the same sentence where the wire quotes no pile at all. **An empty `buildMaterialCost` means
# "this rung eats nothing"**, which cannot be true of a build blocked ON materials — so this is the
# honest reading of a wire this client is behind on, and it names no good rather than inventing one.
const BUILD_BLOCKED_MATERIALS_UNNAMED := BUILD_BLOCKED_MATERIAL_SHORT_LEAD \
    + "what this needs — the bench or a trade, not more builders."

# **THE ESCAPEMENT REASON CARRIES ITS DEPENDENCY AND ITS NUMBERS, IN ONE LINE** (found in playtest: a
# Tame Wild Boar read `⚠ Blocked 3%` over *"Fewer animals here than you leave standing."* and nobody
# could tell WHY). The rung builds only while the crew is actually taking from the source, and the take
# room is `max(0, B − floor × K)` — so the sentence now says both halves of that: *builds only while
# you hunt it*, and where the stock stands against the line the player's own `Leave standing` floor
# draws. `%d here` is the stock and `you leave %d (%d%%) standing` is `ceil(floor × K)` and the floor,
# in the SAME units and rounding the card's own stock row shows (`Herd 61 / 133`, `Foraging 12 / 30`),
# so the numbers match what is on screen. **ONE line is still the budget** (the remedy sentence stays
# cut) — measure a rewrite in `ui_preview_out/tile_meter_blocked.png`.
const BUILD_BLOCKED_ESCAPEMENT_HERD_FORMAT := \
    "Builds only while you hunt it — %d here, you leave %d (%d%%) standing."

const BUILD_BLOCKED_ESCAPEMENT_PLANT_FORMAT := \
    "Builds only while you harvest it — %d here, you leave %d (%d%%) standing."

# The numberless forms: where a surface cannot reach the stock, the ceiling or the floor, the reason
# still says what it can rather than quoting a number it does not have.
const BUILD_BLOCKED_ESCAPEMENT_HERD := "Builds only while you hunt it — fewer animals here than you leave standing."

const BUILD_BLOCKED_ESCAPEMENT_PLANT := "Builds only while you harvest it — less growing here than you leave standing."

# **A PREDATOR ATE THE GROWTH** (`predators_ate_growth`, animal Tame only). Each turn the herd regrows,
# a predator pack eats that growth, and THEN the Tame gate looks for take room — so a herd can sit above
# the player's own floor and still be refused. The sentence names the predator (`predator_eaten_by`,
# resolved to a display name by `DetailFormat.predator_display_name`) and, where the numbers are
# reachable, the stock against the line the floor draws, the same figures the escapement sentence quotes
# (without the percent). The unnamed subject is the client behind the sim: it still knows predators
# ate it.
const BUILD_BLOCKED_REASON_PREDATORS := "predators_ate_growth"
const BUILD_BLOCKED_PREDATORS_FORMAT := \
    "%s ate this turn's growth — %d here, you leave %d standing."
const BUILD_BLOCKED_PREDATORS_UNNUMBERED_FORMAT := \
    "%s ate this turn's growth, so there was none to spare."
const BUILD_BLOCKED_PREDATORS_UNNAMED := "Predators"

# The key the ESCAPEMENT refusal ships under — named because it is the ONE cause worded per web (the
# pair above), and `DetailFormat` tests it by name so that rule is written once. It was TWO rules until
# the keeping line retired: this was also the one refusal that could be short of keeping as well, which
# earned a second sentence and a suppression on the `At risk:` row. Both are gone, and this key is now
# tested for the per-web wording alone.
const BUILD_BLOCKED_REASON_ESCAPEMENT := "escapement"

# An unrecognized cause key — or a `-4` shipped with no key at all — still leaves the builders stuck,
# so this says exactly that and guesses at nothing. It is the honest reading of a wire this client is
# behind on, and it is never an empty line: silence on a marked row reads as *no cause exists*, which
# is the state this whole block exists to end.
# RETIRED with the block's second sentence — *"Your builders will wait here until it changes."*, which
# restated the headline's own word.
const BUILD_BLOCKED_FALLBACK := "Something is stopping this build that this version cannot explain."

# `your gear: +1.0 work a turn` — what the crew's tools ADD to what it banks, in the units the meter
# is quoted in. It is the only way a player can tell a tool is worth carrying at all: a build's pace
# is its crew plus this, and a kit left at camp is the difference between the two.
#
# ⛔ **IT READ `−8.5 work off this job` AND THAT IS BACKWARDS NOW** (`docs/plan_standing_upkeep.md`
# §4.8). `buildWorkFromGear` was *"what the tools took OFF the cost"* — a lump against the pile,
# granted once — and it is *"what the pool's kits ADD per turn"*, an addend on the supply. The sign
# had to turn with it: a `−` on a contribution reads as the tool costing the player work. **A job's
# work requirement never changes**, so nothing comes off the job to be quoted here.
#
# Rendered only above zero — a `+0` advertises a tool that did nothing. The plus is a plain ASCII
# `+`, matching every other per-turn rate this HUD states.
const BUILD_GEAR_WORK_ROW_FORMAT := "your gear: +%s work a turn"
