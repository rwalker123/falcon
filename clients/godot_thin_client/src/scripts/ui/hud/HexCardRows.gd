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
	var x := int(info.get("x", -1))
	var y := int(info.get("y", -1))
	if x >= 0 and y >= 0:
		model[V.MODEL_COORDS] = V.COORDS_FORMAT % [x, y]
	var work_rows: Array = info.get(V.INFO_WORK_ROWS, [])
	model[V.MODEL_TAGS] = _tags(info, work_rows)
	var rows: Array = model[V.MODEL_ROWS]
	_band_rows(info, rows)
	_remembered_rows(info, band_labor, rows)
	_herd_rows(info, rows)
	_patch_row(info, rows)
	_working_rows(info, rows)
	_work_rows(info, work_rows, rows)
	_trade_rows(info, rows)
	return model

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
	if info.has("river_edges") and int(info["river_edges"]) != 0:
		tags.append(_tag(V.TAG_RIVER, null, "", HudStyle.SIGNAL))
	if String(info.get("visibility_state", "")) == "discovered":
		tags.append(_tag(V.TAG_LAST_SEEN, null, "", HudStyle.INK_FAINT))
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

static func _herd_rows(info: Dictionary, rows: Array) -> void:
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
		rows.append(row)

static func _patch_row(info: Dictionary, rows: Array) -> void:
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
	rows.append(row)

static func _working_rows(info: Dictionary, rows: Array) -> void:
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

static func _work_rows(info: Dictionary, work_rows: Array, rows: Array) -> void:
	var bands := {}
	for work in work_rows:
		bands[String(work.get(WorkOverlayModel.ROW_BAND_NAME, ""))] = true
	for work in work_rows:
		var job := String(work.get(WorkOverlayModel.ROW_JOB, ""))
		var verb := String(V.JOB_VERBS.get(job, V.JOB_VERB_FALLBACK))
		var target := String(work.get(WorkOverlayModel.ROW_TARGET, ""))
		var building := bool(work.get(WorkOverlayModel.ROW_BUILDING, false))
		var build_name := String(work.get(WorkOverlayModel.ROW_BUILD_NAME, ""))
		if building:
			verb = V.BUILD_VERB
			if build_name != "":
				target = build_name
		var name: String = V.JOB_NAME_FORMAT % [verb, target.to_lower()] if target != "" else verb
		if bands.size() > 1:
			name = V.NAME_WITH_BAND_FORMAT % [name, String(work.get(WorkOverlayModel.ROW_BAND_NAME, ""))]
		var row := _row(V.ROW_KIND_WORK, work.get("sprite"), String(work.get("glyph", "")), name)
		var workers := int(work.get(WorkOverlayModel.ROW_WORKERS, 0))
		var wanted := maxi(int(work.get(WorkOverlayModel.ROW_WANTED, workers)), workers)
		var noun := _crew_noun(job, String(work.get(WorkOverlayModel.ROW_RING_KIND, "")), building, info)
		if building:
			workers = int(work.get(WorkOverlayModel.ROW_BUILD_CREW, workers))
			wanted = maxi(int(work.get(WorkOverlayModel.ROW_BUILD_WANTED, wanted)), workers)
		row[V.ROW_FIGURE] = V.CREW_OF_FORMAT % [workers, wanted, noun]
		row[V.ROW_BAR] = clampf(float(workers) / float(maxi(wanted, 1)), 0.0, 1.0)
		row[V.ROW_BAR_COLOR] = WorkOverlayModel.job_color(work)
		var mark := int(work.get(WorkOverlayModel.ROW_MARK, WorkOverlayModel.MARK_NONE))
		row[V.ROW_STATE] = String(work.get(WorkOverlayModel.ROW_MARK_TEXT, ""))
		row[V.ROW_STATE_COLOR] = WorkTrailsLayer.mark_color(mark)
		if bool(work.get(WorkOverlayModel.ROW_BUILDING, false)):
			_set_sub(row, V.BUILT_FORMAT % int(round(float(work.get(WorkOverlayModel.ROW_BUILD_PROGRESS, 0.0)) * 100.0)))
		elif bool(work.get(WorkOverlayModel.ROW_BAND_SELECTED, false)):
			_set_sub(row, String(work.get("rate_text", "")))
		rows.append(row)
