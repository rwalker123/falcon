class_name HudDisclosureVocab

## Shared Food/Morale disclosure protocol — the row keys + breakdown-kind + [url] meta prefix that
## BOTH `DetailFormat` (emits the meta) and `DisclosureController` (parses it) speak. Owned by neither.

# Band food flow lives on the Food summary line: `Food 15 (19 turns) · −0.77 /turn` (net =
# food_income − food_need, sign-tinted), with a click-to-expand category breakdown
# (Gathered/Hunted/Consumed) underneath — mirroring the morale breakdown. `SourceForecast.FOOD_FLOW_MIN` gates both
# the net readout and each breakdown category (below it → absent, not shown as a zero).
# Click-to-open disclosure shared by the Food + Morale summary rows: a ▸/▾ caret on the row label and
# a clickable `[url]` meta = `<prefix><kind>:<entity>` dispatched by `DisclosureController`.
#
# THE BREAKDOWN OPENS IN A POPOVER, NEVER INLINE. Expanding it in place grew the vitals label — a
# `fit_content` RichTextLabel — by several lines AFTER `build_band_zone` had already chosen
# its height tier from the zone box, and the zone box is fixed by design with `clip_contents` hosts,
# so the extra lines silently sliced the WORKFORCE row and ate the role cards. A Window cannot change
# a zone's height, which is the same reason the section `⋯` menus are `MenuButton`s and the
# destructive confirms are `ConfirmationDialog`s. The work board's budgeted inline inspector strip is
# the other idiom and does not apply here: in the SHORT tier the chart is already dropped and the role
# cards are already hint-less, so there is nothing left to spend but PEOPLE/WORKFORCE — the content.
# The `[url]` meta prefix stays HERE: the formatter emits it, the disclosure controller parses it, and
# both preview harnesses build one — shared vocabulary rather than either half's own. (The ▸/▾ carets
# themselves are `DetailFormat`'s, and the popover's geometry `DisclosureController`'s.)
const BREAKDOWN_TOGGLE_META_PREFIX := "breakdown:"

## The FACTION page's drill-down rows are LINKS TO BANDS, which is the second meta this popover
## carries. A distinct prefix rather than a reuse: `_on_meta_clicked` dispatches on it, and a band
## jump is not a breakdown toggle — one changes the panel's subject, the other opens a popover.
## The payload is the band's ENTITY, which is what the panel resolves a subject by.
const FACTION_BAND_JUMP_META_PREFIX := "faction_band:"

const BREAKDOWN_KIND_FOOD := "food"

const BREAKDOWN_KIND_MORALE := "morale"

# The band's birth rate vs its normal rate, itemized into the three named fertility factors
# (`docs/plan_population_growth_model.md`) — the birth path's parallel of the morale breakdown, and
# the same click-to-open popover. Its rows are MULTIPLIERS, not signed deltas, because the factors
# combine by product; see `DetailFormat.fertility_breakdown_row`.
const BREAKDOWN_KIND_GROWTH := "growth"

# The Beliefs row's pull-down: the band's sacred ground, what ties it there, and the stronger places
# of its own people. Opens in the same popover; the caret tints WARN while the place is out of reach.
const BREAKDOWN_KIND_BELIEFS := "beliefs"

# The faction page's `Family limit` row (issue #691): who holds the breeding population's limit up. Its
# popover rows are the member bands and the other peoples (`HudLineageVocab.faction_popover_lines`).
const BREAKDOWN_KIND_FAMILY_LIMIT := "family_limit"

# **`BREAKDOWN_KIND_TRADE` IS RETIRED** (arc #527) with the row it drilled into: the band's trade
# goods were the second product of the same worked sources the Food breakdown itemizes, and that
# account no longer exists.


# The band's STANDING MATERIAL BILL (`docs/plan_standing_upkeep.md` §2.7) — what its holdings swallow
# per turn in goods, what arrives, and what is on the shelf, ONE BLOCK PER GOOD. It is a disclosure
# for the reason Food and Fodder are: the ROW answers "which good runs out first and how long have I
# got" in one glance, and the three terms that explain it are a table.
#
# ⛔ **THE POPOVER IS WHERE THE PER-GOOD DETAIL LIVES, AND THAT IS NOT A LAYOUT PREFERENCE.** Inline
# growth in a fixed-height zone is what clipped `Zone_band` once already, and this ledger grows with
# the number of goods the band owes — which is config, so the next material would do it again. See
# `DisclosureController.material_upkeep_breakdown_lines`.
const BREAKDOWN_KIND_UPKEEP := "upkeep"

# The band's FODDER larder, itemized into the two flows that move it — what its Fields grew and what
# its pens ate. It is a disclosure for the same reason Food is: the ROW answers "how long have I got"
# in one glance, and the flows that explain it are a table. Its row carried those two rates INLINE
# once (`Fodder: 100.0 · need 6.0/turn · growing 5.0/turn · 100 turns`) and wrapped to two lines in
# the narrow drawer for it — inline growth in a fixed-height zone being the very mistake the popover
# exists to prevent. See `DisclosureController.fodder_breakdown_lines`.
const BREAKDOWN_KIND_FODDER := "fodder"

# The detail-row labels the disclosure attaches to (must equal the `Key` the detail formatter splits out).
const DETAIL_ROW_FOOD := "Food"

const DETAIL_ROW_MORALE := "Morale"

const DETAIL_ROW_GROWTH := "Growth"

# The breeding ceiling's row, directly beneath Growth. Its label IS the registration key.
const DETAIL_ROW_FAMILY_LIMIT := "Family limit"

# The band's culture row (`Beliefs  devout · traditional ⚱`, figures in the hover), beneath Morale. Its label IS the
# `ctx.row_tooltips` key, so the hover and the row cannot drift.
const DETAIL_ROW_BELIEFS := "Beliefs"

# The band's fodder larder, beneath Food and spelled exactly as its own summary row is — the row
# label IS the registration key, so the two cannot drift.
const DETAIL_ROW_FODDER := "Fodder"

# **`DETAIL_ROW_KIT` ("Gear") IS RETIRED** (`docs/plan_standing_upkeep.md` §4.9 item 12) from both the
# band page and the faction page. See `BREAKDOWN_KIND_UPKEEP` above for why, and for what took its
# discovery path.

# The band's standing material bill, beneath its two larders and spelled exactly as its own summary
# row is — the row label IS the registration key, so the two cannot drift. **"Upkeep" names the
# question the row answers** (*what do the things I have built cost me to keep?*); the value cell
# names ONE GOOD, which is what keeps it from reading as the summed materials scalar this arc refuses.
const DETAIL_ROW_UPKEEP := "Upkeep"

## The `[url]` meta prefix of a per-row HOVER region (`DetailFormat.hover_wrap`): `hover:<row key>`. It
## shares the label with the disclosure and band-jump metas, and `DisclosureController` ignores any meta
## that is not its own, so a click on a hover run does nothing.
const ROW_HOVER_META_PREFIX := "hover:"

## The `[url]` meta prefix of a tile-card DOOR row (the land drawer's rows that open a sheet):
## `door:<kind>:<subject>`. It replaces the `hover:` run on that row (the engine has no nested metas), so
## `SubjectDrawerController` answers BOTH its click (open the sheet) and its hover (the row's sentence).
## The payload is unique per door: kind + subject key (+ the road's index), never the bare row key, which
## repeats (`Road` x N).
const DOOR_META_PREFIX := "door:"
const DOOR_KIND_FORAGE := "forage"
const DOOR_KIND_DEPOSIT := "deposit"
const DOOR_KIND_ROAD := "road"
const DOOR_KIND_TILE := "tile"
const DOOR_PAYLOAD_SEPARATOR := ":"

## The trailing mark a door row's value ends in, marking the row as something that opens: the worker figure
## (`HudSprites` mark `workers`) boxed square at the label's text height, then the crew count where a crew
## is on the source. `[img=WxH color=#RRGGBBAA]path[/img]`; the engine's default inline alignment centres
## it on the text line.
const DOOR_MARK_ICON_ID := "workers"
const DOOR_MARK_ICON_PX := 16
const DOOR_MARK_IMG_FORMAT := "[img=%dx%d color=#%s]%s[/img]"
const DOOR_MARK_OPAQUE_ALPHA_HEX := "ff"
## The count beside a crewed figure; the leading NON-BREAKING space is the gap between the two and keeps the
## count on the figure's line (a plain space let `2` wrap away from the figure it counts).
const DOOR_MARK_COUNT_FORMAT := "\u00a0%d"
const DOOR_MARK_NBSP := "\u00a0"
## ⛔ **A DOOR'S MARK IS A PILL IMAGE** (`DoorChipArt`): the count as plain text just left of it, then the rounded pill (the
## worker figure and a `›` chevron drawn into it). `DOOR_PILL_IMG_FORMAT` is its `[img=WxH]path[/img]` run;
## `DOOR_MARK_INLINE_GAP` is the space between a value and its mark in the inline fallback (never flush).
const DOOR_PILL_IMG_FORMAT := "[img=%dx%d]%s[/img]"
const DOOR_MARK_INLINE_GAP := "\u00a0 "
## The pad's remainder (under one NBSP) is filled with NBSPs at this font size, which are a fraction of a pixel
## wide each: every no-break, so the tail never splits, and the figures land within about a pixel of one x.
const DOOR_FINE_PAD_FONT_SIZE := 3

## ⛔ **EVERY METER BAR ON THE LAND CARD IS DRAWN THE SAME LENGTH, AND NEVER WRAPS.** An unmarked row whose value holds a run
## of bar pips (`▰▱▱▱▱▱▱▱▱▱ 7` the Height row, `▰▱▱▱▱ a grave` the Sacred ground row -- bar FIRST, its words after) keeps its
## own segment count, and the pips are SIZED so every bar spans one pixel length: `METER_BAR_REFERENCE_PIPS` of the row font's
## pips, or less where the room beside a row's key is short. A bar of `n` pips is drawn at `unit * METER_BAR_WIDEST_PIPS / n`
## font size (`unit` is the size a `METER_BAR_WIDEST_PIPS` bar is drawn at), so the two real bars (10 and 5 pips) differ by
## exactly 2:1 and span the same width; no bar goes under `METER_BAR_MIN_FONT_SIZE`, where the pips still read apart.
## The pattern matches from a bar's first pip to its last, colour tags between them (the Sacred ground bar's per-source
## shades) included.
const METER_BAR_PIP_PATTERN := "[▰▱](?:\\[/?color(?:=[^\\]]*)?\\]|[▰▱])*[▰▱]"
const METER_BAR_PIPS := "▰▱"
const METER_BAR_MIN_FONT_SIZE := 5
const METER_BAR_REFERENCE_PIPS := 5
const METER_BAR_WIDEST_PIPS := 10

## A door meta from its kind and subject.
static func door_meta(kind: String, subject: String) -> String:
	return DOOR_META_PREFIX + kind + DOOR_PAYLOAD_SEPARATOR + subject

## Split a door meta into [kind, subject]; [] for any other meta.
static func parse_door_meta(meta: String) -> Array:
	if not meta.begins_with(DOOR_META_PREFIX):
		return []
	var body := meta.substr(DOOR_META_PREFIX.length())
	var at := body.find(DOOR_PAYLOAD_SEPARATOR)
	if at <= 0:
		return []
	return [body.substr(0, at), body.substr(at + DOOR_PAYLOAD_SEPARATOR.length())]

# ---- THE BREAK-AWAY WARNING on the Beliefs row (#702). The cohort key is the sim's own verdict
# (`culture_break_away_risk`: past the soft divergence limit for the trigger ticks, purist, with a
# sibling band in its people), never derived here. The clause rides the Beliefs row's value in the
# warning ink, and the compact tier states it as a clause on the Morale line so the warning is not
# lost where Beliefs has no row of its own.
const BELIEFS_BREAK_AWAY_KEY := "culture_break_away_risk"
const BELIEFS_BREAK_AWAY_CLAUSE := "may break away"
const BELIEFS_BREAK_AWAY_TOOLTIP := \
	"This band's ways have drifted far from its people's; a purist band that drifts further breaks away as a new people."

# ---- CULTURE PRESSURE (#820, read-only: joining is #821), shown as ISSUE CARDS (#1008). The cohort key
# carries one row per people pulling the band, strongest first (the sim sorts; never re-sorted here).
# `phase`: 1 pulled (info), 2 asked (warn), 3 forced (danger); phase 0 draws nothing. At most
# `CULTURE_PRESSURE_MAX_LINES` cards, the remainder a `+N more` chip (`VitalsIssues.beliefs_issues`).
const CULTURE_PRESSURE_KEY := "culture_pressures"
const CULTURE_PRESSURE_PHASE_PULLED := 1
const CULTURE_PRESSURE_PHASE_ASKED := 2
const CULTURE_PRESSURE_PHASE_FORCED := 3
const CULTURE_PRESSURE_MAX_LINES := 3
const CULTURE_PRESSURE_MORE_FORMAT := "+%d more"
const CULTURE_PRESSURE_TURNS_ONE := "1 turn"
const CULTURE_PRESSURE_TURNS_FORMAT := "%d turns"

# ---- THE CONTACT-DRIFT MARK on the Beliefs row (#702): a small violet arrow at the END of the value
# (after the ancestors urn) while a FOREIGN people's band is pulling this band's culture, and one hover
# sentence naming who and which way. The cohort keys are the sim's (`culture_drift_*`, foreign pulls
# only: kin pulls are never published and source 0 = none); the pole comes off the decoder's
# `A <-> B` axis label (a negative delta moves toward A, a positive one toward B) and the figure is a
# MAGNITUDE toward the named pole, so it always reads `+`. **THE PRECISION IS ONE CONSTANT**: a pull whose
# magnitude prints as zero at `BELIEFS_DRIFT_DECIMALS` hides BOTH the mark and the sentence, so the
# hover can never say `+0.00`. A band or people the client cannot resolve reads `another band` / loses
# the parenthetical, never a raw id.
const BELIEFS_DRIFT_SOURCE_KEY := "culture_drift_source_band"
const BELIEFS_DRIFT_LABEL_KEY := "culture_drift_axis_label"
const BELIEFS_DRIFT_DELTA_KEY := "culture_drift_delta"
const BELIEFS_DRIFT_POLE_SEPARATOR := " ↔ "
const BELIEFS_DRIFT_GLYPH := "→"
const BELIEFS_DRIFT_DECIMALS := 2
const BELIEFS_DRIFT_BAND_FORMAT := "the %s band"
const BELIEFS_DRIFT_UNKNOWN_BAND := "another band"
const BELIEFS_DRIFT_PEOPLE_FORMAT := " (%s)"
const BELIEFS_DRIFT_SENTENCE_FORMAT := "Drifting toward %s%s — %s +%s/turn."

# ---- THE BELIEFS PULL-DOWN (Beliefs ▸): the band's SACRED GROUND — the player's word for the tile its
# people are buried on (never "dead", "urn", "anchor", "hops" or "walking reach" on screen). The relay key
# is the decoded `PopulationCohortState.beliefRelayHops` (0 direct, n through n kin bands, 255 unreached);
# the weight key is `beliefAnchorWeight`, the anchor's strength in [0, 1), which the STRENGTH BAR steps off.
const BELIEFS_PLACE_ANCHOR_KEY := "has_belief_anchor"
const BELIEFS_PLACE_X_KEY := "belief_anchor_x"
const BELIEFS_PLACE_Y_KEY := "belief_anchor_y"
const BELIEFS_PLACE_RELAY_KEY := "belief_relay_hops"
const BELIEFS_PLACE_WEIGHT_KEY := "belief_anchor_weight"
const BELIEFS_PLACE_RELAY_DIRECT := 0
const BELIEFS_PLACE_RELAY_UNREACHED := 255
## THE STRENGTH BAR: `w` in (0, 1) fills `clamp(ceil(w * BELIEFS_BAR_PIPS), 1, BELIEFS_BAR_PIPS)` pips of the
## ▰▱ style the Tribe row uses, and the step names the place. Index 0 is step 1.
const BELIEFS_BAR_PIPS := 5
const BELIEFS_BAR_FILLED := "▰"
const BELIEFS_BAR_EMPTY := "▱"
const BELIEFS_BAR_WORDS: Array[String] = ["a grave", "burial ground", "hallowed", "sacred", "holy"]
## `%s` = the pips, `%s` = the word.
const BELIEFS_BAR_FORMAT := "%s %s"
## The popover's own-ground lines. Line A carries the bar and the clickable `show ▸`; line B is by relay hops.
const BELIEFS_PLACE_OWN_FORMAT := "Honours its sacred ground  %s  %s"
const BELIEFS_PLACE_DIRECT_LINE := "Keeps the band devout and traditional, and lifts morale while it stays close."
const BELIEFS_PLACE_KIN_LINE := "Close to it through kin camped between — keeps the band devout and traditional."
const BELIEFS_PLACE_UNREACHED_LINE := "Far from its sacred ground — morale is slipping."
const BELIEFS_PLACE_NONE := "No sacred ground yet — it forms where the band buries its people."
## What the whole popover says on hover (a `RichTextLabel` has no per-line tooltips).
const BELIEFS_PLACE_TOOLTIP := \
    "Sacred ground grows stronger as a band buries its people there, holds gatherings there or raises a monument on it."
## A stronger place held by the player's other bands. Line 1: who, the bar, where; line 2: what to do about it.
## `%s` = who, `%s` = bar+word, `%s` = distance and bearing, `%s` = the `show ▸` link.
const BELIEFS_STRONGER_FORMAT := "%s's sacred ground  %s  %s  %s"
const BELIEFS_STRONGER_JOIN_TRIBE_FORMAT := "Camp beside it to join the %s."
const BELIEFS_STRONGER_JOIN_WITH_FORMAT := "Camp beside it to form a tribe with %s."
## `6 hexes NE` / `1 hex E`; a place on the band's own tile reads `here`.
const BELIEFS_DISTANCE_FORMAT := "%d hexes %s"
const BELIEFS_DISTANCE_ONE_FORMAT := "1 hex %s"
const BELIEFS_DISTANCE_HERE := "here"
const BELIEFS_STRONGER_OTHERS_ONE_FORMAT := "%s and 1 other band"
const BELIEFS_STRONGER_OTHERS_FORMAT := "%s and %d other bands"
const BELIEFS_STRONGER_MORE_FORMAT := "+%d more places"
const BELIEFS_STRONGER_MAX_LINES := 3
## `show ▸`: a `[url]` in the popover. Its meta is `PREFIX<x>,<y>,<holder entity>`; the click pans the map to
## the tile and keeps that holder's reach region shaded until the band selection changes.
const BELIEFS_SHOW_LABEL := "[show ▸]"
const BELIEFS_SHOW_META_PREFIX := "belief_show:"
const BELIEFS_SHOW_META_SEPARATOR := ","
## The BBCode wrapper for a line that wears its own ink (the renderer's indented branch is neutral).
const BELIEFS_PLACE_INK_FORMAT := "[color=#%s]%s[/color]"
