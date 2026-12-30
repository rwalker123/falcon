class_name ProductionSuggestionText
extends RefCounted

## **THE WORDS OF A "MAKE NEXT" ROW**, joined out of the sim's published suggestion and its offers — the
## consequence line, the hover's one line per source, the coming-up forecast, the build and bench wording.
## All-`static`; `herd_label_for_id` is handed in where a pen's species is named. Every figure is the sim's.

## The item's name — the sim's `displayName` on the item's offers, else the id (never blank).
static func item_name(item_id: String, offers: Array) -> String:
	var published := String(ProductionMakePicker.refusal_of(offers).get(HudCraftingVocab.OFFER_DISPLAY_NAME_KEY, ""))
	if published != "":
		return published
	return HudCraftingVocab.SUGGESTION_ITEM_FALLBACK_FORMAT % item_id

## A coming-up-only entry: the wear forecast alone put it here - no consumer is short today.
static func is_coming_up_only(suggestion: Dictionary) -> bool:
	return (suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, []) as Array).is_empty() \
		and int(suggestion.get(HudCraftingVocab.SUGGESTION_UPCOMING_COUNT_KEY, 0)) > 0

## `wear out in ~4 turns`: the published turns rounded UP, `~1 turn` at one.
static func wear_out_text(suggestion: Dictionary) -> String:
	var turns := maxi(1, ceili(float(suggestion.get(HudCraftingVocab.SUGGESTION_EXPIRES_IN_TURNS_KEY, 0.0))))
	if turns == 1:
		return HudCraftingVocab.SUGGESTION_WEAR_OUT_ONE
	return HudCraftingVocab.SUGGESTION_WEAR_OUT_FORMAT % turns

static func coming_up_tooltip(suggestion: Dictionary) -> String:
	var lead := int(suggestion.get(HudCraftingVocab.SUGGESTION_LEAD_TURNS_KEY, 0))
	if lead < 1:
		return ""
	if lead == 1:
		return HudCraftingVocab.SUGGESTION_COMING_UP_TOOLTIP_ONE
	return HudCraftingVocab.SUGGESTION_COMING_UP_TOOLTIP_FORMAT % lead

## **THE ONE CONSEQUENCE LINE**: a bench tool's saving first, a material's goods, a declared build's name,
## the work a turn, else who goes without. `offers` are the item's own (a material is told by its group).
static func consequence(suggestion: Dictionary, offers: Array, book: ProductionBook,
		herd_label_for_id: Callable, band_name_for_id: Callable = Callable()) -> String:
	var bench := bench_source(suggestion)
	if not bench.is_empty():
		return _bench_reason(suggestion, bench, book)
	if only_asked(suggestion):
		return _asked_consequence(suggestion, band_name_for_id)
	if is_material(offers):
		return _material_consequence(suggestion, offers, herd_label_for_id)
	var queued := first_build_source(suggestion)
	if not queued.is_empty():
		var builders := float(queued.get(HudCraftingVocab.SOURCE_WORKERS_WITHOUT_KEY, 0.0))
		if is_equal_approx(builders, 1.0):
			return HudCraftingVocab.SUGGESTION_BUILD_ONE_FORMAT % _build_label(queued, herd_label_for_id)
		return HudCraftingVocab.SUGGESTION_BUILD_FORMAT % [
			ProductionWidgets.amount_text(builders), _build_label(queued, herd_label_for_id)]
	var work := float(suggestion.get(HudCraftingVocab.SUGGESTION_WORK_PER_TURN_KEY, 0.0))
	if work > 0.0:
		return HudCraftingVocab.SUGGESTION_WORK_FORMAT % ProductionWidgets.amount_text(work)
	return HudCraftingVocab.SUGGESTION_WITHOUT_FORMAT % [
		ProductionWidgets.amount_text(float(suggestion.get(HudCraftingVocab.SUGGESTION_WORKERS_WITHOUT_KEY, 0.0))),
		_crew_noun(suggestion)]

## **EVERY SOURCE IS A NEIGHBOUR'S REQUEST** (#1079): the shortage is another band's, not a crew or a tile of this one.
static func only_asked(suggestion: Dictionary) -> bool:
	var sources: Array = suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, [])
	if sources.is_empty():
		return false
	for source in sources:
		if not (source is Dictionary) or not is_asked(source):
			return false
	return true

## **EVERY SOURCE IS THE BAND'S MILITIA** (#1077): the shortage is weapons for the militia, no crew of work.
static func only_militia(suggestion: Dictionary) -> bool:
	var sources: Array = suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, [])
	if sources.is_empty():
		return false
	for source in sources:
		if not (source is Dictionary) or not is_militia(source):
			return false
	return true

static func is_militia(source: Dictionary) -> bool:
	return String(source.get(HudCraftingVocab.SOURCE_KIND_KEY, "")) == HudCraftingVocab.SOURCE_KIND_MILITIA

static func is_asked(source: Dictionary) -> bool:
	return String(source.get(HudCraftingVocab.SOURCE_KIND_KEY, "")) == HudCraftingVocab.SOURCE_KIND_ASKED

static func _asker_name(source: Dictionary, band_name_for_id: Callable) -> String:
	if not band_name_for_id.is_valid():
		return HudFormat.ANOTHER_BAND_NAME
	return String(band_name_for_id.call(int(source.get(HudCraftingVocab.SOURCE_ASKED_BAND_KEY, 0))))

## `Ashfell needs 3`; with several askers `Ashfell and 1 more need 5` (the first asker named, the units summed and rounded up).
static func _asked_consequence(suggestion: Dictionary, band_name_for_id: Callable) -> String:
	var sources: Array = suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, [])
	var missing := 0.0
	for source in sources:
		missing += float((source as Dictionary).get(HudCraftingVocab.SOURCE_MISSING_UNITS_KEY, 0.0))
	var first := _asker_name(sources[0] as Dictionary, band_name_for_id)
	if sources.size() == 1:
		return HudCraftingVocab.SUGGESTION_ASKED_ONE_FORMAT % [first, ceili(missing)]
	return HudCraftingVocab.SUGGESTION_ASKED_MANY_FORMAT % [first, sources.size() - 1, ceili(missing)]

## `Ashfell: 3 needed, 6 people going without` - the people read as `1 person` at one.
static func _asked_line(source: Dictionary, band_name_for_id: Callable) -> String:
	var without := float(source.get(HudCraftingVocab.SOURCE_WORKERS_WITHOUT_KEY, 0.0))
	var people := HudCraftingVocab.SUGGESTION_ASKED_PERSON if is_equal_approx(without, 1.0) \
		else HudCraftingVocab.SUGGESTION_ASKED_PEOPLE_FORMAT % ProductionWidgets.amount_text(without)
	return HudCraftingVocab.SUGGESTION_ASKED_SOURCE_FORMAT % [_asker_name(source, band_name_for_id),
		ProductionWidgets.amount_text(float(source.get(HudCraftingVocab.SOURCE_MISSING_UNITS_KEY, 0.0))), people]

## Is this item a material the bench makes (a `stock` recipe), not a piece of equipment?
static func is_material(offers: Array) -> bool:
	return not offers.is_empty() and String((offers[0] as Dictionary).get(
		HudCraftingVocab.OFFER_GROUP_KEY, "")) == HudCraftingVocab.GROUP_STOCK

static func _material_consequence(suggestion: Dictionary, offers: Array, herd_label_for_id: Callable) -> String:
	var missing := 0.0
	for source_variant in suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, []):
		if source_variant is Dictionary:
			missing += float((source_variant as Dictionary).get(HudCraftingVocab.SOURCE_MISSING_UNITS_KEY, 0.0))
	var queued := first_build_source(suggestion)
	var subject := HudCraftingVocab.SUGGESTION_MATERIAL_TOP_JOB if queued.is_empty() \
		else _build_label(queued, herd_label_for_id)
	return HudCraftingVocab.SUGGESTION_MATERIAL_FORMAT % [ProductionWidgets.amount_text(missing),
		item_name("", offers), subject]

## **THE FIRST DECLARED-BUILD SOURCE, WHEN NOTHING ELSE IS SHORT** - `{}` unless the suggestion carries a
## `build` line and every line is a build line. Any take, site or pool source is the more urgent fact.
static func first_build_source(suggestion: Dictionary) -> Dictionary:
	var best := {}
	for source_variant in suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, []):
		if not (source_variant is Dictionary):
			continue
		var source: Dictionary = source_variant
		if String(source.get(HudCraftingVocab.SOURCE_KIND_KEY, "")) != HudCraftingVocab.SOURCE_KIND_BUILD:
			return {}
		if best.is_empty():
			best = source
	return best

## The bench source of a bench-tool suggestion, `{}` for any other (it is no worker going without).
static func bench_source(suggestion: Dictionary) -> Dictionary:
	for source_variant in suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, []):
		if source_variant is Dictionary and String((source_variant as Dictionary).get(
				HudCraftingVocab.SOURCE_KIND_KEY, "")) == HudCraftingVocab.SOURCE_KIND_BENCH:
			return source_variant
	return {}

## `Saves about 36 bench turns on tanning (takes 24 to make)` — whole turns off the two published floats; the
## source's `material` is the bench's CRAFT id, named by the craft track's own `display_name`.
static func _bench_reason(suggestion: Dictionary, source: Dictionary, book: ProductionBook) -> String:
	var saved := roundi(float(suggestion.get(HudCraftingVocab.SUGGESTION_BENCH_TURNS_SAVED_KEY, 0.0)))
	var build := roundi(float(suggestion.get(HudCraftingVocab.SUGGESTION_BENCH_BUILD_TURNS_KEY, 0.0)))
	var craft := book.craft_name(String(source.get(HudCraftingVocab.SOURCE_MATERIAL_KEY, ""))).to_lower()
	if craft == "":
		craft = HudCraftingVocab.SUGGESTION_BENCH_CRAFT_FALLBACK
	if saved == 1:
		return HudCraftingVocab.SUGGESTION_BENCH_SAVED_ONE_FORMAT % [craft, build]
	if build == 1:
		return HudCraftingVocab.SUGGESTION_BENCH_BUILD_ONE_FORMAT % [saved, craft]
	return HudCraftingVocab.SUGGESTION_BENCH_FORMAT % [saved, craft, build]

## The build's own name - its job and target, with no position. A herd build (a pen) carries its `fauna_id`
## and NO tile (the server leaves it at 0,0), so it is named by the herd's species, never by a position.
static func _build_label(source: Dictionary, herd_label_for_id: Callable) -> String:
	var fauna := String(source.get(HudCraftingVocab.SOURCE_FAUNA_ID_KEY, ""))
	if fauna != "" and String(source.get(HudCraftingVocab.SOURCE_JOB_KEY, "")) == SourceForecast.LABOR_KIND_HUNT:
		var species := String(herd_label_for_id.call(fauna)) if herd_label_for_id.is_valid() else ""
		if species == "" or species == fauna:
			return HudCraftingVocab.SUGGESTION_BUILD_PEN_UNNAMED
		return HudCraftingVocab.SUGGESTION_BUILD_PEN_FORMAT % species.to_lower()
	return HudWorkVocab.build_site_subject(String(source.get(HudCraftingVocab.SOURCE_JOB_KEY, "")),
		int(source.get(HudCraftingVocab.SOURCE_TARGET_X_KEY, -1)),
		int(source.get(HudCraftingVocab.SOURCE_TARGET_Y_KEY, -1)), "")

## The crew noun for `N … without`: the job's own word where EVERY source shares one job that has one, else
## `workers` — a suggestion drawn from hunters and builders at once is about workers. A neighbour's request
## (kind `asked`, no job) is no crew, so it makes a mixed suggestion read `workers` too.
static func _crew_noun(suggestion: Dictionary) -> String:
	if only_militia(suggestion):
		return HudCraftingVocab.MILITIA_NOUN
	var noun := ""
	for source_variant in suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, []):
		if not (source_variant is Dictionary):
			continue
		var this := job_crew_noun(String((source_variant as Dictionary).get(HudCraftingVocab.SOURCE_JOB_KEY, "")))
		if this == "" or (noun != "" and this != noun):
			return HudCraftingVocab.SUGGESTION_WORKER_NOUN
		noun = this
	return noun.to_lower() if noun != "" else HudCraftingVocab.SUGGESTION_WORKER_NOUN

static func job_crew_noun(job: String) -> String:
	match job:
		SourceForecast.LABOR_KIND_HUNT:
			return HudComposeVocab.HUNT_CREW_LABEL
		SourceForecast.LABOR_KIND_FORAGE:
			return HudComposeVocab.HARVEST_CREW_LABEL
	return ""

## **THE SOURCES, ONE LINE EACH, ON THE ROW'S HOVER.**
static func tooltip(suggestion: Dictionary, material: bool, book: ProductionBook,
		band_name_for_id: Callable = Callable()) -> String:
	var lines: Array[String] = []
	for source_variant in suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, []):
		if not (source_variant is Dictionary):
			continue
		if String((source_variant as Dictionary).get(HudCraftingVocab.SOURCE_KIND_KEY, "")) \
				== HudCraftingVocab.SOURCE_KIND_BENCH:
			lines.append(_bench_reason(suggestion, source_variant, book))
		elif is_asked(source_variant):
			lines.append(_asked_line(source_variant, band_name_for_id))
		else:
			lines.append(_source_line(source_variant, material))
	return HudCraftingVocab.SUGGESTION_TOOLTIP_SEPARATOR.join(lines)

static func _source_line(source: Dictionary, material: bool) -> String:
	var job := String(source.get(HudCraftingVocab.SOURCE_JOB_KEY, ""))
	var who := job_crew_noun(job)
	if is_militia(source):
		who = HudCraftingVocab.MILITIA_SOURCE_NAME
	elif who == "":
		who = _job_source_name(job)
	# A kind this client has no words for still names itself: never a blank before the colon.
	if who == "":
		who = String(source.get(HudCraftingVocab.SOURCE_KIND_KEY, "")).capitalize()
	var fauna := String(source.get(HudCraftingVocab.SOURCE_FAUNA_ID_KEY, ""))
	var kind := String(source.get(HudCraftingVocab.SOURCE_KIND_KEY, ""))
	if fauna != "":
		who = HudCraftingVocab.SUGGESTION_SOURCE_ON_FAUNA_FORMAT % [who, fauna.capitalize()]
	elif kind != HudCraftingVocab.SOURCE_KIND_POOL and not is_militia(source) and job != "" \
			and _source_names_a_tile(job):
		who = HudCraftingVocab.SUGGESTION_SOURCE_AT_TILE_FORMAT % [who,
			int(source.get(HudCraftingVocab.SOURCE_TARGET_X_KEY, 0)),
			int(source.get(HudCraftingVocab.SOURCE_TARGET_Y_KEY, 0))]
	var material_id := String(source.get(HudCraftingVocab.SOURCE_MATERIAL_KEY, ""))
	if material_id != "":
		who = HudCraftingVocab.SUGGESTION_SOURCE_MATERIAL_FORMAT % [who, material_id]
	if kind == HudCraftingVocab.SOURCE_KIND_SITE:
		who = HudCraftingVocab.SUGGESTION_SOURCE_KEEPING_FORMAT % who
	var missing := ProductionWidgets.amount_text(float(source.get(HudCraftingVocab.SOURCE_MISSING_UNITS_KEY, 0.0)))
	if material:
		return HudCraftingVocab.SUGGESTION_MATERIAL_SOURCE_FORMAT % [who, missing]
	var line := HudCraftingVocab.SUGGESTION_SOURCE_FORMAT % [who, missing,
		ProductionWidgets.amount_text(float(source.get(HudCraftingVocab.SOURCE_WORKERS_WITHOUT_KEY, 0.0)))]
	var work := float(source.get(HudCraftingVocab.SOURCE_WORK_PER_TURN_KEY, 0.0))
	if work > 0.0:
		line += HudCraftingVocab.SUGGESTION_SOURCE_WORK_FORMAT % ProductionWidgets.amount_text(work)
	return line

## A source's name where no crew noun exists: the role card's own name for the band-wide roles and the road
## pool, else the job token as it arrives, capitalised.
static func _job_source_name(job: String) -> String:
	match job:
		HudConst.LABOR_KIND_ROADWORK:
			return HudWorkVocab.ROLE_NAME_ROADWORK
		HudConst.LABOR_KIND_SCOUT:
			return HudWorkVocab.ROLE_NAME_SCOUT
		HudConst.LABOR_KIND_WARRIOR:
			return HudWorkVocab.ROLE_NAME_WARRIOR
	return job.capitalize()

## A site or take row is worked AT a tile; a band-wide role (`scout`, `warrior`) carries no target.
static func _source_names_a_tile(job: String) -> bool:
	return job != HudConst.LABOR_KIND_SCOUT and job != HudConst.LABOR_KIND_WARRIOR

## `Short 6.0 wood` — the sim's `short` formatted to one decimal, never summed or recomputed. With a
## `tail_format`, `for all N` follows ONCE after the joined parts.
static func shortfall_text(rows: Variant, tail_format: String = "", count: int = 0) -> String:
	if not (rows is Array):
		return ""
	var parts: Array[String] = []
	for row_variant in rows:
		if row_variant is Dictionary:
			var row: Dictionary = row_variant
			parts.append(HudCraftingVocab.SHORTFALL_PART_FORMAT % [
				ProductionWidgets.short_text(float(row.get(HudCraftingVocab.SHORTFALL_SHORT_KEY, 0.0))),
				String(row.get(HudCraftingVocab.SHORTFALL_MATERIAL_ID_KEY, ""))])
	if parts.is_empty():
		return ""
	var joined := HudCraftingVocab.SHORTFALL_PART_SEPARATOR.join(parts)
	if tail_format == "":
		return joined
	return tail_format % [joined, count] if tail_format.contains("%d") else tail_format % joined

## "Auto skipped - back when <materials> is in" for ONE item, off the item's suggested offer's `shortfalls`;
## the free-bench line when nothing is short.
static func auto_skipped_note(offers: Array) -> String:
	var materials: Array[String] = []
	var offer := ProductionMakePicker.refusal_of(offers)
	for row_variant in offer.get(HudCraftingVocab.OFFER_SHORTFALLS_KEY, []):
		if row_variant is Dictionary:
			materials.append(String((row_variant as Dictionary).get(HudCraftingVocab.SHORTFALL_MATERIAL_ID_KEY, "")))
	if materials.is_empty():
		return HudCraftingVocab.AUTO_SKIPPED_FREE
	return HudCraftingVocab.AUTO_SKIPPED_FORMAT % HudCraftingVocab.AUTO_SKIPPED_MATERIAL_SEPARATOR.join(materials)
