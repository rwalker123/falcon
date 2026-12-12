class_name BandDetailLines
extends RefCounted

## THE STATEFUL BAND DETAIL-LINE PRODUCERS (HUD decomposition, docs/plan_hud_decomposition.md).
##
## WHAT THIS IS. The rows a BAND or a PARTY shows in whichever detail surface is hosting it — the
## Occupants-card drawer, the Band/City panel's vitals label, the parties inspector strip. It is the
## half of the detail-line family that is genuinely STATEFUL: `unit_summary_lines` registers the
## Food/Morale disclosures as it emits their rows, `expedition_summary_lines` resolves a party's
## migrating target off the snapshot herd list, and both need the herd vocabulary. The PURE half —
## `DetailFormat.herd_summary_lines` and the expedition tooltip trio — became statics on
## `DetailFormat` once their one reach-out was threaded in as a parameter.
##
## WHY IT IS ITS OWN FILE. Two consumers render these rows (the drawer via `HudLayer`, the dock via
## `BandPanelController`), so leaving them on `HudLayer` cost `BandPanelController` three of its nine
## Callable injections — `_unit_summary_lines` / `_expedition_summary_lines` / `_expedition_row_tooltip`
## — plus a typed adapter each. It now holds ONE typed ref to this module instead (the same idiom it
## already uses for `_selectioncard` / `_disclosures`) and calls `DetailFormat` statically for the
## tooltip, so its constructor drops to six Callables.
##
## THE INJECTION SURFACE IS ONE CALLABLE. `_herd_label_for_id` stays on `HudLayer` because resolving a
## herd id to a species reads THREE collaborators — the selection card's roster, the current selection,
## and the snapshot herd list — so it cannot fold onto `HudBandLaborState` the way `find_world_herd`
## did. The is-this-mine test is NOT part of that surface — `HudConst.is_player_unit` is a
## `class_name` static, so it is called directly and needs no Callable. It holds NO faction-scope
## cluster: its dormant Fodder row's hover is a fixed sentence — no faction reading
## is wanted for it — and is now
## (`DetailFormat.FODDER_DORMANT_HOVER_BAND`).
##
## IT NEVER SEES THE SELECTION MODEL. The old producers read `_selection` at exactly two sites, both
## `tile_info()["terrain_label"]` for the morale row's "it's the hex you're on" payload — ONE display
## string. It is a PARAMETER here (`terrain_label`), so this module holds no selection coupling at all;
## callers pass `SelectionCardController.selected_terrain_label()`.
##
## CONSTS. Same rule as `DetailFormat`: a const lives here iff every one of its readers moved here.
## The band/party row vocabulary below did; the rest lives in its own topic module — the
## `DETAIL_ROW_*` / `BREAKDOWN_KIND_*` disclosure vocabulary in `HudDisclosureVocab`, `MORALE_CAUSE_*`
## and the morale-breakdown indent + sign glyphs in `DetailFormat`, `STORE_ITEM_PROVISIONS` in
## `HudConst`, `OUTPUT_FULL` / `FOOD_FLOW_MIN` in `SourceForecast` — each read as `Module.X`.

# ---- The band's FODDER larder row, beneath Food, on EVERY player band — one whose larder is live
# (it holds hay, or its pens owe a bill) states the two terms below; one whose larder is not yet a
# thing states the DORMANT form further down this block.
#
# **IT IS THE FOOD ROW, BEAT FOR BEAT**: a two-term summary — the STOCK and the RUNWAY — with the
# flows that move it in a click-to-open disclosure beneath.
#
#   `Fodder: 100.0  (100 turns)`
#     ▲ +5.0  Grown
#     ▼ -6.0  Pens
#
# **THE RATES CAME OFF THE ROW, AND THAT IS A SHAPE FIX RATHER THAN A WIDTH ONE.** The row stated
# `Fodder: 100.0 · need 6.0/turn · growing 5.0/turn · 100 turns` and wrapped to two lines in the
# narrow drawer column for it — carrying on ONE line what the Food row has always split between a
# summary and a pull-down, in a client whose disclosure module documents at the top of its own file
# that breakdown rows are NEVER appended inline. The pair still matters for exactly the reason it was
# added (a pen's fenced footprint has a fixed carrying capacity and its herd does not, so a
# self-feeding pen goes fodder-dependent as the herd grows), and the disclosure is where it now says
# so: see `DisclosureController.fodder_breakdown_lines`.
#
# **THE LABEL IS THE REGISTRATION KEY**, so the row is spelled from `DETAIL_ROW_FODDER` rather than
# typed again: a renamed row that still registered under the old key would lose its caret silently.
# The runway is `DetailFormat.food_turns_text` over `turns_of_fodder` — which the sim computes with
# the very function it computes `turns_of_food` with, **999 and all** — so `∞` here means what it
# means there (this larder is not draining) and there is no second constant, no second branch and no
# second phrasing of "turns of buffer left" anywhere in the client. The whole value cell tints through
# `BandFoodStatus.hex_for_turns` off the context, exactly as the Food row's does.
#
# **AND THE `need` CLAUSE'S AMBER WENT WITH IT.** The runway already says a larder is draining — a
# finite, shrinking number under the shared thresholds — so a separate warn on one term was a second
# rule for one idea, and dropping it is what stops the two larders disagreeing about what worrying
# looks like. `fodder_is_concerning` (the food test, on this account) tints the caret and nothing else.
const BAND_FODDER_ROW_FORMAT := HudDisclosureVocab.DETAIL_ROW_FODDER + ": %s  (%s)"
## What the runway reads when no herd the band keeps eats fodder: a store the sim publishes no drain
## for is `∞` turns, which on a larder nothing eats from is a statement about nothing.
const BAND_FODDER_NO_HERDS_TEXT := "no herds eat it"

# ---- **THE DORMANT FODDER ROW LIVES ON `DetailFormat` NOW**, vocabulary and producer both
# (`FODDER_DORMANT_ROW_FORMAT` / `FODDER_DORMANT_VALUE` / `fodder_dormant_row`). It moved the moment
# the FACTION page grew the same state: a const lives where every one of its readers can reach it,
# and the rollup is a static layer that must not reach into a stateful producer. One row builder for
# both scales is also what stops the band's dim dash and the faction's coming to mean different
# things.

# ---- The SAME fodder stock as a CLAUSE on the Food row, for the `compact` (SHORT band-zone tier)
# host. A horizontal dock is short of HEIGHT and has width to spare, so the two larders share one line
# there; a vertical dock is short of WIDTH and keeps them as two rows. **The word is `fodder`, the
# word its own standalone row and the pen's `Fed:` row use** — it read `hay` while the pen rows did,
# and one larder called two things across two tiers of the same panel is the confusion that sweep
# removed. The stock keeps the Fodder row's ONE decimal (`SourceForecast.format_fodder`). Lowercase,
# which is also what keeps `band_panel_preview`'s merge guard honest: the standalone row's key
# `Fodder` must be ABSENT wherever this clause fired, and the two are told apart by case. It carries
# its OWN colour
# rather than inheriting the Food row's value tint: a starving band's hay stock is not itself a red
# reading, and the net rate beside it sets the precedent for a self-tinted run inside that value cell.
#
# **THAT COLOUR IS THE SHORTFALL WARN, and it is the whole of what this tier can say about the trap.**
# The stock alone cannot carry the need/growing pair — this host merges rows precisely because it has
# no height — but the gate that puts the clause on screen now admits a band with a hay BILL and an
# empty store, and `0.0 hay` stated in neutral ink beside a bill it cannot pay would read as *fine*.
# So the clause takes `HudStyle.WARN_HEX` when `_band_fodder_falls_short` says the larder is draining
# — the same crossing-inclusive net the `Fodder:` caret is tinted from, so this tier and the tall ones
# cannot disagree about one larder — and the tall tiers carry the numbers that explain it.
const BAND_FOOD_FODDER_CLAUSE_FORMAT := " · [color=#%s]%s fodder[/color]"

# ---- THE BAND'S STANDING MATERIAL BILL, beneath the two larders (`docs/plan_standing_upkeep.md`
# §2.7) — `Upkeep: 2 hurdles  (7 turns)`. What the things this band has BUILT cost it to keep, in
# goods: a pen frays its fence every turn it stands, a road washes out. Work was never the whole
# price.
#
# **IT IS THE FODDER ROW, BEAT FOR BEAT**: a two-term summary — the STOCK and the RUNWAY — with the
# flows that move it in a click-to-open disclosure beneath.
#
#   `Upkeep: 2 hurdles  (7 turns)`
#     hurdles
#       ▼ -0.05  Wanted
#       ▲ +0  Arriving
#       2  On the shelf
#
# ⛔ **THE VALUE NAMES ONE GOOD, AND THAT IS WHAT KEEPS IT HONEST.** Six hurdles and two rope are not
# eight of anything; a summed materials figure here would be the retired `Trade:` scalar rebuilt out
# of its own replacement, which is the flattening the whole materials model exists to refuse. The good
# quoted is the one in the WORST state — the shortest runway, i.e. the one that runs out first and
# therefore the one a player has to act on — and the rest are one click down.
#
# **THE LABEL IS THE REGISTRATION KEY**, `DETAIL_ROW_UPKEEP` rather than typed again: a renamed row
# that still registered under the old key would lose its caret silently. The runway is
# `DetailFormat.food_turns_text` over the worst good's shelf-against-gap, so `∞` here means what it
# means on both larder rows (this bill is not draining) and there is no second constant, no second
# branch and no second phrasing of "turns of buffer left" anywhere in the client. The whole value cell
# tints through `BandFoodStatus.hex_for_turns` off the context, exactly as the two larder rows do —
# which is how a short good takes the danger ink without a second severity rule beside it.
const BAND_MATERIAL_UPKEEP_ROW_FORMAT := HudDisclosureVocab.DETAIL_ROW_UPKEEP + ": %s  (%s)"

## ONE GOOD'S AMOUNT AND ITS NAME — `2 hurdles`, `0.05 hurdles`. **A material names itself**: the
## catalogue ships no display word, so the id IS the noun (`SourceForecast.PICKER_MATERIAL_PRODUCT_FORMAT`'s
## rule), and the amount is trimmed so a shelf reads `2` while a mending rate reads `0.05`.
const BAND_MATERIAL_TERM_FORMAT := "%s %s"

# ---- THE BELIEFS ROW (issue #701): `Beliefs  devout · traditional ⚱`, beneath Morale.
# What the band's culture layer reads on the two axes belief moves, and whether its ancestors are
# pulling it this turn. **THE WORDS FOLLOW THE SIGN**: SecularDevout is devout at >= 0 and secular
# below; TraditionalistRevisionist is traditional at <= 0 and revisionist above. The ROW states the
# words only (the figures do not fit the narrow drawer's value column on one line); the HOVER leads
# with the magnitudes, the axis values' absolutes at one decimal (`Devout 0.4, traditional 0.3.`),
# then the pull sentence or the untied invitation. The ⚱ mark shows only while a pull is active. Own bands only (the Morale gate), and no row when the band
# publishes no culture layer — an empty `culture_traits` is "no layer", never a run of zeros.
const BAND_CULTURE_TRAITS_KEY := "culture_traits"
const BAND_CULTURE_PULL_KEY := "culture_ancestor_pull"
## Indices into both vectors, in `CultureTraitAxis` order (15 entries).
const CULTURE_AXIS_TRADITIONALIST_REVISIONIST := 3
const CULTURE_AXIS_SECULAR_DEVOUT := 13
const CULTURE_AXIS_COUNT := 15
const BELIEFS_WORD_DEVOUT := "devout"
const BELIEFS_WORD_SECULAR := "secular"
const BELIEFS_WORD_TRADITIONAL := "traditional"
const BELIEFS_WORD_REVISIONIST := "revisionist"
## The hover opens with the values: `Devout 0.4, traditional 0.3.` (first word capitalised).
const BELIEFS_VALUES_FORMAT := "%s %.1f, %s %.1f."
const BELIEFS_TERM_SEPARATOR := " · "
## The ancestors mark: the map's urn glyph, in the belief violet (`%s` = hex, `%s` = glyph).
const BELIEFS_ANCESTORS_MARK_FORMAT := " [color=#%s]%s[/color]"
## A pull below this magnitude is no pull (float noise on an untied band's zero vector).
const BELIEFS_PULL_EPSILON := 0.0005
const BELIEFS_PULL_TOOLTIP_FORMAT := "Its sacred ground draws it toward %s, %s ways."
## A pull is stated as the word its sign names; no figure.
const BELIEFS_UNTIED_TOOLTIP := "No sacred ground draws it yet."

# ---- THE GROWTH ROW AS A CLAUSE ON THE MORALE LINE, for the `compact` (SHORT band-zone tier) host —
# the second merge this tier makes, and the same trade for the same reason as the hay clause above:
# HEIGHT is what is scarce in a height-capped horizontal dock, and it has a whole screen of width.
#
# **MORALE AND GROWTH ARE THE RIGHT PAIR.** Both are player-band health scalars, both already carry
# disclosure carets, and they read naturally together. The alternative — dropping a row — is not
# available here: the one row this tier used to drop, `Trade`, is retired outright (arc #527), and the
# row it gained after that, `Gear`, is retired too (`docs/plan_standing_upkeep.md` §4.9 item 12) — its
# height went straight to the `Upkeep:` standing bill, which is stated nowhere else in this client.
# So there is nothing left to give up.
#
# **BOTH `[url]` METAS SURVIVE, which is the whole reason a merge beats a drop.** The vitals block is
# ONE `RichTextLabel`, so a row is a line and merging two is joining two strings: the Growth clause
# carries the identical clickable run a standalone Growth row wears
# (`DetailFormat.inline_disclosure_label`), on the same label, so both popovers keep working and
# neither breakdown is lost. It carries its OWN tint rather than inheriting the morale value cell's,
# exactly as the hay clause does — a falling band's growth is not itself a red reading.
#
# **THE SEPARATOR IS LOAD-BEARING BEYOND ITS LOOK.** Followed directly by `DISCLOSURE_URL_OPEN` it is
# what tells a merged clause from a standalone row structurally, which is the only assertion that can
# catch this tier's layout leaking into the tier above it.
const BAND_MORALE_GROWTH_CLAUSE_SEPARATOR := " · "
const BAND_MORALE_GROWTH_CLAUSE_FORMAT := BAND_MORALE_GROWTH_CLAUSE_SEPARATOR + "%s [color=#%s]%s[/color]"

# **THE BAND'S TRADE ROW IS RETIRED** (`Trade: 12.0 · +0.04 /turn`, arc #527). It read the
# `trade_goods` store key and the `trade_yield` rates, both of which the sim has stopped writing, so
# the row would have stood at a permanent `Trade: 0.0 · +0.00 /turn` on every band forever. What a
# band holds beyond food and fodder is MATERIALS — one pile per material per rating — and that is a
# LIST, not a vitals row: the Crafting panel's rail is where it reads, and no summary line here may
# collapse it back into one number.

# ---- **THE BAND'S `Gear` ROW IS RETIRED** (`docs/plan_standing_upkeep.md` §4.9 item 12), with
# `BAND_KIT_ROW_PREFIX` / `_SEPARATOR` / `_ENTRY_FORMAT`, `_band_kit_line`, its `BAND_KIT_ROW_MAX_ENTRIES`
# budget and the 22px `Zone_band` measurement that budget existed to respect.
#
# **WHAT REPLACES IT IS NOTIFICATION, NOT ANOTHER ROW.** `equipment.json`'s `life_readout` seams
# (`warn_fraction` 0.34, `danger_fraction` 0.10) now reach the event dock as `kit_life` — warn →
# Notable, danger → Alert — so a kit approaching its cliff announces itself instead of waiting to be
# read off a vitals block.
#
# ⛔ **THE `DetailFormat` KIT LEAVES STAY** (`band_states_kit`, `kit_coverage`, `kit_condition_face`,
# `kit_is_equipped`, the label and durability tables): the crafting panel's ledger and the compose
# sheet still read every one of them, and `DisclosureController.kit_breakdown_lines` still composes
# the popover the crafting surface opens.

# ---- A raiding party's carry-ceiling FULL badge (shown when carried ≥ cap).
const HUNT_FULL_BADGE := "· FULL"

# ---- THE PACK'S MATERIALS — a CLAUSE on the `Carried:` row, and never a row of its own -----------
# `PopulationCohortState.materialBatches` is resolved from `cohort.stores` with NO resident-band gate,
# so a detached party's carried materials have been on the wire the whole trip and nothing rendered
# them: a scout hauled a wolf home and the UI never mentioned the hide.
#
# **IT IS A CLAUSE BECAUSE THE STRIP HAS NO EIGHTH LINE TO GIVE.** The parties inspector strip's
# budget is fully spent at SEVEN lines in a ~300px clipping zone (`band-city-panel.md` → "The parties
# strip's SEVEN lines"), and that section's own rule for a new fact is the band zone's SHORT-tier
# idiom: two facts that read as one sentence cost one row. What the party is carrying home IS the
# `Carried:` sentence.
#
# **A BATCH IS NOT A PAYOFF ROW, AND THE DIFFERENCE IS WHY THEY ARE NOT MERGED.** Everything else this
# arc renders is `{material_id, amount}` — one figure per material. A BATCH is one pile of one
# material AT ONE RATING, carrying a characteristic vector: two piles of `hide` at different readings
# are two batches and two terms, because a mammoth hide and a hare pelt are both `hide` and are not
# the same thing. Summing them is the retired trade scalar rebuilt out of its own replacement.
#
# **THE PER-AXIS READINGS ARE THE CRAFTING PANEL'S REGISTER, deliberately not restated here.** That
# panel already renders every batch's amount beside its `tough: excellent` chips, for the band this
# party folds back into; this row answers *what is coming home and how much*, in a clipping strip that
# cannot afford a characteristic vector per pile. If piles of one material become common on a party,
# the fix is the batch's band NAME inside its term — never a sum.
const PARTY_PACK_CLAUSE_PREFIX := " · "
const PARTY_PACK_ENTRY_FORMAT := "%s %s"

# ---- A SHIPMENT'S OWN TWO ROWS (arc #527) --------------------------------------------------------
# A trade party's readout is the two questions a shipment raises and no others: WHO it is for, and
# WHAT it is carrying. It has no quarry, no floor, no delivery ETA and no trip bound — the mission
# carries no such levers — so every hunt-gated row stays gated and none of them is borrowed here.
#
# The destination is the sim's `expeditionDestinationName`, resolved at LAUNCH and carried, rendered
# verbatim. Its key twin `expeditionDestinationBand` is what the command addresses and NEVER appears.
const TRADE_DESTINATION_ROW := "Bound for"
# `Carrying: 26.2 / 30.0 · 6.0 hay · 4.0 hide · 1.2 bone` — the shipment beside the pack it fills,
# the HAY as its own term and the materials as ONE TERM PER MATERIAL, never summed
# (`_shipment_cargo_clause`). The cap is `expedition_carry_cap`, which resolves per MISSION, so this
# quotes the shipment pack rather than a hunt's provisions ceiling.
#
# **THE NUMBER BEFORE THE SLASH IS THE WHOLE PACK'S MASS** (`DetailFormat.shipment_cargo_mass` —
# 18 food + 6 hay at a fodder carry weight of 0.5 + 4 hide + 1.2 bone at a material carry weight of
# 1.0 is the 26.2 above), never the food term alone: the cap is what the sim weighs the three-account
# expression against, and the terms trailing it are the SPELLING of that mass, not a second cargo
# beside it.
#
# **FOOD IS THE ONLY ACCOUNT WITH NO TERM, because it is the one the mass is denominated in** — food
# counts as itself at weight 1, so the leading figure already reads as food-and-then-some. Every
# account carried at a weight of its own says so, which since issue #590 includes the hay.
const TRADE_CARGO_ROW := "Carrying"
# What the hay term is CALLED in that clause. "hay" is the player's word for it; the wire's key is
# `expedition_cargo_fodder` and the command's token is `fodder`, and neither reaches this label.
const TRADE_CARGO_FODDER_TERM := "hay"
const TRADE_CARGO_CAP_FORMAT := "%s: %s / %s%s"
const TRADE_CARGO_NO_CAP_FORMAT := "%s: %s%s"

# ---- Morale-trend arrow glyphs. Whether a trend reads as flat at all is `DetailFormat.MORALE_TREND_EPSILON`,
# which stays there — `DetailFormat.morale_is_concerning` tests it too.
const MORALE_TREND_FALLING_GLYPH := "▼"
const MORALE_TREND_RISING_GLYPH := "▲"

# ---- Morale-breakdown contribution labels this producer names. (The SIGN glyphs and the indent stay
# on `HudLayer` — `DetailFormat` renders indented sub-lines from them too.) A positive unrest
# contribution reads as "culture" (cohesion), negative as "unrest".
const MORALE_CONTRIB_LABEL_SETTLING := "settling"
const MORALE_CONTRIB_LABEL_CULTURE := "culture"
## The band's tile is on or beside fresh water: a purely positive contribution, never a morale cause.
const MORALE_CONTRIB_LABEL_FRESH_WATER := "fresh water"
# The cohesion row names its numbers on the row itself:
# `too many to hold together (182 in the band, holds 150)` -- the band's opening head-count and the
# ceiling it is held against. Past the ceiling some of them leave for another band.
## The leadership row's wording. `%s` is who leads: a chief's name, or `the elders` for a council.
const MORALE_CONTRIB_LEADERSHIP_MET_FORMAT := "%s orders are being met"
const MORALE_CONTRIB_LEADERSHIP_FAILING_FORMAT := "%s orders are falling short"
const MORALE_LEADER_COUNCIL_NAME := "the elders'"
const MORALE_LEADER_POSSESSIVE_SUFFIX := "'s"
const MORALE_LEADER_FALLBACK_NAME := "the leader's"
const MORALE_CONTRIB_COHESION_FORMAT := "%s (%d in the band, holds %d)"
# A positive `morale_culture` (within walking reach of the remembered belief place) reads as "close to
# its sacred ground"; a negative one reads `DetailFormat.MORALE_CAUSE_LABEL_CULTURE` ("far from its
# sacred ground"). No coordinates and no hop counts on screen: the Beliefs panel's [show ▸] finds the place.
const MORALE_CONTRIB_LABEL_ANCESTORS_NEAR := "close to its sacred ground"
# THE KIN RELAY (`belief_relay_hops`): a band tied to its belief place through kin says so on the
# culture row -- `close to its sacred ground through kin`, `far from its sacred ground, partly through
# kin`. 0 is direct (and also what a band with no anchor sends), 255 unreached: both keep the plain wording.
const BELIEF_RELAY_DIRECT := 0
const BELIEF_RELAY_UNREACHED := 255     # mirrors `sim_schema::BELIEF_RELAY_UNREACHED`
const MORALE_CONTRIB_NEAR_THROUGH_KIN := " through kin"
const MORALE_CONTRIB_FAR_THROUGH_KIN := ", partly through kin"

# --- Collaborators handed in by HudLayer (the SAME instances it holds) ---
# The snapshot herd list, for a raiding party's migrating target.
var _band_labor: HudBandLaborState = null
# The Food/Morale caret + popover cluster. `unit_summary_lines` clears its rows, registers the two
# disclosures as it emits them, and reads the caret state back onto the render context.
var _disclosures: DisclosureController = null
# --- The one retained HudLayer helper, injected as a Callable (see the class header) ---
# Reached through the typed adapter below rather than called raw: `Callable.call` returns `Variant`,
# which would push an untyped value into every consumer here.
var _herd_label_for_id_fn: Callable

# --- Owned state (moved off HudLayer) ---
# A PRIVATE HANDSHAKE BETWEEN TWO PRODUCERS IN THIS FILE, and nothing more: `_band_food_line` sets it
# when the band carries real food flow, and `unit_summary_lines` — its only reader — uses it to decide
# whether to register the Food row as a disclosure. The DETAIL FORMATTER never sees it (the caret is
# driven by the registered disclosure state, not by this flag), so it is deliberately NOT part of the
# render context that travels to `DetailFormat`.
var _food_flow_present: bool = false

## The ladder catalog (`FactionReadouts.ladder_rungs`), so the spoilage line names a store by the roster's
## own word. Empty Callable (a harness that builds the lines alone) reads as no catalog.
var _ladder_rungs_fn: Callable = Callable()

## The player faction's sedentarization entry (`FactionReadouts.faction_sedentarization`), which carries
## the books figures (#712). Empty Callable reads as no entry, so no Books line.
var _faction_books_fn: Callable = Callable()

func _init(band_labor: HudBandLaborState, disclosures: DisclosureController,
        herd_label_for_id: Callable, ladder_rungs: Callable = Callable(),
        faction_books: Callable = Callable()) -> void:
    _faction_books_fn = faction_books
    _ladder_rungs_fn = ladder_rungs
    _band_labor = band_labor
    _disclosures = disclosures
    _herd_label_for_id_fn = herd_label_for_id

## A friendlier label for a herd id. Retained on HudLayer, which resolves it from the roster, the
## current selection AND the snapshot herd list, and which also feeds the targeting banner and the
## command feed from it.
func _herd_label_for_id(herd_id: String) -> String:
    return String(_herd_label_for_id_fn.call(herd_id))

# ---- The two public producers ---------------------------------------------------------------------

## The band summary rows. **No row here restates what its host's own header already shows.** Both
## hosts name the band above the detail — the Band/City dock in its panel header, the Occupants card
## in the band's roster row — and the roster row also carries the band's SIZE, so neither the
## `Unit: <name>` row nor the `Size: <n>` row survives.
## Nor does it state the population: the band zone's People + Workforce bars carry that, and the
## Occupants-card drawer has no worker breakdown to show for a band that isn't ours anyway.
##
## `terrain_label` is the SELECTED TILE's biome name — the morale row's "it's the hex you're on"
## payload, and the only thing these producers ever asked the selection model for. Passed in so this
## module holds no selection coupling.
## `compact` is the SHORT band-zone tier saying **HEIGHT is what is scarce here, not width** — which is
## exactly the horizontal (T/B) dock, whose band zone is height-capped and CLIPS rather than scrolls
## while having a whole screen of width to spend. It is the row-level twin of
## `BandPanelController.build_band_zone`'s gate on `_build_food_outlook_block`, and it buys two rows:
##   * the Fodder row is MERGED onto the Food line as a hay clause rather than dropped — a hay stock
##     has no other home, and one wider line is exactly the trade this host wants to make.
## (It used to buy a second row by dropping the Trade row; that row is retired outright, arc #527.)
## Defaults false, so the drawer host and both harnesses are unaffected.
## `with_position` is the host saying whether it has somewhere ELSE to state the band's coordinates.
## The Band/City dock does — they are IDENTITY, so they live in its panel header beside the stage
## word (`BandCityPanel.set_header`), and repeating them as a vitals row cost that height-capped zone
## a row it could not spare. The Occupants-card drawer does NOT: it renders FOREIGN bands, whose
## position is nearly all we can honestly observe, and it has no header to carry it — so it keeps the
## row and this defaults true. **Deliberately its own parameter and NOT keyed off `compact`**, which
## is the band zone's HEIGHT TIER: the dock drops this row in every tier, tall or short.
## `terrain_rating` is the `TileHabitability` rating of the tile the BAND stands on, host-resolved
## (`HudBandLaborState.terrain_rating_at`) like `terrain_label`; "" = unknown. It decides whether the
## morale cause says "harsh" and whether the recovery line offers a move. Defaults unknown.
## `denial_view` is carried straight through to `expedition_summary_lines` — a party selected on the map
## renders through THIS entry point, so the drawer host answers the same query the dock's parties strip
## does. See that producer for why the answer is a parameter.
func unit_summary_lines(unit_data: Dictionary, terrain_label: String,
        ctx: DetailFormat.Context = null, compact: bool = false,
        with_position: bool = true, denial_view: Dictionary = {}, terrain_rating: String = "") -> Array[String]:
    # The tint context is an OUT-PARAMETER of this producer, not a member: the caller (each of the two
    # detail hosts) builds it and hands it straight to the formatter. Defaulted so the preview
    # harnesses can still ask for the lines alone.
    var context := ctx if ctx != null else DetailFormat.Context.new()
    if bool(unit_data.get("is_expedition", false)):
        return expedition_summary_lines(unit_data, context, denial_view)
    var lines: Array[String] = []
    # Disclosure carets + the tint context are rebuilt per render. Reset BOTH here, not inside
    # `_band_food_line` — a foreign band skips that call entirely (below), and a skipped Food row
    # must not inherit the previous render's caret or its food-turns tint.
    _disclosures.clear_rows()
    _food_flow_present = false
    context.food_turns = NAN
    # …and the fodder runway beside it, for the same reason and with the same reach: a band with no
    # fodder economy emits no Fodder row, and a stale runway from the last band rendered would tint a
    # row that is not there — or, worse, the next band's.
    context.fodder_turns = NAN
    # …and the standing bill's runway, for exactly the same reason: a band that owes no goods emits no
    # `Upkeep:` row, and last render's tint would colour a row that is not there — or the next band's.
    context.material_turns = NAN
    # Food, like Morale below, is our OWN bands' business only. A rival's cohort carries no
    # `turns_of_food`/`stores` on the wire, so rendering the row for one printed a FABRICATED
    # `Food 0 (∞)` in healthy green — the UI claiming we'd counted a larder we cannot see. A foreign
    # band shows only what we can honestly observe from outside: where it is (Position) and roughly
    # how many (its roster row's size).
    if HudConst.is_player_unit(unit_data):
        lines.append(_band_food_line(unit_data, context, compact))
        # The band came short of its meal: said on its own line, in DANGER, with the remedy — the
        # rate beside the larder is income against NEED now, but a band can beat its need on average
        # and still go hungry every turn when the meal is eaten before the take lands.
        if HudConst.is_player_unit(unit_data):
            var starving := DetailFormat.food_starving_line(unit_data)
            if starving != "":
                lines.append(starving)
        # Food the larder will lose uneaten, amber beside the food number, with the store that fixes it.
        # The per-class breakdown is the row's hover (`HudStorageVocab.SPOIL_HOVER_KEY`).
        var catalog: Array = _ladder_rungs_fn.call() if _ladder_rungs_fn.is_valid() else []
        var spoil := HudStorageVocab.spoil_lines(unit_data, catalog)
        if not spoil.is_empty():
            for spoil_line in spoil:
                lines.append(String(spoil_line))
            context.row_tooltips[HudStorageVocab.SPOIL_HOVER_KEY] = HudStorageVocab.spoil_tooltip(unit_data)
        # Category-aggregated food breakdown under Food: a click-to-open disclosure. `_band_food_line`
        # set `_food_flow_present` (a PRIVATE handshake between the two — the formatter never reads
        # it); `DisclosureController.register` stashes the rows for the popover and records the row so
        # the formatter draws the caret + clickable meta. The rows are NEVER appended here — inline
        # growth is what clipped the zone.
        # The books (#712): the people's granaries + routes against their room, the cause behind the
        # `Lost to miscount` row. Faction-wide, so read off the faction entry, not the band.
        var books: Dictionary = _faction_books_fn.call() if _faction_books_fn.is_valid() else {}
        var books_tip := HudBooksVocab.tooltip(books)
        context.books_over_room = HudBooksVocab.is_over_room(books)
        if HudBooksVocab.has_books(books):
            lines.append(HudBooksVocab.line(books))
            context.row_tooltips[HudBooksVocab.BOOKS_HOVER_KEY] = books_tip
        if _food_flow_present:
            _disclosures.register(HudDisclosureVocab.DETAIL_ROW_FOOD, HudDisclosureVocab.BREAKDOWN_KIND_FOOD, unit_data,
                _disclosures.food_breakdown_lines(unit_data))
            _disclosures.set_popover_tooltip(HudDisclosureVocab.BREAKDOWN_KIND_FOOD, unit_data,
                books_tip if DetailFormat.band_food_miscounted(unit_data) >= SourceForecast.FOOD_FLOW_MIN else "")
        # The band's fodder (hay) larder, beneath its food larder — **on every one of our bands**,
        # live where the band HAS stockpiled hay or OWES its pens one, dormant where it does not.
        # An always-present row is what makes the account discoverable before a player has one; the
        # gate that used to hide it now picks the form. See `DetailFormat.FODDER_DORMANT_ROW_FORMAT`.
        # **In the `compact` tier it is not a row at all**: `_band_food_line` has already carried the
        # stock as a clause on the Food line, because the SHORT tier's scarcity is HEIGHT and that
        # host has width to spend. That clause stays GATED — the tier trades this row for a stock,
        # and a dim `— fodder` clause states nothing the row it stands in does not. See
        # `BAND_FOOD_FODDER_CLAUSE_FORMAT`.
        if not compact:
            if DetailFormat.band_has_fodder_economy(unit_data):
                lines.append(_band_fodder_line(unit_data, context))
                # …and its two flows in the SAME click-to-open popover Food uses, registered rather
                # than appended for the identical reason: inline growth in a fixed-height zone is what
                # clipped the Band panel once already. A larder with neither flow above the floor
                # registers no disclosure at all — `register` declines an empty payload — so a caret
                # never promises rows that are not there.
                _disclosures.register(HudDisclosureVocab.DETAIL_ROW_FODDER,
                    HudDisclosureVocab.BREAKDOWN_KIND_FODDER, unit_data,
                    _disclosures.fodder_breakdown_lines(unit_data))
            else:
                # **NO DISCLOSURE IS REGISTERED HERE**, deliberately: there is no flow to put behind a
                # caret, so the row renders as a plain dim key with no clickable run at all. It does
                # carry its own row-scoped hover, filed on the context the way every other row's is.
                # The dim dash IS the state, so the dash itself stays the shared builder's bare one.
                context.row_tooltips[HudDisclosureVocab.DETAIL_ROW_FODDER] = \
                    DetailFormat.FODDER_DORMANT_HOVER_BAND
                lines.append(DetailFormat.fodder_dormant_row())
        # **THE STANDING MATERIAL BILL, BESIDE THE TWO LARDERS** (`docs/plan_standing_upkeep.md`
        # §2.7) — what this band's holdings swallow every turn in GOODS. A pen frays its fence; a
        # road washes out. It is the Fodder row beat for beat: one summary line naming the good in
        # the worst state, and the three terms that explain it — wanted, arriving, on the shelf —
        # in the click-to-open popover beneath, one block per good.
        #
        # **IT SURVIVES THE `compact` TIER, AND THE ROW IT SPENDS IS `Gear`'s.** The SHORT tier is
        # short of HEIGHT, so a row added there has to come from somewhere — and the row this slice
        # retired is exactly the one that tier had gained. Net zero rows in every tier, and the tier
        # keeps a fact rather than trading one away.
        #
        # ⛔ **NO DORMANT FORM, WHICH IS THE ONE PLACE IT DIVERGES FROM FODDER.** A band with no
        # fodder economy still gets a dim `Fodder: —` because there is a *"you could have this"*
        # story to tell — fodder is an account a herd can start to draw on. A band holding nothing
        # that eats a good has no such story: the bill is a CONSEQUENCE of what you have built, so
        # a row promising one before anything is built would be a readout for an economy the
        # player has not chosen to have. It renders no row at all.
        #
        # **AND NOTHING IS REGISTERED WHEN THERE IS NO BILL** — `register` declines an empty
        # payload, and a caret must never promise rows that are not there.
        if DetailFormat.band_has_material_upkeep(unit_data):
            lines.append(_band_material_upkeep_line(unit_data, context))
            _disclosures.register(HudDisclosureVocab.DETAIL_ROW_UPKEEP,
                HudDisclosureVocab.BREAKDOWN_KIND_UPKEEP, unit_data,
                _disclosures.material_upkeep_breakdown_lines(unit_data))
    # Morale is our own bands' business only (a non-player band's morale isn't ours
    # to see); morale drives productivity + migration (a harsh tile erodes it until
    # people begin leaving), while deaths stay starvation/cold-driven.
    if HudConst.is_player_unit(unit_data):
        # **BUILT, THEN REGISTERED, THEN APPENDED — in that order, because the merge needs all three.**
        # The SHORT tier joins Growth onto this line, and the clause carries Growth's own clickable
        # run, which does not exist until `register` has recorded its caret state. So the morale line
        # is held rather than appended, both disclosures are registered, and only then does the tier
        # decide whether this is one line or two.
        var morale_line := _band_morale_line(unit_data, terrain_label, context, compact, terrain_rating)
        # **NO `Output:` ROW.** Productivity ties visibly to morale, but the multiplier's CONSEQUENCE
        # is the work board: every rate the WORK zone shows is already scaled by it. So it renders as
        # an item of that zone's head (`BandPanelController._build_work_head`), under the same
        # below-full gate, and this height-capped column keeps the row.
        # Itemized morale breakdown: the SAME click-to-open disclosure as Food, in the same popover.
        # Only offered when there's actually a breakdown to show (a contribution above the epsilon, or
        # the concerning recovery line) — `register` declines an empty payload.
        _disclosures.register(HudDisclosureVocab.DETAIL_ROW_MORALE, HudDisclosureVocab.BREAKDOWN_KIND_MORALE, unit_data,
            _morale_breakdown_lines(unit_data, terrain_label, terrain_rating))
        # Growth: the birth path's parallel of the morale cluster above — a headline row plus the
        # SAME click-to-open disclosure, itemizing the three named fertility factors. The player
        # could already see both the inputs (Food, larder) and the effect (the People bar); this is
        # the attribution between them. Skipped entirely for a band the sim has published no reading
        # for — a rehydrated cohort has no fertility yet, and inventing a 0% growth row for it would
        # be the very "no data read as famine" mistake the sim guards against on its own side.
        var growth_line := _band_growth_line(unit_data, context)
        if growth_line != "":
            _disclosures.register(HudDisclosureVocab.DETAIL_ROW_GROWTH, HudDisclosureVocab.BREAKDOWN_KIND_GROWTH,
                unit_data, _fertility_breakdown_lines(unit_data))
        # THE TIER DECIDES: two rows, or one line carrying both. `compact` is the SHORT band-zone
        # tier — see `BAND_MORALE_GROWTH_CLAUSE_FORMAT` for why this pair and why a merge rather than
        # a drop. A band with no published growth reading merges nothing and keeps its bare Morale
        # row, in every tier.
        if compact:
            # The `compact` tier is short of HEIGHT, so Beliefs takes no row: a band taking an
            # ancestors pull wears the violet mark as a clause on this line, and the line's hover
            # carries the full sentence. With no pull it adds nothing.
            morale_line += _band_beliefs_compact_clause(unit_data, context)
            morale_line += _culture_pressure_compact_clause(unit_data)
        if compact and growth_line != "":
            lines.append(morale_line + _band_growth_clause(unit_data, context))
        else:
            lines.append(morale_line)
            # Beliefs sits directly beneath Morale as an ordinary key/value row.
            if not compact:
                var beliefs_line := _band_beliefs_line(unit_data, context)
                if beliefs_line != "":
                    lines.append(beliefs_line)
                    _disclosures.register(HudDisclosureVocab.DETAIL_ROW_BELIEFS,
                        HudDisclosureVocab.BREAKDOWN_KIND_BELIEFS, unit_data, _beliefs_place_lines(unit_data))
                    lines.append_array(_culture_pressure_lines(unit_data))
            if growth_line != "":
                lines.append(growth_line)
    if with_position:
        var pos_array: Array = Array(unit_data.get("pos", []))
        if pos_array.size() == 2:
            lines.append("Position: (%d, %d)" % [int(pos_array[0]), int(pos_array[1])])
    # Per-source labor is now shown by the allocation panel (a real −/+ control set),
    # not as drawer text; the old single-task harvest/scout summaries are retired.
    #
    # **THE `Stockpile: radius N` / `Available: …` ROWS ARE GONE** (issue #381). They read as the
    # band's own reachable stores and were nothing of the kind: `accessible_stockpile_state`
    # (`core_sim/src/snapshot/population.rs`) returns the WHOLE faction stockpile, gated only on the
    # band sitting within `stockpile_access_radius` of the faction's START position — a half-built
    # proximity idea whose shipped radius is 0, so the rows showed for a band that had not left the
    # start hex and vanished the moment it moved. Beside the (since-retired) Trade row on the same
    # panel they printed the same faction number twice, one wearing a meaningless `radius 0`.
    # The carets this render registered are the LAST thing the context needs; read them back here so
    # every caller gets a fully-filled context by simply passing it in.
    context.disclosures = _disclosures.state()
    return lines

## Drawer readout for a selected expedition (docs/plan_exploration_and_sites.md §2 / §2b):
## **THE PARTY'S PACK, PER BATCH** — ` · 2.4 hide · 1.1 hide`, or `""` when it carries none, which is
## every scouting party that has walked past nothing worth skinning. The empty answer is what keeps
## the `Carried:` row byte-identical for the parties this does not concern.
##
## **ONE TERM PER BATCH, NEVER MERGED BY MATERIAL** — see `PARTY_PACK_ENTRY_FORMAT` for why two piles
## of `hide` are two terms and what would be lost by adding them. The reader's cue that they are
## piles rather than an accounting error is the same ` · ` this HUD spends on separating accounts
## everywhere else.
##
## **THE BATCH KEYS ARE THE CRAFTING PANEL'S OWN** (`HudCraftingVocab`), read rather than re-declared:
## one vocabulary for one wire shape is what stops a party's pack and the band's rail naming the same
## pile two ways. The amount likewise wears `BATCH_AMOUNT_FORMAT`, so a pile reads the same to one
## decimal wherever it is quoted.
##
## A batch naming no material is dropped: an id is what a term is FOR, and a nameless amount could
## only be rendered as the summed scalar this arc exists to refuse.
func _party_pack_clause(unit_data: Dictionary) -> String:
    var terms: Array[String] = []
    for batch_variant in unit_data.get(HudCraftingVocab.BAND_MATERIAL_BATCHES_KEY, []):
        if not (batch_variant is Dictionary):
            continue
        var batch: Dictionary = batch_variant
        var material_id := String(batch.get(HudCraftingVocab.BATCH_MATERIAL_ID_KEY, "")).strip_edges()
        var amount := float(batch.get(HudCraftingVocab.BATCH_AMOUNT_KEY, 0.0))
        if material_id == "" or not SourceForecast.has_component(amount):
            continue
        terms.append(PARTY_PACK_ENTRY_FORMAT % [
            HudCraftingVocab.BATCH_AMOUNT_FORMAT % amount, material_id])
    if terms.is_empty():
        return ""
    return PARTY_PACK_CLAUSE_PREFIX + PARTY_PACK_CLAUSE_PREFIX.join(terms)

## mission, humanized phase, party size, and carried food (from stores/turnsOfFood). A denial
## raid also lists the target herd it follows. Expeditions have no labor in v1, so
## this replaces the band's labor/morale rows entirely.
## Like the band + herd drawers, it carries NO identity row: an expedition rides the same
## roster path as a band, so its roster row (`_build_band_row`) already shows the very
## `id` the old `Unit:` line printed — nothing is lost with it (unlike the herd's fauna id, which
## had to move INTO the row). `Phase` deliberately keeps their WORDS here: the compact
## Active-expeditions row is where the glyph vocabulary belongs; this block IS the disclosure.
##
## **`denial_view` IS THE HOST'S ANSWER TO A QUERY, NOT A LOOKUP THIS PRODUCER MAKES.** The `Collapse:`
## row's forecast left the snapshot and became a request/response on the command socket, and asking
## needs a request id, a staleness rule and a re-render when the answer lands — controller business.
## So the host that renders the strip (`BandPanelController`, which holds the `ForecastQuery` and
## re-renders on `answered`) composes the question and passes `ForecastQuery.view()` down. Defaulted to
## `{}` for the OTHER host and for the preview harnesses: a caller with no seam to ask through renders
## no collapse row at all, rather than a pending placeholder it will never resolve.
func expedition_summary_lines(unit_data: Dictionary, ctx: DetailFormat.Context = null,
        denial_view: Dictionary = {}) -> Array[String]:
    # Same out-parameter contract as `unit_summary_lines`: the Carried/Provisions rows tint by the
    # party's own food runway, which is stashed on the context below. Defaulted for the harnesses.
    var context := ctx if ctx != null else DetailFormat.Context.new()
    var lines: Array[String] = []
    var mission := String(unit_data.get("expedition_mission", ""))
    # **A DENIAL RAID** (`docs/plan_denial_raid.md`) has a target herd, a party and a pack, so it gets
    # the Target and Carried rows; it has NO floor and NO delivery ETA, and what it shows instead is
    # its COLLAPSE VERDICT.
    var is_raid := mission == HudExpeditionVocab.EXPEDITION_MISSION_DENY
    # The party's OWN target, resolved once: the `Target:` row's live position and the denial verdict's
    # own lookup are the same herd, so they must not be looked up twice.
    var target_herd: Dictionary = _band_labor.expedition_target_herd(unit_data) if is_raid else {}
    lines.append("Mission: %s" % DetailFormat.party_mission_label(unit_data,
        _band_labor.sighted_army_name(int(unit_data.get(HudExpeditionVocab.PARTY_FOLLOW_KEY, 0)))))
    # **A SHIPMENT'S ROWS ARE ITS OWN, AND IT BORROWS NONE OF THE RAID'S** (arc #527). It has no
    # quarry — the mission carries no such lever — so the raid branches below stay closed to it and it answers the two questions a shipment raises:
    # who it is for, and what is in the packs. Returned early rather than woven in, because the
    # Provisions row beneath the raid branches would restate a pack this party states properly.
    if mission == HudExpeditionVocab.EXPEDITION_MISSION_TRADE:
        return _shipment_summary_lines(unit_data, context, lines)
    # **A STATIONED PARTY STATES NO FOOD AND NO PACK** (issue #774): the home band feeds it, so a
    # `Provisions:` row would print a 999-turn runway for a larder the party does not have.
    if mission == HudExpeditionVocab.EXPEDITION_MISSION_STATION:
        return _station_summary_lines(unit_data, lines)
    if is_raid:
        # The migratory herd it follows (species label from the fauna_id, falling back to the id).
        # A raid's target MIGRATES and is often NOT the herd on the tile the player is looking at, so
        # when the target is still in the telemetry with a live position we append it — the player can
        # then tell "my party is bound to a boar at (68, 30)" from a healthy boar nearby. When the
        # target is absent (lost/replaced), the row stays just the species/id.
        var herd_id := String(unit_data.get("expedition_target_herd", "")).strip_edges()
        if herd_id != "":
            var target_line := "Target: %s" % _herd_label_for_id(herd_id)
            if not target_herd.is_empty():
                var tx := int(target_herd.get("x", -1))
                var ty := int(target_herd.get("y", -1))
                if tx >= 0 and ty >= 0:
                    target_line += " (%d, %d)" % [tx, ty]
            lines.append(target_line)
    var phase := String(unit_data.get("expedition_phase", "")).strip_edges()
    if phase != "":
        lines.append("Phase: %s" % HudFormat.expedition_phase_label(phase,
            String(unit_data.get("expedition_mission", ""))))
    # NO `Party` row: it printed `unit_data["size"]` — the exact field the roster row already shows as
    # its size meta (`Hunters 1 … 5`), so it was the band `Size` restatement under another name.
    # Food it carries — larder-drawn provisions for a scout, the raided haul for a denial party —
    # turns from turnsOfFood. Reuse the food-turns tint context, read back by the formatter.
    var turns: float = float(unit_data.get("turns_of_food", BandFoodStatus.UNLIMITED_TURNS))
    context.food_turns = turns
    var carried := 0
    var stores_variant: Variant = unit_data.get("stores", {})
    if stores_variant is Dictionary:
        if is_raid:
            # A raiding party lives off its own kills; its store item key isn't fixed, so total it.
            for qty in (stores_variant as Dictionary).values():
                carried += int(round(float(qty)))
        else:
            carried = int(round(float((stores_variant as Dictionary).get(HudConst.STORE_ITEM_PROVISIONS, 0.0))))
    # The pack's MATERIALS, composed before the branch because both `Carried:` spellings take it.
    var pack := _party_pack_clause(unit_data)
    if is_raid:
        # Carried X / cap + a FULL badge at the carry ceiling (the party heads home when full).
        # **A DENIAL PARTY SHOWS THIS ROW AND IT READS NEAR-EMPTY, WHICH IS THE POINT** — it banks
        # whatever it can haul on the way home, a rounding error against what it killed. Suppressing
        # it would hide the mission's own cost.
        var cap := int(round(float(unit_data.get("expedition_carry_cap", 0.0))))
        if cap > 0:
            var full_badge := "  %s" % HUNT_FULL_BADGE if carried >= cap else ""
            lines.append("Carried: %d / %d  (%s)%s%s" % [carried, cap, DetailFormat.food_turns_text(turns), pack, full_badge])
        else:
            lines.append("Carried: %d  (%s)%s" % [carried, DetailFormat.food_turns_text(turns), pack])
        # **THE DENIAL PARTY'S OWN READOUT.** Its verdict is whether the herd goes past the point of
        # no return, so the HOST asks the forecast query on this party's behalf and hands the answer
        # in (see the parameter's note).
        var collapse_line := DetailFormat.expedition_collapse_line(
            unit_data, target_herd, denial_view)
        if collapse_line != "":
            lines.append(collapse_line)
    if not is_raid:
        # **A SCOUT CARRIES THE CLAUSE TOO**, and it is not decoration: a scouting party that walks
        # over a kill banks its materials exactly as a raid does, and the mission it was sent on is no
        # reason to hide what is in its pack.
        lines.append("Provisions: %d  (%s)%s" % [carried, DetailFormat.food_turns_text(turns), pack])
    var pos_array: Array = Array(unit_data.get("pos", []))
    if pos_array.size() == 2:
        lines.append("Position: (%d, %d)" % [int(pos_array[0]), int(pos_array[1])])
    return lines

## **A STATIONED PARTY'S ROWS** (issue #774) — `Mission` (already appended by the caller), the host it
## is posted with, the phase and where it stands. No `Provisions` / `Carried` row: it eats from its
## home band's food and carries nothing. The host is named through the roster's label path, never the
## `BandId`; a host nothing can name renders no row.
func _station_summary_lines(unit_data: Dictionary, lines: Array[String]) -> Array[String]:
    var host := HudFormat.expedition_destination_label(unit_data, _band_labor.host_label_for_id)
    if host != "":
        lines.append("%s: %s" % [HudExpeditionVocab.STATION_HOST_ROW, host])
    var phase := String(unit_data.get("expedition_phase", "")).strip_edges()
    if phase != "":
        lines.append("Phase: %s" % HudFormat.expedition_phase_label(phase,
            String(unit_data.get("expedition_mission", ""))))
    var pos_array: Array = Array(unit_data.get("pos", []))
    if pos_array.size() == 2:
        lines.append("Position: (%d, %d)" % [int(pos_array[0]), int(pos_array[1])])
    return lines

## **A TRADE PARTY'S ROWS** (arc #527) — `Mission` (already appended by the caller), who it is bound
## for, the phase it is in, and the shipment beside the pack it fills. Four lines at most, which is
## inside the parties strip's own budget: the seven-line worst case is a HUNT party's, and a shipment
## has none of the three rows that make that case (Orders, Next delivery, the trip bound).
##
## **THE DESTINATION IS THE SIM'S DISPLAY TWIN, RENDERED VERBATIM.** `expedition_destination_band` is
## the key the command addresses and never appears on screen; the NAME was resolved at launch and
## rides the mission because a party outlives its destination's presence in the viewer's world.
func _shipment_summary_lines(unit_data: Dictionary, context: DetailFormat.Context,
        lines: Array[String]) -> Array[String]:
    # **ONE RESOLUTION FOR THE DESTINATION'S NAME, SHARED WITH THE PARTIES ROW AND THE PICKER.** The
    # sim's published name when there is one — and there is not, today, because bands have no names
    # and the sim declines to guess — else this client's own label for that band, joined on
    # `expedition_destination_band`. A destination neither tier can name renders NO ROW, rather than
    # the raw `BandId`, which is the key the command addresses and never a label.
    var destination := HudFormat.expedition_destination_label(unit_data,
        _band_labor.band_label_for_id)
    if destination != "":
        lines.append("%s: %s" % [TRADE_DESTINATION_ROW, destination])
    var phase := String(unit_data.get("expedition_phase", "")).strip_edges()
    if phase != "":
        lines.append("Phase: %s" % HudFormat.expedition_phase_label(phase,
            String(unit_data.get("expedition_mission", ""))))
    # The party's own runway still tints the cargo row, the `Carried:` contract: a shipment eats out
    # of its provisions on the road exactly as a scout does, and the walk is where a haul's cost lives.
    context.food_turns = float(unit_data.get("turns_of_food", BandFoodStatus.UNLIMITED_TURNS))
    # **THE NUMERATOR IS THE PACK'S MASS, NOT ITS FOOD** — `expedition_carry_cap` is what the sim
    # checks `food + fodder_carry_weight × fodder + material_carry_weight × Σ materials` against
    # (THREE terms since the hay account, issue #590), so putting the food alone over it renders a
    # full pack as a near-empty one; dropping the hay term under-prices every manifest with a bale
    # in it. `DetailFormat.shipment_cargo_mass` is the compose sheet's own meter expression, shared
    # so the pre-launch price and the in-flight report answer for one pack.
    var cargo_mass := DetailFormat.shipment_cargo_mass(unit_data)
    var cargo := _shipment_cargo_clause(unit_data)
    var cap := float(unit_data.get("expedition_carry_cap", 0.0))
    if cap > 0.0:
        lines.append(TRADE_CARGO_CAP_FORMAT % [TRADE_CARGO_ROW,
            HudCraftingVocab.BATCH_AMOUNT_FORMAT % cargo_mass,
            HudCraftingVocab.BATCH_AMOUNT_FORMAT % cap, cargo])
    else:
        lines.append(TRADE_CARGO_NO_CAP_FORMAT % [TRADE_CARGO_ROW,
            HudCraftingVocab.BATCH_AMOUNT_FORMAT % cargo_mass, cargo])
    var pos_array: Array = Array(unit_data.get("pos", []))
    if pos_array.size() == 2:
        lines.append("Position: (%d, %d)" % [int(pos_array[0]), int(pos_array[1])])
    return lines

## **THE SHIPMENT'S HAY AND MATERIALS, ONE TERM EACH AND NEVER SUMMED** — ` · 6.0 hay · 4.0 hide ·
## 1.2 bone`, `""` when the shipment is food alone. `expedition_cargo_fodder` is the party's hay
## account and `expedition_cargo_materials` the wire's per-material total across the batches it holds
## (its `MaterialPayoff` rows), so this reads both as they arrive; adding hide to bone — or hay to
## either — would be the retired trade axis rebuilt under a new name.
##
## **THE HAY TERM LEADS**, matching the compose sheet's row order (food, hay, then the material
## piles), so a shipment reads the same before it leaves as it does on the road. It is omitted
## entirely below `FODDER_FLOW_MIN`: **empty means NO TERM, never `0.0 hay`**, the rule every
## material row already keeps.
##
## **IT IS NOT `_party_pack_clause`.** That one reads `material_batches`, the party's OWN pack — what
## a scout skinned on the road, and what a trade party's escort is carrying for itself — and a
## shipment is the cargo store beside it. Rendering one for the other would let a hungry escort's
## kit read as goods bound for another people.
func _shipment_cargo_clause(unit_data: Dictionary) -> String:
    var terms: Array[String] = []
    var fodder := DetailFormat.shipment_cargo_fodder(unit_data)
    if fodder >= SourceForecast.FODDER_FLOW_MIN:
        # Fodder's own one-decimal rendering, never the materials' — hay runs on a ~25x coarser scale
        # than food, and `format_fodder` is the single renderer every hay figure in this HUD goes
        # through so a shipment's bales read as the same quantity the larder rows quote.
        terms.append(PARTY_PACK_ENTRY_FORMAT % [
            SourceForecast.format_fodder(fodder), TRADE_CARGO_FODDER_TERM])
    for row_variant in unit_data.get("expedition_cargo_materials", []):
        if not (row_variant is Dictionary):
            continue
        var row: Dictionary = row_variant
        var material_id := String(row.get(HudCraftingVocab.BATCH_MATERIAL_ID_KEY, "")).strip_edges()
        var amount := float(row.get(HudCraftingVocab.BATCH_AMOUNT_KEY, 0.0))
        if material_id == "" or not SourceForecast.has_component(amount):
            continue
        terms.append(PARTY_PACK_ENTRY_FORMAT % [
            HudCraftingVocab.BATCH_AMOUNT_FORMAT % amount, material_id])
    if terms.is_empty():
        return ""
    return PARTY_PACK_CLAUSE_PREFIX + PARTY_PACK_CLAUSE_PREFIX.join(terms)

# ---- The band rows `unit_summary_lines` assembles -------------------------------------------------

## **THE `has fodder OR owes a bill` TEST NOW LIVES ON `DetailFormat.band_has_fodder_economy`.** It
## moved there when the faction page's own `Fodder:` row started asking it — the rollup is a static
## layer and cannot reach a producer's private — and a second copy of the test is how two surfaces
## come to disagree about when a larder exists. Every reader here calls it by that name.

## Is this band's fodder larder DRAINING — the slow trap, stated as a comparison.
## **Its ONE reader is the `compact` tier's merged clause**, which is the only host with no room to
## state the pair it is a verdict about: that tier trades the whole Fodder row for a stock clause on
## the Food line, so the tint is all it can say about a larder the band's Fields are not keeping up.
##
## **THE FULL ROW NO LONGER ASKS.** Its `need` clause and that clause's amber are retired with the
## rates themselves — the runway says the larder is draining, under the same thresholds the Food row
## uses — so this is not a second opinion about the standalone row's severity any more.
##
## ⛔ **THE VERDICT IS `DetailFormat.band_net_fodder` NEGATED, NEVER `need − income` RECOMPUTED HERE.**
## That subtraction omits the LOCAL crossings the net counts, and a camp a neighbour tops up every
## turn — need 6.0, harvest 5.0, 2.0 arriving over the local exchange — has a RISING larder. Its
## `Fodder:` caret is calm on the net, and this clause used to take the amber anyway: one panel saying
## two things about one larder, which is the disagreement `band_net_fodder` exists to end. The amber
## marks a bill the band cannot pay, and a band a neighbour feeds can pay it. **Local crossings only,
## never route** — that is `band_net_fodder`'s own rule, and riding it is how this stays on it.
##
## **STRICTLY WORSE THAN THE FLOW FLOOR**, so a band whose hay exactly balances does not flicker amber
## on float noise, and a band owing nothing at all is never warned — the `fodder_need` gate above,
## which is about whether there is a bill rather than about how the larder is moving.
func _band_fodder_falls_short(unit_data: Dictionary) -> bool:
    var need := float(unit_data.get("fodder_need", 0.0))
    if need < SourceForecast.FODDER_FLOW_MIN:
        return false
    return -DetailFormat.band_net_fodder(unit_data) >= SourceForecast.FODDER_FLOW_MIN

## The band's fodder larder as the Food row's twin: the STOCK and the RUNWAY, and nothing else. The
## two flows that move it are the disclosure `unit_summary_lines` registers on this row — see
## `BAND_FODDER_ROW_FORMAT` for why they are not on it.
##
## Stashes the runway on the render context so `DetailFormat._value_hex` tints the value by the shared
## runway thresholds, the same handshake `_band_food_line` makes one row above.
func _band_fodder_line(unit_data: Dictionary, ctx: DetailFormat.Context) -> String:
    var turns := float(unit_data.get("turns_of_fodder", BandFoodStatus.UNLIMITED_TURNS))
    ctx.fodder_turns = turns
    # An unlimited runway over a bill of nothing is a store no herd draws on: no tamed or penned herd
    # the band keeps eats fodder. (An unlimited runway under a bill is a store that out-grows its herds.)
    var eaten := float(unit_data.get("fodder_need", 0.0)) >= SourceForecast.FODDER_FLOW_MIN
    var runway_text := BAND_FODDER_NO_HERDS_TEXT \
        if not BandFoodStatus.is_limited(turns) and not eaten else DetailFormat.food_turns_text(turns)
    return BAND_FODDER_ROW_FORMAT % [
        SourceForecast.format_fodder(DetailFormat.band_fodder_store(unit_data)),
        runway_text]

## The band's standing material bill as the Fodder row's twin: the STOCK and the RUNWAY of the good in
## the WORST state, and nothing else. The per-good detail is the disclosure `unit_summary_lines`
## registers on this row — see `BAND_MATERIAL_UPKEEP_ROW_FORMAT` for why the row names one good.
##
## Stashes the runway on the render context so `DetailFormat._value_hex` tints the value by the shared
## runway thresholds, the same handshake `_band_food_line` and `_band_fodder_line` make above.
##
## **THE CALLER HAS ALREADY ASKED WHETHER THERE IS A BILL** (`band_has_material_upkeep`), which is why
## this reads the worst row without a fallback: an empty answer here would be a row about nothing, and
## the gate is what stops it being drawn at all.
func _band_material_upkeep_line(unit_data: Dictionary, ctx: DetailFormat.Context) -> String:
    var worst := DetailFormat.band_material_worst(unit_data)
    var turns := float(worst.get(DetailFormat.MATERIAL_BILL_RUNWAY_KEY,
        BandFoodStatus.UNLIMITED_TURNS))
    ctx.material_turns = turns
    return BAND_MATERIAL_UPKEEP_ROW_FORMAT % [
        BAND_MATERIAL_TERM_FORMAT % [
            DetailFormat.format_trimmed(float(worst.get(DetailFormat.MATERIAL_BILL_STORE_KEY, 0.0)),
                HudWorkVocab.RUNG_TRACK_MATERIAL_DECIMALS),
            String(worst.get(SourceForecast.MATERIAL_PAYOFF_ID_KEY, ""))],
        DetailFormat.food_turns_text(turns)]

## Selection-panel band food row: "Food  <provisions>  (<turns>)" — provisions from
## the band's larder stores, turns from `turns_of_food` (∞ when not food-limited).
## Stashes the turns on the render context so `DetailFormat.detail_bbcode` can
## tint the value by the shared warn/critical thresholds.
## `merge_fodder` is the `compact` host asking for the fodder stock to ride this line instead of
## taking a row of its own — see `BAND_FOOD_FODDER_CLAUSE_FORMAT`.
func _band_food_line(unit_data: Dictionary, ctx: DetailFormat.Context, merge_fodder: bool = false) -> String:
    var turns: float = float(unit_data.get("turns_of_food", BandFoodStatus.UNLIMITED_TURNS))
    ctx.food_turns = turns
    var provisions := 0
    var stores_variant: Variant = unit_data.get("stores", {})
    if stores_variant is Dictionary:
        provisions = int(round(float((stores_variant as Dictionary).get(HudConst.STORE_ITEM_PROVISIONS, 0.0))))
    var line := "Food: %d  (%s)" % [provisions, DetailFormat.food_turns_text(turns)]
    # For player bands with real flow, append the net per-turn rate (sign-tinted, inline) and mark
    # the Food label a clickable disclosure. `_food_flow_present` is read ONLY by
    # `unit_summary_lines`, which decides whether to register that disclosure — the formatter never
    # sees it. An enemy band shows the bare larder line, exactly as before.
    _food_flow_present = false
    if HudConst.is_player_unit(unit_data) and DetailFormat.band_has_food_flow(unit_data):
        # The headline "/turn" is the band's OWN steady net (`DetailFormat.band_net_food`) — income
        # (Gathered + Hunted, the realized average, so it does not swing turn-to-turn) minus what the
        # people eat and what raids take. The `⇄` transfer rows are itemized below a divider and are
        # NOT summed in: pooling is lumpy and would read as income the camp does not earn.
        var net := DetailFormat.band_net_food(unit_data)
        var net_hex := HudStyle.HEALTHY_HEX if net >= 0.0 else HudStyle.DANGER_HEX
        line += " · [color=#%s]%s[/color]" % [net_hex, SourceForecast.format_yield(net)]
        _food_flow_present = true
    # The hay larder, on this line rather than beneath it, for the height-scarce host only. The gate
    # is the same one the standalone row uses, so a band with no fodder economy renders no clause —
    # and so is the WARN, which is the only thing this tier has room to say about a bill the band's
    # Fields are not covering (see `BAND_FOOD_FODDER_CLAUSE_FORMAT`).
    if merge_fodder and DetailFormat.band_has_fodder_economy(unit_data):
        var fodder_hex := HudStyle.WARN_HEX if _band_fodder_falls_short(unit_data) else HudStyle.INK_DIM_HEX
        line += BAND_FOOD_FODDER_CLAUSE_FORMAT % [
            fodder_hex, SourceForecast.format_fodder(float(unit_data.get("fodder_store", 0.0)))]
    return line

## **`_band_kit_line` AND `BAND_KIT_ROW_MAX_ENTRIES` ARE RETIRED** with the `Gear` row itself — see
## the vocabulary block at the top of this file for why the row went and what replaced it. The 22px
## `Zone_band` overflow the entry budget was measured against retires with them: no row here grows
## per item any more.

## Selection-panel band morale row: "Morale: 41% ▼ — harsh terrain (Karst Cavern Mouth)".
## Morale, its per-turn trend, and the dominant cause come from the snapshot cohort dict
## (decoded in `native/src/lib.rs population_to_dict`). A falling trend appends the named
## cause; Terrain names the band's tile (the "it's the hex you're on" payload — `terrain_label`,
## already stripped by the caller). A rehydrated save reports delta 0 / cause None for one turn, so
## the row degrades to a bare percentage.
## Stashes morale on the render context so `DetailFormat.detail_bbcode` tints the value.
func _band_morale_line(unit_data: Dictionary, terrain_label: String, ctx: DetailFormat.Context,
        compact: bool = false, terrain_rating: String = "") -> String:
    var morale: float = float(unit_data.get("morale", 1.0))
    ctx.morale = morale
    var text := "Morale: %d%%" % int(round(morale * 100.0))
    var delta: float = float(unit_data.get("morale_delta", 0.0))
    if delta <= -DetailFormat.MORALE_TREND_EPSILON:
        text += " %s" % MORALE_TREND_FALLING_GLYPH
        # Name the cause only when morale is actually concerning — a healthy band
        # drifting slowly (nearly every tile bleeds a little today) shouldn't be
        # branded "harsh climate/terrain". Below the warn threshold, spell it out.
        #
        # **NOT IN THE `compact` TIER, where the Growth clause shares this line.** The cause is the
        # longest run this row can carry (`harsh terrain (Karst Cavern Mouth)`), the label is
        # `AUTOWRAP_WORD`, and a merged line that wraps costs back the very row the merge bought — a
        # fix that measures as no fix, with nothing failing. The trend GLYPH stays, so the row still
        # says morale is falling; the cause is recoverable from the disclosure popover this row's
        # caret opens, which is what makes it the clause that yields rather than the merge.
        if morale < BandFoodStatus.warn_morale() and not compact:
            var cause := int(unit_data.get("morale_cause", DetailFormat.MORALE_CAUSE_NONE))
            var cause_label := DetailFormat.morale_cause_label(cause, terrain_rating)
            if cause_label != "":
                if cause == DetailFormat.MORALE_CAUSE_TERRAIN and terrain_label != "":
                    cause_label = "%s (%s)" % [cause_label, terrain_label]
                text += " — %s" % cause_label
    elif delta >= DetailFormat.MORALE_TREND_EPSILON:
        text += " %s" % MORALE_TREND_RISING_GLYPH
    return text

## The band's belief reading: `{terms, pulling, pull_sentence}`, or `{}` when it publishes no culture
## layer (no row, never a fabricated zero). `terms` is `devout · traditional`; `pulling` is
## whether the ancestors pull either axis this turn; `pull_sentence` is the hover's pull half.
func _belief_reading(unit_data: Dictionary) -> Dictionary:
    var traits: Array = _culture_vector(unit_data, BAND_CULTURE_TRAITS_KEY)
    if traits.is_empty():
        return {}
    var devout := float(traits[CULTURE_AXIS_SECULAR_DEVOUT])
    var traditional := float(traits[CULTURE_AXIS_TRADITIONALIST_REVISIONIST])
    # The row states the WORDS only (the figures do not fit the narrow drawer's value column on one
    # line); the figures lead the hover.
    var terms := _devout_word(devout) + BELIEFS_TERM_SEPARATOR + _traditional_word(traditional)
    var values: String = BELIEFS_VALUES_FORMAT % [
        _devout_word(devout), absf(devout), _traditional_word(traditional), absf(traditional)]
    values = values.substr(0, 1).to_upper() + values.substr(1)
    var pull: Array = _culture_vector(unit_data, BAND_CULTURE_PULL_KEY)
    var pull_devout := 0.0
    var pull_traditional := 0.0
    if not pull.is_empty():
        pull_devout = float(pull[CULTURE_AXIS_SECULAR_DEVOUT])
        pull_traditional = float(pull[CULTURE_AXIS_TRADITIONALIST_REVISIONIST])
    var at_risk := bool(unit_data.get(HudDisclosureVocab.BELIEFS_BREAK_AWAY_KEY, false))
    var pulling := absf(pull_devout) > BELIEFS_PULL_EPSILON or absf(pull_traditional) > BELIEFS_PULL_EPSILON
    var sentence := ""
    if pulling:
        sentence = BELIEFS_PULL_TOOLTIP_FORMAT % [
            _devout_word(pull_devout), _traditional_word(pull_traditional)]
    return {"terms": terms, "values": values, "pulling": pulling, "pull_sentence": sentence,
        "at_risk": at_risk, "drift": _drift_reading(unit_data)}

func _belief_mark() -> String:
    return BELIEFS_ANCESTORS_MARK_FORMAT % [
        HudStyle.BELIEF.to_html(false), BandOverlayRenderer.ANCESTORS_GLYPH]

## The amber `may break away` words (#702): the sim's own verdict, in the warning ink.
func _break_away_clause() -> String:
    return "[color=#%s]%s[/color]" % [HudStyle.WARN_HEX, HudDisclosureVocab.BELIEFS_BREAK_AWAY_CLAUSE]

## The Beliefs hover, the ONE sentence both tiers register: the values, then the pull sentence (or the
## untied invitation), then the break-away warning when the flag is up.
func _beliefs_hover(reading: Dictionary) -> String:
    var text := String(reading["values"]) + " "
    if bool(reading["pulling"]):
        text += String(reading["pull_sentence"])
    else:
        text += BELIEFS_UNTIED_TOOLTIP
    var drift: Dictionary = reading["drift"]
    if not drift.is_empty():
        text += " " + String(drift["sentence"])
    if bool(reading["at_risk"]):
        text += " " + HudDisclosureVocab.BELIEFS_BREAK_AWAY_TOOLTIP
    return text

## `Beliefs: devout · traditional · may break away ⚱` — an ordinary key/value row beneath Morale, the
## amber clause only while the sim says the band is at risk of breaking away, the mark only while the
## band takes an ancestors pull. Registers its hover on the render context under `DETAIL_ROW_BELIEFS`.
## `""` when the band publishes no culture layer.
func _band_beliefs_line(unit_data: Dictionary, ctx: DetailFormat.Context) -> String:
    var reading := _belief_reading(unit_data)
    if reading.is_empty():
        return ""
    var value := String(reading["terms"])
    if bool(reading["at_risk"]):
        value += BELIEFS_TERM_SEPARATOR + _break_away_clause()
    if bool(reading["pulling"]):
        value += _belief_mark()
    if not (reading["drift"] as Dictionary).is_empty():
        value += _drift_mark()
    ctx.row_tooltips[HudDisclosureVocab.DETAIL_ROW_BELIEFS] = _beliefs_hover(reading)
    return HudDisclosureVocab.DETAIL_ROW_BELIEFS + DetailFormat.DETAIL_KV_SEPARATOR + value

## The Beliefs pull-down: the band's SACRED GROUND with its strength bar, one line on how it holds the band,
## then the stronger places of the player's other bands (who, bar, where, what to do). Facts the sim
## published only: walking reach is never computed here; the distance and bearing are plain geometry.
func _beliefs_place_lines(unit_data: Dictionary) -> Array[String]:
    var lines: Array[String] = []
    var indent := DetailFormat.MORALE_BREAKDOWN_INDENT
    var has_place := bool(unit_data.get(HudDisclosureVocab.BELIEFS_PLACE_ANCHOR_KEY, false))
    var own_dead := 0
    if has_place:
        own_dead = _place_dead(unit_data)
        lines.append(indent + HudDisclosureVocab.BELIEFS_PLACE_OWN_FORMAT % [
            DetailFormat.sacred_ground_bar(float(unit_data.get(HudDisclosureVocab.BELIEFS_PLACE_WEIGHT_KEY, 0.0))),
            _show_link(_place_tile(unit_data), unit_data)])
        var hops := int(unit_data.get(HudDisclosureVocab.BELIEFS_PLACE_RELAY_KEY, HudDisclosureVocab.BELIEFS_PLACE_RELAY_DIRECT))
        if hops >= HudDisclosureVocab.BELIEFS_PLACE_RELAY_UNREACHED:
            lines.append(indent + HudDisclosureVocab.BELIEFS_PLACE_INK_FORMAT % [HudStyle.WARN_HEX,
                HudDisclosureVocab.BELIEFS_PLACE_UNREACHED_LINE])
        elif hops == HudDisclosureVocab.BELIEFS_PLACE_RELAY_DIRECT:
            lines.append(indent + HudDisclosureVocab.BELIEFS_PLACE_DIRECT_LINE)
        else:
            lines.append(indent + HudDisclosureVocab.BELIEFS_PLACE_KIN_LINE)
    else:
        lines.append(indent + HudDisclosureVocab.BELIEFS_PLACE_NONE)
    lines.append_array(_stronger_place_lines(unit_data, has_place, own_dead))
    return lines

## The clickable `[show ▸]`: the meta names the tile and the band whose published reach the map shades.
static func _show_link(tile: Vector2i, holder: Dictionary) -> String:
    var sep := HudDisclosureVocab.BELIEFS_SHOW_META_SEPARATOR
    var meta := HudDisclosureVocab.BELIEFS_SHOW_META_PREFIX + sep.join(
        [str(tile.x), str(tile.y), str(int(holder.get("entity", -1)))])
    return "%s%s][color=#%s][u]%s[/u][/color][/url]" % [
        DetailFormat.DISCLOSURE_URL_OPEN, meta, HudStyle.SIGNAL_HEX, HudDisclosureVocab.BELIEFS_SHOW_LABEL]

static func _place_tile(band: Dictionary) -> Vector2i:
    return Vector2i(int(band.get(HudDisclosureVocab.BELIEFS_PLACE_X_KEY, 0)),
        int(band.get(HudDisclosureVocab.BELIEFS_PLACE_Y_KEY, 0)))

## The published belief on a band's sacred ground tile, rounded — only ever COMPARED (which places are
## stronger than this band's own), never shown.
func _place_dead(band: Dictionary) -> int:
    var tile := _place_tile(band)
    return int(round(_band_labor.tile_belief_at(tile.x, tile.y)))

## `6 hexes NE` from the band's current tile to the place (wrap-aware, the shortest way round),
## `1 hex E`, or `here` on the band's own tile.
func _place_direction(band: Dictionary, place: Vector2i) -> String:
    var here := SourceForecast.band_tile(band)
    var width := _band_labor.grid_width()
    var wrap := _band_labor.wrap_horizontal()
    var distance := SourceForecast.hex_distance_wrapped(here.x, here.y, place.x, place.y, width, wrap)
    if distance <= 0:
        return HudDisclosureVocab.BELIEFS_DISTANCE_HERE
    var bearing := SourceForecast.compass_bearing(here.x, here.y, place.x, place.y, width, wrap)
    if distance == 1:
        return HudDisclosureVocab.BELIEFS_DISTANCE_ONE_FORMAT % bearing
    return HudDisclosureVocab.BELIEFS_DISTANCE_FORMAT % [distance, bearing]

## Places the player's OTHER bands hold that differ from this band's and hold strictly more belief, strongest
## first: at most `BELIEFS_STRONGER_MAX_LINES` (two lines each), then `+N more places`. A place is named for
## its formed tribe when every band holding it is in that one tribe, else for its lowest-id holder.
func _stronger_place_lines(unit_data: Dictionary, has_place: bool, own_dead: int) -> Array[String]:
    var lines: Array[String] = []
    var band_id := int(unit_data.get("band_id", HudConst.NO_BAND_ID))
    var places: Dictionary = {}
    for other in _band_labor.current_player_bands():
        if not (other is Dictionary) or int(other.get("band_id", HudConst.NO_BAND_ID)) == band_id \
                or bool(other.get("is_expedition", false)) \
                or not bool(other.get(HudDisclosureVocab.BELIEFS_PLACE_ANCHOR_KEY, false)):
            continue
        var tile := _place_tile(other)
        if has_place and tile == _place_tile(unit_data):
            continue
        if not places.has(tile):
            places[tile] = []
        (places[tile] as Array).append(other)
    var rows: Array[Dictionary] = []
    for tile in places:
        var holders: Array = places[tile]
        var dead := _place_dead(holders[0])
        if dead <= own_dead:
            continue
        rows.append({"dead": dead, "tile": tile, "holders": holders})
    rows.sort_custom(func(a, b): return int(a["dead"]) > int(b["dead"]))
    var indent := DetailFormat.MORALE_BREAKDOWN_INDENT
    for index in range(mini(rows.size(), HudDisclosureVocab.BELIEFS_STRONGER_MAX_LINES)):
        var holders: Array = rows[index]["holders"]
        var tile: Vector2i = rows[index]["tile"]
        var tribe := _shared_tribe(holders)
        var weight := 0.0
        for holder in holders:
            weight = maxf(weight, float(holder.get(HudDisclosureVocab.BELIEFS_PLACE_WEIGHT_KEY, 0.0)))
        var who := _place_holder_name(holders)
        lines.append(indent + HudDisclosureVocab.BELIEFS_STRONGER_FORMAT % [
            who, DetailFormat.sacred_ground_bar(weight), _place_direction(unit_data, tile),
            _show_link(tile, _lowest_id_holder(holders))])
        if tribe != "":
            lines.append(indent + HudDisclosureVocab.BELIEFS_STRONGER_JOIN_TRIBE_FORMAT % tribe)
        else:
            lines.append(indent + HudDisclosureVocab.BELIEFS_STRONGER_JOIN_WITH_FORMAT % who)
    if rows.size() > HudDisclosureVocab.BELIEFS_STRONGER_MAX_LINES:
        lines.append(indent + HudDisclosureVocab.BELIEFS_STRONGER_MORE_FORMAT
            % (rows.size() - HudDisclosureVocab.BELIEFS_STRONGER_MAX_LINES))
    return lines

## The formed tribe every holder of a place belongs to, or `""` when they are not all in one.
static func _shared_tribe(holders: Array) -> String:
    var tribe := String(holders[0].get("tribe_name", ""))
    for holder in holders:
        if String(holder.get("tribe_name", "")) != tribe:
            return ""
    return tribe

static func _lowest_id_holder(holders: Array) -> Dictionary:
    var lowest: Dictionary = holders[0]
    for holder in holders:
        if int(holder.get("band_id", 0)) < int(lowest.get("band_id", 0)):
            lowest = holder
    return lowest

## Who holds a place: the one formed tribe all its holders belong to, else the lowest-id holder plus a count.
func _place_holder_name(holders: Array) -> String:
    var tribe := _shared_tribe(holders)
    if tribe != "":
        return tribe
    var holder_name := HudFormat.band_name(_lowest_id_holder(holders))
    if holders.size() == 2:
        return HudDisclosureVocab.BELIEFS_STRONGER_OTHERS_ONE_FORMAT % holder_name
    if holders.size() > 2:
        return HudDisclosureVocab.BELIEFS_STRONGER_OTHERS_FORMAT % [holder_name, holders.size() - 1]
    return holder_name

## The culture-pressure lines under the Beliefs row (#820): one per pulling people with phase >= 1, at
## most `CULTURE_PRESSURE_MAX_LINES`, then `+N more`. Text only; the copy lives in the disclosure vocab.
## `[]` when nothing pulls the band (a foreign band's list is always empty).
func _culture_pressure_lines(unit_data: Dictionary) -> Array[String]:
    var out: Array[String] = []
    var shown := 0
    var hidden := 0
    for raw in Array(unit_data.get(HudDisclosureVocab.CULTURE_PRESSURE_KEY, [])):
        var row: Dictionary = raw
        if int(row.get("phase", 0)) < HudDisclosureVocab.CULTURE_PRESSURE_PHASE_PULLED:
            continue
        if shown >= HudDisclosureVocab.CULTURE_PRESSURE_MAX_LINES:
            hidden += 1
            continue
        shown += 1
        out.append(_culture_pressure_sentence(row))
    if hidden > 0:
        out.append(HudDisclosureVocab.CULTURE_PRESSURE_MORE_FORMAT % hidden)
    return out

## One pressure row as one sentence saying what happens next. Phases 2 and 3 lead with the hazard mark
## (the renderer's amber rule); phase 1 is an unmarked line, which the renderer draws in the muted ink.
static func _culture_pressure_sentence(row: Dictionary) -> String:
    var people := FactionMark.faction_name(int(row.get("faction", HudConst.NO_FACTION_ID)))
    var factor := HudDisclosureVocab.CULTURE_PRESSURE_FACTOR_FORMAT % float(row.get("pressure", 0.0))
    var phase := int(row.get("phase", 0))
    var turns := int(row.get("turns_to_next", 0))
    var clock := _culture_pressure_turns(turns)
    var text := ""
    if phase >= HudDisclosureVocab.CULTURE_PRESSURE_PHASE_FORCED:
        text = HudDisclosureVocab.CULTURE_PRESSURE_FORCED_FORMAT % [people, factor]
    elif phase == HudDisclosureVocab.CULTURE_PRESSURE_PHASE_ASKED:
        text = HudDisclosureVocab.CULTURE_PRESSURE_ASKED_FORMAT % [people, factor]
        if turns > 0:
            text += HudDisclosureVocab.CULTURE_PRESSURE_ASKED_CLOCK_SUFFIX % clock
        else:
            text += HudDisclosureVocab.CULTURE_PRESSURE_SENTENCE_END
    elif not bool(row.get("close", false)):
        text = HudDisclosureVocab.CULTURE_PRESSURE_FAR_FORMAT % [people, factor]
    elif turns > 0:
        text = HudDisclosureVocab.CULTURE_PRESSURE_CLOSE_CLOCK_FORMAT % [people, factor, clock]
    else:
        text = HudDisclosureVocab.CULTURE_PRESSURE_CLOSE_WEAK_FORMAT % [people, factor]
    if phase >= HudDisclosureVocab.CULTURE_PRESSURE_PHASE_ASKED:
        return HudSelectionVocab.RUNG_HAZARD_GLYPH + " " + text
    return text

## The `compact` tier's culture-pressure clause (#820): the Beliefs row (and so the lines under it) is
## absent in the short tier, and a warning must not vanish there. The SIGNALS are phases >= asked; the sim
## sorts strongest first, so the first such row is the one shown. Amber, hazard mark first, one short
## phrase. `""` when no row has reached the asked phase.
func _culture_pressure_compact_clause(unit_data: Dictionary) -> String:
    for raw in Array(unit_data.get(HudDisclosureVocab.CULTURE_PRESSURE_KEY, [])):
        var row: Dictionary = raw
        var phase := int(row.get("phase", 0))
        if phase < HudDisclosureVocab.CULTURE_PRESSURE_PHASE_ASKED:
            continue
        var people := FactionMark.faction_name(int(row.get("faction", HudConst.NO_FACTION_ID)))
        var format := HudDisclosureVocab.CULTURE_PRESSURE_COMPACT_FORCED_FORMAT \
            if phase >= HudDisclosureVocab.CULTURE_PRESSURE_PHASE_FORCED \
            else HudDisclosureVocab.CULTURE_PRESSURE_COMPACT_ASKED_FORMAT
        return BELIEFS_TERM_SEPARATOR + "[color=#%s]%s %s[/color]" % [
            HudStyle.WARN_HEX, SymbolSprites.swap_glyph_hex(HudSelectionVocab.RUNG_HAZARD_GLYPH,
                HudStyle.WARN_HEX), format % people]
    return ""

static func _culture_pressure_turns(turns: int) -> String:
    if turns == 1:
        return HudDisclosureVocab.CULTURE_PRESSURE_TURNS_ONE
    return HudDisclosureVocab.CULTURE_PRESSURE_TURNS_FORMAT % turns

## The contact-drift reading for the Beliefs row: `{sentence}` (the hover's drift half), or `{}` when no
## FOREIGN band pulls this band or the pull would print as zero (`BELIEFS_DRIFT_DECIMALS`).
func _drift_reading(unit_data: Dictionary) -> Dictionary:
    var source := int(unit_data.get(HudDisclosureVocab.BELIEFS_DRIFT_SOURCE_KEY, HudConst.NO_BAND_ID))
    if source == HudConst.NO_BAND_ID:
        return {}
    var delta := float(unit_data.get(HudDisclosureVocab.BELIEFS_DRIFT_DELTA_KEY, 0.0))
    var magnitude := String.num(absf(delta), HudDisclosureVocab.BELIEFS_DRIFT_DECIMALS)
    if is_zero_approx(float(magnitude)):
        return {}
    var poles := String(unit_data.get(HudDisclosureVocab.BELIEFS_DRIFT_LABEL_KEY, "")).split(
        HudDisclosureVocab.BELIEFS_DRIFT_POLE_SEPARATOR, false)
    if poles.size() != 2:
        return {}
    var pole := String(poles[1]) if delta > 0.0 else String(poles[0])
    var band := _band_labor.foreign_band(source)
    var band_name := _band_labor.band_label_for_id(source)
    var people := ""
    if not band.is_empty():
        band_name = HudFormat.band_name(band)
        people = FactionNames.name_of(int(band.get("faction", HudConst.NO_FACTION_ID)))
    var who := HudDisclosureVocab.BELIEFS_DRIFT_UNKNOWN_BAND
    var parenthetical := ""
    if band_name != "":
        who = HudDisclosureVocab.BELIEFS_DRIFT_BAND_FORMAT % band_name
        if people != "":
            parenthetical = HudDisclosureVocab.BELIEFS_DRIFT_PEOPLE_FORMAT % people
    return {"sentence": HudDisclosureVocab.BELIEFS_DRIFT_SENTENCE_FORMAT % [who, parenthetical, pole, magnitude]}

func _drift_mark() -> String:
    return BELIEFS_ANCESTORS_MARK_FORMAT % [HudStyle.BELIEF.to_html(false), HudDisclosureVocab.BELIEFS_DRIFT_GLYPH]

## The `compact` tier's Beliefs clause: the violet mark while the band takes a pull, and the amber
## `may break away` words while the sim flags it at risk (a warning must not vanish in the short tier).
## The clause wears the Beliefs hover itself, since that tier draws no Beliefs row to hang it on.
## `""` when neither holds.
func _band_beliefs_compact_clause(unit_data: Dictionary, ctx: DetailFormat.Context) -> String:
    var reading := _belief_reading(unit_data)
    if reading.is_empty() or not (bool(reading["pulling"]) or bool(reading["at_risk"])
            or not (reading["drift"] as Dictionary).is_empty()):
        return ""
    ctx.row_tooltips[HudDisclosureVocab.DETAIL_ROW_BELIEFS] = _beliefs_hover(reading)
    var clause := ""
    if bool(reading["at_risk"]):
        clause += BELIEFS_TERM_SEPARATOR + _break_away_clause()
    if bool(reading["pulling"]):
        clause += _belief_mark()
    if not (reading["drift"] as Dictionary).is_empty():
        clause += _drift_mark()
    return DetailFormat.hover_wrap(HudDisclosureVocab.DETAIL_ROW_BELIEFS, clause, ctx)

## A culture vector off the cohort dict, `[]` unless it is a full `CULTURE_AXIS_COUNT` entries (an
## absent or short vector is "no layer", and indexing it would be a crash, not a reading).
static func _culture_vector(unit_data: Dictionary, key: String) -> Array:
    var raw: Variant = unit_data.get(key, [])
    if not (raw is Array or raw is PackedFloat32Array):
        return []
    var values: Array = Array(raw)
    return values if values.size() >= CULTURE_AXIS_COUNT else []

static func _devout_word(value: float) -> String:
    return BELIEFS_WORD_DEVOUT if value >= 0.0 else BELIEFS_WORD_SECULAR

static func _traditional_word(value: float) -> String:
    return BELIEFS_WORD_TRADITIONAL if value <= 0.0 else BELIEFS_WORD_REVISIONIST

## Selection-panel band growth row: "Growth: 23% of normal" — the band's birth rate as a share of the
## base rate the sim would otherwise apply (`fertility_hunger × fertility_reserve × fertility_trend`,
## neutral at 1.0). Unlike Output it is shown at EVERY level, including above normal: it is the row
## the fertility disclosure hangs on, and a player asking "why is growth slow?" has to be able to
## find it in the good state too — the same reasoning that keeps the morale contributions computing
## when morale is fine. Stashes the multiplier on the render context so `DetailFormat.detail_bbcode`
## tints it by the fertility buckets (ink → amber → red).
##
## Returns "" when the sim published no reading (a rehydrated cohort, whose factors are derived and
## not persisted). No row, no disclosure — never a fabricated 0%.
func _band_growth_line(unit_data: Dictionary, ctx: DetailFormat.Context) -> String:
    if not BandFoodStatus.fertility_is_projected(unit_data):
        return ""
    var fertility := DetailFormat.band_fertility(unit_data)
    ctx.fertility = fertility
    return "%s%s%s" % [HudDisclosureVocab.DETAIL_ROW_GROWTH, DetailFormat.DETAIL_KV_SEPARATOR,
        DetailFormat.growth_value_text(unit_data)]

## The Growth row rendered as a CLAUSE on the Morale line, for the SHORT band-zone tier — the pair to
## `_band_growth_line`, and the only place the two can differ is the anchor suffix, which a merged
## line cannot afford (`DetailFormat.GROWTH_VALUE_SHORT_FORMAT`).
##
## It reads `ctx.fertility`, which `_band_growth_line` has already stashed, and tints from the SAME
## `BandFoodStatus.hex_for_fertility` buckets `DetailFormat._value_hex` would have given a standalone
## row — so the merge changes where the number sits and nothing about what it says. The label is the
## identical clickable run a standalone row wears, so the fertility popover survives the merge; a
## Growth row that registered no disclosure (an empty breakdown) falls back to the plain word, which
## is what keeps the reading legible rather than unlabelled.
func _band_growth_clause(unit_data: Dictionary, ctx: DetailFormat.Context) -> String:
    var fertility := DetailFormat.band_fertility(unit_data)
    # **THE CARETS HAVE TO BE ON THE CONTEXT BEFORE THIS RUN IS BUILT, and they are not yet.** Every
    # other disclosure is drawn by `detail_bbcode` from a context this producer fills on its LAST
    # line — so a clause built mid-producer reads an empty `disclosures` and silently falls back to
    # the plain word, losing the caret and the click with it (measured: the merged line rendered
    # `Growth 188%`). Reading the controller's live state here is the fix, and the same assignment
    # runs again at the end: it is idempotent, and this is the one row rendered before its turn.
    ctx.disclosures = _disclosures.state()
    var label := DetailFormat.inline_disclosure_label(HudDisclosureVocab.DETAIL_ROW_GROWTH, ctx)
    if label == "":
        label = HudDisclosureVocab.DETAIL_ROW_GROWTH
    return BAND_MORALE_GROWTH_CLAUSE_FORMAT % [
        label,
        HudStyle.DANGER_HEX if DetailFormat.growth_is_stopped(unit_data) \
            else BandFoodStatus.hex_for_fertility(fertility),
        DetailFormat.growth_value_short_text(unit_data)]

## Itemized fertility breakdown: the four named factors as indented sub-lines, each rendered as a
## MULTIPLIER — `    ▼ ×0.60  short rations` — because they combine by product, so reading down the
## list multiplies out to the Growth headline above (`DetailFormat.detail_bbcode` tints by the sign
## glyph, the same path the morale breakdown uses). Only factors that actually moved off the neutral
## 1.0 list, so a thriving band's disclosure shows what is *helping* rather than three no-op rows.
##
## A neutral `trend` — which is exactly what the sim publishes when a band's flow telemetry is not
## projected — therefore renders as NOTHING, never as a deficit. That is the client half of the
## sim's no-data rule.
func _fertility_breakdown_lines(unit_data: Dictionary) -> Array[String]:
    var lines: Array[String] = []
    if not BandFoodStatus.fertility_is_projected(unit_data):
        return lines
    var trend := float(unit_data.get("fertility_trend", BandFoodStatus.FERTILITY_NEUTRAL))
    # (factor, label) in the model's own order: hunger (the gate) → reserve (stock) → trend (flow) →
    # ceiling (the breeding population's room, issue #691).
    var factors := [
        [float(unit_data.get("fertility_hunger", BandFoodStatus.FERTILITY_NEUTRAL)), DetailFormat.FERTILITY_LABEL_HUNGER],
        [float(unit_data.get("fertility_reserve", BandFoodStatus.FERTILITY_NEUTRAL)), DetailFormat.FERTILITY_LABEL_RESERVE],
        [trend, DetailFormat.FERTILITY_LABEL_TREND_GROWING if trend > BandFoodStatus.FERTILITY_NEUTRAL \
            else DetailFormat.FERTILITY_LABEL_TREND_SHRINKING],
        [HudLineageVocab.ceiling_factor(unit_data), DetailFormat.FERTILITY_LABEL_CEILING],
    ]
    var epsilon := BandFoodStatus.fertility_breakdown_epsilon()
    for entry in factors:
        var factor: float = entry[0]
        if absf(factor - BandFoodStatus.FERTILITY_NEUTRAL) < epsilon:
            continue
        lines.append(DetailFormat.fertility_breakdown_row(factor, entry[1]))
    return lines

## The negative culture row's label: `far from its sacred ground`, plus `, partly through kin` when the
## band is tied in through kin.
func _ancestors_far_label(unit_data: Dictionary) -> String:
    var label := DetailFormat.MORALE_CAUSE_LABEL_CULTURE
    if _belief_relay_hops(unit_data) > BELIEF_RELAY_DIRECT:
        label += MORALE_CONTRIB_FAR_THROUGH_KIN
    return label

## The positive culture row's label: `close to its sacred ground`, plus ` through kin` when the band is
## tied in through kin.
func _ancestors_near_label(unit_data: Dictionary) -> String:
    var label := MORALE_CONTRIB_LABEL_ANCESTORS_NEAR
    if _belief_relay_hops(unit_data) > BELIEF_RELAY_DIRECT:
        label += MORALE_CONTRIB_NEAR_THROUGH_KIN
    return label

## The cohesion row's label: `too many to hold together (182 in the band, holds 150)`, or the bare
## label when the band publishes no head-count (a party, or a foreign band).
func _cohesion_label(unit_data: Dictionary) -> String:
    var headcount := int(unit_data.get("cohesion_headcount", 0))
    if headcount <= 0:
        return DetailFormat.MORALE_CAUSE_LABEL_COHESION
    return MORALE_CONTRIB_COHESION_FORMAT % [DetailFormat.MORALE_CAUSE_LABEL_COHESION, headcount,
        int(unit_data.get("cohesion_ceiling", 0))]

## The leadership row's label, naming who leads (`Orrin's orders are being met` / `the elders' orders
## are falling short`); a band that publishes no leader name reads `the leader's`.
func _leadership_label(unit_data: Dictionary, positive: bool) -> String:
    var whose := MORALE_LEADER_FALLBACK_NAME
    if HudOrdersVocab.has_leader(unit_data):
        whose = MORALE_LEADER_COUNCIL_NAME if HudOrdersVocab.is_council(unit_data) \
            else String(unit_data.get("leader_name", "")).strip_edges() + MORALE_LEADER_POSSESSIVE_SUFFIX
    return (MORALE_CONTRIB_LEADERSHIP_MET_FORMAT if positive else MORALE_CONTRIB_LEADERSHIP_FAILING_FORMAT) % whose

## The band's kin-relay hop count, or `BELIEF_RELAY_DIRECT` when it is not tied in through kin — no
## anchor, direct, or unreached (255) all answer 0, which is what keeps their wording plain.
func _belief_relay_hops(unit_data: Dictionary) -> int:
    if not bool(unit_data.get("has_belief_anchor", false)):
        return BELIEF_RELAY_DIRECT
    var hops := int(unit_data.get("belief_relay_hops", BELIEF_RELAY_DIRECT))
    if hops >= BELIEF_RELAY_UNREACHED:
        return BELIEF_RELAY_DIRECT
    return hops

## Itemized morale breakdown: the seven signed Layer-1 contributions (their sum IS morale_delta) as
## indented sub-lines, each above the breakdown epsilon rendered as `    ▲ +1.0%  settling`
## (`DetailFormat.detail_bbcode` tints by sign glyph). Now a click-to-expand disclosure (like Food): the
## contributions always compute so the row can be manually opened in the good state; the
## recovery-guidance line is appended ONLY when morale is concerning (don't tell a healthy band to
## "recover"). Returns [] when there is nothing to disclose (no contribution + not concerning).
func _morale_breakdown_lines(unit_data: Dictionary, terrain_label: String, terrain_rating: String = "") -> Array[String]:
    var lines: Array[String] = []
    var harsh := DetailFormat.rating_is_harsh(terrain_rating)
    var terrain_word := DetailFormat.MORALE_CAUSE_LABEL_TERRAIN if harsh else DetailFormat.MORALE_CAUSE_LABEL_TERRAIN_PLAIN
    var climate_word := DetailFormat.MORALE_CAUSE_LABEL_COLD if harsh else DetailFormat.MORALE_CAUSE_LABEL_COLD_PLAIN
    var terrain_row_label := terrain_word
    if terrain_label != "":
        terrain_row_label = "%s (%s)" % [terrain_word, terrain_label]
    var unrest_value := float(unit_data.get("morale_unrest", 0.0))
    var culture_value := float(unit_data.get("morale_culture", 0.0))
    var leadership_value := float(unit_data.get("morale_leadership", 0.0))
    # (value, label) in display order: settling, terrain, climate, unrest, culture, fresh water, cohesion, leadership.
    var contributions := [
        [float(unit_data.get("morale_settling", 0.0)), MORALE_CONTRIB_LABEL_SETTLING],
        [float(unit_data.get("morale_terrain", 0.0)), terrain_row_label],
        [float(unit_data.get("morale_climate", 0.0)), climate_word],
        [unrest_value, MORALE_CONTRIB_LABEL_CULTURE if unrest_value > 0.0 else DetailFormat.MORALE_CAUSE_LABEL_UNREST],
        [culture_value, _ancestors_near_label(unit_data) if culture_value > 0.0 else _ancestors_far_label(unit_data)],
        [float(unit_data.get("morale_fresh_water", 0.0)), MORALE_CONTRIB_LABEL_FRESH_WATER],
        [float(unit_data.get("morale_cohesion", 0.0)), _cohesion_label(unit_data)],
        [leadership_value, _leadership_label(unit_data, leadership_value > 0.0)],
        [float(unit_data.get("morale_war", 0.0)), DetailFormat.MORALE_CAUSE_LABEL_WAR_CAPITAL],
    ]
    var epsilon := BandFoodStatus.morale_breakdown_epsilon()
    for entry in contributions:
        var value: float = entry[0]
        if absf(value) < epsilon:
            continue
        var glyph := DetailFormat.MORALE_CONTRIB_POSITIVE_GLYPH if value > 0.0 else DetailFormat.MORALE_CONTRIB_NEGATIVE_GLYPH
        var sign_str := "+" if value > 0.0 else "−"
        lines.append("%s%s %s%.1f%%  %s" % [
            DetailFormat.MORALE_BREAKDOWN_INDENT, glyph, sign_str, absf(value) * 100.0, entry[1],
        ])
    # Recovery guidance is a "you have a problem" prompt — only when concerning.
    if DetailFormat.morale_is_concerning(unit_data):
        lines.append(DetailFormat.recovery_guidance_text(
            int(unit_data.get("morale_cause", DetailFormat.MORALE_CAUSE_NONE)), terrain_rating))
    return lines

