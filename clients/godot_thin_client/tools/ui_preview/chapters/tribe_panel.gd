extends RefCounted

## THE TRIBE ON SCREEN (#863, `.claude/rules/client/tribe-panel.md`): the tribe replaces its bands in the
## Band panel's switcher, owns a page, drills into a member band with a breadcrumb, stands in for its members on
## the `Band:` picker and the Production overlay's picker, and raises its leader's proposal on the turn orb.
##
## One chapter of the `ui_preview` state walk, appended LAST so no earlier frame moves. Every claim is made
## against fixture dicts shaped as the native decoder shapes them (`tribe_id`, `tribe_member_bands`,
## `tribe_levy_ceiling`, `tribe_works`, `tribe_proposal`, `for_tribe`, `scouting_stretch`).
##
## **THE COMMAND LINES ARE ASSERTED THROUGH THE REAL EMITTERS** - a press on the control, the HUD signal it
## raises, and `Main.format_tribe_command` / `format_tribe_scout` / `format_chief_proposal` spelling it.

const BUILD_WORD := "Build"
const JobReadout := preload("res://tools/ui_preview/job_readouts.gd")
const HudJobVocab := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const EXPECTED_CHECKPOINTS := 104

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const ArmyFx := preload("res://tools/ui_preview/fixtures_army.gd")
const DoorQ := preload("res://tools/ui_preview/door_query.gd")
const NodeQuery := preload("res://tools/ui_preview/node_query.gd")
const LandReadouts := preload("res://tools/ui_preview/chapters/land_readouts.gd")
const TileBranches := preload("res://tools/ui_preview/chapters/tile_branches.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

var h

const TRIBE_ID := 7
const TRIBE_NAME := "Reedwater tribe"
const PINEWOLD := {"name": "Pinewold", "band_id": 11, "entity": 1101, "x": 10, "y": 36}
const GREYFEN := {"name": "Greyfen", "band_id": 12, "entity": 1102, "x": 44, "y": 28}
const SALTMARCH := {"name": "Saltmarch", "band_id": 13, "entity": 1103, "x": 46, "y": 30}
const ASHFELL := {"name": "Ashfell", "band_id": 14, "entity": 1104, "x": 60, "y": 12}
const ANCHOR := Vector2i(44, 28)
const SCOUT_RANGE := 2
## A member's share of the tribe's edge is a fraction on the wire (the live game sends 0.44, 0.61, 0.56).
const FRACTIONAL_STRETCH := 0.44
const LEVY_NORMAL := 3
const PROPOSAL_KEY := "monument@44,28"
const PROPOSAL_TEXT := "Raise it at (44, 28)?"
const PROPOSAL_TITLE := "Monument"
const PROPOSAL_PURPOSE := "For the whole tribe"
const FACTION := 0
## The tribe is the second entry of the walk (the faction page leads) and Ashfell the third.
const EXPECTED_SWITCHER_COUNT := 3
const WORKS_AT := Vector2i(44, 28)
const STORE_AT := Vector2i(45, 30)
const FOR_TRIBE_FORAGE_AT := Vector2i(72, 19)
## Greyfen's hands, and what is building for the tribe: 2 builders on the levied patch's declared build and 3 on
## the road it keeps at a `route` shared work. Five of its six builders are the tribe's.
const GREYFEN_HANDS := 24
const PATCH_BUILDERS := 2
const ROAD_BUILDERS := 3
const GREYFEN_HOME := 12
const GREYFEN_TRIBE := 9
const GREYFEN_IDLE := 3
## Bands and rows for the tall left-docked page: each band gets this many extra forage rows.
const TALL_EXTRA_ROWS := 6
## The chief given to every opened member on the tall page.
const CHIEF_NAME := "Orrin"
## A sim-minted name longer than the dock: the band line must clip it, not widen the panel.
const LONG_BAND_NAME := "Greyfen-upon-the-Long-and-Winding-Reedwater-Marshes-of-the-North"

## **A GUARD AT 0 SOLDIERS IS STILL A GUARD** (issue #981 playtest): the line and the link are always there, the link
## opens the order of battle on the Squad (or the Squad-size guard itself), and "N of M" appears while it wants more.
func _guard_empty() -> void:
	var bandpanel = h._hud._bandpanel
	var oob = h._hud.order_of_battle()
	h._hud.update_army(ArmyFx.guard_empty(TRIBE_ID))
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	var line := _panel().find_child(HudTribeVocab.GUARD_BOX_NODE, true, false)
	h._assert_hud("guard 0/8: the Guard box names 'Reedwater Guard' and reads '0 of 8 soldiers' (got '%s')" % _labels_text(line),
		_labels_text(line).contains("Reedwater Guard") and _labels_text(line).contains("0 of 8 soldiers"))
	await h._save("tribe_guard_empty")
	var link := line.find_child("GuardLink", true, false) as Button
	h._assert_hud("guard 0/8: the guard link is present", link != null)
	if link != null:
		link.pressed.emit()
		await h._settle()
		h._assert_hud("guard 0/8: the link opens the view with the guard's Squad selected",
			oob.is_open() and oob.selected_id() == ArmyFx.GUARD_SQUAD)
		oob.close()
	h._hud.update_army(ArmyFx.guard_fresh(TRIBE_ID))
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	line = _panel().find_child(HudTribeVocab.GUARD_BOX_NODE, true, false)
	h._assert_hud("fresh guard: the Guard box reads 'Reedwater Guard' and '0 soldiers' (got '%s')" % _labels_text(line),
		_labels_text(line).contains("Reedwater Guard") and _labels_text(line).contains("0 soldiers")
			and not _labels_text(line).contains("0 of 8"))
	link = line.find_child("GuardLink", true, false) as Button
	h._assert_hud("fresh guard: the link is present and opens on the guard itself (a Squad-size guard)", link != null)
	if link != null:
		link.pressed.emit()
		await h._settle()
		h._assert_hud("fresh guard: the view opens with the guard selected", oob.is_open() and oob.selected_id() == ArmyFx.BAND_UNIT)
		oob.close()
	h._hud.update_army([])
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()

## **THE GUARD, DEFENCE AND BANDS BOXES** (#980): the Guard box with its Levy picker and link; one Defence box per
## member carrying the militia stepper; the Bands boxes with no militia row; the box grid's columns (2 on the bottom dock's
## Tribe zone, 3 on a side dock) and an opened band sitting alone in its row.
const GREYFEN_STATIONED := 6
const GREYFEN_MILITIA := 8
const GREYFEN_SHORT := 3
const SALTMARCH_MILITIA := 4
const BOTTOM_COLUMNS := 2
const SIDE_COLUMNS := 3
## A band box's own column before any rows: the head, the sub-line and the crew row.
const OPEN_BOX_BARE_CHILDREN := 3

## The army section for the page: a guard over one Squad stationed at Greyfen (`home_band` 12), home or marching.
func _stationed_units(away: bool) -> Array:
	var units := ArmyFx.guard_empty(TRIBE_ID)
	var squad: Dictionary = units[2]
	squad["warriors"] = GREYFEN_STATIONED
	squad["soldiers_want"] = GREYFEN_STATIONED
	squad["home_band"] = GREYFEN["band_id"]
	squad["has_home_band"] = true
	squad["station_band"] = GREYFEN["band_id"]
	if away:
		squad["status"] = "marching"
		squad["target_name"] = "Ashfell"
		squad["target_band"] = ASHFELL["band_id"]
	(units[1] as Dictionary)["warriors"] = GREYFEN_STATIONED
	return units

func _grid_columns(root: Node, which: int) -> int:
	var grids := _collect_meta(root, HudTribeVocab.BOX_GRID_META)
	return int((grids[which] as Node).get_meta(HudTribeVocab.BOX_GRID_META)) if grids.size() > which else -1

## **THE MILITARY TAB** of a city or tribe page: four tabs in order; the Guard and Defence boxes in the Military zone and
## none in the City / Tribe zone, on the wide shell and on the narrow one.
func _military_tab(panel: BandCityPanel, bandpanel, frame: String, first_tab: String) -> void:
	var labels: Array = []
	for zone in panel._zone_order():
		labels.append(panel._tab_label_text(zone))
	var expected := [first_tab, HudWorkVocab.ZONE_TAB_WORK, HudWorkVocab.ZONE_TAB_ARMY,
		HudWorkVocab.ZONE_TAB_PEOPLES]
	h._assert_hud("%s page: the tabs read %s (%s)" % [frame, str(expected), str(labels)], labels == expected)
	for edge in [SIDE_BOTTOM, SIDE_LEFT]:
		panel.set_dock(edge)
		panel.set_active_tab(BandCityPanel.ZONE_ARMY)
		bandpanel.rerender()
		await h._settle()
		await h._settle()
		var shell := "wide" if panel.is_wide_shell() else "narrow"
		var military := panel.block_host(BandCityPanel.ZONE_ARMY, null)
		var guard := military.find_child(HudTribeVocab.GUARD_BOX_NODE, true, false) if military != null else null
		h._assert_hud("%s page, %s: the Military zone holds the Guard box and one Defence box per member" % [frame, shell],
			guard != null and _collect_meta(military, HudTribeVocab.DEFENCE_BOX_META).size() == 3)
		await h._save("%s_military_%s" % [frame, shell])
		panel.set_active_tab(BandCityPanel.ZONE_BAND)
		await h._settle()
		var own := panel.block_host(BandCityPanel.ZONE_BAND, null)
		h._assert_hud("%s page, %s: the %s zone holds no Guard and no Defence box" % [frame, shell, first_tab],
			own != null and own.find_child(HudTribeVocab.GUARD_BOX_NODE, true, false) == null
				and _collect_meta(own, HudTribeVocab.DEFENCE_BOX_META).is_empty())
		await h._save("%s_zone_%s" % [frame, shell])
	panel.set_dock(SIDE_BOTTOM)
	bandpanel.rerender()
	await h._settle()

## The Military tab's badge as the panel holds it, `""` for none.
func _military_badge(panel: BandCityPanel) -> String:
	return String((panel._tab_badges.get(BandCityPanel.ZONE_ARMY, {}) as Dictionary).get("text", ""))

func _boxes() -> void:
	var bandpanel = h._hud._bandpanel
	var panel := _panel()
	h._hud.update_army([])
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	await h._settle()
	var guard_box := _panel().find_child(HudTribeVocab.GUARD_BOX_NODE, true, false)
	h._assert_hud("no guard unit: the Guard box is drawn with the Levy picker and no order-of-battle link",
		guard_box != null and guard_box.find_child(HudTribeVocab.GUARD_LINK_NODE, true, false) == null
			and _collect_meta(guard_box, HudTribeVocab.LEVY_PICKER_META).size() == 1
			and _labels_text(guard_box).contains("0 of") and _labels_text(guard_box).contains("workers serve in the guard"))
	var defence := _collect_meta(_panel(), HudTribeVocab.DEFENCE_BOX_META)
	h._assert_hud("one Defence box per member band (%d)" % defence.size(), defence.size() == 3)
	var none_text := 0
	var steppers := 0
	for box in defence:
		if _labels_text(box).contains("no soldiers"):
			none_text += 1
		if (box as Node).find_child(HudTribeVocab.MILITIA_ROW_NODE, true, false) != null:
			steppers += 1
	h._assert_hud("with no guard stationed each Defence box says `no soldiers` and carries the militia stepper (%d, %d)"
		% [none_text, steppers], none_text == 3 and steppers == 3)
	var band_boxes := _collect_meta(_panel(), HudTribeVocab.BAND_LINE_META)
	var band_steppers := 0
	for box in band_boxes:
		band_steppers += _collect_named(box, HudTribeVocab.MILITIA_ROW_NODE).size()
	h._assert_hud("a band's box carries no militia row (%d boxes, %d rows)" % [band_boxes.size(), band_steppers],
		band_boxes.size() == 3 and band_steppers == 0)
	h._assert_hud("the bottom dock's Tribe zone flows %d boxes to a row (%d)" % [BOTTOM_COLUMNS, _grid_columns(_panel(), 0)],
		_grid_columns(_panel(), 0) == BOTTOM_COLUMNS)
	var rows := _collect_meta((_collect_meta(_panel(), HudTribeVocab.TRIBE_PAGE_META)[0] as Node), HudTribeVocab.BOX_ROW_META)
	var widths_ok := true
	for row in rows:
		widths_ok = widths_ok and (row as Control).size.x <= panel.zone_size(BandCityPanel.ZONE_ARMY).x + 0.5
	h._assert_hud("no box row is wider than its zone (%s vs %.0f)" % [str(rows.map(func(r): return (r as Control).size.x)), panel.zone_size(BandCityPanel.ZONE_ARMY).x], widths_ok)
	await h._save("tribe_boxes_bottom")

	var armed_roster := _roster()
	for member in armed_roster:
		var member_id := int(member["band_id"])
		if member_id == int(GREYFEN["band_id"]):
			member[HudBattleVocab.MILITIA_KEY] = GREYFEN_MILITIA
			member[HudBattleVocab.MILITIA_SHORT_KEY] = float(GREYFEN_SHORT)
			member[HudBattleVocab.WORKING_AGE_KEY] = GREYFEN_HANDS
			member[HudBattleVocab.STATIONED_SOLDIERS_KEY] = GREYFEN_STATIONED
		elif member_id == int(SALTMARCH["band_id"]):
			member[HudBattleVocab.MILITIA_KEY] = SALTMARCH_MILITIA
			member[HudBattleVocab.WORKING_AGE_KEY] = GREYFEN_HANDS
	h._hud.update_band_alerts(armed_roster)
	h._hud.update_army(_stationed_units(false))
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	var greyfen_box: Node = null
	for box in _collect_meta(_panel(), HudTribeVocab.DEFENCE_BOX_META):
		if int((box as Node).get_meta(HudTribeVocab.DEFENCE_BOX_META)) == int(GREYFEN["band_id"]):
			greyfen_box = box
	var greyfen_text := _labels_text(greyfen_box)
	h._assert_hud("a camp short of weapons says `5 of 8 militia armed` and carries the amber alert (%s)" % greyfen_text,
		greyfen_box != null and greyfen_text.contains("%d of %d militia armed" % [GREYFEN_MILITIA - GREYFEN_SHORT, GREYFEN_MILITIA])
			and greyfen_box.find_child(HudTribeVocab.MILITIA_ALERT_NODE, true, false) != null)
	var greyfen_bar := _collect_meta(greyfen_box, HudTribeVocab.DEFENCE_BAR_META)
	var bar_facts: Dictionary = (greyfen_bar[0] as Node).get_meta(HudTribeVocab.DEFENCE_BAR_META) if not greyfen_bar.is_empty() else {}
	h._assert_hud("the bar splits soldiers, armed and unarmed militia on the largest camp's scale (%s)" % str(bar_facts),
		bar_facts == {"soldiers": GREYFEN_STATIONED, "armed": GREYFEN_MILITIA - GREYFEN_SHORT, "unarmed": GREYFEN_SHORT,
			"scale": GREYFEN_STATIONED + GREYFEN_MILITIA})
	var stationed := _collect_meta(_panel(), HudTribeVocab.DEFENCE_SOLDIERS_META)
	var texts: Array[String] = []
	for label in stationed:
		texts.append(String((label as Node).get_meta(HudTribeVocab.DEFENCE_SOLDIERS_META)))
	h._assert_hud("Greyfen holds the stationed Squad: `6 soldiers`, the other camps `no soldiers` (%s)" % str(texts),
		texts == ["no soldiers", "6 soldiers", "no soldiers"])
	var guard_text := _labels_text(_panel().find_child(HudTribeVocab.GUARD_BOX_NODE, true, false))
	h._assert_hud("the Guard box reads `6 soldiers` and `at Greyfen` (%s)" % guard_text,
		guard_text.contains("6 soldiers") and guard_text.contains("at Greyfen") and guard_text.contains("Order of battle"))
	await h._save("tribe_boxes_stationed")
	h._assert_hud("the Military badge counts the one camp short of weapons, hot (%s)" % _military_badge(panel),
		_military_badge(panel) == "1" and bool(panel._tab_badges[BandCityPanel.ZONE_ARMY]["hot"]))
	bandpanel.render_faction()
	await h._settle()
	h._assert_hud("the faction page inherits no Military badge (%s)" % _military_badge(panel), _military_badge(panel) == "")
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()

	# The Squad is away, so no soldiers stand at Greyfen (the cohort's `stationed_soldiers` is 0).
	var away_roster := armed_roster.duplicate(true)
	for member in away_roster:
		member[HudBattleVocab.STATIONED_SOLDIERS_KEY] = 0
	h._hud.update_band_alerts(away_roster)
	h._hud.update_army(_stationed_units(true))
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	texts.clear()
	for label in _collect_meta(_panel(), HudTribeVocab.DEFENCE_SOLDIERS_META):
		texts.append(String((label as Node).get_meta(HudTribeVocab.DEFENCE_SOLDIERS_META)))
	h._assert_hud("with the Squad marching Greyfen reads `guard away` (%s)" % str(texts),
		texts == ["no soldiers", "guard away", "no soldiers"])
	guard_text = _labels_text(_panel().find_child(HudTribeVocab.GUARD_BOX_NODE, true, false))
	h._assert_hud("…and the Guard box says where it is: `Marching on Ashfell` (%s)" % guard_text,
		guard_text.contains("Marching on Ashfell") and not guard_text.contains("at Greyfen"))
	await h._save("tribe_boxes_away")

	await _walking_boxes(armed_roster)

	# A side dock: three to a row, and an opened band alone in its row.
	h._hud.update_army(_stationed_units(false))
	panel.set_dock(SIDE_RIGHT)
	panel.set_active_tab(BandCityPanel.ZONE_ARMY)
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	await h._settle()
	h._assert_hud("a side dock's Military zone flows %d boxes to a row (%d)" % [SIDE_COLUMNS, _grid_columns(_panel(), 0)],
		_grid_columns(_panel(), 0) == SIDE_COLUMNS)
	await h._save("tribe_boxes_side")
	panel.set_active_tab(BandCityPanel.ZONE_WORK)
	bandpanel._tribe_open_folds["%d:%d" % [TRIBE_ID, int(PINEWOLD["band_id"])]] = true
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	await h._settle()
	var open_rows: Array[int] = []
	for row in _collect_meta(_panel(), HudTribeVocab.BOX_ROW_META):
		open_rows.append(int((row as Node).get_meta(HudTribeVocab.BOX_ROW_META)))
	h._assert_hud("an opened band sits alone in its row of the Bands grid, the other two share the next (%s)" % str(open_rows),
		open_rows == [1, 2])
	var clipped_names: Array[String] = []
	for link in _collect_meta(_panel(), HudTribeVocab.NAME_LINK_META):
		var shown := (link as Button).text
		var text_w := ThemeDB.fallback_font.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1,
			HudTribeVocab.BAND_LINE_FONT_SIZE).x
		if shown != String(link.get_meta(HudTribeVocab.NAME_LINK_META)) or (link as Button).size.x < text_w:
			clipped_names.append(shown)
	h._assert_hud("every band box shows its whole name on the side dock, none clipped (%s)" % str(clipped_names),
		clipped_names.is_empty() and not _collect_meta(_panel(), HudTribeVocab.NAME_LINK_META).is_empty())
	var open_box: Node = null
	for box in _collect_meta(_panel(), HudTribeVocab.BAND_LINE_META):
		if int((box as Node).get_meta(HudTribeVocab.BAND_LINE_META)) == int(PINEWOLD["band_id"]):
			open_box = box
	h._assert_hud("side dock: an opened band's rows are INSIDE its box (box column holds %d children) and nothing is split into pieces"
			% [(open_box.get_child(0).get_child_count() if open_box != null else -1)],
		open_box != null and open_box.get_child(0).get_child_count() > OPEN_BOX_BARE_CHILDREN
			and _box_pieces(_panel()).is_empty())
	await h._save("tribe_boxes_side_open")
	bandpanel._tribe_open_folds.clear()
	panel.set_active_tab(BandCityPanel.ZONE_BAND)
	panel.set_dock(SIDE_BOTTOM)
	h._hud.update_army([])
	h._hud.update_band_alerts(_roster())
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	h._assert_hud("no camp short of weapons, no Military badge (%s)" % _military_badge(panel), _military_badge(panel) == "")

const PINEWOLD_STATIONED := 4
const WALKER_UNIT := 40
const WALKER_NAME := "2nd Squad"
const WALKER_TURNS := 2

## **A UNIT WALKING TO A NEW STATION** (#983): a guard of two Squads, 6 soldiers standing at Greyfen and 4 walking from
## Pinewold to Saltmarch. The Guard box counts both and says where they stand, with an amber line for the walker; the
## destination's Defence box says which unit is on the way in place of `no soldiers`, and Pinewold, left behind, stands
## empty.
func _walking_boxes(armed_roster: Array) -> void:
	var bandpanel = h._hud._bandpanel
	var units := _stationed_units(false)
	var walker := (units[2] as Dictionary).duplicate(true)
	walker["id"] = WALKER_UNIT
	walker["name"] = WALKER_NAME
	walker["warriors"] = PINEWOLD_STATIONED
	walker["soldiers_want"] = PINEWOLD_STATIONED
	walker["home_band"] = PINEWOLD["band_id"]
	walker["station_band"] = PINEWOLD["band_id"]
	walker["walking_to"] = SALTMARCH["band_id"]
	walker["walk_turns_left"] = WALKER_TURNS
	units.append(walker)
	(units[1] as Dictionary)["warriors"] = GREYFEN_STATIONED + PINEWOLD_STATIONED
	var roster := armed_roster.duplicate(true)
	for member in roster:
		if int(member["band_id"]) != int(GREYFEN["band_id"]):
			member[HudBattleVocab.STATIONED_SOLDIERS_KEY] = 0
	h._hud.update_band_alerts(roster)
	h._hud.update_army(units)
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	await h._settle()
	var guard_text := _labels_text(_panel().find_child(HudTribeVocab.GUARD_BOX_NODE, true, false))
	h._assert_hud("walking: the Guard box reads `10 soldiers in 2 units` and `at 2 bands` (%s)" % guard_text,
		guard_text.contains("10 soldiers in 2 units") and guard_text.contains("at 2 bands"))
	var walking := _panel().find_child(HudTribeVocab.GUARD_WALKING_NODE, true, false) as Label
	h._assert_hud("walking: an amber line says one unit walks to a new garrison (%s)" % [walking.text if walking != null else "none"],
		walking != null and walking.text == "1 unit walking to a new garrison")
	var texts: Array[String] = []
	for label in _collect_meta(_panel(), HudTribeVocab.DEFENCE_SOLDIERS_META):
		texts.append(String((label as Node).get_meta(HudTribeVocab.DEFENCE_SOLDIERS_META)))
	h._assert_hud("walking: Saltmarch names the unit on the way, Greyfen holds 6, Pinewold stands empty (%s)" % str(texts),
		texts == ["no soldiers", "6 soldiers", "2nd Squad on the way · 2 turns"])
	await h._save("tribe_boxes_walking")
	h._hud.update_band_alerts(armed_roster)

## Every box piece under `root` (`HudWidgets.BOX_PIECE_META`), in tree order, as `[{kind, style}]`.
func _box_pieces(root: Node) -> Array:
	var out: Array = []
	for node in _collect_meta(root, String(HudWidgets.BOX_PIECE_META)):
		out.append({"kind": String((node as Node).get_meta(HudWidgets.BOX_PIECE_META)),
			"style": (node as PanelContainer).get_theme_stylebox("panel") as StyleBoxFlat})
	return out

## A run of pieces reads as one box: every piece has both side borders, the first the top border and not the bottom, the
## last the bottom and not the top, and the ones between neither.
func _pieces_read_as_one_box(pieces: Array) -> bool:
	if pieces.size() < 2:
		return false
	for i in range(pieces.size()):
		var style: StyleBoxFlat = pieces[i]["style"]
		var first := i == 0
		var last := i == pieces.size() - 1
		if style.border_width_left <= 0 or style.border_width_right <= 0:
			return false
		if (style.border_width_top > 0) != first or (style.border_width_bottom > 0) != last:
			return false
	return true

func _collect_named(root: Node, node_name: String, out: Array = []) -> Array:
	if root.name == node_name:
		out.append(root)
	for child in root.get_children():
		_collect_named(child, node_name, out)
	return out

func _member(spec: Dictionary, in_tribe: bool, short_stretch: bool) -> Dictionary:
	var band := BandFx.band_fixture()
	band.merge({"name": spec["name"], "id": spec["name"], "band_id": spec["band_id"],
		"entity": spec["entity"], "current_x": spec["x"], "current_y": spec["y"],
		"pos": [spec["x"], spec["y"]]}, true)
	var rows: Array = []
	for row in band["labor_assignments"]:
		var copy: Dictionary = (row as Dictionary).duplicate()
		if String(copy["kind"]) == "scout":
			copy["for_tribe"] = in_tribe
			copy["scouting_stretch"] = FRACTIONAL_STRETCH if in_tribe else 0.0
			copy["scouting_reach"] = 1 if short_stretch else SCOUT_RANGE
			copy["scouting_range"] = SCOUT_RANGE
		else:
			copy["for_tribe"] = false
		rows.append(copy)
	band["labor_assignments"] = rows
	if in_tribe:
		band.merge({
			"tribe_id": TRIBE_ID, "tribe_name": TRIBE_NAME,
			"tribe_member_names": ["Pinewold", "Greyfen", "Saltmarch"],
			"tribe_member_bands": [11, 12, 13],
			"tribe_levy_ceiling": LEVY_NORMAL, "tribe_scouting_range": SCOUT_RANGE,
			"has_belief_anchor": true, "belief_anchor_x": ANCHOR.x, "belief_anchor_y": ANCHOR.y,
			"tribe_works": _works(),
			"tribe_proposal": {"key": PROPOSAL_KEY, "kind": "monument", "title": PROPOSAL_TITLE, "purpose": PROPOSAL_PURPOSE, "text": PROPOSAL_TEXT,
				"tile_x": ANCHOR.x, "tile_y": ANCHOR.y, "for_band": 12},
		}, true)
	else:
		band.merge({"tribe_id": 0, "tribe_name": "", "tribe_member_names": [], "tribe_member_bands": [],
			"tribe_levy_ceiling": 0, "tribe_works": [], "tribe_proposal": {},
			"has_belief_anchor": false}, true)
	return band

func _works() -> Array:
	return [
		{"x": WORKS_AT.x, "y": WORKS_AT.y, "branch": "route", "target_rung": "route:dirt_road",
			"priority": "normal", "bands": [12, 11], "workers": 5},
		{"x": STORE_AT.x, "y": STORE_AT.y, "branch": "food_stores", "target_rung": "",
			"priority": "normal", "bands": [13], "workers": 3},
	]

func _roster(short_stretch: bool = true) -> Array:
	var pinewold := _member(PINEWOLD, true, false)
	var greyfen := _member(GREYFEN, true, short_stretch)
	# 24 hands: 15 on rows, 3 idle, so 6 are building (the residual `builders_of` reads).
	greyfen["working_age"] = GREYFEN_HANDS
	var saltmarch := _member(SALTMARCH, true, false)
	# Greyfen carries one forage row the tribe levied, so the drilled panel shows the `for the tribe` mark.
	(greyfen["labor_assignments"] as Array).insert(1, {"kind": "forage", "workers": 2,
		"target_x": FOR_TRIBE_FORAGE_AT.x, "target_y": FOR_TRIBE_FORAGE_AT.y, "floor": 0.5,
		"actual_yield": 0.2, "sustainable_yield": 0.2, "workers_needed": 2, "overdraws": false,
		"for_tribe": true, "max_workers": 0, "hold_crew": 0, "reach_crew": 2, "keepers_staffed": 0,
		"kitted_staffed": 0, "bare_staffed": 2, "useful_crew": 2})
	return [pinewold, greyfen, saltmarch, _member(ASHFELL, false, false)]

## A chief and standing food / fodder orders on a member, with every forage and hunt row listed under the food
## order: the widest rows the Work zone draws (the orders group, the `Also` lines, kit clauses, the pill lines).
func _give_chief_orders(member: Dictionary) -> void:
	member["leader_kind"] = 1
	member["name"] = LONG_BAND_NAME
	member["id"] = LONG_BAND_NAME
	member["leader_name"] = CHIEF_NAME
	member["band_orders"] = [
		{"kind": "food", "target": 20, "priority": "high", "chief_owned": true, "draw": 4.0, "on_hand": 12.0,
			"has_site": false, "site_x": 0, "site_y": 0, "sustainable": 4.0, "has_consumers": true,
			"hold_heads": 8, "hold_wanted": 8, "refill_heads": 4, "refill_wanted": 4, "take": 6.0,
			"limit": "kit", "limit_item": "extraordinarily_long_named_basket_kit_item", "limit_count": 7, "land_gives": 0.0},
		{"kind": "fodder", "target": 10, "priority": "normal", "chief_owned": true, "draw": 2.0, "on_hand": 6.0,
			"has_site": false, "site_x": 0, "site_y": 0, "sustainable": 2.0, "has_consumers": true,
			"hold_heads": 2, "hold_wanted": 2, "refill_heads": 2, "refill_wanted": 2, "take": 3.0,
			"limit": "", "limit_item": "", "limit_count": 0, "land_gives": 0.0},
	]
	for row in member["labor_assignments"]:
		var kind := String((row as Dictionary).get("kind", ""))
		if kind == "forage" or kind == "hunt":
			(row as Dictionary)["fauna_id"] = "an_extraordinarily_long_named_herd_species_here"
			(row as Dictionary)["order_kind"] = "food"
			(row as Dictionary)["chief_owned"] = true

func _panel() -> BandCityPanel:
	return h._hud._bandpanel._panel

func _collect_meta(root: Node, meta: String, out: Array = []) -> Array:
	if root == null:
		return out
	if root.has_meta(meta):
		out.append(root)
	for child in root.get_children():
		_collect_meta(child, meta, out)
	return out

func _labels_text(root: Node) -> String:
	var parts: Array[String] = []
	var stack: Array = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Label:
			parts.append((node as Label).text)
		elif node is Button:
			parts.append((node as Button).text)
		elif node is RichTextLabel:
			parts.append((node as RichTextLabel).get_parsed_text())
		stack.append_array(node.get_children())
	return " | ".join(parts)

func _count_text() -> String:
	return String(_panel()._count_label.text)

func _press_first(root: Node, meta: String) -> bool:
	var found := _collect_meta(root, meta)
	if found.is_empty():
		return false
	(found[0] as Button).pressed.emit()
	return true

const BAND_PANEL_RESERVER := &"band_panel"

func run(harness) -> void:
	h = harness
	# The REAL Band/City panel, docked BOTTOM so the wide shell shows every zone at once (a side dock tabs them and
	# the other tab's nodes are detached). Released again at the end, so nothing downstream inherits its strip.
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	panel.reservation_changed.connect(func(edge: int, size: float) -> void:
		MAIN_SCRIPT.push_hud_strip(h._hud, BAND_PANEL_RESERVER, edge, size,
			MAIN_SCRIPT.band_dock_overlays_hud(edge, size, h._hud, panel)))
	panel.set_dock(SIDE_BOTTOM)
	h._hud.set_band_city_panel(panel)
	h._hud.update_ladder_branches([
		{"branch": "route", "area": "food", "source_kind": "road", "label": "Road"},
		{"branch": "food_stores", "area": "food", "source_kind": "tile", "label": "Food stores"},
	])
	var roster := _roster()
	h._hud.update_band_alerts(roster)
	# What is being built, published on the SOURCES: the levied patch and the road Greyfen keeps at the tribe's work.
	h._hud._band_labor.set_forage_patches([{"x": FOR_TRIBE_FORAGE_AT.x, "y": FOR_TRIBE_FORAGE_AT.y,
		"builders_staffed": PATCH_BUILDERS}])
	h._hud._band_labor.set_roads([{"tile_x": WORKS_AT.x, "tile_y": WORKS_AT.y, "has_keeper": true,
		"keeper_band_id": GREYFEN["band_id"], "builders_staffed": ROAD_BUILDERS}])
	var bandpanel = h._hud._bandpanel

	# ---- THE SWITCHER: the faction page, the tribe and Ashfell ------------------------------------------
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	h._assert_hud("the switcher walks [faction page, Reedwater tribe, Ashfell] - 3 entries, not 5 (%d)"
			% bandpanel._cycler_count(), bandpanel._cycler_count() == EXPECTED_SWITCHER_COUNT)
	h._assert_hud("the tribe is entry 2 of 3 (%s)" % _count_text(), _count_text() == "2 / 3")
	h._assert_hud("the tribe page's title is the tribe's name (%s)" % _panel()._name_label.text,
		_panel()._name_label.text == TRIBE_NAME)
	var subtitle := "3 bands · gathering place (%d, %d)" % [ANCHOR.x, ANCHOR.y]
	var drawn_subtitle: String = _panel()._position_label.text
	h._assert_hud("…and its subtitle states the bands and the gathering place (%s)" % drawn_subtitle,
		drawn_subtitle == subtitle)
	h._assert_hud("a band's own breadcrumb is hidden on the tribe page", not _panel()._breadcrumb_row.visible)
	var band_zone := _collect_meta(_panel(), HudTribeVocab.TRIBE_PAGE_META)
	h._assert_hud("the tribe page's band zone is built", not band_zone.is_empty())
	var zone_text := _labels_text(_panel())
	h._assert_hud("the Food vital is summed across the three bands, and no per-band vital is on the page",
		zone_text.contains("Food") and not zone_text.contains("Morale:") and not zone_text.contains("Growth:"))
	h._assert_hud("the People bar is one bar with the bands chip (%s)" % zone_text.substr(0, 0),
		zone_text.contains("3 bands"))
	h._assert_hud("the scouting line names Greyfen's short stretch",
		zone_text.contains("Not enough scouts: Greyfen's side sees only +1 of +2 tiles"))
	h._assert_hud("the Bands section lists the three members, collapsed, with their sub-lines",
		_collect_meta(_panel(), HudTribeVocab.BAND_LINE_META).size() == 3
			and _collect_meta(_panel(), HudTribeVocab.SUB_LINE_META).size() == 3)
	await h._save("tribe_page")
	await _military_tab(panel, bandpanel, "tribe", HudTribeVocab.ZONE_TAB_TRIBE)
	await _boxes()
	await _guard_empty()

	# ---- the sub-line and crew bar arithmetic -----------------------------------------------------------
	var split := TribeRoster.crew_split(h._hud._band_labor, roster[1], TribeRoster.works(roster))
	h._assert_hud("a band line splits the band's People-bar total three ways, builders included: Greyfen at home %d, for the tribe %d, idle %d"
			% [split["home"], split["tribe"], split["idle"]],
		int(split["tribe"]) == GREYFEN_TRIBE and int(split["home"]) == GREYFEN_HOME
			and int(split["idle"]) == GREYFEN_IDLE and int(split["tribe_rows"]) == 2)
	var people: Dictionary = h._hud._band_labor.people_split(roster[1])
	h._assert_hud("…and the three sum to the band's own working + idle (%d + %d), not to the rows alone"
			% [people["working"], people["idle"]],
		int(split["home"]) + int(split["tribe"]) + int(split["idle"]) == int(people["working"]) + int(people["idle"])
			and int(people["working"]) + int(people["idle"]) == GREYFEN_HANDS)
	h._assert_hud("…and the sub-line drops zero parts (%s)" % TribePage.sub_line({"jobs": 0, "tribe_rows": 0, "idle": 2}),
		TribePage.sub_line({"jobs": 0, "tribe_rows": 0, "idle": 2}) == "2 idle"
			and TribePage.sub_line({"jobs": 3, "tribe_rows": 1, "idle": 0}) == "3 jobs · 1 for the tribe")
	h._assert_hud("the crew bar's tooltip carries the same sentence",
		_collect_meta(_panel(), HudTribeVocab.CREW_BAR_META).size() == 3
			and String((_collect_meta(_panel(), HudTribeVocab.CREW_BAR_META)[1] as Control).tooltip_text).contains(
				"Greyfen: %d at home, %d for the tribe, %d idle" % [GREYFEN_HOME, GREYFEN_TRIBE, GREYFEN_IDLE]))

	# ---- one band opened ---------------------------------------------------------------------------------
	h._assert_hud("pressing a band's fold opens its line", _press_first(_panel(), HudTribeVocab.FOLD_META))
	await h._settle()
	var opened := _labels_text(_panel())
	h._assert_hud("an opened line shows the band's rows as the Band panel builds them (Agriculture section)",
		opened.contains("Agriculture") or opened.contains("AGRICULTURE"))
	var band_pieces := _box_pieces(_panel())
	h._assert_hud("bottom dock: an opened band's box continues as pieces - side borders on all, top on the first, bottom on the last (%s)"
			% str(band_pieces.map(func(p): return p["kind"])),
		_pieces_read_as_one_box(band_pieces))
	h._assert_hud("bottom dock: the box's first piece is the band's bar and the rows follow as separate blocks (%d pieces)" % band_pieces.size(),
		band_pieces.size() > 1 and String(band_pieces[0]["kind"]) == HudWidgets.BOX_PIECE_FIRST)
	await h._save("tribe_page_band_open")

	# ---- shared works --------------------------------------------------------------------------------
	var works := _collect_meta(_panel(), HudTribeVocab.WORK_ROW_META)
	h._assert_hud("Shared works lists one row per tribe work (%d)" % works.size(), works.size() == 2)
	var works_text := _labels_text(_panel())
	h._assert_hud("a work is named by its branch label and tile, with the target rung",
		works_text.contains("Road (44, 28)") and works_text.contains("Dirt Road") or works_text.contains("Dirt road"))
	h._assert_hud("…a work says only its workers, never who it is handed to (%s)" % works_text,
		works_text.contains("5 workers") and works_text.contains("3 workers") and not works_text.contains("handed"))
	await _senders_of_shared_works(bandpanel, roster)
	bandpanel._tribe_open_folds.clear()

	# ---- the tribe page's own commands ------------------------------------------------------------------
	var lines: Array = []
	var record := func(p: Dictionary) -> void: lines.append(String(MAIN_SCRIPT.format_tribe_command(p).get("line", "")))
	h._hud.tribe_command_requested.connect(record)
	var scouts: Array = []
	var record_scout := func(p: Dictionary) -> void: scouts.append(String(MAIN_SCRIPT.format_tribe_scout(p).get("line", "")))
	h._hud.tribe_scout_requested.connect(record_scout)
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	var picker := _collect_meta(_panel(), HudTribeVocab.LEVY_PICKER_META)
	h._assert_hud("the levy ceiling is a four-way picker standing at Normal", picker.size() == 1
		and (picker[0] as OptionButton).item_count == 4 and (picker[0] as OptionButton).text == "Normal")
	h._assert_hud("…with the levy tooltip", (picker[0] as OptionButton).tooltip_text.begins_with("How much of each band's spare hands"))
	(picker[0] as OptionButton).item_selected.emit(3)
	var plus: Button = null
	for button in _collect_meta(_panel(), HudWorkVocab.SCOUT_RANGE_VALUE_META):
		var row := (button as Node).get_parent()
		for sibling in row.get_children():
			if sibling is Button and (sibling as Button).tooltip_text == HudWorkVocab.SCOUT_RANGE_FARTHER_ARIA:
				plus = sibling
	h._assert_hud("the scouting stepper is on the tribe page", plus != null)
	if plus != null:
		plus.pressed.emit()
	var stop_button: Button = null
	for work_row in _collect_meta(_panel(), HudTribeVocab.WORK_ROW_META):
		for node in _all_buttons(work_row as Node):
			if (node as Button).text == HudTribeVocab.STOP_LABEL and stop_button == null:
				stop_button = node
	h._assert_hud("each shared work has a Stop", stop_button != null)
	if stop_button != null:
		stop_button.pressed.emit()
	h._hud.tribe_command_requested.disconnect(record)
	h._hud.tribe_scout_requested.disconnect(record_scout)
	h._assert_hud("High sends `tribe_levy 0 11 high`, Stop sends `tribe_work 0 11 stop route 44 28` (%s)" % str(lines),
		lines == ["tribe_levy 0 11 high", "tribe_work 0 11 stop route 44 28"])
	h._assert_hud("the stepper sends `tribe_scout 0 11 3` (%s)" % str(scouts), scouts == ["tribe_scout 0 11 3"])

	# ---- the covered edge ---------------------------------------------------------------------------------
	h._hud.update_band_alerts(_roster(false))
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	h._assert_hud("when every stretch reaches the range the line counts the scouts riding the edge",
		_labels_text(_panel()).contains("scouts out, all +2 tiles watched"))
	h._hud.update_band_alerts(roster)

	_assert_scout_edge_line()

	# ---- DRILL-IN ----------------------------------------------------------------------------------------
	h._hud.show_unit_selection(roster[1])
	await h._settle()
	h._assert_hud("a member's panel is its own, with the breadcrumb above the title",
		_panel()._breadcrumb_row.visible and _panel()._breadcrumb_link.text == "‹ Reedwater tribe"
			and _panel()._name_label.text == "Greyfen band")
	h._assert_hud("while drilled in the cycler counts the tribe's members only (%s)" % _count_text(),
		_count_text() == "2 / 3")
	var drilled := _labels_text(_panel())
	h._assert_hud("a member's Scouting range is read-only: `+2 tiles · set by the tribe`",
		drilled.contains("+2 tiles · set by the tribe")
			and _collect_meta(_panel(), HudTribeVocab.SCOUT_READONLY_META).size() == 1)
	h._assert_hud("…and a levied row carries the `for the tribe` mark",
		_collect_meta(_panel(), HudTribeVocab.FOR_TRIBE_MARK_META).size() == 1)
	await h._save("tribe_drilled_band")
	bandpanel.cycle_band(1)
	await h._settle()
	h._assert_hud("the arrows step through the members (Saltmarch, 3 / 3)",
		_panel()._name_label.text == "Saltmarch band" and _count_text() == "3 / 3")
	bandpanel.cycle_band(1)
	await h._settle()
	h._assert_hud("…and wrap within the tribe (Pinewold, 1 / 3), never onto Ashfell",
		_panel()._name_label.text == "Pinewold band" and _count_text() == "1 / 3")
	var crumb := _collect_meta(_panel(), HudTribeVocab.BREADCRUMB_META)
	h._assert_hud("the breadcrumb link is a control", crumb.size() == 1)
	(crumb[0] as Button).pressed.emit()
	await h._settle()
	h._assert_hud("pressing it renders the tribe's page", _panel()._name_label.text == TRIBE_NAME
		and bandpanel._tribe_page_id == TRIBE_ID)
	# A lone band is its own entry, with no breadcrumb.
	h._hud.show_unit_selection(roster[3])
	await h._settle()
	h._assert_hud("a lone band's panel has no breadcrumb and walks the top-level switcher (%s)" % _count_text(),
		not _panel()._breadcrumb_row.visible and _count_text() == "3 / 3")
	# A tribe that dissolves falls back to its first former member.
	bandpanel.render_tribe(TRIBE_ID)
	var dissolved := roster.duplicate(true)
	for band in dissolved:
		band["tribe_id"] = 0
		band["tribe_name"] = ""
	h._hud.update_band_alerts(dissolved)
	await h._settle()
	h._assert_hud("a dissolved tribe falls back to its first former member's own panel",
		bandpanel._tribe_page_id == 0 and _panel()._name_label.text == "Pinewold band")
	h._hud.update_band_alerts(roster)

	# ---- THE ROAD CARD'S `Band:` PICKER ----------------------------------------------------------------
	var land := LandReadouts.new()
	land.h = h
	h._hud.update_route_rungs(land._route_rung_catalog())
	h._hud.update_intensification([{"faction": FACTION, "knowledges": {
		HudFloraVocab.KNOWLEDGE_TRACK_ROADBUILDING: 1.0, HudFloraVocab.KNOWLEDGE_TRACK_PAVING: 1.0}}])
	var road := land._road_fixture(HudRouteVocab.RUNG_KEY_TRAIL, 0.0, 0.0, 0.0, 0, 0, false,
		land.ROAD_FRICTION_TRAIL, land.ROAD_LINK_TRAIL)
	var road_tile := land._road_tile_fixture(road)
	var drawer = h._hud._drawercompose
	var road_lines: Array = []
	var road_record := func(p: Dictionary) -> void: road_lines.append(String(MAIN_SCRIPT.format_tribe_command(p).get("line", "")))
	h._hud.tribe_command_requested.connect(road_record)
	var build_lines: Array = []
	var build_record := func(p: Dictionary) -> void: build_lines.append(String(MAIN_SCRIPT.format_improvement(p, []).get("line", "")))
	h._hud.improvement_requested.connect(build_record)
	bandpanel.render_tribe(TRIBE_ID)
	h._show_tile(road_tile)
	await h._settle()
	h._assert_hud("the road card opens", await _open_road_card())
	await h._settle()
	h._assert_hud("the road card's `Band:` picker names the tribe by default (%s)" % _picker_face(),
		_picker_face() == TRIBE_NAME)
	h._assert_hud("…its fold is closed", _fold_open_state() == false)
	var road_picker := _picker_in(drawer._road_ladder)
	h._assert_hud("…no fold button stands beside the road card's picker",
		road_picker != null and _row_has_only_the_pulldown(road_picker))
	h._assert_hud("…its last entry is Production's fold wording",
		road_picker != null and road_picker.get_item_text(road_picker.item_count - 1) == HudTribeVocab.PICKER_FOLD_SHOW_ENTRY)
	await h._save("tribe_road_picker_folded")
	_fold_via_popup(_picker_in(drawer._road_ladder))
	await h._settle()
	var entries := _picker_entries()
	h._assert_hud("opening the fold lists the members indented beneath the tribe, then Ashfell (%s)" % str(entries),
		entries == [TRIBE_NAME, "Pinewold", "Greyfen", "Saltmarch", "Ashfell"] and _fold_open_state() == true)
	var open_picker := _picker_in(drawer._road_ladder)
	if open_picker != null:
		open_picker.show_popup()
		await h._settle()
	await h._save("tribe_road_picker_open")
	if open_picker != null:
		open_picker.get_popup().hide()
	_fold_via_popup(_picker_in(drawer._road_ladder))
	await h._settle()
	var grade_row := _rung_button(HudRouteVocab.RUNG_KEY_DIRT_ROAD)
	h._assert_hud("the card offers the grade rung", grade_row != null)
	if grade_row != null:
		grade_row.pressed.emit()
	await h._settle()
	h._assert_hud("a tribe grade sends `tribe_work 0 11 route 9 36 route:dirt_road`, not `build` (%s / %s)"
			% [str(road_lines), str(build_lines)],
		road_lines == ["tribe_work 0 11 route %d %d route:dirt_road" % [land.ROAD_TILE.x, land.ROAD_TILE.y]]
			and build_lines.is_empty())
	# A member picked: the old command.
	road_lines.clear()
	h._show_tile(road_tile)
	await h._settle()
	await _open_road_card()
	await h._settle()
	_fold_via_popup(_picker_in(drawer._road_ladder))
	await h._settle()
	_pick_entry("Pinewold")
	await h._settle()
	h._assert_hud("picking a member lists that band (%s)" % _picker_face(), _picker_face() == "Pinewold")
	grade_row = _rung_button(HudRouteVocab.RUNG_KEY_DIRT_ROAD)
	if grade_row != null:
		grade_row.pressed.emit()
	await h._settle()
	h._assert_hud("a member's grade is the old `build grade 0 11 9 36` (%s / %s)" % [str(road_lines), str(build_lines)],
		road_lines.is_empty() and build_lines == ["build grade 0 11 %d %d" % [land.ROAD_TILE.x, land.ROAD_TILE.y]])
	h._hud.tribe_command_requested.disconnect(road_record)
	h._hud.improvement_requested.disconnect(build_record)
	drawer._dismiss_road_ladder()

	# ---- THE STORE'S JOB (storage) ------------------------------------------------------------------
	var tb := TileBranches.new()
	tb.h = h
	h._hud.update_ladder_rungs(tb._catalog())
	h._hud.update_ladder_branches([
		{"branch": TileBranches.BELIEF_BRANCH, "area": "lore", "source_kind": "tile", "label": "Sacred site"},
		{"branch": TileBranches.STORES_BRANCH, "area": "food", "source_kind": "tile", "label": "Food stores"},
		{"branch": "route", "area": "food", "source_kind": "road", "label": "Road"},
	])
	h._hud.update_ladder_knowledge(tb._knowledge_roster())
	var tile_lines: Array = []
	var tile_record := func(p: Dictionary) -> void: tile_lines.append(String(MAIN_SCRIPT.format_tribe_command(p).get("line", "")))
	h._hud.tribe_command_requested.connect(tile_record)
	var labor_lines: Array = []
	var labor_record := func(p: Dictionary) -> void: labor_lines.append(str(p.get("kind", "")))
	h._hud.assign_labor_requested.connect(labor_record)
	var tile_info := tb._tile(0.0)
	bandpanel.render_tribe(TRIBE_ID)
	tb._knowledge(1.0, 1.0)
	h._show_tile(tile_info)
	await h._settle()
	await _open_store_job(tile_info)
	h._assert_hud("the store's job defaults to the tribe from the tribe's page (%s)" % _job_who(),
		_job_who() == TRIBE_NAME)
	h._assert_hud("…and the job has no crew stepper, only `Build`",
		not " | ".join(JobReadout.lines(h._hud._jobs.view)).contains("Crew") and _job_build() != null)
	await h._save("tribe_store_job")
	var commit := _job_build()
	h._assert_hud("the job's `Build` is present", commit != null)
	if commit != null:
		commit.pressed.emit()
	await h._settle()
	h._assert_hud("a tribe's first build names the first rung: `tribe_work 0 11 food_stores 8 8 food_stores:storage_pit`, no assign_labor (%s / %s)"
			% [str(tile_lines), str(labor_lines)],
		tile_lines == ["tribe_work 0 11 %s %d %d food_stores:storage_pit" % [TileBranches.STORES_BRANCH, TileBranches.TILE_X, TileBranches.TILE_Y]]
			and labor_lines.is_empty())
	# A rung pressed from the tribe's strip: through the rung card.
	tile_lines.clear()
	h._show_tile(tile_info)
	h._hud._jobs.close()
	await h._settle()
	h._hud._rungcard.open_tile_track(TribeRoster.address_band(TribeRoster.members(
		h._hud._band_labor.player_bands(), TRIBE_ID)), tile_info, TileBranches.STORES_BRANCH, 0, null,
		{"faction": FACTION, "band_id": 11})
	await h._settle()
	var pit := _rung_button("food_stores:storage_pit", h._hud._rungcard.card())
	h._assert_hud("the tribe's rung card offers the pit", pit != null)
	if pit != null:
		pit.pressed.emit()
	await h._settle()
	h._assert_hud("a tribe rung press sends `tribe_work 0 11 food_stores 8 8 food_stores:storage_pit` (%s)" % str(tile_lines),
		tile_lines == ["tribe_work 0 11 %s %d %d food_stores:storage_pit" % [
			TileBranches.STORES_BRANCH, TileBranches.TILE_X, TileBranches.TILE_Y]])
	# The stop-building link of the same card, while the pit is being built: it puts the SHARED WORK down. A line with
	# no `stop` and no rung reads to the sim as "keep the target", so the link would do nothing.
	var building_row := tb._improvement_row(TileBranches.STORES_BRANCH, "")
	building_row["is_queued"] = true
	building_row["build_turns_remaining"] = 5
	h._hud.update_tile_improvements([building_row])
	tile_lines.clear()
	h._hud._rungcard.open_tile_track(TribeRoster.address_band(TribeRoster.members(
		h._hud._band_labor.player_bands(), TRIBE_ID)), tile_info, TileBranches.STORES_BRANCH, 0, null,
		{"faction": FACTION, "band_id": 11})
	await h._settle()
	var stop_cells := _collect_meta(h._hud._rungcard.card(), HudWorkVocab.WORK_STRIP_STOP_META)
	h._assert_hud("a tribe's rung card being built offers a stop link (%d)" % stop_cells.size(), stop_cells.size() == 1)
	if stop_cells.size() == 1:
		for child in (stop_cells[0] as Node).get_children():
			if child is Button:
				(child as Button).pressed.emit()
				break
	await h._settle()
	h._assert_hud("the tribe card's stop link sends `tribe_work 0 11 stop food_stores 33 9` (%s)" % str(tile_lines),
		tile_lines == ["tribe_work 0 11 stop %s %d %d" % [
			TileBranches.STORES_BRANCH, TileBranches.TILE_X, TileBranches.TILE_Y]])
	h._hud.update_tile_improvements([])
	# A member picked on `Who`: today's `assign_labor` row. The job is read before anything was declared.
	h._hud._jobs.close()
	h._hud.release_selection()
	h._show_tile(tile_info)
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	await _open_store_job(tile_info)
	h._assert_hud("`Who` offers Production's fold wording", _who_button(HudTribeVocab.PICKER_FOLD_SHOW_ENTRY) != null)
	await _press_who(HudTribeVocab.PICKER_FOLD_SHOW_ENTRY)
	h._assert_hud("the fold keeps the pick on the tribe (%s)" % _job_who(), _job_who() == TRIBE_NAME)
	h._assert_hud("…and lists the members beneath it", _who_button(HudJobVocab.MEMBER_INDENT + "Pinewold") != null)
	await h._save("tribe_store_job_who")
	await _press_who(HudJobVocab.MEMBER_INDENT + "Greyfen")
	tile_lines.clear()
	labor_lines.clear()
	h._assert_hud("picking a member lists that band (%s)" % _job_who(), _job_who() == "Greyfen")
	commit = _job_build()
	if commit != null:
		commit.pressed.emit()
	await h._settle()
	h._assert_hud("a member's crew is today's `assign_labor` row, no tribe line (%s / %s)" % [str(tile_lines), str(labor_lines)],
		tile_lines.is_empty() and labor_lines == ["tile"])
	h._hud.tribe_command_requested.disconnect(tile_record)
	h._hud.assign_labor_requested.disconnect(labor_record)
	# Drilled in: the card defaults to that member.
	h._hud._jobs.close()
	h._hud._band_labor._pending_labor.clear()
	h._hud.show_unit_selection(roster[1])
	await h._settle()
	h._show_tile(tile_info)
	drawer._compose.begin_tile_source("", -1)
	await _open_store_job(tile_info)
	h._assert_hud("opened from a member's own panel the job defaults to that band (%s / %s / %s)" % [_job_who(), h._hud._jobs.subject_key(), str(h._hud._jobs.model().get("sections", []))],
		_job_who() == "Greyfen")
	h._hud._jobs.close()
	h._hud.update_tile_improvements([])
	await h._settle()

	# ---- THE PRODUCTION OVERLAY'S SCOPE -------------------------------------------------------------------
	# The overlay's dropdown lists the whole people, then the tribe in place of its members with a fold beside it,
	# exactly as the switcher does; the tribe's ⚒ launches it scoped to the tribe, and the member walk follows.
	h._hud.update_band_alerts(roster)
	var bands: Array = h._hud._band_labor.player_bands()
	var labels: Array = []
	for entry in ProductionScope.entries(bands, false):
		labels.append(String(entry[ProductionScope.KEY_LABEL]))
	h._assert_hud("the production picker lists the whole people, the tribe in place of its members, then Ashfell (%s)" % str(labels),
		labels == [ProductionScope.whole_label(), TRIBE_NAME, "Ashfell"])
	labels = []
	for entry in ProductionScope.entries(bands, true):
		labels.append(String(entry[ProductionScope.KEY_LABEL]))
	h._assert_hud("opening the fold lists the members' benches (%s)" % str(labels),
		labels == [ProductionScope.whole_label(), TRIBE_NAME, "Pinewold", "Greyfen", "Saltmarch", "Ashfell"])
	var launched: Dictionary = roster[0].duplicate()
	launched[HudTribeVocab.OPEN_TRIBE_KEY] = true
	var opens: Array = []
	var on_open := func() -> void: opens.append(true)
	h._hud.production_open_requested.connect(on_open)
	h._hud.production().launch(launched)
	h._hud.production_open_requested.disconnect(on_open)
	h._assert_hud("the tribe page's ⚒ asks for the overlay once, scoped to the tribe", opens.size() == 1)
	h._hud.production().note_channel(OverlayChannels.PRODUCTION_KEY)
	await h._settle()
	h._assert_hud("…and the overlay opens on the tribe's scope (%s)" % str(h._hud.production().scope()),
		ProductionScope.is_tribe(h._hud.production().scope())
			and ProductionScope.tribe_of(h._hud.production().scope()) == TRIBE_ID)
	await h._save("tribe_production_scope")
	var picked: Dictionary = roster[1].duplicate()
	picked[HudCraftingVocab.BAND_BENCH_KEY] = {"orders": [], "workers": 0}
	h._hud.production().on_unit_selected(picked)
	await h._settle()
	h._assert_hud("a member selected on the map scopes the overlay to its own bench",
		ProductionScope.is_band(h._hud.production().scope())
			and ProductionScope.entity_of(h._hud.production().scope()) == int(roster[1]["entity"]))
	h._hud.production().note_channel("")
	await h._settle()

	# ---- THE TURN ORB ----------------------------------------------------------------------------------
	var orb_lines: Array = []
	var orb_record := func(p: Dictionary) -> void: orb_lines.append(String(MAIN_SCRIPT.format_chief_proposal(p).get("line", "")))
	h._hud.chief_proposal_requested.connect(orb_record)
	h._hud.update_band_alerts(roster)
	h._hud.turn_orb.open_popover()
	await h._settle()
	var proposal_label := "%s · %s" % [PROPOSAL_TITLE, TRIBE_NAME]
	h._assert_hud("the orb carries ONE row for the tribe's proposal: `Monument · <tribe>`, its purpose and the sim's sentence",
		NodeQuery.has_label_containing(h._hud.turn_orb._popover, proposal_label)
			and _orb_texts(proposal_label) == 1 and NodeQuery.has_label_containing(h._hud.turn_orb._popover, PROPOSAL_PURPOSE)
			and NodeQuery.has_label_containing(h._hud.turn_orb._popover, PROPOSAL_TEXT))
	h._assert_hud("…with Approve and Not now",
		_orb_buttons("Approve").size() == 1 and _orb_buttons("Not now").size() == 1)
	await h._save("tribe_orb_proposal")
	(_orb_buttons("Approve")[0] as Button).pressed.emit()
	await h._settle()
	h._hud.turn_orb.open_popover()
	await h._settle()
	(_orb_buttons("Not now")[0] as Button).pressed.emit()
	h._hud.chief_proposal_requested.disconnect(orb_record)
	h._assert_hud("Approve sends `tribe_proposal 0 11 approve %s`, Not now `... defer %s`, never approve_proposal (%s)"
			% [PROPOSAL_KEY, PROPOSAL_KEY, str(orb_lines)],
		orb_lines == ["tribe_proposal 0 11 approve %s" % PROPOSAL_KEY, "tribe_proposal 0 11 defer %s" % PROPOSAL_KEY])
	# ---- A TALL PAGE, DOCKED ON EACH EDGE ---------------------------------------------------------------
	# Every member opened, each with a long list of rows: the Work zone must scroll INSIDE the panel, on a side dock
	# as well as the bottom one. The claim is geometric - the scroll container's rect lies inside the card's and its
	# content is taller than it - since a page that overflows renders a perfectly ordinary list.
	var tall := _roster()
	for member in tall:
		if int(member["tribe_id"]) != TRIBE_ID:
			continue
		for i in range(TALL_EXTRA_ROWS):
			(member["labor_assignments"] as Array).append({"kind": "forage", "workers": 1,
				"target_x": 80 + i, "target_y": 20, "floor": 0.5, "actual_yield": 0.1,
				"sustainable_yield": 0.1, "workers_needed": 1, "overdraws": false, "for_tribe": false,
				"max_workers": 0, "hold_crew": 0, "reach_crew": 1, "keepers_staffed": 0,
				"kitted_staffed": 0, "bare_staffed": 1, "useful_crew": 1})
		_give_chief_orders(member)
		for order_kind in ["food", "fodder"]:
			if not bandpanel._orders.is_open(member, order_kind):
				bandpanel._orders.toggle_fold(member, order_kind)
		bandpanel._tribe_open_folds["%d:%d" % [TRIBE_ID, int(member["band_id"])]] = true
	h._hud.update_band_alerts(tall)
	var opened_folds: Dictionary = bandpanel._tribe_open_folds.duplicate()
	for edge in [SIDE_LEFT, SIDE_RIGHT, SIDE_BOTTOM]:
		panel.set_dock(edge)
		panel.set_active_tab(BandCityPanel.ZONE_WORK)
		# The card's width with every band folded: opening a band must not widen it (the scroll has no horizontal
		# scrolling, so it reports its content's minimum width as its own).
		bandpanel._tribe_open_folds.clear()
		bandpanel.render_tribe(TRIBE_ID)
		await h._settle()
		await h._settle()
		var folded_width := panel.card_rect().size.x
		bandpanel._tribe_open_folds.merge(opened_folds, true)
		bandpanel.render_tribe(TRIBE_ID)
		await h._settle()
		await h._settle()
		var page := _page_scroll(panel)
		var vertical_dock: bool = edge != SIDE_BOTTOM
		var page_content := page.get_child(0) as Control
		var stack_width := page_content.get_combined_minimum_size().x
		h._assert_hud("dock %d: the page has ONE scroll, %s only (h %d, v %d)" % [edge,
				"vertical" if vertical_dock else "horizontal", page.horizontal_scroll_mode, page.vertical_scroll_mode],
			page != null and (page.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
				and page.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED if vertical_dock
				else page.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
				and page.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED))
		h._assert_hud("dock %d: opening every band does not widen the panel (%.0f folded, %.0f opened)"
				% [edge, folded_width, panel.card_rect().size.x],
			panel.card_rect().size.x <= folded_width + 0.5)
		if vertical_dock:
			h._assert_hud("dock %d: the stack is no wider than the page's viewport (content min %.0f, scroll %.0f)"
					% [edge, stack_width, page.size.x], stack_width <= page.size.x + 0.5)
		var card_rect := panel.card_rect()
		var scroll_rect := page.get_global_rect()
		h._assert_hud("dock %d: the scroll lies inside the panel's card (scroll %s, card %s)"
				% [edge, str(scroll_rect), str(card_rect)],
			scroll_rect.position.y >= card_rect.position.y - 1.0 and scroll_rect.end.y <= card_rect.end.y + 1.0)
		var overflow := page_content.get_combined_minimum_size().y - page.size.y if vertical_dock \
			else page_content.get_combined_minimum_size().x - page.size.x
		h._assert_hud("dock %d: the opened bands are longer than the page, so it scrolls (%.0f over)" % [edge, overflow],
			overflow > 0.0)
		if not vertical_dock:
			var tallest := 0.0
			var strip := 0.0
			for flow in panel._flows.values():
				tallest = maxf(tallest, (flow as FlowColumns).tallest_block())
				strip = (flow as FlowColumns).strip_height
			h._assert_hud("dock %d: no block is taller than the strip, so nothing is clipped (%.0f vs %.0f)" % [edge, tallest, strip],
				tallest <= strip + 0.5)
		if edge != SIDE_BOTTOM:
			await h._save("tribe_page_tall_dock_%s" % ("left" if edge == SIDE_LEFT else "right"))
	bandpanel._tribe_open_folds.clear()
	panel.set_dock(SIDE_BOTTOM)
	h._hud.update_band_alerts(roster)
	h._hud._band_labor.set_forage_patches([])
	h._hud._band_labor.set_roads([])

	# ---- THE LIVE TRIBE: Rushford, Millstone and Duskmere as a playtest export holds them ----------------
	await _rushford_walk(panel, bandpanel, roster)

	# ---- THE PEOPLES TAB: what waits on our answer and the whole diplomacy, on every dock -----------------
	await _peoples_tab(panel, bandpanel, roster)

	# Clean up so nothing downstream inherits the tribe or the panel.
	h._hud.set_band_city_panel(null)
	h._hud.set_reserved_inset(BAND_PANEL_RESERVER, SIDE_BOTTOM, 0.0)
	panel.queue_free()
	await h.get_tree().process_frame
	h._hud.update_band_alerts([BandFx.band_fixture()])

# ---- THE PEOPLES TAB OF THE TRIBE'S PAGE ----------------------------------------------------------------------------

const OTHER_PEOPLE := 1
const OTHER_NAME := "Brackfolk"
const HOSTILE_PEOPLE := 2
const HOSTILE_NAME := "Marshfolk"
const OTHER_BAND := 4410
const PLACE_AT := Vector2i(30, 20)
const DEMAND_ID := 901
const PROPOSAL_ID := 902
const ULTRAWIDE := Vector2i(3840, 1050)
const ULTRAWIDE_SETTLE_FRAMES := 4
const TREATY_TURN := 44
const FEED_TURN := 60

func _dealing(id: int, kind: String, receiver_band: int, extra: Dictionary) -> Dictionary:
	var dealing := {"id": id, "kind": kind, "sender_faction": OTHER_PEOPLE, "sender_band": OTHER_BAND,
		"receiver_faction": FACTION, "receiver_band": receiver_band,
		"source": {"kind": 1, "x": PLACE_AT.x, "y": PLACE_AT.y, "herd_id": ""}, "stay_turns": 0, "payer_faction": 0,
		"demander_faction": 0, "pay_goods": {}, "answers_demand": false, "turns_left": 3, "goods_sent": {},
		"goods_asked": {}, "treaty": {}, "terms": "", "carrier": "", "party_band": 0, "party_workers": 0, "shipper_band": 0}
	dealing.merge(extra, true)
	return dealing

## The diplomacy a tribe's page carries: a people we trade with (a treaty, a place of theirs, a demand and a proposal waiting) and a
## hostile one, with the sim's own list of those a treaty can be proposed to.
func _peoples_feed(roster: Array) -> void:
	FactionNames.update([{"faction": FACTION, "name": "Reedwater"}, {"faction": OTHER_PEOPLE, "name": OTHER_NAME},
		{"faction": HOSTILE_PEOPLE, "name": HOSTILE_NAME}])
	h._hud.update_overlay(FEED_TURN, {})
	h._hud.update_goodwill({"known": [{"other_faction": OTHER_PEOPLE, "total": 0.6, "reported_turn": FEED_TURN - 2, "components": []}],
		"own": [{"other_faction": OTHER_PEOPLE, "total": 0.1, "components": []}, {"other_faction": HOSTILE_PEOPLE, "total": -0.4, "components": []}],
		"cuts": {"wary_below": -0.2, "friendly_above": 0.2}})
	h._hud.update_treaties({"treaties": [{"other_faction": OTHER_PEOPLE, "formed_turn": TREATY_TURN,
		"terms": {"road_rights": true, "hospitality": false, "bundles": []}}], "standing_links": [],
		"treaty_peoples": [OTHER_PEOPLE]})
	h._hud.update_warn_off({"hostilities": [{"other_faction": HOSTILE_PEOPLE, "since_turn": 41, "last_attack_turn": FEED_TURN - 2,
		"started_by": HOSTILE_PEOPLE, "war_leader": ""}], "refused_demands": [], "leave_promises": [], "stay_contracts": [],
		"foreign_workings": [{"source": {"kind": 1, "x": PLACE_AT.x, "y": PLACE_AT.y, "herd_id": ""}, "x": PLACE_AT.x, "y": PLACE_AT.y,
			"faction": OTHER_PEOPLE, "band": OTHER_BAND, "ours_too": true}],
		"held_sources": [], "stay_default_turns": 5})
	h._hud.update_dealings([
		_dealing(DEMAND_ID, "demand", int(GREYFEN["band_id"]), {"demander_faction": OTHER_PEOPLE}),
		_dealing(PROPOSAL_ID, HudDealingsVocab.KIND_TREATY_PROPOSAL, int(PINEWOLD["band_id"]), {"treaty": {
			"road_rights": true, "hospitality": false, "bundles": []}, "source": {"kind": 0, "x": 0, "y": 0, "herd_id": ""}})])
	h._hud.update_band_alerts(roster)

func _peoples_tab(panel: BandCityPanel, bandpanel, roster: Array) -> void:
	_peoples_feed(roster)
	panel.set_dock(SIDE_LEFT)
	bandpanel.render_tribe(TRIBE_ID)
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	await h._settle()
	await h._settle()
	var text := _labels_text(_panel())
	h._assert_hud("peoples tab, left dock: a tab of its own", panel.shows_zone(BandCityPanel.ZONE_PEOPLES) and not panel.is_wide_shell())
	h._assert_hud("peoples tab: what waits on our answer is first, for every band of the tribe",
		text.contains("%s want you to leave" % OTHER_NAME) and text.contains(HudDealingsVocab.TREATY_IN_FORMAT.split("%s")[0]))
	h._assert_hud("peoples tab: then the whole diplomacy, with its strip and the places row",
		NodeQuery.find_button_by_text(_panel(), HudWarnVocab.OFFER_PEACE_LABEL) != null
		and NodeQuery.find_button_by_text(_panel(), HudDealingsVocab.TREATY_END_LABEL) != null
		and _panel().find_child(HudWarnVocab.PLACES_ROW_NAME_PREFIX + str(OTHER_PEOPLE), true, false) != null)
	h._assert_hud("peoples tab: the badge is the two answers waiting, hot",
		String(_panel()._tab_badges.get(BandCityPanel.ZONE_PEOPLES, {}).get("text", "")) == "2"
		and bool(_panel()._tab_badges.get(BandCityPanel.ZONE_PEOPLES, {}).get("hot", false)))
	await h._save("tribe_peoples_left")
	# A wide bottom dock: the Peoples tab is the last column, after Tribe, Work and Military.
	panel.set_dock(SIDE_BOTTOM)
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	await h._settle()
	h._assert_hud("peoples tab, bottom dock: a column", panel.is_wide_shell() and panel.shows_zone(BandCityPanel.ZONE_PEOPLES)
		and panel.shows_zone(BandCityPanel.ZONE_WORK) and panel.shows_zone(BandCityPanel.ZONE_BAND))
	await h._save("tribe_peoples_bottom")
	# The real ultrawide.
	h.get_window().borderless = true
	h.get_window().size = ULTRAWIDE
	await h.get_tree().process_frame
	await h.get_tree().process_frame
	RenderingServer.force_draw()
	await h.get_tree().process_frame
	bandpanel.render_tribe(TRIBE_ID)
	for _frame in ULTRAWIDE_SETTLE_FRAMES:
		await h.get_tree().process_frame
	RenderingServer.force_draw()
	await h.get_tree().process_frame
	var wide_image: Image = h.get_viewport().get_texture().get_image()
	if wide_image == null:
		push_warning("ui_preview: null image (dummy renderer?) -- skipping tribe_peoples_ultrawide.png; run without --headless to capture")
	else:
		h._assert_hud("ultrawide: the frame is %s (got %s)" % [str(ULTRAWIDE), str(wide_image.get_size())], wide_image.get_size() == ULTRAWIDE)
		if wide_image.save_png("%s/tribe_peoples_ultrawide.png" % h.OUT_DIR) != OK:
			h._fail("failed to save tribe_peoples_ultrawide")
		else:
			print("ui_preview: saved tribe_peoples_ultrawide.png")
	h._assert_hud("peoples tab, 3840x1050: the Peoples column is on screen beside Tribe and Work",
		panel.shows_zone(BandCityPanel.ZONE_PEOPLES) and panel.is_wide_shell())
	h.get_window().borderless = false
	h._pin_canvas(h.get_window())
	await h._settle()
	# Reset the feed so nothing downstream inherits it.
	h._hud.update_dealings([])
	h._hud.update_warn_off({})
	h._hud.update_treaties({"treaties": [], "standing_links": [], "treaty_peoples": []})
	h._hud.update_goodwill({})
	FactionNames.reset()
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()


# ---- helpers ----------------------------------------------------------------------------------------------

func _all_buttons(root: Node, out: Array = []) -> Array:
	if root is Button:
		out.append(root)
	for child in root.get_children():
		_all_buttons(child, out)
	return out

func _open_road_card() -> bool:
	if not DoorQ.press(h._hud, HudRouteVocab.ROAD_ROW):
		return false
	await h._settle()
	return h._hud._drawercompose._road_ladder != null and h._hud._drawercompose._road_ladder.visible

func _picker_in(root: Node) -> OptionButton:
	var found := _collect_meta(root, HudTribeVocab.PICKER_META)
	for row in found:
		for child in (row as Node).get_children():
			if child is OptionButton:
				return child
	return null

func _picker_face() -> String:
	var picker := _picker_in(h._hud._drawercompose._road_ladder)
	return picker.text if picker != null else ""

## The store's job over the picked hex, its big view up.
func _open_store_job(tile_info: Dictionary) -> void:
	h._hud._drawercompose.open_tile_job(tile_info, TileBranches.STORES_BRANCH)
	await h._settle()
	h._hud._jobs.open_big()
	await h._settle()
	await h._settle()

## The name chosen on the job's `Who`, `""` where there is no choice to make.
func _job_who() -> String:
	for section: Dictionary in h._hud._jobs.model().get("sections", []):
		if String(section[HudJobVocab.KIND]) == HudJobVocab.S_WHO:
			for row: Dictionary in section["rows"]:
				if bool(row["chosen"]):
					return String(row["name"]).strip_edges()
	return ""

func _who_button(word: String) -> Button:
	var section: Control = h._hud._jobs.view.section(HudJobVocab.S_WHO)
	return null if section == null else JobReadout.button(section, word)

func _press_who(word: String) -> void:
	var button := _who_button(word)
	h._assert_hud("`Who` draws `%s`" % word.strip_edges(), button != null)
	if button != null:
		button.pressed.emit()
	await h._settle()
	await h._settle()

func _job_build() -> Button:
	return JobReadout.button(h._hud._jobs.view, BUILD_WORD)

## Whether the fold is open, read off the road card's pulldown: its last entry offers to fold it back.
## `N of M workers` where the wire carries what the work wants now, and the hover naming each band that sends workers.
func _senders_of_shared_works(bandpanel, roster: Array) -> void:
	var staffed := roster.duplicate(true)
	_give_tribe_row(staffed[0], "roadwork", WORKS_AT, "", PINEWOLD_ROAD_WORKERS)
	_give_tribe_row(staffed[1], "roadwork", WORKS_AT, "", GREYFEN_ROAD_WORKERS)
	_give_tribe_row(staffed[2], "tile", STORE_AT, "food_stores", SALTMARCH_STORE_WORKERS)
	h._hud.update_band_alerts(staffed)
	h._hud._band_labor.set_roads([{"tile_x": WORKS_AT.x, "tile_y": WORKS_AT.y, "has_keeper": true,
		"keeper_band_id": GREYFEN["band_id"], "builders_staffed": ROAD_BUILDERS, "builders_cap": ROAD_BUILD_CAP,
		"upkeep_workers_needed": 1}])
	h._hud.update_tile_improvements([{"tile_x": STORE_AT.x, "tile_y": STORE_AT.y, "branch": "food_stores",
		"current_rung": "food_stores:granary", "is_queued": false, "upkeep_workers_needed": STORE_UPKEEP_WORKERS}])
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()
	var text := _labels_text(_panel())
	h._assert_hud("a building work reads workers over the build's cap (%s)" % text,
		text.contains("%d of %d workers" % [PINEWOLD_ROAD_WORKERS + GREYFEN_ROAD_WORKERS, ROAD_BUILD_CAP]))
	h._assert_hud("a finished store reads workers over its upkeep",
		text.contains("%d of %d workers" % [SALTMARCH_STORE_WORKERS, STORE_UPKEEP_WORKERS]))
	var hovers: Array[String] = []
	for row in _collect_meta(_panel(), HudTribeVocab.WORK_ROW_META):
		for label in _all_labels(row):
			if label.tooltip_text != "":
				hovers.append(label.tooltip_text)
	h._assert_hud("the hover names each band that sends workers, nearest first (%s)" % str(hovers),
		hovers == ["Greyfen %d\nPinewold %d" % [GREYFEN_ROAD_WORKERS, PINEWOLD_ROAD_WORKERS],
			"Saltmarch %d" % SALTMARCH_STORE_WORKERS])
	await h._save("tribe_works_workers")
	h._hud.update_band_alerts(roster)
	h._hud.update_tile_improvements([])
	h._hud._band_labor.set_roads([{"tile_x": WORKS_AT.x, "tile_y": WORKS_AT.y, "has_keeper": true,
		"keeper_band_id": GREYFEN["band_id"], "builders_staffed": ROAD_BUILDERS}])
	bandpanel.render_tribe(TRIBE_ID)
	await h._settle()

const PINEWOLD_ROAD_WORKERS := 2
const GREYFEN_ROAD_WORKERS := 3
const SALTMARCH_STORE_WORKERS := 3
const ROAD_BUILD_CAP := 6
const STORE_UPKEEP_WORKERS := 3

## A labor row on a tribe work, as the wire sends it: `for_tribe`, on the work's tile, `workers` heads.
func _give_tribe_row(member: Dictionary, kind: String, at: Vector2i, branch: String, workers: int) -> void:
	(member["labor_assignments"] as Array).append({"kind": kind, "workers": workers, "for_tribe": true,
		"target_x": at.x, "target_y": at.y, "branch": branch})

func _all_labels(root: Node) -> Array[Label]:
	var out: Array[Label] = []
	for child in root.get_children():
		if child is Label:
			out.append(child)
		out.append_array(_all_labels(child))
	return out

func _fold_open_state() -> bool:
	var picker := _picker_in(h._hud._drawercompose._road_ladder)
	return picker != null and picker.get_item_text(picker.item_count - 1) == HudTribeVocab.PICKER_FOLD_HIDE_ENTRY

## Picks the pulldown's LAST entry (the fold) through the real popup, as a click on it does.
func _fold_via_popup(picker: OptionButton) -> void:
	if picker != null:
		picker.get_popup().index_pressed.emit(picker.item_count - 1)

## True when nothing but the pulldown stands in the picker's row: no fold triangle beside it.
func _row_has_only_the_pulldown(picker: OptionButton) -> bool:
	for child in picker.get_parent().get_children():
		if child is Button and child != picker:
			return false
	return true

func _picker_entries() -> Array:
	var out: Array = []
	var picker := _picker_in(h._hud._drawercompose._road_ladder)
	if picker == null:
		return out
	# Every entry but the last: that one is the fold (`_fold_open_state`), not a pick.
	for i in range(picker.item_count - 1):
		out.append(picker.get_item_text(i))
	return out

func _pick_entry(label: String) -> void:
	_pick_in(_picker_in(h._hud._drawercompose._road_ladder), label)

func _pick_in(picker: OptionButton, label: String) -> void:
	if picker == null:
		return
	for i in range(picker.item_count):
		if picker.get_item_text(i) == label:
			picker.item_selected.emit(i)
			return

func _rung_button(rung_key: String, root: Node = null) -> Button:
	for control in _collect_meta(root if root != null else h._hud._drawercompose._road_ladder, HudWorkVocab.RUNG_TRACK_RUNG_META):
		if String((control as Node).get_meta(HudWorkVocab.RUNG_TRACK_RUNG_META)) == rung_key:
			if control is Button:
				return control
			for button in _all_buttons(control as Node):
				return button
	return null

func _orb_buttons(face: String) -> Array:
	var found: Array = []
	var stack: Array = [h._hud.turn_orb._popover]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Button and (node as Button).text == face:
			found.append(node)
		stack.append_array(node.get_children())
	return found

func _orb_texts(needle: String) -> int:
	var count := 0
	var stack: Array = [h._hud.turn_orb._popover]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Label and (node as Label).text == needle:
			count += 1
		stack.append_array(node.get_children())
	return count

const RUSHFORD_FIXTURE := "res://tools/ui_preview/fixture_rushford_tribe.json"
const RUSHFORD_TRIBE_ID := 1

## Whole-number floats back to ints: the JSON parser reads every number as a float, the native decoder emits ints.
func _intify(value: Variant) -> Variant:
	if value is Dictionary:
		var out := {}
		for key in (value as Dictionary):
			out[key] = _intify((value as Dictionary)[key])
		return out
	if value is Array:
		var list: Array = []
		for item in (value as Array):
			list.append(_intify(item))
		return list
	if value is float and is_equal_approx(value, round(value)) and absf(value) < 1.0e15 \
			and not str(value).contains("."):
		return int(value)
	return value

func _rushford_data() -> Dictionary:
	var file := FileAccess.open(RUSHFORD_FIXTURE, FileAccess.READ)
	var parsed: Variant = JSON.parse_string(file.get_as_text()) if file != null else null
	return _intify(parsed) as Dictionary if parsed is Dictionary else {}

## The shown page's ONE scroll: the wide shell's horizontal one on a bottom dock, the narrow shell's vertical one otherwise.
func _page_scroll(panel: BandCityPanel) -> ScrollContainer:
	return panel._wide_scroll if panel._wide_scroll.visible else panel._narrow_scroll

func _zone_fit_report(panel: BandCityPanel) -> Dictionary:
	var scroll := _page_scroll(panel)
	var host := scroll.get_parent() as Control
	return {
		"stack": (scroll.get_child(0) as Control).get_combined_minimum_size().x,
		"scroll": scroll.size.x,
		"zone": host.size.x,
		"card": panel.card_rect().size.x,
	}

func _rushford_walk(panel: BandCityPanel, bandpanel, roster: Array) -> void:
	var data := _rushford_data()
	h._assert_hud("the Rushford fixture loads three player bands", (data.get("populations", []) as Array).size() == 3)
	if (data.get("populations", []) as Array).size() != 3:
		return
	h._hud.update_ladder_rungs(data["ladder_rungs"])
	h._hud.update_ladder_branches(data["ladder_branches"])
	h._hud.update_ladder_knowledge(data["ladder_knowledge"])
	h._hud.update_ladder_areas(data["ladder_areas"])
	h._hud.update_herds(data["herds"])
	h._hud.update_forage_patches(data["forage_patches"])
	h._hud.update_deposits(data["deposits"])
	var bands: Array = []
	for pop in data["populations"]:
		bands.append(BandFx.with_band_id(pop))
	h._hud.update_band_alerts(bands)
	panel.set_dock(SIDE_LEFT)
	panel.set_active_tab(BandCityPanel.ZONE_WORK)
	bandpanel._tribe_open_folds.clear()
	bandpanel.render_tribe(RUSHFORD_TRIBE_ID)
	await h._settle()
	await h._settle()
	var folded := _zone_fit_report(panel)
	await h._save("tribe_rushford_folded")
	bandpanel._tribe_open_folds["%d:%d" % [RUSHFORD_TRIBE_ID, int(bands[0]["band_id"])]] = true
	bandpanel.render_tribe(RUSHFORD_TRIBE_ID)
	await h._settle()
	await h._settle()
	var opened := _zone_fit_report(panel)
	await h._save("tribe_rushford_opened")
	# ...and with the chief's own order folds opened too: the rows the orders list, at their full width.
	for order in (bands[0]["band_orders"] as Array):
		for part in [BandOrdersController.PART_ORDER, BandOrdersController.PART_RESERVE]:
			if not bandpanel._orders.is_open(bands[0], String(order["kind"]), part):
				bandpanel._orders.toggle_fold(bands[0], String(order["kind"]), part)
	bandpanel.render_tribe(RUSHFORD_TRIBE_ID)
	await h._settle()
	await h._settle()
	var orders_open := _zone_fit_report(panel)
	await h._save("tribe_rushford_orders_opened")
	# THE SUMMARY HOVER SPLITS EVERY HAND on a REAL decoded band (this fixture is a snapshot dump): its parts add up to Rushford's working age.
	var summaries := _collect_meta(_panel(), String(HudOrdersVocab.ORDER_SUMMARY_META))
	var summary_sum := 0
	var summary_tip := (summaries[0] as Control).tooltip_text if not summaries.is_empty() else ""
	for part in summary_tip.split(", "):
		summary_sum += int(part.split(" ")[0])
	h._assert_hud("Rushford's orders hover splits all %d working-age hands (%s)" % [int(bands[0]["working_age"]), summary_tip],
		not summaries.is_empty() and summary_sum == int(bands[0]["working_age"]))
	var cards := _collect_meta(_panel(), String(HudOrdersVocab.ORDER_GROUP_META))
	h._assert_hud("side dock: the chief's orders card is whole, outlined, with its order rows inside it (%d card)" % cards.size(),
		cards.size() == 1 and _box_pieces(_panel()).is_empty()
			and ((cards[0] as Node).get_child(0) as PanelContainer).get_child(0).get_child_count() > OPEN_BOX_BARE_CHILDREN)
	panel.set_dock(SIDE_BOTTOM)
	bandpanel.render_tribe(RUSHFORD_TRIBE_ID)
	await h._settle()
	await h._settle()
	var card_pieces: Array = []
	for piece in _box_pieces(_panel()):
		if (piece["style"] as StyleBoxFlat).bg_color == HudStyle.READOUT_BG:
			card_pieces.append(piece)
	h._assert_hud("bottom dock: the orders card splits into pieces that wear the card's side borders, top on the first, bottom on the last (%d pieces)"
		% card_pieces.size(), _pieces_read_as_one_box(card_pieces))
	await h._save("tribe_rushford_orders_bottom")
	panel.set_dock(SIDE_LEFT)
	bandpanel.render_tribe(RUSHFORD_TRIBE_ID)
	await h._settle()
	await h._settle()
	h._assert_hud("Rushford with every order opened stays within the Work zone's width (content min %.0f, scroll %.0f, zone %.0f)"
			% [orders_open["stack"], orders_open["scroll"], orders_open["zone"]],
		float(orders_open["stack"]) <= float(orders_open["zone"]) + 0.5
			and float(orders_open["scroll"]) <= float(orders_open["zone"]) + 0.5)
	h._assert_hud("Rushford opened stays within the Work zone's width (content min %.0f, scroll %.0f, zone %.0f)"
			% [opened["stack"], opened["scroll"], opened["zone"]],
		float(opened["stack"]) <= float(opened["zone"]) + 0.5 and float(opened["scroll"]) <= float(opened["zone"]) + 0.5)
	h._assert_hud("Rushford opened does not widen the card (%.0f folded, %.0f opened)" % [folded["card"], opened["card"]],
		float(opened["card"]) <= float(folded["card"]) + 0.5)
	# The two members with no work at all (Millstone, Duskmere) opened: the empty-board line the producers draw.
	bandpanel._tribe_open_folds.clear()
	for i in [1, 2]:
		bandpanel._tribe_open_folds["%d:%d" % [RUSHFORD_TRIBE_ID, int(bands[i]["band_id"])]] = true
	bandpanel.render_tribe(RUSHFORD_TRIBE_ID)
	await h._settle()
	await h._settle()
	var idle_open := _zone_fit_report(panel)
	await h._save("tribe_rushford_idle_members_opened")
	h._assert_hud("Millstone and Duskmere opened (no work) stay within the Work zone's width (content min %.0f, scroll %.0f, zone %.0f)"
			% [idle_open["stack"], idle_open["scroll"], idle_open["zone"]],
		float(idle_open["stack"]) <= float(idle_open["zone"]) + 0.5
			and float(idle_open["scroll"]) <= float(idle_open["zone"]) + 0.5)
	bandpanel._tribe_open_folds["%d:%d" % [RUSHFORD_TRIBE_ID, int(bands[0]["band_id"])]] = true
	# The vertical docks only: a horizontal dock card is built from the zones the subject declares (a band three, the
	# tribe two), so its width and columns legitimately differ between the pages.
	for edge in [SIDE_LEFT, SIDE_RIGHT]:
		await _assert_same_inset(panel, bandpanel, bands, edge)
	panel.set_dock(SIDE_LEFT)
	var tall_scroll := _page_scroll(panel)
	tall_scroll.scroll_vertical = 100000
	await h._settle()
	bandpanel._tribe_open_folds.clear()
	bandpanel.render_tribe(RUSHFORD_TRIBE_ID)
	await h._settle()
	await h._settle()
	var after := _page_scroll(panel)
	h._assert_hud("folding the bands again, after scrolling to the bottom, leaves no scrollbar and a zero offset (offset %d)"
			% after.scroll_vertical,
		after.scroll_vertical == 0 and not after.get_v_scroll_bar().visible)
	var closed := _zone_fit_report(panel)
	await h._save("tribe_rushford_closed_again")
	h._assert_hud("Rushford folded again is back within the zone (content min %.0f, scroll %.0f, zone %.0f)"
			% [closed["stack"], closed["scroll"], closed["zone"]],
		float(closed["stack"]) <= float(closed["zone"]) + 0.5 and float(closed["scroll"]) <= float(closed["zone"]) + 0.5)
	h._hud.update_band_alerts(roster)


## What the card keeps between its edges and the zone host, and how wide the card is, for the page on screen.
func _inset_of(panel: BandCityPanel, host_name: String) -> Dictionary:
	var host := panel.find_child(host_name, true, false) as Control
	var card := panel.card_rect()
	if host == null:
		return {}
	var rect := host.get_global_rect()
	return {"left": rect.position.x - card.position.x, "right": card.end.x - rect.end.x,
		"top": rect.position.y - card.position.y, "bottom": card.end.y - rect.end.y, "width": card.size.x}

## The tribe page keeps the same inset between its zone and the card's edges as a band's own page, on this dock, and
## its card is no wider than the strip the dock reserves. A card wider than its strip puts the content flush against
## (or past) the dock seam, which a "within the zone" check cannot see.
func _assert_same_inset(panel: BandCityPanel, bandpanel, bands: Array, edge: int) -> void:
	panel.set_dock(edge)
	for tab in [BandCityPanel.ZONE_BAND, BandCityPanel.ZONE_WORK]:
		panel.set_active_tab(tab)
		var host_name := "NarrowZoneHost"
		bandpanel.render_band(bands[0])
		await h._settle()
		await h._settle()
		var band_inset := _inset_of(panel, host_name)
		if edge == SIDE_LEFT:
			await h._save("inset_band_page_%s" % String(tab))
		bandpanel.render_tribe(RUSHFORD_TRIBE_ID)
		await h._settle()
		await h._settle()
		var tribe_inset := _inset_of(panel, host_name)
		if edge == SIDE_LEFT:
			await h._save("inset_tribe_page_%s" % String(tab))
		var label := "dock %d, %s tab" % [edge, String(tab)]
		h._assert_hud("%s: both pages found their zone host (%s / %s)" % [label, str(band_inset), str(tribe_inset)],
			not band_inset.is_empty() and not tribe_inset.is_empty())
		if band_inset.is_empty() or tribe_inset.is_empty():
			continue
		h._assert_hud("%s: the tribe page keeps the band page's right and left inset (right %.1f vs %.1f, left %.1f vs %.1f)"
				% [label, tribe_inset["right"], band_inset["right"], tribe_inset["left"], band_inset["left"]],
			is_equal_approx(float(tribe_inset["right"]), float(band_inset["right"]))
				and is_equal_approx(float(tribe_inset["left"]), float(band_inset["left"])))
		h._assert_hud("%s: the tribe page's card is as wide as the band page's (%.0f vs %.0f)"
				% [label, tribe_inset["width"], band_inset["width"]],
			is_equal_approx(float(tribe_inset["width"]), float(band_inset["width"])))

func _scout_member(band_name: String, workers: int, reach: int, stretch: float, lent: int = 0,
		borrowed: int = 0) -> Dictionary:
	return {"name": band_name, "labor_assignments": [{"kind": "scout", "workers": workers,
		"scouting_range": LIVE_SCOUT_RANGE, "scouting_reach": reach, "scouting_stretch": stretch,
		"scouts_lent": lent, "scouts_borrowed": borrowed}]}

func _scout_line(members: Array) -> Dictionary:
	var page := TribePage.new()
	page.members = members
	page.name_of = func(band: Dictionary) -> String: return String(band["name"])
	return page.scout_edge_line(LIVE_SCOUT_RANGE)

const LIVE_SCOUT_RANGE := 5

## The tribe's scouting line, over fractional stretches as the live game sends them (`scouting_stretch` truncated to
## an int reads every share below 1 as 0 and skips every member). A row's `workers` already counts the heads it lent
## to another member's side, so lent heads are never added again.
func _assert_scout_edge_line() -> void:
	var covered := _scout_line([_scout_member("Rushford", 3, 5, 0.44), _scout_member("Millstone", 4, 5, 0.61),
		_scout_member("Duskmere", 0, 5, 0.56)])
	h._assert_hud("every side watched: the line counts the scouts out, in neutral ink, with no cover tooltip (%s)" % str(covered),
		covered["text"] == "7 scouts out, all +5 tiles watched" and not bool(covered["short"])
			and covered["tooltip"] == "")
	var lent := _scout_line([_scout_member("Rushford", 4, 5, 0.44, 1, 0), _scout_member("Millstone", 4, 5, 0.61),
		_scout_member("Duskmere", 1, 5, 0.56, 0, 1)])
	h._assert_hud("watched because Rushford covers part of Duskmere's side: same line, the cover on the tooltip (%s)" % str(lent),
		lent["text"] == "9 scouts out, all +5 tiles watched" and not bool(lent["short"])
			and lent["tooltip"] == "Rushford is covering part of Duskmere's side")
	var many := _scout_line([_scout_member("Rushford", 4, 5, 0.3, 1, 0), _scout_member("Millstone", 4, 5, 0.3, 1, 0),
		_scout_member("Duskmere", 2, 5, 0.4, 0, 2)])
	h._assert_hud("two lenders are joined naturally (%s)" % str(many),
		many["tooltip"] == "Rushford and Millstone are covering part of Duskmere's side")
	var partial := _scout_line([_scout_member("Rushford", 3, 3, 0.44), _scout_member("Millstone", 4, 5, 0.61)])
	h._assert_hud("a side still short with some reach is named, amber (%s)" % str(partial),
		partial["text"] == "Not enough scouts: Rushford's side sees only +3 of +5 tiles" and bool(partial["short"]))
	var none := _scout_line([_scout_member("Rushford", 3, 5, 0.44), _scout_member("Millstone", 4, 5, 0.61),
		_scout_member("Duskmere", 0, 0, 0.56)])
	h._assert_hud("a side with no reach is unwatched, amber (%s)" % str(none),
		none["text"] == "Not enough scouts: Duskmere's side is unwatched" and bool(none["short"]))
