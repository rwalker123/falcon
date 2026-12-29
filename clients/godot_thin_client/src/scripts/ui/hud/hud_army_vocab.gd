class_name HudArmyVocab

## **THE ORDER OF BATTLE -- wire keys, command tokens, words and metrics** (`docs/plan_battles.md`,
## "The order of battle"). Every label, key and size the order-of-battle panel uses lives here, so a
## key is spelled once. All `const` leaves: nothing here holds state.

# ---- The wire: the `army` section (`dict/battles.rs`, `army_to_array`) -------------------------------

const UNIT_ID_KEY := "id"
## The unit above this one; `NO_UNIT` for the root.
const UNIT_PARENT_KEY := "parent"
const UNIT_KIND_KEY := "kind"
const UNIT_LEVEL_KEY := "level"
const UNIT_NAME_KEY := "name"
const UNIT_LEADER_KEY := "leader"
## The band a Squad lives at (a guard of Squad size too) or a war party is drawn from, when `has_home_band`.
const UNIT_HOME_BAND_KEY := "home_band"
const UNIT_HAS_HOME_BAND_KEY := "has_home_band"
## The soldiers actually standing under the unit, and the want its levy is asked for; both summed up the tree.
const UNIT_WARRIORS_KEY := "warriors"
const UNIT_SOLDIERS_WANT_KEY := "soldiers_want"
## The tribe a guard serves (when `has_tribe`) and its government word (`tribe` / `city`).
const UNIT_TRIBE_KEY := "tribe"
const UNIT_HAS_TRIBE_KEY := "has_tribe"
const UNIT_GOVERNMENT_KEY := "government"
const UNIT_OWN_ORDERS_KEY := "own_orders"
const UNIT_ORDERS_FROM_KEY := "orders_from"
const UNIT_DEFENCE_KEY := "defence_share"
const UNIT_FRONT_KEY := "front_order"
const UNIT_PURSUE_KEY := "pursue"
const UNIT_REQUESTED_KEY := "requested"
## The march: `status` is one of the STATUS_* words (a later slice adds more -- shown raw), the rest
## describe an away unit.
const UNIT_STATUS_KEY := "status"
## The sim tick the unit's last battle resolved on (`UnitState.lastBattleTurn`).
const UNIT_LAST_BATTLE_TURN_KEY := "last_battle_turn"
## The turn the unit's current trip began (0 = never left; kept once home). A battle at or after it was fought on this trip.
const UNIT_LEFT_HOME_TURN_KEY := "left_home_turn"
const UNIT_TARGET_BAND_KEY := "target_band"
## The army a unit is chasing (0 for a band target; then `target_name` is the army's name).
const UNIT_TARGET_UNIT_KEY := "target_unit"
const UNIT_TARGET_NAME_KEY := "target_name"
const UNIT_FOOD_TURNS_KEY := "food_turns"
const UNIT_IN_SUPPLY_KEY := "in_supply"
## The battle readings: the battle the unit is in (`NO_BATTLE` none), its group's morale (1 out of battle),
## its mean fatigue and whether its group broke.
const UNIT_BATTLE_KEY := "battle"
const UNIT_HAS_BATTLE_KEY := "has_battle"
const UNIT_MORALE_KEY := "morale"
const UNIT_FATIGUE_KEY := "fatigue"
const UNIT_ROUTED_KEY := "routed"
const NO_BATTLE := 0
const STATUS_HOME := "home"
const STATUS_MARCHING := "marching"
const STATUS_ARRIVED := "arrived"
const STATUS_HOLDING := "holding"
const STATUS_ENGAGED := "engaged"
const STATUS_AWAITING_VICTORY := "awaiting_victory"
const STATUS_RETURNING := "returning"
## A marching unit halted at the camp it marches on, a turn before the battle opens.
const STATUS_AT_GATES := "at_gates"
## A raised unit's first turn, spent in its own camp before it takes a step (#969). It has no heading.
const STATUS_ASSEMBLING := "assembling"
## A unit gathering at, or waiting on, its muster hex (`HudMusterVocab`): still out on a march, so `is_away` holds.
const STATUS_MUSTERING := HudMusterVocab.STATUS_MUSTERING
const ITEM_NAME_KEY := "item"
const ITEM_REQUESTED_KEY := "requested"
const ITEM_DEFAULT_KEY := "is_default"
const ITEM_HAS_KEY := "has"

const NO_UNIT := 0

## The people's box (parent 0), a tribe's or city's guard, a unit bigger than a Squad, a Squad, a temporary war party.
const KIND_ROOT := "root"
const KIND_GUARD := "guard"
const KIND_UNIT := "unit"
const KIND_SQUAD := "squad"
const KIND_WAR_PARTY := "war_party"
## A unit that holds soldiers itself (level 0): a Squad, or a guard still at Squad size. The only ones whose
## want is a stepper and whose equipment request is editable; every other unit shows the totals below it.
const KINDS_HOLDING_SOLDIERS := [KIND_SQUAD, KIND_GUARD]
const LEVEL_SQUAD := 0

# ---- Level marks (APP-6 style) -----------------------------------------------------------------------

## Indexed by level, the last entry standing for every level past the end of the list.
## The NATO size row, one per level 0..7: team dot, squad-sized three dots, then company bars to the army X's.
const LEVEL_MARKS := ["•", "•••", "I", "II", "X", "XX", "XXX", "XXXX"]
## **READINESS TIERS** (`docs/plan_battles.md`, "Decided: Strength, Readiness and the force card (#1003)"): the word an army's
## Readiness reads as, and the colour of a field unit's bar and a camp shield's fill. The sim names the tier of one unit
## (`readiness_word`); a set of units (a camp's home guard, a force) is the Strength-weighted mean of their Readiness, which
## has no word on the wire, so the tier cuts come from the `army_learning` section (`readiness_fresh_at` / `readiness_worn_at`,
## the sim's own `war.*` levers), held below by `apply_learning`.
const READINESS_FRESH := 0
const READINESS_WORN := 1
const READINESS_BATTERED := 2
## The sim's levers as `army_learning` publishes them; set by `apply_learning`, 0 until the first snapshot lands.
static var readiness_fresh_at := 0.0
static var readiness_worn_at := 0.0
static var intel_weapons_tiles := 0
static var intel_wounded_tiles := 0
static var near_breaking_morale := 0.0

## Takes the lever values off the snapshot's `army_learning` dictionary (every key is required: the sim always sends them).
static func apply_learning(learning: Dictionary) -> void:
	readiness_fresh_at = float(learning["readiness_fresh_at"])
	readiness_worn_at = float(learning["readiness_worn_at"])
	intel_weapons_tiles = int(learning["intel_weapons_tiles"])
	intel_wounded_tiles = int(learning["intel_wounded_tiles"])
	near_breaking_morale = float(learning["near_breaking_morale"])

# ---- Command payloads (`unit_order_requested`, spelled by `Main.format_unit_order`) ------------------

const VERB_KEY := "verb"
## `unit_new <faction> <parent>`: an empty unit one size below `parent`.
const VERB_NEW := "new"
## `war_party <faction> <band> <count> <target_band> [food=<turns>]`: the militia's way to war.
const VERB_WAR_PARTY := "war_party"
const VERB_RESIZE := "resize"
const VERB_DISBAND := "disband"
const VERB_RENAME := "rename"
const VERB_ORDERS := "orders"
const VERB_REQUEST := "request"
const VERB_MOVE := "move"
const VERB_MARCH := "march"
const VERB_RECALL := "recall"
const VERB_VICTORY := "victory"
## A unit holding a source: `raze`, or `take band=<id>` (#844).
const VERB_SOURCE := "source"
const PAYLOAD_SOURCE := "source"
const PAYLOAD_SOURCE_ORDER := "source_order"
## `unit_attack <faction> <unit> <enemy_unit>`: send a unit at a SIGHTED army (a chase, not a march on a band).
const VERB_ATTACK := "attack"
## `unit_station <faction> <unit> <band>`: a unit (any size) goes to stand at a member band of its guard's tribe.
const VERB_STATION := "station"
## `unit_headquarters <faction> <unit> at=<x>,<y>|band=<id>|with=<unit>`: where a unit's headquarters goes.
const VERB_HEADQUARTERS := "headquarters"
const PAYLOAD_WITH := "with"
const PAYLOAD_X := "x"
const PAYLOAD_Y := "y"
const MESSAGE_HEADQUARTERS := "Headquarters order sent."
const VERBS := [VERB_NEW, VERB_WAR_PARTY, VERB_RESIZE, VERB_DISBAND, VERB_RENAME, VERB_ORDERS, VERB_REQUEST, VERB_MOVE,
	VERB_MARCH, VERB_RECALL, VERB_VICTORY, VERB_ATTACK, VERB_STATION, VERB_SOURCE,
	VERB_HEADQUARTERS]

## The four victory orders, in the order the buttons are drawn; the word is the command's own.
const VICTORY_RAID := "raid"
const VICTORY_RAZE := "raze"
const VICTORY_CONQUER := "conquer"
const VICTORY_WITHDRAW := "withdraw"
const VICTORY_ORDERS := [VICTORY_RAID, VICTORY_RAZE, VICTORY_CONQUER, VICTORY_WITHDRAW]
const VICTORY_LABELS := {VICTORY_RAID: "Raid", VICTORY_RAZE: "Raze", VICTORY_CONQUER: "Conquer",
	VICTORY_WITHDRAW: "Withdraw"}
const VICTORY_TOOLTIPS := {
	VICTORY_RAID: "Take goods and captives your warriors can carry.",
	VICTORY_RAZE: "Raid, then burn what's left and wreck their fields and herds. The band stays.",
	VICTORY_CONQUER: "The band joins your people, restless for a while.",
	VICTORY_WITHDRAW: "Come home with nothing.",
}
const VICTORY_DEFAULT_LINE := "Raids by itself if you give no order."
## The unit card's stand-in for the four buttons: the choice lives on the battle result panel.
const VICTORY_WAITING_TEXT := "Waiting on your choice"
const VICTORY_OPEN_BATTLE_TEXT := "Open battle ▸"
const VICTORY_OPEN_BATTLE_TOOLTIP := "Choose Raid, Raze, Conquer or Withdraw on the battle's result."

const PAYLOAD_UNIT := "unit"
const PAYLOAD_BAND := "band_id"
## `resize`: the Squad's soldiers wanted. `war_party`: the head count asked for.
const PAYLOAD_WARRIORS := "warriors"
const PAYLOAD_NAME := "name"
const PAYLOAD_PARENT := "parent"
const PAYLOAD_ITEM := "item"
const PAYLOAD_COUNT := "count"
## Present (true) on an orders payload that drops the unit's own orders.
const PAYLOAD_FOLLOW := "follow"
const PAYLOAD_DEFENCE := "defence"
const PAYLOAD_FRONT := "front"
const PAYLOAD_PURSUE := "pursue"
const PAYLOAD_TARGET := "target_band"
const PAYLOAD_ENEMY := "enemy_unit"
## The victory order word on a `victory` payload.
const PAYLOAD_VICTORY := "order"

const COMMAND_DEFAULT_WORD := "default"
const COMMAND_FOLLOW_WORD := "follow"
const COMMAND_UNIT_FORMAT := "unit=%d"

const MESSAGE_NEW := "Unit made."
const MESSAGE_WAR_PARTY := "War party sent."
const MESSAGE_RESIZE := "Unit resized."
const MESSAGE_DISBAND := "Unit disbanded."
const MESSAGE_RENAME := "Unit renamed."
const MESSAGE_ORDERS := "Orders sent."
const MESSAGE_REQUEST := "Request sent."
const MESSAGE_MOVE := "Unit moved."
const MESSAGE_MARCH := "March ordered."
const MESSAGE_RECALL := "Recall ordered."
const MESSAGE_ATTACK := "Attack ordered."
const MESSAGE_STATION := "Garrison ordered."
const MESSAGE_VICTORY_FORMAT := "%s ordered."

# ---- Words ---------------------------------------------------------------------------------------------

## **THE TARGET IS PICKED ON THE MAP** (`targeting.md`): March on... and a war party arm the ONE verb pick, and the
## click commits. The mission names key the pick, its banner command and its refusal title.
const PICK_MISSION_MARCH := "march"
const PICK_MISSION_RAID := "raid"
const PICK_MISSION_HEADQUARTERS := "headquarters"
## A headquarters' move pick names its own banner: the title and prompt ride the pick's origin dictionary, and its
## hover answers a line and an amber warning.
const PICK_TITLE_KEY := "pick_title"
const PICK_PROMPT_KEY := "pick_prompt"
const PICK_HOVER_TEXT := "text"
const PICK_HOVER_WARN := "warn"
const PICK_COMMAND_MARCH := "march"
const PICK_COMMAND_RAID := "raid"
const PICK_COMMANDS := {PICK_MISSION_HEADQUARTERS: PICK_MISSION_HEADQUARTERS, PICK_MISSION_MARCH: PICK_COMMAND_MARCH, PICK_MISSION_RAID: PICK_COMMAND_RAID,
	HudMusterVocab.PICK_MISSION: HudMusterVocab.PICK_COMMAND}
## The banner's instruction, keyed by the banner's command.
const PICK_INSTRUCTIONS := {
	PICK_COMMAND_MARCH: "click a band or an army to march on",
	PICK_COMMAND_RAID: "click a band or an army",
}
const PICK_REFUSAL_MARCH := "No band or army your people has sighted stands there."
const PICK_REFUSAL_RAID := "No band or army your people knows stands there."
const PAYLOAD_TARGET_UNIT := "target_unit"
## The war-party count line and the reasons a form cannot start one.
const WAR_PARTY_CAN_GO_FORMAT := "%d can go"
const WAR_PARTY_NONE_CAN_GO := "No one can go: all workers are busy or already soldiers"
const PICK_BUTTON_TEXT := "Pick the target on the map"
const PICK_BUTTON_ARMED_TEXT := "Click the map..."
const PICK_BUTTON_TOOLTIP := "Then click a band or an army on the map. Esc cancels."
const ZONE_CONTENT_NAME := "OrderOfBattlePanel"
const PANEL_TITLE := "ORDER OF BATTLE"
const NO_ARMY_TEXT := "No army yet. A tribe raises your first full-time soldiers, its guard."

const WARRIORS_FORMAT := "%d soldiers"
const WARRIORS_ONE := "1 soldier"
## A unit's home status names its home band (`at_home_text`); a unit with no home band keeps the bare words.
const AT_HOME_TEXT := "At home"
const AT_BAND_FORMAT := "At %s"
const ALL_HOME_TEXT := "All at home"
const MARCHING_ONE_FORMAT := "1 %s marching"
const MARCHING_MANY_FORMAT := "%d %s marching"

## The detail column's tabs, left to right; it opens on Unit.
const TAB_UNIT := "unit"
const TAB_ORDERS := "orders"
const TAB_EQUIPMENT := "equipment"
const TABS := [TAB_UNIT, TAB_ORDERS, TAB_EQUIPMENT]
const TAB_LABELS := {TAB_UNIT: "Unit", TAB_ORDERS: "Orders", TAB_EQUIPMENT: "Equipment"}

## Whose orders the unit goes by: the leader's name, else the unit's; the hover names the unit they are set on.
const ORDERS_OF_FORMAT := "%s's orders"
const ORDERS_SET_ON_FORMAT := "Set on %s"
const ORDERS_FACE_SIZE := 28.0
const ORDERS_STANCE_KEY := "Stance"
const ORDERS_STANCE_FORMAT := "%d%% defence"
const ORDERS_STANCE_TOOLTIP := "How the unit splits between holding and attacking.\nDefence guards; attack hits back and breaks the enemy sooner."
const ORDERS_FRONT_KEY := "Front line"
const ORDERS_PURSUE_KEY := "If they break"
const ORDERS_PURSUE_ON := "Pursue"
const ORDERS_PURSUE_OFF := "Let them go"
const ORDERS_FOLLOW_FORMAT := "Follow %s's orders"
const ORDERS_FOLLOW_TOOLTIP := "Drop this unit's own orders and take the ones above it."

const EQUIP_HEADERS := ["ITEM", "REQUESTED", "HAS", "SHORT"]
const EQUIP_EMPTY := "No weapons requested or held."
const EQUIP_EDITABLE_HINT := "Requested is what this unit asks for. What it lacks shows as Short."
const EQUIP_TOTALS_HINT := "The total of the units below. Change a request on the unit that holds the weapons."
const EQUIP_RESET_TEXT := "↺"
const EQUIP_RESET_TOOLTIP := "Back to the default request."
const EQUIP_MAX_REQUEST := 9999
const EQUIP_SPIN_WIDTH := 84.0
const EQUIP_ICON_SIZE := 24.0
const EQUIP_COLUMN_SEPARATION := 14
const EQUIP_ROW_SEPARATION := 6

## A unit starts leaderless: the wire's empty leader name. Leaders come from fighting.
const NO_LEADER_TEXT := "No leader"

const MANAGE_NAME_PLACEHOLDER := "Name"
const MANAGE_DISBAND_TEXT := "Disband"
const MANAGE_DISBAND_TOOLTIP := "Sends its soldiers home to work."

const SOLDIERS_FULLTIME_NOTE := "Full-time soldiers: they never work, and their bands still feed them."
const SOLDIERS_LESS_TOOLTIP := "Send one home to work"
const GUARD_GOVERNMENT_TRIBE := "tribe"
const GUARD_GOVERNMENT_CITY := "city"

const AWAY_REASON := "Away — recall it first"
const STATUS_MARCHING_FORMAT := "Marching on %s"
const STATUS_MARCHING_ARMY_FORMAT := "Marching on the %s"
const STATUS_ARRIVED_FORMAT := "Arrived at %s"
const STATUS_ENGAGED_FORMAT := "Fighting at %s"
const STATUS_AWAITING_FORMAT := "Took %s — your orders"
const STATUS_RETURNING_TEXT := "Returning home"
const STATUS_ASSEMBLING_TEXT := "Assembling in camp"
## Under the order of a unit that spends this turn assembling.
const ORDER_SETS_OUT_NEXT := "Sets out next turn"
const ORDER_SHOW_TIP := "Show it on the map"
const ORDER_LINK_FORMAT := "%s →"
const STATUS_TAG_ASSEMBLING := "Assembling"
## A sighted enemy army still assembling: the camp is the band the player knows at its tile, else the hex.
const RAISING_AT_FORMAT := "%s are raising an army at %s"
const RAISING_AT_HEX_FORMAT := "(%d, %d)"
const SIGHTED_CAMP_NAME_KEY := "camp_name"
const STATUS_TAG_MARCHING := "Marching"
const STATUS_TAG_ARRIVED := "Arrived"
const STATUS_TAG_RETURNING := "Returning"
const STATUS_TAG_AT_GATES := "At the gates"
const STATUS_AT_GATES_FORMAT := "At the gates of %s"
const STATUS_TAG_ENGAGED := "Fighting"
const STATUS_TAG_AWAITING := "Awaiting orders"
const TARGET_FALLBACK_FORMAT := "Band %d"
const FOOD_TURNS_FORMAT := "%d turns of food"
const FOOD_TURNS_ONE := "1 turn of food"
const SUPPLY_IN_TEXT := "In supply"
const SUPPLY_OUT_TEXT := "Out of supply"
const SUPPLY_TAG_IN := "supplied"
const SUPPLY_TAG_OUT := "out of supply"
const TAG_FORMAT := "%s · %s"
const SUPPLY_TOOLTIP := "Food the party carries. Out of supply, it starves: warriors desert."
const RECALL_TOOLTIP := "Turn the unit around; its soldiers go back to their band when it is home."

# ---- The root box: March on… / Recall… and the "who goes" chooser ------------------------------------------

const ROOT_MARCH_TEXT := "March on…"
const ROOT_MARCH_NOTE := "Tick who goes on the chart, then pick the target."
const ROOT_MARCH_NONE_NOTE := "No Squad is at home with soldiers to send."
const ROOT_RECALL_TEXT := "Recall…"
const ROOT_RECALL_NONE_NOTE := "Nobody is marching."
const ROOT_RECALL_FORMAT := "%s marching."
## The icon-only top-bar buttons name themselves at the head of their tooltip: `<ROOT_*_TEXT> — <what it does>`.
const ROOT_TOOLTIP_FORMAT := "%s — %s"
## The top bar's icon buttons: square, the mark inside at its own size, and the rule between Recall and Close.
const TOPBAR_BUTTON_SIZE := 38.0
const TOPBAR_ICON_SIZE := 28
## The icon buttons' padding: (button - icon) / 2, so the button's own stylebox margin does not shrink the mark below
## `TOPBAR_ICON_SIZE` (the stock margins left it ~16px, where the recall horn did not read).
const TOPBAR_ICON_PADDING := 5
const TOPBAR_SEPARATOR_HEIGHT := 24.0
## The largest-unit figure's NATO symbol (decoration, left of the figure) and its hover.
const FIGURE_SEPARATION_FULL := 10
const FIGURE_CAPTION_WIDTH := 74.0
const FIGURE_SYMBOL_GAP := 6
const FIGURE_LEARNED_LEVEL_KEY := "learned_level"
## Marks (ids in `HudSprites`) the order-of-battle chrome wears, and their size on switches and tabs.
const MARK_MARCH := "march"
const MARK_RECALL := "recall"
const MARK_GARRISON := "garrison"
const MARK_MAP := "map"
const MARK_ORDER_OF_BATTLE := "order_of_battle"
const MARK_STRIKE_HARD := "strike_hard"
const MARK_DEFEND := "defend"
const MARK_PURSUE := "pursue"
const MARK_LET_GO := "let_go"
const MARK_UNIT_TAB := "warrior"
const MARK_ORDERS_TAB := "orders_tab"
const MARK_EQUIPMENT_TAB := "equipment"
const TAB_MARKS := {TAB_UNIT: MARK_UNIT_TAB, TAB_ORDERS: MARK_ORDERS_TAB, TAB_EQUIPMENT: MARK_EQUIPMENT_TAB}
const MARK_SIZE := 18
## The stance bar's end marks.
const STANCE_MARK_SIZE := 20
## The `Follow X's orders` button: the small type, and the vertical padding that makes it no taller than its line.
const FOLLOW_BUTTON_PADDING_V := 1
## The two-part switch (Front line, If they break): a 1px LINE frame, rounded, halves of equal width.
const SWITCH_BORDER := 1
const SWITCH_CORNER_RADIUS := 7
## The underlined tabs: the selected tab's accent underline, and the rule under the whole row.
const TAB_ICON_GAP := 6
## The stance bar's end marks sit this far from the slider.
const STANCE_BAR_SEPARATION := 6
const FIGURE_SYMBOL_NAME := "LearnedSymbol"
const CHOOSER_CANCEL := "Cancel"
const CHOOSER_MODE_STATION := "station"
const MARCHING_STATUS_TEXT := "Marching"

# ---- Stationing (`ArmyStation`, issue #983) ----------------------------------------------------------------
# The unit dictionary's station keys, from the native `unit_to_dict`.
const UNIT_STATION_BAND_KEY := "station_band"
const UNIT_HAS_STATION_KEY := "has_station"
const UNIT_WALKING_TO_KEY := "walking_to"
const UNIT_WALK_TURNS_KEY := "walk_turns_left"
## `army.station_walks` rows: `{from_band, to_band, turns}`.
const WALK_FROM_KEY := "from_band"
const WALK_TO_KEY := "to_band"
const WALK_TURNS_KEY := "turns"
## `attack_walks` rows: `{unit, enemy_unit, turns}`.
const ATTACK_WALK_UNIT_KEY := "unit"
const ATTACK_WALK_ENEMY_KEY := "enemy_unit"
const ATTACK_WALK_TURNS_KEY := "turns"
## No band named (the chooser's pick before one is made).
const NO_STATION_PICK := -1
## A box's line under the soldiers: `at Ashby`, amber `→ Ashby` while it walks, `3 bands` for a container spread out.
const WHERE_AT_FORMAT := "at %s"
const WHERE_WALKING_FORMAT := "→ %s"
const WHERE_BANDS_FORMAT := "%d bands"
## The small mark after a box's name when the unit is not where its parent is (`ArmyStation.mark_of`): its tooltip, node name,
## the amber walking glyph, and its side (the name's line height).
const MARK_STATIONED_AT_FORMAT := "Garrisoned at %s"
const MARK_STATIONED_BANDS_FORMAT := "Garrisoned at %d bands"
const BOX_PLACE_MARK_NAME := "PlaceMark"
const BOX_WALK_GLYPH := "→"
const BOX_PLACE_MARK_SIZE := 14.0
## The range mark beside a box's portrait (`ArmyBox.RangeMark`): its side, bars, gap, outline, and the bars lit per
## `ArmyLeadership.RANGE_*`.
const BOX_RANGE_MARK_NAME := "RangeMark"
const BOX_RANGE_MARK_SIZE := 14.0
const BOX_RANGE_MARK_BARS := 3
const BOX_RANGE_MARK_GAP := 2.0
const BOX_RANGE_MARK_OUTLINE := 1.0
const BOX_RANGE_MARK_LIT := {"all": 3, "some": 2, "none": 0}
const STATION_AT_NAME := "StationAt"
const STATION_BUTTON_NAME := "StationButton"
## The player's word for where a guard's unit stands is GARRISON; the wire and the code say `station`.
const STATION_BUTTON_TOOLTIP := "Garrison: stand in one of your camps"
## The amber line while a unit walks, and its wording when an army threatens the camp it walks to: it answers that call.
const STATION_ANSWER_ONE_FORMAT := "Answering %s's call · %s"
const STATION_WALK_MANY_FORMAT := "%s under it walking to a new garrison"
const STATION_ANSWER_MANY_FORMAT := "%s under it answering %s's call"
const TURN_BACK_NAME := "TurnBack"
const TURN_BACK_TEXT := "Turn back"
const TURN_BACK_TOOLTIP := "Cancel the walk.\nIt stands again at the band it set out from."
## A walking unit's row on a hex (the tile card's hover): `Walking to Millstone · 2 turns`.
const STATION_WALKING_SHORT_FORMAT := "Walking to %s · %s"
const STATION_WALKING_JOIN := "; "
const STATION_UNIT_ONE := "1 unit"
const STATION_UNIT_MANY_FORMAT := "%d units"
const STATION_WALK_LINE_NAME := "StationWalking"
const TURN_ONE := "1 turn"
const TURN_MANY_FORMAT := "%d turns"
## The chooser.
const STATION_TITLE_FORMAT := "Where does %s stand?"
const STATION_SUB := "It walks there and defends no band on the way."
const STATION_ROW_NODE_FORMAT := "StationBand_%d"
const STATION_HELD_FORMAT := "%s · %s"
const STATION_MILITIA_FORMAT := "%d militia"
const STATION_WALK_FORMAT := "%d turns' walk"
const STATION_WALK_ONE := "1 turn's walk"
const STATION_WALK_NONE := "no walk"
## The set-out band of a walking unit: picking it turns the unit round at once.
const STATION_WALK_BACK := "turns back"
const STATION_HERE := "garrisoned here"
const STATION_BARE_FORMAT := "%s keeps only its %d militia."
const STATION_GO_NAME := "StationGo"
const STATION_GO_NONE := "Pick a band"
const STATION_GO_FORMAT := "Garrison %s at %s"
const STATION_RADIO_ON := "◉"
const STATION_RADIO_OFF := "○"
const STATION_RADIO_WIDTH := 14.0
const STATION_ROW_PADDING_H := 10
const STATION_ROW_PADDING_V := 6
const STATION_ROW_FONT_SIZE := 13
## **SEND MODES** (help and attack): the order of battle opened to pick SEVERAL units for one errand. Help mode answers a
## threat card's "Call for help →" (the request dict's keys are `HELP_*_KEY`, what `CampStoryController.help_requested`
## emits and `OrderOfBattleController.open_help` takes); attack mode (`open_attack`) aims the same chart at a sighted army.
## Both share one chart tick (`SEND_TICK_*`), one send bar (`SEND_*`) and one pick set held by the controller.
const HELP_BAND_KEY := "band_id"
const HELP_CAMP_KEY := "camp"
const HELP_ARMY_KEY := "army"
const HELP_TURNS_KEY := "turns"
const MODE_ATTACK := "attack"
const MODE_HELP := "help"
## March on…, Send soldiers… at a site, and Recall…: the same chart, bar and pick set. A site names its place.
const MODE_MARCH := "march"
const MODE_SITE := "site"
const MODE_RECALL := "recall"
const SEND_BAR_NAME := "SendBar"
const SEND_TITLE_NAME := "SendTitle"
const SEND_COUNT_NAME := "SendCount"
const SEND_MARK_NAME := "SendMark"
const SEND_TALLY_NAME := "SendTally"
const SEND_VERSUS_NAME := "SendVersus"
const SEND_EMPTY_NAME := "SendEmpty"
const SEND_ARRIVAL_NAME := "SendArrival"
const SEND_GO_NAME := "SendGo"
const SEND_LEAVE_NAME := "SendLeave"
const SEND_TICK_NAME := "SendTick"
const SEND_LEAVE_TEXT := "✕"
const SEND_LEAVE_ATTACK_TOOLTIP := "Stop choosing who attacks."
const SEND_LEAVE_HELP_TOOLTIP := "Close without sending anyone."
const SEND_ATTACK_TITLE_FORMAT := "Attack · %s"
const SEND_MARCH_TITLE := "March on…"
const SEND_SITE_TITLE_FORMAT := "Send soldiers · %s"
const SEND_RECALL_TITLE := "Recall"
const SEND_HELP_TITLE_FORMAT := "Call for help · %s"
const SEND_COUNT_FORMAT := "· %s"
const SEND_ATTACK_TARGET_FALLBACK := "That army"
const SEND_EMPTY_TEXT := "Pick units on the chart"
const SEND_SOLDIERS_TEXT := "soldiers"
const SEND_VERSUS_TEXT := "vs"
const SEND_GO_ATTACK_TEXT := "Attack"
const SEND_GO_RECALL_TEXT := "Recall"
const SEND_GO_SITE_TOOLTIP := "Send the ticked units to this place."
const SEND_LEAVE_MARCH_TOOLTIP := "Stop choosing who marches."
const SEND_LEAVE_RECALL_TOOLTIP := "Stop choosing who comes home."
const SEND_GO_HELP_TEXT := "Answer call for help"
const SEND_GO_ATTACK_TOOLTIP := "Send the ticked units at this army."
const SEND_GO_HELP_TOOLTIP := "Send the ticked units to this camp."
const SEND_GO_NONE_TOOLTIP := "Tick units on the chart first."
const SEND_ARRIVE_ONE_FORMAT := "Arrive in %s"
const SEND_ARRIVE_RANGE_FORMAT := "Arrive over %d–%d turns"
const SEND_ARRIVE_WARN_MARK := "⚠"
const SEND_ARRIVE_STAGGER_TOOLTIP_FORMAT := "%s arrives first and fights alone until the rest join."
const SEND_CANNOT_ATTACK_TIP := "Cannot attack right now."
## An attack-mode box whose soldiers are all wounded: it holds some, none can fight.
const SEND_ALL_WOUNDED_TIP := "All wounded"
const SEND_CANNOT_HELP_TIP := "Cannot reach this camp."
## The server sends no walk row for a unit with no way to the place; the choice wears this and cannot be taken.
const NO_WAY_TEXT := "There is no way through to there."
const SEND_STANDS_TIP := "Already answered."
const SEND_AWAY_TIP := "Already away"
const SEND_NO_SOLDIERS_TIP := "No soldiers"
const SEND_NOT_AWAY_TIP := "Not away"
const SEND_BAR_PADDING_H := 14
const SEND_BAR_PADDING_V := 8
const SEND_BAR_SEPARATION := 18
const SEND_TALLY_FONT_SIZE := 22
const SEND_TITLE_FONT_SIZE := 16
const SEND_BAR_MIN_HEIGHT := 60.0
const SEND_GO_MIN_WIDTH := 150.0
const SEND_GO_MIN_HEIGHT := 34.0
const SEND_BAR_DARKEN := 0.7
const SEND_DISABLED_LIGHTEN := 0.18
const SEND_MARK_SIZE := 20
## The tick square on a chart box: it hangs off the box's top-left corner so it never covers the symbol.
const SEND_TICK_SIZE := 18.0
const SEND_TICK_OVERHANG := 7.0
const SEND_TICK_BORDER := 2.0
const SEND_TICK_STROKE := 2.5
const SEND_TICK_INSET := 4.0
const SEND_TICK_RADIUS := 3
const SEND_DIM_ALPHA := 0.4
const SEND_PICKED_BORDER := 2
const SEND_BADGE_NAME := "SendBadge"
const HELP_RANGE_FORMAT := "%d–%d turns"
const HELP_BADGE_NAME := "HelpBadge"
const HELP_BADGE_TEXT_NAME := "HelpBadgeText"
const HELP_BADGE_STANDS_TEXT := "✓"
const HELP_BADGE_FONT_SIZE := 11
const HELP_BADGE_PADDING_H := 5
const HELP_BADGE_PADDING_V := 0
const HELP_BADGE_RADIUS := 4
const HELP_ARRIVES_BEFORE_FORMAT := "Reaches %s in %s, before them"
const HELP_ARRIVES_AFTER_FORMAT := "Reaches %s in %s, after them"
const HELP_STANDS_FORMAT := "Stands at %s"
const HELP_CAMP_FALLBACK := "the camp"
## The guard box on the tribe page.
const GUARD_IN_UNITS_FORMAT := " in %d units"
const GUARD_WALKING_ONE := "1 unit walking to a new garrison"
const GUARD_WALKING_MANY_FORMAT := "%d units walking to a new garrison"

# ---- The in-battle readout (`UnitBattleReadout`) ---------------------------------------------------------

const READOUT_MORALE_TOOLTIP_FORMAT := "Morale %d%% — a group breaks and runs when it reaches 0."
const READOUT_FATIGUE_FORMAT := "Tired %d%%"
const READOUT_FATIGUE_TOOLTIP := "Tiredness — tired fighters land fewer blows and are easier to hit."
const READOUT_PERCENT_SCALE := 100
## Morale draws amber under this share.
const READOUT_MORALE_WARN_SHARE := 0.4
const READOUT_BAR_WIDTH := 64.0
const READOUT_BAR_HEIGHT := 6.0
const READOUT_SEPARATION := 6

# ---- Portraits (`InitialsDisc`) ------------------------------------------------------------------------

const PORTRAIT_COUNT := 8
const PORTRAIT_PATH_FORMAT := "res://assets/portraits/war_leader_%02d.png"

# ---- THE MILITARY TAB of the faction page (the `ZONE_ARMY` zone): a report, no controls but the way into the full view ------------------

const FIGURES_NAME := "ArmyFigures"
const FIGURE_SOLDIERS := "soldiers"
const FIGURE_MARCHING := "marching"
const FIGURE_LEARNED := "learned"
const FIGURE_WALKING := "walking"
const FIGURE_WALKING_CAPTION := "walking to a new garrison"
const FIGURE_NODE_FORMAT := "Figure_%s"
const FIGURE_VALUE_NODE_FORMAT := "FigureValue_%s"
const FIGURE_CAPTION_NODE_FORMAT := "FigureCaption_%s"
const FIGURE_SOLDIERS_CAPTION := "soldiers"
const FIGURE_MARCHING_CAPTION := "marching"
const FIGURE_LEARNED_DONE_CAPTION := "learned"
const FIGURE_NEXT_FORMAT := "%d battles to %s"
const FIGURE_NEXT_ONE_FORMAT := "1 battle to %s"
const FIGURE_VALUE_FONT_SIZE := 18
const FIGURE_SEPARATION := 18
## What the learned figure's tooltip says, and the cap sentence's two halves (read off the guards the wire carries).
const LEARNED_TOOLTIP := "The biggest unit size your people have learned."
## Appended to it when the figure is a link (the Military tab).
const LEARNED_LINK_TOOLTIP := " Click to see every size under War in What your people know."
const CAP_FIRST_FORMAT := "A %s's guard grows to a %s"
const CAP_NEXT_FORMAT := "a %s's to a %s"
const CAP_JOIN := "; "
## The two governments' cap keys on `army_learning`, in the order the sentence names them.
const CAP_GOVERNMENTS := [{"key": "guard_cap_tribe", "name": "tribe"}, {"key": "guard_cap_city", "name": "city"}]
const CAP_END := "."
const ARMY_ROW_NODE_FORMAT := "ArmyRow_%d"
const ARMY_ROW_TOOLTIP_FORMAT := "Open the order of battle on %s."
const ARMY_ROW_PADDING := 4
const ARMY_ROW_STATUS_WIDTH := 96.0
const PROBLEM_LINE_NODE_FORMAT := "ArmyProblem_%d"
const PROBLEM_LINK_FORMAT := "⚠ %s ›"
const PROBLEM_LINK_TOOLTIP_FORMAT := "Open the order of battle at these %ss."
const PROBLEM_LINE_FORMAT := "%s: %s"
const PROBLEM_PART_SEPARATOR := " · "
const PROBLEM_SHORT_FORMAT := "%s short of %s"
const PROBLEM_SUPPLY_FORMAT := "%s out of supply"
const PROBLEM_ITEM_FALLBACK := "weapons"
const PROBLEM_ITEM_PLURAL := "s"
const SQUADS_ONE_FORMAT := "1 %s"
const SQUADS_MANY_FORMAT := "%d %s"
const OPEN_VIEW_NAME := "OpenView"
const OPEN_VIEW_TEXT := "Order of battle ⤢"
const OPEN_VIEW_TOOLTIP := "Open the order of battle (B)"
const OPEN_VIEW_HINT := "B"
const SUMMARY_SECTION_SEPARATION := 10

# ---- THE FULL VIEW ------------------------------------------------------------------------------------------------------

const VIEW_NAME := "OrderOfBattleView"
const VIEW_CARD_NAME := "ViewCard"
const VIEW_MARGIN := 24
## The gap between the order of battle's card and the edges of its stage room.
const VIEW_STAGE_MARGIN := 8
## The widest the order of battle's card gets, in logical px (a playtest lever). Beyond it the card stays this wide and
## centred with the map either side; below it nothing changes. 1600 holds the widest chart a tribe's order of battle draws
## (about ten boxes) with room to spare, so it only trims windows wider than 1648 (a 1920 window shows 1600, a 2576 one is no
## longer stretched).
const VIEW_MAX_WIDTH := 1600.0
const VIEW_CORNER_RADIUS := 6
const VIEW_TOPBAR_NAME := "TopBar"
const VIEW_TOPBAR_SEPARATION := 14
const VIEW_TOPBAR_PADDING_H := 16
const VIEW_TOPBAR_PADDING_V := 12
const VIEW_TITLE_FONT_SIZE := 11
const VIEW_PEOPLE_FONT_SIZE := 18
const VIEW_CLOSE_TEXT := "✕"
const VIEW_CLOSE_TOOLTIP := "Close (Esc or B)"
const PROBLEM_STEPPER_NAME := "ProblemStepper"
const PROBLEM_PREV_NAME := "ProblemPrev"
const PROBLEM_TEXT_NAME := "ProblemText"
const PROBLEM_NEXT_NAME := "ProblemNext"
const PROBLEM_PREV_TEXT := "‹"
const PROBLEM_NEXT_TEXT := "›"
const PROBLEM_PREV_TOOLTIP := "Previous problem"
const PROBLEM_NEXT_TOOLTIP := "Next problem"
const PROBLEM_TEXT_TOOLTIP := "Show the next Squad with a problem: opens its branch, selects it, centres it"
const PROBLEM_STEP_FORMAT := "⚠ %d of %s short"
const PROBLEM_COUNT_FORMAT := "⚠ %s short"
const PROBLEM_STEPPER_BORDER := 1
const PROBLEM_STEPPER_PADDING := 4
const DETAIL_COLUMN_NAME := "DetailColumn"
## The part of the detail column above its scroll: the unit's header and the tabs.
const DETAIL_HEAD_NAME := "DetailHead"
const DETAIL_COLUMN_WIDTH := 380.0
const DETAIL_COLUMN_PADDING_H := 16
const DETAIL_COLUMN_PADDING_V := 14

## The chart: a box's size, the gaps between boxes and between generations, and the margin Fit leaves around the tree.
const CHART_NAME := "ArmyChart"
const CHART_CANVAS_NAME := "ChartCanvas"
const CHART_BOX_NODE_FORMAT := "Unit_%d"
const CHART_GHOST_NAME := "GhostSlot"
const CHART_FOLD_NAME := "Fold_%d"
const BOX_WIDTH := 210.0
const BOX_HEIGHT := 80.0
const BOX_LEADER_FONT_SIZE := 11
const BOX_IN_RANGE_BG := Color(0.20, 0.16, 0.12)
const BOX_AMBER_DARKEN := 0.15
## A box in a battle carries a troop bar and a readout under its two lines: every box then stands this much taller.
const BOX_BATTLE_EXTRA_HEIGHT := 44.0
## A home unit keeps its last-battle bar through the snapshot turn after the tick the battle resolved on: the snapshot is
## stamped `tick + 1` (see `shows_troops`).
const TROOP_RESULT_TURNS_AFTER := 1
const BOX_GAP_X := 14.0
const BOX_GAP_Y := 34.0
## How far under its last row the chart runs, for the fold toggles that hang off the boxes' bottom edges.
const CHART_BOTTOM_SLACK := 14.0
const CHART_FIT_MARGIN := 32.0
const CHART_ZOOM_MIN := 0.15
const CHART_ZOOM_MAX := 2.0
const CHART_ZOOM_STEP := 1.2
## The smallest zoom a view opens at: the default folds unfold level by level while the visible leaves still fit the
## chart's width at this zoom (Fit then scales to what is drawn).
const CHART_DEFAULT_MIN_ZOOM := 0.4
const CHART_FIT_MAX_ZOOM := 1.0
const CHART_LINE_WIDTH := 1.0
const CHART_HINT_TEXT := "Drag to pan · wheel to zoom"
const CHART_HINT_FONT_SIZE := 11
const CHART_CORNER_INSET := 12
const ZOOM_BAR_NAME := "ZoomBar"
const ZOOM_OUT_TEXT := "−"
const ZOOM_IN_TEXT := "+"
const ZOOM_FIT_TEXT := "Fit"
const ZOOM_SELECTED_TEXT := "Selected"
const ZOOM_PERCENT_FORMAT := "%d%%"
const ZOOM_PERCENT_WIDTH := 38.0
const ZOOM_OUT_TOOLTIP := "Zoom out (wheel)"
const ZOOM_IN_TOOLTIP := "Zoom in (wheel)"
const ZOOM_FIT_TOOLTIP := "Fit the whole tree"
const ZOOM_SELECTED_TOOLTIP := "Centre on the selected unit"
const ZOOM_BAR_PADDING := 4
const ZOOM_BAR_SEPARATION := 4
## A trackpad pan gesture moves the chart by its delta times this.
const CHART_PAN_GESTURE_SCALE := 8.0
## When a swipe zooms the chart, the share of one CHART_ZOOM_STEP each unit of its delta is worth. Set so a swipe crosses
## about the same share of the zoom range here as `MapView.SWIPE_ZOOM_STEP` gives on the map.
const CHART_SWIPE_ZOOM_SHARE := 0.25
const BOX_PADDING_H := 8
const BOX_PADDING_V := 7
## The symbol's control, the frame's half width, and the frame's centre down the control (room above it for the level
## mark and under it for the strength bar).
const SYMBOL_SIZE := Vector2(28.0, 30.0)
const SYMBOL_HALF := 9.0
const SYMBOL_CENTRE_Y := 17.0
## Extra height above the symbol for its bare size mark, so the mark sits inside its box and clear of the top edge.
const SYMBOL_BARE_MARK_ROOM := 2.0
const BOX_DISC_SIZE := 28.0
const BOX_ROW_GAP := 4
const BOX_NAME_FONT_SIZE := 13
const BOX_SOLDIERS_FONT_SIZE := 12
const BOX_DOT_SIZE := 7.0
const BOX_WARN_TEXT := "⚠"
const BOX_TIP_LEADER_FORMAT := "%s · %s · led by %s"
const BOX_TIP_NO_LEADER_FORMAT := "%s · %s · no leader"
const BOX_BORDER_NORMAL := 1
const BOX_BORDER_PICKED := 2
const FOLD_OPEN_TEXT := "▾"
const FOLD_CLOSED_FORMAT := "▸ %d"
const FOLD_TOOLTIP := "Fold or unfold this branch"
const FOLD_FONT_SIZE := 10
const FOLD_HEIGHT := 14.0
const FOLD_OVERHANG := 9.0
const FOLD_PADDING_H := 5.0
const FOLD_MIN_WIDTH := 22.0
const GHOST_NAME_FORMAT := "+ New %s"
const GHOST_REASON_FORMAT := "Learn the %s first · %s"
const GHOST_REASON_TOP := "A guard never needs more."
const GHOST_TIP_FORMAT := "One %s for now. After %s your people learn the %s, and the guard can hold more %s."
const GHOST_TIP_TOP_FORMAT := "One %s: a guard never needs more."
const GHOST_DASH := 6.0
const GHOST_BORDER := 1.0
const GHOST_FONT_SIZE := 13
const GHOST_REASON_FONT_SIZE := 11
const BATTLES_ONE := "1 battle"
const BATTLES_MANY_FORMAT := "%d battles"
const BATTLES_MORE_ONE := "1 more battle"
const BATTLES_MORE_MANY_FORMAT := "%d more battles"

## The detail column's header, soldiers row, menu and leader card.
const DETAIL_HEADER_NAME := "DetailHeader"
const DETAIL_NAME_FONT_SIZE := 15
const DETAIL_NAME_NAME := "HeaderName"
## The box's own battle line, repeated under the selected unit's name.
const DETAIL_BATTLE_LINE_NAME := "DetailBattleLine"
const DETAIL_SUB_NAME := "HeaderSub"
const MENU_BUTTON_NAME := "MenuButton"
const MENU_BUTTON_TEXT := "⋯"
const MENU_BUTTON_TOOLTIP := "Rename, move, disband"
const MENU_NAME := "UnitMenu"
const MENU_RENAME_TEXT := "Rename"
const MENU_MOVE_FORMAT := "Move under %s"
const MENU_MOVE_NODE_FORMAT := "Menu_Move_%d"
const MENU_RENAME_NODE := "Menu_Rename"
const MENU_DISBAND_NODE := "Menu_Disband"
const MENU_PADDING := 4
const RENAME_FIELD_NAME := "RenameField"
const RENAME_SAVE_NAME := "RenameSave"
const RENAME_SAVE_TEXT := "Save"
const LEADER_CARD_PADDING := 8
const SOLDIERS_ROW_NAME := "SoldiersRow"
const SOLDIERS_COUNT_NAME := "SoldiersCount"
const SOLDIERS_COUNT_FONT_SIZE := 18
const SOLDIERS_CAPTION := "soldiers"
## `10 of 28 soldiers`: standing of the want, where a Squad asks for more (or fewer) than stand.
const SOLDIERS_OF_FORMAT := "%d of %d soldiers"
## The fill bar's tooltip: the roll of the want. `SOLDIERS_LEVY_NOTE` follows it while places are open.
const FILL_BAR_TIP_FORMAT := "%d of %d soldiers."
const FILL_BAR_NAME := "SoldierFillBar"
const FILL_BAR_HEIGHT := 6.0
const FILL_BAR_MIN_WIDTH := 24.0
const FILL_BAR_OUTLINE := 1.0
## The unit symbol's alpha on an empty unit's box.
const EMPTY_SYMBOL_ALPHA := 0.4
## The warning border of an empty unit's box.
const BOX_BORDER_EMPTY := 2
const SOLDIERS_COUNT_OF_FORMAT := "%d of %d"
const SOLDIERS_LEVY_NOTE := "More come from the bands each turn, as the levy allows."
## The levy refills a guard on the turn it lost soldiers, so its count alone hides the dead.
const SOLDIERS_REPLACED_FORMAT := "%d replaced from the bands"
const SOLDIERS_REPLACED_NAME := "SoldiersReplaced"
const SOLDIERS_LEVY_NOTE_NAME := "LevyNote"
const SOLDIERS_LESS_NAME := "SoldiersLess"
const SOLDIERS_MORE_NAME := "SoldiersMore"
const SOLDIERS_LESS_TEXT := "−"
const SOLDIERS_MORE_TEXT := "+"
const SOLDIERS_LEVY_FORMAT := "Levy a worker from %s (%d working)"
const SOLDIERS_LEVY_NO_BAND := "Levy a worker from your bands"
const STATUS_NAME := "UnitStatus"
const EQUIP_TAB_BADGE_TEXT := "!"

## Whether a unit is garrisoned (the opposite of `is_away`). The map draws no symbol for a garrisoned unit. Today the
## only garrison is the unit's band camp (status `home`); a city or barracks garrison is the same rule.
static func is_garrisoned(unit: Dictionary) -> bool:
	return not is_away(unit)

## Whether a unit is out on a march (any status but home; an absent status reads as home).
static func is_away(unit: Dictionary) -> bool:
	var status := String(unit.get(UNIT_STATUS_KEY, STATUS_HOME))
	return status != STATUS_HOME and status != ""

## Whether the unit's march (or hold) is aimed at a SOURCE (a tile or a herd) rather than a band (#844).
static func has_target_source(unit: Dictionary) -> bool:
	return int(Dictionary(unit.get("target_source", {})).get("kind", 0)) != 0

## The unit's target, named: the wire name when the people knew it, else `Band <id>`.
static func target_label(unit: Dictionary) -> String:
	var named := String(unit.get(UNIT_TARGET_NAME_KEY, "")).strip_edges()
	return named if named != "" else TARGET_FALLBACK_FORMAT % int(unit.get(UNIT_TARGET_BAND_KEY, 0))

## `At <home band>`, or `At home` for a unit with no home band to name (the army root, a band not in the roster).
static func at_home_text(home_name: String = "") -> String:
	return AT_BAND_FORMAT % home_name if home_name != "" else AT_HOME_TEXT

## Where a unit that has orders is going: "Marching on X", whether X is an army, a source or a camp, and whether the player
## pressed March on… or Attack. "" when the wire names no target.
static func going_line(unit: Dictionary) -> String:
	if int(unit.get(UNIT_TARGET_UNIT_KEY, 0)) != 0:
		return STATUS_MARCHING_ARMY_FORMAT % target_label(unit)
	if has_target_source(unit):
		return HudWarnVocab.STATUS_MARCHING_ON_FORMAT % HudWarnVocab.source_words(Dictionary(unit.get("target_source", {})))
	if int(unit.get(UNIT_TARGET_BAND_KEY, 0)) != 0 or String(unit.get(UNIT_TARGET_NAME_KEY, "")).strip_edges() != "":
		return STATUS_MARCHING_FORMAT % target_label(unit)
	return ""

## What a unit does before it walks, under its order: `Sets out next turn`, `Mustering · 2 of 3 in`, else "".
static func order_wait(unit: Dictionary) -> String:
	match String(unit.get(UNIT_STATUS_KEY, STATUS_HOME)):
		STATUS_ASSEMBLING:
			return ORDER_SETS_OUT_NEXT
		STATUS_MUSTERING:
			return MusterBook.status_text(unit)
	return ""

## The unit's order in words: "Marching on X" from the moment it is given (assembling and mustering included), "Arrived at X",
## "Returning home"; a unit at home reads `At <home_name>`; an unknown status is its raw word.
static func status_line(unit: Dictionary, home_name: String = "") -> String:
	var status := String(unit.get(UNIT_STATUS_KEY, STATUS_HOME))
	match status:
		STATUS_HOME, "":
			return at_home_text(home_name)
		STATUS_HOLDING:
			return HudWarnVocab.STATUS_HOLDING_FORMAT % HudWarnVocab.source_words(Dictionary(unit.get("target_source", {})))
		STATUS_MARCHING:
			var going := going_line(unit)
			return going if going != "" else STATUS_TAG_MARCHING
		STATUS_ARRIVED:
			return STATUS_ARRIVED_FORMAT % target_label(unit)
		STATUS_ENGAGED:
			return STATUS_ENGAGED_FORMAT % target_label(unit)
		STATUS_AWAITING_VICTORY:
			return STATUS_AWAITING_FORMAT % target_label(unit)
		STATUS_AT_GATES:
			return STATUS_AT_GATES_FORMAT % target_label(unit)
		STATUS_RETURNING:
			return STATUS_RETURNING_TEXT
		STATUS_ASSEMBLING:
			var headed := going_line(unit)
			return headed if headed != "" else STATUS_ASSEMBLING_TEXT
		STATUS_MUSTERING:
			var bound := going_line(unit)
			return bound if bound != "" else MusterBook.status_text(unit)
	return status

## The short word on a chart box: Marching / Arrived / Returning, `At <home_name>` at home, else the raw status.
static func status_tag(unit: Dictionary, home_name: String = "") -> String:
	var status := String(unit.get(UNIT_STATUS_KEY, STATUS_HOME))
	match status:
		STATUS_HOME, "":
			return at_home_text(home_name)
		STATUS_HOLDING:
			return HudWarnVocab.TAG_HOLDING
		STATUS_MARCHING:
			return STATUS_TAG_MARCHING
		STATUS_ARRIVED:
			return STATUS_TAG_ARRIVED
		STATUS_ENGAGED:
			return STATUS_TAG_ENGAGED
		STATUS_AWAITING_VICTORY:
			return STATUS_TAG_AWAITING
		STATUS_AT_GATES:
			return STATUS_TAG_AT_GATES
		STATUS_RETURNING:
			return STATUS_TAG_RETURNING
		STATUS_ASSEMBLING:
			return STATUS_TAG_ASSEMBLING
		STATUS_MUSTERING:
			return MusterBook.status_text(unit)
	return status

## Whether the unit is in a battle (the wire's `battle`, 0 for none).
static func in_battle(unit: Dictionary) -> bool:
	return int(unit.get(UNIT_BATTLE_KEY, NO_BATTLE)) != NO_BATTLE

## Whether the unit's battle ended on the turn just played: the sim stamps `last_battle_turn` only when a battle settles,
## and the settled battle is still on the wire for that one frame.
static func battle_just_ended(unit: Dictionary, current_turn: int) -> bool:
	return bool(unit.get(UNIT_HAS_BATTLE_KEY, false)) \
		and int(unit.get(UNIT_LAST_BATTLE_TURN_KEY, 0)) + TROOP_RESULT_TURNS_AFTER == current_turn

## Whether the unit's battle goes on. Until it settles, `last_battle_turn` still names the battle BEFORE it, while the
## fallen are this one's.
static func battle_goes_on(unit: Dictionary, current_turn: int) -> bool:
	return in_battle(unit) and not awaits_victory(unit) and not battle_just_ended(unit, current_turn)

## Whether the unit is still in the fight, so its morale and tiredness there mean something: in a battle that goes on, and
## not broken out of it.
static func is_fighting(unit: Dictionary, current_turn: int) -> bool:
	return battle_goes_on(unit, current_turn) and not bool(unit.get(UNIT_ROUTED_KEY, false))

## Whether a box carries the troop bar and readout lines: in a battle now, or with one fought (its fallen and wounded
## still tell the player something).
##
## **THE LAST-BATTLE BAR IS NOT FOREVER** (the sim never clears `last_battle`): it shows while the unit is in a battle, while
## it is away on the trip that fought it (any status but home AND `last_battle_turn >= left_home_turn`; a later march
## has a newer `left_home_turn` and does not bring the old bar back), and through the turn the battle ended; once the unit is home AND that turn is
## past it is gone. `last_battle_turn` is the sim TICK the battle resolved on, and the snapshot that carries the result has
## `turn = tick + 1` (`advance_tick` runs before the snapshot; `CampAftermathController` reads the same events as
## `tick = turn - 1`), so "the turn it ended" is the frame where `current_turn <= last_battle_turn + 1`, and the next
## turn's frame (`+ 2`) hides it. `current_turn` is `HudBandLaborState.current_turn()`.
static func shows_troops(unit: Dictionary, current_turn: int) -> bool:
	if in_battle(unit):
		return true
	if not bool(unit.get(UNIT_HAS_BATTLE_KEY, false)):
		return false
	if String(unit.get(UNIT_STATUS_KEY, STATUS_HOME)) != STATUS_HOME \
			and int(unit.get(UNIT_LAST_BATTLE_TURN_KEY, 0)) >= int(unit.get(UNIT_LEFT_HOME_TURN_KEY, 0)):
		return true
	return current_turn <= int(unit.get(UNIT_LAST_BATTLE_TURN_KEY, 0)) + TROOP_RESULT_TURNS_AFTER

## Whether the unit holds the field and waits on a victory order.
static func awaits_victory(unit: Dictionary) -> bool:
	return String(unit.get(UNIT_STATUS_KEY, STATUS_HOME)) == STATUS_AWAITING_VICTORY

## Whether a Recall is on offer: only a unit still walking. A unit heading home, one in a fight (it has
## Retreat) and one waiting on its victory order (it has Withdraw) are not recalled.
static func can_recall(unit: Dictionary) -> bool:
	var status := String(unit.get(UNIT_STATUS_KEY, STATUS_HOME))
	return status == STATUS_MARCHING or status == STATUS_ARRIVED

## Whether a sighted army is still assembling in its camp: it has no heading yet.
static func is_assembling(army: Dictionary) -> bool:
	return String(army.get(UNIT_STATUS_KEY, "")) == STATUS_ASSEMBLING

## "<People> are raising an army at <camp>" for a sighted army that is assembling. `x` / `y` are the hex used
## when the player knows no name for the camp (`camp_name` rides the army, resolved by the HUD).
static func raising_line(army: Dictionary) -> String:
	var people := String(army.get(SIGHTED_PEOPLE_KEY, "")).strip_edges()
	if people == "":
		people = SIGHTED_CARD_PEOPLE_FALLBACK
	return RAISING_AT_FORMAT % [people, raising_place(army)]

## Where a sighted army is assembling: the camp the player knows there, else the hex.
static func raising_place(army: Dictionary) -> String:
	var camp := String(army.get(SIGHTED_CAMP_NAME_KEY, "")).strip_edges()
	if camp == "":
		camp = RAISING_AT_HEX_FORMAT % [int(army.get("x", 0)), int(army.get("y", 0))]
	return camp

static func food_text(turns: int) -> String:
	return FOOD_TURNS_ONE if turns == 1 else FOOD_TURNS_FORMAT % turns

# ---- Metrics ---------------------------------------------------------------------------------------------

## The detail pane's width for wrapping text: the army zone's 354 less its scrollbar and margins.
const DETAIL_WIDTH := 300.0
const COLUMN_SEPARATION := 14
## Gap between the Orders / Equipment / Leader tab buttons.
const BOX_CORNER_RADIUS := 4
const NAME_FONT_SIZE := 13
const SMALL_FONT_SIZE := 11
const HEADER_NAME_FONT_SIZE := 14
const SECTION_SEPARATION := 8
const ROW_SEPARATION := 6
const ROW_KEY_WIDTH := 92.0
const DRAFT_NAME_WIDTH := 160.0
const DEFENCE_PERCENT_SCALE := 100
const DEFENCE_DECIMALS := 2

# ---- Sighted armies (`ArmySection.sighted`, "Sighting is a decision") ---------------------------------------

const SIGHTED_UNIT_KEY := "unit"
const SIGHTED_FACTION_KEY := "faction"
const SIGHTED_NAME_KEY := "unit_name"
const SIGHTED_PEOPLE_KEY := "people_name"
## The count of a sighted army is a range that narrows with certainty (`size_low` .. `size_high`, equal when known).
const SIGHTED_SIZE_LOW_KEY := "size_low"
const SIGHTED_SIZE_HIGH_KEY := "size_high"
const SIGHTED_CERTAINTY_KEY := "certainty"
const SIGHTED_WEAPONS_KEY := "weapons"
const SIGHTED_HAS_WEAPONS_KEY := "has_weapons"
const SIGHTED_WEAPONS_SEEN_KEY := "weapons_seen_turn"
const SIGHTED_WOUNDED_KEY := "wounded"
const SIGHTED_HAS_WOUNDED_KEY := "has_wounded"
const SIGHTED_WOUNDED_SEEN_KEY := "wounded_seen_turn"
const SIGHTED_FOLLOWED_KEY := "followed_turns"
const SIGHTED_HAS_STANCE_KEY := "has_stance"
const SIGHTED_DEFENCE_KEY := "defence_share"
const SIGHTED_HAS_FRONT_KEY := "has_front"
const SIGHTED_FRONT_KEY := "front_order"
const SIGHTED_HAS_PURSUE_KEY := "has_pursue"
const SIGHTED_PURSUE_KEY := "pursue"
const SIGHTED_LAST_SEEN_KEY := "last_seen_turn"
## One option in the March / Send-out pickers: "Riverfolk Spears · Riverfolk · 11–13 soldiers" (the range, never a true count).
## A sighted entry's `kind` of an enemy recon party (its count is working hands, not warriors).
const SIGHTED_KIND_KEY := "kind"
const SIGHTED_KIND_SCOUTS := "scouts"
const SIGHTED_CARD_HANDS_KEY := "Hands"

# ---- Units on a hex (the selection card's rows and the sighted-army card) ------------------------------------

const SIDE_OWN := "own"
const SIDE_OTHER := "other"
const UNIT_LEVEL_WORD_KEY := "level_word"
## Screen octants from east, clockwise (y grows downward): the words a heading is told in.
const COMPASS_WORDS := ["east", "south-east", "south", "south-west", "west", "north-west", "north", "north-east"]
## The roster group header over the army rows (one per people on the hex).
const ARMIES_HEADER := "Armies"
const UNIT_ROW_META_FORMAT := "%d"
## One army row per people on a hex. Mine reads `<name>`, the lowest unit above all of my units there (or `N units` when that is
## the people's box), under the faction-colour square that already says it is mine; another people's reads `<people> army`.
const OWN_ARMY_MANY_UNITS_FORMAT := "%d units"
const OTHER_ARMY_ROW_FORMAT := "%s army"
const ARMY_TOOLTIP_UNITS_ONE := "1 unit"
const ARMY_TOOLTIP_UNITS_FORMAT := "%d units"
const ARMY_TOOLTIP_SOLDIERS_FORMAT := "%s soldiers"
const ARMY_TOOLTIP_JOIN := " · "
const ARMY_TOOLTIP_STATUS_UNDERSCORE := "_"
const ARMY_TOOLTIP_STATUS_SPACE := " "
## The key of an `armies_on_tile` row for my own people; another people's is `OTHER_ARMY_KEY_PREFIX + faction`.
const OWN_ARMY_KEY := "own"
const OTHER_ARMY_KEY_PREFIX := "other:"
const UNIT_ROW_HOME_TOOLTIP := "Open this unit in the order of battle."
const SIGHTED_CARD_WARRIORS_KEY := "Soldiers"
const SIGHTED_CARD_STATUS_KEY := "Status"
const SIGHTED_CARD_NAME_KEY := "Army"
const SIGHTED_CARD_IN_SIGHT := "In sight now"
const SIGHTED_CARD_LAST_SEEN_FORMAT := "Last seen %d turns ago"
const SIGHTED_CARD_LAST_SEEN_ONE := "Last seen 1 turn ago"
const SIGHTED_CARD_CERTAINTY_TOOLTIP := "How well we know them. It grows each turn they are in sight, faster from nearer."
const SIGHTED_SEE_ARMY_TEXT := "See their army ›"
const SIGHTED_SEE_ARMY_TOOLTIP := "Open the card for that army."
const SIGHTED_RANGE_FORMAT := "%d–%d"
const SIGHTED_CARD_ATTACK_TEXT := "Attack"
const SIGHTED_CARD_PEOPLE_FALLBACK := "Another people"

const OWN_CARD_UNITS_KEY := "Units"

## The short card for MY army row: `Army` (the unit it is named after, or `N units`), `Soldiers`, `Units` when more than
## one stands there, `Status` when every unit shares one. No Attack: it is mine.
static func own_card_lines(row: Dictionary) -> Array[String]:
	var lines: Array[String] = ["%s: %s" % [SIGHTED_CARD_NAME_KEY, String(row.get("label", ""))],
		"%s: %d" % [SIGHTED_CARD_WARRIORS_KEY, int(row.get("warriors", 0))]]
	if int(row.get("count", 0)) > 1:
		lines.append("%s: %d" % [OWN_CARD_UNITS_KEY, int(row["count"])])
	var status := String(row.get("status", ""))
	if status != "":
		lines.append("%s: %s" % [SIGHTED_CARD_STATUS_KEY, status.replace(ARMY_TOOLTIP_STATUS_UNDERSCORE, ARMY_TOOLTIP_STATUS_SPACE)])
	return lines

## An `ArmyTree.armies_on_tile` row's hover: the unit count and soldiers, then (mine) the status when every unit shares
## one, or (another people's) whether they are in sight or when they were last seen.
static func army_row_tooltip(row: Dictionary, turn: int = 0) -> String:
	var count := int(row.get("count", 0))
	# The row's name leads: a long one is cut short with an ellipsis on the row, and the hover states it in full.
	var parts: Array[String] = [String(row.get("name", "")),
		ARMY_TOOLTIP_UNITS_ONE if count == 1 else ARMY_TOOLTIP_UNITS_FORMAT % count,
		ARMY_TOOLTIP_SOLDIERS_FORMAT % row_count_text(row)]
	if String(row.get("side", "")) == SIDE_OWN:
		var status := String(row.get("status", ""))
		if status != "":
			parts.append(status.replace(ARMY_TOOLTIP_STATUS_UNDERSCORE, ARMY_TOOLTIP_STATUS_SPACE))
	else:
		var oldest := 0
		for sight in row.get("sighted", []):
			oldest = maxi(oldest, ArmyTree.turns_ago(sight, turn))
		if oldest == 0:
			parts.append(SIGHTED_CARD_IN_SIGHT)
		else:
			parts.append(SIGHTED_CARD_LAST_SEEN_ONE if oldest == 1 else SIGHTED_CARD_LAST_SEEN_FORMAT % oldest)
	return ARMY_TOOLTIP_JOIN.join(parts)

## A count that may be a range: `N` when low == high, else `L–H` (en dash).
static func range_text(low: int, high: int) -> String:
	return str(high) if low >= high else SIGHTED_RANGE_FORMAT % [low, high]

static func sighted_low(army: Dictionary) -> int:
	return int(army.get(SIGHTED_SIZE_LOW_KEY, 0))

## The top of the range: the number any odds or size-ordered logic works from (the worst case we must plan for).
static func sighted_high(army: Dictionary) -> int:
	return int(army.get(SIGHTED_SIZE_HIGH_KEY, 0))

static func sighted_count_text(army: Dictionary) -> String:
	return range_text(sighted_low(army), sighted_high(army))

## An `armies_on_tile` row's count text: a range for another people's row (`warriors_low`..`warriors`), else the figure.
static func row_count_text(row: Dictionary) -> String:
	return range_text(int(row.get("warriors_low", row.get("warriors", 0))), int(row.get("warriors", 0)))

# ---- The enemy-army card (`EnemyArmyCard`, the scouting report) ---------------------------------------------------

const SIGHTED_CARD_ATTACK_TOOLTIP := "Open the order of battle and pick who goes after this army."
const ENEMY_TONE_NEUTRAL := "neutral"
const ENEMY_TONE_AMBER := "amber"
const ENEMY_TONE_DANGER := "danger"
const ENEMY_TONE_GREY := "grey"
const ENEMY_STATUS_RAISING := "Raising an army"
const ENEMY_STATUS_RAISING_AT_FORMAT := "at %s"
const ENEMY_STATUS_MARCHING_ON_FORMAT := "Marching on %s"
const ENEMY_STATUS_MARCHING := "Marching"
const ENEMY_STATUS_AWAY_ONE := "1 turn away"
const ENEMY_STATUS_AWAY_FORMAT := "%d turns away"
const ENEMY_STATUS_HEADING_FORMAT := "heading %s"
const ENEMY_STATUS_GATES_FORMAT := "At %s's gates"
const ENEMY_STATUS_GATES_GENERIC := "At the gates"
const ENEMY_STATUS_GATES_DETAIL := "attack next turn"
const ENEMY_STATUS_BATTLE := "In battle"
const ENEMY_STATUS_HOME := "Going home"
const ENEMY_STATUS_LAST_SEEN := "Last seen"
const ENEMY_STATUS_LAST_SEEN_FORMAT := "turn %d · %s"
const ENEMY_AGO_ONE := "1 turn ago"
const ENEMY_AGO_FORMAT := "%d turns ago"
const ENEMY_COUNT_GUESS := "our best guess"
const ENEMY_COUNT_EXACT := "exact count"
const ENEMY_COUNT_UNIT_SOLDIERS := "soldiers"
const ENEMY_COUNT_UNIT_HANDS := "hands"
const ENEMY_CAMP_TICK_FORMAT := "%s %d"
## The bar's one tooltip sentence: what the solid, striped and blue parts are.
const ENEMY_STRENGTH_TOOLTIP := "Solid is the strength we are sure of.\nStriped is as much more as there could be."
const ENEMY_STRENGTH_TOOLTIP_CAMP_FORMAT := "Solid is the strength we are sure of.\nStriped is as much more as there could be.\nBlue is %s's own."
const ENEMY_STRENGTH_UNIT := "strength"
const ENEMY_STRENGTH_UNKNOWN := "Not enough to judge"
## `Get within N hexes to see their arms`: N is `intel_weapons_tiles` from `army_learning` (`HudArmyVocab.intel_weapons_tiles`).
const ENEMY_STRENGTH_HINT_FORMAT := "Get within %d hexes to see their arms"
const ENEMY_SOLDIERS_FORMAT := "%s soldiers"
const ENEMY_SOLDIERS_ONE := "1 soldier"
const ENEMY_SOLDIERS_ARMS_FORMAT := "%s · %s"
const ENEMY_ARMS_MOSTLY_FORMAT := "mostly %s"
const ENEMY_ARMS_SOME_FORMAT := "some %s"
const ENEMY_ARMS_JOIN := ", "
## How many of the seen weapons the soldiers line names, commonest first.
const ENEMY_ARMS_NAMED := 2
const ENEMY_TILE_TURN_FORMAT := "· turn %d"
const ENEMY_ORDERS_HEADER := "THEIR ORDERS"
const ENEMY_ORDERS_FOLLOWED_ONE := "Followed 1 turn"
const ENEMY_ORDERS_FOLLOWED_FORMAT := "Followed %d turns"
const ENEMY_ORDERS_FOLLOW_PROMPT := "Follow them with recon"
const ENEMY_ORDERS_STANCE_LABEL := "Stance"
const ENEMY_ORDERS_FRONT_LABEL := "Front line"
const ENEMY_ORDERS_PURSUE_LABEL := "Pursuit"
const ENEMY_ORDERS_UNKNOWN_MARK := "?"
const ENEMY_STANCE_TOOLTIP_FORMAT := "%d%% hold back to defend, the rest attack"
const ENEMY_BUTTON_RECON := "Send recon"
const ENEMY_BUTTON_RECALL := "Recall recon"
const ENEMY_BUTTON_RECON_TOOLTIP := "A recon party follows the army and keeps it in sight.\nIt also learns their orders."
const ENEMY_BUTTON_RECALL_TOOLTIP := "Bring the recon party home."
const ENEMY_BUTTON_RECON_NONE_FREE := "No one free to send as recon."
const ENEMY_RECON_BAND_KEY := "band"
const ENEMY_RECON_NAME_KEY := "name"
const ENEMY_RECON_STRENGTH_KEY := "strength"

## What an enemy army is doing, told for the card's status band: `{tone, text, detail}`. `camp_name` is the camp of
## ours it is closing on or standing at the gates of ("" when neither).
static func enemy_status(army: Dictionary, turn: int, camp_name: String) -> Dictionary:
	if not bool(army.get("in_sight", true)):
		var ago := ArmyTree.turns_ago(army, turn)
		return {"tone": ENEMY_TONE_GREY, "text": ENEMY_STATUS_LAST_SEEN, "detail": ENEMY_STATUS_LAST_SEEN_FORMAT % [
			int(army.get(SIGHTED_LAST_SEEN_KEY, 0)), ENEMY_AGO_ONE if ago == 1 else ENEMY_AGO_FORMAT % ago]}
	var status := String(army.get(UNIT_STATUS_KEY, ""))
	if is_assembling(army):
		return {"tone": ENEMY_TONE_NEUTRAL, "text": ENEMY_STATUS_RAISING,
			"detail": ENEMY_STATUS_RAISING_AT_FORMAT % raising_place(army)}
	if status == STATUS_AT_GATES:
		return {"tone": ENEMY_TONE_DANGER, "text": ENEMY_STATUS_GATES_FORMAT % camp_name if camp_name != "" \
			else ENEMY_STATUS_GATES_GENERIC, "detail": ENEMY_STATUS_GATES_DETAIL}
	if status == STATUS_ENGAGED:
		return {"tone": ENEMY_TONE_DANGER, "text": ENEMY_STATUS_BATTLE, "detail": ""}
	if status == STATUS_RETURNING:
		return {"tone": ENEMY_TONE_NEUTRAL, "text": ENEMY_STATUS_HOME, "detail": ""}
	var toward := String(army.get("toward_band_name", ""))
	if toward != "":
		var reach := int(army.get("turns_to_reach", 0))
		return {"tone": ENEMY_TONE_AMBER, "text": ENEMY_STATUS_MARCHING_ON_FORMAT % toward,
			"detail": ENEMY_STATUS_AWAY_ONE if reach <= 1 else ENEMY_STATUS_AWAY_FORMAT % reach}
	var here := Vector2i(int(army.get("x", 0)), int(army.get("y", 0)))
	var prev := Vector2i(int(army.get("prev_x", -1)), int(army.get("prev_y", -1)))
	var heading := ""
	if prev.x >= 0 and prev.y >= 0 and prev != here:
		heading = ENEMY_STATUS_HEADING_FORMAT % ArmyTree.compass_word(prev, here)
	return {"tone": ENEMY_TONE_AMBER, "text": ENEMY_STATUS_MARCHING, "detail": heading}


# ---- Strength and Readiness (#1003) -----------------------------------------------------------------------------
## "Strength" only ever means the fighting power of `docs/plan_battles.md` ("Decided: Strength, Readiness and the force card"):
## soldiers times what they fight with, the same figure for our units, a camp and an enemy.

const UNIT_STRENGTH_ON_ROLL_KEY := "strength"
const UNIT_READINESS_KEY := "readiness"
const UNIT_READINESS_WORD_KEY := "readiness_word"
const UNIT_NEAR_BREAKING_KEY := "near_breaking"
const UNIT_WOUNDED_ON_ROW_KEY := "wounded"
const BAND_CAMP_STRENGTH_KEY := "camp_strength"
## The home Squads' Strength alone, without the militia (what a sally takes into the open).
const BAND_GUARD_STRENGTH_KEY := "guard_strength"
const SIGHTED_HAS_STRENGTH_KEY := "has_strength"
const SIGHTED_STRENGTH_LOW_KEY := "strength_low"
const SIGHTED_STRENGTH_HIGH_KEY := "strength_high"
const SIGHTED_HAS_READINESS_KEY := "has_readiness"
const SIGHTED_READINESS_KEY := "readiness"
const SIGHTED_READINESS_WORD_KEY := "readiness_word"
const SIGHTED_FATIGUE_KEY := "fatigue"
const SIGHTED_MADE_OUT_KEY := "made_out"
const SIGHTED_CHAIN_KEY := "chain"
const CHAIN_UNIT_KEY := "unit"
const CHAIN_NAME_KEY := "name"
const CHAIN_LEVEL_KEY := "level"

## The gauge: `READINESS_STEPS` pips, `round(readiness * steps)` lit.
const READINESS_STEPS := 10
const READINESS_TITLE := "READINESS"
const READINESS_WORDS := ["Fresh", "Worn", "Battered"]
const READINESS_WORD_TIERS := {"fresh": READINESS_FRESH, "worn": READINESS_WORN, "battered": READINESS_BATTERED}
const READINESS_UNKNOWN_WORD := "Unknown"
## `Get within N hexes to see how fit they are`: N is `intel_wounded_tiles` from `army_learning`; at 1 it is "right beside them".
const READINESS_UNKNOWN_HINT_ADJACENT := "Get right beside them to see how fit they are."
const READINESS_UNKNOWN_HINT_FORMAT := "Get within %d hexes to see how fit they are."
const READINESS_GAUGE_TOOLTIP := "The share of its strength this army could field today."
const READINESS_CHIP_WOUNDED_FORMAT := "%d wounded"
const READINESS_CHIP_TIRED := "Tired"
const READINESS_CHIP_HUNGRY := "Hungry"
const READINESS_CHIP_NEAR_BREAKING := "Near breaking"
const READINESS_CHIP_WOUNDED_TIP := "Out of the fight while they heal."
const READINESS_CHIP_TIRED_TIP := "Tiredness takes a share off how hard they hit."
const READINESS_CHIP_HUNGRY_TIP := "Away from supply with no food left: its soldiers are deserting. This does not move the gauge."
## `%d` is `near_breaking_morale` from `army_learning`, as a percent.
const READINESS_CHIP_NEAR_BREAKING_TIP_FORMAT := "Morale is under %d%%: one more blow could break it. This does not move the gauge."
const STRENGTH_BESIDE_FORMAT := "· %s strength"
const STRENGTH_NAME := "UnitStrength"
const READINESS_NAME := "UnitReadiness"
const STRENGTH_TOOLTIP := "Soldiers times what they fight with: how hard this unit hits once it is whole."

## The force card (`ForceCard`).
const FORCE_TITLE_FORMAT := "%s army"
const FORCE_SUBTITLE_FORMAT := "%s · %d units seen"
const FORCE_UNKNOWN_ROW_TITLE := "Can't make them out"
const FORCE_UNKNOWN_ROW_TOOLTIP := "Not seen well enough yet to tell what they are or who leads them."
const FORCE_MIN_UNITS := 2

## A number grouped in thousands: 1300 -> "1,300".
static func grouped(count: int) -> String:
	var digits := str(absi(count))
	var out := ""
	var place := 0
	for i in range(digits.length() - 1, -1, -1):
		if place > 0 and place % 3 == 0:
			out = "," + out
		out = digits[i] + out
		place += 1
	return ("-" if count < 0 else "") + out

## `850–1,300` or `1,300` when the range has closed.
static func grouped_range(low: int, high: int) -> String:
	return grouped(high) if low >= high else "%s–%s" % [grouped(low), grouped(high)]

## The sentence saying how close to get to read an army's Readiness (`intel_wounded_tiles` hexes).
static func readiness_unknown_hint() -> String:
	if intel_wounded_tiles <= 1:
		return READINESS_UNKNOWN_HINT_ADJACENT
	return READINESS_UNKNOWN_HINT_FORMAT % intel_wounded_tiles

## The Near breaking chip's tooltip, with the sim's morale line (`near_breaking_morale`) as a percent.
static func near_breaking_tip() -> String:
	return READINESS_CHIP_NEAR_BREAKING_TIP_FORMAT % roundi(near_breaking_morale * DEFENCE_PERCENT_SCALE)

## The tier of a Readiness share (`READINESS_FRESH` / `_WORN` / `_BATTERED`).
static func readiness_tier(readiness: float) -> int:
	if readiness >= readiness_fresh_at:
		return READINESS_FRESH
	if readiness >= readiness_worn_at:
		return READINESS_WORN
	return READINESS_BATTERED

## The tier a wire word names; `-1` for a word that is not one of the three.
static func readiness_tier_of_word(word: String) -> int:
	return int(READINESS_WORD_TIERS.get(word.to_lower(), -1))

## An own unit's tier: its wire word, else its number.
static func unit_readiness_tier(unit: Dictionary) -> int:
	var tier := readiness_tier_of_word(String(unit.get(UNIT_READINESS_WORD_KEY, "")))
	return tier if tier >= 0 else readiness_tier(float(unit.get(UNIT_READINESS_KEY, 1.0)))

## The lit pips of a Readiness share.
static func readiness_lit(readiness: float) -> int:
	return roundi(clampf(readiness, 0.0, 1.0) * READINESS_STEPS)

## The Strength-weighted mean Readiness of the `entries` whose `has_key` is true (`""` = all of them), weighted by
## `weight_key` (a missing or zero weight counts as 1 so a lone unit still answers). `{known, value}`.
static func weighted_readiness(entries: Array, readiness_key: String, has_key: String, weight_key: String) -> Dictionary:
	var total := 0.0
	var sum := 0.0
	for variant in entries:
		var entry: Dictionary = variant
		if has_key != "" and not bool(entry.get(has_key, false)):
			continue
		var weight := maxf(float(entry.get(weight_key, 0)), 1.0)
		total += weight
		sum += weight * float(entry.get(readiness_key, 0.0))
	if total <= 0.0:
		return {"known": false, "value": 0.0}
	return {"known": true, "value": sum / total}

## `mostly spears, some bows` / `spears, bows` / `""` for the seen weapons (`[{item, name, count}]`).
static func arms_text(weapons: Array) -> String:
	var sorted: Array = weapons.duplicate()
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("count", 0)) > int(b.get("count", 0)))
	var total := 0
	for weapon in sorted:
		total += int((weapon as Dictionary).get("count", 0))
	if sorted.is_empty() or total <= 0:
		return ""
	var names: Array = []
	for i in range(mini(sorted.size(), ENEMY_ARMS_NAMED)):
		names.append(_plural_lower(String((sorted[i] as Dictionary).get("name", ""))))
	var first := int((sorted[0] as Dictionary).get("count", 0))
	if first * 2 > total:
		var parts: Array = [ENEMY_ARMS_MOSTLY_FORMAT % names[0]]
		if names.size() > 1:
			parts.append(ENEMY_ARMS_SOME_FORMAT % names[1])
		return ENEMY_ARMS_JOIN.join(parts)
	return ENEMY_ARMS_JOIN.join(names)

static func _plural_lower(item_name: String) -> String:
	var word := item_name.to_lower()
	return word if word.ends_with("s") else word + "s"

## `850–1,300 soldiers · mostly spears, some bows` for a sighted army (the arms part drops when no weapons are known).
static func soldiers_line(army: Dictionary) -> String:
	var low := sighted_low(army)
	var high := sighted_high(army)
	var count := ENEMY_SOLDIERS_ONE if high == 1 and low >= high else ENEMY_SOLDIERS_FORMAT % grouped_range(low, high)
	var arms := arms_text(army.get(SIGHTED_WEAPONS_KEY, [])) if bool(army.get(SIGHTED_HAS_WEAPONS_KEY, false)) else ""
	return count if arms == "" else ENEMY_SOLDIERS_ARMS_FORMAT % [count, arms]

## The reason chips of a Readiness block: `[{text, tip, warn}]`. `wounded` and `tired` are the reasons the gauge fell.
static func readiness_chips(wounded: int, tired: bool) -> Array:
	var chips: Array = []
	if wounded > 0:
		chips.append({"text": READINESS_CHIP_WOUNDED_FORMAT % wounded, "tip": READINESS_CHIP_WOUNDED_TIP, "warn": false})
	if tired:
		chips.append({"text": READINESS_CHIP_TIRED, "tip": READINESS_CHIP_TIRED_TIP, "warn": false})
	return chips
