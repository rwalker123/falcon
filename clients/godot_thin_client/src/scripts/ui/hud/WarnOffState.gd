class_name WarnOffState
extends RefCounted

## **THE WARN-OFF SECTION AS THE HUD HOLDS IT** (issue #844): the decoded `warn_off` snapshot section, replaced
## whole when a frame carries it (absent on a delta means unchanged), with the questions the tile card, the
## Peoples tab and the order of battle ask of it. PURE DATA: no nodes, nothing here restates a sim number; the
## figures it answers (turns left, default stay turns) are read off the wire.

var _section: Dictionary = {}


func set_section(section: Dictionary) -> void:
	_section = section


func section() -> Dictionary:
	return _section


func reset() -> void:
	_section = {}


func has_data() -> bool:
	return not _section.is_empty()


func stay_default_turns() -> int:
	return int(_section.get("stay_default_turns", 0))


static func same_source(a: Dictionary, b: Dictionary) -> bool:
	var kind := int(a.get("kind", HudWarnVocab.SOURCE_NONE))
	if kind == HudWarnVocab.SOURCE_NONE or kind != int(b.get("kind", HudWarnVocab.SOURCE_NONE)):
		return false
	if kind == HudWarnVocab.SOURCE_HERD:
		return String(a.get("herd_id", "")) != "" and String(a.get("herd_id", "")) == String(b.get("herd_id", ""))
	return int(a.get("x", -1)) == int(b.get("x", -2)) and int(a.get("y", -1)) == int(b.get("y", -2))


static func tile_source(x: int, y: int) -> Dictionary:
	return {"kind": HudWarnVocab.SOURCE_TILE, "x": x, "y": y, "herd_id": ""}


static func herd_source(herd_id: String) -> Dictionary:
	return {"kind": HudWarnVocab.SOURCE_HERD, "x": 0, "y": 0, "herd_id": herd_id}


func rows(key: String) -> Array:
	var rows = _section.get(key, [])
	return rows if rows is Array else []


## The other peoples working `source` (viewer-scoped by the sim): `[{faction, band}]`.
func workings_on(source: Dictionary) -> Array:
	var out: Array = []
	for row in rows("foreign_workings"):
		if row is Dictionary and same_source(row.get("source", {}), source):
			out.append(row)
	return out


## The envoy `from` has sent to `to` about `source` that has not arrived yet: `{from, to, kind, source, party}`
## with `kind` `demand` or `stay_offer`, or `{}`. The sim lists only the sender's own, and drops the row on delivery.
func on_the_way(source: Dictionary, from: int, to: int) -> Dictionary:
	for row in rows("on_the_way"):
		if row is Dictionary and int(row.get("from", -1)) == from \
				and int(row.get("to", -1)) == to and same_source(row.get("source", {}), source):
			return row
	return {}


## The row of `held_sources` where `holder` holds `source` against `against`, or `{}`.
func hold_on(source: Dictionary, holder: int, against: int) -> Dictionary:
	for row in rows("held_sources"):
		if row is Dictionary and int(row.get("holder", -1)) == holder \
				and int(row.get("against", -1)) == against and same_source(row.get("source", {}), source):
			return row
	return {}


func refused_demand(source: Dictionary, demander: int, refuser: int) -> bool:
	for row in rows("refused_demands"):
		if row is Dictionary and int(row.get("demander", -1)) == demander \
				and int(row.get("refuser", -1)) == refuser and same_source(row.get("source", {}), source):
			return true
	return false


## A promise on `source` made BY `promiser` TO `to`, or `{}`.
func promise_on(source: Dictionary, promiser: int, to: int) -> Dictionary:
	for row in rows("leave_promises"):
		if row is Dictionary and int(row.get("promiser", -1)) == promiser \
				and int(row.get("to", -1)) == to and same_source(row.get("source", {}), source):
			return row
	return {}


## The pay-to-stay contract on `source` between the two peoples (either direction), or `{}`.
func contract_on(source: Dictionary, a: int, b: int) -> Dictionary:
	for row in rows("stay_contracts"):
		if not (row is Dictionary) or not same_source(row.get("source", {}), source):
			continue
		var pair := [int(row.get("payer", -1)), int(row.get("demander", -1))]
		if pair.has(a) and pair.has(b):
			return row
	return {}


func hostility_with(faction: int) -> Dictionary:
	for row in rows("hostilities"):
		if row is Dictionary and int(row.get("other_faction", -1)) == faction:
			return row
	return {}


func is_hostile(faction: int) -> bool:
	return not hostility_with(faction).is_empty()


## Every promise and contract between us and `faction`, for the Peoples tab: `{promises: [], contracts: []}`.
func dealings_with(us: int, faction: int) -> Dictionary:
	var promises: Array = []
	for row in rows("leave_promises"):
		if not (row is Dictionary):
			continue
		var pair := [int(row.get("promiser", -1)), int(row.get("to", -1))]
		if pair.has(us) and pair.has(faction):
			promises.append(row)
	var contracts: Array = []
	for row in rows("stay_contracts"):
		if not (row is Dictionary):
			continue
		var pair2 := [int(row.get("payer", -1)), int(row.get("demander", -1))]
		if pair2.has(us) and pair2.has(faction):
			contracts.append(row)
	return {"promises": promises, "contracts": contracts}


## Every source we have promised to leave, for the break-promise gate: `[{to, source}]`.
func our_promises(us: int) -> Array:
	var out: Array = []
	for row in rows("leave_promises"):
		if row is Dictionary and int(row.get("promiser", -1)) == us:
			out.append(row)
	return out


## A band of ours that works `source` (a labor row on that tile or herd), `{}` when none -- the sending band
## the Pay to stay link needs. `bands` is the player's band list.
static func our_working_band(bands: Array, source: Dictionary) -> Dictionary:
	for band in bands:
		if not (band is Dictionary):
			continue
		for entry in HudBandLaborState.labor_assignments_of(band):
			if not (entry is Dictionary):
				continue
			if int(source.get("kind", 0)) == HudWarnVocab.SOURCE_HERD:
				if String(entry.get("fauna_id", "")) == String(source.get("herd_id", "")):
					return band
			elif int(entry.get("target_x", -1)) == int(source.get("x", -2)) \
					and int(entry.get("target_y", -1)) == int(source.get("y", -2)):
				return band
	return {}
