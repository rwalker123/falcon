class_name HudMusterVocab

## **MUSTER POINTS -- wire keys, command tokens, words and metrics** (`docs/plan_battles.md`, "Muster points"). A muster
## point is a named hex the player keeps on a list; a send (attack, March on...) can gather its units there first and set
## them off together. Every key, string and size the muster UI uses lives here. All `const` leaves: nothing holds state.
## Reads only `HudArmyVocab`'s plain consts, so the vocab leaves stay acyclic.

# ---- The wire: snapshot `muster_points`, `muster_walks` and the unit keys ---------------------------------------------

const POINT_ID_KEY := "id"
const POINT_NAME_KEY := "name"
const POINT_X_KEY := "x"
const POINT_Y_KEY := "y"
const POINT_DEFAULT_KEY := "is_default"
const WALK_UNIT_KEY := "unit"
const WALK_POINT_KEY := "point"
const WALK_TURNS_KEY := "turns"
## A unit's own keys: it has a muster hex (hex 0,0 is real, so the flag is the test), the hex, the group members standing
## on it now and the group's size.
const UNIT_HAS_KEY := "has_muster"
const UNIT_X_KEY := "muster_x"
const UNIT_Y_KEY := "muster_y"
const UNIT_IN_KEY := "muster_in"
const UNIT_OF_KEY := "muster_of"
## The unit status word the sim publishes while a unit gathers or waits at its muster hex.
const STATUS_MUSTERING := "mustering"

## No point chosen (the picker's None, and "no default").
const NO_POINT := -1
## The picker's last row: pick a hex on the map and name a new point.
const PICK_NEW := -2
## The sim's cap on a point's name (`muster_name_max_chars`); the refusal comes back from the server.
const NAME_MAX_CHARS := 32

# ---- Commands ---------------------------------------------------------------------------------------------------------

const VERB_ADD := "muster_add"
const VERB_RENAME := "muster_rename"
const VERB_REMOVE := "muster_remove"
const VERB_DEFAULT := "muster_default"
const VERBS := [VERB_ADD, VERB_RENAME, VERB_REMOVE, VERB_DEFAULT]
## Payload keys: the point's id, the hex of a new point, and (on an attack or march) the hex to gather at.
const PAYLOAD_POINT := "point"
const PAYLOAD_X := "x"
const PAYLOAD_Y := "y"
const PAYLOAD_MUSTER := "muster"
const COMMAND_ORDER_FORMAT := "muster=%d,%d"
const COMMAND_NONE_WORD := "none"
const MESSAGE_ADD := "Muster point added."
const MESSAGE_RENAME := "Muster point renamed."
const MESSAGE_REMOVE := "Muster point deleted."
const MESSAGE_DEFAULT := "Default muster point set."

# ---- The map pick that places a new point -----------------------------------------------------------------------------

const PICK_MISSION := "muster"
const PICK_COMMAND := "muster"
const PICK_INSTRUCTION := "click a hex to muster at"

# ---- Words ------------------------------------------------------------------------------------------------------------

const MANAGER_BUTTON_NAME := "MusterPoints"
const MANAGER_BUTTON_TEXT := "Muster points"
const MANAGER_BUTTON_TOOLTIP := "Muster points"
## The top-bar button wears this `HudSprites` mark (`assets/icons/hud/muster.png`), tinted like March and Recall.
const MANAGER_BUTTON_MARK := "muster"
const MANAGER_NAME := "MusterManager"
const MANAGER_ROW_NAME_FORMAT := "MusterRow_%d"
const STAR_NAME := "MusterStar"
const STAR_ON_TEXT := "★"
const STAR_OFF_TEXT := "☆"
const STAR_ON_TOOLTIP := "Default. Press to clear."
const STAR_OFF_TOOLTIP := "Make this the default."
const POINT_NAME_LABEL := "MusterPointName"
## A point row ends in the `⋯` menu (Rename, Delete); the ✕ glyph is only the edit line's cancel.
const MENU_NAME := "MusterMenu"
const MENU_TOOLTIP := "More"
const MENU_RENAME_TEXT := "Rename"
const MENU_DELETE_TEXT := "Delete"
const CANCEL_TEXT := "✕"
const EDIT_NAME := "MusterNameEdit"
const ADD_NAME := "MusterAddRow"
const ADD_BUTTON_NAME := "MusterNew"
const ADD_BUTTON_TEXT := "+ New on the map"
const ADD_CANCEL_NAME := "MusterAddCancel"
const CONFIRM_BUTTON_NAME := "MusterSave"
const CONFIRM_BUTTON_TEXT := "✓"
const CONFIRM_BUTTON_TOOLTIP := "Save"
const COORDS_NAME := "MusterCoords"
const COORDS_FORMAT := "(%d, %d)"
const DEFAULT_NAME_FORMAT := "Muster %d"

const PICKER_ROW_NAME := "MusterPickRow"
const PICKER_NAME := "MusterPicker"
const PICKER_ICON_NAME := "MusterPickerIcon"
## The mark left of the picker's label, about the label's line height.
const PICKER_ICON_SIZE := 16
const PICKER_LABEL_TEXT := "Muster"
const PICKER_NONE_TEXT := "None"
const PICKER_TOOLTIP := "Units gather here first, then set off together."
const ARRIVE_FORMAT := "All at %s in %s"
const ARRIVE_LINE_NAME := "MusterArrival"

## The line on a chart box of a unit that is gathering.
const BOX_LINE_NAME := "MusterLine"
const STATUS_FORMAT := "Mustering · %d of %d in"
const TAG_FORMAT := "Muster · %s"

# ---- Metrics ----------------------------------------------------------------------------------------------------------

const MANAGER_WIDTH := 300.0
const MANAGER_PADDING := 10
const MANAGER_BORDER := 1
const MANAGER_CORNER_RADIUS := 6
const MANAGER_GAP := 6
const MANAGER_ROW_SEPARATION := 4
const ROW_BUTTON_SIZE := 26.0
const PICKER_WIDTH := 150.0
const PICKER_LABEL_FONT_SIZE := 12

## The map outline: just inside the hex edge, a constant width on screen, fainter when the hex is a few pixels across.
const OUTLINE_INSET := 5.0
const OUTLINE_WIDTH := 2.5
const OUTLINE_ALPHA := 0.95
## The default point is drawn with a second, inner line so the starred point reads apart.
const OUTLINE_DEFAULT_INSET := 9.0
const OUTLINE_DEFAULT_ALPHA := 0.6
