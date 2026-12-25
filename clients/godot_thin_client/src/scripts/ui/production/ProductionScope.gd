class_name ProductionScope
extends RefCounted

## **WHOSE PRODUCTION THE OVERLAY IS SHOWING** — the whole people, a tribe (a city is its tribe's
## entry, as `TribePicker` lists it), or one band. All-`static`, stateless: every reader takes the
## roster as a parameter, the `TribeRoster` shape. A scope is a small Dictionary so it can be held,
## compared and handed across without a class.

const KEY_KIND := "kind"
const KEY_TRIBE_ID := "tribe_id"
const KEY_ENTITY := "entity"
const KEY_LABEL := "label"
const KEY_INDENT := "indent"

const KIND_WHOLE := "whole"
const KIND_TRIBE := "tribe"
const KIND_BAND := "band"

const NO_ENTITY := -1

static func whole() -> Dictionary:
	return {KEY_KIND: KIND_WHOLE, KEY_TRIBE_ID: HudTribeVocab.NO_TRIBE, KEY_ENTITY: NO_ENTITY}

static func of_tribe(tribe_id: int) -> Dictionary:
	return {KEY_KIND: KIND_TRIBE, KEY_TRIBE_ID: tribe_id, KEY_ENTITY: NO_ENTITY}

static func of_band(entity: int) -> Dictionary:
	return {KEY_KIND: KIND_BAND, KEY_TRIBE_ID: HudTribeVocab.NO_TRIBE, KEY_ENTITY: entity}

static func kind_of(scope: Dictionary) -> String:
	return String(scope.get(KEY_KIND, KIND_WHOLE))

static func is_band(scope: Dictionary) -> bool:
	return kind_of(scope) == KIND_BAND

static func is_tribe(scope: Dictionary) -> bool:
	return kind_of(scope) == KIND_TRIBE

static func entity_of(scope: Dictionary) -> int:
	return int(scope.get(KEY_ENTITY, NO_ENTITY))

static func tribe_of(scope: Dictionary) -> int:
	return int(scope.get(KEY_TRIBE_ID, HudTribeVocab.NO_TRIBE))

static func same(a: Dictionary, b: Dictionary) -> bool:
	return kind_of(a) == kind_of(b) and tribe_of(a) == tribe_of(b) and entity_of(a) == entity_of(b)

## The bands a scope covers, in roster order for a whole people and in the sim's order for a tribe.
static func members(scope: Dictionary, bands: Array) -> Array:
	match kind_of(scope):
		KIND_TRIBE:
			return TribeRoster.members(bands, tribe_of(scope))
		KIND_BAND:
			for band in bands:
				if band is Dictionary and int((band as Dictionary).get("entity", NO_ENTITY)) == entity_of(scope):
					return [band]
			return []
	return bands.duplicate()

## **THE SCOPE THE ROSTER ACTUALLY SUPPORTS.** A scope naming a band or tribe that has left the roster
## falls back to the whole people, and a people with ONE band is always scoped to that band — a
## dropdown of one entry and a whole-people view of one place would be two names for one thing.
static func normalize(scope: Dictionary, bands: Array) -> Dictionary:
	if bands.size() == 1 and bands[0] is Dictionary:
		return of_band(int((bands[0] as Dictionary).get("entity", NO_ENTITY)))
	if kind_of(scope) != KIND_WHOLE and members(scope, bands).is_empty():
		return whole()
	return scope

## **THE SCOPE A PLAYER BAND'S SELECTION OPENS ON**: that band, else the whole people.
static func for_selection(selected_band: Dictionary, bands: Array) -> Dictionary:
	if selected_band.is_empty():
		return normalize(whole(), bands)
	return normalize(of_band(int(selected_band.get("entity", NO_ENTITY))), bands)

## The whole scope's name — "<Name> faction", resolved on every call so a name table that arrives late
## renames the dropdown, the panel titles and the back links; "Entire faction" while the store has no row.
static func whole_label() -> String:
	var faction := FactionNames.name_of(HudConst.PLAYER_FACTION_ID)
	if faction == "":
		return HudProductionVocab.SCOPE_WHOLE_FALLBACK
	return HudProductionVocab.SCOPE_WHOLE_FORMAT % faction

## The name on the dropdown's face.
static func name_of(scope: Dictionary, bands: Array) -> String:
	match kind_of(scope):
		KIND_TRIBE:
			return TribePicker.face_of(bands, {}, tribe_of(scope))
		KIND_BAND:
			for band in members(scope, bands):
				return TribeRoster.band_label(band)
	return whole_label()

## **THE DROPDOWN'S ENTRIES**: the whole people first, then exactly what the Production overlay's picker
## lists (`TribePicker.entries` — a tribe stands in for its members with a fold beside it).
static func entries(bands: Array, fold_open: bool) -> Array[Dictionary]:
	var out: Array[Dictionary] = [{KEY_LABEL: whole_label(), KEY_KIND: KIND_WHOLE,
		KEY_TRIBE_ID: HudTribeVocab.NO_TRIBE, KEY_ENTITY: NO_ENTITY, KEY_INDENT: 0}]
	for entry in TribePicker.entries(bands, fold_open):
		var is_tribe_entry := String(entry[TribePicker.ENTRY_KIND]) == TribePicker.ENTRY_KIND_TRIBE
		out.append({
			KEY_LABEL: String(entry[TribePicker.ENTRY_LABEL]),
			KEY_KIND: KIND_TRIBE if is_tribe_entry else KIND_BAND,
			KEY_TRIBE_ID: int(entry.get(TribePicker.ENTRY_TRIBE_ID, HudTribeVocab.NO_TRIBE)),
			KEY_ENTITY: int(entry.get(TribePicker.ENTRY_ENTITY, NO_ENTITY)),
			KEY_INDENT: int(entry[TribePicker.ENTRY_INDENT]),
		})
	return out

## The scope an entry stands for.
static func of_entry(entry: Dictionary) -> Dictionary:
	match String(entry.get(KEY_KIND, KIND_WHOLE)):
		KIND_TRIBE:
			return of_tribe(int(entry.get(KEY_TRIBE_ID, HudTribeVocab.NO_TRIBE)))
		KIND_BAND:
			return of_band(int(entry.get(KEY_ENTITY, NO_ENTITY)))
	return whole()

## **THE ARROWS WALK** the top-level entries — the whole people, then each tribe/city/lone band in the
## order the switcher lists them. Once ONE MEMBER of a tribe is the scope they walk that tribe's
## members instead; the dropdown is the way back out. A step off either end wraps.
static func walk(scope: Dictionary, bands: Array, delta: int) -> Dictionary:
	if is_band(scope):
		for band in members(scope, bands):
			if TribeRoster.is_member(band):
				var siblings := TribeRoster.members(bands, TribeRoster.tribe_id_of(band))
				var at := 0
				for i in range(siblings.size()):
					if int((siblings[i] as Dictionary).get("entity", NO_ENTITY)) == entity_of(scope):
						at = i
				return of_band(int((siblings[posmod(at + delta, siblings.size())] as Dictionary).get(
					"entity", NO_ENTITY)))
	var subjects := TribeRoster.subjects(bands)
	# Index 0 is the whole people; subject `i` is index `i + 1`.
	var here := 0
	if is_tribe(scope):
		here = TribeRoster.subject_index_of_tribe(subjects, tribe_of(scope)) + 1
	elif is_band(scope):
		here = TribeRoster.subject_index_of_band(subjects, entity_of(scope)) + 1
	var next := posmod(here + delta, subjects.size() + 1)
	if next == 0:
		return whole()
	var subject: Dictionary = subjects[next - 1]
	if String(subject[TribeRoster.SUBJECT_KIND]) == TribeRoster.SUBJECT_BAND:
		return of_band(int((subject[TribeRoster.SUBJECT_BAND_DICT] as Dictionary).get("entity", NO_ENTITY)))
	if TribeRoster.subject_tribe_id(subject) != HudTribeVocab.NO_TRIBE:
		return of_tribe(TribeRoster.subject_tribe_id(subject))
	# A lone-ward city (no tribe behind it) opens its one ward.
	return of_band(int((subject[TribeRoster.SUBJECT_MEMBERS][0] as Dictionary).get("entity", NO_ENTITY)))

# ---- the scope's mark -------------------------------------------------------------------------------
## **THE ICON FOR A SCOPE, ONE HELPER — no surface picks its own.** A band wears its settlement stage's art
## (`StageSprites.for_stage`, falling back to the stage's own glyph), so a camp shows a camp. A tribe wears the
## `chief` mark, except a city, which keeps its stage art. The whole people has none. `mark_*` answers
## `{texture, glyph}` (either may be empty), `icon_control` draws it, drawn untinted.

const CITY_STAGE_ID := "city"
const MARK_TEXTURE := "texture"
const MARK_GLYPH := "glyph"

static func no_mark() -> Dictionary:
	return {MARK_TEXTURE: null, MARK_GLYPH: ""}

## A band's own mark: the art of ITS stage (never its tribe's), else the stage's glyph.
static func mark_of_band(band: Dictionary) -> Dictionary:
	var art := StageSprites.for_stage(String(band.get("settlement_stage_id", "")).strip_edges())
	return {MARK_TEXTURE: art, MARK_GLYPH: "" if art != null else String(band.get("settlement_stage_icon", "")).strip_edges()}

## The tribe's own stage, from any member's published `tribe_settlement_stage_id`.
static func tribe_stage_id(bands: Array, tribe_id: int) -> String:
	for band in TribeRoster.members(bands, tribe_id):
		var id := String((band as Dictionary).get("tribe_settlement_stage_id", "")).strip_edges()
		if id != "":
			return id
	return ""

static func mark_of_scope(scope: Dictionary, bands: Array) -> Dictionary:
	match kind_of(scope):
		KIND_BAND:
			for band in members(scope, bands):
				return mark_of_band(band)
		KIND_TRIBE:
			if tribe_stage_id(bands, tribe_of(scope)) == CITY_STAGE_ID:
				return {MARK_TEXTURE: StageSprites.for_stage(CITY_STAGE_ID), MARK_GLYPH: ""}
			return {MARK_TEXTURE: HudSprites.for_mark(HudProductionVocab.TRIBE_MARK_ID), MARK_GLYPH: ""}
	return no_mark()

static func has_mark(mark: Dictionary) -> bool:
	return mark.get(MARK_TEXTURE, null) != null or String(mark.get(MARK_GLYPH, "")) != ""

## The mark as a control `size` px square; `null` for none.
static func mark_control(mark: Dictionary, size: float) -> Control:
	var art: Variant = mark.get(MARK_TEXTURE, null)
	if art is Texture2D:
		var rect := TextureRect.new()
		rect.texture = art
		rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		rect.custom_minimum_size = Vector2.ONE * size
		rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rect.set_meta(HudProductionVocab.SCOPE_ICON_META, true)
		return rect
	var glyph := String(mark.get(MARK_GLYPH, ""))
	if glyph == "":
		return null
	var label := Label.new()
	label.text = glyph
	label.add_theme_font_size_override("font_size", int(size * HudProductionVocab.SCOPE_GLYPH_SCALE))
	label.custom_minimum_size = Vector2.ONE * size
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.set_meta(HudProductionVocab.SCOPE_ICON_META, true)
	return label

static func icon_control(scope: Dictionary, bands: Array, size: float) -> Control:
	return mark_control(mark_of_scope(scope, bands), size)

static func band_icon(band: Dictionary, size: float) -> Control:
	return mark_control(mark_of_band(band), size)

## The mark wearing `text`: `[icon] text` as one row, or the text alone when there is no mark.
static func with_icon(icon: Control, text: Control) -> Control:
	if icon == null:
		return text
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudProductionVocab.ROW_SEPARATION)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)
	row.add_child(text)
	return row

## A picker entry's glyph, for a mark that is a glyph and not art.
static func entry_glyph(scope: Dictionary, bands: Array) -> String:
	return String(mark_of_scope(scope, bands).get(MARK_GLYPH, ""))

## A picker entry's art.
static func icon_texture(scope: Dictionary, bands: Array) -> Texture2D:
	return mark_of_scope(scope, bands).get(MARK_TEXTURE, null)
