class_name JobReadsRoad
extends JobSide

## What a road's job reads, and which road, band and people it is set to.

## The tile-card key the road rows travel under, stamped by `MapView.tile_info_at` off
## `road_tile_lookup`. Spelled once here because a typo is a silently absent door.
const TILE_ROADS_KEY := "roads"

# The band and the tribe a road's job is asked for (`NO_TRIBE` while a band is picked), and the job
# they were seeded for.
var road_key := ""
var road_band_entity: int = ComposeState.NO_BAND_ENTITY
var road_tribe_id: int = HudTribeVocab.NO_TRIBE

var _reads: JobReads = null

func link(reads_side: JobReads) -> void:
    _reads = reads_side


## The build tools' work for the route branch, one answer a rung (`{rung_key: build_gear}`).
func _road_kit_gear(band: Dictionary, ladder: Array[Dictionary]) -> Dictionary:
    var kits := _band_labor.kits()
    var by_rung: Dictionary = {}
    for entry in ladder:
        var rung_key := HudRouteVocab.catalog_rung_key(entry)
        if rung_key == "":
            continue
        by_rung[rung_key] = KitRoster.build_gear(band,
            KitRoster.build_kit_for_branch(kits, KitRoster.BUILD_BRANCH_ROUTE, rung_key),
            KitRoster.BUILD_BRANCH_ROUTE, rung_key)
    return by_rung

## The road rows on this hex, as typed dicts. `[]` on a tile with no road, which is most of the world.
func tile_roads(tile_info: Dictionary) -> Array[Dictionary]:
    var roads: Array[Dictionary] = []
    for road_variant in Array(tile_info.get(TILE_ROADS_KEY, [])):
        if road_variant is Dictionary:
            roads.append(road_variant as Dictionary)
    return roads

## `road:<x>,<y>:<index>`, one road on one hex.
func road_subject(x: int, y: int, index: int) -> String:
    return JobReads.JOB_VOCAB.ROAD_SUBJECT_KEY % [x, y, index]

## **THE ROAD JOB'S FACTS**, `{}` once it cannot be shown. The band and tribe are picked here and the
## player can change them: whoever is picked when a rung is ordered keeps the road.
func road_facts(subject: String) -> Dictionary:
    if _band_labor == null or _topbar == null:
        return {}
    var parts := subject.trim_prefix(JobReads.JOB_VOCAB.ROAD_SUBJECT).split(":")
    var at := parts[0].split(",")
    if parts.size() < 2 or at.size() < 2:
        return {}
    var x := int(at[0])
    var y := int(at[1])
    var tile_info := _reads.tile_info_at(x, y)
    var roads := tile_roads(tile_info)
    var index := int(parts[1])
    var ladder := HudRouteVocab.route_ladder(_topbar.route_rungs())
    if index < 0 or index >= roads.size() or ladder.is_empty():
        return {}
    var road: Dictionary = roads[index]
    if road_key != subject or _band_labor.player_band_by_entity(road_band_entity).is_empty():
        var first := _default_road_band(road, tile_info)
        if road_key != subject:
            road_tribe_id = _default_road_tribe(road, first)
        road_key = subject
        road_band_entity = int(first.get("entity", ComposeState.NO_BAND_ENTITY))
    var bands: Array = _band_labor.current_player_bands()
    var band := _band_labor.player_band_by_entity(road_band_entity)
    # A tribe picked is addressed by its first member, and everything that reads a band reads that one.
    var members: Array = TribeRoster.members(bands, road_tribe_id) \
        if road_tribe_id != HudTribeVocab.NO_TRIBE else []
    if road_tribe_id != HudTribeVocab.NO_TRIBE and members.is_empty():
        road_tribe_id = HudTribeVocab.NO_TRIBE
    if not members.is_empty():
        band = TribeRoster.address_band(members)
    var keeper_label := ""
    var keeper := {}
    if HudRouteVocab.has_keeper(road):
        keeper_label = _band_labor.band_label_for_id(HudRouteVocab.keeper_band_id_of(road))
        keeper = _band_labor.player_band_by_band_id(HudRouteVocab.keeper_band_id_of(road))
    var builders := SourceForecast.build_crew_staffed(road, SourceForecast.BARE_SOURCE_PREFIX)
    var queued := _band_labor.road_queue_tiles()
    return {"road": road, "tile_info": tile_info, "x": x, "y": y, "band": band,
        "tribe": _reads.tribe_ctx_of(members), "keeper": keeper, "keeper_label": keeper_label,
        "builders": builders, "declared": HudRouteVocab.is_queued(road, queued),
        "track": RungLadder.route_track(road, ladder, _reads.player_knowledge(), _topbar.knowledge_labels(),
            band, keeper_label, builders, _road_kit_gear(band, ladder), queued),
        "per_worker_turn": HudRouteVocab.branch_build_work_per_worker_turn(ladder),
        "material_id": HudRouteVocab.catalog_material_id(
            HudRouteVocab.ladder_entry_of(ladder, HudRouteVocab.rung_of(road))),
        "who": _reads.who_rows(band, road_tribe_id, x, y),
        "who_name": "" if band.is_empty() else TribePicker.face_of(bands, band, road_tribe_id)}

## A road's ladder as `band` would build on it, composing nothing; `[]` before the catalog arrives.
func road_track(road: Dictionary, band: Dictionary) -> Array:
    var ladder := HudRouteVocab.route_ladder(_topbar.route_rungs())
    if ladder.is_empty():
        return []
    return RungLadder.route_track(road, ladder, _reads.player_knowledge(), _topbar.knowledge_labels(), band, "",
        SourceForecast.build_crew_staffed(road, SourceForecast.BARE_SOURCE_PREFIX),
        _road_kit_gear(band, ladder), _band_labor.road_queue_tiles())

## ⛔ **WHICH BAND THE JOB OPENS ON, AND THE DEFAULT IS THE ONE A PLAYER WOULD HAVE PICKED ANYWAY.**
##
## **THE NEAREST BAND, wrap-aware — and the reason is a PRICE rather than a convenience.** Distance
## multiplies BOTH the build pile and the standing bill (`keeper_remoteness`), so the nearest band is
## also the cheapest keeper this road can have.
##
## ⛔ **EXCEPT WHERE THE ROAD ALREADY HAS A KEEPER IN THE PLAYER'S ROSTER — THEN IT IS THE KEEPER.**
## Re-issuing on a road you already keep is the ordinary case (trail → dirt → paved), and defaulting
## away from the keeper would open the job on a rung the sim refuses outright (*another band keeps
## it*).
##
## `{}` where the player holds no bands at all, which the rows' `pick a band` gate then states.
func _default_road_band(road: Dictionary, tile_info: Dictionary) -> Dictionary:
    if HudRouteVocab.has_keeper(road):
        var keeper := _band_labor.player_band_by_band_id(HudRouteVocab.keeper_band_id_of(road))
        if not keeper.is_empty():
            return keeper
    var target_x := int(tile_info.get("x", -1))
    var target_y := int(tile_info.get("y", -1))
    var nearest := {}
    var nearest_distance := SourceForecast.HEX_DISTANCE_UNKNOWN
    for band_variant in _band_labor.current_player_bands():
        if not (band_variant is Dictionary):
            continue
        var band: Dictionary = band_variant
        var tile := SourceForecast.band_tile(band)
        var distance := SourceForecast.hex_distance_wrapped(tile.x, tile.y, target_x, target_y,
            _band_labor.grid_width(), _band_labor.wrap_horizontal())
        # **A DISTANCE THE GRID CANNOT ANSWER IS NOT A NEAR ONE.** `hex_distance_wrapped` reports
        # `SourceForecast.HEX_DISTANCE_UNKNOWN` for a band or a tile it cannot place, and taking that as zero would
        # make an unplaceable band the default keeper of every road on the map.
        if distance == SourceForecast.HEX_DISTANCE_UNKNOWN:
            continue
        # **THE FIRST BAND IN ROSTER ORDER WINS A TIE**, so the default is deterministic rather than
        # dependent on which row the walk happened to reach first.
        if nearest.is_empty() or distance < nearest_distance:
            nearest = band
            nearest_distance = distance
    # Nobody placeable: the roster's own first band, which is what every other unplaced-band fall-back
    # in this controller answers, and `{}` only where there is no roster at all.
    if nearest.is_empty():
        var bands := _band_labor.current_player_bands()
        return bands[0] if not bands.is_empty() and bands[0] is Dictionary else {}
    return nearest

## **THE ROAD JOB'S DEFAULT TRIBE**: the nearest band's tribe, unless the road already has a keeper in the
## roster (that band keeps it - re-issuing is the ordinary case) or the Band panel is on a member of that
## tribe, which keeps the old nearest-band default.
func _default_road_tribe(road: Dictionary, default_band: Dictionary) -> int:
    var tribe_id := TribeRoster.tribe_id_of(default_band)
    if tribe_id == HudTribeVocab.NO_TRIBE:
        return HudTribeVocab.NO_TRIBE
    if HudRouteVocab.has_keeper(road) \
            and not _band_labor.player_band_by_band_id(HudRouteVocab.keeper_band_id_of(road)).is_empty():
        return HudTribeVocab.NO_TRIBE
    var drilled := _bandpanel.drilled_member_band() if _bandpanel != null else {}
    if not drilled.is_empty() and TribeRoster.tribe_id_of(drilled) == tribe_id:
        return HudTribeVocab.NO_TRIBE
    return tribe_id

## The route rung a road verb raises, off the world's own catalog; the shipped ids when it names none.
func road_rung_key(verb: String) -> String:
    for entry in HudRouteVocab.route_ladder(_topbar.route_rungs()):
        if HudRouteVocab.catalog_verb(entry) == verb:
            return HudRouteVocab.catalog_rung_key(entry)
    return String(HudTribeVocab.ROAD_VERB_RUNGS.get(verb, ""))
