class_name WildBuilds
extends RefCounted

## **What the hex's wild things can have built on them**: its plants, each wild herd standing here, its
## woods and stone, and a trail. Each is a choice of the buildings panel's `Build` side, in
## `LandPanelController.hex_buildings`' own shape; its subject is the job that sends its press. Reads only:
## nothing here composes or sends.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

var _dcc: DrawerComposeController = null
var _rung: RungCardController = null
var _topbar: FactionReadouts = null
var _labor: HudBandLaborState = null
var _selection: HudSelectionState = null


func setup(dcc: DrawerComposeController, rung: RungCardController, topbar: FactionReadouts,
		labor: HudBandLaborState, selection: HudSelectionState) -> void:
	_dcc = dcc
	_rung = rung
	_topbar = topbar
	_labor = labor
	_selection = selection


## The wild choices, and `keep`'s even once it is being raised, so a build just sent stays listed.
func choices(keep: String) -> Array:
	var out: Array = []
	var tile := _selection.tile_info()
	var band := _dcc.reads.assign_band()
	if tile.is_empty() or band.is_empty() or _topbar == null:
		return out
	var x := int(tile.get("x", -1))
	var y := int(tile.get("y", -1))
	var knowledge := _topbar.faction_tracks(HudConst.PLAYER_FACTION_ID)
	var labels := _topbar.knowledge_labels()
	# Ground nothing grows on offers no farm.
	if DetailFormat.patch_capacity(tile) > 0.0 and _dcc.forage.forage_door_open(tile):
		var track := RungLadder.track(SourceForecast.LABOR_KIND_FORAGE, tile,
			HudComposeVocab.FORAGE_FORECAST_PREFIX, "", knowledge, band, labels)
		_add(out, keep, _dcc.forage.patch_subject(tile), JobModel.ladder_rows(track, tile,
			HudComposeVocab.FORAGE_FORECAST_PREFIX, {}), "", DetailFormat.offsite_crop_verb(tile))
	var herds: Array = _selection.roster_herds().filter(func(herd: Dictionary) -> bool:
		return _dcc.hunt.herd_compose_available(herd))
	for herd: Dictionary in herds:
		var seen := _labor.find_world_herd(String(herd.get("id", "")))
		var source: Dictionary = herd if seen.is_empty() else herd.merged(seen, true)
		var track := RungLadder.track(SourceForecast.LABOR_KIND_HUNT, source,
			HudComposeVocab.BARE_FORECAST_PREFIX, "", knowledge, band, labels)
		var animal := String(source.get("species", source.get("label", "")))
		_add(out, keep, J.HERD_SUBJECT + String(source.get("id", "")), JobModel.ladder_rows(track, source,
			HudComposeVocab.BARE_FORECAST_PREFIX, {}), animal if herds.size() > 1 else "", "", animal)
	var deposits := _rung.deposit_ladder()
	for working: Dictionary in Array(tile.get("deposits", [])):
		if not _dcc.deposit.deposit_door_open(working):
			continue
		var track := RungLadder.deposit_track(working, deposits, knowledge, labels, HudTileVocab.CREW_DEFAULT,
			false, band)
		_add(out, keep, _dcc.deposit.deposit_subject_key(working), JobModel.deposit_rows(track))
	var index := 0
	for road: Variant in Array(tile.get("roads", [])):
		if road is Dictionary:
			var track := _dcc.road.road_track(road, band)
			if not track.is_empty():
				_add(out, keep, _dcc.road.road_subject(x, y, index), JobModelRoad.ladder_rows(track,
					_rung.max_builders_by_rung(), 0, ""))
		index += 1
	return out


func catalog() -> Array:
	return [] if _topbar == null else _topbar.ladder_rungs() + _topbar.deposit_rungs() + _topbar.route_rungs()


func _add(out: Array, keep: String, subject: String, rows: Array, named: String = "", offsite: String = "",
		animal: String = "") -> void:
	var thing := RungStops.is_thing(rows, catalog())
	var stops := RungStops.stops(rows)
	# Ground that can only be farmed is farmed: the rung below it is no order there.
	if offsite != "":
		stops = stops.filter(func(row: Dictionary) -> bool: return String(row["verb"]) == offsite)
	if stops.is_empty() or (thing and subject != keep):
		return
	var row: Dictionary = stops[0]
	var name := String(row["name"])
	if named != "":
		name = J.NAMED_BUILD % [name, named]
	var art := JobParts.rung_art(row, animal)
	# On ground that is only farmed the order names the farm, whatever stands in the way of `Build`.
	var refused := "" if offsite != "" or String(row["word"]) != "" else String(row["cost"])
	out.append({"id": subject, "subject": subject, "name": name, "art": art, "refused": "",
		"blocker": "", "why": "", "wild": true, "dim": refused != "", "offsite": offsite,
		"never": refused != "" and bool(row.get("never", false)),
		"animal": animal})

