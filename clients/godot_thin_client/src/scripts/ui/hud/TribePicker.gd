class_name TribePicker
extends RefCounted

## **THE TRIBE ON A PICKER** - all-`static` (`.claude/rules/client/tribe-panel.md`). Once a player band is in a
## tribe, every list that picks "who" lists the TRIBE in place of its members, with its fold as the pulldown's last entry; opening the
## fold lists the members indented beneath it, and a lone band is listed on its own. The same entry list serves the
## tile card's `Band:` row and the Production overlay's picker, so the two cannot disagree about it.

const ENTRY_LABEL := "label"
const ENTRY_KIND := "kind"
const ENTRY_KIND_BAND := "band"
const ENTRY_KIND_TRIBE := "tribe"
const ENTRY_ENTITY := "entity"
const ENTRY_TRIBE_ID := "tribe_id"
const ENTRY_INDENT := "indent"

## The list's entries in picker order: `{label, kind, entity | tribe_id, indent}`. `fold_open` lists each
## tribe's members beneath it, indented; a closed fold lists the tribe alone.
static func entries(bands: Array, fold_open: bool) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for subject in TribeRoster.subjects(bands):
		if String(subject[TribeRoster.SUBJECT_KIND]) == TribeRoster.SUBJECT_BAND:
			var band: Dictionary = subject[TribeRoster.SUBJECT_BAND_DICT]
			out.append({ENTRY_LABEL: TribeRoster.band_label(band), ENTRY_KIND: ENTRY_KIND_BAND,
				ENTRY_ENTITY: int(band.get("entity", -1)), ENTRY_INDENT: 0})
			continue
		var is_city := String(subject[TribeRoster.SUBJECT_KIND]) == TribeRoster.SUBJECT_CITY
		var tribe_id := TribeRoster.subject_tribe_id(subject)
		if is_city and tribe_id == HudTribeVocab.NO_TRIBE:
			# A city with no tribe behind it (a lone chiefed band) has nothing to fold: its ward is listed on its own.
			for ward in subject[TribeRoster.SUBJECT_MEMBERS]:
				out.append({ENTRY_LABEL: TribeRoster.band_label(ward), ENTRY_KIND: ENTRY_KIND_BAND,
					ENTRY_ENTITY: int((ward as Dictionary).get("entity", -1)), ENTRY_INDENT: 0})
			continue
		out.append({ENTRY_LABEL: subject_label(subject), ENTRY_KIND: ENTRY_KIND_TRIBE,
			ENTRY_TRIBE_ID: tribe_id, ENTRY_INDENT: 0})
		if not fold_open:
			continue
		for member in subject[TribeRoster.SUBJECT_MEMBERS]:
			out.append({ENTRY_LABEL: TribeRoster.band_label(member), ENTRY_KIND: ENTRY_KIND_BAND,
				ENTRY_ENTITY: int((member as Dictionary).get("entity", -1)),
				ENTRY_INDENT: HudTribeVocab.PICKER_MEMBER_INDENT})
	return out

## A tribe's or city's name as every list prints it.
static func subject_label(subject: Dictionary) -> String:
	var shown := String(subject[TribeRoster.SUBJECT_NAME])
	return shown

static func has_tribe(bands: Array) -> bool:
	for band in bands:
		if band is Dictionary and TribeRoster.is_member(band):
			return true
	return false

## The picker's closed face for the current selection: the tribe's name, or the band's own.
static func face_of(bands: Array, selected_band: Dictionary, selected_tribe: int) -> String:
	if selected_tribe != HudTribeVocab.NO_TRIBE:
		for member in bands:
			if member is Dictionary and TribeRoster.tribe_id_of(member) == selected_tribe:
				if TribeRoster.is_ward(member):
					return TribeRoster.city_title(String((member as Dictionary).get(HudTribeVocab.KEY_CITY_NAME, "")))
				return String((member as Dictionary).get(HudTribeVocab.KEY_TRIBE_NAME, ""))
	return TribeRoster.band_label(selected_band) if not selected_band.is_empty() else ""

static func _has_city(bands: Array) -> bool:
	for band in bands:
		if band is Dictionary and TribeRoster.is_ward(band) and TribeRoster.tribe_id_of(band) != HudTribeVocab.NO_TRIBE:
			return true
	return false

## The `Band:` row: key and option picker, whose last entry is the fold while a tribe exists. `on_band` takes
## the picked band's entity, `on_tribe` a tribe id, and `on_fold` flips the fold (the caller re-renders).
static func build_row(bands: Array, selected_band: Dictionary, selected_tribe: int, fold_open: bool,
		on_band: Callable, on_tribe: Callable, on_fold: Callable) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", HudWorkVocab.WORKER_STEPPER_SEPARATION)
	row.set_meta(HudTribeVocab.PICKER_META, selected_tribe)
	row.add_child(HudWidgets.build_field_key(HudWorkVocab.BAND_PICKER_LABEL))
	var list := entries(bands, fold_open)
	var picks: Array = []
	var selected_index := HudWidgets.NO_ENTRY_SELECTED
	var selected_entity := int(selected_band.get("entity", -1))
	for i in range(list.size()):
		var entry: Dictionary = list[i]
		var tribe_id := int(entry.get(ENTRY_TRIBE_ID, HudTribeVocab.NO_TRIBE))
		var entity := int(entry.get(ENTRY_ENTITY, -1))
		if String(entry[ENTRY_KIND]) == ENTRY_KIND_TRIBE:
			if tribe_id == selected_tribe and selected_tribe != HudTribeVocab.NO_TRIBE:
				selected_index = i
			picks.append({ENTRY_LABEL: String(entry[ENTRY_LABEL]), "on_pick": func() -> void: on_tribe.call(tribe_id)})
		else:
			if selected_tribe == HudTribeVocab.NO_TRIBE and entity == selected_entity:
				selected_index = i
			picks.append({ENTRY_LABEL: String(entry[ENTRY_LABEL]), "on_pick": func() -> void: on_band.call(entity)})
	var picker := HudWidgets.build_option_picker(picks, selected_index,
		face_of(bands, selected_band, selected_tribe), "")
	var popup := picker.get_popup()
	for i in range(list.size()):
		if int((list[i] as Dictionary)[ENTRY_INDENT]) > 0:
			popup.set_item_indent(i, int((list[i] as Dictionary)[ENTRY_INDENT]))
	row.add_child(picker)
	if has_tribe(bands):
		# The fold is the pulldown's LAST ENTRY (the Production strip's own words), not a bare triangle beside it.
		var fold_index := picker.item_count
		picker.add_item(HudTribeVocab.PICKER_FOLD_HIDE_ENTRY if fold_open else HudTribeVocab.PICKER_FOLD_SHOW_ENTRY, fold_index)
		var face := face_of(bands, selected_band, selected_tribe)
		picker.select(selected_index)
		picker.text = face
		picker.item_selected.connect(func(index: int) -> void:
			if index != fold_index:
				return
			# Picking the fold must not leave its words on the closed face: the pick is still the current one.
			picker.select(selected_index)
			picker.text = face
			on_fold.call())
	return row
