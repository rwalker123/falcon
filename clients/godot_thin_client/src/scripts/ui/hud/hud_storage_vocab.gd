class_name HudStorageVocab

## **THE BAND'S SPOILAGE AND THE STORES THAT WOULD SAVE IT** — the wire keys, the words and the
## readings behind the Food row's spoilage issue card (`VitalsIssues`).
##
## **EVERY NUMBER IS THE SIM'S** (`spoil_ahead` / `storage_saves` on an own band's cohort dict):
## food a turn of each keeping class projected to spoil uneaten, and per store the band does not hold
## the food a turn it would save, whether its lesson is known and whether a build is declared. Nothing
## here derives a rate; it joins the published rows to the rung roster's own name and says them.

# ---- wire keys ------------------------------------------------------------------------------------
const SPOIL_AHEAD_KEY := "spoil_ahead"
const STORAGE_SAVES_KEY := "storage_saves"
const HELD_STORES_KEY := "held_stores"
const BAND_IMPROVEMENTS_KEY := "band_improvements"
const SHELF_LIFE_KEY := "shelf_life_turns"
const KEEPING_KEY := "keeping"
const FOOD_KEY := "food"
const RUNG_KEY := "rung"
const FOOD_SAVED_KEY := "food_saved"
## A storehouse's row carries `goods_saved` (carry weight a turn it would stop wearing out) and no food.
const GOODS_SAVED_KEY := "goods_saved"
const LESSON_KNOWN_KEY := "lesson_known"
const DECLARED_KEY := "declared"
const TILE_KEPT_KEY := "tile_kept"
## The ladder catalog's own keys (`ladder_rungs`): the rung's bare key, its branch and its name.
const CATALOG_RUNG_KEY := "rung_key"
const CATALOG_BRANCH_KEY := "branch"
const CATALOG_DISPLAY_NAME_KEY := "display_name"
## A wire rung id is `<branch>:<rung key>` (`camp_stores:drying_rack`).
const RUNG_ID_SEPARATOR := ":"

# ---- the words ------------------------------------------------------------------------------------
## The keeping classes in the words the panel already uses for food (`meat lasts 4`), not the ids.
const KEEPING_WORDS := {
	"flesh": "meat",
	"fresh_plant": "greens",
	"dry": "grain",
}
const FOOD_NEED_KEY := "food_need"
## Decimals a food rate is said to (the client's one food-rate resolution).
const FOOD_DECIMALS := 1
## Below this a published figure is rounding noise, not a spoil to name.
const FOOD_EPSILON := 0.05

static func keeping_word(keeping: String) -> String:
	return String(KEEPING_WORDS.get(keeping, keeping.replace("_", " ")))

static func format_food(value: float) -> String:
	return String.num(value, FOOD_DECIMALS)

## The band's total spoilage a turn, summed over the non-zero classes.
static func spoil_total(band: Dictionary) -> float:
	var total := 0.0
	for row_variant in band.get(SPOIL_AHEAD_KEY, []):
		if row_variant is Dictionary:
			total += maxf(float((row_variant as Dictionary).get(FOOD_KEY, 0.0)), 0.0)
	return total

## One rung's name as the ladder roster says it, lower-cased; the bare key (never the id) for a rung
## the roster does not carry. `catalog` is the `ladder_rungs` array.
static func rung_name(catalog: Array, rung_id: String) -> String:
	var parts := rung_id.split(RUNG_ID_SEPARATOR)
	var branch := parts[0] if parts.size() > 1 else ""
	var key := parts[parts.size() - 1]
	for entry_variant in catalog:
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		if String(entry.get(CATALOG_RUNG_KEY, "")) == key \
				and (branch == "" or String(entry.get(CATALOG_BRANCH_KEY, "")) == branch):
			var name := String(entry.get(CATALOG_DISPLAY_NAME_KEY, "")).strip_edges()
			return (name if name != "" else key.replace("_", " ")).to_lower()
	return key.replace("_", " ")

## The best `storage_saves` row (a declared build outranks an open one, then the larger saving), `{}` for none.
static func best_save_row(band: Dictionary) -> Dictionary:
	var best := {}
	for row_variant in band.get(STORAGE_SAVES_KEY, []):
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		# The spoilage card is about FOOD: a storehouse row saves goods, never food (`best_goods_save_row`).
		if is_goods_row(row) or float(row.get(FOOD_SAVED_KEY, 0.0)) <= FOOD_EPSILON:
			continue
		if best.is_empty() or (bool(row.get(DECLARED_KEY, false)) and not bool(best.get(DECLARED_KEY, false))) \
				or (bool(row.get(DECLARED_KEY, false)) == bool(best.get(DECLARED_KEY, false))
					and float(row.get(FOOD_SAVED_KEY, 0.0)) > float(best.get(FOOD_SAVED_KEY, 0.0))):
			best = row
	return best

## Is the `storage_saves` row the storehouse's (the goods store's rung)?
static func is_goods_row(row: Dictionary) -> bool:
	return String(row.get(RUNG_KEY, "")).begins_with(GOODS_BRANCH + RUNG_ID_SEPARATOR)

## The storehouse's `storage_saves` row when it would stop goods wearing out (`goods_saved` above nothing), else `{}`.
static func best_goods_save_row(band: Dictionary) -> Dictionary:
	for row_variant in band.get(STORAGE_SAVES_KEY, []):
		if row_variant is Dictionary and is_goods_row(row_variant) \
				and float((row_variant as Dictionary).get(GOODS_SAVED_KEY, 0.0)) > FOOD_EPSILON:
			return row_variant
	return {}

## `A storehouse would stop 2.4 a turn wearing out.` -- what a storehouse saves, in goods and never in food; `""` for none.
static func goods_saves_text(band: Dictionary) -> String:
	var row := best_goods_save_row(band)
	if row.is_empty():
		return ""
	return GOODS_SAVES_FORMAT % format_food(float(row.get(GOODS_SAVED_KEY, 0.0)))

## The saving a rung would make, as the clause's figure: one `storage_saves` row is its plain figure; a rung with
## a row per keeping class (each priced alone, so never summed) reads each class: `meat 1.2, greens 0.8`.
static func saves_text(band: Dictionary, best: Dictionary) -> String:
	var parts: PackedStringArray = []
	for row_variant in band.get(STORAGE_SAVES_KEY, []):
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		if String(row.get(RUNG_KEY, "")) == String(best.get(RUNG_KEY, "")) \
				and float(row.get(FOOD_SAVED_KEY, 0.0)) > FOOD_EPSILON:
			parts.append(SAVES_CLASS_FORMAT % [keeping_word(String(row.get(KEEPING_KEY, ""))),
				format_food(float(row.get(FOOD_SAVED_KEY, 0.0)))])
	if parts.size() <= 1:
		return format_food(float(best.get(FOOD_SAVED_KEY, 0.0)))
	return SAVES_CLASS_JOIN.join(parts)

# ---- the Work tab's store rows (GROUNDWORK: the drying rack, the storage pit) ---------------------
## A store's three states, said on the row's subline.
enum StoreState { NOT_BUILT, BUILDING, BUILT }
const STORE_NOT_BUILT_LINE := "not built"
const STORE_BUILDING_LINE := "building"
## The card row's value while a store is being built: the meter alone.
const STORE_CARD_PERCENT_FORMAT := "%d%%"
const STORE_BUILDING_PERCENT_FORMAT := "building, %d%%"
const STORE_BUILT_LINE := "built"
## A store that slipped and is being put right, in the tile card's words (`%d%% · needs repair`).
const STORE_REPAIR_PERCENT_FORMAT := "needs repair, %d%%"
const STORE_KEEPS_FORMAT := "%s keeps %d turns"
## Each further class on a rung that keeps several: `meat keeps 20 turns, greens 30`.
const STORE_KEEPS_MORE_FORMAT := "%s %d"
const STORE_KEEPS_JOIN := ", "
## The saving clause of a rung that saves several classes, each priced alone: `meat 1.2, greens 0.8`.
const SAVES_CLASS_FORMAT := "%s %s"
const SAVES_CLASS_JOIN := ", "
## A build fraction the caller has no meter for (the subline then says `building` alone).
## The tile-improvement row key naming the rung a running build raises.
const BUILD_DESTINATION_KEY := "build_destination_rung"
const NO_BUILD_FRACTION := -1.0
const PERCENT_SCALE := 100.0
const BUILD_BUTTON_LABEL := "Build"
## The Stop button a band improvement's row wears while a build is declared on its branch: the Build
## button's slot. `unqueue` keeps the meter, so the tooltip says the work done so far is kept.
const STOP_BUTTON_LABEL := "Stop"
const STOP_BUTTON_TOOLTIP := "Stop building. The work done so far is kept."
## The Stop button's meta, valued with its branch.
const STOP_BUTTON_META := &"storage_stop_button"

## The band improvement's build-stall keys and the one cause the rack row words (`materials`).
const BUILDERS_STAFFED_KEY := "builders_staffed"
const BUILD_BLOCKED_REASON_KEY := "build_blocked_reason"
const BLOCKED_REASON_MATERIALS := "materials"
const MATERIAL_ID_KEY := "material_id"
const MATERIAL_NEEDED_KEY := "material_needed"
const MATERIAL_ON_HAND_KEY := "material_on_hand"
## A materials-blocked rack's second line, in the amber the shared hazard marks wear.
const MATERIALS_NEEDS_FORMAT := "needs %s %s · %s"
const MATERIALS_NONE_ON_HAND := "none on hand"
const MATERIALS_ON_HAND_FORMAT := "%s on hand"
## Material amounts say to a tenth, trailing zeros dropped; below the epsilon the shelf holds none.
const MATERIAL_SNAP := 0.1
const MATERIAL_EPSILON := 0.05

## The wire rung id (`camp_stores:drying_rack`) of the store the band's published rows name for `branch`:
## an unheld rung is a `storage_saves` row, a held one a `held_stores` row. `""` when neither names the branch,
## which is how a branch that is not a store reads.
static func rung_id_of(band: Dictionary, branch: String) -> String:
	for key in [STORAGE_SAVES_KEY, HELD_STORES_KEY]:
		for row_variant in band.get(key, []):
			if not (row_variant is Dictionary):
				continue
			var rung := String((row_variant as Dictionary).get(RUNG_KEY, ""))
			if rung.begins_with(branch + RUNG_ID_SEPARATOR):
				return rung
	return ""

## The rung id's branch (`camp_stores`).
static func rung_branch(rung_id: String) -> String:
	var parts := rung_id.split(RUNG_ID_SEPARATOR)
	return parts[0] if parts.size() > 1 else ""

static func is_store_branch(band: Dictionary, branch: String) -> bool:
	return rung_id_of(band, branch) != ""

## What the store page is for on a tile improvement row: `PAGE_NONE` for none, `PAGE_STORE` for a store of ours (standing, being
## built or falling in), `PAGE_MONUMENT` for a standing improvement of a branch whose site term is belief (the catalog's
## `min_belief`: `monument_branch`) or any other build in flight. Another people's store reads zero capacity and has nothing queued
## here, and no belief term to make it a monument, so it is `PAGE_NONE`: its line is published and opens nothing.
const PAGE_NONE := ""
const PAGE_STORE := "store"
const PAGE_MONUMENT := "monument"

static func page_kind(row: Dictionary, store_branch: bool, root_key: String, monument_branch: bool) -> String:
	if row.is_empty():
		return PAGE_NONE
	if float(row.get("store_capacity", 0.0)) > 0.0:
		return PAGE_STORE
	if bool(row.get("is_queued", false)):
		return PAGE_STORE if store_branch else PAGE_MONUMENT
	var held := String(row.get("current_rung", ""))
	return PAGE_MONUMENT if monument_branch and held != "" and held != root_key else PAGE_NONE

## The bare rung key (`drying_rack`) the branch's store raises, `""` for a branch that is not a store.
static func store_rung_key(band: Dictionary, branch: String) -> String:
	var rung := rung_id_of(band, branch)
	return rung.split(RUNG_ID_SEPARATOR)[-1] if rung != "" else ""

## The band's `held_stores` row for the branch (`{rung, keeping, shelf_life_turns}`), `{}` while unheld.
## A rung that preserves several keeping classes publishes one row each; this is the FIRST (a shelf-life
## figure for callers that say one number); `held_rows_of` is all of them.
static func held_of(band: Dictionary, branch: String) -> Dictionary:
	var rows := held_rows_of(band, branch)
	return rows[0] if not rows.is_empty() else {}

## Every `held_stores` row for the branch, in the wire's (table) order: one per keeping class the rung preserves.
static func held_rows_of(band: Dictionary, branch: String) -> Array:
	var rows: Array = []
	for row_variant in band.get(HELD_STORES_KEY, []):
		if row_variant is Dictionary and String((row_variant as Dictionary).get(RUNG_KEY, "")) \
				.begins_with(branch + RUNG_ID_SEPARATOR):
			rows.append(row_variant)
	return rows

## The band improvement's published build meter (`band_improvements[].build_fraction`), or none.
static func band_build_fraction(band: Dictionary, branch: String) -> float:
	for row_variant in band.get(BAND_IMPROVEMENTS_KEY, []):
		if row_variant is Dictionary and String((row_variant as Dictionary).get("branch", "")) == branch:
			return float((row_variant as Dictionary).get("build_fraction", NO_BUILD_FRACTION))
	return NO_BUILD_FRACTION

## The band's `band_improvements` entry for the branch (`{branch, build_fraction, builders_staffed,
## build_blocked_reason, ...}`), `{}` while none is published.
static func band_improvement_of(band: Dictionary, branch: String) -> Dictionary:
	for row_variant in band.get(BAND_IMPROVEMENTS_KEY, []):
		if row_variant is Dictionary and String((row_variant as Dictionary).get("branch", "")) == branch:
			return row_variant
	return {}

## The builders the sim staffed on the band improvement this turn (`builders_staffed`); the row's crew count
## reads them while the rack is being built, because a rack under construction has no keepers.
static func band_builders_staffed(band: Dictionary, branch: String) -> int:
	return maxi(int(band_improvement_of(band, branch).get(BUILDERS_STAFFED_KEY, 0)), 0)

## Whether the band improvement's build is stalled on a material (`build_blocked_reason == "materials"`).
static func band_blocked_on_materials(band: Dictionary, branch: String) -> bool:
	return String(band_improvement_of(band, branch).get(BUILD_BLOCKED_REASON_KEY, "")) \
		== BLOCKED_REASON_MATERIALS

## `needs 8 wood · none on hand` / `needs 8 wood · 5 on hand`, off the rung's `storage_saves` row
## (`material_id` / `material_needed` / `material_on_hand`); the material is named by its wire id.
static func materials_line(save: Dictionary) -> String:
	var held := float(save.get(MATERIAL_ON_HAND_KEY, 0.0))
	return MATERIALS_NEEDS_FORMAT % [format_material(float(save.get(MATERIAL_NEEDED_KEY, 0.0))),
		String(save.get(MATERIAL_ID_KEY, "")),
		MATERIALS_NONE_ON_HAND if held < MATERIAL_EPSILON else MATERIALS_ON_HAND_FORMAT % format_material(held)]

static func format_material(value: float) -> String:
	var snapped := snappedf(value, MATERIAL_SNAP)
	return str(roundi(snapped)) if is_equal_approx(snapped, roundf(snapped)) else String.num(snapped)

## The band's published `storage_saves` entry for the store branch's rung, `{}` once the rung is held
## (the sim lists only the rungs the band does not hold).
static func save_of(band: Dictionary, branch: String) -> Dictionary:
	var wanted := rung_id_of(band, branch)
	for row_variant in band.get(STORAGE_SAVES_KEY, []):
		if row_variant is Dictionary and String((row_variant as Dictionary).get(RUNG_KEY, "")) == wanted:
			return row_variant
	return {}

## Whether the band knows how to raise this band-kind store and has not yet got it: the Work tab lists
## it as a row even before any crew is on it.
static func is_known_unheld_band_store(band: Dictionary, branch: String) -> bool:
	var save := save_of(band, branch)
	return not save.is_empty() and bool(save.get(LESSON_KNOWN_KEY, false)) \
		and not bool(save.get(TILE_KEPT_KEY, false))

## The band-kind store's state: unpublished means held, a declared build means building.
static func band_store_state(band: Dictionary, branch: String) -> int:
	var save := save_of(band, branch)
	if save.is_empty():
		return StoreState.BUILT
	return StoreState.BUILDING if bool(save.get(DECLARED_KEY, false)) else StoreState.NOT_BUILT

## A tile store's state off its published tile-improvement row (`current_rung`, `is_queued`); `rung_key` is
## the bare key the branch's store raises.
static func tile_store_state(tile_row: Dictionary, rung_key: String) -> int:
	var held := String(tile_row.get("current_rung", ""))
	if held.split(RUNG_ID_SEPARATOR)[-1] == rung_key:
		return StoreState.BUILT
	# A queued build is BUILDING, and so is a tile whose own meter already holds progress: a tribe's work is raised by the
	# levy, whose declaration may not sit in THIS band's queue, but the improvement's meter is the tile's own.
	var queued := bool(tile_row.get("is_queued", false))
	# A store that slipped (`slipped`, which an empty one reads too) with nothing queued has a meter above 0 as it falls: that is no build.
	var raised := float(tile_row.get("build_fraction", 0.0)) > 0.0 and not HudWorkVocab.falls_in(tile_row) \
		and not HudWorkVocab.is_falling(tile_row)
	return StoreState.BUILDING if queued or raised else StoreState.NOT_BUILT

## **WHAT A TILE STORE ROW NAMES AND HOW IT STATES IT** -- `{rung_key, state}` off the tile's own published
## improvement row, so a held pit is not renamed for the rung above it. `next_key` is the bare key of the band's
## next store rung (`store_rung_key`) and `root_key` the branch's root rung (nothing raised there). A build
## running on the tile names its destination rung, BUILDING; with none running, a held rung above the root names
## itself, BUILT; otherwise the row is the band's next rung with `tile_store_state`.
static func tile_store_row(tile_row: Dictionary, next_key: String, root_key: String) -> Dictionary:
	var destination := _bare_rung(String(tile_row.get(BUILD_DESTINATION_KEY, "")))
	if bool(tile_row.get("is_queued", false)) and destination != "":
		return {"rung_key": destination, "state": StoreState.BUILDING}
	var held := _bare_rung(String(tile_row.get("current_rung", "")))
	# `root_key` is the catalog's FULL key (`goods_stores:unhoused`), `held` the bare rung: compare like with like,
	# or the root rung reads as a store already BUILT.
	if held != "" and held != _bare_rung(root_key):
		return {"rung_key": held, "state": StoreState.BUILT}
	# A store falling in with nobody repairing it is still the store: its rung may already read the root while it holds goods.
	if HudWorkVocab.falls_in(tile_row) or HudWorkVocab.is_falling(tile_row):
		return {"rung_key": next_key, "state": StoreState.BUILT}
	return {"rung_key": next_key, "state": tile_store_state(tile_row, next_key)}

static func _bare_rung(rung_id: String) -> String:
	return rung_id.split(RUNG_ID_SEPARATOR)[-1]

## The rung a tile improvement is being raised to, `""` where none is: queued, above what stands, and no repair
## of it. A queued row that names no destination is raised to the rung after the one it stands at in `catalog`.
static func raising_rung(improvement: Dictionary, catalog: Array) -> String:
	if not bool(improvement.get("is_queued", false)) or HudWorkVocab.falls_in(improvement) \
			or HudWorkVocab.is_falling(improvement) \
			or SourceForecast.build_is_repair(improvement, SourceForecast.BARE_SOURCE_PREFIX):
		return ""
	var destination := _bare_rung(String(improvement.get(BUILD_DESTINATION_KEY, "")))
	var current := _bare_rung(String(improvement.get("current_rung", "")))
	if destination == "":
		return _rung_after(catalog, String(improvement.get("branch", "")), current)
	return "" if destination == current else destination

## Whether nothing of `improvement`'s branch stands here yet: its first build is queued.
static func is_unbuilt(improvement: Dictionary, catalog: Array) -> bool:
	if raising_rung(improvement, catalog) == "":
		return false
	var current := _bare_rung(String(improvement.get("current_rung", "")))
	var floor_entry := HudDepositVocab.branch_floor_entry(HudTileVocab.tile_ladder(catalog),
		String(improvement.get("branch", "")))
	return current == "" or (HudDepositVocab.catalog_verb(floor_entry) == HudDepositVocab.RUNG_CATALOG_NONE
		and current == _bare_rung(HudDepositVocab.catalog_rung_key(floor_entry)))

## The bare key of the rung of `branch` that follows `current` in `catalog`, `""` where it has none.
static func _rung_after(catalog: Array, branch: String, current: String) -> String:
	# Ground that names no rung stands at its branch's first.
	var found := false
	for entry: Dictionary in HudDepositVocab.branch_ladder(HudTileVocab.tile_ladder(catalog), branch):
		var rung := _bare_rung(HudDepositVocab.catalog_rung_key(entry))
		if found:
			return rung
		found = rung == current or (current == "" and HudDepositVocab.catalog_verb(entry) == HudDepositVocab.RUNG_CATALOG_NONE)
	return ""

## The rung whose picture a tile improvement wears: the one being raised (drawn dimmed), else the one standing.
static func pictured_rung(improvement: Dictionary, catalog: Array) -> String:
	var raising := raising_rung(improvement, catalog)
	return raising if raising != "" else _bare_rung(String(improvement.get("current_rung", "")))

static func is_granary(improvement: Dictionary) -> bool:
	return _bare_rung(String(improvement.get("current_rung", ""))) == GRANARY_RUNG

const HANDS_BUILDING := "building"
const HANDS_KEEPING_BUILDING := "keeping, %d building"
const HANDS_SPLIT_FORMAT := "%s %s"

## A site's hands while something is raised on it, `{figure, side, words, building, total}`: `4 building`, or
## `1 keeping, 4 building`. `{}` where nobody is building.
static func hands_split(improvement: Dictionary, keeping: int) -> Dictionary:
	# The builders are the site's own count, beside the hands on its rows.
	var building := int(improvement.get(BUILDERS_STAFFED_KEY, 0))
	if building <= 0:
		return {}
	var figure := str(keeping if keeping > 0 else building)
	var side := HANDS_KEEPING_BUILDING % building if keeping > 0 else HANDS_BUILDING
	return {"figure": figure, "side": side, "words": HANDS_SPLIT_FORMAT % [figure, side],
		"building": building, "total": keeping + building}

## `meat keeps 20 turns` / `meat keeps 20 turns, greens 30`: every held class of the rung, in the panel's
## food words with its shelf life, one line.
static func held_line(held_rows: Array) -> String:
	var parts: PackedStringArray = []
	for row_variant in held_rows:
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		var word := keeping_word(String(row.get(KEEPING_KEY, "")))
		var turns := roundi(float(row.get(SHELF_LIFE_KEY, 0.0)))
		parts.append(STORE_KEEPS_FORMAT % [word, turns] if parts.is_empty() else STORE_KEEPS_MORE_FORMAT % [word, turns])
	return STORE_KEEPS_JOIN.join(parts)

## `held_rows` are the band's `held_stores` rows for a BUILT store: with none, the line is plain `built`.
static func state_line(state: int, fraction: float = NO_BUILD_FRACTION, held_rows: Array = [], repair: bool = false) -> String:
	match state:
		StoreState.BUILT:
			return held_line(held_rows) if not held_rows.is_empty() else STORE_BUILT_LINE
		StoreState.BUILDING:
			if repair and fraction >= 0.0:
				return STORE_REPAIR_PERCENT_FORMAT % HudFormat.progress_percent(fraction)
			if fraction < 0.0:
				return STORE_BUILDING_LINE
			return STORE_BUILDING_PERCENT_FORMAT % HudFormat.progress_percent(fraction)
	return STORE_NOT_BUILT_LINE

# ---- Storehouse, storage pit, granary (#1077) ---------------------------------------------------------
## What a store is called, one word per thing, wherever a store is named.
const GOODS_BRANCH := "goods_stores"
const GOODS_SAVES_FORMAT := "A storehouse would stop %s a turn wearing out."
const KIND_STOREHOUSE := "Storehouse"
const KIND_PIT := "Storage pit"
const KIND_GRANARY := "Granary"
const GRANARY_RUNG := "granary"
## The living land's own word for each store (`LivingLandEngine.stores()` / its `store` marks) and the art + name it has.
const STORE_ID_PIT := "pit"
const STORE_ID_GRANARY := "granary"
const STORE_ID_STOREHOUSE := "storehouse"
const STORE_ART := {STORE_ID_PIT: "storage_pit", STORE_ID_GRANARY: "granary", STORE_ID_STOREHOUSE: "storehouse"}
const STORE_NAMES := {STORE_ID_PIT: KIND_PIT, STORE_ID_GRANARY: KIND_GRANARY, STORE_ID_STOREHOUSE: KIND_STOREHOUSE}

## The art a store of this name wears (`Storage pit` -> `storage_pit`), `""` for a name that is none.
static func store_mark_of(store_name: String) -> String:
	for id in STORE_NAMES:
		if String(STORE_NAMES[id]) == store_name:
			return String(STORE_ART.get(id, ""))
	return ""

## `Storage pit` / `Granary` / `Storehouse` for the living land's store id, `""` for an id it does not know.
static func store_name_of(store_id: String) -> String:
	return String(STORE_NAMES.get(store_id, ""))
## The tile row's own keys (`stores_goods` is true for a goods store, `store_capacity` > 0 for any store).
const STORES_GOODS_KEY := "stores_goods"
const STORE_CAPACITY_KEY := "store_capacity"

## `Storehouse` / `Granary` / `Storage pit` for a tile-improvement row that is a store, `""` for one that is not.
static func store_kind_name(improvement: Dictionary) -> String:
	if bool(improvement.get(STORES_GOODS_KEY, false)):
		return KIND_STOREHOUSE
	if float(improvement.get(STORE_CAPACITY_KEY, 0.0)) <= 0.0:
		return ""
	return KIND_GRANARY if _bare_rung(String(improvement.get("current_rung", ""))) == GRANARY_RUNG else KIND_PIT
