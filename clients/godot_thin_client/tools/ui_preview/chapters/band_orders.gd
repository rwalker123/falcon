extends RefCounted

## **BAND ORDERS -- THE JOBS** (#860, `.claude/rules/client/band-orders.md`): the stone and wood orders
## as the chief's and as the player's, the Food and Fodder jobs (below and above target), and
## the hunt / gather jobs for a row the chief runs and for one the player does. The Work tab's
## orders group is judged in `band_panel_preview` (`tools/band_panel_orders.gd`).
##
## Every claim reads the REAL job: a button is found by its word and pressed, and the line
## `Main.format_band_order` renders from the payload it emitted is compared with the text the command
## grammar owns. Appended LAST so no earlier frame moves.

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const HerdFx := preload("res://tools/ui_preview/fixtures_herd.gd")
const JobReadout := preload("res://tools/ui_preview/job_readouts.gd")
const JobVocab := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const WorkingsCh := preload("res://tools/ui_preview/chapters/workings.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const EXPECTED_CHECKPOINTS := 92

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
const FIGURES_EXPECTED: Array = ["+2.40", "+1.50", "+1.10", "+0.30"]

## The whole band's take of each order off `chief_band`'s rows: the hay patch's food and the food
## patch's hay count too.
const BAND_FOOD_TAKE := 6.86
const BAND_FODDER_TAKE := 0.65
## A hunt the player crews, on top of the chief's rows.
const OWN_HERD_ID := "game_own"
const OWN_FOOD := 1.2
const FOOD_TAKE_WITH_OWN := BAND_FOOD_TAKE + OWN_FOOD
const FOOD_SPLIT_TIP := "Orrin's: +6.86\nYours: +1.20"
const COUNCIL_SPLIT_TIP := "The elders': +6.86\nYours: +1.20"
## The wood order with the working-tile stand in the player's hands: his other stand, then yours.
const WOOD_TAKE := 2.2
const WOOD_SPLIT_TIP := "Orrin's: +0.80\nYours: +1.40"

var _sent: Array = []

func run(harness) -> void:
	h = harness
	_workings = WorkingsCh.new()
	h._hud.band_order_requested.connect(func(payload: Dictionary) -> void: _sent.append(payload))
	h._hud.update_deposit_rungs(_workings._deposit_catalog())
	h._hud.update_ladder_knowledge(_workings._deposit_knowledge_roster())
	h._hud._bandorders.set_terrain_label_lookup(func(x: int, y: int) -> String:
		return String(GROUNDS.get(Vector2i(x, y), "")))
	h._hud.alert_focus_requested.connect(_on_focus)
	await _stone_sheets()
	await _wood_sheets()
	await _food_sheets()
	await _food_store_rows_sheet()
	await _total_sheets()
	await _hunt_sheets()
	await _empty_order()
	h._hud._bandorders.set_terrain_label_lookup(Callable())
	h._hud.alert_focus_requested.disconnect(_on_focus)
	h._hud._jobs.close()
	h._hud.release_selection()
	await h._settle()

# ---- Fixtures ------------------------------------------------------------------------------------

const FOOD_SHORT := 3.0
const LAND_SHORT := 5.0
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

## The ground each fixture hex is on: a place in the job is named for it.
const GROUNDS := {Vector2i(21, 14): "Karst Highland", Vector2i(70, 17): "Mixed Woodland",
	Vector2i(HARVEST_X, HARVEST_Y): "Alluvial Plain", Vector2i(HAY_X, HAY_Y): "Prairie Steppe",
	Vector2i(STORE_X, STORE_Y): "Floodplain"}

## The map's part: a focused hex is shown.
func _on_focus(x: int, y: int) -> void:
	var tile: Dictionary = _workings._workings_tile([])
	tile["x"] = x
	tile["y"] = y
	tile["terrain_label"] = String(GROUNDS.get(Vector2i(x, y), ""))
	h._show_tile(tile)

## The order's job through the Work tab's own door, with the big view up.
func _open_order(band: Dictionary, kind: String) -> void:
	_push(band)
	h._hud._jobs.close()
	h._hud._bandorders.open_sheet(band, kind)
	await h._settle()
	h._hud._jobs.open_big()
	await h._settle()

## The same job after a snapshot.
func _refresh_order(band: Dictionary) -> void:
	_push(band)
	h._hud._drawercompose.orders.note_job_data()
	await h._settle()

func _quiet_words() -> Array:
	return (h._hud._jobs.model().get("quiet", []) as Array).map(
		func(q: Dictionary) -> String: return String(q.get("text", "")))

func _section(id: String) -> Dictionary:
	for section: Dictionary in h._hud._jobs.model().get("sections", []):
		if String(section[JobVocab.KIND]) == id:
			return section
	return {}

## The big view's place lines as drawn: `[name, yours, rung, hands, left, take]`.
func _places() -> Array:
	var out: Array = []
	var section: Control = h._hud._jobs.view.section(JobVocab.S_PLACES)
	var box: Node = section.find_child("Rows", true, false) if section != null else null
	if box == null:
		return out
	for line: Node in box.get_children():
		if line.is_queued_for_deletion():
			continue
		var cell := line.get_child(0)
		var yours := cell.get_child(1) as Label
		var words: Array = [(cell.get_child(0) as Button).text, yours.text if yours.visible else ""]
		for i in range(1, line.get_child_count()):
			words.append((line.get_child(i) as Label).text)
		out.append(words)
	return out

func _place_names() -> Array:
	return _places().map(func(words: Array) -> String: return words[0])

## Each place's printed take, in row order.
func _place_takes() -> Array:
	return _places().map(func(words: Array) -> String: return words[words.size() - 1])

## Every word drawn on the job's big view.
func _view_says(needle: String) -> bool:
	return JobReadout.has_text(h._hud._jobs.view, needle)

## The text line the last payload renders to.
func _last_line() -> String:
	if _sent.is_empty():
		return ""
	return String(MAIN_SCRIPT.format_band_order(_sent[_sent.size() - 1]).get("line", ""))

func _open_deposit(working: Dictionary) -> void:
	h._hud._jobs.close()
	var tile: Dictionary = _workings._workings_tile([working])
	tile["x"] = working["tile_x"]
	tile["y"] = working["tile_y"]
	h._show_tile(tile)
	await h._settle()
	h._hud._jobs.open(h._hud._drawercompose.deposit.deposit_subject_key(working))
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

## `Run by` in the job's big view: who it names there, `""` where it is not offered.
func _run_by_names() -> String:
	await _open_big_once()
	return JobReadout.run_by_value(h._hud._jobs.view)

func _open_big_once() -> void:
	if not h._hud._jobs.is_big_open():
		h._hud._jobs.open_big()
		await h._settle()

## Step `Run by` in the big view, and put the view away.
func _press_run_by() -> bool:
	await _open_big_once()
	var pressed := JobReadout.press_run_by(h._hud._jobs.view)
	await h._settle()
	h._hud._jobs.close_big()
	await h._settle()
	return pressed

func _run_by_hover() -> String:
	var control := JobReadout.run_by(h._hud._jobs.view)
	return "" if control == null else control.tooltip_text

# ---- Stone ----------------------------------------------------------------------------------------

func _stone_sheets() -> void:
	var band := chief_band()
	var bid := int(band["band_id"])
	await _open_order(band, "stone")
	await h._save("band_orders_stone_chief")
	h._assert_hud("the stone order's job names him and the material (%s, %s)"
			% [h._hud._jobs.model().get("title"), _quiet_words()],
		h._hud._jobs.model().get("title") == "Stone" and _quiet_words().has("Orrin sends them"))
	var view: BigView = h._hud._jobs.view
	h._assert_hud("…and says what he sends (%d at work, %s)" % [JobReadout.hands(view), _quiet_words()],
		JobReadout.hands(view) == 5 and _quiet_words().has("Orrin sends them"))
	h._assert_hud("…and the kitted/bare split", _job_says("2 with sleds · 3 bare-handed"))
	h._assert_hud("…and the ETA", _job_says("Back to 30 in about 18 turns."))
	h._assert_hud("…with no commit row", not _view_says("Stop working here"))
	_sent.clear()
	h._assert_hud("the Priority choice is there", _view_press_priority("high"))
	h._assert_hud("…and High sends `set 30 high` (got `%s`)" % _last_line(),
		_last_line() == "band_order 0 %d stone set 30 high" % bid)
	_sent.clear()
	await _press_run_by()
	h._assert_hud("Crew it all yourself sends the whole-kind `release` (got `%s`)" % _last_line(),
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

## Press a priority word on the big view.
func _view_press_priority(level: String) -> bool:
	return JobReadout.press_action(h._hud._jobs.view, JobModel.action(JobVocab.OP_PRIORITY, {"level": level}))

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

## What the land cannot keep up with and what the store loses are different figures, and each says which.
func _two_falls_say_which() -> void:
	var hungry := chief_band()
	var food: Dictionary = (hungry["band_orders"] as Array)[0]
	food["draw"] = float(food["take"]) + FOOD_SHORT
	food["sustainable"] = float(food["draw"]) - LAND_SHORT
	await _open_order(hungry, "food")
	h._hud._jobs.open_big()
	await h._settle()
	var said := "\n".join(PackedStringArray(JobReadout.lines(h._hud._jobs.view)))
	h._assert_hud("a falling store says no second figure for its fall (%s)" % said,
		not said.contains("more eaten than the land gives") and said.contains("The land gives too little."))
	var drawn := snappedf(float(food["draw"]), 0.1)
	var taken := snappedf(float(food["take"]), 0.1)
	var sums := "Food in store falls %s a turn: %s in, %s eaten." % [WorkListModel.figure_text(drawn - taken),
		WorkListModel.figure_text(taken), WorkListModel.figure_text(drawn)]
	h._assert_hud("…and the store's fall is one sentence whose sums agree (%s)" % sums, said.contains(sums))
	h._hud._jobs.close_big()
	await h._settle()


func _wood_sheets() -> void:
	var band := chief_band(true, true, true, 12.0, 4.0)
	var bid := int(band["band_id"])
	var wx: int = _workings.WORKING_TILE_X
	var wy: int = _workings.WORKING_TILE_Y
	_push(band)
	# 1. The whole order's job, opened from the Work tab's order line.
	await _open_order(band, "wood")
	await h._save("band_orders_wood_chief")
	h._assert_hud("the wood order's job is titled for the material and the band (%s)" % [_quiet_words()],
		h._hud._jobs.model().get("title") == "Wood" and _quiet_words().has(HudFormat.band_name(band)))
	h._assert_hud("…names each stand he works by its ground, with no tile `here` mark (%s)" % [_place_names()],
		_place_names() == ["Karst Highland", "Mixed Woodland"] and not _view_says("· here"))
	h._assert_hud("…and the big view says the order's state once",
		JobReadout.lines(h._hud._jobs.view).filter(func(line: String) -> bool:
			return line.begins_with("Falling")).size() <= 1)
	h._assert_hud("…each stand saying which way it lies (%s)" % str(h._hud._jobs.view.section(JobVocab.S_PLACES)),
		_view_matches("\\d+ hex(es)? (N|S|E|W|NE|NW|SE|SW)\\b"))
	h._assert_hud("…and that he leaves them to grow back", _job_says("%s leaves every stand to grow back." % (band["leader_name"] if band.has("leader_name") else "Orrin")))
	h._assert_hud("…and no short warning while the stands regrow enough", not _job_says("Stands in reach"))
	var named := await _run_by_names()
	h._assert_hud("…with `Run by` naming him and carrying the stand count (%s / %s)" % [named, _run_by_hover()],
		_job_verbs().is_empty() and named == "Orrin"
		and _run_by_hover().contains("Takes Orrin's 2 wood stands back to you"))
	_sent.clear()
	await _press_run_by()
	h._assert_hud("…and it sends the whole-kind `release` (got `%s`)" % _last_line(),
		_last_line() == "band_order 0 %d wood release" % bid)
	await _refresh_order(chief_band(true, true, true, 12.0, 0.7))
	await h._save("band_orders_wood_short")
	h._assert_hud("stands that regrow too little draw the warning line (%s)" % [_job_notes()],
		_job_says("Stands in reach regrow 0.7 wood a turn") and not _job_says("⚠"))
	await _two_falls_say_which()
	await _open_order(band, "wood")
	h._assert_hud("…and the heading's state is plain ink, short of danger",
		(h._hud._jobs.model()["quiet"] as Array).all(
			func(q: Dictionary) -> bool: return q.get("tone") != LookStyle.Tone.DANGER))

	# 2. The job on a stand the chief works.
	_push(band)
	_sent.clear()
	await _open_deposit(_workings._wood_working(_workings.WOOD_OVER_CUT))
	await h._save("band_orders_wood_stand_chief")
	h._assert_hud("a chief's stand says who sends them, not the whole order (%s)"
			% [h._hud._jobs.model().get("quiet", [])],
		str(h._hud._jobs.model().get("quiet", [])).contains("Orrin sends them"))
	var stand_named := await _run_by_names()
	h._assert_hud("…the words and `Run by` naming the wood order on their hovers",
		_hovers_saying("Orrin cuts this stand for the wood order.") == 2)
	h._assert_hud("…with `Run by` naming him and no Stop (%s / %s)" % [stand_named, _job_verbs()],
		_job_verbs().is_empty() and stand_named == "Orrin")
	h._hud._jobs.close_big()
	await h._settle()
	h._assert_hud("…and nothing else to press in its columns", _job_controls() == 0)
	await _press_run_by()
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
		_job_says("Orrin keeps wood — what you cut here counts toward that order."))
	h._assert_hud("…with `Start` and no offer (%s)" % [_job_verbs()], _job_verbs() == ["Start"])
	h._hud._jobs.close()

	# 4. A stand the player holds under the chief's order: the offer, the job fully live.
	var mine := _band_with_player_wood_stand()
	_push(mine)
	await _open_deposit(_workings._wood_working(_workings.WOOD_OVER_CUT))
	await h._save("band_orders_wood_stand_yours")
	var mine_named := await _run_by_names()
	h._assert_hud("a player's stand is `Run by` you (%s)" % mine_named, mine_named == JobVocab.RUN_BY_YOU)
	h._assert_hud("…saying he could cut it for him",
		_run_by_hover() == "Orrin could cut this stand for you.")
	h._hud._jobs.close_big()
	await h._settle()
	h._assert_hud("…over a live job", _job_controls() > 0 and _job_verbs().has("Stop"))
	_sent.clear()
	await _press_run_by()
	h._assert_hud("…and it sends `claim` with the tile (got `%s`)" % _last_line(),
		_last_line() == "band_order 0 %d wood claim %d %d" % [int(mine["band_id"]), wx, wy])
	h._hud._jobs.close()

# ---- Food and fodder --------------------------------------------------------------------------------

func _food_sheets() -> void:
	var band := chief_band()
	h._set_world_herds(_pens() + [HerdFx.herd_fixture()])
	await _open_order(band, "food")
	await h._save("band_orders_food_below")
	h._assert_hud("the Food job names the chief (%s)" % [_quiet_words()],
		h._hud._jobs.model().get("title") == "Food" and _quiet_words().has("Orrin sends them"))
	h._assert_hud("…states what the band eats", _view_says("eats 4.0 food a turn."))
	h._assert_hud("…lists a hunt source (%s)" % [_place_names()], _place_names().has("Red Deer"))
	h._assert_hud("…and names a patch by its real tile, not (-1, -1)",
		_place_names().has("Alluvial Plain") and not _view_says("(-1, -1)"))
	h._assert_hud("…and that he works every row at Best", _job_says("Every place is worked at Best and never overdrawn."))
	h._assert_hud("…and the by-products (%s)" % [_job_notes()],
		_job_says("Also brings in hide +0.4 and bone +0.2 a turn."))
	await _refresh_order(chief_band(true, true, true, 26.0))
	await h._save("band_orders_food_above")
	h._assert_hud("above the target he eases every row to Gently",
		_job_says("Above 20 turns, every place eases to Gently."))
	await _refresh_order(chief_band(true, true, false, 26.0))
	h._assert_hud("…and a food order the player crews himself says nothing of easing",
		not _job_says("eases to Gently") and not _job_says("worked at Best and never"))

	await _open_order(band, "fodder")
	await h._save("band_orders_fodder")
	h._assert_hud("the Fodder job is the herds' (%s)" % [_quiet_words()],
		h._hud._jobs.model().get("title") == "Fodder" and _quiet_words().has("Orrin sends them"))
	h._assert_hud("…and what eats the hay", _view_says("What eats it"))
	var eats: Control = h._hud._jobs.view.section(JobVocab.S_EATS)
	var pen_bars: Array = eats.find_children("*", "Control", true, false).filter(
		func(n: Node) -> bool: return n is LookStyle.LookBar) if eats != null else []
	h._assert_hud("…with a range/fodder split bar per herd (%d bars, %d herds)"
			% [pen_bars.size(), (_section(JobVocab.S_EATS).get("pens", []) as Array).size()],
		not pen_bars.is_empty() and pen_bars.size() == (_section(JobVocab.S_EATS).get("pens", []) as Array).size())
	h._assert_hud("…listing the tamed herd that draws fodder beside the pens", _view_says("(63, 17)"))
	h._assert_hud("…and not the tamed herd its range feeds outright", not _view_says("(60, 15)"))
	await _food_figures_sheet()

## A need row between hunts, a far hunt whose packs partly spoil, a stood-down kept herd with a
## leftover forecast and no crew, and an ordinary crewed patch: the figures sum to the order's take.
func _food_figures_sheet() -> void:
	var band := chief_band()
	band["band_orders"][0]["take"] = FIGURES_TAKE
	band["labor_assignments"] = [
		_row("hunt", 66, 19, 0, "food", true, {"fauna_id": NEED_HERD_ID, "herd_id": NEED_HERD_ID,
			"move_with_herd": true, "realized_yield": 0.0, "sustainable_yield": NEED_SUSTAINABLE}),
		_row("hunt", 90, 30, FAR_PARTY, "food", true, {"fauna_id": FAR_HERD_ID, "herd_id": FAR_HERD_ID,
			"realized_yield": FAR_REALIZED, "eaten_shortfall": FAR_SHORTFALL, "party_workers": FAR_PARTY,
			"sustainable_yield": FAR_REALIZED}),
		_row("hunt", 70, 17, 0, "food", true, {"fauna_id": KEPT_HERD_ID, "herd_id": KEPT_HERD_ID,
			"realized_yield": KEPT_LEFTOVER_REALIZED, "standing_yield": KEPT_STANDING,
			"sustainable_yield": KEPT_LEFTOVER_REALIZED}),
		_row("forage", HARVEST_X, HARVEST_Y, 6, "food", true, {"realized_yield": CREWED_REALIZED,
			"sustainable_yield": CREWED_REALIZED}),
	]
	await _open_order(band, "food")
	await h._save("band_orders_food_figures")
	var figures := _place_takes()
	h._assert_hud("the Food job lists all four sources (got %s)" % str(figures),
		figures.size() == FIGURES_EXPECTED.size())
	# Most hands first, then the nearest.
	var names := ["a crewed row reads its realized rate", "a far hunt loses what spoils uneaten",
		"a need row reads its sustainable rate",
		"a stood-down row reads its standing yield, not the leftover forecast"]
	var sum := 0.0
	for i in range(FIGURES_EXPECTED.size()):
		var got := String(figures[i]) if i < figures.size() else ""
		h._assert_hud("%s (got `%s`)" % [names[i], got], got == FIGURES_EXPECTED[i])
		sum += got.to_float()
	h._assert_hud("the printed figures sum to the order's take (got %.2f)" % sum,
		is_equal_approx(sum, FIGURES_TAKE))

## The sim lists a band's store-keeping rows (a tile's store, the band's own) under the food order;
## they bring no food in, so the job names only the real sites.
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
	var names := _place_names()
	h._assert_hud("the Food job lists the real site (got %s)" % str(names), names.has("Alluvial Plain"))
	h._assert_hud("…and neither store row (got %s)" % str(names), names.size() == 1)

# ---- One total, its split on hover ----------------------------------------------------------------

## The total's hover, `""` when it has none; `?` where it could not be hovered.
func _total_tip() -> String:
	var section: Control = h._hud._jobs.view.section(JobVocab.S_PLACES)
	var label := section.get_node("Title").get_child(0) as Label
	if label.tooltip_text != "" and label.mouse_filter == Control.MOUSE_FILTER_IGNORE:
		return "?"
	return label.tooltip_text

## The places' total, said once: beside the hands that bring it. Its split is on the list's heading.
func _total_label() -> Label:
	var section: Control = h._hud._jobs.view.section(JobVocab.S_CREW)
	var good := section.find_child("Good", true, false)
	return good.find_child("Figure", true, false).get_child(0) as Label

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
	var figures := _place_takes()
	var got := _total_tip()
	h._assert_hud("%s: the total printed is everything (got `%s`)" % [label, _total_label().text],
		is_equal_approx(_total_label().text.to_float(), take))
	h._assert_hud("%s: the printed sources add up to it (got %s)" % [label, str(figures)],
		is_equal_approx(_figure_sum(figures), take))
	h._assert_hud("%s: the tooltip splits it (got `%s`)" % [label, got.c_escape()],
		got == tip and is_equal_approx(_tip_sum(got), take))
	h._assert_hud("%s: with no separate `yours` line" % label, not _view_says("crews:") and not _view_says("Yours:"))

func _band_with_own_hunt() -> Dictionary:
	var band := chief_band()
	band["band_orders"][0]["take"] = FOOD_TAKE_WITH_OWN
	(band["labor_assignments"] as Array).append(_row("hunt", 68, 16, 3, "food", false,
		{"fauna_id": OWN_HERD_ID, "herd_id": OWN_HERD_ID, "realized_yield": OWN_FOOD,
		"sustainable_yield": OWN_FOOD}))
	return band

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
		is_equal_approx(_figure_sum(_place_takes()), BAND_FOOD_TAKE))

	await _open_order(chief_band(), "fodder")
	await h._save("band_orders_fodder_total")
	var figures := _place_takes()
	h._assert_hud("the Fodder job lists the food patch's hay as a source (got %s)" % str(figures),
		figures.size() == 2 and is_equal_approx(_figure_sum(figures), BAND_FODDER_TAKE))
	h._assert_hud("…once, with no second line saying it comes home",
		not _view_says("comes home with the food"))
	h._assert_hud("…and no tooltip, no row being yours", _total_tip() == "")

	var wood := _band_with_player_wood_stand()
	await _open_order(wood, "wood")
	await h._save("band_orders_wood_total")
	_assert_total("wood with a stand of yours", WOOD_TAKE, WOOD_SPLIT_TIP)
	h._assert_hud("…your stand alone is marked as yours (%s)" % [_places()],
		_places().size() == 2 and _places()[0][1].ends_with("yours") and not _places()[1][1].contains("yours")
		and _places()[0][4] == "50%" and _place_takes() == ["+1.40", "+0.80"])
	h._assert_hud("…and the release still counts only his stands",
		_hovers_saying("Takes Orrin's 1 wood stand back to you") == 1)
	h._hud._jobs.close()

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
	var hunt_named := await _run_by_names()
	h._assert_hud("…the words and `Run by` naming the food order on their hovers (%s)" % hunt_named,
		hunt_named == "Orrin" and _hovers_saying("Orrin hunts this for the food order.") == 2)
	_sent.clear()
	h._assert_hud("Crew it yourself is live", await _press_run_by())
	h._assert_hud("…and releases that herd (got `%s`)" % _last_line(),
		_last_line() == "band_order 0 %d food release %s" % [int(band["band_id"]), HERD_ID])
	var mine := chief_band(true, true, true, 12.0, 4.0, false)
	_push(mine)
	h._job_herd(herd)
	await h._settle()
	await h._save("band_orders_hunt_yours")
	var mine_hunt := await _run_by_names()
	h._assert_hud("a player's hunt row is offered to him (%s)" % mine_hunt, mine_hunt == JobVocab.RUN_BY_YOU)
	h._assert_hud("…`Run by` saying he could hunt it for the food order",
		_run_by_hover() == "Orrin could hunt this for the food order.")
	_sent.clear()
	await _press_run_by()
	h._assert_hud("Let Orrin claims that herd (got `%s`)" % _last_line(),
		_last_line() == "band_order 0 %d food claim %s" % [int(mine["band_id"]), HERD_ID])
	h._hud._jobs.close()


## A wood order nobody cuts for: nothing near camp, and a store far under its goal.
func _empty_order() -> void:
	var band := chief_band()
	band["band_orders"][3] = _order("wood", 30, "low", true, 0.0, 8.0, [0, 0], [0, 0], 0.0, 4.0)
	band["labor_assignments"] = (band["labor_assignments"] as Array).filter(
		func(row: Dictionary) -> bool: return String(row.get("material", "")) != "wood")
	await _open_order(band, "wood")
	h._assert_hud("an order with no places says so (%s)" % [_job_notes()], _view_says("No wood places near camp."))
	h._assert_hud("…and says nothing of a full pile while the store is under its goal",
		not str(h._hud._jobs.model()).contains("Nothing cut while"))
	h._hud._jobs.close()


func _view_matches(pattern: String) -> bool:
	var regex := RegEx.create_from_string(pattern)
	return JobReadout.lines(h._hud._jobs.view).any(
		func(line: String) -> bool: return regex.search(line) != null)
