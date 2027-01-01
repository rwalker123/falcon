class_name WorkOverlayModel
extends RefCounted

## **THE SELECTED BAND'S WORK, BY KIND** — the one aggregation the token ring, the band panel's groups and
## the dimming of every other kind read (`docs/plan_work_trails.md` sections 1d and 2). All-`static`.
##
## ⛔ **IT DERIVES NOTHING.** The per-source figures come off `BandOverlayRenderer.compute_source_rows`
## (the one row model); the camp-side kinds (craft, builders on band/tile sites, roads, scouts, idle hands)
## come off the band's own wire fields. Warriors are not on the ring: the army is not the workforce.

## Row keys the overlay reads (written by `BandOverlayRenderer._work_facts`).
## The source the row works, `SecondaryMarkerRenderer`'s key (`herd:<id>`, `food:x,y`, `working:x,y:<material>`).
const ROW_KEY := "key"
const ROW_RING_KIND := "ring_kind"
const ROW_JOB := "job_kind"
const ROW_HEX := "hex"
const ROW_WORKERS := "workers"
const ROW_WANTED := "wanted"
const ROW_BUILD_CREW := "build_crew"
const ROW_BUILD_WANTED := "build_wanted"
const ROW_BUILD_PROGRESS := "build_progress"
const ROW_BUILDING := "building"
## The build in flight is a repair of a rung that slipped (`SourceForecast.build_is_repair`).
const ROW_REPAIR := "repair"
const ROW_ACCOUNTS := "accounts"
const ROW_MARK := "mark"
const ROW_MARK_TEXT := "mark_text"
const ROW_SEEN := "seen"
const ROW_PARTY := "party"
const ROW_TARGET := "target"
## The name of the rung a row is BUILDING (`Woodlot`, `Pen`), "" where the model resolves none.
const ROW_BUILD_NAME := "build_name"
## The hex card's per-band tags on a work row (`BandOverlayRenderer.work_rows_on_tile`).
const ROW_BAND_NAME := "band_name"
const ROW_BAND_SELECTED := "band_selected"
const ROW_BAND_STAGE := "band_stage"

## Account row keys.
const ACCOUNT_ID := "id"
const ACCOUNT_RATE := "rate"
const ACCOUNT_MAIN := "main"

## The attention mark's ranks.
const MARK_NONE := 0
const MARK_READY := 1
const MARK_OVERSTAFFED := 2
const MARK_WARN := 3
const MARK_STALLED := 4

## Kind row keys.
const KIND_ID := "id"
const KIND_LABEL := "label"
const KIND_COLOR := "color"
const KIND_HANDS := "hands"
const KIND_WANTED := "wanted"
const KIND_HAS_WANTED := "has_wanted"
const KIND_RATE_TEXT := "rate_text"
const KIND_TOOLTIP := "tooltip"
## True when the chip's figure is a loss (the food chip's net below nothing): the bar draws it in the warning ink.
const KIND_RATE_WARN := "rate_warn"
const KIND_BUILDS := "builds"
## Text the chip shows in place of the hands figure ("" = the hands figure); Trade has no hands while only camps pool.
const KIND_HANDS_TEXT := "hands_text"
## The food kind's row jobs (`ROW_JOB`), each once.
const KIND_JOBS := "jobs"

## The camp-side labor kinds as the wire names them (`LaborAssignment.kind`).
const WIRE_KIND_ROADWORK := "roadwork"
const WIRE_KIND_SCOUT := "scout"

## Decimals on a chip's rate.
const RATE_DECIMALS := 2
const RATE_MIN := 0.005

## Chip icon art ids (`HudSprites`), where a kind has one. Materials ask for their own id.
const ICON_FOOD := "food"
const ICON_BUILD := "storage_pit"
const ICON_ROADS := "roadbuilding"
const ICON_SCOUT := "scout"
const ICON_IDLE := "workers"
const ICON_TRADE := "trade"

## Fixed order of the non-material kinds around the ring: food first, materials, then these.
const CAMP_KIND_ORDER: Array[String] = [
	HudWorkTrailsVocab.KIND_CRAFT, HudWorkTrailsVocab.KIND_BUILD, HudWorkTrailsVocab.KIND_ROADS,
	HudWorkTrailsVocab.KIND_SCOUT, HudWorkTrailsVocab.KIND_IDLE,
]

static func kind_label(kind_id: String) -> String:
	if HudWorkTrailsVocab.KIND_LABELS.has(kind_id):
		return String(HudWorkTrailsVocab.KIND_LABELS[kind_id])
	return kind_id.capitalize()

static func kind_color(kind_id: String) -> Color:
	match kind_id:
		HudWorkTrailsVocab.KIND_FOOD: return HudStyle.WORK_FOOD
		HudWorkTrailsVocab.KIND_CRAFT: return HudStyle.WORK_CRAFT
		HudWorkTrailsVocab.KIND_BUILD: return HudStyle.WORK_BUILD
		HudWorkTrailsVocab.KIND_ROADS: return HudStyle.WORK_ROADS
		HudWorkTrailsVocab.KIND_SCOUT: return HudStyle.WORK_SCOUT
		HudWorkTrailsVocab.KIND_IDLE: return HudStyle.WORK_IDLE
		HudWorkTrailsVocab.KIND_TRADE: return HudStyle.TRADE
	return HudStyle.work_material_color(kind_id)

## Colour of a work ARC / trail for one row's own job (forage and hunt are both food, so they share ONE colour; red is reserved for alarm).
static func job_color(row: Dictionary) -> Color:
	match String(row.get(ROW_JOB, "")):
		SourceForecast.LABOR_KIND_FORAGE, SourceForecast.LABOR_KIND_HUNT: return HudStyle.WORK_FOOD
	return HudStyle.work_material_color(String(row.get(ROW_RING_KIND, "")))

## Colour of one goods account's dots.
static func account_color(account_id: String) -> Color:
	match account_id:
		HudWorkTrailsVocab.ACCOUNT_FOOD: return HudStyle.WORK_FOOD
		HudWorkTrailsVocab.ACCOUNT_FODDER: return HudStyle.WORK_FODDER
	return HudStyle.work_material_color(account_id)

## The chip / ring icon for a kind, `null` where the art is missing (the chip then shows the label's letter).
static func kind_icon(kind_id: String) -> Texture2D:
	match kind_id:
		HudWorkTrailsVocab.KIND_FOOD: return HudSprites.for_mark(ICON_FOOD)
		HudWorkTrailsVocab.KIND_CRAFT: return SymbolSprites.for_symbol(SymbolSprites.KEY_CRAFT)
		HudWorkTrailsVocab.KIND_BUILD: return HudSprites.for_mark(ICON_BUILD)
		HudWorkTrailsVocab.KIND_ROADS: return HudSprites.for_mark_optional(ICON_ROADS)
		HudWorkTrailsVocab.KIND_SCOUT: return HudSprites.for_mark(ICON_SCOUT)
		HudWorkTrailsVocab.KIND_IDLE: return HudSprites.for_mark(ICON_IDLE)
		HudWorkTrailsVocab.KIND_TRADE: return HudSprites.for_mark(ICON_TRADE)
	return HudSprites.for_mark_optional(kind_id)

static func _entries(band: Dictionary) -> Array:
	var v: Variant = band.get("labor_assignments", [])
	return v if v is Array else []

static func _format_rate(value: float) -> String:
	return SourceForecast.format_magnitude(value)

## `[{id, label, color, hands, wanted, has_wanted, rate_text, tooltip, builds}]` in ring order, a kind
## drawn only where it has hands.
static func build_kinds(band: Dictionary, rows: Array) -> Array[Dictionary]:
	var food_hands := 0
	var food_wanted := 0
	var food_rates: Dictionary = {}
	var food_jobs: Dictionary = {}
	var material_hands: Dictionary = {}
	var material_wanted: Dictionary = {}
	var material_rates: Dictionary = {}
	var build_hands := 0
	var build_wanted := 0
	var builds := 0
	# `build_crew` is the SOURCE's `builders_staffed` (no per-band split is published), so a source several
	# rows name counts once, by its key.
	var counted_builds := {}
	for row_variant in rows:
		var row: Dictionary = row_variant
		var ring_kind := String(row.get(ROW_RING_KIND, ""))
		var workers := int(row.get(ROW_WORKERS, 0))
		var wanted := int(row.get(ROW_WANTED, workers))
		if ring_kind == HudWorkTrailsVocab.KIND_FOOD:
			food_hands += workers
			food_wanted += wanted
			food_jobs[String(row.get(ROW_JOB, ""))] = true
			_add_rates(food_rates, row)
		else:
			material_hands[ring_kind] = int(material_hands.get(ring_kind, 0)) + workers
			material_wanted[ring_kind] = int(material_wanted.get(ring_kind, 0)) + wanted
			if not material_rates.has(ring_kind):
				material_rates[ring_kind] = {}
			_add_rates(material_rates[ring_kind], row)
		var crew := int(row.get(ROW_BUILD_CREW, 0))
		if bool(row.get(ROW_BUILDING, false)) or crew > 0:
			var source_key := String(row.get(ROW_KEY, ""))
			if source_key != "" and counted_builds.has(source_key):
				continue
			counted_builds[source_key] = true
			builds += 1
			build_hands += crew
			build_wanted += int(row.get(ROW_BUILD_WANTED, crew))
	var roads := 0
	var scouts := 0
	for entry_variant in _entries(band):
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		var workers := int(entry.get("workers", 0))
		if workers <= 0:
			continue
		match String(entry.get("kind", "")).strip_edges().to_lower():
			HudConst.LABOR_KIND_BAND, HudConst.LABOR_KIND_TILE:
				build_hands += workers
				build_wanted += workers
				builds += 1
			WIRE_KIND_ROADWORK:
				roads += workers
			WIRE_KIND_SCOUT:
				scouts += workers
	var bench_variant: Variant = band.get(HudCraftingVocab.BAND_BENCH_KEY, {})
	var craft := int((bench_variant as Dictionary).get(HudCraftingVocab.BENCH_WORKERS_KEY, 0)) \
		if bench_variant is Dictionary else 0
	var idle := int(band.get("idle_workers", 0))

	var out: Array[Dictionary] = []
	if food_hands > 0:
		out.append(_kind(HudWorkTrailsVocab.KIND_FOOD, food_hands, food_wanted, true, food_rates, 0,
			HudStoresVocab.row_of(band, HudStoresVocab.GOOD_FOOD)))
		out.back()[KIND_JOBS] = food_jobs.keys()
	var material_ids: Array = material_hands.keys()
	material_ids.sort()
	for material_id in material_ids:
		if int(material_hands[material_id]) > 0:
			out.append(_kind(String(material_id), int(material_hands[material_id]),
				int(material_wanted[material_id]), true, material_rates[material_id], 0))
	var camp_hands := {
		HudWorkTrailsVocab.KIND_CRAFT: craft, HudWorkTrailsVocab.KIND_BUILD: build_hands,
		HudWorkTrailsVocab.KIND_ROADS: roads, HudWorkTrailsVocab.KIND_SCOUT: scouts,
		HudWorkTrailsVocab.KIND_IDLE: idle,
	}
	for kind_id in CAMP_KIND_ORDER:
		var hands := int(camp_hands[kind_id])
		if kind_id == HudWorkTrailsVocab.KIND_BUILD:
			if hands > 0 or builds > 0:
				out.append(_kind(kind_id, hands, build_wanted, true, {}, builds))
		elif hands > 0:
			out.append(_kind(kind_id, hands, hands, false, {}, 0))
	return out

static func _add_rates(into: Dictionary, row: Dictionary) -> void:
	for account_variant in row.get(ROW_ACCOUNTS, []):
		var account: Dictionary = account_variant
		var id := String(account[ACCOUNT_ID])
		into[id] = float(into.get(id, 0.0)) + float(account[ACCOUNT_RATE])

## `larder` is the band's own `provisions` store row (`{}` for a band whose stores the viewer does not hold): the food chip then
## shows the larder's NET, so it agrees with the Stores tab's trend arrow, and its tooltip states what is brought in and what is eaten.
static func _kind(kind_id: String, hands: int, wanted: int, has_wanted: bool, rates: Dictionary,
		builds: int, larder: Dictionary = {}) -> Dictionary:
	var label := kind_label(kind_id)
	var rate_parts: Array[String] = []
	# The main account first (the kind's own id), then every by-product in id order.
	var ids: Array = rates.keys()
	ids.sort()
	if rates.has(kind_id):
		ids.erase(kind_id)
		ids.push_front(kind_id)
	for id in ids:
		if float(rates[id]) >= RATE_MIN:
			rate_parts.append(HudWorkTrailsVocab.CHIP_RATE_FORMAT % [_format_rate(float(rates[id])), id])
	var chip_rate := ""
	var rate_warn := false
	var brings_eats := ""
	if kind_id == HudWorkTrailsVocab.KIND_FOOD and not larder.is_empty():
		var net := float(larder.get("net", 0.0))
		var eats := float(larder.get("use", 0.0))
		var food_word := HudStoresVocab.GOOD_FOOD_LABEL
		rate_warn = net < 0.0
		rate_parts.clear()
		# By-products only: the main account's figure is the net, stated in the chip and the sentence below.
		for id in ids:
			if id != kind_id and float(rates[id]) >= RATE_MIN:
				rate_parts.append(HudWorkTrailsVocab.CHIP_RATE_FORMAT % [_format_rate(float(rates[id])), id])
		chip_rate = (HudWorkTrailsVocab.CHIP_RATE_NEGATIVE_FORMAT if rate_warn else HudWorkTrailsVocab.CHIP_RATE_FORMAT) \
			% [_format_rate(net), food_word]
		brings_eats = HudWorkTrailsVocab.TOOLTIP_BRINGS_EATS_FORMAT % [_format_rate(net + eats), food_word, _format_rate(eats)]
	if kind_id == HudWorkTrailsVocab.KIND_BUILD:
		chip_rate = HudWorkTrailsVocab.CHIP_BUILDS_ONE if builds == 1 \
			else HudWorkTrailsVocab.CHIP_BUILDS_FORMAT % builds
	elif chip_rate == "" and not rate_parts.is_empty():
		chip_rate = rate_parts[0]
	var parts: Array[String] = [label]
	if has_wanted and wanted > hands:
		parts.append(HudWorkTrailsVocab.TOOLTIP_HANDS_OF_FORMAT % [hands, wanted])
	else:
		parts.append(HudWorkTrailsVocab.TOOLTIP_HANDS_ONE if hands == 1
			else HudWorkTrailsVocab.TOOLTIP_HANDS_FORMAT % hands)
	if kind_id == HudWorkTrailsVocab.KIND_BUILD and builds > 0:
		parts.append(HudWorkTrailsVocab.TOOLTIP_BUILDS_FORMAT % builds)
	if brings_eats != "":
		parts.append(brings_eats)
	if not rate_parts.is_empty():
		parts.append(HudWorkTrailsVocab.TOOLTIP_RATES_FORMAT % HudWorkTrailsVocab.TOOLTIP_RATE_JOIN.join(
			PackedStringArray(rate_parts)))
	if has_wanted and wanted > hands:
		parts.append(HudWorkTrailsVocab.TOOLTIP_WANTED_FORMAT % (wanted - hands))
	return {
		KIND_ID: kind_id, KIND_LABEL: label, KIND_COLOR: kind_color(kind_id),
		KIND_HANDS: hands, KIND_WANTED: wanted, KIND_HAS_WANTED: has_wanted and wanted > 0,
		KIND_RATE_TEXT: chip_rate, KIND_RATE_WARN: rate_warn, KIND_BUILDS: builds,
		KIND_TOOLTIP: HudWorkTrailsVocab.TOOLTIP_SEPARATOR.join(PackedStringArray(parts)),
	}

## Every hand on the ring, for the bar's total and the ring's proportions.
static func total_hands(kinds: Array) -> int:
	var total := 0
	for kind_variant in kinds:
		total += int((kind_variant as Dictionary).get(KIND_HANDS, 0))
	return total
