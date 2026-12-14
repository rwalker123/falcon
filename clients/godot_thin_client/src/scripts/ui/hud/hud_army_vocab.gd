class_name HudArmyVocab

## **THE ORDER OF BATTLE -- wire keys, command tokens, words and metrics** (`docs/plan_battles.md`,
## "The order of battle"). Every label, key and size the order-of-battle panel uses lives here, so a
## key is spelled once. All `const` leaves: nothing here holds state.

# ---- The wire: the `army` section (`dict/battles.rs`, `army_to_array`) -------------------------------

const ARMY_KEY := "army"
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
const UNIT_TARGET_BAND_KEY := "target_band"
## The army a unit is chasing (0 for a band target; then `target_name` is the army's name).
const UNIT_TARGET_UNIT_KEY := "target_unit"
const UNIT_TARGET_NAME_KEY := "target_name"
const UNIT_FOOD_TURNS_KEY := "food_turns"
const UNIT_IN_SUPPLY_KEY := "in_supply"
## The battle readings: the battle the unit is in (`NO_BATTLE` none), its group's morale (1 out of battle),
## its mean fatigue and whether its group broke.
const UNIT_BATTLE_KEY := "battle"
const UNIT_MORALE_KEY := "morale"
const UNIT_FATIGUE_KEY := "fatigue"
const UNIT_ROUTED_KEY := "routed"
const NO_BATTLE := 0
const STATUS_HOME := "home"
const STATUS_MARCHING := "marching"
const STATUS_ARRIVED := "arrived"
const STATUS_ENGAGED := "engaged"
const STATUS_AWAITING_VICTORY := "awaiting_victory"
const STATUS_RETURNING := "returning"
## A marching unit halted at the camp it marches on, a turn before the battle opens.
const STATUS_AT_GATES := "at_gates"
## A raised unit's first turn, spent in its own camp before it takes a step (#969). It has no heading.
const STATUS_ASSEMBLING := "assembling"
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
const LEVEL_MARKS := ["•••", "I", "III", "XX", "XXXX", "XXXXX"]
## Readiness of a set of own units (`ArmyTree.readiness`): the colour of a field unit's bar and a camp shield's fill.
const READINESS_READY := 0
const READINESS_SHORT := 1
const READINESS_CRITICAL := 2
## A staffing or equipment ratio under this is CRITICAL rather than SHORT. A client-side lever: the Workbench's manifest
## tunes sim config only, so it is a named constant here.
const READINESS_CRITICAL_CUT := 0.5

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
## `unit_attack <faction> <unit> <enemy_unit>`: send a unit at a SIGHTED army (a chase, not a march on a band).
const VERB_ATTACK := "attack"
const VERBS := [VERB_NEW, VERB_WAR_PARTY, VERB_RESIZE, VERB_DISBAND, VERB_RENAME, VERB_ORDERS, VERB_REQUEST, VERB_MOVE,
	VERB_MARCH, VERB_RECALL, VERB_VICTORY, VERB_ATTACK]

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
## Present on a march payload only when the player typed a food-turns override.
const PAYLOAD_FOOD := "food"

const COMMAND_DEFAULT_WORD := "default"
const COMMAND_FOLLOW_WORD := "follow"
const COMMAND_NAME_FORMAT := "name=%s"
const COMMAND_UNIT_FORMAT := "unit=%d"
const COMMAND_FOOD_FORMAT := "food=%d"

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
const MESSAGE_VICTORY_FORMAT := "%s ordered."

# ---- Words ---------------------------------------------------------------------------------------------

## **THE TARGET IS PICKED ON THE MAP** (`targeting.md`): March on... and a war party arm the ONE verb pick, and the
## click commits. The mission names key the pick, its banner command and its refusal title.
const PICK_MISSION_MARCH := "march"
const PICK_MISSION_RAID := "raid"
const PICK_COMMAND_MARCH := "march"
const PICK_COMMAND_RAID := "raid"
const PICK_COMMANDS := {PICK_MISSION_MARCH: PICK_COMMAND_MARCH, PICK_MISSION_RAID: PICK_COMMAND_RAID}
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
const WAR_PARTY_HOVER_BAND_FORMAT := "the band at %s"
const PICK_BUTTON_TEXT := "Pick the target on the map"
const PICK_BUTTON_ARMED_TEXT := "Click the map..."
const PICK_BUTTON_TOOLTIP := "Then click a band or an army on the map. Esc cancels."
const ZONE_CONTENT_NAME := "OrderOfBattlePanel"
const PANEL_TITLE := "ORDER OF BATTLE"
const PANEL_LINK_TEXT := "Order of battle →"
const PANEL_LINK_TOOLTIP := "Your people's soldiers: who commands whom, their orders and what they carry."
const BREADCRUMB_SEPARATOR := "›"
const NO_ARMY_TEXT := "No army yet. A tribe raises your first full-time soldiers, its guard."
const LEAF_TEXT := "The smallest unit: its soldiers, no units under it."

const WARRIORS_FORMAT := "%d soldiers"
const WARRIORS_ONE := "1 soldier"
const MORE_FORMAT := "+%d more"
const OWN_ORDERS_TEXT := "Own orders"
const FOLLOWS_FORMAT := "Follows %s"
const OPEN_TEXT := "Open ›"
const OPEN_TOOLTIP := "Show this unit's own units in the chart."
const HEADER_SUBLINE_FORMAT := "%s · %s · %s"
## A box's second line: `<army kind> · <size> · <leader>` on a guard, `<size> · <leader>` below it.
const SUBLINE_FORMAT := "%s · %s"
const KIND_WORD_GUARD := "Guard"
const AT_HOME_TEXT := "At home"
const ALL_HOME_TEXT := "All at home"
const MARCHING_ONE_FORMAT := "1 %s marching"
const MARCHING_MANY_FORMAT := "%d %ss marching"

const TAB_ORDERS := "orders"
const TAB_EQUIPMENT := "equipment"
const TAB_LEADER := "leader"
const TABS := [TAB_ORDERS, TAB_EQUIPMENT, TAB_LEADER]
const TAB_LABELS := {TAB_ORDERS: "Orders", TAB_EQUIPMENT: "Equipment", TAB_LEADER: "Leader"}

const ORDERS_OWN_LINE := "Own orders"
const ORDERS_FOLLOWS_FORMAT := "Follows %s's orders"
const ORDERS_STANCE_KEY := "Stance"
const ORDERS_STANCE_FORMAT := "%d%% defence"
const ORDERS_STANCE_TOOLTIP := "How the unit splits between holding and attacking. Defence guards; attack hits back and breaks the enemy sooner."
const ORDERS_FRONT_KEY := "Front line"
const ORDERS_PURSUE_KEY := "If they break"
const ORDERS_PURSUE_ON := "Pursue"
const ORDERS_PURSUE_OFF := "Let them go"
const ORDERS_FOLLOW_FORMAT := "Follow %s's orders instead"
const ORDERS_FOLLOW_TOOLTIP := "Drop this unit's own orders and take the ones above it."

const EQUIP_HEADERS := ["ITEM", "REQUESTED", "HAS", "SHORT"]
const EQUIP_EMPTY := "No weapons requested or held."
const EQUIP_EDITABLE_HINT := "Requested is what this unit asks for. What it lacks shows as Short."
const EQUIP_TOTALS_HINT := "The total of the units below. Change a request on the unit that holds the weapons."
const EQUIP_RESET_TEXT := "↺"
const EQUIP_RESET_TOOLTIP := "Back to the default request."
const EQUIP_MAX_REQUEST := 9999
const EQUIP_SPIN_WIDTH := 84.0
const EQUIP_COLUMN_SEPARATION := 14
const EQUIP_ROW_SEPARATION := 6

const LEADER_LEADS_FORMAT := "Leads %s"
## A unit starts leaderless: the wire's empty leader name. Leaders come from fighting.
const NO_LEADER_TEXT := "No leader"
const LEADER_TAB_NONE := "No leader — leaders come from fighting"

## A unit's create button names the size below it: `New Platoon` on a Company.
const MANAGE_NEW_FORMAT := "New %s"
const MANAGE_NEW_TOOLTIP_FORMAT := "Adds an empty %s under this %s."
const MANAGE_NAME_PLACEHOLDER := "Name"
const MANAGE_RENAME_KEY := "Name"
const MANAGE_RENAME_CONFIRM := "Rename"
const MANAGE_DISBAND_TEXT := "Disband"
const MANAGE_DISBAND_TOOLTIP := "Sends its soldiers home to work."
const MANAGE_MOVE_PLACEHOLDER := "Move under…"
const MANAGE_MOVE_TOOLTIP := "Put this unit, and the units under it, under another unit one size up in the same guard."
const MANAGE_HEADING := "UNITS"

## A Squad's soldier want: `Soldiers 2  − +`, the stepper's note naming the band it levies from.
const SOLDIERS_KEY := "Soldiers"
const SOLDIERS_NOTE_FORMAT := "+ levies a worker from %s (%d working). − sends one home."
const SOLDIERS_NOTE_AWAY := "Change its size when it is home."
const SOLDIERS_NOTE_NO_BAND := "+ levies a worker from the tribe's bands. − sends one home."
const SOLDIERS_FULLTIME_NOTE := "Full-time soldiers: they never work, and their bands still feed them."
const SOLDIERS_MORE_TOOLTIP := "Levy one more worker into this Squad."
const SOLDIERS_LESS_TOOLTIP := "Send one soldier home to work."
## What a guard and the root say about themselves: two lines at most.
const GUARD_NOTE_FORMAT := "Guard of %s. Standing orders from %s; it defends %s's lands."
const GUARD_LEADER_TRIBE := "the tribe leader"
const GUARD_LEADER_CITY := "the Mayor"
const GUARD_GOVERNMENT_TRIBE := "tribe"
const GUARD_GOVERNMENT_CITY := "city"
const GUARD_NAME_SUFFIX := " Guard"
const SIZE_NOTE_FORMAT := "It is one %s. Learn %s and it becomes one %s, with room for more than one %s."
const SIZE_NOTE_TOP_FORMAT := "It is one %s."
const SIZE_NOTE_CAPPED_FORMAT := "It is one %s: a guard never needs more."
const ORDERS_AS_TODAY_NOTE := "Orders (stance, front line, if they break) are below."
const MARCH_ELSEWHERE_NOTE := "March on… and Recall… are on %s, at the top, where you choose who goes."
const LEARNED_FORMAT := "Learned: %s"
const LEARNED_NEXT_FORMAT := "Learned: %s · %d battles to %s"
const LEARNED_NEXT_ONE_FORMAT := "Learned: %s · 1 battle to %s"

const AWAY_REASON := "Away — recall it first"
const STATUS_MARCHING_FORMAT := "Marching on %s"
const STATUS_CHASING_FORMAT := "Chasing the %s"
const STATUS_ARRIVED_FORMAT := "Arrived at %s"
const STATUS_ENGAGED_FORMAT := "Fighting at %s"
const STATUS_AWAITING_FORMAT := "Took %s — your orders"
const STATUS_RETURNING_TEXT := "Returning home"
const STATUS_ASSEMBLING_TEXT := "Assembling in camp"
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
const RECALL_TEXT := "Recall"
const RECALL_TOOLTIP := "Turn the unit around; its soldiers go back to their band when it is home."
const MARCH_FOOD_KEY := "Food (turns)"
const MARCH_FOOD_PLACEHOLDER := "default"
const MARCH_FOOD_TOOLTIP := "Turns of food to carry. Blank: sized to the trip."

# ---- The root box: March on… / Recall… and the "who goes" chooser ------------------------------------------

const ROOT_PANE_SUB_FORMAT := "Every army of your people · %s"
const ROOT_MARCH_TEXT := "March on…"
const ROOT_MARCH_NOTE := "Choose who goes, from any army, then the target."
const ROOT_MARCH_NONE_NOTE := "No Squad is at home with soldiers to send."
const ROOT_RECALL_TEXT := "Recall…"
const ROOT_RECALL_NONE_NOTE := "Nobody is marching."
const ROOT_RECALL_FORMAT := "%s marching."
const CHOOSER_MARCH_TITLE := "Who marches?"
const CHOOSER_RECALL_TITLE := "Who comes home?"
const CHOOSER_ALL_FORMAT := "%s (all of it)"
const CHOOSER_SQUAD_FORMAT := "%s · %s · %s"
const CHOOSER_GO_RECALL := "Recall them"
const CHOOSER_CANCEL := "Cancel"
const CHOOSER_INDENT := 22
const CHOOSER_MODE_MARCH := "march"
const CHOOSER_MODE_RECALL := "recall"
const MARCHING_STATUS_TEXT := "Marching"

# ---- Overview / Detail ---------------------------------------------------------------------------------

const VIEW_OVERVIEW := "overview"
const VIEW_DETAIL := "detail"
const VIEWS := [VIEW_OVERVIEW, VIEW_DETAIL]
const VIEW_LABELS := {VIEW_OVERVIEW: "Overview", VIEW_DETAIL: "Detail"}
const VIEW_ROW_SEPARATION := 4
## The org chart's small boxes: a width for a unit, a wider one for the people's box, their height and the gaps.
const OVERVIEW_BOX_WIDTH := 76.0
const OVERVIEW_ROOT_WIDTH := 110.0
const OVERVIEW_BOX_HEIGHT := 24.0
const OVERVIEW_H_GAP := 8.0
const OVERVIEW_V_GAP := 20.0
const OVERVIEW_LINE_WIDTH := 1.0
const OVERVIEW_FONT_SIZE := 11
## The chart's type never shrinks below this, however far the boxes scale.
const OVERVIEW_FONT_MIN := 9
## The narrowest a scaled box may get before the chart becomes an indented outline instead.
const OVERVIEW_MIN_BOX_WIDTH := 40.0
## The width the zone gives the chart: the army zone's 354 less its scrollbar and margins.
const OVERVIEW_FIT_WIDTH := 320.0
const OVERVIEW_OUTLINE_PAD := 6.0
const OVERVIEW_OUTLINE_INDENT := 16.0
const OVERVIEW_OUTLINE_ROW_GAP := 4.0
const OVERVIEW_OUTLINE_FORMAT := "%s · %s"
const OVERVIEW_MARCHING_FILL := Color(0.42, 0.66, 0.86)
const OVERVIEW_MARCHING_INK := Color(0.06, 0.09, 0.11)
## Short forms of the size words the overview's boxes carry; a word not here is cut to `ABBREVIATION_FALLBACK_CHARS`.
const LEVEL_ABBREVIATIONS := {"Squad": "Sq", "Platoon": "Pl", "Company": "Co", "Battalion": "Bn",
	"Brigade": "Bde", "Division": "Div", "Corps": "Corps", "Army": "Army"}
const ABBREVIATION_FALLBACK_CHARS := 3
const OVERVIEW_GUARD_FORMAT := "Guard · %s"
const OVERVIEW_TIP_FORMAT := "%s · %s · %s"
const OVERVIEW_ROOT_TIP_FORMAT := "%s · every army"

# ---- The in-battle readout (`UnitBattleReadout`) ---------------------------------------------------------

const READOUT_MORALE_TOOLTIP_FORMAT := "Morale %d%% — a group breaks and runs when it reaches 0."
const READOUT_FATIGUE_FORMAT := "Tired %d%%"
const READOUT_FATIGUE_TOOLTIP := "Tiredness — tired fighters land fewer blows and are easier to hit."
const READOUT_ROUTED_TEXT := "Routed"
const READOUT_ROUTED_TOOLTIP := "Its formation broke: it has left the fight."
const READOUT_PERCENT_SCALE := 100
## Morale draws amber under this share.
const READOUT_MORALE_WARN_SHARE := 0.4
const READOUT_BAR_WIDTH := 64.0
const READOUT_BAR_HEIGHT := 6.0
const READOUT_SEPARATION := 6

# ---- Portraits (`InitialsDisc`) ------------------------------------------------------------------------

const PORTRAIT_COUNT := 8
const PORTRAIT_PATH_FORMAT := "res://assets/portraits/war_leader_%02d.png"

## Whether a unit is garrisoned (the opposite of `is_away`). The map draws no symbol for a garrisoned unit. Today the
## only garrison is the unit's band camp (status `home`); a city or barracks garrison is the same rule.
static func is_garrisoned(unit: Dictionary) -> bool:
	return not is_away(unit)

## Whether a unit is out on a march (any status but home; an absent status reads as home).
static func is_away(unit: Dictionary) -> bool:
	var status := String(unit.get(UNIT_STATUS_KEY, STATUS_HOME))
	return status != STATUS_HOME and status != ""

## The unit's target, named: the wire name when the people knew it, else `Band <id>`.
static func target_label(unit: Dictionary) -> String:
	var named := String(unit.get(UNIT_TARGET_NAME_KEY, "")).strip_edges()
	return named if named != "" else TARGET_FALLBACK_FORMAT % int(unit.get(UNIT_TARGET_BAND_KEY, 0))

## "Marching on X" / "Arrived at X" / "Returning home"; an unknown status is its raw word.
static func status_line(unit: Dictionary) -> String:
	var status := String(unit.get(UNIT_STATUS_KEY, STATUS_HOME))
	match status:
		STATUS_MARCHING:
			if int(unit.get(UNIT_TARGET_UNIT_KEY, 0)) != 0:
				return STATUS_CHASING_FORMAT % target_label(unit)
			return STATUS_MARCHING_FORMAT % target_label(unit)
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
			return STATUS_ASSEMBLING_TEXT
	return status

## The short word on a chart box: Marching / Arrived / Returning, else the raw status.
static func status_tag(unit: Dictionary) -> String:
	var status := String(unit.get(UNIT_STATUS_KEY, STATUS_HOME))
	match status:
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
	return status

## Whether the unit is in a battle (the wire's `battle`, 0 for none).
static func in_battle(unit: Dictionary) -> bool:
	return int(unit.get(UNIT_BATTLE_KEY, NO_BATTLE)) != NO_BATTLE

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
	var camp := String(army.get(SIGHTED_CAMP_NAME_KEY, "")).strip_edges()
	if camp == "":
		camp = RAISING_AT_HEX_FORMAT % [int(army.get("x", 0)), int(army.get("y", 0))]
	return RAISING_AT_FORMAT % [people, camp]

static func food_text(turns: int) -> String:
	return FOOD_TURNS_ONE if turns == 1 else FOOD_TURNS_FORMAT % turns

# ---- Metrics ---------------------------------------------------------------------------------------------

## The detail pane's width for wrapping text: the army zone's 354 less its scrollbar and margins.
const DETAIL_WIDTH := 300.0
const COLUMN_SEPARATION := 14
## Gap between the Orders / Equipment / Leader tab buttons.
const TAB_SEPARATION := 4
const CHART_SEPARATION := 10
const KID_BOX_WIDTH := 172.0
const FOCUS_BOX_WIDTH := 300.0
const KID_GAP := 8
## How many of a child's own children its box lists before "+N more".
const KID_CHILD_ROWS := 4
const BOX_PADDING := 8
const BOX_ROW_SEPARATION := 3
const BOX_BORDER := 1
const BOX_BORDER_SELECTED := 2
const BOX_CORNER_RADIUS := 4
const MARK_FONT_SIZE := 10
const NAME_FONT_SIZE := 13
const SMALL_FONT_SIZE := 11
const HEADER_NAME_FONT_SIZE := 14
const CHIP_DISC_SIZE := 28.0
const FOCUS_DISC_SIZE := 38.0
const HEADER_DISC_SIZE := 36.0
const LEADER_DISC_SIZE := 72.0
const LEADER_NAME_FONT_SIZE := 18
const DISC_FONT_RATIO := 0.4
const SECTION_SEPARATION := 8
const ROW_SEPARATION := 6
const ROW_KEY_WIDTH := 92.0
const STANCE_LABEL_WIDTH := 84.0
const DRAFT_NAME_WIDTH := 160.0
const DEFENCE_PERCENT_SCALE := 100
const DEFENCE_DECIMALS := 2

# ---- Sighted armies (`ArmySection.sighted`, "Sighting is a decision") ---------------------------------------

const SIGHTED_UNIT_KEY := "unit"
const SIGHTED_FACTION_KEY := "faction"
const SIGHTED_NAME_KEY := "unit_name"
const SIGHTED_PEOPLE_KEY := "people_name"
const SIGHTED_SIZE_KEY := "size"
## One option in the March / Send-out pickers: "Riverfolk Spears · Riverfolk · 12 warriors".
## A sighted entry's `kind` of an enemy recon party (its `size` is working hands, not warriors).
const SIGHTED_KIND_KEY := "kind"
const SIGHTED_KIND_SCOUTS := "scouts"
const SIGHTED_CARD_HANDS_KEY := "Hands"
## The attack picker card (opened from an army-sighted row's Attack button).
const ATTACK_TITLE := "SEND AGAINST AN ARMY"
const ATTACK_HEADING_FORMAT := "%s (%d soldiers)"
const ATTACK_HEADING_UNKNOWN := "That army"
const ATTACK_UNIT_FORMAT := "%s · %d soldiers"
const ATTACK_CONFIRM := "Attack"
const ATTACK_CANCEL := "Cancel"
const ATTACK_NONE := "No Squad can go. Levy soldiers into one first."
const ATTACK_WIDTH := 320.0
const ATTACK_PLACEMENT_X := 0.5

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
const ARMY_TOOLTIP_SOLDIERS_FORMAT := "%d soldiers"
const ARMY_TOOLTIP_JOIN := " · "
const ARMY_TOOLTIP_STATUS_UNDERSCORE := "_"
const ARMY_TOOLTIP_STATUS_SPACE := " "
## The key of an `armies_on_tile` row for my own people; another people's is `OTHER_ARMY_KEY_PREFIX + faction`.
const OWN_ARMY_KEY := "own"
const OTHER_ARMY_KEY_PREFIX := "other:"
const UNIT_ROW_HOME_TOOLTIP := "Open this unit in the order of battle."
const SIGHTED_CARD_PEOPLE_KEY := "People"
const SIGHTED_CARD_LEVEL_KEY := "Level"
const SIGHTED_CARD_WARRIORS_KEY := "Soldiers"
const SIGHTED_CARD_STATUS_KEY := "Status"
const SIGHTED_CARD_HEADING_KEY := "Heading"
const SIGHTED_CARD_SEEN_KEY := "Seen"
const SIGHTED_CARD_NAME_KEY := "Army"
const SIGHTED_CARD_IN_SIGHT := "In sight now"
const SIGHTED_CARD_LAST_SEEN_FORMAT := "Last seen %d turns ago"
const SIGHTED_CARD_LAST_SEEN_ONE := "Last seen 1 turn ago"
const SIGHTED_CARD_HEADING_FORMAT := "Heading %s"
const SIGHTED_CARD_ATTACK_TEXT := "Attack"
const SIGHTED_CARD_ATTACK_TOOLTIP := "Choose which unit goes after this army."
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
		ARMY_TOOLTIP_SOLDIERS_FORMAT % int(row.get("warriors", 0))]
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

## The read-only card's `Key: value` lines for a sighted army (the drawer renders them with the shared formatter).
static func sighted_card_lines(army: Dictionary, turn: int = 0) -> Array[String]:
	var lines: Array[String] = []
	lines.append("%s: %s" % [SIGHTED_CARD_NAME_KEY, String(army.get(SIGHTED_NAME_KEY, ""))])
	var people := String(army.get(SIGHTED_PEOPLE_KEY, "")).strip_edges()
	lines.append("%s: %s" % [SIGHTED_CARD_PEOPLE_KEY, people if people != "" else SIGHTED_CARD_PEOPLE_FALLBACK])
	var level_word := String(army.get(UNIT_LEVEL_WORD_KEY, ""))
	if level_word != "":
		lines.append("%s: %s" % [SIGHTED_CARD_LEVEL_KEY, level_word])
	var count_key := SIGHTED_CARD_HANDS_KEY if String(army.get(SIGHTED_KIND_KEY, "")) == SIGHTED_KIND_SCOUTS \
		else SIGHTED_CARD_WARRIORS_KEY
	lines.append("%s: %d" % [count_key, int(army.get(SIGHTED_SIZE_KEY, 0))])
	var status := String(army.get(UNIT_STATUS_KEY, ""))
	if is_assembling(army):
		lines.append("%s: %s" % [SIGHTED_CARD_STATUS_KEY, raising_line(army)])
	elif status != "":
		lines.append("%s: %s" % [SIGHTED_CARD_STATUS_KEY, status])
	var here := Vector2i(int(army.get("x", 0)), int(army.get("y", 0)))
	var prev_x := int(army.get("prev_x", -1))
	var prev_y := int(army.get("prev_y", -1))
	if not is_assembling(army) and prev_x >= 0 and prev_y >= 0 and Vector2i(prev_x, prev_y) != here:
		lines.append("%s: %s" % [SIGHTED_CARD_HEADING_KEY, ArmyTree.compass_word(Vector2i(prev_x, prev_y), here)])
	if bool(army.get("in_sight", true)):
		lines.append("%s: %s" % [SIGHTED_CARD_SEEN_KEY, SIGHTED_CARD_IN_SIGHT])
	else:
		var ago := ArmyTree.turns_ago(army, turn)
		lines.append("%s: %s" % [SIGHTED_CARD_SEEN_KEY,
			SIGHTED_CARD_LAST_SEEN_ONE if ago == 1 else SIGHTED_CARD_LAST_SEEN_FORMAT % ago])
	return lines
