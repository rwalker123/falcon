class_name HudTribeVocab

## **THE TRIBE ON SCREEN — wire keys, words and sizes** (`docs/plan_labor_at_scale.md` → "The tribe on
## screen", issue #863). One home for the phrases the tribe page, the `Band:` picker's fold, the
## the Production overlay entry and the orb's proposal row all say, so a phrase is typed once.

# ---- wire keys: the cohort dict of an own member band -----------------------------------------------
const KEY_TRIBE_ID := "tribe_id"
const KEY_TRIBE_NAME := "tribe_name"
## Member band ids, parallel to `tribe_member_names`, largest first.
const KEY_MEMBER_BANDS := "tribe_member_bands"
const KEY_MEMBER_NAMES := "tribe_member_names"
const KEY_LEVY_CEILING := "tribe_levy_ceiling"
const KEY_WORKS := "tribe_works"
const KEY_PROPOSAL := "tribe_proposal"
const KEY_SCOUTING_RANGE := "tribe_scouting_range"
const KEY_HAS_ANCHOR := "has_belief_anchor"
const KEY_ANCHOR_X := "belief_anchor_x"
const KEY_ANCHOR_Y := "belief_anchor_y"
const KEY_STAGE_ID := "tribe_settlement_stage_id"
const KEY_STAGE_ICON := "tribe_settlement_stage_icon"

# ---- wire keys: a `labor_assignments` row ----------------------------------------------------------
const ROW_FOR_TRIBE := "for_tribe"
const ROW_SCOUTING_STRETCH := "scouting_stretch"
const ROW_SCOUTING_REACH := "scouting_reach"
const ROW_SCOUTS_LENT := "scouts_lent"
const ROW_SCOUTS_BORROWED := "scouts_borrowed"
const ROW_KIND := "kind"

# ---- wire keys: one `tribe_works` entry ------------------------------------------------------------
const WORK_X := "x"
const WORK_Y := "y"
const WORK_BRANCH := "branch"
const WORK_TARGET_RUNG := "target_rung"
const WORK_PRIORITY := "priority"
const WORK_BANDS := "bands"
const WORK_WORKERS := "workers"

# ---- wire keys: `tribe_proposal` --------------------------------------------------------------------
const PROPOSAL_KEY := "key"
const PROPOSAL_KIND := "kind"
const PROPOSAL_TEXT := "text"
## What is proposed (`Storehouse`, `Road`) and for whom (`For Duskmere's goods`): the orb row's label and detail.
const PROPOSAL_TITLE := "title"
const PROPOSAL_PURPOSE := "purpose"
const PROPOSAL_TILE_X := "tile_x"
const PROPOSAL_TILE_Y := "tile_y"
const PROPOSAL_FOR_BAND := "for_band"

## `tribe_id` of a band in no tribe.
const NO_TRIBE := 0

# ---- the levy ceiling: wire value, command token, on-screen word ------------------------------------
## `tribe_levy_ceiling` is 0 for a band in no tribe and 1..4 for the four settings.
const LEVY_NOT_IN_TRIBE := 0
const LEVY_LEVELS: Array[Dictionary] = [
	{"ceiling": 1, "token": "none", "label": "None"},
	{"ceiling": 2, "token": "low", "label": "Low"},
	{"ceiling": 3, "token": "normal", "label": "Normal"},
	{"ceiling": 4, "token": "high", "label": "High"},
]
const LEVY_HEAD := "Levy"
const LEVY_TOOLTIP := "How much of each band's spare hands the tribe may take.\nIt uses them for its works and its scouts.\nA band's own sources are always kept up first."

# ---- command shapes (formatted by `Main.format_tribe_command`) --------------------------------------
const COMMAND_WORK := "work"
const COMMAND_STOP := "stop"
const COMMAND_LEVY := "levy"
const ACTION_KEY := "action"

# ---- the page's words -------------------------------------------------------------------------------
const TITLE_FORMAT := "%s"
const SUBTITLE_FORMAT := "%d bands"
const SUBTITLE_ONE := "1 band"
const ANCHOR_FORMAT := "gathering place (%d, %d)"
const ZONE_TAB_TRIBE := "Tribe"
## The `HudSprites` mark the tribe tab draws above its word.
const ZONE_MARK_TRIBE := "gathering"
const BANDS_CHIP_FORMAT := "%d bands"
const FOOD_ROW_FORMAT := "Food: %d  (%s)"
const FOOD_NET_FORMAT := " · [color=#%s]%s[/color]"
const SCOUT_HEAD := "Scouting range"
const SCOUT_EDGE_FORMAT := "%d scouts out, all +%d tiles watched"
const SCOUT_EDGE_ONE := "1 scout out, all +%d tiles watched"
const SCOUT_PARTIAL_FORMAT := "Not enough scouts: %s's side sees only +%d of +%d tiles"
const SCOUT_UNWATCHED_FORMAT := "Not enough scouts: %s's side is unwatched"
const SCOUT_COVER_FORMAT := "%s is covering part of %s's side"
const SCOUT_COVER_MANY_FORMAT := "%s are covering part of %s's side"
const SCOUT_NAME_JOIN := ", "
const SCOUT_NAME_LAST_JOIN := " and "
const SCOUT_READONLY_FORMAT := "+%d tiles · set by the tribe"
const SCOUT_READONLY_TOOLTIP := "One range for the whole tribe, set on the tribe's page."
const FOR_TRIBE_MARK := "for the tribe"
const FOR_TRIBE_TOOLTIP := "These hands were levied by the tribe, not set by this band."

# ---- the Work tab -----------------------------------------------------------------------------------
const BANDS_HEAD := "Bands"
const WORKS_HEAD := "Shared works"
const NO_WORKS_LINE := "No shared works yet. Start one from a tile's card."
const JOBS_FORMAT := "%d jobs"
const JOBS_ONE := "1 job"
const FOR_TRIBE_FORMAT := "%d for the tribe"
const IDLE_FORMAT := "%d idle"
const SUB_LINE_SEPARATOR := " · "
const NO_JOBS_LINE := "Nothing yet"
const CREW_HOME := "at home"
const CREW_TRIBE := "for the tribe"
const CREW_IDLE := "idle"
const CREW_TIP_FORMAT := "%s: %d at home, %d for the tribe, %d idle"
const FOLD_OPEN_TIP := "Show this band's work"
const FOLD_CLOSED_TIP := "Hide this band's work"
const OPEN_BAND_TIP := "Open %s's own panel"
const WORK_NAME_FORMAT := "%s (%d, %d)"
## A shared work belongs to the tribe, not to a band: its row says only the workers on it, over what it wants now
## where the wire says (`WORKERS_OF_FORMAT`), else the bare count. The hover names who sends them.
const WORKERS_FORMAT := "%d workers"
const WORKERS_ONE := "1 worker"
const WORKERS_OF_FORMAT := "%d of %d workers"
const WORK_SENDERS_FORMAT := "%s %d"
const WORK_SENDERS_SEPARATOR := "\n"
## The hover on a shared work's row: pressing it goes to the tile, nothing more.
const WORK_ROW_TIP := "Go to this tile."
const WORK_OPEN_SHEET_TIP := "Open this work's crew sheet."
const STOP_LABEL := "✕ Stop"
const STOP_TIP := "Stop this shared work"
## `stop` rows address the work by its tile and branch.
const BREADCRUMB_TIP := "Back to the tribe's page"
## Larger than the header's 10px subtitle, so the crumb reads as a link rather than a caption.
const BREADCRUMB_FONT_SIZE := 13
## Room a closed option picker spends beside its text: the arrow icon and the side margins.
const PICKER_TEXT_PADDING := 44.0
const BREADCRUMB_BACK_FORMAT := "‹ %s"
const BREADCRUMB_TIP_FORMAT := "%s\n%s"

# ---- widths and sizes (no bare literals in the builders) ---------------------------------------------
const FOLD_BUTTON_WIDTH := 22.0
const FOLD_BUTTON_HEIGHT := 22.0
const FOLD_TRIANGLE_SIDE := 8.0
const BAND_LINE_SEPARATION := 6
const BAND_LINE_FONT_SIZE := 13
const SUB_LINE_FONT_SIZE := 11
const MARK_FONT_SIZE := 10
## Longest band name a tribe-page line draws whole, and what ends a cut one. 28 characters at `BAND_LINE_FONT_SIZE` leave
## the fold, the name and the crew bar inside the narrowest Work zone (the bottom dock's 380px).
const BAND_NAME_MAX_CHARS := 28
const NAME_ELLIPSIS := "…"
const NAME_UNDERLINE_WIDTH := 1
const NAME_UNDERLINE_GAP := 1.0
const WORK_ROW_PADDING := 4
const WORK_ROW_SEPARATION := 2

# ---- the road card -----------------------------------------------------------------------------------
const ROAD_BRANCH := "route"
## The shipped route rungs, for a world whose catalog names no verb (`SourceForecast.IMPROVEMENT_GRADE` / `_PAVE`).
const ROAD_VERB_RUNGS := {
	"grade": "route:dirt_road",
	"pave": "route:paved_road",
}

# ---- the `Band:` picker ----------------------------------------------------------------------------
## The fold is the LAST ENTRY of the pulldown, in these words, on the `Band:` row and the Production strip alike.
const PICKER_FOLD_SHOW_ENTRY := "Show bands under their tribes"
const PICKER_FOLD_HIDE_ENTRY := "Fold bands into their tribes"
const PICKER_MEMBER_INDENT := 1
const PICKER_TRIBE_LABEL_FORMAT := "%s"
const PICKER_META := "tribe_band_picker"

## Set on the band handed to `ProductionController.launch` when the `\u2692` was pressed on the tribe's page.
const OPEN_TRIBE_KEY := "open_tribe_entry"

# ---- the orb row -----------------------------------------------------------------------------------
const ORB_KIND := "tribe_proposal"
## The orb row's label for every kind: `Storehouse · Sovrak tribe`.
const ORB_LABEL_FORMAT := "%s · %s"
const ORB_PROPOSAL_TRIBE_FLAG := "tribe"
const ORB_PROPOSAL_TRIBE_ID := "tribe_id"
const ORB_PROPOSAL_APPROVE_TOOLTIP := "Work starts at once."
## The dock line when the player approves.
const ORB_APPROVED_MESSAGE := "The tribe will build it."
const ORB_PROPOSAL_NOT_NOW_TOOLTIP := "Hide this proposal for a while."
const ORB_APPROVE := "approve"
const ORB_DEFER := "defer"

# ---- scroll-carry keys -----------------------------------------------------------------------------
const TRIBE_PAGE_META := "tribe_page"
const BAND_LINE_META := "tribe_band_line"
const WORK_ROW_META := "tribe_work_row"
const FOLD_META := "tribe_band_fold"
const SCOUT_LINE_META := "tribe_scout_line"
const LEVY_PICKER_META := "tribe_levy_picker"
const FOOD_LABEL_META := "tribe_food_label"
const NAME_LINK_META := "tribe_band_name"
const SUB_LINE_META := "tribe_band_sub"
const CREW_BAR_META := "tribe_crew_bar"
const BREADCRUMB_META := "tribe_breadcrumb"
const FOR_TRIBE_MARK_META := "for_tribe_mark"
const SCOUT_READONLY_META := "scout_readonly"

# ---- A CITY GROWS OUT OF A TRIBE (#865, `docs/plan_city_from_tribe.md` §9) ---------------------------------
# Wire keys: the cohort dict of an own band. A ward carries the `city_*` block; a band that is not a ward
# carries the join clock (`city_join_*`).
const KEY_CITY_ID := "city_id"
const KEY_CITY_NAME := "city_name"
## Ward band ids, parallel to `city_ward_names`, in the sim's order.
const KEY_CITY_WARD_BANDS := "city_ward_bands"
const KEY_CITY_WARD_NAMES := "city_ward_names"
const KEY_CITY_MAYOR_NAME := "city_mayor_name"
const KEY_CITY_MAYOR_KIND := "city_mayor_kind"
const KEY_CITY_STAGE_ID := "city_stage_id"
const KEY_CITY_STAGE_ICON := "city_stage_icon"
const KEY_CITY_FAILING_TURNS := "city_failing_turns"
const KEY_CITY_GRACE_TURNS := "city_grace_turns"
const KEY_CITY_SHORT_OF := "city_short_of"
const KEY_WARD_FOCUS := "ward_focus"
const KEY_CITY_JOIN_TURNS := "city_join_turns"
const KEY_CITY_JOIN_OFFER := "city_join_offer"
const KEY_CITY_JOIN_TARGET := "city_join_target"
const KEY_CITY_JOIN_TARGET_NAME := "city_join_target_name"
const KEY_CITY_JOIN_TURNS_LEFT := "city_join_turns_left"

## `city_id` of a band that is not a ward.
const NO_CITY := 0

## `city_mayor_kind`: 0 none, 1 mayor, 2 city assembly.
const MAYOR_KIND_NONE := 0
const MAYOR_KIND_MAYOR := 1
const MAYOR_KIND_ASSEMBLY := 2

## `city_short_of` bits: the city-row criteria the wards miss, in the order the line names them.
const SHORT_PEOPLE_BIT := 1
const SHORT_GRANARY_BIT := 2
const SHORT_FOOD_BIT := 4
const SHORT_BELIEF_BIT := 8
const SHORT_OF_PARTS: Array[Dictionary] = [
	{"bit": SHORT_PEOPLE_BIT, "phrase": "enough people"},
	{"bit": SHORT_GRANARY_BIT, "phrase": "a granary"},
	{"bit": SHORT_FOOD_BIT, "phrase": "food"},
	{"bit": SHORT_BELIEF_BIT, "phrase": "belief"},
]
const SHORT_OF_JOIN := ", "
const SHORT_OF_LAST_JOIN := " and "

## `ward_focus`: wire value, command token, on-screen word. None first: the default.
const WARD_FOCUS_NONE := 0
const WARD_FOCUSES: Array[Dictionary] = [
	{"focus": 0, "token": "none", "label": "None"},
	{"focus": 1, "token": "food", "label": "Food"},
	{"focus": 2, "token": "crafts", "label": "Crafts"},
	{"focus": 3, "token": "learning", "label": "Learning"},
	{"focus": 4, "token": "belief", "label": "Belief"},
]
const WARD_FOCUS_HEAD := "Focus"
const WARD_FOCUS_TOOLTIP := "Where this ward's spare hands go: food, crafts, teaching or rites."
## The focuses only idle workers carry out, and what the mark beside the picker says when there are none.
const WARD_FOCUS_NOBODY_TIPS := {
	3: "No idle workers to teach.\nTake some off other work.",
	4: "No idle workers for rites.\nTake some off other work.",
}

# Command actions (spelled by `Main.format_tribe_command`).
const COMMAND_CITY_FOCUS := "city_focus"
const COMMAND_CITY_JOIN := "city_join"

# Inside a city the people are wards, not a tribe: every phrase a ward can show that says "tribe" has a city twin
# (the city and its tribe are the same bands, so the city wording REPLACES the tribe's on a ward).
const CITY_LINE_FORMAT := "%s · %d wards"
const CITY_LED_MAYOR_FORMAT := "Led by Mayor %s"
const CITY_LED_ASSEMBLY_FORMAT := "Led by the city assembly: %s speaks"
const CITY_WARDS_CHIP_FORMAT := "%d wards"
const CITY_SCOUT_READONLY_FORMAT := "+%d tiles · set by the city"
const CITY_SCOUT_READONLY_TOOLTIP := "One range for the whole city, set on the city's page."
const CITY_FOR_MARK := "for the city"
const CITY_FOR_TOOLTIP := "These hands were levied by the city, not set by this ward."
const CITY_FOR_FORMAT := "%d for the city"
const CITY_CREW_FOR := "for the city"
const CITY_CREW_TIP_FORMAT := "%s: %d at home, %d for the city, %d idle"

# The page's words.
const CITY_SUBTITLE_FORMAT := "%d wards"
const CITY_SUBTITLE_ONE := "1 ward"
## **A NAME THAT SAYS WHICH ONE** (`TribeRoster.city_title` / `qualified_band_name`). A tribe's wire name already ends
## in `TRIBE_NAME_SUFFIX`.
const CITY_LABEL_FORMAT := "%s City"
const BAND_TITLE_FORMAT := "%s band"
const BAND_WORD := "band"
const TRIBE_NAME_SUFFIX := " tribe"

# ---- renaming a tribe or city -----------------------------------------------------------------------------
const COMMAND_RENAME := "tribe_rename"
const RENAME_KEY := "name"
## The bare name's cap in the header field.
const RENAME_MAX_LENGTH := 24
const RENAME_GLYPH := "✎"
const RENAME_TIP := "Rename"
const RENAME_COMMAND_MESSAGE := "Name sent."
const CITY_ZONE_TAB := "City"
const CITY_ZONE_MARK := "city_stage"
const WARDS_HEAD := "Wards"
const WARD_NAME_FORMAT := "%s ward"
const CITY_FAILING_FORMAT := "Failing: short of %s · %d turns left"
const CITY_FAILING_ONE_TURN := "Failing: short of %s · 1 turn left"
const CITY_FAILING_TOOLTIP := "The wards together miss what a city needs.\nMeet it again before the turns run out, or the city falls."
const CITY_PAGE_META := "city_page"
const CITY_FAILING_META := "city_failing_line"
const WARD_FOCUS_PICKER_META := "ward_focus_picker"
const WARD_FOCUS_NOBODY_META := "ward_focus_nobody"
## Fold keys of a city page's ward lines are `c<city_id>:<band_id>`, so a city and a tribe never share one.
const CITY_FOLD_KEY_PREFIX := "c"
## The faction page's band boxes (the tribe page's, over every band) key their folds `f<band_id>`, so the page never
## shares a fold with a tribe's or a city's.
const FACTION_FOLD_KEY_PREFIX := "f"
## The orb's flag glyph on a faction band box's head, meta-tagged with the band's worst attention severity.
const FACTION_BOX_FLAG_META := "faction_box_flag"

# Titles (§6): a ward's leader is an Alderman or a Ward council; the seat ward's is the Mayor or City assembly.
const ALDERMAN_FORMAT := "Alderman %s"
const WARD_COUNCIL_FORMAT := "Ward council — %s speaks"
const MAYOR_FORMAT := "Mayor %s"
const CITY_ASSEMBLY_LEADER_FORMAT := "City assembly — %s speaks"

# The join offer and its clock.
const JOIN_OFFER_LABEL_FORMAT := "%s can join %s"
const JOIN_OFFER_DETAIL := "Joins the city"
const JOIN_CLOCK_FORMAT := "joins in %d turns unless it moves"
const JOIN_CLOCK_ONE := "joins in 1 turn unless it moves"
const JOIN_NOW_LABEL := "Join now"
const JOIN_NOW_TOOLTIP := "Join the city at once. Moving the band instead keeps it out."
const JOIN_BAND_LINE_FORMAT := "Can join %s — %s"
const JOIN_BAND_LINE_META := "city_join_line"
## The orb block's flag and the action its one button reports.
const ORB_JOIN_FLAG := "city_join"
const ORB_JOIN_ACTION := "join"
const ORB_JOIN_KIND := "city_join_offer"

# ---- "Toward <stage>": the settlement's next stage and what it still asks (`settlement_progress`) ---------------------
## The cohort's key and the block's fields; a `*_need` of 0 means the stage does not ask that criterion.
const KEY_SETTLEMENT_PROGRESS := "settlement_progress"
const SP_STAGE_ID := "stage_id"
const SP_STAGE_LABEL := "stage_label"
const SP_STAGE_ICON := "stage_icon"
const SP_PEOPLE := "people"
const SP_PEOPLE_NEED := "people_need"
const SP_PEOPLE_LINKED := "people_linked"
const SP_STORE_NEED_LABEL := "store_need_label"
const SP_STORE_NEED_RUNG := "store_need_rung"
const SP_STORE_HAVE_LABEL := "store_have_label"
const SP_STORE_MET := "store_met"
const SP_STORE_BUILD_FRACTION := "store_build_fraction"
const SP_FOOD := "food"
const SP_FOOD_NEED := "food_need"
const SP_BELIEF := "belief"
const SP_BELIEF_NEED := "belief_need"
## Handles: the block (valued with the stage id), each criterion row (valued with its id), each row's bar (valued with its fraction).
const SETTLEMENT_BLOCK_META := "settlement_progress_block"
const SETTLEMENT_ROW_META := "settlement_progress_row"
const SETTLEMENT_BAR_META := "settlement_progress_bar"
const SETTLEMENT_NOTE_META := "settlement_progress_note"
const SETTLEMENT_MARK_META := "settlement_progress_done_mark"
const SETTLEMENT_ROW_PEOPLE := "people"
const SETTLEMENT_ROW_STORE := "store"
const SETTLEMENT_ROW_FOOD := "food"
const SETTLEMENT_ROW_BELIEF := "belief"
## Words.
const SETTLEMENT_HEADER_FORMAT := "Toward %s"
const SETTLEMENT_PEOPLE_LABEL := "People"
const SETTLEMENT_FOOD_LABEL := "Food stored"
const SETTLEMENT_BELIEF_LABEL := "Belief at the gathering place"
const SETTLEMENT_FIGURE_FORMAT := "%d / %d"
const SETTLEMENT_UNLINKED_FORMAT := "%d more in bands not linked yet"
const SETTLEMENT_STORE_MET_FORMAT := "%s"
const SETTLEMENT_STORE_BUILDING_FORMAT := "%s · building"
const SETTLEMENT_STORE_NEEDED_FORMAT := "Needs a %s"
const SETTLEMENT_STORE_HAS_FORMAT := "(has %s)"
const SETTLEMENT_DONE_MARK := "✓"
## Geometry: the stage mark's box and size, the bar's height and corner radius, the font of a quiet note.
const SETTLEMENT_ICON_BOX := 22.0
const SETTLEMENT_ICON_FONT_SIZE := 16
const SETTLEMENT_BAR_HEIGHT := 6.0
const SETTLEMENT_BAR_RADIUS := 3
const SETTLEMENT_NOTE_FONT_SIZE := 11
const SETTLEMENT_ROW_SEPARATION := 2
const SETTLEMENT_BLOCK_SEPARATION := 6

# ---- THE BOX GRID, THE GUARD BOX, THE DEFENCE AND BANDS BOXES (#980) -----------------------------------------
## A box never draws narrower than this, so the grid's column count is `floor((zone + sep) / (BOX_MIN_WIDTH + sep))`.
const BOX_MIN_WIDTH := 124.0
const BOX_SEPARATION := 8
## What a box's stylebox (`HudStyle.role_card_stylebox`) takes off its width on each side: the border and its padding.
const BOX_INNER_SLACK := 4.0
const BOX_ROW_SEPARATION := 3
## A side dock's zone: the 440px card less the 12px inset on each side. Used until the controller hands the real width.
const FALLBACK_ZONE_WIDTH := 416.0
## Extra width a clipped name link keeps beyond its measured text, so a whole name is not cut by rounding.
const NAME_LINK_SLACK := 4.0
const BOX_GRID_META := "tribe_box_grid"
const BOX_ROW_META := "tribe_box_row"
const GUARD_BOX_META := "tribe_guard_box"
const DEFENCE_BOX_META := "tribe_defence_box"
const DEFENCE_BAR_META := "tribe_defence_bar"
const DEFENCE_SOLDIERS_META := "tribe_defence_soldiers"
const GUARD_LINK_NODE := "GuardLink"
const GUARD_WALKING_NODE := "GuardWalking"
const GUARD_BOX_NODE := "GuardBox"
const MILITIA_ROW_NODE := "MilitiaRow"
const MILITIA_ALERT_NODE := "MilitiaShortAlert"
## The key row's swatch edge, and its gap to the word.
const DEFENCE_KEY_SWATCH := Vector2(8.0, 8.0)
const DEFENCE_KEY_SEPARATION := 4
const DEFENCE_KEY_GAP := 10
const DEFENCE_NAME_META := "tribe_defence_name"
