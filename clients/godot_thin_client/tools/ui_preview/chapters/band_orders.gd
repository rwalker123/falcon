extends RefCounted

## **BAND ORDERS -- THE SHEETS** (#860, `.claude/rules/client/band-orders.md`): the stone and wood sheets
## as the chief's order and as the player's, the Food and Fodder sheets (below and above target), and
## the hunt / gather sheets for a row the chief runs and for one the player does. The Work tab's
## orders group is judged in `band_panel_preview` (`tools/band_panel_orders.gd`).
##
## Every claim reads the REAL sheet: a button is found by the meta it wears and pressed, and the line
## `Main.format_band_order` renders from the payload it emitted is compared with the text the command
## grammar owns. Appended LAST so no earlier frame moves.

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const JobReadout := preload("res://tools/ui_preview/job_readouts.gd")
const JobVocab := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const WorkingsCh := preload("res://tools/ui_preview/chapters/workings.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
const Spine := preload("res://tools/ui_preview/compose_vocab.gd")

const EXPECTED_CHECKPOINTS := 93

var h
var _workings

## The band's entity and the chief's name.
const LEADER_NAME := "Orrin"
const WORKERS := 34
const HERD_ID := "game_deer_07"
const HAY_X := 70
const HAY_Y := 19
const HARVEST_X := 71
const HARVEST_Y := 18
## The hex of a store the band keeps.
const STORE_X := 69
const STORE_Y := 20

## The per-row food figures sheet: one row per branch of `HudOrdersVocab.food_of`.
const NEED_HERD_ID := "game_need"
const FAR_HERD_ID := "game_far"
const KEPT_HERD_ID := "game_kept"
const NEED_SUSTAINABLE := 1.1
const FAR_REALIZED := 2.0
const FAR_SHORTFALL := 0.25
const FAR_PARTY := 4
const KEPT_LEFTOVER_REALIZED := 3.0
const KEPT_STANDING := 0.3
const CREWED_REALIZED := 2.4
## The order's published take: need + far (less the shortfall) + standing + crewed.
const FIGURES_TAKE := 5.3
const FIGURES_EXPECTED: Array = ["+1.10", "+1.50", "+0.30", "+2.40"]

## The whole band's take of each order off `chief_band`'s rows: the hay patch's food and the food
## patch's hay count too.
const BAND_FOOD_TAKE := 6.86
const BAND_FODDER_TAKE := 0.65
## A hunt the player crews, on top of the chief's rows.
const OWN_HERD_ID := "game_own"
const OWN_FOOD := 1.2
const FOOD_TAKE_WITH_OWN := BAND_FOOD_TAKE + OWN_FOOD
const FOOD_SPLIT_TIP := "Orrin's crews: +6.86\nYour crews: +1.20"
const COUNCIL_SPLIT_TIP := "The elders' crews: +6.86\nYour crews: +1.20"
## The wood order with the working-tile stand in the player's hands: his other stand, then yours.
const WOOD_TAKE := 2.2
const WOOD_SPLIT_TIP := "Orrin's crews: +0.80\nYour crews: +1.40"

var _sent: Array = []

func run(harness) -> void:
	h = harness
	_workings = WorkingsCh.new()
	h._hud.band_order_requested.connect(func(payload: Dictionary) -> void: _sent.append(payload))
	h._hud.update_deposit_rungs(_workings._deposit_catalog())
	h._hud.update_ladder_knowledge(_workings._deposit_knowledge_roster())
	await _stone_sheets()
	await _wood_sheets()
	await _food_sheets()
	await _food_store_rows_sheet()
	await _total_sheets()
	await _hunt_sheets()
	h._hud._drawercompose.close_compose_sheet()
	await h._settle()

# ---- Fixtures ------------------------------------------------------------------------------------

func _order(kind: String, target: int, priority: String, owned: bool, draw: float, on_hand: float,
		hold: Array, refill: Array, take: float, sustainable: float = 0.0) -> Dictionary:
	return {"kind": kind, "target": target, "priority": priority, "chief_owned": owned, "draw": draw,
		"on_hand": on_hand, "has_site": true, "site_x": _workings.WORKING_TILE_X,
		"site_y": _workings.WORKING_TILE_Y, "sustainable": sustainable, "has_consumers": true,
		"hold_heads": hold[0], "hold_wanted": hold[1], "refill_heads": refill[0],
		"refill_wanted": refill[1], "take": take}

func _row(kind: String, x: int, y: int, workers: int, order_kind: String, chief: bool,
		extra: Dictionary = {}) -> Dictionary:
	var row := {"kind": kind, "workers": workers, "target_x": x, "target_y": y,
		"order_kind": order_kind if chief else "", "chief_owned": chief, "floor": 0.5,
		"has_yield": true, "kit_id": "", "max_workers": 0, "hold_crew": 1, "reach_crew": workers,
		"kitted_staffed": workers / 2, "bare_staffed": workers - workers / 2, "useful_crew": workers}
	row.merge(extra, true)
	return row

## Orrin's band, standing on the working's hex, with the four orders and the rows each runs.
func chief_band(stone_owned: bool = true, wood_owned: bool = true, food_owned: bool = true,
		on_hand_food: float = 12.0, wood_sustainable: float = 4.0, food_rows_chief: bool = true) -> Dictionary:
	var band: Dictionary = _workings._band_at_the_working()
	band["leader_kind"] = 1
	band["leader_name"] = LEADER_NAME
	band["working_age"] = WORKERS
	band["material_store"] = [{"material_id": "stone", "amount": 12.4}, {"material_id": "wood", "amount": 8.0}]
	var food_refill := 4 if on_hand_food < 20.0 else 0
	band["band_orders"] = [
		_order("food", 20, "high", food_owned, 4.0, on_hand_food, [8, 8], [food_refill, food_refill], BAND_FOOD_TAKE),
		_order("fodder", 10, "normal", food_owned, 2.0, 6.0, [2, 2], [2, 2], BAND_FODDER_TAKE),
		_order("stone", 30, "normal", stone_owned, 1.0, 12.4, [2, 2], [3, 3], 2.0),
		_order("wood", 30, "low", wood_owned, 1.5, 8.0, [3, 3], [7, 7], WOOD_TAKE, wood_sustainable),
	]
	band["labor_assignments"] = [
		_row("forage", HARVEST_X, HARVEST_Y, 6, "food", food_rows_chief, {"actual_yield": 2.4,
			"realized_yield": 2.4, "sustainable_yield": 2.4, "fodder_yield": 0.25, "material_yield": [{"material_id": "fibre", "amount": 0.05},
			{"material_id": "hide", "amount": 0.0}]}),
		_row("hunt", 70, 17, 8, "food", food_rows_chief, {"fauna_id": HERD_ID, "herd_id": HERD_ID,
			"actual_yield": 4.4, "realized_yield": 4.4, "sustainable_yield": 4.4, "material_yield": [{"material_id": "hide", "amount": 0.4},
			{"material_id": "bone", "amount": 0.2}]}),
		_row("forage", HAY_X, HAY_Y, 4, "fodder", food_rows_chief, {"actual_yield": 0.06, "realized_yield": 0.06, "fodder_yield": 0.4,
			"sustainable_yield": 0.06}),
		_row("extract", _workings.WORKING_TILE_X, _workings.WORKING_TILE_Y, 5, "stone", stone_owned,
			{"material": "stone", "fauna_id": "", "material_yield": [{"material_id": "stone", "amount": 2.0}]}),
		_row("extract", _workings.WORKING_TILE_X, _workings.WORKING_TILE_Y, 3, "wood", wood_owned,
			{"material": "wood", "fauna_id": "", "material_yield": [{"material_id": "wood", "amount": 1.4}]}),
		_row("extract", 70, 17, 2, "wood", wood_owned,
			{"material": "wood", "fauna_id": "", "material_yield": [{"material_id": "wood", "amount": 0.8}]}),
		{"kind": "scout", "workers": 2},
	]
	return BandFx.with_band_id(band)

func _push(band: Dictionary) -> void:
	h._hud.update_band_alerts([band])

func _pens() -> Array:
	var pens: Array = []
	for i in range(2):
		var pen: Dictionary = HerdFx.starving_pen_herd_fixture()
		pen["id"] = "pen_%d" % i
		pen["has_owner"] = true
		pen["owner"] = 0
		pen["x"] = 66 + 3 * i
		pen["y"] = 18 + 2 * i
		pen["pen_pasture_fraction"] = 0.4 + 0.2 * float(i)
		pens.append(pen)
	# A TAMED herd (not penned) that draws fodder shares the list; one its range feeds outright does not.
	var tamed: Dictionary = HerdFx.fully_tamed_herd_fixture()
	tamed["id"] = "tamed_0"
	tamed["has_owner"] = true
	tamed["owner"] = 0
	tamed["x"] = 63
	tamed["y"] = 17
	tamed["pen_pasture_fraction"] = 0.7
	tamed["fodder_draw"] = 2.5
	tamed["pen_fodder_shortfall"] = 0.5
	pens.append(tamed)
	var fed_by_range: Dictionary = HerdFx.fully_tamed_herd_fixture()
	fed_by_range["id"] = "tamed_1"
	fed_by_range["has_owner"] = true
	fed_by_range["owner"] = 0
	fed_by_range["x"] = 60
	fed_by_range["y"] = 15
	fed_by_range["pen_pasture_fraction"] = 1.0
	fed_by_range["fodder_draw"] = 0.0
	fed_by_range["pen_fodder_shortfall"] = 0.0
	pens.append(fed_by_range)
	return pens

func _sheet() -> Node:
	return h._hud._drawercompose._compose_sheet

func _find_meta(node: Node, meta: StringName) -> Node:
	if node.has_meta(meta) and not node.is_queued_for_deletion():
		return node
	for child in node.get_children():
		if child.is_queued_for_deletion():
			continue
		var found := _find_meta(child, meta)
		if found != null:
			return found
	return null

func _texts(node: Node, out: Array = []) -> Array:
	if node.is_queued_for_deletion():
		return out
	if node is Label:
		out.append((node as Label).text)
	elif node is RichTextLabel:
		out.append((node as RichTextLabel).get_parsed_text())
	elif node is Button:
		out.append((node as Button).text)
	for child in node.get_children():
		_texts(child, out)
	return out

func _has_text(needle: String) -> bool:
	for t in _texts(_sheet()):
		if String(t).contains(needle):
			return true
	return false

func _press(meta: StringName) -> bool:
	var button := _find_meta(_sheet(), meta)
	if button == null or not (button is Button):
		return false
	(button as Button).pressed.emit()
	return true

## The text line the last payload renders to.
func _last_line() -> String:
	if _sent.is_empty():
		return ""
	return String(MAIN_SCRIPT.format_band_order(_sent[_sent.size() - 1]).get("line", ""))

func _open_deposit(working: Dictionary) -> void:
	h._hud._drawercompose.close_compose_sheet()
	h._hud._jobs.close()
	var tile: Dictionary = _workings._workings_tile([working])
	tile["x"] = working["tile_x"]
	tile["y"] = working["tile_y"]
	h._show_tile(tile)
	await h._settle()
	h._hud._jobs.open(h._hud._drawercompose.deposit_subject_key(working))
	await h._settle()

func _job_verbs() -> Array:
	var out: Array = []
	for verb: Dictionary in h._hud._jobs.model().get("verbs", []):
		out.append(String(verb["word"]))
	return out

## How many of the job's heading words and verbs carry `sentence` as their hover, on whichever of the
## big view and the panel is up.
func _hovers_saying(sentence: String) -> int:
	var shown: Control = h._hud._jobs.view if h._hud._jobs.is_big_open() else h._hud._landpanel.view
	return JobReadout.tooltips(shown).count(sentence)

## Every note line of the job's big view.
func _job_notes() -> Array:
	var out: Array = []
	for section: Dictionary in h._hud._jobs.model().get("sections", []):
		for line: Dictionary in section.get("lines", []):
			out.append(String(line["text"]))
	return out

func _job_says(needle: String) -> bool:
	return _job_notes().any(func(line: String) -> bool: return line.contains(needle))

## The panel columns that take a press: a stepper or a choice.
func _job_controls() -> int:
	var count := 0
	for column: Dictionary in h._hud._jobs.model().get("columns", []):
		if not (column.get("stepper", {}) as Dictionary).is_empty() \
				or not (column.get("choices", []) as Array).is_empty():
			count += 1
	return count

## Press a verb or a note's link by its word, on the panel or the big view.
func _job_press(word: String) -> bool:
	for root: Node in [h._hud._landpanel.view, h._hud._jobs.view]:
		var button: Button = _workings._button_under(root, word)
		if button != null:
			button.pressed.emit()
			return true
	return false

# ---- Stone ----------------------------------------------------------------------------------------

func _stone_sheets() -> void:
	var band := chief_band()
	var bid := int(band["band_id"])
	_push(band)
	# The whole-order sheet opens from the Work tab only, as a KIND_ORDER sheet.
	h._hud._drawercompose.close_compose_sheet()
	h._hud._drawercompose.open_order_sheet(int(band["entity"]), "stone")
	await h._settle()
	await h._save("band_orders_stone_chief")
	h._assert_hud("the stone order sheet names him and the material",
		_has_text("Orrin keeps stone on hand"))
	h._assert_hud("…and says what he sends", _has_text("Orrin sends 5 diggers this turn"))
	h._assert_hud("…and the kitted/bare split", _has_text("2 with sleds · 3 bare-handed"))
	h._assert_hud("…and the ETA", _has_text("Back to 30 in ≈"))
	h._assert_hud("…with no Assign diggers eyebrow or commit row",
		not _has_text("Stop working here") and _find_meta(_sheet(), HudWidgets.COMPOSE_COMMIT_META) == null)
	h._assert_hud("the keep stepper is gone (the goal is Stores's)", _find_meta(_sheet(), &"band_order_keep_less") == null)
	var high := _find_priority_button("high")
	h._assert_hud("the Priority picker is there", high != null)
	if high != null:
		high.pressed.emit()
	h._assert_hud("…and High sends `set 30 high` (got `%s`)" % _last_line(),
		_last_line() == "band_order 0 %d stone set 30 high" % bid)
	_sent.clear()
	_press(BandOrdersSheets.META_RELEASE)
	h._assert_hud("Crew all stone yourself sends the whole-kind `release` (got `%s`)" % _last_line(),
		_last_line() == "band_order 0 %d stone release" % bid)

	# The player's stone.
	var mine := chief_band(false)
	_push(mine)
	await _open_deposit(_workings._stone_working(_workings.STONE_TAKE))
	h._hud._jobs.open_big()
	await h._settle()
	await h._save("band_orders_stone_yours")
	h._assert_hud("the player's stone shows the offer", _job_says("Orrin could keep stone on hand for you."))
	h._assert_hud("…beside the job's own `Stop` or `Start` (%s)" % [_job_verbs()],
		_job_verbs().has("Stop") or _job_verbs().has("Start"))
	_sent.clear()
	h._assert_hud("Hand it to Orrin is live", _job_press("Hand it to Orrin"))
	h._assert_hud("…and sends `claim` (got `%s`)" % _last_line(),
		_last_line() == "band_order 0 %d stone claim" % int(mine["band_id"]))
	h._hud._jobs.close()

func _find_priority_button(level: String) -> Button:
	return _find_priority(_sheet(), level)

func _find_priority(node: Node, level: String) -> Button:
	if node is Button and node.has_meta(HudWorkVocab.WORK_PRIORITY_RUNG_META) \
			and String(node.get_meta(HudWorkVocab.WORK_PRIORITY_RUNG_META)) == level \
			and not node.is_queued_for_deletion():
		return node as Button
	for child in node.get_children():
		var found := _find_priority(child, level)
		if found != null:
			return found
	return null

# ---- Wood -----------------------------------------------------------------------------------------

## The wood band with the working-tile stand handed to the player: his order stays the chief's, the
## row there is the player's (`chief_owned` false, `order_kind` ""), the other stand stays his.
func _band_with_player_wood_stand() -> Dictionary:
	var band := chief_band(true, true)
	for row in band["labor_assignments"]:
		if String(row.get("material", "")) == "wood" \
				and int(row.get("target_x", -1)) == _workings.WORKING_TILE_X:
			row["chief_owned"] = false
			row["order_kind"] = ""
	return band

func _footer_buttons() -> Array:
	var out: Array = []
	var done := _find_meta(_sheet(), HudComposeVocab.DONE_BUTTON_META)
	if done == null:
		return out
	for child in done.get_parent().get_children():
		out.append(child)
	return out

func _wood_sheets() -> void:
	var band := chief_band(true, true, true, 12.0, 4.0)
	var bid := int(band["band_id"])
	var wx: int = _workings.WORKING_TILE_X
	var wy: int = _workings.WORKING_TILE_Y
	_push(band)
	# 1. The whole-order sheet, opened from the Work tab's order line.
	h._hud._drawercompose.close_compose_sheet()
	h._hud._drawercompose.open_order_sheet(int(band["entity"]), "wood")
	await h._settle()
	await h._save("band_orders_wood_chief")
	h._assert_hud("the wood order sheet is titled for the material and the band",
		_has_text("Wood") and _has_text(HudFormat.band_name(band)))
	h._assert_hud("…names the stands he works by their coordinates, with no tile `here` mark",
		_has_text("Wood (%d, %d)" % [wx, wy]) and _has_text("Wood (70, 17)") and not _has_text("· here"))
	h._assert_hud("…and that he leaves them to grow back", _has_text("He leaves every stand to grow back."))
	h._assert_hud("…and no short warning while the stands regrow enough", not _has_text("⚠ Stands in reach"))
	var release := _find_meta(_sheet(), BandOrdersSheets.META_RELEASE)
	h._assert_hud("…with `Crew all wood yourself` carrying the stand count",
		release is Button and (release as Button).text == "Crew all wood yourself"
		and (release as Button).tooltip_text == "Takes Orrin's 2 wood stands back to you")
	var footer := _footer_buttons()
	var done := _find_meta(_sheet(), HudComposeVocab.DONE_BUTTON_META)
	h._assert_hud("…at the LEFT of the footer, before the gap, with Done at the right",
		release != null and done != null and footer.find(release) >= 0 and footer.find(release) < footer.find(done) - 1
		and (release as Control).global_position.x < (done as Control).global_position.x)
	_sent.clear()
	_press(BandOrdersSheets.META_RELEASE)
	h._assert_hud("…and it sends the whole-kind `release` (got `%s`)" % _last_line(),
		_last_line() == "band_order 0 %d wood release" % bid)
	var short := chief_band(true, true, true, 12.0, 0.7)
	_push(short)
	h._hud._drawercompose.refresh_compose_sheet()
	await h._settle()
	await h._save("band_orders_wood_short")
	h._assert_hud("stands that regrow too little draw the amber line",
		_has_text("⚠ Stands in reach regrow 0.7 wood a turn"))

	# 2. The job on a stand the chief works.
	_push(band)
	_sent.clear()
	await _open_deposit(_workings._wood_working(_workings.WOOD_OVER_CUT))
	await h._save("band_orders_wood_stand_chief")
	h._assert_hud("a chief's stand says who sends them, not the whole order (%s)"
			% [h._hud._jobs.model().get("quiet", [])],
		str(h._hud._jobs.model().get("quiet", [])).contains("Orrin sends them"))
	h._assert_hud("…the words and `Crew it yourself` naming the wood order on their hovers",
		_hovers_saying("Orrin cuts this stand for the wood order.") == 2)
	h._assert_hud("…with `Crew it yourself` and no Stop (%s)" % [_job_verbs()],
		_job_verbs() == ["Crew it yourself"])
	h._assert_hud("…and nothing else to press in its columns", _job_controls() == 0)
	_job_press("Crew it yourself")
	h._assert_hud("…and releasing the stand sends its tile (got `%s`)" % _last_line(),
		_last_line() == "band_order 0 %d wood release %d %d" % [bid, wx, wy])

	# 3. An empty site under the chief's order: a live job, one line.
	var empty: Dictionary = _workings._wood_working(_workings.WOOD_OVER_CUT)
	empty["tile_x"] = 24
	empty["tile_y"] = 16
	await _open_deposit(empty)
	h._hud._jobs.open_big()
	await h._settle()
	await h._save("band_orders_wood_site_empty")
	h._assert_hud("an empty site says hand work counts (%s)" % [_job_notes()],
		_job_says("Orrin keeps wood — what you cut here counts toward his order."))
	h._assert_hud("…with `Start` and no offer (%s)" % [_job_verbs()], _job_verbs() == ["Start"])
	h._hud._jobs.close()

	# 4. A stand the player holds under the chief's order: the offer, the job fully live.
	var mine := _band_with_player_wood_stand()
	_push(mine)
	await _open_deposit(_workings._wood_working(_workings.WOOD_OVER_CUT))
	await h._save("band_orders_wood_stand_yours")
	h._assert_hud("a player's stand offers `Let Orrin` (%s)" % [_job_verbs()], _job_verbs().has("Let Orrin"))
	h._assert_hud("…saying he could cut it for him",
		_hovers_saying("Orrin could cut this stand for you.") == 1)
	h._assert_hud("…over a live job", _job_controls() > 0 and _job_verbs().has("Stop"))
	_sent.clear()
	_job_press("Let Orrin")
	h._assert_hud("…and it sends `claim` with the tile (got `%s`)" % _last_line(),
		_last_line() == "band_order 0 %d wood claim %d %d" % [int(mine["band_id"]), wx, wy])
	h._hud._jobs.close()

# ---- Food and fodder --------------------------------------------------------------------------------

func _food_sheets() -> void:
	var band := chief_band()
	h._set_world_herds(_pens() + [HerdFx.herd_fixture()])
	_push(band)
	h._hud._drawercompose.open_order_sheet(int(band["entity"]), "food")
	await h._settle()
	await h._save("band_orders_food_below")
	await _assert_sheet_scrolls_when_clamped("the Food sheet")
	h._assert_hud("the Food sheet names the chief", _has_text("Orrin keeps the band fed"))
	h._assert_hud("…states what the band eats", _has_text("eats 4.0 food a turn."))
	h._assert_hud("…lists a hunt source", _has_text("Hunt Red Deer"))
	h._assert_hud("…and names a patch by its real tile, not (-1, -1)",
		_has_text("Harvest (%d, %d)" % [HARVEST_X, HARVEST_Y]) and not _has_text("(-1, -1)"))
	h._assert_hud("…and that he works every row at Best", _has_text("Every row works at Best and never overdraws."))
	h._assert_hud("…and the by-products", _has_text("Also brings in hide +0.4 and bone +0.2 a turn."))
	var above := chief_band(true, true, true, 26.0)
	_push(above)
	h._hud._drawercompose.refresh_compose_sheet()
	await h._settle()
	await h._save("band_orders_food_above")
	h._assert_hud("above the target he eases every row to Learning",
		_has_text("Above 20 turns, every row eases to Learning."))
	var crewed := chief_band(true, true, false, 26.0)
	_push(crewed)
	h._hud._drawercompose.refresh_compose_sheet()
	await h._settle()
	h._assert_hud("…and a food order the player crews himself says nothing of easing",
		not _has_text("eases every row") and not _has_text("works at Best and never"))

	h._hud._drawercompose.open_order_sheet(int(band["entity"]), "fodder")
	await h._settle()
	await h._save("band_orders_fodder")
	h._assert_hud("the Fodder sheet names the herds", _has_text("Orrin keeps the herds fed"))
	h._assert_hud("…and what eats the hay", _has_text("What eats it".to_upper()) or _has_text("What eats it"))
	h._assert_hud("…with a range/fodder split bar per herd", _find_meta(_sheet(), BandOrdersSheets.META_PEN_BAR) != null)
	h._assert_hud("…listing the tamed herd that draws fodder beside the pens", _has_text("(63, 17)"))
	h._assert_hud("…and not the tamed herd its range feeds outright", not _has_text("(60, 15)"))
	await _food_figures_sheet()

## A compose sheet squeezed short of its content scrolls inside its card (`ComposeSheet`).
func _assert_sheet_scrolls_when_clamped(state: String) -> void:
	var sheet: ComposeSheet = _sheet()
	if sheet == null or not sheet.visible or sheet._panel == null:
		h._assert_hud("%s has an open compose sheet to squeeze" % state, false)
		return
	var roomy: float = sheet._card.size.y
	var room: float = sheet._panel.get_combined_minimum_size().y
	var restore: float = sheet._card.bottom_margin
	sheet._card.bottom_margin = maxf(
		sheet.size.y - sheet._card.global_position.y - room, restore)
	sheet.refit()
	await h._settle(false)
	var clamped: float = sheet._card.size.y
	var demanded: float = sheet._panel.get_combined_minimum_size().y
	var scrolling := sheet._scroll.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
	h._assert_hud("%s squeezed to %.0f: the card really is clamped short of its roomy height (%.0f, was %.0f)"
		% [state, room, clamped, roomy], clamped < roomy)
	h._assert_hud("%s squeezed to %.0f: a sheet that no longer fits turns its internal scroll ON"
		% [state, room], scrolling)
	h._assert_hud("%s squeezed to %.0f: …and the card still holds the panel it draws (%.0f demanded, %.0f card)"
		% [state, room, demanded, clamped], clamped >= demanded - Spine.COMPOSE_FIT_SLACK)
	sheet._card.bottom_margin = restore
	sheet.refit()
	await h._settle(false)

## Each source line's printed figure on the open sheet, in row order.
func _source_figures(node: Node, out: Array = []) -> Array:
	if node.is_queued_for_deletion():
		return out
	if node.has_meta(BandOrdersSheets.META_SOURCE_ROW):
		out.append((node.get_child(node.get_child_count() - 1) as Label).text)
		return out
	for child in node.get_children():
		_source_figures(child, out)
	return out

## A need row between hunts, a far hunt whose packs partly spoil, a stood-down kept herd with a
## leftover forecast and no crew, and an ordinary crewed patch: the figures sum to the order's take.
func _food_figures_sheet() -> void:
	var band := chief_band()
	band["band_orders"][0]["take"] = FIGURES_TAKE
	band["labor_assignments"] = [
		_row("hunt", 70, 17, 0, "food", true, {"fauna_id": NEED_HERD_ID, "herd_id": NEED_HERD_ID,
			"move_with_herd": true, "realized_yield": 0.0, "sustainable_yield": NEED_SUSTAINABLE}),
		_row("hunt", 90, 30, FAR_PARTY, "food", true, {"fauna_id": FAR_HERD_ID, "herd_id": FAR_HERD_ID,
			"realized_yield": FAR_REALIZED, "eaten_shortfall": FAR_SHORTFALL, "party_workers": FAR_PARTY,
			"sustainable_yield": FAR_REALIZED}),
		_row("hunt", 66, 19, 0, "food", true, {"fauna_id": KEPT_HERD_ID, "herd_id": KEPT_HERD_ID,
			"realized_yield": KEPT_LEFTOVER_REALIZED, "standing_yield": KEPT_STANDING,
			"sustainable_yield": KEPT_LEFTOVER_REALIZED}),
		_row("forage", HARVEST_X, HARVEST_Y, 6, "food", true, {"realized_yield": CREWED_REALIZED,
			"sustainable_yield": CREWED_REALIZED}),
	]
	_push(band)
	h._hud._drawercompose.open_order_sheet(int(band["entity"]), "food")
	await h._settle()
	await h._save("band_orders_food_figures")
	var figures := _source_figures(_sheet())
	h._assert_hud("the Food sheet lists all four sources (got %s)" % str(figures),
		figures.size() == FIGURES_EXPECTED.size())
	var names := ["a need row reads its sustainable rate", "a far hunt loses what spoils uneaten",
		"a stood-down row reads its standing yield, not the leftover forecast",
		"a crewed row reads its realized rate"]
	var sum := 0.0
	for i in range(FIGURES_EXPECTED.size()):
		var got := String(figures[i]) if i < figures.size() else ""
		h._assert_hud("%s (got `%s`)" % [names[i], got], got == FIGURES_EXPECTED[i])
		sum += got.to_float()
	h._assert_hud("the printed figures sum to the order's take (got %.2f)" % sum,
		is_equal_approx(sum, FIGURES_TAKE))

## The sim lists a band's store-keeping rows (a tile's store, the band's own) under the food order;
## they bring no food in, so the sheet names only the real sites.
func _food_store_rows_sheet() -> void:
	var band := chief_band()
	band["band_orders"][0]["take"] = CREWED_REALIZED
	band["labor_assignments"] = [
		_row("forage", HARVEST_X, HARVEST_Y, 6, "food", true, {"realized_yield": CREWED_REALIZED,
			"sustainable_yield": CREWED_REALIZED}),
		{"kind": "tile", "workers": 2, "target_x": STORE_X, "target_y": STORE_Y, "fauna_id": "",
			"order_kind": "food", "chief_owned": true, "floor": 0.5, "kit_id": ""},
		{"kind": "band", "workers": 1, "target_x": 0, "target_y": 0, "fauna_id": "",
			"order_kind": "food", "chief_owned": true, "floor": 0.5, "kit_id": ""},
	]
	await _open_order(band, "food")
	await h._save("band_orders_food_store_rows")
	var names := _source_names(_sheet())
	h._assert_hud("the Food sheet lists the real site (got %s)" % str(names),
		names.has("Harvest (%d, %d)" % [HARVEST_X, HARVEST_Y]))
	h._assert_hud("…and neither store row (got %s)" % str(names), names.size() == 1)

## Each source line's name on the open sheet, in row order.
func _source_names(node: Node, out: Array = []) -> Array:
	if node.is_queued_for_deletion():
		return out
	if node.has_meta(BandOrdersSheets.META_SOURCE_ROW):
		out.append(String(node.get_meta(BandOrdersSheets.META_SOURCE_ROW)))
		return out
	for child in node.get_children():
		_source_names(child, out)
	return out

# ---- One total, its split on hover ----------------------------------------------------------------

func _total_label() -> Label:
	return _find_meta(_sheet(), BandOrdersSheets.META_TAKE_TOTAL) as Label

## The tooltip on the total's figure and on its unit; `?` where they differ or could not be hovered.
func _total_tip() -> String:
	var figure := _total_label()
	var unit := figure.get_parent().get_child(1) as Label
	for label: Label in [figure, unit]:
		if label.tooltip_text != "" and label.mouse_filter != Control.MOUSE_FILTER_STOP:
			return "?"
	return figure.tooltip_text if figure.tooltip_text == unit.tooltip_text else "?"

func _figure_sum(figures: Array) -> float:
	var sum := 0.0
	for figure in figures:
		sum += String(figure).to_float()
	return sum

## The `+x.xx` figures the tooltip prints.
func _tip_sum(tip: String) -> float:
	var sum := 0.0
	for line in tip.split("\n"):
		sum += line.get_slice("+", 1).to_float()
	return sum

func _assert_total(label: String, take: float, tip: String) -> void:
	var figures := _source_figures(_sheet())
	var got := _total_tip()
	h._assert_hud("%s: the total printed is everything (got `%s`)" % [label, _total_label().text],
		_total_label().text == "%.2f" % take)
	h._assert_hud("%s: the printed sources add up to it (got %s)" % [label, str(figures)],
		is_equal_approx(_figure_sum(figures), take))
	h._assert_hud("%s: the tooltip splits it (got `%s`)" % [label, got.c_escape()],
		got == tip and is_equal_approx(_tip_sum(got), take))
	h._assert_hud("%s: with no separate `yours` line" % label, not _has_text("crews:"))

func _band_with_own_hunt() -> Dictionary:
	var band := chief_band()
	band["band_orders"][0]["take"] = FOOD_TAKE_WITH_OWN
	(band["labor_assignments"] as Array).append(_row("hunt", 68, 16, 3, "food", false,
		{"fauna_id": OWN_HERD_ID, "herd_id": OWN_HERD_ID, "realized_yield": OWN_FOOD,
		"sustainable_yield": OWN_FOOD}))
	return band

func _open_order(band: Dictionary, kind: String) -> void:
	_push(band)
	h._hud._drawercompose.close_compose_sheet()
	h._hud._drawercompose.open_order_sheet(int(band["entity"]), kind)
	# The sheet's card fits over two frames.
	await h._settle()
	await h._settle()

func _total_sheets() -> void:
	await _open_order(_band_with_own_hunt(), "food")
	await h._save("band_orders_food_yours")
	_assert_total("food with a hunt of yours", FOOD_TAKE_WITH_OWN, FOOD_SPLIT_TIP)
	var council := _band_with_own_hunt()
	council["leader_kind"] = HudOrdersVocab.LEADER_KIND_COUNCIL
	await _open_order(council, "food")
	h._assert_hud("a council's split names the elders", _total_tip() == COUNCIL_SPLIT_TIP)

	await _open_order(chief_band(), "food")
	h._assert_hud("with no row of yours the total has no tooltip", _total_tip() == "")
	h._assert_hud("…and every row that brings food in is listed, the hay patch's too",
		is_equal_approx(_figure_sum(_source_figures(_sheet())), BAND_FOOD_TAKE))

	await _open_order(chief_band(), "fodder")
	await h._save("band_orders_fodder_total")
	var figures := _source_figures(_sheet())
	h._assert_hud("the Fodder sheet lists the food patch's hay as a source (got %s)" % str(figures),
		figures.size() == 2 and is_equal_approx(_figure_sum(figures), BAND_FODDER_TAKE))
	h._assert_hud("…once, with no second line saying it comes home",
		not _has_text("comes home with the food"))
	h._assert_hud("…and no tooltip, no row being yours", _total_tip() == "")

	var wood := _band_with_player_wood_stand()
	await _open_order(wood, "wood")
	await h._save("band_orders_wood_total")
	_assert_total("wood with a stand of yours", WOOD_TAKE, WOOD_SPLIT_TIP)
	h._assert_hud("…your stand is marked as yours, below his",
		_has_text("50% left · yours") and _source_figures(_sheet()) == ["+0.80", "+1.40"])
	var release := _find_meta(_sheet(), BandOrdersSheets.META_RELEASE) as Button
	h._assert_hud("…and the release still counts only his stands",
		release.tooltip_text == "Takes Orrin's 1 wood stand back to you")

# ---- Hunt and gather ---------------------------------------------------------------------------------

func _hunt_sheets() -> void:
	var band := chief_band()
	_push(band)
	var herd: Dictionary = HerdFx.herd_fixture()
	h._show_herd(herd)
	h._job_herd(herd)
	await h._settle()
	await h._save("band_orders_hunt_chief")
	var quiet: Array = h._hud._jobs.model().get("quiet", [])
	h._assert_hud("a chief's hunt says he sends them (%s)" % [quiet], str(quiet).contains("Orrin sends them"))
	h._assert_hud("…and those words open his order", quiet.any(func(q: Dictionary) -> bool:
		return String((q.get("action", {}) as Dictionary).get(JobVocab.OP, "")) == JobVocab.OP_ORDER))
	h._assert_hud("…the words and `Crew it yourself` naming the food order on their hovers",
		_hovers_saying("Orrin hunts this for the food order.") == 2)
	_sent.clear()
	h._assert_hud("Crew it yourself is live", _job_press(JobVocab.CREW_YOURSELF))
	h._assert_hud("…and releases that herd (got `%s`)" % _last_line(),
		_last_line() == "band_order 0 %d food release %s" % [int(band["band_id"]), HERD_ID])
	var mine := chief_band(true, true, true, 12.0, 4.0, false)
	_push(mine)
	h._job_herd(herd)
	await h._settle()
	await h._save("band_orders_hunt_yours")
	h._assert_hud("a player's hunt row is offered to him (%s)" % [_job_verbs()],
		_job_verbs().has("Let Orrin"))
	h._assert_hud("…`Let Orrin` saying he could hunt it for the food order",
		_hovers_saying("Orrin could hunt this for the food order.") == 1)
	_sent.clear()
	_job_press("Let Orrin")
	h._assert_hud("Let Orrin claims that herd (got `%s`)" % _last_line(),
		_last_line() == "band_order 0 %d food claim %s" % [int(mine["band_id"]), HERD_ID])
	h._hud._jobs.close()
