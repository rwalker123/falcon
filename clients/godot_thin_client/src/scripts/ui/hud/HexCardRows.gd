class_name HexCardRows

## The hex card's STATELESS row producer: the hover payload `MapView` builds when the hovered hex
## changes goes in, a model (header, tags, rows) comes out. It holds no node and no state, so the
## card (`HexCard`) is a pure function of it and #1031 can give each row an action through the
## `action` slot without rebuilding the card. Fog is not re-decided here: it shows what the
## fog-filtered payload already leaves — a discovered tile carries no herds, patch stock or work rows.

const V := preload("res://src/scripts/ui/hud/hud_hex_card_vocab.gd")

static func build(info: Dictionary, band_labor: HudBandLaborState) -> Dictionary:
	var model := {
		V.MODEL_HEADER: String(info.get("terrain_label", "")),
		V.MODEL_COORDS: "",
		V.MODEL_TAGS: [],
		V.MODEL_ROWS: [],
	}
	if String(info.get("visibility_state", "")) == HudConst.VISIBILITY_UNEXPLORED:
		model[V.MODEL_HEADER] = HudConst.TILE_SIGHT_UNEXPLORED
	var x := int(info.get("x", -1))
	var y := int(info.get("y", -1))
	if x >= 0 and y >= 0:
		model[V.MODEL_COORDS] = V.COORDS_FORMAT % [x, y]
	var work_rows: Array = info.get(V.INFO_WORK_ROWS, [])
	model[V.MODEL_TAGS] = _tags(info, work_rows)
	var rows: Array = model[V.MODEL_ROWS]
	_band_rows(info, rows)
	# The things the map draws on the hex (stores, a sacred site, a wonder) claim their build's work row before any source does.
	var claimed := {}
	_place_rows(info, band_labor, work_rows, claimed, rows)
	_remembered_rows(info, band_labor, rows)
	# ONE ROW PER SOURCE: a source being worked takes its work rows into its own row (the crew is the
	# figure and the bar, the stock moves to the second line); `claimed` marks the work rows taken, and only
	# a work row whose source has no row of its own here is drawn on its own.
	_herd_rows(info, work_rows, claimed, rows)
	_patch_row(info, work_rows, claimed, rows)
	_working_rows(info, work_rows, claimed, rows)
	_work_rows(info, work_rows, claimed, rows)
	_trade_rows(info, rows)
	_ground_rows(info, rows)
	return model

## **WHAT THE MAP DRAWS ON THE HEX THAT IS NOT A BAND, A HERD OR A SOURCE**: each store (with what it holds, or how far it is built),
## the sacred site (a Monument where one stands) and a wonder. Each is drawn from the same list and test the living land and the secondary
## markers use, so the card never names what the map does not show. Remembered ground gets the name and no figure.
static func _place_rows(info: Dictionary, band_labor: HudBandLaborState, work_rows: Array, claimed: Dictionary, rows: Array) -> void:
	var x := int(info.get("x", -1))
	var y := int(info.get("y", -1))
	var seen := String(info.get("visibility_state", "")) != HudConst.VISIBILITY_DISCOVERED
	for place in info.get(V.INFO_STORES, []):
		var kind_name := String(HudStorageVocab.STORE_NAMES.get(String(place["store"]), ""))
		var row := _row(V.ROW_KIND_STORE, HudSprites.for_mark(String(HudStorageVocab.STORE_ART.get(String(place["store"]), ""))), "", kind_name)
		var improvement := band_labor.tile_improvement_at(x, y, String(place["branch"])) if band_labor != null else {}
		if bool(place.get("going", false)):
			var percent := HudFormat.progress_percent(float(place.get("progress", 0.0)))
			var repair := SourceForecast.build_is_repair(improvement, SourceForecast.BARE_SOURCE_PREFIX)
			# The builders are the source row's own `builders_staffed`, as the work rows' build crew is.
			var repairing := SourceForecast.build_crew_staffed(improvement, SourceForecast.BARE_SOURCE_PREFIX) > 0
			row[V.ROW_FIGURE] = ((V.BEING_REPAIRED_FORMAT if repairing else V.NEEDS_REPAIR_FORMAT) if repair else V.BUILT_FORMAT) % percent
			row[V.ROW_BAR] = clampf(float(place.get("progress", 0.0)), 0.0, 1.0)
			row[V.ROW_BAR_COLOR] = HudStyle.DANGER if bool(place.get("stalled", false)) else HudStyle.HEALTHY
			_apply_work(row, _claim(work_rows, claimed, func(work: Dictionary) -> bool:
				return bool(work.get(WorkOverlayModel.ROW_BUILDING, false)) \
					and String(work.get(WorkOverlayModel.ROW_BUILD_NAME, "")).to_lower() == kind_name.to_lower()), info)
		elif seen:
			_stored_figure(row, improvement)
			# A store nobody keeps still holds what it held: the card says it is falling in, in the Work tab's words.
			if HudWorkVocab.falls_in(improvement):
				_set_sub(row, HudWorkVocab.falls_in_text(improvement), HudStyle.WARN)
				row[V.ROW_BAR_COLOR] = HudStyle.WARN
			elif HudWorkVocab.is_falling(improvement):
				# Empty, so no turns to count: the normal stored line, in the warning colour.
				row[V.ROW_BAR_COLOR] = HudStyle.WARN
		rows.append(row)
	if bool(info.get(V.INFO_SACRED, false)):
		var monument := band_labor != null and _holds_rung(band_labor, x, y, V.MONUMENT_RUNG)
		var icon: Variant = BeliefSprites.urn()
		var sacred := _row(V.ROW_KIND_SACRED, icon, BandOverlayRenderer.ANCESTORS_GLYPH if icon == null else "",
			V.MONUMENT_NAME if monument else V.SACRED_NAME)
		rows.append(sacred)
	var wonder := String(info.get("site_name", ""))
	if wonder != "":
		var site_id := String(info.get(V.INFO_WONDER_ID, ""))
		var sprite: Variant = WonderSprites.for_site_id(site_id)
		var glyph := String(info.get(V.INFO_WONDER_GLYPH, ""))
		# The map draws a wonder only when it has art or a glyph; the card names no more than it shows.
		if sprite != null or glyph != "":
			rows.append(_row(V.ROW_KIND_WONDER, sprite, "" if sprite != null else glyph, wonder))

static func _holds_rung(band_labor: HudBandLaborState, x: int, y: int, rung: String) -> bool:
	for row in band_labor.tile_improvements():
		if row is Dictionary and int(row.get("tile_x", -1)) == x and int(row.get("tile_y", -1)) == y \
				and String(row.get("current_rung", "")) == rung:
			return true
	return false

## `3 / 400 stored` with the bar as how full it is, the Work tab's words. A store the sim publishes no contents for (another
## people's) gets neither.
static func _stored_figure(row: Dictionary, improvement: Dictionary) -> void:
	var capacity := float(improvement.get("store_capacity", 0.0))
	if capacity <= 0.0:
		return
	row[V.ROW_FIGURE] = HudWorkVocab.WORK_ROW_STORED_FORMAT % [HudWorkVocab.stored_amount(improvement), int(roundf(capacity))]
	row[V.ROW_BAR] = clampf(float(HudWorkVocab.stored_amount(improvement)) / capacity, 0.0, 1.0)
	var warn := HudWorkVocab.stored_line_is_warn(improvement)
	row[V.ROW_BAR_COLOR] = HudStyle.WARN if warn else HudStyle.HEALTHY

## The herds whose next-ground mark is drawn on this hex (`SecondaryMarkerRenderer.herds_bound_for`).
static func _ground_rows(info: Dictionary, rows: Array) -> void:
	for herd in info.get(V.INFO_GROUND_HERDS, []):
		var face := SecondaryMarkerRenderer.face_for_herd(herd)
		var row := _row(V.ROW_KIND_GROUND, face.get("sprite"), String(face.get("glyph", "")),
			SourceForecast.herd_display_name(herd))
		_set_sub(row, V.GROUND_SUB)
		rows.append(row)

## The selected band's Trade rows (`WorkTradeModel.card_rows`): its goods split on its own hex, and a trade
## party's cargo and destination on the party's.
static func _trade_rows(info: Dictionary, rows: Array) -> void:
	for entry in info.get(V.INFO_TRADE_ROWS, []):
		var row := _row(V.ROW_KIND_TRADE, HudSprites.for_mark(WorkOverlayModel.ICON_TRADE), "",
			String(entry[WorkTradeModel.CARD_NAME]))
		row[V.ROW_FIGURE] = String(entry[WorkTradeModel.CARD_FIGURE])
		_set_sub(row, String(entry[WorkTradeModel.CARD_SUB]))
		rows.append(row)

# ---- tags --------------------------------------------------------------------------------------------

static func _tags(info: Dictionary, work_rows: Array) -> Array:
	var tags: Array = []
	var food := String(info.get("food_module_label", ""))
	if food != "" and food != "None":
		var face := SecondaryMarkerRenderer.face_for_food_site({"module": String(info.get("food_module", "")),
			"terrain_id": int(info.get("terrain_id", -1))})
		tags.append(_tag(food, face.get("sprite"), String(face.get("glyph", "")), HudStyle.INK_DIM))
	if info.has("temperature"):
		tags.append(_tag(V.TAG_TEMPERATURE_FORMAT % int(round(float(info["temperature"]))), null, "", HudStyle.INK_DIM))
	if info.has("relative_height"):
		tags.append(_tag(V.TAG_HEIGHT_FORMAT % int(info["relative_height"]), null, "", HudStyle.INK_DIM))
	if info.has("river_edges") and int(info["river_edges"]) != 0:
		tags.append(_tag(V.TAG_RIVER, null, "", HudStyle.SIGNAL))
	if String(info.get("visibility_state", "")) == "discovered":
		tags.append(_tag(V.TAG_LAST_SEEN, null, "", HudStyle.INK_FAINT))
	for point_name in info.get("muster_names", []):
		tags.append(_tag(HudMusterVocab.TAG_FORMAT % String(point_name), null, "", HudStyle.INK))
	var seen_bands := {}
	for row in work_rows:
		var band_name := String(row.get(WorkOverlayModel.ROW_BAND_NAME, ""))
		if band_name == "" or seen_bands.has(band_name):
			continue
		seen_bands[band_name] = true
		tags.append(_tag(band_name, StageSprites.for_stage(String(row.get(WorkOverlayModel.ROW_BAND_STAGE, ""))), "", HudStyle.INK))
	return tags

static func _tag(text: String, icon: Variant, glyph: String, color: Color) -> Dictionary:
	return {V.TAG_TEXT: text, V.TAG_ICON: icon, V.TAG_GLYPH: glyph, V.TAG_COLOR: color}

# ---- rows --------------------------------------------------------------------------------------------

static func _row(kind: String, icon: Variant, glyph: String, name: String) -> Dictionary:
	return {
		V.ROW_KIND: kind, V.ROW_ICON: icon, V.ROW_GLYPH: glyph, V.ROW_NAME: name,
		V.ROW_STATE: "", V.ROW_STATE_COLOR: HudStyle.INK_DIM, V.ROW_FIGURE: "",
		V.ROW_BAR: V.NO_BAR, V.ROW_BAR_COLOR: HudStyle.INK_DIM,
		V.ROW_SUB: "", V.ROW_SUB_FULL: "", V.ROW_SUB_COLOR: HudStyle.INK_DIM,
		V.ROW_NAME_ICON: null, V.ROW_TIP: "",
		V.ROW_ACTION: {},
	}

static func _set_sub(row: Dictionary, text: String, color: Color = HudStyle.INK_DIM) -> void:
	row[V.ROW_SUB] = text
	row[V.ROW_SUB_FULL] = text
	row[V.ROW_SUB_COLOR] = color

static func _band_rows(info: Dictionary, rows: Array) -> void:
	for unit in info.get("units", []):
		var view := HudFormat.settlement_stage_view(unit)
		var row := _row(V.ROW_KIND_BAND, StageSprites.for_stage(String(view.get("id", ""))), "", HudFormat.band_name(unit))
		row[V.ROW_FIGURE] = String(view.get("label", ""))
		rows.append(row)

static func _remembered_rows(info: Dictionary, band_labor: HudBandLaborState, rows: Array) -> void:
	for tie in info.get("remembered_bands", []):
		if not (tie is Dictionary):
			continue
		var line := ConnectionsRoster.remembered_hover_line(tie, band_labor)
		var row := _row(V.ROW_KIND_REMEMBERED, null, "", String(tie.get("subject_name", "")))
		_set_sub(row, line, HudStyle.INK_DIM)
		rows.append(row)

static func _herd_rows(info: Dictionary, work_rows: Array, claimed: Dictionary, rows: Array) -> void:
	for herd in info.get("herds", []):
		var face := SecondaryMarkerRenderer.face_for_herd(herd)
		var row := _row(V.ROW_KIND_HERD, face.get("sprite"), String(face.get("glyph", "")),
			SourceForecast.herd_display_name(herd))
		var biomass := float(herd.get("biomass", 0.0))
		var body_mass := float(herd.get("body_mass", 0.0))
		var capacity := float(herd.get("carrying_capacity", 0.0))
		var heads := SourceForecast.animal_count(biomass, body_mass)
		if heads != SourceForecast.ANIMAL_COUNT_NONE:
			row[V.ROW_FIGURE] = V.HERD_HEADS_FORMAT % heads
			var ceiling := SourceForecast.animal_count(capacity, body_mass)
			if capacity > 0.0 and ceiling != SourceForecast.ANIMAL_COUNT_NONE:
				row[V.ROW_TIP] = V.HERD_TIP_FORMAT % [heads, ceiling]
		if capacity > 0.0:
			row[V.ROW_BAR] = clampf(biomass / capacity, 0.0, 1.0)
			row[V.ROW_BAR_COLOR] = HudStyle.HEALTHY
		# Penned is the rung's icon on the name line, never a word.
		var enclosed := RungQuotes.enclosed_verb(herd)
		if enclosed != "" and RungQuotes.is_enclosed(herd):
			row[V.ROW_NAME_ICON] = HudSprites.for_policy(enclosed)
		var key := SecondaryMarkerRenderer.herd_key(String(herd.get("id", "")))
		var name := SourceForecast.herd_display_name(herd).strip_edges()
		_apply_work(row, _claim(work_rows, claimed, func(work: Dictionary) -> bool:
			return String(work.get(WorkOverlayModel.ROW_JOB, "")) == SourceForecast.LABOR_KIND_HUNT \
				and (String(work.get(WorkOverlayModel.ROW_KEY, "")) == key if work.has(WorkOverlayModel.ROW_KEY) \
					else String(work.get(WorkOverlayModel.ROW_TARGET, "")) == name)), info)
		rows.append(row)

static func _patch_row(info: Dictionary, work_rows: Array, claimed: Dictionary, rows: Array) -> void:
	var capacity := float(info.get("patch_carrying_capacity", 0.0))
	if capacity <= 0.0:
		return
	# The TILE panel's own test for "can anyone work this ground": a plant patch on a hex that is no
	# gathering site is not forage, and the card must not call it that while the panel says No forage.
	if not DetailFormat.tile_is_workable(info):
		return
	var face := SecondaryMarkerRenderer.face_for_food_site({"module": String(info.get("food_module", "")),
		"terrain_id": int(info.get("terrain_id", -1))})
	var name := String(info.get("food_module_label", ""))
	var row := _row(V.ROW_KIND_PATCH, face.get("sprite"), String(face.get("glyph", "")),
		name if name != "" and name != "None" else V.PATCH_NAME_FALLBACK)
	var fraction := clampf(float(info.get("patch_biomass", 0.0)) / capacity, 0.0, 1.0)
	row[V.ROW_TIP] = V.PATCH_TIP_FORMAT % int(round(fraction * 100.0))
	var rung_verb := ""
	if bool(info.get("patch_is_field", false)):
		rung_verb = SourceForecast.IMPROVEMENT_SOW
	elif bool(info.get("patch_is_cultivated", false)):
		rung_verb = SourceForecast.IMPROVEMENT_CULTIVATE
	if rung_verb != "":
		row[V.ROW_NAME_ICON] = HudSprites.for_policy(rung_verb)
	row[V.ROW_BAR] = fraction
	row[V.ROW_BAR_COLOR] = HudStyle.HEALTHY
	_apply_work(row, _claim(work_rows, claimed, func(work: Dictionary) -> bool:
		return String(work.get(WorkOverlayModel.ROW_JOB, "")) == SourceForecast.LABOR_KIND_FORAGE), info)
	rows.append(row)

static func _working_rows(info: Dictionary, work_rows: Array, claimed: Dictionary, rows: Array) -> void:
	for deposit in info.get("deposits", []):
		var material := HudDepositVocab.material_of(deposit)
		var face := SecondaryMarkerRenderer.face_for_material(material)
		var row := _row(V.ROW_KIND_WORKING, face.get("sprite"), String(face.get("glyph", "")), material.capitalize())
		var capacity := HudDepositVocab.capacity_of(deposit)
		var stock := HudDepositVocab.stock_of(deposit)
		row[V.ROW_FIGURE] = V.WORKING_LEFT_FORMAT % [int(round(stock)), material.to_lower()]
		if capacity > 0.0:
			row[V.ROW_BAR] = clampf(stock / capacity, 0.0, 1.0)
			row[V.ROW_BAR_COLOR] = HudStyle.work_material_color(material)
			row[V.ROW_TIP] = V.WORKING_TIP_FORMAT % [int(round(stock)), int(round(capacity))]
		var regrowth := _regrowth_per_turn(deposit)
		if regrowth >= V.REGROWTH_MIN:
			_set_sub(row, V.REGROWTH_FORMAT % String.num(regrowth, V.REGROWTH_DECIMALS))
		_apply_work(row, _claim(work_rows, claimed, func(work: Dictionary) -> bool:
			return String(work.get(WorkOverlayModel.ROW_JOB, "")) == HudConst.LABOR_KIND_EXTRACT \
				and String(work.get(WorkOverlayModel.ROW_RING_KIND, "")) == material), info)
		rows.append(row)

## What a renewing deposit regrows next turn: the sim's own sampled curve at the current stock where the
## wire carries one (`regrowth_samples`), else the logistic from the published rate. 0 at capacity and
## for a deposit that does not renew.
static func _regrowth_per_turn(deposit: Dictionary) -> float:
	var capacity := HudDepositVocab.capacity_of(deposit)
	if not HudDepositVocab.renews(deposit) or capacity <= 0.0:
		return 0.0
	var stock := HudDepositVocab.stock_of(deposit)
	var fraction := clampf(stock / capacity, 0.0, 1.0)
	var samples := HudDepositVocab.regrowth_samples_of(deposit)
	if SourceForecast.has_growth_curve(samples):
		return maxf(SourceForecast.regrowth_at(samples, fraction), 0.0)
	return maxf(HudDepositVocab.regrowth_rate_of(deposit) * stock * (1.0 - fraction), 0.0)

## The crew noun this HUD already uses for the job: hunters, harvesters, the branch's foresters or diggers
## (the sim's own renews fork picks the branch), builders for a build.
static func _crew_noun(job: String, material: String, building: bool, info: Dictionary) -> String:
	if building:
		return V.CREW_NOUN_BUILD
	if job == SourceForecast.LABOR_KIND_HUNT:
		return HudComposeVocab.HUNT_CREW_LABEL.to_lower()
	if job == SourceForecast.LABOR_KIND_FORAGE:
		return HudComposeVocab.HARVEST_CREW_LABEL.to_lower()
	for deposit in info.get("deposits", []):
		if HudDepositVocab.material_of(deposit) == material:
			var branch := HudDepositVocab.BRANCH_FORESTRY if HudDepositVocab.renews(deposit) else HudDepositVocab.BRANCH_EXTRACTION
			return HudDepositVocab.crew_noun(branch).to_lower()
	return V.CREW_NOUN_FALLBACK

## The work rows of this hex not already taken into their source's row (`claimed` holds their indices).
static func _work_rows(info: Dictionary, work_rows: Array, claimed: Dictionary, rows: Array) -> void:
	var bands := {}
	for work in work_rows:
		bands[String(work.get(WorkOverlayModel.ROW_BAND_NAME, ""))] = true
	for i in work_rows.size():
		if claimed.has(i):
			continue
		var work: Dictionary = work_rows[i]
		var job := String(work.get(WorkOverlayModel.ROW_JOB, ""))
		var verb := String(V.JOB_VERBS.get(job, V.JOB_VERB_FALLBACK))
		var target := String(work.get(WorkOverlayModel.ROW_TARGET, ""))
		var build_name := String(work.get(WorkOverlayModel.ROW_BUILD_NAME, ""))
		if bool(work.get(WorkOverlayModel.ROW_BUILDING, false)):
			verb = V.BUILD_VERB
			if build_name != "":
				target = build_name
		var name: String = V.JOB_NAME_FORMAT % [verb, target.to_lower()] if target != "" else verb
		if bands.size() > 1:
			name = V.NAME_WITH_BAND_FORMAT % [name, String(work.get(WorkOverlayModel.ROW_BAND_NAME, ""))]
		var row := _row(V.ROW_KIND_WORK, work.get("sprite"), String(work.get("glyph", "")), name)
		_apply_work(row, [work], info)
		rows.append(row)

## The work rows `matches` accepts that no source has taken yet, marked taken.
static func _claim(work_rows: Array, claimed: Dictionary, matches: Callable) -> Array:
	var out: Array = []
	for i in work_rows.size():
		if claimed.has(i) or not matches.call(work_rows[i]):
			continue
		claimed[i] = true
		out.append(work_rows[i])
	return out

## Put `works` (one source's work rows, one per band working it) on `row`: the crew is the figure and the
## bar, the attention state is the state, and the row's own figure (the stock) moves to the front of the
## second line, before what it already said, the build's progress and the selected band's rates.
static func _apply_work(row: Dictionary, works: Array, info: Dictionary) -> void:
	if works.is_empty():
		return
	var workers := 0
	var wanted := 0
	var build_crew := 0
	var shown_build_crew := 0
	var shown_build_wanted := 0
	var noun: String
	var parts: PackedStringArray = []
	for text in [String(row[V.ROW_FIGURE]), String(row[V.ROW_SUB_FULL])]:
		if text != "":
			parts.append(text)
	var state := ""
	var state_color: Color = row[V.ROW_STATE_COLOR]
	var work_job: Dictionary = {}
	var progress_parts: PackedStringArray = []
	var rate_parts: PackedStringArray = []
	for row_index in works.size():
		var work: Dictionary = works[row_index]
		var building := bool(work.get(WorkOverlayModel.ROW_BUILDING, false))
		var crew := int(work.get(WorkOverlayModel.ROW_WORKERS, 0))
		var want := maxi(int(work.get(WorkOverlayModel.ROW_WANTED, crew)), crew)
		# The build crew is the SOURCE's (`builders_staffed`), repeated on each band's row: counted once.
		var built_by := int(work.get(WorkOverlayModel.ROW_BUILD_CREW, 0))
		build_crew = maxi(build_crew, built_by)
		# A build row that publishes no crew of its own is staffed by the hands it shows.
		var shown_by := int(work.get(WorkOverlayModel.ROW_BUILD_CREW, crew))
		shown_build_crew = maxi(shown_build_crew, shown_by)
		shown_build_wanted = maxi(shown_build_wanted,
			maxi(int(work.get(WorkOverlayModel.ROW_BUILD_WANTED, want)), shown_by))
		workers += crew
		wanted = maxi(wanted, want)
		if work_job.is_empty() and crew > 0:
			work_job = work
		if row_index == 0:
			row[V.ROW_BAR_COLOR] = WorkOverlayModel.job_color(work)
		if state == "" and String(work.get(WorkOverlayModel.ROW_MARK_TEXT, "")) != "":
			state = String(work[WorkOverlayModel.ROW_MARK_TEXT])
			state_color = WorkTrailsLayer.mark_color(int(work.get(WorkOverlayModel.ROW_MARK, WorkOverlayModel.MARK_NONE)))
		if building:
			var percent := HudFormat.progress_percent(float(work.get(WorkOverlayModel.ROW_BUILD_PROGRESS, 0.0)))
			var build_name := String(work.get(WorkOverlayModel.ROW_BUILD_NAME, ""))
			# An unclaimed build row is already named for its build; a source row names it in the line.
			if bool(work.get(WorkOverlayModel.ROW_REPAIR, false)):
				progress_parts.append((V.BEING_REPAIRED_FORMAT if built_by > 0 else V.NEEDS_REPAIR_FORMAT) % percent)
			elif build_name != "" and String(row[V.ROW_KIND]) != V.ROW_KIND_WORK:
				progress_parts.append(V.BUILT_NAMED_FORMAT % [build_name, percent])
			else:
				progress_parts.append(V.BUILT_FORMAT % percent)
		if crew > 0 and bool(work.get(WorkOverlayModel.ROW_BAND_SELECTED, false)) \
				and String(work.get("rate_text", "")) != "":
			rate_parts.append(String(work["rate_text"]))
	# An unclaimed building row is a pure build site: its hands are the builders.
	var pure_build := String(row[V.ROW_KIND]) == V.ROW_KIND_WORK and bool(works[0].get(WorkOverlayModel.ROW_BUILDING, false))
	var has_work_crew := not work_job.is_empty() and not pure_build
	var lead: Dictionary = work_job if has_work_crew else works[0]
	if has_work_crew:
		noun = _crew_noun(String(lead.get(WorkOverlayModel.ROW_JOB, "")),
			String(lead.get(WorkOverlayModel.ROW_RING_KIND, "")), false, info)
		# The builders named once, only while some are staffed; the rung mark already shows the declared build.
		if build_crew > 0:
			parts.append(V.BUILD_CREW_CLAUSE_FORMAT % [build_crew, V.CREW_NOUN_BUILD])
	else:
		noun = _crew_noun(String(lead.get(WorkOverlayModel.ROW_JOB, "")),
			String(lead.get(WorkOverlayModel.ROW_RING_KIND, "")), bool(lead.get(WorkOverlayModel.ROW_BUILDING, false)), info)
		if bool(lead.get(WorkOverlayModel.ROW_BUILDING, false)):
			workers = shown_build_crew
			wanted = maxi(shown_build_wanted, shown_build_crew)
	# Every band on the source repeats the source's one progress figure: said once.
	if not pure_build:
		progress_parts.append_array(rate_parts)
	for text in progress_parts:
		if not parts.has(text):
			parts.append(text)
	row[V.ROW_FIGURE] = V.CREW_OF_FORMAT % [workers, wanted, noun]
	row[V.ROW_BAR] = clampf(float(workers) / float(maxi(wanted, 1)), 0.0, 1.0)
	row[V.ROW_STATE] = state
	row[V.ROW_STATE_COLOR] = state_color
	_set_sub(row, V.SUB_JOIN.join(parts))
