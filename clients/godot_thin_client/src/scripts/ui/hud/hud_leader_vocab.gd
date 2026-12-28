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
## `[{specialty, specialty_word, points, help, help_at_home}]`, the kinds with points above 0; `help` and
## `help_at_home` are shares (0.31 = 31%).
const KEY_EXPERIENCE_BY_KIND := "experience_by_kind"
const KEY_POINTS := "points"
## The stage of life the leader is in, one of `STAGE_WORDS`' keys.
const KEY_STAGE := "stage"
const KEY_HELP := "help"
const KEY_HELP_AT_HOME := "help_at_home"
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
const HOME_UNIT := 4
const POST_UNIT := 3
const SPECIALTY_MILITARY := "military"
const SPECIALTY_CIVIC := "civic"
const SPECIALTY_RELIGIOUS := "religious"
const SPECIALTY_ENGINEER := "engineer"
const SPECIALTY_EDUCATION := "education"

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
## The kinds a band (or its tribe) can earn, in display order: `[{specialty, specialty_word, practice, threshold}]`.
const KEY_LEADER_BANKS := "leader_banks"
const KEY_TRIBE_LEADER_BANKS := "tribe_leader_banks"
const KEY_PRACTICE := "practice"
const KEY_THRESHOLD := "threshold"
## What the leaders over a band give it: `[{specialty, specialty_word, help, from_band_leader, from_tribe_leader}]`.
const KEY_LEADER_HELP := "leader_help"
const KEY_FROM_BAND_LEADER := "from_band_leader"
const KEY_FROM_TRIBE_LEADER := "from_tribe_leader"

const NO_LEADER := 0

# ---- the command ---------------------------------------------------------------------------------------------
const CMD_VERB := "assign_leader"
const CMD_FACTION := "faction"
const CMD_LEADER := "leader"
const CMD_BAND := "band"
const CMD_TRIBE := "tribe"
const CMD_FILL := "fill"
const CMD_UNIT := "unit"
const CMD_POOL := "pool"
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
const SPECIALTY_CHIPS := {SPECIALTY_CIVIC: "Civic", SPECIALTY_MILITARY: "Military",
	SPECIALTY_RELIGIOUS: "Religious", SPECIALTY_ENGINEER: "Engineer", SPECIALTY_EDUCATION: "Education"}

# ---- life stage -----------------------------------------------------------------------------------------------
const STAGE_OLD := "old"
const STAGE_WORDS := {"young_adult": "Young Adult", "middle_aged": "Middle Aged", STAGE_OLD: "Old"}
const OLD_TIP := "Old, and could die any turn.\nChoose who follows them."
const STAGE_META := "leader_stage"

# ---- statistics and the units a headquarters handles --------------------------------------------------------
## Which statistics there are is configuration: the `leaders` section names them, and no client code does.
const KEY_STATISTICS := "statistics"
const KEY_FILL := "fill"
const KEY_DESCRIPTION := "description"
const KEY_ARMY := "army"
const KEY_ARMY_UNITS := "units"
const KEY_ARMY_RANGE := "range_hexes"
const UNIT_HQ_UNITS_KEY := "hq_units"
const UNIT_HQ_LIMIT_KEY := "hq_units_limit"
const ANSWER_UNITS_LIMIT := "units_limit"
const STAT_LINES_PER_COLUMN := 3
const STAT_FONT_SIZE := 11
const STAT_BAR_WIDTH := 48.0
const STAT_BAR_HEIGHT := 5.0
const STAT_NAME_GAP := 6
const STAT_COLUMN_GAP := 10
const STATS_NAME := "LeaderStatBars"
const STAT_META := "leader_statistic"
## The word a headquarters' count of the units under it goes by.
const UNIT_WORD := "unit"
const HQ_UNITS_FORMAT := "%d of %s"
const HQ_UNITS_TIP := "%s handles %s well here.\nPast that, each gets less help. Empty units do not count."
const HQ_UNITS_NAME := "HqUnits"
const FOOT_HANDLES_FORMAT := "Handles %s."

# ---- what a leader gives --------------------------------------------------------------------------------------
## What each kind helps, as the screens name it. Military help is the army's own figure.
const HELP_WORDS := {SPECIALTY_CIVIC: "Reach", SPECIALTY_RELIGIOUS: "Belief", SPECIALTY_ENGINEER: "Crafting",
	SPECIALTY_EDUCATION: "Teaching"}
const HELP_SHARE_PERCENT := 100.0
const HELP_FORMAT := "%s +%d%%"
const HELP_AT_HOME_FORMAT := "%s at home"
const HELP_PART_FORMAT := "%s %d%%"
const HELP_WHOSE_FORMAT := "%s: %s, %s"

# ---- the leader block -----------------------------------------------------------------------------------------
const BLOCK_SUB_FORMAT := "%s · %s"
## **THE ONE WORDING FOR A STAND-IN** (`takes_over`): the post is shown empty and this says who fills it.
const TAKES_OVER_FORMAT := "%s takes over in %d turns"
const TAKES_OVER_ONE := "%s takes over in 1 turn"
const REPLACE_BUTTON := "Replace…"
const CHOOSE_BUTTON := "Choose…"
const NO_LEADER_NAME := "No leader yet"
## A tribe's or city's empty post, by its kind (`TYPE_TRIBE` / `TYPE_CITY`).
const NO_GOVERNMENT_LEADER := {"tribe": "No tribe leader", "city": "No city leader"}

# ---- the NEXT LEADER bar ----------------------------------------------------------------------------------------
const BANK_HEAD := "NEXT LEADER"
const BANK_FIGURE_FORMAT := "%d of %d"
const BANK_TIP_BAND := "Earned by work that needs organising"
const BANK_TIP_TRIBE := "Earned by the works this tribe orders"
const BANK_TIP_CITY := "Earned by the works this city orders"
const BANK_TIP_MILITARY := "Earned when this band’s militia or war parties fight"
const BANK_TIP_RELIGIOUS := "Earned by keeping a monument"
const BANK_TIP_RELIGIOUS_CITY := "Earned by keeping a monument, and by a Belief focus where one stands"
const BANK_TIP_ENGINEER := "Earned by finishing crafted goods"
const BANK_TIP_EDUCATION := "Earned by a Learning focus"
## Each kind's `HudSprites` mark in the NEXT LEADER row.
const BANK_ICONS := {SPECIALTY_CIVIC: "chief", SPECIALTY_MILITARY: "warrior", SPECIALTY_RELIGIOUS: "monument",
	SPECIALTY_ENGINEER: "crafter", SPECIALTY_EDUCATION: "writing"}
## One word per source, in `HudFormat.CHIEF_SOURCE_KEYS` order.
const BANK_SOURCE_WORDS := ["builds", "splits", "herding", "settling", "tribe"]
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
const PICK_GROUP_NOW := "LEADING NOW"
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
const ASSIGN_SUB_FORMAT := "%s · experience %d"
const ASSIGN_SUB_FROM_FORMAT := " · from %s"
const ASSIGN_SUB_LEADS_FORMAT := " · leads %s now"
const ASSIGN_SEARCH_PLACEHOLDER := "Find a place or its leader"
const TYPE_ALL := "all"
const TYPE_CITY := "city"
const TYPE_TRIBE := "tribe"
const TYPE_BAND := "band"
const TYPE_UNIT := "unit"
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
const DIFF_KIND_MORE_FORMAT := "+%d %s"
const DIFF_KIND_LESS_FORMAT := "−%d %s"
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
const ORB_OLD_KIND := "leader_grown_old"
const ORB_DIED_KIND := "leader_died_of_age"
const ORB_OLD_FORMAT := "%s has grown old"
const ORB_DIED_FORMAT := "%s has died"
const ORB_SUCCESSOR_FORMAT := "%s leads %s now"
const ORB_NEEDED_FORMAT := "%s needs a leader"
const ORB_RISEN_FORMAT := "%s, %s"
const ORB_RISEN_DETAIL_FORMAT := "Has risen in %s and joined the pool"
const ORB_SEE := "See"
const EVENT_ROSE := "leader_rose"
const EVENT_POSTED := "leader_posted"
const EVENT_LEADER_TOKEN := "leader="
const EVENT_OLD := "leader_old"
## Detail tokens of the old-age and death lines. A name may hold spaces, so it runs to the token after it
## (`next_name` to the end).
const EVENT_NAME_TOKEN := "name="
## Whichever of these comes first after `name=` ends it.
const EVENT_NAME_ENDS: Array[String] = [" cause=", " post="]
const EVENT_NEXT_NAME_TOKEN := "next_name="
const EVENT_BAND_TOKEN := "band="
const EVENT_CAUSE_KEY := "cause"
const EVENT_CAUSE_AGE := "age"
const EVENT_CAUSE_SUDDEN := "sudden"
const EVENT_POST_KEY := "post"
const EVENT_POST_BAND := "band"
const EVENT_POST_TRIBE := "tribe"
const EVENT_POST_UNIT := "unit"
const EVENT_POST_POOL := "pool"
## The articles the sim's line puts before the kind, longest first.
const EVENT_ROSE_ARTICLES := [", an ", ", a "]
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
## A NEXT LEADER cell: the icon over its bar, every cell the same size.
const BANK_ICON_SIZE := 28.0
const BANK_CELL_WIDTH := 36.0
const BANK_CELL_GAP := 10
const DETAILS_COLUMN_GAP := 16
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
const FILL_CHIP_HEIGHT := 60.0
const FILL_PORTRAIT := 28.0
const FILL_SCROLL_HEIGHT := 226.0
## The most of the window the opened strip may take.
const FILL_SCROLL_SHARE := 0.3
const TAB_ROW_HEIGHT := 48.0
const TAB_PORTRAIT := 36.0
const CHIP_PADDING_H := 10
const CHIP_PADDING_V := 3

# ---- one leader's details ---------------------------------------------------------------------------------------
const OPEN_TIP_FORMAT := "Open %s"
const DETAILS_HELP_FORMAT := "Help in battle %s"
const DETAILS_RANGE_FORMAT := "Command range %s"
const ASSIGN_ELLIPSIS_BUTTON := "Assign…"
const DETAILS_SHEET_WIDTH := 440.0
const DETAILS_PORTRAIT := 80.0
const DETAILS_HEAD_NAME := "LeaderDetailsHead"
const DETAILS_BODY_NAME := "LeaderDetailsBody"
const DETAILS_NOTE_NAME := "LeaderDetailsNote"
const DETAILS_KINDS_NAME := "LeaderDetailsKinds"
const DOOR_META := "leader_door"
const DETAILS_REPLACE_META := "leader_details_replace"
const DETAILS_POOL_META := "leader_details_pool"
const DETAILS_ASSIGN_META := "leader_details_assign"

# ---- node metas (the harness's stable handles) ------------------------------------------------------------------
const SHEET_NAME := "LeaderSheet"
const BLOCK_BUTTON_META := "leader_block_button"
const BANK_META := "leader_bank"
const BANK_KIND_META := "leader_bank_kind"
const BANK_ROW_NAME := "LeaderBankRow"
const CLOSE_META := "leader_sheet_close"
const APPLY_META := "leader_sheet_apply"
const NOT_NOW_META := "leader_sheet_not_now"
const ROW_META := "leader_pick_row"
const HOLDER_ROW_META := "leader_holder_row"
## A picker section's head: whether it is folded, and its caption.
const PICK_SECTION_META := &"leader_pick_section"
const PICK_SECTION_LABEL_META := "leader_pick_section_label"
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

# ---- army leaders and headquarters (#956): the detail column ---------------------------------------------------
const UNIT_NO_LEADER := "No leader"
const UNIT_LEADER_SUB_FORMAT := "%s · experience %d"
const HQ_NO_LEADER_SUB := "Gives no help until it has one"
const SOLDIER_NO_LEADER_SUB := "No help of its own"
const NOTE_SHAKEN := "Shaken: lost its leader in this battle."
const NOTE_MARCH_LED := "Marching. Can be changed when they are home."
const NOTE_MARCH_NOBODY := "Nobody else marching can take over."
const NOTE_IN_BATTLE := "In a battle. Can be changed when it ends."
## A unit off every camp of its people, arrived and standing there.
const NOTE_AWAY := "Away from camp. Can be changed when they are back."
const NOTE_AWAY_NOBODY := "Away from camp. Nobody here can take over."
## Off camp with a leader beside them: they can be replaced, and not yet sent home.
const NOTE_AWAY_POOL := "Away from camp. They can go to the pool when they are back."
const SEND_TO_POOL := "Send to the pool"
const CAP_LEADERSHIP := "LEADERSHIP"
const CAP_SOLDIERS := "SOLDIERS"
const CAP_LOCATION := "LOCATION"
const STATIONED_FORMAT := "Garrisoned at %s"
const HQ_AT_FORMAT := "Headquarters at %s"
const HQ_WITH_FORMAT := "Headquarters with %s"
const HQ_IN_FIELD := "Headquarters in the field"
const SPOT_MARCHING := "Marching"
const SPOT_WALKING_FORMAT := "Walking to %s · %s"
const SPOT_MOVING_FORMAT := "On the move · %s"
const TURN_ONE := "1 turn"
const TURNS_FORMAT := "%d turns"
const STAFF_FORMAT := "%s at this headquarters"
const PERSON_ONE := "1 person"
const PEOPLE_FORMAT := "%d people"
const EXPOSED_FORMAT := "Enemy %s away, and no %s here to guard it"
const ENEMY_NEAR_FORMAT := "Enemy %s away"
const ENEMY_HERE := "The enemy stands here"
const EXPOSED_HERE_FORMAT := "The enemy stands here, and no %s guards it"
const HEX_WORD := "hex"
const HEXES_WORD := "hexes"
const MOVE_BUTTON_TEXT := "Move…"
const MOVE_BUTTON_TOOLTIP := "Move: stand on any dry hex"
const MOVE_MARK := "move"
const LOCATION_ICON_SIZE := 24
const LOCATION_BUTTON_SIZE := Vector2(40.0, 36.0)
const CAP_COMMAND_RANGE := "COMMAND RANGE"
const RANGE_TIP := "Units within this range get all of their leader’s help"
const SPLIT_PREFIX_FORMAT := "%s: %s"
const SPLIT_IN_FORMAT := "%d in range"
const SPLIT_FADING_FORMAT := "%d further out, less help"
const SPLIT_OUT_FORMAT := "%d too far"
const CAP_HELP_IN_BATTLE := "HELP IN BATTLE"
const HELP_TIP_FORMAT := "How much better this %s fights because of its leaders"
const PERCENT_FORMAT := "+%d%%"
const NO_HELP := "No leader helps it yet."
const HELPER_LEADS_FORMAT := "Leads this %s"
const HELPER_TITLE_FORMAT := "%s · %s"
const HELPER_AWAY_FORMAT := "%s away"
const HELPER_OWN_TIP_FORMAT := "Grows as %s gains experience"
const HELPER_OTHER_TIP_FORMAT := "Grows as %s gains experience.\nFull within %s of their headquarters, less further out."
const SAME_HEX := "same hex"
## A chart box's tooltip line per leader above it: name, how far, their command range.
const RANGE_LINE_FORMAT := "%s · %s · full help within %s"
const HELPER_OUT := ", out of range"
## In place of the range words while a led headquarters has no people, which is when it helps nobody.
const HELPER_EMPTY := ", nobody there"
const RANGE_EMPTY := "Nobody at headquarters, so it helps no one."
const HEADQUARTERS_NAME_FORMAT := "%s headquarters"
const HEADQUARTERS_WORD := "headquarters"
const AT_HEADQUARTERS_FORMAT := "%d at headquarters"
const SHOW_ON_MAP := "Show on the map"
const SHOW_ORDER_OF_BATTLE := "Order of battle"
const AUTO_FILL_BUTTON := "Auto-fill leaders…"
const BANK_TIP_UNIT := "Earned by this unit’s battles, won or lost"
const BANK_HEAD_UNIT := "NEXT MILITARY LEADER"

# ---- the boxes, figures and problem stepper ---------------------------------------------------------------------
const BOX_LOST := "Lost its leader"
const BOX_EXPOSED := "Exposed"
const BOX_EMPTY := "Nobody there"
const BOX_OUT_OF_RANGE := "Out of range"
const BOX_MARCHING := "marching"
const BOX_WALKING := "walking"
const BOX_SEPARATOR := " · "
const FIGURE_AT_HQ := "at headquarters"
const FIGURE_LEADERS := "leaders in the army"
const FIGURE_FREE_ONE := "Military Leader free"
const FIGURE_FREE := "Military Leaders free"
const PROBLEM_LOST := "Lost its leader"
const PROBLEM_NONE := "No leader"
const PROBLEM_RANGE := "Out of command range"
const PROBLEM_EXPOSED := "Headquarters exposed"
const PROBLEM_EMPTY := "Nobody at headquarters"
const PROBLEM_LEADERS_FORMAT := "%d leader problems"
const PROBLEM_MIXED_FORMAT := "%d problems"
const PROBLEM_STEP_FORMAT := "%d of %d · %s"
const PROBLEM_SHORT_FORMAT := "%s short"
const PROBLEM_MARK_FORMAT := "⚠ %s"

# ---- the unit picker, the assign panel's units and the post sheets ----------------------------------------------
const PICK_GROUP_MARCHING := "MARCHING WITH THEM"
## The candidates for a unit off camp: only leaders on its hex.
const PICK_GROUP_BESIDE := "WITH THEM"
const PICK_GROUP_UNITS := "LEADING ITS UNITS"
const PICK_SEARCH_PLACEHOLDER := "Find a leader"
const PICK_NOBODY := "NOBODY BY THAT NAME"
const PICK_FIELD_SUB := "In the field: only leaders marching with them can take over"
const PICK_NO_LEADER_SUB := "No leader now"
const PICK_AWAY_SUB := "Away from camp: only leaders standing with them can take over"
const PICK_ONE := "Pick a leader."
const PUT_IN_CHARGE_FORMAT := "Put %s in charge"
const PUT_IN_CHARGE_NONE := "Choose a leader"
const ASSIGN_UNIT_SEARCH := "Find a place, unit or leader"
const CAP_EVERY_ARMY := "EVERY ARMY"
const LEADS_UNIT_FORMAT := "Leads %s"
const UNIT_GROUP_FORMAT := "%s · %s"
const ROW_MARCHING := "Marching"
const ROW_IN_BATTLE := "In a battle"
const ROW_AWAY := "Away from camp"
const EXPERIENCE_FORMAT := "Experience %d"
const FILL_NOBODY_NAME := "Nobody yet"
const FILL_NOBODY_SUB := "No leader"
const FILL_NOBODY_AWAY_SUB := "Until they are home"
const FILL_NOBODY := 0
const FOOT_BATTLE_FORMAT := "+%d%% in battle."
const FOOT_RANGE_FORMAT := "Command range %s: %s in range."
const FOOT_ALL_FORMAT := "all %s"
const FOOT_SOME_FORMAT := "%d of %s"
const FILL_DIALOG_TITLE_FORMAT := "Auto-fill leaders in %s"
const FILL_DIALOG_SUB := "Your most experienced free Military Leaders, headquarters first"
const FILL_DIALOG_CAP := "LEADERS TO PLACE"
const FILL_LEFT_ONE := "1 post stays empty."
const FILL_LEFT_FORMAT := "%d posts stay empty."
const FILL_LEFT_NONE := "Every post has a leader."
const FILL_PLACE_ONE := "Place 1 leader"
const FILL_PLACE_FORMAT := "Place %d leaders"
const STATION_TITLE_FORMAT := "Where should %s stand?"
const STATION_SUB_FORMAT := "Command range: %s"
const STATION_NO_RANGE_SUB := "It has no leader, so no command range"
const STATION_HQ_ONLY := "Headquarters only"
const STATION_WHOLE_FORMAT := "The whole %s"
const STATION_CAP_CAMPS := "YOUR CAMPS"
const STATION_CAP_UNITS := "WITH ONE OF ITS UNITS"
const STATION_SEARCH := "Find a camp"
const STATION_HERE_NOW := "Stands here now"
const STATION_HERE := "Here"
const STATION_AWAY_FORMAT := "%s away"
const STATION_ENEMY_FORMAT := "enemy %s away"
const STATION_ENEMY_HERE := "the enemy stands there"
const STATION_IN_RANGE_FORMAT := "%d of %s in range"
const STATION_HQ_RANGE_FORMAT := "In range of %d of %d headquarters"
const STATION_STAY_FORMAT := "Its %s stay where they are."
const STATION_PICK := "Pick a camp."
const STATION_GO_FORMAT := "Garrison at %s"
const STATION_WITH_GO_FORMAT := "Stand with %s"
const STATION_GO_NONE := "Pick a camp"

# ---- the move pick ------------------------------------------------------------------------------------------------
const MOVE_TITLE_FORMAT := "Where should %s go?"
const MOVE_PROMPT_FORMAT := "Pick any hex. Its %s stay where they are."
const MOVE_HOVER_FORMAT := "%s away · %d of %s in range"
const MOVE_HOVER_BARE_FORMAT := "%s away"
const MOVE_ENEMY_FORMAT := "Enemy %s away"
const MOVE_ENEMY_HERE := "The enemy stands there"
const MOVE_REFUSAL := "Pick dry ground on the map."

# ---- the turn orb and the event dock, army rows --------------------------------------------------------------------
const ORB_LOST_KIND := "leader_unit_lost"
const ORB_EMPTY_KIND := "leader_unit_none"
const ORB_EXPOSED_KIND := "leader_hq_exposed"
const ORB_KINDS := [ORB_NEEDED_KIND, ORB_RISEN_KIND, ORB_LOST_KIND, ORB_EMPTY_KIND, ORB_EXPOSED_KIND,
	ORB_OLD_KIND, ORB_DIED_KIND]
const ORB_LOST_FORMAT := "%s lost its leader"
const ORB_EMPTY_FORMAT := "%s has no leader"
const ORB_EMPTY_DETAIL_FORMAT := "It gives its %s no help"
const ORB_EXPOSED_DETAIL_FORMAT := "Enemy %s away, no %s to guard it"
const ORB_EXPOSED_HERE_FORMAT := "The enemy stands there, no %s to guard it"
const ORB_SHOW := "Show"
const ORB_ASSIGN := "Assign…"
const EVENT_DIED := "leader_died"
const EVENT_OVERRUN := "headquarters_overrun"
const EVENT_SHOW_LINK := "Show"

# ---- army sizes -------------------------------------------------------------------------------------------------------
const UNIT_ROW_HEIGHT := 52.0
const UNIT_SYMBOL_WIDTH := 34.0
const UNIT_NAME_WIDTH := 215.0
const SPLIT_HEIGHT := 9.0
const SPLIT_GAP := 3
const RANGE_FONT_SIZE := 19
const DETAIL_FACE := 52.0
const SPLIT_IN_COLOR := Color(0.80, 0.71, 0.55)
const SPLIT_FADING_COLOR := Color(0.42, 0.35, 0.25)
const CHOOSE_UNIT_NAME := "UnitLeaderChoose"
const MOVE_NAME := "HqMove"
const STATION_NAME := "HqStation"
const SWAP_NAME := "ArmySwap"
const AUTO_FILL_NAME := "AutoFillLeaders"
const BLOCK_NAME := "UnitLeaderBlock"
const HQ_BLOCK_NAME := "HqBlock"
const RANGE_NAME := "CommandRange"
const HELPERS_NAME := "UnitHelpers"
const SOLDIERS_CARD_NAME := "SoldiersCard"
const CARD_TITLE_NAME := "CardTitle"
const LOCATION_BUTTONS_NAME := "LocationButtons"
const UNITS_BELOW_NAME := "UnitsBelow"
const STATION_ROW_META := "leader_station_row"
const FILL_ROW_META := "leader_fill_row"
const UNIT_ROW_META := "leader_unit_row"

## `Company` -> `Companies`, `Squad` -> `Squads`: the plural of a level word the wire names.
static func plural(word: String) -> String:
	# `Corps` is its own plural.
	if word.ends_with("s"):
		return word
	if word.length() > 1 and word.ends_with("y") and not "aeiou".contains(word[word.length() - 2]):
		return word.left(word.length() - 1) + "ies"
	return word + "s"

static func counted(count: int, word: String) -> String:
	return "%d %s" % [count, word if count == 1 else plural(word)]

static func hexes(count: int) -> String:
	return "%d %s" % [count, HEX_WORD if count == 1 else HEXES_WORD]

## How far `to` is from `from` in words, by the map's own distance (`Callable(from, to) -> int`).
static func away(from: Vector2i, to: Vector2i, distance: Callable) -> String:
	if from == to or not distance.is_valid():
		return SAME_HEX
	return HELPER_AWAY_FORMAT % hexes(int(distance.call(from, to)))

static func takes_over(leader_name: String, count: int) -> String:
	return TAKES_OVER_ONE % leader_name if count == 1 else TAKES_OVER_FORMAT % [leader_name, count]

static func turns(count: int) -> String:
	return TURN_ONE if count == 1 else TURNS_FORMAT % count

static func people(count: int) -> String:
	return PERSON_ONE if count == 1 else PEOPLE_FORMAT % count

static func headquarters_name(unit_name: String) -> String:
	return HEADQUARTERS_NAME_FORMAT % unit_name

## `first letter upper` of a title, leaving the rest as spelled.
static func cap(text: String) -> String:
	return text.left(1).to_upper() + text.substr(1) if text != "" else text
