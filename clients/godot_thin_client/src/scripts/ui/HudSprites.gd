extends RefCounted
class_name HudSprites

## Bundled PNG art for HUD MARKS — the sprite half of the text glyphs the HUD's own chrome wears:
## the knowledge screen's launcher (`HudKnowledgeVocab.LAUNCH_MARK`), the four ACTIVITY marks the work
## board's filter chips and the roster's rows wear (`HudWorkVocab` / `HudSelectionVocab`), the mission
## grid's launch faces and the kit picker's (`HudComposeVocab`), and the turn orb's attention rows and
## the PEOPLE composition key (`TurnOrb` / `HudWorkVocab`).
##
## HOW THIS FAMILY DIFFERS from the map-marker families (`FaunaSprites`/`SiteSprites`/
## `WonderSprites`/`StageSprites`): those draw over the MAP, at marker size, in whatever colours the
## terrain happens to be under them. These are drawn on the dark HUD panel — `HudStyle.PANEL_SOLID`
## — at 13-24px, on an icon button's face or in a popover row. That is the `crops/` situation, not
## the map's, so the art takes the `crops/` sub-style (no outline, front-on, pale fill on near-black)
## and `assets/icons/icon_prompts.txt` documents it per DIRECTORY: everything in `hud/` takes it.
##
## **THE TABLE CARRIES ALL THE MARKS `assets/icons/hud/` CALL SITES NAME** (plus `orders_tab` and `city_stage`, art from other families under its full path) — the `cairn` of issue #581,
## the twelve wired by issue #249: `forage` / `hunt` / `scout` / `warrior` (activities and kit
## faces), `trade` (band verbs, which are also the party MISSION marks the Parties rows and the selection card's party rows draw, with `station` the stationed party's and `envoy` the envoy's),  `workers` (turn-orb rows, and the tile card's door rows at 16px, `DetailFormat.door_mark`) / `starving` (turn-orb rows), `children` /
## `working_age` / `elders` (the PEOPLE key) and `kit_fallback`; and `move` / `split`, which close
## the band verb row of issue #529; and `gathering` (the turn orb's `gathering_held` row, issue #698); and `storage_pit` / `monument`, the tile branches' built rungs (the Work tab's tile row icon and its ladder chip, issue #709); and `road` (the Work tab's road rows, the road inspector's head and the road crew line); and `follow` (the hunt row's Move camp with the herd toggle and the band token's migration badge); and `food` / `wood` / `stone` (the Work tab's order lines, `HudOrdersVocab.ORDER_MARKS`); and `hide` / `bone` / `fibre` (its Also coming in lines, `HudOrdersVocab.BY_PRODUCT_MARKS`); and `trap` (the outfitting card's Trapping kit row, `HudLoadoutVocab.KIT_MARKS`); and the seven improvement-ladder VERBS `cultivate` / `sow` / `tame` / `corral` / `fell` / `coppice` / `quarry` (the mark id is the verb itself, asked through `for_policy`). It held the cairn alone while the
## rest had no call site, because a path nothing loads is dead data rather than coverage; giving
## them call sites is what let them in. `broken` and `pursue` are the battle panel's two group marks (`BattlePanel`), with `✕` and `»` as their fallbacks.
##
## **THREE HOST MECHANISMS, and a mark is written for whichever it lands on.** `Button.icon` carries
## the work board's filter chips, the kit picker's `OptionButton` face and the mission-launch
## buttons; `HudWidgets.build_marker_icon` builds a `TextureRect` for the subject list's trailing
## activity mark, the turn orb's attention rows and the PEOPLE composition key. Same files, same
## sub-style, either way.
##
## **THE MARK ID IS THE ACTIVITY, NOT THE SURFACE, and that is why `hunt` is one entry rather than
## two.** It replaces `FoodIcons.HUNT` (the work board's filter chip) and the roster's activity glyph
## alike — they meant the same thing and differed only in where they drew, so the migration was the
## moment to collapse them onto one file. A second id per surface would let the two drift back apart,
## which is the whole failure this family exists to prevent.
##
## Static-only by design (same reasoning as `FoodIcons`): a pure lookup with no node state.

## Mark id → bundled texture path.
const SPRITE_DIR := "res://assets/icons/hud/"
const SPRITE_PATHS := {
	"cairn": SPRITE_DIR + "cairn.png",
	"chief": SPRITE_DIR + "chief.png",
	"bench": SPRITE_DIR + "bench.png",
	"crafter": SPRITE_DIR + "crafter.png",
	"storage_pit": SPRITE_DIR + "storage_pit.png",
	"storehouse": SPRITE_DIR + "storehouse.png",
	"monument": SPRITE_DIR + "monument.png",
	"writing": SPRITE_DIR + "writing.png",
	"forage": SPRITE_DIR + "forage.png",
	"hunt": SPRITE_DIR + "hunt.png",
	"trap": SPRITE_DIR + "trap.png",
	"scout": SPRITE_DIR + "scout.png",
	"warrior": SPRITE_DIR + "warrior.png",
	"trade": SPRITE_DIR + "trade.png",
	"station": SPRITE_DIR + "station.png",
	"envoy": SPRITE_DIR + "envoy.png",
	"spears": SPRITE_DIR + "spears.png",
	"leave": SPRITE_DIR + "leave.png",
	"accept": SPRITE_DIR + "accept.png",
	"refuse": SPRITE_DIR + "refuse.png",
	"raze": SPRITE_DIR + "raze.png",
	"take": SPRITE_DIR + "take.png",
	"back": SPRITE_DIR + "back.png",
	"road": SPRITE_DIR + "road.png",
	"follow": SPRITE_DIR + "follow.png",
	"food": SPRITE_DIR + "food.png",
	"timber": SPRITE_DIR + "timber.png",
	"wood": SPRITE_DIR + "wood.png",
	"stone": SPRITE_DIR + "stone.png",
	"hide": SPRITE_DIR + "hide.png",
	"bone": SPRITE_DIR + "bone.png",
	"fibre": SPRITE_DIR + "fibre.png",
	"move": SPRITE_DIR + "move.png",
	"split": SPRITE_DIR + "split.png",
	"workers": SPRITE_DIR + "workers.png",
	"gathering": SPRITE_DIR + "gathering.png",
	"starving": SPRITE_DIR + "starving.png",
	"children": SPRITE_DIR + "children.png",
	"working_age": SPRITE_DIR + "working_age.png",
	"elders": SPRITE_DIR + "elders.png",
	"kit_fallback": SPRITE_DIR + "kit_fallback.png",
	"cultivate": SPRITE_DIR + "cultivate.png",
	"sow": SPRITE_DIR + "sow.png",
	"tame": SPRITE_DIR + "tame.png",
	"corral": SPRITE_DIR + "corral.png",
	"fell": SPRITE_DIR + "fell.png",
	"coppice": SPRITE_DIR + "coppice.png",
	"quarry": SPRITE_DIR + "quarry.png",
	"broken": SPRITE_DIR + "broken.png",
	"pursue": SPRITE_DIR + "pursue.png",
	"march": SPRITE_DIR + "march.png",
	"recall": SPRITE_DIR + "recall.png",
	"muster": SPRITE_DIR + "muster.png",
	"strike_hard": SPRITE_DIR + "strike_hard.png",
	"wear_down": SPRITE_DIR + "wear_down.png",
	# The repair chip's mallet (a finished rung that slipped), `HudWorkVocab.WORK_ROW_REPAIR_MARK`.
	"stone_dressing": SPRITE_DIR + "stone_dressing.png",
	"defend": SPRITE_DIR + "defend.png",
	"let_go": SPRITE_DIR + "let_go.png",
	"equipment": SPRITE_DIR + "equipment.png",
	"granary": SPRITE_DIR + "granary.png",
	"garrison": SPRITE_DIR + "garrison.png",
	"map": SPRITE_DIR + "map.png",
	"order_of_battle": SPRITE_DIR + "order_of_battle.png",
	# Not in `hud/`: the Orders tab wears the shared flag symbol, so this entry carries its full path.
	"orders_tab": "res://assets/icons/symbols/flag.png",
	# The city page's tab: the city settlement stage's art.
	"city_stage": StageSprites.SPRITE_DIR + "city.png",
}

## Bundled sprite for a HUD mark, or `null` when the key is unknown — the caller then falls back to
## its vocabulary's text glyph (`HudKnowledgeVocab.LAUNCH_GLYPH` for the cairn), which is the same
## contract every other art family has with its emoji.
##
## Takes `IconSprites.texture_for`'s DEFAULT `warn: true`: this family's coverage is complete for
## what it declares — all the `hud/` keys above have a committed, imported PNG behind them — so a
## failed load is a DEFECT and must surface. (Contrast `FloraSprites`, the one family that passes
## `false` because a species without art is its expected state.)
static func for_mark(mark_id: String) -> Texture2D:
	if mark_id == "" or not SPRITE_PATHS.has(mark_id):
		return null
	return IconSprites.texture_for(String(SPRITE_PATHS[mark_id]))

## **A MARK THAT MAY NOT BE DRAWN YET**: the texture at `SPRITE_DIR/<mark_id>.png` when that file exists,
## `null` otherwise, with NO warning. `for_mark` is the contract for a mark the table ships (a missing
## file there is a defect and warns); this one is for surfaces that name art before it is made, so
## art arriving is a drop-in with no code edit. The caller falls back to its own letter or draws nothing.
## The GOODS marks (`clubs`, `loom`, `timber`, …) come this way, named by the good's own id: the Production
## overlay's rail asks for whatever good the sim lists, so a config-added good simply has no art yet.
static func for_mark_optional(mark_id: String) -> Texture2D:
	if mark_id == "":
		return null
	return IconSprites.texture_for(SPRITE_DIR + mark_id + ".png", false)

## The sim's id of a good that is not the art's name: the larder's `provisions` is drawn with the `food` mark.
const GOOD_MARK_IDS := {"provisions": "food"}

## **A GOOD'S ART BY ITS SIM ID** (a trade's goods, a payment): the mark the id maps to, else the file named by the id,
## `null` where there is none yet (the caller draws `HudWidgets.good_mark`'s dot, never a hole). The one place the
## id-to-art mapping lives, so every surface that names goods draws the same mark.
static func for_good(good_id: String) -> Texture2D:
	return for_mark_optional(String(GOOD_MARK_IDS.get(good_id, good_id)))

## Bundled sprite for an improvement-ladder VERB (`cultivate` / `sow` / `tame` / `corral` / `fell` /
## `coppice` / `quarry`), or `null` for a verb with no mark (`raise`, `dig`, a config-added step) — the
## caller then draws `FoodIcons.for_policy`'s glyph. The ONE verb → art resolver: the mark id is the
## verb itself, so no call site keeps its own mapping. Normalised the way `FoodIcons.for_policy` is.
static func for_policy(verb: String) -> Texture2D:
	return for_mark(verb.strip_edges().to_lower())
