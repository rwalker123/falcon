class_name HudFormVocab

## The words and sizes of the three party forms (Scout, Trade, Split) in the big view.

const MISSIONS := [HudComposeVocab.COMPOSE_MISSION_SCOUT, HudComposeVocab.COMPOSE_MISSION_TRADE,
	HudComposeVocab.COMPOSE_MISSION_SPLIT]

const TITLE_SCOUT := "Scouting party"
const TITLE_TRADE := "Trade party"
const TITLE_SPLIT := "New band"
const FROM := "from %s"

const OF_CAN_GO := "go, of %d who can go"
## What a party past the free hands takes from those at work.
const TAKES_FROM_WORK := "takes %d from other work"
const SEES := "sees %d hexes"
const SEES_ONE := "sees 1 hex"
const KIT_READY := "%d of %d ready"
## The count a line's room is measured with.
const WIDEST_COUNT := 999

const STRANGERS_TITLE := "If they meet strangers"
const STRANGERS_KEEP_WORD := "Do nothing"
const STRANGERS_GIVE_WORD := "Give them goods"
const STRANGERS_OFFER_WORD := "Offer a trade"

const AS_TITLE := "As"
const AS_GIFT := "A gift"
const AS_OFFER := "An offer"
const AS_TRADE := "A trade"

const TO := "To"
const CHOOSE_WHO := "Choose who"
const HEXES_AWAY := "%d hexes %s"
const HEX_AWAY := "1 hex %s"
const DESTINATION_HERE := "here"

const GIVE_TITLE := "You give"
const ASK_TITLE := "You ask for"
const HELD := "%s held"
const CARRIED := "%s of %s carried"
const ALL := "All"
const GRADE := "%s (%s held)"
const NOTHING_HELD := "Nothing held to send"

const SPLIT_STAYS := "stay in %s"
const SPLIT_GOES := "hands go, %s in all"
const SPLIT_GOES_ONE := "hand goes, %s in all"
const ONE_PERSON := "1 person"
const PEOPLE_COUNT := "%d people"

## Why the button is dim, one at a time, in the order they are mended.
const NEEDS_WHO := "Nobody chosen yet"
const NEEDS_GIFT := "No goods chosen yet"
const NEEDS_ASK := "Nothing asked for yet"
const NO_HANDS := "Nobody is free"
const TOO_HEAVY := "Too heavy for this party"

const GO_SCOUT := "Choose where"
const GO_SEND := "Send"
const GO_PROPOSE := "Propose"
const GO_SPLIT := "Form the band"

const ART_GOODS_PREFIX := "goods_"
const ART_ITEM_PREFIX := "item_"

# ---- sizes ----
const PAD_SIDE := 56.0
const PAD_SMALL_SIDE := 24.0
const PAD_TOP := 24.0
const PAD_FOOT := 28.0
const HEADING_ROW := 66.0
const HEADING_FONT := 40
const BLOCK_GAP := 22.0
const COLUMN_GAP := 56.0
const WIDE_WIDTH := 1240.0
const SPLIT_ART_HEIGHT := 220.0
## The count's row in both halves of a split, so their captions stand level.
const SPLIT_COUNT_ROW := 60.0
const PARTY_ART_HEIGHT := 150.0
const SCOUT_ART_HEIGHT := 260.0
const PLACE_ART_HEIGHT := 120.0
const KIT_ART_HEIGHT := 84.0
const ART_MOST := 300.0
const COUNT_FONT := 34
const BIG_COUNT_FONT := 44
const ROW_HEIGHT := 62.0
const ROW_ART := 44.0
const ROW_ART_WIDTH := 68.0
const NAME_WIDTH := 140.0
const HELD_WIDTH := 100.0
const VALUE_WIDTH := 64.0
const GRADE_INDENT := 60.0
const LIST_MIN_ROWS := 2
const PAGER_HEIGHT := 44.0
const PACK_WIDTH := 520.0
const GO_SIZE := Vector2(300, 76)
const GO_FONT := 32
const GO_FILL := Color("e3d0a2")
const GO_INK := Color("2e2116")
const GO_DIM_ALPHA := 0.45
const SPIN_ARROW_WIDTH := 28.0
## The view's measures where the room holds the whole form, and where it does not: less air and smaller
## pictures, never smaller words. `art` scales every picture's height.
const ROOMY := {"pad_top": PAD_TOP, "pad_foot": PAD_FOOT, "heading_row": HEADING_ROW,
	"heading_font": HEADING_FONT, "gap": BLOCK_GAP, "row": ROW_HEIGHT, "art": 1.0, "go": GO_SIZE,
	"go_font": GO_FONT}
const CLOSE_FIT := {"pad_top": 10.0, "pad_foot": 8.0, "heading_row": 48.0, "heading_font": 32, "gap": 8.0,
	"row": 48.0, "art": 0.55, "go": Vector2(260, 52), "go_font": 26}
const PAGE_OF := "%d of %d"
## More rows than any room holds.
const MOST_ROWS := 1000
const QUIET_LIFT := 6.0
