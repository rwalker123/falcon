extends RefCounted

## Words and measures of the one-job panel and its big view (`JobModel`, `JobController`, `BigView`,
## `JobFloorChart`). Canvas px.

const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")

# ---- the presses ------------------------------------------------------------
const OP := "op"
const OP_BIG := "open_big"
const OP_CLOSE_BIG := "close_big"
const OP_BACK := "back"
const OP_STEP := "step"
const OP_FLOOR := "floor"
const OP_PRIORITY := "priority"
const OP_MAX := "max"
const OP_KIT := "kit"
const OP_KIT_STEP := "kit_step"
const OP_BAND := "band"
const OP_START := "start"
const OP_STOP := "stop"
const OP_RELEASE := "release"
const OP_CLAIM := "claim"
const OP_ORDER := "order"
const OP_GOAL := "goal"
const OP_PLACE := "place"
const OP_SHOW := "show"
const OP_FETCH := "fetch"
const OP_KEEP_UP := "keep_up"
const OP_FIRST_BUILD := "first_build"
const OP_TRIBE := "tribe"
## A press on a good's goal: `good`, `held`, `goal`, and `direction` or `clear`.
const OP_STORE_GOAL := "store_goal"
const OP_BUILD := "build"
const OP_CANCEL := "cancel"
const OP_BENCH := "bench"
const OP_BUILDER := "builder"
const OP_EXTEND := "extend_pen"
## The ladder spinner's step, and the small row's `Build`, which opens the panel's `Build` side.
const OP_RUNG := "rung"
const OP_BUILD_PANEL := "build_panel"
## A farm-only ground's build: the crop named, then the crew sent.
const OP_FARM := "farm"
## The panel's crop chooser.
const CROPS_A_PAGE := 3
const CROP_ART := 56.0
const CROP_CELL_HEIGHT := 140.0
## A band's two lines in the Build panel's list, and the rows its heading and pager keep.
const WHO_ROW_HEIGHT := 64.0
const WHO_ROWS_KEPT := 2
const NO_CROP_YET := "No crop chosen yet"
## The panel's crop before one is picked; `Sim picks` is a pick, and its species is empty.
const NO_CROP_CHOSEN := "-"
const BUILD_TO := "Build up to"
const IMPROVE_TO := "Improve to"
## A build with its animal, where two herds stand on the hex.
const NAMED_BUILD := "%s (%s)"
const OP_MOVE_CAMP := "move_camp"
const OP_LEAVE_KILL := "leave_kill"
const SECTION_WHO := "who"
const SECTION_PARTY := "party"
const SECTION_CARRY := "carry"
const SECTION_CROP := "crop"
const OP_TAKE := "take"
const OP_ALL_PLACES := "all_places"
const OP_CROP := "crop"
const OP_CROP_DECLARE := "crop_declare"

# ---- section kinds ----------------------------------------------------------
const KIND := "kind"
const S_CHART := "chart"
const S_LEFT := "left"
const S_TURNS := "turns"
const S_NOTES := "notes"
## Between a state and why.
const DASH := " — "
## A big view that stands the room's whole height, whatever it holds.
const TALL := "tall"
const PLACE_ART := 48
const S_CREW := "crew"
const S_PAINTING := "painting"
const S_IMPROVE := "improve"
const S_KIT := "kit"
const S_PARTY := "party"
const S_WHO := "who"
const S_CARRY := "carry"
const S_CROP := "crop"
const S_PLACES := "places"
const S_KEEP := "keep"
const S_ORDER_PRIORITY := "order_priority"
const S_EATS := "eats"
const S_GOODS := "goods"
const S_COLUMN := "column"
const S_FACTS := "facts"
const S_RUN_BY := "run_by"
const S_HANDS := "hands"
const PEN_PAYS_NOTHING := "Pen would pay nothing"
## The split bar of all hands: its height, the gap between parts, and each part's shade in the split's order.
const SPLIT_BAR_HEIGHT := 14.0
const SPLIT_GAP := 2.0
const SPLIT_SHADES: Array[float] = [1.0, 0.75, 0.55, 0.38, 0.18]
const OP_RUN_BY := "run_by"
const SIDE := "side"

# ---- words ------------------------------------------------------------------
const HANDS := "Hands"
const STAND := "Take"
const LEFT := "Left"
const KIT := "Kit"
const PRIORITY := "Priority"
const IMPROVE := "Improve"
const PARTY := "The party"
const WHO := "Who"
## The band pick's heading, by what the job is.
const WHICH_BAND := "Which band %s"
const DOES_HUNT := "hunts"
const DOES_GATHER := "gathers"
const DOES_CUT := "cuts"
const DOES_DIG := "digs"
const DOES_BUILD := "builds"
const DOES_KEEP := "keeps it"
## Herders keep their herd; `Which band keeps them`.
const DOES_KEEP_THEM := "keeps them"
## A verb after `N go, and`, where dropping the final `s` does not give it.
const DOES_PLURAL := {DOES_KEEP_THEM: "keep them"}
## Why nobody would go.
const TOO_FEW := "Nobody goes. %s leaves %s standing, and only %s are here."
const TOO_FEW_ONE := "Nobody goes. %s leaves %s standing, and only %s is here."
const TAKE_PRESS := "Take %s"
const NOBODY_ARMED := "Nobody goes. Nobody here has a weapon that can hurt it."
const NOBODY_WOULD_COME := "Nobody would come."
const AT_MOST := "at most"
const EVERYTHING := "Everything"
const BEST := "Best"
const LEARNING := "Gently"
## The three settings by `SourceForecast.FLOOR_PRESETS` name, in the order they are offered.
const FLOOR_WORDS := {"strip": EVERYTHING, "peak": BEST, "learn": LEARNING}
const NOW := "now %d%%"
const LEAVE_PERCENT := "%d%%"
const STOCK_OF := "of %s"
const IN_REACH := "%s in reach"
const EQUIPPED := "of %d equipped"
const NO_KIT := "No kit"
const OF_ITEMS := "%d of %d %s"
const START := "Start"
## Why a job cannot be started with the chosen band.
const NOBODY_FREE := "nobody free"
const STOP := "Stop"
const CREW_YOURSELF := "Crew it yourself"
const LET_LEADER := "Let %s"
const YOU_SEND := "you send them"
const LEADER_SENDS := "%s them"
const HAND_IT := "Hand it to %s"
const BUILD := "Build"
const CANCEL := "Cancel"
const NOW_WORD := "now"
const DEFAULT_KIT := "The usual kit here."
const SETTLES := "%s %s a turn once it settles."
const DONE_WORD := "done"
const NEEDS_HANDS := HudWorkVocab.WHY_NOBODY_WORKS
## The word `HudSelectionVocab.RUNG_STALLED_FORMAT` opens a stalled rung with.
const STALLED := "Stalled"
## The mark a countdown opens with, which a job says as `about`.
const ESTIMATE_GLYPH := "≈"
const NO_NEXT := "nothing further"
const PRIORITY_ORDER := ["low", "normal", "high"]
const NEXT_TURNS := 20
const NEXT_TITLE := "Next %d turns"
const NEXT_ONE := "Next turn"
## A new posting past the reach is still walking out next turn, so its rate is titled by when it holds.
const ONCE_RUNNING := "Once running"
const NEXT_SUM := "+%s %s"
## Past the band's reach the turns count what is cut at the working, and Hands what reaches home.
const NEXT_SUM_CUT_THERE := "+%s %s cut there"
const NEXT_AXIS := "next"
const GROWS := "grows %s %s a turn at best"
const TAKE := "+%s %s"
const TAKE_FIGURE := "+%s"
## A good too small for two decimals, a crew that brings nothing, and the end of a rate.
const HERD_UNDER := "under 0.01 %s"
const NOTHING_YET := "nothing yet"
const A_TURN := "a turn"
const PER_TURN := "/turn"
## A rung's price `250 work · 1.5/turn upkeep` reads `250 work, then 1.5 a turn` in a job.
const UPKEEP_TAIL := "/turn upkeep"
const PRICE_JOIN := " · "
const THEN_JOIN := ", then "
const THEN := "then %s"
const ABOUT := "about "
const ABOUT_GLYPH := "≈"
## Dropped from a kit's name under the Kit column's own title.
const KIT_SUFFIX := " kit"
## A rate home too small to print, and none at all.
const UNDER_TAKE := "under 0.1 %s"
const NONE_HOME := "none reaches home"
const LEADER_KEEPS := "%s %s"
const FAR := "%s away"
const FIRST_LOAD_IN := "first load in %s"
const TOO_FAR := "too far for these hands to bring any home"
## The preview of a new job's hands, and where they come from.
const TAKES_IDLE := "Takes %s."
const IDLE_ONE := "1 idle hand"
const IDLE_MANY := "%d idle hands"
const TAKES_FROM := "%s."
## Under `From` where nobody is free: `takes 3 from wood`.
const TAKES_SHORT := "takes %s"
const TAKES_ONE_HAND := "Takes 1 hand from %s"
const TAKES_HANDS := "Takes %d hands from %s"
const TAKES_JOIN := "; "
const LOSS_HUNT := "a hunt"
const LOSS_HARVEST := "harvest"
const WAY_FROM_CAMP := ", %s %s"
## The ground step's own limit on Leave standing, under the step's name.
const LIMIT := "%s stops at %d%%"
const AWAY := "%s hexes"
const ONE_AWAY := "1 hex"
## Sorts a place whose distance is unknown last.
const FAR_AWAY := 1 << 30
const PLURAL_SUFFIX := "s"
const IDLE_HANDS := "%d free"
const HERE := "here"

# ---- the hunt job -----------------------------------------------------------
const HERDERS := "Herders"
const FEED := "Feed"
const OUT := "out"
const WHEN_NEEDED := "hunts when needed"
const CANNOT_HURT := "cannot hurt it"
const MOVE_CAMP := "Move camp"
const CARRY_HOME := "Carry it home"
const LEAVE_IT := "Leave it"
const LEAVING := "leaving the kill"
const ONCE := "%s: %s"
## The figure at the hands chosen here, which the panel's own for the finished rung is not.
const WITH_THESE := "%s a turn with these hands"
const NEXT_SUM_FOOD := "+%s food"
const KEEPING_TAKES_ONE := "Keeping them takes 1 hand."
const KEEPING_TAKES := "Keeping them takes %d hands."
const ADD_HERDERS := "%s: add herders."
const DRIFTING_NOW := "Animals are drifting off"
## The job's own wording of the take's binding limit.
const LIMIT_CREW := "These %s bring down about %s %s a turn%s."
const LIMIT_ONE_EVERY := "These %s bring down about one %s every %d turns."
const LIMIT_BREEDS := "The herd breeds back about %s %s a turn."
const LIMIT_ROOM := "Only about %s %s stand above your floor — lower it, or let the herd grow."
const EXTEND_PEN := "Larger pen"
const RING_PROGRESS := "extending, %d%%"
const MAX_BUILDERS := "At most %d builders."
const DIES_OUT := "dies out"
const HERD_SUBJECT := "herd:"

# ---- the patch job ----------------------------------------------------------
const PATCH_SUBJECT := "patch:"
## The land panel's column for a hex's plants.
const LAND_FORAGE := "forage"
const NEW_PLACE := "New %s"
const CROP := "Crop"
## What a crop gives against gathering the same ground wild.
const CROP_AGAINST_WILD := "%s, %.1f times as much as gathering it wild"
const CARRY := "Carry home"
const ONLY_PLANT := "only %s"
const SOME_PLANTS := "%d of %d plants"
const SHARE := "%d%%"
const PLANT_OFF := "off"
const PLANT_NOTHING := "gives nothing"
## A new farm's hands: the crew is set by the work once it starts.
const HANDS_LATER := "set once it starts"
const LAST_PLANT := "One plant stays on."
const CANNOT_SOW := "cannot be sown here"
const CANNOT_TEND := "cannot be tended here"
const SIM_PICKS_NAMED := "takes %s"
const ADD_HANDS_LOSS := "%s: add hands."
const TOOLS_LOSS := "%s: %s"
const SLIPPING_NOW := "This ground is slipping"
const CROP_SHARE_WIDTH := 56.0
const CROP_PRICE_WIDTH := 120.0

# ---- a store, a rack, a monument --------------------------------------------
const TILE_SUBJECT := "tile:"
const HOLDS := "Holds"
const OF_FOOD := "of %s food"
const IT_NEEDS := "of %d it needs"
const NEEDS := "Needs"
const KEPT_BY := "Kept by"
const CHANGE := "Change"
const GOODS := "Goods"
const LOOKS_AFTER := "%s looks after it"
const UNKEPT := "%s's, nobody looks after it"
## Before a band listed under its tribe.
const MEMBER_INDENT := "  "
const NOBODY_OLD_ENOUGH := "Nobody is old enough to work."
## A goods row's goal: stepped by the player, or only read where the tribe has no leader.
const GOAL_STEPPER := "stepper"
const GOAL_TEXT := "text"
const GOODS_ROW := 44.0
const GOODS_NAME_WIDTH := 180.0
const GOODS_BAR_WIDTH := 130.0
const GOODS_COUNT_WIDTH := 56.0
const GOODS_GOAL_WIDTH := 56.0
const GOODS_CLEAR_WIDTH := 52.0
const GOODS_DIM_ALPHA := 0.45

# ---- a road ------------------------------------------------------------------
const ROAD_SUBJECT := "road:"
const ROAD_SUBJECT_KEY := "road:%d,%d:%d"
const NEW_ROAD := "New road"
const STOP_KEEPING := "Stop keeping it"
const STOP_BUILDING := "Stop building"
## Hands this place lent to a hunt.
const LENT := "%d hands out hunting, back after the kill"
const KEEPS_IT := "%s keeps it"
const NOBODY_KEEPS := "nobody keeps it"
const BEING_BUILT := "being built"
## The picked band's column, where another band keeps the road.
const BUILDING := "building"
const NOBODY_BUILDING := "nobody is building"
const TO_KEEP := "to keep it"
## How `ROAD_UPKEEP_TIP_FORMAT` opens its count of hands.
const HANDS_COUNT := "%d hand"
const TO_KEEP_COUNT := "%d to keep it"
const CONDITION := "Condition"
const ROAD_SHORT := "Short"
const REVERTS := "Reverts"
const REVERTS_NOW := "now"
const REVERTS_NEXT := "next turn"
const REVERTS_IN := "in %d turns"
const SHORT_OF := "short %s"
const ONE_HAND := "1 hand"
const MANY_HANDS := "%d hands"
const SHORT_GOOD := "%s %s"
const ROAD_STORE_SHORT := "the store is short"
const GRADE_AGAIN := "Grade it again to take it on."
const CLAUSE_JOIN := ", "

# ---- a whole kind of work ---------------------------------------------------
const KIND_SUBJECT := "kind:"
const STONE := "stone"
const WOOD := "wood"
const HIDE := "hide"
const BONE := "bone"
const CREW_ALL_YOURSELF := "Crew it all yourself"
const KEEP := "Keep in store"
const PLACES := "Places"
const SEE_ALL := "See all"
const PLACES_WORKED := "%d worked"
## The big view's Places heading, with the count the panel gives.
const PLACES_TITLE := "%s · %d"
const NO_PLACES := "No %s places near camp."
## Rows shown before the idle places fold behind a link.
const PLACES_SHOWN := 8
const PLACES_MORE := "%d more, nobody there"
const PLACES_FEWER := "Show fewer"
const HAS := "has %s"
## Food and fodder in store, in turns of what is eaten with nothing coming in.
const HAS_EATING := "has %s of eating"
## The fall of a food or fodder store a turn: the fall, what comes in, what is eaten.
const LAND_GIVES_TOO_LITTLE := "The land gives too little."
const STORE_FALLS := "%s in store falls %s a turn: %s in, %s eaten."
const NOT_SET := "not set"
const FULL_IN := "full in %s"
const YOURS := "yours"
const HEAD_HANDS := "hands"
const HEAD_LEFT := "leave"
const SHOW_ON_MAP := "Show on map"
const ALSO_BRINGS := "Also brings in %s a turn."
const GOOD_PLUS := "%s +%.1f"
const AND := " and "
const PEN_KEY := "The filled part is what each herd's range covers; the rest is fodder."
const KIND_HANDS_WIDTH := 300.0
## Room past the goal's mark on its bar.
const BAR_HEADROOM := 1.15
const KIND_RUNG_WIDTH := 100.0
const KIND_HANDS_CELL := 48.0
const KIND_LEFT_CELL := 112.0
const KIND_TAKE_CELL := 60.0

# ---- the chart --------------------------------------------------------------
const CHART_SIZE := Vector2(600, 290)
const CHART_LABEL_ROW := 26.0
const CHART_TOP_BASELINE := 18.0
const CHART_FOOT_GAP := 5.0
const CHART_OVERHANG := 8.0
## The tallest the hump stands of the plot.
const CHART_HUMP := 0.92
const CHART_STEPS := 60
const CHART_AREA_ALPHA := 0.14
const CHART_CURVE_WIDTH := 2.0
const CHART_FLOOR_WIDTH := 4.0
const CHART_DOT := 6.0
const CHART_LIMIT_GAP := 8.0
const CHART_ZONE_ALPHA := 0.22
const CHART_NOW := "now"

# ---- the big view -----------------------------------------------------------
const COLUMN_WIDTH := 600.0
const COLUMN_GAP := 64.0
## Two columns give up width down to this, and close the gap and margin, before they stack.
const COLUMN_MIN_WIDTH := 480.0
const COLUMN_SMALL_GAP := 36.0
const PAD_TOP := 22.0
## Under what a big view holds, the pager's row, and the px two heights may differ by and still fit.
const PAD_FOOT := 18.0
const PAGER_HEIGHT := 40.0
const PAGE_SLACK := 1.0
const SCROLL_GUTTER := 14.0
const PAD_SIDE := 56.0
const PAD_SMALL_SIDE := 24.0
const HEADING_FONT := 48
const HEADING_ROW := 66.0
## `Tending needs 2 hands, 1 there now`.
const TENDING_THERE := "Tending needs %s, %d there now"
## The hands a site's tending asks for, in a row's `tending`.
const TENDING_NEEDED := "now"
const SECTION_GAP := 22.0
## The gap between sections where closing it spares a page.
const SECTION_GAP_CLOSE := 12.0
## The room left under a big view's heading, about a line of its words.
const UNDER_HEADING := 24.0
## The room a heading said again at the top of a later page takes.
const CONTINUED_HEIGHT := 44.0
const TITLE_FONT := 28
const ROW_GAP := 8
const BARS_HEIGHT := 150.0
const BAR_GAP := 3.0
const BAR_LABEL_ROW := 22.0
const PAINTING_HEIGHT := 190.0
const LEFT_BAR_HEIGHT := 44.0
const IMPROVE_ROW := 52.0
const IMPROVE_NAME_WIDTH := 158.0
const IMPROVE_PAYS_WIDTH := 150.0
const KIT_ROW := 52.0
const KIT_NAME_WIDTH := 188.0
## Between one kit's items and the next kit's.
const KIT_GAP := 26
const WHO_CELL_WIDTH := 104.0
const ITEM_WIDTH := 144.0
const ITEM_BAR_HEIGHT := 7.0
const DOT := 7.0
## Panel column widths, as the boards space them.
const PANEL_WIDTHS := {"hands": 228.0, "stand": 268.0, "kit": 196.0, "priority": 196.0, "improve": 196.0, "crop": 196.0,
	"keep": 260.0, "places": 150.0,
	"holds": 268.0, "needs": 300.0, "keeper": 228.0, "who": 228.0, "condition": 228.0}
## Wide enough for `Wild Tubers` between its arrows.
const NEW_FARM_CROP_WIDTH := 240.0
const NEW_FARM_CROP_MIN_WIDTH := 224.0
## A herd's rung names are long, and their cost stands beside them.
const HERD_IMPROVE_WIDTH := 290.0
## …and what a column's own controls need, below which the next column goes to the next page.
const PANEL_MIN_WIDTHS := {"hands": 208.0, "stand": 208.0, "kit": 176.0, "crop": 176.0, "keep": 208.0, "needs": 208.0}

# ---- the big view of the picked thing ----------------------------------------
const ABOUT_SUBJECT := "about"
## A section's own key, where a view holds several of one kind.
const ID := "id"
const SECTION_ABOUT := "about_facts"
const SECTION_HERE := "here"
const SECTION_PLANTS := "plants"
const SECTION_UNITS := "force_units"
const ABOUT_COLUMN_ID := "column:%s"
const ABOUT_TITLES := {"land": "The ground", "remembered": "The ground", "unexplored": "The ground",
	"herd": "The herd", "band": "The band", "foreign": "The band", "party": "The party",
	"own_army": "The army", "rival_army": "The army", "force": "The army", "battle": "The battle"}
const ABOUT_HERE := "Here"
const ABOUT_PLANTS := "What grows here"
const ABOUT_UNITS := "Units"
const ABOUT_PICKED := "picked"
const ABOUT_CLIMATE := "Climate"
const ABOUT_MISSION := "Mission"
const ABOUT_SIGHT := "Seen"
const ABOUT_SIGHT_LAST := "earlier, not now"
const ABOUT_LAND_WORDS := "How good to live on"
const ABOUT_TAGS := "Features"
const ABOUT_SITE := "Place"
const ABOUT_PEOPLE := "People"
const ABOUT_NOW := "Doing"
const ABOUT_STRENGTH := "Strength"
const ABOUT_SOLDIERS := "Soldiers"
const ABOUT_READINESS := "Readiness"
const ABOUT_ORDERS := "Their orders"
const ORDERS_UNREAD := "send recon to learn them"
const ABOUT_READ := "%s, read turn %d"
const ABOUT_SHARE := "%d%%"
const ABOUT_SHARE_TAGS := "%s\n%s"
const ABOUT_STOCK := "%d standing"
const ABOUT_CROP := "your crop"
const ABOUT_METER := "%d%%"
const ABOUT_METER_CELLS := "[▰▱]+"
const ABOUT_METER_FULL := "▰"
const ABOUT_BBCODE := "\\[/?[a-z_]+[^\\]]*\\]"
## Marks a line wears that the new look never draws.
const ABOUT_GLYPHS: Array[String] = [
	"⚠ ", "⚠", "🐄 ", "🐄", "⚑ ", "⚑", "♻ ", "♻", "🌱 ", "🌱", "🌾 ", "🌾", "▦ ", "▦", "◎ ", "◎", "▲ ", "▲",
	"▼ ", "▼", "🪓 ", "🪓", "🌲 ", "🌲", "⛏ ", "⛏", "▪ ", "▪"]
## A value this short says too little to be matched against a column's words.
const ABOUT_SHORT := 3
const ABOUT_PARTS := " · "
## `tiles` as the new look says it.
const ABOUT_HEXES := {"tiles": "hexes", "Tiles": "Hexes", " tile": " hex", " / ": " of ", "\u00a0/\u00a0": " of "}
const ABOUT_JOIN := ", "
const ABOUT_BAND_WORDS := "%d people"
const ABOUT_ARMY_WORDS := "%s soldiers"
const ABOUT_HERD_WORDS := "%s head"
const ABOUT_BATTLE_WORDS := "battle"
const ABOUT_LAND := "the land"
## Row keys the panel's columns already say; every other line of the card shows.
const ABOUT_HERD_SAID: Array[String] = ["Herd"]
const ABOUT_HARMLESS := "none"
const ABOUT_COUNT_WORDS := "%s, %s"
const ABOUT_RECON := "Recon"
const ABOUT_ATTACK := "Attack"
const ABOUT_LEADER := "Leads"
const ABOUT_UNKNOWN := "unknown"
const ABOUT_CHIPS := {"sight": ABOUT_SIGHT, "habitability": ABOUT_LAND_WORDS, "climate": ABOUT_CLIMATE,
	"tags": ABOUT_TAGS, "site": ABOUT_SITE}

# ---- the small panel's pictures ------------------------------------------------
const FROM := "From"
const FREE := "%d free"
## Where a band of unknown distance, and a tribe, stand in `From`'s order.
const FROM_UNKNOWN_RANK := 100000
const FROM_TRIBE_RANK := 200000
const RUN_BY_ID := "run_by"
const RUN_BY := "Run by"
const RUN_BY_YOU := "You"
const RUN_BY_PLACES := "Take a place back from its own job."
const TAKE_LABEL := "Take"
const GROWS_LABEL := "Grows"
const LEAVES := "Leaves %d%%"
const LEAVES_STANDING := "leaves %s standing"
const GENTLY_TEACHES := "People learn faster."
const NEXT_LABEL := "Next"
const AT_WORK := "at work"
const WILL_GO := "will go"
const CAME := "came"
const OF_WANTED := "%d of %d"
const TURN_WORD := "turn"
const YIELD_NONE_HOME := "%s gets home"

# The parts row, in canvas px. Every picture stands on one line, `PART_FEET_LIFT` above the screen's foot.
## How tall each kind of picture stands; a person's own factor is `HudObjectVocab.height_factor`.
const PART_ART_HEIGHT := 122.0
const PART_GOODS_HEIGHT := 88.0
const PART_NEXT_HEIGHT := 92.0
## The people's heights a row tries in turn, as shares of `PART_ART_HEIGHT` (104 px and 84 px).
const PART_SCALES: Array[float] = [1.0, 104.0 / PART_ART_HEIGHT, 84.0 / PART_ART_HEIGHT]
const PART_FEET_LIFT := 30.0
const PARTS_TOP := V.CONTENT_TEXT_TOP + ScreenLayout.JOB_TEXT_HEIGHT - PART_FEET_LIFT - PART_ART_HEIGHT
const PARTS_HEIGHT := 142.0
## Where the row is too narrow for both spins side by side, `Take` stands over `From`, each one line with
## its label beside it.
const STACKED_TAKE_TOP := 24.0
## A thing's ladder spinner in the small row, from the row's top.
const RUNG_PART_TOP := 22.0
## A ladder's part with a line under its press stands higher, and the line laps the press's own air.
const RUNG_PART_TOP_SAYING := 4.0
const RUNG_SAYS_LAP := 8.0
## The spinner's width in the small row, so a longer reason on its press moves nothing.
const RUNG_PART_WIDTH := 180.0
const STACKED_FROM_TOP := 72.0
const PARTS_GAP := 36.0
## The parts stand this close before a picture shrinks or a part leaves.
const PARTS_GAP_MIN := 20.0
## A band's name trimmed for room keeps at least this much, and ends in this.
const NAME_LEAST_WIDTH := 60.0
const TRIMMED := "…"
## The words beside a part's picture: their gap from it, the figure's top and the drop to the word under it.
const PART_BESIDE_GAP := 14.0
const BESIDE_TOP := 36.0
const BESIDE_FIGURE := 44.0
const PART_LINE := 30.0
const PART_FIGURE_SIZE := 40
const PART_WORD_SIZE := 24
const PART_NAME_SIZE := 28
const PART_LABEL_SIZE := 22
const CREW_ART_MOST := 112.0
const CREW_OVERLAP := 24.0
## A spin's label and the row of its value, level with the figure and the word beside a picture.
const SPIN_LABEL_TOP := 42.0
const SPIN_ROW_TOP := 74.0
const SPIN_VALUE_SIZE := 30
## The most room a spin keeps beyond its word so its arrows hold still while stepping, in px.
## A fact with no picture stands its figure a little over the spins' row.
const WORDS_FIGURE_LIFT := 6.0
## The widest goal a `Keep` can be stepped to, for the room its arrows keep.
const KEEP_WIDEST := "000"
const NEXT_BUILDING := "Building"
const PART_WARN_SIZE := 18
const GO_SIZE := 36
const GO_SIZE_SMALL := 30
const GO_MIN_WIDTH := 150.0
const GO_MIN_WIDTH_SMALL := 120.0
const GO_HEIGHT := 72.0
const GO_HEIGHT_SMALL := 60.0
## The button ends this far above the parts row's feet.
const GO_LIFT := 10.0
const GO_PAD := 24.0
const GO_STRAW := Color("e3cfa0")
const GO_INK := Color("2a1d10")
const GO_DISABLED_ALPHA := 0.4
## Page one of a source's big view.
const SETTLES_SHORT := "%s once it settles"
const LEAVE_TITLE := "Leave standing"
const TAKE_OWN := "Your own"
const FRONT_GAP := 26.0
## The bar under a store's holding, and the height of each good it holds.
const FRONT_BAR_WIDTH := 260.0
const FRONT_HELD_ART := 64.0
const FRONT_WARN_WIDTH := 240.0
## The crew cap on page one where it is not set.
const ANY_MAX := "any"
## The ladder's rungs as pictures.
const RUNG_ART := 96.0
const RUNG_NARROWEST := 110.0
const RUNG_WIDEST := 180.0
const RUNG_DIM_ALPHA := 0.4
const PLANT_ART := 56.0
## The big view of what is picked: each thing by its picture.
const ABOUT_ART := 96.0
const ABOUT_HERE_ART := 56.0
const ABOUT_PLANT_ART := 96.0
const ABOUT_PLANT_WIDTH := 140.0
const ABOUT_TURNS := "\\d+ turns?"
const ABOUT_AND_TURNS := ", %s"
const ABOUT_JOIN_DOT := " · "
## The words beside the crew: the count, its split and the most of it.
## The number and its words on page one; every line's pictures start after it.
const GOT_SLOT := 260.0
const FRONT_AT_MOST := "At most"
const GOODS_ART := 40.0
const FRONT_BESIDE := 22.0
const FRONT_CREW_ART := 170.0
const FRONT_GOOD_ART := 104.0
const FRONT_KIT_ART := 88.0
const FRONT_FIGURE_FONT := 46
## The room kept for a reason and its press under the control it is about.
const REASON_TALL := 76.0
## A reason with no press is one line.
const REASON_LINE_TALL := 30.0
## A room shorter than this (a band dock at the top or bottom takes it) draws page one compact.
const SHORT_ROOM := 900.0
## The pictures of what is got, where page one is compact.
const COMPACT_CREW_ART := 80.0
const COMPACT_GOOD_ART := 56.0
const COMPACT_KIT_ART := 64.0
## Narrow enough that the cap stands on Take's line.
const COMPACT_FIRST_WIDTH := 330.0
## The height of every spin's value line, so neighbouring spins share it.
const SPIN_TALL := 44.0
## The first column of what is set, which holds the widest kit with its picture.
const SET_FIRST_WIDTH := 390.0
## The foot: the pager, why the button is dim, and the button.
const FOOT_HEIGHT := 92.0
const FOOT_GO := Vector2(200, 72)
const FOOT_GO_FONT := 32
const FOOT_REASON_WIDTH := 520.0
## Clear space between the foot's reason and `From`.
const FOOT_WHY_GAP := 32.0
## Said of ground nobody gathers on that a crop can be planted in.
const FARM_ONLY := "Nobody can forage here. It can be farmed."
const STOCK_STANDING := "%s of %s standing"
const STOCK_HERE := "%s of %s here"
const GO_REASON_WIDTH := 300.0
const GO_REASON_WIDTH_SMALL := 220.0
## Less free room than this beside the button and its reason stands over it.
const GO_REASON_LEAST := 150.0
## Room an opening's height keeps over what it first holds, for a line a press may add.
const HELD_SLACK := 60.0
## The widest a crew's figure and a yield's may come to, which a slot is measured for.
const FIGURE_WIDEST := "000"
## The widest the pager's words read.
const PAGE_WIDEST := "88 of 88"
const YIELD_FIGURE_WIDEST := "+00.0"

# ---- the buildings panel ----------------------------------------------------------
## The subject of a panel with nothing of its own open: a picked building this hex refuses.
const BUILDINGS_SUBJECT := "buildings:"
const SIDE_STANDING := "standing"
const SIDE_BUILD := "build"
const SIDE_WORDS := {SIDE_STANDING: "Standing", SIDE_BUILD: "Build"}
const N_BUILDINGS := "%d buildings"
const ONE_BUILDING := "1 building"
const NEXT_WORD := "Next"
const IMPROVE_GO := "Improve"
## What a rung already ordered says at its shut press, and the word that takes the order back.
const ORDERED_BUILT := "Being built"
const ORDERED_BUILT_TURNS := "Being built, %s"
## Said by a build's press on a source nobody works, where the order starts the work there too.
const STARTS_TOO := "%d go, and %s here too"
const STARTS_TOO_ONE := "1 goes, and %s here too"
const LOOKS_AFTER_ONE := "%d looks after it"
const LOOK_AFTER_MANY := "%d look after it"
const IDLE_COUNT := "%d idle"
## The panel's height, cut to the room.
const BUILDINGS_HEIGHT := 700.0
const DETAIL_WIDTH := 340.0
const DETAIL_SHARE := 0.42
const GRID_COLUMNS := 4
## This many or fewer stand larger.
const GRID_FEW := 3
const CELL := Vector2(172, 158)
const CELL_ART := 92.0
const CELL_FEW := Vector2(220, 210)
const CELL_FEW_ART := 130.0
const CHOSEN_LINE := 3.0
const DETAIL_ART := 150.0
const DETAIL_ART_LEAST := 64.0
## What the detail's words and presses take under its picture.
const DETAIL_REST := 330.0
const DETAIL_GAP := 12.0
const DETAIL_PERSON_ART := 96.0
const DETAIL_SMALL_ART := 66.0
const REFUSED_ALPHA := 0.4
