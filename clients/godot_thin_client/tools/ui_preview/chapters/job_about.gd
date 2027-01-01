extends RefCounted

## THE BIG VIEW OF WHAT IS PICKED: the ground, a herd, a band, a rival army — every panel column written out,
## the facts no column says, the things on the hex, and the ways out of it.
##
## One chapter of the `ui_preview` state walk, appended last so no existing frame moves.

## The checkpoints this chapter owes the walk, as a floor (`ui_preview.gd`, `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 30

const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

const TURN := 40
const HEIGHT := 31
const RIVAL_UNIT := 990
const RIVAL_NAME := "Reed Spears"
const SMALL_CANVAS := Vector2i(1280, 800)
const WIDE_CANVAS := Vector2i(3840, 1050)
## Nothing in the new look is smaller.
const SMALLEST_TEXT := 18

var h


func run(harness) -> void:
	h = harness
	for child in h.get_children():
		if child is BandCityPanel:
			child.queue_free()
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()
	h._hud.turn_orb._close_popover()
	var band: Dictionary = BandFx.with_band_id(BandFx.band_fixture())
	band["current_x"] = 66
	band["current_y"] = 10
	h._hud.update_band_alerts([band])

	await _ground(band)
	await _herd(band)
	await _own_band()
	await _rival()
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


## Every word the view draws, and the smallest of them.
func _drawn() -> Dictionary:
	var words: Array[String] = []
	var smallest := SMALLEST_TEXT * 10
	for node in _view().find_children("*", "Control", true, false):
		var control := node as Control
		if not control.is_visible_in_tree() or not (control is Label or control is Button):
			continue
		var text := String(control.get("text"))
		if text == "":
			continue
		words.append(text)
		smallest = mini(smallest, control.get_theme_font_size("font_size"))
	return {"text": "\n".join(PackedStringArray(words)), "smallest": smallest}


## Every column of the panel is written out, with every line of its hover that says something new.
func _columns_written_out(label: String) -> void:
	var columns: Array = (h._hud._landpanel as LandPanelController).facts().get("columns", [])
	var said := String(_drawn()["text"]).to_lower()
	var missing: Array[String] = []
	for column: Dictionary in columns:
		if _section(Job.ABOUT_COLUMN_ID % column["id"]).is_empty():
			missing.append(String(column["id"]))
			continue
		for line: String in String(column.get("tooltip", "")).split("\n", false):
			var words := JobModelAbout.clean(line).strip_edges()
			if words != "" and not said.contains(words.to_lower()):
				missing.append("%s: %s" % [column["id"], words])
	h._assert_hud("%s: all %d columns are written out with their hovers (missing %s)"
		% [label, columns.size(), str(missing)], missing.is_empty())


func _well_formed(label: String) -> void:
	var drawn := _drawn()
	var text := String(drawn["text"])
	var bad: Array[String] = []
	for mark: String in ["/turn", "⚠", "▰", "▱", "[color", "[hint", "[url", "≈", " tiles", "🐄", "⚑"]:
		if text.contains(mark):
			bad.append(mark)
	h._assert_hud("%s: no `/turn`, glyph, meter or markup (%s)" % [label, str(bad)], bad.is_empty())
	h._assert_hud("%s: nothing under 18 px (%d)" % [label, drawn["smallest"]], int(drawn["smallest"]) >= SMALLEST_TEXT)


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
	h._assert_hud("…with the height, climate, living and sight rows (%s)" % str(rows),
		rows.get("Height", "") == str(HEIGHT) and rows.get("Climate", "") == "temperate, 18.0 °C"
		and rows.has("How good to live on") and rows.get("Seen", "") == "now")
	var plants: Array = _section(Job.SECTION_PLANTS).get("pens", [])
	h._assert_hud("…each plant with its share and tags (%s)" % str(plants),
		plants.size() == 2 and plants[0]["hay"] == "62%" and String(plants[0]["name"]).contains("staple"))
	var here := _rows(Job.SECTION_HERE)
	h._assert_hud("…and the hex's things, the ground marked picked (%s)" % str(here),
		here.size() == 3 and here.values().any(func(v: String) -> bool: return v.ends_with("picked")))
	_columns_written_out("ground")
	_well_formed("ground")
	await h._save("about_land")
	var odd := JobModelAbout.line_rows(["Moon dust: 3 tiles ⚠"], {}, [], [], "")
	h._assert_hud("a line nobody mapped shows, in the new look's words (%s)" % str(odd),
		odd.size() == 1 and odd[0]["name"] == "Moon dust" and odd[0]["value"] == "3 hexes")


func _herd(band: Dictionary) -> void:
	await _pick(_tile(band), "herd", String(HerdFx.herd_fixture()["id"]))
	await _open()
	h._assert_hud("a herd's big view says `The herd` (%s)" % _section(Job.SECTION_ABOUT).get("title", ""),
		_section(Job.SECTION_ABOUT).get("title", "") == "The herd")
	_columns_written_out("herd")
	_well_formed("herd")
	await h._save("about_herd")


func _own_band() -> void:
	var band: Dictionary = BandFx.with_band_id(BandFx.band_fixture())
	band["current_x"] = 66
	band["current_y"] = 10
	await _pick(_tile(band), "unit", int(band["entity"]))
	await _open()
	h._assert_hud("a band of ours opens on its panel's columns", h._hud._jobs.is_about()
		and _model()["sections"].any(func(s: Dictionary) -> bool: return s[Job.KIND] == Job.S_COLUMN))
	_columns_written_out("band")
	_well_formed("band")
	await h._save("about_band")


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
		rows.has("People") and rows.has("Doing") and String(rows.get("Strength", "")).contains("best guess")
		and String(rows.get("Readiness", "")).contains("Worn"))
	h._assert_hud("…and its orders, what is not learned said as such",
		rows.get("Stance", "") == "40% defence" and rows.get("Front line", "") == "unknown")
	h._assert_hud("…and what recon and attack do", rows.has("Recon") and rows.has("Attack"))
	_columns_written_out("rival army")
	_well_formed("rival army")
	await h._save("about_army")
	for size: Vector2i in [SMALL_CANVAS, WIDE_CANVAS]:
		h._canvas_size = size
		await h._ensure_canvas()
		await h._settle()
		await h._save("about_army_%dx%d" % [size.x, size.y])
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._ensure_canvas()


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
	h._assert_hud("a verb's form stands in the card, and nothing else does",
		h._hud.is_detail_card_open() and not h._hud.tile_detail.visible
		and not h._hud._selectioncard._subject_list.visible and not h._hud._selectioncard._tile_chips.visible)
	await h._save("about_card_form")
	h._hud.close_detail_card()
	await h._settle()
	h._assert_hud("closing the form closes the card", not h._hud.is_detail_card_open())
