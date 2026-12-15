class_name HudCampStoryVocab
extends RefCounted

## **THE CAMP-UNDER-ATTACK STORY'S VOCABULARY** (`docs/plan_battles.md`, "Camp under attack"): the warning, the
## gates, the replay, the aftermath and the troop status bar. Wire key names live HERE (one place to change),
## then every string, number and pure helper the surfaces share. Strings are the on-screen words; colours come
## from `HudStyle` at the call site, never from here.

# ---- wire keys (`dict/battles.rs`) ----------------------------------------------------------------------------

const UNIT_FALLEN_KEY := "fallen_last_battle"
## The soldiers the unit fielded going into its last battle (0 before any battle).
const UNIT_STRENGTH_KEY := "strength_last_battle"
const UNIT_LAST_BATTLE_TURN_KEY := "last_battle_turn"
const UNIT_HAS_BATTLE_KEY := "has_battle"
const UNIT_BREAK_POINT_KEY := "break_point"
## Warriors of the unit out of the fight while they heal; they still count in `warriors` (they hold a place on the row).
const UNIT_WOUNDED_KEY := "wounded"
## The sighted list's `kind` of a seen scout party (scouts never raise the camp warnings).
const SIGHTED_KIND_SCOUTS := "scouts"
const SIGHTED_TOWARD_BAND_KEY := "toward_band"
const SIGHTED_TOWARD_NAME_KEY := "toward_band_name"
const SIGHTED_HEXES_AWAY_KEY := "hexes_away"
const SIGHTED_TURNS_TO_REACH_KEY := "turns_to_reach"
const BATTLE_ROUND_LOG_KEY := "round_log"
const ROUND_NUMBER_KEY := "round"
const ROUND_GROUPS_KEY := "groups"
const OCCUPATION_BAND_KEY := "band"
const OCCUPATION_BAND_NAME_KEY := "band_name"
const OCCUPATION_UNIT_NAME_KEY := "unit_name"
const OCCUPATION_PEOPLE_NAME_KEY := "people_name"
const OCCUPATION_DECIDE_BY_KEY := "decide_by_turn"
const OCCUPATION_SINCE_KEY := "since_turn"
const BAND_MORALE_KEY := "morale"
const BAND_WORKING_AGE_KEY := "working_age"
const BAND_MORALE_WAR_KEY := "morale_war"

# ---- the numbers ------------------------------------------------------------------------------------------------

## A battle's mark stays on the hex this many turns after the fight.
const BATTLEFIELD_MARK_TURNS := 3
## How long the replay holds each round before the next, in seconds.
const REPLAY_ROUND_SECONDS := 1.0
const REPLAY_FIGURE_SIZE := Vector2(16.0, 22.0)
const REPLAY_FIGURE_GAP := 4
const REPLAY_CARD_WIDTH := 720.0
const REPLAY_SIDE_WIDTH := 260.0
const REPLAY_SCRIM_ALPHA := 0.72
const REPLAY_VERDICT_FONT_SIZE := 34
const REPLAY_ROUND_FONT_SIZE := 28
const REPLAY_NAME_FONT_SIZE := 14
const REPLAY_HOLD_BAR_HEIGHT := 10.0
const REPLAY_HOLD_BAR_MIN_SHARE := 0.0
const REPLAY_FALLEN_DARKEN := 0.6
const REPLAY_FIGURE_CAP := 30
const WARNING_CARD_WIDTH := 600.0
const GATES_CARD_WIDTH := 640.0
const CARD_TOP_MARGIN := 16.0
const CARD_PADDING := 14
const CARD_RADIUS := 10
const CARD_SEPARATION := 8
const BAR_HEIGHT := 14.0
const BAR_RADIUS := 7
const TITLE_FONT_SIZE := 12
const HEADLINE_FONT_SIZE := 17
const BODY_FONT_SIZE := 13
const SMALL_FONT_SIZE := 12
const ODDS_MIN := 0.001
const PULSE_RATE := 3.0
const PULSE_MIN_ALPHA := 0.35
const CHOICE_MIN_HEIGHT := 72.0
const REACH_RING_HEXES := 2.0
const REACH_RING_WIDTH := 2.0
const REACH_RING_DASH := 8.0
const ARROW_WIDTH := 3.0
const ARROW_HEAD := 12.0
const ARROW_GAP_HEXES := 0.7
const FLAG_HEIGHT := 1.0
const BATTLEFIELD_RING_RADIUS_SHARE := 0.62
const BATTLEFIELD_RING_WIDTH := 3.0
const BATTLEFIELD_MARK_ALPHA := 0.55
const TROOP_BAR_HEIGHT := 12.0
const TROOP_TICK_WIDTH := 2.0
const TROOP_TICK_OVERSHOOT := 2.0
const TROOP_BAR_MIN_WIDTH := 90.0
const TROOP_BAR_CAP_SHARE := 1.0
const AFTERMATH_WIDTH := 560.0
const OCCUPIED_BAR_HEIGHT := 6.0
const OCCUPIED_BAND_BG_ALPHA := 0.22
## An army this many tiles from a camp (or fewer) counts as standing at its gates.
const GATES_CAMP_RADIUS_TILES := 2
const GATES_STATUS_PERCENT := 100.0

# ---- the warning (a sighted army closing on a camp) ---------------------------------------------------------------

const WARNING_TITLE := "ARMY SIGHTED · HEADING YOUR WAY"
const WARNING_HEADLINE_FORMAT := "%s, %d hexes away from %s"
const WARNING_HEADLINE_ADJACENT_FORMAT := "%s, next to %s"
const SAW_TITLE := "WHAT WE SAW"
const DONT_KNOW_TITLE := "WHAT WE DON'T KNOW"
const SAW_FORMAT := "%d soldiers, moving toward %s. %s"
const SAW_REACH_NEXT := "Close enough to reach the camp next turn."
const SAW_REACH_FORMAT := "About %d turns from the camp."
const DONT_KNOW_TEXT := "Whether they mean to attack or are passing by. If they stop at the gates, they mean it."
const ODDS_TITLE := "If it comes to a fight"
const ODDS_YOU_FORMAT := "You: %d soldiers · no militia called"
const ODDS_YOU_MILITIA_FORMAT := "You: %d soldiers + up to %d militia"
## A band with no soldiers of its own at home says only what it has: the militia, as a number.
const ODDS_YOU_MILITIA_ONLY_FORMAT := "You: up to %d militia"
const ODDS_YOU_NO_ONE := "You: no one to stand"
const ODDS_YOU_OPEN_FORMAT := "You: %d soldiers, in the open"
const ODDS_YOU_NONE := "You: no fight"
const ODDS_THEM_FORMAT := "Them: %d"
const SCOUTS_TEXT := "Send recon to follow them"
const SCOUTS_DONE := "Recon following them ✓"
const SCOUTS_NONE_FREE := "No one free to send as recon."
const MEAN_NO_HARM_TEXT := "They mean no harm"
const MEAN_NO_HARM_DONE := "Ignored: no more warnings ✓"
const HINT_DEFAULT := "Recon keeps them in sight past your camp's view. \"They mean no harm\" stops the warnings, at the risk of being caught unready."
const HINT_SCOUTS := "Recon keeps them in sight wherever they go, so you see where they head and where they stop."
const HINT_IGNORED := "No more warnings about this army. If they do attack, the camp is caught unready: the first round is theirs."
const SCOUTS_TOOLTIP := "A recon party follows the army and keeps it in sight."
const MEAN_NO_HARM_TOOLTIP := "Stops the warnings about this army for the rest of the session. Nothing in the game changes."

# ---- at the gates ---------------------------------------------------------------------------------------------------

const GATES_TITLE := "AT THE GATES · THEY ATTACK NEXT TURN"
const GATES_HEADLINE_FORMAT := "%s's %s is at %s's gates. They attack next turn."
const GATES_HEADLINE_NO_PEOPLE_FORMAT := "%s is at %s's gates. They attack next turn."
const GATES_SUB := "Now you know what they want. You have this turn to answer."
const GATES_SUB_IGNORED := "You took them for friends. The camp is caught unready: if they attack, the first round is theirs."
const GATES_ODDS_TITLE := "Odds with this answer"
const CHOICE_HOLD := "hold"
const CHOICE_SALLY := "sally"
const CHOICE_MOVE := "move"
const CHOICE_HELP := "help"
const CHOICES := [CHOICE_HOLD, CHOICE_SALLY, CHOICE_HELP, CHOICE_MOVE]
## The warning card's two answers (`CHOICES` are the gates'): the recon party, and "they mean no harm".
const CHOICE_RECON := "recon"
const CHOICE_IGNORE := "ignore"
## The `cancel_order` scope that cancels a band's move order, sent when the answer "Move the band away" is changed.
const CANCEL_SCOPE_TRAVEL := "travel"
## The answers' titles. The send-out answer names the force it sends (`sally_title`); this is its fallback.
const CHOICE_TITLES := {
	CHOICE_HOLD: "Hold the camp",
	CHOICE_SALLY: "Send out your force", CHOICE_HELP: "Call for help", CHOICE_MOVE: "Move the band away",
}
const SALLY_TITLE_ONE_FORMAT := "Send out %s"
const SALLY_TITLE_MORE_FORMAT := "Send out %s and %d more"
const CHOICE_SUBS := {
	CHOICE_SALLY: "Meet them in the open before they reach the tents.",
	CHOICE_MOVE: "Leave the camp and its stores. Keep your people.",
}
## CALL FOR HELP (#982): units of the player's from OTHER camps that `unit_attack` at the army would send; they go to the
## camp and join its defenders. The sighted army's `relief` rows are `{unit, arrives_in_turns, in_time}`.
const RELIEF_KEY := "relief"
const RELIEF_UNIT_KEY := "unit"
const RELIEF_TURNS_KEY := "arrives_in_turns"
const RELIEF_IN_TIME_KEY := "in_time"
const HELP_SUB_ONE_FORMAT := "1 force can reach, in %s"
const HELP_SUB_MANY_FORMAT := "%d forces can reach, the first in %s"
const HELP_TURNS_ONE := "1 turn"
const HELP_TURNS_FORMAT := "%d turns"
const HELP_TURNS_SPAN_FORMAT := "%d–%d turns"
const HELP_LIST_NAME := "HelpList"
const HELP_ROW_NAME_FORMAT := "HelpRow_%d"
const HELP_ROW_INDENT := 18
const HELP_ALL_FORMAT := "All of %s"
const HELP_PARENT_FORMAT := "%s · arrives in %s"
const HELP_LEAF_IN_TIME_FORMAT := "%s · %s · arrives in %s"
const HELP_LEAF_LATE_FORMAT := "%s · %s · arrives after the attack opens; joins the fight in progress"
const HELP_DETAIL_ONE_FORMAT := "%s: Called %s"
const HELP_DETAIL_MORE_FORMAT := "%s: Called %s and %d more"
const ODDS_HELP_FORMAT := ", and %d soldiers coming in time"
const CONFIRM_NEEDS_TICK_TOOLTIP := "Tick who you call first."
## What Hold says the camp has: only what this band can have.
const HOLD_SUB_BOTH_FORMAT := "%d soldiers and up to %d militia stand."
const HOLD_SUB_SOLDIERS_FORMAT := "%d soldiers stand."
const HOLD_SUB_MILITIA_FORMAT := "Up to %d militia stand."
const HOLD_SUB_NO_ONE := "No one stands to defend it."
## The gates card's own controls: the card's ✕ (the stage's "‹ Not now"), Confirm, and the link to your own force.
const NOT_NOW_GLYPH := "✕"
const NOT_NOW_TOOLTIP := "Not now. It waits on the turn orb until you answer."
const CONFIRM_TEXT := "Confirm"
const CONFIRM_TOOLTIP := "Send this answer."
const CONFIRM_NEEDS_PICK_TOOLTIP := "Pick an answer first."
const OWN_FORCE_LINK := "Your force →"
const OWN_FORCE_TOOLTIP := "Open the order of battle at this camp's units."
## The orb's row for a camp with an army at its gates and no answer yet (it holds End Turn).
const GATES_ROW_LABEL_FORMAT := "Army at %s's gates"
const GATES_ROW_DETAIL := "answer before you end the turn"
const END_TURN_BATTLE_FORMAT := "End turn · battle at %s"
const THREAT_BANNER_CLOSING_FORMAT := "An army is %d hexes away and heading here."
const THREAT_BANNER_GATES := "An army is at the gates. It attacks next turn."

# ---- the replay -----------------------------------------------------------------------------------------------------

const REPLAY_TITLE_FORMAT := "BATTLE AT %s"
const REPLAY_TITLE_FIELD := "BATTLE IN THE OPEN"
const REPLAY_VS := "vs"
const REPLAY_ROUND_FORMAT := "Round %d"
const REPLAY_HOLDING_FORMAT := "holding %d%%"
const REPLAY_SEE_COST := "See what it cost"
const REPLAY_SKIP_HINT := "click to skip"
const REPLAY_YOU_FALLBACK := "Your side"
const REPLAY_THEM_FALLBACK := "Their side"
const REPLAY_LOG_FORMAT := "Round %d: %s"
const REPLAY_LOG_BOTH := "%d of yours and %d of theirs fall."
const REPLAY_LOG_YOURS := "%d of yours fall."
const REPLAY_LOG_THEIRS := "%d of theirs fall."
const REPLAY_LOG_NONE := "Neither side loses a fighter."
const REPLAY_LOG_YOU_BREAK := " Your line breaks."
const REPLAY_LOG_THEY_BREAK := " Theirs breaks."

const VERDICT_FALLEN := "%s HAS FALLEN"
const VERDICT_HELD := "%s HELD"
const VERDICT_TOOK := "YOU TOOK %s"
const VERDICT_HELD_AGAINST := "%s HELD AGAINST YOU"
const VERDICT_BEATEN := "BEATEN IN THE OPEN"
const VERDICT_WON := "YOU WON THE FIELD"
const VERDICT_SPARED := "BOTH SIDES BROKE"
const VERDICT_PENDING := "THE FIGHT GOES ON"
const WHY_FACED_FORMAT := "Your %s faced %d."
const WHY_FORCE_SOLDIERS_FORMAT := "%d soldiers"
const WHY_FORCE_MILITIA_FORMAT := "%d militia"
const WHY_FORCE_JOIN := " and "
const WHY_FORCE_NO_ONE := "camp"
const WHY_MILITIA_HOME_FORMAT := " The militia stayed home (called: %d)."
const WHY_THEY_BROKE := " They broke first."
const WHY_YOU_BROKE := " Your line broke."
const WHY_CAUGHT_UNREADY := " Caught unready: the first round was theirs."
const WHY_SPARED := " Both sides broke and the camp was spared."
const WHY_CONTINUES := " The fight is not over."

# ---- the battle panel's cleanup -------------------------------------------------------------------------------------

const BATTLE_HOLDING := "Holding"
const BATTLE_HOLDING_TOOLTIP := "Where this group stands. In the brawl everyone holds the line."
const BATTLE_SKILL_FORMAT := "Skill: %s"
const MILITIA_STAYED_HOME_FORMAT := "Stayed home (militia: %d)"
const MILITIA_SETTING_LINK := "Militia setting →"
const MILITIA_SETTING_TOOLTIP := "Open the band, where its militia is set."

# ---- the order of battle's troop status ---------------------------------------------------------------------------

const TROOP_BROKEN_MARK := "✕"
const TROOP_BROKEN_TIP := "Broken: too many lost to hold. Gone home to rebuild."
const TROOP_TIP_WOUNDED_FORMAT := " %d are wounded and out of the fight while they heal."
const TROOP_TIP_FORMAT := "%s started with %d. Blue still standing, red fallen in its last battle (%d standing, %d fallen). The white tick is where it breaks."
const TROOP_TIP_NO_BATTLE_FORMAT := "%s: %d of %d standing. The white tick is where it breaks."
const TROOP_LEGEND := ["■ standing", "■ fallen", "■ wounded", "| breaks here"]
const TROOP_STATUS_BROKEN_ALL_FORMAT := "Broken · all %d fell %s"
const TROOP_STATUS_BROKEN_SOME_FORMAT := "Broken · %d fell %s"
const TROOP_STATUS_HELD := "Held the camp"
const TROOP_STATUS_GATES := "At the gates"
const TROOP_STATUS_CAMP := "At the camp"
const TROOP_STATUS_FELL_FORMAT := "%d fell %s"
## WHEN a battle was, in words: the current turn, the one before, else its number.
const TROOP_WHEN_THIS_TURN := "this turn"
const TROOP_WHEN_LAST_TURN := "last turn"
const TROOP_WHEN_ON_TURN_FORMAT := "on turn %d"

# ---- the aftermath --------------------------------------------------------------------------------------------------

const AFTERMATH_TITLE := "WHILE THE TURN TURNED"
const AFTERMATH_DISMISS := "Got it"
const AFTERMATH_COST_FORMAT := "%d of yours fell; %d of theirs."
const AFTERMATH_COST_NONE := "Nobody on either side fell."
const AFTERMATH_TAKEN_FORMAT := "%s holds the camp and will raid, burn or take it."
const AFTERMATH_HELD_FORMAT := "%s is falling back."
const AFTERMATH_MORALE_FORMAT := "Morale %d%% → %d%%."
const OCCUPIED_TITLE := "OCCUPIED"
const OCCUPIED_TEXT_FORMAT := "%s holds the camp. They will raid, burn or take it."
const OCCUPIED_DECIDES_FORMAT := "decides in %d turns"
const OCCUPIED_DECIDES_ONE := "decides next turn"
const OCCUPIED_DECIDES_NOW := "decides now"
const FLAG_MARK_TEXT := "occupied"

# ---- the battle caption's chip -------------------------------------------------------------------------------------

const CHIP_FONT_SIZE := 12
const CHIP_Z := 50
const CHIP_RADIUS := 16
const CHIP_PAD_X := 12
const CHIP_PAD_Y := 6
const CHIP_MARGIN_RIGHT := 20.0
const CHIP_MARGIN_BOTTOM := 440.0

# ---- pure helpers -------------------------------------------------------------------------------------------------

## Whether the viewer's people fields `group`: the camp's army and militia when the camp is the viewer's, a unit
## group when the unit is one of the viewer's (`my_units` is `{unit id: name}`). The pack is never the viewer's.
static func group_is_mine(group: Dictionary, camp_mine: bool, my_units: Dictionary) -> bool:
	match String(group.get(HudBattleVocab.GROUP_KIND_KEY, "")):
		HudBattleVocab.GROUP_PACK:
			return false
		HudBattleVocab.GROUP_UNIT:
			return my_units.has(int(group.get(HudBattleVocab.GROUP_UNIT_ID_KEY, 0)))
	return camp_mine

## **THE BAR'S FULL LENGTH IS THE LAST BATTLE'S** (`strength_last_battle`), never today's want and never today's
## standing, so neither a changed want nor a refill moves it. Before any battle (0 on the wire) a unit in its first
## fight has only the soldiers it has on the row.
static func troop_full(unit: Dictionary) -> int:
	var strength := int(unit.get(UNIT_STRENGTH_KEY, 0))
	return strength if strength > 0 else maxi(int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)), 0)

## The soldiers of the last battle that came through it: its strength less the fallen (the bar's blue).
static func troop_survived(unit: Dictionary) -> int:
	return maxi(troop_full(unit) - maxi(int(unit.get(UNIT_FALLEN_KEY, 0)), 0), 0)

## The share of the bar (`troop_full`) that is standing, the share that fell in its last battle and the share wounded
## (still on the row, out of the fight): `[stand, fell, wounded]`, each 0..1. `[]` for a unit with nobody to show.
static func troop_shares(unit: Dictionary) -> Array:
	var total := float(troop_full(unit))
	if total <= 0.0:
		return []
	var survived := float(troop_survived(unit))
	var wounded := clampf(float(unit.get(UNIT_WOUNDED_KEY, 0)), 0.0, survived)
	var fallen := minf(maxf(float(unit.get(UNIT_FALLEN_KEY, 0)), 0.0), total)
	return [(survived - wounded) / total, fallen / total, wounded / total]

## Where on the bar the unit breaks, as a share of the bar from the LEFT: the standing share left when its loss
## share reaches the break point.
static func troop_tick(unit: Dictionary) -> float:
	return clampf(1.0 - float(unit.get(UNIT_BREAK_POINT_KEY, 0.0)), 0.0, 1.0)

## Whether a unit has a break point to draw (a unit that never mustered has none).
static func troop_has_tick(unit: Dictionary) -> bool:
	return float(unit.get(UNIT_BREAK_POINT_KEY, 0.0)) > 0.0

## When a battle on `battle_turn` was, seen from `current_turn`: `this turn`, `last turn`, else `on turn N`.
static func when_phrase(battle_turn: int, current_turn: int) -> String:
	if battle_turn == current_turn:
		return TROOP_WHEN_THIS_TURN
	if battle_turn == current_turn - 1:
		return TROOP_WHEN_LAST_TURN
	return TROOP_WHEN_ON_TURN_FORMAT % battle_turn

## The status line for a unit's troop bar, in words (`""` when there is nothing to say yet). `current_turn` is the HUD's
## turn (`HudBandLaborState.current_turn`), which the battle's turn is told against.
static func troop_status(unit: Dictionary, current_turn: int) -> String:
	var status := String(unit.get(HudArmyVocab.UNIT_STATUS_KEY, HudArmyVocab.STATUS_HOME))
	var fallen := int(unit.get(UNIT_FALLEN_KEY, 0))
	var when := when_phrase(int(unit.get(UNIT_LAST_BATTLE_TURN_KEY, 0)), current_turn)
	var had_battle := bool(unit.get(UNIT_HAS_BATTLE_KEY, false))
	if bool(unit.get(HudArmyVocab.UNIT_ROUTED_KEY, false)):
		var full := troop_full(unit)
		if had_battle:
			return (TROOP_STATUS_BROKEN_ALL_FORMAT % [fallen, when]) if fallen >= full and full > 0 \
				else (TROOP_STATUS_BROKEN_SOME_FORMAT % [fallen, when])
		return TROOP_BROKEN_TIP
	if status == HudArmyVocab.STATUS_AT_GATES:
		return TROOP_STATUS_GATES
	if had_battle and fallen > 0:
		return (TROOP_STATUS_HELD + " · " + TROOP_STATUS_FELL_FORMAT % [fallen, when]) \
			if status == HudArmyVocab.STATUS_HOME else (TROOP_STATUS_FELL_FORMAT % [fallen, when])
	if had_battle:
		return TROOP_STATUS_HELD
	return ""

## The tooltip over a troop bar: the counts.
static func troop_tip(unit: Dictionary) -> String:
	var name := String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	var full := troop_full(unit)
	var wounded := int(unit.get(UNIT_WOUNDED_KEY, 0))
	var fallen := int(unit.get(UNIT_FALLEN_KEY, 0))
	var had_battle := bool(unit.get(UNIT_HAS_BATTLE_KEY, false))
	# After a battle the two terms are that battle's own; before one they are what is on the row now.
	var standing := troop_survived(unit) if had_battle \
		else maxi(int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)) - wounded, 0)
	var tip := TROOP_TIP_FORMAT % [name, full, standing, fallen] if bool(unit.get(UNIT_HAS_BATTLE_KEY, false)) \
		else TROOP_TIP_NO_BATTLE_FORMAT % [name, standing, full]
	if wounded > 0:
		tip += TROOP_TIP_WOUNDED_FORMAT % wounded
	return tip

## The militia an answer would raise, estimated from the camp's working people (`workers`) and its call word.
static func militia_estimate(militia: int, workers: int) -> int:
	return clampi(militia, 0, maxi(workers, 0))

## The odds as `{you, them, you_text}` for one answer: `warriors` at home, `workers` the camp's working people,
## `them` the attacker's size, `choice` one of CHOICES, `militia_set` the band's militia count.
static func odds(choice: String, warriors: int, workers: int, them: int, militia_set: int,
		help_soldiers: int = 0) -> Dictionary:
	match choice:
		CHOICE_SALLY:
			return {"you": float(warriors), "them": float(them), "you_text": ODDS_YOU_OPEN_FORMAT % warriors}
		CHOICE_MOVE:
			return {"you": ODDS_MIN, "them": float(them), "you_text": ODDS_YOU_NONE}
	var extra := militia_estimate(militia_set, workers)
	var coming := ODDS_HELP_FORMAT % help_soldiers if help_soldiers > 0 else ""
	if warriors <= 0:
		return {"you": float(extra + help_soldiers), "them": float(them),
			"you_text": ((ODDS_YOU_MILITIA_ONLY_FORMAT % extra) if extra > 0 else ODDS_YOU_NO_ONE) + coming}
	if extra > 0:
		return {"you": float(warriors + extra + help_soldiers), "them": float(them),
			"you_text": ODDS_YOU_MILITIA_FORMAT % [warriors, extra] + coming}
	return {"you": float(warriors + help_soldiers), "them": float(them),
		"you_text": ODDS_YOU_FORMAT % warriors + coming}

## Hold's sentence: only what this band has, as numbers.
static func hold_sub(warriors: int, workers: int, militia_set: int) -> String:
	var extra := militia_estimate(militia_set, workers)
	if warriors > 0 and extra > 0:
		return HOLD_SUB_BOTH_FORMAT % [warriors, extra]
	if warriors > 0:
		return HOLD_SUB_SOLDIERS_FORMAT % warriors
	if extra > 0:
		return HOLD_SUB_MILITIA_FORMAT % extra
	return HOLD_SUB_NO_ONE

## The send-out answer's title: the one force it sends by its own name, or that and how many more go with it.
static func sally_title(names: Array) -> String:
	if names.is_empty():
		return String(CHOICE_TITLES[CHOICE_SALLY])
	if names.size() == 1:
		return SALLY_TITLE_ONE_FORMAT % String(names[0])
	return SALLY_TITLE_MORE_FORMAT % [String(names[0]), names.size() - 1]

## The answers a camp is offered: the send-out answer only when a unit at home can go.
static func choices_offered(can_sally: bool, can_help: bool = false) -> Array:
	var out: Array = []
	for choice in CHOICES:
		if (choice == CHOICE_SALLY and not can_sally) or (choice == CHOICE_HELP and not can_help):
			continue
		out.append(choice)
	return out

## "1 turn" / "N turns".
static func turns_phrase(turns: int) -> String:
	return HELP_TURNS_ONE if turns == 1 else HELP_TURNS_FORMAT % turns

## Call for help's sub-text: how many forces can reach and when the first does.
static func help_sub(relief: Array) -> String:
	var first := 0
	for row in relief:
		var turns := int((row as Dictionary).get(RELIEF_TURNS_KEY, 0))
		first = turns if first == 0 else mini(first, turns)
	if relief.size() == 1:
		return HELP_SUB_ONE_FORMAT % turns_phrase(first)
	return HELP_SUB_MANY_FORMAT % [relief.size(), turns_phrase(first)]

## The ticks a fresh list starts with: every unit that is in time, none that is late.
static func help_default_ticks(relief: Array) -> Dictionary:
	var out: Dictionary = {}
	for row in relief:
		if bool((row as Dictionary).get(RELIEF_IN_TIME_KEY, false)):
			out[int((row as Dictionary).get(RELIEF_UNIT_KEY, 0))] = true
	return out

## The call-for-help tick list, shaped like the March chooser's tree and holding only the relief units and what they hang
## from: `[{label, indent, unit, ids, checked, leaf}]`, depth first. A parent row ("All of <name>") ticks every relief unit
## under it and states the span of their arrivals. `units` is the order of battle, `relief` the army's rows, `ticked`
## `{unit id: true}`.
static func help_rows(units: Array, relief: Array, ticked: Dictionary) -> Array:
	var by_unit: Dictionary = {}
	for row in relief:
		by_unit[int((row as Dictionary).get(RELIEF_UNIT_KEY, 0))] = row
	var rows: Array = []
	for army in ArmyTree.children_of(units, ArmyTree.root_id(units)):
		_help_walk(units, army, 0, by_unit, ticked, rows)
	return rows

## The relief units at or under `unit`, in tree order.
static func _help_leaves(units: Array, unit: Dictionary, by_unit: Dictionary) -> Array:
	var id := ArmyTree.id_of(unit)
	if by_unit.has(id):
		return [id]
	var out: Array = []
	for kid in ArmyTree.children_of(units, id):
		out.append_array(_help_leaves(units, kid, by_unit))
	return out

static func _help_walk(units: Array, unit: Dictionary, depth: int, by_unit: Dictionary, ticked: Dictionary,
		rows: Array) -> void:
	var leaves := _help_leaves(units, unit, by_unit)
	if leaves.is_empty():
		return
	var id := ArmyTree.id_of(unit)
	var name := String(unit.get(HudArmyVocab.UNIT_NAME_KEY, ""))
	var indent := depth * HELP_ROW_INDENT
	if by_unit.has(id):
		var eta: Dictionary = by_unit[id]
		var turns := int(eta.get(RELIEF_TURNS_KEY, 0))
		var soldiers := ArmyTree.warriors_text(int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0)))
		var label := (HELP_LEAF_IN_TIME_FORMAT % [name, soldiers, turns_phrase(turns)]) \
			if bool(eta.get(RELIEF_IN_TIME_KEY, false)) else (HELP_LEAF_LATE_FORMAT % [name, soldiers])
		rows.append({"label": label, "indent": indent, "unit": id, "ids": [id], "checked": ticked.has(id), "leaf": true})
		return
	var first := 0
	var last := 0
	var all := true
	for leaf in leaves:
		var t := int((by_unit[leaf] as Dictionary).get(RELIEF_TURNS_KEY, 0))
		first = t if first == 0 else mini(first, t)
		last = maxi(last, t)
		all = all and ticked.has(leaf)
	var span := turns_phrase(first) if first == last else HELP_TURNS_SPAN_FORMAT % [first, last]
	rows.append({"label": HELP_PARENT_FORMAT % [HELP_ALL_FORMAT % name, span], "indent": indent, "unit": id,
		"ids": leaves,
		"checked": all, "leaf": false})
	for kid in ArmyTree.children_of(units, id):
		_help_walk(units, kid, depth + 1, by_unit, ticked, rows)

## The answered row's words: "<camp>: Called <first>" or "<camp>: Called <first> and N more".
static func help_detail(camp: String, names: Array) -> String:
	if names.size() <= 1:
		return HELP_DETAIL_ONE_FORMAT % [camp, String(names[0]) if not names.is_empty() else ""]
	return HELP_DETAIL_MORE_FORMAT % [camp, String(names[0]), names.size() - 1]

## "Your <force> faced N": soldiers, militia or both, whatever fought.
static func force_phrase(soldiers: int, militia: int) -> String:
	var parts: Array = []
	if soldiers > 0:
		parts.append(WHY_FORCE_SOLDIERS_FORMAT % soldiers)
	if militia > 0:
		parts.append(WHY_FORCE_MILITIA_FORMAT % militia)
	return WHY_FORCE_JOIN.join(parts) if not parts.is_empty() else WHY_FORCE_NO_ONE

## The sighted armies closing on a camp the viewer has not waved off: in sight, naming a camp. `fought` is
## `{enemy unit id: {camp band id: true}}`: an army that has fought at the camp it names is no longer "heading" there.
static func closing_armies(sighted: Array, ignored: Dictionary, fought: Dictionary = {}) -> Array:
	var out: Array = []
	for variant in sighted:
		var army: Dictionary = variant
		if is_closing(army, fought) and not ignored.has(int(army.get("unit", 0))):
			out.append(army)
	return out

## Whether one sighted army is closing on a camp, by the rule `closing_armies` applies WITHOUT the waved-off filter (an
## answer about an army is dropped when this turns false): in sight, naming a camp, not recon, not at the gates, and
## not an army that has already fought at the camp it names.
static func is_closing(army: Dictionary, fought: Dictionary = {}) -> bool:
	if not bool(army.get("in_sight", true)):
		return false
	if String(army.get(SIGHTED_TOWARD_NAME_KEY, "")) == "" or String(army.get("kind", "")) == SIGHTED_KIND_SCOUTS:
		return false
	if String(army.get("status", "")) == HudArmyVocab.STATUS_AT_GATES:
		return false
	var unit := int(army.get("unit", 0))
	return not (fought.has(unit) and (fought[unit] as Dictionary).has(int(army.get(SIGHTED_TOWARD_BAND_KEY, 0))))

## The sighted armies standing at a camp's gates.
static func gates_armies(sighted: Array) -> Array:
	var out: Array = []
	for variant in sighted:
		var army: Dictionary = variant
		if String(army.get("status", "")) == HudArmyVocab.STATUS_AT_GATES and bool(army.get("in_sight", true)):
			out.append(army)
	return out

## The viewer's band an army at the gates stands at: the band it names, else the nearest within the gates radius.
static func camp_near(army: Dictionary, bands: Array) -> Dictionary:
	var named := int(army.get(SIGHTED_TOWARD_BAND_KEY, 0))
	var best: Dictionary = {}
	var best_distance := GATES_CAMP_RADIUS_TILES + 1
	for variant in bands:
		var band: Dictionary = variant
		if named != 0 and int(band.get("band_id", 0)) == named:
			return band
		var distance := maxi(absi(int(band.get("current_x", -9999)) - int(army.get("x", 0))),
			absi(int(band.get("current_y", -9999)) - int(army.get("y", 0))))
		if distance < best_distance:
			best_distance = distance
			best = band
	return best

## The verdict of a battle for the viewer: `{head, color, why, outcome, mine_won}`. `camp_name` is `""` in the open;
## `camp_mine` is whether the camp is the viewer's; `my_units` is `{unit id: name}`; `militia_set` the band's militia count.
static func verdict(battle: Dictionary, camp_name: String, camp_mine: bool, militia_set: int,
		my_units: Dictionary) -> Dictionary:
	var outcome := String(battle.get(HudBattleVocab.BATTLE_OUTCOME_KEY, HudBattleVocab.OUTCOME_ONGOING))
	var mine := 0
	var militia := 0
	var theirs := 0
	for group_variant in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
		var group: Dictionary = group_variant
		var start := roundi(float(group.get(HudBattleVocab.GROUP_START_KEY, 0.0)))
		if not group_is_mine(group, camp_mine, my_units):
			theirs += start
		elif String(group.get(HudBattleVocab.GROUP_KIND_KEY, "")) == HudBattleVocab.GROUP_MILITIA:
			militia += start
		else:
			mine += start
	var is_field := camp_name == ""
	var held := outcome == HudBattleVocab.OUTCOME_CAMP_HELD
	var taken := outcome == HudBattleVocab.OUTCOME_CAMP_TAKEN
	var head := VERDICT_PENDING
	var ink := HudStyle.WARN
	var won := false
	var why := WHY_FACED_FORMAT % [force_phrase(mine, militia), theirs]
	if outcome == HudBattleVocab.OUTCOME_ONGOING:
		why += WHY_CONTINUES
	elif outcome == HudBattleVocab.OUTCOME_SPARED:
		head = VERDICT_SPARED
		why += WHY_SPARED
	elif is_field:
		won = _viewer_prevailed(battle, my_units, taken)
		head = VERDICT_WON if won else VERDICT_BEATEN
		ink = HudStyle.HEALTHY if won else HudStyle.DANGER
		why += WHY_THEY_BROKE if won else WHY_YOU_BROKE
	elif camp_mine:
		won = held
		head = (VERDICT_HELD if held else VERDICT_FALLEN) % camp_name.to_upper()
		ink = HudStyle.HEALTHY if held else HudStyle.DANGER
		why += WHY_THEY_BROKE if held else WHY_YOU_BROKE
		if militia == 0 and not held:
			why += WHY_MILITIA_HOME_FORMAT % militia_set
	else:
		won = taken
		head = (VERDICT_TOOK if taken else VERDICT_HELD_AGAINST) % camp_name.to_upper()
		ink = HudStyle.HEALTHY if taken else HudStyle.DANGER
		why += WHY_THEY_BROKE if taken else WHY_YOU_BROKE
	if bool(battle.get(HudBattleVocab.BATTLE_SURPRISED_DEFENCE_KEY, false)) and camp_mine and not is_field \
			and outcome != HudBattleVocab.OUTCOME_ONGOING:
		why += WHY_CAUGHT_UNREADY
	return {"head": head, "color": ink, "why": why.strip_edges(), "outcome": outcome, "won": won}

## In the open `camp_taken` reads "the attacking side prevailed": the viewer prevailed when its side attacked and
## the attackers prevailed, or it did not attack and they did not.
static func _viewer_prevailed(battle: Dictionary, my_units: Dictionary, attackers_prevailed: bool) -> bool:
	var attacker := int(battle.get(HudBattleVocab.BATTLE_ATTACKER_UNIT_KEY, 0))
	if attacker == 0:
		for group_variant in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
			var id := int((group_variant as Dictionary).get(HudBattleVocab.GROUP_UNIT_ID_KEY, 0))
			if id != 0 and (attacker == 0 or id < attacker):
				attacker = id
	return my_units.has(attacker) == attackers_prevailed

## What the battle cost each side, by the groups' own ledgers: `{yours, theirs}` (whole bodies).
static func cost(battle: Dictionary, camp_mine: bool, my_units: Dictionary) -> Dictionary:
	var yours := 0.0
	var theirs := 0.0
	for group_variant in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
		var group: Dictionary = group_variant
		var killed := float(group.get(HudBattleVocab.GROUP_KILLED_KEY, 0.0))
		if group_is_mine(group, camp_mine, my_units):
			yours += killed
		else:
			theirs += killed
	return {"yours": roundi(yours), "theirs": roundi(theirs)}

## The replay's frames, one per round of this turn's `round_log`, each
## `{round, you_standing, you_start, them_standing, them_start, you_broke, them_broke, you_fell, them_fell}`.
## The round log's groups follow the battle's `groups` order, so the side of each is read off the battle's groups.
## A battle with no log yet still plays ONE frame, built from the groups' totals.
static func replay_frames(battle: Dictionary, camp_mine: bool, my_units: Dictionary) -> Array:
	var groups: Array = battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, [])
	var mine_flags: Array = []
	var you_start := 0
	var them_start := 0
	for group_variant in groups:
		var group: Dictionary = group_variant
		var mine := group_is_mine(group, camp_mine, my_units)
		mine_flags.append(mine)
		var start := roundi(float(group.get(HudBattleVocab.GROUP_START_KEY, 0.0)))
		if mine:
			you_start += start
		else:
			them_start += start
	var rows: Array = []
	var log: Array = battle.get(BATTLE_ROUND_LOG_KEY, [])
	if log.is_empty():
		var ledger: Array = []
		for group_variant in groups:
			var group: Dictionary = group_variant
			ledger.append({"standing": float(group.get(HudBattleVocab.GROUP_STANDING_KEY, 0.0)),
				"broken": bool(group.get(HudBattleVocab.GROUP_BROKEN_KEY, false))})
		rows.append({ROUND_NUMBER_KEY: 1, ROUND_GROUPS_KEY: ledger})
	else:
		rows = log
	var frames: Array = []
	var prev_you := you_start
	var prev_them := them_start
	for entry_variant in rows:
		var entry: Dictionary = entry_variant
		var you_now := 0
		var them_now := 0
		var you_broke := false
		var them_broke := false
		var index := 0
		for group_variant in entry.get(ROUND_GROUPS_KEY, []):
			var group: Dictionary = group_variant
			var stand := roundi(float(group.get(HudBattleVocab.GROUP_STANDING_KEY, 0.0)))
			var broke := bool(group.get(HudBattleVocab.GROUP_BROKEN_KEY, false))
			var mine: bool = mine_flags[index] if index < mine_flags.size() else true
			if mine:
				you_now += stand
				you_broke = you_broke or broke
			else:
				them_now += stand
				them_broke = them_broke or broke
			index += 1
		frames.append({"round": int(entry.get(ROUND_NUMBER_KEY, frames.size() + 1)), "you_standing": you_now,
			"you_start": you_start, "them_standing": them_now, "them_start": them_start,
			"you_broke": you_broke, "them_broke": them_broke,
			"you_fell": maxi(prev_you - you_now, 0), "them_fell": maxi(prev_them - them_now, 0)})
		prev_you = you_now
		prev_them = them_now
	return frames

## The one-line log of a replay frame.
static func frame_log(frame: Dictionary) -> String:
	var yours := int(frame["you_fell"])
	var theirs := int(frame["them_fell"])
	var text := REPLAY_LOG_NONE
	if yours > 0 and theirs > 0:
		text = REPLAY_LOG_BOTH % [yours, theirs]
	elif yours > 0:
		text = REPLAY_LOG_YOURS % yours
	elif theirs > 0:
		text = REPLAY_LOG_THEIRS % theirs
	if bool(frame["you_broke"]):
		text += REPLAY_LOG_YOU_BREAK
	if bool(frame["them_broke"]):
		text += REPLAY_LOG_THEY_BREAK
	return REPLAY_LOG_FORMAT % [int(frame["round"]), text]

## "holding N%" for a side: its standing against its start.
static func holding_percent(standing: int, start: int) -> int:
	if start <= 0:
		return 0
	return clampi(roundi(float(standing) * GATES_STATUS_PERCENT / float(start)), 0, int(GATES_STATUS_PERCENT))

## The occupation countdown line: "decides in N turns" from the decide-by turn and now.
static func decides_text(decide_by: int, turn: int) -> String:
	var left := decide_by - turn
	if left <= 0:
		return OCCUPIED_DECIDES_NOW
	if left == 1:
		return OCCUPIED_DECIDES_ONE
	return OCCUPIED_DECIDES_FORMAT % left

## The share of the occupation's wait already elapsed (0..1) for the countdown bar.
static func decides_progress(since: int, decide_by: int, turn: int) -> float:
	var span := maxf(float(decide_by - since), 1.0)
	return clampf(float(turn - since) / span, 0.0, 1.0)
