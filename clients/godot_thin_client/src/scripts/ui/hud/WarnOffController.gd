class_name WarnOffController
extends RefCounted

## **THE WARN-OFF ROUTER** (issue #844): turns a tile-card link into the sheet or the order-of-battle chooser it
## opens, answers the order of battle's map pick with a source another people works, and holds the
## break-promise question. It owns no nodes and no state: the sheets are `BandPanelController`'s, the unit
## orders `OrderOfBattleController`'s, the section `WarnOffState`'s.

var _band_labor: HudBandLaborState = null
var _bandpanel: BandPanelController = null
var _order_of_battle: OrderOfBattleController = null


func _init(band_labor: HudBandLaborState, bandpanel: BandPanelController, order_of_battle: OrderOfBattleController) -> void:
	_band_labor = band_labor
	_bandpanel = bandpanel
	_order_of_battle = order_of_battle


func on_action(action: String, payload: Dictionary) -> void:
	var source: Dictionary = payload.get("source", {})
	var people := int(payload.get("faction", HudConst.NO_FACTION_ID))
	match action:
		WarnOffCard.ACTION_OOB:
			_order_of_battle.open_view(int(payload.get("unit", HudArmyVocab.NO_UNIT)))
		WarnOffCard.ACTION_DEMAND:
			_bandpanel.open_warn_sheet(HudWarnVocab.SHEET_DEMAND, people, source)
		WarnOffCard.ACTION_STAY:
			var our := WarnOffState.our_working_band(_band_labor.current_player_bands(), source)
			_bandpanel.open_warn_sheet(HudWarnVocab.SHEET_STAY, people, source,
				int(our.get("band_id", HudConst.NO_BAND_ID)))
		WarnOffCard.ACTION_SEND:
			send_soldiers(source, people)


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
			_order_of_battle.open_march_on_source(source, target, HudWarnVocab.source_noun(source))
		else:
			_bandpanel.open_war_party_at_source(_lone_band(), source, target)
	var contract := _band_labor.warn_off().contract_on(source, HudConst.PLAYER_FACTION_ID, people)
	if contract.is_empty():
		open.call()
		return
	var name := FactionMark.faction_name(people)
	var body := (HudWarnVocab.SEND_BREAKS_CONTRACT_FORMAT if int(contract.get("payer", -1)) == HudConst.PLAYER_FACTION_ID
		else HudWarnVocab.SEND_BREAKS_CONTRACT_THEY_PAY_FORMAT) % name
	_bandpanel.confirm_action(body, HudWarnVocab.SEND_BREAKS_OK, open)


## The order of battle's map pick: a tile, or a herd standing on it, that another people works, where a reason to
## march stands (a refused demand, hostility, or a contract with them). `{band, source}` or `{}`.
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
					or not warn.contract_on(source, HudConst.PLAYER_FACTION_ID, people).is_empty():
				var target := target_band_for(source, people)
				if target != HudConst.NO_BAND_ID:
					return {"band": target, "source": source}
	return {}
