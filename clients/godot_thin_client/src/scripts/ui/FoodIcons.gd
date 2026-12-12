extends RefCounted
class_name FoodIcons

## Single source of truth for map-marker icons — food sources and fauna herds —
## shared by the selection panel's Harvest/Hunt button and the map's markers so a
## given module/species always reads the same. Food icons map to the ecosystem
## food modules in `core_sim/CLAUDE.md` (Coastal Littoral = shellfish, Savanna =
## grassland herds, Temperate Forest = nut groves, etc.); herd icons are picked by
## a species keyword in the herd label — the snapshot's `species` display name is
## embedded in the label (e.g. "Red Deer (game_deer_03)"), so wild game reads with
## the right animal glyph.
##
## The `riverine_delta` food module spans three terrains (Floodplain/AlluvialPlain/
## NavigableRiver → one module in `core_sim/src/food.rs`), so its site glyph is
## split by tile terrain in `for_site`: real open water (navigable_river) reads as
## 🐟 (fish), dry floodplain LAND (alluvial_plain/floodplain) reads as 🎋 (reeds).

const DEFAULT := "🌿"
const HUNT := "🦌"

# Migratory herd markers. Generic grazer by default (kept distinct from the HUNT
# deer); a species keyword in the herd label upgrades it to a specific animal.
const HERD_DEFAULT := "🦬"
const HERD_SPECIES := {
	"mammoth": "🦣",
	"aurochs": "🦬",
	"bison": "🦬",
	"buffalo": "🦬",
	"cattle": "🐂",
	"oxen": "🐂",
	"reindeer": "🦌",
	"caribou": "🦌",
	"deer": "🦌",
	"elk": "🦌",
	"gazelle": "🦌",
	"horse": "🐎",
	"boar": "🐗",
	"wolf": "🐺",
	"goat": "🐐",
	"ibex": "🐐",
	"sheep": "🐑",
	"seal": "🦭",
	"rabbit": "🐇",
	"fowl": "🐓",
	"grouse": "🐓",
	"hare": "🐇",
	"catfish": "🐟",
	# The two INVENTED species (no real animal, so no matching emoji exists either): a `steppe
	# runner` is a saiga-like open-country runner and a `marsh grazer` a wading antelope. Both had
	# NO keyword here at all until issue #439's audit, so `species_key_for` returned "" for them and
	# they drew `HERD_DEFAULT` — see `FaunaSprites` for why nothing caught it. Two-word keys because
	# the sole match must be the display name: "Steppe Runners" / "Marsh Grazers".
	"steppe runner": "🦌",
	"marsh grazer": "🐃",
}

# ---- THE ESCAPEMENT FLOOR'S GLYPHS --------------------------------------------------------------
# ONE glyph per FLOOR ZONE (`SourceForecast.FLOOR_ZONE_*`) — where the crew's floor sits relative to
# the food peak. It replaced a glyph per harvest STANCE, because there are no stances: a floor is a
# continuous number, so the only thing a single mark can say about it is which side of the peak it
# falls on, and that is exactly the thing worth saying.
#
# The five read as ONE AXIS — descending harvest pressure, left to right:
#   strip      the source is taken to nothing (a patch reseeds, a herd dies)
#   drawdown   below the peak: spending the source's future for calories now
#   peak       ON the food peak: the most calories, forever
#   learning   above the peak: buying ladder progress with calories
#   untouched  the floor is the whole stock — nothing is taken, and nothing is learned either
#
# THREE ARE INHERITED VERBATIM from the stance set they replace, and deliberately: ⇊ was Deplete's
# doubled-arrow PRESSURE mark, the skull (now ☠) was Eradicate's, ♻ was Sustain's renewable one — each already meant
# the thing its zone means, and the marks are legibility-proven at 12–13px. ⬆ carried Surplus and now
# reads as RAISING the floor (leave more standing), which is the opposite pressure; the rename is
# safe because nothing renders both vocabularies. ⊘ is new and is the only mark that had to be: "take
# nothing at all" had no stance and so had no glyph.
#
# All five are font SYMBOLS (covered by the bundled symbol fonts, `SymbolFonts`), so every one takes
# the label's ink — see the note below on why that matters (a text glyph inherits the label's colour
# and greys out with a disabled button; a colour emoji cannot be tinted).
const FLOOR_ZONE_ICONS := {
	"strip": "☠",
	"drawdown": "⇊",
	"peak": "♻",
	"learning": "⬆",
	"untouched": "⊘",
}

## Icon for a floor ZONE key ("" for an unknown zone, so callers render bare text). Every surface that
## marks a floor — the preset picker, the work row's mark column, the map's yield label — comes
## through here with `SourceForecast.floor_zone(floor)` in hand, so a floor reads identically wherever
## it appears. **The classification stays in `SourceForecast`, deliberately**: this module is a leaf
## the forecast layer already depends on, and taking a float here would point the dependency both
## ways.
static func for_floor_zone(zone: String) -> String:
	return String(FLOOR_ZONE_ICONS.get(zone.strip_edges().to_lower(), ""))

## The Corral rung's key, named because a THIRD consumer now reads its glyph off this table by key:
## the turn orb's `starving_pen` attention row (an unfed pen is a corral problem, so it wears the
## corral glyph). The picker/map look policies up by their snapshot string; the orb has no policy in
## hand, so it needs the constant.
## The mark a policy or rung verb with no entry in `POLICY_ICONS` wears.
const GENERIC_POLICY := "▪"
const POLICY_CORRAL := "corral"
# The four INVESTMENT rungs, one per rung-transition of the two ladders
# (docs/plan_intensification_ladder.md §2a):
#   plants:  wild --cultivate--> Tended Patch --sow--> Field
#   animals: wild --tame------> Pastoral herd --corral--> Pen
# Each verb wears the glyph of THE RUNG IT BUILDS (🌱 the crop Cultivate starts, 🐄 the livestock
# Corral pens), so `tame` and `sow` follow the same rule: ▦ = the plotted Field that Sow places (and
# it reads as laid-out ground — a *different thing* from the 🌾 Tended Patch badge, which is the
# point of rung 3); ◎ = the pastoral herd that now keeps to your camp, the rung's defining effect
# (proximity: far → near → fixed, §3).
#
# BOTH ARE TEXT-PRESENTATION SYMBOLS, DELIBERATELY — and that is a sharper rule than "bold line art".
# ♻ ⬆ ⇊ render BOLD because they inherit the label's font colour; an EMOJI carries its own colours
# and cannot be tinted, so it renders at whatever contrast its art happens to have. 🐾 was tried for
# `tame` and REJECTED on exactly that: at picker size it came out a faint washed-out tan against the
# dark console — the weakest glyph in the row, next to a crisp white 💀 (see the first cut of
# `two_meter_split.png`). This is the 🪙/💰 hazard's real mechanism, and it is why a *disabled* rung
# also matters: a text glyph greys out with its button, an emoji stays stubbornly coloured.
const POLICY_TAME := "tame"
const POLICY_SOW := "sow"
# THE IMPROVEMENT (build-verb) GLYPHS, and only those — the four rungs of the two ladders. The four
# harvest-stance rows that used to head this table are gone with the stances; a floor's mark is
# `FLOOR_ZONE_ICONS` above.
const POLICY_ICONS := {
	"cultivate": "🌱",
	POLICY_SOW: "▦",
	POLICY_TAME: "◎",
	POLICY_CORRAL: "🐄",
	# **THE TWO DEPOSIT BRANCHES' THREE VERBS** (issue #650) — the mark the compose sheet's pointer
	# line leads with, in the same register as the four above: a tool or the thing worked, never an
	# abstract badge. `fell` and `coppice` are one branch and take DIFFERENT marks deliberately, the
	# axe being what opens a wood and the tree what a managed one is for.
	"fell": "🪓",
	"coppice": "🌲",
	"quarry": "⛏",
	# **THE TILE-SOURCED BRANCHES' VERBS** (belief's monument, food stores' pit): text-presentation
	# symbols, so they take the label's ink like the four investment marks above.
	"raise": "▲",
	"dig": "▼",
}

## Icon for an improvement verb ("" for an unknown/absent one, so callers render bare text).
static func for_policy(policy: String) -> String:
	var key := policy.strip_edges().to_lower()
	if key == "":
		return ""
	# A verb the table does not know (a step the config added) wears the generic mark rather than none.
	return String(POLICY_ICONS.get(key, GENERIC_POLICY))

# ---- WHAT A WORKING TAKES OUT OF THE GROUND — the MATERIAL marks --------------------------------
# The map's THIRD secondary-marker family (issue #650). A working that is BEING CUT wears a marker on
# its hex the way a herd or a food site does, and this is the glyph it wears: the MATERIAL, never the
# rung's verb.
#
# **THE VERB GLYPHS ABOVE CANNOT DO THIS JOB**, and it is exactly the collision `BADGE_READY_CHEVRON`
# is built around one layer out: `🌲` is both *"Coppice"* and *"this is a wood"*, `⛏` both *"Quarry"*
# and *"this is a rock face"*. A marker answers WHAT IS HERE, so a bare verb glyph on one would say
# the opposite of the truth on every hex whose working is standing rather than climbing. What comes
# OUT of the ground has no second reading — a log is a log at every rung of the forestry ladder.
const MATERIAL_ICONS := {
	"wood": "🪵",
	"stone": "🪨",
}

## The map mark for a material — `""` for one this client has no mark for.
##
## ⛔ **AN UNMARKED MATERIAL WEARS NO SYMBOL, AND THEREFORE NO MARKER** — the module-less land row's
## rule (`HudSelectionVocab`), enforced on the marker path by denying such a working a slot at all
## (`SecondaryMarkerRenderer._working_renders`, the `_wonder_renders` contract: slot eligibility and
## the draw guard ask ONE predicate). A neutral placeholder would put a glyph meaning only
## *"something"* onto a hex whose whole marker budget is three, which is worse than an absent mark.
static func for_material(material: String) -> String:
	return String(MATERIAL_ICONS.get(material.strip_edges().to_lower(), ""))

# **THE TRADE-GOODS GLYPH (`⇄`) IS RETIRED** (arc #527) with the account it marked. It was the mark
# on every non-food component of a hunt/gather yield — worked-row headlines, work-zone filter chips,
# map yield labels, tooltips — and it earned that job by being ONE glyph for a whole product, because
# the sim modelled trade goods as a SCALAR.
#
# **A MATERIAL DOES NOT NEED IT, AND MUST NOT BE GIVEN ONE.** The scalar is gone; what a harvest pays
# beyond food and feed is `fibre`, `hide`, `tobacco` — each with a name of its own, and a name is a
# better mark than an abstract arrow saying only "not food". So a material row states its material
# (`0.29 fibre`, `HudFloraVocab.FLORA_CROP_MATERIAL_CLAUSE_FORMAT`) and wears no generic glyph:
# there is no generic account left for one to stand for. Do not reintroduce a "materials" mark.

# ---- WHAT A PLANT IS FOR — the crop-ROLE glyphs ------------------------------------------------
# One mark per `FloraShareInfo.role` ("staple" | "fodder" | "cash"), worn by each row of the tile
# card's basket so the composition of a stand reads at a glance: how much of this ground is food for
# people, feed for animals, or **a material for the bench**. The role is a DISPLAY TAG the sim ships
# and nothing branches on — the yield vector is the behaviour — so nothing here may be derived from a
# payoff.
#
# **`CROP_ROLE_CASH` SURVIVED THE TRADE AXIS AND MEANS SOMETHING MORE CONCRETE NOW** (arc #527). The
# sim still ships `role: cash`, and it still names the same plants; what changed is what they pay.
# A cash crop used to credit a scalar stockpile nothing could spend. It now pays a NAMED MATERIAL —
# cotton and flax pay `fibre`, tobacco/tea/grapevine pay themselves — which a crafter works at a
# bench. So the role reads *"this plant pays a material, not calories"* rather than *"this plant pays
# trade goods"*, and the art (a bolt of dyed cloth) is already the more accurate of the two readings.
#
# THE THREE EMOJI BELOW ARE THE FALLBACK, NOT THE SHIPPED MARK — `CropRoleSprites` carries bundled
# art for all three, and `for_crop_role` prefers it (issue #463). They are kept, and kept accurate,
# because that fallback is LIVE: it is what renders while art is being iterated on, and what renders
# if a PNG ever fails to load. All three were BORROWED rather than invented, and two of them STILL
# MEAN SOMETHING ELSE ELSEWHERE IN THIS HUD, which is exactly why they were replaced:
#   • 🌾 is the food/forage mark the roster's land row wears beside its staffed forager count
#     (`2 🌾`) and the map's grassland site marker, i.e. "what people eat off this ground".
#   • 🐄 is `POLICY_CORRAL`'s penned-livestock mark — still, on the work board and the map — and
#     fodder is defined on this HUD as "feed for penned animals, not food for people"
#     (`FLORA_CROP_FODDER_TOOLTIP_FORMAT`). Near enough to pass, but not the same claim.
#   • The cash fallback was `⇄`, the retired trade-goods glyph — so a cash crop was marked with the
#     ACCOUNT IT PAID INTO rather than with what it is. **🧵 replaced it with the axis** (arc #527):
#     a spool of thread is the PRODUCT, matching what the bundled art already draws, and it collides
#     with nothing else in this HUD (the client spends no other textile mark). It is emoji rather
#     than a text-presentation symbol for the reason its two neighbours are — this row is a
#     fallback, and the shipped mark is art.
# The art names the PRODUCT throughout (a grain ear / a bale of cut forage / a bolt of dyed cloth), so
# no mark is doing two jobs. Borrowing was what kept these legible without a fresh proof at ~13px;
# the art is proven at that size directly — see `assets/icons/icon_prompts.txt` → CROP ROLES, which
# is the one place the sub-style is written down, and note it INVERTS the marker house style's
# thick-dark-outline clause (the panel behind these is darker than any terrain).
const CROP_ROLE_STAPLE := "staple"
const CROP_ROLE_FODDER := "fodder"
const CROP_ROLE_CASH := "cash"
const CROP_ROLE_ICONS := {
	CROP_ROLE_STAPLE: "🌾",
	CROP_ROLE_FODDER: POLICY_ICONS[POLICY_CORRAL],
	CROP_ROLE_CASH: "🧵",
}

## The `[img]` BBCode a bundled mark on a BASKET ROW is rendered through — **both art families that
## can lead one**, the crop-role marks and the per-species art of `for_flora_species` below, which is
## why it is named for the row rather than for either family. Boxed SQUARE at the caller's pixel
## size: every keyed icon is a square canvas with the subject centred inside it (`icon_key.py`
## re-frames to one), so a square box makes every slot — a species mark, a role mark and the blank
## one — exactly the same width whatever its subject's aspect, and the name column beside them cannot
## go ragged as one row gains art and its neighbour does not.
const BASKET_ROW_IMG_FORMAT := "[img=%dx%d]%s[/img]"

## Icon for a crop ROLE — the bundled art where we have it, else the emoji fallback above.
##
## **`""` (or an unknown tag) means UNSTATED, never "staple"** — the wire says so explicitly, and a
## client that defaulted a missing tag into a real category would invent a fact about the plant.
## Callers render a blank slot on the empty answer (see `crop_role_spacer`), never no slot at all.
##
## `icon_px` is the box the art is drawn in, and **`0` means "text only"** — the answer is then
## always the emoji. It is a PARAMETER rather than a constant because the box has to track the
## host label's font size, which only the host knows; passing a literal here would be the hardcoded
## pixel size the retired discoveries strip already refused to write (it derived the box from its own
## `get_theme_font_size`; the strip went with the top-right block in issue #450, and `WonderSprites`
## keeps its map-marker consumer).
static func for_crop_role(role: String, icon_px: int = 0) -> String:
	var key := role.strip_edges().to_lower()
	if not CROP_ROLE_ICONS.has(key):
		return ""
	if icon_px > 0:
		var art := CropRoleSprites.path_for(key)
		if art != "":
			return BASKET_ROW_IMG_FORMAT % [icon_px, icon_px, art]
	return String(CROP_ROLE_ICONS[key])


## The blank slot an UNSTATED role renders, as a transparent image boxed exactly like a real mark —
## or `""` when there is no art to match the width of, in which case the caller falls back to its
## own text spacer. Split from `for_crop_role` deliberately: that function's contract is that an
## unstated role yields NOTHING, and the decision to hold the column anyway belongs to the row.
static func crop_role_spacer(icon_px: int = 0) -> String:
	if icon_px <= 0:
		return ""
	var spacer := CropRoleSprites.spacer_path()
	if spacer == "":
		return ""
	return BASKET_ROW_IMG_FORMAT % [icon_px, icon_px, spacer]


## ---- WHAT THIS PLANT IS — the per-SPECIES mark that outranks the role -------------------------
## Inline art for one flora SPECIES (`FloraShareInfo.species`), or `""` when the species has no
## bundled art — `hay_grass` today, `FloraSprites` covering 32 of the roster's 33 species and that
## one gap being permanent by design. The empty answer is what hands the basket row back to its
## crop-ROLE mark, so a species with no art renders byte-for-byte what its row rendered before this
## function existed. That was every row while the art was being drawn; it is now the fodder row.
##
## **THERE IS DELIBERATELY NO PER-SPECIES EMOJI FALLBACK, and that is the whole design of this
## function.** The palette COLLAPSES the roster — every grain is 🌾, every nut 🌰, every berry 🫐,
## every mushroom 🍄 — so a species tier answering an emoji would re-introduce the very collapse the
## art family exists to remove (issue #339 chose art over an emoji map for exactly this reason), and
## it would do it while SUPPRESSING the role mark, which is a real distinction the palette CAN
## carry. So there is one fallback here and it is the ROLE, not a glyph.
##
## `icon_px` is the box the art is drawn in and follows `for_crop_role`'s contract: **`0` means "text
## only"**, and since this tier has no text form the answer is then `""`. It is the SAME box a role
## mark takes, so a row wearing species art and a row wearing a role mark occupy identical width.
static func for_flora_species(species: String, icon_px: int = 0) -> String:
	if icon_px <= 0:
		return ""
	var art := FloraSprites.path_for(species)
	if art == "":
		return ""
	return BASKET_ROW_IMG_FORMAT % [icon_px, icon_px, art]

# Action-STATUS glyphs, read by the Band panel's Current-actions + Active-expeditions rows (Hud) so
# a row states what it is doing with a glyph instead of a word (the words move into the row
# tooltip). TWO ORTHOGONAL LAYERS ride the same vocabulary and must stay separate:
#   • STATUS — what the action IS DOING. A confirmed local forage/hunt row has no sim phase: it is
#     simply `working`. An expedition's status is the sim's `ExpeditionPhase` (`outbound` /
#     `awaiting` / `hunting` / `returning`) — the same keys the wire sends, so
#     `for_status` maps a phase string straight through.
#   • `pending` — a state of the ORDER, not of the action: composed locally, not yet acknowledged by
#     the sim, resolves on turn advance. It rides on ANY row and is a MODIFIER, never a phase member.
# `hunting` deliberately shares `working`'s glyph — a raiding party in its hunting phase IS just
# working, and the tooltip is what distinguishes them.
# Legibility (the 🪙/💰 lesson): these are drawn at HUD label size (~13px), where pictographic emoji
# collapse into a grey blob. Only BOLD LINE ART survives, so every glyph here is a geometric shape
# (◌ ● ➤ ▮▮ ◄) — verified at true size in `band_panel_status_glyphs.png`. ⏸ (U+23F8) was rejected for
# `awaiting`: it carries emoji presentation and renders as tofu/a blob in the HUD font.
const STATUS_PENDING := "pending"
const STATUS_WORKING := "working"
# The one expedition phase named here: `awaiting` is a DEMAND ON THE PLAYER, so besides the row it
# also drives the turn-orb attention producer (Hud `ATTENTION_KIND_AWAITING_ORDERS`) and the orb's
# kind→icon map reads its glyph from here — one glyph, panel row and orb row alike.
const STATUS_AWAITING := "awaiting"
const STATUS_ICONS := {
	STATUS_PENDING: "○",
	STATUS_WORKING: "●",
	"outbound": "➤",
	STATUS_AWAITING: "▮▮",
	"hunting": "●",
	"returning": "◄",
}

## Icon for an action status / expedition phase ("" for an unknown/absent key, so callers render
## bare text).
static func for_status(status: String) -> String:
	return String(STATUS_ICONS.get(status.strip_edges().to_lower(), ""))

const RIVERINE_DELTA_MODULE := "riverine_delta"
const RIVERINE_REED_ICON := "🎋"
# riverine_delta terrains that are dry floodplain LAND (reed/cattail beds + tubers), not open river
# water — they read as reeds, not fish. NavigableRiver is real open water you fish → keeps 🐟.
# Terrain config `name`s (terrain_config.json): floodplain=9, alluvial_plain=10, navigable_river=37.
const RIVERINE_REED_TERRAINS := ["alluvial_plain", "floodplain"]

const ICONS := {
	"coastal_littoral": "🐚",
	# riverine_delta default (legend/for_module path); for_site splits this fish↔reeds (🎋) by terrain.
	"riverine_delta": "🐟",
	"savanna_grassland": "🌾",
	"temperate_forest": "🌰",
	"boreal_arctic": "🦭",
	"montane_highland": "🥔",
	"wetland_swamp": "🪷",
	"semi_arid_scrub": "🌵",
	"coastal_upwelling": "🦐",
	"mixed_woodland": "🍄",
}

## Icon for a food module key (falls back to a generic sprig).
static func for_module(module_key: String) -> String:
	return String(ICONS.get(module_key.strip_edges(), DEFAULT))

# Site ART KEYS that are not themselves food-module keys. Deliberately disjoint from `ICONS`'
# keys so `site_key_for`'s return value is unambiguous: no food module is named "hunt", "reeds"
# or "default", and none may be added with those names.
const SITE_KEY_HUNT := "hunt"
const SITE_KEY_REEDS := "reeds"
const SITE_KEY_DEFAULT := "default"

## The stable ART KEY for a food site. This is the ONE site-resolution implementation: `for_site`
## maps the key to an emoji and `SiteSprites.for_site` maps the same key to a bundled PNG, exactly
## as `species_key_for` is shared by the herd pair. A hunted site is `hunt`; a riverine_delta site
## on dry floodplain LAND is `reeds`; any known food module is its own key (riverine_delta with an
## unknown terrain therefore lands here, keyed as itself — the open-river 🐟 reading, not `reeds`);
## only an unknown module is `default`.
static func site_key_for(module_key: String, is_hunt: bool, terrain_id: int = -1) -> String:
	if is_hunt:
		return SITE_KEY_HUNT
	var key := module_key.strip_edges()
	if key == RIVERINE_DELTA_MODULE and terrain_id >= 0:
		if RIVERINE_REED_TERRAINS.has(_terrain_name(terrain_id)):
			return SITE_KEY_REEDS
	if ICONS.has(key):
		return key
	return SITE_KEY_DEFAULT

## Icon for a food site, using the game-trail (hunt) icon when the site is hunted
## rather than gathered. `terrain_id` (>=0) splits the riverine_delta module's glyph
## by tile terrain — dry floodplain LAND reads as reeds (🎋), open river keeps 🐟;
## terrain_id < 0 (unknown) or any other module falls through to the plain module glyph.
static func for_site(module_key: String, is_hunt: bool, terrain_id: int = -1) -> String:
	var key := site_key_for(module_key, is_hunt, terrain_id)
	if key == SITE_KEY_HUNT:
		return HUNT
	if key == SITE_KEY_REEDS:
		return RIVERINE_REED_ICON
	# SITE_KEY_DEFAULT is not an ICONS key, so it lands on DEFAULT — the same sprig `for_module`
	# would have returned for an unknown module.
	return String(ICONS.get(key, DEFAULT))

# Terrain id → config `name`, memoized. Uses `get_names_dict()` (not the `get_name(id)` static): a
# script resource's built-in 0-arg `get_name` shadows that static when called via the global class, so
# the whole codebase reads terrain names through the dict. `for_site` runs per-marker per-frame, so the
# dict is fetched once and cached (terrain config is fixed at runtime).
static var _terrain_names: Dictionary = {}

static func _terrain_name(terrain_id: int) -> String:
	if _terrain_names.is_empty():
		_terrain_names = TerrainDefinitions.get_names_dict()
	return String(_terrain_names.get(terrain_id, ""))

# Species keywords sorted longest-first, built once on first use. `for_herd`
# runs per herd from the map draw loop, so this avoids re-sorting every frame.
static var _herd_keywords_by_length: Array = []

## The HERD_SPECIES key matched by a species keyword in a herd label, or "" when the label
## names no species we know. Matches the longest keyword first so a specific species wins
## over a shorter substring (e.g. "reindeer" is not mistaken for "deer") regardless of
## HERD_SPECIES declaration order.
##
## This is the ONE species-matching implementation: `for_herd` maps the key to an emoji, and
## `FaunaSprites.for_herd` maps the same key to a bundled PNG. Adding a species keyword here
## therefore serves both renderers.
static func species_key_for(label: String) -> String:
	if _herd_keywords_by_length.is_empty():
		_herd_keywords_by_length = HERD_SPECIES.keys()
		_herd_keywords_by_length.sort_custom(func(a, b): return String(a).length() > String(b).length())
	var lower := label.to_lower()
	for keyword in _herd_keywords_by_length:
		if lower.find(keyword) != -1:
			return String(keyword)
	return ""

## Icon for a migratory herd, inferred from a species keyword in its label
## (falls back to a generic grazer).
static func for_herd(label: String) -> String:
	var key := species_key_for(label)
	if key == "":
		return HERD_DEFAULT
	return String(HERD_SPECIES[key])
