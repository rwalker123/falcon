class_name TribePicker
extends RefCounted

## **THE TRIBE ON A PICKER** - all-`static` (`.claude/rules/client/tribe-panel.md`). Once a player band is in a
## tribe, every list that picks "who" lists the TRIBE in place of its members, with a fold that
## lists the members indented beneath it, and a lone band is listed on its own. The same entry list serves a
## job's `Who` and the Production overlay's picker, so the two cannot disagree about it.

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
