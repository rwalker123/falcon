class_name HudStageVocab
extends RefCounted

## **THE STAGE'S VOCABULARY** (`docs/plan_panel_stage.md`, `.claude/rules/client/panel-framework.md` ->
## "The stage"): the surface ids, the two kinds, the strip's words and its geometry. Strings are the
## on-screen words; colours come from `HudStyle` at the call site, never from here.

const ID_KNOWLEDGE := "knowledge"
const ID_ARMY := "army"
const ID_PRODUCTION := "production"
## The store page (a tile store or monument of ours): one id, one tab, whose title is the kind word of the store shown.
const ID_STORE := "store"
## The "Shared sites" work screen: another people's places, and what you can do about each.
const ID_WARN_PLACES := "warn_places"
## The name prefix of a surface's slot under the stage root (`StageController._attach`).
const SLOT_PREFIX := "Slot_"
const ID_LOADOUT := "loadout"
## The battle surfaces: `battle` names the KIND (the orb's way-back row carries it), and each battle is its own stage
## question, `battle:<id>`, so battles that settle together queue one panel each.
const ID_BATTLE := "battle"
const BATTLE_SURFACE_FORMAT := "battle:%d"
## The after-the-battle surfaces: `aftermath` names the KIND (the orb's way-back row carries it), and each camp outcome is its
## own stage question, `aftermath:<id>`.
const ID_AFTERMATH := "aftermath"
const AFTERMATH_SURFACE_FORMAT := "aftermath:%d"
## An ask from another people (#844): `ask` names the KIND, and each dealing addressed to us is its own stage question,
## `ask:<dealing id>`. `replies` is the one panel of answers to what we asked, one per turn.
const ID_ASK := "ask"
const ASK_SURFACE_FORMAT := "ask:%d"
const ID_REPLIES := "replies"
const ID_FORK := "fork"
const ID_CAMP_WARNING := "camp_warning"
const ID_CAMP_GATES := "camp_gates"

# ---- the two kinds ------------------------------------------------------------------------------------
## A screen the player opened: the leftmost tab's Back closes it.
const KIND_WORK := "work"
## The game asking for an answer: the leftmost tab's Back is "not now", and a question waits behind a busy stage.
const KIND_QUESTION := "question"

# ---- the strip -----------------------------------------------------------------------------------------
const STRIP_HEIGHT := 34.0
## The strip is centred over the surfaces and never wider than the widest of them, so `Back` stays near the panel on an
## ultrawide window. One width for every surface: the tabs do not jump when another is brought forward.
const STRIP_MAX_WIDTH := HudArmyVocab.VIEW_MAX_WIDTH
## The narrowest a stage screen may be beside the small map; narrower, the map hides and the screen keeps the width.
const BESIDE_MAP_MIN_WIDTH := 960.0
## The gap between the strip and the room the surfaces are centred in.
const STRIP_GAP := 8.0
const STRIP_PAD_X := 10
const STRIP_SEPARATION := 6
const STRIP_FONT_SIZE := 13
const TAB_UNDERLINE_THICKNESS := 2
const BADGE_FONT_SIZE := 12
const BADGE_RADIUS := 10
const BADGE_PAD_X := 10
const BADGE_PAD_Y := 2

const BACK_LABEL := "‹ Back"
const CLOSE_LABEL := "✕ Close"
const NOT_NOW_LABEL := "‹ Not now"
const WAITING_FORMAT := "%d waiting for you"
const WAITING_TOOLTIP := "Questions are held until you have finished here. Open the list."

const TITLE_KNOWLEDGE := "Knowledge"
const TITLE_WARN_PLACES := "Shared sites"
const TITLE_ARMY := "Order of battle"
const TITLE_PRODUCTION := "Production"
const TITLE_LOADOUT := "Outfitting"
const TITLE_BATTLE := "Battle"
## A battle's tab and orb row name where it is fought.
const TITLE_BATTLE_FORMAT := "Battle at %s"
## A pack of animals at a camp: "Grey wolves at Rushford".
const TITLE_BATTLE_PACK_FORMAT := "%s at %s"
const TITLE_BATTLE_FIELD := "Battle in the open"
## An outcome's tab and orb row name the camp it was done to.
const TITLE_AFTERMATH_FORMAT := "After the battle at %s"
const TITLE_ESCAPE_FORMAT := "%s got away"
const TITLE_REPLIES := "Answers"
const TITLE_FORK := "A question at the fire"
const TITLE_CAMP_WARNING := "An army approaches"
const TITLE_CAMP_GATES := "At the gates"

# ---- the answered rows in the orb -----------------------------------------------------------------------
const ANSWERED_CHECK := "✓"
const ANSWERED_DETAIL_FORMAT := "You chose: %s"
const ANSWERED_CHANGE := "Change ▸"
## A way-back row for something already shown (a battle panel the player put away): it shows what it was and opens it.
const REOPEN_LABEL := "Open ▸"

static func battle_surface(battle_id: int) -> String:
	return BATTLE_SURFACE_FORMAT % battle_id

static func aftermath_surface(id: int) -> String:
	return AFTERMATH_SURFACE_FORMAT % id


static func ask_surface(dealing_id: int) -> String:
	return ASK_SURFACE_FORMAT % dealing_id

static func is_ask_surface(surface_id: String) -> bool:
	return surface_id.begins_with(ID_ASK + ":")
