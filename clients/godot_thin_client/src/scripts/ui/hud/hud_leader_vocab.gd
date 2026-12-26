class_name HudLeaderVocab

## **THE LEADER SCREENS' WIRE KEYS, WORDS AND SIZES** (#956, `.claude/rules/client/leaders.md`): the leader
## block, the NEXT LEADER bar, the "Who leads X?" picker, the "Where should X lead?" panel, the faction
## page's Leaders tab, the turn orb's two rows and the event dock's two lines. Every on-screen word of
## these surfaces is spelled here.

# ---- wire keys of the `leaders` rows (`native/src/dict/leaders.rs`) ------------------------------------------
const KEY_ID := "id"
const KEY_NAME := "name"
const KEY_SPECIALTY := "specialty"
const KEY_SPECIALTY_WORD := "specialty_word"
const KEY_EXPERIENCE := "experience"
const KEY_HOME_KIND := "home_kind"
const KEY_HOME_ID := "home_id"
const KEY_HOME_NAME := "home_name"
const KEY_POST_KIND := "post_kind"
const KEY_POST_ID := "post_id"
const HOME_BAND := 1
const HOME_TRIBE := 2
const HOME_CITY := 3
const POST_POOL := 0
const POST_BAND := 1
const POST_TRIBE := 2

# ---- wire keys of the cohort rows ----------------------------------------------------------------------------
const KEY_LEADER_ID := "leader_id"
const KEY_LEADERS_EARNED := "leaders_earned"
const KEY_TRIBE_LEADER_ID := "tribe_leader_id"
const KEY_TRIBE_LEADER_ACTING := "tribe_leader_acting"
const KEY_TRIBE_LEADER_TURNS := "tribe_leader_acting_turns_left"
const KEY_TRIBE_PRACTICE := "tribe_leadership_practice"
const KEY_TRIBE_THRESHOLD := "tribe_leadership_threshold"
const KEY_TRIBE_LEADER_KIND := "tribe_leader_kind"
const KEY_BAND_PRACTICE := "leadership_practice"
const KEY_BAND_THRESHOLD := "leadership_threshold"

const NO_LEADER := 0

# ---- the command ---------------------------------------------------------------------------------------------
const CMD_VERB := "assign_leader"
const CMD_FACTION := "faction"
const CMD_LEADER := "leader"
const CMD_BAND := "band"
const CMD_TRIBE := "tribe"
const CMD_FILL := "fill"
const CMD_MESSAGE := "Leader assignment sent."

# ---- titles: a post's title, lowercase as it reads inside a sentence -----------------------------------------
const TITLE_CHIEF := "chief"
const TITLE_ELDERS := "elders' council speaker"
const TITLE_ALDERMAN := "alderman"
const TITLE_WARD_COUNCIL := "ward council speaker"
const TITLE_PARAMOUNT := "paramount chief"
const TITLE_CHIEFS_COUNCIL := "council of chiefs speaker"
const TITLE_MAYOR := "Mayor"
const TITLE_CITY_ASSEMBLY := "city assembly speaker"
## The chip word per specialty token (`LeaderSpecialty::token`).
const SPECIALTY_CHIPS := {"civic": "Civic"}

# ---- the leader block -----------------------------------------------------------------------------------------
const BLOCK_SUB_FORMAT := "%s · %s"
const BLOCK_ACTING_SUB := "Leads until you choose"
const BLOCK_TURNS_FORMAT := "Takes the post in %d turns"
const BLOCK_TURNS_ONE := "Takes the post in 1 turn"
const CHANGE_BUTTON := "Change…"
const CHOOSE_BUTTON := "Choose…"
const NO_LEADER_NAME := "No leader yet"

# ---- the NEXT LEADER bar ----------------------------------------------------------------------------------------
const BANK_HEAD := "NEXT LEADER"
const BANK_FIGURE_FORMAT := "%d of %d"
const BANK_TIP_BAND := "Earned by work that needs organising"
const BANK_TIP_TRIBE := "Earned by the works this tribe orders"
const BANK_TIP_CITY := "Earned by the works this city orders"
## One word per source, in `HudFormat.CHIEF_SOURCE_KEYS` order.
const BANK_SOURCE_WORDS := ["builds", "splits", "herding", "settling"]
const BANK_KEY_FORMAT := "%s %d"
const BANK_KEY_SEPARATOR := " · "

# ---- shared by the sheets --------------------------------------------------------------------------------------
const CHIP_ALL_FORMAT := "All %d"
const CHIP_KIND_FORMAT := "%s %d"
const CLOSE_GLYPH := "✕"
const CLOSE_TIP := "Close"
const NOT_NOW := "Not now"
const MAKE_FORMAT := "Make %s %s"
const EXPERIENCE_WORD := "Experience"
const WHERE_POST_FORMAT := "%s of %s"
const WHERE_POOL := "In the pool"
const FROM_FORMAT := "From %s"
const AT_HOME := " · at home"
const HOME_SHORT := " · home"
const JOIN := " · "

# ---- the picker ------------------------------------------------------------------------------------------------
const PICK_TITLE_FORMAT := "Who leads %s?"
const PICK_NOW_ACTING_FORMAT := "%s leads until you choose, and still leads %s"
const PICK_NOW_FORMAT := "%s leads now and would go to the pool"
const PICK_GROUP_BANDS := "LEADING ITS BANDS"
const PICK_GROUP_WARDS := "LEADING ITS WARDS"
const PICK_GROUP_POOL := "IN THE POOL"
const PICK_GROUP_ELSEWHERE := "LEADING ELSEWHERE"
const PICK_CHOOSE := "Choose a leader"

# ---- the fill strip ---------------------------------------------------------------------------------------------
const FILL_TITLE_FORMAT := "Who leads %s in %s’s place?"
const FILL_NEW_NAME := "Someone new"
const FILL_NEW_SUB := "Very inexperienced"
const FILL_SUB_FORMAT := "%s %d"
const FILL_ALL_FORMAT := "All %d in the pool…"
const FILL_BEST_FORMAT := "Show the best %d"
const FILL_TOP := 3
## `fill` value of the "Someone new" chip: the command then carries no `fill` and the sim raises one.
const FILL_NEW := -1

# ---- the assign panel -------------------------------------------------------------------------------------------
const ASSIGN_TITLE_FORMAT := "Where should %s lead?"
const ASSIGN_SUB_FORMAT := "%s · experience %d · from %s"
const ASSIGN_SUB_LEADS_FORMAT := " · leads %s now"
const ASSIGN_SEARCH_PLACEHOLDER := "Find a place or its leader"
const TYPE_ALL := "all"
const TYPE_CITY := "city"
const TYPE_TRIBE := "tribe"
const TYPE_BAND := "band"
const TYPE_LABELS := {TYPE_CITY: "Cities", TYPE_TRIBE: "Tribes", TYPE_BAND: "Bands"}
const CAP_FOUND := "FOUND"
const CAP_NONE_FOUND := "NOTHING BY THAT NAME"
const CAP_NEEDS := "NEEDS A LEADER"
const CAP_HELP := "WHERE THEY WOULD HELP MOST"
const CAP_EVERYWHERE := "EVERYWHERE"
const HELP_MOST_COUNT := 5
const GROUP_WARDS_FORMAT := "%d wards"
const GROUP_WARDS_ONE := "1 ward"
const GROUP_BANDS_FORMAT := "%d bands"
const GROUP_BANDS_ONE := "1 band"
const GROUP_HOME := " · their home"
const ARROW_OPEN := "▾"
const ARROW_CLOSED := "▸"
const EARNS_FIRST_FORMAT := "Earns its first one: %d of %d"
const WHO_EXP_FORMAT := "%s · %d"
const DIFF_MORE_FORMAT := "+%d experience"
const DIFF_LESS_FORMAT := "−%d experience"
const DIFF_SAME := "same experience"
const RESULT_PICK := "Pick a place."
const RESULT_POOL_FORMAT := "%s goes to the pool."
const RESULT_STAYS_FORMAT := "%s stays with %s."

# ---- the faction page's Leaders tab -----------------------------------------------------------------------------
const ZONE_TAB := "Leaders"
const TAB_SEARCH_PLACEHOLDER := "Find a leader or place"
const TAB_GROUP_POOL := "IN THE POOL"
const TAB_GROUP_LEADING := "LEADING"
const TAB_FROM_FORMAT := "from %s"
const TAB_ROW_SUB_FORMAT := "%s · %s"
const ASSIGN_BUTTON := "Assign"
const MOVE_BUTTON := "Move"

# ---- the turn orb and the event dock ----------------------------------------------------------------------------
const ORB_NEEDED_KIND := "leader_needed"
const ORB_RISEN_KIND := "leader_risen"
const ORB_NEEDED_FORMAT := "%s needs a leader"
const ORB_NEEDED_DETAIL_FORMAT := "%s takes the post in %d turns"
const ORB_NEEDED_DETAIL_ONE := "%s takes the post in 1 turn"
const ORB_RISEN_FORMAT := "%s, %s"
const ORB_RISEN_DETAIL_FORMAT := "Has risen in %s and joined the pool"
const ORB_SEE := "See"
const EVENT_ROSE := "leader_rose"
const EVENT_POSTED := "leader_posted"
const EVENT_LEADER_TOKEN := "leader="
const EVENT_ROSE_ARTICLE := ", a "
const EVENT_ROSE_ARTICLE_SHORT := ", "
const EVENT_ROSE_TAIL := " and joined the pool"

# ---- sizes ------------------------------------------------------------------------------------------------------
const SHEET_WIDTH := 700.0
const PICK_SHEET_HEIGHT := 720.0
const ASSIGN_SHEET_HEIGHT := 760.0
## Room the sheet keeps to the window's edges when the window is shorter or narrower than its fixed size.
const SHEET_MARGIN := 24.0
const SHEET_PADDING := 16.0
const SHEET_SEPARATION := 12
const SCRIM_COLOR := Color(0.0, 0.0, 0.0, 0.45)
const TITLE_FONT_SIZE := 17
const NAME_FONT_SIZE := 15
const BODY_FONT_SIZE := 13
const SMALL_FONT_SIZE := 12
const CAP_FONT_SIZE := 11
const GAP := 8
const TIGHT_GAP := 2
const ROW_GAP := 10
const ROW_PADDING := 8.0
const PICK_ROW_HEIGHT := 56.0
const PICK_PORTRAIT := 44.0
const PICK_NAME_WIDTH := 220.0
const PICK_EXP_WIDTH := 120.0
const BAR_HEIGHT := 6.0
const BANK_BAR_HEIGHT := 8.0
const BANK_PART_GAP := 1
const ASSIGN_ROW_HEIGHT := 52.0
const ASSIGN_NAME_WIDTH := 200.0
const ASSIGN_PORTRAIT := 34.0
const ASSIGN_WHO_PORTRAIT_SLOT := 34.0
const ASSIGN_PORTRAIT_FACE := 48.0
const ASSIGN_TREE_INDENT := 22.0
const ASSIGN_GROUP_HEIGHT := 30.0
const ARROW_WIDTH := 14.0
const UNPICKABLE_ALPHA := 0.6
const FILL_CHIP_WIDTH := 154.0
const FILL_CHIP_WIDE := 208.0
const FILL_CHIP_HEIGHT := 46.0
const FILL_PORTRAIT := 28.0
const FILL_SCROLL_HEIGHT := 226.0
## The most of the window the opened strip may take.
const FILL_SCROLL_SHARE := 0.3
const TAB_ROW_HEIGHT := 48.0
const TAB_PORTRAIT := 36.0
const CHIP_PADDING_H := 10
const CHIP_PADDING_V := 3

# ---- node metas (the harness's stable handles) ------------------------------------------------------------------
const SHEET_NAME := "LeaderSheet"
const BLOCK_BUTTON_META := "leader_block_button"
const BANK_META := "leader_bank"
const CLOSE_META := "leader_sheet_close"
const APPLY_META := "leader_sheet_apply"
const NOT_NOW_META := "leader_sheet_not_now"
const ROW_META := "leader_pick_row"
const PLACE_ROW_META := "leader_place_row"
const GROUP_ROW_META := "leader_group_row"
const CHIP_META := "leader_chip"
const FILL_META := "leader_fill"
const FILL_MORE_META := "leader_fill_more"
const SEARCH_META := "leader_search"
const RESULT_META := "leader_result"
const TAB_ITEM_META := "leader_tab_item"
const TAB_ROW_META := "leader_tab_row"
const TAB_BUTTON_META := "leader_tab_button"

## `first letter upper` of a title, leaving the rest as spelled.
static func cap(text: String) -> String:
	return text.left(1).to_upper() + text.substr(1) if text != "" else text
