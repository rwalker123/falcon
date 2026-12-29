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
const ROUND_TURN_KEY := "turn"
const ROUND_GROUPS_KEY := "groups"
## The camp's non-combatants (the people who are not in any group) lost in the battle, whole numbers, cumulative: on the
## battle and, as of that round, on each `round_log` entry. They are the CAMP side's, and 0 in a battle in the open.
const BATTLE_HIDDEN_KILLED_KEY := "hidden_killed"
const BATTLE_HIDDEN_WOUNDED_KEY := "hidden_wounded"
## The keys of a side-by-side loss tally (`losses`).
const LOSS_YOURS_DEAD := "yours_dead"
const LOSS_YOURS_WOUNDED := "yours_wounded"
const LOSS_THEIRS_DEAD := "theirs_dead"
const LOSS_THEIRS_WOUNDED := "theirs_wounded"
const OCCUPATION_BAND_KEY := "band"
const OCCUPATION_BAND_NAME_KEY := "band_name"
const OCCUPATION_UNIT_NAME_KEY := "unit_name"
const OCCUPATION_PEOPLE_NAME_KEY := "people_name"
const OCCUPATION_DECIDE_BY_KEY := "decide_by_turn"
const OCCUPATION_SINCE_KEY := "since_turn"
const OCCUPATION_FACTION_KEY := "faction"
const OCCUPATION_UNIT_KEY := "unit"
const BAND_MORALE_KEY := "morale"
const BAND_WORKING_AGE_KEY := "working_age"
const BAND_MORALE_WAR_KEY := "morale_war"

# ---- the numbers ------------------------------------------------------------------------------------------------

## **THE REPLAY'S CLOCK** (seconds). At 1x a round lasts `REPLAY_ROUND_SECONDS`; a round's losses count up in whole people
## across the middle of it, from `REPLAY_LAND_START` to `REPLAY_LAND_END` (shares of the round). The log line of the
## round shows once `REPLAY_LOG_APPEAR_SHARE` of it has passed.
const REPLAY_ROUND_SECONDS := 2.4
const REPLAY_LAND_START := 0.25
const REPLAY_LAND_END := 0.85
const REPLAY_LOG_APPEAR_SHARE := 0.2
## Time within `REPLAY_BOUNDARY_EPSILON` of a round's start counts as ON the boundary (float error never skips a round).
const REPLAY_BOUNDARY_EPSILON := 0.0001
## The verdict overlay fades in over this many seconds.
const REPLAY_VERDICT_FADE_SECONDS := 0.5
## The playback speeds, the multiplier at 1x/2x/4x and `REPLAY_SPEED_MAX` (no limit: one round per frame).
const REPLAY_SPEED_1 := 1
const REPLAY_SPEED_2 := 2
const REPLAY_SPEED_4 := 4
const REPLAY_SPEED_MAX := 0
const REPLAY_SPEEDS := [REPLAY_SPEED_1, REPLAY_SPEED_2, REPLAY_SPEED_4, REPLAY_SPEED_MAX]
const REPLAY_SPEED_MAX_LABEL := "Max"
const REPLAY_SPEED_FORMAT := "%d×"
const REPLAY_SPEED_NODE_FORMAT := "Speed_%d"
const REPLAY_SPEED_TOOLTIP := "Playback speed. Max has no limit: one round a frame."
## The face of the dead segment is the side's ink darkened by this much.
const FIELD_DEAD_DARKEN := 0.55
const REPLAY_VERDICT_FONT_SIZE := 28
const REPLAY_NAME_FONT_SIZE := 14
const REPLAY_FALLEN_DARKEN := 0.6
## A troop-bar mark column's width (`TroopStatusBar`'s broken cross).
const TROOP_MARK_WIDTH := 16.0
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
const ARROW_DASH := 8.0
const ARROW_WIDTH := 3.0
const ARROW_HEAD := 12.0
const ARROW_GAP_HEXES := 0.7
const FLAG_HEIGHT := 1.0
const FLAG_POLE_WIDTH := 2.0

# ---- the battle drawn INTO its hex on the map (`CampStoryRenderer`) -----------------------------------------------------
## **THE BATTLE IS A MARK ON THE HEX AND TAKES NO SLOT**: large faint crossed swords behind the band token, a double line just
## inside the hex edge and a wash of the hex. All sizes are SCREEN pixels (the map zooms by recomputing the hex radius, so a
## constant here is constant on screen) except the swords, which scale with the hex.
const BATTLE_STATE_KEY := "state"
## The states of a mark, from the battle (`BattleController.battle_marks`).
const BATTLE_STATE_FIGHTING := "fighting"
const BATTLE_STATE_HELD := "held"
const BATTLE_STATE_FALLEN := "fallen"
## A pack broke the viewer's line and left: drawn in the held amber, not the fallen red (the camp stands).
const BATTLE_STATE_LINE_BROKE := "line_broke"
const BATTLE_STATE_WATCHING := "watching"
## When two battles share a hex the one that reads loudest draws: first of these.
const BATTLE_STATE_PRECEDENCE := [BATTLE_STATE_FIGHTING, BATTLE_STATE_FALLEN, BATTLE_STATE_LINE_BROKE, BATTLE_STATE_HELD,
	BATTLE_STATE_WATCHING]
## A fighting mark's clock: one full pulse every this many seconds.
const BATTLE_PULSE_PERIOD := 1.4
## The double line sits inside the hex's edge, CLEAR OF THE SELECTION RING: the white stroke of a selected hex
## (`MapView.SELECTED_HEX_OUTLINE_WIDTH`, mirrored here because a vocab leaf cannot read MapView) is centred ON the edge, so the
## outer line starts one gap past its inner side. Insets are measured along the hex's corner radius, an edge being
## `HEX_EDGE_PER_CORNER` of it away from the centre per unit of inset. The inner line keeps its spacing from the outer.
const BATTLE_SELECTION_RING_WIDTH := 3.0
const BATTLE_OUTLINE_SELECTION_GAP := 1.5
const HEX_EDGE_PER_CORNER := 0.8660254
const BATTLE_OUTLINE_OUTER_WIDTH := 4.0
const BATTLE_OUTLINE_INNER_WIDTH := 2.5
const BATTLE_OUTLINE_LINE_SPACING := 7.0
const BATTLE_OUTLINE_OUTER_INSET := (BATTLE_SELECTION_RING_WIDTH + BATTLE_OUTLINE_OUTER_WIDTH) * 0.5 / HEX_EDGE_PER_CORNER \
	+ BATTLE_OUTLINE_SELECTION_GAP / HEX_EDGE_PER_CORNER
const BATTLE_OUTLINE_INNER_INSET := BATTLE_OUTLINE_OUTER_INSET + BATTLE_OUTLINE_LINE_SPACING
const BATTLE_OUTLINE_INNER_ALPHA := 0.7
## A threatened camp's one amber line takes the battle's outer place, so it too clears the selection ring.
const THREAT_OUTLINE_WIDTH := BATTLE_OUTLINE_OUTER_WIDTH
const THREAT_OUTLINE_INSET := BATTLE_OUTLINE_OUTER_INSET
## A fighting line's stroke alpha swings between these.
const BATTLE_OUTLINE_PULSE_MIN := 0.35
const BATTLE_OUTLINE_PULSE_MAX := 1.0
const BATTLE_DASH_LENGTH := 9.0
## The swords' alpha at NEAR zoom (icons shown) and at FAR zoom (icons dropped), still and while a fight pulses.
const BATTLE_SWORD_ALPHA_NEAR := 0.55
const BATTLE_SWORD_PULSE_NEAR_MIN := 0.4
const BATTLE_SWORD_PULSE_NEAR_MAX := 0.7
const BATTLE_SWORD_ALPHA_FAR := 0.85
const BATTLE_SWORD_PULSE_FAR_MIN := 0.6
const BATTLE_SWORD_PULSE_FAR_MAX := 0.95
## The hex's wash: a fighting hex pulses between these; a fallen one is darkened and still; FAR zoom raises every wash to at least the floor.
const BATTLE_WASH_PULSE_MIN := 0.05
const BATTLE_WASH_PULSE_MAX := 0.15
const BATTLE_WASH_FALLEN_ALPHA := 0.35
const BATTLE_WASH_FAR_FLOOR := 0.2
## REGION zoom (hexes a few px wide): no swords, the hex fills with the state's colour.
const BATTLE_REGION_FILL_ALPHA := 0.8
const BATTLE_REGION_PULSE_MIN := 0.55
const BATTLE_REGION_PULSE_MAX := 0.9
## A fallen mark's red is the danger ink darkened by this much.
const BATTLE_FALLEN_DARKEN := 0.25
## The sword is drawn in a design space of this hex radius (a blade, a guard, a grip and a pommel), then scaled to the hex.
## The dark edge round each sword, in SCREEN px, so the coloured blade reads on busy terrain (NEAR and FAR only).
const BATTLE_SWORD_EDGE_PX := 1.5
const BATTLE_SWORD_DESIGN_RADIUS := 72.0
const BATTLE_SWORD_ANGLE := PI * 0.25
const BATTLE_SWORD_BLADE := [Vector2(0.0, -54.0), Vector2(6.0, -45.0), Vector2(6.0, 16.0), Vector2(-6.0, 16.0), Vector2(-6.0, -45.0)]
const BATTLE_SWORD_GUARD := Rect2(-17.0, 16.0, 34.0, 7.0)
const BATTLE_SWORD_GRIP := Rect2(-3.5, 23.0, 7.0, 17.0)
const BATTLE_SWORD_POMMEL_CENTRE := Vector2(0.0, 45.0)
const BATTLE_SWORD_POMMEL_RADIUS := 5.5
const TROOP_BAR_HEIGHT := 12.0
const TROOP_TICK_WIDTH := 2.0
const TROOP_TICK_OVERSHOOT := 2.0
const TROOP_BAR_MIN_WIDTH := 90.0
const TROOP_BAR_CAP_SHARE := 1.0
const OCCUPIED_WIDTH := 560.0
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
const SAW_FORMAT := "%s soldiers, moving toward %s. %s"
const SAW_REACH_NEXT := "Close enough to reach the camp next turn."
const SAW_REACH_FORMAT := "About %d turns from the camp."
const DONT_KNOW_TEXT := "Whether they mean to attack or are passing by. If they stop at the gates, they mean it."
const ODDS_TITLE := "If it comes to a fight"
const ODDS_YOU_FORMAT := "You: %s strength"
const ODDS_YOU_OPEN_FORMAT := "You: %s strength, in the open"
const ODDS_YOU_NONE := "You: no fight"
const ODDS_THEM_FORMAT := "Them: %s strength"
const ODDS_THEM_UNKNOWN := "Them: ? · not enough to judge"
const ODDS_BAR_TOOLTIP := "Blue is your camp's strength.\nRed is theirs: solid is what we are sure of.\nStriped is as much more as there could be."
const ODDS_BAR_UNKNOWN_TOOLTIP := "We have not seen their arms, so there is not enough to judge their strength.\nGet within %d hexes."
const ODDS_UNKNOWN_MARK := "?"
const ODDS_UNKNOWN_FONT := 12
const SCOUTS_TEXT := "Send recon to follow them"
const SCOUTS_DONE := "Recon following them ✓"
const SCOUTS_NONE_FREE := "No one free to send as recon."
const MEAN_NO_HARM_TEXT := "They mean no harm"
const MEAN_NO_HARM_DONE := "Ignored: no more warnings ✓"
const HINT_DEFAULT := "Recon keeps them in sight past your camp's view. \"They mean no harm\" stops the warnings, at the risk of being caught unready."
const HINT_SCOUTS := "Recon keeps them in sight wherever they go, so you see where they head and where they stop."
const HINT_IGNORED := "No more warnings about this army. If they do attack, the camp is caught unready: the first round is theirs."
const SCOUTS_TOOLTIP := "A recon party follows the army and keeps it in sight."
const MEAN_NO_HARM_TOOLTIP := "Stops the warnings about this army for the rest of the session.\nNothing in the game changes."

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
const CHOICES := [CHOICE_HOLD, CHOICE_SALLY, CHOICE_MOVE]
## The warning card's two answers (`CHOICES` are the gates'): the recon party, and "they mean no harm".
const CHOICE_RECON := "recon"
const CHOICE_IGNORE := "ignore"
## The `cancel_order` scope that cancels a band's move order, sent when the answer "Move the band away" is changed.
const CANCEL_SCOPE_TRAVEL := "travel"
## The answers' titles. The send-out answer names the force it sends (`sally_title`); this is its fallback.
const CHOICE_TITLES := {
	CHOICE_HOLD: "Hold the camp",
	CHOICE_SALLY: "Send out your force", CHOICE_MOVE: "Move the band away",
}
const SALLY_TITLE_ONE_FORMAT := "Send out %s"
const SALLY_TITLE_MORE_FORMAT := "Send out %s and %d more"
const CHOICE_SUBS := {
	CHOICE_SALLY: "Meet them in the open before they reach the tents.",
	CHOICE_MOVE: "Leave the camp and its stores. Keep your people.",
}
## Why a warning answered with recon asks again, and the `battle_ended` detail tokens that say so (`battle/recon.rs`).
const RECON_SCATTERED := "Your recon party was scattered."
const EVENT_RECON_TOKEN := "recon"
const EVENT_SCATTERED_TOKEN := "scattered"
## The army the party was following, whichever army caught it (`unit=`): the warning that asks again is about this one.
const EVENT_FOLLOWED_TOKEN := "followed"
## Turns the news outlives an army that is not closing: one that stops to scatter the party closes again the turn after.
const RECON_NEWS_GRACE_TURNS := 1
## CALL FOR HELP: a link on both cards that opens the order of battle in help mode for the camp. It answers nothing,
## except on the gates card with Hold selected, where it confirms Hold too.
const HELP_LINK := "Call for help →"
const HELP_LINK_DONE := "Call for help ✓"
const HELP_LINK_TOOLTIP := "Open the order of battle to pick who stands at this camp."
## With Hold selected the link is a button that also confirms Hold.
const HELP_HOLD_TOOLTIP := "Hold the camp.\nOpens the order of battle to pick who stands at it."
## The answers whose turn-orb row keeps the link: the ones that leave a camp to defend.
const HELP_ANSWERS := [CHOICE_HOLD, CHOICE_SALLY, CHOICE_RECON]
const TURNS_ONE := "1 turn"
const TURNS_FORMAT := "%d turns"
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
const REPLAY_YOU_FALLBACK := "Your side"
const REPLAY_THEM_FALLBACK := "Their side"
const REPLAY_LOG_EVENT_SEPARATOR := " "
const REPLAY_LOG_YOU_BREAK := "Your line breaks."
const REPLAY_LOG_THEY_BREAK := "Theirs breaks."
## A pack of animals breaking: "The grey wolves flee."
const REPLAY_LOG_PACK_FLEE_FORMAT := "The %s flee."
const REPLAY_LOG_PACK_FLEES_FORMAT := "The %s flees."

## A camp battle's `camp_taken` is not the camp's end: the victor's order (raid, raze, conquer, withdraw) decides that a turn or two later.
const VERDICT_FALLEN := "%s'S DEFENCE BROKE"
const WHY_DEFENCE_BROKE := " They hold the camp and will raid, burn or take it."
const VERDICT_HELD := "%s HELD"
## A pack that breaks the camp's line takes nothing (its one success action is `sniff_and_leave`): the line broke, the camp stands.
const VERDICT_PACK_BROKE_LINE := "YOUR LINE BROKE"
const WHY_PACK_TOOK_NOTHING_FORMAT := " The %s took nothing and left."
const WHY_PACK_TOOK_NOTHING := " They took nothing and left."
const VERDICT_TOOK := "YOU TOOK %s"
const WHY_YOU_HOLD := " Choose what to do with it."
## The attacker's sub-line when the camp fielded nobody (0 faced): it replaces "Your N soldiers faced 0. They broke first."
const WHY_NOBODY_STOOD := "Nobody stood to fight."
const VERDICT_HELD_AGAINST := "%s HELD AGAINST YOU"
const VERDICT_BEATEN := "BEATEN IN THE OPEN"
const VERDICT_WON := "YOU WON THE FIELD"
const VERDICT_SPARED := "BOTH SIDES BROKE"
const VERDICT_PENDING := "THE FIGHT GOES ON"
const WHY_FACED_FORMAT := "Your %s faced %d."
## The same line when the other side is a pack of animals: "Your 8 militia faced 6 grey wolves."
const WHY_FACED_PACK_FORMAT := "Your %s faced %d %s."
const WHY_FORCE_SOLDIERS_FORMAT := "%d soldiers"
const WHY_FORCE_MILITIA_FORMAT := "%d militia"
const WHY_FORCE_JOIN := " and "
const WHY_FORCE_NO_ONE := "camp"
const WHY_MILITIA_HOME_FORMAT := " The militia stayed home (called: %d)."
const WHY_THEY_BROKE := " They broke first."
## The same line when the other side is a pack of animals: " The grey wolves fled."
const WHY_PACK_FLED_FORMAT := " The %s fled."
## A pack of animals driven off the camp: "GREY WOLVES DRIVEN OFF".
const VERDICT_PACK_DRIVEN_OFF_FORMAT := "%s DRIVEN OFF"
const WHY_YOU_BROKE := " Your line broke."
const WHY_CAUGHT_UNREADY := " Caught unready: the first round was theirs."
const WHY_SPARED := " Both sides broke and the camp was spared."
## In the open there is no camp to spare.
const WHY_SPARED_FIELD := " Both sides broke."
const WHY_CONTINUES := " The fight is not over."

# ---- the one battle panel's field, transport and morale slot -------------------------------------------------------------
## **THE PANEL IS ITS FULL SIZE FROM THE FIRST FRAME**: every height below is reserved whether or not its content shows yet.
const FIELD_HEIGHT := 176.0
const FIELD_PADDING := 16
const FIELD_GAP := 16
const FIELD_MID_WIDTH := 110.0
const FIELD_RADIUS := 6
const FIELD_SIDE_SEPARATION := 8
const FIELD_NAME_FONT_SIZE := 15
const FIELD_MIX_FONT_SIZE := 12
const FIELD_STAND_FONT_SIZE := 34
const FIELD_OF_FONT_SIZE := 13
const FIELD_FLASH_FONT_SIZE := 15
const FIELD_FLASH_WIDTH := 52.0
const FIELD_BAR_HEIGHT := 14.0
const FIELD_BAR_RADIUS := 3
const FIELD_COUNT_FONT_SIZE := 13
const FIELD_COUNT_SEPARATION := 14
const FIELD_ROUND_CAPTION_FONT_SIZE := 11
const FIELD_ROUND_NUMBER_FONT_SIZE := 34
const FIELD_ROUND_OF_FONT_SIZE := 12
const FIELD_OVERLAY_ALPHA := 0.96
const FIELD_VERDICT_FONT_SIZE := 30
const FIELD_VERDICT_SUB_FONT_SIZE := 14
const FIELD_VERDICT_SEPARATION := 6
const FIELD_LINE_HEIGHT := 22.0
const FIELD_LINE_FONT_SIZE := 14
const MORALE_HEIGHT := 26.0
const MORALE_FONT_SIZE := 13
const TRANSPORT_SEPARATION := 8
const TRANSPORT_BUTTON_SIZE := Vector2(40.0, 36.0)
const TRANSPORT_GLYPH_SIZE := 16.0
const TRANSPORT_GLYPH_WIDTH := 1.8
## The marks control is two bands: the ticks and dividers in the top `TRANSPORT_MARK_TICK_HEIGHT`, the labels in the rest, so
## no line is ever drawn through label text.
const TRANSPORT_MARKS_HEIGHT := 24.0
const TRANSPORT_MARK_TICK_HEIGHT := 8.0
const TRANSPORT_MARKS_FONT_SIZE := 11
const TRANSPORT_MARK_PAD := 4.0
## A turn boundary on the timeline: a stronger line than a round tick, full height.
const TRANSPORT_TURN_DIVIDER_WIDTH := 2.0
## The gap kept between a turn label and the next label drawn after it, so two labels never run together.
const TRANSPORT_MARK_LABEL_GAP := 2.0
const TRANSPORT_SLIDER_STEP := 0.01
## At most this many round marks carry a label ("R1 R2 ..."); the rest are a bare tick, so hundreds of rounds still fit.
const TRANSPORT_MAX_LABELLED_MARKS := 10
const TRANSPORT_SPEED_PADDING_H := 12
const FIELD_STAND_FORMAT := "of %d standing"
## **THE NARROW FIELD BOX** (`BattlePanel`): below this room width the normal one cannot hold two sides abreast (issue
## #1185). Over the widest the normal form asks for, with hundreds a side and a multi-turn caption.
const FIELD_NARROW_BELOW_ROOM := 720.0
const FIELD_NARROW_STAND_FORMAT := "of %d"
const FIELD_NARROW_PADDING := 8
const FIELD_NARROW_GAP := 8
const FIELD_NARROW_MID_WIDTH := 92.0
const FIELD_NARROW_FLASH_WIDTH := 40.0
const FIELD_NARROW_COUNT_SEPARATION := 8
## Two lines of the dead / wounded / "line broke" words, held from the first frame so a late "line broke" moves nothing.
const FIELD_NARROW_WORDS_HEIGHT := 40.0
const FIELD_NARROW_HEIGHT := 196.0
## The title's share of the narrow header against the spacer beside it, so it takes all the row and trims only then.
const FIELD_NARROW_TITLE_STRETCH := 100.0
const FIELD_FLASH_FORMAT := "−%d"
const FIELD_BROKE := "line broke"
const FIELD_ROUND_CAPTION := "ROUND"
## The caption once the fight spans more than one turn; the big number is then the round within that turn.
const FIELD_TURN_ROUND_CAPTION_FORMAT := "TURN %d · ROUND"
const FIELD_ROUND_OF_FORMAT := "of %d"
const FIELD_BAR_TIP_FORMAT := "%d standing · %d dead, %d wounded"
const FIELD_MIX_STRENGTH_FORMAT := "strength %s"
const FIELD_MIX_SEPARATOR := " · "
const FIELD_MIX_FORMAT := "%d %s"
const FIELD_MIX_ARMY := "army"
const FIELD_MIX_MILITIA := "militia"
const FIELD_MIX_OTHER := "fighting"
const FIELD_VERDICT_COST_SEPARATOR := " · "
const ROUND_MARK_FORMAT := "R%d"
## The first mark of a turn, on a fight of more than one turn.
const TURN_MARK_FORMAT := "T%d · R%d"
const TRANSPORT_RESTART_TIP := "Replay this turn"
const TRANSPORT_PLAY_TIP := "Play"
const TRANSPORT_PAUSE_TIP := "Pause"
const TRANSPORT_SKIP_TIP := "Skip to the result"
const TRANSPORT_TIMELINE_TIP := "Battle timeline: drag to any moment"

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
const TROOP_BROKEN_HOME_TIP := "Broken: too many lost to hold."
const TROOP_TIP_WOUNDED_FORMAT := " %d are wounded and out of the fight while they heal."
const TROOP_TIP_FORMAT := "%s: %d soldiers last battle. Blue still standing, red fallen (%d standing, %d fallen). The white tick is where it breaks."
const TROOP_TIP_NO_BATTLE_FORMAT := "%s: %d standing of a full roll of %d. The white tick is where it breaks."
const TROOP_LEGEND := ["■ standing", "■ fallen", "■ wounded", "| breaks here"]
const TROOP_STATUS_BROKEN_ALL_FORMAT := "Broken · all %d fell %s"
const TROOP_STATUS_BROKEN_SOME_FORMAT := "Broken · %d fell %s"
## A break that killed nobody says who was hurt instead of "0 fell".
const TROOP_STATUS_BROKEN_WOUNDED_FORMAT := "Broken · %d wounded"
## A unit defending its camp in a battle that goes on.
const TROOP_STATUS_BROKEN := "Broken"
const TROOP_STATUS_BROKEN_FIGHTING_FORMAT := "Broken · %d fallen"
const TROOP_STATUS_DEFENDING := "Defending the camp"
const TROOP_STATUS_FALLEN_FORMAT := "%d fallen"
const TROOP_STATUS_HELD := "Held the camp"
const TROOP_STATUS_GATES := "At the gates"
const TROOP_STATUS_CAMP := "At the camp"
const TROOP_STATUS_FELL_FORMAT := "%d fell %s"
## WHEN a battle was, in words: the current turn, the one before, else its number.
const TROOP_WHEN_THIS_TURN := "this turn"
const TROOP_WHEN_LAST_TURN := "last turn"
const TROOP_WHEN_ON_TURN_FORMAT := "on turn %d"

# ---- the cost (under the replay, in the one battle panel) ---------------------------------------------------------

## One side's losses in words: "6 dead, 1 wounded". Dead and wounded are always apart, never summed.
const LOSS_DEAD_FORMAT := "%d dead"
const LOSS_WOUNDED_FORMAT := "%d wounded"
const LOSS_SEPARATOR := ", "
const COST_YOURS_FORMAT := "Yours: %s"
const COST_THEIRS_FORMAT := "Theirs: %s"
## A pack of animals' side names them, capitalised: "Grey wolves: 2 dead, 1 wounded".
const COST_PACK_FORMAT := "%s: %%s"
## An ONLOOKER's panel names each side by its people instead of Yours / Theirs: "<People>: 6 dead, 1 wounded".
const PEOPLE_SIDE_SUFFIX := ": %s"
const ONLOOKER_TITLE_FORMAT := "Battle: %s and %s"
const ONLOOKER_HELD := "%s HELD"
const ONLOOKER_FELL := "%s'S DEFENCE BROKE"
## A pack's `camp_taken` at someone else's camp: the line broke, nothing was taken.
const ONLOOKER_PACK_BROKE_LINE := "%s'S LINE BROKE"
const ONLOOKER_PREVAILED := "%s PREVAILED"
const ONLOOKER_WHY_FORMAT := "%s: %d fighting. %s: %d fighting."
const ONLOOKER_PEOPLE_FALLBACK := "Unknown people"
const COST_NOBODY := "nobody fell"
const COST_MORALE_FORMAT := "Morale %d%% → %d%%."
const COST_TITLE := "WHAT IT COST"

# ---- the occupied banner -----------------------------------------------------------------------------------------
const OCCUPIED_TITLE := "OCCUPIED"
const OCCUPIED_TEXT_FORMAT := "%s holds the camp. They will raid, burn or take it."
const OCCUPIED_DECIDES_FORMAT := "decides in %d turns"
const OCCUPIED_DECIDES_ONE := "decides next turn"
const OCCUPIED_DECIDES_NOW := "decides now"
const FLAG_MARK_TEXT := "occupied"

# ---- the victory choice on the battle result panel -----------------------------------------------------------------
## Under the verdict while the viewer's unit awaits its order at this camp: the four orders, and the default with its wait.
const VICTORY_BLOCK_NAME := "VictoryBlock"
const VICTORY_ORDERS_NAME := "VictoryOrders"
const VICTORY_DEFAULT_NAME := "VictoryDefault"
const VICTORY_BUTTON_PREFIX := "Victory_"
## "Raids by itself if you give no order · decides in 2 turns" -- the default, then the countdown.
const VICTORY_DEFAULT_FORMAT := "Raids by itself if you give no order · %s"

# ---- the battle caption's chip -------------------------------------------------------------------------------------

const CHIP_FONT_SIZE := 12
const CHIP_Z := 50
const CHIP_RADIUS := 16
const CHIP_PAD_X := 12
const CHIP_PAD_Y := 6
## Gap between the battle caption chip's right edge and the orb disc's left edge.
const CHIP_ORB_GAP := 12.0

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

## When a battle was, seen from `current_turn`. `battle_turn` is the sim TICK it resolved on, and the snapshot carrying the
## result is turn `tick + TROOP_RESULT_TURNS_AFTER`, so that is `this turn`; one turn later `last turn`; else `on turn N`
## with the RAW tick (the event dock's turn stamp and `MilitiaCard` print the raw tick, so the three agree).
static func when_phrase(battle_turn: int, current_turn: int) -> String:
	var landed := battle_turn + HudArmyVocab.TROOP_RESULT_TURNS_AFTER
	if landed == current_turn:
		return TROOP_WHEN_THIS_TURN
	if landed == current_turn - 1:
		return TROOP_WHEN_LAST_TURN
	return TROOP_WHEN_ON_TURN_FORMAT % battle_turn

## Whether a unit defending its camp is still in the fight: in a battle that did not settle on the turn just played (the
## sim stamps `last_battle_turn` only when a battle settles).
static func is_defending(unit: Dictionary, current_turn: int) -> bool:
	return HudArmyVocab.battle_goes_on(unit, current_turn) \
		and String(unit.get(HudArmyVocab.UNIT_STATUS_KEY, HudArmyVocab.STATUS_HOME)) == HudArmyVocab.STATUS_HOME

## How many of the dead of the battle that just ended the levy has already replaced. Counted only for a unit back at its
## full want: short of it, `N of M soldiers` and the levy note already say so.
static func replaced(unit: Dictionary, current_turn: int) -> int:
	var standing := int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))
	if HudArmyVocab.is_away(unit) or not HudArmyVocab.battle_just_ended(unit, current_turn) \
			or standing < int(unit.get(HudArmyVocab.UNIT_SOLDIERS_WANT_KEY, 0)):
		return 0
	return clampi(standing - troop_survived(unit), 0, maxi(int(unit.get(UNIT_FALLEN_KEY, 0)), 0))

## The tooltip on a broken unit's cross: only a unit that was away goes home.
static func broken_tip(unit: Dictionary) -> String:
	var home := String(unit.get(HudArmyVocab.UNIT_STATUS_KEY, HudArmyVocab.STATUS_HOME)) == HudArmyVocab.STATUS_HOME
	return TROOP_BROKEN_HOME_TIP if home else TROOP_BROKEN_TIP

## The status line for a unit's troop bar, in words (`""` when there is nothing to say yet). `current_turn` is the HUD's
## turn (`HudBandLaborState.current_turn`), which the battle's turn is told against.
static func troop_status(unit: Dictionary, current_turn: int) -> String:
	var status := String(unit.get(HudArmyVocab.UNIT_STATUS_KEY, HudArmyVocab.STATUS_HOME))
	var fallen := int(unit.get(UNIT_FALLEN_KEY, 0))
	var when := when_phrase(int(unit.get(UNIT_LAST_BATTLE_TURN_KEY, 0)), current_turn)
	var had_battle := bool(unit.get(UNIT_HAS_BATTLE_KEY, false))
	var goes_on := HudArmyVocab.battle_goes_on(unit, current_turn)
	if bool(unit.get(HudArmyVocab.UNIT_ROUTED_KEY, false)):
		var full := troop_full(unit)
		var wounded := int(unit.get(UNIT_WOUNDED_KEY, 0))
		if fallen <= 0 and wounded > 0:
			return TROOP_STATUS_BROKEN_WOUNDED_FORMAT % wounded
		if goes_on or not had_battle:
			return TROOP_STATUS_BROKEN_FIGHTING_FORMAT % fallen if fallen > 0 else TROOP_STATUS_BROKEN
		return (TROOP_STATUS_BROKEN_ALL_FORMAT % [fallen, when]) if fallen >= full and full > 0 \
			else (TROOP_STATUS_BROKEN_SOME_FORMAT % [fallen, when])
	if goes_on:
		# This fight's dead so far, never with a turn: the turn on the wire is the battle before it.
		var so_far := TROOP_STATUS_FALLEN_FORMAT % fallen if fallen > 0 else ""
		if not is_defending(unit, current_turn):
			return so_far
		return TROOP_STATUS_DEFENDING + (" · " + so_far if so_far != "" else "")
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

## The odds as `{you, them_known, them_low, them_high, you_text, them_text}` for one answer: `camp_strength` is the band's
## Strength (home guard plus the militia it would call, the sim's `camp_strength`) and `guard_strength` the home Squads' alone
## (what a sally takes into the open), `them` the enemy force's
## `{known, low, high}` Strength (`ArmyTree.force_strength`), `choice` one of CHOICES. Moving the band away is no fight.
static func odds(choice: String, camp_strength: int, guard_strength: int, them: Dictionary) -> Dictionary:
	var known := bool(them.get("known", false))
	var low := int(them.get("low", 0))
	var high := int(them.get("high", 0))
	var out := {"them_known": known, "them_low": float(low), "them_high": float(high),
		"them_text": ODDS_THEM_FORMAT % HudArmyVocab.grouped_range(low, high) if known else ODDS_THEM_UNKNOWN}
	match choice:
		CHOICE_SALLY:
			out["you"] = float(guard_strength)
			out["you_text"] = ODDS_YOU_OPEN_FORMAT % HudArmyVocab.grouped(guard_strength)
		CHOICE_MOVE:
			out["you"] = ODDS_MIN
			out["you_text"] = ODDS_YOU_NONE
		_:
			out["you"] = float(camp_strength)
			out["you_text"] = ODDS_YOU_FORMAT % HudArmyVocab.grouped(camp_strength)
	return out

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
static func choices_offered(can_sally: bool) -> Array:
	var out: Array = []
	for choice in CHOICES:
		if choice == CHOICE_SALLY and not can_sally:
			continue
		out.append(choice)
	return out

## "1 turn" / "N turns".
static func turns_phrase(turns: int) -> String:
	return TURNS_ONE if turns == 1 else TURNS_FORMAT % turns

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
	var pack := is_pack_attack(battle)
	var animals := pack_label(battle) if pack else ""
	var they_broke := WHY_PACK_FLED_FORMAT % animals if pack and animals != "" else WHY_THEY_BROKE
	var why := WHY_FACED_FORMAT % [force_phrase(mine, militia), theirs]
	if pack and animals != "":
		why = WHY_FACED_PACK_FORMAT % [force_phrase(mine, militia), theirs, animals]
	if outcome == HudBattleVocab.OUTCOME_ONGOING:
		why += WHY_CONTINUES
	elif outcome == HudBattleVocab.OUTCOME_SPARED:
		head = VERDICT_SPARED
		why += WHY_SPARED_FIELD if is_field else WHY_SPARED
	elif is_field:
		won = _viewer_prevailed(battle, my_units, taken)
		head = VERDICT_WON if won else VERDICT_BEATEN
		ink = HudStyle.HEALTHY if won else HudStyle.DANGER
		why += they_broke if won else WHY_YOU_BROKE
	elif camp_mine:
		won = held
		head = (VERDICT_HELD if held else VERDICT_FALLEN) % camp_name.to_upper()
		if held and pack and animals != "":
			head = VERDICT_PACK_DRIVEN_OFF_FORMAT % animals.to_upper()
		ink = HudStyle.HEALTHY if held else HudStyle.DANGER
		why += they_broke if held else WHY_YOU_BROKE
		if pack and taken:
			head = VERDICT_PACK_BROKE_LINE
			ink = HudStyle.WARN
			why += (WHY_PACK_TOOK_NOTHING_FORMAT % animals) if animals != "" else WHY_PACK_TOOK_NOTHING
		if taken and not pack:
			why += WHY_DEFENCE_BROKE
		if militia == 0 and not held:
			why += WHY_MILITIA_HOME_FORMAT % militia_set
	else:
		won = taken
		head = (VERDICT_TOOK if taken else VERDICT_HELD_AGAINST) % camp_name.to_upper()
		ink = HudStyle.HEALTHY if taken else HudStyle.DANGER
		why += they_broke if taken else WHY_YOU_BROKE
		if taken:
			why += WHY_YOU_HOLD
			# Nobody faced the attacker: there was no fight to describe, so the count and the "broke first" go.
			if theirs == 0:
				why = WHY_NOBODY_STOOD
	if bool(battle.get(HudBattleVocab.BATTLE_SURPRISED_DEFENCE_KEY, false)) and camp_mine and not is_field \
			and outcome != HudBattleVocab.OUTCOME_ONGOING:
		why += WHY_CAUGHT_UNREADY
	return {"head": head, "color": ink, "why": why.strip_edges(), "outcome": outcome, "won": won}

## One side's mix as the field box says it ("40 army · 70 militia"): the groups on `mine`'s side by kind, a part that is 0 dropped.
## Anything that is not the camp's army or militia (a pack, a marching unit) is "fighting".
static func side_mix(battle: Dictionary, camp_mine: bool, my_units: Dictionary, yours: bool) -> String:
	var army := 0
	var militia := 0
	var other := 0
	var strength := 0
	for group_variant in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
		var group: Dictionary = group_variant
		if group_is_mine(group, camp_mine, my_units) != yours:
			continue
		var start := roundi(float(group.get(HudBattleVocab.GROUP_START_KEY, 0.0)))
		var kind := String(group.get(HudBattleVocab.GROUP_KIND_KEY, ""))
		# The attackers' summed Strength (the groups' sim `strength`) rides their mix, as the old header's `, strength 21` did.
		if kind == HudBattleVocab.GROUP_PACK or kind == HudBattleVocab.GROUP_UNIT:
			strength += int(group.get(HudBattleVocab.GROUP_STRENGTH_KEY, 0))
		match kind:
			HudBattleVocab.GROUP_ARMY:
				army += start
			HudBattleVocab.GROUP_MILITIA:
				militia += start
			_:
				other += start
	var parts: Array = []
	for pair in [[army, FIELD_MIX_ARMY], [militia, FIELD_MIX_MILITIA], [other, FIELD_MIX_OTHER]]:
		if int(pair[0]) > 0:
			parts.append(FIELD_MIX_FORMAT % [int(pair[0]), String(pair[1])])
	if strength > 0:
		parts.append(FIELD_MIX_STRENGTH_FORMAT % HudArmyVocab.grouped(strength))
	return FIELD_MIX_SEPARATOR.join(parts)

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

## **THE ONE COUNT OF WHAT A BATTLE COST** (`.claude/rules/client/hud-modules.md`, "One battle panel"): `{yours_dead,
## yours_wounded, theirs_dead, theirs_wounded}`, whole people, from the groups' own `killed` / `wounded` ledgers plus the
## battle's `hidden_killed` / `hidden_wounded` (the camp's non-combatants) on the CAMP's side. Each ledger is rounded ONCE,
## here, and everything shown -- the cost lines, the replay's per-round deltas, the feed -- is a sum or difference of these
## integers, so the three can never disagree.
static func losses(battle: Dictionary, camp_mine: bool, my_units: Dictionary) -> Dictionary:
	var flags: Array = []
	var groups: Array = []
	for group_variant in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
		var group: Dictionary = group_variant
		flags.append(group_is_mine(group, camp_mine, my_units))
		groups.append(group)
	return _tally(groups, flags, battle, camp_mine)

## The same tally over one set of group ledgers (`groups`, parallel to `mine_flags`) and the hidden figures read off
## `hidden_source` (the battle, or one round-log entry).
static func _tally(groups: Array, mine_flags: Array, hidden_source: Dictionary, camp_mine: bool) -> Dictionary:
	var out := zero_losses()
	for index in range(groups.size()):
		var group: Dictionary = groups[index]
		var mine: bool = mine_flags[index] if index < mine_flags.size() else true
		var dead := roundi(float(group.get(HudBattleVocab.GROUP_KILLED_KEY, 0.0)))
		var hurt := roundi(float(group.get(HudBattleVocab.GROUP_WOUNDED_KEY, 0.0)))
		out[LOSS_YOURS_DEAD if mine else LOSS_THEIRS_DEAD] += dead
		out[LOSS_YOURS_WOUNDED if mine else LOSS_THEIRS_WOUNDED] += hurt
	out[LOSS_YOURS_DEAD if camp_mine else LOSS_THEIRS_DEAD] += \
		roundi(float(hidden_source.get(BATTLE_HIDDEN_KILLED_KEY, 0.0)))
	out[LOSS_YOURS_WOUNDED if camp_mine else LOSS_THEIRS_WOUNDED] += \
		roundi(float(hidden_source.get(BATTLE_HIDDEN_WOUNDED_KEY, 0.0)))
	return out

static func zero_losses() -> Dictionary:
	return {LOSS_YOURS_DEAD: 0, LOSS_YOURS_WOUNDED: 0, LOSS_THEIRS_DEAD: 0, LOSS_THEIRS_WOUNDED: 0}

## One side's losses in words, `""` when nobody fell: "6 dead, 1 wounded", "6 dead", "1 wounded".
static func loss_words(dead: int, wounded: int) -> String:
	var parts: Array = []
	if dead > 0:
		parts.append(LOSS_DEAD_FORMAT % dead)
	if wounded > 0:
		parts.append(LOSS_WOUNDED_FORMAT % wounded)
	return LOSS_SEPARATOR.join(parts)

## The cost line for a side, `side_format` one of `COST_YOURS_FORMAT` / `COST_THEIRS_FORMAT`.
static func cost_line(side_format: String, dead: int, wounded: int) -> String:
	var words := loss_words(dead, wounded)
	return side_format % (words if words != "" else COST_NOBODY)

## The format of a side named by its people (an onlooker's cost lines and replay log): "<People>: %s".
static func people_format(people: String) -> String:
	return people.replace("%", "%%") + PEOPLE_SIDE_SUFFIX

## Whether the attacker is a pack of wild animals (the sim's predator herd, any species).
static func is_pack_attack(battle: Dictionary) -> bool:
	return String(battle.get(HudBattleVocab.BATTLE_ATTACKER_KIND_KEY, "")) == HudBattleVocab.ATTACKER_KIND_PACK

## How many animals the pack fielded at the start: the `pack` groups' starting strength, summed.
static func pack_count(battle: Dictionary) -> int:
	var total := 0
	for group_variant in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
		var group: Dictionary = group_variant
		if String(group.get(HudBattleVocab.GROUP_KIND_KEY, "")) == HudBattleVocab.GROUP_PACK:
			total += roundi(float(group.get(HudBattleVocab.GROUP_START_KEY, 0.0)))
	return total

## The pack's animals in lowercase, from the wire: the one-animal name when `count` is 1, the plural otherwise, the species'
## display name when the wire sent neither.
static func pack_name(battle: Dictionary, count: int) -> String:
	var animal := String(battle.get(HudBattleVocab.BATTLE_ATTACKER_ANIMAL_KEY, ""))
	var animals := String(battle.get(HudBattleVocab.BATTLE_ATTACKER_ANIMALS_KEY, ""))
	var named := animal if count == 1 and animal != "" else animals
	if named == "":
		named = String(battle.get(HudBattleVocab.BATTLE_ATTACKER_NAME_KEY, ""))
	return named.to_lower()

## `pack_name` for the pack the battle started with (the count the headline, the title and the sentences agree on).
static func pack_label(battle: Dictionary) -> String:
	return pack_name(battle, pack_count(battle))

## The first letter upper-cased, the rest as it is ("grey wolves" -> "Grey wolves").
static func capitalise_first(text: String) -> String:
	return text.substr(0, 1).to_upper() + text.substr(1)

## The format of the pack's side in the cost line: "Grey wolves: %s".
static func pack_side_format(battle: Dictionary) -> String:
	return COST_PACK_FORMAT % capitalise_first(pack_label(battle)).replace("%", "%%")

## **THE ONLOOKER'S VERDICT** -- a battle the viewer has no part in, said of the two peoples rather than of "you". The
## sides are the camp's people (`you_*` of the tally) against the attacker's. `{head, color, why, outcome, won}` like `verdict`.
static func onlooker_verdict(battle: Dictionary, camp_name: String, people_camp: String, people_attacker: String,
		camp_side_units: Dictionary) -> Dictionary:
	var outcome := String(battle.get(HudBattleVocab.BATTLE_OUTCOME_KEY, HudBattleVocab.OUTCOME_ONGOING))
	var camp_side := 0
	var other_side := 0
	var is_camp := camp_name != ""
	for group_variant in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
		var group: Dictionary = group_variant
		var start := roundi(float(group.get(HudBattleVocab.GROUP_START_KEY, 0.0)))
		if group_is_mine(group, is_camp, camp_side_units):
			camp_side += start
		else:
			other_side += start
	var head := VERDICT_PENDING
	var why := ONLOOKER_WHY_FORMAT % [people_camp, camp_side, people_attacker, other_side]
	var ink := HudStyle.WARN
	if outcome == HudBattleVocab.OUTCOME_SPARED:
		head = VERDICT_SPARED
	elif outcome == HudBattleVocab.OUTCOME_CAMP_HELD:
		head = (ONLOOKER_HELD % camp_name.to_upper()) if is_camp else (ONLOOKER_PREVAILED % people_camp.to_upper())
	elif outcome == HudBattleVocab.OUTCOME_CAMP_TAKEN:
		var fell_format := ONLOOKER_PACK_BROKE_LINE if is_pack_attack(battle) else ONLOOKER_FELL
		head = (fell_format % camp_name.to_upper()) if is_camp else (ONLOOKER_PREVAILED % people_attacker.to_upper())
	if outcome != HudBattleVocab.OUTCOME_ONGOING:
		ink = HudStyle.INK
	else:
		why += WHY_CONTINUES
	return {"head": head, "color": ink, "why": why.strip_edges(), "outcome": outcome, "won": false}

## The replay's frames, one per round of the battle's WHOLE `round_log` (every round since it began, oldest first), each
## `{round, turn, turn_round, turn_rounds, you_standing, you_before, them_before, you_start, them_standing, them_start,
## you_broke, them_broke, you_dead, you_wounded, them_dead, them_wounded}`. `round` is the battle's cumulative round;
## `turn` is the battle-relative turn it was fought in (1 for the turn the battle began, floored at 1), `turn_round` its
## 1-based index within that turn and `turn_rounds` how many rounds share the turn. The round log's groups follow the
## battle's `groups` order (a later row may carry more groups than an earlier one: reinforcements are only appended), so the
## side of each is read off the battle's groups. **The per-round losses are DELTAS of the same cumulative ledgers `losses`
## reads** (group `killed` / `wounded` plus the round's hidden figures), never of what is standing, and the log starts at the
## battle's first round, so the baseline is zero and the rounds sum to the cost. The standing before a round is the
## previous frame's end, except at the first frame of a turn after the first, where a reinforcement may have joined in
## between: there it is the round's end plus its own losses, capped at the start. **Each frame's `*_start` counts only the
## groups its row carries** (the first `row_groups.size()` of the battle's, split by side), so an early turn never counts a
## later reinforcement. A battle with no log yet still plays ONE
## frame (turn 1), built from the groups' totals.
static func replay_frames(battle: Dictionary, camp_mine: bool, my_units: Dictionary) -> Array:
	var groups: Array = battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, [])
	var mine_flags: Array = []
	var starts: Array = []
	for group_variant in groups:
		var group: Dictionary = group_variant
		mine_flags.append(group_is_mine(group, camp_mine, my_units))
		starts.append(roundi(float(group.get(HudBattleVocab.GROUP_START_KEY, 0.0))))
	var rows: Array = []
	var log: Array = battle.get(BATTLE_ROUND_LOG_KEY, [])
	if log.is_empty():
		var ledger: Array = []
		for group_variant in groups:
			var group: Dictionary = group_variant
			ledger.append({"standing": float(group.get(HudBattleVocab.GROUP_STANDING_KEY, 0.0)),
				HudBattleVocab.GROUP_KILLED_KEY: float(group.get(HudBattleVocab.GROUP_KILLED_KEY, 0.0)),
				HudBattleVocab.GROUP_WOUNDED_KEY: float(group.get(HudBattleVocab.GROUP_WOUNDED_KEY, 0.0)),
				"broken": bool(group.get(HudBattleVocab.GROUP_BROKEN_KEY, false))})
		rows.append({ROUND_NUMBER_KEY: 1, ROUND_GROUPS_KEY: ledger,
			ROUND_TURN_KEY: int(battle.get(HudBattleVocab.BATTLE_STARTED_TURN_KEY, 0)),
			BATTLE_HIDDEN_KILLED_KEY: battle.get(BATTLE_HIDDEN_KILLED_KEY, 0.0),
			BATTLE_HIDDEN_WOUNDED_KEY: battle.get(BATTLE_HIDDEN_WOUNDED_KEY, 0.0)})
	else:
		rows = log
	var frames: Array = []
	var before: Dictionary = zero_losses()
	var started_turn := int(battle.get(HudBattleVocab.BATTLE_STARTED_TURN_KEY, 0))
	var turn_sizes: Dictionary = {}
	var turns: Array = []
	for entry_variant in rows:
		var row_turn := maxi(int((entry_variant as Dictionary).get(ROUND_TURN_KEY, started_turn)) - started_turn + 1, 1)
		turns.append(row_turn)
		turn_sizes[row_turn] = int(turn_sizes.get(row_turn, 0)) + 1
	var first_turn := int(turns[0]) if not turns.is_empty() else 1
	var turn_seen: Dictionary = {}
	for entry_variant in rows:
		var entry: Dictionary = entry_variant
		var you_now := 0
		var them_now := 0
		var you_broke := false
		var them_broke := false
		var index := 0
		var round_groups: Array = entry.get(ROUND_GROUPS_KEY, [])
		for group_variant in round_groups:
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
		# A row's start counts only the groups the row carries: a reinforcement is not on the field before it joins.
		var you_start := 0
		var them_start := 0
		for group_index in range(mini(round_groups.size(), starts.size())):
			if bool(mine_flags[group_index]):
				you_start += int(starts[group_index])
			else:
				them_start += int(starts[group_index])
		var now := _tally(round_groups, mine_flags, entry, camp_mine)
		var you_lost := maxi(int(now[LOSS_YOURS_DEAD]) - int(before[LOSS_YOURS_DEAD]), 0) \
			+ maxi(int(now[LOSS_YOURS_WOUNDED]) - int(before[LOSS_YOURS_WOUNDED]), 0)
		var them_lost := maxi(int(now[LOSS_THEIRS_DEAD]) - int(before[LOSS_THEIRS_DEAD]), 0) \
			+ maxi(int(now[LOSS_THEIRS_WOUNDED]) - int(before[LOSS_THEIRS_WOUNDED]), 0)
		# Standing before the round: the full start for a battle's first round, the previous frame's end within a turn, and
		# at the first round of a later turn what this round's own losses add back to its end (a reinforcement may have
		# joined between turns).
		var turn: int = int(turns[frames.size()])
		var turn_round: int = int(turn_seen.get(turn, 0)) + 1
		turn_seen[turn] = turn_round
		var you_before := you_start
		var them_before := them_start
		if not frames.is_empty():
			if turn_round == 1 and turn != first_turn:
				you_before = mini(you_start, you_now + you_lost)
				them_before = mini(them_start, them_now + them_lost)
			else:
				you_before = int((frames[frames.size() - 1] as Dictionary)["you_standing"])
				them_before = int((frames[frames.size() - 1] as Dictionary)["them_standing"])
		frames.append({"round": int(entry.get(ROUND_NUMBER_KEY, frames.size() + 1)), "turn": turn,
			"turn_round": turn_round, "turn_rounds": int(turn_sizes[turn]), "you_standing": you_now,
			"you_before": you_before, "them_before": them_before,
			"you_start": you_start, "them_standing": them_now, "them_start": them_start,
			"you_broke": you_broke, "them_broke": them_broke,
			"you_dead": maxi(int(now[LOSS_YOURS_DEAD]) - int(before[LOSS_YOURS_DEAD]), 0),
			"you_wounded": maxi(int(now[LOSS_YOURS_WOUNDED]) - int(before[LOSS_YOURS_WOUNDED]), 0),
			"them_dead": maxi(int(now[LOSS_THEIRS_DEAD]) - int(before[LOSS_THEIRS_DEAD]), 0),
			"them_wounded": maxi(int(now[LOSS_THEIRS_WOUNDED]) - int(before[LOSS_THEIRS_WOUNDED]), 0)})
		before = now
	return frames

## The one-line log of a replay frame: only what HAPPENED that round (a side breaking), `""` when nothing did. The numbers are
## the field box's, never repeated here.
static func frame_log(frame: Dictionary, battle: Dictionary = {}) -> String:
	var events: Array = []
	if bool(frame["you_broke"]):
		events.append(REPLAY_LOG_YOU_BREAK)
	if bool(frame["them_broke"]):
		var animals := pack_name(battle, int(frame["them_start"])) if is_pack_attack(battle) else ""
		if animals == "":
			events.append(REPLAY_LOG_THEY_BREAK)
		else:
			events.append((REPLAY_LOG_PACK_FLEES_FORMAT if int(frame["them_start"]) == 1 else REPLAY_LOG_PACK_FLEE_FORMAT) % animals)
	return REPLAY_LOG_EVENT_SEPARATOR.join(events)

## **THE REPLAY AT TIME `t`** (seconds, `0..frames.size() * REPLAY_ROUND_SECONDS`), a pure function of the frames and the
## tally before this turn's first round (`before`, zero for a battle's first turn): `{round_index, into, landed, done, you:
## {dead, wounded, standing, flash}, them: {...}}`. The round in progress counts its losses up in whole people across the
## middle of the round (`REPLAY_LAND_START..REPLAY_LAND_END`), so at every round BOUNDARY (and at the end) each side's dead and
## wounded are `before` plus the whole rounds before it -- exactly `losses()` once the last round is in (#974, one count).
## `flash` is the people the round in progress has taken so far.
static func replay_at(frames: Array, before: Dictionary, t: float) -> Dictionary:
	var count := frames.size()
	var base: Dictionary = before if not before.is_empty() else zero_losses()
	var total := float(count) * REPLAY_ROUND_SECONDS
	var clamped := clampf(t, 0.0, total)
	var index := clampi(int(floor(clamped / REPLAY_ROUND_SECONDS + REPLAY_BOUNDARY_EPSILON)), 0, maxi(count - 1, 0))
	var into := clamped / REPLAY_ROUND_SECONDS - float(index)
	var landed := clampf((into - REPLAY_LAND_START) / (REPLAY_LAND_END - REPLAY_LAND_START), 0.0, 1.0)
	var out := {"round_index": index, "into": into, "landed": landed, "done": clamped >= total,
		"you": {"dead": int(base[LOSS_YOURS_DEAD]), "wounded": int(base[LOSS_YOURS_WOUNDED]), "standing": 0, "flash": 0},
		"them": {"dead": int(base[LOSS_THEIRS_DEAD]), "wounded": int(base[LOSS_THEIRS_WOUNDED]), "standing": 0, "flash": 0}}
	if count == 0:
		return out
	for side in ["you", "them"]:
		var tally: Dictionary = out[side]
		var prefix := "you_" if side == "you" else "them_"
		for r in range(index):
			tally["dead"] += int((frames[r] as Dictionary)[prefix + "dead"])
			tally["wounded"] += int((frames[r] as Dictionary)[prefix + "wounded"])
		var frame: Dictionary = frames[index]
		var dead_now := roundi(float(frame[prefix + "dead"]) * landed)
		var hurt_now := roundi(float(frame[prefix + "wounded"]) * landed)
		tally["dead"] += dead_now
		tally["wounded"] += hurt_now
		tally["flash"] = dead_now + hurt_now
		tally["standing"] = roundi(lerpf(float(frame[prefix + "before"]), float(frame[prefix + "standing"]), landed))
	return out

## The occupation countdown line: "decides in N turns" from the decide-by turn and now.
static func decides_text(decide_by: int, turn: int) -> String:
	var left := decide_by - turn
	if left <= 0:
		return OCCUPIED_DECIDES_NOW
	if left == 1:
		return OCCUPIED_DECIDES_ONE
	return OCCUPIED_DECIDES_FORMAT % left

## The viewer's OWN occupation row at camp `band_id` (the viewer's unit holds it, awaiting its victory order), `{}` when none.
static func own_occupation_at(occupations: Array, band_id: int) -> Dictionary:
	for variant in occupations:
		var row: Dictionary = variant
		if int(row.get(OCCUPATION_BAND_KEY, -1)) == band_id \
				and int(row.get(OCCUPATION_FACTION_KEY, -1)) == HudConst.PLAYER_FACTION_ID:
			return row
	return {}

## The viewer's own occupation rows, in the wire's order.
static func own_occupations(occupations: Array) -> Array:
	var out: Array = []
	for variant in occupations:
		if int((variant as Dictionary).get(OCCUPATION_FACTION_KEY, -1)) == HudConst.PLAYER_FACTION_ID:
			out.append(variant)
	return out

## The share of the occupation's wait already elapsed (0..1) for the countdown bar.
static func decides_progress(since: int, decide_by: int, turn: int) -> float:
	var span := maxf(float(decide_by - since), 1.0)
	return clampf(float(turn - since) / span, 0.0, 1.0)
