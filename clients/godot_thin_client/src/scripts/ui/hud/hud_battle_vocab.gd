class_name HudBattleVocab

## **BATTLES -- the Warrior card's readouts, the militia rows and the battle panel, in words and tokens**
## (`docs/plan_battles.md`). Every label, token and wire key those surfaces use lives here, so a key
## is spelled once. All `const` leaves: nothing here holds state.

# ---- The wire: the cohort's Warrior-card fields (`dict/population.rs`) -----------------------------

## The band's militia: how many of its workers answer the call (a count), the soldiers its tribe or city levies
## from it and the government word of the guard that levies them (`""` in no tribe).
const MILITIA_KEY := "militia"
const LEVIED_SOLDIERS_KEY := "levied_soldiers"
const LEVY_GOVERNMENT_KEY := "levy_government"
const WORKING_AGE_KEY := "working_age"
const ARMY_TOE_KEY := "army_toe"
const MILITIA_TOE_KEY := "militia_toe"
const ARMED_COUNT_KEY := "armed_count"
const ARMED_SHORT_KEY := "armed_short"
## Of `armed_short`, the workers the militia call asked for that no weapon could arm.
const MILITIA_SHORT_KEY := "militia_short"

## The army's skill tier word and the militia's. The skill LEVELS ride the wire too, but the bar is drawn by tier: the level's ceiling is a
## sim lever the wire does not carry.
const ARMY_SKILL_TIER_KEY := "army_skill_tier"
const MILITIA_SKILL_TIER_KEY := "militia_skill_tier"

## **THE BAND'S LAST CAMP BATTLE** (#975): whether it fought one, which, the sim tick of its latest round, the camp side's whole
## count of dead and wounded (groups plus the hidden people -- the battle panel's "yours" cost line), the militia group's alone,
## the turn the wounded are back, and the militia the muster would call if the camp were attacked now.
const HAS_LAST_BATTLE_KEY := "has_last_battle"
const LAST_BATTLE_ID_KEY := "last_battle_id"
const LAST_BATTLE_TURN_KEY := "last_battle_turn"
const LAST_BATTLE_KILLED_KEY := "last_battle_killed"
const LAST_BATTLE_WOUNDED_KEY := "last_battle_wounded"
const LAST_BATTLE_MILITIA_KILLED_KEY := "last_battle_militia_killed"
const LAST_BATTLE_MILITIA_WOUNDED_KEY := "last_battle_militia_wounded"
const LAST_BATTLE_HEAL_TURN_KEY := "last_battle_heal_turn"
const MILITIA_CAN_ANSWER_KEY := "militia_can_answer"

# ---- The wire: the `battles` section (`dict/battles.rs`) -------------------------------------------

const BATTLES_KEY := "battles"

# ---- Command tokens: `warrior_settings` and `battle_order` -----------------------------------------

const GROUP_ARMY := "army"
const GROUP_MILITIA := "militia"
## A drafted unit that fights as a group (`kind: "unit"`, the unit on `unit_id`): the side that marched on a camp.
const GROUP_UNIT := "unit"
const GROUPS_ORDERABLE := [GROUP_ARMY, GROUP_MILITIA]
## `battle_order`'s group token for a unit group, and the panel's own key (a node name, so no `=`).
const UNIT_GROUP_TOKEN_FORMAT := "unit=%d"
const UNIT_GROUP_KEY_FORMAT := "unit_%d"
const UNIT_GROUP_KEY_PREFIX := "unit_"

const ORDER_HOLD := "hold"
const ORDER_REGROUP := "regroup"
const ORDER_RETREAT := "retreat"
const ORDERS := [ORDER_HOLD, ORDER_REGROUP, ORDER_RETREAT]

## The front orders: how a group ranks its fighters for the places at the front.
const FRONT_STRIKE_HARD := "strike_hard"
const FRONT_WEAR_DOWN := "wear_down"
const FRONTS := [FRONT_STRIKE_HARD, FRONT_WEAR_DOWN]

## The skill tiers, lowest first; the skill bar lights segments up to the current one.
const SKILL_RAW := "raw"
const SKILL_TRAINED := "trained"
const SKILL_SEASONED := "seasoned"
const SKILL_VETERAN := "veteran"
const SKILL_TIERS := [SKILL_RAW, SKILL_TRAINED, SKILL_SEASONED, SKILL_VETERAN]

const TOKEN_ON := "on"
const TOKEN_OFF := "off"

## The `warrior_settings` key the defence share rides under, with its `%s` slot for the 0..1 share.
const SETTING_DEFENCE_FORMAT := "defence=%s"
const SETTING_MILITIA_FORMAT := "militia=%d"
const SETTING_PURSUE_FORMAT := "pursue=%s"
const SETTING_FRONT_FORMAT := "front=%s"

## Decimals the defence share is sent with: whole percent steps of the slider.
const DEFENCE_SHARE_DECIMALS := 2

# ---- Command confirmations (the line the HUD echoes when a command is sent) ------------------------

const WARRIOR_SETTINGS_MESSAGE := "Militia set."
const BATTLE_ORDER_MESSAGE_FORMAT := "%s ordered to %s."
const BATTLE_PURSUE_MESSAGE_ON := "Pursuit ordered."
const BATTLE_PURSUE_MESSAGE_OFF := "Pursuit called off."

# ---- The Warrior card (`BandPanelController._build_warrior_controls`) -------------------------------


const MILITIA_CARD_TITLE := "Militia"
const MILITIA_CARD_HINT := "Workers who take up weapons when the camp is attacked."
const MILITIA_COUNT_TOOLTIP := "How many of the band's working people answer the call when the camp is attacked."
const MILITIA_SHORT_FORMAT := "⚠ %d short of weapons"
const MILITIA_SHORT_TOOLTIP := "Those without a weapon stay out of the fight.\nPress to see what the militia carries."
const MILITIA_LEVIED_FORMAT := "%d of %s's people serve as soldiers, levied by %s."
const MILITIA_LEVIED_ONE_FORMAT := "1 of %s's people serves as a soldier, levied by %s."
const MILITIA_LEVY_UNNAMED := "the tribe"
const MILITIA_EQUIPMENT_TITLE := "MILITIA EQUIPMENT"

# ---- The Militia card's loss line, shortfall and tooltips (#975) ------------------------------------------------

## **THE FIGHT CHIP** (a pill link on the card while the battle is held): `T5`, `12 dead`, `8 wounded`, `›`, a part that is 0 dropped.
## Its tooltip is the whole sentence: `Fight at the gates, turn 5: 12 dead, 8 wounded (back in 3 turns). Open the battle.`
const FIGHT_CHIP_NODE := "MilitiaFightChip"
const FIGHT_CHIP_ARROW := "›"
const FIGHT_CHIP_TIP_FORMAT := "Fight at the gates, turn %d%s. Open the battle."
const FIGHT_CHIP_TIP_LOSSES_FORMAT := ": %s%s"
const FIGHT_CHIP_BACK_FORMAT := " (back in %d turns)"
const FIGHT_CHIP_BACK_ONE := " (back in 1 turn)"
## The title row's ⓘ: the card's description, and from the turn after a fight `Last fight (T5): 12 dead, 8 wounded.`
const MILITIA_INFO_NODE := "MilitiaInfo"
const MILITIA_INFO_GLYPH := "i"
const MILITIA_LAST_FIGHT_FORMAT := " Last fight (%s): %s."
## The number is the setting alone and can be typed (`MilitiaCount`); the bar under it is the share who can answer and the
## hatched amber share who cannot, and `N ready` shows only when some cannot.
const MILITIA_COUNT_NODE := "MilitiaCount"
const MILITIA_ANSWER_BAR_NODE := "MilitiaAnswerBar"
const MILITIA_READY_NODE := "MilitiaReady"
const MILITIA_READY_FORMAT := "%d ready"
const MILITIA_ALL_ANSWER_FORMAT := "All %d can answer."
const SHORTFALL_TOOLTIP_FORMAT := "Not every worker set can answer the call: %s."
const SHORTFALL_TOOLTIP_FALLBACK := "fewer working people in camp than the setting"
const SHORTFALL_CAUSE_WOUNDED_FORMAT := "%d wounded"
const SHORTFALL_CAUSE_UNFIT_FORMAT := "%d unfit to fight"
const SHORTFALL_CAUSE_AWAY_FORMAT := "%d away on parties"
const SHORTFALL_CAUSE_WARRIORS_FORMAT := "%d serving as warriors"
const SHORTFALL_CAUSE_SEPARATOR := ", "
## The PEOPLE block's line while the battle is held: `−6 workers: fell at Rushford (T2)`.
const PEOPLE_LOSS_FORMAT := "−%d workers: fell at %s (%s)"
const PEOPLE_LOSS_ONE_FORMAT := "−1 worker: fell at %s (%s)"
const PEOPLE_LOSS_NODE := "BattleLossRow"
const PEOPLE_LOSS_TOOLTIP := "The camp's whole loss in its last fight.\nThe dead were workers, so there are fewer hands at work."

## The turn stamp the event feed uses for a tick (`T2`): `last_battle_turn` is that tick.
static func turn_stamp(tick: int) -> String:
	return HudEventVocab.TURN_STAMP_FORMAT % tick
const WAR_PARTY_BUTTON := "War party…"
const WAR_PARTY_TOOLTIP := "Send some of the militia to raid another people's band.\nThey do no work while away."
const WAR_PARTY_TITLE := "WAR PARTY"
const WAR_PARTY_COUNT_KEY := "People"
const WAR_PARTY_FOOD_KEY := "Food (turns)"
const WAR_PARTY_FOOD_PLACEHOLDER := "default"
const WAR_PARTY_CANCEL := "Cancel"
const WAR_PARTY_NODE_COUNT := "WarPartyCount"
const WAR_PARTY_NODE_FOOD := "WarPartyFood"
const WAR_PARTY_NODE_SEND := "WarPartySend"
const WAR_PARTY_NODE_CAN_GO := "WarPartyCanGo"
## The cohort's own count of how many a war party can take this turn (militia and workers to spare).
const WAR_PARTY_MAX_KEY := "war_party_max"
## The band's working hands less its soldiers (`PopulationCohortState.spareWorkers`): what a recon party may take.
const SPARE_WORKERS_KEY := "spare_workers"
const WAR_PARTY_SPIN_WIDTH := 84.0
const MILITIA_POPOVER_WIDTH := 360.0
const GUARD_LINE_LINK := "Order of battle →"
const GUARD_LINE_TOOLTIP := "The guard's units, orders and equipment."

const PURSUE_LABEL_ON := "Pursue"
const PURSUE_LABEL_OFF := "Let them go"
const PURSUE_TOOLTIP := "Chase attackers who break, or let them go."

const ARMED_FORMAT := "%d armed"
const ARMED_TOOLTIP_SHORT_FORMAT := "%d of the army go bare-handed or cannot muster for want of weapons."
const ARMED_TOOLTIP_FULL := "Every one of the army has a weapon."

const FRONT_LABELS := {FRONT_STRIKE_HARD: "Strike hard", FRONT_WEAR_DOWN: "Wear them down"}
const FRONT_TOOLTIPS := {
	FRONT_STRIKE_HARD: "The biggest hitters go in first, to take the enemy out fast.",
	FRONT_WEAR_DOWN: "Sturdy fighters who hit back go in first; the big hitters stay fresh for later.",
}

const SKILL_LABELS := {SKILL_RAW: "Raw", SKILL_TRAINED: "Trained", SKILL_SEASONED: "Seasoned", SKILL_VETERAN: "Veteran"}
const SKILL_MILITIA_TOOLTIP_FORMAT := "\nMilitia skill: %s — learned only in battle."
const SKILL_SEGMENT_HEIGHT := 6.0
const SKILL_SEGMENT_GAP := 2.0
const SKILL_BAR_WIDTH := 52.0
const SKILL_ROW_SEPARATION := 6


# ---- The wire: one battle and its groups (`dict/battles.rs`) ---------------------------------------

const BATTLE_ID_KEY := "id"
const BATTLE_CAMP_KEY := "camp"
const BATTLE_ATTACKER_KEY := "attacker"
const BATTLE_SPECIES_KEY := "species"
const BATTLE_ROUNDS_KEY := "rounds_fought"
const BATTLE_STARTED_TURN_KEY := "started_turn"
const BATTLE_OUTCOME_KEY := "outcome"
const BATTLE_GROUPS_KEY := "groups"
const GROUP_KIND_KEY := "kind"
const GROUP_START_KEY := "start_count"
const GROUP_STANDING_KEY := "standing"
const GROUP_KILLED_KEY := "killed"
const GROUP_WOUNDED_KEY := "wounded"
const GROUP_BROKEN_KEY := "broken"
const GROUP_ORDER_KEY := "order"
const GROUP_PURSUE_KEY := "pursue"
const GROUP_FRONT_KEY := "front_order"
## The group's standing-weighted mean tiredness, 0 (fresh) to 1.
const GROUP_TIREDNESS_KEY := "tiredness"
const GROUP_SKILL_TIER_KEY := "skill_tier"
const BATTLE_SURPRISED_DEFENCE_KEY := "surprised_defence"
const BATTLE_SURPRISED_ATTACK_KEY := "surprised_attack"
## The share (0..1) of a group's starting count it may lose before it breaks. NOT on the wire yet
## (`BattleGroupState` has no such field): the bar draws its tick only for a group that carries it.
const GROUP_BREAK_POINT_KEY := "break_point"
const GROUP_PACK := "pack"
const GROUP_UNIT_ID_KEY := "unit_id"
## A Unit group's own unit name (empty on an army or militia group) and its people.
const GROUP_UNIT_NAME_KEY := "unit_name"
const GROUP_UNIT_FACTION_KEY := "unit_faction"
## `attacker_kind`: who marched on the camp. A unit's people can be the player's own.
const BATTLE_ATTACKER_KIND_KEY := "attacker_kind"
const BATTLE_ATTACKER_FACTION_KEY := "attacker_faction"
const BATTLE_HAS_ATTACKER_FACTION_KEY := "has_attacker_faction"
const BATTLE_ATTACKER_UNIT_KEY := "attacker_unit"
const BATTLE_ATTACKER_NAME_KEY := "attacker_name"
## Where a battle is fought: "camp" or "field" (a battle in the open: camp 0, no army/militia groups).
## An onlooker's two names: the camp band's people (valid when `has_camp_faction`) and the camp band's name.
const BATTLE_CAMP_FACTION_KEY := "camp_faction"
const BATTLE_HAS_CAMP_FACTION_KEY := "has_camp_faction"
const BATTLE_CAMP_NAME_KEY := "camp_name"
## The camp's hex, valid when `has_camp_faction`.
const BATTLE_CAMP_X_KEY := "camp_x"
const BATTLE_CAMP_Y_KEY := "camp_y"
const BATTLE_SITE_KEY := "site_kind"
const BATTLE_FIELD_X_KEY := "field_x"
const BATTLE_FIELD_Y_KEY := "field_y"
const SITE_FIELD := "field"
const ATTACKER_KIND_UNIT := "unit"
## `attacker_kind` of a wild-animal pack: the sim's predator herd, whatever its species (never named by species here).
const ATTACKER_KIND_PACK := "pack"
## `attacker_animal` / `attacker_animals`: the pack species' one-animal name and plural, lowercase ("grey wolf" / "grey wolves"); empty for a unit.
const BATTLE_ATTACKER_ANIMAL_KEY := "attacker_animal"
const BATTLE_ATTACKER_ANIMALS_KEY := "attacker_animals"

const OUTCOME_ONGOING := ""
const OUTCOME_CAMP_HELD := "camp_held"
const OUTCOME_CAMP_TAKEN := "camp_taken"
const OUTCOME_SPARED := "spared"

const TOE_ROW_STANCE_KEY := "stance"
const TOE_ROW_ITEM_KEY := "item"
const TOE_ROW_COUNT_KEY := "count"
const TOE_ROW_ATTACK_KEY := "attack"
const TOE_ROW_DEFENSE_KEY := "defense"

# ---- Words shared by the two cards -------------------------------------------------------------------

const GROUP_LABELS := {GROUP_ARMY: "Army", GROUP_MILITIA: "Militia", GROUP_PACK: "The pack"}
## The camp's army and militia when the camp is somebody else's.
const GROUP_LABELS_THEIRS := {GROUP_ARMY: "Their army", GROUP_MILITIA: "Their militia"}
const ORDER_LABELS := {ORDER_HOLD: "Hold", ORDER_REGROUP: "Regroup", ORDER_RETREAT: "Retreat"}
const ORDER_TOOLTIPS := {
	ORDER_HOLD: "Stand and fight.",
	ORDER_REGROUP: "Fall back and take fewer blows.",
	ORDER_RETREAT: "Give up the camp. The attackers take it.",
}
## A unit has no camp to give up: Retreat pulls just that unit out and sends it home.
const ORDER_TOOLTIPS_UNIT := {
	ORDER_HOLD: "Stand and fight.",
	ORDER_REGROUP: "Fall back and take fewer blows.",
	ORDER_RETREAT: "Pull this unit out of the fight and send it home.",
}
const ORDERS_BY_GROUP := {
	GROUP_ARMY: [ORDER_HOLD, ORDER_REGROUP, ORDER_RETREAT],
	GROUP_MILITIA: [ORDER_HOLD, ORDER_REGROUP],
	GROUP_UNIT: [ORDER_HOLD, ORDER_REGROUP, ORDER_RETREAT],
}
## The battle panel holds no per-unit controls: one link opens the order of battle, where a unit's orders for the
## fight it is in sit under "In this battle" (`UnitDetailView`).
const OOB_LINK_NAME := "OobLink"
const OOB_LINK_TEXT := "Orders in the order of battle →"
const OOB_LINK_TOOLTIP := "Open the order of battle,\nwhere each unit is ordered."
## The order of battle's "In this battle" block: its section key, the orders' key and the marks on the order switch.
const BATTLE_ORDERS_NAME := "BattleOrders"
const BATTLE_ORDERS_SECTION := "In this battle"
const BATTLE_ORDERS_KEY := "Order"
const BATTLE_ORDER_MARKS := {ORDER_HOLD: "defend", ORDER_REGROUP: "station", ORDER_RETREAT: "recall"}
const CLOSE_GLYPH := "✕"
const CLOSE_TOOLTIP := "Close"

# ---- Card chrome and placement (both cards sit on the HUD's floating room) -----------------------------

const CARD_MARGIN := 16.0
const CARD_MIN_HEIGHT := 90.0
const CARD_HEADER_SEPARATION := 8
const CARD_BODY_PADDING := 8
const CARD_RULE_THICKNESS := 1.0
const CARD_TITLE_FONT_SIZE := 14
const CARD_SECTION_SEPARATION := 8
const CARD_ROW_FONT_SIZE := 13
const CARD_SMALL_FONT_SIZE := 11
## Where along the room's free width each card sits: 0 hugs the left edge, 1 the right.
const BATTLE_PLACEMENT_X := 0.5

# ---- The Home guard's militia block (`UnitDetailView`, Equipment tab) ---------------------------------

const TOE_HEADER_WEAPON := "Weapon"
const TOE_HEADER_STANCE := "Stance"
const TOE_HEADER_COUNT := "Take it"
const TOE_HEADER_ATTACK := "Attack"
const TOE_HEADER_DEFENCE := "Defence"
const TOE_HEADERS := [TOE_HEADER_WEAPON, TOE_HEADER_STANCE, TOE_HEADER_COUNT, TOE_HEADER_ATTACK, TOE_HEADER_DEFENCE]
const TOE_BARE_HANDS := "Bare hands"
const TOE_STANCE_LABELS := {"defence": "Defence", "attack": "Attack"}
const TOE_STAT_DECIMALS := 1
const TOE_EMPTY := "Nobody is armed yet."
const TOE_MILITIA_NONE := "Nobody is called."
const TOE_MILITIA_SHORT_FORMAT := "%d go bare-handed or cannot muster for want of weapons."
const TOE_COLUMN_SEPARATION := 14
const TOE_ROW_SEPARATION := 3

# ---- The battle panel (`BattlePanel`) -----------------------------------------------------------------

const BATTLE_TITLE := "BATTLE AT THE CAMP"
## A battle against a people's camp is titled by the camp, whoever marched.
const BATTLE_TITLE_FORMAT := "BATTLE AT %s"
## A pack of animals at the viewer's camp titles the panel by the animals: "GREY WOLVES AT THE CAMP".
const BATTLE_TITLE_PACK_FORMAT := "%s AT THE CAMP"
const BATTLE_CAMP_FALLBACK_FORMAT := "Band %d"
## The sim's per-group `strength` (soldiers times their Readiness-weighted Strength), summed into a side's strength in the field box.
const GROUP_STRENGTH_KEY := "strength"
## Retired as the row's label ("Holding", `HudCampStoryVocab.BATTLE_HOLDING`); kept for the tooltip-free callers.
const BATTLE_WHERE_FRONT := "Holding"
const BATTLE_WHERE_TOOLTIP := "Where this group stands. In the brawl everyone holds the front."
const BATTLE_OUTCOME_LINES := {
	OUTCOME_CAMP_HELD: "Camp held",
	OUTCOME_CAMP_TAKEN: "Camp taken",
	OUTCOME_SPARED: "Both sides broke — the camp was spared",
}
## A battle in the open: titled by where it is, and settled in the viewer's own terms, never "camp taken".
const BATTLE_FIELD_TITLE := "BATTLE IN THE OPEN"
const BATTLE_FIELD_THEIR_FORCE := "Their force"
const BATTLE_FIELD_WON := "You won the field"
const BATTLE_FIELD_LOST := "Beaten in the open"
const BATTLE_FIELD_SPARED := "Both sides broke — the field is left"
const BATTLE_BAR_TOOLTIP_FORMAT := "%s: %d of %d still fighting (%d wounded, %d dead).\nThe bar is the group as it started: standing, wounded, dead."
const BATTLE_BAR_TOOLTIP_BREAK_FORMAT := "\nThe white tick is where it breaks: after losing %d."
const BATTLE_BROKEN_TOOLTIP_OURS := "Broken: too many lost to hold the front. Gone home to rebuild."
const BATTLE_BROKEN_TOOLTIP_THEIRS := "Broken: they turned and ran."
const BATTLE_BROKEN_TOOLTIP_DOWN := "Down: no one left standing in this group."
const BATTLE_PURSUE_TOOLTIP_ON := "Pursue: on.\nIf the attackers break, this group follows and cuts down the ones it catches.\nClick to let them go."
const BATTLE_PURSUE_TOOLTIP_OFF := "Pursue: off.\nIf the attackers break, this group lets them go.\nClick to pursue."
const BATTLE_PURSUE_TOOLTIP_MILITIA := "The militia hold the camp and do not pursue."
const BATTLE_PURSUE_TOOLTIP_FIXED := "This group pursues attackers who break."
const BATTLE_MARK_BROKEN := "broken"
const BATTLE_MARK_PURSUE := "pursue"
const BATTLE_MARK_BROKEN_GLYPH := "✕"
const BATTLE_MARK_PURSUE_GLYPH := "»"
const BATTLE_WIDTH := 760.0
const BATTLE_ROW_SEPARATION := 6
const BATTLE_ROW_LABEL_WIDTH := 96.0
const BATTLE_WHERE_WIDTH := 40.0
const BATTLE_BAR_HEIGHT := 12.0
const BATTLE_BAR_MIN_WIDTH := 120.0
const BATTLE_MARK_BOX := 16.0
const BATTLE_MARK_FONT_SIZE := 13
const BATTLE_TICK_WIDTH := 2.0
const BATTLE_ORDER_SEPARATION := 4
## Share of a pack/militia colour a dead segment is darkened by, so dead reads as the group's husk.
const BATTLE_DEAD_DARKEN := 0.55
## Pursue mark alpha when the mark is a read-out rather than a switch.
const BATTLE_MARK_FIXED_ALPHA := 0.6
const BATTLE_MARK_OFF_ALPHA := 0.35

# ---- The battle panel: the front, tiredness, skill and surprise -----------------------------------------

const BATTLE_TIRED_TOOLTIP_FORMAT := "Tiredness %d%%\nTired fighters land fewer blows and are easier to hit.\nWaiting fighters and Regroup recover."
const BATTLE_TIRED_PERCENT_SCALE := 100
## A group tires amber once its tiredness passes this share.
const BATTLE_TIRED_WARN_SHARE := 0.5
const BATTLE_TIRED_BAR_HEIGHT := 5.0
const BATTLE_TIRED_BAR_MIN_WIDTH := 80.0
const BATTLE_SKILL_WORD_WIDTH := 70.0
const BATTLE_FRONT_TOOLTIP_PREFIX := "Front line: "
const BATTLE_TAG_SURPRISED := "Surprised"
const BATTLE_TAG_SURPRISED_TOOLTIP := "The attackers weren't seen coming.\nHalf the camp fought round 1, and the militia joined a round late."
const BATTLE_TAG_CAUGHT_UNREADY := "Caught them unready"
const BATTLE_TAG_CAUGHT_UNREADY_TOOLTIP := "They were caught unready.\nOnly part of their force fought round 1, and those who did landed fewer blows."
const BATTLE_TAG_FONT_SIZE := 11
const BATTLE_DETAIL_SEPARATION := 2

# ---- Group identity (a pack, the camp's army or militia, or a unit) ---------------------------------------

## The panel's key for a group: its kind, or `unit_<id>` for a unit group (two can fight in one battle).
static func group_key(group: Dictionary) -> String:
	var kind := String(group.get(GROUP_KIND_KEY, ""))
	if kind == GROUP_UNIT:
		return UNIT_GROUP_KEY_FORMAT % int(group.get(GROUP_UNIT_ID_KEY, 0))
	return kind

## The unit id a group key names, 0 when it is not a unit group's.
static func unit_of_key(key: String) -> int:
	if not key.begins_with(UNIT_GROUP_KEY_PREFIX):
		return 0
	return int(key.trim_prefix(UNIT_GROUP_KEY_PREFIX))

static func is_unit_key(key: String) -> bool:
	return key.begins_with(UNIT_GROUP_KEY_PREFIX)

# ---- THE TRIBE PAGE'S GUARD AND DEFENCE BOXES (#980) ---------------------------------------------------------
const GUARD_HEAD := "Guard"
const DEFENCE_HEAD := "Defence"
const DEFENCE_CAMPS_FORMAT := "%d camps"
const DEFENCE_CAMPS_ONE := "1 camp"
const DEFENCE_WARDS_FORMAT := "%d wards"
const DEFENCE_WARDS_ONE := "1 ward"
const GUARD_BOX_TIP_TRIBE := "The tribe's full-time soldiers, levied from every band."
const GUARD_BOX_TIP_CITY := "The city's full-time soldiers, levied from every ward."
const GUARD_SOLDIERS_WANT_FORMAT := "%d of %d soldiers"
const GUARD_WHERE_SEPARATOR := " · "
const GUARD_AT_FORMAT := "at %s"
const GUARD_SERVE_FORMAT := "%d of %d workers serve in the guard"
const GUARD_SERVE_ONE_FORMAT := "1 of %d workers serves in the guard"
const DEFENCE_KEY_SOLDIERS := "soldiers"
const DEFENCE_KEY_MILITIA := "militia"
const DEFENCE_KEY_UNARMED := "militia without weapons"
const DEFENCE_NO_SOLDIERS := "no soldiers"
const DEFENCE_ON_THE_WAY_FORMAT := "%s on the way · %s"
## The cohort's fighting soldiers standing in its camp, whatever their home band (issue #983).
const STATIONED_SOLDIERS_KEY := "stationed_soldiers"
const DEFENCE_GUARD_AWAY := "guard away"
const DEFENCE_MILITIA_FORMAT := "%d militia"
const DEFENCE_MILITIA_ARMED_FORMAT := "%d of %d militia armed"
const DEFENCE_TIP_HELD_FORMAT := "%s is held by %d soldiers of the guard and %d militia."
const DEFENCE_TIP_ALONE_FORMAT := "%s has no soldiers. Its %d militia defend it alone."
