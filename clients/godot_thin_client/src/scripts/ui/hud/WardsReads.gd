class_name WardsReads
extends RefCounted

## **Who All wards lists, and what is true of each.** The same reads the Work page makes of one band, so a
## line's leading thing is the one its own page shows. Data only: no nodes, no words of its own.

const Reads := preload("res://src/scripts/ui/hud/WorkListReads.gd")
const Trouble := preload("res://src/scripts/ui/hud/WorkTrouble.gd")
const Model := preload("res://src/scripts/ui/hud/WorkListModel.gd")

const NO_GOVERNMENT := -1


## Whose listing it is: a city, a tribe, or the faction.
class Scope:
	## `TribeRoster.SUBJECT_CITY`, `SUBJECT_TRIBE`, or `""` for the faction.
	var kind := ""
	var id := NO_GOVERNMENT

	func _init(of_kind: String = "", of_id: int = NO_GOVERNMENT) -> void:
		kind = of_kind
		id = of_id

	## The scope a band is listed in: its city, its tribe, else the faction.
	static func of_band(band: Dictionary) -> Scope:
		if TribeRoster.is_ward(band):
			return Scope.new(TribeRoster.SUBJECT_CITY, TribeRoster.city_id_of(band))
		if TribeRoster.is_member(band):
			return Scope.new(TribeRoster.SUBJECT_TRIBE, TribeRoster.tribe_id_of(band))
		return Scope.new()


class Cell:
	var kind_id := ""
	var art := ""
	var name := ""
	var hands := 0


class Entry:
	var entity := -1
	var name := ""
	var art := ""
	var is_ward := false
	var focus := HudTribeVocab.WARD_FOCUS_NONE
	var people := 0
	var working_age := 0
	var idle := 0
	## Places and jobs with hands on them.
	var worked := 0
	var spare := 0
	var at := Vector2i(-1, -1)
	var read: Reads.Band = null
	var trouble: Trouble.Trouble = null
	var heading: Model.Heading = null
	var cells: Array[Cell] = []
	var dict: Dictionary = {}


## A city, a tribe, or the bands that are neither.
class Government:
	var kind := ""
	var id := NO_GOVERNMENT
	## The name as every screen writes it, and without its `City` / `tribe`: what a rename takes.
	var title := ""
	var bare_name := ""
	var people := 0
	var members: Array[Entry] = []
	var member_dicts: Array = []


static func governments(ctx: Reads.Context, bands: Array, scope: Scope) -> Array[Government]:
	var out: Array[Government] = []
	match scope.kind:
		TribeRoster.SUBJECT_CITY:
			_add(out, ctx, scope.kind, scope.id, TribeRoster.wards(bands, scope.id))
		TribeRoster.SUBJECT_TRIBE:
			_add(out, ctx, scope.kind, scope.id, TribeRoster.members(bands, scope.id))
		_:
			var lone: Array = []
			for unit: Dictionary in TribeRoster.faction_units(bands):
				var kind := String(unit[TribeRoster.SUBJECT_KIND])
				if kind == TribeRoster.SUBJECT_BAND:
					lone.append_array(unit[TribeRoster.SUBJECT_MEMBERS])
				else:
					_add(out, ctx, kind, int(unit[TribeRoster.UNIT_ID]), unit[TribeRoster.SUBJECT_MEMBERS])
			_add(out, ctx, TribeRoster.SUBJECT_BAND, NO_GOVERNMENT, lone)
	return out


static func _add(out: Array[Government], ctx: Reads.Context, kind: String, id: int, dicts: Array) -> void:
	if dicts.is_empty():
		return
	var government := Government.new()
	government.kind = kind
	government.id = id
	government.member_dicts = dicts
	var first: Dictionary = dicts[0]
	if kind == TribeRoster.SUBJECT_CITY:
		government.bare_name = String(first.get(HudTribeVocab.KEY_CITY_NAME, ""))
		government.title = TribeRoster.city_title(government.bare_name)
	elif kind == TribeRoster.SUBJECT_TRIBE:
		government.title = String(first.get(HudTribeVocab.KEY_TRIBE_NAME, ""))
		government.bare_name = TribeRoster.bare_tribe_name(government.title)
	for dict: Dictionary in dicts:
		var entry := read_entry(ctx, dict)
		government.people += entry.people
		government.members.append(entry)
	out.append(government)


static func read_entry(ctx: Reads.Context, dict: Dictionary) -> Entry:
	var out := Entry.new()
	var one: Array = [dict]
	var read: Array[Reads.Band] = Reads.read_bands(ctx, one)
	out.read = read[0]
	out.dict = dict
	out.entity = out.read.entity
	out.name = HudFormat.band_name(dict)
	out.art = _stage_art(dict)
	out.is_ward = TribeRoster.is_ward(dict)
	out.focus = int(dict.get(HudTribeVocab.KEY_WARD_FOCUS, HudTribeVocab.WARD_FOCUS_NONE))
	out.people = int(dict.get("size", 0))
	out.working_age = out.read.working_age
	out.idle = out.read.idle
	out.spare = ctx.labor.effective_idle(dict)
	out.worked = HudBandLaborState.labor_assignments_of(dict).filter(
		func(row: Dictionary) -> bool: return int(row.get("workers", 0)) > 0).size()
	out.at = Vector2i(int(dict.get("current_x", -1)), int(dict.get("current_y", -1)))
	out.trouble = Trouble.of(read)
	var options := Model.Options.new()
	options.item_names = ctx.item_names
	options.rungs = ctx.rungs
	out.heading = Model.build(read, options).heading
	out.cells = _cells(read, options)
	return out


## The band's own stage; a band that has none of its own wears its tribe's.
static func _stage_art(dict: Dictionary) -> String:
	var stage := String(dict.get("settlement_stage_id", ""))
	if stage == "":
		stage = String(HudFormat.settlement_stage_view(dict).get("id", ""))
	return HudObjectVocab.place(stage)


## Its work by kind, most hands first.
static func _cells(read: Array[Reads.Band], options: Model.Options) -> Array[Cell]:
	var out: Array[Cell] = []
	var kinds := Reads.kinds_of(read, false)
	for id: String in kinds:
		var kind: Reads.Kind = kinds[id]
		if kind.hands <= 0:
			continue
		var cell := Cell.new()
		cell.kind_id = id
		cell.hands = kind.hands
		cell.art = Model.art_of(id, kind.places)
		cell.name = Model.kind_name(id, options)
		out.append(cell)
	out.sort_custom(func(a: Cell, b: Cell) -> bool:
		return a.hands > b.hands if a.hands != b.hands else a.kind_id < b.kind_id)
	return out
