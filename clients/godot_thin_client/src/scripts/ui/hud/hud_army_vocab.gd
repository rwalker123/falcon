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
const UNIT_BAND_KEY := "band"
const UNIT_HAS_BAND_KEY := "has_band"
const UNIT_WARRIORS_KEY := "warriors"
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
const ITEM_NAME_KEY := "item"
const ITEM_REQUESTED_KEY := "requested"
const ITEM_DEFAULT_KEY := "is_default"
const ITEM_HAS_KEY := "has"

const NO_UNIT := 0

const KIND_ARMY := "army"
const KIND_BAND := "band"
const KIND_HOME := "home"
const KIND_DRAFTED := "drafted"
## The kinds whose equipment request the player can set; an Army or Band unit shows the totals below it.
const KINDS_REQUESTING := [KIND_HOME, KIND_DRAFTED]

# ---- Level marks (APP-6 style) -----------------------------------------------------------------------

## Indexed by level, the last entry standing for every level past the end of the list.
const LEVEL_MARKS := ["•••", "I", "III", "XX", "XXXX", "XXXXX"]

# ---- Command payloads (`unit_order_requested`, spelled by `Main.format_unit_order`) ------------------

const VERB_KEY := "verb"
const VERB_DRAFT := "draft"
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
const VERBS := [VERB_DRAFT, VERB_RESIZE, VERB_DISBAND, VERB_RENAME, VERB_ORDERS, VERB_REQUEST, VERB_MOVE,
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
const COMMAND_FOOD_FORMAT := "food=%d"

const MESSAGE_DRAFT := "Unit drafted."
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

const PANEL_TITLE := "ORDER OF BATTLE"
const PANEL_LINK_TEXT := "Order of battle →"
const PANEL_LINK_TOOLTIP := "The army's units: who commands whom, their orders and what they carry."
const BREADCRUMB_SEPARATOR := "›"
const NO_ARMY_TEXT := "No army to show yet."
const LEAF_TEXT := "The smallest unit: its warriors, no units under it."

const WARRIORS_FORMAT := "%d warriors"
const WARRIORS_ONE := "1 warrior"
const MORE_FORMAT := "+%d more"
const OWN_ORDERS_TEXT := "Own orders"
const FOLLOWS_FORMAT := "Follows %s"
const OPEN_TEXT := "Open ›"
const OPEN_TOOLTIP := "Show this unit's own units in the chart."
const HOME_GUARD_NAME := "Home guard"
const HEADER_SUBLINE_FORMAT := "%s · %s · %s"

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

## The Home guard's Equipment-tab block: the working people called up when the camp is attacked.
const MILITIA_HEADING := "Militia"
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

const MANAGE_DRAFT_TEXT := "Draft a unit"
const MANAGE_DRAFT_TOOLTIP := "Take warriors from the home guard into a unit of their own."
const MANAGE_DRAFT_NONE_TOOLTIP := "The home guard has no warriors to draft."
const MANAGE_DRAFT_CAP_FORMAT := "Warriors (up to %d)"
const MANAGE_NAME_PLACEHOLDER := "Name (optional)"
const MANAGE_DRAFT_CONFIRM := "Draft"
const MANAGE_CANCEL := "Cancel"
const MANAGE_RESIZE_KEY := "Warriors"
const MANAGE_RESIZE_CONFIRM := "Resize"
const MANAGE_RESIZE_TOOLTIP := "The home guard gives or takes the difference."
const MANAGE_RENAME_KEY := "Name"
const MANAGE_RENAME_CONFIRM := "Rename"
const MANAGE_DISBAND_TEXT := "Disband"
const MANAGE_DISBAND_TOOLTIP := "The warriors go back to the home guard."
const MANAGE_MOVE_PLACEHOLDER := "Move under…"
const MANAGE_MOVE_TOOLTIP := "Put this unit, and the units under it, under another unit of the same band."
const MANAGE_HEADING := "UNITS"

const AWAY_REASON := "Away — recall it first"
const STATUS_MARCHING_FORMAT := "Marching on %s"
const STATUS_CHASING_FORMAT := "Chasing the %s"
const STATUS_ARRIVED_FORMAT := "Arrived at %s"
const STATUS_ENGAGED_FORMAT := "Fighting at %s"
const STATUS_AWAITING_FORMAT := "Took %s — your orders"
const STATUS_RETURNING_TEXT := "Returning home"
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
const RECALL_TOOLTIP := "Turn the unit around; its warriors rejoin the home guard when it is back."
const MARCH_HEADING := "MARCH"
const MARCH_PLACEHOLDER := "March on…"
const MARCH_PICKER_TOOLTIP := "Another people's band your people knows."
const MARCH_NO_TARGETS := "Your people know no other people's band to march on."
const MARCH_FOOD_KEY := "Food (turns)"
const MARCH_FOOD_PLACEHOLDER := "default"
const MARCH_FOOD_TOOLTIP := "Turns of food to carry. Blank: sized to the trip."
const MARCH_CONFIRM := "March"
const MARCH_CONFIRM_TOOLTIP := "Send this unit against the band. It leaves the home guard until recalled."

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

static func food_text(turns: int) -> String:
	return FOOD_TURNS_ONE if turns == 1 else FOOD_TURNS_FORMAT % turns

# ---- Metrics ---------------------------------------------------------------------------------------------

const PANEL_WIDTH := 900.0
const PANEL_PLACEMENT_X := 0.5
const CHART_MIN_WIDTH := 360.0
const DETAIL_WIDTH := 400.0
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
const SIGHTED_OPTION_FORMAT := "%s · %s · %d warriors"
## A sighted entry's `kind` of an enemy recon party (its `size` is working hands, not warriors).
const SIGHTED_KIND_KEY := "kind"
const SIGHTED_KIND_SCOUTS := "scouts"
const SIGHTED_OPTION_RECON_FORMAT := "%s · %s · %d hands"
const SIGHTED_CARD_HANDS_KEY := "Hands"
const SIGHTED_OPTION_ONE_FORMAT := "%s · %s · 1 warrior"
const SIGHTED_PICKER_TOOLTIP := "An army of another people your people has in sight, or a band it knows."
## The home guard's Orders-tab block.
const SEND_OUT_PLACEHOLDER := "Send out at…"
const SEND_OUT_CONFIRM := "Send out"
const SEND_OUT_NONE := "No enemy army in sight."
const SEND_OUT_TOOLTIP := "Draft the whole home guard into a unit and send it at the army. It comes home when it is done."
## The attack picker card (opened from an army-sighted row's Attack button).
const ATTACK_TITLE := "SEND AGAINST AN ARMY"
const ATTACK_HEADING_FORMAT := "%s (%d warriors)"
const ATTACK_HEADING_UNKNOWN := "That army"
const ATTACK_HOME_GUARD := "Send the home guard out"
const ATTACK_UNIT_FORMAT := "%s · %d warriors"
const ATTACK_CONFIRM := "Attack"
const ATTACK_CANCEL := "Cancel"
const ATTACK_NONE := "No unit can go. Draft one from the home guard first."
const ATTACK_WIDTH := 320.0
const ATTACK_PLACEMENT_X := 1.0

# ---- Units on a hex (the selection card's rows and the sighted-army card) ------------------------------------

const SIDE_OWN := "own"
const SIDE_OTHER := "other"
const UNIT_LEVEL_WORD_KEY := "level_word"
## Screen octants from east, clockwise (y grows downward): the words a heading is told in.
const COMPASS_WORDS := ["east", "south-east", "south", "south-west", "west", "north-west", "north", "north-east"]
const UNITS_HEADER := "Units"
const UNIT_ROW_META_FORMAT := "%d"
const UNIT_ROW_HOME_TOOLTIP := "Open this unit in the order of battle."
const SIGHTED_CARD_PEOPLE_KEY := "People"
const SIGHTED_CARD_LEVEL_KEY := "Level"
const SIGHTED_CARD_WARRIORS_KEY := "Warriors"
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
	if status != "":
		lines.append("%s: %s" % [SIGHTED_CARD_STATUS_KEY, status])
	var here := Vector2i(int(army.get("x", 0)), int(army.get("y", 0)))
	var prev_x := int(army.get("prev_x", -1))
	var prev_y := int(army.get("prev_y", -1))
	if prev_x >= 0 and prev_y >= 0 and Vector2i(prev_x, prev_y) != here:
		lines.append("%s: %s" % [SIGHTED_CARD_HEADING_KEY, ArmyTree.compass_word(Vector2i(prev_x, prev_y), here)])
	if bool(army.get("in_sight", true)):
		lines.append("%s: %s" % [SIGHTED_CARD_SEEN_KEY, SIGHTED_CARD_IN_SIGHT])
	else:
		var ago := ArmyTree.turns_ago(army, turn)
		lines.append("%s: %s" % [SIGHTED_CARD_SEEN_KEY,
			SIGHTED_CARD_LAST_SEEN_ONE if ago == 1 else SIGHTED_CARD_LAST_SEEN_FORMAT % ago])
	return lines
