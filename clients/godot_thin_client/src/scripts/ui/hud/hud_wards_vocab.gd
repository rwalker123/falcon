class_name HudWardsVocab
extends RefCounted

## **All wards / All bands: its words and measures.** `WardsModel` words with it; `WardsView` draws with it.

const TITLE_WARDS := "All wards"
const TITLE_BANDS := "All bands"
const PEOPLE_ONE := "1 person"
const PEOPLE_MANY := "%s people"
const SUBJECT_PEOPLE := "%s, %s"
const LONE_BANDS := "Bands on their own"
const RENAME := "Rename"

# ---- the sorts --------------------------------------------------------------------------------------
const SORT_NEEDS := "needs"
const SORT_HANDS := "hands"
const SORT_MORALE := "morale"
const SORT_FOOD := "food"
const SORT_WORKING := "working"
const SORT_PEOPLE := "people"
const SORTS: Array[String] = [SORT_NEEDS, SORT_HANDS, SORT_MORALE, SORT_FOOD, SORT_WORKING, SORT_PEOPLE]
const SORT_WORDS := {
	SORT_NEEDS: "Needs most", SORT_HANDS: "Hands free", SORT_MORALE: "Morale", SORT_FOOD: "Food",
	SORT_WORKING: "Working", SORT_PEOPLE: "People",
}
const SORT_LABEL := "Sort"

# ---- the groups of `Needs most`, in the order they are listed ---------------------------------------
const GROUP_FOOD := "food"
const GROUP_MORALE := "morale"
const GROUP_OUTPUT := "output"
const GROUP_LOST := "lost"
const GROUP_SHORT := "short"
const GROUP_BUILDS := "builds"
const GROUP_HANDS := "hands"
const GROUP_WELL := "well"
const GROUPS: Array[String] = [GROUP_FOOD, GROUP_MORALE, GROUP_OUTPUT, GROUP_LOST, GROUP_SHORT, GROUP_BUILDS,
	GROUP_HANDS, GROUP_WELL]
const GROUP_TITLES := {
	GROUP_FOOD: "Short of food", GROUP_MORALE: "Low morale", GROUP_OUTPUT: "Output below full",
	GROUP_LOST: "Losing places", GROUP_SHORT: "Short of hands or kit",
	GROUP_BUILDS: "Nobody building", GROUP_HANDS: "Hands free", GROUP_WELL: "All well",
}
const COUNT_WARDS := ["1 ward", "%d wards"]
const COUNT_BANDS := ["1 band", "%d bands"]

# ---- a line's words ---------------------------------------------------------------------------------
const OF_FOOD := "of food"
const OF_FOOD_FALLING := "of food, running down"
const MORALE := "morale"
const MORALE_TREND := "morale, %s"
const OUTPUT_BELOW := "output, below full"
const HANDS_FREE_OF := "of %s hands free"
const LEAD_NAMED := "%s %s"
## The lead of a line sorted by people or by hands at work.
const PEOPLE_LEAD := "people"
const PERSON_LEAD := "person"
const WORKING_LEAD := "working"
## Beside a ward's focus word where no hands are free to carry it out, by focus.
const FOCUS_NOBODY_WORDS := {3: "nobody free to teach", 4: "nobody free for rites"}
const LEAD_SHORT := "%s: %s"
const MORE := "+%d"

# ---- the foot ---------------------------------------------------------------------------------------
const FOCUS := "Focus"
const UNASSIGN := "Unassign all work"
## How long a focus is rested on before it is sent.
const FOCUS_REST_SECONDS := 0.5
const NOTHING_WORKED := "No hands are on any work."

# ---- measures, canvas px ----------------------------------------------------------------------------
const SORT_ROW_Y := 74.0
const LIST_TOP := 134.0
const FOOT_HEIGHT := 60.0
const LINE_HEIGHT := 64.0
const HEAD_HEIGHT := 48.0
const ART_BOX := Vector2(76, 60)
const NAME_X := 88.0
const NAME_WIDTH := 190.0
const LEAD_X := 292.0
## Where a ward's focus word and `nobody free` stand in its line, and the lead's height over them.
const FOCUS_Y := 38.0
const NO_MOUSE := Vector2(-1, -1)
const LEAD_OVER_FOCUS := 40.0
const LEAD_WIDTH := 300.0
const FOOD_X := 604.0
const FOOD_WIDTH := 130.0
const FOOD_ART := Vector2(34, 34)
const CELLS_X := 760.0
const CELL_WIDTH := 96.0
const CELL_ART := Vector2(46, 46)
const MORE_WIDTH := 48.0
## Under this width a line drops its food column, then its work.
const NARROW_WIDTH := 760.0
const LIT_NONE := Vector2i(-1, -1)

# ---- saved ------------------------------------------------------------------------------------------
const CONFIG_PATH := "user://wards_panel.cfg"
const CONFIG_SECTION := "wards"
const CONFIG_KEY_SORT := "sort"
