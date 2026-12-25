class_name HudLoadoutVocab

## The OUTFITTING picker's vocabulary leaf (issue #629) — the wire keys it reads, the words it
## says, and the geometry it is laid out on. A DECLARATION BLOCK exactly like `HudCraftingVocab` and
## its siblings: a new label, format or measurement goes HERE rather than as a fresh `const` on the
## panel, which is the rule that keeps a panel's const block from regrowing into a merge-conflict
## surface. Its one function is `apply_palette` — the tints below are `static var` because
## `HudStyle`'s palette is themed, and they are ASSIGNED there rather than initialized (the
## derive-inside-apply rule in `HudPalette`).
##
## **THIS PANEL HAS ONE COLOUR VOCABULARY AND IT MEANS "MATERIAL".** A swatch is a material's
## identity, drawn identically in the resources column, in the legend above the recipe list and on
## every recipe's cost row, so the three read as one key. Nothing else in the panel is tinted by
## identity — the kits' part of the carry bar is a single segment, kits being
## interchangeable hands with nothing to tell apart — because a second colour vocabulary beside the
## legend would be read as part of it.
##
## DEPENDENCY DIRECTION: a vocab leaf reads nothing but `HudStyle`, which is a leaf too, so the pair
## stays acyclic.

const HudStyle = preload("res://src/scripts/ui/HudStyle.gd")

# ---- the wire's own keys: THE CAMPAIGN'S HALF ----------------------------------------------------
# `CampaignSection.openingLoadout`, decoded onto the snapshot dict as `opening_loadout`
# (`native/src/dict/campaign.rs`). It is one per WORLD: the pick list and the craftable ids, and
# nothing that is true of one band.

## The pick list, in the order the profile declares it — **and that order is also the draw order**,
## shared by the resources column and the legend, so the two cannot disagree.
const PICKABLE_MATERIALS_KEY := "pickable_materials"
## ⛔ **THE PRE-FILL HAS NO CLIENT READER, AND MUST NOT GROW ONE.** `openingLoadout` still
## publishes `materialDefaults` (for the AI seat), and the SIM is what applies that spread — at the
## band's creation, down the same path a player's `set_starting_loadout` takes — so it is already in
## `WINDOW_KITS_KEY` / `WINDOW_MATERIALS_KEY` by the time a card is drawn. A client that seeded from
## the campaign section as well would draw, and then order, twice the gear the band holds. The keys
## naming one ROW's fields survive below, because the window's own rows are in that same shape.
const MATERIAL_DEFAULT_ID_KEY := "material_id"
const MATERIAL_DEFAULT_UNITS_KEY := "units"
const KIT_DEFAULT_ID_KEY := "kit_id"
const KIT_DEFAULT_COUNT_KEY := "count"
## **THE RECIPES THIS FACTION COULD PUT ON A BENCH TODAY, AS IDS.** It is what keeps the
## knowledge-gated bench tools off the "what this builds" list. The client must never work that out
## by sniffing a craft offer's refusal SENTENCE — that would make a player-facing string into a
## machine contract.
const CRAFTABLE_RECIPE_IDS_KEY := "craftable_recipe_ids"
## ⛔ **THE WEIGHTS AN ORDER IS MEASURED IN** (#732, #1074) — `carry.item_carry_weight` (one per world)
## and each material's own catalogue `carry_weight` (`MaterialCarry`). An order's load is
## `item weight × Σ EXPANDED item units + Σ (material units × that material's weight)`, which is the exact
## comparison the server refuses on (`OverCarry`); a kit weighs the items it expands to.
const ITEM_CARRY_WEIGHT_KEY := "item_carry_weight"

# ---- the wire's own keys: ONE BAND'S WINDOW ------------------------------------------------------
# `PopulationCohortState.loadoutWindow`, decoded onto each cohort dict as `loadout_window`
# (`native/src/dict/population.rs`). **EVERY BAND GETS ONE** — the spawned band's, and one on every
# splinter a split makes — so the carry capacity and the open flag are facts about a BAND and the
# campaign section above does not carry them.

## The window, on the cohort dict. Absent means this band has nothing to outfit.
const WINDOW_KEY := "loadout_window"
## The band's DURABLE id, on the cohort dict — the handle `set_starting_loadout` names, never
## `entity`, which is ECS allocation state a rollback renumbers.
const BAND_ID_KEY := "band_id"
## False once THIS band's window has shut. It shuts on the turn advance and on nothing else, so it is
## never a success signal: an accepted order leaves it open, which is what lets a pick be revised.
const OPEN_KEY := "open"
## ⛔ **THE BAND'S WHOLE CARRY — goods AND food, in food-unit load** (#732), on every window: the
## band's workers × per-worker carry (the sim's `band_carry_capacity`). It is the
## carry bar's whole width. What an order's GOODS may weigh depends on `food_fixed` (below).
const CARRY_CAPACITY_KEY := "carry_capacity"
## ⛔ **THE BAND'S FOOD, in load.** On a SPLINTER (`food_fixed` false) `food_share` is the most it may
## take (its full proportional larder share) and `food_carried` what it holds now; food that crosses
## is `min(food_share, carry_capacity − goods load)`, re-resolved by the server on every accepted
## order, so `food_carried` is the TRUTH and the card's own `min()` is a preview while an order is out.
## On a FIXED larder (`food_fixed` true — the opening band, a parent whose grant is still open after
## a split) both are the larder's mass, and it counts against the carry WITHOUT yielding: the goods
## allowance is `carry_capacity − food_carried`.
const FOOD_SHARE_KEY := "food_share"
const FOOD_CARRIED_KEY := "food_carried"
const FOOD_FIXED_KEY := "food_fixed"
## ⛔ **THE GOODS ALLOWANCE THE SERVER REFUSES AN ORDER ABOVE** (`OverCarry`), in load, on every
## window: a turn-one band's opening allowance (opening_goods_per_worker x workers, capped by its carry
## room), or a take's whole carry. `carry_capacity` stays the bar's width and the room food fills.
const GOODS_ALLOWANCE_KEY := "goods_allowance"
## ⛔ **WHICH OF THE TWO WINDOWS THIS IS — where the gear comes from.** `GRANT_PARENT_BAND_ID` means
## the picks MINT. Anything else is the id of the band this take is drawn FROM: the picks MOVE gear
## out of that band's ledger, and each row is also capped by the two supplies below.
const PARENT_BAND_ID_KEY := "parent_band_id"
## The value of [PARENT_BAND_ID_KEY] on a grant window. `0` is "no band" throughout this client.
const GRANT_PARENT_BAND_ID := 0
## ⛔ **WHAT THE BAND ACTUALLY HOLDS — never a suggestion, and never an unspent budget.** The sim
## applies a band's default outfit at the moment the band is made (the opening band at world start, a
## splinter at its split), through the same path a player's `set_starting_loadout` takes, so these
## rows describe gear that is already in hands. A band nobody touches keeps its default.
##
## **The card draws them, and nothing else.** There is no client-side draft to reconcile them against:
## every stepper press sends a whole-order replacement, so the only two things a published allocation
## can be are this card's own echo and a move the sim made for its own reasons.
## ⛔ **WHAT THE BAND'S WORK WANTS** — `[{kit, count, priority}]`, whole kits (the unit an order is
## placed in), measured by the sim against an UNLIMITED shelf so it does not move as picks change.
## Already ordered High to Low priority, then nearest source; the fill walks it in that order.
const WORK_KIT_WANTS_KEY := "work_kit_wants"
const WANT_KIT_KEY := "kit"
const WANT_COUNT_KEY := "count"
## ⛔ **THE PARENT BAND'S OWN WORK WANTS** — the same `[{kit, count, priority}]` rows as
## `WORK_KIT_WANTS_KEY`, measured for the band a take draws from; empty on a grant window. It is what
## the outfit note and the work-wants pill read: how many of a kit the parent itself would put to work.
const PARENT_WORK_KIT_WANTS_KEY := "parent_work_kit_wants"
const WINDOW_KITS_KEY := "kits"
const WINDOW_MATERIALS_KEY := "materials"
## ⛔ **A TAKE'S CAP, PER ITEM — AND A KIT ROW CANNOT BE CAPPED ON ITS OWN AGAINST IT.** `sled` is
## used by both `big_game` and `trapping`, so five of each needs TEN sleds: the order has to be
## EXPANDED to items and the whole expansion checked against this, which is what the sim refuses on.
## Each row is already `the parent's holdings + this take's standing units`, so a revision from 3 to
## 5 is not refused for the 3 that already moved. Empty on a grant window.
##
## **It lists only items some kit carries.** `bone_awl`, `loom` and `tanning_frame` are the three no
## kit `uses` — the knowledge-gated bench tools — and shop equipment stays with the workshop that
## built it rather than walking out with a splinter, so a client is never told they are claimable and
## never has to re-derive that filter.
const PARENT_ITEM_SUPPLY_KEY := "parent_item_supply"
## The material twin, in whole units — the currency the command spends.
const PARENT_MATERIAL_SUPPLY_KEY := "parent_material_supply"
const SUPPLY_ID_KEY := "id"
const SUPPLY_UNITS_KEY := "units"

# The KIT ROSTER rides `SubsistenceSection.equipmentConfigJson` and the RECIPE COSTS ride
# `SubsistenceSection.recipes`; neither is copied into the loadout section, so the picker joins onto
# what is already published.

## The `kits` array inside the parsed `equipment_config_json`.
const CONFIG_KITS_KEY := "kits"
## …and the `items` table, `{item_id: {display_name, …}}`.
const CONFIG_ITEMS_KEY := "items"
const KIT_ID_KEY := "id"
const KIT_DISPLAY_NAME_KEY := "display_name"
## An item's lower-case noun for a count: "spear" for one, "spears" for many (written per item in `equipment.json`).
const ITEM_SINGULAR_NAME_KEY := "singular_name"
const ITEM_PLURAL_NAME_KEY := "plural_name"
const KIT_JOBS_KEY := "jobs"
## The equipment ids a kit grants, one unit of each per kit. **A kit whose `uses` is EMPTY is the
## `none` kit** — the roster's "carry nothing" entry, which is what the picker excludes rather than
## matching on its id. A roster that renamed it would still be excluded.
const KIT_USES_KEY := "uses"

## The recipe book's rows (`snapshot["recipes"]`).
const RECIPE_ID_KEY := "id"
const RECIPE_DISPLAY_NAME_KEY := "display_name"
const RECIPE_WORK_KEY := "work"
const RECIPE_INPUTS_KEY := "inputs"
const RECIPE_INPUT_MATERIAL_ID_KEY := "material_id"
const RECIPE_INPUT_AMOUNT_KEY := "amount"

# ---- the words ----------------------------------------------------------------------------------

## The title of a card whose band has no name (only reachable from a hand-built fixture — the sim
## always names a band).
const PANEL_TITLE := "Outfit the band"
## **THE CARD NAMES ITS BAND, because there can be more than one window open at once.** A split opens
## a window on the splinter while the parent's may still be open, and a title that said only
## *"the band"* would leave the player composing an order for a band they cannot identify.
const PANEL_TITLE_FORMAT := "Outfit %s"
## **THE CARD MAKES NO FORFEITURE CLAIM, and this line is where one used to be.** It read
## *"…and anything unspent is lost when the turn advances"*; the unspent warning lives on the TURN
## ORB, which is the surface that already counts down to the thing that causes it, and a second copy
## on the card was both a duplicate and the longest sentence on the screen.
const PANEL_SUBTITLE := "What your people start with."
## **THE TAKE'S SUBTITLE, and the one fact that separates it from a grant**: this gear is not minted,
## it walks out of the home band's own ledger. The home band follows as a CHIP (`PARENT_CHIP_META`),
## so the sentence answers *whose* without a second clause.
const PANEL_SUBTITLE_TAKE := "What they take from"

const KITS_HEAD := "Kits"
## **THE NOTES SAY WHAT THE COLUMN IS FOR AND NOTHING ELSE.** Each of these three replaced a sentence
## explaining the model behind the column — what a kit budget is derived from, what a point buys, how
## the third column's number is computed. They read as an essay beside three lists a player is trying
## to use. **Do not restore an explanatory clause to any of them**; the meter, the swatch and the `×N`
## are the explanation.
const KITS_NOTE := ""
const RESOURCES_HEAD := "Resources"
const RESOURCES_NOTE := ""
## It named no subject — *"what THIS builds"*, beside two other columns.
const BUILDS_HEAD := "What the resources can build"
## **THE BUILDS COLUMN HAS NO NOTE, deliberately, and `_column` DRAWS NO LABEL for an empty one** —
## an empty caption node is a blank row of layout, which is the ragged third column this deletion was
## meant to remove.
const BUILDS_NOTE := ""

## ⛔ **ONE METER FOR THE BAND, AND IT SAYS WHAT IS ACTUALLY FREE** (#732): `carry_capacity − goods
## load − food`, over the whole carry. Kits, resources AND food share one pack, so the bar draws all
## three and the number is the room none of them is using. A splinter whose food fills the room its
## goods leave reads `0 /`, never the goods room the food has already taken. ⛔ **The free room floors
## at ZERO and never reads in warning ink**: a band that is not moving is never warned that it is over
## its carry (see `ATTENTION_LABEL_OVER_SUPPLY`). An over-full band reads `0 /` and its bar draws full;
## its `+` stays shut and its `−` stays open.
## The number is its own big label and the rest follows it: `12` then `/ 78 carry left`.
const CARRY_REST_FORMAT := "/ %s carry left"
## The same remainder on a START window (a grant): game start is an allowance, not a carry (#1074),
## so the start card never calls its room "carry". The subtitle already says it is the start.
const START_REST_FORMAT := "/ %s left"
## The meter's legend, right-aligned over the bar: what each segment of it weighs.
const METER_KITS_FORMAT := "Kits %s"
const METER_RESOURCES_FORMAT := "Resources %s"
## ⛔ **THE FOOD IS THE BAR'S OWN SEGMENT, AND THIS IS ITS LEGEND ENTRY** — one line under the bar, in
## the quiet ink, beside a swatch of `FOOD_SEGMENT_COLOR`. A fixed larder states its mass, so the
## opening band's card says why its goods room is smaller than its carry. A splinter states what it
## brings of its share, and — only while that is under the share — the choice that would bring more.
## **It is a CHOICE, not a fault, so nothing about it is amber**: fewer tools is one way to spend the
## pack, not a remedy for something wrong.
const FOOD_FIXED_FORMAT := "Food %s"
const FOOD_BROUGHT_FORMAT := "Food %s of %s"
## Its own quiet line under the bar, only while the food is under its share.
const FOOD_ROOM_CLAUSE := "Fewer tools leave room for more food."
## How far the food's tint sits from the HUD's ink toward its warm accent — a pale wheat, separable
## from every material swatch (the ring's own `WARN` and `VOICE_PIGMENT` are both far more saturated)
## and from the bar's dark remainder.
const FOOD_SEGMENT_TINT := 0.35

## `Hunt · Builders` over `Spears, Sled` — the jobs a kit may be sent on, then what it puts in hands.
const KIT_JOBS_SEPARATOR := " · "
const KIT_USES_SEPARATOR := ", "

## The reachable count on a recipe row. `×3` reads as a MULTIPLICITY, which is what it is.
const RECIPE_COUNT_FORMAT := "×%d"
## …and a recipe the pile cannot reach at all says so with the same dash every empty cell in this HUD
## uses, rather than `×0`, which invites the reader to look for the zero's cause on the row.
const RECIPE_COUNT_NONE := "—"
## One input's cost beside its swatch. Amounts are small fractions of a unit as often as whole ones,
## so the format keeps one decimal and trims a trailing `.0` (see `amount_text`).
const RECIPE_INPUT_AMOUNT_FORMAT := "%s"
const RECIPE_WORK_FORMAT := "%s work"

## The legend above the recipe list: the key for every swatch drawn on a row, in the resources
## column's own order.
const LEGEND_HEAD := "Materials"

## ⛔ **THE WORK'S WANT, beside a kit's stepper.** Amber while the pick is under it, the calm ink once
## it matches or exceeds. Drawn only for a kit the work wants.
const WORK_WANT_FORMAT := "work wants %d"
## The button that sets every kit to its want. Ghost, like the card's other quiet actions.
const OUTFIT_LABEL := "Outfit for my work"
const OUTFIT_TOOLTIP := "Set every kit to what your band's work wants, high-priority work first."
const OUTFIT_TOOLTIP_NO_WANTS := "Your band's work wants no kit."
const OUTFIT_TOOLTIP_MATCHED := "Your kits already match what your work wants."
## Every kit the work wants is held at or above its want: the button would only take kits away.
const OUTFIT_TOOLTIP_COVERED := "Every job has its kit."
## ⛔ **THE NOTE SAYS WHICH CAP STOPPED THE WANT** — one amber row with a triangle at the top of the
## kits column, drawn only while some wanted kit is under its want and cannot add. The home band's
## supply wins when both caps bind (on different kits); a grant window only ever has the carry.
const NOTE_PARENT_OUT_FORMAT := "%s has no more to give."
const NOTE_CARRY_FULL := "The carry is full. High-priority work is outfitted first."
## …and when some carry is left but less than one more of the kit takes.
const NOTE_CARRY_SHORT := "Not enough carry for one more. High-priority work is outfitted first."
## The start window's pair: its room is an allowance, not a carry (#1074).
const NOTE_START_FULL := "Nothing more fits. High-priority work is outfitted first."
const NOTE_START_SHORT := "Not enough room for one more. High-priority work is outfitted first."
## …and a shut `+` names the cap that shut it.
const ADD_TIP_PARENT_OUT_FORMAT := "%s has no more %s."
const ADD_TIP_CARRY_FULL := "No carry left."
const ADD_TIP_CARRY_SHORT := "Not enough carry for one more."
const ADD_TIP_START_FULL := "Nothing more fits."
const ADD_TIP_START_SHORT := "Not enough room for one more."
## ⛔ **THE TAKE BARS** — the home band's holding of a kit (or a material), split into what the
## splinter takes and what the home band keeps.
## One format for a kit row and a resource row: the bar is already under the row's own name.
const KEEPS_FORMAT := "keeps %s"
const HOLDS_NONE_FORMAT := "%s holds none"
const BAR_TIP_FORMAT := "%s holds %s. %s takes %s, %s keeps %s."
const BAR_TIP_WANT_FORMAT := " %s's work wants %s."
## The line the take bar's tooltip ends on, where the bar can be dragged.
const BAR_TIP_DRAG := "Drag to change how many they take."
## The little key above the kit rows of a take.
const TAKE_LEGEND_TAKES_FORMAT := "%s takes"
const TAKE_LEGEND_KEEPS_FORMAT := "%s keeps"
## The count beside a column's head.
const KITS_TOTAL_ONE := "1 kit"
const KITS_TOTAL_MANY := "%d kits"
const RESOURCES_TOTAL_ONE := "1 unit"
const RESOURCES_TOTAL_MANY := "%d units"
const WORK_WANT_META := &"loadout_work_want"
const OUTFIT_BUTTON_META := &"loadout_outfit_button"
const OUTFIT_SHORT_META := &"loadout_outfit_short"
const PARENT_CHIP_META := &"loadout_parent_chip"
const CARRY_FREE_META := &"loadout_carry_free"
const CARRY_REST_META := &"loadout_carry_rest"
const FOOD_CLAUSE_META := &"loadout_food_clause"
const HOLD_BAR_META := &"loadout_hold_bar"
const KEEPS_LINE_META := &"loadout_keeps_line"
const NONE_HOME_META := &"loadout_none_home"
const TAKE_LEGEND_META := &"loadout_take_legend"

## **THE FOOTER'S LEADING TEXT — two short declaratives, one fact each.** The card is dismissible and
## the orb's row is the way back to it; the TURN is what ends that, and a player who has put the card
## away has no other way to learn either.
##
## ⛔ **IT IS NOT THE RETIRED FORFEITURE CLAIM.** That one said COMMITTING shuts the window, which is
## false — an apply is a replacement and the order may be revised as often as the player likes. This
## names the TURN, which is true: `close_opening_window` is the only writer that ever clears `open`.
## Do not let the two drift back together.
##
## The quiet ink, the subtitle's register: it is guidance rather than a warning. Warning ink on the
## card is the refused-order line (`REFUSAL_FORMAT`), the over-carry meter and the food hint. **If it ever has to be trimmed, the SECOND sentence is the one that
## survives** — the way back is discoverable by pressing things; the deadline is not.
const FOOTER_NOTE := "The turn orb reopens this. Ending the turn closes it for good."

## ⛔ **THE FOOTER CONTROL CLOSES THE CARD AND SENDS NOTHING, SO IT MAY NOT READ AS A SEND.** It was
## `Set out` while an order was DEFERRED to it; every stepper press orders now, so a button still
## wearing that face would promise the one thing this card no longer holds back — and a player who
## never pressed it would believe they had lost what they picked. (Before that it read
## *"Set out — forfeit 17 kits and 2 units"*, which named the cost of ending the turn on a button that
## does not end the turn; the remainder is said ONCE, on the turn orb, and nothing here may repeat it.)
const CLOSE_LABEL := "Done"
const CLOSE_TOOLTIP := "You can change this until you end the turn."

## **THE BAND SWITCHER, drawn ONLY while more than one window is open.** One button per band with an
## open window; the subject's is pressed. It earns no row in the ordinary single-window case, and it is
## ONE of the two ways to a second band's card — that band's own orb row is the other, carrying its
## subject (`HudAttentionVocab.ATTENTION_PANEL_SUBJECT`). This was the only one while a row carried a
## KIND and no band.
const BAND_TAB_TOOLTIP_FORMAT := "Outfit %s."
const BAND_TAB_SEPARATION := 6
const BAND_TAB_FONT_SIZE := 11

## The window is dismissible so the player can pan, zoom and read tiles before committing — the sim
## keeps it open until the turn advances, and this control is how it comes back.
const DISMISS_GLYPH := "✕"
const DISMISS_TOOLTIP := "Look around first. The picker stays available until the turn advances."
const REOPEN_LABEL := "⚑  Outfit the band"
const REOPEN_TOOLTIP := "Finish outfitting the band before the turn advances."

## **THE OPENING CARD'S ONE BUTTON** (`OpeningCardPanel`). The world's opening lines end by telling
## the player to choose what to carry, and this is the control that does it: it closes the card and
## opens the opening band's outfitting card. A dismissal does exactly the same, so this face names the
## ONE thing that happens next rather than offering a choice.
const OPENING_HANDOFF_LABEL := "Choose what we carry"

## What the panel says while it is open on a world that published no pick list and no kit roster —
## a frame between the section arriving and the catalogues arriving, not an error.
const EMPTY_NOTICE := "Waiting for the world's kit roster."

# ---- a refused order ----------------------------------------------------------------------------
# A refused `set_starting_loadout` moves no band row (populations ship as diffs), so the ONLY word of
# it is one `command_events` row. These are the keys that row is read by and the line the card says.

## The command-event kind the sim stamps a refused outfit order with.
const REFUSAL_EVENT_KIND := "starting_loadout"
## The row's keys. `band` is the refused band's durable id (`HudConst.NO_BAND_ID` = about no band).
const EVENT_KIND_KEY := "kind"
const EVENT_FACTION_KEY := "faction"
const EVENT_BAND_KEY := "band"
const EVENT_SEQ_KEY := "seq"
const EVENT_TICK_KEY := "tick"
const EVENT_DETAIL_KEY := "detail"
## Below every real `seq` (they are ONE-based) — the cursor before anything has been handled, and the
## value a row with no `seq` reads as, so it can never pass the cursor.
const EVENT_SEQ_NONE := 0
## Below every real turn, so a row that states no tick can never be read as this turn's.
const EVENT_TICK_NONE := -1

## ⛔ **THE REASON IS THE SIM'S, VERBATIM.** No item or kit name is spelled here: the detail comes off
## the wire (*"the order weighs 15.0 against a carry of 14.0"*), and the second sentence says what the card
## did about it. Warning ink, beside the over-carry meter and the food hint, and at most two lines.
const REFUSAL_FORMAT := "Not taken: %s. Picks reset to what the band holds."
## …and the same line when LATER orders are still in flight. The picks were left alone — the latest
## order is a whole replacement whose own echo settles them — so the line must not claim a reset.
const REFUSAL_IN_FLIGHT_FORMAT := "Not taken: %s."
## A detail that already ends a sentence must not end it twice.
const REFUSAL_DETAIL_TRAILING_STOP := "."
## Two lines and no more; a longer reason is ellipsized and carried whole on the tooltip.
const REFUSAL_MAX_LINES := 2
const REFUSAL_FONT_SIZE := 11

# ---- the turn orb's row -------------------------------------------------------------------------
# The orb is the generic attention hub, so an unfinished loadout is one more producer on it. The
# row is NON-LOCATING (an opening loadout is a faction fact and no hex holds it) and it does NOT
# block `Advance ▸`: closing the window is the SIM's business and the client's job is to warn.

## ⛔ **THE ROW IS PRESENT FOR THE WHOLE WINDOW, spent or not, and its WORDING is what changes.** It
## is the only guaranteed way back to a dismissed card, so a row that vanished once both budgets were
## clear would strand a player who had finished picking, put the card away and then wanted to revise.
## What moves is the label and the severity: a finished loadout reads as DONE and paints the orb
## `READY`, an unfinished one reads as a warning and paints it `WARN`.
##
## ⛔ **`not FULLY outfitted`, because a band is never unoutfitted any more.** The sim applies a
## band's default outfit when it makes the band, so every band on this row already holds gear; what
## the warn arm reports is budget still to MINT, which the turn advance forfeits. The bare
## *"Band not outfitted"* was true while a card held an unsent draft over an empty band and would now
## contradict the card beside it, which is showing the kits the band is carrying.
const ATTENTION_LABEL_UNSPENT := "Band not fully outfitted"
const ATTENTION_LABEL_READY := "Band outfitted"
## ⛔ **A BAND THAT IS NOT MOVING IS NEVER WARNED THAT IT IS OVER ITS CARRY** (#732, the maintainer's
## rule). The cap matters only when a band walks away, and the long-move targeting warning is the ONE
## place that says so. A band left heavier than its carry — say, by sending a scout, which takes a
## pack's worth of carry with it — reads as OUTFITTED here: nothing more fits, and there is nothing
## to fix.
##
## **What this arm still reports is SUPPLY, which is not carry.** A take standing on more of an item
## or a material than its home band now holds (an onward split shrank the supply) is an order the
## server refuses, so it keeps a warn row — worded in the take's own terms, never as carry.
const ATTENTION_LABEL_OVER_SUPPLY := "Band takes more than home holds"
## The parts of one detail line. A part with nothing to say is dropped rather than printed as a zero.
const ATTENTION_DETAIL_SEPARATOR := ", "
## **No noun on a start window** (#1074): its room is an allowance, not a carry, so the remainder is
## `unspent` bare. It is named whatever the control that spends it is named, which is why this row
## stopped saying `units` beside a column headed `RESOURCES`.
const ATTENTION_DETAIL_CARRY_UNSPENT_FORMAT := "%s unspent"
## The supply arm's detail — the take's overdraw in the bare kit/resource counts below: `2 kits over`.
const ATTENTION_DETAIL_OVER_FORMAT := "%s over"
## Nothing more fits. It reads as a statement of fact rather than as an instruction, because at this
## point there is nothing the player still has to do.
const ATTENTION_DETAIL_READY := "everything is picked"

## ⛔ **THE ROW NAMES ITS OWN BAND, and the band leads.** Every window is one band's, so with two open
## the rows were identical and unattributable — *"Band outfitted / everything is picked"*, twice. The
## band rides the DETAIL, which is where the idle-worker rows directly above these put theirs, rather
## than in a label this arc would have had to invent a fourth spelling of.
const ATTENTION_DETAIL_BAND_FORMAT := "%s — %s"

## **THE BARE COUNT PHRASES, typed once and used by two arms** — a take's *what is taken* and a
## grant's *what is over budget*. They carry the noun and nothing else, so the arm supplies the verb.
const ATTENTION_COUNT_KITS_ONE := "1 kit"
const ATTENTION_COUNT_KITS_MANY := "%d kits"
const ATTENTION_COUNT_RESOURCES_ONE := "1 resource"
const ATTENTION_COUNT_RESOURCES_MANY := "%d resources"
## ⛔ **A TAKE FORFEITS NOTHING, SO ITS ROW NEVER SAYS `unspent`.** What a grant leaves unspent is
## gone on the turn advance, which is the whole reason that word is on the orb; supply a take leaves
## behind just stays with the home band. So the take's arms report what IS taken, and this is the arm
## with no order standing yet.
##
## **It no longer names the home band.** It did, because two open windows put two identically-worded
## rows on one popover — and the row names its OWN band now, which is both the fix for that and the
## convention every other producer already follows.
const ATTENTION_DETAIL_TAKE_NONE := "nothing taken yet"

## The kit-short row (`HudAttentionVocab.ATTENTION_KIND_LOADOUT_KIT_SHORT`): the committed work's
## table of equipment is short of what the loadout holds. The fact names the short ITEMS where the
## equipment roster resolves them, and counts the short work rows where it does not.
const ATTENTION_LABEL_KIT_SHORT := "Kits short for assigned work"
const ATTENTION_DETAIL_KIT_SHORT_ITEMS_FORMAT := "short of %s"
const ATTENTION_DETAIL_KIT_SHORT_ROWS_ONE := "1 work row short"
const ATTENTION_DETAIL_KIT_SHORT_ROWS_MANY := "%d work rows short"

# ---- geometry (measured, not guessed — every number here is read back off a rendered frame) ------

const PANEL_WIDTH := 900.0
const PANEL_MIN_HEIGHT := 340.0
const VIEWPORT_MARGIN := 24.0

const HEADER_PADDING_H := 16
const HEADER_PADDING_V := 12
const HEADER_SEPARATION := 12
const TITLE_FONT_SIZE := 16
const SUBTITLE_FONT_SIZE := 11

const COLUMNS_PADDING_H := 16
const COLUMNS_PADDING_V := 12
const COLUMN_SEPARATION := 18
const COLUMN_MIN_WIDTH := 258.0
const COLUMN_HEAD_FONT_SIZE := 12
const COLUMN_NOTE_FONT_SIZE := 10
const COLUMN_ROW_SEPARATION := 6

## The horizontal rules above and below the body.
const RULE_THICKNESS := 1.0
## **THE VERTICAL SEAM IS TWO PIXELS AND THE HORIZONTAL RULE IS ONE, and that asymmetry is
## MEASURED.** The HUD renders at a fractional canvas scale (`window/stretch` is
## `canvas_items`/`expand`), so a 1px vertical line lands on a sub-pixel boundary whose coverage
## depends on where its column happens to fall — and with three equal-stretch columns the two seams
## fall differently: the first rendered and the second vanished entirely. A rule that draws on one
## side of a card and not the other is worse than no rule, so the seam is given a thickness that
## survives any offset. The horizontal rules span the card and are unaffected.
const COLUMN_SEAM_THICKNESS := 2.0

const BUDGET_FONT_SIZE := 12
const BUDGET_BAR_HEIGHT := 10.0
const BUDGET_ROW_SEPARATION := 4
## The meter's big free-carry number, its legend, and the gap between the bar's segments.
const FREE_FONT_SIZE := 20
const METER_LEGEND_FONT_SIZE := 11
const METER_LEGEND_SEPARATION := 12
const METER_SEGMENT_GAP := 1
const METER_RESOURCES_SWATCHES := 3
## The column widths: the kits column carries a stepper, a pill and a bar, so it is the wide one.
const KITS_COLUMN_WIDTH := 372.0
const MATERIALS_COLUMN_WIDTH := 220.0
const BUILDS_COLUMN_MIN_WIDTH := 190.0
const COLUMN_HEAD_SEPARATION := 8
const COLUMN_COUNT_FONT_SIZE := 11
## One kit row: its mark, its two-line face and the bar under it.
const KIT_ICON_SIZE := 22.0
const KIT_NAME_FONT_SIZE := 13
const KIT_SUB_FONT_SIZE := 10
const KIT_ROW_PADDING := 6
## **A KIT'S MARK IS PICKED BY KIT FIRST, THEN BY JOB.** The job table (`HudComposeVocab.KIT_JOB_MARKS`)
## gives every hunting kit the bow and every builder kit the generic satchel, so two rows of one
## card wore one face (#1133 playtest: Trapping drew the bow). A kit listed here wears its own mark;
## one absent from it falls back to its job's. Every value is a `HudSprites` mark id.
const KIT_MARKS := {
	"trapping": "trap",
	"tillage": "cultivate",
	"hurdling": "corral",
	"roadbuilding": "roadbuilding",
	"paving": "road",
	"woodcutting": "fell",
	"stonework": "quarry",
	"sledding": "travois",
}
## A kit row with nothing taken fades its mark.
const KIT_ICON_IDLE_ALPHA := 0.55
const KIT_FACE_SEPARATION := 1
const ROW_BAR_SEPARATION := 5
const NONE_HOME_ALPHA := 0.5
## The take bar: a 6px track and the right-aligned `keeps` text.
const HOLD_BAR_HEIGHT := 6.0
const HOLD_BAR_RADIUS := 3
## The drag handle on a draggable bar: a rounded knob at the end of the taken fill, a little taller
## than the 6px track, with a thin outline.
const HOLD_HANDLE_WIDTH := 10.0
const HOLD_HANDLE_HEIGHT := 14.0
const HOLD_HANDLE_RADIUS := 5
const HOLD_HANDLE_OUTLINE := 1
const HOLD_KEEPS_WIDTH := 92.0
const MATERIAL_KEEPS_WIDTH := 56.0
const HOLD_BAR_SEPARATION := 10
const HOLD_KEEPS_FONT_SIZE := 10
## The bar's left edge lines up under the kit's name, past its mark; a material's past its swatch.
const KIT_BAR_INDENT := 32
const MATERIAL_BAR_INDENT := 18
## The take legend's swatches.
const TAKE_LEGEND_BAR_SIZE := Vector2(14.0, 5.0)
const TAKE_LEGEND_FONT_SIZE := 10
const TAKE_LEGEND_SEPARATION := 12
## The amber note row.
const NOTE_ICON_PX := 13
const NOTE_FONT_SIZE := 11
const NOTE_SEPARATION := 7
## The parent chip in a take's subtitle.
const CHIP_FONT_SIZE := 12
const RECIPE_COUNT_FONT_SIZE := 14

const ROW_FONT_SIZE := 12
const ROW_NOTE_FONT_SIZE := 10
const ROW_SEPARATION := 8
## The stepper's `−`/`+` faces are square-ish; the value cell holds two digits with room to spare.
const STEPPER_BUTTON_WIDTH := 26.0
const STEPPER_VALUE_WIDTH := 26.0
const STEPPER_PADDING_H := 4

const SWATCH_SIZE := Vector2(10.0, 10.0)
const SWATCH_SEPARATION := 6
const LEGEND_SEPARATION := 10
const LEGEND_FONT_SIZE := 10

const FOOTER_PADDING_H := 16
const FOOTER_PADDING_V := 12
const FOOTER_SEPARATION := 12
const CLOSE_FONT_SIZE := 13

const REOPEN_PADDING := 10
const REOPEN_FONT_SIZE := 12

## What a dimmed (unreachable) recipe row is drawn at. A filter that HID them would take away the
## thing the column exists to teach — that the pile is one material short of a sled.
const UNREACHABLE_ALPHA := 0.45

# ---- meta handles (a harness asks a CONTROL, never a subtree's text) -----------------------------

const BAND_TAB_META := &"loadout_band_tab"
const KIT_ROW_META := &"loadout_kit_row"
const MATERIAL_ROW_META := &"loadout_material_row"
const RECIPE_ROW_META := &"loadout_recipe_row"
const RECIPE_COUNT_META := &"loadout_recipe_count"
const BUDGET_METER_META := &"loadout_budget_meter"
## The food's legend line under the bar, and the food segment of the bar. A harness reads them by these.
const FOOD_LINE_META := &"loadout_food_line"
const FOOD_SEGMENT_KEY := "food"
const CLOSE_BUTTON_META := &"loadout_close"
const LEGEND_ENTRY_META := &"loadout_legend_entry"
const REFUSAL_LINE_META := &"loadout_refusal_line"

## The one meter, by the budget it reports — a harness finds it by this meta value.
const BUDGET_CARRY := "carry"
## ⛔ **AN ORDER'S LOAD IS COMPARED IN FLOATS, SO THE COMPARISON NEEDS A TOLERANCE.** Both weights are
## config floats; `3 × 0.1` against `0.3` must fit. Far below any weight a config would ship.
const CARRY_EPSILON := 0.0001

# ---- the palette --------------------------------------------------------------------------------

## **THE SWATCH RING — the panel's material colour vocabulary, indexed by a material's position in
## the published pick list.** It is a RING rather than a table keyed by material id: the pick list is
## `start_profiles.json` data, so a profile offering a material this build has never heard of must
## still get a swatch, and a table would silently hand it the fallback ink shared with everything
## else. The ordering makes the shipped five (bone, fibre, hide, wood, stone) land on five inks that
## are separable at `SWATCH_SIZE`, which is the only property a key colour has to have.
##
## Every entry is a themed `HudStyle` ink, so the ring re-derives with the palette.
static var SWATCH_COLORS: Array[Color] = []
## The unspent part of the carry bar, and the ink a swatch falls back to before the palette lands.
static var BUDGET_REMAINDER_COLOR: Color = Color()
## The KITS' share of the carry bar — one segment, not a stack by kit. See this file's docstring.
static var BUDGET_SPENT_COLOR: Color = Color()
## The FOOD's share of the carry bar, and its legend swatch. Derived per palette (`FOOD_SEGMENT_TINT`).
static var FOOD_SEGMENT_COLOR: Color = Color()

## Install the current `HudStyle` palette into this file's tints. Called by `HudPalette.apply()`
## after `HudStyle.apply_palette`; it takes no palette of its own, because none of these is a colour
## in its own right — each is one HUD ink re-stated in this panel's vocabulary.
static func apply_palette() -> void:
	SWATCH_COLORS = [
		HudStyle.VOICE_PIGMENT,
		HudStyle.HEALTHY,
		HudStyle.DANGER,
		HudStyle.WARN,
		HudStyle.VOICE_INK,
		HudStyle.SIGNAL,
		HudStyle.SIGNAL_DEEP,
	]
	# **`LINE`, NOT `LINE_SOFT`.** The unspent half of a budget bar is a READING — how much is still
	# there — so it has to be separable from the card behind it; the soft hairline ink measured within
	# a few values of `PANEL_SOLID` and rendered as no bar at all on a budget nothing had been spent
	# from, which is exactly the state the meter is most needed in.
	BUDGET_REMAINDER_COLOR = HudStyle.LINE
	BUDGET_SPENT_COLOR = HudStyle.SIGNAL_DEEP
	FOOD_SEGMENT_COLOR = HudStyle.INK.lerp(HudStyle.WARN, FOOD_SEGMENT_TINT)

## The swatch for the material at `index` in the published pick list. Wraps, so a profile offering
## more materials than the ring has inks repeats a colour rather than losing one — a repeat is
## legible beside the legend, an unpainted swatch is not.
static func swatch_color(index: int) -> Color:
	if SWATCH_COLORS.is_empty():
		return BUDGET_REMAINDER_COLOR
	return SWATCH_COLORS[posmod(index, SWATCH_COLORS.size())]

## A material id as a person reads it. The wire carries no display name for a material — every
## surface in this client capitalizes the id, and this is that one idiom, named.
static func material_label(material_id: String) -> String:
	return material_id.capitalize()

## An input amount, trimmed. Recipe inputs are floats and most of them are whole, so `2` beats `2.0`
## while `0.5` must survive.
## ⛔ **THE CARD STATES CARRY AND FOOD IN WHOLE NUMBERS — DISPLAY ONLY.** Every `+` gate and the over
## state read the floats; these three only decide how a figure is PRINTED, and each rounds in the
## direction that keeps the card honest beside its own bar:
## - `whole_free` FLOORS at zero, so the meter never offers more room than there is and an over-full
##   band reads `0` — a stationary band is never warned it is over its carry (#732).
## - `whole_cost` CEILS, so what one more of a row costs is never printed as less than it weighs.
## - `whole_amount` rounds to the nearest, for a figure that is neither room nor price — a capacity, a
##   larder.
## The tolerance keeps float noise (`11.99999`) on the integer it means.
static func whole_free(amount: float) -> String:
	return "%d" % int(floorf(amount + CARRY_EPSILON))

## The step free ROOM is printed in once less than one whole unit is left and something still fits.
## A material weighs a fraction (fibre 0.4), so "0 left" beside a `+` that still adds reads as broken.
const FREE_ROOM_FRACTION_STEP := 0.1

## ⛔ **FREE ROOM, AS THE CARD PRINTS IT — "0" MEANS NOTHING FITS.** From one unit up it is whole and
## floored, like `whole_free`. Below one unit it reads `0` while even `lightest_unit` (the lightest
## thing a `+` can add) does not fit, so a 0.2 remainder with nothing to spend it on stays `0`; once
## something does fit it floors to `FREE_ROOM_FRACTION_STEP`, so `0.5` sits beside a `+` that adds fibre.
static func free_room(amount: float, lightest_unit: float) -> String:
	if amount >= 1.0 - CARRY_EPSILON or amount + CARRY_EPSILON < lightest_unit:
		return whole_free(amount)
	var steps := int(floorf((amount + CARRY_EPSILON) / FREE_ROOM_FRACTION_STEP))
	return "%.1f" % (float(steps) * FREE_ROOM_FRACTION_STEP)

static func whole_cost(amount: float) -> String:
	return "%d" % int(ceilf(amount - CARRY_EPSILON))

static func whole_amount(amount: float) -> String:
	return "%d" % int(roundf(amount))

static func amount_text(amount: float) -> String:
	if is_equal_approx(amount, roundf(amount)):
		return "%d" % int(roundf(amount))
	return "%.1f" % amount
