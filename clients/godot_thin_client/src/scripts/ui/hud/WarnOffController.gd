class_name WarnOffController
extends RefCounted

## **THE WARN-OFF ROUTER** (issue #844): turns the "Shared sites" screen's Send soldiers… into the order of battle's send mode or the war-party form it opens, answers the order of battle's map pick with a source another people works, and holds the
## break-promise question. It owns no nodes and no state: the sheets are `BandPanelController`'s, the unit
## orders `OrderOfBattleController`'s, the section `WarnOffState`'s.

var _band_labor: HudBandLaborState = null
var _bandpanel: BandPanelController = null
var _order_of_battle: OrderOfBattleController = null


func _init(band_labor: HudBandLaborState, bandpanel: BandPanelController, order_of_battle: OrderOfBattleController) -> void:
	_band_labor = band_labor
	_bandpanel = bandpanel
	_order_of_battle = order_of_battle


## The band of `people` a march at `source` is addressed to: the working's own band when the wire names it,
## else a band of theirs this people knows, else NO_BAND_ID.
func target_band_for(source: Dictionary, people: int) -> int:
	for row in _band_labor.warn_off().workings_on(source):
		if int(row.get("faction", -1)) == people and int(row.get("band", 0)) > 0:
			return int(row["band"])
	var known := _band_labor.known_bands_of_people(people)
	return int((known[0] as Dictionary).get("band_id", HudConst.NO_BAND_ID)) if not known.is_empty() else HudConst.NO_BAND_ID


## Why **Send soldiers…** cannot go now, as a sentence for the link's hover, or `""` when it can: no band of theirs is
## known to address the march to, or no Squad and no band that can raise a war party.
func send_block(source: Dictionary, people: int) -> String:
	if target_band_for(source, people) == HudConst.NO_BAND_ID:
		return HudWarnVocab.SEND_NO_TARGET
	if _order_of_battle.has_squads():
		return ""
	return "" if not _lone_band().is_empty() else HudWarnVocab.SEND_NO_SOLDIERS


## The band whose War party form a people with no Squad uses: one in no tribe that can send someone, else any in no
## tribe. `{}` when every band of ours is in a tribe.
func _lone_band() -> Dictionary:
	var fallback := {}
	for band_variant in _band_labor.current_player_bands():
		var band: Dictionary = band_variant
		if int(band.get(HudTribeVocab.KEY_TRIBE_ID, 0)) != 0:
			continue
		if MilitiaCard.war_party_cap(band) > 0:
			return band
		if fallback.is_empty():
			fallback = band
	return fallback


## The tile a source stands on now: a tile's own, a herd's where it is in view; (-1, -1) when it is not known.
func place_of(source: Dictionary) -> Vector2i:
	if int(source.get("kind", HudWarnVocab.SOURCE_NONE)) == HudWarnVocab.SOURCE_TILE:
		return Vector2i(int(source.get("x", -1)), int(source.get("y", -1)))
	var herd := _band_labor.find_world_herd(String(source.get("herd_id", "")))
	return Vector2i(int(herd.get("x", -1)), int(herd.get("y", -1))) if not herd.is_empty() else Vector2i(-1, -1)


func send_soldiers(source: Dictionary, people: int) -> void:
	if not send_block(source, people).is_empty():
		return
	var target := target_band_for(source, people)
	var open := func() -> void:
		if _order_of_battle.has_squads():
			_order_of_battle.open_march_on_source(source, target, _site_name(source), _our_band_nearest(source))
		else:
			_bandpanel.open_war_party_at_source(_lone_band(), source, target)
	before_sending(source, people, open)


## Runs `go`, asking first when it would break a pay-to-stay deal with `people` on `source`. Every way of sending soldiers at a
## source passes here once: **Send soldiers…** before the chart opens, **March on…** when the map click lands on the source.
func before_sending(source: Dictionary, people: int, go: Callable) -> void:
	var contract := _band_labor.warn_off().contract_on(source, HudConst.PLAYER_FACTION_ID, people)
	if contract.is_empty():
		go.call()
		return
	var name := FactionMark.faction_name(people)
	var body := (HudWarnVocab.SEND_BREAKS_CONTRACT_FORMAT if int(contract.get("payer", -1)) == HudConst.PLAYER_FACTION_ID
		else HudWarnVocab.SEND_BREAKS_CONTRACT_THEY_PAY_FORMAT) % name
	_bandpanel.confirm_action(body, HudWarnVocab.SEND_BREAKS_OK, go)


## The site as Shared sites names it (a farm, a patch, a herd's species, land), never a coordinate.
func _site_name(source: Dictionary) -> String:
	return String(WarnOffPlaces.place_label(source, WarnOffPlaces.context(_band_labor, HudConst.PLAYER_FACTION_ID))["name"])


## Our band nearest the site: its soldiers start ticked. NO_BAND_ID when the site's hex is not known.
func _our_band_nearest(source: Dictionary) -> int:
	var place := place_of(source)
	if place.x < 0:
		return HudConst.NO_BAND_ID
	var best := HudConst.NO_BAND_ID
	var best_distance := -1
	for band_variant in _band_labor.current_player_bands():
		var band: Dictionary = band_variant
		var here := SourceForecast.band_tile(band)
		var distance := SourceForecast.hex_distance_wrapped(here.x, here.y, place.x, place.y, _band_labor.grid_width(),
			_band_labor.wrap_horizontal())
		if best_distance < 0 or distance < best_distance:
			best = int(band.get("band_id", HudConst.NO_BAND_ID))
			best_distance = distance
	return best


## The order of battle's map pick: a tile, or a herd standing on it, that another people works, where a reason to
## march stands (a refused demand, hostility, or a contract with them). `{band, source, people}` or `{}`.
func source_target_at(tile: Vector2i) -> Dictionary:
	var sources: Array = [WarnOffState.tile_source(tile.x, tile.y)]
	for herd in _band_labor.world_herds():
		if herd is Dictionary and int(herd.get("x", -1)) == tile.x and int(herd.get("y", -1)) == tile.y:
			sources.append(WarnOffState.herd_source(String(herd.get("id", ""))))
	var warn := _band_labor.warn_off()
	for source in sources:
		for row in warn.workings_on(source):
			var people := int(row.get("faction", -1))
			if warn.refused_demand(source, HudConst.PLAYER_FACTION_ID, people) or warn.is_hostile(people) \
					or (not _band_labor.has_tribe() and bool(row.get("ours_too", false))) \
					or not warn.contract_on(source, HudConst.PLAYER_FACTION_ID, people).is_empty():
				var target := target_band_for(source, people)
				if target != HudConst.NO_BAND_ID:
					return {"band": target, "source": source, "people": people}
	return {}
