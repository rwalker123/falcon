extends RefCounted

const Readout := preload("res://tools/ui_preview/readouts.gd")

## **THE FAMILY LIMIT** (issue #691) - `band_panel_preview`'s states for the breeding ceiling, in a file of
## their own so the fixtures do not grow the 25k-line harness. Driven from the harness's run order
## (`h`), rendering into the same long-lived panel, and APPENDED LAST so no earlier frame moves.
##
## The frames: the Band tab's vitals with the `Family limit` row in each of its readings - room to grow,
## near the limit with a fading member, at the limit (births stopped, kin), in touch with another people
## (one fading), over the limit, starving (births stopped by FOOD, the row calm), and a people that is
## free for good (the row ABSENT) - each with the popover that opens off it where it has something to
## say; the Growth breakdown at the limit (the fourth row); and the split sheet twice - with the FAMILY
## LIMIT block and the home-at-its-limit line, and on a free people (Families rows, no block).

const SIDE_CANVAS := Vector2i(1500, 900)

## The world constants, as the campaign section echoes them: K people per founding line, and the
## head-count at which a people breeds freely for good.
const PEOPLE_PER_LINE := 100
const FREE_BREEDING_AT := 500

## The subject band (the harness's shared fixture keeps entity 904) and the other band it breeds with.
const SUBJECT_ENTITY := 904
const KIN_BAND_NAME := "Barrowmere"
const KIN_BAND_ENTITY := 911
const SUBJECT_NAME := "Ashfell"
## Two other peoples, by the faction ids the name table below names.
const FOREIGN_FACTION_A := 1
const FOREIGN_FACTION_B := 2
const FOREIGN_NAMES := [
	{"faction": 1, "name": "Marrow Clan"},
	{"faction": 2, "name": "Reedfolk"},
]

## The split sheet's stepper: half of the band's 16 workers, so the share is exactly 50%.
const SPLIT_HALF_WORKERS := 8

var h

func _limited(overrides: Dictionary) -> Dictionary:
	var band: Dictionary = h._band_fixture()
	band["name"] = SUBJECT_NAME
	band["fertility_hunger"] = 1.0
	band["fertility_reserve"] = 1.5
	band["fertility_trend"] = 1.0
	band["fertility_ceiling"] = 1.0
	for key in overrides:
		band[key] = overrides[key]
	return band

func _member(entity: int, lines: int, people: int, fading: bool = false) -> Dictionary:
	return {"band_id": entity + h.FIXTURE_BAND_ID_OFFSET, "lines": lines, "people": people,
		"fading": fading}

func _people(faction: int, lines: int, fading: bool = false) -> Dictionary:
	return {"faction": faction, "lines": lines, "fading": fading}

## Two bands in ONE breeding group: both publish the same member set and the same figures.
func _pair(shared: Dictionary) -> Array:
	var main := _limited({"founding_lines": 2, "breeding_peoples": []})
	var kin := _limited({"founding_lines": 2, "breeding_peoples": [], "entity": KIN_BAND_ENTITY,
		"name": KIN_BAND_NAME, "pos": [73, 18], "current_x": 73, "current_y": 18})
	for key in shared:
		main[key] = shared[key]
		kin[key] = shared[key]
	return [main, kin]

func _kin_band() -> Dictionary:
	var kin: Dictionary = h._band_fixture()
	kin["entity"] = KIN_BAND_ENTITY
	kin["name"] = KIN_BAND_NAME
	kin["pos"] = [73, 18]
	kin["current_x"] = 73
	kin["current_y"] = 18
	return kin

## Stage a roster on the FACTION page (the cycler's pinned first entry, reached the way the player
## reaches it) and render it.
func _show_faction(roster: Array) -> void:
	h._push_bands(roster)
	if not h._hud._bandpanel._panel_is_faction:
		h._hud.cycle_panel_band(BandCityPanel.CYCLE_PREV)
	h._panel.set_dock(SIDE_LEFT)
	h._panel.set_active_tab(BandCityPanel.ZONE_BAND)
	await h._settle()

## Step off the faction page onto a band, so the band-tab and split frames render a band.
func _leave_faction() -> void:
	if h._hud._bandpanel._panel_is_faction:
		h._hud.cycle_panel_band(BandCityPanel.CYCLE_NEXT)

## Stage one band as the panel's subject on the Band tab and render it.
func _show(band: Dictionary) -> void:
	_leave_faction()
	h._push_bands([band, _kin_band()])
	h._panel.set_dock(SIDE_LEFT)
	h._panel.set_active_tab(BandCityPanel.ZONE_BAND)
	# The band selected on its own hex, as the live game has it - a popover click re-renders the hosts
	# off the SELECTION, which would otherwise still name the band an earlier chapter left lit.
	h._select_panel_band_on_its_hex()
	await h._settle()

func _vitals_text() -> String:
	var label: RichTextLabel = h._first_rich_text(h._panel._zones.get(BandCityPanel.ZONE_BAND))
	return "" if label == null else Readout.plain_glyph_text(label)

func _popover_text() -> String:
	var label: RichTextLabel = h._hud._disclosures._breakdown_popover_label
	return "" if label == null else label.get_parsed_text()

func _open(kind: String, frame: String) -> void:
	h._click_disclosure(DetailFormat.breakdown_key(kind, {}))
	await h._settle()
	await h._save(frame)

func _close() -> void:
	h._hud._disclosures._close_popover()

func run(harness) -> void:
	h = harness
	LineageWorld.update({"lineage_people_per_line": PEOPLE_PER_LINE,
		"lineage_free_breeding_at": FREE_BREEDING_AT})
	FactionNames.update(FOREIGN_NAMES)
	await h._pin_canvas(SIDE_CANVAS)
	var start_canvas: Vector2i = h._pinned_canvas
	var limit_kind := HudDisclosureVocab.BREAKDOWN_KIND_FAMILY_LIMIT

	# ---- 1. ROOM TO GROW: the row, calm ink, no line under it ------------------------------------
	var both := [_member(SUBJECT_ENTITY, 2, 120), _member(KIN_BAND_ENTITY, 2, 60)]
	await _show_faction(_pair({"breeding_population": 180, "breeding_ceiling": 400,
		"breeding_members": both}))
	await h._save("family_limit_room")
	var text := _vitals_text()
	h._assert_band_panel("family limit: the faction row reads `population / ceiling` (180 / 400)",
		text.contains("Family limit") and text.contains("180 / 400"))
	h._assert_band_panel("family limit: …in order, directly after Growth",
		text.find("Growth") < text.find("Family limit"))
	h._assert_band_panel("family limit: …and says nothing under it while there is room",
		not text.contains("◆") and not text.contains("Stay in touch")
			and not text.substr(maxi(text.find("Family limit"), 0)).contains(HudWorkVocab.FACTION_ALERT_GLYPH))

	# ---- 2. NEAR THE LIMIT, one member fading ----------------------------------------------------
	var fading := [_member(SUBJECT_ENTITY, 2, 120), _member(KIN_BAND_ENTITY, 2, 70, true)]
	await _show_faction(_pair({"breeding_population": 190, "breeding_ceiling": 200,
		"fertility_ceiling": 0.4, "breeding_members": fading}))
	text = _vitals_text()
	h._assert_band_panel("family limit: near the limit the row still renders its value and no line sits under it (got `%s`)"
			% text.replace("\n", " | "),
		text.contains("Family limit") and text.contains("190 / 200") and not text.contains("◆")
			and not text.contains("Room for") and not text.contains("Stay in touch"))
	await _open(limit_kind, "family_limit_near")
	var pop := _popover_text()
	h._assert_band_panel("family limit: the popover lists each member, tags the fading one and ends on the note",
		pop.contains("2 families · 120") and pop.contains(HudLineageVocab.FADING_SUFFIX.strip_edges())
			and pop.contains(HudLineageVocab.CONTACT_NOTE))
	h._assert_band_panel("family limit: …and a ceiling short of free states no stay-in-touch line",
		not pop.contains("Stay in touch"))
	_close()

	# ---- 3. AT THE LIMIT: births stopped, kin ----------------------------------------------------
	await _show_faction(_pair({"breeding_population": 200, "breeding_ceiling": 200,
		"fertility_ceiling": 0.0, "breeding_members": both}))
	await h._save("family_limit_at")
	text = _vitals_text()
	h._assert_band_panel("family limit: at the limit the row renders its value and no kin sentence sits under it",
		text.contains("Family limit") and text.contains("200 / 200") and not text.contains("◆")
			and not text.contains("Too closely related"))
	h._assert_band_panel("family limit: …and the faction Growth reads `Births stopped` beside its flag, not `0% of normal`",
		text.contains(DetailFormat.GROWTH_STOPPED_TEXT) and not text.contains("0% of normal"))

	# ---- 4. A BAND LOST TOUCH: its own group, flagged ---------------------------------------------
	var alone_kin := _kin_band()
	alone_kin.merge({"fertility_hunger": 1.0, "fertility_reserve": 1.5, "fertility_trend": 1.0,
		"fertility_ceiling": 1.0, "founding_lines": 1, "breeding_population": 60,
		"breeding_ceiling": 100, "breeding_members": [_member(KIN_BAND_ENTITY, 1, 60)],
		"breeding_peoples": []}, true)
	var main_alone := _limited({"founding_lines": 2, "breeding_population": 150, "breeding_ceiling": 400,
		"breeding_members": [_member(SUBJECT_ENTITY, 2, 150)], "breeding_peoples": []})
	await _show_faction([main_alone, alone_kin])
	await _open(limit_kind, "family_limit_lost_touch")
	text = _vitals_text()
	pop = _popover_text()
	h._assert_band_panel("family limit: the main group is the larger one (150 / 400; got `%s`)"
		% text.replace("\n", " | "), text.contains("150 / 400"))
	h._assert_band_panel("family limit: …a band out of touch wears the page's WARN mark with its count (#1008)",
		text.substr(maxi(text.find("Family limit"), 0)).contains(HudWorkVocab.FACTION_ALERT_GLYPH + "1")
		and not text.contains("1 band"))
	h._assert_band_panel("family limit: …and no line under the row names it (the popover does)",
		not text.contains("◆") and not text.contains("out of touch") and not text.contains(KIN_BAND_NAME))
	h._assert_band_panel("family limit: …the popover lists it under OUT OF TOUCH against its own limit",
		pop.contains(HudLineageVocab.OUT_OF_TOUCH_LABEL) and pop.contains(KIN_BAND_NAME)
			and pop.contains("60 / 100"))
	_close()

	# ---- 5. IN TOUCH WITH ANOTHER FACTION, one of them fading --------------------------------------
	await _show_faction(_pair({"breeding_population": 330, "breeding_ceiling": 500,
		"breeding_members": [_member(SUBJECT_ENTITY, 2, 140), _member(KIN_BAND_ENTITY, 2, 190)],
		"breeding_peoples": [_people(FOREIGN_FACTION_A, 3), _people(FOREIGN_FACTION_B, 2, true)]}))
	text = _vitals_text()
	h._assert_band_panel("family limit: a people one step from free shows its row and no `stay in touch` line under it",
		text.contains("Family limit") and text.contains("330 / %d" % FREE_BREEDING_AT)
			and not text.contains("Stay in touch") and not text.contains("◆"))
	await _open(limit_kind, "family_limit_peoples")
	pop = _popover_text()
	h._assert_band_panel("family limit: …the popover carries the stay-in-touch sentence, before the contact note",
		pop.contains(HudLineageVocab.STAY_IN_TOUCH_FORMAT % FREE_BREEDING_AT)
			and pop.find("Stay in touch") < pop.find(HudLineageVocab.CONTACT_NOTE))
	h._assert_band_panel("family limit: the popover names the other factions by their published names",
		pop.contains("Marrow Clan") and pop.contains("+3 families") and pop.contains("Reedfolk")
			and pop.contains("+2 families"))
	_close()

	# ---- 6. LIFTED: no row at all -----------------------------------------------------------------
	await _show_faction(_pair({"breeding_population": 620, "breeding_ceiling": 0,
		"breeding_members": both}))
	await h._save("family_limit_lifted")
	h._assert_band_panel("family limit: a people free for good shows no Family limit row",
		not _vitals_text().contains("Family limit"))

	# ---- 7. THE BAND TAB: the row is gone, the Growth fourth factor stays ----------------------------------
	await _show(_limited({"founding_lines": 2, "breeding_population": 200, "breeding_ceiling": 200,
		"fertility_ceiling": 0.0, "breeding_members": [_member(SUBJECT_ENTITY, 2, 200)],
		"breeding_peoples": []}))
	h._click_disclosure(DetailFormat.breakdown_key(HudDisclosureVocab.BREAKDOWN_KIND_GROWTH,
		{"entity": SUBJECT_ENTITY}))
	await h._settle()
	await h._save("family_limit_band_tab")
	text = _vitals_text()
	h._assert_band_panel("family limit: the Band tab no longer carries the row or its line",
		not text.contains("Family limit") and not text.contains("◆"))
	h._assert_band_panel("family limit: …Growth reads `Births stopped` and its breakdown keeps `too few families`",
		text.contains(DetailFormat.GROWTH_STOPPED_TEXT)
			and _popover_text().contains(DetailFormat.FERTILITY_LABEL_CEILING))
	_close()

	# ---- 8. THE SPLIT SHEET, with the FAMILY LIMIT block and the home-at-limit line ------------------------
	var splitting := _limited({"founding_lines": 4, "breeding_population": 430, "breeding_ceiling": 500,
		"fertility_ceiling": 0.5,
		"breeding_members": [_member(SUBJECT_ENTITY, 4, 30), _member(KIN_BAND_ENTITY, 2, 400)],
		"breeding_peoples": []})
	h._push_bands([splitting, _kin_band()])
	h._panel.set_dock(SIDE_LEFT)
	h._panel.set_active_tab(&"parties")
	await h._open_split_sheet(SPLIT_HALF_WORKERS)
	await h._settle()
	await h._save("family_limit_split")
	var sheet := _workers_tooltip()
	h._assert_band_panel("family limit: the Workers tooltip states the lines each half holds (`4 → 2`; %s)"
			% sheet.replace("\n", " | "),
		sheet.contains("families 4 → 2") and sheet.contains("2 families"))
	h._assert_band_panel("family limit: …the family-limit line prices both halves (`200 · home 400`)",
		sheet.contains("Family limit:") and sheet.contains("500, shared") and sheet.contains("200 · home 400"))
	h._assert_band_panel("family limit: …and the home half is told it would sit at its limit",
		sheet.contains(HudComposeVocab.SPLIT_LIMIT_HOME_AT))
	h._assert_band_panel("family limit: …and the sheet itself carries none of those strings as visible labels",
		_sheet_visible_labels().find("Family limit") < 0 and _sheet_visible_labels().find("4 → 2") < 0
			and _sheet_visible_labels().find("shared") < 0)
	h._close_split_sheet()

	# ---- 9. THE SPLIT SHEET on a free people: Families rows, no block ----------------------------------------
	var free := _limited({"founding_lines": 4, "breeding_population": 620, "breeding_ceiling": 0,
		"breeding_members": [_member(SUBJECT_ENTITY, 4, 620)], "breeding_peoples": []})
	h._push_bands([free, _kin_band()])
	await h._open_split_sheet(SPLIT_HALF_WORKERS)
	await h._settle()
	await h._save("family_limit_split_free")
	sheet = _workers_tooltip()
	h._assert_band_panel("family limit: a free people's split tooltip still shows families, with no limit line",
		sheet.contains("families 4 → 2") and not sheet.contains("Family limit:"))
	h._close_split_sheet()

	# ---- 10. THE ARITHMETIC, PNG-less --------------------------------------------------------------------------
	_assert_split_arithmetic()

	# Put the world back: nothing here may leak into a frame after it.
	LineageWorld.reset()
	FactionNames.reset()
	await h._pin_canvas(start_canvas)

## The split sheet's readouts ride the tooltip on its `Workers` key label (a Label tooltip is only
## live with a non-ignore mouse filter, which is asserted along with the text).
func _workers_tooltip() -> String:
	var label := _find_workers_label(h._sheet_root())
	if label == null:
		h._fail("family limit: the split sheet has no `%s` key label" % HudComposeVocab.SPLIT_STEPPER_LABEL)
		return ""
	h._assert_band_panel("family limit: the Workers label can show its tooltip",
		label.mouse_filter == Control.MOUSE_FILTER_STOP)
	return label.tooltip_text

func _find_workers_label(node: Node) -> Label:
	if node is Label and (node as Label).text == HudComposeVocab.SPLIT_STEPPER_LABEL:
		return node as Label
	for child in node.get_children():
		var found := _find_workers_label(child)
		if found != null:
			return found
	return null

## Every visible Label's text on the sheet (tooltips are not text, so this is what is DRAWN).
func _sheet_visible_labels() -> String:
	return _text_of(h._sheet_root())

func _text_of(node: Node) -> String:
	if node == null:
		return ""
	var parts: Array[String] = []
	if node is Label:
		parts.append((node as Label).text)
	elif node is Button:
		parts.append((node as Button).text)
	for child in node.get_children():
		parts.append(_text_of(child))
	return " | ".join(parts)

## The claims a frame cannot carry: the half-up rounding, the clamp, and the one-line band.
func _assert_split_arithmetic() -> void:
	h._assert_band_panel("family limit: 5 lines at 50% take 3 (round half up)",
		HudLineageVocab.split_taken(5, 0.5) == 3)
	h._assert_band_panel("family limit: a split never takes every line of a many-line band",
		HudLineageVocab.split_taken(4, 1.0) == 3 and HudLineageVocab.split_taken(4, 0.0) == 1)
	h._assert_band_panel("family limit: a one-line band copies its line (takes 1, keeps 1)",
		HudLineageVocab.split_taken(1, 0.9) == 1 and HudLineageVocab.split_home_lines(1, 1) == 1)
	var one_line := {"founding_lines": 1,
		"breeding_members": [_member(SUBJECT_ENTITY, 1, 80)], "breeding_peoples": [_people(1, 2)]}
	var limits := HudLineageVocab.split_limits(one_line, 1)
	h._assert_band_panel("family limit: a one-line band's halves are priced at half a line (%s)" % str(limits),
		int(limits["new_limit"]) == PEOPLE_PER_LINE / 2
			and int(limits["home_limit"]) == mini((3 - 1) * PEOPLE_PER_LINE + PEOPLE_PER_LINE / 2,
				FREE_BREEDING_AT))
	# Two LINKED one-line halves: `union_lines` reads 2, so the uncapped home limit would be 150 - past
	# the published 100 they share. Neither half may out-grow the linked ceiling.
	var linked := {"founding_lines": 1, "breeding_ceiling": PEOPLE_PER_LINE,
		"breeding_members": [_member(SUBJECT_ENTITY, 1, 40), _member(KIN_BAND_ENTITY, 1, 40)],
		"breeding_peoples": []}
	var capped := HudLineageVocab.split_limits(linked, 1)
	h._assert_band_panel("family limit: two linked one-line halves never price past the shared ceiling (%s)"
			% str(capped),
		HudLineageVocab.union_lines(linked) == 2 and int(capped["home_limit"]) <= PEOPLE_PER_LINE
			and int(capped["new_limit"]) <= PEOPLE_PER_LINE)
