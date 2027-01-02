extends RefCounted

## THE BIG VIEW OF WHAT IS PICKED: the ground, a herd, a band, a rival army — every panel column written out,
## the facts no column says, the things on the hex, and the ways out of it.
##
## One chapter of the `ui_preview` state walk, appended last so no existing frame moves.

## The checkpoints this chapter owes the walk, as a floor (`ui_preview.gd`, `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 32

const Probe := preload("res://tools/ui_preview/needs_probe.gd")
const Readout := preload("res://tools/ui_preview/readouts.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const ForageFx := preload("res://tools/ui_preview/fixtures_forage.gd")
const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")
const StoryFx := preload("res://tools/ui_preview/chapters/camp_story_fixtures.gd")
const LandReadouts := preload("res://tools/ui_preview/chapters/land_readouts.gd")
const LogisticsStores := preload("res://tools/ui_preview/chapters/logistics_stores.gd")
const Job_readouts := preload("res://tools/ui_preview/job_readouts.gd")
const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

const TURN := 40
const HEIGHT := 31
const RIVAL_UNIT := 990
const RIVAL_NAME := "Reed Spears"
const HEX := Vector2i(66, 10)
const PARTY_ENTITY := 7001
const FOREIGN_ENTITY := 9100
const FOREIGN_FACTION := 1
const BUILT_RUNG_METER := 1.0

const SMALL_CANVAS := Vector2i(1280, 800)
const WIDE_CANVAS := Vector2i(3840, 1050)

var h


## Views standing in for other things': their titles, and columns enough to take a second page.
const TALL_TITLE := "Tall"
const OTHER_TITLE := "Another"
const TALL_COLUMNS := 24


func run(harness) -> void:
	h = harness
	for child in h.get_children():
		if child is BandCityPanel:
			child.queue_free()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()
	Probe.close(h._hud)
	var band: Dictionary = BandFx.with_band_id(BandFx.band_fixture())
	band["current_x"] = 66
	band["current_y"] = 10
	h._hud.update_band_alerts([band])

	await _ground(band)
	await _herd(band)
	await _own_band()
	await _rival()
	await _parties()
	await _foreign_band()
	await _our_army()
	await _fogged(band)
	await _battle(band)
	await _pen(band)
	await _planted(band)
	await _road_and_store(band)
	_hover_height(band)
	await _ways_out(band)

	h._hud._jobs.close()
	h._hud.release_selection()
	h._hud.update_sighted_armies([])
	h._hud.update_band_alerts([])
	await h._settle()


func _tile(band: Dictionary) -> Dictionary:
	var tile := BaseFx.food_tile_fixture()
	tile["relative_height"] = HEIGHT
	tile["units"] = [band.duplicate(true)]
	tile["herds"] = [HerdFx.herd_fixture()]
	tile["patch_composition"] = [
		{"species": "wild_emmer", "display_name": "wild emmer", "share": 0.62, "role": "staple"},
		{"species": "hay_grass", "display_name": "hay grass", "share": 0.38, "role": "fodder"}]
	return tile


func _pick(tile: Dictionary, kind: String, payload: Variant) -> void:
	h._hud._jobs.close()
	h._hud.close_detail_card()
	h._hud.release_selection()
	h._show_tile(tile)
	await h._settle()
	h._hud._selectioncard.choose_name(kind, payload)
	await h._settle()
	await h._settle()


func _open() -> void:
	_heading_press()
	await h._settle()
	await h._settle()


func _heading_press() -> void:
	var controller := h._hud._landpanel as LandPanelController
	controller._on_action(controller.facts().get("heading_action", {}), null)


# ---- reading it ----------------------------------------------------------------

func _view() -> BigView:
	return h._hud._jobs.view


func _model() -> Dictionary:
	return h._hud._jobs.model()


func _section(id: String) -> Dictionary:
	for section: Dictionary in _model().get("sections", []):
		if String(section.get(Job.ID, "")) == id:
			return section
	return {}


func _rows(id: String) -> Dictionary:
	var out := {}
	for row: Dictionary in _section(id).get("rows", []):
		out[String(row["name"])] = String(row["value"])
	return out


# ---- the states ----------------------------------------------------------------

func _ground(band: Dictionary) -> void:
	await _pick(_tile(band), "land", null)
	h._assert_hud("picking ground shows no card", not h._hud.is_detail_card_open() and not h._hud._jobs.is_open())
	var quiet: Array = ((h._hud._landpanel as LandPanelController).facts()["quiet"] as Array).map(
		func(q: Dictionary) -> String: return String(q["text"]))
	h._assert_hud("the heading says the climate last (%s)" % str(quiet),
		String(quiet.back()) == "temperate, 18.0 °C")
	await _open()
	h._assert_hud("the heading opens the big view, the panel still the ground's own",
		h._hud._jobs.is_about() and _view().visible and not h._hud.is_detail_card_open()
		and _model()["title"] == (h._hud._landpanel as LandPanelController).facts()["heading"])
	var rows := _rows(Job.SECTION_ABOUT)
	h._assert_hud("…with the height, no `Seen` row on ground in sight, and no second climate: the heading says it (%s / %s)" % [str(rows), str(_model()["quiet"])],
		rows.get("Height", "") == str(HEIGHT) and not rows.has("Climate")
		and (_model()["quiet"] as Array).any(
			func(q: Dictionary) -> bool: return String(q["text"]) == "temperate, 18.0 °C")
		and not rows.has("How good to live on")
		and (_model()["quiet"] as Array).any(
			func(q: Dictionary) -> bool: return String(q["text"]) == "hospitable")
		and not rows.has("Seen"))
	var plants: Array = _section(Job.SECTION_PLANTS).get("pens", [])
	h._assert_hud("…each plant with its share and tags (%s)" % str(plants),
		plants.size() == 2 and plants[0]["hay"] == "62%" and String(plants[0]["name"]).contains("staple"))
	var here := _rows(Job.SECTION_HERE)
	h._assert_hud("…and the hex's things, the ground marked picked (%s)" % str(here),
		here.size() == 3 and here.values().any(func(v: String) -> bool: return v.ends_with("picked")))
	Readout.assert_columns_written_out(h, "ground")
	Readout.assert_well_formed(h, "ground")
	await h._save("about_land")
	var odd := JobModelAbout.line_rows(["Moon dust: 3 tiles ⚠"], {}, [], [], "")
	h._assert_hud("a line nobody mapped shows, in the new look's words (%s)" % str(odd),
		odd.size() == 1 and odd[0]["name"] == "Moon dust" and odd[0]["value"] == "3 hexes")


## A herd that may be hunted opens its job, with nobody free too; one that cannot be hunted opens the view
## of what is picked. Both say the same of the herd.
func _herd(band: Dictionary) -> void:
	await _pick(_tile(band), "herd", String(HerdFx.herd_fixture()["id"]))
	await _open()
	h._assert_hud("a herd we may hunt now opens its job, which says `The herd` (%s)"
			% _section(Job.SECTION_ABOUT).get("title", ""),
		h._hud._jobs.is_picked_herd() and _view().visible
			and _section(Job.SECTION_ABOUT).get("title", "") == "The herd"
			and _rows(Job.SECTION_ABOUT).get("Danger", "") == Job.ABOUT_HARMLESS)
	await h._save("about_herd_job")
	var busy: Dictionary = band.duplicate(true)
	busy["working_age"] = 0
	busy["idle_workers"] = 0
	busy["labor_assignments"] = []
	# An earlier chapter's stamped builders or unanswered orders would make it a herd this band works.
	h._hud._band_labor._pending_labor.clear()
	var staffed: int = BandFx.CrewFx.staffed
	BandFx.CrewFx.staffed = 0
	h._set_world_herds([HerdFx.herd_fixture()])
	# An earlier chapter's unanswered orders would make the herd one this band works.
	h._hud._band_labor._pending_labor.clear()
	h._hud.update_band_alerts([busy])
	await _pick(_tile(busy), "herd", String(HerdFx.herd_fixture()["id"]))
	h._assert_hud("a herd with nobody free to send still opens its job", h._hud._jobs.is_picked_herd())
	var wild: Dictionary = HerdFx.herd_fixture()
	wild["huntable"] = false
	h._set_world_herds([wild])
	await _pick(_tile(busy), "herd", String(wild["id"]))
	# The strip before its big view: the dim go button and the one reason beside it.
	await h._save("about_herd_strip")
	await _open()
	h._assert_hud("a herd's big view says `The herd` (%s)" % _section(Job.SECTION_ABOUT).get("title", ""),
		h._hud._jobs.is_about() and _section(Job.SECTION_ABOUT).get("title", "") == "The herd")
	var rows := _rows(Job.SECTION_ABOUT)
	h._assert_hud("a herd that can hurt nobody says so in one row (%s)" % str(rows),
		rows.get("Danger", "") == Job.ABOUT_HARMLESS and not rows.has("Attack") and not rows.has("Aggressive"))
	Readout.assert_columns_written_out(h, "herd")
	Readout.assert_well_formed(h, "herd")
	await h._save("about_herd")
	BandFx.CrewFx.staffed = staffed
	h._hud.update_band_alerts([band])


func _own_band() -> void:
	var band: Dictionary = BandFx.with_band_id(BandFx.band_fixture())
	band["current_x"] = 66
	band["current_y"] = 10
	await _pick(_tile(band), "unit", int(band["entity"]))
	await _open()
	h._assert_hud("a band of ours opens on its panel's columns", h._hud._jobs.is_about()
		and _model()["sections"].any(func(s: Dictionary) -> bool: return s[Job.KIND] == Job.S_COLUMN))
	Readout.assert_columns_written_out(h, "band")
	Readout.assert_well_formed(h, "band")
	await h._save("about_band")
	await _another_thing_in_the_same_frame()


## Another thing's view, laid under this one's pages in one frame, is drawn with none of their cuts.
func _another_thing_in_the_same_frame() -> void:
	var view := _view()
	var shown: Dictionary = view.model()
	view.show_job(_tall(shown, TALL_TITLE, 0))
	await h._settle()
	await h._settle()
	var pages := view.pages()
	# Taller rows, so the old foot falls inside one of them.
	view.show_job(_tall(shown, OTHER_TITLE, 1))
	await RenderingServer.frame_pre_draw
	var across := _across_the_foot(view)
	h._assert_hud("another thing's view draws nothing under the cuts of the one before (%d pages, %s)"
			% [pages, across], pages > 1 and across.is_empty() and Job_readouts.strays(view).is_empty())
	await h._settle()
	view.show_job(shown)
	await h._settle()


## The sections drawn across the foot of the page turned to.
func _across_the_foot(view: BigView) -> Array:
	var scroll := view.get_node("Scroll") as ScrollContainer
	if is_zero_approx(scroll.modulate.a):
		return []
	var foot := scroll.get_global_rect().end.y
	return view._order.filter(func(root: Control) -> bool:
		var rect := root.get_global_rect()
		return rect.position.y < foot - Job_readouts.STRAY_SLACK and rect.end.y > foot + Job_readouts.STRAY_SLACK
	).map(func(root: Control) -> String: return String(root.name))


## `model` as a thing called `title` with more to say than one page holds: copies of its column `which`
## ahead of the rest.
func _tall(model: Dictionary, title: String, which: int) -> Dictionary:
	var out: Dictionary = model.duplicate(true)
	out["title"] = title
	var sections: Array = out["sections"]
	var column: Dictionary = sections.filter(
		func(s: Dictionary) -> bool: return s[Job.KIND] == Job.S_COLUMN)[which]
	for index in TALL_COLUMNS:
		var copy: Dictionary = column.duplicate(true)
		copy[Job.ID] = "%s%d" % [title, index]
		sections.push_front(copy)
	return out


func _rival() -> void:
	var army := {"unit": RIVAL_UNIT, "faction": 2, "unit_name": RIVAL_NAME, "people_name": "Riverfolk", "x": 66,
		"y": 10, "size_low": 40, "size_high": 70, "certainty": 0.6, "first_seen_turn": TURN - 6, "level": 1,
		"level_word": "Platoon", "status": "marching", "prev_x": 65, "prev_y": 10, "in_sight": true,
		"last_seen_turn": TURN, "kind": "army", "has_strength": true, "strength_low": 2400, "strength_high": 4100,
		"has_readiness": true, "readiness": 0.62, "readiness_word": "worn", "wounded": 2, "has_wounded": true,
		"wounded_seen_turn": TURN, "fatigue": 0.3, "has_stance": true, "defence_share": 0.4, "followed_turns": 3}
	h._hud.update_sighted_armies([army])
	h._hud.release_selection()
	h._show_tile({"x": 66, "y": 10, "terrain_label": "Prairie Steppe", "visibility_state": "active"})
	await h._settle()
	await _open()
	var rows := _rows(Job.SECTION_ABOUT)
	h._assert_hud("a rival army says whose, what it does, how strong and how ready (%s)" % str(rows),
		rows.has("People") and rows.has("Doing") and not rows.has("Strength")
		and (_section(Job.ABOUT_COLUMN_ID % "strength").get("lines", []) as Array).has(HudArmyVocab.ENEMY_COUNT_GUESS)
		and String(rows.get("Readiness", "")).contains("Worn"))
	h._assert_hud("…and its orders, what is not learned said as such",
		rows.get("Stance", "") == "40% defence" and rows.get("Front line", "") == "unknown")
	h._assert_hud("…no row for a verb that can be pressed, and the dim one's reason kept (%s / %s)"
			% [str(rows), str(h._hud._jobs.model()["verbs"])],
		not rows.has("Attack") and String(rows.get("Recon", "")) == "No one free to send as recon."
		and (h._hud._jobs.model()["verbs"] as Array).all(
			func(verb: Dictionary) -> bool: return String(verb.get("tooltip", "")) != ""))
	Readout.assert_columns_written_out(h, "rival army")
	Readout.assert_well_formed(h, "rival army")
	await h._save("about_army")
	for size: Vector2i in [SMALL_CANVAS, WIDE_CANVAS]:
		h._canvas_size = size
		await h._ensure_canvas()
		await h._settle()
		await h._save("about_army_%dx%d" % [size.x, size.y])
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()


## Open the big view on what is picked, hold it to the two shared claims and save it as `about_<state>`.
func _about(state: String) -> void:
	await _open()
	h._assert_hud("%s: the big view opens on it" % state, h._hud._jobs.is_about() and _view().visible)
	Readout.assert_columns_written_out(h, state)
	Readout.assert_well_formed(h, state)
	var fault := Job_readouts.big_fade_fault(h._hud)
	h._assert_hud("%s: its top fades into the map %s" % [state, fault], fault == "")
	await h._save("about_" + state)


func _here_tile(unit: Dictionary) -> Dictionary:
	var tile := BaseFx.food_tile_fixture()
	tile["x"] = HEX.x
	tile["y"] = HEX.y
	tile["units"] = [unit.duplicate(true)]
	tile["herds"] = []
	return tile


## A party out on its errand, and one waiting to be told what next.
func _parties() -> void:
	for phase: String in ["outbound", "awaiting"]:
		var party: Dictionary = BandFx.expedition_fixture()
		party["current_x"] = HEX.x
		party["current_y"] = HEX.y
		party["expedition_phase"] = phase
		h._hud.update_band_alerts([party])
		await _pick(_here_tile(party), "unit", PARTY_ENTITY)
		await _about("party" if phase == "outbound" else "party_awaiting")
		h._assert_hud("…its mission, phase and provisions said once (%s)" % str(_rows(Job.SECTION_ABOUT)),
			not _rows(Job.SECTION_ABOUT).keys().any(func(name: String) -> bool:
				return name in ["Mission", "Phase", "Provisions"]))
	h._assert_hud("a party waiting for orders is told so (%s)" % _view_words(),
		_view_words().contains(HudExpeditionVocab.EXPEDITION_AWAITING_CALLOUT))
	h._hud.update_band_alerts([])


func _view_words() -> String:
	return String(Readout.about_drawn(h)["text"])


func _foreign_band() -> void:
	var band: Dictionary = BandFx.with_band_id(BandFx.band_fixture())
	band["entity"] = FOREIGN_ENTITY
	band["faction"] = FOREIGN_FACTION
	band["current_x"] = HEX.x
	band["current_y"] = HEX.y
	await _pick(_here_tile(band), "unit", FOREIGN_ENTITY)
	await _about("foreign_band")


func _our_army() -> void:
	var camp: Dictionary = StoryFx.camp()
	camp["current_x"] = HEX.x
	camp["current_y"] = HEX.y
	var units: Array = StoryFx.units(int(camp["band_id"]), StoryFx.HOME_WARRIORS, StoryFx.HOME_WARRIORS, 0, false,
		"home")
	for unit: Dictionary in units:
		unit["x"] = HEX.x
		unit["y"] = HEX.y
	h._hud.update_band_alerts([camp])
	h._hud.update_army(units)
	h._hud.release_selection()
	h._show_tile(_here_tile(camp))
	await h._settle()
	h._hud._selectioncard.light_own_army()
	h._hud._selectioncard.subject_changed.emit()
	await h._settle()
	h._assert_hud("our own army is the pick",
		String(h._hud._selection.army().get("side", "")) == HudArmyVocab.SIDE_OWN)
	await _about("own_army")
	h._assert_hud("our army's heading and columns are not repeated as rows",
		_section(Job.SECTION_ABOUT).is_empty())
	h._hud.update_army([])
	h._hud.update_band_alerts([])


## Ground nobody has seen, and ground remembered with what stood on it.
func _fogged(band: Dictionary) -> void:
	await _pick({"x": HEX.x, "y": HEX.y, "visibility_state": "unexplored"}, "land", null)
	await _about("unexplored")
	h._assert_hud("ground nobody has seen is not said to have been seen (%s)" % str(_rows(Job.SECTION_ABOUT)),
		not _rows(Job.SECTION_ABOUT).has("Seen"))
	var tile := _tile(band)
	tile["x"] = HEX.x
	tile["y"] = HEX.y
	tile["visibility_state"] = "discovered"
	tile["units"] = []
	tile["herds"] = []
	await _pick(tile, "land", null)
	await _about("remembered")
	h._assert_hud("remembered ground says its stocks once, as the columns do (%s)" % str(_rows(Job.SECTION_ABOUT)),
		not _rows(Job.SECTION_ABOUT).has("Foraging") and not _rows(Job.SECTION_ABOUT).has("Grazing"))


func _battle(band: Dictionary) -> void:
	h._hud.battles().update_battles([BattleFx.onlooker_field_battle(HEX.x, HEX.y)])
	h._hud.release_selection()
	var tile := _tile(band)
	tile["units"] = []
	tile["herds"] = []
	h._show_tile(tile)
	await h._settle()
	var battles: Array = h._hud._selectioncard.battles_here()
	h._assert_hud("a battle stands on the hex (%d)" % battles.size(), not battles.is_empty())
	if not battles.is_empty():
		h._hud._selectioncard.choose_name("battle", battles[0])
		await h._settle()
		await h._settle()
		h._hud.battles().close_battle_panel()
		await h._settle()
		await _about("battle")
	h._hud.battles().update_battles([])


func _pen(band: Dictionary) -> void:
	var herd: Dictionary = HerdFx.starving_pen_herd_fixture()
	var tile := _tile(band)
	tile["herds"] = [herd]
	tile["units"] = []
	await _pick(tile, "herd", String(herd["id"]))
	await _about("pen")


## A patch planted and worked.
func _planted(band: Dictionary) -> void:
	var tile: Dictionary = ForageFx.field_tile_fixture()
	var worked := band.duplicate(true)
	worked["current_x"] = int(tile["x"])
	worked["current_y"] = int(tile["y"])
	worked["labor_assignments"] = [{"kind": "forage", "target_x": int(tile["x"]), "target_y": int(tile["y"]),
		"workers": 4}]
	h._hud.update_band_alerts([worked])
	tile["units"] = [worked]
	await _pick(tile, "land", null)
	await _about("planted_patch")
	h._assert_hud("a rung row does not open with its own name (%s)" % str(_rows(Job.SECTION_ABOUT)),
		_rows(Job.SECTION_ABOUT).get("Farm", "") == "100%")
	h._hud.update_band_alerts([band])


func _road_and_store(band: Dictionary) -> void:
	var land: Variant = LandReadouts.new()
	land.h = h
	var stores: Variant = LogisticsStores.new()
	stores.h = h
	h._hud.update_ladder_rungs(stores._catalog())
	h._hud.update_ladder_branches([
		{"branch": LogisticsStores.STORE_BRANCH, "area": "food", "source_kind": "tile", "label": "Goods stores"}])
	h._hud.update_intensification([{"faction": 0, "knowledges": {LogisticsStores.STORAGE: 1.0}}])
	h._hud.update_route_rungs(land._route_rung_catalog())
	var road: Dictionary = land._road_fixture(HudRouteVocab.RUNG_KEY_DIRT_ROAD, BUILT_RUNG_METER,
		land.ROAD_DEMAND_DIRT, 0.0, land.ROAD_WANTS_DIRT, 6, true, land.ROAD_FRICTION_DIRT, land.ROAD_LINK_DIRT)
	var tile: Dictionary = land._road_tile_fixture(road)
	h._hud._band_labor.set_roads([road])
	h._hud.update_tile_improvements([{"tile_x": int(tile["x"]), "tile_y": int(tile["y"]), "branch": "goods_stores",
		"current_rung": "goods_stores:storehouse", "is_queued": false, "build_turns_remaining": -1,
		"builders_staffed": 0, "builders_cap": 0, "upkeep_workers_needed": 3, "stores_goods": true,
		"store_capacity": 200.0, "stored_weight": 62.0, "stored_food": 0.0, "stored_goods": [],
		"has_store_owner": false, "store_owner_band": 0, "store_in_reach": true, "store_spoiled": 0.0,
		"own_people": true, "turns_until_lost": -1, "store_life_left": 0.9, "has_owner_tribe": false,
		"owner_tribe": 0, "open_to_people": false, "store_goals": []}])
	await _pick(tile, "land", null)
	await _about("road_and_store")
	h._assert_hud("the hex's road and store are both said (%s)" % _view_words(),
		_view_words().contains("Dirt road") and _view_words().contains("Storehouse"))
	h._hud._jobs.close()
	h._hud._band_labor.set_roads([])
	h._hud.update_tile_improvements([])


## The hover card says the height, beside the temperature.
func _hover_height(band: Dictionary) -> void:
	var tags: Array = HexCardRows.build(_tile(band), h._hud._band_labor)[HudHexCardVocab.MODEL_TAGS]
	var words := tags.map(func(tag: Dictionary) -> String: return String(tag[HudHexCardVocab.TAG_TEXT]))
	h._assert_hud("the hover card says the height (%s)" % str(words), words.has("height %d" % HEIGHT))


func _ways_out(band: Dictionary) -> void:
	await _pick(_tile(band), "land", null)
	await _open()
	_heading_press()
	await h._settle()
	h._assert_hud("the heading again closes it", not h._hud._jobs.is_open() and not _view().visible)
	await _open()
	h._hud.close_job_big()
	await h._settle()
	h._assert_hud("Esc's first step closes it, the ground still picked",
		not h._hud._jobs.is_open() and not h._hud._selection.tile_info().is_empty())
	var controller := h._hud._landpanel as LandPanelController
	controller._on_action({HudLandPanelVocab.ACTION: HudLandPanelVocab.ACT_MORE}, null)
	await h._settle()
	await h._settle()
	h._assert_hud("`N more` opens it at what is here", h._hud._jobs.is_about()
		and _view().section(Job.SECTION_HERE) != null)
	var herd_row: Dictionary = (_section(Job.SECTION_HERE)["rows"] as Array).filter(
		func(row: Dictionary) -> bool: return row["action"].get("kind", "") == "herd")[0]
	h._hud._jobs.on_action(herd_row["action"])
	await h._settle()
	await h._settle()
	h._assert_hud("a link in it picks that thing, and the view becomes its (%s)" % String(_model().get("title", "")),
		h._hud._jobs.is_about() and _view().visible and h._hud._selection.subject() == HudSelectionState.SUBJECT_HERD
		and _section(Job.SECTION_ABOUT).get("title", "") == "The herd")
	h._assert_hud("…where the herd is now the one that is no link",
		(_section(Job.SECTION_HERE)["rows"] as Array).filter(func(row: Dictionary) -> bool:
			return (row["action"] as Dictionary).is_empty()).size() == 1)
	await _pick(_tile(band), "unit", int(band["entity"]))
	h._assert_hud("a new pick closes it", not h._hud._jobs.is_open())
	controller._press_verb(HudComposeVocab.COMPOSE_MISSION_SPLIT, int(band["entity"]))
	await h._settle()
	await h._settle()
	h._assert_hud("a verb's form stands in the big view, and the card stays shut",
		h._hud._jobs.forms.is_open() and not h._hud.is_detail_card_open())
	await h._save("about_card_form")
	h._hud.close_verb_form()
	await h._settle()
	h._assert_hud("closing the form leaves no big view and no card",
		not h._hud._jobs.forms.is_open() and not h._hud.is_detail_card_open())
